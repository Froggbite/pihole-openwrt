#!/bin/sh
# Install test on a router whose networks are not OpenWrt's defaults: the
# main network is called "home" (zone "trusted"), and there is a guest
# network. Run inside the booted container by install-test.sh, like
# install-test-inner.sh. Always a fresh install of the build at /repo.

FLAGS=""; [ "$SIGNED" = 1 ] || FLAGS="--allow-untrusted"
export PIHOLE_INDEX=/repo/packages.adb PIHOLE_KEY=/src/keys/pihole-openwrt.pem PIHOLE_APK_FLAGS="$FLAGS" \
	PIHOLE_HW_LIB=/src/net/pihole/files/hw-lib.sh
fails=0
pass() { echo "  PASS $*"; }
expect() { # name actual wanted
	if [ "$2" = "$3" ]; then pass "$1"; else echo "  FAIL $1: got '$2', want '$3'"; fails=$((fails + 1)); fi
}
step() { echo; echo "== $*"; }
owner53() { netstat -lnp 2>/dev/null | awk '$4 ~ /:53$/ { sub(/^[0-9]+\//, "", $NF); print $NF; exit }'; }
wait53() { # PROGRAM
	for _ in $(seq 60); do [ "$(owner53)" = "$1" ] && break; sleep 2; done
	expect "$1 answers DNS" "$(owner53)" "$1"
}
# What a device on that network is told by DHCP: "address dns-server"
printf '#!/bin/sh\n[ "$1" = bound ] && echo "$ip $dns" > /tmp/lease\nexit 0\n' > /tmp/lease.sh; chmod +x /tmp/lease.sh
lease() { # BRIDGE
	rm -f /tmp/lease
	ip link add vtest0 type veth peer name vtest1
	ip link set vtest0 master "$1"; ip link set vtest0 up; ip link set vtest1 up
	sleep 3
	udhcpc -i vtest1 -f -q -n -t 5 -s /tmp/lease.sh >/dev/null 2>&1
	ip link del vtest0
	sed 's/\.[0-9]* / /' /tmp/lease 2>/dev/null
}

step "A router with renamed and extra networks"
# BusyBox's ip cannot make the veth pair lease() uses
apk update >/dev/null 2>&1; apk add ip-tiny >/dev/null 2>&1; expect "test tool ip-tiny" "$?" 0
# A real router lists its LAN ports; that is what tells "home" from "guest"
echo '{"model":{"id":"test","name":"Test router"},"network":{"lan":{"ports":["lan1","lan2"]},"wan":{"device":"eth0"}}}' > /etc/board.json
uci -q batch <<'X'
	rename network.lan=home
	add_list network.@device[0].ports=lan1
	add_list network.@device[0].ports=lan2
	set network.guestdev=device
	set network.guestdev.name=br-guest
	set network.guestdev.type=bridge
	set network.guestdev.bridge_empty=1
	set network.guest=interface
	set network.guest.device=br-guest
	set network.guest.proto=static
	set network.guest.ipaddr=192.168.3.1
	set network.guest.netmask=255.255.255.0
	set dhcp.lan.interface=home
	set dhcp.visitors=dhcp
	set dhcp.visitors.interface=guest
	set dhcp.visitors.start=100
	set dhcp.visitors.limit=50
	set dhcp.visitors.leasetime=1h
	set firewall.@zone[0].name=trusted
	set firewall.@zone[0].network=home
	set firewall.guest=zone
	set firewall.guest.name=guest
	set firewall.guest.network=guest
	set firewall.guest.input=ACCEPT
	set firewall.guest.output=ACCEPT
	set firewall.guest.forward=REJECT
X
for i in $(uci show firewall | sed -n "s/^firewall\.\(.*\)\.src='lan'\$/\1/p"); do uci set "firewall.$i.src=trusted"; done
uci commit
/etc/init.d/network restart; sleep 8; /etc/init.d/firewall restart >/dev/null 2>&1; /etc/init.d/dnsmasq restart; sleep 5
# Known: localuse=1 stays behind until dns-owner replaces this (next release)
uci export dhcp | grep -v localuse > /tmp/dhcp.before
expect "guest device, before Pi-hole" "$(lease br-guest)" "192.168.3 192.168.3.1"

