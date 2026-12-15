#!/bin/bash
# Read .github/engines (ENGINES overrides the file).
#
#   engines.sh list          the architectures engines are built for
#   engines.sh members ENG   every architecture that uses engine ENG
#   engines.sh of ARCH       the engine ARCH uses (exit 1: in no group)

set -u
FILE="${ENGINES:-.github/engines}"
lines() { grep -vE '^[[:space:]]*(#|$)' "$FILE" | tr -d '\r'; }
case "${1:-}" in
	list) lines | awk '{ print $1 }' ;;
	members) lines | awk -v e="$2" '$1 == e { for (i = 1; i <= NF; i++) print $i }' ;;
	of) lines | awk -v a="$2" '{ for (i = 1; i <= NF; i++) if ($i == a) { print $1; f = 1 } } END { exit !f }' ;;
	*) echo "usage: engines.sh list | members ENGINE | of ARCH" >&2; exit 2 ;;
esac
