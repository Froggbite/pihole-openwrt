#!/bin/bash
# Publish a release's packages to the "packages" branch, which routers use
# as their apk repository (served by raw.githubusercontent.com).
#
#   publish-packages.sh TAG LATEST PKG_ARCH DIST
#
# <TAG>/ keeps each release's packages. <PKG_ARCH>/, which routers update
# from, is only replaced when LATEST is "true" (the highest release tag).
# Run from a checkout whose "origin" is the repository.

set -u
TAG="$1" LATEST="$2" PKG_ARCH="$3" DIST="$(cd "$4" && pwd)"
MIRROR="${MIRROR:-mirror}"
dirs="$TAG"; [ "$LATEST" = true ] && dirs="$TAG $PKG_ARCH"
ls "$DIST"/packages.adb >/dev/null || { echo "::error::No packages to publish in $DIST"; exit 1; }

git config user.name >/dev/null || git config user.name "github-actions[bot]"
git config user.email >/dev/null || git config user.email "41898282+github-actions[bot]@users.noreply.github.com"

# Another release may publish at the same time: start again from the newest
# packages branch, and retry
for attempt in 1 2 3 4 5; do
	git worktree remove --force "$MIRROR" 2>/dev/null; rm -rf "$MIRROR"; git worktree prune
	if git fetch -q --depth 1 origin packages 2>/dev/null; then
		git worktree add -q --force --detach "$MIRROR" FETCH_HEAD
	else
		git worktree add -q --force --detach "$MIRROR"
		git -C "$MIRROR" checkout -q --orphan packages-new
		git -C "$MIRROR" rm -rfq .
	fi
	for d in $dirs; do
		rm -rf "${MIRROR:?}/$d"
		mkdir -p "$MIRROR/$d"
		cp "$DIST"/* "$MIRROR/$d/"
		git -C "$MIRROR" add -A "$d"
	done
	if git -C "$MIRROR" diff --cached --quiet; then echo "Nothing changed."; exit 0; fi
	git -C "$MIRROR" commit -q -m "Packages for $TAG ($PKG_ARCH)"
	if git -C "$MIRROR" push -q origin HEAD:refs/heads/packages; then
		echo "Published $TAG to: $dirs"; exit 0
	fi
	echo "Push rejected (attempt $attempt); retrying."
	sleep "${RETRY_DELAY:-$((attempt * 5))}"
done
echo "::error::Could not publish to the packages branch"; exit 1
