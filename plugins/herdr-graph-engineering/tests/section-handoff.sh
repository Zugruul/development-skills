#!/usr/bin/env bash
# section-handoff.sh -- sourced by run-tests.sh; do not run standalone.
# A finished node always leads on, and the engine never stops for a lane:
# - a gate of "true" passes at once and the next node starts in the same tick;
# - every agent node's RESULT is recorded when its report exists (review pass, changes, an
#   implementer's fail, an after-merge assert): pass leads on, changes goes back to the kept worker
#   with the findings in its brief (the same agent, no new start), each record raises one event;
# - report.sh records a node at once, also while its agent still works, and wakes the orchestrator;
# - every DO line raises one orchestrator event, kept once while it repeats, dropped once it stops;
# - an agent with the node's name that the lane does not own is adopted (its cwd is the lane
#   checkout, its kind the node's) or disposed of and replaced;
# - one lane's slow step is stopped at the lane budget, and the other lanes go on in the same tick.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

H_TMP="$(mktemp -d)"
H_REPO="$H_TMP/repo"
git init -q -b main "$H_REPO" && git -C "$H_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
H_DIR="$H_REPO/.git/herdr-graph"
H_BIN="$H_TMP/bin" && mkdir -p "$H_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$H_BIN/$k"; chmod +x "$H_BIN/$k"; done
hs() { local s="$1"; shift; (cd "$H_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$H_TMP/config" PATH="$FIX/stub-herdr:$H_BIN:$PATH" HERDR_STUB_DIR="$H_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_ENV=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
# the engine's own write: no tick runs before the test's own
hw() { (cd "$H_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$H_REPO" >/dev/null 2>&1); }
hl() { yq -r "$2" "$H_DIR/$1.yaml"; }
hagent() { # name status: set a stub agent's status
    jq -c --arg a "$1" --arg s "$2" '.agents[$a].agent_status = $s | .agents[$a].state_change_seq += 1' "$H_TMP/state.json" >"$H_TMP/s.json" && mv "$H_TMP/s.json" "$H_TMP/state.json"
}
hlane() { # lane pattern [gate]: a lane of the orchestrator graph whose checkout the engine owns
    hs lane new --repo "$H_REPO" --lane "$1" --pattern "$2" --words "a hotfix" --idea "build the $1 thing" --gate "${3:-true}" --branch "feat/$1" --owner graph >/dev/null
    mkdir -p "$H_TMP/co-$1"
    hw own --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$H_TMP/co-$1"
}
hreport() { # lane node text: the node's report file
    mkdir -p "$H_DIR/reports"
    printf '# %s\n' "$3" >"$H_DIR/reports/$1-$2-r.md"
    printf '%s\n' "$H_DIR/reports/$1-$2-r.md"
}
printf '{"agents": {"graph": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working", "cwd": "/o"}}}' >"$H_TMP/state.json"
hs session set --key pane --value w1:p1 >/dev/null
hs session set --key orchestrator --value graph >/dev/null

echo "== handoff: a gate of true passes at once and the next node starts in the same tick =="
hlane p1 pair
hs engine start --repo "$H_REPO" --lane p1 --node impl >/dev/null 2>&1
hw node --lane p1 --node impl --status "done" --result pass
H_OUT="$(hs engine tick --repo "$H_REPO" --lane p1 --wait 2>&1)"
check "the gate passes at once" "DID p1 gate tests passed at once (true)" "$H_OUT"
check "the review starts in the same tick" "STARTED p1 review" "$H_OUT"
check "the review runs" "running" "$(hl p1 .nodes.review.status)"

echo "== handoff: a reviewer's pass is recorded and the lane goes on =="
H_REV="$(hl p1 .nodes.review.agent)"
H_REP="$(hreport p1 review "no findings")"
hagent "$H_REV" "done"
mkdir -p "$H_DIR/claims/p1"
jq -cn --arg r "$(hl p1 .nodes.review.run)" --arg ref "$H_REP" '{kind: "result", result: "pass", ref: $ref, name: "", line: "", source: "stop-hook", run: $r, at: "2026-12-02T00:00:00Z"}' >"$H_DIR/claims/p1/review.json"
H_OUT="$(hs engine tick --repo "$H_REPO" --lane p1 --wait 2>&1)"
check "the engine records the review" "DID p1 recorded review pass $H_REP" "$H_OUT"
check "the review is done, pass" "done pass" "$(hl p1 '.nodes.review | "\(.status) \(.result)"')"
check "nothing is left to run: the lane waits only for its pull request" "ALL NODES DONE" "$(hs ready --repo "$H_REPO" --lane p1 2>&1)"
check "one event wakes the orchestrator" "p1/review recorded-pass" "$(hs notify list --session graph 2>&1)"
check_absent "no DO record line" "DO p1 record" "$H_OUT"

echo "== handoff: report.sh records a node at once, while its agent still works =="
hlane p2 pair
hs engine start --repo "$H_REPO" --lane p2 --node impl >/dev/null 2>&1
hw node --lane p2 --node impl --status "done" --result pass
hs engine tick --repo "$H_REPO" --lane p2 --wait >/dev/null 2>&1
H_REV="$(hl p2 .nodes.review.agent)"
check "the reviewer still works" "working" "$(jq -r --arg a "$H_REV" '.agents[$a].agent_status' "$H_TMP/state.json")"
H_REP="$(hreport p2 review "no findings")"
H_OUT="$(hs report --repo "$H_REPO" --lane p2 --node review --run "$(hl p2 .nodes.review.run)" --result pass --ref "$H_REP" 2>&1)"
check "report.sh says it reported" "REPORTED p2 review pass" "$H_OUT"
check "the node is recorded when report.sh returns" "review done pass $H_REP - recorded by the engine" "$(hl p2 '.history[]')"
check "the review is done, pass" "done pass" "$(hl p2 '.nodes.review | "\(.status) \(.result)"')"
check "the orchestrator is woken" "p2/review recorded-pass" "$(hs notify list --session graph 2>&1)"
H_RC=0; hs report --repo "$H_REPO" --lane p2 --node review --result pass --ref "$H_REP" >/dev/null 2>&1 || H_RC=$?
check_rc "a node that no longer runs is refused" 6 "$H_RC"
H_RC=0; hs report --repo "$H_REPO" --lane p2 --node impl --result maybe >/dev/null 2>&1 || H_RC=$?
check_rc "an unknown result is a usage error" 2 "$H_RC"
H_OUT="$(hs report --repo "$H_REPO" --lane p2 --node review --result fail --ref "$H_REP" 2>&1)"; H_RC=$?
check_rc "a word the role does not allow is refused (a reviewer ends with pass, changes or question)" 2 "$H_RC"
check "and the refusal names the words" "NOT ALLOWED: node review (reviewer) ends with pass|changes|question, not fail" "$H_OUT"

echo "== handoff: report.sh shows the agent no orchestrator DO line =="
# an implementer's pass with no commit and pull request url: recording it is a DO line for the orchestrator
hs lane new --repo "$H_REPO" --lane p2d --pattern pair --idea "build the p2d thing" --gate true --branch feat/p2d --owner graph >/dev/null
hw node --lane p2d --node impl --status running --agent claude-p2d-impl
H_REP="$(hreport p2d impl "done")"
H_OUT="$(hs report --repo "$H_REPO" --lane p2d --node impl --run "$(hl p2d .nodes.impl.run)" --result pass --ref "$H_REP" 2>&1)"
check "report.sh reported" "REPORTED p2d impl pass" "$H_OUT"
check "the tick made a DO line for the orchestrator" "DO p2d record impl pass" "$(hs engine tick --repo "$H_REPO" --lane p2d --wait 2>&1)"
check_absent "report.sh prints no DO line to the node agent" "DO p2d" "$H_OUT"

echo "== handoff: a result of a node that is not running is kept, and every tick says it =="
H_LATE="$H_DIR/reports/p2-review-followup.md" && printf '# a follow-up review\n' >"$H_LATE"
H_OUT="$(hs report --repo "$H_REPO" --lane p2 --node review --result pass --ref "$H_LATE" 2>&1)"; H_RC=$?
check_rc "a new result after the node ended is accepted" 0 "$H_RC"
check "it says it is late" "LATE p2 review pass: node review is done" "$H_OUT"
H_OUT="$(hs engine tick --repo "$H_REPO" --lane p2 --wait 2>&1)"
check "every tick says it as a DO line" "DO p2 late-result - review printed RESULT pass $H_LATE while it was done" "$H_OUT"
check "the DO line wakes the orchestrator" "p2/- do-late-result" "$(hs notify list --session graph 2>&1)"
hw node --lane p2 --node review --status "done" --result pass --ref "$H_LATE"
H_OUT="$(hs engine tick --repo "$H_REPO" --lane p2 --wait 2>&1)"
check_absent "once recorded, the DO line ends" "late-result" "$H_OUT"
check "and its file is removed" "gone" "$([ -e "$H_DIR/late/p2/review.json" ] && echo kept || echo gone)"

echo "== handoff: each follow-up round to a finished node's agent wakes the orchestrator once when it ends =="
hlane pf pair
hs engine start --repo "$H_REPO" --lane pf --node impl >/dev/null 2>&1
H_IMP="$(hl pf .nodes.impl.agent)"
hw node --lane pf --node impl --status "done" --result pass --ref abc1234
hs engine tick --repo "$H_REPO" --lane pf --wait >/dev/null 2>&1
hagent "$H_IMP" idle
H_FU="$H_TMP/followup.md" && printf 'Write a plan for the next step.\n' >"$H_FU"
check "a follow-up is sent to the finished agent" "SENT" "$(hs brief send --agent "$H_IMP" --file "$H_FU" 2>&1)"
check_absent "while it works, no follow-up event" "followup-result" "$(hs engine tick --repo "$H_REPO" --lane pf --wait 2>&1)"
H_RC=0; hs report --repo "$H_REPO" --lane pf --node impl --result pass --ref abc1234 >/dev/null 2>&1 || H_RC=$?
check_rc "the same RESULT as recorded is refused by report.sh" 6 "$H_RC"
hagent "$H_IMP" idle
H_OUT="$(hs engine tick --repo "$H_REPO" --lane pf --wait 2>&1)"
check "its round ended with the same RESULT: a DO line" "DO pf followup-result - impl ($H_IMP) ended the follow-up round" "$H_OUT"
hs engine tick --repo "$H_REPO" --lane pf --wait >/dev/null 2>&1
check "one event, also when the tick says it again" "1" "$(hs notify list --session graph 2>&1 | grep -c 'pf/- do-followup-result')"
check "acking it" "ACKED pf/- do-followup-result" "$(hs notify ack --session graph --lane pf --reason do-followup-result 2>&1)"
check_absent "clears it: the next tick says no more" "followup-result" "$(hs engine tick --repo "$H_REPO" --lane pf --wait 2>&1)"
check_absent "and no event of it waits for the orchestrator" "do-followup-result" "$(hs notify list --session graph 2>&1 | grep -v acknowledged)"
check "a second follow-up is sent" "SENT" "$(hs brief send --agent "$H_IMP" --file "$H_FU" 2>&1)"
hagent "$H_IMP" "done"
check "its round ends without a RESULT: a DO line again" "DO pf followup-result - impl ($H_IMP)" "$(hs engine tick --repo "$H_REPO" --lane pf --wait 2>&1)"
check "a second event" "pf/- do-followup-result" "$(hs notify list --session graph 2>&1)"
hs notify ack --session graph --lane pf --reason do-followup-result >/dev/null 2>&1
hs engine tick --repo "$H_REPO" --lane pf --wait >/dev/null 2>&1
check "a third follow-up is sent" "SENT" "$(hs brief send --agent "$H_IMP" --file "$H_FU" 2>&1)"
hagent "$H_IMP" blocked
check "its round ends on a question: a DO line" "DO pf followup-result - impl ($H_IMP)" "$(hs engine tick --repo "$H_REPO" --lane pf --wait 2>&1)"
hs notify ack --session graph --lane pf --reason do-followup-result >/dev/null 2>&1
hs engine tick --repo "$H_REPO" --lane pf --wait >/dev/null 2>&1
hagent "$H_IMP" idle
check "a fourth follow-up is sent" "SENT" "$(hs brief send --agent "$H_IMP" --file "$H_FU" 2>&1)"
check "its new RESULT is kept late" "LATE pf impl pass" "$(hs report --repo "$H_REPO" --lane pf --node impl --result pass --ref def5678 2>&1)"
hagent "$H_IMP" idle
H_OUT="$(hs engine tick --repo "$H_REPO" --lane pf --wait 2>&1)"
check "a new RESULT is the late-result line" "DO pf late-result - impl printed RESULT pass def5678" "$H_OUT"
check_absent "and no second event for the same round" "followup-result" "$H_OUT"
check_absent "a node's own start brief is no follow-up round (p1's nodes ran and ended)" "p1/- do-followup-result" "$(hs notify list --session graph 2>&1)"

echo "== handoff: a retry's older run id counts for the live run =="
hlane pr9 pair
hs engine start --repo "$H_REPO" --lane pr9 --node impl >/dev/null 2>&1
hw node --lane pr9 --node impl --status "done" --result pass
hs engine tick --repo "$H_REPO" --lane pr9 --wait >/dev/null 2>&1
H_REP="$(hreport pr9 review "no findings")"
H_OUT="$(hs report --repo "$H_REPO" --lane pr9 --node review --run old-run-1 --result pass --ref "$H_REP" 2>&1)"
check "an older run id is not refused: it names the live run" "NOTE node review runs as run $(hl pr9 .nodes.review.run), not old-run-1" "$H_OUT"
check "and the node is recorded" "done pass" "$(hl pr9 '.nodes.review | "\(.status) \(.result)"')"
# Every role but browser-validator: its blocked and skipped results are not report.sh results.
check "every role brief ends with the report command" "$(find "$PLUGIN"/roles -maxdepth 1 -name "*.md" ! -name browser-validator.md ! -name fetcher.md | wc -l | tr -d " ")" "$(grep -l 'report.sh --repo {repo} --lane {lane} --node {node} --run {run}' "$PLUGIN"/roles/*.md | wc -l | tr -d ' ')"
check "the engine fills the lane and repo in the brief" "report.sh --repo $H_REPO --lane p2 --node review" "$(cat "$(find "$H_DIR/reports" -name 'p2-review-*.brief.md' | head -1)")"

echo "== handoff: changes go back to the kept worker with the findings, the same agent =="
hlane p3 pair
hs engine start --repo "$H_REPO" --lane p3 --node impl >/dev/null 2>&1
hw node --lane p3 --node impl --status "done" --result pass
hs engine tick --repo "$H_REPO" --lane p3 --wait >/dev/null 2>&1
hagent claude-p3-impl idle
H_REP="$(hreport p3 review "finding: x is wrong")"
: >"$H_TMP/calls.log"
H_OUT="$(hs report --repo "$H_REPO" --lane p3 --node review --run "$(hl p3 .nodes.review.run)" --result changes --ref "$H_REP" 2>&1)"
check "the changes are recorded" "review done changes $H_REP - recorded by the engine" "$(hl p3 '.history[]')"
# desync: a review that asked for changes did not fail; the history said "review failed, retry impl"
check "the retry is recorded with what the review said" "review asked for changes, retry impl 1" "$(hl p3 '.history[]')"
check_absent "a review that asked for changes is not written as failed" "review failed, retry" "$(hl p3 '.history[]')"
check "the worker runs again when report.sh returns" "running claude-p3-impl" "$(hl p3 '.nodes.impl.status + " " + .nodes.impl.agent')"
check_absent "with the same agent: no new agent" "agent start claude-p3-impl" "$(cat "$H_TMP/calls.log")"
check "its new brief names the findings file" "## Findings"$'\n'"This run is a retry: node review asked for changes. Fix every finding in this file, then end as before: $H_REP" "$(jq -r '.agents["claude-p3-impl"].last_prompt' "$H_TMP/state.json")"
check "impl runs again" "running 1" "$(hl p3 '.nodes.impl | "\(.status) \(.retries)"')"
check "one event says changes" "p3/review recorded-changes" "$(hs notify list --session graph 2>&1)"

echo "== handoff: the lane state reason follows the current node (desync) =="
hlane rs solo "sleep 600"
hs engine start --repo "$H_REPO" --lane rs --node impl >/dev/null 2>&1
hs engine tick --repo "$H_REPO" --lane rs --wait >/dev/null 2>&1
check "while impl runs, the reason names impl" "current node impl" "$(hl rs .state_reason)"
check "the engine records the node's output path, the report its brief names (the result file and a monitor's check log are read from it)" "$(find "$H_DIR/reports" -name 'rs-impl-*.brief.md' | head -1 | sed 's/\.brief\.md$/.md/')" "$(hl rs .nodes.impl.output)"
hw node --lane rs --node impl --status "done" --result pass
hw node --lane rs --node tests --status running
hs engine tick --repo "$H_REPO" --lane rs --wait >/dev/null 2>&1
check "once impl is done and the tests run, the reason names tests, in the same state" "working current node tests" "$(hl rs '"\(.state) \(.state_reason)"')"
check "the reason change writes one history line" "1" "$(hl rs '[.history[] | select(test("reason: current node tests"))] | length')"
hs engine tick --repo "$H_REPO" --lane rs --wait >/dev/null 2>&1
check "and not again on the next tick" "1" "$(hl rs '[.history[] | select(test("reason: current node tests"))] | length')"

echo "== handoff: a review never holds a lane forever: the round limit lands the change =="
# every tick of this lane, also one a lane write starts in the background, sees the limit
export HERDR_GRAPH_REVIEW_ROUNDS=1
hlane p5 pair
hs engine start --repo "$H_REPO" --lane p5 --node impl >/dev/null 2>&1
hw node --lane p5 --node impl --status "done" --result pass
hs engine tick --repo "$H_REPO" --lane p5 --wait >/dev/null 2>&1
H_REP="$(hreport p5 review "finding: y is wrong")"
hs report --repo "$H_REPO" --lane p5 --node review --run "$(hl p5 .nodes.review.run)" --result changes --ref "$H_REP" >/dev/null 2>&1
check "at the round limit the review counts as passed" "done pass" "$(hl p5 '.nodes.review.status + " " + .nodes.review.result')"
check "the history says why" "review round limit 1 reached: its findings go to a follow-up lane, the change lands" "$(hl p5 '.history[]')"
check "no retry" "0" "$(hl p5 '.nodes.impl.retries // 0')"
check "the findings become one follow-up lane" "counted review round 1 as passed; its findings are lane" "$(hs decide list 2>&1 | grep ' p5')"
check "the decision is recorded" "counted review round 1 as passed" "$(hs decide list --json 2>&1 | jq -r '.[] | select(.lane == "p5") | .what')"
check "the reviewer is told the limit" "**A review has a round limit.**" "$(cat "$PLUGIN/roles/reviewer.md")"
unset HERDR_GRAPH_REVIEW_ROUNDS

echo "== handoff: gate retries of impl do not count as review rounds =="
# a failing gate retried impl 2 times; the review's first changes verdict is round 1, not round 3
export HERDR_GRAPH_REVIEW_ROUNDS=2
hlane p7 pair
hs engine start --repo "$H_REPO" --lane p7 --node impl >/dev/null 2>&1
for _ in 1 2; do
    hw node --lane p7 --node impl --status "done" --result pass
    hw node --lane p7 --node tests --status failed --result fail --exit 1
    hs engine tick --repo "$H_REPO" --lane p7 --wait >/dev/null 2>&1
done
check "the failing gate retried impl 2 times" "2" "$(hl p7 '.nodes.impl.retries // 0')"
hw node --lane p7 --node impl --status "done" --result pass
hs engine tick --repo "$H_REPO" --lane p7 --wait >/dev/null 2>&1
H_REP="$(hreport p7 review "finding: w is wrong")"
hs report --repo "$H_REPO" --lane p7 --node review --run "$(hl p7 .nodes.review.run)" --result changes --ref "$H_REP" >/dev/null 2>&1
check "the first review's changes go back to impl" "review asked for changes, retry impl 3" "$(hl p7 '.history[]')"
check_absent "the first review is not counted as the limit round" "review round limit 2 reached" "$(hl p7 '.history[]')"
check "impl runs again" "3" "$(hl p7 '.nodes.impl.retries // 0')"
# the later checks count lanes and agents: p7 leaves no trace
rm -f "${H_DIR:?}/p7.yaml"
jq -c 'del(.agents["claude-p7-impl"], .agents["codex-p7-review"])' "$H_TMP/state.json" >"$H_TMP/s.json" && mv "$H_TMP/s.json" "$H_TMP/state.json"
unset HERDR_GRAPH_REVIEW_ROUNDS

echo "== handoff: AFK changes nothing at the review round limit =="
export HERDR_GRAPH_REVIEW_ROUNDS=1
# AFK changes nothing here: the engine still lands the change and queues the follow-up lane (settings skill, afk)
hs session afk on >/dev/null 2>&1
hlane p6 pair
hs engine start --repo "$H_REPO" --lane p6 --node impl >/dev/null 2>&1
hw node --lane p6 --node impl --status "done" --result pass
hs engine tick --repo "$H_REPO" --lane p6 --wait >/dev/null 2>&1
H_REP="$(hreport p6 review "finding: z is wrong")"
hs report --repo "$H_REPO" --lane p6 --node review --run "$(hl p6 .nodes.review.run)" --result changes --ref "$H_REP" >/dev/null 2>&1
check "AFK: at the round limit the review counts as passed" "done pass" "$(hl p6 '.nodes.review.status + " " + .nodes.review.result')"
check "AFK: no retry past the limit" "0" "$(hl p6 '.nodes.impl.retries // 0')"
check "AFK: the findings become one follow-up lane" "counted review round 1 as passed; its findings are lane" "$(hs decide list 2>&1 | grep ' p6')"
hs session afk off >/dev/null 2>&1
# the later checks count lanes and agents: p6 leaves no trace
rm -f "${H_DIR:?}/p6.yaml"
jq -c 'del(.agents["claude-p6-impl"], .agents["codex-p6-review"])' "$H_TMP/state.json" >"$H_TMP/s.json" && mv "$H_TMP/s.json" "$H_TMP/state.json"
unset HERDR_GRAPH_REVIEW_ROUNDS

echo "== handoff: an agent that stopped with no RESULT line is nudged once =="
hlane n1 solo
hs engine start --repo "$H_REPO" --lane n1 --node impl >/dev/null 2>&1
# the ticks the steps above asked for end first: drift.sh reads status.sh --json, which never waits
# on a held tick lock, so with one in flight it would judge a view without n1
hs engine tick --repo "$H_REPO" --wait >/dev/null 2>&1
jq -c '.agents["claude-n1-impl"].agent_status = "idle" | .agents["claude-n1-impl"].state_change_seq += 1 | .agents["claude-n1-impl"].screen = "I will wait for the test run."' "$H_TMP/state.json" >"$H_TMP/s.json" && mv "$H_TMP/s.json" "$H_TMP/state.json"
hs drift --repo "$H_REPO" >/dev/null 2>&1
: >"$H_TMP/calls.log"
hs engine tick --repo "$H_REPO" --lane n1 --wait >/dev/null 2>&1
check "the engine nudges it, and notes it" "nudged impl run " "$(hl n1 '.notes[].text')"
check "with what to do" "Your turn ended without the RESULT line of node impl" "$(jq -r '.agents["claude-n1-impl"].last_prompt' "$H_TMP/state.json")"
jq -c '.agents["claude-n1-impl"].agent_status = "idle" | .agents["claude-n1-impl"].state_change_seq += 1' "$H_TMP/state.json" >"$H_TMP/s.json" && mv "$H_TMP/s.json" "$H_TMP/state.json"
hs drift --repo "$H_REPO" >/dev/null 2>&1
: >"$H_TMP/calls.log"
H_OUT="$(hs engine tick --repo "$H_REPO" --lane n1 --wait 2>&1)"
check_absent "once per run" "agent prompt claude-n1-impl" "$(cat "$H_TMP/calls.log")"
check "still stopped after the nudge: a DO line with the lane's commands" "DO n1 stopped: impl (claude-n1-impl) ended its turn with no RESULT line after the nudge" "$H_OUT"
check "it names the close command" "engine.sh done --repo $H_REPO --lane n1 --yes --text WHY" "$H_OUT"
check "the role says never to wait on a background shell" "Never end a turn waiting for a command of yours that runs in the background" "$(cat "$PLUGIN/roles/implementer.md")"
check "nor to run the full gate when the gate node runs it" "do not run the full gate yourself: the gate node runs it after you" "$(cat "$PLUGIN/roles/implementer.md")"

echo "== handoff: a node start released while its agent is busy says why, once =="
hlane w1 solo
hs engine start --repo "$H_REPO" --lane w1 --node impl >/dev/null 2>&1
# the agent stays on a turn of its own (the orchestrator's follow-up) while the node runs again
hw node --lane w1 --node impl --status waiting
hs engine tick --repo "$H_REPO" --lane w1 --wait >/dev/null 2>&1
hs engine tick --repo "$H_REPO" --lane w1 --wait >/dev/null 2>&1
hs engine tick --repo "$H_REPO" --lane w1 --wait >/dev/null 2>&1
check "the release names why" "impl start released: its agent claude-w1-impl is working" "$(hl w1 '.history[]')"
check "one history line for three ticks" "1" "$(hl w1 '[.history[] | select(test("impl start released"))] | length')"
check_absent "and no starting line per tick after it" "starting" "$(hl w1 '.history[-1]')"
check "engine.sh why says what the node waits on" "impl waits: its agent claude-w1-impl is working" "$(hs engine why --repo "$H_REPO" --lane w1 2>&1)"

echo "== handoff: an implementer's fail is recorded and asks the orchestrator =="
hlane p4 pair
hs engine start --repo "$H_REPO" --lane p4 --node impl >/dev/null 2>&1
H_REP="$(hreport p4 impl "cannot build")"
H_OUT="$(hs report --repo "$H_REPO" --lane p4 --node impl --run "$(hl p4 .nodes.impl.run)" --result fail --ref "$H_REP" 2>&1)"
check "the fail is recorded" "impl failed fail $H_REP - recorded by the engine" "$(hl p4 '.history[]')"
check "the node failed" "failed" "$(hl p4 .nodes.impl.status)"
check "one event says fail" "p4/impl recorded-fail" "$(hs notify list --session graph 2>&1)"

echo "== handoff: an after-merge assert's RESULT is recorded in a merged lane =="
hlane a1 hotfix
hw node --lane a1 --node impl --status "done" --result pass
hw node --lane a1 --node pr --status "done" --result pass --ref "https://github.com/o/r/pull/9"
yq -i '.state = "merged" | .pr = "https://github.com/o/r/pull/9"' "$H_DIR/a1.yaml"
hs engine start --repo "$H_REPO" --lane a1 --node assert >/dev/null 2>&1
check "the assert runs" "running" "$(hl a1 .nodes.assert.status)"
H_REP="$(hreport a1 assert "holds on main")"
H_OUT="$(hs report --repo "$H_REPO" --lane a1 --node assert --run "$(hl a1 .nodes.assert.run)" --result pass --ref "$H_REP" 2>&1)"
check "the assert is recorded" "assert done pass $H_REP - recorded by the engine" "$(hl a1 '.history[]')"
check "it is done, pass" "done pass" "$(hl a1 '.nodes.assert | "\(.status) \(.result)"')"

echo "== handoff: every DO line raises one orchestrator event =="
hs lane new --repo "$H_REPO" --lane d1 --pattern solo --idea x --gate true --branch feat/d1 --owner graph >/dev/null
H_OUT="$(hs engine tick --repo "$H_REPO" --lane d1 --wait 2>&1)"
check "the tick says what to do" "DO d1 start impl implementer; why: the lane owns no workspace" "$H_OUT"
check "an event wakes the orchestrator" "d1/impl do-start" "$(hs notify list --session graph 2>&1)"
hs engine tick --repo "$H_REPO" --lane d1 --wait >/dev/null 2>&1
check_rc "the same DO line again: still one event" 1 "$(hs notify list --session graph 2>&1 | grep -c '^d1/')"
mkdir -p "$H_TMP/co-d1"; hw own --lane d1 --kind worktree --id x --workspace w-d1 --path "$H_TMP/co-d1"
hs engine tick --repo "$H_REPO" --lane d1 --wait >/dev/null 2>&1
check_absent "once the tick does not say it, the event goes" "d1/impl do-start" "$(hs notify list --session graph 2>&1)"

echo "== handoff: an agent with the node's name that the lane does not own =="
hlane o1 solo
jq -c --arg c "$H_TMP/co-o1" '.agents["claude-o1-impl"] = {name: "claude-o1-impl", pane_id: "w-o1:p7", agent: "claude", agent_status: "idle", cwd: $c}' "$H_TMP/state.json" >"$H_TMP/s.json" && mv "$H_TMP/s.json" "$H_TMP/state.json"
: >"$H_TMP/calls.log"
H_OUT="$(hs engine start --repo "$H_REPO" --lane o1 --node impl 2>&1)"
# its pane was not made with the lane-agent mark (HERDR_GRAPH_LANE_AGENT), and a running process
# cannot get it: never adopted, also in the lane checkout; a fresh one starts in a marked tab
check_absent "in the lane checkout, of the node's kind: never adopted" "adopted" "$H_OUT"
check "it is disposed of" "DID o1 disposed of claude-o1-impl (pane w-o1:p7)" "$H_OUT"
check "a fresh one starts in a tab with the mark" "--env HERDR_GRAPH_LANE_AGENT=1" "$(grep '^tab create --workspace w-o1' "$H_TMP/calls.log")"
check "and started with the brief" "STARTED o1 impl claude-o1-impl" "$H_OUT"
check_absent "the lane does not own the old pane" "claude-o1-impl w-o1:p7" "$(hl o1 '.owned[] | select(.kind == "agent" and .status == "owned") | "\(.name) \(.pane)"')"
hlane o2 solo
jq -c '.agents["claude-o2-impl"] = {name: "claude-o2-impl", pane_id: "w9:p3", agent: "claude", agent_status: "idle", cwd: "/elsewhere"}' "$H_TMP/state.json" >"$H_TMP/s.json" && mv "$H_TMP/s.json" "$H_TMP/state.json"
: >"$H_TMP/calls.log"
H_OUT="$(hs engine start --repo "$H_REPO" --lane o2 --node impl 2>&1)"
check "elsewhere: disposed of" "DID o2 disposed of claude-o2-impl (pane w9:p3)" "$H_OUT"
check "its pane is closed" "pane close w9:p3" "$(cat "$H_TMP/calls.log")"
check "and a fresh one starts" "agent start claude-o2-impl" "$(cat "$H_TMP/calls.log")"
check "the node runs" "STARTED o2 impl claude-o2-impl" "$H_OUT"
hlane o3 solo
jq -c '.agents["claude-o3-impl"] = {name: "claude-o3-impl", pane_id: "w9:p4", agent: "claude", agent_status: "working", cwd: "/elsewhere"}' "$H_TMP/state.json" >"$H_TMP/s.json" && mv "$H_TMP/s.json" "$H_TMP/state.json"
H_OUT="$(hs engine start --repo "$H_REPO" --lane o3 --node impl 2>&1)"
check "a working one elsewhere is never disposed of: a WAIT" "WAIT o3 claude-o3-impl (pane w9:p4) is not the lane's" "$H_OUT"
check "and the node waits, with no start error" "waiting -" "$(hl o3 '.nodes.impl | .status + " " + (.start_error // "-")')"
hlane o4 solo
jq -c --arg c "$H_TMP/co-o4" '.agents["codex-o4-impl"] = {name: "codex-o4-impl", pane_id: "w-o4:p2", agent: "codex", agent_status: "idle", cwd: $c}' "$H_TMP/state.json" >"$H_TMP/s.json" && mv "$H_TMP/s.json" "$H_TMP/state.json"
: >"$H_TMP/calls.log"
H_OUT="$(hs engine start --repo "$H_REPO" --lane o4 --node impl --kind claude 2>&1)"
check "the node's agent of another kind in the checkout: disposed of" "DID o4 disposed of codex-o4-impl (pane w-o4:p2)" "$H_OUT"
check "and the node's kind starts" "STARTED o4 impl claude-o4-impl" "$H_OUT"

echo "== handoff: one lane's slow step does not hold the other lanes =="
hs lane new --repo "$H_REPO" --lane i1-slow --pattern solo --idea x --gate true --branch feat/i1 --owner graph >/dev/null
mkdir -p "$H_TMP/co-i1"; hw own --lane i1-slow --kind worktree --id x --workspace w-i1 --path "$H_TMP/co-i1"
hlane i2-fast solo
# every herdr call for the slow lane's workspace hangs (120 s, its own output closed, so a sleep that
# outlives its stop cannot hold this capture). The budget of 8 s leaves the fast lane room on a
# loaded runner; the tick must end well before the slow call would (under 90 s). The tick budget of
# 600 s keeps the ~20 lanes before them from eating the run's budget on a slow runner (a step is
# clamped to what is left). In this suite a step waits for its start job (HERDR_GRAPH_START_JOB_WAIT), so
# the slow start holds the step; in real use the step ends and only the job hangs (section-startjob).
mkdir -p "$H_TMP/slow"
printf '#!/usr/bin/env bash\ncase " $* " in *w-i1*) exec sleep 120 </dev/null >/dev/null 2>&1 ;; esac\nexec %q "$@"\n' "$FIX/stub-herdr/herdr" >"$H_TMP/slow/herdr" && chmod +x "$H_TMP/slow/herdr"
H_T0=$SECONDS
H_OUT="$(cd "$H_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$H_TMP/config" PATH="$H_TMP/slow:$H_BIN:$PATH" HERDR_STUB_DIR="$H_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_LANE_BUDGET=8 HERDR_GRAPH_TICK_BUDGET=600 bash "$PLUGIN/scripts/engine.sh" tick --repo "$H_REPO" --wait 2>&1)"
check "the slow lane is stopped at the lane budget, and says why" "DO i1-slow look; why: its tick step ran past the lane budget of 8s" "$H_OUT"
check "the other lane starts its node in the same tick" "STARTED i2-fast impl" "$H_OUT"
check "the tick did not wait for the slow call" "yes" "$([ $((SECONDS - H_T0)) -lt 90 ] && echo yes || echo "no, $((SECONDS - H_T0))s")"
check "the stopped lane wakes the orchestrator" "i1-slow/- do-look" "$(hs notify list --session graph 2>&1)"

echo "== handoff: a watchdog whose sleep is stopped does not call the step late =="
# the step ends in time and its watchdog is stopped: when its sleep ends by a signal (exit 143), the
# watchdog must not mark the step late (a loaded machine runs the watchdog between the two kills);
# a sleep of the budget's 777 s here acts as one that was stopped
hlane i3-ok solo
mkdir -p "$H_TMP/stopsleep"
# shellcheck disable=SC2016  # $1 and $@ belong to the fake sleep
printf '#!/usr/bin/env bash
[ "$1" != 777 ] || exit 143
exec %q "$@"
' "$(command -v sleep)" >"$H_TMP/stopsleep/sleep" && chmod +x "$H_TMP/stopsleep/sleep"
H_OUT="$(cd "$H_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$H_TMP/config" PATH="$H_TMP/stopsleep:$H_BIN:$PATH" HERDR_STUB_DIR="$H_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_LANE_BUDGET=777 bash "$PLUGIN/scripts/engine.sh" tick --lane i3-ok 2>&1)"
check_absent "a stopped watchdog: no DO look" "DO i3-ok look" "$H_OUT"
check "and the step's work stands" "STARTED i3-ok impl" "$H_OUT"

# a tick this section's ticks handed off (a deferred lane) may still run: stop it before the scratch
# goes (run-tests.sh: LEFTOVER)
stop_loops "$H_TMP"
rm -rf "${H_TMP:?}"
unset -f hs hw hl hagent hlane hreport
