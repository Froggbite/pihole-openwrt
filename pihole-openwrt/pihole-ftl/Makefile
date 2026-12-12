include $(TOPDIR)/rules.mk

PKG_NAME:=pihole-ftl
PKG_VERSION:=6.9
PKG_RELEASE:=1

PKG_SOURCE:=FTL-v$(PKG_VERSION).tar.gz
PKG_SOURCE_URL:=https://codeload.github.com/pi-hole/FTL/tar.gz/v$(PKG_VERSION)?
# Development placeholder; run `make package/pihole-ftl/check FIXUP=1` to pin the real hash
PKG_HASH:=skip
PKG_BUILD_DIR:=$(BUILD_DIR)/FTL-$(PKG_VERSION)

PKG_LICENSE:=EUPL-1.2
PKG_LICENSE_FILES:=LICENSE
PKG_MAINTAINER:=You <you@example.com>

PKG_BUILD_PARALLEL:=1
CMAKE_INSTALL:=0

include $(INCLUDE_DIR)/package.mk
include $(INCLUDE_DIR)/cmake.mk

define Package/pihole-ftl
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=IP Addresses and Names
  TITLE:=Pi-hole FTL (DNS sinkhole engine, v6)
  URL:=https://github.com/pi-hole/FTL
  DEPENDS:=+libnettle +libgmp +libmbedtls
  USERID:=pihole=1010:pihole=1010
endef

define Package/pihole-ftl/description
  Pi-hole v6 FTL: DNS resolver, blocklist engine, and built-in web/API server.
  The admin web UI is a separate static bundle (see README).
endef

define Package/pihole-ftl/conffiles
/etc/config/pihole
/etc/pihole/
endef

# Assumption to verify on first build: option names follow upstream build.sh
CMAKE_OPTIONS += \
	-DSTATIC_BUILD=OFF \
	-DGIT_BRANCH=master \
	-DGIT_VERSION=v$(PKG_VERSION) \
	-DGIT_HASH=release \
	-DGIT_DATE=release

# FTL builds with -Werror; newer toolchains trip on warnings in bundled code
TARGET_CFLAGS += -Wno-error

define Package/pihole-ftl/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(CMAKE_BINARY_DIR)/pihole-FTL $(1)/usr/bin/
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/pihole-ftl.init $(1)/etc/init.d/pihole-ftl
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/pihole.config $(1)/etc/config/pihole
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/pihole-ftl.defaults $(1)/etc/uci-defaults/90-pihole-ftl
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/pihole-gravity-install $(1)/usr/sbin/
endef

# Give DNS back to dnsmasq if the package is removed, so the LAN is never left without DNS
define Package/pihole-ftl/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	/etc/init.d/pihole-ftl stop 2>/dev/null
	if [ "$$(uci -q get dhcp.@dnsmasq[0].port)" = "5335" ]; then
		uci -q delete dhcp.@dnsmasq[0].port
		uci commit dhcp
		/etc/init.d/dnsmasq restart
	fi
}
exit 0
endef

$(eval $(call BuildPackage,pihole-ftl))
