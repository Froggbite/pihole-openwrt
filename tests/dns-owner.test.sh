#!/bin/sh
# Who answers DNS (port 53): Pi-hole or dnsmasq. Takeover at install,
# switching off and on, the failsafe's fall-back and recovery, and giving DNS
# back when the package is removed or a firmware upgrade drops it. Uses the
# container's real uci; the services and FTL are fakes that keep a journal.
# SPDX-License-Identifier: EUPL-1.2
#
# The checks look only at results: dnsmasq's settings, which services were
# restarted in which order, and what was left behind.

REPO="$1"
FILES="$REPO/net/pihole/files"
F=/tmp/dnsowner
fails=0
pass() { echo "  PASS $1"; }
expect() { # name actual wanted
	if [ "$2" = "$3" ]; then pass "$1"; else echo "  FAIL $1: got '$2', want '$3'"; fails=$((fails + 1)); fi
}

# --- fakes -----------------------------------------------------------------------
rm -rf "$F"; mkdir -p "$F/bin" /etc/init.d /etc/crontabs /etc/pihole
# The journal: "dnsmasq:PORT" (- is its default port), "pihole:FAILSAFE_ACTIVE"
cat > /etc/init.d/dnsmasq <<'X'
#!/bin/sh
p="$(uci -q get dhcp.@dnsmasq[0].port)"
[ "$1" = restart ] && echo "dnsmasq:${p:--}" >> /tmp/dnsowner/journal
[ "$1" = running ] && [ -f /tmp/dnsowner/stopped ] && exit 1
exit 0
X
cat > /etc/init.d/pihole <<'X'
#!/bin/sh
a="$(uci -q get pihole.main.failsafe_active)"
[ "$1" = restart ] && echo "pihole:${a:-0}" >> /tmp/dnsowner/journal
exit 0
X
for s in firewall cron pihole-failsafe; do printf '#!/bin/sh\nexit 0\n' > "/etc/init.d/$s"; done
# FTL answers on the ports listed in $F/answers
cat > "$F/bin/nslookup" <<'X'
#!/bin/sh
for a; do case "$a" in -port=*) echo "${a#-port=}" > /tmp/dnsowner/asked; grep -qx "${a#-port=}" /tmp/dnsowner/answers; exit ;; esac; done
exit 1
X
printf '#!/bin/sh\nexit 0\n' > "$F/bin/pihole-FTL"
chmod +x "$F/bin/"* /etc/init.d/dnsmasq /etc/init.d/pihole /etc/init.d/firewall /etc/init.d/cron /etc/init.d/pihole-failsafe
echo "1000.0 1.0" > "$F/uptime"
export PATH="$F/bin:$PATH" PIHOLE_FTL="$F/bin/pihole-FTL" PIHOLE_GRAVITY_DB="$F/none" \
	PIHOLE_UPTIME="$F/uptime" PIHOLE_FAILSAFE_STATE="$F/state"

OWNER=/usr/libexec/pihole/dns-owner
put_owner() { mkdir -p "${OWNER%/*}"; cp "$FILES/dns-owner" "$OWNER"; chmod +x "$OWNER"; }
owner() { "$OWNER" "$@" >/dev/null 2>&1; }
journal() { echo $(cat "$F/journal" 2>/dev/null); : > "$F/journal"; }
port() { uci -q get dhcp.@dnsmasq[0].port || echo -; }
opt() { uci -q get "pihole.main.$1"; }
# failsafe N [PORT...]: N runs of the minutely check, FTL answering on PORTs
failsafe() {
	local n="$1"; shift
	printf '%s\n' "$@" > "$F/answers"
	while [ "$n" -gt 0 ]; do sh "$FILES/dns-failsafe" >/dev/null 2>&1; n=$((n - 1)); done
}

