#!/bin/bash
# Install test: boot OpenWrt (procd, netifd, dnsmasq, fw4, rpcd) in a
# privileged container, then install, upgrade, use and remove Pi-hole there
# the way a router would (install-test-inner.sh does the checks).
#
#   install-test.sh IMAGE DIST SIGNED
#
#   IMAGE   e.g. openwrt/rootfs:x86_64-25.12.6
#   DIST    folder with the x86_64 build (.apk files and packages.adb)
#   SIGNED  1 when the build's index is signed with keys/pihole-openwrt.pem
#
# When the published repository already has x86_64 packages, the last
# release is installed first and then upgraded to this build.

set -u
IMAGE="$1" DIST="$(cd "$2" && pwd)" SIGNED="$3"
SRC="$(cd "$(dirname "$0")/../.." && pwd)"
REPO="${GITHUB_REPOSITORY:-Froggbite/pihole-openwrt}"
NAME="pihole-install-test-$$"

cleanup() { docker rm -f "$NAME" >/dev/null 2>&1; }
trap cleanup EXIT
ox() { docker exec "$NAME" "$@"; }

# netifd must leave eth0 (Docker's network, the way to the internet) alone:
# the LAN is an empty bridge with the usual address, and there is no WAN
NET="$(mktemp)"
cat > "$NET" <<'EOF'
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
EOF

docker create --name "$NAME" --privileged --tmpfs /tmp:exec,mode=1777 \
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

previous=0
if curl -fsI "https://raw.githubusercontent.com/$REPO/packages/x86_64/packages.adb" >/dev/null; then
	previous=1
else
	echo "::notice::No released x86_64 packages yet: the upgrade from the last release is skipped this time"
fi

docker exec -e PREVIOUS="$previous" -e SIGNED="$SIGNED" -e REPO="$REPO" "$NAME" \
	sh /src/.github/scripts/install-test-inner.sh
rc=$?
if [ $rc -ne 0 ]; then
	echo "--- logread (last 80 lines)"; ox logread 2>/dev/null | tail -n 80
	echo "--- listening"; ox netstat -lnp 2>/dev/null | grep -E ':(53|5353|5354|8080|8443) '
	echo "--- processes"; ox ps w 2>/dev/null | grep -E 'pihole|dnsmasq|dns-proxy' | grep -v grep
fi
exit $rc
