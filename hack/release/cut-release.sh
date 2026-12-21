#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd "$(dirname "$0")" && pwd)
source "$script_dir/release-state.sh"
source "$script_dir/release-config.sh"

publish_release() {
    local tag_commit=$1 notes_url
    if [[ ${RELEASE_PUBLISH:-false} != true ]]; then
        return
    fi
    if gh release view "$tag" --repo "$repository" --json url,isDraft,isPrerelease 2>/dev/null |
        jq -er 'select(.isDraft == false and .isPrerelease == false) | .url'; then
        return
    fi
    notes_url=$(GH_TOKEN=${RELEASE_ACTIONS_TOKEN:-$GH_TOKEN} "$script_dir/wait-for-publication.sh" "$tag" "$tag_commit")
    GH_TOKEN=${RELEASE_FINALIZE_TOKEN:-$GH_TOKEN} gh release create "$tag" --repo "$repository" --verify-tag --title "$tag" --notes "See the [release notes]($notes_url)."
}

event=${RELEASE_EVENT_PATH:-${GITHUB_EVENT_PATH:?GITHUB_EVENT_PATH is required}}
repository=${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}
bot=${RELEASE_NOTES_BOT:?RELEASE_NOTES_BOT is required}

# Read the PR event from GitHub. A branch name alone does not authorize a cut.
if ! jq -e --arg repository "$repository" --arg bot "$bot" '
    .action == "closed" and .pull_request.merged == true and
    .pull_request.base.ref == "main" and .pull_request.user.login == $bot and
    .pull_request.head.repo.full_name == $repository and
    .pull_request.base.repo.full_name == $repository and
    (.pull_request.head.ref | startswith("release-notes/"))
' "$event" >/dev/null; then
    echo "Skipping event without an eligible merged release-notes PR."
    exit 0
fi

if [[ -n $(git status --porcelain) ]]; then
    echo "Release cutting requires a clean checkout" >&2
    exit 1
fi

if [[ ${RELEASE_PUBLISH:-false} == true ]]; then
    configure_release_destinations "$repository"
    origin=$(git config --get remote.origin.url)
    if [[ $origin != "https://github.com/$repository" && $origin != "https://github.com/$repository.git" ]]; then
        echo "Checkout origin does not match $repository" >&2
        exit 1
    fi
    export IMG_REPO=$RELEASE_IMAGE_NAMESPACE
fi

number=$(jq -r .pull_request.number "$event")
head=$(jq -r .pull_request.head.sha "$event")
merge=$(jq -r .pull_request.merge_commit_sha "$event")
branch=$(jq -r .pull_request.head.ref "$event")
tag=${branch#release-notes/}
if [[ ! $number =~ ^[1-9][0-9]*$ || ! $head =~ ^[a-f0-9]{40}$ ||
    ! $merge =~ ^[a-f0-9]{40}$ || ! $tag =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.[1-9][0-9]*$ ]]; then
    echo "Invalid release-notes PR refs or version" >&2
    exit 1
fi
series=${tag%.*}

git fetch --tags origin "+refs/heads/main:refs/remotes/origin/main" \
    "+refs/heads/$series:refs/remotes/origin/$series" "+refs/pull/$number/head:refs/release-notes/pr/$number"

if [[ $(git rev-parse "refs/release-notes/pr/$number") != "$head" ]] ||
    ! git merge-base --is-ancestor "$merge" refs/remotes/origin/main; then
    echo "PR head or merged main snapshot does not match the event" >&2
    exit 1
fi
source_sha=$(git rev-parse "$head^")
if [[ $(git rev-list --parents -n 1 "$head") != "$head $source_sha" ||
    $(git rev-parse "$merge^1") != "$source_sha" ]] ||
    ! git diff --quiet "$head" "$merge"; then
    echo "Merged notes differ from the prepared release snapshot" >&2
    exit 1
fi

notes=RELEASE_NOTES.md
website_notes=website/content/docs/release-notes.md
if [[ $(git diff --name-only "$source_sha" "$head") != "$(printf '%s\n' "$notes" "$website_notes")" ]]; then
    echo "Expected the release PR to change only the two notes files" >&2
    exit 1
fi

metadata=$(git show -s --format=%B "$head")
baseline=$(sed -n 's/^Baseline: //p' <<< "$metadata")
expected=$(printf 'Prepare the %s release notes\n\nRelease: %s\nBaseline: %s\nSource: %s\nRepository: %s' \
    "$tag" "$tag" "$baseline" "$source_sha" "$repository")
if [[ $metadata != "$expected" ]]; then
    echo "Release PR metadata does not match its repository, version or source" >&2
    exit 1
fi
for path in "$notes" "$website_notes"; do
    count=$(git show "$merge:$path" | awk -v heading="## Release $tag" '$0 == heading { n++ } END { print n+0 }')
    if [[ $count != 1 ]]; then
        echo "Expected exactly one $tag heading in $path" >&2
        exit 1
    fi
done

if git show-ref --verify --quiet "refs/tags/$tag"; then
    tag_commit=$(git rev-parse "$tag^{commit}")
    if git merge-base --is-ancestor "$merge" "$tag_commit" &&
        git merge-base --is-ancestor "$tag_commit" "refs/remotes/origin/$series" &&
        [[ $(git show -s --format=%s "$tag_commit") == "Automated update for release $tag" ]]; then
        echo "Release refs for $tag already exist on origin."
        publish_release "$tag_commit"
        exit 0
    fi
    echo "Existing $tag does not match the release snapshot" >&2
    exit 1
fi

selection=$(select_release_version "$repository")
if [[ $selection != "$(printf '%s\n%s' "$baseline" "${tag#v}")" ]]; then
    echo "$tag is no longer the next patch of $baseline" >&2
    exit 1
fi

git checkout -B main "$merge"
git checkout -B "$series" "refs/remotes/origin/$series"
if ! git merge --no-edit "$merge"; then
    # cutrelease regenerates this manifest. Keep main's input so an older
    # generated bundle version cannot block a patch cut.
    generated_bundle=operator/bundle/manifests/openperouter-operator.clusterserviceversion.yaml
    if [[ $(git diff --name-only --diff-filter=U) != "$generated_bundle" ]]; then
        echo "Resolve the release branch merge conflicts before cutting $tag" >&2
        exit 1
    fi
    git checkout "$merge" -- "$generated_bundle"
    git commit --no-edit
fi
git checkout main
OPENPE_VERSION=${tag#v} IMG_TAG=$tag make cutrelease

tag_commit=$(git rev-parse "$tag^{commit}")
if [[ $tag_commit != "$(git rev-parse "$series")" ]] ||
    ! git merge-base --is-ancestor "$merge" "$tag_commit"; then
    echo "Generated release refs do not contain the verified source snapshot" >&2
    exit 1
fi
printf 'Prepared %s and %s locally from %s\n' "$series" "$tag" "$merge"

if [[ ${RELEASE_PUBLISH:-false} == true ]]; then
    git push --atomic origin "refs/heads/$series:refs/heads/$series" "refs/tags/$tag:refs/tags/$tag"
    publish_release "$tag_commit"
fi
