#!/bin/sh
# Device groups: the groups tool (save, apply, info) and the LuCI methods
# against a fake Pi-hole API that keeps groups, clients and blocklists in
# files. Uses the container's real uci, jshn and jsonfilter.
# SPDX-License-Identifier: EUPL-1.2

REPO="$1"
TOOL="$REPO/net/pihole/files/groups"
PLUGIN="$REPO/luci/luci-app-pihole/root/usr/libexec/rpcd/luci.pihole"
S=/tmp/fakegroups
fails=0

pass() { echo "  PASS $1"; }
fail() { echo "  FAIL $1"; fails=$((fails + 1)); }
expect() { # name actual wanted
	if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: got '$2', want '$3'"; fi
}
jf() { jsonfilter -s "$1" -e "$2"; }

rm -rf "$S"; mkdir -p "$S/bin" /etc/pihole /etc/config
echo secret > /etc/pihole/cli_pw
rm -f /tmp/luci-pihole.sid
export PIHOLE_LEASES="$S/leases" PIHOLE_GROUPS_TOOL="$TOOL"
PATH="$S/bin:$PATH"; export PATH

# --- fake Pi-hole API -----------------------------------------------------------
# groups:  id|name|comment|enabled      clients: client|comment|groups (a,b)
# lists:   address|type|comment|enabled|groups
cat > "$S/bin/curl" <<'EOF'
#!/bin/sh
S=/tmp/fakegroups
. /usr/share/libubox/jshn.sh
out=/dev/stdout; method=GET; data=; url=
while [ $# -gt 0 ]; do
	case "$1" in
		-o) out=$2; shift ;;
		-X) method=$2; shift ;;
		-H) shift ;;
		--data) [ "$2" = @- ] && data="$(cat)"; shift ;;
		-w|-m) shift ;;
		-s) ;;
		*) url=$1 ;;
	esac
	shift
done
path="${url#*/api}"; path="${path%%\?*}"
echo "$method $path" >> $S/calls
[ -e $S/down ] && { printf '000'; exit 7; }
reply() { printf '%s' "$2" > "$out"; printf '%s' "$1"; exit 0; }
dec() { printf "$(echo "$1" | sed 's/%/\\x/g')"; }
jd() { printf '%s' "$data" | jsonfilter -e "$1" 2>/dev/null; }
csv() { printf '%s' "$data" | jsonfilter -e '@.groups[*]' 2>/dev/null | tr '\n' ',' | sed 's/,$//'; }
en() { [ "$(jd @.enabled)" = false ] && echo 0 || echo 1; }
arr() { json_add_array groups; for g in $(echo "$1" | tr ',' ' '); do json_add_int "" "$g"; done; json_close_array; }
# Drop group id $1 from the groups column of clients and lists
cascade() {
	awk -F'|' -v OFS='|' -v g="$1" '{ n = split($3, a, ","); s = ""; for (i = 1; i <= n; i++) if (a[i] != g) s = s (s == "" ? "" : ",") a[i]; $3 = s; print }' $S/clients > $S/t && mv $S/t $S/clients
	awk -F'|' -v OFS='|' -v g="$1" '{ n = split($5, a, ","); s = ""; for (i = 1; i <= n; i++) if (a[i] != g) s = s (s == "" ? "" : ",") a[i]; $5 = s; print }' $S/lists > $S/t && mv $S/t $S/lists
}
case "$method $path" in
	"POST /auth") reply 200 '{"session":{"valid":true,"sid":"s1"}}' ;;
	"GET /groups")
		json_init; json_add_array groups
		while IFS='|' read -r id name comment e; do
			json_add_object; json_add_int id "$id"; json_add_string name "$name"
			json_add_string comment "$comment"; json_add_boolean enabled "$e"; json_close_object
		done < $S/groups
		json_close_array; reply 200 "$(json_dump)" ;;
	"PUT /groups/"*)
		name="$(dec "${path#/groups/}")"
		id="$(awk -F'|' -v n="$name" '$2 == n { print $1 }' $S/groups)"
		[ -n "$id" ] || id=$(( $(cut -d'|' -f1 $S/groups | sort -n | tail -n 1) + 1 ))
		grep -v "^$id|" $S/groups > $S/t
		echo "$id|$name|$(jd @.comment)|$(en)" >> $S/t; mv $S/t $S/groups
		reply 200 '{}' ;;
	"POST /groups:batchDelete")
		for name in $(jd '@[*].item'); do
			id="$(awk -F'|' -v n="$name" '$2 == n { print $1 }' $S/groups)"
			[ -n "$id" ] || continue
			grep -v "^$id|" $S/groups > $S/t; mv $S/t $S/groups; cascade "$id"
		done
		reply 204 '' ;;
	"GET /clients")
		json_init; json_add_array clients; i=1
		while IFS='|' read -r c comment g; do
			json_add_object; json_add_int id "$i"; json_add_string client "$c"
			json_add_string comment "$comment"; arr "$g"; json_close_object; i=$((i + 1))
		done < $S/clients
		json_close_array; reply 200 "$(json_dump)" ;;
	"PUT /clients/"*)
		c="$(dec "${path#/clients/}")"
		awk -F'|' -v c="$c" '$1 != c' $S/clients > $S/t
		echo "$c|$(jd @.comment)|$(csv)" >> $S/t; mv $S/t $S/clients
		reply 200 '{}' ;;
	"POST /clients:batchDelete")
		jd '@[*].item' > $S/items
		awk -F'|' 'NR == FNR { d[$0] = 1; next } !($1 in d)' $S/items $S/clients > $S/t; mv $S/t $S/clients
		reply 204 '' ;;
	"GET /lists")
		json_init; json_add_array lists; i=1
		while IFS='|' read -r a t comment e g; do
			json_add_object; json_add_int id "$i"; json_add_string address "$a"; json_add_string type "$t"
			json_add_string comment "$comment"; json_add_boolean enabled "$e"; arr "$g"; json_close_object; i=$((i + 1))
		done < $S/lists
		json_close_array; reply 200 "$(json_dump)" ;;
	"PUT /lists/"*)
		a="$(dec "${path#/lists/}")"
		awk -F'|' -v a="$a" '$1 != a' $S/lists > $S/t
		echo "$a|$(jd @.type)|$(jd @.comment)|$(en)|$(csv)" >> $S/t; mv $S/t $S/lists
		reply 200 '{}' ;;
	"POST /lists:batchDelete")
		jd '@[*].item' > $S/items
		awk -F'|' 'NR == FNR { d[$0] = 1; next } !($1 in d)' $S/items $S/lists > $S/t; mv $S/t $S/lists
		reply 204 '' ;;
