#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# prune.sh -- keep only the agents a running lane still needs: dispose of the superseded, finished ones.
# Usage: prune.sh --lane L [--repo DIR] [--session S] [--dry-run]
# The engine's tick runs it for each open lane that is not paused (planning, working, reviewing,
# landable, monitoring) while the prune setting is on for the lane (session.sh prune; ON by default;
# HERDR_GRAPH_PRUNE=off turns the default off).
# Kept, per lane: ONE finished agent, the one of the node that started last (the farthest node
# reached: plan, review, impl, a retry of impl...), by the start of its node's last run; and, while
# their work lasts, the agent of a node that is running, starting or blocked or has an open question.
# At most one more, so a lane keeps one pair (impl + its review): through a retry edge that can still
# fire (its node has not passed, or a live edge can reset it), the partner of that last node: the
# working node it sends changes back to (a review keeps the implementer), or the reviewer that will
# review the fix (a retry of impl keeps impl-review). Every other finished agent goes at once:
# planners and plan reviewers once approved, a duplicate of a node. A written feedback note does not
# end the pair: only the lane passing those nodes does.
# While an after-merge criterion is not met (lane.sh done-extra --after-merge), the implementer stays too.
# Only for the newest owned entry of that name, and only while the
# node's agent is still that name. An owned agent entry that names no node, and one reopen.sh
# brought back (owned_by: reopened), is kept.
# Every other owned agent entry that `herdr agent list` shows live in its recorded pane and idle or
# done is disposed of with dispose.sh --prune --entry N: its kind and session id are recorded first
# (lane.sh agents: .agents.<name> keeps node, kind, session and cwd), then its pane is closed. Its
# tab, when the lane owns it, is closed and released too. Bring one back with reopen.sh.
# Never: an adopted lane, another orchestrator's lane (its owner is not this session's
# orchestrator), a closed lane, an agent that is working, blocked or of unknown state.
# The feedback loop does not hold a prune: an agent whose node can never run again goes without
# waiting for the lane's feedback note (dispose.sh --prune skips that check); its notes are skipped.
# Prints PRUNED <lane> <agent> (node N) per agent, KEEP lines with --dry-run, and nothing when
# nothing goes. Exit codes: 0 ok, 1 error, 2 usage, 6 not allowed.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/userpane.sh
. "$HERE/src/userpane.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="prune.sh --lane L [--repo DIR] [--session S] [--dry-run]"
repo="$(pwd)" lane="" session="" dry=0
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        --dry-run) dry=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$lane" ] || usage "$USAGE"
require_tools jq yq git herdr
repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2
file="$(lane_file "$repo" "$lane")"
[ -f "$file" ] || die "NO LANE: $lane (a closed lane is not pruned)" 6
lj="$(read_json "$file")" || die "could not read $file"
[ "$(jq -r '.adopted // false' <<<"$lj")" != true ] || die "NOT PRUNED: an adopted lane's agents are the user's" 6
owner="$(jq -r '.owner // ""' <<<"$lj")"
session="$(lane_session "$session" "$owner")"
me="$(session_json "$session" | jq -r --arg s "$session" 'if (.orchestrator // "") != "" then .orchestrator else $s end')"
[ -z "$owner" ] || [ "$owner" = "$me" ] || die "NOT PRUNED: lane $lane belongs to orchestrator $owner" 6
state="$(prune_state "$session" "$repo" "$lane")"
case "$state" in "on "*) ;; *) die "NOT PRUNED: prune is off for this lane ($state)" 6 ;; esac
# no wait for the feedback note: dispose.sh --prune does not refuse while feedback.sh due names the lane

