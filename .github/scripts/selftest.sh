#!/bin/bash
# Tests for the CI scripts that run on the GitHub runner (bash, curl, jq,
# git, python3): arch-matrix.sh against a local copy of the download
# server, publish-packages.sh against a local repository.

set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"
fails=0
pass() { echo "  PASS $*"; }
fail() { echo "  FAIL $*"; fails=$((fails + 1)); }
expect() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: got '$2', want '$3'"; fi; }
cleanup() { [ -n "${SERVER:-}" ] && kill "$SERVER" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT

echo "== arch-matrix.sh"
W="$T/www"
mkdir -p "$W"/packages/{mipsel_24kc,x86_64,aarch64_cortex-a53,riscv64_generic}
target() { mkdir -p "$W/targets/$1/packages"; echo "{\"version\":2,\"architecture\":\"$2\"}" > "$W/targets/$1/packages/index.json"; }
target ath79/generic mips_24kc
target mediatek/filogic aarch64_cortex-a53
target mediatek/mt7622 aarch64_cortex-a53
target ramips/mt7620 mipsel_24kc
target ramips/mt7621 mipsel_24kc
target x86/64 x86_64
target x86/generic i386_pentium4
target starfive/generic riscv64_generic
kmods() { mkdir -p "$W/targets/$1/kmods/6.12.112-1-abc"; echo "{\"version\":2,\"packages\":{\"kmod-fs-ext4\":\"1\"$2}}" > "$W/targets/$1/kmods/6.12.112-1-abc/index.json"; }
kmods mediatek/filogic ""
kmods mediatek/mt7622 ',"kmod-usb-storage":"1"'
kmods ramips/mt7621 ',"kmod-usb-storage":"1"'
kmods ramips/mt7620 ',"kmod-usb-storage":"1"'
port=$((20000 + RANDOM % 20000))
(cd "$W" && exec python3 -m http.server "$port" --bind 127.0.0.1 >/dev/null 2>&1) &
SERVER=$!
for _ in $(seq 50); do curl -fs "http://127.0.0.1:$port/" >/dev/null && break; sleep 0.1; done

echo "riscv64_generic  no FTL build yet (test)" > "$T/skip"
out="$(BASE="http://127.0.0.1:$port" bash "$DIR/arch-matrix.sh" 25.12.6 "$T/skip" 2>"$T/err")"; rc=$?
expect "exit 0" "$rc" 0
expect "skipped arch left out" "$(jq -r '.[].pkg_arch' <<<"$out" | sort | tr '\n' ' ')" "aarch64_cortex-a53 mipsel_24kc x86_64 "
expect "skip reported" "$(cat "$T/err")" "Skipped: riscv64_generic (no FTL build yet (test))"
expect "mipsel uses the tested target" "$(jq -r '.[] | select(.pkg_arch == "mipsel_24kc") | .target' <<<"$out")" ramips/mt7621
expect "x86_64 target" "$(jq -r '.[] | select(.pkg_arch == "x86_64") | .target' <<<"$out")" x86/64
expect "first target with USB storage" "$(jq -r '.[] | select(.pkg_arch == "aarch64_cortex-a53") | "\(.target) \(.usb)"' <<<"$out")" "mediatek/mt7622 true"
expect "no USB storage on the target" "$(jq -r '.[] | select(.pkg_arch == "x86_64") | .usb' <<<"$out")" false
expect "preferred target keeps USB" "$(jq -r '.[] | select(.pkg_arch == "mipsel_24kc") | .usb' <<<"$out")" true
expect "SDK name" "$(jq -r '.[] | select(.pkg_arch == "x86_64") | .arch' <<<"$out")" x86_64-25.12.6

: > "$T/skip"
mkdir -p "$W/packages/powerpc_464fp"
BASE="http://127.0.0.1:$port" bash "$DIR/arch-matrix.sh" 25.12.6 "$T/skip" >/dev/null 2>"$T/err"
expect "arch without a target fails" "$? $(cat "$T/err")" "1 No target uses powerpc_464fp"
rmdir "$W/packages/powerpc_464fp"

echo "== publish-packages.sh"
git init -q --bare "$T/origin.git"
git init -q "$T/work" && cd "$T/work" || exit 1
git config user.name test; git config user.email test@example.invalid
git commit -q --allow-empty -m init && git remote add origin "$T/origin.git" && git push -q origin HEAD:main
dist() { # TAG ARCH... -> $T/dist-TAG
	for a in "${@:2}"; do mkdir -p "$T/dist-$1/$a"; echo "$1 $a" > "$T/dist-$1/$a/packages.adb"; echo "$1" > "$T/dist-$1/$a/pihole-$1.apk"; done
}
branch_file() { git --git-dir="$T/origin.git" show "packages:$1" 2>/dev/null; }
commits() { git --git-dir="$T/origin.git" rev-list --count packages; }

dist v1.6.0 mipsel_24kc x86_64
RETRY_DELAY=0 bash "$DIR/publish-packages.sh" v1.6.0 true "$T/dist-v1.6.0" >/dev/null
expect "first publish" "$(branch_file mipsel_24kc/packages.adb) $(commits)" "v1.6.0 mipsel_24kc 1"
expect "README names the release" "$(branch_file README.md | sed -n 's/^Release: //p')" v1.6.0

dist v1.6.1 mipsel_24kc x86_64 aarch64_cortex-a53
RETRY_DELAY=0 bash "$DIR/publish-packages.sh" v1.6.1 true "$T/dist-v1.6.1" >/dev/null
expect "replaced, history reset" "$(branch_file aarch64_cortex-a53/pihole-v1.6.1.apk) $(commits)" "v1.6.1 1"
expect "old files gone" "$(branch_file x86_64/pihole-v1.6.0.apk)" ""

dist v1.5.9 mipsel_24kc
out="$(RETRY_DELAY=0 bash "$DIR/publish-packages.sh" v1.5.9 false "$T/dist-v1.5.9")"
expect "older tag publishes nothing" "$(branch_file README.md | sed -n 's/^Release: //p')" v1.6.1
out="$(RETRY_DELAY=0 bash "$DIR/publish-packages.sh" v1.5.9 true "$T/dist-v1.5.9")"
expect "newer release on the branch is kept" "$(branch_file README.md | sed -n 's/^Release: //p') ${out:0:19}" "v1.6.1 The packages branch"

mkdir -p "$T/empty"
RETRY_DELAY=0 bash "$DIR/publish-packages.sh" v1.7.0 true "$T/empty" >/dev/null 2>&1
expect "nothing to publish fails" "$?" 1


echo "== seccomp-check.sh"
mkdir -p "$T/sc"
sc() { printf '{"defaultAction":"SCMP_ACT_KILL_PROCESS","syscalls":[{"names":[%s],"action":"SCMP_ACT_ALLOW"}]}' "$2" > "$T/sc/$1"; }
sc list.json '"read","write","openat","clone3"'
sc trace-ok.json '"read","openat"'
sc trace-new.json '"read","io_uring_setup"'
bash "$DIR/seccomp-check.sh" "$T/sc/trace-ok.json" "$T/sc/list.json" >/dev/null
expect "recorded calls on the list pass (extra allowed calls are fine)" "$?" 0
out="$(bash "$DIR/seccomp-check.sh" "$T/sc/trace-new.json" "$T/sc/list.json")"
expect "missing call fails and is named" "$? $(echo "$out" | sed -n 's/^  //p')" "1 io_uring_setup"
bash "$DIR/seccomp-check.sh" "$T/sc/trace-new.json" "$T/sc/list.json" --write >/dev/null
expect "--write adds it" "$(grep -c '"io_uring_setup"' "$T/sc/list.json") $(grep -c '"' "$T/sc/list.json")" "1 9"
bash "$DIR/seccomp-check.sh" "$T/sc/trace-new.json" "$T/sc/list.json" >/dev/null
expect "then passes" "$?" 0
: > "$T/sc/empty.json"
bash "$DIR/seccomp-check.sh" "$T/sc/empty.json" "$T/sc/list.json" >/dev/null 2>&1
expect "empty recording is an error" "$?" 2

echo
[ $fails -eq 0 ] && echo "CI script tests passed" || echo "CI script tests: $fails FAILED"
[ $fails -eq 0 ]
