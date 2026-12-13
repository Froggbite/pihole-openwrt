#
# Pi-hole web interface for OpenWrt (served by pihole-FTL's embedded web server)
#
# SPDX-License-Identifier: EUPL-1.2
#

include $(TOPDIR)/rules.mk

PKG_NAME:=pihole-web
PKG_VERSION:=6.6.1
PKG_RELEASE:=1

PKG_SOURCE:=web-$(PKG_VERSION).tar.gz
PKG_SOURCE_URL:=https://codeload.github.com/pi-hole/web/tar.gz/v$(PKG_VERSION)?
PKG_HASH:=34d82b58a0b601803769e66c0f3e1d8bd06513449625e38e07afa007399284d9
PKG_BUILD_DIR:=$(BUILD_DIR)/web-$(PKG_VERSION)

PKG_LICENSE:=EUPL-1.2
PKG_LICENSE_FILES:=LICENSE

include $(INCLUDE_DIR)/package.mk

WEBROOT:=/usr/share/pihole/www/admin

define Package/pihole-web
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=IP Addresses and Names
  TITLE:=Pi-hole web interface
  URL:=https://github.com/pi-hole/web
  DEPENDS:=+pihole-ftl
  PKGARCH:=all
endef

define Package/pihole-web/description
  The Pi-hole dashboard (Lua pages, scripts and styles). It is served by
  pihole-FTL's embedded web server; no PHP or separate web server is needed.
endef

define Build/Compile
endef

define Package/pihole-web/install
	$(INSTALL_DIR) $(1)$(WEBROOT)
	$(CP) $(PKG_BUILD_DIR)/*.lp $(1)$(WEBROOT)/
	$(CP) $(PKG_BUILD_DIR)/img $(PKG_BUILD_DIR)/scripts \
		$(PKG_BUILD_DIR)/style $(PKG_BUILD_DIR)/vendor $(1)$(WEBROOT)/
	$(INSTALL_DIR) $(1)/usr/share/pihole
	echo "v$(PKG_VERSION)" > $(1)/usr/share/pihole/web.version
endef

$(eval $(call BuildPackage,pihole-web))