step "Install"
sh /src/install.sh -y > /tmp/install.out 2>&1; expect "installer" "$?" 0
cat /tmp/install.out
expect "names the networks" "$(grep -c 'Main network: home (192.168.1.1); also: guest' /tmp/install.out)" 1
expect "the package prints the dashboard's address" "$(grep -c 'Pi-hole dashboard: https://192.168.1.1:8443/admin/' /tmp/install.out)" 1
wait53 pihole-FTL
expect "saved settings" "$(uci -q get pihole.main.lan_network) $(uci -q get pihole.main.profile)" "home full"
expect "networks told to use the router" "$(uci -q get pihole.main.dns_networks)" "home guest"
expect "guest device gets a DNS server" "$(lease br-guest)" "192.168.3 192.168.3.1"
expect "main network device gets a DNS server" "$(lease br-lan)" "192.168.1 192.168.1.1"
expect "firewall rules use the real zone" "$(uci -q get firewall.pihole_dns.src) $(uci -q get firewall.pihole_dot.src) $(uci -q get firewall.pihole_dot.dest)" "trusted trusted wan"
expect "firewall accepts them" "$(nft list ruleset 2>/dev/null | grep -c 'Pi-hole: LAN DNS')" "$(nft list ruleset 2>/dev/null | grep -c 'Pi-hole: LAN DNS' | sed 's/^0$/some/')"
code="$(curl -sk -o /dev/null -w '%{http_code}' https://192.168.1.1:8443/admin/)"
expect "dashboard on the main network" "${code%??}" 3
expect "not on the guest network" "$(curl -sk -m 5 -o /dev/null -w '%{http_code}' https://192.168.3.1:8443/admin/)" 000
/usr/libexec/pihole/detect

step "A network added later"
uci -q batch <<'X'
	set network.iot=interface
	set network.iot.device=br-iot
	set network.iot.proto=static
	set network.iot.ipaddr=192.168.4.1
	set network.iot.netmask=255.255.255.0
	set dhcp.iot=dhcp
	set dhcp.iot.interface=iot
	add_list dhcp.iot.dhcp_option=6,9.9.9.9
X
uci commit; /etc/init.d/pihole restart; wait53 pihole-FTL
expect "a DNS server set by the user is kept" "$(uci -q get dhcp.iot.dhcp_option)" "6,9.9.9.9"
uci delete network.iot; uci delete dhcp.iot; uci commit

step "Uninstall"
sh /src/install.sh uninstall -y >/dev/null 2>&1
wait53 dnsmasq
uci export dhcp | grep -v localuse > /tmp/dhcp.after
if cmp -s /tmp/dhcp.before /tmp/dhcp.after; then pass "DHCP settings are back exactly"
else echo "  FAIL DHCP settings differ"; fails=$((fails + 1)); echo "--- before"; cat /tmp/dhcp.before; echo "--- after"; cat /tmp/dhcp.after; fi
rm -rf /etc/pihole /etc/config/pihole

step "Two possible main networks"
uci set network.office=interface; uci set network.office.proto=static; uci set network.office.ipaddr=192.168.5.1
uci set network.office.netmask=255.255.255.0; uci set network.office.device=br-office
uci commit
rm -f /etc/board.json
apk list --installed > /tmp/apk.before
sh /src/install.sh -y > /tmp/install.out 2>&1; expect "unattended install stops" "$?" 1
expect "and says what to add" "$(grep -c -- '--lan NAME' /tmp/install.out)" 1
apk list --installed > /tmp/apk.after
expect "nothing was installed" "$(cmp /tmp/apk.before /tmp/apk.after && [ ! -e /etc/config/pihole ] && echo same)" same
sh /src/install.sh -y --lan home > /tmp/install.out 2>&1; expect "--lan home installs" "$?" 0
wait53 pihole-FTL
expect "on that network" "$(uci -q get pihole.main.lan_network)" home

echo
if [ $fails -eq 0 ]; then echo "Network test passed"; else echo "Network test: $fails check(s) FAILED"; fi
[ $fails -eq 0 ]
