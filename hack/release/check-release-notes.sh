#!/usr/bin/env bash
set -euo pipefail

event=${GITHUB_EVENT_PATH:?GITHUB_EVENT_PATH is required}
branch=$(jq -r .pull_request.head.ref "$event")
if [[ $branch != release-notes/* ]]; then
    exit 0
fi

bot=${RELEASE_NOTES_BOT:?Configure RELEASE_NOTES_BOT to match the release App login}
jq -e --arg bot "$bot" '
  .pull_request.user.login == $bot and
  .pull_request.head.repo.full_name == .pull_request.base.repo.full_name
' "$event" >/dev/null

head=$(jq -r .pull_request.head.sha "$event")
number=$(jq -r .pull_request.number "$event")
git fetch --no-tags origin "refs/pull/$number/head" "+refs/heads/main:refs/remotes/origin/main"
current=$(git rev-parse refs/remotes/origin/main)
git cat-file -e "$head^{commit}"

if [[ $(git rev-list --parents -n 1 "$head") != "$head $current" ]]; then
    echo "Release notes are stale. Rerun Prepare release notes against current main." >&2
    exit 1
fi

expected=$(printf '%s\n' RELEASE_NOTES.md website/content/docs/release-notes.md)
if [[ $(git diff --name-only "$current" "$head") != "$expected" ]]; then
    echo "The release notes PR must update both notes files and only those files." >&2
    exit 1
fi

tag=${branch#release-notes/}
if [[ ! $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Invalid release notes branch: $branch" >&2
    exit 1
fi
for path in RELEASE_NOTES.md website/content/docs/release-notes.md; do
    count=$(git show "$head:$path" | awk -v heading="## Release $tag" '$0 == heading { count++ } END { print count+0 }')
    if [[ $count != 1 ]]; then
        echo "Expected exactly one $tag heading in $path" >&2
        exit 1
    fi
done
