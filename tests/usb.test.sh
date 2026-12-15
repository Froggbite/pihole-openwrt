#!/bin/sh
# USB storage: the shared state checks, the USB tool (list, format, use,
# release, eject), the failsafe's drive checks, the service's choice of
# paths, and the LuCI methods. Fake drives, block, mkfs, dd, mount and df;
# the container's real uci, jshn and jsonfilter.
# SPDX-License-Identifier: EUPL-1.2

REPO="$1"
LIB="$REPO/net/pihole/files/usb-lib.sh"
TOOL="$REPO/net/pihole-usb/files/usb"
PLUGIN="$REPO/luci/luci-app-pihole/root/usr/libexec/rpcd/luci.pihole"
F=/tmp/usbtest
MNT=$F/mnt/pihole
fails=0

pass() { echo "  PASS $1"; }
fail() { echo "  FAIL $1"; fails=$((fails + 1)); }
expect() { # name actual wanted
	if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: got '$2', want '$3'"; fi
}
jf() { jsonfilter -s "$1" -e "$2"; }

rm -rf "$F"
mkdir -p "$F/bin" "$F/etc" "$F/ram" "$F/mnt" /etc/config /etc/init.d
export PIHOLE_USB_LIB="$LIB" PIHOLE_USB_MNT="$MNT" PIHOLE_RAM="$F/ram" \
	PIHOLE_USB_BUSY="$F/busy" PIHOLE_PROC_MOUNTS="$F/mounts" PIHOLE_SYS_BLOCK="$F/sys" \
	PIHOLE_ETC="$F/etc" PIHOLE_INIT="$F/bin/init" PIHOLE_MEMINFO="$F/meminfo" \
	PIHOLE_USB_TOOL="$TOOL"
PATH="$F/bin:$PATH"; export PATH

# --- fake system --------------------------------------------------------------
# Drives: sda (USB, empty), sdb (SATA), sdc (USB with a FAT partition)
mkdir -p "$F/devices/usb2/2-1/host0/0:0:0:0" "$F/devices/ata1/host1/1:0:0:0" \
	"$F/devices/usb2/2-2/host2/2:0:0:0" "$F/sys/sda" "$F/sys/sdb" "$F/sys/sdc/sdc1"
ln -s "$F/devices/usb2/2-1/host0/0:0:0:0" "$F/sys/sda/device"
ln -s "$F/devices/ata1/host1/1:0:0:0" "$F/sys/sdb/device"
ln -s "$F/devices/usb2/2-2/host2/2:0:0:0" "$F/sys/sdc/device"
echo 62500000 > "$F/sys/sda/size"; echo 2000000 > "$F/sys/sdb/size"; echo 4000000 > "$F/sys/sdc/size"
printf 'SanDisk \n' > "$F/devices/usb2/2-1/host0/0:0:0:0/vendor"
printf 'Ultra   \n' > "$F/devices/usb2/2-1/host0/0:0:0:0/model"
echo '/dev/sdc1: UUID="AB-CD" LABEL="PHOTOS" TYPE="vfat"' > "$F/blockinfo"
echo '/dev/sda1 /mnt/sda1 vfat rw,relatime 0 0' > "$F/mounts"
printf 'MemTotal: 120000 kB\nMemAvailable: 60000 kB\n' > "$F/meminfo"
# Free space in KB: the drive, and the flash (/etc/pihole)
echo 25000000 > "$F/usb.avail"; echo 5000 > "$F/flash.avail"

cat > "$F/bin/block" <<'EOF'
#!/bin/sh
F=/tmp/usbtest
echo "block $*" >> $F/calls
case "$1" in
	info) cat $F/blockinfo ;;
	mount) [ "$(uci -q get fstab.pihole_usb.enabled)" = 1 ] &&
		echo "/dev/sda $PIHOLE_USB_MNT ext4 rw,noatime 0 0" >> $F/mounts ;;
esac
EOF
cat > "$F/bin/mkfs.ext4" <<'EOF'
#!/bin/sh
echo "mkfs.ext4 $*" >> /tmp/usbtest/calls
echo '/dev/sda: UUID="1111-2222" LABEL="pihole" TYPE="ext4"' >> /tmp/usbtest/blockinfo
EOF
cat > "$F/bin/dd" <<'EOF'
#!/bin/sh
echo "dd $*" >> /tmp/usbtest/calls
EOF
cat > "$F/bin/umount" <<'EOF'
#!/bin/sh
F=/tmp/usbtest
echo "umount $*" >> $F/calls
grep -v " $1 " $F/mounts > $F/mounts.new; mv $F/mounts.new $F/mounts
EOF
cat > "$F/bin/mount" <<'EOF'
#!/bin/sh
echo "mount $*" >> /tmp/usbtest/calls
exit 1
EOF
cat > "$F/bin/df" <<'EOF'
#!/bin/sh
F=/tmp/usbtest
for a; do p=$a; done
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
if [ "$p" = "$PIHOLE_USB_MNT" ]; then
	echo "/dev/sda 30000000 1000 $(cat $F/usb.avail) 1% $p"
