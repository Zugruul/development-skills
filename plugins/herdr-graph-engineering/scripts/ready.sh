#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# ready.sh -- which nodes of a lane can start now. Reads only.
# Usage: ready.sh --lane L [--repo DIR]
# A node is ready when it is waiting, every node it needs is done, and when it has a
# `when`, every needed node's result equals it (a gate skipped by the gates setting counts as
# done with result pass, as merge.sh counts it: src/state.sh gates_off). Nothing is ready while the lane has an
# open question (a monitor lane: only a question on a node) or a failed node that was not retried.
# A node marked after_merge is ready only once the lane is merged (before: NOTHING READY (after the merge: ...)).
# A waiting node whose needs are done but whose `when` does not hold is printed as
# SKIP <node> (record it with lane.sh node --status skipped). A done node whose result is
# `changes` counts like a failed one until it is retried.
# A waiting node with `input: X` while the lane has no input X (or "none") is printed as SKIP <node>
# (input X not given) at once, whatever its needs and a failed node: it can never run, so it never
# holds the lane or its merge. engine.sh records it as a skip by when.
# Prints one line per ready node: READY <node> <agent|gate|human|pr|step> <role, command, question,
# draft or step mode (command, wait, user; a run: agent step is an agent node)>. A step with a check
# satisfies the nodes that need it only once lane.sh checked recorded that check for its run.
# or NOTHING READY (<why>), or ALL NODES DONE.
# While AFK and auto-merge are on (src/afk.sh human_tiers), each human node that is ready, or
# whose question is open, also gets "AFK <node>: decide now, do not wait: <how>".
# A post step (src/state.sh post_of: a poster that needs a reviewer) comes before everything else
# once its review's round is done with pass or changes, the changes included: READY <node> agent
# poster, or SKIP <node> (a plan review does not post | no open pull request); the other nodes the
# round made ready follow (a skip hides nothing: the browser check). While AFK is on
# (src/afk.sh post_afk) it also gets "AFK <node>: decide now, do not wait: do not post ..." or
# "AFK <node>: posting waits for the user (tier 3) ...".
# While a post step's round is not posted (src/state.sh post_holds), nothing after that review starts
# (post_blocked: a gate, a human node, a pr node, any custom node), and a failed node whose retry would
# reset that review is not failed yet (retry_held): NOTHING READY (posting first: <p> posts the round
# of <r>). A post step whose review ran at another head than the lane branch holds now is not
# started: HOLD <p> (the head moved: ...), and the review runs again for a new round.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/state.sh
. "$HERE/src/state.sh"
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
sess="$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")"
tiers="$(human_tiers "$sess" "$repo" "$lane")"
pafk="$(post_afk "$sess" "$repo" "$lane")"
# the lane branch head now, for a post step's review head
bhead=""
br="$(jq -r '.branch // ""' <<<"$lj")"
[ -z "$br" ] || bhead="$(git -C "$repo" rev-parse --verify -q "refs/heads/$br" 2>/dev/null)" || bhead=""

