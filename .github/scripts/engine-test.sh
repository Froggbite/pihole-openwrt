#!/bin/bash
# Prove that an engine runs on every architecture that uses it: install it
# into an empty root with that architecture's own OpenWrt libraries, then run
# it under QEMU user-mode emulation of such a CPU. Finds illegal
# instructions, a wrong floating-point convention, and missing libraries.
# Kernel differences are not covered; only a real router shows those. Nor is
# answering DNS: FTL does not get that far under user-mode emulation.
#
#   engine-test.sh ENGINE PART_DIR MATRIX_JSON     needs static QEMU user emulators, sudo

set -u
ENGINE="$1" PART="$(cd "$2" && pwd)" MATRIX="$3"
DIR="$(cd "$(dirname "$0")" && pwd)"
fails=0
OLD_QEMU="$(mktemp -d)"

# Architecture -> QEMU program and CPU: the same model, or the closest one
# that is not newer
cpu_of() {
	case "$1" in
		aarch64_cortex-a72) echo "aarch64 cortex-a72" ;;
		aarch64_cortex-a76) echo "aarch64 cortex-a76" ;;
		aarch64_*) echo "aarch64 cortex-a53" ;;
		arm_arm1176*) echo "arm arm1176" ;;
		arm_arm926*) echo "arm arm926" ;;
		arm_fa526) echo "arm sa1110" ;;		# ARMv4, like the FA526
		arm_xscale) echo "arm pxa255" ;;
		armeb_xscale) echo "armeb pxa255" ;;
		arm_cortex-a5_*|arm_cortex-a7*) echo "arm cortex-a7" ;;
		arm_cortex-a8_*) echo "arm cortex-a8" ;;
		arm_cortex-a9*) echo "arm cortex-a9" ;;
		arm_cortex-a15_*) echo "arm cortex-a15" ;;
		i386_pentium-mmx) echo "i386 pentium" ;;
		i386_pentium4) echo "i386 pentium3" ;;
		loongarch64_*) echo "loongarch64 la464" ;;
		mips64_octeonplus) echo "mips64 Octeon68XX" ;;
		mips64_*) echo "mips64 MIPS64R2-generic" ;;
		mips64el_*) echo "mips64el MIPS64R2-generic" ;;
		mips_mips32) echo "mips 4Kc" ;;
		mips_24kc) echo "mips 24Kc" ;;
		mipsel_mips32) echo "mipsel 4Kc" ;;
		mipsel_24kc_24kf) echo "mipsel 24Kf" ;;
		mipsel_24kc) echo "mipsel 24Kc" ;;
		mipsel_74kc) echo "mipsel 74Kf" ;;
		powerpc64_e5500) echo "ppc64 e5500" ;;
		powerpc_464fp) echo "ppc 460exb" ;;
		powerpc_8548) echo "ppc e500v2_v30" ;;
		riscv64_*) echo "riscv64 rv64" ;;
		x86_64) echo "x86_64 qemu64" ;;
		*) return 1 ;;
	esac
}

# The QEMU program for a CPU type. ARM uses Debian 12's QEMU 7.2: newer ones
# dropped the XScale, and give programs a clock function in Thumb code, which
# the C library for ARMv4 without Thumb (fa526) cannot call, so it crashes.
emulator() { # QEMU_ARCH DEST
	case "$1" in
	arm|armeb)
		[ -s "$OLD_QEMU/qemu-$1-static" ] || docker run --rm -v "$OLD_QEMU:/out" debian:bookworm-slim sh -ec '
			apt-get update -qq; apt-get install -y -qq --no-install-recommends qemu-user-static >/dev/null 2>&1
			cp /usr/bin/qemu-arm-static /usr/bin/qemu-armeb-static /out/' || return 1
		sudo cp "$OLD_QEMU/qemu-$1-static" "$2" ;;
	*)
		local emu="/usr/bin/qemu-$1-static"; [ -e "$emu" ] || emu="/usr/bin/qemu-$1"
		sudo cp -L "$emu" "$2" ;;
	esac
}

