#!/bin/sh
# Hardware and network detection (hw-lib.sh, detect) on made-up routers,
# with the container's real uci, jshn and jsonfilter.
# SPDX-License-Identifier: EUPL-1.2

REPO="$1"
F=/tmp/hwtest
fails=0
pass() { echo "  PASS $1"; }
expect() { # name actual wanted
	if [ "$2" = "$3" ]; then pass "$1"; else echo "  FAIL $1: got '$2', want '$3'"; fails=$((fails + 1)); fi
}

rm -rf "$F"; mkdir -p "$F/bin" "$F/sysinfo" "$F/proc/self/ns" "$F/proc/sys/net/ipv6" "$F/root/etc/init.d" \
	"$F/root/etc/apk" "$F/root/www/luci-static" "$F/sys/block/sda" "$F/sys/bus/usb/devices/usb1" "$F/dev/usb1/1-1/0:0:0:0"
export PIHOLE_HW_LIB="$REPO/net/pihole/files/hw-lib.sh" PIHOLE_MEMINFO="$F/meminfo" PIHOLE_SYSINFO="$F/sysinfo" \
	PIHOLE_BOARD_JSON="$F/board.json" PIHOLE_SYS="$F/sys" PIHOLE_PROC="$F/proc" PIHOLE_ROOT="$F/root" PIHOLE_FACTS="$F/hardware.json"
PATH="$F/bin:$PATH"; export PATH
printf '#!/bin/sh\necho "Filesystem 1024-blocks Used Available"\necho "overlay 100 1 $(cat /tmp/hwtest/flash_kb) 1%% /"\n' > "$F/bin/df"
printf '#!/bin/sh\n' > "$F/root/etc/init.d/firewall"
chmod +x "$F/bin/df" "$F/root/etc/init.d/firewall"
echo "Linksys EA6350 v4" > "$F/sysinfo/model"; echo "linksys,ea6350-v4" > "$F/sysinfo/board_name"
echo mipsel_24kc > "$F/root/etc/apk/arch"
: > "$F/proc/self/ns/mnt"; echo "Seccomp:	0" > "$F/proc/self/status"
ln -s "$F/dev/usb1/1-1/0:0:0:0" "$F/sys/block/sda/device"
echo "SanDisk " > "$F/dev/usb1/1-1/0:0:0:0/vendor"; echo "Ultra   " > "$F/dev/usb1/1-1/0:0:0:0/model"
echo 62500000 > "$F/sys/block/sda/size"
echo '{"network":{"lan":{"ports":["lan1","lan2"],"protocol":"static"},"wan":{"device":"wan"}}}' > "$F/board.json"

ram() { echo "MemTotal: $(($1 * 1024)) kB" > "$F/meminfo"; }
flash() { echo $(($1 * 1024)) > "$F/flash_kb"; }
net() { # NAME PROTO IP DEVICE
	uci -q batch <<-X
		set network.$1=interface
		set network.$1.proto=$2
		set network.$1.device=$4
	X
	[ -z "$3" ] || uci add_list "network.$1.ipaddr=$3"
}
dhcp() { uci -q batch <<-X
		set dhcp.$1=dhcp
		set dhcp.$1.interface=$2
	X
}
zone() { # NAME NETWORK MASQ
	uci add firewall zone >/dev/null; uci set firewall.@zone[-1].name="$1"
	uci add_list firewall.@zone[-1].network="$2"; [ -z "$3" ] || uci set firewall.@zone[-1].masq=1
}
fresh() {
	local c
	for c in network dhcp firewall pihole; do uci -q revert $c; : > /etc/config/$c; done
	net loopback static 127.0.0.1/8 lo
	net wan dhcp "" wan; zone wan wan 1
	ram 121; flash 20
}
lib() { ( . "$PIHOLE_HW_LIB"; "$@" ); }
detect() { sh "$REPO/net/pihole/files/detect" "$@"; }

echo "-- memory, flash, features"
fresh
for t in "250 full" "121 full" "100 full" "99 small" "57 small" "48 small"; do
	set -- $t; ram "$1"
	expect "$1 MB RAM" "$(lib hw_profile) $(lib hw_unsupported)" "$2 "
