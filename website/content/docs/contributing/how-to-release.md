---
weight: 30
title: "How to release"
description: "How to release"
icon: "article"
date: "2025-06-15T15:03:22+02:00"
lastmod: "2025-06-15T15:03:22+02:00"
toc: true
---
# Release process

## Scheduled release-notes PRs

The **Prepare release notes** workflow opens or refreshes a PR against `main`
for the next patch version. It updates both `RELEASE_NOTES.md` and the website
release notes. The workflow can also be dispatched manually on `main`.

To configure the workflow:

1. Install a repository-scoped GitHub App with Contents and Pull requests write
   permissions. Set the `RELEASE_APP_ID` and
   `RELEASE_APP_PRIVATE_KEY` secrets and the `RELEASE_NOTES_BOT` variable
   (the App slug followed by `[bot]`).
2. Require the **Release notes freshness**
   check and require branches to be up to date before merging into `main`.
   The release App must follow these rules. This setup uses strict branch
   protection without a merge queue.
3. Confirm the repository has a published stable product release, its matching
   version tag and release-series branch, and matching release notes on
   `main`. Dispatch the workflow to verify PR creation and checks.
4. Set `AUTO_RELEASE_ENABLED` to `true` to enable monthly runs and automatic
   refreshes when `main` advances while a notes PR is open.

The preparation workflow leaves the notes PR open for manual review and merge. If its notes have merged but
their version has not been published, preparation waits for that release
before opening another patch PR. To cut a release manually, continue with
the release process below after the notes merge.

## Cutting a release when the notes PR merges

The **Cut release** workflow uses the exact merge commit of an eligible
release-notes PR. With `RELEASE_PUBLISH_ENABLED` unset, it verifies the
handoff and builds local refs. Set the variable to `true` to enable release
publication after configuring the destination and credentials.

1. On a fork, set `RELEASE_IMAGE_NAMESPACE` to a dedicated Quay namespace.
   Verify that `QUAY_USER` and `QUAY_PASSWORD` can push the router, operator
   bundle, and operator catalog there.
2. Set `RELEASE_DOCS_REPOSITORY` and `RELEASE_DOCS_BASE_URL` to a dedicated
   Pages project repository and site. Initialize the docs repository with
   a `main` branch and enable Pages from its root. The publisher replaces
   the contents of that branch.
3. Install the release App on the docs repository as well, or use a separate
   App with Contents write permission and set `PUBLISH_APP_ID` and
   `PUBLISH_APP_PRIVATE_KEY`. Ensure the source repository has a
   `gh-pages` branch for the Helm chart index.
4. Enable `RELEASE_PUBLISH_ENABLED`, then merge the fresh notes PR. The cut
   pushes the release branch and tag. It waits for the matching Publish run,
   images, chart, and public notes before creating the GitHub release.

If the cut fails after pushing the tag, inspect the tagged **Publish** run.
Rerun failed publication jobs first if needed, then rerun **Cut release**
from the original merge event. The cutter resumes the existing version.

## Preparing the branch

Checkout the release branch and merge main or cherry pick the relevant commits:

```bash
git checkout v0.9
git merge main
git push
```

### Using cherry picks

In case only a subset of the changes are brought to the new release, cherry-pick
must be used.

```bash
git checkout v0.9
git cherry-pick -x f1f86ed658c1e8a6f90f967ed94881d61476b4c0
git push
```

## Clean the working directory

The release script only works if the Git working directory is completely clean: no pending modifications, no untracked files, nothing. Make sure everything is clean, or run the release from a fresh checkout.

The release script will abort if the working directory isn’t right.

## Generate the release notes

The `GITHUB_TOKEN` environment variable must be set with a GitHub token which has reading permissions.
A convenience generator script is available at `hack/release/release_notes.sh`. The script can be run in two modes:

### Automatic mode (recommended)

```bash
hack/release/release_notes.sh
```

This will automatically:
- Find the previous release commit (searches for "Prepare the v*" commits)
- Use the HEAD of `upstream/main` as the end point
- Auto-increment the patch version from the current release
- Generate categorized release notes based on PR labels (`kind/feature`, `kind/bug`, `kind/cleanup`)
- Update `RELEASE_NOTES.md` with the new release section

### Manual mode with custom version

```bash
hack/release/release_notes.sh 0.0.3
```

This will use the provided version number instead of auto-incrementing.

## Run the release script

Run `OPENPE_VERSION="X.Y.Z" make cutrelease` from the main branch. This will create the appropriate branches, commits and tags in your local repository.

## Push the new artifacts
Run git push origin main `vX.Y` --tags. This will push all pending changes both in main and the release branch, as well as the new tag for the release.

## Wait for the image repositories to update
When you pushed, GitHub actions kicked off a set of image builds for the new tag. You need to wait for these images to be pushed live before creating a new release. Check on quay.io that the tagget version exists.

## Create a new release on github
By default, new tags show up de-emphasized in the list of releases. Create a new release attached to the tag you just pushed. Make the description point to the release notes on the website.

