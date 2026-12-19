# Pi-hole API on the router, for scripts running as root. Sourced by the
# LuCI backend (luci.pihole) and the device groups tool.
# SPDX-License-Identifier: EUPL-1.2
#
# Logs in with the CLI password FTL writes to /etc/pihole/cli_pw (renewed on
# every FTL start). The password and the session id stay in root-only files
# and are never put on a command line.
#
#   api METHOD PATH [JSON]   one request; reply body in $BODY, status in $code
#   jget FILTER                 read the reply with jsonfilter

type json_init >/dev/null 2>&1 || . /usr/share/libubox/jshn.sh

CLI_PW="${CLI_PW:-/etc/pihole/cli_pw}"
SID_HDR="${SID_HDR:-/tmp/luci-pihole.sid}"
BODY="${BODY:-/tmp/pihole-api.$$}"

opt() {
	local v
	v="$(uci -q get "pihole.main.$1")"
	echo "${v:-$2}"
}

# The API's address in $API_BASE, looked up once
api_base() { : "${API_BASE:=http://127.0.0.1:$(opt web_port 8080)/api}"; }

# One request; the response body ends up in $BODY, the status in $code
api_req() {
	local method="$1" path="$2" data="$3"
	api_base
	[ -f "$SID_HDR" ] || (umask 077; : > "$SID_HDR")
	if [ -n "$data" ]; then
		code=$(echo "$data" | curl -s -m 3 -o "$BODY" -w '%{http_code}' \
			-X "$method" -H "@$SID_HDR" -H 'Content-Type: application/json' \
			--data @- "$API_BASE$path")
	else
		code=$(curl -s -m 3 -o "$BODY" -w '%{http_code}' \
			-X "$method" -H "@$SID_HDR" "$API_BASE$path")
	fi
}

# Log in with the CLI password and keep the session id for later calls
login() {
	local sid
	[ -r "$CLI_PW" ] || return 1
	api_base
	# Built in a subshell, so a reply being assembled with jshn is kept
	code=$( (json_init; json_add_string password "$(cat "$CLI_PW")"; json_dump) |
		curl -s -m 3 -o "$BODY" -w '%{http_code}' -X POST \
		-H 'Content-Type: application/json' --data @- "$API_BASE/auth")
	sid="$(jsonfilter -i "$BODY" -e '@.session.sid' 2>/dev/null)"
	(
		umask 077
		if [ -n "$sid" ] && [ "$sid" != null ]; then
			echo "X-FTL-SID: $sid" > "$SID_HDR"
		else
			: > "$SID_HDR"	# no password set: no session needed
		fi
	)
	[ "$(jsonfilter -i "$BODY" -e '@.session.valid' 2>/dev/null)" = true ]
}

# Request with one new login when the cached session has expired
api() {
	api_req "$@"
	if [ "$code" = 401 ]; then
		login && api_req "$@"
	fi
	[ "$code" -ge 200 ] 2>/dev/null && [ "$code" -lt 300 ]
}

jget() { jsonfilter -i "$BODY" -e "$1" 2>/dev/null; }

# A whole number from the reply, 0 if missing. Only for luci-app-pihole up to
# r8, which still works when just the other packages are upgraded
jnum() {
	local v
	v="$(jget "$1")"
	v="${v%%.*}"
	case "$v" in
		''|*[!0-9]*) echo 0 ;;
		*) echo "$v" ;;
	esac
}