esac
reply 404 '{"error":{"key":"not_found"}}'
EOF
printf '#!/bin/sh\nexit 0\n' > "$S/bin/logger"
chmod +x "$S/bin/"*

SB=https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts
ADULT=https://raw.githubusercontent.com/StevenBlack/hosts/master/alternates/porn-only/hosts
# Before: what a user made in the dashboard
printf '0|Default|The default group|1\n5|Teens|made in the dashboard|1\n' > "$S/groups"
printf '192.168.1.50|mine|5\n' > "$S/clients"
printf '%s|block|Migrated from /etc/pihole/adlists.list|1|0\n' "$SB" > "$S/lists"

cat > /etc/config/network <<'EOF'
config interface 'loopback'
	option device 'lo'
config interface 'lan'
	option device 'br-lan'
config interface 'guest'
	option device 'br-guest'
config interface 'wan'
	option device 'eth0'
EOF
printf "config pihole 'main'\n\toption enabled '1'\n\toption web_port '8080'\n" > /etc/config/pihole
cat > "$S/leases" <<'EOF'
1797256371 aa:bb:cc:dd:ee:01 192.168.1.101 kids-tablet 01:aa:bb:cc:dd:ee:01
1797256371 aa:bb:cc:dd:ee:02 192.168.1.102 work-laptop *
EOF

gid() { awk -F'|' -v n="$1" '$2 == n { print $1 }' "$S/groups"; }
client_groups() { awk -F'|' -v c="$1" '$1 == c { print $3 }' "$S/clients"; }
list_groups() { awk -F'|' -v a="$1" '$1 == a { print $5 }' "$S/lists"; }
list_comment() { awk -F'|' -v a="$1" '$1 == a { print $3 }' "$S/lists"; }
save() { echo "$1" | sh "$TOOL" save; }

