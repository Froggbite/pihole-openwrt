#!/bin/bash
# Identify what a part of the build is made from. Parts are cached under
# this value and only rebuilt when it changes; the assemble step compares it
# again, so an outdated part is never shipped. The tests have one too, so a
# test that passed is not repeated for the same files (needed.sh).
#
#   fingerprint.sh NAME OPENWRT_VERSION [COMMIT]
#       NAME: shared, or an engine's arch; or packages (building and checking
#       all of them), install, network or memory (a test)
#
# Taken from committed files (git tree ids), so it is the same everywhere.

set -euo pipefail
PART="$1" VERSION="$2" REV="${3:-HEAD}"
# Raise to rebuild and test everything, e.g. when the way parts are built
# changes or OpenWrt updated a library in an incompatible way
RECIPE=1

tree() { git rev-parse "$REV:$1"; }
trees() { local f; for f in "$@"; do tree "$f"; done; }
S=.github/scripts
# What every test uses: the workflow, how packages are made, the installer
COMMON=".github/workflows/build.yml .github/engines $S/build-shared.sh $S/assemble.sh $S/openwrt-repos.sh keys install.sh"
{
	echo "recipe $RECIPE, OpenWrt $VERSION, $PART"
	case "$PART" in
		shared) trees net/pihole net/pihole-web net/pihole-usb luci $S/build-shared.sh ;;
		packages) trees $COMMON net luci .github/arch-skip $S/arch-matrix.sh $S/build-plan.sh $S/engines.sh \
			$S/engine-test.sh $S/verify-all.sh $S/verify-packages.sh ;;
		install) trees $COMMON net luci $S/install-test.sh $S/install-test-inner.sh $S/seccomp-check.sh ;;
		network) trees $COMMON net luci $S/install-test.sh $S/network-test-inner.sh ;;
		# Not the LuCI pages or USB support: they use no memory worth measuring
		memory) trees $COMMON net/pihole net/pihole-ftl net/pihole-web $S/vm-test.sh ;;
		*)
			tree net/pihole-ftl
			# A new member must be tested with the engine, so it counts too
			bash "$(dirname "$0")/engines.sh" members "$PART" ;;
	esac
} | sha256sum | cut -c1-32
