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


echo "== engine groups, build plan, assembling"
R="$T/repo"; git clone -q "$DIR/../.." "$R" 2>/dev/null
git -C "$R" config user.name test; git -C "$R" config user.email test@example.invalid
all="$(cd "$R" && for e in $(bash "$DIR/engines.sh" list); do bash "$DIR/engines.sh" members "$e"; done)"
matrix() { jq -Rcs 'split("\n") | map(select(. != "") | {pkg_arch: .})'; }
plan() { (cd "$R" && bash "$DIR/build-plan.sh" 25.12.6); }
fp() { (cd "$R" && bash "$DIR/fingerprint.sh" "$1" "${2:-25.12.6}"); }
expect "each architecture is in one group" "$(sort <<<"$all" | uniq -d)" ""
out="$(matrix <<<"$all" | plan)"
expect "plan: shared packages and one part per engine" "$(jq length <<<"$out")" "$(( $(cd "$R" && bash "$DIR/engines.sh" list | wc -l) + 1 ))"
expect "plan: fingerprints are set" "$(jq -r '.[].fingerprint' <<<"$out" | grep -cE '^[0-9a-f]{32}$')" "$(jq length <<<"$out")"
out="$(printf '%s\nnew_arch\n' "$all" | matrix | plan 2>&1)"
expect "plan: unknown architecture fails" "$? $out" "1 In no engine group, add to .github/engines: new_arch"
out="$(sed '/^riscv64_generic$/d' <<<"$all" | matrix | plan 2>&1)"
expect "plan: group without a target fails" "$? ${out##*: }" "1 riscv64_generic"
e0="$(fp x86_64)" s0="$(fp shared)"
expect "fingerprint: OpenWrt version counts" "$([ "$(fp x86_64 25.12.7)" != "$e0" ] && echo changed)" changed
echo "# test" >> "$R/net/pihole/Makefile"; git -C "$R" commit -qam "pihole only"
expect "fingerprint: a pihole change keeps the engine" "$(fp x86_64)" "$e0"
expect "fingerprint: a pihole change rebuilds shared" "$([ "$(fp shared)" != "$s0" ] && echo changed)" changed
s1="$(fp shared)"
echo "# test" >> "$R/net/pihole-ftl/Makefile"; git -C "$R" commit -qam "engine only"
expect "fingerprint: an engine change rebuilds it" "$([ "$(fp x86_64)" != "$e0" ] && echo changed)" changed
expect "fingerprint: an engine change keeps shared" "$(fp shared)" "$s1"

mkdir -p "$T/parts"
for p in shared $(cd "$R" && bash "$DIR/engines.sh" list); do
	mkdir -p "$T/parts/$p"; echo "$p" > "$T/parts/$p/$([ $p = shared ] && echo pihole || echo pihole-ftl)-1.apk"; fp "$p" > "$T/parts/$p/FINGERPRINT"
done
(cd "$R" && bash "$DIR/assemble.sh" "$T/parts" "$T/out" 25.12.6) >/dev/null
expect "assemble: each folder has its own engine" "$(cat "$T/out/arm_fa526/pihole-ftl-1.apk") $(cat "$T/out/arm_fa526/pihole-1.apk")" "arm_fa526 shared"
echo outdated > "$T/parts/x86_64/FINGERPRINT"
(cd "$R" && bash "$DIR/assemble.sh" "$T/parts" "$T/out2" 25.12.6) >/dev/null
expect "assemble: an outdated engine is refused" "$?" 1

