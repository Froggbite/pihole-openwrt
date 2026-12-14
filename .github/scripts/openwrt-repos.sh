#!/bin/bash
# Print the OpenWrt package repositories a router of this kind uses, one
# per line, for checking that our packages install together with them.
#
#   openwrt-repos.sh VERSION TARGET PKG_ARCH   e.g. 25.12.6 ramips/mt7621 mipsel_24kc
#
# The kernel-module repository is named after the kernel build
# (e.g. kmods/6.12.112-1-<hash>/), so it is read from the download server.

set -u
VERSION="$1" TARGET="$2" PKG_ARCH="$3"
BASE="https://downloads.openwrt.org/releases/$VERSION"

kmods="$(curl -fsSL --retry 3 "$BASE/targets/$TARGET/kmods/" |
	grep -oE 'href="[0-9][^"/]*/"' | sed 's/^href="//; s/"$//')"
[ "$(grep -c . <<<"$kmods")" = 1 ] ||
	{ echo "::error::Expected one kernel-module repository under $BASE/targets/$TARGET/kmods/, found: ${kmods:-none}" >&2; exit 1; }

echo "$BASE/targets/$TARGET/packages/packages.adb"
echo "$BASE/targets/$TARGET/kmods/${kmods}packages.adb"
for feed in base packages luci routing; do
	echo "$BASE/packages/$PKG_ARCH/$feed/packages.adb"
done
