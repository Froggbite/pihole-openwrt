#
# Pi-hole core (pihole command, gravity) plus OpenWrt integration
#
# SPDX-License-Identifier: EUPL-1.2
#

include $(TOPDIR)/rules.mk

PKG_NAME:=pihole
PKG_VERSION:=6.6
PKG_RELEASE:=15

PKG_SOURCE:=pi-hole-$(PKG_VERSION).tar.gz
PKG_SOURCE_URL:=https://codeload.github.com/pi-hole/pi-hole/tar.gz/v$(PKG_VERSION)?
PKG_HASH:=0d2b8eafd888a59a16f08f9cef7b3ab6e55a7a5adc4878fd12126f7c61602c4a
PKG_BUILD_DIR:=$(BUILD_DIR)/pi-hole-$(PKG_VERSION)

PKG_LICENSE:=EUPL-1.2
PKG_LICENSE_FILES:=LICENSE

include $(INCLUDE_DIR)/package.mk

define Package/pihole
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=IP Addresses and Names
  TITLE:=Pi-hole network-wide ad blocking
  URL:=https://pi-hole.net
  DEPENDS:=+pihole-ftl +pihole-engine-2 +pihole-web +bash +curl +ca-bundle +jq \
	+coreutils-mktemp +coreutils-stat +coreutils-sha1sum +procd-ujail +ss \
	+https-dns-proxy
  PKGARCH:=all
endef

define Package/pihole/description
  Pi-hole for OpenWrt: the "pihole" command, the gravity blocklist updater,
  and the OpenWrt integration. It runs pihole-FTL as an unprivileged, jailed
  procd service, moves DNS from dnsmasq to Pi-hole (dnsmasq keeps DHCP),
  keeps query history in RAM, and updates blocklists weekly.
  Dashboard: http://<router>:8080/admin/
endef

define Package/pihole/conffiles
/etc/config/pihole
endef

define Build/Compile
endef

