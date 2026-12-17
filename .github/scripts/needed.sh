#!/bin/bash
# Which tests does this run need? A test is skipped when it has passed
# before with exactly the files it uses (fingerprint.sh lists them). Each
# passed test leaves an artifact called passed-<test>-<fingerprint>
# (.github/actions/passed), kept for 90 days.
#
#   needed.sh OPENWRT_VERSION     prints lines for $GITHUB_OUTPUT
#
# A pass counts when it was on main or on the branch being built, so main and
# releases never rely on a test branch, whose engines are compiled separately.
# Any doubt (no answer from GitHub, an expired pass) means: run the test.
#
# Uses gh (GH_TOKEN, GITHUB_REPOSITORY, GITHUB_REF_NAME), and:
#   ALL=true       run everything
#   REUSED=true    the packages come from main, so nothing has to be built

set -u
VERSION="$1"
DIR="$(cd "$(dirname "$0")" && pwd)"
fp() { bash "$DIR/fingerprint.sh" "$1" "$VERSION" || exit 1; }
fp_packages="$(fp packages)" && fp_install="$(fp install)" &&
	fp_network="$(fp network)" && fp_memory="$(fp memory)" || exit 1

passed() { # NAME
	[ "${ALL:-}" != true ] || return 1
	gh api -X GET "repos/$GITHUB_REPOSITORY/actions/artifacts" -f name="passed-$1" -f per_page=100 2>/dev/null |
		jq -e --arg name "passed-$1" --arg ref "$GITHUB_REF_NAME" '
			any(.artifacts[]; .name == $name and .expired == false
				and .workflow_run.head_repository_id == .workflow_run.repository_id
				and (.workflow_run.head_branch == "main" or .workflow_run.head_branch == $ref))' >/dev/null 2>&1
}
needed() { if passed "$1"; then echo false; else echo true; fi; }

packages="$(needed "packages-$fp_packages")"
install="$(needed "install-$fp_install")"
network="$(needed "network-$fp_network")"
# One virtual machine per memory size: MB, and what the installer must do
memory="$(for m in "128 full" "64 small" "48 refused"; do
	passed "memory-${m% *}-$fp_memory" || jq -cn --argjson ram "${m% *}" --arg expect "${m#* }" '{ram: $ram, expect: $expect}'
done | jq -cs .)"

# Tests need the packages, so those are put together for any of them
build=false
if [ "${REUSED:-}" != true ] && [ "$packages $install $network $memory" != "false false false []" ]; then build=true; fi

echo "build=$build"
echo "install=$install"
echo "network=$network"
echo "memory=$memory"
echo "fp_packages=$fp_packages"
echo "fp_install=$fp_install"
echo "fp_network=$fp_network"
echo "fp_memory=$fp_memory"
