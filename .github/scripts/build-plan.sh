#!/bin/bash
# Turn the architecture list (arch-matrix.sh JSON, on stdin) into the parts
# to build, as JSON for strategy.matrix.include: the shared packages once,
# and one engine (pihole-ftl) per group in .github/engines. Fails when an
# architecture is in no group or in two, or a group names an unknown one.
#
#   build-plan.sh OPENWRT_VERSION < matrix.json

set -u
VERSION="$1"
DIR="$(cd "$(dirname "$0")" && pwd)"
archs="$(jq -r '.[].pkg_arch' | sort)"
[ -n "$archs" ] || { echo "No architectures given" >&2; exit 1; }
grouped="$(for e in $(bash "$DIR/engines.sh" list); do bash "$DIR/engines.sh" members "$e"; done | sort)"

twice="$(uniq -d <<<"$grouped")"
[ -z "$twice" ] || { echo "In more than one engine group: $(echo $twice)" >&2; exit 1; }
missing="$(comm -23 <(echo "$archs") <(echo "$grouped"))"
[ -z "$missing" ] || { echo "In no engine group, add to .github/engines: $(echo $missing)" >&2; exit 1; }
unknown="$(comm -13 <(echo "$archs") <(echo "$grouped"))"
[ -z "$unknown" ] || { echo "In .github/engines but not built (unknown or skipped): $(echo $unknown)" >&2; exit 1; }

part() { # NAME SDK_ARCH PACKAGES
	local fp
	fp="$(bash "$DIR/fingerprint.sh" "$1" "$VERSION")" || exit 1
	jq -cn --arg n "$1" --arg s "$2-$VERSION" --arg a "$2" --arg p "$3" --arg f "$fp" \
		'{part: $n, sdk: $s, pkg_arch: $a, packages: $p, fingerprint: $f}'
}
{
	part shared x86_64 "pihole-web pihole pihole-usb luci-app-pihole" &&
	for e in $(bash "$DIR/engines.sh" list); do part "$e" "$e" pihole-ftl || exit 1; done
} | jq -cs .
