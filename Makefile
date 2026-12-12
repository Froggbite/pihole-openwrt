include $(TOPDIR)/rules.mk

PKG_NAME:=pihole-openwrt
PKG_VERSION:=6.9
PKG_RELEASE:=2
PKG_BUILD_DIR:=$(BUILD_DIR)/FTL-$(PKG_VERSION)
PKG_SOURCE:=pihole-ftl-$(PKG_VERSION).tar.gz
PKG_SOURCE_URL:=https://codeload.github.com/pi-hole/FTL/tar.gz/refs/tags
PKG_SOURCE_URL_FILE:=v$(PKG_VERSION)
PKG_HASH:=e7733980cbb5659e0a66046eb3e6832a639f60c639025b837d104a4931eb3bc2
PKG_LICENSE:=EUPL-1.2
PKG_LICENSE_FILES:=LICENSE
PKG_BUILD_PARALLEL:=1

CORE_VERSION:=6.6
WEB_VERSION:=6.6.1
CORE_ARCHIVE:=pihole-core-$(CORE_VERSION).tar.gz
WEB_ARCHIVE:=pihole-web-$(WEB_VERSION).tar.gz

include $(INCLUDE_DIR)/package.mk
include $(INCLUDE_DIR)/cmake.mk

define Download/pihole-core
  FILE:=$(CORE_ARCHIVE)
  URL:=https://codeload.github.com/pi-hole/pi-hole/tar.gz/refs/tags
  URL_FILE:=v$(CORE_VERSION)
  HASH:=0d2b8eafd888a59a16f08f9cef7b3ab6e55a7a5adc4878fd12126f7c61602c4a
endef
$(eval $(call Download,pihole-core))

define Download/pihole-web
  FILE:=$(WEB_ARCHIVE)
  URL:=https://codeload.github.com/pi-hole/web/tar.gz/refs/tags
  URL_FILE:=v$(WEB_VERSION)
  HASH:=34d82b58a0b601803769e66c0f3e1d8bd06513449625e38e07afa007399284d9
endef
$(eval $(call Download,pihole-web))

define Package/pihole-openwrt
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Pi-hole FTL, web dashboard and blocklist updater
  URL:=https://pi-hole.net/
  DEPENDS:=@TARGET_ramips_mt7621 +libatomic +libgmp +libnettle +libidn2 +libunistring +bash +curl +ca-bundle +flock +bind-dig +coreutils-date +coreutils-mktemp +coreutils-sha1sum +coreutils-stat +coreutils-stty
  USERID:=pihole:pihole
endef

define Package/pihole-openwrt/description
 Pi-hole for ramips/mt7621 as a local upstream for OpenWrt dnsmasq.
 The service is disabled until configured and uses loopback DNS and HTTP.
endef

define Package/pihole-openwrt/conffiles
/etc/config/pihole
endef

# Keep MIPS stack-protector and size-optimization diagnostics as warnings.
TARGET_CFLAGS += -Wno-error=stack-protector -Wno-error=inline

CMAKE_OPTIONS += \
	-DCMAKE_BUILD_TYPE=MinSizeRel \
	-DCMAKE_C_STANDARD_LIBRARIES=-latomic \
	-DSTATIC=OFF \
	-DUSE_DBUS=OFF \
	-DUSE_READLINE=OFF \
	-DUSE_MBED_TLS=OFF

MAKE_VARS += \
	GIT_BRANCH=master \
	GIT_VERSION=v$(PKG_VERSION) \
	GIT_TAG=v$(PKG_VERSION) \
	GIT_HASH=2a0fcb7421d84d065f4501eb226d2775d3767011 \
	GIT_DATE=2026-11-11 \
	CI_ARCH=mipsel_24kc

define Build/Prepare
	$(call Build/Prepare/Default)
	$(INSTALL_DIR) $(PKG_BUILD_DIR)/pihole-core $(PKG_BUILD_DIR)/pihole-web
	tar -xzf $(DL_DIR)/$(CORE_ARCHIVE) --strip-components=1 -C $(PKG_BUILD_DIR)/pihole-core
	patch -d $(PKG_BUILD_DIR)/pihole-core -p1 < ./files/gravity-openwrt.patch
	tar -xzf $(DL_DIR)/$(WEB_ARCHIVE) --strip-components=1 -C $(PKG_BUILD_DIR)/pihole-web
endef

define Build/Compile
	+$(MAKE_VARS) $(NINJA) -C $(CMAKE_BINARY_DIR)
	$(TARGET_CC) $(TARGET_CPPFLAGS) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) -o $(PKG_BUILD_DIR)/pihole-user ./files/pihole-user.c
endef

define Build/Install
	+$(MAKE_VARS) DESTDIR="$(PKG_INSTALL_DIR)" $(NINJA) -C $(CMAKE_BINARY_DIR) install
endef

define Package/pihole-openwrt/install
	$(INSTALL_DIR) $(1)/usr/bin $(1)/usr/sbin $(1)/usr/local/bin $(1)/etc/init.d $(1)/etc/config
	$(INSTALL_DIR) $(1)/usr/libexec/pihole-openwrt $(1)/usr/share/pihole/web/admin
	$(INSTALL_DIR) $(1)/etc/.pihole/advanced/Scripts $(1)/etc/.pihole/advanced/Templates $(1)/opt/pihole
	$(INSTALL_BIN) $(PKG_INSTALL_DIR)/usr/bin/pihole-FTL $(1)/usr/bin/
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/pihole-user $(1)/usr/sbin/
	$(INSTALL_BIN) ./files/pihole.init $(1)/etc/init.d/pihole
	$(INSTALL_CONF) ./files/pihole.config $(1)/etc/config/pihole
	$(INSTALL_DATA) ./files/pihole.toml $(1)/usr/share/pihole/openwrt.toml
	$(INSTALL_BIN) ./files/prepare $(1)/usr/libexec/pihole-openwrt/prepare
	$(INSTALL_BIN) ./files/pihole $(1)/usr/local/bin/pihole
	$(LN) ../local/bin/pihole $(1)/usr/bin/pihole
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/pihole-core/gravity.sh $(1)/opt/pihole/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/pihole-core/advanced/Scripts/utils.sh $(PKG_BUILD_DIR)/pihole-core/advanced/Scripts/COL_TABLE $(1)/opt/pihole/
	$(CP) $(PKG_BUILD_DIR)/pihole-core/advanced/Scripts/database_migration $(1)/etc/.pihole/advanced/Scripts/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/pihole-core/advanced/Templates/gravity*.sql $(1)/etc/.pihole/advanced/Templates/
	$(CP) $(PKG_BUILD_DIR)/pihole-web/*.lp $(addprefix $(PKG_BUILD_DIR)/pihole-web/,img scripts style vendor) $(1)/usr/share/pihole/web/admin/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/LICENSE $(1)/usr/share/pihole/FTL-LICENSE
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/pihole-core/LICENSE $(1)/usr/share/pihole/Core-LICENSE
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/pihole-web/LICENSE $(1)/usr/share/pihole/Web-LICENSE
endef

$(eval $(call BuildPackage,pihole-openwrt))
