#!/bin/sh
# Pi-hole for OpenWrt: install, update or remove, in one command.
#
#   wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/install.sh | sh
#
# Options (after "sh -s --" when piped):
#   update      same as install; upgrades an existing Pi-hole
#   uninstall   remove Pi-hole and give DNS back to dnsmasq
#   -y          do not ask for confirmation
#   --low-memory  install on a router with less than 128 MB RAM without
#               asking; together with -y, or it stops there
#   --lan NAME  the main network, when the router has several and the
#               installer cannot tell which one it is
#
# The packages come from a signed apk repository on this project's
# "packages" branch. The installer adds that repository and its public key,
# so later updates also work with: apk update && apk upgrade pihole pihole-ftl pihole-web

REPO="${REPO:-Froggbite/pihole-openwrt}"
RAW="https://raw.githubusercontent.com/$REPO"
KEY=/etc/apk/keys/pihole-openwrt.pem
REPO_LIST=/etc/apk/repositories.d/pihole.list
# Package architectures tested on a real router; the others are built and
# tested in CI only
TESTED="mipsel_24kc"
# For testing a build (CI): its index, its key, and extra apk options
INDEX_URL="${PIHOLE_INDEX:-}"
KEY_URL="${PIHOLE_KEY:-$RAW/main/keys/pihole-openwrt.pem}"
APK_FLAGS="${PIHOLE_APK_FLAGS:-}"
# The hardware detection, shared with the pihole package
HW_LIB_URL="${PIHOLE_HW_LIB:-$RAW/main/net/pihole/files/hw-lib.sh}"
# A fresh install needs about this much flash (MB); an update mostly
# replaces files in place
PACKAGES_MB=15 UPDATE_MB=5
PACKAGES="pihole pihole-web pihole-ftl"
# The LuCI page (Services → Pi-hole), when the router has LuCI
[ -d /www/luci-static ] && PACKAGES="$PACKAGES luci-app-pihole"
# USB storage, when it was set up (also after a firmware upgrade, which keeps
# /etc/config/pihole and /etc/config/fstab but removes the packages)
[ "$(uci -q get pihole.main.usb 2>/dev/null)" = 1 ] && PACKAGES="$PACKAGES pihole-usb"

action=install LAN="" LOW_MEMORY=""
while [ $# -gt 0 ]; do
	arg="$1"; shift
	case "$arg" in
		install|update) action=install ;;
		uninstall|remove) action=uninstall ;;
		-y|--yes) YES=1 ;;
		--low-memory) LOW_MEMORY=1 ;;
		--lan) LAN="$1"; [ $# -gt 0 ] && shift ;;
		*) echo "Unknown option: $arg (use install, update, uninstall, -y, --low-memory, --lan NAME)" >&2; exit 1 ;;
	esac
done