test_arch() {
	local a="$1" t v q cpu root repos out
	read -r t v < <(jq -r --arg a "$a" '.[] | select(.pkg_arch == $a) | "\(.target) \(.openwrt)"' "$MATRIX")
	read -r q cpu < <(cpu_of "$a") || { echo "  FAIL $a: no QEMU CPU set in engine-test.sh"; return 1; }
	root="$(mktemp -d)"
	repos="$(bash "$DIR/openwrt-repos.sh" "$v" "$t" "$a" | tr '\n' ' ')" && [ -n "$repos" ] || return 1
	out="$(docker run --rm -v "$root:/r" -v "$PART:/part:ro" -e A="$a" -e REPOS="$repos" \
		--entrypoint /bin/sh "openwrt/rootfs:x86_64-$v" -ec '
		mkdir -p /r/etc/apk/keys; cp /etc/apk/keys/* /r/etc/apk/keys/
		set --; for r in $REPOS; do set -- "$@" -X "$r"; done
		k="--root /r --arch $A --no-cache --repositories-file /dev/null"
		apk $k add --initdb
		apk $k "$@" --allow-untrusted --no-scripts add /part/pihole-ftl-*.apk' 2>&1)" ||
		{ echo "  FAIL $a: the engine does not install"; echo "$out" | tail -n 15 | sed 's/^/    /'; return 1; }
	emulator "$q" "$root/qemu" || { echo "  FAIL $a: no QEMU for $q"; return 1; }
	sudo mkdir -p "$root/proc" "$root/dev" "$root/tmp" "$root/etc/pihole" "$root/var/log/pihole"
	sudo mount --bind /dev "$root/dev"; sudo mount -t proc proc "$root/proc"

	ftl() { sudo timeout 120 chroot "$root" /qemu -cpu "$cpu" /usr/bin/pihole-FTL "$@" 2>&1; }
	ftl_debug() { sudo timeout 120 chroot "$root" /qemu -cpu "$cpu" "$@" /usr/bin/pihole-FTL version 2>&1; }
	local bad="" ver want
	want="v$(sed -n 's/^PKG_VERSION:=//p' "$DIR/../../net/pihole-ftl/Makefile")"
	ver="$(ftl version)"; [ "$ver" = "$want" ] || bad="$bad|version: ${ver:0:300}"
	out="$(ftl verify)" || bad="$bad|self-checksum: ${out:0:300}"
	# An SQL query with floating point: wrong conventions give wrong numbers
	out="$(ftl sqlite3 :memory: "SELECT printf('%.3f', 10.0 / 4) || ' ' || (40 + 2);")"
	[ "$out" = "2.500 42" ] || bad="$bad|sqlite: ${out:0:300}"
	out="$(sudo timeout 20 chroot "$root" /qemu -cpu "$cpu" /usr/libexec/pihole-ftl/as-pihole 2>&1)"
	case "$out" in usage:*) ;; *) bad="$bad|as-pihole: ${out:0:300}" ;; esac

	if [ -n "$bad" ]; then
		# Where it stopped: the last system calls and instructions
		echo "    -- last system calls"; ftl_debug -strace | tail -n 12 | cut -c1-200 | sed 's/^/      /'
		echo "    -- last instructions"; ftl_debug -d in_asm | tail -n 30 | cut -c1-120 | sed 's/^/      /'
	fi
	sudo umount "$root/proc" "$root/dev"

	if [ -n "$bad" ]; then
		echo "  FAIL $a (QEMU $q, $cpu)"; tr '|' '\n' <<<"$bad" | sed '/^$/d; s/^/    /'; return 1
	fi
	echo "  PASS $a (QEMU $q, $cpu)"
}

echo "== Engine $ENGINE"
for a in $(bash "$DIR/engines.sh" members "$ENGINE"); do test_arch "$a" || fails=$((fails + 1)); done
[ $fails -eq 0 ] || { echo "::error::Engine $ENGINE does not run on $fails of its architectures (see above)"; exit 1; }