# A router before Pi-hole: LAN, a guest network, and a network whose DNS
# server the user has set. router [DNSMASQ_PORT]
router() {
	local c
	for c in network dhcp firewall pihole; do uci -q revert $c; : > /etc/config/$c; done
	rm -rf "$F/state" "$F/journal"; put_owner
	uci -q batch <<-X
		set network.lan=interface
		set network.lan.proto=static
		set network.lan.ipaddr=192.168.1.1
		set network.guest=interface
		set network.guest.proto=static
		set network.guest.ipaddr=192.168.3.1
		set network.iot=interface
		set network.iot.proto=static
		set network.iot.ipaddr=192.168.4.1
		add dhcp dnsmasq
		set dhcp.@dnsmasq[0].domain=lan
		set dhcp.@dnsmasq[0].localuse=1
		set dhcp.lan=dhcp
		set dhcp.lan.interface=lan
		add_list dhcp.lan.dhcp_option=42,192.168.1.5
		set dhcp.visitors=dhcp
		set dhcp.visitors.interface=guest
		set dhcp.iot=dhcp
		set dhcp.iot.interface=iot
		add_list dhcp.iot.dhcp_option=6,9.9.9.9
		add firewall zone
		set firewall.@zone[0].name=lan
		add_list firewall.@zone[0].network=lan
		add firewall zone
		set firewall.@zone[1].name=wan
		set firewall.@zone[1].masq=1
		set pihole.main=pihole
	X
	[ -z "$1" ] || uci set dhcp.@dnsmasq[0].port="$1"
	uci commit
	save
} >/dev/null
save() { uci export dhcp > "$F/dhcp.before"; uci export firewall > "$F/firewall.before"; }
# What differs from before Pi-hole ("+line" added, "-line" gone), empty when
# nothing does. OpenWrt has no diff.
left() {
	uci export "$1" > "$F/$1.after"
	awk '{ sub(/^[ \t]+/, "") } $0 == "" { next }
		NR == FNR { n[$0]--; next } { n[$0]++ }
		END { for (l in n) if (n[l]) printf "%s%s;", (n[l] > 0 ? "+" : "-"), l }' "$F/$1.before" "$F/$1.after"
}
# Pi-hole's first start: takeover, DHCP, firewall
install() { put_owner; owner take; sh "$FILES/apply-settings" >/dev/null 2>&1; }

# The removal script, out of the Makefile
awk '/^define Package\/pihole\/prerm/ { p = 1; next } /^endef/ { p = 0 } p' "$REPO/net/pihole/Makefile" |
	sed 's/\$\$/$/g' > "$F/prerm"
remove() { sh "$F/prerm" >/dev/null 2>&1; }
# After a firmware upgrade: the packages are gone, settings and hook are kept
upgraded() { # ACTION [FTL]
	cp "$FILES/pihole-restore.hotplug" "$F/hook"
	ACTION="$1" INTERFACE=lan PIHOLE_FTL="${2:-$F/none}" PIHOLE_HW_LIB=/none PIHOLE_RESTORE_HOOK="$F/hook" sh "$F/hook" >/dev/null 2>&1
}

# --- the owner, for every combination of settings ---------------------------------
echo "-- owner"
case_of() { # name enabled failsafe_active takeover saved current expect_port expect_restarts
	router "$6"
	uci -q batch <<-X
		set pihole.main.enabled=$2
		set pihole.main.failsafe_active=$3
		set pihole.main.takeover_done=$4
		set pihole.main.saved_dnsmasq_port=$5
		add_list pihole.main.dns_networks=lan
		add_list pihole.main.dns_networks=guest
	X
	uci commit; owner apply
	expect "$1" "$(port) $(journal | wc -w)" "${7:--} $8"
}
case_of "on, already 0"           1 ""  1 ""   0    0    0
case_of "off -> default 53"       0 ""  1 ""   0    ""   1
case_of "off -> saved 5353"       0 ""  1 5353 0    5353 1
case_of "on again -> 0"           1 ""  1 ""   ""   0    1
case_of "off, already given back" 0 ""  1 ""   ""   ""   0
case_of "failsafe active: no-op"  1 1   1 ""   ""   ""   0
case_of "failsafe active, off"    0 1   1 ""   ""   ""   0
case_of "failsafe active -> saved" 1 1  1 5353 0    5353 1
case_of "no takeover: untouched"  0 ""  0 ""   0    0    0
case_of "on after failsafe"       1 ""  1 5353 5353 0    1
case_of "enabled 'on' means on"   on "" 1 ""   ""   0    1

router; uci set dhcp.lan.ignore=1; uci -q delete dhcp.iot.dhcp_option
expect "(the comparison notices changes)" "$(left dhcp | tr ';' '\n' | sort | tr '\n' ' ')" "+option ignore '1' -list dhcp_option '6,9.9.9.9' "

