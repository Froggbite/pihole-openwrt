#!/usr/bin/env bash
# OpenWrt replacement for Pi-hole's updatecheck.sh.
#
# Upstream reads versions from git checkouts and asks GitHub for newer
# releases. On OpenWrt the versions are fixed by the installed packages and
# updates come from apk, so this writes /etc/pihole/versions from the package
# version files and reports the installed versions as the latest ones (the
# dashboard then shows no "update available" banner it could not act on).

if [[ "$(id -u)" -eq 0 ]]; then
    exec /usr/libexec/pihole/as-pihole /opt/pihole/updatecheck.sh "$@"
fi

cd / || exit 1

# shellcheck source=/dev/null
. /opt/pihole/utils.sh

pkg_version() {
    local v
    v="$(cat "/usr/share/pihole/${1}.version" 2>/dev/null)"
    echo "${v:-null}"
}

CORE_VERSION="$(pkg_version core)"
WEB_VERSION="$(pkg_version web)"
FTL_VERSION="$(pihole-FTL version 2>/dev/null)"
FTL_VERSION="${FTL_VERSION:-null}"
FTL_HASH="$(pihole-FTL --hash 2>/dev/null)"
FTL_HASH="${FTL_HASH:-null}"

VERSION_FILE="/etc/pihole/versions"
VERSION_FILE_TMP="$(mktemp "${VERSION_FILE}.XXXXXX")" || exit 1
trap 'rm -f "${VERSION_FILE_TMP}"' EXIT

for kv in \
    "CORE_VERSION=${CORE_VERSION}" "CORE_BRANCH=master" "CORE_HASH=${CORE_VERSION}" \
    "GITHUB_CORE_VERSION=${CORE_VERSION}" "GITHUB_CORE_HASH=${CORE_VERSION}" \
    "WEB_VERSION=${WEB_VERSION}" "WEB_BRANCH=master" "WEB_HASH=${WEB_VERSION}" \
    "GITHUB_WEB_VERSION=${WEB_VERSION}" "GITHUB_WEB_HASH=${WEB_VERSION}" \
    "FTL_VERSION=${FTL_VERSION}" "FTL_BRANCH=master" "FTL_HASH=${FTL_HASH}" \
    "GITHUB_FTL_VERSION=${FTL_VERSION}" "GITHUB_FTL_HASH=${FTL_HASH}"
do
    addOrEditKeyValPair "${VERSION_FILE_TMP}" "${kv%%=*}" "${kv#*=}"
done

chmod 0644 "${VERSION_FILE_TMP}"
mv -f "${VERSION_FILE_TMP}" "${VERSION_FILE}"
trap - EXIT
