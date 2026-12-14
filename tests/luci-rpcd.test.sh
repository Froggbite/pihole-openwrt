#!/bin/sh
# The LuCI backend (luci.pihole) against a fake Pi-hole API: login with the
# CLI password, session reuse and renewal, status, top lists, blocking,
# blocklist updates. Uses the container's real jshn, jsonfilter and uci.
# SPDX-License-Identifier: EUPL-1.2

REPO="$1"
PLUGIN="$REPO/luci/luci-app-pihole/root/usr/libexec/rpcd/luci.pihole"
FAKE=/tmp/fakeapi
fails=0

pass() { echo "  PASS $1"; }
fail() { echo "  FAIL $1"; fails=$((fails + 1)); }
expect() { # name actual wanted
	if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: got '$2', want '$3'"; fi
}

mkdir -p "$FAKE/bin" /etc/pihole /var/log/pihole /etc/config
: > "$FAKE/auth.log"; : > "$FAKE/argv.log"; : > "$FAKE/blocking.log"; : > "$FAKE/domains.log"
rm -f /tmp/luci-pihole.sid "$FAKE/valid_sid" "$FAKE/ftl_down"
echo 0 > "$FAKE/logins"

# --- fake curl: a tiny Pi-hole API ---------------------------------------
cat > "$FAKE/bin/curl" <<'EOF'
#!/bin/sh
FAKE=/tmp/fakeapi
echo "$*" >> $FAKE/argv.log
out=/dev/stdout; method=GET; hdr=; data=; url=
while [ $# -gt 0 ]; do
	case "$1" in
		-o) out=$2; shift ;;
		-X) method=$2; shift ;;
		-H) case "$2" in @*) hdr="$(cat "${2#@}")" ;; esac; shift ;;
		--data) [ "$2" = @- ] && data="$(cat)"; shift ;;
		-w|-m) shift ;;
		-s) ;;
		*) url=$1 ;;
	esac
	shift
done
path=${url#http://127.0.0.1:*/api}
reply() { echo "$2" > "$out"; printf '%s' "$1"; exit 0; }

if [ "$path" = /auth ]; then
	echo "$data" >> $FAKE/auth.log
	pw="$(jsonfilter -s "$data" -e '@.password')"
	[ "$pw" = "$(cat /etc/pihole/cli_pw)" ] || reply 401 '{"session":{"valid":false}}'
	n=$(( $(cat $FAKE/logins) + 1 )); echo $n > $FAKE/logins
	echo "SID$n" > $FAKE/valid_sid
	reply 200 "{\"session\":{\"valid\":true,\"sid\":\"SID$n\"}}"
fi
[ -f $FAKE/valid_sid ] && [ "$hdr" = "X-FTL-SID: $(cat $FAKE/valid_sid)" ] ||
	reply 401 '{"error":{"key":"unauthorized"}}'
case "$method $path" in
	"GET /stats/summary") reply 200 '{"queries":{"total":1234,"blocked":56,"percent_blocked":4.538},"gravity":{"domains_being_blocked":94351}}' ;;
	"GET /dns/blocking") reply 200 '{"blocking":"disabled","timer":42.7}' ;;
	"POST /dns/blocking") echo "$data" >> $FAKE/blocking.log; reply 200 '{"blocking":"disabled","timer":300}' ;;
	"GET /stats/top_domains?blocked=true&count=10") reply 200 '{"domains":[{"domain":"ads.example","count":9}]}' ;;
	"GET /stats/top_clients?count=10") reply 200 '{"clients":[{"name":"phone","ip":"192.168.1.5","count":7}]}' ;;
	"POST /domains/allow/exact"|"POST /domains/deny/exact")
		echo "$path $data" >> $FAKE/domains.log
		case "$data" in
			*dup.example*) reply 201 '{"processed":{"success":[],"errors":[{"item":"dup.example","error":"UNIQUE constraint failed: domainlist.domain, domainlist.type"}]}}' ;;
			*) reply 201 '{"processed":{"success":[{"item":"x"}],"errors":[]}}' ;;
		esac ;;
esac
reply 404 '{}'
EOF

# --- fake ubus: is the pihole service running? -----------------------------
cat > "$FAKE/bin/ubus" <<'EOF'
#!/bin/sh
[ -f /tmp/fakeapi/ftl_down ] && { echo '{}'; exit 0; }
echo '{"pihole":{"instances":{"instance1":{"running":true}}}}'
EOF
chmod +x "$FAKE/bin/"*
PATH="$FAKE/bin:$PATH"; export PATH

