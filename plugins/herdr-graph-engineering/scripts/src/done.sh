#!/usr/bin/env bash
# src/done.sh -- sourced by engine.sh and merge.sh; not run by itself.
# The one evaluator of a lane's definition of done, three phases, fail closed (an unknown fact
# never passes before a merge):
#   landable   before a merge (a node marked after_merge left out): every gate passed, skipped by the user or by the gates setting; every review of the code
#              passed (merge.sh also checks that the pass holds on the head, src/owndiff.sh);
#              every "ask <n>:" extra and every before-merge custom criterion met; the lane's own
#              pull request verified OPEN, with the definition's base
#   complete   a definition that ends before the merge (pr: draft or pr: ready): landable, the
#              pull request a draft (draft) or marked ready (ready), every custom criterion met,
#              and no open question of the user's (the retry-clock advice is not one)
#              (merge.sh run --words, the user's word, changes such a definition to pr: merged)
#   settled    the lane's own pull request verified MERGED (engine.sh E.1). Nothing else: a merge
#              into another base or an unmet after-merge criterion is a follow-up note
#   after_merge_lines   the work planned after the merge (engine.sh close-on-merge waits for it)
#   finish_hold  why no path but the user's word finishes a merged or done lane now, one line, else "":
#              an after-merge criterion not met, or a node that runs again (engine.sh, dispose.sh, src/afk.sh)
# The facts come from the lane file: node states, done_extra, questions, and .facts.pr, which
# only engine.sh writes (lane.sh facts) after its identity check.
# The definition: .definition (copied at lane start by lane.sh new, src/defn.sh), else pr: merged.
# shellcheck disable=SC2016,SC2034

