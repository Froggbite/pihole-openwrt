# Pi-hole API on the router, for scripts running as root. Sourced by the
# LuCI backend (luci.pihole) and the device groups tool.
# SPDX-License-Identifier: EUPL-1.2
#
# Logs in with the CLI password FTL writes to /etc/pihole/cli_pw (renewed on
# every FTL start). The password and the session id stay in root-only files
# and are never put on a command line.
#
#   api METHOD PATH [JSON]   one request; reply body in $BODY, status in $code
#   jget FILTER / jnum FILTER   read the reply with jsonfilter

. /usr/share/libubox/jshn.sh

CLI_PW="${CLI_PW:-/etc/pihole/cli_pw}"
SID_HDR="${SID_HDR:-/tmp/luci-pihole.sid}"
BODY="${BODY:-/tmp/pihole-api.$$}"

opt() {
	local v
	v="$(uci -q get "pihole.main.$1")"
	echo "${v:-$2}"
}

api_url() { echo "http://127.0.0.1:$(opt web_port 8080)/api$1"; }

# One request; the response body ends up in $BODY, the status in $code
api_req() {
	local method="$1" path="$2" data="$3"
	[ -f "$SID_HDR" ] || (umask 077; : > "$SID_HDR")
	if [ -n "$data" ]; then
		code=$(echo "$data" | curl -s -m 3 -o "$BODY" -w '%{http_code}' \
			-X "$method" -H "@$SID_HDR" -H 'Content-Type: application/json' \
			--data @- "$(api_url "$path")")
	else
		code=$(curl -s -m 3 -o "$BODY" -w '%{http_code}' \
			-X "$method" -H "@$SID_HDR" "$(api_url "$path")")
	fi
}

# Log in with the CLI password and keep the session id for later calls
login() {
	local sid
	[ -r "$CLI_PW" ] || return 1
	# Built in a subshell, so a reply being assembled with jshn is kept
	code=$( (json_init; json_add_string password "$(cat "$CLI_PW")"; json_dump) |
		curl -s -m 3 -o "$BODY" -w '%{http_code}' -X POST \
		-H 'Content-Type: application/json' --data @- "$(api_url /auth)")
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

# A whole number from the response, 0 if missing
jnum() {
	local v
	v="$(jget "$1")"
	v="${v%%.*}"
	case "$v" in
		''|*[!0-9]*) echo 0 ;;
		*) echo "$v" ;;
	esac
}

# Percent-encodes an item for a URL path (a MAC, ":ifname" or a blocklist URL).
# Plain sed, because OpenWrt's BusyBox has no od or hexdump. Covers every
# character the groups tool accepts; letters, digits and . _ ~ - stay as they are.
urlenc() {
	printf '%s' "$1" | sed -e 's/%/%25/g' -e 's/ /%20/g' -e 's/!/%21/g' \
		-e 's/"/%22/g' -e 's/#/%23/g' -e 's/\$/%24/g' -e 's/&/%26/g' \
		-e "s/'/%27/g" -e 's/(/%28/g' -e 's/)/%29/g' -e 's/\*/%2A/g' \
		-e 's/+/%2B/g' -e 's/,/%2C/g' -e 's|/|%2F|g' -e 's/:/%3A/g' \
		-e 's/;/%3B/g' -e 's/=/%3D/g' -e 's/?/%3F/g' -e 's/@/%40/g' \
		-e 's/\[/%5B/g' -e 's/\]/%5D/g'
}
