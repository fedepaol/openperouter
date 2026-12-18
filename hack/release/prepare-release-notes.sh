#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/release-state.sh"

repository=${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}
bot=${RELEASE_NOTES_BOT:?RELEASE_NOTES_BOT is required}
# GitHub CLI reports App authors as app/<slug> in PR lists.
app_author="app/${bot%\[bot\]}"
export GH_TOKEN=${GH_TOKEN:?GH_TOKEN is required}
export GITHUB_TOKEN=$GH_TOKEN

# Only write to the repository whose release and PR state we inspected.
origin=$(git config --get remote.origin.url)
if [[ $origin != "https://github.com/$repository" && $origin != "https://github.com/$repository.git" ]]; then
    echo "Checkout origin does not match $repository" >&2
    exit 1
fi
if [[ -n $(git status --porcelain) ]]; then
    echo "Release-notes preparation requires a clean checkout" >&2
    exit 1
fi

if [[ ${RELEASE_NOTES_REFRESH_ONLY:-false} == true ]]; then
    open_prs=$(gh pr list --repo "$repository" --state open --base main \
        --json author,headRefName,isCrossRepository)
    if ! jq -e --arg bot "$bot" --arg app "$app_author" 'any(.[];
        (.author.login == $bot or .author.login == $app) and .isCrossRepository == false and (.headRefName | startswith("release-notes/"))
    )' <<< "$open_prs" >/dev/null; then
        exit 0
    fi
fi

git fetch --tags origin main
source_sha=$(git rev-parse FETCH_HEAD)
git checkout --detach "$source_sha"

selection=$(select_release_version "$repository")
mapfile -t versions <<< "$selection"
baseline=${versions[0]}
version=${versions[1]}
tag="v$version"
branch="release-notes/$tag"

# A notes merge can precede publication by days. Wait for the pending release.
latest_notes=$(sed -n 's/^## Release //p' RELEASE_NOTES.md | sed -n '1p')
if [[ -n $latest_notes && $latest_notes != "$baseline" ]]; then
    echo "Notes for $latest_notes are on main while $baseline is the latest published release. Waiting for publication."
    exit 0
fi

pr=$(gh pr list --repo "$repository" --state all --base main --head "$branch" \
    --json number,author,headRefOid,isCrossRepository,state \
    --jq 'map(select(.isCrossRepository == false)) | sort_by(.number) | last // empty')
remote_ref=$(git ls-remote --refs origin "refs/heads/$branch")
previous_head=${remote_ref%%$'\t'*}
number=
state=
if [[ -n $pr ]]; then
    author=$(jq -r '.author.login' <<< "$pr")
    if [[ $author != "$bot" && $author != "$app_author" ]]; then
        echo "An unrelated PR is using $branch" >&2
        exit 1
    fi
    number=$(jq -r .number <<< "$pr")
    state=$(jq -r .state <<< "$pr")
    if [[ $state == MERGED ]]; then
        echo "The release notes PR for $tag already merged."
        exit 0
    fi
    if [[ -n $previous_head && $previous_head != "$(jq -r .headRefOid <<< "$pr")" ]]; then
        echo "Remote branch $branch does not match PR $number" >&2
        exit 1
    fi
elif [[ -n $previous_head ]]; then
    echo "Branch $branch exists without a trusted release notes PR" >&2
    exit 1
fi

start_sha=$(git merge-base "$baseline" "$source_sha")
if [[ $start_sha == "$source_sha" ]]; then
    echo "No changes on main since $baseline"
    exit 0
fi

body=$(printf 'Release: %s\nBaseline: %s\nSource: %s\nRepository: %s\n' "$tag" "$baseline" "$source_sha" "$repository")
if [[ $state == OPEN && -n $previous_head ]] && git fetch origin "$branch" && [[ $(git rev-parse FETCH_HEAD) == "$previous_head" ]]; then
    if [[ $(git rev-parse "${previous_head}^") == "$source_sha" ]] &&
        [[ $(git show -s --format=%B "$previous_head") == "$(printf 'Prepare the %s release notes\n\n%s' "$tag" "$body")" ]]; then
        echo "Release notes PR #$number is ready for review."
        exit 0
    fi
fi

"$(dirname "$0")/release_notes.sh" --unattended "$repository" "$start_sha" "$source_sha" "$version"
git add -- RELEASE_NOTES.md website/content/docs/release-notes.md
git commit -m "Prepare the $tag release notes" -m "$body"
head=$(git rev-parse HEAD)

# An empty lease allows only a new branch. Refreshes use the head from the trusted PR.
git push "--force-with-lease=refs/heads/$branch:$previous_head" origin "HEAD:refs/heads/$branch"
if [[ $state != OPEN ]]; then
    if ! number=$(gh pr create --repo "$repository" --base main --head "$branch" \
        --title "Prepare the $tag release notes" \
        --body "Patch release notes for $tag. The notes commit records the baseline and source SHA."); then
        # A failed response may still have created a PR. Preserve the branch if
        # we cannot confirm the PR is absent.
        if open_pr=$(gh pr list --repo "$repository" --state open --base main --head "$branch" \
            --json number,isCrossRepository --jq 'map(select(.isCrossRepository == false)) | length') &&
            [[ $open_pr == 0 && -z $previous_head ]]; then
            git push "--force-with-lease=refs/heads/$branch:$head" origin ":refs/heads/$branch"
        fi
        exit 1
    fi
fi
echo "Release notes PR $number is ready for review."
