#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# report.sh -- an agent node reports its own completion, so the engine records it at once and the
# orchestrator is woken: no wait for its screen to settle or for a client hook.
# Usage: report.sh --lane L --node N --result pass|changes|fail|question [--ref X] [--run ID] [--repo DIR]
# Each role's brief ends with this command, run just before its RESULT line; the RESULT line on the
# screen stays the fallback (drift.sh, the stop hook).
# It writes the node's claim (<lane folder>/claims/<lane>/<node>.json, src/result.sh claim_file):
# {kind: result, result, ref, source: report, run, at}. The view counts a claim of source report at
# once, also while the agent still works (src/view.sh). The run is --run, else the node's current
# run; a node that is not running, or a run that is not its current one, is refused.
# Then engine.sh tick --lane L records it (auto_record: the next node starts, a changes verdict goes
# back to the kept worker, each record raises one orchestrator event, every DO line one more), and
# notify.sh signal runs in the background (a question shows under NEEDS YOU).
# Prints REPORTED <lane> <node> <result>, then the tick's lines.
# Exit codes: 0 reported, 2 usage, 6 no such lane or node, the node is not running, or another run.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/result.sh
. "$HERE/src/result.sh"

# an agent started on an older copy of the plugin reports through the newest installed one
if [ -z "${HERDR_GRAPH_NEWEST:-}" ]; then
    newest="$(newest_scripts)"
    [ "$newest" = "$HERE" ] || HERDR_GRAPH_NEWEST=1 exec bash "$newest/report.sh" "$@"
fi
unset HERDR_GRAPH_NEWEST

USAGE="report.sh --lane L --node N --result pass|changes|fail|question [--ref X] [--run ID] [--repo DIR]"
repo="$(pwd)" lane="" node="" result="" ref="" run=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --result) need_value "$1" $#; result="$2"; shift 2 ;;
        --ref) need_value "$1" $#; ref="$2"; shift 2 ;;
        --run) need_value "$1" $#; run="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$lane" ] && [ -n "$node" ] || usage "$USAGE"
case "$result" in pass | changes | fail | question) ;; *) usage "$USAGE" ;; esac
require_tools jq yq git
repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2
file="$(lane_file "$repo" "$lane")"
[ -f "$file" ] || die "NO LANE: $lane" 6
st="$(NODE="$node" yq -r '.nodes[strenv(NODE)].status // ""' "$file")"
cur="$(NODE="$node" yq -r '.nodes[strenv(NODE)].run // ""' "$file")"
[ "$st" = running ] || die "NOT RUNNING: node $node of lane $lane is ${st:-not in the lane}" 6
[ -z "$run" ] || [ "$run" = "$cur" ] || die "OTHER RUN: node $node runs as run $cur, not $run" 6
cf="$(claim_file "$(lane_dir "$repo")" "$lane" "$node")"
mkdir -p "$(dirname "$cf")" || die "could not write the claim of $lane/$node" 1
if ! jq -cn --arg res "$result" --arg ref "$ref" --arg run "$cur" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{kind: "result", result: $res, ref: $ref, name: "", line: "", source: "report", run: $run, at: $at}' >"$cf.tmp" || ! mv "$cf.tmp" "$cf"; then
    rm -f "$cf.tmp"
    die "could not write the claim of $lane/$node" 1
fi
printf 'REPORTED %s %s %s\n' "$lane" "$node" "$result"
# the agent's own write: its tick is a request like any other (never HERDR_GRAPH_IN_TICK), and it
# waits for a tick that runs already (HERDR_GRAPH_TICK_WAIT), so its record is done when it returns
env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT bash "$HERE/engine.sh" tick --lane "$lane" --repo "$repo" --no-gh --wait 2>/dev/null |
    grep -E "^(DID|DO|WAIT|STARTED|ASK) $lane " || true
(env -u HERDR_GRAPH_IN_TICK bash "$HERE/notify.sh" signal >/dev/null 2>&1 &)
exit 0
