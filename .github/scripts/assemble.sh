#!/bin/bash
# Combine the built parts into one apk repository folder per engine:
#   OUT/<engine>/  the shared packages, that engine, and a signed packages.adb
# Every architecture of the group uses the same folder.
#
#   assemble.sh PARTS OUT OPENWRT_VERSION [SDK_DIR [KEY_FILE]]
#
# PARTS/<part>/ holds .apk files and FINGERPRINT. A part that was not made
# from this checkout's files is refused. The index is made by the SDK's apk
# (build-shared.sh prepare), because the one on routers cannot sign. Without
# KEY_FILE: unsigned. Without SDK_DIR: no index (tests).

set -eu
PARTS="$(cd "$1" && pwd)"; mkdir -p "$2"; OUT="$(cd "$2" && pwd)"; VERSION="$3" SDK="${4:-}" KEY="${5:-}"
DIR="$(cd "$(dirname "$0")" && pwd)"

take() { # PART DEST
	local want have
	want="$(bash "$DIR/fingerprint.sh" "$1" "$VERSION")"
	have="$(cat "$PARTS/$1/FINGERPRINT" 2>/dev/null || echo none)"
	[ "$want" = "$have" ] || { echo "::error::Part $1 was not built from these files (fingerprint $have, expected $want)"; exit 1; }
	cp "$PARTS/$1"/*.apk "$2/"
}
for e in $(bash "$DIR/engines.sh" list); do
	mkdir -p "$OUT/$e"
	take shared "$OUT/$e"
	take "$e" "$OUT/$e"
done
[ -n "$SDK" ] || exit 0

set -- --network none --user "$(id -u):$(id -g)" -v "$SDK:/builder:ro" -v "$OUT:/out"
[ -z "$KEY" ] || set -- "$@" -v "$(cd "$(dirname "$KEY")" && pwd)/$(basename "$KEY"):/key.pem:ro"
docker run --rm "$@" "ghcr.io/openwrt/sdk:x86_64-$VERSION" sh -ec '
	sign=""; [ ! -f /key.pem ] || sign="--sign-key /key.pem"
	for d in /out/*/; do
		cd "$d"
		/builder/staging_dir/host/bin/apk mkndx --root /builder --keys-dir /builder --allow-untrusted $sign --output packages.adb *.apk
	done
	chmod -R a+rX /out'
echo "Assembled $(ls "$OUT" | wc -l) repository folders"
