#!/bin/bash
# apk only offers a package whose version or release went up. Fail when a
# package's files changed since the last release but its PKG_VERSION and
# PKG_RELEASE did not: routers would never get the change.
#
#   check-versions.sh [TAG]    default: the highest vX.Y.Z tag before HEAD

set -u
tag="${1:-$(git tag --merged HEAD --list 'v[0-9]*' --sort=-v:refname | while read -r t; do
	[ "$(git rev-parse "$t^{commit}")" = "$(git rev-parse HEAD)" ] || { echo "$t"; break; }; done)}"
[ -n "$tag" ] || { echo "No earlier release to compare with"; exit 0; }

version() { sed -n 's/^PKG_\(VERSION\|RELEASE\):=//p' | tr '\n' ' '; }
rc=0
for mk in net/*/Makefile luci/*/Makefile; do
	dir="${mk%/Makefile}"
	old="$(git show "$tag:$mk" 2>/dev/null | version)"
	[ -n "$old" ] || { echo "new: ${dir##*/}"; continue; }
	if git diff --quiet "$tag" HEAD -- "$dir"; then
		echo "unchanged: ${dir##*/}"
	elif [ "$old" = "$(git show "HEAD:$mk" | version)" ]; then
		echo "::error file=$mk::${dir##*/} changed since $tag, but PKG_RELEASE did not go up: routers would not be offered it"
		rc=1
	else
		echo "changed, new version: ${dir##*/}"
	fi
done
exit $rc