# --- save and apply -------------------------------------------------------------
G1='{"groups":[
 {"id":"kids","name":"Kids","enabled":true,"normal_lists":true,"extra":["adult"],"url":["https://lists.example/kids.txt"],"device":["aa:bb:cc:dd:ee:01"],"network":[]},
 {"id":"work","name":"Work","enabled":true,"normal_lists":false,"extra":[],"url":[],"device":["AA:BB:CC:DD:EE:02"],"network":[]},
 {"id":"guests","name":"Guests","enabled":true,"normal_lists":true,"extra":[],"url":[],"device":[],"network":["guest"]}]}'
out="$(save "$(echo "$G1" | tr -d '\n')")"; rc=$?
expect "save: new lists -> exit 2"      "$rc" 2
expect "save: config written"           "$(uci -q get pihole.kids.name) $(uci -q get pihole.work.normal_lists) $(uci -q get pihole.guests.network)" "Kids 0 guest"
expect "save: MAC upper-cased"          "$(uci -q get pihole.kids.device)" "AA:BB:CC:DD:EE:01"
K=$(gid openwrt-kids); W=$(gid openwrt-work); GU=$(gid openwrt-guests)
expect "apply: three openwrt groups"    "$([ -n "$K" ] && [ -n "$W" ] && [ -n "$GU" ] && echo yes)" yes
expect "apply: group comment"           "$(awk -F'|' -v n=openwrt-kids '$2 == n { print $3 }' "$S/groups" | cut -c1-14)" "OpenWrt: Kids "
expect "apply: Strict-like = Default + group" "$(client_groups AA:BB:CC:DD:EE:01)" "0,$K"
expect "apply: unfiltered = only its group"   "$(client_groups AA:BB:CC:DD:EE:02)" "$W"
expect "apply: network by its device"   "$(client_groups :br-guest)" "0,$GU"
expect "apply: adult list for kids"     "$(list_groups "$ADULT") $(list_comment "$ADULT" | cut -c1-8)" "$K OpenWrt:"
expect "apply: pasted URL for kids"     "$(list_groups https://lists.example/kids.txt)" "$K"
expect "apply: user's list untouched"   "$(list_groups "$SB")" 0
expect "apply: user's group untouched"  "$(awk -F'|' '$1 == 5' "$S/groups")" "5|Teens|made in the dashboard|1"
expect "apply: user's client untouched" "$(awk -F'|' '$1 == "192.168.1.50"' "$S/clients")" "192.168.1.50|mine|5"

: > "$S/calls"
out="$(sh "$TOOL" apply --wait)"; rc=$?
expect "apply again: nothing new -> 0"  "$rc" 0
expect "apply again: no writes" "$(grep -cE '^(POST|PUT) /(groups|clients|lists)' "$S/calls")" 0
expect "startup reuses its first successful group snapshot" "$(grep -c '^GET /groups$' "$S/calls")" 1

# --- dashboard edits are undone ---------------------------------------------------
sed -i "s/^$K|openwrt-kids|[^|]*|1$/$K|openwrt-kids|renamed|0/" "$S/groups"
awk -F'|' -v OFS='|' '$1 == "AA:BB:CC:DD:EE:02" { $3 = "0" } 1' "$S/clients" > "$S/t"; mv "$S/t" "$S/clients"
sh "$TOOL" apply >/dev/null
expect "undo: group enabled again"      "$(awk -F'|' -v n=openwrt-kids '$2 == n { print $4 }' "$S/groups")" 1
expect "undo: client groups restored"   "$(client_groups AA:BB:CC:DD:EE:02)" "$W"

# --- a group shares a list you added yourself -------------------------------------
uci add_list pihole.kids.url="$SB"; uci commit pihole
sh "$TOOL" apply >/dev/null
expect "shared list: group added"       "$(list_groups "$SB")" "0,$K"
expect "shared list: comment kept"      "$(list_comment "$SB")" "Migrated from /etc/pihole/adlists.list"