else
	echo "overlayfs:/overlay 20000 15000 $(cat $F/flash.avail) 75% /overlay"
fi
EOF
printf '#!/bin/sh\nexit 0\n' > "$F/bin/logger"
printf '#!/bin/sh\nexit 0\n' > "$F/bin/chown"
printf '#!/bin/sh\necho "$1" >> /tmp/usbtest/init.log\n' > "$F/bin/init"
printf '#!/bin/sh\necho "$1" >> /tmp/usbtest/init.log\n' > /etc/init.d/pihole
chmod +x "$F/bin/"* /etc/init.d/pihole

printf "config pihole 'main'\n\toption enabled '1'\n\toption failsafe '0'\n" > /etc/config/pihole
printf "config global\n\toption auto_mount '1'\n" > /etc/config/fstab

state() { sh -c ". '$LIB'; usb_state"; }
calls() { cat "$F/calls" 2>/dev/null; }
reset_calls() { : > "$F/calls"; : > "$F/init.log"; }

# --- shared state checks ------------------------------------------------------
expect "state: usb unset -> off"   "$(state)" off
uci set pihole.main.usb=1; uci commit pihole
expect "state: not mounted"        "$(state)" missing
echo "/dev/sda $MNT ext4 rw,noatime 0 0" >> "$F/mounts"
expect "state: mounted, no marker" "$(state)" missing
mkdir -p "$MNT/pihole"; : > "$MNT/pihole/.pihole-usb"
expect "state: Pi-hole drive"      "$(state)" ok
sed -i "s| $MNT ext4 rw,| $MNT ext4 ro,|" "$F/mounts"
expect "state: read-only"          "$(state)" readonly
# Back to a clean start: nothing set up
uci set pihole.main.usb=0; uci commit pihole
grep -v " $MNT " "$F/mounts" > "$F/m"; mv "$F/m" "$F/mounts"
rm -rf "$F/mnt"; mkdir -p "$F/mnt"

# --- list ---------------------------------------------------------------------
out="$(sh "$TOOL" list)"
expect "list: USB drives only"     "$(jf "$out" '@.drives[*].device' | tr '\n' ' ')" "sda sdc "
expect "list: name"                "$(jf "$out" '@.drives[0].name')" "SanDisk Ultra"
expect "list: size"                "$(jf "$out" '@.drives[0].size_mb')" 30517
expect "list: partition fs"        "$(jf "$out" '@.drives[1].fs') $(jf "$out" '@.drives[1].label')" "vfat PHOTOS"
expect "list: sda mounted"         "$(jf "$out" '@.drives[0].mounted')" true

# --- format -------------------------------------------------------------------
reset_calls
for bad in sdb 'sda;reboot' '../sda' sdz '' sda1; do
	out="$(sh "$TOOL" format "$bad")"; rc=$?
	expect "format refuses '$bad'" "$rc $(calls | grep -cE '^(mkfs|dd )')" "1 0"
done
out="$(sh "$TOOL" format sda)"; rc=$?
expect "format: ok"                "$rc" 0
expect "format: unmounted sda1"    "$(calls | grep '^umount')" "umount /mnt/sda1"
expect "format: wiped start"       "$(calls | grep -c '^dd if=/dev/zero of=/dev/sda ')" 1
expect "format: whole disk ext4"   "$(calls | grep '^mkfs')" "mkfs.ext4 -q -F -L pihole -m 1 /dev/sda"

