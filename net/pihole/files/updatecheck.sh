#!/usr/bin/env bash
# OpenWrt replacement for Pi-hole's updatecheck.sh.
#
# Upstream reads versions from git checkouts and asks GitHub for newer
# releases. On OpenWrt the versions are fixed by the installed packages and
# updates come from apk, so this writes /etc/pihole/versions from the package
# version files. The latest versions come from this project's package
# repository (see check_repository), not from Pi-hole's GitHub releases.

if [[ "$(id -u)" -eq 0 ]]; then
    exec /usr/libexec/pihole-ftl/as-pihole /opt/pihole/updatecheck.sh "$@"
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

# The newest Pi-hole versions packaged in this project's repository, so the
# dashboard can say "update available" (option update_notice). The packages
# branch is listed through api.github.com, which is reachable from networks
# that cannot reach github.com. Without an answer, the installed versions
# count as the latest.
GITHUB_CORE_VERSION="${CORE_VERSION}"
GITHUB_WEB_VERSION="${WEB_VERSION}"
GITHUB_FTL_VERSION="${FTL_VERSION}"

vsort() { sort -t . -k 1,1n -k 2,2n -k 3,3n; }

# Version from the newest file name like "pihole-ftl-6.10-r1.apk" -> v6.10
newest() {
    local prefix="$1" names="$2"
    printf '%s\n' "${names}" | sed -n "s/^${prefix}-\([0-9][0-9.]*\)-r[0-9]*\.apk$/\1/p" |
        vsort | tail -n 1 | sed 's/^/v/'
}

# Is version $1 (vX.Y[.Z]) newer than $2?
newer() {
    [[ "$1" == v[0-9]* && "$2" == v[0-9]* && "$1" != "$2" ]] || return 1
    [[ "$(printf '%s\n%s\n' "${1#v}" "${2#v}" | vsort | tail -n 1)" == "${1#v}" ]]
}

check_repository() {
    local url path repo arch names v
    [[ "$(uci -q get pihole.main.update_notice)" == 0 ]] && return
    # https://raw.githubusercontent.com/<owner>/<repo>/packages/<arch>/packages.adb
    url="$(head -n 1 /etc/apk/repositories.d/pihole.list 2>/dev/null)"
    path="${url#https://raw.githubusercontent.com/}"
    [[ "${path}" == "${url}" ]] && return
    repo="$(echo "${path}" | cut -d/ -f1-2)"
    arch="$(echo "${path}" | cut -d/ -f4)"
    names="$(wget -q -T 15 -O - "${PIHOLE_REPO_API:-https://api.github.com}/repos/${repo}/contents/${arch}?ref=packages" 2>/dev/null |
        jsonfilter -e '@[*].name' 2>/dev/null)"
    [[ -n "${names}" ]] || return 0
    v="$(newest pihole "${names}")";     newer "${v}" "${CORE_VERSION}" && GITHUB_CORE_VERSION="${v}"
    v="$(newest pihole-web "${names}")"; newer "${v}" "${WEB_VERSION}" && GITHUB_WEB_VERSION="${v}"
    v="$(newest pihole-ftl "${names}")"; newer "${v}" "${FTL_VERSION}" && GITHUB_FTL_VERSION="${v}"
}
# --local (used at service start, before DNS works): skip the network and
# keep the latest versions found by the last daily check
previous() {
    sed -n "s/^$1=//p" /etc/pihole/versions 2>/dev/null | head -n 1
}
if [[ "${1:-}" == --local ]]; then
    if [[ "$(uci -q get pihole.main.update_notice)" != 0 ]]; then
        v="$(previous GITHUB_CORE_VERSION)"; newer "${v}" "${CORE_VERSION}" && GITHUB_CORE_VERSION="${v}"
        v="$(previous GITHUB_WEB_VERSION)";  newer "${v}" "${WEB_VERSION}" && GITHUB_WEB_VERSION="${v}"
        v="$(previous GITHUB_FTL_VERSION)";  newer "${v}" "${FTL_VERSION}" && GITHUB_FTL_VERSION="${v}"
    fi
else
    check_repository
fi

GITHUB_FTL_HASH="${FTL_HASH}"
[[ "${GITHUB_FTL_VERSION}" == "${FTL_VERSION}" ]] || GITHUB_FTL_HASH="${GITHUB_FTL_VERSION}"

VERSION_FILE="/etc/pihole/versions"
VERSION_FILE_TMP="$(mktemp "${VERSION_FILE}.XXXXXX")" || exit 1
trap 'rm -f "${VERSION_FILE_TMP}"' EXIT

for kv in \
    "CORE_VERSION=${CORE_VERSION}" "CORE_BRANCH=master" "CORE_HASH=${CORE_VERSION}" \
    "GITHUB_CORE_VERSION=${GITHUB_CORE_VERSION}" "GITHUB_CORE_HASH=${GITHUB_CORE_VERSION}" \
    "WEB_VERSION=${WEB_VERSION}" "WEB_BRANCH=master" "WEB_HASH=${WEB_VERSION}" \
    "GITHUB_WEB_VERSION=${GITHUB_WEB_VERSION}" "GITHUB_WEB_HASH=${GITHUB_WEB_VERSION}" \
    "FTL_VERSION=${FTL_VERSION}" "FTL_BRANCH=master" "FTL_HASH=${FTL_HASH}" \
    "GITHUB_FTL_VERSION=${GITHUB_FTL_VERSION}" "GITHUB_FTL_HASH=${GITHUB_FTL_HASH}"
do
    addOrEditKeyValPair "${VERSION_FILE_TMP}" "${kv%%=*}" "${kv#*=}"
done

chmod 0644 "${VERSION_FILE_TMP}"
mv -f "${VERSION_FILE_TMP}" "${VERSION_FILE}"
trap - EXIT
