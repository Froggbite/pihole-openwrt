#!/bin/bash
# Install Pi-hole on a small MIPS router (OpenWrt's "malta" machine, emulated
# by QEMU) with little memory, and measure: lowest free memory, FTL's memory,
# blocklist size on flash. Same CPU family and engine as a Linksys EA6350 v4.
# A container cannot show this, it sees the memory of the whole host; an
# x86_64 machine needs far more memory for OpenWrt itself.
#
#   vm-test.sh VERSION RAM_MB DIST SIGNED EXPECT     EXPECT: full|small|refused
#
# Needs qemu-system-mips, e2fsprogs, dig and ssh.

set -u
VERSION="$1" RAM="$2" DIST="$3" SIGNED="$4" EXPECT="$5"
SRC="$(cd "$(dirname "$0")/../.." && pwd)"
W="$(mktemp -d)"; PORT=$((20000 + RAM)); DNSPORT=$((21000 + RAM))
trap 'kill $(cat "$W/pid" 2>/dev/null) 2>/dev/null; rm -rf "$W"' EXIT
fails=0
expect() { if [ "$2" = "$3" ]; then echo "  PASS $1"; else echo "  FAIL $1: got '$2', want '$3'"; fails=$((fails + 1)); fi; }
vm() { ssh -q -p "$PORT" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=20 root@127.0.0.1 "$@"; }

BASE="https://downloads.openwrt.org/releases/$VERSION/targets/malta/le"
curl -fsSL --retry 3 "$BASE/sha256sums" > "$W/sums"
for f in vmlinux.elf rootfs-ext4.img.gz; do
	n="openwrt-$VERSION-malta-le-$f"
	curl -fsSL --retry 3 -o "$W/$n" "$BASE/$n" && (cd "$W" && grep -F "*$n" sums | sha256sum -c -) || { echo "::error::Could not download $n"; exit 1; }
done
KERNEL="$W/openwrt-$VERSION-malta-le-vmlinux.elf"
gunzip -qc "$W/openwrt-$VERSION-malta-le-rootfs-ext4.img.gz" > "$W/img"
truncate -s 128M "$W/img"; e2fsck -fy "$W/img" >/dev/null; resize2fs "$W/img" >/dev/null 2>&1

# eth0: LAN 192.168.1.1 (ssh and test lookups come in here); eth1: WAN by DHCP
qemu-system-mipsel -M malta -m "$RAM" -display none -serial "file:$W/console" -no-reboot \
	-kernel "$KERNEL" -append "root=/dev/sda rootfstype=ext4 rootwait console=ttyS0" \
	-drive "file=$W/img,format=raw,if=ide" -daemonize -pidfile "$W/pid" \
	-netdev "user,id=lan,net=192.168.1.0/24,dhcpstart=192.168.1.50,hostfwd=tcp:127.0.0.1:$PORT-192.168.1.1:22,hostfwd=udp:127.0.0.1:$DNSPORT-192.168.1.1:53" -device pcnet,netdev=lan \
	-netdev user,id=wan -device pcnet,netdev=wan || exit 1
for _ in $(seq 60); do vm true 2>/dev/null && break; sleep 5; done
vm true || { echo "::error::The virtual machine did not start"; tail -n 60 "$W/console"; exit 1; }
# This machine's OpenWrt sets up no internet port by itself
vm 'uci set network.wan=interface; uci set network.wan.device=eth1; uci set network.wan.proto=dhcp; uci commit network; /etc/init.d/network reload' >/dev/null 2>&1
online=0
for _ in $(seq 24); do vm 'wget -q -O /dev/null https://downloads.openwrt.org/' 2>/dev/null && { online=1; break; }; sleep 5; done
[ $online = 1 ] || { echo "::error::The virtual machine has no internet"; vm 'ip addr; ip route; logread | tail -n 40'; exit 1; }

echo "== ${RAM} MB virtual machine"
vm 'grep -E "MemTotal|MemAvailable" /proc/meminfo; df -h /'
tar -C "$SRC" -cf - install.sh keys net/pihole/files/hw-lib.sh | vm 'mkdir -p /root/src && tar -C /root/src -xf -'
tar -C "$DIST" -cf - . | vm 'mkdir -p /root/repo && tar -C /root/repo -xf -'
flags=""; [ "$SIGNED" = 1 ] || flags="--allow-untrusted"

