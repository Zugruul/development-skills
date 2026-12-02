#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# ready.sh -- which nodes of a lane can start now. Reads only.
# Usage: ready.sh --lane L [--repo DIR]
# A node is ready when it is waiting, every node it needs is done, and when it has a
# `when`, every needed node's result equals it. Nothing is ready while the lane has an
# open question or a failed node that was not retried.
# A node marked after_merge is ready only once the lane is merged (before: NOTHING READY (after the merge: ...)).
# A waiting node whose needs are done but whose `when` does not hold is printed as
# SKIP <node> (record it with lane.sh node --status skipped). A done node whose result is
# `changes` counts like a failed one until it is retried.
# A waiting node with `input: X` whose needs are done while the lane has no input X (or "none")
# is printed as SKIP <node> (input X not given): engine.sh records it as a skip by when.
# Prints one line per ready node: READY <node> <agent|gate|human|pr> <role, command, question or draft>
# or NOTHING READY (<why>), or ALL NODES DONE.
# While AFK and auto-merge are on (src/afk.sh human_tiers), each human node that is ready, or
# whose question is open, also gets "AFK <node>: decide now, do not wait: <how>".
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"

repo="$(pwd)" lane=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        *) usage "ready.sh --lane L [--repo DIR]" ;;
    esac
done
[ -n "$lane" ] || usage "ready.sh --lane L [--repo DIR]"
require_tools jq yq git
file="$(lane_file "$repo" "$lane")"
[ -f "$file" ] || die "NO LANE: $lane" 6

lj="$(read_json "$file")" || die "could not read $file"
tiers="$(human_tiers "$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")" "$repo" "$lane")"

jq -r --argjson tiers "$tiers" "$LSTATUS_JQ$HUMAN_JQ"'
    . as $l
    | ($l.nodes | to_entries | map(select(.value.status == "failed" or (.value.status == "done" and .value.result == "changes"))) | map(.key)) as $failed
    | ($l.nodes | to_entries | map(select(.value.status == "running")) | map(.key)) as $running
    | if ($l | lstatus) != "open" then "NOTHING READY (lane is \($l | lstatus))"
      elif ($l.paused // null) != null then "NOTHING READY (paused by the user: \($l.paused.text))"
      elif ($l.question // "") != "" then "NOTHING READY (open question: \($l.question))"
      elif ($failed | length) > 0 then "NOTHING READY (failed, not retried: \($failed | join(", ")))"
      elif all($l.nodes[]; .status == "done" or .status == "skipped") then "ALL NODES DONE"
      else
        [ $l.graph | to_entries[] | .key as $n | .value as $g
          | select($l.nodes[$n].status == "waiting")
          | select(($g.after_merge // false) != true or ($l.state // "") == "merged")
          | select(all(($g.needs // [])[]; $l.nodes[.].status == "done" or $l.nodes[.].status == "skipped"))
          | if ($g.input // null) != null and (($l.inputs[$g.input] // "") | IN("", "none")) then "SKIP \($n) (input \($g.input) not given)"
            elif any(($g.needs // [])[]; $l.nodes[.].status == "skipped") then "SKIP \($n) (a node it needs was skipped)"
            elif ($g.when // null) != null and any(($g.needs // [])[]; $l.nodes[.].result != $g.when) then "SKIP \($n) (when \($g.when) does not hold)"
            elif $g.agent then "READY \($n) agent \($g.agent)"
            elif $g.gate then "READY \($n) gate \($g.gate)"
            elif $g.pr then "READY \($n) pr \($g.pr)"
            else "READY \($n) human \($g.human)" end ]
        | if length > 0 then .[]
          elif ($running | length) > 0 then "NOTHING READY (running: \($running | join(", ")))"
          elif ($l.state // "") != "merged" and any($l.graph | to_entries[]; .value.after_merge == true and $l.nodes[.key].status == "waiting")
          then "NOTHING READY (after the merge: \([$l.graph | to_entries[] | select(.value.after_merge == true and $l.nodes[.key].status == "waiting") | .key] | join(", ")))"
          else "NOTHING READY (no waiting node has its needs met)" end
      end,
    # the human nodes the orchestrator decides itself, ready or already asked
    (select(($l | lstatus) == "open")
     | $l.graph | to_entries[] | select(.value.human) | .key as $n
     | select((($l.nodes[$n].status == "waiting" and ($l.question // "") == "" and ($failed | length) == 0
                  and all((.value.needs // [])[]; $l.nodes[.].status == "done")
                  and ((.value.when // null) as $w | $w == null or all((.value.needs // [])[]; $l.nodes[.].result == $w)))
               or any(($l.questions // [])[]; .answer == null and .node == $n))
             and (afk_waits($l; $n) | not) and afk_decides($l.graph; $n; $tiers))
     | "AFK \($n): decide now, do not wait: "
       + (if posting($l.graph; $n) then "do not post (decide.sh add --tier 1 --class no-post), record it done with result fail, route each finding to a fix lane"
          else "second opinion (decide.sh add --tier 2 --class human-node --second-opinion FILE); if it disagrees or the yes cannot be undone: lane.sh ask --kind human --source afk-waits" end))' <<<"$lj"
