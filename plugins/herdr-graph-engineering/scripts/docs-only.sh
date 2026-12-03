#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# docs-only.sh -- the docs gate: did this checkout change only files under docs/ vs its base?
# Usage, with the lane checkout as the current folder:
#   docs-only.sh [--base REF]
# The base: --base, else the lane's input base (GRAPH_LANE and GRAPH_REPO, which gate.sh sets),
# else origin/HEAD, origin/main, origin/master, main, master (the first that exists).
# It compares the checkout with the merge base of the base and HEAD: committed changes,
# uncommitted ones and untracked files (not ignored) all count; a rename counts both paths.
# Prints DOCS ONLY: <n> files changed under docs/ vs <base>, or OUTSIDE DOCS: <path> per file,
# or NO CHANGE vs <base>.
# Exit codes: 0 only docs/ changed, 1 a file outside docs/ changed or nothing changed, 2 usage or
# no base.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"

USAGE="docs-only.sh [--base REF]"
base=""
while [ $# -gt 0 ]; do
    case "$1" in
        --base) need_value "$1" $#; base="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools git
top="$(git rev-parse --show-toplevel 2>/dev/null)" || die "not in a git checkout" 2
if [ -z "$base" ] && [ -n "${GRAPH_LANE:-}" ] && [ -n "${GRAPH_REPO:-}" ]; then
    f="$(lane_file "$GRAPH_REPO" "$GRAPH_LANE" 2>/dev/null)"
    [ -n "$f" ] && [ -f "$f" ] && base="$(yq -r '.inputs.base // ""' "$f" 2>/dev/null)"
fi
if [ -z "$base" ]; then
    for b in origin/HEAD origin/main origin/master main master; do
        if git -C "$top" rev-parse -q --verify "$b^{commit}" >/dev/null 2>&1; then base="$b"; break; fi
    done
fi
[ -n "$base" ] || die "NO BASE: give --base REF" 2
git -C "$top" rev-parse -q --verify "$base^{commit}" >/dev/null 2>&1 || die "NO BASE: $base is not a commit" 2
mb="$(git -C "$top" merge-base "$base" HEAD)" || die "NO BASE: $base has no merge base with HEAD" 2

changed="$( {
    git -C "$top" diff --name-only --no-renames "$mb"
    git -C "$top" ls-files --others --exclude-standard
} | LC_ALL=C sort -u)"
if [ -z "$changed" ]; then
    echo "NO CHANGE vs $base"
    exit 1
fi
outside="$(grep -v '^docs/' <<<"$changed")"
if [ -n "$outside" ]; then
    while IFS= read -r p; do printf 'OUTSIDE DOCS: %s\n' "$p"; done <<<"$outside"
    exit 1
fi
printf 'DOCS ONLY: %s files changed under docs/ vs %s\n' "$(wc -l <<<"$changed" | tr -d ' ')" "$base"
