#!/bin/bash
# Run verify-packages.sh for every architecture: against the folder of the
# engine it uses, and against that architecture's own OpenWrt repositories.
#
#   verify-all.sh MATRIX_JSON REPO SIGNED     REPO: from assemble.sh

set -u
export MATRIX="$1" REPO="$(cd "$2" && pwd)" SIGNED="$3"
export DIR="$(cd "$(dirname "$0")" && pwd)" LOGS="$(mktemp -d)"
export SRC="$(cd "$DIR/../.." && pwd)"
export PACKAGES="pihole-ftl pihole-web pihole pihole-usb luci-app-pihole"

one() {
	local a="$1" t v usb engine repos install="$PACKAGES"
	read -r t v usb < <(jq -r --arg a "$a" '.[] | select(.pkg_arch == $a) | "\(.target) \(.openwrt) \(.usb)"' "$MATRIX")
	engine="$(bash "$DIR/engines.sh" of "$a")" || { echo "::error::$a has no engine"; return 1; }
	# No USB storage in this kernel: pihole-usb is offered but cannot install
	[ "$usb" = true ] || install="${PACKAGES/ pihole-usb/}"
	repos="$(bash "$DIR/openwrt-repos.sh" "$v" "$t" "$a" | tr '\n' ' ')" && [ -n "$repos" ] || return 1
	docker run --rm -e PACKAGES -e INSTALL_PACKAGES="$install" -v "$REPO/$engine:/dist:ro" -v "$SRC:/src:ro" \
		--entrypoint /bin/sh "openwrt/rootfs:x86_64-$v" \
		/src/.github/scripts/verify-packages.sh /dist /src "$a" "$SIGNED" "$repos"
}
export -f one
run() { if one "$1" > "$LOGS/$1" 2>&1; then echo "  PASS $1"; else echo "  FAIL $1"; touch "$LOGS/failed"; fi; }
export -f run

v="$(jq -r '.[0].openwrt' "$MATRIX")"
docker pull -q "openwrt/rootfs:x86_64-$v" >/dev/null
jq -r '.[].pkg_arch' "$MATRIX" | xargs -P 4 -I{} bash -c 'run {}' | tee "$LOGS/summary"
if [ -f "$LOGS/failed" ]; then
	for a in $(sed -n 's/^  FAIL //p' "$LOGS/summary"); do echo "=== $a"; tail -n 40 "$LOGS/$a"; done
	echo "If a library changed in OpenWrt, raise RECIPE in .github/scripts/fingerprint.sh to rebuild the engines."
	exit 1
fi
echo "All $(grep -c PASS "$LOGS/summary") architectures verified."
