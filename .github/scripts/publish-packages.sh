#!/bin/bash
# Publish a release's packages to the "packages" branch, which routers use
# as their apk repository (served by raw.githubusercontent.com):
#   packages/<pkg_arch>/packages.adb  and the .apk files beside it
#
#   publish-packages.sh TAG LATEST DIST_ROOT
#
# DIST_ROOT holds one folder per package architecture. Only the highest
# release (LATEST=true) is published; re-running an older tag changes
# nothing, so routers are never moved back. The branch holds only the
# newest packages: each release replaces it with a single commit (older
# versions stay on their GitHub release). The push uses a lease on the
# commit read here, so a release published in the meantime is never
# overwritten blindly: the newer of the two wins.
# Run from a checkout whose "origin" is the repository.

set -u
TAG="$1" LATEST="$2" ROOT="$(cd "$3" && pwd)"
MIRROR="${MIRROR:-mirror}"
BRANCH="${BRANCH:-packages}"

[ "$LATEST" = true ] || { echo "$TAG is not the highest release: the packages branch is left as it is."; exit 0; }
archs="$(cd "$ROOT" && for d in */; do [ -f "$d/packages.adb" ] && echo "${d%/}"; done)"
[ -n "$archs" ] || { echo "::error::No packages to publish in $ROOT"; exit 1; }

git config user.name >/dev/null || git config user.name "github-actions[bot]"
git config user.email >/dev/null || git config user.email "41898282+github-actions[bot]@users.noreply.github.com"

# Release a branch tree names, from its README ("Release: vX.Y.Z")
remote_tag() { git show "$1:README.md" 2>/dev/null | sed -n 's/^Release: //p' | head -n 1; }
newer() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" = "$1" ]; }

for attempt in 1 2 3 4 5; do
	old="$(git ls-remote origin "refs/heads/$BRANCH" | cut -f1)"
	if [ -n "$old" ]; then
		git fetch -q --depth 1 origin "$BRANCH" || { echo "::error::Could not read the $BRANCH branch"; exit 1; }
		cur="$(remote_tag FETCH_HEAD)"
		if [ -n "$cur" ] && newer "$cur" "$TAG"; then
			echo "The $BRANCH branch already has $cur, newer than $TAG: left as it is."; exit 0
		fi
	fi

	git worktree remove --force "$MIRROR" 2>/dev/null; rm -rf "$MIRROR"; git worktree prune
	git worktree add -q --force --detach "$MIRROR" || exit 1
	git -C "$MIRROR" checkout -q --orphan "publish-$$-$attempt"
	git -C "$MIRROR" rm -rfq . 2>/dev/null
	find "$MIRROR" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
	for a in $archs; do
		mkdir -p "$MIRROR/$a"
		cp "$ROOT/$a"/* "$MIRROR/$a/"
	done
	{
		echo "# Pi-hole for OpenWrt: apk repository"
		echo
		echo "Release: $TAG"
		echo
		echo "Routers use \`<arch>/packages.adb\` (see install.sh). Only the newest"
		echo "release is kept here; older ones are on the GitHub releases page."
		echo
		echo "Architectures: $(echo $archs | wc -w)"
		for a in $archs; do echo "- $a"; done
	} > "$MIRROR/README.md"
	git -C "$MIRROR" -c core.autocrlf=false -c core.safecrlf=false add -A
	git -C "$MIRROR" commit -q -m "Packages for $TAG ($(echo $archs | wc -w) architectures)"

	if git -C "$MIRROR" push -q --force-with-lease="refs/heads/$BRANCH:$old" origin "HEAD:refs/heads/$BRANCH"; then
		echo "Published $TAG for: $(echo $archs)"
		git worktree remove --force "$MIRROR"
		exit 0
	fi
	echo "The $BRANCH branch changed while publishing (attempt $attempt); checking again."
	sleep "${RETRY_DELAY:-$((attempt * 5))}"
done
echo "::error::Could not publish to the $BRANCH branch"; exit 1
