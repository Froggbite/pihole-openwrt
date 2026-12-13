#
# Pi-hole core (pihole command, gravity) plus OpenWrt integration
#
# SPDX-License-Identifier: EUPL-1.2
#

include $(TOPDIR)/rules.mk

PKG_NAME:=pihole
PKG_VERSION:=6.6
PKG_RELEASE:=4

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
  DEPENDS:=+pihole-ftl +pihole-web +bash +curl +ca-bundle +jq \
	+coreutils-mktemp +procd-ujail +ss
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

define Build/Prepare
	$(call Build/Prepare/Default)
	$(CP) ./src/as-pihole.c $(PKG_BUILD_DIR)/
endef

define Build/Compile
	$(TARGET_CC) $(TARGET_CPPFLAGS) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) \
		-o $(PKG_BUILD_DIR)/as-pihole $(PKG_BUILD_DIR)/as-pihole.c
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
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/as-pihole $(1)/usr/libexec/pihole/
	$(INSTALL_BIN) ./files/getent-hosts $(1)/usr/libexec/pihole/
	$(INSTALL_BIN) ./files/dhcp-hosts $(1)/usr/libexec/pihole/
	$(INSTALL_BIN) ./files/dns-failsafe $(1)/usr/libexec/pihole/

	$(INSTALL_DIR) $(1)/usr/share/pihole
	echo "v$(PKG_VERSION)" > $(1)/usr/share/pihole/core.version

	# Service, settings, capabilities, first-install setup, DHCP hook
	$(INSTALL_DIR) $(1)/etc/init.d $(1)/etc/config $(1)/etc/capabilities \
		$(1)/etc/uci-defaults $(1)/etc/hotplug.d/dhcp
	$(INSTALL_BIN) ./files/pihole.init $(1)/etc/init.d/pihole
	$(INSTALL_CONF) ./files/pihole.config $(1)/etc/config/pihole
	$(INSTALL_DATA) ./files/pihole-ftl.json $(1)/etc/capabilities/pihole-ftl.json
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

# Weekly blocklist update (busybox crond: Sunday 01:59)
touch /etc/crontabs/root
grep -q '# pihole-gravity' /etc/crontabs/root ||
	echo '59 1 * * 0 /usr/bin/pihole updateGravity >/var/log/pihole/pihole_updateGravity.log 2>&1 # pihole-gravity' \
		>> /etc/crontabs/root
# DNS failsafe check, every minute
grep -q '# pihole-failsafe' /etc/crontabs/root ||
	echo '* * * * * /usr/libexec/pihole/dns-failsafe # pihole-failsafe' \
		>> /etc/crontabs/root
/etc/init.d/cron enable
/etc/init.d/cron restart

# dnsmasq picks up port=0 (DNS off) and the DHCP hostname hook, then Pi-hole
# takes port 53
/etc/init.d/dnsmasq restart
/etc/init.d/pihole restart

# Reinstalled after a firmware upgrade: drop the login reminder
rm -f /etc/profile.d/pihole-reinstall.sh

port="$$(uci -q get pihole.main.web_port)"
echo "Pi-hole dashboard: http://$$(uci -q get network.lan.ipaddr | cut -d/ -f1):$${port:-8080}/admin/"
exit 0
endef

define Package/pihole/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0

/etc/init.d/pihole stop
/etc/init.d/pihole disable

sed -i '/# pihole-gravity$$/d; /# pihole-failsafe$$/d' /etc/crontabs/root 2>/dev/null
/etc/init.d/cron restart
rm -rf /tmp/pihole-failsafe /tmp/pihole-failsafe.lock

# Give DNS back to dnsmasq
if [ "$$(uci -q get pihole.main.takeover_done)" = 1 ]; then
	port="$$(uci -q get pihole.main.saved_dnsmasq_port)"
	if [ -n "$$port" ]; then
		uci set dhcp.@dnsmasq[0].port="$$port"
	else
		uci -q delete dhcp.@dnsmasq[0].port
	fi
	uci -q del_list dhcp.lan.dhcp_option='6,0.0.0.0'
	uci commit dhcp
	uci -q delete pihole.main.takeover_done
	uci -q delete pihole.main.saved_dnsmasq_port
	uci -q delete pihole.main.failsafe_active
	uci commit pihole
fi
rm -f /tmp/hosts/pihole-dhcp
/etc/init.d/dnsmasq restart
exit 0
endef

$(eval $(call BuildPackage,pihole))
