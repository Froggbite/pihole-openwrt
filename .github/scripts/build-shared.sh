#!/bin/bash
# Build the shared packages (scripts and web files, nothing compiled) with
# the OpenWrt SDK, without first compiling the OpenWrt packages they depend
# on. NO_DEPS is OpenWrt's own switch for that (include/subdir.mk); the
# dependency lists inside the packages stay the same, and verify-packages.sh
# checks them against OpenWrt's repositories. Engines are not built this way.
#
#   build-shared.sh prepare SDK_DIR OPENWRT_VERSION
#       download the SDK and OpenWrt's package feeds (fixed versions; cached)
#   build-shared.sh build SDK_DIR OPENWRT_VERSION PACKAGE...
#       leaves the packages in ./bin and the logs in ./logs

set -eu
MODE="$1" SDK="$2" VERSION="$3"; shift 3
IMAGE="ghcr.io/openwrt/sdk:x86_64-$VERSION"
SRC="$(cd "$(dirname "$0")/../.." && pwd)"

# The image's user is 1000, which owns the key ring that checks the SDK
own() { sudo chown -R "$1" "$SDK"; }
sdk() { # SCRIPT [ARGS]
	docker run --rm -v "$SDK:/builder" -v "$SRC:/feed:ro" \
		-e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0='*' \
		"$IMAGE" bash -euc "$1" build-shared "${@:2}"
}
trap 'own "$(id -u):$(id -g)"' EXIT

case "$MODE" in
prepare)
	mkdir -p "$SDK"; own 1000:1000
	docker run --rm -v "$SDK:/sdk" "$IMAGE" cp -r /builder/. /sdk/
	sdk '
		# Downloads the SDK and checks its signature
		[ ! -f setup.sh ] || { bash setup.sh; rm -f setup.sh; }
		sed "s,https://git.openwrt.org/\(feed\|openwrt\|project\)/,https://github.com/openwrt/," \
			feeds.conf.default > feeds.conf
		./scripts/feeds update -a'
	;;
build)
	own 1000:1000
	sdk '
		echo "src-link pihole /feed/" >> feeds.conf
		./scripts/feeds update pihole
		make defconfig
		for p in "$@"; do ./scripts/feeds install -p pihole -f "$p"; done
		for p in "$@"; do make "package/$p/compile" NO_DEPS=1 BUILD_LOG=1 V=s; done' "$@" || rc=$?
	own "$(id -u):$(id -g)"
	for d in bin logs; do [ ! -d "$SDK/$d" ] || { rm -rf "${SRC:?}/$d"; cp -r "$SDK/$d" "$SRC/$d"; }; done
	exit "${rc:-0}"
	;;
*) echo "Unknown mode: $MODE" >&2; exit 2 ;;
esac
