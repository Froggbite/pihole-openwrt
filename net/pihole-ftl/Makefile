#
# Pi-hole FTL (DNS engine with embedded web server) for OpenWrt
#
# SPDX-License-Identifier: EUPL-1.2
#

include $(TOPDIR)/rules.mk

PKG_NAME:=pihole-ftl
PKG_VERSION:=6.9
PKG_RELEASE:=2

PKG_SOURCE:=FTL-$(PKG_VERSION).tar.gz
PKG_SOURCE_URL:=https://codeload.github.com/pi-hole/FTL/tar.gz/v$(PKG_VERSION)?
PKG_HASH:=e7733980cbb5659e0a66046eb3e6832a639f60c639025b837d104a4931eb3bc2
PKG_BUILD_DIR:=$(BUILD_DIR)/FTL-$(PKG_VERSION)

PKG_LICENSE:=EUPL-1.2
PKG_LICENSE_FILES:=LICENSE
PKG_BUILD_PARALLEL:=1

include $(INCLUDE_DIR)/package.mk
include $(INCLUDE_DIR)/cmake.mk

# FTL normally takes its version from git, which a release tarball does not
# have. src/gen_version.cmake reads these variables instead.
export GIT_BRANCH:=master
export GIT_TAG:=v$(PKG_VERSION)
export GIT_VERSION:=v$(PKG_VERSION)
export GIT_HASH:=v$(PKG_VERSION)
export GIT_DATE:=2026-11-11 18:30:30 +0000
export CI_ARCH:=$(ARCH_PACKAGES)

# FTL uses xxd to embed its API docs and Lua scripts ("xxd -i") and to append
# its checksum ("xxd -r -p"). The SDK only has a limited xxdi.pl as "xxd", so
# a perl shim covering those modes is put first in PATH and given to CMake.
XXD:=$(PKG_BUILD_DIR)/.hostbin/xxd
export PATH:=$(PKG_BUILD_DIR)/.hostbin:$(PATH)

# The binary carries a checksum of itself ("pihole-FTL verify"), which a later
# strip would invalidate. Build/Compile strips it and re-appends the checksum,
# so the packaging step must not strip it again.
STRIP:=:
RSTRIP:=:

CMAKE_OPTIONS += \
	-DCMAKE_BUILD_TYPE=MinSizeRel \
	-DRESOURCE_COMPILER=$(XXD) \
	-DUSE_READLINE=OFF \
	-DUSE_DBUS=OFF \
	-DUSE_NFTSET=OFF \
	-DUSE_CONNTRACK=OFF \
	-DUSE_MBED_TLS=ON

# PKGARCH all: one engine serves several package architectures
# (.github/engines), so apk may install it on any of them; the repository
# folder decides which router gets which engine.
# PROVIDES: raised when the pihole package needs something new from this one
# (2: the as-pihole helper), so upgrading pihole alone upgrades this too.
# procd-seccomp: only for engines whose CPU has a recorded list of system
# calls (net/pihole/files/seccomp).
define Package/pihole-ftl
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=IP Addresses and Names
  TITLE:=Pi-hole FTL: DNS engine, database and web/API server
  URL:=https://github.com/pi-hole/FTL
  DEPENDS:=+libgmp +libnettle +libidn2 +libmbedtls +TARGET_x86_64:procd-seccomp
  PKGARCH:=all
  PROVIDES:=pihole-engine-2
  USERID:=pihole:pihole
endef

define Package/pihole-ftl/description
  Pi-hole's FTL engine: a dnsmasq-based DNS server that applies Pi-hole
  blocklists, keeps query statistics, and serves the Pi-hole web interface
  and REST API from an embedded web server. Install the "pihole" package for
  the OpenWrt integration (service, dnsmasq takeover, gravity updates).
endef

define Build/Prepare
	$(call Build/Prepare/Default)
	$(INSTALL_DIR) $(PKG_BUILD_DIR)/.hostbin
	$(INSTALL_BIN) ./files/xxd $(PKG_BUILD_DIR)/.hostbin/xxd
	$(CP) ./src/as-pihole.c $(PKG_BUILD_DIR)/
endef

define Build/Compile
	$(TARGET_CC) $(TARGET_CPPFLAGS) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) -s \
		-o $(PKG_BUILD_DIR)/as-pihole $(PKG_BUILD_DIR)/as-pihole.c
	$(call Build/Compile/Default,pihole-FTL)
	# Strip, then re-append the self-checksum exactly as FTL's own
	# POST_BUILD step does: the text "sha256sum" plus 32 raw digest bytes.
	$(TARGET_CROSS)strip --strip-all -o $(CMAKE_BINARY_DIR)/pihole-FTL.stripped \
		$(CMAKE_BINARY_DIR)/pihole-FTL
	printf 'sha256sum' >> $(CMAKE_BINARY_DIR)/pihole-FTL.stripped
	sha256sum $(CMAKE_BINARY_DIR)/pihole-FTL.stripped | cut -d ' ' -f 1 | $(XXD) -r -p \
		>> $(CMAKE_BINARY_DIR)/pihole-FTL.stripped
endef

# FTL's install target runs setcap and executes the (cross-compiled) binary
define Build/Install
endef

define Package/pihole-ftl/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(CMAKE_BINARY_DIR)/pihole-FTL.stripped $(1)/usr/bin/pihole-FTL
	# Runs Pi-hole's scripts as the pihole user (used by the pihole package)
	$(INSTALL_DIR) $(1)/usr/libexec/pihole-ftl
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/as-pihole $(1)/usr/libexec/pihole-ftl/
endef

$(eval $(call BuildPackage,pihole-ftl))
