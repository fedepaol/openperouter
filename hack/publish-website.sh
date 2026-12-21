#!/bin/bash

set -euo pipefail

source "$(dirname "$0")/release/release-config.sh"
configure_release_destinations "${GITHUB_REPOSITORY:-openperouter/openperouter}"

if [ -n "$(git status --porcelain)" ]; then
    echo "[ERROR] Working directory has uncommitted changes. Please commit or stash them first."
    exit 1
fi

echo "[INFO] Building website..."
HUGO_BASEURL="$RELEASE_DOCS_BASE_URL" make build-website

echo "[INFO] Creating temporary directory for repository clone..."
TEMP_DIR=$(mktemp -d)
ORIGINAL_DIR=$(pwd)
trap "rm -rf $TEMP_DIR" EXIT

DOCS_REPO_URL="https://github.com/$RELEASE_DOCS_REPOSITORY.git"
if [ -n "${GITHUB_TOKEN:-}" ]; then
    auth=$(printf 'x-access-token:%s' "$GITHUB_TOKEN" | base64 -w0)
    export GIT_CONFIG_COUNT=1
    export GIT_CONFIG_KEY_0=http.https://github.com/.extraheader
    export GIT_CONFIG_VALUE_0="AUTHORIZATION: basic $auth"
fi

echo "[INFO] Cloning repository to temporary directory..."
git clone --branch main --single-branch "$DOCS_REPO_URL" "$TEMP_DIR/repo"

cd "$TEMP_DIR/repo"

if [ -n "${GITHUB_TOKEN:-}" ]; then
    echo "[INFO] Configuring git user for CI..."
    git config user.name "${GITHUB_ACTOR:-"github-actions[bot]"}"
    git config user.email "${GITHUB_ACTOR:-"github-actions[bot]"}@users.noreply.github.com"
fi

echo "[INFO] Clearing existing content..."
git rm -rf --ignore-unmatch .

echo "[INFO] Copying new website content..."
cp -a "$ORIGINAL_DIR/website/public/." .
touch .nojekyll

echo "[INFO] Adding all files to git..."
git add .

if [ -n "$(git status --porcelain)" ]; then
    echo "[INFO] Committing website changes..."
    SOURCE_COMMIT=$(cd "$ORIGINAL_DIR" && git rev-parse --short HEAD)
    SOURCE_BRANCH=$(cd "$ORIGINAL_DIR" && git rev-parse --abbrev-ref HEAD)
    git commit -m "Update website from $SOURCE_COMMIT on $SOURCE_BRANCH"
    
    echo "[INFO] Pushing to remote..."
    git push origin main
    
    echo "[INFO] Website published successfully!"
else
    echo "[WARNING] No changes to publish."
fi

echo "[INFO] Website publishing complete!"