# --- removing things ----------------------------------------------------------------
out="$(save '{"groups":[{"id":"kids","name":"Kids","enabled":true,"normal_lists":true,"extra":[],"url":[],"device":["AA:BB:CC:DD:EE:01"],"network":[]}]}')"; rc=$?
expect "remove: exit 0"                 "$rc" 0
expect "remove: groups deleted"         "$(gid openwrt-work)$(gid openwrt-guests)" ""
expect "remove: their clients deleted"  "$(client_groups AA:BB:CC:DD:EE:02)$(client_groups :br-guest)" ""
expect "remove: our lists deleted"      "$(list_groups "$ADULT")$(list_groups https://lists.example/kids.txt)" ""
expect "remove: user's list back to Default" "$(list_groups "$SB")" 0
expect "remove: user's list kept"       "$(grep -c "^$SB|" "$S/lists")" 1
expect "remove: config sections gone"   "$(uci -q get pihole.work)$(uci -q get pihole.guests)" ""
expect "remove: old lists gone from config" "$(uci -q get pihole.kids.extra)$(uci -q get pihole.kids.url)" ""
expect "remove: device kept"            "$(uci -q get pihole.kids.device)" "AA:BB:CC:DD:EE:01"
[ -z "$(list_groups "$ADULT")" ] || { echo "  -- config:"; uci show pihole | grep kids; echo "  -- lists:"; cat "$S/lists"; }

# A disabled group: its devices go back to normal blocking
out="$(save '{"groups":[{"id":"kids","name":"Kids","enabled":false,"normal_lists":true,"extra":[],"url":[],"device":["AA:BB:CC:DD:EE:01"],"network":[]}]}')"
expect "disabled: group kept, off"      "$(awk -F'|' -v n=openwrt-kids '$2 == n { print $4 }' "$S/groups")" 0
expect "disabled: device released"      "$(client_groups AA:BB:CC:DD:EE:01)" ""

# --- refused input changes nothing ------------------------------------------------
before="$(uci export pihole)"
bad() { # name json-of-one-group
	out="$(save "{\"groups\":[$2]}")"; rc=$?
	expect "refused: $1" "$rc $([ "$(uci export pihole)" = "$before" ] && echo unchanged)" "1 unchanged"
}
base='"enabled":true,"normal_lists":true,"extra":[],"url":[],"network":[]'
bad "bad MAC"           "{\"id\":\"a\",\"name\":\"A\",$base,\"device\":[\"aa:bb\"]}"
bad "MAC with command"  "{\"id\":\"a\",\"name\":\"A\",$base,\"device\":[\"\$(reboot)\"]}"
bad "id main"           "{\"id\":\"main\",\"name\":\"A\",$base,\"device\":[]}"
bad "id with dots"      "{\"id\":\"a.b\",\"name\":\"A\",$base,\"device\":[]}"
bad "name with quote"   "{\"id\":\"a\",\"name\":\"A'b\",$base,\"device\":[]}"
bad "unknown extra"     "{\"id\":\"a\",\"name\":\"A\",\"enabled\":true,\"normal_lists\":true,\"extra\":[\"x\"],\"url\":[],\"network\":[],\"device\":[]}"
bad "URL with command"  "{\"id\":\"a\",\"name\":\"A\",\"enabled\":true,\"normal_lists\":true,\"extra\":[],\"url\":[\"https://x.example/\$(reboot)\"],\"network\":[],\"device\":[]}"
bad "URL with quote"    "{\"id\":\"a\",\"name\":\"A\",\"enabled\":true,\"normal_lists\":true,\"extra\":[],\"url\":[\"https://x.example/'a\"],\"network\":[],\"device\":[]}"
bad "ftp URL"           "{\"id\":\"a\",\"name\":\"A\",\"enabled\":true,\"normal_lists\":true,\"extra\":[],\"url\":[\"ftp://x.example/a\"],\"network\":[],\"device\":[]}"
out="$(save 'not json')"; rc=$?
expect "refused: not JSON"             "$rc $([ "$(uci export pihole)" = "$before" ] && echo unchanged)" "1 unchanged"
out="$(save '{"groups":[{"id":"a","name":"A","enabled":true,"normal_lists":true,"extra":[],"url":[],"network":["nope"],"device":[]}]}')"; rc=$?
expect "refused: unknown network"       "$rc $(echo "$out" | grep -c 'no network')" "1 1"
out="$(save '{"groups":[{"id":"a","name":"A","enabled":true,"normal_lists":true,"extra":[],"url":[],"network":[],"device":["AA:BB:CC:DD:EE:09"]},{"id":"b","name":"B","enabled":true,"normal_lists":true,"extra":[],"url":[],"network":[],"device":["aa:bb:cc:dd:ee:09"]}]}')"; rc=$?
expect "refused: device in two groups"  "$rc $(echo "$out" | grep -c 'more than one group')" "1 1"
expect "refused: config unchanged"      "$(uci export pihole)" "$before"

