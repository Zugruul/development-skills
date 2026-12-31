#!/usr/bin/env bash
# src/state.sh -- sourced by the scripts one level up; not run by itself.
# The lane states and the one transition table. engine.sh decides a move; lane.sh transition
# checks it against this table and writes it. No other code writes .state.
#   States: queued, planning, working, reviewing, landable, merged, done, closed, monitoring.
#   monitoring: the open state of a monitor lane (pattern monitor or ingest), its only one. A monitor lane
#           moves only between monitoring, done and closed: never planning to merged, never merged.
#   paused: a stored user order (engine.sh pause|resume), not a state.
#   needs:  derived, never stored: true while a question of the user's is open.
#   shown:  closed > done > merged > needs > paused > state (a done lane whose open pull request waits for
#           the user's merge, merge_asked: needs); a monitor lane: closed > needs > done >
#           paused > monitoring (an open user request shows under NEEDS YOU, also when it is done).
# shellcheck disable=SC2016,SC2034

# the conflict mark of a pull request (PR_CONFLICT_JQ)
# shellcheck source-path=SCRIPTDIR source=prconflict.sh
. "${BASH_SOURCE[0]%/*}/prconflict.sh"
LANE_STATES="queued planning working reviewing landable merged done closed monitoring"

# HISTORY_JQ: what a line of the lane history is. An event is found by the start of the line, as its writer
# writes it, never by a word in it: a "note: ..." line is free text and can hold the words of any event.
#   is_retry        lane.sh retry sent work back: "<time> <node> failed|asked for changes, retry <to> <k>[/<max>]"
#   is_advice       a note of the retry clock (engine.sh stuck)
#   repeats_advice  an advice note that holds the text of another one (an older release wrote one at each
#                   tick): the readers that show the history or the notes leave it out; the file keeps it
HISTORY_JQ='def is_retry: type == "string" and test("^\\S+ [^ :]+ (failed|asked for changes), retry \\S+ [0-9]+(/[0-9]+)?$");
def is_advice: type == "string" and test("^\\S+ note: advice: retried [0-9]+ times ");
def repeats_advice: type == "string" and test("^\\S+ note: advice: retried [0-9]+ times in [^:]*: note: advice: ");'

