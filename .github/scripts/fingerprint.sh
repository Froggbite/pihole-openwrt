#!/bin/bash
# Identify what a part of the build is made from. Parts are cached under
# this value and only rebuilt when it changes; the assemble step compares it
# again, so an outdated part is never shipped.
#
#   fingerprint.sh PART OPENWRT_VERSION     PART: shared, or an engine's arch
#
# Taken from committed files (git tree ids), so it is the same everywhere.

set -eu
PART="$1" VERSION="$2"
# Raise to rebuild everything, e.g. when the way parts are built changes or
# OpenWrt updated a library in an incompatible way
RECIPE=1

tree() { git rev-parse "HEAD:$1"; }
{
	echo "recipe $RECIPE, OpenWrt $VERSION, $PART"
	if [ "$PART" = shared ]; then
		for d in net/pihole net/pihole-web net/pihole-usb luci .github/scripts/build-shared.sh; do tree "$d"; done
	else
		tree net/pihole-ftl
		# A new member must be tested with the engine, so it counts too
		bash "$(dirname "$0")/engines.sh" members "$PART"
	fi
} | sha256sum | cut -c1-32
