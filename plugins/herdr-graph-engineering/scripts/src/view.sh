#!/usr/bin/env bash
# src/view.sh -- sourced by engine.sh (after src/common.sh, src/afk.sh, src/goals.sh, src/gatefile.sh,
# src/state.sh and src/queue.sh); not run by itself.
# view_build: the picture of every lane of the repositories in $repos (one primary checkout per
# line), as one JSON array on stdout, one object per lane, open or closed. engine.sh writes it to
# each repository's view.json; status.sh, the panel, resume.sh and the events only read that file.
# Each lane's "section" is the engine's shown state (src/state.sh: closed > done > merged > needs >
# paused > state); a question its agent asks or a blocked node shows needs too. Nothing here moves
# a lane: the facts (agents, gate heartbeats, hook claims, drift.sh's reads) only explain it.
# The facts it reads: `herdr agent list` once, each lane folder's prs.json, live.json, busy.json,
# gates/ and claims/, merge.sh's last verdicts and the session events.
# A node recorded running whose agent is blocked, gone or finished gets a line in "attention"; a
# running gate carries its heartbeat as "gate" and a "progress" line; an agent idle with work of its
# own in the background is working (background true). "goal" is one small summary (src/goals.sh).
# An open lane that went back to its implementer HERDR_GRAPH_STUCK_ROUNDS times (3), or is
# HERDR_GRAPH_STUCK_AGE seconds old (7200) without landing, has "stuck".
# A lane in its repository's merge queue (src/queue.sh) shows its place: "queue 2/5".
# shellcheck disable=SC2016,SC2154  # $repos is set by the caller

