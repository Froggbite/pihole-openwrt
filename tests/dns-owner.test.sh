#!/bin/sh
# apply-settings dns_owner: who answers DNS when Pi-hole is on, off, or the
# failsafe has taken over. Uses the container's real uci, a fake dnsmasq.
# SPDX-License-Identifier: EUPL-1.2

REPO="$1"
fails=0

# Fake dnsmasq init script: only records restarts
mkdir -p /etc/init.d
printf '#!/bin/sh\necho "$1" >> /tmp/dnsmasq.actions\n' > /etc/init.d/dnsmasq
chmod +x /etc/init.d/dnsmasq

# name enabled failsafe_active takeover saved current expect_port expect_restarts
check() {
	: > /tmp/dnsmasq.actions
	printf "config dnsmasq\n" > /etc/config/dhcp
	[ -n "$6" ] && printf "\toption port '%s'\n" "$6" >> /etc/config/dhcp
	printf "config pihole 'main'\n\toption enabled '%s'\n\toption takeover_done '%s'\n" "$2" "$4" > /etc/config/pihole
	[ -n "$3" ] && printf "\toption failsafe_active '%s'\n" "$3" >> /etc/config/pihole
	[ -n "$5" ] && printf "\toption saved_dnsmasq_port '%s'\n" "$5" >> /etc/config/pihole

	sh "$REPO/net/pihole/files/apply-settings" dns_owner

	port="$(uci -q get dhcp.@dnsmasq[0].port)"
	restarts="$(grep -c restart /tmp/dnsmasq.actions)"
	if [ "$port" = "$7" ] && [ "$restarts" = "$8" ]; then
		echo "  PASS $1"
	else
		echo "  FAIL $1: port='$port' restarts=$restarts"
		fails=$((fails + 1))
	fi
}

check "on, already 0"           1 ""  1 ""   0    0    0
check "off -> default 53"       0 ""  1 ""   0    ""   1
check "off -> saved 5353"       0 ""  1 5353 0    5353 1
check "on again -> 0"           1 ""  1 ""   ""   0    1
check "off, already given back" 0 ""  1 ""   ""   ""   0
check "failsafe active: no-op"  1 1   1 ""   ""   ""   0
check "no takeover: untouched"  0 ""  0 ""   0    0    0
check "on after failsafe"       1 ""  1 5353 5353 0    1

[ "$fails" = 0 ]
