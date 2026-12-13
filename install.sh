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
# The packages come from this repository's GitHub releases: the latest one,
# or the one named by TAG=v1.2.3. Nothing version-specific is written here.

REPO="${REPO:-Froggbite/pihole-openwrt}"
TAG="${TAG:-latest}"
WORKDIR=/tmp/pihole-install
PACKAGES="pihole pihole-web pihole-ftl"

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
	ok "$DISTRIB_DESCRIPTION ($(apk --print-arch 2>/dev/null))"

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

# --- Download the release ----------------------------------------------------
download() {
	if [ "$TAG" = latest ]; then
		api="https://api.github.com/repos/$REPO/releases/latest"
	else
		api="https://api.github.com/repos/$REPO/releases/tags/$TAG"
	fi

	step "Looking up the $TAG release of $REPO"
	rm -rf "$WORKDIR"
	mkdir -p "$WORKDIR"
	wget -qO "$WORKDIR/release.json" "$api" ||
		die "Could not reach GitHub. Check the router's internet connection."

	name="$(jsonfilter -i "$WORKDIR/release.json" -e '@.tag_name')"
	[ -n "$name" ] || die "GitHub did not return a release."

	# Download from the copy on the "packages" branch, served by
	# raw.githubusercontent.com. Release downloads go through github.com,
	# which some networks cannot reach even though the API works.
	urls=""
	if wget -qO "$WORKDIR/files.json" \
		"https://api.github.com/repos/$REPO/contents/$name?ref=packages"; then
		urls="$(jsonfilter -i "$WORKDIR/files.json" -e '@[*].download_url' | grep '\.apk$')"
	fi
	# No copy (older release): use the release's own download links
	[ -n "$urls" ] || urls="$(jsonfilter -i "$WORKDIR/release.json" \
		-e '@.assets[*].browser_download_url' | grep '\.apk$')"
	[ -n "$urls" ] || die "Release $name has no packages to install."
	ok "Found $name"

	step "Downloading packages"
	for url in $urls; do
		file="$WORKDIR/${url##*/}"
		if ! wget -O "$file" "$url" 2>"$WORKDIR/wget.log"; then
			sed 's/^/    /' "$WORKDIR/wget.log" >&2
			die "Download failed: $url"
		fi
		ok "${url##*/}"
	done
}

# --- Install / update --------------------------------------------------------
do_install() {
	check_system
	download

	if installed; then
		verb="Update"
	else
		verb="Install"
		step "What will change"
		echo "    • Pi-hole answers DNS for your network (port 53)."
		echo "    • dnsmasq keeps handing out IP addresses (DHCP) only."
		echo "    • The Pi-hole dashboard runs on port $(uci -q get pihole.main.web_port 2>/dev/null || echo 8080)."
		echo "    • Removing Pi-hole later puts DNS back the way it was."
	fi

	confirm "$verb Pi-hole now?" || die "Cancelled, nothing was changed."

	step "${verb}ing"
	# The packages are not signed, so apk needs --allow-untrusted
	apk add --allow-untrusted "$WORKDIR"/*.apk || die "apk could not install the packages (see the messages above)."
	rm -rf "$WORKDIR"

	port="$(uci -q get pihole.main.web_port)"
	step "Done"
	echo "    Dashboard:  http://$(lan_ip):${port:-8080}/admin/"
	if [ "$verb" = Install ]; then
		echo "    Password:   see the message above, or set one: pihole setpassword"
		echo "    Blocklists download in about a minute: pihole status"
	fi
}

# --- Uninstall ---------------------------------------------------------------
do_uninstall() {
	installed || die "Pi-hole is not installed."
	confirm "Remove Pi-hole and give DNS back to dnsmasq?" || die "Cancelled, nothing was changed."

	step "Removing Pi-hole"
	apk del $PACKAGES || die "apk could not remove the packages."
	ok "Packages removed, dnsmasq answers DNS again"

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