# --- use ----------------------------------------------------------------------
reset_calls
echo "flash-gravity" > "$F/etc/gravity.db"
mkdir -p "$F/etc/listsCache"; echo cache > "$F/etc/listsCache/list.1"
echo "history" > "$F/ram/pihole-FTL.db"
out="$(sh "$TOOL" use sdc)"; rc=$?
expect "use: refuses a drive not formatted for Pi-hole" "$rc $(uci -q get pihole.main.usb)" "1 0"
out="$(sh "$TOOL" use sda)"; rc=$?
expect "use: ok"                   "$rc" 0
expect "use: fstab"                "$(uci -q get fstab.pihole_usb.uuid) $(uci -q get fstab.pihole_usb.target) $(uci -q get fstab.pihole_usb.enabled)" "1111-2222 $MNT 1"
expect "use: mounted"              "$(sh -c ". '$LIB'; usb_mount_opts")" "rw,noatime"
expect "use: blocklists copied"    "$(cat "$MNT/pihole/gravity.db")" flash-gravity
expect "use: flash copy kept"      "$(cat "$F/etc/gravity.db")" flash-gravity
expect "use: lists cache copied"   "$(cat "$MNT/pihole/listsCache/list.1")" cache
expect "use: history moved"        "$(cat "$MNT/pihole/pihole-FTL.db") $([ -e "$F/ram/pihole-FTL.db" ] && echo left || echo gone)" "history gone"
expect "use: usb on"               "$(uci -q get pihole.main.usb) $(state)" "1 ok"
expect "use: stop, then start"     "$(tr '\n' ' ' < "$F/init.log")" "stop start "
expect "use: not busy after"       "$([ -e "$F/busy" ] && echo busy || echo free)" free

out="$(sh "$TOOL" status)"
expect "status: state and space"   "$(jf "$out" '@.state') $(jf "$out" '@.free_mb') $(jf "$out" '@.total_mb')" "ok 24414 29296"
expect "status: device and drives" "$(jf "$out" '@.device') $(jf "$out" '@.drives[0].pihole')" "/dev/sda true"

reset_calls
out="$(sh "$TOOL" format sda)"; rc=$?
expect "format refuses the drive in use" "$rc $(calls | grep -c mkfs)" "1 0"
: > "$F/busy"
out="$(sh "$TOOL" release)"; rc=$?
expect "release refused while busy" "$rc $(uci -q get pihole.main.usb)" "1 1"
rm -f "$F/busy"

# --- release: blocklists too large for the flash ------------------------------
reset_calls
head -c 3145728 /dev/zero > "$MNT/pihole/gravity.db"     # 3 MB; flash has 5000 KB - 2048 spare
echo "usb-history" > "$MNT/pihole/pihole-FTL.db"
out="$(sh "$TOOL" release)"; rc=$?
expect "release: ok"               "$rc" 0
expect "release: usb off"          "$(uci -q get pihole.main.usb)" 0
expect "release: flash copy kept"  "$(cat "$F/etc/gravity.db")" flash-gravity
expect "release: says why"         "$(echo "$out" | grep -c 'do not fit on the flash')" 1
expect "release: history to RAM"   "$(cat "$F/ram/pihole-FTL.db")" usb-history
expect "release: stop, then start" "$(tr '\n' ' ' < "$F/init.log")" "stop start "
expect "release: drive still mounted" "$(sh -c ". '$LIB'; usb_mount_opts")" "rw,noatime"

# --- release: blocklists fit; history too large for RAM ---------------------
reset_calls
uci set pihole.main.usb=1; uci commit pihole
echo 9000 > "$F/flash.avail"
printf 'MemAvailable: 2000 kB\n' > "$F/meminfo"                 # a quarter: 500 KB
head -c 1048576 /dev/zero > "$MNT/pihole/pihole-FTL.db"
out="$(sh "$TOOL" release)"; rc=$?
expect "release: blocklists back"  "$(cmp -s "$MNT/pihole/gravity.db" "$F/etc/gravity.db" && echo same)" same
expect "release: no temp file"     "$([ -e "$F/etc/gravity.db.new" ] && echo left || echo none)" none
expect "release: big history stays" "$([ -e "$F/ram/pihole-FTL.db" ] && echo ram || echo none) $(echo "$out" | grep -c 'too large for RAM')" "none 1"

# --- eject --------------------------------------------------------------------
reset_calls
uci set pihole.main.usb=1; uci commit pihole
out="$(sh "$TOOL" release --eject)"; rc=$?
expect "eject: ok"                 "$rc" 0
expect "eject: unmounted"          "$(calls | grep -c "^umount $MNT")" 1
expect "eject: no longer mounted"  "$(sh -c ". '$LIB'; usb_mount_opts")" ""
expect "eject: fstab disabled"     "$(uci -q get fstab.pihole_usb.enabled)" 0
expect "eject: can unplug"         "$(echo "$out" | grep -c 'unplug')" 1

# --- a failed move restarts Pi-hole on the flash ------------------------------
reset_calls
uci set fstab.pihole_usb.enabled=1; uci commit fstab
printf "#!/bin/sh\nexit 1\n" > "$F/bin/cp"; chmod +x "$F/bin/cp"   # copying fails
out="$(sh "$TOOL" use sda)"; rc=$?
expect "failed use: error"         "$rc $(uci -q get pihole.main.usb)" "1 0"
expect "failed use: Pi-hole restarted" "$(tr '\n' ' ' < "$F/init.log")" "stop start "
expect "failed use: not busy"      "$([ -e "$F/busy" ] && echo busy || echo free)" free
rm -f "$F/bin/cp"

