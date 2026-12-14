#!/bin/bash
# Print the build matrix: one entry for each package architecture that
# OpenWrt VERSION has, with a target that uses it (for its kernel-module
# repository), as JSON for strategy.matrix.include. A target's architecture
# is read from its packages/index.json (profiles.json is missing for some).
#
#   arch-matrix.sh VERSION [SKIP_FILE]
#
# The list is read from the download server, so a new OpenWrt architecture
# is built without editing this file. SKIP_FILE (default .github/arch-skip)
# lists architectures that are left out, one per line: "<arch> <reason>".
# Skipped ones are reported on stderr. BASE overrides the download server
# (tests use a local copy).

set -u
VERSION="$1"
SKIP_FILE="${2:-.github/arch-skip}"
BASE="${BASE:-https://downloads.openwrt.org/releases/$VERSION}"
# The target to use where several share an architecture: the one tested on
# a real router, and the one the install test runs on
PREFER="mipsel_24kc=ramips/mt7621 x86_64=x86/64"

get() { curl -fsSL --retry 3 --retry-delay 2 "$1"; }
# Folder names of a directory listing
dirs() { get "$1/" | grep -oE 'href="[A-Za-z0-9_.+-]+/"' | sed 's/^href="//; s/\/"$//' | grep -v '^\.\.$'; }

archs="$(dirs "$BASE/packages")" || { echo "Could not list $BASE/packages/" >&2; exit 1; }
[ -n "$archs" ] || { echo "No architectures under $BASE/packages/" >&2; exit 1; }

# arch -> the targets using it (sorted, so the result is stable)
declare -A targets
for t in $(dirs "$BASE/targets" | sort); do
	for s in $(dirs "$BASE/targets/$t" | sort); do
		a="$(get "$BASE/targets/$t/$s/packages/index.json" 2>/dev/null | jq -r ".architecture // empty" 2>/dev/null)"
		[ -n "$a" ] && targets[$a]="${targets[$a]:-} $t/$s"
	done
done

# Whether a target's kernel has USB storage (pihole-usb needs kmod-usb-storage)
has_usb() {
	local k
	k="$(dirs "$BASE/targets/$1/kmods" 2>/dev/null | head -n 1)"
	[ -n "$k" ] && get "$BASE/targets/$1/kmods/$k/index.json" 2>/dev/null |
		jq -e '.packages | has("kmod-usb-storage")' >/dev/null 2>&1
}

# arch -> target: the preferred one, else the first with USB storage, else the first
declare -A target usb
for a in "${!targets[@]}"; do
	for t in ${targets[$a]}; do
		if has_usb "$t"; then target[$a]="$t"; usb[$a]=true; break; fi
	done
	[ -n "${target[$a]:-}" ] || { set -- ${targets[$a]}; target[$a]="$1"; usb[$a]=false; }
done
for p in $PREFER; do a="${p%%=*}" t="${p#*=}"; target[$a]="$t"; usb[$a]=$(has_usb "$t" && echo true || echo false); done

skipped() { [ -f "$SKIP_FILE" ] && grep -v '^\s*#' "$SKIP_FILE" | awk -v a="$1" '$1 == a { found = 1 } END { exit !found }'; }

entries=""
for a in $archs; do
	if skipped "$a"; then
		echo "Skipped: $a ($(awk -v a="$a" '$1 == a { $1 = ""; sub(/^ /, ""); print }' "$SKIP_FILE"))" >&2
		continue
	fi
	[ -n "${target[$a]:-}" ] || { echo "No target uses $a" >&2; exit 1; }
	entries="$entries$(jq -cn --arg a "$a" --arg v "$VERSION" --arg t "${target[$a]}" --argjson u "${usb[$a]}" \
		'{arch: "\($a)-\($v)", pkg_arch: $a, openwrt: $v, target: $t, usb: $u}')"$'\n'
done
printf '%s' "$entries" | jq -cs .