# the old-format merge facts the engine still reads (prs.sh's cache, merge.sh's verdict): the lane's
# own merged pull request (the recorded one; else its branch's, made after the lane, none open)
MERGED_JQ='
    def own_urls: if (.pr // "") != "" then [.pr]
        else [.nodes[]?.ref // empty | select(test("^https?://[^ ]+/pull/[0-9]+$"))] end;
    def dismissed_urls: [(.dismissed // [])[] | select(.reason == "pr-merged") | .ref];
    def own_merged($prs):
        . as $l | own_urls as $own | dismissed_urls as $gone
        | if ($own | length) > 0 then
              [$prs[] | select(.state == "MERGED") | select((.url as $u | $own | index($u)) != null and (.url as $u | $gone | index($u)) == null)] | .[0]
          elif ($l.branch // "") == "" then null
          else [$prs[] | select((.headRefName // "") == $l.branch)] as $b
              | if any($b[]; .state == "OPEN") then null
                else [$b[] | select(.state == "MERGED") | select((.url as $u | $gone | index($u)) == null)
                      | select((.createdAt // "") == "" or .createdAt >= ($l.created // ""))] | last end
          end;'

view_build() {
    local cf agents have_agents a stall stuck_rounds stuck_age lanes seen r d prs live bg gates g gf pid claims cj f lj mc bh n b ht view manual places
    agents="[]" have_agents=0
    if command -v herdr >/dev/null 2>&1; then
        a="$(herdr agent list 2>/dev/null)" &&
            agents="$(printf '%s' "$a" | jq -ce '[.result.agents[] | {name: (.name // ""), status: (.agent_status // "unknown"), pane: (.pane_id // ""), seq: (.state_change_seq // null)}]' 2>/dev/null)" &&
            have_agents=1 || agents="[]"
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
            lj="$(read_json "$f" 2>/dev/null)" && [ -n "$lj" ] || continue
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
            cf=0; [ "${f%/*}" = "$d" ] || cf=1
            lanes="$(jq -c --argjson cf "$cf" --argjson mc "$mc" --arg bh "$bh" --argjson ht "$ht" --slurpfile lf <(printf '%s' "$lj") --argjson p "$prs" --argjson v "$live" --argjson bg "$bg" --argjson gt "$gates" --argjson cl "$claims" --arg r "$r" '$lf[0] as $l | . + [$l + {prs: ($p[$l.lane] // []), livecache: $v, busycache: $bg, gates: ($gt[$l.lane] // {}), claims: ($cl[$l.lane] // {}), mergecheck: $mc, branch_head: $bh, human_tiers: $ht, root: $r, closed_file: ($cf == 1)}]' <<<"$lanes")"
        done
    done < <(printf '%s\n' "$repos")

    view="$(jq -c --argjson agents "$agents" --argjson have "$have_agents" --argjson stall "$((stall * 60))" --argjson clock "${HERDR_GRAPH_CLOCK:-$(date +%s)}" --argjson stuck_rounds "$stuck_rounds" --argjson stuck_age "$stuck_age" "$MERGED_JQ$STATE_JQ$LSTATUS_JQ$LANE_TYPE_JQ$HUMAN_JQ$GOAL_READ_JQ$GOAL_VIEW_JQ"'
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
          | (if ($l | lstatus) == "closed" or ($l.cleanup // "") == "declined" then null
             # merge.sh saw it merged: counted also before prs.sh has read it
             else ($l | own_merged(($l.prs // []) + (($l.mergecheck.merged // "") as $u | if $u == "" then []
                       else [{state: "MERGED", url: $u, number: ($u | split("/") | last | tonumber? // 0), headRefName: ($l.branch // "")}] end))) end) as $own
          | ([$nodes[] | select(.status != "done" and .status != "skipped") | .node]) as $unfinished
          # a side pull request of an unfinished lane (none recorded) is only a note (cleanup.sh)
          | (if ($l | lstatus) == "open" and ($unfinished | length) > 0 and ($l | own_urls | length) == 0 then null else $own end) as $found
          # an early merge the user already answered about stays quiet until the lane is done
          | (if $found != null and ($l | lstatus) == "open" and ($l.merged_early // "") == $found.url then null else $found end) as $merged
          # a declined cleanup quiets the lines about the merge; a finished lane stays merged
          | ($merged != null or ($l.cleanup == "declined" and ($l | lstatus) != "closed" and ($unfinished | length) == 0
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
          | (($l | lstatus) == "open" and $merged != null and ($unfinished | length) == 0
              and any(($l.done_extra // [])[]; .met != true)) as $held
          # the same, as the event for its owner says it: the open criteria ("" when not held). Also
          # after an answered early merge, which keeps $held false
          | (if ($l | lstatus) == "open" and $own != null and ($unfinished | length) == 0
             then [($l.done_extra // [])[] | select(.met != true) | .text] | join("; ") else "" end) as $held_for
          | (($l | lstatus) == "done" or (($l | lstatus) == "open" and $merged != null and ($unfinished | length) == 0 and ($held | not))) as $finished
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
                  elif ($l | lstatus) == "done" or ($unfinished | length) == 0 then ["PR #\($merged.number) merged, checking cleanup"]
                  else ["PR #\($merged.number) merged but the lane is unfinished (\($unfinished | join(", "))); next: cleanup.sh check"] end)) as $merge_att
          | (if ($l | lstatus) == "open" and ($is_merged | not) and ($finished | not) then stuck($l) else "" end) as $stuck
          | ($real + $merge_att + [$stuck | select(. != "")]
             + [$afk[] | "\(if (.node // "") != "" then .node else "done check" end): AFK decides this human node; nothing waits for you"]) as $att
          # an open question other than the cleanup one
          | (if ($l | has("questions")) then
                 any($l.questions[]; .answer == null and (IN(.id; $afkids[]) | not) and .kind != "cleanup" and (.kind != null or (.text | startswith("Cleanup ") | not)))
             else $q != "" and ($q | startswith("Cleanup ") | not) end) as $asked
          | (([$l.pr // empty | select(. != "")] + [$l.nodes[]?.ref // empty | select(test("^https?://[^ ]+/pull/[0-9]+$"))])[0] // "") as $pr
          # the shown state: the stored state, with needs over an open state (src/state.sh); a live
          # question of an agent or a blocked node needs the user too
          # a file in closed/ is closed whatever its state; else closed > done > merged > needs >
          # paused > state, where needs is an open question for the user that AFK does not decide,
          # a question its agent asks, or a blocked node
          | ($l.state // "working") as $st
          | (if $l.closed_file or $st == "closed" then "closed"
             elif $st == "done" or $st == "merged" then $st
             elif $asked or ($asks | length) > 0 or any($nodes[]; .status == "blocked") then "needs"
             elif ($l.paused // null) != null then "paused" else $st end) as $sec
          # nothing is left but the merge: the reason is merge.sh'"'"'s own (its last check)
          | (if ($l | lstatus) != "closed" and $sec != "needs" and ($is_merged | not) and $pr != "" and ($nodes | length) > 0
                 and all($nodes[]; .status == "skipped" or .status == "done" and (.result == "" or .result == "pass"))
                 and ($l | lane_type) != "review" and $l.pattern != "review" and (($l.branch // "") | startswith("look/pr-") | not)
                 and all($l.prs[]?; .url != $pr or .state == "OPEN")
             then $l.mergecheck as $m
                 | if $m == null then "not checked yet (merge.sh check)"
                   elif ($m.head // "") != $l.branch_head then "new commits since the last check (merge.sh check)"
                   else $m.reason end
             else "" end) as $waits
          # the gates merge.sh found ready at this head, while they still wait
          | (if ($l | lstatus) != "open" or $sec == "needs" or $is_merged or ($l.mergecheck.head // "") != $l.branch_head then ""
             else [($l.mergecheck.start // [])[] | select($l.nodes[.].status == "waiting") | "start gate \(.) (gate.sh --detach)"] | join(", ") end) as $next
          | {lane: $l.lane, pattern: ($l | lane_type), pattern_name: $l.pattern, repo: $l.repo,
             question: (if $q != "" then $q else ($asks | join("; ")) end),
             question_live: ($q == "" and ($asks | length) > 0), attention: $att, stuck: $stuck,
             pr_merged: (if $merged then {number: $merged.number, url: $merged.url} else null end),
             workspace: ($l.workspace // ""), owner: ($l.owner // ""), idea: ($l.idea // ""), cleanup: ($l.cleanup // ""),
             branch: ($l.branch // ""), gate: ($l.gate // ""), recent: ($l.history // [] | .[-10:]), prs: ($l.prs // []),
             root: $l.root, status: (($l | lstatus) // ""), history: ($l.history // [] | length),
             recorded_pr: $pr, waiting_merge: $waits, next: $next,
             questions: [($l.questions // [])[] | select(.answer == null) | {id, node: (.node // ""), kind: (.kind // ""), asked_at: (.asked_at // null)}],
             open_criteria: [($l.done_extra // [])[] | select(.met != true) | .text | select($finished or $held or ($l | lstatus) == "closed")],
             closed: ([($l.history // [])[] | select(endswith(" lane closed"))][-1] // "" | split(" ")[0]),
             nodes: $nodes, last: ($l.history[-1] // ""),
             held: $held_for,
             finished: $finished, disposed: ($disposed and ($finished or ($l | lstatus) == "closed")),
             state: ($l.state // ""), state_since: ($l.state_since // ""), state_reason: ($l.state_reason // ""),
             paused: ($l.paused // null), own_merged: (if $own != null then {number: $own.number, url: $own.url} else null end),
             section: $sec}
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

    printf '%s\n' "$view"
}
