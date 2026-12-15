#!/bin/bash
# Install Pi-hole on OpenWrt x86_64 in a virtual machine with little memory,
# and measure: lowest free memory, FTL's memory, blocklist size on flash.
# A container cannot show this, it sees the memory of the whole host.
#
#   vm-test.sh VERSION RAM_MB DIST SIGNED EXPECT     EXPECT: full|small|refused
#
# Needs qemu-system-x86, KVM and ssh.

set -u
VERSION="$1" RAM="$2" DIST="$3" SIGNED="$4" EXPECT="$5"
SRC="$(cd "$(dirname "$0")/../.." && pwd)"
W="$(mktemp -d)"; PORT=$((20000 + RAM))
trap 'kill $(cat "$W/pid" 2>/dev/null) 2>/dev/null; rm -rf "$W"' EXIT
fails=0
expect() { if [ "$2" = "$3" ]; then echo "  PASS $1"; else echo "  FAIL $1: got '$2', want '$3'"; fails=$((fails + 1)); fi; }
vm() { ssh -q -p "$PORT" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 root@127.0.0.1 "$@"; }

BASE="https://downloads.openwrt.org/releases/$VERSION/targets/x86/64"
IMG="openwrt-$VERSION-x86-64-generic-ext4-combined.img.gz"
curl -fsSL --retry 3 -o "$W/img.gz" "$BASE/$IMG" && curl -fsSL --retry 3 "$BASE/sha256sums" | grep -F "*$IMG" | sed "s/\*.*/ img.gz/" > "$W/sum"
(cd "$W" && sha256sum -c sum) || { echo "::error::Could not download $IMG"; exit 1; }
gunzip -q "$W/img.gz"	# trailing padding makes gzip warn
[ -s "$W/img" ] || exit 1

# eth0: LAN 192.168.1.1 (ssh comes in here); eth1: WAN by DHCP
sudo chmod 666 /dev/kvm
qemu-system-x86_64 -enable-kvm -cpu host -smp 2 -m "$RAM" -display none -serial "file:$W/console" \
	-drive "file=$W/img,format=raw,if=virtio" -daemonize -pidfile "$W/pid" \
	-netdev "user,id=lan,net=192.168.1.0/24,dhcpstart=192.168.1.50,restrict=on,hostfwd=tcp:127.0.0.1:$PORT-192.168.1.1:22" -device virtio-net-pci,netdev=lan \
	-netdev user,id=wan -device virtio-net-pci,netdev=wan || exit 1
for _ in $(seq 60); do vm true 2>/dev/null && break; sleep 2; done
vm true || { echo "::error::The virtual machine did not start"; tail -n 40 "$W/console"; exit 1; }
for _ in $(seq 30); do vm 'wget -q -O /dev/null https://downloads.openwrt.org/' && break; sleep 2; done

echo "== ${RAM} MB virtual machine"
vm 'grep -E "MemTotal|MemAvailable" /proc/meminfo; df -h /'
tar -C "$SRC" -cf - install.sh keys net/pihole/files/hw-lib.sh | vm 'mkdir -p /root/src && tar -C /root/src -xf -'
tar -C "$DIST" -cf - . | vm 'mkdir -p /root/repo && tar -C /root/repo -xf -'
flags=""; [ "$SIGNED" = 1 ] || flags="--allow-untrusted"

# Samples once a second: free memory, FTL's memory, files in RAM
vm 'cat > /root/sample.sh; (sh /root/sample.sh </dev/null >/dev/null 2>&1 &)' <<'X'
while :; do
	echo "$(awk '/^MemAvailable/ { print $2 }' /proc/meminfo) $(awk '/^VmRSS/ { print $2 }' /proc/$(pgrep -f '^/usr/bin/pihole-FTL' | head -n 1)/status 2>/dev/null || echo 0) $(du -sk /tmp | cut -f1)" >> /tmp/samples
	sleep 1
done
X
report() { vm "awk -v n='$1' 'NR == 1 { m = \$1 } { if (\$1 < m) m = \$1; if (\$2 > f) f = \$2; if (\$3 > t) t = \$3 } END { printf \"  %-28s lowest free %d MB, FTL up to %d MB, /tmp up to %d MB\n\", n, m / 1024, f / 1024, t / 1024 }' /tmp/samples; : > /tmp/samples"; }

vm "PIHOLE_INDEX=/root/repo/packages.adb PIHOLE_KEY=/root/src/keys/pihole-openwrt.pem PIHOLE_HW_LIB=/root/src/net/pihole/files/hw-lib.sh PIHOLE_APK_FLAGS='$flags' sh /root/src/install.sh -y" > "$W/out" 2>&1
rc=$?
grep -vE '^\([0-9/ ]+\)' "$W/out" | tail -n 45

if [ "$EXPECT" = refused ]; then
	expect "the installer stops" "$rc" 1
	expect "and says why" "$(grep -c 'needs a router with' "$W/out")" 1
	expect "nothing changed" "$(vm 'ls /etc/config/pihole /etc/apk/repositories.d/pihole.list 2>/dev/null; uci -q get dhcp.@dnsmasq[0].port')" ""
else
	expect "installer" "$rc" 0
	expect "profile" "$(vm 'uci -q get pihole.main.profile')" "$EXPECT"
	report "install"
	# The first blocklist download starts 20 s after Pi-hole
	for _ in $(seq 100); do vm 'grep -q "Done" /var/log/pihole/pihole_updateGravity.log && ! pgrep -f gravity.sh >/dev/null' 2>/dev/null && break; sleep 3; done
	report "first blocklist"
	vm 'pihole -g' > "$W/gravity" 2>&1; expect "blocklist update" "$?" 0
	grep -iE 'domains|error|fail' "$W/gravity" | tail -n 5
	report "blocklist update"
	# A busy network: 3000 lookups of different names
	vm 'i=0; while [ $i -lt 3000 ]; do nslookup "host$i.example.com" 127.0.0.1 >/dev/null 2>&1 & i=$((i + 1)); [ $((i % 20)) = 0 ] && wait; done; wait; sleep 65'
	report "3000 lookups"
	expect "Pi-hole still answers" "$(vm 'nslookup pi.hole 127.0.0.1 >/dev/null && echo yes')" yes
	expect "never killed for lack of memory" "$(vm 'dmesg | grep -ciE "out of memory|oom-kill"')" 0
	expect "failsafe not needed" "$(vm 'uci -q get pihole.main.failsafe_active')" ""
	vm 'echo "  blocklist entries: $(pihole-FTL sqlite3 /etc/pihole/gravity.db "SELECT COUNT(*) FROM gravity")"; ls -l /etc/pihole | awk "{ print \"  \" \$5, \$9 }"; df -k / | tail -n 1; ls -l /tmp/pihole; /usr/libexec/pihole/detect'
fi
[ $fails -eq 0 ]
