#!/bin/bash
# Checks for a release tag, run before anything is built or published.
#
#   release-guards.sh TAG
#
# Needs a full checkout (fetch-depth: 0) with origin/main and all tags.
# Prints "latest=true" or "latest=false" (for $GITHUB_OUTPUT): only the
# highest version tag may replace the packages routers update from.

set -u
TAG="$1"
fail() { echo "::error::$*"; exit 1; }

# A release tag is vMAJOR.MINOR.PATCH, nothing else
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Tag $TAG is not of the form v1.2.3"

# The tagged commit must be on main: never release from another branch
git rev-parse -q --verify "refs/tags/$TAG^{commit}" >/dev/null || fail "Tag $TAG is not in this checkout"
git rev-parse -q --verify refs/remotes/origin/main >/dev/null || fail "origin/main is not in this checkout"
git merge-base --is-ancestor "$TAG^{commit}" refs/remotes/origin/main ||
	fail "Tag $TAG points to a commit that is not on main"

# Latest only if no higher release tag exists (re-running an older
# tag must not move routers back to older packages)
highest="$(git tag -l 'v*' --sort=-v:refname | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1)"
if [ "$highest" = "$TAG" ]; then
	echo "latest=true"
else
	echo "note: $highest is newer than $TAG; $TAG is published, but not as the latest" >&2
	echo "latest=false"
fi
