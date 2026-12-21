#!/usr/bin/env bash

select_release_version() {
    local repository=$1
    local tags baseline major minor patch series refs ref
    local tag_exists=false series_exists=false

    if ! tags=$(gh api --paginate "repos/$repository/releases?per_page=100" --jq '
        .[] | select(.draft == false and .prerelease == false and .published_at != null) | .tag_name
    '); then
        printf 'Could not list published releases for %s\n' "$repository" >&2
        return 1
    fi

    baseline=$(awk '/^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$/' <<< "$tags" |
        LC_ALL=C sort -t. -k1.2,1n -k2,2n -k3,3n | tail -n 1)
    if [[ -z "$baseline" ]]; then
        printf 'No published stable product release found for %s\n' "$repository" >&2
        return 1
    fi

    IFS=. read -r major minor patch <<< "${baseline#v}"
    series="v$major.$minor"
    if ! refs=$(git ls-remote --refs origin "refs/tags/$baseline" "refs/heads/$series"); then
        printf 'Could not verify release tag and branch for %s\n' "$baseline" >&2
        return 1
    fi
    while read -r _ ref; do
        case "$ref" in
            "refs/tags/$baseline") tag_exists=true ;;
            "refs/heads/$series") series_exists=true ;;
        esac
    done <<< "$refs"
    if [[ "$tag_exists" != true || "$series_exists" != true ]]; then
        printf 'Published release %s requires tag %s and branch %s on origin\n' "$baseline" "$baseline" "$series" >&2
        return 1
    fi

    if (( ${#patch} >= 19 )); then
        printf 'Patch component is out of range for %s\n' "$baseline" >&2
        return 1
    fi
    printf '%s\n%s.%s.%s\n' "$baseline" "$major" "$minor" "$((patch + 1))"
}
