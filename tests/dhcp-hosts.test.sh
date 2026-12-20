#!/bin/sh
# DHCP lease events and startup rebuilds on the disposable OpenWrt rootfs.
# SPDX-License-Identifier: EUPL-1.2

set -eu
tool="$1/net/pihole/files/dhcp-hosts"
hosts=/tmp/hosts/pihole-dhcp
trap 'rm -f /tmp/dhcp.leases "$hosts"' EXIT

printf "config dnsmasq\n\toption domain 'lan'\n" > /etc/config/dhcp
cat >/tmp/dhcp.leases <<'EOF'
100 aa:bb:cc:dd:ee:01 192.168.1.10 laptop client-id
100 aa:bb:cc:dd:ee:02 192.168.1.11 * client-id
100 aa:bb:cc:dd:ee:03 192.168.1.12 bad.name client-id
EOF
sh "$tool" rebuild
[ "$(cat "$hosts")" = '192.168.1.10 laptop laptop.lan' ]
inode="$(ls -i "$hosts" | awk '{print $1}')"
sh "$tool" rebuild
[ "$(ls -i "$hosts" | awk '{print $1}')" = "$inode" ]
chmod 600 "$hosts"
sh "$tool" rebuild
ls -l "$hosts" | grep -q '^-rw-r--r--'
echo '  PASS identical rebuild leaves the file in place and repairs its permissions'

sh "$tool" update 192.168.1.10 office
[ "$(cat "$hosts")" = '192.168.1.10 office office.lan' ]
sh "$tool" update 192.168.1.10 '*'
[ ! -s "$hosts" ]

pids=
for i in $(seq 1 64); do
	sh "$tool" add "192.168.2.$i" "client-$i" &
	pids="$pids $!"
done
for pid in $pids; do wait "$pid"; done
[ "$(awk '{print $1}' "$hosts" | sort -u | wc -l)" -eq 64 ]
[ "$(wc -l < "$hosts")" -eq 64 ]
inode="$(ls -i "$hosts" | awk '{print $1}')"
sh "$tool" update 192.168.2.2 client-2
[ "$(ls -i "$hosts" | awk '{print $1}')" = "$inode" ]
echo '  PASS unchanged lease leaves the DNS hosts file in place'
sh "$tool" remove 192.168.2.1
[ "$(wc -l < "$hosts")" -eq 63 ]
! grep -q '^192\.168\.2\.1 ' "$hosts"
echo '  PASS rebuild, rename, invalid name, concurrent adds and removal'
