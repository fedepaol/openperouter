#!/bin/bash -e

# Script to automate generation and committing of release notes
# Usage:
#   ./hack/release/release_notes.sh
#   ./hack/release/release_notes.sh <version>
#   ./hack/release/release_notes.sh --unattended OWNER/REPO START_SHA END_SHA X.Y.Z

set -e

if [[ -z ${GITHUB_TOKEN:-} ]]; then
    echo "Set GITHUB_TOKEN to a token with read permissions on commits and PRs" >&2
    exit 1
fi

script_dir=$(dirname "$(readlink -f "$0")")
repo_root=$(cd "$script_dir/../.." && pwd)
notes_path="$repo_root/RELEASE_NOTES.md"
branch=${BRANCH:-main}
owner=openperouter
repository=openperouter
unattended=false

get_latest_version() {
    grep -m 1 "^## Release v" "$repo_root/RELEASE_NOTES.md" | sed 's/## Release v//'
}

increment_version() {
    local version=$1
    # Split version into parts
    local major=$(echo "$version" | cut -d. -f1)
    local minor=$(echo "$version" | cut -d. -f2)
    local patch=$(echo "$version" | cut -d. -f3)

    # Increment patch version
    patch=$((patch + 1))

    echo "${major}.${minor}.${patch}"
}

if [[ ${1:-} == --unattended ]]; then
    repository_pattern='^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$'
    sha_pattern='^[[:xdigit:]]{40}$'
    version_pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
    if [[ $# -ne 5 || ! $2 =~ $repository_pattern || ! $3 =~ $sha_pattern ||
        ! $4 =~ $sha_pattern || ! $5 =~ $version_pattern ]]; then
        echo "Usage: $0 --unattended OWNER/REPO START_SHA END_SHA X.Y.Z" >&2
        exit 1
    fi
    unattended=true
    branch=main
    owner=${2%/*}
    repository=${2#*/}
    from=$3
    to=$4
    new_version=$5

    if grep -Fxq "## Release v$new_version" "$notes_path"; then
        echo "Release notes for v$new_version already exist. Generate from the source branch before adding the notes." >&2
        exit 1
    fi
elif [ $# -eq 0 ] || [ $# -eq 1 ]; then
    # Automated mode
    echo "Running in automated mode..."

    # Find the SHA of the most recent "Prepare the v*" commit
    from=$(git log --all --grep="^Prepare the v" --format="%H" | head -1)

    if [ -z "$from" ]; then
        echo "Error: Could not find a previous 'Prepare the v*' commit"
        echo "This might be the first release."
        exit 1
    fi

    to=$(git ls-remote https://github.com/openperouter/openperouter.git refs/heads/main | cut -f1)

    current_version=$(get_latest_version)

    if [ $# -eq 1 ]; then
        new_version=$1
        echo "Found previous release commit: $from"
        echo "Current HEAD: $to"
        echo "Current version: v$current_version"
        echo "Using provided version: v$new_version"
    else
        new_version=$(increment_version "$current_version")
        echo "Found previous release commit: $from"
        echo "Current HEAD: $to"
        echo "Current version: v$current_version"
        echo "Auto-incrementing to version: v$new_version"
    fi
else
    echo "Usage: $0 [version] | --unattended OWNER/REPO START_SHA END_SHA X.Y.Z" >&2
    echo "  No arguments: Automated mode (auto-increments patch version)"
    echo "  1 argument: Automated mode with custom version (e.g., $0 1.2.3)"
    exit 1
fi

notes_dir=$(mktemp -d)
trap 'rm -rf -- "$notes_dir"' EXIT
release_notes="$notes_dir/generated.md"

echo "Generating release notes..."
GOFLAGS=-mod=mod go run k8s.io/release/cmd/release-notes@v0.16.5 \
    --branch "$branch" \
    --required-author "" \
    --org "$owner" \
    --dependencies=false \
    --repo "$repository" \
    --start-sha "$from" \
    --end-sha "$to" \
    --go-template "go-template:$script_dir/release-notes-template.md" \
    --output "$release_notes"

# Update RELEASE_NOTES.md
temp_notes="$notes_dir/RELEASE_NOTES.md"

echo "## Release v$new_version" > "$temp_notes"
echo "" >> "$temp_notes"

cat "$release_notes" >> "$temp_notes"
echo "" >> "$temp_notes"
echo "" >> "$temp_notes"

cat "$notes_path" >> "$temp_notes"

# Update website release notes by combining frontmatter with RELEASE_NOTES.md
website_release_notes="$repo_root/website/content/docs/release-notes.md"
website_frontmatter="$repo_root/website/content/docs/.release-notes-frontmatter.md"
temp_website_notes="$notes_dir/website-release-notes.md"

# Combine frontmatter with RELEASE_NOTES.md content
cat "$website_frontmatter" > "$temp_website_notes"
echo "" >> "$temp_website_notes"
cat "$temp_notes" >> "$temp_website_notes"

mv "$temp_notes" "$notes_path"
mv "$temp_website_notes" "$website_release_notes"

echo "Release notes have been updated in RELEASE_NOTES.md"
echo "Release notes have been updated in website/content/docs/release-notes.md"
echo ""

if [[ $unattended == true ]]; then
    exit 0
fi

echo "Changes to be committed:"
git diff "$repo_root/RELEASE_NOTES.md"
echo ""
git diff "$website_release_notes"

read -p "Do you want to commit these changes? (y/n) " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
    git add "$repo_root/RELEASE_NOTES.md" "$website_release_notes"
    git commit -m "Prepare the v$new_version release notes"
    echo ""
    echo "Committed: Prepare the v$new_version release notes"
else
    echo "Commit cancelled. Changes are staged but not committed."
fi
