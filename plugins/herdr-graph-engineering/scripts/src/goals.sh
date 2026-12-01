#!/usr/bin/env bash
# src/goals.sh -- sourced after src/common.sh; not run by itself.
# Phase goals: one sentence for one piece of work on a node, kept in a lane file's top-level
# .goals list. lane.sh is the only writer: it adds entries and closes them, and never removes
# one. A node has at most one open goal (ended: null). An entry:
#   id node text source why [after] from{node,ref,sum} brief output output_sum retry run
#   started ended result ref ref_sum exit steps [closed_with_lane]
# source: given | default | pattern | retry-default. why: start | retry | follow-up | finding |
# user | rerun. result: pass | changes | fail | question | replaced | reset | stopped | closed.
# A *_sum is `cksum` of a regular file when the goal closed: "" for anything else.
# jq programs are single-quoted on purpose: $names in them are jq variables.
# shellcheck disable=SC2016,SC2034

# Rules that readers and the writer share.
GOAL_READ_JQ='
    def goals: .goals // [];
    # the closed goals of a result: a reset, replaced or closed one says nothing about the work
    def result_goals: [goals[] | select(.ended != null and ((.result // "") | IN("reset", "replaced", "closed") | not))];
    def newest: sort_by(.ended, .id) | last;
    def last_result($n): [result_goals[] | select(.node == $n)] | newest;'

# The one goal a lane shows, from the lane itself: the open goal of the first running or
# blocked node in graph order, else an answered human node's goal (not yet recorded), with how
# many more are open. A human node whose goal is its open question shows none (the question
# does). With no open goal, an old one with its result, first match: a failed node's (or one
# that asks for changes, or a retry limit's), the one a pending retry came from, the lane's last
# one when it did not pass. Never an invented goal.
GOAL_VIEW_JQ='
    def goal_summary:
        . as $l
        | def of($state; $g; $more; $answered):
              {state: $state, node: $g.node, text: $g.text, started: $g.started, result: ($g.result // ""),
               retry: ($g.retry // 0), max: ([$l.graph[] | select(.retry.to == $g.node) | .retry.max] | if any(. == null) then 0 else (max // 0) end),
               more: $more, answered: $answered};
          ($l.graph | keys_unsorted) as $order
        | def human($n): $l.graph[$n].human != null;
          def asking($n): human($n) and any($l.questions[]?; .answer == null and .node == $n);
          [$order[] as $n | goals[] | select(.node == $n and .ended == null)] as $open
        | if ($open | length) > 0 then
              ([$open[] | select($l.nodes[.node].status | IN("running", "blocked"))]
               + [$open[] | select(human(.node) and $l.nodes[.node].status == "waiting")]
               | map(select(asking(.node) | not))) as $c
              | if ($c | length) == 0 then null
                else of("current"; $c[0]; ($c | length) - 1; human($c[0].node) and $l.nodes[$c[0].node].status == "waiting") end
          else
              # a node blocked after a failure is the retry limit: its question opened no goal
              ([$order[] as $n | $l.nodes[$n] as $s | (last_result($n) // empty)
                | select($s.status == "failed" or ($s.status == "done" and $s.result == "changes")
                    or ($s.status == "blocked" and (.result | IN("fail", "changes"))))] | newest) as $f
              | ([$order[] as $n | $l.nodes[$n].retry_from.node // empty | . as $from | $l | last_result($from) // empty] | newest) as $r
              | ([[result_goals[]] | newest | select(. != null and (.result | IN("fail", "changes", "stopped")))][0]) as $w
              | ($f // $r // $w) as $g
              | if $g == null then null else of("last"; $g; 0; false) end
          end;'

# One line of 160 characters at most.
GOAL_CLEAN_JQ='def clean: gsub("[[:cntrl:]]+"; " ") | if length > 160 then .[0:159] + "…" else . end;'

# The writer's rules. Each takes $sums, a map of path -> checksum made before the write.
GOAL_JQ="$GOAL_READ_JQ$GOAL_CLEAN_JQ"'
    def open_at($n): [goals | to_entries[] | select(.value.node == $n and .value.ended == null) | .key] | last;
    def close_at($i; $res; $ref; $x; $steps; $sums):
        .goals[$i] |= (.ended = $now | .result = $res | .ref = $ref | .ref_sum = ($sums[$ref] // "")
            | .output_sum = ($sums[.output // ""] // "") | .exit = $x | .steps = $steps);
    def close_open($n; $res; $sums):
        open_at($n) as $i | if $i == null then . else close_at($i; $res; ""; null; (.nodes[$n].steps // []); $sums) end;
    # why this goal was opened: the first true row
    def why_of($n; $why; $replacing):
        if $why != "" then $why elif .nodes[$n].retry_from != null then "retry" elif $replacing then "follow-up"
        elif any(goals[]; .node == $n and .ended != null) then "rerun" else "start" end;
    # $prev (a pending retry_from, or the goal'"'"'s own from) keeps its node when the same evidence is named
    def from_of($v; $prev; $sums):
        if $prev != null and $prev.ref == $v then {node: $prev.node, ref: $v, sum: $prev.sum}
        else {node: "", ref: $v, sum: ($sums[$v] // "")} end;
    # a new goal never takes the report of an older goal of the node
    def report_of($n; $o):
        if $o != "" then $o else (.nodes[$n].output // "") as $p
            | if $p != "" and any(goals[]; .node == $n and .output == $p) then "" else $p end end;
    # append a goal; $a: goal, why, brief, from, output, started. $dflt: the text when no goal is given
    def add_goal($n; $a; $dflt; $sums):
        .nodes[$n].retry_from as $rf
        | (if ($a.goal // "") != "" then {text: $a.goal, source: "given"}
           elif .graph[$n].agent != null and $rf != null then {text: "Fix what \($rf.node) reported", source: "retry-default"}
           else $dflt end) as $t
        | .goals = goals + [{id: (([goals[].id] | max // 0) + 1), node: $n, text: $t.text, source: $t.source, why: $a.why}
              + (if $rf != null then {after: $rf.node} else {} end)
              + {from: (if ($a.from // "") != "" then from_of($a.from; $rf; $sums) else $rf end),
                 brief: ($a.brief // ""), output: report_of($n; $a.output // ""), output_sum: "",
                 retry: (.nodes[$n].retries // 0), run: (.nodes[$n].run // ""), started: $a.started,
                 ended: null, result: "", ref: "", ref_sum: "", exit: null, steps: []}]
        | del(.nodes[$n].retry_from);
    # lane.sh node: $old is the node before the call, $a its options
    def node_goals($n; $old; $a; $dflt; $sums):
        (.nodes[$n].status) as $s
        | open_at($n) as $i
        | ($old.steps // []) as $steps
        | (if $a.exit == "" then null else ($a.exit | tonumber) end) as $x
        | if $s == "running" then
              if $i == null then add_goal($n; $a + {why: why_of($n; $a.why; false), started: $now}; $dflt; $sums)
              elif $a.goal != "" and .goals[$i].text != $a.goal then
                  why_of($n; $a.why; true) as $why
                  | close_at($i; "replaced"; ""; null; $steps; $sums)
                  | add_goal($n; $a + {why: $why, started: $now}; $dflt; $sums)
              else
                  .nodes[$n].run as $run
                  | .goals[$i] |= (.run = ($run // .run)
                      | (if $a.brief != "" then .brief = $a.brief else . end)
                      | (if $a.from != "" then .from = from_of($a.from; .from; $sums) else . end)
                      | (if $a.output != "" then .output = $a.output else . end))
              end
          else
              (if $i != null and $a.output != "" then .goals[$i].output = $a.output else . end)
              | if $s == "waiting" then
                    if $i == null then . else close_at($i; "stopped"; $a.ref; $x; $steps; $sums) end
                elif $s == "done" or $s == "failed" or $s == "skipped" then
                    (if $a.result != "" then $a.result elif $s == "failed" then "fail" elif $s == "done" then "pass" else "closed" end) as $res
                    | if $i != null then close_at($i; $res; $a.ref; $x; $steps; $sums)
                      elif $s == "skipped" then .
                      elif ($old.status | IN("done", "failed") | not) then
                          add_goal($n; $a + {goal: "", why: why_of($n; ""; false), started: null}; $dflt; $sums)
                          | close_at((goals | length) - 1; $res; $a.ref; $x; $steps; $sums)
                      else
                          # recorded again: the latest closed goal takes only what this call gives
                          ([goals[] | select(.node == $n and .ended != null)] | newest | .id) as $id
                          | .goals |= ((. // []) | map(if .id != $id then . else
                                (if $a.result != "" then .result = $a.result else . end)
                                | (if $x != null then .exit = $x else . end)
                                | (if $a.ref != "" and (.ref // "") == "" then .ref = $a.ref | .ref_sum = ($sums[$a.ref] // "") else . end) end))
                      end
                    | del(.nodes[$n].retry_from)
                else . end
          end;
    # what the retry target is told: the failed node'"'"'s last result and its evidence, else its report
    def retry_source($n):
        last_result($n) as $g
        | if ($g.ref // "") != "" then {node: $n, ref: $g.ref, sum: ($g.ref_sum // "")}
          elif ($g.output_sum // "") != "" then {node: $n, ref: $g.output, sum: $g.output_sum}
          else {node: $n, ref: "", sum: ""} end;'

# The text a goal gets when no --goal is given, from the node's entry in the lane's graph.
# It never fails: a source that looks like a secret is not shown, and it is cut to one line.
goal_default() { # lane file, node -> {text, source}
    local entry kind raw hidden source=default
    entry="$(NODE="$2" yq -o=json '.graph[strenv(NODE)]' "$1")"
    kind="$(jq -r 'if .gate != null then "gate" elif .human != null then "human" elif .pr != null then "pr" else "agent" end' <<<"$entry")"
    case "$kind" in
        gate) raw="Gate passes: $(jq -r .gate <<<"$entry")" hidden="Gate passes: (command not shown)" ;;
        human) raw="$(jq -r .human <<<"$entry")" hidden="A question (text not shown)" ;;
        pr) raw="The draft pull request holds this branch" hidden="$raw" ;;
        *) raw="$(jq -r '.brief // ""' <<<"$entry")" hidden="Do the $2 node" source=pattern
            [ -n "$raw" ] || raw="$hidden" ;;
    esac
    ! looks_secret "$raw" || raw="$hidden"
    printf '%s' "$raw" | jq -Rsc --arg s "$source" "$GOAL_CLEAN_JQ"' {text: clean, source: $s}'
}

# A map of path -> checksum for each path that is a regular file: those of the lane's goals
# and nodes, and the ones the call names.
goal_sums() { # lane file, path... -> JSON
    local file="$1" p sum out='{}'
    shift
    while IFS= read -r p; do
        { [ -n "$p" ] && [ -f "$p" ]; } || continue
        sum="$(cksum <"$p" 2>/dev/null | awk '{print $1 " " $2}')"
        [ -z "$sum" ] || out="$(jq -c --arg p "$p" --arg s "$sum" '.[$p] = $s' <<<"$out")"
    done < <(
        yq -r '(.goals // [])[] | select(.ended == null) | .output // ""' "$file" 2>/dev/null
        yq -r '(.goals // [])[] | select(.ref == "") | .output // ""' "$file" 2>/dev/null
        yq -r '.nodes[] | .output // ""' "$file" 2>/dev/null
        printf '%s\n' "$@"
    )
    printf '%s\n' "$out"
}

# An explicit goal, evidence or brief: one line, no control characters, no secret, not too long.
goal_check() { # flag name, value, maximum characters
    local n
    case "$2" in *[[:cntrl:]]*) die "$1 must be one line without control characters" 2 ;; esac
    n="$(printf '%s' "$2" | jq -Rs 'length')"
    [ "$n" -le "$3" ] || die "$1 is $n characters; at most $3" 2
    ! looks_secret "$2" || die "SECRET: that looks like a token, key or password; it is never stored" 2
}