# --- takeover ------------------------------------------------------------------------
echo "-- takeover"
router; owner take
expect "dnsmasq gives up port 53" "$(port) $(opt takeover_done) $(journal)" "0 1 dnsmasq:0"
owner take
expect "a second start changes nothing" "$(port) $(journal)" "0 "
expect "networks with DHCP are told to use the router" "$(uci -q get dhcp.lan.dhcp_option)|$(uci -q get dhcp.visitors.dhcp_option)" "42,192.168.1.5 6,0.0.0.0|6,0.0.0.0"
expect "a DNS server set by the user is kept" "$(uci -q get dhcp.iot.dhcp_option)" "6,9.9.9.9"
journal >/dev/null; owner apply
expect "announced once" "$(journal)$(uci -q get dhcp.visitors.dhcp_option)" "6,0.0.0.0"
uci set dhcp.iot.dhcp_option=3; uci commit; owner take
expect "a network added later is told too" "$(journal) $(opt dns_networks)" "dnsmasq:0 lan guest iot"
router; : > "$F/stopped"; owner take; rm "$F/stopped"
expect "first boot of an image: dnsmasq is not started early" "$(port) $(journal)" "0 "
router; uci set pihole.main.dnsmasq_takeover=0; uci commit; owner take; owner apply
expect "dnsmasq_takeover off: untouched" "$(left dhcp)$(journal)" ""
router; uci set pihole.main.enabled=0; uci commit; owner take; owner apply
expect "installed switched off: untouched" "$(left dhcp)$(journal)" ""

# --- failsafe ------------------------------------------------------------------------
echo "-- failsafe"
router; install; journal >/dev/null
failsafe 5 53
expect "Pi-hole answers: nothing happens" "$(port) $(journal)" "0 "
failsafe 2; failsafe 1 53; failsafe 2
expect "failed checks must be in a row" "$(port) $(journal)" "0 "
failsafe 1
expect "third in a row: dnsmasq answers, then Pi-hole moves" "$(port) $(opt failsafe_active) $(journal)" "- 1 dnsmasq:- pihole:1"
failsafe 10
expect "Pi-hole still silent: stays with dnsmasq" "$(port) $(journal)" "- "
failsafe 1 53; spare="$(cat "$F/asked")"
expect "it listens for Pi-hole on another port" "$([ "$spare" != 53 ] && echo yes)" yes
failsafe 4 "$spare"; failsafe 1; failsafe 4 "$spare"
expect "good checks must be in a row" "$(port) $(journal)" "- "
failsafe 1 "$spare"
expect "fifth in a row: Pi-hole answers again" "$(port) $(opt failsafe_active) $(journal)" "0  dnsmasq:0 pihole:0"
failsafe 5 53
expect "and stays" "$(port) $(journal)" "0 "

router 5353; install; journal >/dev/null; failsafe 3
expect "dnsmasq gets its own port back" "$(port) $(journal)" "5353 dnsmasq:5353 pihole:1"
failsafe 5 "$spare"
expect "recovery from that port" "$(port) $(journal)" "0 dnsmasq:0 pihole:0"

router; install; uci -q delete dhcp.@dnsmasq[0].port; uci commit; journal >/dev/null; failsafe 3
expect "dnsmasq is restarted even when its port is right" "$(journal)" "dnsmasq:- pihole:1"

router; install; journal >/dev/null; uci set pihole.main.failsafe=0; uci commit; failsafe 5
expect "failsafe off: never falls back" "$(port) $(journal)" "0 "
router; failsafe 5
expect "DNS never taken over: nothing to give back" "$(left dhcp)$(journal)" ""
router; install; journal >/dev/null; echo "60.0 1.0" > "$F/uptime"; failsafe 5; echo "1000.0 1.0" > "$F/uptime"
expect "just booted: waits" "$(port) $(journal)" "0 "

router; install; journal >/dev/null; uci set pihole.main.enabled=0; uci commit; failsafe 1
expect "switched off, handover missed: repaired" "$(port) $(journal)" "- dnsmasq:-"
failsafe 5
expect "switched off: no fall-back" "$(port) $(opt failsafe_active) $(journal)" "-  "
router; install; failsafe 3; journal >/dev/null
uci set pihole.main.enabled=0; uci commit; failsafe 5 "$spare"
expect "switched off during a fall-back: dnsmasq keeps DNS" "$(port) $(journal)" "- "