# --- router state ----------------------------------------------------------
printf 'a"b\\c-%s' "secret" > /etc/pihole/cli_pw	# needs JSON escaping
printf "config interface 'lan'\n\toption ipaddr '192.168.1.1/24'\n" > /etc/config/network
printf "config pihole 'main'\n\toption enabled '1'\n\toption web_port '8080'\n\toption web_https '1'\n" > /etc/config/pihole
printf 'CORE_VERSION=v6.6\nWEB_VERSION=v6.6.1\nFTL_VERSION=v6.9\nGITHUB_CORE_VERSION=v6.6\nGITHUB_WEB_VERSION=v6.6.1\nGITHUB_FTL_VERSION=v6.10\n' > /etc/pihole/versions

call() { sh "$PLUGIN" call "$@"; }
jf() { jsonfilter -s "$1" -e "$2"; }

# --- list ------------------------------------------------------------------
out="$(sh "$PLUGIN" list)"
expect "list names the methods" "$(jf "$out" '@.status' >/dev/null && jf "$out" '@.blocking.seconds')" 0
expect "list: domain and power"     "$(jf "$out" '@.domain.list') $(jf "$out" '@.power.on')" "str true"

# --- status: logs in once, reads everything --------------------------------
out="$(call status)"
expect "status: running"            "$(jf "$out" '@.running')" true
expect "status: queries"            "$(jf "$out" '@.queries')" 1234
expect "status: blocked"            "$(jf "$out" '@.blocked')" 56
expect "status: domains"            "$(jf "$out" '@.domains')" 94351
expect "status: blocking"           "$(jf "$out" '@.blocking')" disabled
expect "status: timer"              "$(jf "$out" '@.timer')" 42
expect "status: dashboard"          "$(jf "$out" '@.dashboard')" "https://192.168.1.1:8443/admin/"
expect "status: update available"   "$(jf "$out" '@.update_available')" true
expect "status: ftl version"        "$(jf "$out" '@.versions.ftl')" v6.9
expect "login: one login"           "$(cat $FAKE/logins)" 1
expect "login: password escaped"    "$(jsonfilter -s "$(head -n 1 $FAKE/auth.log)" -e '@.password')" "$(cat /etc/pihole/cli_pw)"
expect "login: session file 600"    "$(ls -l /tmp/luci-pihole.sid | cut -c1-10)" "-rw-------"
grep -q secret $FAKE/argv.log && fail "password on a command line" || pass "password never on a command line"
grep -q SID1 $FAKE/argv.log && fail "session id on a command line" || pass "session id never on a command line"

# --- the session is reused, and renewed when it expires --------------------
call status >/dev/null
expect "session reused"             "$(cat $FAKE/logins)" 1
rm -f $FAKE/valid_sid
out="$(call status)"
expect "expired session: new login" "$(cat $FAKE/logins)" 2
expect "expired session: data"      "$(jf "$out" '@.queries')" 1234

# --- FTL down: no API calls, no numbers -------------------------------------
touch $FAKE/ftl_down; : > $FAKE/argv.log
out="$(call status)"
expect "ftl down: running false"    "$(jf "$out" '@.running')" false
expect "ftl down: no queries"       "$(jf "$out" '@.queries')" ""
expect "ftl down: no API calls"     "$(wc -l < $FAKE/argv.log | tr -d ' ')" 0
rm -f $FAKE/ftl_down

# --- blocking ----------------------------------------------------------------
out="$(echo '{"enable":false,"seconds":300}' | call blocking)"
expect "pause: ok"                  "$(jf "$out" '@.ok')" true
expect "pause: blocking false"      "$(jf "$(tail -n 1 $FAKE/blocking.log)" '@.blocking')" false
expect "pause: timer 300"           "$(jf "$(tail -n 1 $FAKE/blocking.log)" '@.timer')" 300
timer_null() {
	case "$(tail -n 1 $FAKE/blocking.log | tr -d ' ')" in
		*'"timer":null'*) pass "$1" ;;
		*) fail "$1: $(tail -n 1 $FAKE/blocking.log)" ;;
	esac
}
echo '{"enable":true,"seconds":0}' | call blocking >/dev/null
expect "on: blocking true"          "$(jf "$(tail -n 1 $FAKE/blocking.log)" '@.blocking')" true
timer_null "on: timer null"
echo '{"enable":false,"seconds":"1;reboot"}' | call blocking >/dev/null
timer_null "bad seconds: no timer"

