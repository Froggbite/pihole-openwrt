#!/bin/sh
# The checks of the install test, run inside the booted OpenWrt container
# by install-test.sh. The checkout is at /src, the build to test at /repo.
#
#   PREVIOUS=1  first install the last release from the published repository
#   SIGNED=1    the build's index is signed (otherwise apk must not check it)

INSTALL="sh /src/install.sh -y"
TEST_DOMAIN=ci-blocked.example
# This checkout's hardware detection, not the one on main
export PIHOLE_HW_LIB=/src/net/pihole/files/hw-lib.sh
FLAGS=""; [ "$SIGNED" = 1 ] || FLAGS="--allow-untrusted"
fails=0

pass() { echo "  PASS $*"; }
fail() { echo "  FAIL $*"; fails=$((fails + 1)); }
step() { echo; echo "== $*"; }
# check NAME COMMAND...: one try
check() { n="$1"; shift; if "$@"; then pass "$n"; else fail "$n"; fi; }
# wait_for SECONDS NAME COMMAND...: retried every 2 s
wait_for() {
	s="$1" n="$2"; shift 2
	t=0
	while [ $t -lt "$s" ]; do
		"$@" && { pass "$n (${t}s)"; return 0; }
		sleep 2; t=$((t + 2))
	done
	fail "$n (gave up after ${s}s)"; return 1
}

owner53() { netstat -lnp 2>/dev/null | awk '$4 ~ /:53$/ { sub(/^[0-9]+\//, "", $NF); print $NF; exit }'; }
ftl_on_53() { [ "$(owner53)" = pihole-FTL ]; }
dnsmasq_on_53() { [ "$(owner53)" = dnsmasq ]; }
resolves() { nslookup "$1" 127.0.0.1 2>/dev/null | awk '/^Name:/ { n = 1 } n && /^Address/ { found = 1 } END { exit !found }'; }
blocked() { nslookup "$1" 127.0.0.1 2>/dev/null | grep -q 'Address: 0\.0\.0\.0'; }
ftl_pid() { pgrep -f '^/usr/bin/pihole-FTL' | head -n 1; }
jailed() {
	p="$(ftl_pid)"; [ -n "$p" ] || return 1
	[ "$(readlink "/proc/$p/ns/mnt")" != "$(readlink /proc/1/ns/mnt)" ]
}
runs_as_pihole() {
	p="$(ftl_pid)"; [ -n "$p" ] || return 1
	[ "$(awk '/^Uid:/ { print $2 }' "/proc/$p/status")" = "$(id -u pihole 2>/dev/null)" ]
}
# Traced: FTL is a child of utrace. Port 53 alone is not enough, the old FTL
# still answers there for a moment after a restart was asked for
traced() {
	p="$(ftl_pid)"; [ -n "$p" ] || return 1
	pp="$(awk '/^PPid:/ { print $2 }' "/proc/$p/status")"
	[ "$(tr '\0' '\n' < "/proc/$pp/cmdline" | head -n 1)" = /sbin/utrace ] && ftl_on_53
}
jailed_on_53() { jailed && ftl_on_53; }
group_in_pihole() {
	pihole-FTL sqlite3 /etc/pihole/gravity.db 'SELECT name FROM "group";' 2>/dev/null | grep -qx openwrt-ci
}
# The pihole CLI can print an API error and still exit 0: check that the
# domain really landed on the deny list (domainlist type 1), else show why
cli_deny() {
	out="$(pihole deny "$1" 2>&1)"
	pihole-FTL sqlite3 /etc/pihole/gravity.db \
		"SELECT domain FROM domainlist WHERE type = 1;" 2>/dev/null | grep -qx "$1" && return 0
	echo "$out" | sed 's/^/    /'; return 1
}
dashboard() {
	code="$(curl -sk -o /dev/null -w '%{http_code}' https://192.168.1.1:8443/admin/)"
	case "$code" in 200|301|302|307|308) return 0 ;; esac
	echo "    dashboard answered HTTP $code"; return 1
}

