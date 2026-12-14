#
# USB storage for Pi-hole: blocklists and query history on a USB drive
#
# SPDX-License-Identifier: EUPL-1.2
#

include $(TOPDIR)/rules.mk

PKG_NAME:=pihole-usb
PKG_VERSION:=1.0
PKG_RELEASE:=1

PKG_LICENSE:=EUPL-1.2

include $(INCLUDE_DIR)/package.mk

define Package/pihole-usb
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=IP Addresses and Names
  TITLE:=USB storage for Pi-hole
  URL:=https://github.com/Froggbite/pihole-openwrt
  DEPENDS:=+pihole +kmod-usb-storage +kmod-fs-ext4 +block-mount +e2fsprogs
  PKGARCH:=all
endef

define Package/pihole-usb/description
  Keeps Pi-hole's blocklists and query history on a USB drive, so large
  blocklists fit and history survives reboots. The drive is formatted as
  ext4 for Pi-hole only. Without the drive, Pi-hole uses the flash copy of
  the blocklists. Set up in LuCI (Services, Pi-hole, Settings) or with
  /usr/libexec/pihole/usb.
endef

define Build/Compile
endef

define Package/pihole-usb/install
	$(INSTALL_DIR) $(1)/usr/libexec/pihole
	$(INSTALL_BIN) ./files/usb $(1)/usr/libexec/pihole/usb
endef

# Reinstalled after a firmware upgrade (which keeps /etc/config/fstab and
# /etc/config/pihole): mount the Pi-hole drive again and move Pi-hole back
# onto it, instead of waiting for the next reboot
define Package/pihole-usb/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
if [ "$$(uci -q get pihole.main.usb)" = 1 ]; then
	block mount >/dev/null 2>&1
	/etc/init.d/pihole restart
fi
exit 0
endef

$(eval $(call BuildPackage,pihole-usb))
