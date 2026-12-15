# Pi-hole hardware and network detection. Sourced by the installer (which
# downloads it before any package is there), the detect command, the service
# and the LuCI backend. It only reads; nothing here changes a setting.
# SPDX-License-Identifier: EUPL-1.2
#
# Everything is measured, not looked up by router model, so unknown models
# work too. Networks are read from uci, not from running interfaces: the
# service also needs them at boot, before the network is up.

HW_MEMINFO="${PIHOLE_MEMINFO:-/proc/meminfo}"
HW_SYSINFO="${PIHOLE_SYSINFO:-/tmp/sysinfo}"
HW_BOARD_JSON="${PIHOLE_BOARD_JSON:-/etc/board.json}"
HW_SYS="${PIHOLE_SYS:-/sys}"
HW_PROC="${PIHOLE_PROC:-/proc}"
HW_ROOT="${PIHOLE_ROOT:-}"	# in front of fixed paths; tests only

# RAM limits in MB, as the kernel reports it: a 128 MB router has about 120
HW_FULL_RAM=100
HW_MIN_RAM=48
# Free flash in MB that the full blocklist needs once the packages are in
HW_FULL_FLASH=12

# --- router, memory, storage --------------------------------------------------

hw_model() {
	local m
	m="$(cat "$HW_SYSINFO/model" 2>/dev/null)"
	echo "${m:-Unknown router}"
}
hw_board() { cat "$HW_SYSINFO/board_name" 2>/dev/null; }
hw_arch() { head -n 1 "$HW_ROOT/etc/apk/arch" 2>/dev/null; }
hw_ram_mb() { awk '/^MemTotal:/ { print int($2 / 1024) }' "$HW_MEMINFO"; }
# Free space for /etc/pihole: the overlay, or whatever / is without one
hw_flash_mb() { df -Pk "$HW_ROOT/etc" 2>/dev/null | awk 'NR == 2 { print int($4 / 1024) }'; }

# "sda|SanDisk Ultra|32 GB" for each USB drive
hw_usb_drives() {
	local d dev
	for d in "$HW_SYS"/block/sd*; do
		[ -e "$d/device" ] || continue
		dev="$(readlink -f "$d/device")"
		case "$dev" in */usb[0-9]*) ;; *) continue ;; esac
		echo "${d##*/}|$(cat "$dev/vendor" "$dev/model" 2>/dev/null | tr -s ' \n' ' ' | sed 's/ $//')|$(awk '{ g = $1 / 1953125; if (g >= 1) printf "%d GB", g + 0.5; else printf "%d MB", $1 / 1953.125 }' "$d/size")"
	done
}

# --- firmware features ----------------------------------------------------------

# Private mount namespaces: without them there is no jail for Pi-hole. Left
# out of OpenWrt's firmware for routers with very little flash.
hw_has_isolation() { [ -e "$HW_PROC/self/ns/mnt" ]; }
hw_has_seccomp() { grep -q '^Seccomp:' "$HW_PROC/self/status" 2>/dev/null; }
hw_has_ipv6() { [ -d "$HW_PROC/sys/net/ipv6" ]; }
hw_has_firewall() { [ -x "$HW_ROOT/etc/init.d/firewall" ] && uci -q get firewall.@zone[0] >/dev/null; }
hw_has_luci() { [ -d "$HW_ROOT/www/luci-static" ]; }
hw_has_usb() { ls "$HW_SYS"/bus/usb/devices/usb* >/dev/null 2>&1; }

# --- which profile --------------------------------------------------------------

# Why Pi-hole cannot run here, one reason per line; empty when it can
hw_unsupported() {
	local ram
	ram="$(hw_ram_mb)"
	[ "${ram:-0}" -ge "$HW_MIN_RAM" ] ||
		echo "only ${ram:-0} MB RAM; Pi-hole needs a router with 64 MB or more"
	hw_has_isolation ||
		echo "this firmware cannot isolate Pi-hole from the rest of the router (no kernel namespaces)"
}

# Why Pi-hole may run out of memory here; empty when there is enough. Measured
# on a bare, emulated 64 MB router: 3 to 6 MB left during the install and
# blocklist updates, before Wi-Fi and other packages take theirs.
hw_low_memory() {
	local ram
	ram="$(hw_ram_mb)"
	[ "${ram:-0}" -ge "$HW_FULL_RAM" ] ||
		echo "only ${ram:-0} MB RAM: Pi-hole may run out of memory, most likely during blocklist updates. DNS then works without blocking until it is back"
}

# full | small. hw_profile [FREE_MB]: free flash once the packages are
# installed. Not counted when there is a blocklist already: it is what uses
# the flash, and it fits.
hw_profile() {
	local free="${1:-$(hw_flash_mb)}"
	[ -s "$HW_ROOT/etc/pihole/gravity.db" ] && free=$HW_FULL_FLASH
	if [ "$(hw_ram_mb)" -ge "$HW_FULL_RAM" ] && [ "${free:-0}" -ge "$HW_FULL_FLASH" ]; then
		echo full
	else
		echo small
	fi
}

