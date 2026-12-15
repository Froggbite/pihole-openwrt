#!/bin/bash
# Install test: boot OpenWrt (procd, netifd, dnsmasq, fw4, rpcd) in a
# privileged container, then install, upgrade, use and remove Pi-hole there
# the way a router would (install-test-inner.sh does the checks).
#
#   install-test.sh IMAGE DIST SIGNED [network]
#
#   IMAGE   e.g. openwrt/rootfs:x86_64-25.12.6
#   DIST    folder with the x86_64 build (.apk files and packages.adb)
#   network run network-test-inner.sh instead: renamed and extra networks
#   SIGNED  1 when the build's index is signed with keys/pihole-openwrt.pem
#
# When the published repository already has x86_64 packages, the last
# release is installed first and then upgraded to this build.

set -u
IMAGE="$1" DIST="$(cd "$2" && pwd)" SIGNED="$3" KIND="${4:-}"
SRC="$(cd "$(dirname "$0")/../.." && pwd)"
REPO="${GITHUB_REPOSITORY:-Froggbite/pihole-openwrt}"
NAME="pihole-install-test-$$"

cleanup() { docker rm -f "$NAME" >/dev/null 2>&1; docker network rm "$NAME" >/dev/null 2>&1; }
trap cleanup EXIT
ox() { docker exec "$NAME" "$@"; }

# A Docker network of its own with fixed addresses, so OpenWrt's WAN can be
# set up statically the way a router's would (netifd owns eth0, fw4 treats
# it as the wan zone, dnsmasq gets upstream servers). The LAN is an empty
# bridge with the usual address.
SUBNET=172.31.213
NETNAME="$NAME"
NET="$(mktemp)"
cat > "$NET" <<EON
config interface 'loopback'
	option device 'lo'
	option proto 'static'
	option ipaddr '127.0.0.1'
	option netmask '255.0.0.0'

config device
	option name 'br-lan'
	option type 'bridge'
	option bridge_empty '1'

config interface 'lan'
	option device 'br-lan'
	option proto 'static'
	option ipaddr '192.168.1.1'
	option netmask '255.255.255.0'

config interface 'wan'
	option device 'eth0'
	option proto 'static'
	option ipaddr '$SUBNET.2'
	option netmask '255.255.255.0'
	option gateway '$SUBNET.1'
	list dns '9.9.9.9'
	list dns '1.1.1.1'
EON

# The container shares the kernel's log with this machine. When the log service
# here takes a message first, OpenWrt's logd waits for it forever, and so does
# everything that logs: the test hangs. A router has only the one reader
[ "${CI:-}" != true ] || sudo systemctl stop syslog.socket rsyslog

docker network create --subnet "$SUBNET.0/24" --gateway "$SUBNET.1" "$NETNAME" >/dev/null || exit 1
docker create --name "$NAME" --privileged --tmpfs /tmp:exec,mode=1777 \
	--network "$NETNAME" --ip "$SUBNET.2" \
	-v "$SRC:/src:ro" "$IMAGE" /sbin/init >/dev/null || exit 1
docker cp "$NET" "$NAME:/etc/config/network"
docker cp "$DIST" "$NAME:/repo"
docker start "$NAME" >/dev/null || exit 1

echo "Waiting for OpenWrt to boot..."
for _ in $(seq 90); do
	ox ubus call system board >/dev/null 2>&1 && ox sh -c 'pgrep dnsmasq >/dev/null' && break
	sleep 2
done
if ! ox ubus call system board >/dev/null 2>&1; then
	echo "::error::OpenWrt did not boot in the container"
	docker logs "$NAME" 2>&1 | tail -n 50
	exit 1
fi
ox sh -c '. /etc/openwrt_release; echo "Booted: $DISTRIB_DESCRIPTION ($(cat /etc/apk/arch))"'

# The installer needs the internet (OpenWrt's packages, blocklists): wait
# for it, and stop with the network state if it never comes, rather than
# reporting every later check as failed
online=0
for _ in $(seq 30); do
	ox wget -q -T 5 -O /dev/null https://downloads.openwrt.org/ 2>/dev/null && { online=1; break; }
	sleep 2
done
if [ $online -ne 1 ]; then
	echo "::error::The OpenWrt container cannot reach the internet"
	echo "--- addresses"; ox ip addr
	echo "--- routes"; ox ip route
	echo "--- DNS"; ox cat /tmp/resolv.conf.d/resolv.conf.auto
	echo "--- fetch"; ox wget -T 5 -O /dev/null https://downloads.openwrt.org/
	echo "--- logread"; ox logread | tail -n 40
	exit 1
fi
echo "Online: downloads.openwrt.org reachable"

if [ "$KIND" = network ]; then
	docker exec -e SIGNED="$SIGNED" "$NAME" sh /src/.github/scripts/network-test-inner.sh
	rc=$?
	[ $rc -eq 0 ] || ox logread | tail -n 60
	exit $rc
fi

previous=0
if curl -fsI "https://raw.githubusercontent.com/$REPO/packages/x86_64/packages.adb" >/dev/null; then
	previous=1
else
	echo "::notice::No released x86_64 packages yet: the upgrade from the last release is skipped this time"
fi

docker exec -e PREVIOUS="$previous" -e SIGNED="$SIGNED" -e REPO="$REPO" "$NAME" \
	sh /src/.github/scripts/install-test-inner.sh
rc=$?

# The system calls recorded in trace mode must all be on the x86_64 filter
# list (seccomp-trace-x86_64.json is uploaded as an artifact either way)
TRACE_OUT="$SRC/seccomp-trace-x86_64.json"
if docker cp "$NAME:/root/seccomp-trace.json" "$TRACE_OUT" >/dev/null 2>&1 && [ -s "$TRACE_OUT" ]; then
	echo; echo "== seccomp: recorded calls vs net/pihole/files/seccomp/x86_64.json"
	bash "$SRC/.github/scripts/seccomp-check.sh" "$TRACE_OUT" "$SRC/net/pihole/files/seccomp/x86_64.json" || rc=1
else
	echo "::warning::No seccomp recording came out of the install test"
fi

if [ $rc -ne 0 ]; then
	echo "--- logread (last 80 lines)"; ox logread 2>/dev/null | tail -n 80
	echo "--- listening"; ox netstat -lnp 2>/dev/null | grep -E ':(53|5353|5354|8080|8443) '
	echo "--- processes"; ox ps w 2>/dev/null | grep -E 'pihole|dnsmasq|dns-proxy' | grep -v grep
fi
exit $rc
