#!/bin/sh
# The blocklist update queue, with a fake resolver, database and updater.
# SPDX-License-Identifier: EUPL-1.2

JOB="$1/net/pihole/files/gravity-job"
F="$(mktemp -d)"
trap 'rm -rf "$F"' EXIT
export F PIHOLE_RAM="$F/ram" PIHOLE_GRAVITY_STATE="$F/state" PIHOLE_GRAVITY_LOG="$F/log" \
	PIHOLE_FTL="$F/bin/ftl" PIHOLE_CLI="$F/bin/pihole" PATH="$F/bin:$PATH"
fails=0
expect() { # name actual wanted
	if [ "$2" = "$3" ]; then echo "  PASS $1"
	else echo "  FAIL $1: got '$2', want '$3'"; fails=$((fails + 1)); fi
}
job() { sh "$JOB" "$@"; }
updates() { grep -c . "$F/updates"; }
changes() { grep -c . "$F/changes"; }
requests() { ls "$F/state" | grep -v '^lock$' | tr '\n' ' '; }
state() { if job running; then echo running; else echo idle; fi; }
wait_for() { for _ in $(seq 20); do "$@" && return 0; sleep 1; done; return 1; }
started() { [ "$(updates)" -ge "$1" ]; }
idle() { ! job running; }

mkdir -p "$F/bin" "$F/ram" /etc/config
printf "config pihole 'main'\n" > /etc/config/pihole
: > "$F/updates"; : > "$F/changes"
# DNS answers unless $F/dns-down; an update lasts while $F/hold exists and
# writes the database named in $F/builds
cat > "$F/bin/nslookup" <<'EOS'
#!/bin/sh
[ ! -e "$F/dns-down" ]
EOS
cat > "$F/bin/pihole" <<'EOS'
#!/bin/sh
echo "$1" >> "$F/updates"
while [ -e "$F/hold" ]; do sleep 1; done
[ ! -e "$F/builds" ] || echo data > "$(cat "$F/builds")"
EOS
# total_changes(): 1, or 0 when $F/unchanged exists
cat > "$F/bin/ftl" <<'EOS'
#!/bin/sh
if [ -e "$F/unchanged" ]; then echo 0; else echo "$2" >> "$F/changes"; echo 1; fi
EOS
printf '#!/bin/sh\nexit 0\n' > "$F/bin/logger"
chmod +x "$F/bin/"*

expect "nothing running" "$(state)" idle

# An update started elsewhere: gravity.sh holds the lock
: > "$F/ram/gravity.lock"
exec 5<"$F/ram/gravity.lock"; flock -x 5
expect "an update from the command line is seen" "$(state)" running
out="$(job start)"; expect "start: refused meanwhile" "$? $out" "1 A blocklist update is already running"
exec 5<&-

# The update below would wait behind $F/hold: these return at once
: > "$F/hold"
out="$(job start)"; expect "start: returns while the update runs" "$? $(state)" "0 running"
wait_for started 1
job start >/dev/null; expect "start: one at a time" "$?" 1
job queue; job queue
rm "$F/hold"; wait_for started 2; wait_for idle
expect "two requests during an update make one more" "$(updates)" 2

# First download, with Pi-hole restarted while it runs
echo "$F/gravity.db" > "$F/builds"; : > "$F/hold"
job missing "$F/gravity.db"; wait_for started 3
job missing "$F/gravity.db"; job resume
rm "$F/hold"; wait_for idle
expect "a restart during the first download adds no second one" "$(updates)" 3
rm "$F/gravity.db" "$F/builds"
job missing "$F/gravity.db"; wait_for started 4; wait_for idle
expect "a failed first download is tried again at the next start" "$(updates)" 4

# The list of encrypted DNS servers
echo data > "$F/usb.db"
: > "$F/unchanged"; job doh 1 "$F/usb.db"; wait_for idle
expect "doh: already so, no update" "$(updates) $(requests)" "4 "
rm "$F/unchanged"
job doh 0 "$F/usb.db"
expect "doh: changed before it returns, in that database" "$(cat "$F/changes")" "$F/usb.db"
wait_for started 5; wait_for idle
expect "doh: then one update" "$(updates)" 5
job doh 1 "$F/none.db"; expect "doh: no database yet, nothing to do" "$? $(changes)" "0 1"
: > "$F/hold"; job queue; wait_for started 6
job doh 1 "$F/usb.db"
expect "doh: waits for a running update" "$(changes)" 1
rm "$F/hold"; wait_for started 7; wait_for idle
expect "doh: and is done after it" "$(changes) $(updates)" "2 7"

# Paused: the USB drive is missing
echo "the USB drive is missing" > "$F/ram/gravity-paused"
out="$(job start)"; expect "paused: start says why" "$? $out" "1 Blocklist updates are paused: the USB drive is missing"
job doh 1 "$F/usb.db"
expect "paused: doh still switches the list" "$(changes) $(requests)" "3 "
job queue; sleep 2
expect "paused: a request waits" "$(updates) $(requests)" "7 pending "
rm "$F/ram/gravity-paused"
job resume; wait_for started 8; wait_for idle
expect "resume: done after the pause" "$(updates) $(requests)" "8 "

job resume; sleep 1
expect "resume: nothing to do" "$(updates)" 8
job doh 2 "$F/usb.db"; expect "doh: refuses other values" "$?" 1
job nonsense 2>/dev/null; expect "unknown command" "$?" 1

[ "$fails" = 0 ]