# FTL has to listen on the port the failsafe asks
ftl_env() {
	(
		. /lib/functions.sh
		. "$FILES/pihole.init"
		PROG=/bin/true
		ftl_set() { :; }
		procd_open_instance() { :; }; procd_close_instance() { :; }; procd_add_jail() { :; }
		procd_add_jail_mount() { :; }; procd_add_jail_mount_rw() { :; }
		procd_set_param() { [ "$1" = env ] && echo "$*" > "$F/env"; return 0; }
		start_service >/dev/null 2>&1
	)
	sed -n 's/.*FTLCONF_dns_port=\([0-9]*\).*/\1/p' "$F/env"
}
echo x > /etc/pihole/gravity.db
router; uci set pihole.main.failsafe_active=1; uci commit
expect "FTL listens where the failsafe asks" "$(ftl_env)" "$spare"
uci -q delete pihole.main.failsafe_active; uci commit
expect "and on its own port otherwise" "$(ftl_env)" ""
rm -f /etc/pihole/gravity.db

# --- giving DNS back ------------------------------------------------------------------
STATE="takeover_done saved_dnsmasq_port failsafe_active dns_networks"
state() { for o in $STATE; do opt "$o"; done; }
for how in remove "upgraded ifup"; do
	echo "-- $how"
	for p in "" 5353; do
		router "$p"; install; journal >/dev/null; $how
		expect "DHCP settings are back exactly (port ${p:-default})" "$(left dhcp)" ""
		expect "dnsmasq is restarted with them" "$(journal)" "dnsmasq:${p:--}"
	done
	$how
	expect "a second time changes nothing" "$(left dhcp)" ""
	router; install; failsafe 3; $how
	expect "during a fall-back" "$(left dhcp)$(opt failsafe_active)" ""
	router; $how
	expect "DNS never taken over: untouched" "$(left dhcp)" ""
	router 5353; install; $how; install
	expect "installed again: takes over" "$(port) $(opt saved_dnsmasq_port) $(uci -q get dhcp.visitors.dhcp_option)" "0 5353 6,0.0.0.0"
	$how
	expect "and gives back again" "$(left dhcp)" ""
	# Versions before 1.8 only announced on lan and kept no list
	router; install; uci -q delete pihole.main.dns_networks; uci -q delete pihole.main.saved_localuse; uci -q delete dhcp.visitors.dhcp_option; uci commit; $how
	expect "taken over by an older version" "$(left dhcp)" ""
	# The user had already told devices to use the router, in the same words
	router; uci add_list dhcp.visitors.dhcp_option=6,0.0.0.0; uci commit; save; install; owner take; $how
	expect "the user's own DNS option on guest is kept" "$(left dhcp)" ""
	router; uci add_list dhcp.lan.dhcp_option=6,0.0.0.0; uci set dhcp.visitors.ignore=1; uci commit; save; install; owner take; $how
	expect "and on lan" "$(left dhcp)" ""
	router; uci -q delete dhcp.@dnsmasq[0].localuse; uci commit; save; install; $how
	expect "localuse, when it was not set" "$(left dhcp)" ""
done
router; install; remove
expect "removed: firewall rules are gone" "$(left firewall)" ""
expect "removed: no state left" "$(state)" ""
router 5353; install; upgraded ifup
expect "upgraded: firewall rules are gone" "$(left firewall | grep -o 'Pi-hole: [^;]*' | tr '\n' ' ')" ""
expect "upgraded: no state left" "$(uci show pihole | grep -c saved_dnsmasq_port)" 0
expect "upgraded: the hook and the script remove themselves" "$([ -e "$F/hook" ] || [ -e "$OWNER" ] || echo gone)" gone
expect "upgraded: reminder at login" "$(grep -c 'install.sh' /etc/profile.d/pihole-reinstall.sh)" 1
router; install; before="$(uci export dhcp | md5sum)"; journal >/dev/null
upgraded ifdown; upgraded ifup "$PIHOLE_FTL"
expect "hook: nothing on ifdown, or while Pi-hole is installed" "$(uci export dhcp | md5sum)$(journal)" "$before"

rm -f "$OWNER" /etc/profile.d/pihole-reinstall.sh
for c in network dhcp firewall pihole; do uci -q revert $c; : > /etc/config/$c; done
[ "$fails" = 0 ]
