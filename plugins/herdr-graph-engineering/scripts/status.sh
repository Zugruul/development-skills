#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# status.sh -- the picture of every lane, derived each time from the lane files and Herdr.
# Reads only. Used by the display skill, the tab bar line and the graph panel.
# Each lane's section: needs (NEEDS YOU: only while a decision waits that only the user can give,
# that is an open question other than the cleanup one, a question its agent asks, or a dialog or
# block on a node), else closed (its worktree was removed), done (finished and its agent disposed
# of: recorded as disposed, or no agent of it is live), else merge (WAITING TO MERGE: not finished
# and nothing is left but the merge, with merge.sh's reason), else its stage (src/stage.sh):
# planning, working, reviewing or merging (working too while an unmet extra done criterion holds a
# merged lane open; "held" then names the criteria, for notify.sh's event). A lane whose own pull request merged (prs.sh's cache, or merge.sh's last
# verdict) is MERGED until it is DONE, whatever its node states. A gate merge.sh says to start is
# shown as "next". Attention lines alone never move a lane to NEEDS YOU. A lane in its
# repository's merge queue (src/queue.sh) shows its place: "queue 2/5" (.queue, else "").
# Usage: status.sh [--text | --line | --json | --tokens] [--repo DIR]...
# Without --repo: every repository that may hold lanes (lane_repos in src/common.sh: Herdr's
# workspaces and panes, lane.sh's registry and the current one). --repo: those, plus the current one.
#   --text   NEEDS YOU / PLANNING / WORKING / REVIEWING / MERGING / WAITING TO MERGE / MERGED / DONE, one line per lane with
#            its node chain, then the CLOSED lanes' names (default)
#   --line   one short line for Herdr's tab bar
#   --json   the same facts for a program, with each lane's pull requests from prs.sh's cache;
#            closed lanes too (section "closed", with when they closed and the repository read)
#   --tokens write each live node agent's step into Herdr's sidebar (pane tokens $lane, $node,
#            $step), so a sidebar row layout can show it; display only, lost on a Herdr restart
# Each lane carries "goal", one small summary of its current or last phase goal, or null
# (src/goals.sh goal_summary; none for a done or closed lane). The goals themselves are only in
# the lane file.
# A human question that AFK decides (src/afk.sh human_tiers) does not move its lane to NEEDS YOU:
# its node shows as running and the lane keeps its stage, with an attention line.
# Live facts, not only the lane file: a node recorded running whose agent is blocked, gone
# (not in `herdr agent list`), or finished (idle or done, with the RESULT line drift.sh read
# from its screen and cached in <lane folder>/live.json) puts its lane under NEEDS YOU with a
# line in "attention" (only a question, which becomes the lane's question with question_live
# true, or a blocked agent moves it to NEEDS YOU), and a line there too for a lane whose own pull request merged (prs.sh's cache) until its cleanup is confirmed
# or declined. A cached read counts only while the agent is still in the state it was read
# in (same status and state_change_seq). status.sh never reads a screen; drift.sh does.
# An agent that is idle or done with work of its own in the background is working, never
# stopped or finished: its node has background true and the progress "working: background shell",
# and no drift. This is the one source for --text, the panel, drift.sh and the events. A
# "stopped" shows only after drift.sh judged it (<lane folder>/busy.json).
# An open lane that went back to its implementer HERDR_GRAPH_STUCK_ROUNDS times (3), or is
# HERDR_GRAPH_STUCK_AGE seconds old (7200) without landing, has "stuck": "stuck: N rounds;
# last cause: ...", from its history, and the same attention line.
# A gate node recorded running carries its run's heartbeat (src/gatefile.sh) as "gate" and a
# "progress" line (elapsed, ok/FAIL counts, last output line). It gets an attention line when the
# run finished but was never recorded, its process is gone without an EXIT line, or its log has not
# grown for HERDR_GRAPH_GATE_STALL minutes (default 10), its last line is no lock wait
# ("shared target: waiting for ..."), and its process tree is idle (a quiet
# log makes this take one HERDR_GRAPH_CPU_SAMPLE, 1 s, per such gate).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/style.sh
. "$HERE/src/style.sh"
# shellcheck source=src/merged.sh
. "$HERE/src/merged.sh"
# shellcheck source=src/gatefile.sh
. "$HERE/src/gatefile.sh"
# shellcheck source=src/goals.sh
. "$HERE/src/goals.sh"
# shellcheck source=src/stage.sh
. "$HERE/src/stage.sh"
# shellcheck source=src/queue.sh
. "$HERE/src/queue.sh"

