#!/bin/sh
# Check a folder of built packages before it is uploaded or published.
# Runs inside the OpenWrt rootfs container (BusyBox + apk v3):
#
#   verify-packages.sh DIST SRC PKG_ARCH SIGNED [OPENWRT_REPOS]
#
#   DIST           folder with the .apk files and packages.adb
#   SRC            repository checkout (Makefiles, keys/pihole-openwrt.pem)
#   PKG_ARCH       package architecture, e.g. mipsel_24kc
#   SIGNED         1: the index must carry a valid signature by our key
#   OPENWRT_REPOS  space-separated OpenWrt repository URLs; when set, the
#                  packages must install together with OpenWrt's own ones
#
# The package list comes from $PACKAGES (as given to the SDK action).
# Exits non-zero, with a ::error:: line, at the first problem found.

DIST="$1" SRC="$2" PKG_ARCH="$3" SIGNED="$4" OPENWRT_REPOS="$5"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "::error::$*"; exit 1; }
ok() { echo "ok: $*"; }

[ -d "$DIST" ] || fail "No package folder: $DIST"
[ -n "$PACKAGES" ] || fail "PACKAGES is empty"
[ -n "$PKG_ARCH" ] || fail "No package architecture given"

# 1. Exactly the expected files: name-VERSION-rRELEASE.apk for each package,
#    as the Makefiles in this checkout say (catches stale or mixed builds)
{
for name in $PACKAGES; do
	mk="$(grep -l "^PKG_NAME:=$name\$" "$SRC"/net/*/Makefile "$SRC"/luci/*/Makefile 2>/dev/null | head -n 1)"
	[ -n "$mk" ] || fail "No Makefile for package $name"
	ver="$(sed -n 's/^PKG_VERSION:=//p' "$mk")"
	rel="$(sed -n 's/^PKG_RELEASE:=//p' "$mk")"
	echo "$name-$ver-r$rel.apk"
done
echo packages.adb
} | sort > "$WORK/want"
ls -1 "$DIST" | sort > "$WORK/have"
if ! cmp -s "$WORK/want" "$WORK/have"; then
	echo "Expected:"; sed 's/^/  /' "$WORK/want"
	echo "Found:"; sed 's/^/  /' "$WORK/have"
	fail "The package folder does not hold exactly the expected files"
fi
ok "files match the Makefiles: $(grep -c . "$WORK/want") files"

# An empty root for apk, so the container's own database is never touched
ROOT="$WORK/root"
mkdir -p "$ROOT/etc/apk/keys"
apk_root() { apk --root "$ROOT" --arch "$PKG_ARCH" --no-cache --repositories-file /dev/null "$@"; }
apk_root add --initdb >/dev/null 2>&1 || fail "apk could not create an empty root"

# 2. The index is signed by our key, and every package matches the index.
#    Only our key is trusted here, so a foreign or missing signature fails.
if [ "$SIGNED" = 1 ]; then
	cp "$SRC/keys/pihole-openwrt.pem" "$ROOT/etc/apk/keys/"
	out="$(apk_root -X "$DIST/packages.adb" update 2>&1)"; rc=$?
	echo "$out" | sed 's/^/  apk: /'
	# apk only warns (and still exits 0) about an untrusted or damaged index,
	# so require a clean result that lists every package
	[ $rc -eq 0 ] || fail "The index is not trusted: apk exit $rc"
	echo "$out" | grep -qi "warning\|untrusted\|error\|invalid" && fail "The index is not trusted: apk warned about it"
	count=$(echo $PACKAGES | wc -w)
	echo "$out" | grep -qx "OK: $count distinct packages available" ||
		fail "The index is not trusted: apk did not list all $count packages"
	ok "index signature verified with keys/pihole-openwrt.pem"

	mkdir -p "$WORK/fetched"
	out="$(apk_root -X "$DIST/packages.adb" fetch -o "$WORK/fetched" $PACKAGES 2>&1)"; rc=$?
	echo "$out" | sed 's/^/  apk: /'
	[ $rc -eq 0 ] || fail "apk could not fetch the packages from the index (exit $rc)"
	for f in "$DIST"/*.apk; do
		cmp -s "$f" "$WORK/fetched/$(basename "$f")" || fail "$(basename "$f") does not match the index"
	done
	ok "every package matches its index entry"
else
	echo "note: unsigned build (no signing key), signature checks skipped"
fi

# 3. Dependencies resolve against OpenWrt's own repositories, as on a router
if [ -n "$OPENWRT_REPOS" ]; then
	cp /etc/apk/keys/* "$ROOT/etc/apk/keys/" 2>/dev/null
	set --
	for r in $OPENWRT_REPOS; do set -- "$@" -X "$r"; done
	trust=""; [ "$SIGNED" = 1 ] || trust="--allow-untrusted"
	out="$(apk_root $trust "$@" -X "$DIST/packages.adb" update 2>&1 && \
		apk_root $trust "$@" -X "$DIST/packages.adb" add --simulate ${INSTALL_PACKAGES:-$PACKAGES} 2>&1)"; rc=$?
	echo "$out" | tail -n 25 | sed 's/^/  apk: /'
	[ $rc -eq 0 ] || fail "The packages do not install together with OpenWrt's packages (exit $rc)"
	ok "dependencies resolve against OpenWrt's repositories"
fi

echo "All package checks passed."