step() { printf '\n\033[1;34m==>\033[0m \033[1m%s\033[0m\n' "$*"; }
ok()   { printf '    \033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '    \033[33m!\033[0m %s\n' "$*"; }
die()  { printf '\n\033[1;31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

# Ask yes/no on the terminal, even when this script is piped into sh
confirm() {
	[ -n "$YES" ] && return 0
	[ -r /dev/tty ] || die "No terminal to ask on. Re-run with -y to proceed without asking."
	printf '\n%s [y/N] ' "$1"
	read -r answer </dev/tty
	case "$answer" in [yY]|[yY][eE][sS]) return 0 ;; esac
	return 1
}

installed() { [ -x /etc/init.d/pihole ]; }

lan_ip() { hw_net_ip "$LAN"; }

# download SOURCE DEST: a URL, or a local file when testing a build
download() {
	case "$1" in
		/*) cp "$1" "$2" ;;
		*) wget -qO "$2" "$1" ;;
	esac
}

load_detection() {
	download "$HW_LIB_URL" /tmp/pihole-hw-lib.sh && grep -q '^hw_main_network()' /tmp/pihole-hw-lib.sh ||
		{ rm -f /tmp/pihole-hw-lib.sh; die "Could not download the hardware detection. Check the router's internet connection."; }
	. /tmp/pihole-hw-lib.sh
	rm -f /tmp/pihole-hw-lib.sh
}

# Sets LAN to the main network; asks only when it is not clear
find_lan() {
	if [ -n "$LAN" ]; then
		[ "$(uci -q get "network.$LAN")" = interface ] || die "There is no network called '$LAN'."
	elif ! LAN="$(hw_main_network)"; then
		possible="$(echo $(hw_lan_candidates))"
		warn "The main network is not clear. Possible: ${possible:-none with a fixed address and DHCP}"
		[ -z "$YES" ] && [ -r /dev/tty ] || die "Say which one it is: add --lan NAME"
		printf '\nWhich network do your devices use? '
		read -r LAN </dev/tty
		[ -n "$LAN" ] && [ "$(uci -q get "network.$LAN")" = interface ] || die "There is no network called '$LAN'."
	else
		return 0
	fi
	lan_chosen=1
}

# --- Checks ------------------------------------------------------------------
check_system() {
	step "Checking this router"
	[ -f /etc/openwrt_release ] || die "This is not OpenWrt."
	[ "$(id -u)" = 0 ] || die "Run this as root."
	command -v apk >/dev/null || die "apk not found: OpenWrt 25.12 or newer is needed."
	. /etc/openwrt_release
	ARCH="$(cat /etc/apk/arch 2>/dev/null)"
	[ -n "$ARCH" ] || die "Could not read the package architecture (/etc/apk/arch)."
	model="$(cat /tmp/sysinfo/model 2>/dev/null)"
	ok "${model:+$model, }$DISTRIB_DESCRIPTION ($ARCH)"
	case " $TESTED " in
		*" $ARCH "*) ;;
		*) warn "Packages for $ARCH are built and tested in CI, but not yet on a real router."
		   warn "Please report how it goes: https://github.com/$REPO/issues" ;;
	esac

	load_detection
	reasons="$(hw_unsupported)"
	if [ -n "$reasons" ] && ! installed; then
		die "Pi-hole cannot run on this router: $reasons. Nothing was changed."
	fi
	[ -z "$reasons" ] || warn "This router is below what Pi-hole needs: $reasons"

	need_mb=$PACKAGES_MB; installed && need_mb=$UPDATE_MB
	free_mb="$(hw_flash_mb)"
	if [ -n "$free_mb" ] && [ "$free_mb" -lt "$need_mb" ]; then
		die "Only ${free_mb} MB free on flash; about ${need_mb} MB is needed."
	fi
	if installed; then
		ok "$(hw_ram_mb) MB RAM, ${free_mb:-?} MB free flash"
	else
		profile="$(hw_profile $((${free_mb:-999} - PACKAGES_MB)))"
		ok "$(hw_ram_mb) MB RAM, ${free_mb:-?} MB free flash: $profile profile"
		[ "$profile" = full ] || warn "Small profile: a shorter blocklist, to fit this router."
	fi

	find_lan
	others="$(echo $(hw_other_networks "$LAN"))"
	ok "Main network: $LAN ($(lan_ip))${others:+; also: $others}"

	if [ "$(uci -q get pihole.main.usb)" != 1 ]; then
		hw_usb_drives | while IFS="|" read -r dev name size; do
			warn "USB drive found (${name:-$dev}, $size). Pi-hole can keep its lists and history on it:"
			warn "LuCI → Services → Pi-hole → Settings. Nothing on it is touched now."
		done
	fi
}

# Below 128 MB RAM Pi-hole is only installed when that is chosen on purpose
check_memory() {
	low="$(hw_low_memory)"
	[ -n "$low" ] && ! installed || return 0
	warn "Very little memory: $low."
	[ -z "$LOW_MEMORY" ] || return 0
	[ -z "$YES" ] && [ -r /dev/tty ] ||
		die "Nothing was changed. To install anyway, add --low-memory"
	confirm "Try it anyway?" || die "Cancelled, nothing was changed."
}

# --- Package repository --------------------------------------------------------
add_repository() {
	step "Adding the Pi-hole package repository"
	# Public key: apk refuses packages whose index it does not sign
	mkdir -p "${KEY%/*}" "${REPO_LIST%/*}"
	download "$KEY_URL" "$KEY.tmp" &&
		grep -q 'BEGIN PUBLIC KEY' "$KEY.tmp" ||
		{ rm -f "$KEY.tmp"; die "Could not download the signing key. Check the router's internet connection."; }
	mv "$KEY.tmp" "$KEY"
	ok "Signing key: $KEY"

	echo "${INDEX_URL:-$RAW/packages/$ARCH/packages.adb}" > "$REPO_LIST"
	ok "Repository: $REPO_LIST"

	apk update $APK_FLAGS >/dev/null 2>/tmp/pihole-apk.log || {
		sed 's/^/    /' /tmp/pihole-apk.log >&2
		die "apk could not read the package lists (see above)."
	}
	rm -f /tmp/pihole-apk.log
	version="$(apk search -x pihole 2>/dev/null | head -n 1)"
	[ -n "$version" ] || die "No Pi-hole packages for $ARCH in the repository."
	ok "Available: $version"
}

# --- Install / update --------------------------------------------------------
do_install() {
	check_system
	check_memory
	add_repository

	if installed; then
		verb="Update"
	else
		verb="Install"
		step "What will change"
		echo "    • Pi-hole answers DNS for your network (port 53)."
		echo "    • dnsmasq keeps handing out IP addresses (DHCP) only."
		echo "    • If Pi-hole stops answering, dnsmasq takes over DNS until it is back."
		echo "    • All devices on the LAN use Pi-hole, even ones set to another DNS server."
		echo "    • Pi-hole asks Quad9 and Cloudflare over encrypted DNS (DNS over HTTPS)."
		echo "    • The dashboard is at https://$(lan_ip):8443/admin/ (LAN only)."
		echo "    • Removing Pi-hole later puts DNS back the way it was."
	fi

	confirm "$verb Pi-hole now?" || die "Cancelled, nothing was changed."

	# Chosen by hand: saved first, so the package finds it when it is set up
	if [ -n "$lan_chosen" ]; then
		touch /etc/config/pihole
		uci -q get pihole.main >/dev/null || uci set pihole.main=pihole
		uci set pihole.main.lan_network="$LAN"
		uci commit pihole
	fi

	case "$verb" in Update) step "Updating" ;; *) step "Installing" ;; esac
	# -u: also turns installs from downloaded files (v1.0.x) into repository ones
	apk add $APK_FLAGS -u $PACKAGES || die "apk could not install the packages (see the messages above)."

	port="$(uci -q get pihole.main.web_port)"
	step "Done"
	if [ "$(uci -q get pihole.main.web_https)" = 0 ]; then
		echo "    Dashboard:  http://$(lan_ip):${port:-8080}/admin/"
	else
		echo "    Dashboard:  https://$(lan_ip):8443/admin/"
		echo "                (the browser warns once about the self-signed certificate)"
	fi
	if [ "$verb" = Install ]; then
		echo "    Password:   see the message above, or set one: pihole setpassword"
		echo "    Blocklists download in about a minute: pihole status"
	fi
	[ -d /www/luci-static ] &&
		echo "    LuCI:       Services → Pi-hole (status, pause, settings)"
	echo "    Updates:    run this installer again
                (or: apk update && apk upgrade $PACKAGES)"
}

# --- Uninstall ---------------------------------------------------------------
do_uninstall() {
	installed || die "Pi-hole is not installed."
	confirm "Remove Pi-hole and give DNS back to dnsmasq?" || die "Cancelled, nothing was changed."

	step "Removing Pi-hole"
	# Only what is installed: apk refuses to remove unknown packages
	del=""
	for p in luci-app-pihole pihole-usb pihole pihole-web pihole-ftl; do
		apk list --installed 2>/dev/null | grep -q "^$p-[0-9]" && del="$del $p"
	done
	apk del $del || die "apk could not remove the packages."
	rm -f "$KEY" "$REPO_LIST" /etc/profile.d/pihole-reinstall.sh
	ok "Packages and repository removed, dnsmasq answers DNS again"

	if [ -d /etc/pihole ] && confirm "Also delete Pi-hole's settings and blocklists (/etc/pihole)?"; then
		rm -rf /etc/pihole /etc/.pihole
		rm -f /etc/config/pihole /etc/config/pihole.apk-new
		ok "Settings deleted"
	else
		ok "Settings kept in /etc/pihole"
	fi
}

case "$action" in
	install) do_install ;;
	uninstall) do_uninstall ;;
esac