mode="text" repos=""
while [ $# -gt 0 ]; do
    case "$1" in
        --text) mode=text; shift ;;
        --line) mode=line; shift ;;
        --json) mode=json; shift ;;
        --tokens) mode=tokens; shift ;;
        --repo) need_value "$1" $#; repos="$repos
$2"; shift 2 ;;
        *) usage "status.sh [--text | --line | --json | --tokens] [--repo DIR]..." ;;
    esac
done
require_tools jq yq git

agents="[]" have_agents=0
if command -v herdr >/dev/null 2>&1; then
    a="$(herdr agent list 2>/dev/null)" &&
        agents="$(printf '%s' "$a" | jq -ce '[.result.agents[] | {name: (.name // ""), status: (.agent_status // "unknown"), pane: (.pane_id // ""), seq: (.state_change_seq // null)}]' 2>/dev/null)" &&
        have_agents=1 || agents="[]"
fi
if [ -z "$repos" ]; then
    repos="$(lane_repos)"
else
    here_root="$(git rev-parse --show-toplevel 2>/dev/null)" && repos="$repos
$here_root"
fi

stall="${HERDR_GRAPH_GATE_STALL:-10}"
case "$stall" in '' | *[!0-9]*) stall=10 ;; esac
stuck_rounds="${HERDR_GRAPH_STUCK_ROUNDS:-3}" stuck_age="${HERDR_GRAPH_STUCK_AGE:-7200}"
case "$stuck_rounds" in '' | *[!0-9]*) stuck_rounds=3 ;; esac
case "$stuck_age" in '' | *[!0-9]*) stuck_age=7200 ;; esac