# Pi-hole up and answering; then a deny entry and a device group to carry
# through the upgrade
# seccomp (x86_64 has a filter list): the filter is on by default
seccomp_on() { logread | grep -q "seccomp filter active"; }
# Calls the filter blocked are in the kernel log as audit type=1326 (with
# syscall=<number>, x86_64 numbering). The privileged container reads it.
no_blocked_calls() {
	dmesg >/dev/null 2>&1 || { echo "    (kernel log not readable here: not checked)"; return 0; }
	dmesg | grep 'type=1326' > /tmp/blocked.txt
	[ -s /tmp/blocked.txt ] || return 0
	sed 's/^/    /' /tmp/blocked.txt; return 1
}
# The same actions run once with the filter enforced and once traced: DNS,
# blocking, the CLI, the dashboard, LuCI, groups, and a blocklist update
# started through the dashboard API (it runs inside FTL's jail)
exercise() {
	resolves openwrt.org; blocked "$TEST_DOMAIN"
	pihole deny ci-trace.example >/dev/null 2>&1; pihole allow ci-trace.example >/dev/null 2>&1
	dashboard >/dev/null
	ubus call luci.pihole status >/dev/null 2>&1; ubus call luci.pihole insights >/dev/null 2>&1
	echo '{"groups":[{"id":"ci","name":"CI","enabled":true,"normal_lists":true,"extra":[],"url":[],"device":["02:00:00:00:00:01"],"network":[]}]}' |
		/usr/libexec/pihole/groups save >/dev/null 2>&1
	(
		BODY=/tmp/ci-api.body SID_HDR=/tmp/ci-api.sid
		. /usr/libexec/pihole/api-lib.sh
		login >/dev/null 2>&1
		curl -s -m 300 -X POST -H "@$SID_HDR" "$API_BASE/action/gravity" > /tmp/ci-gravity.out 2>&1
	)
	grep -q 'Done' /tmp/ci-gravity.out
}

running_checks() {
	wait_for 120 "pihole-FTL answers DNS on port 53" ftl_on_53
	wait_for 120 "a real name resolves through Pi-hole" resolves openwrt.org
	check "FTL runs in its jail" jailed
	check "FTL runs as the pihole user" runs_as_pihole
	wait_for 60 "dashboard answers on 8443" dashboard
}
# The first download starts when Pi-hole answers DNS; opening the database before
# that (as cli_deny does) would leave an empty one
blocklist_ready() { grep -q 'Done' /var/log/pihole/pihole_updateGravity.log 2>/dev/null && [ -s /etc/pihole/gravity.db ]; }
# Gravity prints all six counts and stores the unique ones (patch 009: one SQLite session)
gravity_counts() {
	local log=/var/log/pihole/pihole_updateGravity.log db=/etc/pihole/gravity.db stored unique
	grep -q "Number of gravity domains: [1-9]" $log && grep -q "Number of regex allowed filters: [0-9]" $log || return 1
	stored="$(pihole-FTL sqlite3 -ni $db "SELECT value FROM info WHERE property = 'gravity_count'")"
	unique="$(pihole-FTL sqlite3 -ni $db "SELECT COUNT(DISTINCT domain) FROM gravity")"
	[ "${stored:-0}" -gt 0 ] && [ "$stored" = "$unique" ]
}
make_state() {
	wait_for 180 "first blocklist is in" blocklist_ready
	check "blocklist counts are printed and stored" gravity_counts
	check "deny $TEST_DOMAIN (pihole CLI)" cli_deny "$TEST_DOMAIN"
	wait_for 30 "$TEST_DOMAIN is blocked" blocked "$TEST_DOMAIN"
	echo '{"groups":[{"id":"ci","name":"CI","enabled":true,"normal_lists":true,"extra":[],"url":[],"device":["02:00:00:00:00:01"],"network":[]}]}' |
		/usr/libexec/pihole/groups save >/tmp/groups.out 2>&1
	if grep -q '^Saved 1 groups' /tmp/groups.out; then pass "device group saved"
	else fail "device group saved"; cat /tmp/groups.out; fi
	check "device group is in Pi-hole" group_in_pihole
}

mk=/src/net/pihole/Makefile
want="pihole-$(sed -n 's/^PKG_VERSION:=//p' $mk)-r$(sed -n 's/^PKG_RELEASE:=//p' $mk)"
installed_version() { apk list --installed pihole 2>/dev/null | grep -q "^$want "; }

NEWER=0
if [ "$PREVIOUS" = 1 ]; then
	step "Install the last release (published repository)"
	check "installer" $INSTALL
	running_checks
	make_state
	# A different time for the weekly blocklist update
	sed -i '/# pihole-gravity$/s/^59 1 /13 3 /' /etc/crontabs/root
	# An edit made on the router to Pi-hole's init script must not keep
	# the old script through the upgrade (apk would leave .apk-new). Right
	# after a release this build is the same version: nothing is replaced
	if installed_version; then
		echo "  (the last release has $want too: no scripts to replace)"
	else
		NEWER=1
		echo '# edited on the router' >> /etc/init.d/pihole
	fi
fi

