#!/usr/bin/env bash
set -euo pipefail

repository=${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}
tag=${1:?Release tag required}
commit=${2:?Release commit required}
image_namespace=${RELEASE_IMAGE_NAMESPACE:?Image namespace required}
docs_base=${RELEASE_DOCS_BASE_URL:?Docs URL required}
timeout=${RELEASE_PUBLICATION_TIMEOUT_SECONDS:-3600}
if [[ ! $timeout =~ ^[1-9][0-9]{0,4}$ ]]; then
    echo "Invalid RELEASE_PUBLICATION_TIMEOUT_SECONDS" >&2
    exit 1
fi

deadline=$((SECONDS + timeout))
run_id=
while (( SECONDS < deadline )); do
    runs=$(GH_TOKEN=${RELEASE_ACTIONS_TOKEN:-${GH_TOKEN:-}} gh run list --repo "$repository" --workflow publish.yaml --commit "$commit" \
        --branch "$tag" --event push --json databaseId,status,conclusion)
    run=$(jq -c 'first(.[]) // empty' <<< "$runs")
    if [[ -n $run && $(jq -r .status <<< "$run") == completed ]]; then
        run_id=$(jq -r .databaseId <<< "$run")
        if [[ $(jq -r .conclusion <<< "$run") == success ]]; then
            break
        fi
        echo "Publish run $run_id failed for $tag. Rerun Publish before retrying the release." >&2
        exit 1
    fi
    sleep 15
done
if [[ -z $run_id ]]; then
    echo "Timed out waiting for Publish on $tag ($commit)" >&2
    exit 1
fi
echo "Verified Publish run: https://github.com/$repository/actions/runs/$run_id" >&2

for image in "router:$tag" "router:$tag-grout" "openperouter-operator-bundle:$tag" "openperouter-operator-catalog:$tag"; do
    ref="$image_namespace/$image"
    until docker buildx imagetools inspect "$ref" >/dev/null 2>&1; do
        if (( SECONDS >= deadline )); then
            echo "Timed out waiting for $ref" >&2
            exit 1
        fi
        sleep 15
    done
done

chart_tag="openperouter-chart-${tag#v}"
gh release view "$chart_tag" --repo "$repository" --json url >/dev/null

notes_page="${docs_base%/}/docs/release-notes/"
anchor="release-${tag//./}"
while (( SECONDS < deadline )); do
    if page=$(curl --fail --silent --show-error --max-time 30 "$notes_page") &&
        [[ $page == *"id=\"$anchor\""* ]]; then
        printf '%s#%s\n' "$notes_page" "$anchor"
        exit 0
    fi
    sleep 15
done
echo "Timed out waiting for public notes at $notes_page#$anchor" >&2
exit 1