# one JSON object per lane, open or closed, each repository's lane folder read once
lanes="[]" seen=""
while IFS= read -r r; do
    [ -n "$r" ] || continue
    d="$(lane_dir "$r" 2>/dev/null)" || continue
    case "$seen" in *"|$d|"*) continue ;; esac
    seen="$seen|$d|"
    # each lane's pull requests, from prs.sh's cache (read only; never asks gh)
    prs="$(jq -c '.lanes // {}' "$d/prs.json" 2>/dev/null)" || prs="{}"
    [ -n "$prs" ] || prs="{}"
    # what drift.sh last read from each finished agent's screen
    live="$(jq -c '.agents // {}' "$d/live.json" 2>/dev/null)" || live="{}"
    [ -n "$live" ] || live="{}"
    # drift.sh's verdicts on finished agents with background work
    bg="$(jq -c 'objects' "$d/busy.json" 2>/dev/null)" || bg="{}"
    [ -n "$bg" ] || bg="{}"
    # each gate run's heartbeat with its live facts (src/gatefile.sh), by lane and node
    gates="{}"
    for g in "$d"/gates/*/*.json; do
        [ -f "$g" ] || continue
        gf="$(gate_facts "$g")" || continue
        # a log that went quiet: the CPU says whether the run still works (src/gatefile.sh)
        pid="$(jq -r --argjson s "$((stall * 60))" 'select(.alive == true and (.quiet // 0) >= $s) | .pid' <<<"$gf")"
        if [ -n "$pid" ] && gate_busy "$pid"; then gf="$(jq -c '.busy = true' <<<"$gf")"; fi
        gates="$(jq -c --arg l "$(basename "$(dirname "$g")")" --arg n "$(basename "$g" .json)" --argjson f "$gf" '.[$l][$n] = $f' <<<"$gates")"
    done
    # what each running node's agent claimed through its hooks (scripts/hook.sh), by lane and node
    claims="{}"
    for g in "$d"/claims/*/*.json; do
        [ -f "$g" ] || continue
        cj="$(jq -ce 'objects' "$g" 2>/dev/null)" || continue
        claims="$(jq -c --arg l "$(basename "$(dirname "$g")")" --arg n "$(basename "$g" .json)" --argjson c "$cj" '.[$l][$n] = $c' <<<"$claims")"
    done
    for f in "$d"/*.yaml "$d"/closed/*.yaml; do
        [ -f "$f" ] || continue
        # a whole lane can be larger than one argument may be: it goes through a file
        lj="$(read_json "$f")"
        # merge.sh's last verdict on the lane, and the branch head to tell whether it is current
        mc=null bh=""
        n="$(basename "$f" .yaml)"
        if [ "${f%/*}" = "$d" ] && mc="$(jq -ce 'objects' "$d/merge/$n.json" 2>/dev/null)"; then
            b="$(jq -r '.branch // ""' <<<"$lj")"
            [ -z "$b" ] || bh="$(git -C "$r" rev-parse --verify -q "refs/heads/$b")"
        else mc=null; fi
        # a whole lane can be larger than one argument may be: it goes through a file
        # the AFK tiers that decide this lane's human nodes, [] when none do
        ht="[]"
        [ "${f%/*}" != "$d" ] || ! jq -e 'any(.questions[]?; .answer == null and .kind == "human")' >/dev/null <<<"$lj" ||
            ht="$(human_tiers "$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")" "$r" "$n")"
        lanes="$(jq -c --argjson mc "$mc" --arg bh "$bh" --argjson ht "$ht" --slurpfile lf <(printf '%s' "$lj") --argjson p "$prs" --argjson v "$live" --argjson bg "$bg" --argjson gt "$gates" --argjson cl "$claims" --arg r "$r" '$lf[0] as $l | . + [$l + {prs: ($p[$l.lane] // []), livecache: $v, busycache: $bg, gates: ($gt[$l.lane] // {}), claims: ($cl[$l.lane] // {}), mergecheck: $mc, branch_head: $bh, human_tiers: $ht, root: $r}]' <<<"$lanes")"
    done
done <<EOF2
$repos
EOF2

view="$(jq -c --argjson agents "$agents" --argjson have "$have_agents" --argjson stall "$((stall * 60))" --argjson clock "${HERDR_GRAPH_CLOCK:-$(date +%s)}" --argjson stuck_rounds "$stuck_rounds" --argjson stuck_age "$stuck_age" "$MERGED_JQ$LANE_TYPE_JQ$STAGE_JQ$HUMAN_JQ$GOAL_READ_JQ$GOAL_VIEW_JQ"'
    def pad2: tostring | if length < 2 then "0" + . else . end;
    def dur: floor | if . < 60 then "\(.)s" elif . < 3600 then "\(. / 60 | floor)m \(. % 60 | pad2)s"
             else "\(. / 3600 | floor)h \(. % 3600 / 60 | floor | pad2)m" end;
    # an observation (a hook claim, a result file or a screen line) as the mismatch it means
    def drift_of:
        . as $o | (.kind // (if (.result // "") != "" then "result" else "none" end)) as $k
        | (if $k == "result" then {kind: .result, ref: (.ref // "")}
           elif $k == "question" then {kind: "question", ref: (.ref // "")}
           elif $k == "failure" then {kind: "agent-failed", ref: (.ref // "")}
           elif $k == "busy" then null
           elif $k == "step" and .result != "pass" then
               {kind: "step-\(.result)", ref: ([.name, .result, .ref] | map(select((. // "") != "")) | join(" ")), name: .name, result: .result, stepref: (.ref // "")}
           else {kind: "stopped"} end)
        | if . == null then null else . + {source: ($o.source // "screen"), at: ($o.seen_at // $o.at // "")} end;
    # how often a lane went back to node $n (run again after it ended), and the last reason
    # its history gives: a failure, a review asking for changes, or the note of the new run
    def rounds($n):
        reduce ((.history // [])[] | sub("^\\S+ "; "")) as $h ({back: 0, ended: false, cause: ""};
            if ($h | test("^\($n) running( |$)")) then
                if .ended then .back += 1 | .ended = false
                    | ([$h | capture(" - (?<t>.+)$").t][0]) as $note
                    | if $note != null then .cause = $note else . end
                else . end
            else
                (if ($h | test("^\\S+ (failed|done changes)( |$)|^\\S+ claim rejected: ")) then .cause = $h else . end)
                | if ($h | test("^\($n) (done|failed)( |$)| failed, retry \($n) ")) then .ended = true else . end
            end);
    def stuck($l):
        [ $l.graph | to_entries[] | (select((.value.agent // "") | IN("implementer", "fast-implementer")) | .key), (.value.retry.to // empty) ] | unique
        | [ .[] | . as $n | ($l | rounds($n)) as $r | {back: ([$r.back, ($l.nodes[$n].retries // 0)] | max), cause: $r.cause} ]
        | (max_by(.back) // {back: 0, cause: ""}) as $worst
        | (($l.created // "" | fromdateiso8601?) // null) as $made
        | (if $made == null then 0 else $clock - $made end) as $age
        | if $worst.back < $stuck_rounds and $age < $stuck_age then ""
          else "stuck: \($worst.back) round\(if $worst.back == 1 then "" else "s" end)"
               + (if $age >= $stuck_age then ", \($age | dur) in flight" else "" end)
               + "; last cause: \(if $worst.cause == "" then "none recorded" else $worst.cause | .[0:160] end)" end;
    ($agents | map({(.name): .}) | add // {}) as $live
    | map(. as $l
      | ($l.graph | keys_unsorted) as $order
      # open human questions the orchestrator is deciding itself: they wait for nobody
      | [($l.questions // [])[] | select(.answer == null and .kind == "human") | (.node // "") as $n
          | select((afk_waits($l; $n) | not) and afk_decides($l.graph; $n; $l.human_tiers))] as $afk
      | [$afk[].id] as $afkids
      | [$afk[].node // empty] as $afknodes
      | [ $order[] as $n | $l.nodes[$n] as $s | $l.graph[$n] as $g
          | ($s.agent // "") as $ag | $live[$ag] as $a | ($l.livecache[$ag] // null) as $c
          # a gate run started by gate.sh: its heartbeat, while the node is recorded running
          | (if ($g.gate // "") != "" and $s.status == "running" then ($l.gates[$n] // null) else null end) as $gt
          | (if $s.agent and ($a.status // "") == "blocked" then "blocked"
             elif IN($n; $afknodes[]) then "running" else $s.status end) as $st
          # a hook claim counts only for the run it was made in
          | (($l.claims[$n] // null) | if . != null and ($s.run // "") != "" and (.run // "") == $s.run then . else null end) as $cl
          # what drift.sh read, while the agent is still in the state it was read in
          | (if $c != null and $c.status == ($a.status // "") and $c.seq == ($a.seq // null) and ($c.run // "") == ($s.run // "") then $c else null end) as $read
          # a gate whose log says it waits for a lock (rpg tools) is waiting, not stalled
          | ($gt != null and (($gt.last // "") | test("shared target: waiting for "))) as $locked
          # a running node whose agent is out of step with the lane file
          | (if $gt != null then
                 (if $gt.finished then (if ($gt.recorded // false) then null else {kind: "gate-unrecorded", ref: "EXIT=\($gt.exit)"} end)
                  elif $gt.alive == false then {kind: "gate-lost", ref: "\($gt.pid)"}
                  elif ($gt.quiet // 0) >= $stall and ($gt.busy != true) and ($locked | not) then {kind: "gate-stalled", ref: "\($gt.quiet | dur) (last: \($gt.last))"}
                  else null end)
             elif $s.status != "running" or $ag == "" or $have != 1 then null
             elif $a == null then (if ($cl.kind // "") == "result" then ($cl | drift_of) else {kind: "gone"} end)
             elif $a.status == "blocked" then
                 (if ($cl.kind // "") == "question" then ($cl | drift_of)
                  elif ($cl.kind // "") == "permission" then {kind: "blocked", ref: ($cl.ref // ""), source: $cl.source}
                  else {kind: "blocked"} end)
             elif ($a.status == "idle" or $a.status == "done") then
                 (if $cl != null and (($cl.kind // "") | IN("none", "permission") | not) then ($cl | drift_of)
                  elif $read != null then ($read | drift_of)
                  elif $cl != null then ($cl + {kind: "none"} | drift_of)
                  else null end)
             else null end) as $found
          # when its evidence was written (a result file, a hook claim) or the gate run: "" for a screen
          | (if $found == null then "" elif $gt != null then ($gt.run // "" | tostring)
             elif $found.source == "result-file" then ($read.stamp // "")
             elif (($found.source // "") | endswith("-hook")) then ($cl.at // "")
             else "" end) as $stamp
          | ([($s.rejected // [])[].ref]) as $rejected
          # a question already answered after this evidence was written is not asked again
          | (if ($found.kind // "") != "question" or $stamp == "" then false
             else (($stamp | tonumber?) // ($stamp | fromdateiso8601?) // null) as $asked_at
               | $asked_at != null and any(($l.questions // [])[]; .answer != null and .node == $n
                     and ($found.ref // "") != "" and (.text | contains($found.ref))
                     and ((.answered_at // "" | fromdateiso8601?) // 0) >= $asked_at)
             end) as $answered
          | (if $found == null or $answered then null
             elif ($found.ref // "") != "" and ($rejected | index($found.ref)) != null then null
             else $found + {stamp: $stamp} + (if ($rejected | length) > 0 then {rejected: ($rejected | length)} else {} end) end) as $said
          # finished while work of its own runs in the background (drift.sh judge_busy): not yet
          | (($a.status // "") | IN("idle", "done")) as $settled
          | (if ($said.kind // "" | IN("pass", "fail", "changes", "stopped")) and $settled
             then "\($ag)|\($a.seq)|\($s.run // "")|\($said.ref // "")" else "" end) as $bgkey
          | (if $bgkey == "" then null else $l.busycache[$bgkey] end) as $verdict
          # a "stopped" nobody judged yet is not said: its screen may show a background shell
          | (if $bgkey != "" and (($verdict.busy // false) or ($said.kind == "stopped" and $verdict == null))
             then null else $said end) as $drift
          # seen: a screen did show the work (a failed read alone holds, but claims nothing)
          | ($s.status == "running" and $settled and (($cl.kind // "") == "busy"
             or (($verdict.busy // false) and ($verdict.seen // false)))) as $background
          | (($s.steps // []) | last) as $step
          | {node: $n, status: $st, result: ($s.result // ""), retries: ($s.retries // 0),
             needs: ($g.needs // []), when: ($g.when // ""), retry: ($g.retry // null),
             agent: $ag, live: ($a.status // ""), seq: ($a.seq // null), drift: $drift, bgkey: $bgkey, background: $background,
             run: ($s.run // ""), rev: ($s.rev // 0), output: ($s.output // ""), claim: $cl,
             max: ([$l.graph[] | select(.retry.to == $n) | .retry.max] | max // 0),
             human: ($g.human // null), ref: ($s.ref // ""), gate: $gt,
             progress: (if $gt != null and ($gt.finished | not) then
                            "running \($gt.elapsed | dur) · \($gt.ok) ok · \($gt.fail) FAIL"
                            + (if ($gt.last // "") != "" then " · last: \($gt.last)" else "" end)
                            + (if $locked then " · waiting for a lock" else "" end)
                            + (if $gt.busy == true then " · quiet \($gt.quiet | dur), using the CPU" else "" end)
                        elif $background then "working: background shell"
                        elif $s.status == "running" and $step != null then
                            "step \($step.name) \($step.result)" + (if ($step.ref // "") != "" then " \($step.ref)" else "" end)
                        else "" end)} ] as $nodes
      | (if ($afk | length) == 0 then $l.question // ""
         else [$l.questions[] | select(.answer == null and (IN(.id; $afkids[]) | not)) | .text] | join(" | ") end) as $q
      | [$nodes[] | select(.drift.kind == "question") | "\(.node) (\(.agent)) asks: \(.drift.ref)"] as $asks
      # the lane'"'"'s own merged pull request (src/merged.sh)
      | (if $l.status == "closed" or ($l.cleanup // "") == "declined" then null
         # merge.sh saw it merged: counted also before prs.sh has read it
         else ($l | own_merged(($l.prs // []) + (($l.mergecheck.merged // "") as $u | if $u == "" then []
                   else [{state: "MERGED", url: $u, number: ($u | split("/") | last | tonumber? // 0), headRefName: ($l.branch // "")}] end))) end) as $own
      | ([$nodes[] | select(.status != "done" and .status != "skipped") | .node]) as $unfinished
      # a side pull request of an unfinished lane (none recorded) is only a note (cleanup.sh)
      | (if $l.status == "open" and ($unfinished | length) > 0 and ($l | own_urls | length) == 0 then null else $own end) as $found
      # an early merge the user already answered about stays quiet until the lane is done
      | (if $found != null and $l.status == "open" and ($l.merged_early // "") == $found.url then null else $found end) as $merged
      # a declined cleanup quiets the lines about the merge; a finished lane stays merged
      | ($merged != null or ($l.cleanup == "declined" and $l.status != "closed" and ($unfinished | length) == 0
             and ($l | own_merged($l.prs // [])) != null)) as $is_merged
      | ([$nodes[] | .node as $n | .agent as $ag | .drift | select(. != null) |
           if .kind == "question" then (if $q != "" then "\($n) (\($ag)) asks: \(.ref)" else empty end)
           elif .kind == "pass" or .kind == "fail" or .kind == "changes" then "\($n) finished: \(.kind) \(.ref) (\($ag)); check and record"
           elif .kind == "blocked" then "\($n): \($ag) is blocked, " + (if (.ref // "") != "" then "waiting for approval (\(.ref))" else "waiting for an answer on its screen" end)
           elif .kind == "agent-failed" then "\($n): \($ag) failed: \(.ref)"
           elif (.kind | startswith("step-")) then "\($n): step \(.ref) (\($ag))"
           elif .kind == "gone" then "\($n): agent \($ag) is gone"
           elif .kind == "gate-unrecorded" then "\($n) finished \(.ref) but was never recorded: gate.sh --collect"
           elif .kind == "gate-lost" then "\($n): gate process \(.ref) is gone without an EXIT line"
           elif .kind == "gate-stalled" then "\($n): no gate output for \(.ref)"
           else "\($n): \($ag) stopped without a RESULT line" end]
         ) as $real
      # merged with every node done, but an extra done criterion is unmet: not done yet
      | ($l.status == "open" and $merged != null and ($unfinished | length) == 0
          and any(($l.done_extra // [])[]; .met != true)) as $held
      # the same, as the event for its owner says it: the open criteria ("" when not held). Also
      # after an answered early merge, which keeps $held false
      | (if $l.status == "open" and $own != null and ($unfinished | length) == 0
         then [($l.done_extra // [])[] | select(.met != true) | .text] | join("; ") else "" end) as $held_for
      | ($l.status == "done" or ($l.status == "open" and $merged != null and ($unfinished | length) == 0 and ($held | not))) as $finished
      # DONE only once the agent is disposed of: recorded (dispose.sh), or none of the lane is live
      | ([$l.nodes[]?.agent // empty | select(. != "")]) as $mine
      | (($l.disposed // null) != null or ($mine | length) == 0 or ($have == 1 and all($mine[]; $live[.] == null))) as $disposed
      | ((($l.cleanup // "") as $cu
            | if $held_for != "" then ["PR #\($own.number) merged, held: \($held_for)"]
              elif $merged == null then []
              elif $cu == "confirmed" then ["PR #\($merged.number) merged, cleanup confirmed: cleanup.sh run"]
              elif $cu == "ready" then ["PR #\($merged.number) merged, waiting for cleanup confirmation"]
              elif ($cu | startswith("blocked: ")) then ["PR #\($merged.number) merged, cleanup \($cu)"]
              elif ($cu | startswith("afk-approved")) then ["PR #\($merged.number) merged, removal approved under AFK"]
              elif $l.status == "done" or ($unfinished | length) == 0 then ["PR #\($merged.number) merged, checking cleanup"]
              else ["PR #\($merged.number) merged but the lane is unfinished (\($unfinished | join(", "))); next: cleanup.sh check"] end)) as $merge_att
      | (if $l.status == "open" and ($is_merged | not) and ($finished | not) then stuck($l) else "" end) as $stuck
      | ($real + $merge_att + [$stuck | select(. != "")]
         + [$afk[] | "\(if (.node // "") != "" then .node else "done check" end): AFK decides this human node; nothing waits for you"]) as $att
      # an open question other than the cleanup one
      | (if ($l | has("questions")) then
             any($l.questions[]; .answer == null and (IN(.id; $afkids[]) | not) and .kind != "cleanup" and (.kind != null or (.text | startswith("Cleanup ") | not)))
         else $q != "" and ($q | startswith("Cleanup ") | not) end) as $asked
      | (([$l.pr // empty | select(. != "")] + [$l.nodes[]?.ref // empty | select(test("^https?://[^ ]+/pull/[0-9]+$"))])[0] // "") as $pr
      | (if $asked or ($asks | length) > 0 or any($nodes[]; .status == "blocked") then "needs"
         elif $finished and $disposed then "done"
         elif $held then "working"
         elif $is_merged then "merged"
         else ($l | (if $finished then .status = "done" else . end) | stage($nodes)) end) as $sec
      # nothing is left but the merge: the reason is merge.sh'"'"'s own (its last check)
      | (if $l.status != "closed" and $sec != "needs" and ($is_merged | not) and $pr != "" and ($nodes | length) > 0
             and all($nodes[]; .status == "skipped" or .status == "done" and (.result == "" or .result == "pass"))
             and ($l | lane_type) != "review" and $l.pattern != "review" and (($l.branch // "") | startswith("look/pr-") | not)
             and all($l.prs[]?; .url != $pr or .state == "OPEN")
         then $l.mergecheck as $m
             | if $m == null then "not checked yet (merge.sh check)"
               elif ($m.head // "") != $l.branch_head then "new commits since the last check (merge.sh check)"
               else $m.reason end
         else "" end) as $waits
      # the gates merge.sh found ready at this head, while they still wait
      | (if $l.status != "open" or $sec == "needs" or $is_merged or ($l.mergecheck.head // "") != $l.branch_head then ""
         else [($l.mergecheck.start // [])[] | select($l.nodes[.].status == "waiting") | "start gate \(.) (gate.sh --detach)"] | join(", ") end) as $next
      | {lane: $l.lane, pattern: ($l | lane_type), pattern_name: $l.pattern, repo: $l.repo,
         question: (if $q != "" then $q else ($asks | join("; ")) end),
         question_live: ($q == "" and ($asks | length) > 0), attention: $att, stuck: $stuck,
         pr_merged: (if $merged then {number: $merged.number, url: $merged.url} else null end),
         workspace: ($l.workspace // ""), owner: ($l.owner // ""), idea: ($l.idea // ""), cleanup: ($l.cleanup // ""),
         branch: ($l.branch // ""), gate: ($l.gate // ""), recent: ($l.history // [] | .[-10:]), prs: ($l.prs // []),
         root: $l.root, status: ($l.status // ""), history: ($l.history // [] | length),
         recorded_pr: $pr, waiting_merge: $waits, next: $next,
         questions: [($l.questions // [])[] | select(.answer == null) | {id, node: (.node // ""), kind: (.kind // ""), asked_at: (.asked_at // null)}],
         open_criteria: [($l.done_extra // [])[] | select(.met != true) | .text | select($finished or $held or $l.status == "closed")],
         closed: ([($l.history // [])[] | select(endswith(" lane closed"))][-1] // "" | split(" ")[0]),
         nodes: $nodes, last: ($l.history[-1] // ""),
         held: $held_for,
         finished: $finished, disposed: ($disposed and ($finished or $l.status == "closed")),
         section: (if $l.status == "closed" then "closed"
                   elif ($finished | not) and $waits != "" then "merge" else $sec end)}
      # only a small summary of one goal: the history stays in the lane file
      | .goal = (if .section == "done" or .section == "closed" then null else ($l | goal_summary) end))' <<<"$lanes")"
# what was left unhandled after both reminders (notify.sh's events) marks its lane
manual="$(cat "$(session_dir)"/*.events.json 2>/dev/null |
    jq -cs --argjson now "$(date +%s)" '[.[] | .open? // {} | .[] | select(.manual and ((.reason // "") | startswith("cleanup-") | not)) | {repo, lane, what: "\(if .node != "" then .node + " " else "" end)\(.reason)"}] | unique' 2>/dev/null)" || manual='[]'
[ "${manual:-[]}" = '[]' ] || view="$(jq -c --argjson m "$manual" 'map(. as $l | [$m[] | select(.repo == $l.root and .lane == $l.lane) | .what] as $w
    | if ($w | length) == 0 or $l.section == "closed" then . else .manual = true | .attention += ["‼ needs manual intervention: \($w | join(", ")) unhandled after two reminders"] end)' <<<"$view")"

# each lane's place in its repository's merge queue
places="$(queue_json "" "" <<<"$lanes")"
view="$(jq -c --argjson q "${places:-[]}" 'map(. as $l | . + {queue: ([$q[] | select(.root == $l.root and .lane == $l.lane and $l.section != "closed")
        | "queue \(.pos)/\(.of)"][0] // "")})' <<<"$view")"

# --text, --line and --tokens are about the open lanes only
open_view="$(jq -c 'map(select(.section != "closed"))' <<<"$view")"

case "$mode" in
json) printf '%s\n' "$view" ;;
tokens)
    command -v herdr >/dev/null 2>&1 || exit 0
    jq -r --argjson agents "$agents" '
        ($agents | map({(.name): .pane}) | add // {}) as $pane
        | .[] | .lane as $lane | (.nodes | map("\(.node) \(.status)") | join(" > ")) as $chain
        | .nodes[] | select(.agent != "" and ($pane[.agent] // "") != "")
        | [$pane[.agent], $lane, .node, (if .max > 0 and .retries > 0 then "\(.status) \(.retries)/\(.max)" else .status end)] | @tsv' <<<"$open_view" |
        while IFS="$(printf '\t')" read -r pane lane node step; do
            herdr pane report-metadata "$pane" --source herdr-graph --token "lane=$lane" --token "node=$node" --token "step=$step" >/dev/null 2>&1 || true
        done ;;
line)
    jq -r '
        (map(select(.section == "needs"))) as $n
        | (map(select(.section | IN("planning", "working", "reviewing", "merging", "merged"))) | length) as $w
        | (map(select(.section == "done")) | length) as $d
        | (map(select(.section == "merge")) | length) as $m
        | if length == 0 then "graph: no lanes"
          else [ (if ($n | length) > 0 then "🔴 \($n | length) \($n[0].lane)" else empty end),
                 (if $w > 0 then "🟡 \($w)" else empty end), (if $m > 0 then "🔵 \($m)" else empty end),
                 (if $d > 0 then "🟢 \($d)" else empty end) ] | join("  ") end' <<<"$open_view" ;;
text)
    jq -r --argjson closed "$(jq -c 'map(select(.section == "closed") | .lane)' <<<"$view")" "$STYLE_JQ_PR"'
        def mark: if .status == "done" and .result == "changes" then "✗" elif .status == "done" then "✓"
                  elif .status == "running" then "⟳" elif .status == "failed" then "✗"
                  elif .status == "blocked" then "?" elif .status == "skipped" then "–" else "·" end;
        def chain: [.nodes[] | "\(.node) \(mark)" + (if .max > 0 and .retries > 0 then " retry \(.retries)/\(.max)" else "" end)] | join(" → ");
        def goalline: if .goal == null then ""
            elif .goal.state == "current" then "\n    goal: \(.goal.node): \(.goal.text)"
                + (if .goal.answered then " (answered, not yet recorded)" else "" end)
                + (if .goal.more > 0 then " (+\(.goal.more) more)" else "" end)
            else "\n    last goal \(.goal.node): \(.goal.text) · \(.goal.result)" end;
        def row: "  \(.lane)  \(.pattern)  \(chain)" + goalline
                 + (if .queue != "" then "\n    \(.queue)" else "" end)
                 + (if .waiting_merge != "" then "\n    waiting to merge: \(.waiting_merge)" else "" end)
                 + (if .next != "" then "\n    next: \(.next)" else "" end)
                 + (if .question != "" then "\n    ? \(.question)" else "" end)
                 + (.attention | map("\n    ! \(.)") | join(""))
                 + (if .cleanup != "" and .cleanup != "declined" then "\n    cleanup: \(.cleanup)" else "" end)
                 + ((.open_criteria // []) | map("\n    open: \(.)") | join(""))
                 + ([.nodes[] | select(.progress != "")] | map("\n    \(.node): \(.progress)") | join(""))
                 + ([.nodes[] | select(.ref != "" and (.ref | test("/")))] | map("\n    \(.node): \(.ref)") | join(""))
                 + "\n    last: \(.last)"
                 + (.prs | map("\n    pr: #\(.number) \(prword) \(.url)") | join(""));
        (if length == 0 then "No lanes. Give the orchestrator an idea to start one." else
        ([["needs", "NEEDS YOU"], ["planning", "PLANNING"], ["working", "WORKING"], ["reviewing", "REVIEWING"],
          ["merging", "MERGING"], ["merge", "WAITING TO MERGE"], ["merged", "MERGED"], ["done", "DONE"]][] as [$k, $t]
         | [.[] | select(.section == $k)] | select(length > 0)
         | "\($t) (\(length))", (.[] | row))
        end), (if ($closed | length) > 0 then "CLOSED (\($closed | length))", "  \($closed | join(", "))" else empty end)' <<<"$open_view" ;;
esac