if [ "$PREVIOUS" = 1 ]; then
	# "apk upgrade pihole" alone must bring a matching engine package: pihole
	# needs its helper. Only simulated; the installer does the upgrade below.
	step "apk upgrade pihole, without naming the other packages"
	echo /repo/packages.adb > /etc/apk/repositories.d/pihole.list
	apk update $FLAGS >/dev/null 2>&1
	ftlmk=/src/net/pihole-ftl/Makefile
	ftl="$(sed -n 's/^PKG_VERSION:=//p' $ftlmk)-r$(sed -n 's/^PKG_RELEASE:=//p' $ftlmk)"
	engine_follows() {
		apk list --installed pihole-ftl 2>/dev/null | grep -q "^pihole-ftl-$ftl " && return 0
		apk upgrade $FLAGS --simulate pihole > /tmp/sim.out 2>&1; grep -q "pihole-ftl (.*-> $ftl)" /tmp/sim.out || { cat /tmp/sim.out; return 1; }
	}
	check "pihole-ftl $ftl comes along" engine_follows
fi

step "Install this build"
if PIHOLE_INDEX=/repo/packages.adb PIHOLE_KEY=/src/keys/pihole-openwrt.pem PIHOLE_APK_FLAGS="$FLAGS" $INSTALL; then
	pass "installer"
else
	fail "installer"
fi
check "this build is installed ($want)" installed_version
check "seccomp filter active" seccomp_on
running_checks
if [ "$PREVIOUS" = 1 ]; then
	step "Kept through the upgrade"
	check "$TEST_DOMAIN still blocked" blocked "$TEST_DOMAIN"
	check "device group still saved" sh -c '[ "$(uci -q get pihole.ci.name)" = CI ]'
	check "device group still in Pi-hole" group_in_pihole
	check "detected settings filled in" sh -c '[ "$(uci -q get pihole.main.lan_network) $(uci -q get pihole.main.profile)" = "lan full" ]'
	check "weekly update uses the queue, at the time set on the router" \
		sh -c 'grep "# pihole-gravity" /etc/crontabs/root | grep -qx "13 3 .*/gravity-job queue .*"'
	if [ $NEWER = 1 ]; then
		check "edited init script replaced" sh -c '[ ! -e /etc/init.d/pihole.apk-new ] && ! grep -q "edited on the router" /etc/init.d/pihole'
		check "edited copy kept as .local-edit" grep -q "edited on the router" /etc/init.d/pihole.local-edit
	fi
else
	make_state
fi

step "Restarts do not wait for background work"
# Right after a start, the device groups are still waiting for Pi-hole's API
/etc/init.d/pihole restart
check "the service lock is free again" flock -n /var/lock/procd_pihole.lock true
wait_for 60 "pihole-FTL answers DNS on port 53" ftl_on_53

step "LuCI backend"
apk add $FLAGS luci-app-pihole >/tmp/luci.out 2>&1 || cat /tmp/luci.out
/etc/init.d/rpcd restart; sleep 2
check "status says running" sh -c 'ubus call luci.pihole status | jsonfilter -e "@.running" | grep -qx true'

step "One blocklist update at a time"
update_running() { /usr/libexec/pihole/gravity-job running; }
no_update() { ! update_running; }
wait_for 180 "no update is running" no_update
# An update can take less than a second: hold its lock, as gravity.sh does
flock -x /tmp/pihole/gravity.lock sleep 8 &
sleep 1
check "a running update is seen" update_running
check "LuCI refuses a second one" sh -c "ubus call luci.pihole gravity | jsonfilter -e '@.error' | grep -q 'already running'"
pihole -g > /tmp/g.out 2>&1
check "one on the command line waits, then works" sh -c 'grep -q "Waiting for another" /tmp/g.out && grep -q Done /tmp/g.out'

step "seccomp: everything works with the filter enforced"
check "dashboard blocklist update (filter on)" exercise
wait_for 30 "pihole-FTL still answers DNS on port 53" ftl_on_53
check "no blocked system calls" no_blocked_calls

step "seccomp: record the system calls (trace mode)"
/etc/init.d/pihole trace
wait_for 120 "Pi-hole runs traced" traced
check "dashboard blocklist update (traced)" exercise
/etc/init.d/pihole restart
wait_for 60 "recording written" test -s /etc/pihole/seccomp-trace.json
# Outside /tmp (RAM), so install-test.sh can copy it out of the container
cp /etc/pihole/seccomp-trace.json /root/seccomp-trace.json 2>/dev/null
wait_for 120 "pihole-FTL answers DNS on port 53 (filter on again)" jailed_on_53