done
ram 29; expect "32 MB router is refused" "$(lib hw_unsupported)" "only 29 MB RAM; Pi-hole needs a router with 64 MB or more"
ram 51; expect "64 MB: memory is tight" "$(lib hw_low_memory | grep -c '51 MB RAM')" 1
ram 115; expect "128 MB: it is not" "$(lib hw_low_memory)" ""
ram 121; flash 4; expect "little flash: small" "$(lib hw_profile)" small
mkdir -p "$F/root/etc/pihole"; echo x > "$F/root/etc/pihole/gravity.db"
expect "little flash left by an existing blocklist: full" "$(lib hw_profile)" full
rm -r "$F/root/etc/pihole"; flash 20
rm "$F/proc/self/ns/mnt"
expect "no isolation is refused" "$(lib hw_unsupported | grep -c namespaces)" 1
: > "$F/proc/self/ns/mnt"
expect "USB drive" "$(lib hw_usb_drives)" "sda|SanDisk Ultra|32 GB"
mv "$F/root/etc/init.d/firewall" "$F/fw"; expect "no firewall" "$(lib hw_has_firewall && echo yes || echo no)" no; mv "$F/fw" "$F/root/etc/init.d/firewall"
expect "firewall" "$(lib hw_has_firewall && echo yes || echo no)" yes

echo "-- main network"
fresh; net lan static 192.168.1.1/24 br-lan; dhcp lan lan; zone lan lan
net guest static 192.168.3.1/24 br-guest; dhcp guest guest; zone guest guest
expect "the usual lan" "$(lib hw_main_network) $(lib hw_net_ip lan) $(lib hw_net_zone lan)" "lan 192.168.1.1 lan"
expect "guest is another network" "$(lib hw_other_networks lan)" guest
uci add_list network.lan.ipaddr=10.0.0.1/8
expect "several addresses: the first" "$(lib hw_net_ip lan)" 192.168.1.1

fresh; net home static 10.1.1.1/24 br-home; dhcp lan home; zone trusted home
expect "renamed LAN, DHCP section with another name" "$(lib hw_main_network) $(lib hw_dhcp_section home) $(lib hw_net_zone home)" "home lan trusted"
expect "internet zone" "$(lib hw_wan_zone)" wan

fresh; net lan dhcp "" br-lan
expect "access point: lan gets its address by DHCP" "$(lib hw_main_network)" lan

fresh; net home static 10.1.1.1/24 br-home; dhcp home home; net office static 10.2.1.1/24 br-office; dhcp office office
expect "two possible: not clear" "$(lib hw_main_network || echo unclear)" unclear
expect "both are offered" "$(echo $(lib hw_lan_candidates))" "home office"
uci -q batch <<-X
	set network.dev1=device
	set network.dev1.name=br-office
	add_list network.dev1.ports=lan1
X
expect "the one on the LAN ports" "$(lib hw_main_network)" office
uci set pihole.main=pihole; uci set pihole.main.lan_network=home
expect "chosen by the user" "$(lib hw_main_network)" home
uci set pihole.main.lan_network=gone
expect "chosen network no longer exists" "$(lib hw_main_network)" office

fresh; net isp static 203.0.113.2/24 wan2; dhcp isp isp; zone outside isp 1
expect "the internet side is never the LAN" "$(lib hw_main_network || echo unclear)" unclear
fresh; net home static 10.1.1.1/24 br-home; dhcp home home; uci set dhcp.home.ignore=1
expect "DHCP switched off does not count" "$(lib hw_lan_candidates)" ""

echo "-- detect"
fresh; net lan static 192.168.1.1/24 br-lan; dhcp lan lan; zone lan lan
uci commit; detect apply > "$F/out"
expect "missing settings filled in" "$(uci -q get pihole.main.profile) $(uci -q get pihole.main.lan_network) $(uci -q get pihole.main.query_db_days)" "full lan 1"
expect "facts saved" "$(jsonfilter -i "$F/hardware.json" -e '@.model' -e '@.ram_mb' -e '@.main_network' -e '@.features.isolation' | tr '\n' '|')" "Linksys EA6350 v4|121|lan|true|"
expect "summary names the router" "$(sed -n '1p' "$F/out")" "Router:         Linksys EA6350 v4 (mipsel_24kc)"
uci set pihole.main.query_db_days=7; uci set pihole.main.profile=small; uci commit
ram 250; detect apply >/dev/null
expect "existing settings are kept" "$(uci -q get pihole.main.profile) $(uci -q get pihole.main.query_db_days)" "small 7"
detect apply --again >/dev/null
expect "--again replaces them" "$(uci -q get pihole.main.profile) $(uci -q get pihole.main.query_db_days)" "full 1"
before="$(md5sum < /etc/config/pihole)"; ram 57; detect > "$F/out"
expect "plain detect changes no setting" "$(md5sum < /etc/config/pihole)" "$before"

[ "$fails" = 0 ]