# --- failsafe: drive comes back / goes away -----------------------------------
FS="$REPO/net/pihole/files/dns-failsafe"
echo "500.0 100.0" > "$F/uptime"
fsafe() {
	: > "$F/init.log"
	PIHOLE_UPTIME="$F/uptime" PIHOLE_FAILSAFE_STATE="$F/fs" sh "$FS"
	tr '\n' ' ' < "$F/init.log"
}
uci set pihole.main.usb=1; uci commit pihole
rm -f "$F/ram/usb-active"
expect "failsafe: drive back -> restart"   "$(fsafe)" "restart "
: > "$F/ram/usb-active"
expect "failsafe: running from it -> none" "$(fsafe)" ""
grep -v " $MNT " "$F/mounts" > "$F/m"; mv "$F/m" "$F/mounts"
expect "failsafe: drive gone -> restart"   "$(fsafe)" "restart "
rm -f "$F/ram/usb-active"
expect "failsafe: on flash copy -> none"   "$(fsafe)" ""
echo "/dev/sda $MNT ext4 rw,noatime 0 0" >> "$F/mounts"
: > "$F/busy"
expect "failsafe: busy -> none"            "$(fsafe)" ""
rm -f "$F/busy"
uci set pihole.main.enabled=0; uci commit pihole
expect "failsafe: Pi-hole off -> none"     "$(fsafe)" ""
uci set pihole.main.enabled=1; uci commit pihole

# --- the service picks its paths ----------------------------------------------
# Source the init script with procd and FTL stubbed; RAMDIR is /tmp/pihole
start_with() {
	(
		unset PIHOLE_RAM
		. /lib/functions.sh
		. "$REPO/net/pihole/files/pihole.init"
		PROG=/bin/true  # the FTL version check succeeds in this fixture
		ftl_set() { echo "$1=$2" >> "$F/ftl.log"; }
		procd_open_instance() { :; }; procd_close_instance() { :; }
		procd_set_param() { :; }; procd_add_jail() { :; }
		procd_add_jail_mount() { :; }
		procd_add_jail_mount_rw() { echo "rw $1" >> "$F/ftl.log"; }
		start_service >/dev/null 2>&1
	)
}
mkdir -p /etc/pihole /tmp/pihole; : > /etc/pihole/gravity.db.keep
echo x > /etc/pihole/gravity.db; echo x > "$MNT/pihole/gravity.db"

: > "$F/ftl.log"; uci set pihole.main.usb=0; uci commit pihole; start_with
expect "service, no USB: flash blocklists" "$(grep '^files.gravity=' "$F/ftl.log")" "files.gravity=/etc/pihole/gravity.db"
expect "service, no USB: history in RAM"   "$(grep '^files.database=' "$F/ftl.log")" "files.database=/tmp/pihole/pihole-FTL.db"
expect "service, no USB: not paused"       "$([ -e /tmp/pihole/gravity-paused ] && echo paused || echo no)" no

: > "$F/ftl.log"; uci set pihole.main.usb=1; uci commit pihole; start_with
expect "service, USB: blocklists on drive" "$(grep '^files.gravity=' "$F/ftl.log")" "files.gravity=$MNT/pihole/gravity.db"
expect "service, USB: history on drive"    "$(grep '^files.database=' "$F/ftl.log")" "files.database=$MNT/pihole/pihole-FTL.db"
expect "service, USB: 30 days"             "$(grep '^database.maxDBdays=' "$F/ftl.log")" "database.maxDBdays=30"
expect "service, USB: drive in the jail"   "$(grep -c "^rw $MNT/pihole$" "$F/ftl.log")" 1
expect "service, USB: marked active"       "$([ -e /tmp/pihole/usb-active ] && echo yes)" yes

: > "$F/ftl.log"; grep -v " $MNT " "$F/mounts" > "$F/m"; mv "$F/m" "$F/mounts"; start_with
expect "service, drive missing: flash copy" "$(grep '^files.gravity=' "$F/ftl.log")" "files.gravity=/etc/pihole/gravity.db"
expect "service, drive missing: 1 day"     "$(grep '^database.maxDBdays=' "$F/ftl.log")" "database.maxDBdays=1"
expect "service, drive missing: paused"    "$(grep -c 'missing' /tmp/pihole/gravity-paused)" 1
expect "service, drive missing: not active" "$([ -e /tmp/pihole/usb-active ] && echo yes || echo no)" no
rm -f /etc/pihole/gravity.db.keep