list="$(hx agent list 2>/dev/null)" || die "NOT PRUNED: herdr does not say which agents are live" 6
# [entry, name, node, verdict, agent status, tab]; verdict keep or go
plan="$(jq -r --argjson l "$list" --arg self "${HERDR_PANE_ID:-}" '
    def runkey: (.run // "0-0") | split("-") | [(.[0] | tonumber? // 0), (.[1] | tonumber? // 0)];
    . as $f
    | def passed($k): ($f.nodes[$k] // {}) as $s | ($s.status == "skipped") or ($s.status == "done" and (($s.result // "") | IN("", "pass")))
          # a node whose input the lane does not have never runs (ready.sh: SKIP, input not given): its edge cannot fire
          or ((($f.graph[$k].input // null) != null) and (($f.inputs[$f.graph[$k].input] // "") | IN("", "none")));
      def down($s): [$s] + ([($f.graph // {}) | to_entries[] | select((.value.needs // []) | index($s)) | .key] | map(down(.)) | add // []);
    [(.nodes // {}) | to_entries[] | select((.value.agent // "") != "")
       | {node: .key, agent: .value.agent, status: (if .value.start != null then "starting" else .value.status // "" end), key: (.value | runkey)}] as $ns
    # a retry edge can still fire while its node has not passed, or while that node can run again
    # because a live edge resets it (it is downstream of a live edge target)
    | [($f.graph // {}) | to_entries[] | select((.value.retry.to // "") != "") | {src: .key, to: .value.retry.to}] as $edges
    | (reduce range(0; $edges | length) as $_ ([$edges[] | select(passed(.src) | not)];
        . as $live | [$edges[] | . as $e | select((passed($e.src) | not) or any($live[]; (down(.to) | index($e.src)) != null))])) as $live
    # at most one pair: the node that started last and, through a live edge, its partner: the
    # working node it can send work back to, or the reviewer that reviews it again
    | (($ns | max_by(.key) // {}).node // "") as $last
    | ([$live[] | select(.src == $last) | .to][0] // null) as $worker
    | ([$live[] | select(.to == $last) | .src as $s | $ns[] | select(.node == $s)] | max_by(.key) // {} | .node // null) as $reviewer
    | ([$ns[] | select(.status | IN("running", "starting", "blocked")) | .node]
       + [($f.questions // [])[] | select(.answer == null) | .node // empty]
       + ([$last, $worker, $reviewer] | map(values))
       # an after-merge criterion not met: the implementer has more work
       + (if any(($f.done_extra // [])[]; .after_merge == true and .met != true and .superseded == null and ((.dropped // false) | not))
          then [$ns[] | .node | select(($f.graph[.].agent // "") | test("implementer$"))] else [] end)) as $keep
    | [($f.owned // [])[] | select(.kind == "agent")] as $all
    | $all[] | select(.status == "owned") as $o
    | ([$ns[] | select(.agent == $o.name) | .node][0] // ($f.agents // {})[$o.name].node // "") as $node
    | ([$l.result.agents[]? | select(.name == $o.name and (.pane_id // "") == ($o.pane // ""))][0]) as $a
    | select($a != null)
    | (if $node == "" then "keep"
       elif ($o.pane // "") == $self or ($o.owned_by // "") == "reopened" then "keep"
       elif (($keep | index($node)) != null) and ($f.nodes[$node].agent // "") == $o.name
            and $o.n == ([$all[] | select(.name == $o.name) | .n] | max) then "keep"
       elif ($a.agent_status // "unknown") | IN("idle", "done") then "go"
       else "keep" end) as $v
    | [($o.n | tostring), $o.name, (if $node == "" then "-" else $node end), $v, ($a.agent_status // "unknown"), ($a.tab_id // "")] | @tsv' <<<"$lj")" ||
    die "could not read the agents of lane $lane"

while IFS=$'\t' read -r n name node verdict ast tab; do
    [ -n "$n" ] || continue
    if [ "$verdict" = keep ]; then
        [ "$dry" -eq 0 ] || printf 'KEEP %s %s (node %s, %s)\n' "$lane" "$name" "$node" "$ast"
        continue
    fi
    if [ "$dry" -eq 1 ]; then printf 'WOULD PRUNE %s %s (node %s)\n' "$lane" "$name" "$node"; continue; fi
    out="$(bash "$HERE/dispose.sh" --repo "$repo" --lane "$lane" --entry "$n" --prune --session "$session" 2>&1)" ||
        { printf 'NOT PRUNED %s %s: %s\n' "$lane" "$name" "$(head -1 <<<"$out")"; continue; }
    # its tab, when the lane owns it and no other agent of the lane is left in it
    te="$(read_json "$file" | jq -r --arg t "$tab" '[(.owned // [])[] | select(.kind == "tab" and .status == "owned" and $t != "" and (.tab // .name // "") == $t) | .n][0] // empty')"
    # a side pane beside it still runs (terminal.sh side): its tab stays, and goes with the lane
    if [ -n "$te" ] && ! side_in_tab "$tab" >/dev/null && ! hx agent list 2>/dev/null | jq -e --arg t "$tab" 'any(.result.agents[]?; (.tab_id // "") == $t)' >/dev/null; then
        if tout="$(hx tab get "$tab" 2>&1)"; then
            hx tab close "$tab" >/dev/null 2>&1 &&
                bash "$HERE/lane.sh" own --repo "$repo" --lane "$lane" --kind tab --entry "$te" --released "tab closed (pruned $name)" >/dev/null
        elif grep -q tab_not_found <<<"$tout"; then
            bash "$HERE/lane.sh" own --repo "$repo" --lane "$lane" --kind tab --entry "$te" --released "found absent (pruned $name)" >/dev/null
        fi
    fi
    printf 'PRUNED %s %s (node %s); reopen: reopen.sh --lane %s --agent %s\n' "$lane" "$name" "$node" "$lane" "$name"
done <<<"$plan"
exit 0
