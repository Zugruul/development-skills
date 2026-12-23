#!/usr/bin/env bash
# guard-compare.sh -- compares the decisions of the tool guard of two copies of the plugin, for the cases of
# _guardcases.sh and for generated calls. Run it by hand after a change of the guard:
#   guard-compare.sh OLD-SCRIPTS NEW-SCRIPTS [--count N] [--seed N] [--generated] [--short]
#       --count N     N generated calls (100), from --seed N (1): the same seed gives the same calls
#       --generated   the generated calls only, without the listed cases
#       --short       only the calls that the short check of NEW lets through: OLD must allow each one. The
#                     other calls get no complete check, so many more calls fit in the same time.
#   It runs in scratch folders, two calls at a time (about 0.2 s for a call through both copies). It prints
#   one DIFF block for each call with another exit code or another message, then a summary. Exit 1 when
#   there is a difference.
# OLD-SCRIPTS is the scripts folder of another checkout (git archive REF into a scratch folder).
set -uo pipefail
usage() { sed -n '2,12s/^# \{0,1\}//p' "${BASH_SOURCE[0]}" >&2; exit 2; }
[ $# -ge 2 ] && [ -f "$1/data-rules.sh" ] && [ -f "$2/data-rules.sh" ] || usage
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=_guardcases.sh
. "$HERE/_guardcases.sh"
old="$(cd "$1" && pwd)" new="$(cd "$2" && pwd)" count=100 seed=1 list=1 short=0
shift 2
while [ $# -gt 0 ]; do
    case "$1" in
        --count) [ $# -ge 2 ] || usage; count="$2"; shift 2 ;;
        --seed) [ $# -ge 2 ] || usage; seed="$2"; shift 2 ;;
        --generated) list=0; shift ;;
        --short) short=1; shift ;;
        *) usage ;;
    esac
done
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${T:?}"' EXIT
gc_setup "$T"
# a copy of NEW that notes each call that needs the complete check; with --short it ends there (exit 3)
mkdir -p "$T/copy" && cp -R "$new" "$T/copy/scripts" && cp -R "$new/../.claude-plugin" "$T/copy/"
awk -v short="$short" '{ print } /^    # the complete check$/ { print "    : >\"${GC_FULL:-/dev/null}\""; if (short) print "    exit 3"; n++ } END { exit n != 1 }' \
    "$new/data-rules.sh" >"$T/copy/scripts/data-rules.sh" || { echo "guard-compare.sh: NEW has no short check" >&2; exit 2; }
[ "$list" -eq 0 ] || gc_cases
listed=$GC_N
gc_random "$seed" "$count"
total=$GC_N
GC_NOTE=1 gc_run "$T/copy/scripts" "$T/new"
fast=0
for ((n = 1; n <= total; n++)); do
    if [ ! -e "$T/new/$n.full" ]; then fast=$((fast + 1))
    # no input: gc_run passes it over
    elif [ "$short" -eq 1 ]; then rm -f "$T/in/$n.meta"; fi
done
gc_run "$old" "$T/old"
# a warning of bash names the script and the line: it is no part of the decision
gc_out() { grep -v ': line [0-9]*: warning: ' "$1"; }
diffs=0 allowed=0
for ((n = 1; n <= total; n++)); do
    [ -f "$T/in/$n.meta" ] || continue
    [ "$(head -1 "$T/old/$n")" != rc=0 ] || allowed=$((allowed + 1))
    [ "$(gc_out "$T/old/$n")" != "$(gc_out "$T/new/$n")" ] || continue
    diffs=$((diffs + 1))
    printf 'DIFF case %s, state %s\n%s\n--- old\n%s\n--- new\n%s\n' "$n" "$(head -1 "$T/in/$n.meta")" "$(cat "$T/in/$n.json")" "$(cat "$T/old/$n")" "$(cat "$T/new/$n")"
done
printf '%s calls (%s listed, %s generated from seed %s): %s through the short check, %s allowed by OLD, %s differ\n' "$total" "$listed" "$count" "$seed" "$fast" "$allowed" "$diffs"
[ "$diffs" -eq 0 ]