define Package/pihole/install
	# The pihole command, at the paths Pi-hole and FTL hard-code
	$(INSTALL_DIR) $(1)/usr/bin $(1)/usr/local/bin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/pihole $(1)/usr/bin/pihole
	$(LN) ../../bin/pihole $(1)/usr/local/bin/pihole

	# Scripts (/opt/pihole) and gravity database templates (/etc/.pihole)
	$(INSTALL_DIR) $(1)/opt/pihole
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/gravity.sh $(1)/opt/pihole/
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/advanced/Scripts/*.sh $(1)/opt/pihole/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/advanced/Scripts/COL_TABLE $(1)/opt/pihole/
	# Not usable on OpenWrt: these check out git branches / run the installer
	rm -f $(1)/opt/pihole/piholeCheckout.sh $(1)/opt/pihole/update.sh
	$(INSTALL_BIN) ./files/updatecheck.sh $(1)/opt/pihole/updatecheck.sh

	$(INSTALL_DIR) $(1)/etc/.pihole/advanced/Scripts/database_migration/gravity
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/advanced/Scripts/database_migration/gravity-db.sh \
		$(1)/etc/.pihole/advanced/Scripts/database_migration/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/advanced/Scripts/database_migration/gravity/*.sql \
		$(1)/etc/.pihole/advanced/Scripts/database_migration/gravity/
	$(INSTALL_DIR) $(1)/etc/.pihole/advanced/Templates
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/advanced/Templates/gravity.db.sql \
		$(PKG_BUILD_DIR)/advanced/Templates/gravity_copy.sql \
		$(1)/etc/.pihole/advanced/Templates/

	# OpenWrt helpers
	$(INSTALL_DIR) $(1)/usr/libexec/pihole
	$(INSTALL_BIN) ./files/getent-hosts $(1)/usr/libexec/pihole/
	$(INSTALL_BIN) ./files/dhcp-hosts $(1)/usr/libexec/pihole/
	$(INSTALL_BIN) ./files/dns-failsafe $(1)/usr/libexec/pihole/
	$(INSTALL_BIN) ./files/apply-settings $(1)/usr/libexec/pihole/
	$(INSTALL_DATA) ./files/usb-lib.sh $(1)/usr/libexec/pihole/
	$(INSTALL_DATA) ./files/hw-lib.sh $(1)/usr/libexec/pihole/
	$(INSTALL_BIN) ./files/detect $(1)/usr/libexec/pihole/
	$(INSTALL_DATA) ./files/api-lib.sh $(1)/usr/libexec/pihole/
	$(INSTALL_BIN) ./files/groups $(1)/usr/libexec/pihole/

	$(INSTALL_DIR) $(1)/usr/share/pihole
	echo "v$(PKG_VERSION)" > $(1)/usr/share/pihole/core.version

	# Service, settings, capabilities, first-install setup, DHCP hook
	$(INSTALL_DIR) $(1)/etc/init.d $(1)/etc/config $(1)/etc/capabilities \
		$(1)/etc/uci-defaults $(1)/etc/hotplug.d/dhcp
	$(INSTALL_BIN) ./files/pihole.init $(1)/etc/init.d/pihole
	$(INSTALL_BIN) ./files/pihole-failsafe.init $(1)/etc/init.d/pihole-failsafe
	$(INSTALL_CONF) ./files/pihole.config $(1)/etc/config/pihole
	$(INSTALL_DATA) ./files/pihole-ftl.json $(1)/etc/capabilities/pihole-ftl.json
	# seccomp lists, one per CPU family with a recording; pihole.init applies
	# the one named after /etc/apk/arch
	$(INSTALL_DIR) $(1)/usr/share/pihole/seccomp
	$(INSTALL_DATA) ./files/seccomp/*.json $(1)/usr/share/pihole/seccomp/
	$(INSTALL_BIN) ./files/pihole.defaults $(1)/etc/uci-defaults/90-pihole
	$(INSTALL_DATA) ./files/pihole.hotplug $(1)/etc/hotplug.d/dhcp/50-pihole

	# Firmware upgrades: what sysupgrade keeps, and the hook that gives DNS
	# back to dnsmasq when the upgrade has removed the packages
	$(INSTALL_DIR) $(1)/lib/upgrade/keep.d $(1)/etc/hotplug.d/iface
	$(INSTALL_DATA) ./files/pihole.keep $(1)/lib/upgrade/keep.d/pihole
	$(INSTALL_DATA) ./files/pihole-restore.hotplug $(1)/etc/hotplug.d/iface/99-pihole-restore
endef

# Runs after OpenWrt's default_postinst (uci-defaults, enable + start service)
define Package/pihole/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0

# apk keeps any changed file under /etc and puts the new one next to it as
# .apk-new. Pi-hole's own scripts there must match the rest of the package
# (an old init script once kept a router on a long-gone version), so the
# new one goes in and an edited copy is kept as .local-edit. Settings in
# /etc/config/pihole are not touched.
for new in /etc/init.d/pihole.apk-new /etc/init.d/pihole-failsafe.apk-new \
	/etc/capabilities/pihole-ftl.json.apk-new \
	$$(find /etc/.pihole /etc/hotplug.d -name '*pihole*.apk-new' -o -path '/etc/.pihole/*.apk-new' 2>/dev/null); do
	[ -f "$$new" ] || continue
	cur="$${new%.apk-new}"
	[ -f "$$cur" ] && mv -f "$$cur" "$$cur.local-edit"
	mv -f "$$new" "$$cur"
	echo "Replaced $$cur, which had been edited on this router (your copy: $$cur.local-edit)"
done

# Weekly blocklist update (busybox crond: Sunday 01:59)
touch /etc/crontabs/root
grep -q '# pihole-gravity' /etc/crontabs/root ||
	echo '59 1 * * 0 /usr/bin/pihole updateGravity >/var/log/pihole/pihole_updateGravity.log 2>&1 # pihole-gravity' \
		>> /etc/crontabs/root
# The DNS failsafe ran from cron before 6.6-r6; it is a service now
# (/etc/init.d/pihole-failsafe), because cron logs every run
sed -i '/# pihole-failsafe$$/d' /etc/crontabs/root
/etc/init.d/pihole-failsafe enable
/etc/init.d/pihole-failsafe restart
# Daily check for a newer package release (shown in the dashboard)
grep -q '# pihole-updatecheck' /etc/crontabs/root ||
	echo '37 4 * * * /opt/pihole/updatecheck.sh >/dev/null 2>&1 # pihole-updatecheck' \
		>> /etc/crontabs/root
/etc/init.d/cron enable
/etc/init.d/cron restart

# dnsmasq picks up port=0 (DNS off) and the DHCP hostname hook, then Pi-hole
# takes port 53
/etc/init.d/dnsmasq restart
/etc/init.d/pihole restart

# Reinstalled after a firmware upgrade: drop the login reminder
rm -f /etc/profile.d/pihole-reinstall.sh

lan="$$(. /usr/libexec/pihole/hw-lib.sh; hw_net_ip "$$(hw_main_network)")"
if [ "$$(uci -q get pihole.main.web_https)" = 0 ]; then
	port="$$(uci -q get pihole.main.web_port)"
	echo "Pi-hole dashboard: http://$$lan:$${port:-8080}/admin/"
else
	echo "Pi-hole dashboard: https://$$lan:8443/admin/"
	echo "  (self-signed certificate: accept the browser's warning once)"
fi
exit 0
endef

define Package/pihole/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0

/etc/init.d/pihole-failsafe stop
/etc/init.d/pihole-failsafe disable
/etc/init.d/pihole stop
/etc/init.d/pihole disable

sed -i '/# pihole-[a-z]*$$/d' /etc/crontabs/root 2>/dev/null
/etc/init.d/cron restart
rm -rf /tmp/pihole-failsafe /tmp/pihole-failsafe.lock

# Firewall rules added by the force_dns option
if uci -q get firewall.pihole_dns >/dev/null || uci -q get firewall.pihole_dot >/dev/null; then
	uci -q delete firewall.pihole_dns
	uci -q delete firewall.pihole_dot
	uci commit firewall
	/etc/init.d/firewall reload
fi

# Encrypted upstream: the proxy is only Pi-hole's upstream; switch its
# servers back to plain DNS in case Pi-hole is installed again
if [ -x /etc/init.d/https-dns-proxy ]; then
	/etc/init.d/https-dns-proxy stop
	/etc/init.d/https-dns-proxy disable
fi
if [ "$$(pihole-FTL --config -q dns.upstreams 2>/dev/null | tr -d ' "')" = '[127.0.0.1#5053,127.0.0.1#5054]' ]; then
	pihole-FTL --config dns.upstreams '["9.9.9.9", "1.1.1.1"]' >/dev/null 2>&1
fi

# Give DNS back to dnsmasq
if [ "$$(uci -q get pihole.main.takeover_done)" = 1 ]; then
	port="$$(uci -q get pihole.main.saved_dnsmasq_port)"
	if [ -n "$$port" ]; then
		uci set dhcp.@dnsmasq[0].port="$$port"
	else
		uci -q delete dhcp.@dnsmasq[0].port
	fi
	for net in $$(uci -q get pihole.main.dns_networks || echo lan); do
		sect="$$(uci -q show dhcp | sed -n "s/^dhcp\.\(.*\)\.interface='$$net'\$$/\1/p" | head -n 1)"
		[ -n "$$sect" ] && uci -q del_list "dhcp.$$sect.dhcp_option=6,0.0.0.0"
	done
	uci commit dhcp
	uci -q delete pihole.main.takeover_done
	uci -q delete pihole.main.dns_networks
	uci -q delete pihole.main.saved_dnsmasq_port
	uci -q delete pihole.main.failsafe_active
	uci commit pihole
fi
rm -f /tmp/hosts/pihole-dhcp
/etc/init.d/dnsmasq restart
exit 0
endef

$(eval $(call BuildPackage,pihole))
