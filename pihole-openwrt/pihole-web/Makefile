include $(TOPDIR)/rules.mk

PKG_NAME:=pihole-web
PKG_VERSION:=6.6.1
PKG_RELEASE:=1

PKG_SOURCE:=web-v$(PKG_VERSION).tar.gz
PKG_SOURCE_URL:=https://codeload.github.com/pi-hole/web/tar.gz/v$(PKG_VERSION)?
# Development placeholder; run `make package/pihole-web/check FIXUP=1` to pin the real hash
PKG_HASH:=skip
PKG_BUILD_DIR:=$(BUILD_DIR)/web-$(PKG_VERSION)

PKG_LICENSE:=EUPL-1.2
PKG_LICENSE_FILES:=LICENSE
PKG_MAINTAINER:=You <you@example.com>

include $(INCLUDE_DIR)/package.mk

WEBROOT:=/usr/share/pihole/www

define Package/pihole-web
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=IP Addresses and Names
  TITLE:=Pi-hole web interface (v6, served by FTL)
  URL:=https://github.com/pi-hole/web
  DEPENDS:=+pihole-ftl
  PKGARCH:=all
endef

define Package/pihole-web/description
  Static admin UI and Lua pages for Pi-hole v6. Served by pihole-FTL's built-in
  web server, so no lighttpd or PHP is needed.
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/pihole-web/install
	$(INSTALL_DIR) $(1)$(WEBROOT)/admin
	$(CP) $(PKG_BUILD_DIR)/. $(1)$(WEBROOT)/admin/
	rm -rf $(1)$(WEBROOT)/admin/.git $(1)$(WEBROOT)/admin/.github $(1)$(WEBROOT)/admin/node_modules
	find $(1)$(WEBROOT)/admin -maxdepth 1 -type f \( -name '.*' -o -name '*.md' -o -name 'package*.json' \) -delete
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/pihole-web.defaults $(1)/etc/uci-defaults/91-pihole-web
endef

$(eval $(call BuildPackage,pihole-web))
