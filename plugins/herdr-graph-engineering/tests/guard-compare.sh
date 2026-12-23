#!/usr/bin/env bash
# guard-compare.sh -- compares the decisions of the tool guard of two copies of the plugin, for every case
# of _guardcases.sh and for generated calls. Run it by hand after a change of the guard:
#   guard-compare.sh OLD-SCRIPTS NEW-SCRIPTS [COUNT [SEED]]
#       COUNT generated calls (400) from SEED (1). It runs both copies on each case, two at a time, in
#       scratch folders, and prints one DIFF block for each case with another exit code or another
#       message. The last line is the summary, with the number of calls that the short check of the new
#       copy let through. Exit 1 when there is a difference.
# OLD-SCRIPTS: the scripts folder of another checkout (git archive REF plugins/... into a scratch folder).
set -uo pipefail
[ $# -ge 2 ] && [ -f "$1/data-rules.sh" ] && [ -f "$2/data-rules.sh" ] || { sed -n '2,9s/^# \{0,1\}//p' "${BASH_SOURCE[0]}" >&2; exit 2; }
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=_guardcases.sh
. "$HERE/_guardcases.sh"
old="$(cd "$1" && pwd)" new="$(cd "$2" && pwd)" count="${3:-400}" seed="${4:-1}"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${T:?}"' EXIT
gc_setup "$T"
# a copy of the new one that notes each call that needs the complete check
mkdir -p "$T/copy" && cp -R "$new" "$T/copy/scripts" && cp -R "$new/../.claude-plugin" "$T/copy/"
awk '{ print } /^    # the complete check$/ { print "    : >\"${GC_FULL:-/dev/null}\"" }' "$new/data-rules.sh" >"$T/copy/scripts/data-rules.sh"
gc_cases
listed=$GC_N
gc_random "$seed" "$count"
gc_run "$old" "$T/old"
GC_NOTE=1 gc_run "$T/copy/scripts" "$T/new"
diffs=0 fast=0 allowed=0
for ((n = 1; n <= GC_N; n++)); do
    [ -e "$T/new/$n.full" ] || fast=$((fast + 1))
    [ "$(head -1 "$T/old/$n")" != rc=0 ] || allowed=$((allowed + 1))
    cmp -s "$T/old/$n" "$T/new/$n" && continue
    diffs=$((diffs + 1))
    printf 'DIFF case %s, state %s\n%s\n--- old\n%s\n--- new\n%s\n' "$n" "$(head -1 "$T/in/$n.meta")" "$(cat "$T/in/$n.json")" "$(cat "$T/old/$n")" "$(cat "$T/new/$n")"
done
printf '%s cases (%s listed, %s generated from seed %s): %s differ; %s allowed, %s of them by the short check\n' "$GC_N" "$listed" "$count" "$seed" "$diffs" "$allowed" "$fast"
[ "$diffs" -eq 0 ]
