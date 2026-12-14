#!/bin/sh
# Pi-hole for OpenWrt: install, update or remove, in one command.
#
#   wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/install.sh | sh
#
# Options (after "sh -s --" when piped):
#   update      same as install; upgrades an existing Pi-hole
#   uninstall   remove Pi-hole and give DNS back to dnsmasq
#   -y          do not ask for confirmation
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
PACKAGES="pihole pihole-web pihole-ftl"
# The LuCI page (Services → Pi-hole), when the router has LuCI
[ -d /www/luci-static ] && PACKAGES="$PACKAGES luci-app-pihole"
# USB storage, when it was set up (also after a firmware upgrade, which keeps
# /etc/config/pihole and /etc/config/fstab but removes the packages)
[ "$(uci -q get pihole.main.usb 2>/dev/null)" = 1 ] && PACKAGES="$PACKAGES pihole-usb"

action=install
for arg in "$@"; do
	case "$arg" in
		install|update) action=install ;;
		uninstall|remove) action=uninstall ;;
		-y|--yes) YES=1 ;;
		*) echo "Unknown option: $arg (use install, update, uninstall, -y)" >&2; exit 1 ;;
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

lan_ip() {
	ip="$(uci -q get network.lan.ipaddr)"
	echo "${ip%%/*}"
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
	ok "$DISTRIB_DESCRIPTION ($ARCH)"
	case " $TESTED " in
		*" $ARCH "*) ;;
		*) warn "Packages for $ARCH are built and tested in CI, but not yet on a real router."
		   warn "Please report how it goes: https://github.com/$REPO/issues" ;;
	esac

	ram_mb=$(awk '/^MemTotal/ { print int($2 / 1024) }' /proc/meminfo)
	if [ "$ram_mb" -lt 100 ]; then
		warn "Only ${ram_mb} MB RAM: Pi-hole may run out of memory with large blocklists."
	else
		ok "${ram_mb} MB RAM"
	fi

	# A fresh install needs ~15 MB; an update mostly replaces files in place
	need_mb=15
	installed && need_mb=5
	free_mb=$(df -m /overlay 2>/dev/null | awk 'NR == 2 { print $4 }')
	if [ -n "$free_mb" ] && [ "$free_mb" -lt "$need_mb" ]; then
		die "Only ${free_mb} MB free on flash; about ${need_mb} MB is needed."
	fi
	[ -n "$free_mb" ] && ok "${free_mb} MB free on flash"
}

# --- Package repository --------------------------------------------------------
add_repository() {
	step "Adding the Pi-hole package repository"
	# Public key: apk refuses packages whose index it does not sign
	mkdir -p "${KEY%/*}" "${REPO_LIST%/*}"
	case "$KEY_URL" in
		/*) cp "$KEY_URL" "$KEY.tmp" ;;
		*) wget -qO "$KEY.tmp" "$KEY_URL" ;;
	esac &&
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