# force_dns switches a blocklist: in the copy that is in use. The real
# apply-settings, with an FTL that notes which database it is asked to change
cat > "$F/bin/ftl" <<'EOS'
#!/bin/sh
[ "$1" = sqlite3 ] || exit 0
case "$3" in SELECT*) echo 1 ;; UPDATE*) echo "$2" >> /tmp/usbtest/changed ;; esac
EOS
chmod +x "$F/bin/ftl"
mkdir -p /usr/libexec/pihole; cp "$REPO/net/pihole/files/apply-settings" /usr/libexec/pihole/
force_dns_off() { # the databases changed by a start with force_dns off
	rm -f "$F/changed"
	uci set pihole.main.force_dns=0; uci commit pihole
	PIHOLE_FTL="$F/bin/ftl" start_with
	cat "$F/changed" 2>/dev/null
}
expect "force_dns, drive missing: flash copy" "$(force_dns_off)" "/etc/pihole/gravity.db"
echo "/dev/sda $MNT ext4 rw,noatime 0 0" >> "$F/mounts"
expect "force_dns, USB: the drive's copy"  "$(force_dns_off)" "$MNT/pihole/gravity.db"
grep -v " $MNT " "$F/mounts" > "$F/m"; mv "$F/m" "$F/mounts"
uci -q delete pihole.main.force_dns; uci commit pihole; start_with
rm -f /usr/libexec/pihole/apply-settings

# --- LuCI methods -------------------------------------------------------------
# The service wrote its files to /tmp/pihole
unset PIHOLE_RAM
printf '#!/bin/sh\nexit 1\n' > "$F/bin/ubus"; chmod +x "$F/bin/ubus"
call() { sh "$PLUGIN" call "$@"; }
waitjob() { n=0; while [ -e /tmp/luci-pihole-usb.pid ] && [ $n -lt 20 ]; do sleep 1; n=$((n + 1)); done; }

out="$(sh "$PLUGIN" list)"
expect "rpcd: lists usb methods"   "$(jf "$out" '@.usb_run.action')" str
out="$(call status)"
expect "rpcd status: usb missing"  "$(jf "$out" '@.usb')" missing
expect "rpcd status: pause reason" "$(jf "$out" '@.gravity_paused' | grep -c missing)" 1
out="$(call gravity)"
expect "rpcd gravity: refused while paused" "$(jf "$out" '@.ok') $(jf "$out" '@.error' | grep -c 'paused')" "false 1"

out="$(PIHOLE_USB_TOOL=/nonexistent call usb_status)"
expect "rpcd usb_status: not installed" "$(jf "$out" '@.installed') $(jf "$out" '@.state')" "false missing"
out="$(call usb_status)"
expect "rpcd usb_status: installed, drives" "$(jf "$out" '@.installed') $(jf "$out" '@.drives[0].device')" "true sda"
out="$(echo '{"action":"setup"}' | PIHOLE_USB_TOOL=/nonexistent call usb_run)"
expect "rpcd usb_run: needs the tool"  "$(jf "$out" '@.ok')" false
for bad in '{"action":"reboot"}' '{"action":"setup","device":"sda;reboot"}' '{"action":"setup","device":"$(reboot)"}' '{"action":"setup"}'; do
	out="$(echo "$bad" | call usb_run)"
	expect "rpcd usb_run refuses $bad" "$(jf "$out" '@.ok')" false
done
reset_calls
out="$(echo '{"action":"setup","device":"sdb"}' | call usb_run)"; waitjob
expect "rpcd usb_run: job started"  "$(jf "$out" '@.ok')" true
out="$(call usb_status)"
expect "rpcd usb_run: tool refused sdb" "$(jf "$out" '@.job') $(jf "$out" '@.job_ok') $(jf "$out" '@.job_running')" "setup false false"
expect "rpcd usb_run: log says why" "$(jf "$out" '@.job_log[*]' | grep -c 'not a USB drive')" 1
expect "rpcd usb_run: nothing formatted" "$(calls | grep -c mkfs)" 0

# A second change while one runs is refused
printf '#!/bin/sh\nsleep 3\n' > "$F/bin/apk"; chmod +x "$F/bin/apk"
out="$(echo '{"action":"install"}' | call usb_run)"
out2="$(echo '{"action":"eject"}' | call usb_run)"
expect "rpcd usb_run: one at a time" "$(jf "$out" '@.ok') $(jf "$out2" '@.ok')" "true false"
waitjob
expect "rpcd usb_run: install done"  "$(jf "$(call usb_status)" '@.job_ok')" true

[ "$fails" = 0 ]