# A hand-edited config with a device in two groups: the first group wins
uci set pihole.kids.enabled=1
uci set pihole.dup=group; uci set pihole.dup.name=Dup; uci add_list pihole.dup.device=AA:BB:CC:DD:EE:01; uci commit pihole
out="$(sh "$TOOL" apply)"
expect "hand-edited duplicate: warned"  "$(echo "$out" | grep -c 'more than one group')" 1
expect "hand-edited duplicate: first wins" "$(client_groups AA:BB:CC:DD:EE:01)" "0,$(gid openwrt-kids)"
uci delete pihole.dup; uci commit pihole

# --- info ---------------------------------------------------------------------------
out="$(sh "$TOOL" info)"
expect "info: devices from leases"      "$(jf "$out" '@.devices[*].mac' | tr '\n' ' ')" "AA:BB:CC:DD:EE:01 AA:BB:CC:DD:EE:02 "
expect "info: device's group"           "$(jf "$out" '@.devices[0].group') $(jf "$out" '@.devices[1].name')" "kids work-laptop"
expect "info: networks without wan"     "$(jf "$out" '@.networks[*].id' | tr '\n' ' ')" "lan guest "
expect "info: four ready-made lists"    "$(jf "$out" '@.presets[*].id' | tr '\n' ' ')" "adult gambling social pro "
expect "info: groups"                   "$(jf "$out" '@.groups[0].id') $(jf "$out" '@.groups[0].device[0]')" "kids AA:BB:CC:DD:EE:01"

# --- Pi-hole not running ----------------------------------------------------------------
touch "$S/down"
out="$(sh "$TOOL" apply)"; rc=$?
expect "API down: error"                "$rc $(echo "$out" | grep -c 'not answering')" "1 1"
rm -f "$S/down"

# --- LuCI methods -------------------------------------------------------------------------
printf '#!/bin/sh\nexit 1\n' > "$S/bin/ubus"; chmod +x "$S/bin/ubus"
call() { sh "$PLUGIN" call "$@"; }
rm -f /tmp/pihole/gravity-paused

out="$(call groups_info)"
expect "rpcd groups_info"               "$(jf "$out" '@.devices[0].mac') $([ -n "$(jf "$out" '@.flash_free_kb')" ] && echo space)" "AA:BB:CC:DD:EE:01 space"
out="$(echo '{"groups":[{"id":"kids","name":"Kids","enabled":true,"normal_lists":true,"extra":[],"url":["https://lists.example/new.txt"],"device":["AA:BB:CC:DD:EE:01"],"network":[]}]}' | call groups_save)"
expect "rpcd groups_save: ok"           "$(jf "$out" '@.ok')" true
expect "rpcd groups_save: update started" "$(jf "$out" '@.gravity_started')" true
mkdir -p /tmp/pihole; echo "the USB drive is missing" > /tmp/pihole/gravity-paused
out="$(echo '{"groups":[{"id":"kids","name":"Kids","enabled":true,"normal_lists":true,"extra":["social"],"url":[],"device":["AA:BB:CC:DD:EE:01"],"network":[]}]}' | call groups_save)"
expect "rpcd groups_save: update paused" "$(jf "$out" '@.ok') $(jf "$out" '@.gravity_error' | grep -c paused)" "true 1"
rm -f /tmp/pihole/gravity-paused
out="$(echo '{"groups":[{"id":"kids","name":"Kids","enabled":true,"normal_lists":true,"extra":[],"url":[],"device":["nope"],"network":[]}]}' | call groups_save)"
expect "rpcd groups_save: refused"      "$(jf "$out" '@.ok') $(jf "$out" '@.error' | grep -c 'not a MAC')" "false 1"
touch "$S/down"
out="$(echo '{"groups":[{"id":"kids","name":"Kids","enabled":true,"normal_lists":true,"extra":[],"url":[],"device":["AA:BB:CC:DD:EE:01"],"network":[]}]}' | call groups_save)"
expect "rpcd groups_save: saved, applied later" "$(jf "$out" '@.ok') $(jf "$out" '@.notice' | grep -c 'not answering')" "true 1"
rm -f "$S/down"

[ "$fails" = 0 ]
