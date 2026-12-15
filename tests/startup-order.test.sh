#!/bin/sh
# Exercise the real start_service code in an OpenWrt guest, with process and
# takeover adapters recording calls instead of changing the guest's DNS.
# SPDX-License-Identifier: EUPL-1.2
set -eu

repo="$1"
case_dir=$(mktemp -d)
export CASE_DIR="$case_dir"
export PIHOLE_HW_LIB="$repo/net/pihole/files/hw-lib.sh"
export PIHOLE_USB_LIB="$repo/net/pihole/files/usb-lib.sh"
export PIHOLE_MEMINFO="$case_dir/meminfo"
mkdir -p /usr/libexec/pihole
trap 'rm -rf "$case_dir"; rm -f /usr/libexec/pihole/dns-owner' EXIT
printf "config pihole 'main'\n\toption enabled '1'\n" > /etc/config/pihole
cat > /usr/libexec/pihole/dns-owner <<'EOF'
#!/bin/sh
echo "$1" >> "$CASE_DIR/calls"
exit 3
EOF
chmod +x /usr/libexec/pihole/dns-owner

set +u
. /lib/functions.sh
. "$repo/net/pihole/files/pihole.init"
in_background() { echo "$1" >> "$case_dir/calls"; }
logger() { :; }
pgrep() { [ "$*" = '-x apk' ]; }

PROG=/bin/true
echo 'MemTotal: 64000 kB' > "$PIHOLE_MEMINFO"
start_service
[ "$(cat "$case_dir/calls")" = start_after_apk ]
echo 'STARTUP PASS low-memory APK wait happens before taking port 53'

echo 'MemTotal: 256000 kB' > "$PIHOLE_MEMINFO"
: > "$case_dir/calls"
PROG=/bin/false
if start_service; then exit 1; fi
[ ! -s "$case_dir/calls" ]
echo 'STARTUP PASS unavailable FTL never requests port 53'

PROG=/bin/true
start_service || exit 1
[ "$(cat "$case_dir/calls")" = take ]
echo 'STARTUP PASS working FTL reaches takeover'