# --- top lists ---------------------------------------------------------------
out="$(call top)"
expect "top: domain"                "$(jf "$out" '@.domains[0].domain')" ads.example
expect "top: client"                "$(jf "$out" '@.clients[0].name')" phone

# --- blocklist update: one at a time, log without colours --------------------
printf '#!/bin/sh\nprintf "  \\033[32m[i]\\033[0m Pulling lists\\r  [i] Done.\\n"\nsleep 2\n' > /usr/bin/pihole
chmod +x /usr/bin/pihole
out="$(call gravity)"
expect "gravity: started"           "$(jf "$out" '@.ok')" true
out="$(call gravity)"
expect "gravity: second refused"    "$(jf "$out" '@.ok')" false
out="$(call status)"
expect "gravity: running"           "$(jf "$out" '@.gravity_running')" true
expect "gravity: log, no colours"   "$(jf "$out" '@.gravity_log[0]')" "[i] Pulling lists"
sleep 3
out="$(call status)"
expect "gravity: finished"          "$(jf "$out" '@.gravity_running')" false

# --- allow / block a domain ------------------------------------------------
dom() { printf '{"domain":"%s","list":"%s"}\n' "$1" "$2" | call domain; }
out="$(dom Ads.Example.COM allow)"
expect "allow: ok"                  "$(jf "$out" '@.ok')" true
expect "allow: lower case"          "$(jf "$out" '@.domain')" ads.example.com
expect "allow: endpoint"            "$(tail -n 1 $FAKE/domains.log | cut -d" " -f1)" /domains/allow/exact
expect "allow: body domain"         "$(jf "$(tail -n 1 $FAKE/domains.log | cut -d" " -f2-)" '@.domain')" ads.example.com
out="$(dom tracker.example deny)"
expect "block: endpoint"            "$(tail -n 1 $FAKE/domains.log | cut -d" " -f1)" /domains/deny/exact
out="$(dom dup.example allow)"
expect "duplicate: not ok"          "$(jf "$out" '@.ok')" false
expect "duplicate: message"         "$(jf "$out" '@.error')" "dup.example is already on this list"
n=$(wc -l < $FAKE/domains.log)
for bad in "bad domain" "a;reboot" "\$(reboot)" "-x.example" "x..example" ".example" "x.example." "" "$(printf 'a%.0s' $(seq 254))"; do
	out="$(dom "$bad" allow)"
	expect "invalid refused: $(echo "$bad" | cut -c1-20)" "$(jf "$out" '@.ok')" false
done
out="$(dom ok.example allowlist)"
expect "unknown list refused"       "$(jf "$out" '@.ok')" false
expect "invalid: no API calls"      "$(wc -l < $FAKE/domains.log)" "$n"
touch $FAKE/ftl_down
out="$(dom ok.example allow)"
expect "ftl down: refused"          "$(jf "$out" '@.error')" "Pi-hole is not running"
rm -f $FAKE/ftl_down

# --- Pi-hole on / off ----------------------------------------------------------
mkdir -p /etc/init.d
printf '#!/bin/sh\necho "$*" >> /tmp/fakeapi/init.log\n' > /etc/init.d/pihole; chmod +x /etc/init.d/pihole
: > $FAKE/init.log
out="$(echo '{"on":false}' | call power)"; sleep 2
expect "off: ok"                    "$(jf "$out" '@.ok')" true
expect "off: enabled 0"             "$(uci -q get pihole.main.enabled)" 0
expect "off: restarted"             "$(cat $FAKE/init.log)" restart
out="$(echo '{"on":"maybe"}' | call power)"
expect "bad value refused"          "$(jf "$out" '@.ok') $(uci -q get pihole.main.enabled)" "false 0"
out="$(echo '{"on":true}' | call power)"; sleep 2
expect "on: enabled 1"              "$(uci -q get pihole.main.enabled)" 1

# --- plain HTTP dashboard -----------------------------------------------------
uci set pihole.main.web_https=0; uci commit pihole
out="$(call status)"
expect "dashboard over http"        "$(jf "$out" '@.dashboard')" "http://192.168.1.1:8080/admin/"

[ "$fails" = 0 ]