DONE_JQ='
    def definition: (.definition // null) as $d
        | if $d != null then $d
          else {pr: "merged", base: ""} end;
    def def_end: definition.pr // "merged";
    def def_base: definition.base // "";
    def is_gate($n): (.graph[$n].gate // "") != "";
    def is_code_review($n): ((.graph[$n].agent // "") | test("review")) and (isplan($n) | not);
    # a definition review with kind_rule "other" counts only when its kind differs from the kind of
    # the node its retry goes to (or the lane notes kind diversity off for it); a named rule only with that kind
    def kind_ok($n): (.graph[$n].kind_rule // "") as $rule | (.nodes[$n].kind // "") as $k
        | if $rule == "" then true
          elif $rule == "other" then ((.nodes[.graph[$n].retry.to // ""].kind // "") as $t | $k != "" and ($k != $t
              # preferred-agents allowed only that kind: a fresh agent of it ran the review (engine.sh)
              or any((.notes // [])[]; (.node // "") == $n and (.text | startswith("kind diversity off")))))
          else $k == $rule end;
    def node_ok($n): (.nodes[$n] // {}) as $s
        | ($s.status == "done" and (($s.result // "pass") == "pass") and kind_ok($n))
          or ($s.status == "skipped" and (($s.by // "") == "user" or (($s.by // "") == "setting" and (is_gate($n) or ($s.words // "") == "gate-policy none"))
              or ((is_gate($n) | not) and (is_code_review($n) | not))));
    def pr_fact: .facts.pr // null;
    def pr_known: pr_fact != null and (pr_fact.error // null) == null and (pr_fact.state // "") != "";
    def unmet_asks: [(.done_extra // [])[] | select(.met != true and .superseded == null) | .text | select(test("^\\s*ask\\s*#?[0-9]"; "i"))];
    def unmet_custom($before): [(.done_extra // [])[] | select(.met != true and .superseded == null and ((.dropped // false) | not))
        | select(if $before then ((.before_merge // false) or (.text | test("^\\s*ask\\s*#?[0-9]"; "i"))) else true end) | .text];
    # a definition bot (F.5): MET only through an approving review of its own Bot account, read by
    # engine.sh into .facts.bots; anything else holds the lane (UNKNOWN never passes)
    def bot_lines: (.facts.bots // {}) as $b
        | [(definition.bots // [])[] | . as $n | ($b[$n] // {verdict: "WAIT", reason: "not read yet"})
           | select(.verdict != "MET") | "bot \($n): \(.verdict) \(.reason)"];
    def landable_lines:
        . as $l
        | [ (.graph | keys_unsorted[] | . as $n | select(($l.graph[$n].after_merge // false) != true) | select(($l | node_ok($n)) | not)
             | if ($l.nodes[$n].status // "") == "done" and (($l.nodes[$n].result // "pass") == "pass") then (if ($l.nodes[$n].kind // "") == "" then "\($n): the kind it ran with is not recorded (the definition asks for \($l.graph[$n].kind_rule))"
                     else "\($n) run by the same kind (the definition asks for \($l.graph[$n].kind_rule))" end)
               else "node \($n) not passed (\(($l.nodes[$n].status // "waiting"))\(if ($l.nodes[$n].result // "") != "" then " " + $l.nodes[$n].result else "" end))" end),
            (unmet_custom(true)[] | "not met: \(.)"),
            (bot_lines[]),
            (if pr_known | not then "PR facts unknown\(if (pr_fact.error // null) != null then ": " + pr_fact.error else "" end)"
             elif pr_fact.state != "OPEN" then "the pull request is \(pr_fact.state)"
             elif def_base != "" and (pr_fact.baseRefName // "") != def_base then "the pull request goes into \(pr_fact.baseRefName), not \(def_base)"
             else empty end) ];
    def landable: (landable_lines | length) == 0;
    # before "ready before bots": every line of landable but the bots and the draft
    def pre_ready: [landable_lines[] | select(startswith("bot ") | not)] | length == 0;
    def complete_lines:
        landable_lines
        + (if def_end == "draft" and pr_known and (pr_fact.isDraft | not) then ["the pull request is not a draft"]
           elif def_end == "ready" and pr_known and (pr_fact.isDraft != false) then ["the pull request is not marked ready"]
           else [] end)
        + [unmet_custom(false)[] | "not met: \(.)"]
        + [open_user_qs[] | "open question \(.id): \(.text)"];
    def complete: (def_end == "draft" or def_end == "ready") and (complete_lines | length) == 0;
    # a merged own PR that new work re-opened (rework_open, src/state.sh) settles nothing: its
    # merge is history until the new own PR merges
    def settled: pr_known and pr_fact.state == "MERGED" and (rework_open | not);
    # the after-merge criteria not met (lane.sh done-extra --after-merge): {n, text}, n for --met
    def after_merge_open: [(.done_extra // []) | to_entries[] | select(.value.after_merge == true and .value.met != true
        and .value.superseded == null and ((.value.dropped // false) | not)) | {n: (.key + 1), text: (.value.text | gsub("[\r\n]+"; " "))}];
    # the work planned after the merge (close-on-merge waits while there is any): a node marked
    # after_merge that is not done, an unmet after-merge criterion, a queued follow-up lane
    def after_merge_lines: . as $l
        | [ (.graph | to_entries[] | select(.value.after_merge == true) | .key
             | select((($l.nodes[.].status // "waiting") | IN("done", "skipped")) | not) | "node \(.)"),
            (after_merge_open[] | .text),
            (.follow_up // "" | select(. != "") | "follow-up lane \(.)") ];
    # a node that runs and is not placed after the merge by the pattern, or ""
    def rerun_node: . as $l | [(.graph // {}) | keys_unsorted[] | select(($l.graph[.].after_merge // false) != true)
        | select(($l.nodes[.].status // "") | IN("running", "starting", "blocked"))][0] // "";
    # the user who marked the lane done (user_done) decided about its entries too. A follow-up lane
    # holds close-on-merge only: its work is in the other lane
    def entry_hold: if (.user_done // "") != "" then [] else after_merge_open end;
    # an old running node of a lane the user marked done holds nothing; one started after that does (run_after_done)
    def finish_hold: entry_hold as $e
        | (if (.user_done // "") != "" and (.run_after_done // null) == null then "" else rerun_node end) as $n
        | if ($e | length) > 0 then "planned after the merge: \([$e[].text] | join("; ")); next: do it, then lane.sh done-extra --lane \(.lane // "L") \([$e[] | "--met \(.n)"] | join(", then "))"
          elif $n != "" then "node \($n) runs; next: it ends"
          else "" end;'