jq -r --argjson tiers "$tiers" --arg pafk "$pafk" --arg bhead "$bhead" "$STATE_JQ$LSTATUS_JQ$HUMAN_JQ"'
    . as $l
    | ($l.nodes | to_entries | map(select(.value.status == "failed" or (.value.status == "done" and .value.result == "changes"))) | map(.key)
        | map(select(. as $k | $l | retry_held($k) == null))) as $failed
    | ($l | held_reviews) as $held
    | ($l.nodes | to_entries | map(select(.value.status == "running")) | map(.key)) as $running
    | [$l.graph | keys_unsorted[] | . as $p | ($l | post_of($p)) as $r
        | select($r != null and ($l.nodes[$p].status // "waiting") == "waiting" and ($l | round_done($r)))
        | if ($l | isplan($r)) then "SKIP \($p) (a plan review does not post)"
          elif ($l | pr_open | not) then "SKIP \($p) (no open pull request)"
          elif ($l.nodes[$r].head // "") != "" and $bhead != "" and $l.nodes[$r].head != $bhead
          then "HOLD \($p) (the head moved: \($r) reviewed \($l.nodes[$r].head[0:12]), the branch is at \($bhead[0:12]); run \($r) again for a new round: lane.sh node --lane \($l.lane) --node \($r) --status waiting, then engine.sh start --lane \($l.lane) --node \($r))"
          else "READY \($p) agent poster" end] as $posts
    # a node whose input the lane does not have can never run: skipped at once
    | [ $l.graph | to_entries[] | .key as $n | .value as $g
          | select(($l.nodes[$n].status // "waiting") == "waiting")
          | select(($g.after_merge // false) != true or ($l.state // "") == "merged")
          | select(($g.input // null) != null and (($l.inputs[$g.input] // "") | IN("", "none")))
          | "SKIP \($n) (input \($g.input) not given)" ] as $noinput
    | ($noinput | map(split(" ")[1])) as $noin
    | [ $l.graph | to_entries[] | .key as $n | .value as $g
          | select($l.nodes[$n].status == "waiting")
          | select(($noin | index($n)) == null)
          | select(($g.after_merge // false) != true or ($l.state // "") == "merged")
          # a step with a check counts as done only once lane.sh checked recorded that check for its run
          | select(all(($g.needs // [])[]; . as $x | $l.nodes[$x].status == "skipped"
              or ($l.nodes[$x].status == "done" and (($l.graph[$x].check // null) == null or (($l.nodes[$x].check // null) != null and $l.nodes[$x].check.run == ($l.nodes[$x].run // ""))))))
          | select(($l | post_blocked($n)) | not)
          # a gate skipped by the gates setting counts as passed (gates_off): done, result pass
          | if any(($g.needs // [])[]; . as $x | $l.nodes[$x].status == "skipped" and ($l | gates_off($x) | not)) then "SKIP \($n) (a node it needs was skipped)"
            elif ($g.when // null) != null and any(($g.needs // [])[]; . as $x | (if $l | gates_off($x) then "pass" else $l.nodes[$x].result end) != $g.when) then "SKIP \($n) (when \($g.when) does not hold)"
            elif $g.agent then "READY \($n) agent \($g.agent)"
            elif $g.gate then "READY \($n) gate \($g.gate)"
            elif $g.pr then "READY \($n) pr \($g.pr)"
            elif $g.run then "READY \($n) step \($g.run)"
            else "READY \($n) human \($g.human)" end ] as $next
    | if ($l | lstatus) != "open" then "NOTHING READY (lane is \($l | lstatus))"
      elif ($l.paused // null) != null then "NOTHING READY (paused: \($l.paused.text))"
      # a monitor lane watches with its questions open (a finding waits for the user, not the watch):
      # only a question on a node holds it (that node is blocked)
      elif ($l.question // "") != "" and ($l.pattern // "") != "monitor" then "NOTHING READY (open question: \($l.question))"
      elif ($posts | length) > 0 then $posts[],
          ($posts[] | select(startswith("READY ") and $pafk != "post") | split(" ")[1] as $p
           | if $pafk == "no-post" then "AFK \($p): decide now, do not wait: do not post (decide.sh add --tier 1 --class no-post --node \($p)), record it skipped (lane.sh node --lane \($l.lane) --node \($p) --status skipped --by setting --text no-post: merge.sh counts it), then go on with the round (its retry, when it asks for changes)"
             else "AFK \($p): posting waits for the user (tier 3): lane.sh ask --lane \($l.lane) --node \($p) --kind human --source afk-waits --text \"Post review round of \($l | post_of($p)) to \($l | lane_pr)?\"; on a yes engine.sh start --lane \($l.lane) --node \($p), on a no record it skipped" end),
          (select(($failed | length) == 0) | ($posts | map(split(" ")[1])) as $pn | $next[] | select(split(" ")[1] as $x | $pn | index($x) | not)),
          $noinput[]
      elif ($failed | length) > 0 then "NOTHING READY (failed, not retried: \($failed | join(", ")))", $noinput[]
      elif all($l.nodes[]; .status == "done" or .status == "skipped") then "ALL NODES DONE"
      else
        ($next
        | if length > 0 then .[]
          elif ($held | length) > 0 then "NOTHING READY (posting first: \([$held[] | (. as $r | "\($l | post_step_of($r)) posts the round of \($r)")] | join(", ")))"
          elif ($running | length) > 0 then "NOTHING READY (running: \($running | join(", ")))"
          elif ($l.state // "") != "merged" and any($l.graph | to_entries[]; .value.after_merge == true and $l.nodes[.key].status == "waiting")
          then "NOTHING READY (after the merge: \([$l.graph | to_entries[] | select(.value.after_merge == true and $l.nodes[.key].status == "waiting") | .key] | join(", ")))"
          else "NOTHING READY (no waiting node has its needs met)" end), $noinput[]
      end,
    # the human nodes the orchestrator decides itself, ready or already asked
    (select(($l | lstatus) == "open")
     | $l.graph | to_entries[] | select(.value.human) | .key as $n
     | select((($l.nodes[$n].status == "waiting" and ($l.question // "") == "" and ($failed | length) == 0
                  and all((.value.needs // [])[]; . as $x | $l.nodes[$x].status == "done" or ($l | gates_off($x)))
                  and ((.value.when // null) as $w | $w == null or all((.value.needs // [])[]; . as $x | (if $l | gates_off($x) then "pass" else $l.nodes[$x].result end) == $w)))
               or any(($l.questions // [])[]; .answer == null and .node == $n))
             and (afk_waits($l; $n) | not) and afk_decides($l.graph; $n; $tiers) and (($l | post_blocked($n)) | not))
     | "AFK \($n): decide now, do not wait: "
       + (if posting($l.graph; $n) then "do not post (decide.sh add --tier 1 --class no-post), record it done with result fail, route each finding to a fix lane"
          else "second opinion (decide.sh add --tier 2 --class human-node --second-opinion FILE); if it disagrees or the yes cannot be undone: lane.sh ask --kind human --source afk-waits" end))' <<<"$lj"
