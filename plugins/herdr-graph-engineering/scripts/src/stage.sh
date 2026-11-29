#!/usr/bin/env bash
# src/stage.sh -- sourced by the scripts one level up; not run by itself.
# Which stage an open lane is in, from its graph and node states: planning, working, reviewing
# or merging. status.sh puts NEEDS YOU, DONE and CLOSED over it.
#   planning   a plan or planner node, and the reviews and approvals of that plan
#   reviewing  a review node, and every node of a review lane (one pull request or a stack)
#   merging    a pr node; a node named pr, merge, merge-back, rebase or conflicts; a gate after
#              a code review; a running node whose last step is a rebase, merge or conflict; and
#              a lane with nothing left to run (its merge waits or was refused)
#   working    everything else
# The current node: the first running or blocked one, else where a failed node or one that asks
# for changes sends the work (its retry target), else the first node ready to start.
# shellcheck disable=SC2016,SC2034

STAGE_JQ='
    def stage($nodes):
        . as $l | $l.graph as $g
        | ((($l.pattern // "") | IN("review", "review-stack"))
           or ((($l.pattern // "") | IN("", "custom")) and (($l.branch // "") | test("^look/pr-[0-9]+$")))) as $rl
        | def deps($n): $g[$n].needs // [];
          def isplan($n): ($n | test("^(re)?plan($|-)")) or $g[$n].agent == "planner"
              or (($g[$n].agent == "reviewer" or $g[$n].human != null) and (deps($n) | length) > 0 and all(deps($n)[]; isplan(.)));
          def isreview($n): (($g[$n].agent // "") | IN("reviewer", "pr-reviewer")) or ($g[$n].agent != null and ($n | test("(^|-)review($|-|[0-9])")));
          def before($n): deps($n)[] | ., before(.);
          def ismerge($n): $g[$n].pr != null or ($n | test("^(pr|merge|merge-back|rebase|conflicts?)($|-)"))
              or ($g[$n].gate != null and any(before($n); isreview(.) and (isplan(.) | not)));
          def of($n): if $rl then "reviewing" elif $g[$n].human != null and (deps($n) | length) > 0 then of(deps($n)[0])
              elif isplan($n) then "planning" elif ismerge($n) then "merging" elif isreview($n) then "reviewing" else "working" end;
          def over($n): ($l.nodes[$n].status // "waiting") | IN("done", "skipped");
          ([$nodes[] | select(.status == "running" or .status == "blocked") | .node][0]) as $run
        | ([$nodes[] | select(.status == "failed" or (.status == "done" and .result == "changes")) | .node
            | $g[.].retry.to // .][0]) as $back
        | ([$g | keys_unsorted[] | . as $n | select((over($n) | not) and all(deps($n)[]; over(.)))][0]) as $ready
        | ($run // $back // $ready) as $cur
        | if $cur == null or $l.status == "done" then (if $rl then "reviewing" else "merging" end)
          elif $run != null and (($l.nodes[$run].steps // []) | last | .name // "" | test("rebase|merge|conflict")) then "merging"
          else of($cur) end;'
