#!/bin/bash
# Compare a seccomp recording ("/etc/init.d/pihole trace") with a filter
# list, both in procd's format. Lists the system calls the recording made
# that the list does not allow.
#
#   seccomp-check.sh TRACE LIST           exit 1 if any call is missing
#   seccomp-check.sh TRACE LIST --write   add the missing calls to LIST
#
# Calls the list allows but the recording did not make are fine: the list
# also holds calls on rarer paths than one recording covers.

set -u
TRACE="$1" LIST="$2" MODE="${3:-}"

# The call names of a procd seccomp file (lower case; keys are dropped)
names() {
	grep -o '"[a-z0-9_]*"' "$1" | tr -d '"' |
		grep -vxE 'syscalls|names|action' | sort -u
}

for f in "$TRACE" "$LIST"; do
	[ -s "$f" ] || { echo "Missing or empty: $f" >&2; exit 2; }
done
traced="$(names "$TRACE")"
[ -n "$traced" ] || { echo "No system calls in $TRACE" >&2; exit 2; }

missing="$(comm -23 <(echo "$traced") <(names "$LIST"))"
if [ -z "$missing" ]; then
	echo "All $(echo "$traced" | grep -c .) recorded calls are on the list ($LIST)"
	exit 0
fi

if [ "$MODE" = --write ]; then
	all="$( (names "$LIST"; echo "$missing") | sort -u)"
	{
		printf '{\n\t"defaultAction": "SCMP_ACT_KILL_PROCESS",\n\t"syscalls": [\n\t\t{\n\t\t\t"names": [\n'
		echo "$all" | sed 's/.*/\t\t\t\t"&",/' | sed '$ s/,$//'
		printf '\t\t\t],\n\t\t\t"action": "SCMP_ACT_ALLOW"\n\t\t}\n\t]\n}\n'
	} > "$LIST"
	echo "Added to $LIST: $(echo $missing)"
	exit 0
fi

echo "Recorded calls missing from $LIST:"
echo "$missing" | sed 's/^/  /'
echo "To add them: bash .github/scripts/seccomp-check.sh TRACE $LIST --write"
exit 1
