#!/bin/sh
# Runs every tests/*.test.sh inside an OpenWrt rootfs container (see the
# "checks" job in .github/workflows/build.yml). Exits non-zero on a failure.
# SPDX-License-Identifier: EUPL-1.2

dir="$(cd "$(dirname "$0")" && pwd)"
mkdir -p /var/lock /var/run /tmp
# Shared shell libraries of the pihole package, from this checkout
export PIHOLE_API_LIB="$dir/../net/pihole/files/api-lib.sh"
export PIHOLE_USB_LIB="$dir/../net/pihole/files/usb-lib.sh"
export PIHOLE_HW_LIB="$dir/../net/pihole/files/hw-lib.sh"
export PIHOLE_GRAVITY_JOB="$dir/../net/pihole/files/gravity-job"
status=0
for t in "$dir"/*.test.sh; do
	echo "== ${t##*/}"
	sh "$t" "$dir/.." || status=1
done
[ "$status" = 0 ] && echo "All tests passed" || echo "Some tests FAILED"
exit "$status"