# STATE_JQ defines, for a lane file as `.`:
#   isplan($n)       a plan or planner node, and the reviews and approvals of only that plan
#   isreview($n)     a review node
#   plan_approval_node($n)  a human node that needs a plan node, directly or not
#   report_lane      a lane whose definition ends with a report or a posted review
#   finished         every node done or skipped
#   conflicting      the lane's own open pull request conflicts with its base: never landable
#   monitor_lane     a lane of pattern monitor or ingest: its open state is monitoring (an ingest lane
#                    runs no agent; ingest.sh tick does its step, references/ingest.md)
#   ingest_lane      a lane of pattern ingest
#   node_state       the state the node facts prove: planning, working, reviewing, landable or done
#                    (a monitor lane: monitoring or done)
#   allowed($a; $b)  the table (plan table D): may a lane move from $a to $b
#   stop_done        a monitor lane the user stopped (.stop) whose final report is recorded: the
#                    engine moves it to done; it reads no questions (open ones stay open)
#   monitor_done     a monitor lane whose final report passed: stop_done, or its report check met
#                    with nothing of the definition unmet; it reads no questions either
#   open_user_qs     the open questions of the user's (the retry-clock advice, cleanup and
#                    merged-early questions hold nothing)
#   needs            open_user_qs is not empty
#   report_evidence  a report lane passed with its report file, or posted its reviews (or the user said no)
#   report_done      a report lane whose check is met: the engine moves it to done
#   shown            the state a reader shows
#   gates_off($n)    node $n is a gate the engine skipped by the gates setting ("gates off"): it counts
#                    as passed (done, result pass) for the nodes that need it, as merge.sh counts it
STATE_JQ="$HISTORY_JQ$PR_CONFLICT_JQ"'
    def deps($n): .graph[$n].needs // [];
    def gates_off($n): (.graph[$n].gate // null) != null and .nodes[$n].status == "skipped"
        and (.nodes[$n].by // "") == "setting" and (.nodes[$n].words // "gates off") == "gates off";
    def isplan($n): . as $l | ($n | test("^(re)?plan($|-)")) or ($l.graph[$n].agent | IN("planner", "task-surveyor"))
        or (($l.graph[$n].agent == "reviewer" or $l.graph[$n].human != null)
            and ($l | deps($n) | length) > 0 and all($l | deps($n)[]; . as $d | $l | isplan($d)));
    def isreview($n): ((.graph[$n].agent // "") | IN("reviewer", "pr-reviewer"))
        or (.graph[$n].agent != null and ($n | test("(^|-)review($|-|[0-9])")));
    def review_lane: ((.pattern // "") | IN("review", "review-stack"))
        or (((.pattern // "") | IN("", "custom")) and ((.branch // "") | test("^look/pr-[0-9]+$")));
    # adopt: an already finished agent, its work node the evidence (closing.md, "Adopting an agent")
    def report_lane: review_lane or any((.done // [])[]; . == "report" or . == "posted-review")
        or (.pattern // "") == "adopt";
    # a post step (references/reviews.md, "Review rounds of a lane"): a poster node that needs a
    # reviewer node directly posts each round of that review to the open pull request of the lane.
    # post_of: the review it posts, or null. post_holds($r): a round of $r that must be posted
    # before anything goes on (its retry included): $r done with pass or changes, a post step of
    # it not over, the pull request of the lane open, and $r no plan review. HUMAN_JQ post_step is the
    # same test on a graph alone.
    def post_of($p): . as $l | if ($l.graph[$p].agent // "") == "poster"
        then [($l.graph[$p].needs // [])[] | select(($l.graph[.].agent // "") == "reviewer")][0] else null end;
    def lane_pr: .pr // .facts.pr.url // "";
    def pr_open: lane_pr != "" and ((.facts.pr.state // "OPEN") == "OPEN");
    # the pull requests of the lane still open ("#N" each): its pr: and every attached one, OPEN in the
    # facts (.facts.pr, .facts.mentioned); a draft counts, a merged or closed one does not
    def open_prs: ([(.pr // empty), (.attached_prs // [])[]] | map(ascii_downcase)) as $mine
        | [(.facts.pr // {} | select((.error // null) == null)), (.facts.mentioned // [])[]]
        | map(select(.state == "OPEN" and ((.url // "" | ascii_downcase) as $u | $mine | index($u)) != null))
        | unique_by(.url | ascii_downcase) | map("#\(.number)");
    def round_done($r): (.nodes[$r].status // "") == "done" and ((.nodes[$r].result // "") | IN("", "pass", "changes"));
    def post_holds($r): . as $l | round_done($r) and pr_open and (isplan($r) | not)
        and any(.graph | keys_unsorted[]; . as $p | ($l | post_of($p)) == $r
            and (($l.nodes[$p].status // "waiting") | IN("waiting", "starting", "running", "blocked")));
    # the nodes a node needs, and the nodes that need it, each at any depth
    def upstream($n): . as $l | ($l.graph[$n].needs // []) as $d | ($d + ([$d[] | . as $x | $l | upstream($x)] | add // [])) | unique;
    def downstream($s): . as $l | ([$s] + ([$l.graph | to_entries[] | select((.value.needs // []) | index($s)) | .key] | map(. as $x | $l | downstream($x)) | add // [])) | unique;
    # plan_approval_node($n): a human node that needs a plan node (isplan), directly or not: where
    # lane.sh ask --purpose plan-approval may record the approval question. Not isplan of a human
    # node, which asks that every direct need be a plan node: one plan need is enough here.
    def plan_approval_node($n): . as $l | ($l.graph[$n].human // null) != null
        and any(upstream($n)[]; . as $u | $l | isplan($u));
    # held_reviews: the reviews whose round waits for its post (post_holds). post_blocked($n): $n comes
    # after such a review and is not its post step, so it waits (a gate, a human node, a pr node,
    # any custom node). retry_held($k): the held review a retry of $k would reset (its retry target
    # or a node after it), or null: that retry waits for the post too.
    def held_reviews: . as $l | [.graph | keys_unsorted[] | select(. as $r | $l | post_holds($r))];
    def post_blocked($n): . as $l | post_of($n) as $own | ($l | upstream($n)) as $up
        | any(held_reviews[]; . as $r | $r != $own and ($up | index($r)) != null);
    def retry_held($k): . as $l | (.graph[$k].retry.to // "") as $to
        | if $to == "" then null else ($l | downstream($to)) as $down | [held_reviews[] | select(. as $r | $down | index($r))][0] end;
    # the post step of a review, or null
    def post_step_of($r): . as $l | [.graph | keys_unsorted[] | select(. as $p | $l | post_of($p) == $r)][0];
    # the review round of $r, as engine.sh retry_changes counts it: 1 + the changes verdicts it sent
    # back to its retry target (the history lines "<r> asked for changes, retry <to> ..." of lane.sh
    # retry). A gate failure that retried the same target and a re-run after a moved head add none.
    # A post step reads it before the own line of its round: post_holds keeps the retry until the post.
    def changes_rounds($r): (.graph[$r].retry.to // "") as $t
        | if $t == "" then 0 else [(.history // [])[] | select(is_retry and contains(" \($r) asked for changes, retry \($t) "))] | length end;
    def review_round($r): changes_rounds($r) + 1;
    # each run of a review as its own round: its runs, at least one more than the retries of its retry
    # target. Only for the once-per-round AFK record of a post (engine.sh afk_post_decided), where a
    # re-run after a moved head is a new post; the briefs and the round limit use review_round.
    def round_of($r): [(.nodes[$r].runs // 0), ((.nodes[.graph[$r].retry.to // "-"].retries // 0) + 1)] | max;
    def over($n): (.nodes[$n].status // "waiting") | IN("done", "skipped");
    # a node marked after_merge waits for the merge: before it, it is no current node and no pass
    def later($n): (.graph[$n].after_merge // false) == true and ((.state // "") | IN("merged", "done", "closed") | not);
    # the own open pull request of the lane conflicts with its base (GitHub facts read without error):
    # never landable while it holds
    def conflicting: (.facts.pr.state // "") == "OPEN" and (.facts.pr.mergeable // "") == "CONFLICTING" and (.facts.pr.error // "") == "";
    def finished: . as $l | all(.graph | keys_unsorted[]; . as $n | $l | over($n));
    def passed: all(.nodes[]; .status == "skipped" or (.status == "done" and ((.result // "") | IN("", "pass"))));
    # the current node: the first running or blocked one, else where a failed node or one that
    # asks for changes sends the work, else the first node ready to start
    def current:
        . as $l | (.graph | keys_unsorted) as $order
        | ([$order[] | select(($l.nodes[.].status // "") | IN("running", "starting", "blocked"))][0]) as $run
        | ([$order[] | select(($l.nodes[.].status // "") == "failed"
              or (($l.nodes[.].status // "") == "done" and $l.nodes[.].result == "changes")
              or (($l.nodes[.].status // "") == "done" and $l.nodes[.].result == "fail" and $l.graph[.].agent != null))
            | select(. as $k | $l | retry_held($k) == null)
            | ($l.graph[.].retry.to // .)][0]) as $back
        | ([$order[] | . as $n | select(($l | over($n) | not) and ($l | later($n) | not) and all($l | deps($n)[]; . as $d | $l | over($d)))][0]) as $ready
        | $run // $back // $ready;
    def stage_of($n): . as $l
        | if ($l.graph[$n].human != null) and (($l | deps($n)) | length) > 0 then $l | stage_of(deps($n)[0])
          elif isplan($n) then "planning" elif review_lane or isreview($n) then "reviewing" else "working" end;
    def monitor_lane: (.pattern // "") | IN("monitor", "ingest");
    def ingest_lane: (.pattern // "") == "ingest";
    # re-opened work (references/rework.md): the engine records .facts.rework {pr, at, node} when new
    # work starts after the own pull request merged or closed. rework_open: that old PR is still the
    # own PR of the lane (no new own PR yet); pr_replaced: a new own PR, not merged, after a settled merge;
    # reworked: either, so the old merge drives nothing
    def rework_open: ((.facts.rework.pr // "") | ascii_downcase) as $w
        | $w != "" and ((.facts.pr.url // "") | ascii_downcase) == $w;
    def pr_replaced: (.settled.pr // null) != null and (.facts.pr.number // null) != null
        and (.facts.pr.error // null) == null and .facts.pr.number != .settled.pr and (.facts.pr.state // "") != "MERGED";
    def reworked: rework_open or pr_replaced;
    # the state of re-opened work while no new own PR exists: the running node, else the node of the
    # follow-up round ($fu, from the view entry), else working (it waits for its new PR; a node only ready shows nothing);
    # a node the pattern places after the merge (after_merge) is never the new work
    def rework_state($fu): . as $l
        | ([.graph | keys_unsorted[] | select(($l.graph[.].after_merge // false) != true)
            | select(($l.nodes[.].status // "") | IN("running", "starting", "blocked"))][0]
          // ([($fu // [])[] | select(($l.graph[.].after_merge // false) != true)][0])) as $c
        | if $c != null then stage_of($c) else "working" end;
    def node_state:
        current as $cur
        | if monitor_lane then (if $cur != null then "monitoring" else "done" end)
          elif $cur != null then stage_of($cur)
          elif report_lane then "done"
          else "landable" end;
    # a lane the engine made done (close-on-merge, auto-done) under a definition that ends at the merge
    # while one of its pull requests is still open: not done, the engine moves it back. Never a lane
    # the user made done (engine.sh done) or restored, a report lane or a monitor lane
    def reopen_done: (.state // "") == "done" and ((.definition.pr // "merged") == "merged")
        and (.user_done // "") == "" and (.restored // null) == null
        and (report_lane | not) and (monitor_lane | not) and (open_prs | length) > 0;
    # a node of a done lane ran again (.run_after_done, lane.sh node and retry): the lane is open again,
    # its state follows its nodes, with no pull request needed. After a merged or closed one it is
    # re-opened work (engine.sh rework_mark)
    def own_pr_open: (.facts.pr.state // "") == "OPEN" and (.facts.pr.error // null) == null;
    def reopen_run: . as $l | (.state // "") == "done" and (.run_after_done // null) != null
        and (monitor_lane | not) and any(.graph | keys_unsorted[]; ($l.graph[.].after_merge // false) != true
            and (($l.nodes[.].status // "waiting") | IN("done", "skipped") | not));
    # new_items: the done items that open a done lane again: unmet, and added after the lane became done.
    # Once it is open, the ones lane.sh transition marked (.reopened) hold it in working until they are
    # met. Work planned after the merge (after_merge) opens nothing: it holds the lane where it is, so
    # that nothing closes it (finish_hold, src/done.sh)
    def new_items: (.state // "") as $s | (.state_since // "") as $since
        | if monitor_lane then [] else [(.done_extra // [])[]
            | select(.met != true and .superseded == null and ((.dropped // false) | not))
            | select(.after_merge != true)
            | select(if $s == "done" then $since != "" and (.at // "") > $since else .reopened == true end) | .text] end;
    def reopen_items: (.state // "") == "done" and (new_items | length) > 0;
    # the open question of a done lane whose own pull request is open: merge it, or keep it
    def merge_asked: any((.questions // [])[]; .kind == "merge" and .answer == null);
    # an open question that only the user can settle, asked on a lane that was done already (never a quiet kind of the engine)
    def person_asked: [(.questions // [])[] | select(.answer == null and (.person // "") != "" and ((.kind // "") | IN("close", "merge", "cleanup", "merged-early", "advice", "hold-release") | not))][0] // null;
    # queued -> the first state only through engine.sh start_queued (its start condition held)
    # plan table D. done -> closed only through engine.sh close (lane.sh transition --closed, the
    # file in closed/), or back to an open state for new work: an open pull request (reopen_done), a
    # node that runs again (reopen_run), a new unmet done item (reopen_items); closed -> a state only
    # through a restore (.restored)
    # a monitor lane: queued -> monitoring; an old lane (planning to merged) -> monitoring once;
    # monitoring -> done; queued or an old lane -> done only by the user (user_done, engine.sh done);
    # closed -> monitoring through a restore. done -> monitoring is no move of
    # this table: only lane.sh restart makes it, under the lane lock, as only a restore leaves closed
    def allowed($a; $b): . as $l
        | if monitor_lane then
              (if $b == "monitoring" then
                   ($a | IN("queued", "planning", "working", "reviewing", "landable", "merged"))
                   or ($a == "closed" and ($l.restored // null) != null)
               elif $b == "done" then $a == "monitoring"
                   # engine.sh done: the user ends a queued or an old (planning to merged) monitor lane
                   or (($l.user_done // "") != "" and ($a | IN("queued", "planning", "working", "reviewing", "landable", "merged")))
               else false end)
          elif $a == "closed" then
              (if $l.restored == "done" then $b == "done"
               elif $l.restored == "open" then ($b | IN("planning", "working", "reviewing", "landable"))
               else false end)
          else
              ({queued:    ["planning", "working", "reviewing"],
               planning:  ["working", "merged"],
                working:   ["reviewing", "landable", "merged", "done"],
                reviewing: ["working", "landable", "merged", "done"],
                landable:  ["working", "merged", "done"],
                merged:    ["done"]}[$a] // []) | index($b) != null
                or ($a == "planning" and $b == "done" and ($l | report_lane))
                # re-opened work: from any open state to the state of the new work
                or (($l | reworked) and ($a | IN("planning", "working", "reviewing", "landable", "merged"))
                    and ($b | IN("planning", "working", "reviewing", "landable")))
                # done with an open pull request, a node that runs again or a new done item: back to its state
                or ($a == "done" and ($l | reopen_done or reopen_run or reopen_items) and ($b | IN("planning", "working", "reviewing", "landable", "merged")))
                # engine.sh done: the user marked the lane done (user_done), from any open state
                or ($b == "done" and ($l.user_done // "") != "" and ($a | IN("queued", "planning", "working", "reviewing", "landable", "merged")))
          end;
    # the one rule of a question that waits for the user (view.json questions[].waits, the panel,
    # the NEEDS YOU section): open, not decided by AFK ($afk: ids), not a quiet kind (cleanup,
    # merged-early, advice, close), not a cleanup question written before kinds existed
    def waits_for_user($afk): .answer == null and (IN(.id; $afk[]) | not)
        and ((.kind // "") | IN("cleanup", "merged-early", "advice", "close") | not)
        and (.kind != null or ((.text // "") | startswith("Cleanup ") | not));
    def open_user_qs: [(.questions // [])[] | select(waits_for_user([]))];
    def needs: (open_user_qs | length) > 0;
    # the evidence of a report lane: every agent node passed (or was skipped); a posted-review lane:
    # each post node passed with the posted review as its ref, or was skipped (the user said no at
    # approve); else (report): the last agent node holds the report file as its ref
    def report_evidence: . as $l
        | [.graph | keys_unsorted[] | select($l.graph[.].agent != null)] as $agents
        | ($agents | map(select($l.graph[.].agent != "poster"))) as $work
        | all($work[]; ($l.nodes[.].status // "") == "skipped"
              or (($l.nodes[.].status // "") == "done" and ($l.nodes[.].result // "") == "pass"))
          and (if review_lane or any((.done // [])[]; . == "posted-review") then
                  all($agents[] | select($l.graph[.].agent == "poster"); ($l.nodes[.].status // "") == "skipped"
                      or (($l.nodes[.].status // "") == "done" and ($l.nodes[.].result // "") == "pass" and ($l.nodes[.].ref // "") != ""))
               else ($work | length) > 0 and ($l.nodes[$work[-1]].ref // "") != "" end);
    # the finished agent node of a report lane whose missing report file (its ref) alone fails
    # report_evidence, or ""
    def report_missing: . as $l
        | ([.graph | keys_unsorted[] | select($l.graph[.].agent != null and $l.graph[.].agent != "poster")] | last // "") as $n
        | if $n != "" and report_lane and current == null and (report_evidence | not) and (.nodes[$n].ref = "x" | report_evidence)
          then $n else "" end;
    # the report or posted-review check of the definition of done: every node over, its evidence,
    # nothing of the user open (a question of theirs, an unmet extra criterion)
    def report_done: report_lane and current == null and (needs | not) and report_evidence
        and ([(.done_extra // [])[] | select(.met != true and .superseded == null and ((.dropped // false) | not))] | length) == 0;
    def stop_done: monitor_lane and (.stop // null) != null and current == null and report_evidence;
    # a monitor lane whose final report passed (every until met, or a stop): done. Like stop_done it
    # reads no questions: an open finding stays open and shows the lane under NEEDS YOU
    def monitor_done: stop_done or (monitor_lane and current == null and report_evidence
        and ([(.done_extra // [])[] | select(.met != true and .superseded == null and ((.dropped // false) | not))] | length) == 0);
    # starts: the lane has left QUEUED and none of its nodes ran yet. start_late: its start did not end in time:
    # {why, run: the command that repairs it} (src/lanestart.sh start_late_step), or null. It then shows under NEEDS YOU
    def starts: .lane_start != null and ((.state // "") | IN("planning", "working", "reviewing", "monitoring")) and (.paused // null) == null
        and all((.nodes // {})[]; (.status // "waiting") | IN("waiting", "starting"));
    def start_late: if starts then .lane_start.late // null else null end;
    def start_late_text: start_late | if . == null then "" else "The start of this lane did not end in 3 min: \(.why). Run: \(.run)" end;
    def shown: (.state // "working") as $s
        | if monitor_lane then
              (if $s == "closed" then $s elif needs or start_late != null then "needs" elif $s == "done" then $s
               elif (.paused // null) != null then "paused" else $s end)
          elif $s == "done" and (merge_asked or person_asked != null) then "needs"
          elif $s == "closed" or $s == "done" or $s == "merged" then $s
          elif (.paused // null) != null then
              (if any((.questions // [])[]; .kind == "hold-release" and .answer == null) then "needs" else "paused" end)
          elif needs or start_late != null then "needs" else $s end;'

# WHY_JQ defines, after STATE_JQ, DONE_JQ and START_TEXT_JQ, for a lane file as `.`:
#   why_text($section; $am)  the one line engine.sh why prints (without its tick lock line) and
#                    view.json carries as "why": $section the shown state, $am the lane's
#                    auto-merge toggle (toggle_state automerge: "on (lane)", "off", ...)
#   next_step_of($section; $am; $waits; $queue; $ci_ignored)  the first unmet step on the way to MERGED, as
#                    {station, kind, waits_for}: kind "node", a node of the graph, or kind "post", a step
#                    after the pull request (pr, ci, reviews, ready, queue, bump, merge, done; CI from the
#                    commit's rollup state, checkState); null for a done or closed
#                    lane. $ci_ignored: a check that did not pass does not count (src/ci.sh ci_ignored), so the
#                    step ci is passed over; without this argument it counts. $waits: the merge check's reason (view.json waiting_merge); $queue: the
#                    lane's place {pos, of} in its merge queue, or null
WHY_JQ='
    # never_text: why the start condition of a queued lane can never hold (.queue.never, engine.sh start_never)
    def never_text: if (.queue.never // "") != "" then ": never, \(.queue.never)" else "" end;
    def why_text($section; $am):
        "\(.lane): \($section) since \(.state_since // "?"); \(.state_reason // "")"
        + (if (.facts.pr.error // null) != null then "; PR facts unknown: \(.facts.pr.error)" else "" end)
        + (if .state == "landable" or .state == "working" or .state == "reviewing" then
              # a report lane has no pull request of its own: no PR line
              (report_lane) as $rl | (landable_lines | if $rl then map(select((startswith("PR facts unknown") or startswith("the pull request ")) | not)) else . end) as $u | if ($u | length) > 0 then "; before the merge: \($u | join(", "))" else "" end else "" end)
        + (if (def_end | IN("ready", "merged")) and pre_ready and (.facts.pr.isDraft // false) and (.definition_from // "") == "team" and ($am | startswith("on") | not)
           then "; mark ready: waits for the user" else "" end)
        + (if .state == "queued" then "; \(.queue.after // "" | start_text)\(never_text)" + (if (.queue.error // "") != "" then "; its start failed: \(.queue.error)" else "" end) else "" end)
        + (start_late | if . != null then "; its start is late: \(.why); run: \(.run)" else "" end)
        + (if (.paused // null) != null then "; paused: \(.paused.text)" else "" end)
        # an agent starts: its node runs only once the brief was sent (engine.sh start_node). A live claim is a
        # start that runs now (starts_live_json takes the dead ones out); engine.sh why adds for how long
        + ([.nodes | to_entries[] | select(.value.status == "starting") | "\(.key) starting: \(if .value.claim != null then "its start runs; " else "" end)waits for its brief"] | if length > 0 then "; " + join("; ") else "" end)
        + ([.nodes | to_entries[] | select(.value.status == "waiting" and (.value.wait // "") != "") | "\(.key) waits: \(.value.wait)"] | if length > 0 then "; " + join("; ") else "" end)
        + (if needs then "; needs you: \([open_user_qs[] | .text] | join(" | "))" else "" end);
    # what node $n waits for, in a few words
    def node_waits($n): . as $l | ($l.nodes[$n] // {}) as $s | ($s.status // "waiting") as $st
        | [($l.data_requests // [])[] | select(.node == $n and (.state // "" | IN("asked", "allowed", "starting", "fetching", "written")))] as $dr
        | if ($dr | length) > 0 and ($st | IN("running", "blocked")) then "waits for data \($dr | map(.id) | join(", "))"
          elif $st == "running" then "runs" elif $st == "blocked" then "blocked: waits for you"
          elif $st == "starting" then "waits for its brief"
          elif $st == "failed" then "failed: a retry or your answer"
          elif $st == "done" and ($s.result // "") == "changes" then "asked for changes: a retry"
          elif $st == "done" then "passed with \($s.result // "done"): the definition asks for a pass"
          elif ($s.wait // "") != "" then $s.wait
          elif ($l.graph[$n].human // null) != null then "you"
          else [($l.graph[$n].needs // [])[] | select(. as $d | $l | node_ok($d) | not)]
               | if length > 0 then "needs: \(join(", "))" else "its start" end end;
    def check_failed: (.conclusion // "" | IN("FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE"))
        or (.state // "" | IN("FAILURE", "ERROR"));
    def check_passed: (.conclusion // "" | IN("SUCCESS", "NEUTRAL", "SKIPPED")) or (.state // "") == "SUCCESS";
    def next_step_of($section; $am; $waits; $queue; $ci_ignored): . as $l
        | if $section == "closed" then null
          elif .state == "done" and own_pr_open then {station: "merge", waits_for: "your merge: merge it, or keep it open"}
          elif $section == "done" then null
          elif ($section == "merged" or (.facts.pr.state // "") == "MERGED") and (rework_open | not) then {station: "done", waits_for: (if (entry_hold | length) > 0 then "after the merge: \([entry_hold[].text] | join("; "))" else "the engine releases its agents" end)}
          else
            ([.graph | keys_unsorted[] | select(($l.graph[.].after_merge // false) != true) | select(. as $k | $l | node_ok($k) | not)][0]) as $n
            | (if $ci_ignored then [] else [(.facts.pr.checks // []) | if type == "array" then .[] else empty end] end) as $cs
            | (if $ci_ignored then "" else .facts.pr.checkState // "" end) as $rs
            | if .state == "queued" then {station: ($n // "pr"), kind: (if $n != null then "node" else "post" end), waits_for: ((.queue.after // "user" | start_text) + never_text)}
              elif $n != null then {station: $n, kind: "node", waits_for: node_waits($n)}
              elif (new_items | length) > 0 then {station: "done", waits_for: "not met: \(new_items | join(", "))"}
              elif report_lane then {station: "done", waits_for: "the definition of done (a report lane has no pull request)"}
              elif rework_open then {station: "pr", waits_for: "a new pull request of the re-opened work (PR \(.facts.pr.number // "?") is \((.facts.pr.state // "") | ascii_downcase))"}
              elif lane_pr == "" then {station: "pr", waits_for: "a pull request of the lane (lane.sh set --key pr)"}
              elif (.facts.pr.error // null) != null or (.facts.pr.state // "") == "" then {station: "pr", waits_for: "PR facts unknown: \(.facts.pr.error // "not read yet")"}
              elif (.facts.pr.state // "") != "OPEN" then {station: "pr", waits_for: "the pull request is \(.facts.pr.state)"}
              # the commit rollup decides; without one (an old cache) the checks read decide only when
              # they are all of them (the query reads the first 100)
              elif ($rs | IN("FAILURE", "ERROR")) then
                  {station: "ci", waits_for: (([$cs[] | select(check_failed)] | length) as $f | if $f > 0 then "\($f) failed" else "failed (a check past the ones read)" end)}
              elif ($rs | IN("PENDING", "EXPECTED")) then
                  {station: "ci", waits_for: (([$cs[] | select((check_passed or check_failed) | not)] | length) as $r | if $r > 0 then "\($r) running" else "running" end)}
              elif $rs == "" and any($cs[]; check_passed | not) then
                  {station: "ci", waits_for: (([$cs[] | select(check_failed)] | length) as $f | ([$cs[] | select((check_passed or check_failed) | not)] | length) as $r
                      | [(if $f > 0 then "\($f) failed" else empty end), (if $r > 0 then "\($r) running" else empty end)] | join(", "))}
              # no rollup and no total (an incomplete cache): the checks read do not prove the whole set
              elif $rs == "" and ($cs | length) > 0 and ((.facts.pr.checksTotal // null) == null or .facts.pr.checksTotal > ($cs | length)) then
                  {station: "ci", waits_for: (if (.facts.pr.checksTotal // null) == null then "CI state unknown: \($cs | length) checks read, no total and no rollup state"
                      else "CI state unknown: \($cs | length) of \(.facts.pr.checksTotal) checks read, no rollup state" end)}
              elif (.facts.pr.reviewDecision // "") == "CHANGES_REQUESTED" then {station: "reviews", waits_for: "changes requested"}
              elif (.facts.pr.reviewDecision // "") == "REVIEW_REQUIRED" then {station: "reviews", waits_for: "a required review"}
              elif (.facts.pr.isDraft // false) and (def_end | IN("ready", "merged")) then
                  {station: "ready", waits_for: (if (.definition_from // "") == "team" and ($am | startswith("on") | not) then "you: mark it ready" else "the engine marks it ready" end)}
              elif def_end | IN("draft", "ready") then {station: "done", waits_for: "the definition ends at the pull request (\(def_end))"}
              elif ($waits | test("the version is not set|version bump")) then {station: "bump", waits_for: $waits}
              elif $queue != null and ($queue.pos // 1) > 1 then {station: "queue", waits_for: "place \($queue.pos)/\($queue.of)"}
              elif ($am | startswith("on") | not) then {station: "merge", waits_for: "you: auto-merge is off"}
              else {station: "merge", waits_for: (if $waits != "" then $waits else "the merge check" end)} end end
          # kind: a node of the graph or a step after the pull request (a node may be named pr)
          | if . == null then null else {station, kind: (.kind // "post"), waits_for} end;
    def next_step_of($section; $am; $waits; $queue): next_step_of($section; $am; $waits; $queue; false);'

# starts_live_json: a JSON array of lanes (stdin) without the claims of the starting nodes whose process is
# gone, so a front end says "its start runs" only of a start that runs (lane.sh claim: pid, ident)
starts_live_json() {
    local j l n pid id dead=""
    j="$(cat)"
    case "$j" in *'"starting"'*)
        while IFS=$'\x1f' read -r l n pid id; do
            [ -z "$n" ] || pid_is "$pid" "$id" || dead="$dead$l $n"$'\n'
        done < <(jq -r '.[]? | .lane as $l | (.nodes // {}) | to_entries[] | select(.value.status == "starting" and .value.claim != null)
            | [$l, .key, (.value.claim.pid // 0 | tostring), (.value.claim.ident // "")] | join("\u001f")' 2>/dev/null <<<"$j") ;;
    esac
    if [ -z "$dead" ]; then printf '%s\n' "$j"; return 0; fi
    jq -c --arg dead "$dead" '($dead | split("\n")) as $d | map(.lane as $l | .nodes |= with_entries(if ("\($l) \(.key)" | IN($d[])) and .value.status == "starting" then .value |= del(.claim) else . end))' <<<"$j"
}