# Samples every 2 seconds: free memory, FTL's memory, files in RAM
vm 'cat > /root/sample.sh; (sh /root/sample.sh </dev/null >/dev/null 2>&1 &)' <<'X'
while :; do
	echo "$(awk '/^MemAvailable/ { print $2 }' /proc/meminfo) $(awk '/^VmRSS/ { print $2 }' /proc/$(pgrep -f '^/usr/bin/pihole-FTL' | head -n 1)/status 2>/dev/null || echo 0) $(du -sk /tmp | cut -f1)" >> /tmp/samples
	sleep 2
done
X
report() { vm "awk -v n='$1' 'NR == 1 { m = \$1 } { if (\$1 < m) m = \$1; if (\$2 > f) f = \$2; if (\$3 > t) t = \$3 } END { printf \"  %-28s lowest free %d MB, FTL up to %d MB, /tmp up to %d MB\n\", n, m / 1024, f / 1024, t / 1024 }' /tmp/samples; : > /tmp/samples"; }

sleep 30; report "OpenWrt alone"
run_installer() { # OPTIONS
	vm "PIHOLE_INDEX=/root/repo/packages.adb PIHOLE_KEY=/root/src/keys/pihole-openwrt.pem PIHOLE_HW_LIB=/root/src/net/pihole/files/hw-lib.sh PIHOLE_APK_FLAGS='$flags' sh /root/src/install.sh $*" > "$W/out" 2>&1
	rc=$?
	grep -vE '^\([0-9/ ]+\)' "$W/out" | tail -n 45
}
expect_stop() { # MESSAGE
	expect "the installer stops" "$rc" 1
	expect "and says why" "$(grep -c -- "$1" "$W/out")" 1
	expect "nothing changed" "$(vm 'ls /etc/config/pihole /etc/apk/repositories.d/pihole.list 2>/dev/null; uci -q get dhcp.@dnsmasq[0].port')" ""
}

run_installer -y
if [ "$EXPECT" = refused ]; then
	expect_stop 'needs a router with'
else
	# Little memory: only when that was chosen on purpose
	[ "$EXPECT" = full ] || { expect_stop 'add --low-memory'; run_installer -y --low-memory; }
	expect "installer" "$rc" 0
	[ "$rc" = 0 ] || exit 1
	expect "profile" "$(vm 'uci -q get pihole.main.profile')" "$EXPECT"
	report "install"
	# The first blocklist download starts 20 s after Pi-hole
	for _ in $(seq 200); do vm 'grep -q "Done" /var/log/pihole/pihole_updateGravity.log && ! pgrep -f gravity.sh >/dev/null' 2>/dev/null && break; sleep 3; done
	report "first blocklist"
	vm 'pihole -g' > "$W/gravity" 2>&1; expect "blocklist update" "$?" 0
	grep -iE 'domains|error|fail' "$W/gravity" | tail -n 5
	report "blocklist update"
	# A busy network: 900 lookups of different names from another device (Pi-hole
	# refuses more than 1000 a minute from one). Counted, so that a load that
	# never arrived does not look like a pass
	seq 900 | sed "s|.*|host&.example.com|" | timeout 300 xargs -P 10 -n 30 dig @127.0.0.1 -p "$DNSPORT" +tries=1 +time=3 +noall +comments > "$W/dig" 2>/dev/null; sleep 65
	answered="$(grep -c 'status: ' "$W/dig")"
	report "$answered of 900 lookups"
	expect "most lookups answered" "$([ "$answered" -ge 450 ] && echo yes)" yes
	expect "Pi-hole still answers" "$(vm 'nslookup pi.hole 127.0.0.1 >/dev/null && echo yes')" yes
	expect "never killed for lack of memory" "$(vm 'dmesg | grep -ciE "out of memory|oom-kill"')" 0
	vm "dmesg | grep -A45 invoked.oom-killer | head -n 60"
	expect "failsafe not needed" "$(vm 'uci -q get pihole.main.failsafe_active')" ""
	vm 'echo "  blocklist entries: $(pihole-FTL sqlite3 /etc/pihole/gravity.db "SELECT COUNT(*) FROM gravity")"; ls -l /etc/pihole | awk "{ print \"  \" \$5, \$9 }"; df -k / | tail -n 1; ls -l /tmp/pihole; /usr/libexec/pihole/detect'
fi
[ $fails -eq 0 ]