step "Off switch: dnsmasq answers DNS while Pi-hole is off"
check "switch off (LuCI)" sh -c "ubus call luci.pihole power '{\"on\":false}' | jsonfilter -e '@.ok' | grep -qx true"
wait_for 60 "dnsmasq answers DNS on port 53" dnsmasq_on_53
check "dnsmasq answers" resolves localhost
check "switched-off is logged" sh -c 'logread | grep -q "Pi-hole is switched off"'
# The failsafe repairs a handover that did not happen: put dnsmasq back on
# port 0 by hand (nothing answers DNS now) and wait for the next run
uci set dhcp.@dnsmasq[0].port=0; uci commit dhcp; /etc/init.d/dnsmasq restart >/dev/null 2>&1
wait_for 150 "failsafe gives dnsmasq DNS back" dnsmasq_on_53
check "switch on (LuCI)" sh -c "ubus call luci.pihole power '{\"on\":true}' | jsonfilter -e '@.ok' | grep -qx true"
wait_for 120 "pihole-FTL answers DNS on port 53 again" ftl_on_53

step "Killed (as when memory runs out): comes back by itself"
kill -9 "$(ftl_pid)"; sleep 1
wait_for 45 "pihole-FTL answers DNS on port 53 again" ftl_on_53

step "Failsafe: dnsmasq takes over when Pi-hole hangs"
# Frozen, it answers nothing but still holds port 53: the hard case
clashes() { logread | grep -c 'Address in use'; }
before="$(clashes)"
kill -STOP "$(ftl_pid)"
wait_for 300 "dnsmasq answers DNS on port 53" dnsmasq_on_53
check "at its first try" sh -c "[ $(clashes) -le $before ]"
check "dnsmasq answers" resolves localhost
# The failsafe has started Pi-hole again, on its spare port; after 5 good
# checks, one a minute, it gets DNS back
wait_for 480 "recovery: pihole-FTL answers DNS on port 53 again" ftl_on_53
check "and blocks" blocked "$TEST_DOMAIN"

step "USB storage: force_dns changes the blocklists in use"
# A RAM disk stands in for the drive, set up as the USB tool would
DRIVE=/mnt/pihole/pihole
doh_list() { pihole-FTL sqlite3 "$1/gravity.db" "SELECT enabled FROM adlist WHERE address LIKE '%/doh.txt'"; }
check "a public encrypted DNS server is blocked" blocked dns.google
mkdir -p /mnt/pihole; mount -t tmpfs tmpfs /mnt/pihole; mkdir "$DRIVE"; touch "$DRIVE/.pihole-usb"
cp -p /etc/pihole/gravity.db "$DRIVE/"; rm -f /var/log/pihole/pihole_updateGravity.log
uci set pihole.main.usb=1; uci set pihole.main.force_dns=0; uci commit pihole
/etc/init.d/pihole restart
check "switched off on the drive, not on flash" sh -c "[ '$(doh_list "$DRIVE") $(doh_list /etc/pihole)' = '0 1' ]"
wait_for 60 "that server is no longer blocked" sh -c '! nslookup dns.google 127.0.0.1 | grep -q "Address: 0\.0\.0\.0" && nslookup dns.google 127.0.0.1 | grep -q "Address: 8\."'
wait_for 180 "the blocklists on the drive are rebuilt" blocklist_ready
check "and block" blocked doubleclick.net
uci -q delete pihole.main.usb; uci set pihole.main.force_dns=1; uci commit pihole
/etc/init.d/pihole restart
wait_for 60 "back on flash, the server is blocked again" blocked dns.google
umount -l /mnt/pihole

step "An empty blocklist database is built again"
rm -f /var/log/pihole/pihole_updateGravity.log
: > /etc/pihole/gravity.db
/etc/init.d/pihole restart
wait_for 180 "blocklist is back" blocklist_ready
wait_for 30 "and blocks" blocked doubleclick.net
check "your own entries are back too" blocked "$TEST_DOMAIN"
# The same before the first backup: the lists come from adlists.list
/etc/init.d/pihole stop; rm -rf /etc/pihole/gravity_backups /var/log/pihole/pihole_updateGravity.log
echo "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts" > /etc/pihole/adlists.list
: > /etc/pihole/gravity.db
/etc/init.d/pihole start
wait_for 180 "built without a backup" blocklist_ready
wait_for 30 "and blocks" blocked doubleclick.net

step "Uninstall"
check "uninstaller" sh /src/install.sh uninstall -y
wait_for 60 "dnsmasq answers DNS on port 53" dnsmasq_on_53
check "packages removed" sh -c '! apk list --installed | grep -q "^pihole-[0-9]"'
check "dnsmasq answers" resolves localhost

echo
if [ $fails -eq 0 ]; then echo "Install test passed"; else echo "Install test: $fails check(s) FAILED"; fi
[ $fails -eq 0 ]
