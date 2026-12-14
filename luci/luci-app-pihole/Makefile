#
# LuCI page for Pi-hole: status, blocking controls and settings
#
# SPDX-License-Identifier: EUPL-1.2
#

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-pihole
PKG_VERSION:=1.0
PKG_RELEASE:=1

PKG_LICENSE:=EUPL-1.2

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-pihole
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=LuCI page for Pi-hole
  DEPENDS:=+luci-base +pihole
  PKGARCH:=all
endef

define Package/luci-app-pihole/description
  Services → Pi-hole in LuCI: status, top blocked domains and clients,
  pausing blocking, updating blocklists, restarting Pi-hole and the
  settings in /etc/config/pihole.
endef

# Nothing to compile: JavaScript, JSON and a shell script
define Build/Compile
endef

define Package/luci-app-pihole/install
	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/pihole
	$(INSTALL_DATA) ./htdocs/luci-static/resources/view/pihole/overview.js \
		$(1)/www/luci-static/resources/view/pihole/
	$(INSTALL_DIR) $(1)/usr/libexec/rpcd
	$(INSTALL_BIN) ./root/usr/libexec/rpcd/luci.pihole $(1)/usr/libexec/rpcd/
	$(INSTALL_DIR) $(1)/usr/share/luci/menu.d $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) ./root/usr/share/luci/menu.d/luci-app-pihole.json \
		$(1)/usr/share/luci/menu.d/
	$(INSTALL_DATA) ./root/usr/share/rpcd/acl.d/luci-app-pihole.json \
		$(1)/usr/share/rpcd/acl.d/
endef

define Package/luci-app-pihole/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
# LuCI caches its menu; rpcd reads plugins and permissions at start
rm -f /tmp/luci-indexcache*
rm -rf /tmp/luci-modulecache
/etc/init.d/rpcd reload
exit 0
endef

define Package/luci-app-pihole/postrm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
rm -f /tmp/luci-indexcache* /tmp/luci-pihole.sid
rm -rf /tmp/luci-modulecache
/etc/init.d/rpcd reload
exit 0
endef

$(eval $(call BuildPackage,luci-app-pihole))