echo "== needed.sh"
mkdir -p "$T/bin" "$T/passes"
# Stands in for GitHub: answers with $T/passes/<artifact name>, if it exists
cat > "$T/bin/gh" <<'X'
#!/bin/bash
for a in "$@"; do case "$a" in name=*) n="${a#name=}" ;; esac; done
[ ! -e "$PASSES/offline" ] || exit 1
cat "$PASSES/$n" 2>/dev/null || echo '{"total_count":0,"artifacts":[]}'
X
chmod +x "$T/bin/gh"
pass_on() { # BRANCH TEST... : these passed there, for the files as they are now
	local b="$1" t f; shift
	for t in "$@"; do
		f="passed-$t-$(fp "${t%%-*}")"
		echo "{\"artifacts\":[{\"name\":\"$f\",\"expired\":${EXPIRED:-false},\"workflow_run\":{\"repository_id\":1,\"head_repository_id\":${HEAD_REPO:-1},\"head_branch\":\"$b\"}}]}" > "$T/passes/$f"
	done
}
need() { (cd "$R" && PATH="$T/bin:$PATH" PASSES="$T/passes" GITHUB_REPOSITORY=o/r GITHUB_REF_NAME="${REF:-main}" bash "$DIR/needed.sh" 25.12.6 | grep -v '^fp_' | tr '\n' ' '); }
change() { echo "# test" >> "$R/$1"; git -C "$R" commit -qam "change $1"; }
every="packages install network memory-128 memory-64 memory-48"
vms='[{"ram":128,"expect":"full"},{"ram":64,"expect":"small"},{"ram":48,"expect":"refused"}]'
all_needed="build=true install=true network=true memory=$vms "
none_needed="build=false install=false network=false memory=[] "
expect "nothing passed yet: everything runs" "$(need)" "$all_needed"
pass_on test/a $every
expect "a pass on another branch does not count" "$(need)" "$all_needed"
expect "a pass on the same branch does" "$(REF=test/a need)" "$none_needed"
HEAD_REPO=2 pass_on main $every
expect "nor one from a fork" "$(need)" "$all_needed"
EXPIRED=true pass_on main $every
expect "nor an expired one" "$(need)" "$all_needed"
pass_on main $every
expect "all passed on main: nothing runs" "$(need)" "$none_needed"
expect "main's passes count on a branch and for a release" "$(REF=v1.2.3 need)" "$none_needed"
expect "ALL runs everything" "$(ALL=true need)" "$all_needed"
touch "$T/passes/offline"
expect "GitHub does not answer: everything runs" "$(need)" "$all_needed"
rm "$T/passes/offline"
change README.md
expect "documentation: nothing runs" "$(need)" "$none_needed"
change tests/run.sh
expect "script tests: nothing else runs" "$(need)" "$none_needed"
change .github/scripts/vm-test.sh
expect "memory test changed: only that one" "$(need)" "build=true install=false network=false memory=$vms "
pass_on main memory-128 memory-48
expect "one memory size failed: only that one again" "$(need)" 'build=true install=false network=false memory=[{"ram":64,"expect":"small"}] '
expect "a release with main's packages builds nothing" "$(REUSED=true need)" 'build=false install=false network=false memory=[{"ram":64,"expect":"small"}] '
pass_on main memory-64
change luci/luci-app-pihole/root/usr/libexec/rpcd/luci.pihole
expect "LuCI: no memory test" "$(need)" "build=true install=true network=true memory=[] "
change net/pihole-usb/files/usb
expect "USB support: no memory test" "$(need)" "build=true install=true network=true memory=[] "
pass_on main $every
for f in net/pihole/files/pihole.init net/pihole-ftl/Makefile net/pihole-web/Makefile install.sh .github/workflows/build.yml; do
	change "$f"
	expect "$f: everything" "$(need)" "$all_needed"
	pass_on main $every
done
expect "fingerprint of an earlier commit" "$(cd "$R" && bash "$DIR/fingerprint.sh" memory 25.12.6 HEAD~1 | grep -vc "$(fp memory)")" 1

echo "== check-versions.sh"
git -C "$R" tag v90.0.0
echo "# test" >> "$R/net/pihole-ftl/Makefile"; git -C "$R" commit -qam "no bump"
(cd "$R" && bash "$DIR/check-versions.sh" v90.0.0) >/dev/null
expect "changed without a new version fails" "$?" 1
sed -i 's/^PKG_RELEASE:=.*/PKG_RELEASE:=999/' "$R/net/pihole-ftl/Makefile"; git -C "$R" commit -qam "bump"
(cd "$R" && bash "$DIR/check-versions.sh" v90.0.0) >/dev/null
expect "changed with a new version passes" "$?" 0

echo
[ $fails -eq 0 ] && echo "CI script tests passed" || echo "CI script tests: $fails FAILED"
[ $fails -eq 0 ]
