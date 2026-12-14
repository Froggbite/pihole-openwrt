# Pi-hole USB storage: shared state checks. Sourced by the Pi-hole service,
# the DNS failsafe, the USB tool (package pihole-usb) and the LuCI backend.
# SPDX-License-Identifier: EUPL-1.2
#
# With pihole.main.usb=1, blocklists and query history live in $USB_DIR on a
# drive mounted at $USB_MNT. The marker file proves the mount is the Pi-hole
# drive and not the empty folder on flash.

USB_MNT="${PIHOLE_USB_MNT:-/mnt/pihole}"
USB_DIR="$USB_MNT/pihole"
USB_MARK="$USB_DIR/.pihole-usb"
PIHOLE_RAM="${PIHOLE_RAM:-/tmp/pihole}"
# Written by the service while it runs from the flash copy; gravity.sh
# (patch 007) refuses to update the blocklists while it exists
USB_PAUSED="$PIHOLE_RAM/gravity-paused"
# Exists while FTL runs from the drive
USB_ACTIVE="$PIHOLE_RAM/usb-active"
# Exists while the USB tool moves data; the failsafe leaves the service alone
USB_BUSY="${PIHOLE_USB_BUSY:-/tmp/pihole-usb.busy}"
USB_PROC_MOUNTS="${PIHOLE_PROC_MOUNTS:-/proc/mounts}"

# Mount options of $USB_MNT ("rw,relatime,..."), empty when not mounted
usb_mount_opts() {
	awk -v m="$USB_MNT" '$2 == m { o = $4 } END { print o }' "$USB_PROC_MOUNTS" 2>/dev/null
}

# off:      USB storage not in use (pihole.main.usb is not 1)
# ok:       the Pi-hole drive is mounted read-write
# missing:  not mounted, or the mount is not the Pi-hole drive
# readonly: mounted read-only (the kernel does this after disk errors)
usb_state() {
	[ "$(uci -q get pihole.main.usb)" = 1 ] || { echo off; return 0; }
	case ",$(usb_mount_opts)," in
		,,) echo missing ;;
		*,ro,*) echo readonly ;;
		*) if [ -f "$USB_MARK" ]; then echo ok; else echo missing; fi ;;
	esac
}

# The USB tool is moving data (a flag older than 30 minutes is stale)
usb_busy() {
	[ -f "$USB_BUSY" ] && [ -z "$(find "$USB_BUSY" -mmin +30 2>/dev/null)" ]
}

# "total_mb free_mb" of the drive, empty when not mounted
usb_space() {
	[ -n "$(usb_mount_opts)" ] || return 0
	df -Pk "$USB_MNT" 2>/dev/null | awk 'NR == 2 { print int($2 / 1024), int($4 / 1024) }'
}
