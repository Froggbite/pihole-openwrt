#!/bin/bash
# Combine the built parts into one apk repository folder per engine:
#   OUT/<engine>/  the shared packages, that engine, and a signed packages.adb
# Every architecture of the group uses the same folder.
#
#   assemble.sh PARTS OUT OPENWRT_VERSION [KEY_FILE]
#
# PARTS/<part>/ holds .apk files and FINGERPRINT. A part that was not made
# from this checkout's files is refused. Without KEY_FILE: unsigned.

set -eu
PARTS="$(cd "$1" && pwd)"; mkdir -p "$2"; OUT="$(cd "$2" && pwd)"; VERSION="$3" KEY="${4:-}"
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
[ "${INDEX:-1}" = 1 ] || exit 0	# tests: no Docker

set -- -v "$OUT:/out"
[ -z "$KEY" ] || set -- "$@" -v "$(cd "$(dirname "$KEY")" && pwd)/$(basename "$KEY"):/key.pem:ro"
docker run --rm "$@" --entrypoint /bin/sh "openwrt/rootfs:x86_64-$VERSION" -ec '
	sign=""; [ ! -f /key.pem ] || sign="--sign-key /key.pem"
	for d in /out/*/; do
		cd "$d"; apk mkndx --allow-untrusted $sign --output packages.adb *.apk
	done
	chmod -R a+rX /out'
echo "Assembled $(ls "$OUT" | wc -l) repository folders"