# --- networks -------------------------------------------------------------------

hw_networks() {
	uci -q show network | sed -n 's/^network\.\([A-Za-z0-9_]*\)=interface$/\1/p' | grep -vx loopback
}

# First IPv4 address of a network, without the prefix length
hw_net_ip() {
	local ip
	for ip in $(uci -q get "network.$1.ipaddr"); do echo "${ip%%/*}"; return 0; done
}
hw_net_static() {
	[ "$(uci -q get "network.$1.proto")" = static ] && [ -n "$(hw_net_ip "$1")" ]
}

# The section of /etc/config/dhcp that serves a network, whatever its name
hw_dhcp_section() {
	uci -q show dhcp | sed -n "s/^dhcp\.\(.*\)\.interface='$1'\$/\1/p" | head -n 1
}
# dnsmasq hands out IPv4 addresses on this network
hw_net_dhcp() {
	local s
	s="$(hw_dhcp_section "$1")"
	[ -n "$s" ] || return 1
	[ "$(uci -q get "dhcp.$s.ignore")" != 1 ] && [ "$(uci -q get "dhcp.$s.dhcpv4")" != disabled ]
}

# The firewall zone a network belongs to: "index name"
hw_zone_index() {
	local i=0 n
	while uci -q get "firewall.@zone[$i]" >/dev/null; do
		for n in $(uci -q get "firewall.@zone[$i].network"); do
			[ "$n" = "$1" ] && { echo "$i"; return 0; }
		done
		i=$((i + 1))
	done
	return 1
}
hw_net_zone() {
	local i
	i="$(hw_zone_index "$1")" && uci -q get "firewall.@zone[$i].name"
}
# The internet side: its zone hides other networks behind its own address
hw_net_is_wan() {
	local i
	case "$1" in wan|wan6|wwan) return 0 ;; esac
	i="$(hw_zone_index "$1")" && [ "$(uci -q get "firewall.@zone[$i].masq")" = 1 ]
}
# Name of the internet side's firewall zone, * (any) when there is none
hw_wan_zone() {
	local i=0
	while uci -q get "firewall.@zone[$i]" >/dev/null; do
		[ "$(uci -q get "firewall.@zone[$i].masq")" = 1 ] &&
			{ uci -q get "firewall.@zone[$i].name"; return 0; }
		i=$((i + 1))
	done
	echo '*'
}

# Networks that could be the main one: a fixed address and DHCP, not the
# internet side
hw_lan_candidates() {
	local n
	for n in $(hw_networks); do
		hw_net_static "$n" && hw_net_dhcp "$n" && ! hw_net_is_wan "$n" && echo "$n"
	done
	return 0
}

# Whether a network uses one of the router's own LAN ports (board.json)
hw_on_lan_port() {
	local dev devs s p ports
	ports="$(jsonfilter -i "$HW_BOARD_JSON" -e '@.network.lan.ports[*]' -e '@.network.lan.device' 2>/dev/null)"
	dev="$(uci -q get "network.$1.device")"
	dev="${dev%%.*}"
	[ -n "$ports" ] && [ -n "$dev" ] || return 1
	devs="$dev"
	for s in $(uci -q show network | sed -n "s/^network\.\(.*\)\.name='$dev'\$/\1/p"); do
		devs="$devs $(uci -q get "network.$s.ports")"
	done
	for p in $ports; do
		case " $devs " in *" $p "*) return 0 ;; esac
	done
	return 1
}

# The main network. Prints nothing and fails when it is not clear.
hw_main_network() {
	local n c found=""
	n="$(uci -q get pihole.main.lan_network)"
	[ -n "$n" ] && [ "$(uci -q get "network.$n")" = interface ] && { echo "$n"; return 0; }

	# OpenWrt's own name for it, also when the router gets its address from
	# another router (an access point)
	n="$(uci -q get network.lan.proto)"
	[ -n "$n" ] && [ "$n" != none ] && ! hw_net_is_wan lan && { echo lan; return 0; }

	c="$(hw_lan_candidates)"
	[ -n "$c" ] || return 1
	[ "$(echo "$c" | wc -l)" -eq 1 ] && { echo "$c"; return 0; }

	for n in $c; do hw_on_lan_port "$n" && found="$found $n"; done
	set -- $found
	[ $# -eq 1 ] && { echo "$1"; return 0; }
	return 1
}

# The other networks with DHCP, e.g. guest
hw_other_networks() {
	local n
	for n in $(hw_networks); do
		[ "$n" != "$1" ] && hw_net_dhcp "$n" && ! hw_net_is_wan "$n" && echo "$n"
	done
	return 0
}
