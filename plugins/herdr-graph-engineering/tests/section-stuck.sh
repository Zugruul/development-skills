#!/usr/bin/env bash
# section-stuck.sh -- sourced by run-tests.sh; do not run standalone.
# The stuck rule and the retry clock (plan E.10): past the state's limit with no progress the engine
# first does the state's recovery action, then the orchestrator decides (DO ... decide stuck); a paused lane
# never escalates; a lane that keeps retrying gets one note after the working plus reviewing limit, while the
# retries go on. No line asks the user.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

K_TMP="$(mktemp -d)"
K_REPO="$K_TMP/repo"
git init -q -b main "$K_REPO" && git -C "$K_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
K_DIR="$K_REPO/.git/herdr-graph"
ks() { local s="$1"; shift; (cd "$K_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK ${K_HOLD:+HERDR_GRAPH_IN_TICK=1} XDG_CONFIG_HOME="$K_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$K_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_STUCK="planning=60,working=60,reviewing=60,landable=60,merged=60,done=60,monitor=60" HERDR_GRAPH_TEST_SKEW="$([ "$s" = engine ] && echo "$K_SKEW" || echo 0)" bash "$PLUGIN/scripts/$s.sh" "$@"); }
kl() { yq -r "$2" "$K_DIR/$1.yaml"; }
# the stuck limits are 60 s; time moves on by the engine's test clock skew, never by a real sleep, so a
# slow tick on a loaded machine cannot pass a limit by itself. Only the section's own engine calls
# get the skew: the tick a lane write runs (lane.sh) sees the real clock, as the old sleeps did.
K_SKEW=0
kwait() { K_SKEW=$((K_SKEW + ${1:-61})); }
printf '{}' >"$K_TMP/state.json"

echo "== stuck: no progress past the limit: recovery first, then a decision =="
ks lane new --repo "$K_REPO" --lane st --pattern solo --idea x --gate true >/dev/null
ks lane node --repo "$K_REPO" --lane st --node impl --status running --agent claude-st-impl >/dev/null 2>&1
check "within the limit: nothing" "" "$(ks engine tick --repo "$K_REPO" 2>&1 | grep 'stuck')"
kwait
out="$(ks engine tick --repo "$K_REPO" 2>&1)"
check "past the limit: the recovery action first" "DO st stuck in working" "$out"
check "it pings the running agent" "ping impl claude-st-impl" "$out"
check "an implementer is asked for its commit" "push your finished commit" "$out"
check "no question yet" "0" "$(kl st '[.questions[] | select(.answer == null)] | length')"
kwait
check "the engine's own record is no progress: one more limit, then it is decided" "DO st decide stuck: in working, the recovery did not help" "$(ks engine tick --repo "$K_REPO" 2>&1)"
check "nobody is asked" "0" "$(kl st '[.questions[] | select(.answer == null)] | length')"
ks decide add --repo "$K_REPO" --lane st --class stuck --what "a fresh agent" --why w --reversible yes --undo "lane.sh retry" >/dev/null 2>&1
check_absent "decided: the tick says it no more" "DO st decide stuck" "$(ks engine tick --repo "$K_REPO" 2>&1)"
# a node that writes no code is asked for its report, never a push (item 28)
ks lane new --repo "$K_REPO" --lane rd --pattern investigate --idea x >/dev/null
ks lane node --repo "$K_REPO" --lane rd --node investigate --status running --agent claude-rd-investigate >/dev/null 2>&1
sleep 3
out="$(ks engine tick --repo "$K_REPO" --lane rd 2>&1)"
check "a reader is asked for its report and RESULT line" "ping investigate claude-rd-investigate: write your report and its RESULT line" "$out"
check_absent "never for a push" "push your finished commit" "$out"
# a poster has nothing to push: it posts a review round (Addition 4)
ks lane new --repo "$K_REPO" --lane pp --pattern pair --idea x --gate true >/dev/null
for k in impl tests review; do ks lane node --repo "$K_REPO" --lane pp --node "$k" --status "done" --result pass >/dev/null 2>&1; done
ks lane node --repo "$K_REPO" --lane pp --node review-post --status running --agent claude-pp-post >/dev/null 2>&1
kwait
out="$(ks engine tick --repo "$K_REPO" --lane pp 2>&1)"
check "a poster is asked to post the round and end with its RESULT line" "ping review-post claude-pp-post: post the review round, write your report and its RESULT line" "$out"
check_absent "a poster is never asked for a push" "push your finished commit" "$out"

echo "== stuck: a monitor node counts from its last check line, and an answer restarts the count (item 28) =="
ks lane new --repo "$K_REPO" --lane mn --pattern monitor --idea x --input targets=st >/dev/null
printf '# check log\n' >"$K_TMP/mn.md"
ks lane node --repo "$K_REPO" --lane mn --node monitor --status running --agent claude-mn-monitor --output "$K_TMP/mn.md" >/dev/null 2>&1
kwait
touch_at "$(( $(date +%s) + K_SKEW ))" "$K_TMP/mn.md"
out="$(ks engine tick --repo "$K_REPO" --lane mn 2>&1)"
check_absent "a check line within the limit: not stuck, however old the run" "DO mn stuck" "$out"
# the last check line falls back past the limit (the engine's clock is the test skew ahead)
touch "$K_TMP/mn.md"
out="$(ks engine tick --repo "$K_REPO" --lane mn 2>&1)"
check "no check line for the limit: the recovery first" "DO mn stuck in monitoring" "$out"
check "it asks the monitor for its next check line" "ping monitor claude-mn-monitor: write your next check line to your report" "$out"
check_absent "never for a push" "push your finished commit" "$out"
kwait
check "still no check line: it is decided" "DO mn decide stuck: in monitoring, monitor monitor wrote no check line after the recovery" "$(ks engine tick --repo "$K_REPO" --lane mn 2>&1)"
check "no stuck question" "0" "$(kl mn '[.questions[] | select(.kind == "stuck")] | length')"
kwait

ks lane new --repo "$K_REPO" --lane ps --pattern solo --idea x --gate true >/dev/null
ks engine pause --repo "$K_REPO" --lane ps >/dev/null 2>&1
kwait
check "a paused lane never escalates" "" "$(ks engine tick --repo "$K_REPO" 2>&1 | grep 'DO ps stuck')"

echo "== stuck: a lane whose running agent works is not stuck by age =="
jq '.agents.wk = {name: "claude-wk-impl", pane_id: "w3:p1", agent: "claude", agent_status: "working", state_change_seq: 1}' "$K_TMP/state.json" >"$K_TMP/s" && mv "$K_TMP/s" "$K_TMP/state.json"
ks lane new --repo "$K_REPO" --lane wk --pattern solo --idea x --gate true >/dev/null
ks lane node --repo "$K_REPO" --lane wk --node impl --status running --agent claude-wk-impl >/dev/null 2>&1
kwait
check_absent "past the limit while its agent works: no recovery line" "DO wk stuck" "$(ks engine tick --repo "$K_REPO" 2>&1)"
kwait
check_absent "and no question one more limit later" "DO wk decide stuck" "$(ks engine tick --repo "$K_REPO" 2>&1)"
check "no stuck question on the lane" "0" "$(kl wk '[(.questions // [])[] | select(.kind == "stuck")] | length')"
jq '.agents.wk.agent_status = "idle"' "$K_TMP/state.json" >"$K_TMP/s" && mv "$K_TMP/s" "$K_TMP/state.json"
check "the agent stops: the age counts again" "DO wk stuck in working" "$(ks engine tick --repo "$K_REPO" 2>&1)"

echo "== stuck: an agent that ended with a question is not stuck: it waits for its answer =="
jq '.agents.qa = {name: "claude-qa-impl", pane_id: "w3:p2", agent: "claude", agent_status: "idle", state_change_seq: 1}' "$K_TMP/state.json" >"$K_TMP/s" && mv "$K_TMP/s" "$K_TMP/state.json"
ks lane new --repo "$K_REPO" --lane qa --pattern solo --idea x --gate true >/dev/null
ks lane node --repo "$K_REPO" --lane qa --node impl --status running --agent claude-qa-impl >/dev/null 2>&1
ks report --repo "$K_REPO" --lane qa --node impl --result question --ref "$K_TMP/qa.md" --ask "After you play it, may I start M11?" >/dev/null 2>&1
K_QT="$(date +%s)"
kq() { HERDR_GRAPH_CLOCK="$1" ks status --json --repo "$K_REPO" | jq -r '.[] | select(.lane == "qa") | "\(.section) \(.asks[0].text // "-")"'; }
kwait
out="$(ks engine tick --repo "$K_REPO" --lane qa 2>&1)"
check_absent "past the limit: no recovery ping" "DO qa stuck" "$out"
check "the orchestrator is told to answer it" "DO qa answer impl: its agent ended with a question and waits" "$out"
kwait
out="$(ks engine tick --repo "$K_REPO" --lane qa 2>&1)"
check_absent "one more limit: nothing to decide about a stuck agent" "DO qa decide stuck" "$out"
check "no recovery is on the record" "0" "$(kl qa '[.history[] | select(test("stuck: recovery"))] | length')"
check_eq "within the limit the orchestrator decides it: not under NEEDS YOU" "working After you play it, may I start M11?" "$(kq "$((K_QT + 5))")"
check_eq "past the limit with no answer: under NEEDS YOU, in its words" "needs After you play it, may I start M11?" "$(kq "$((K_QT + 90))")"
# shellcheck disable=SC2016  # the inner shell expands them
K_EVD="$(env XDG_CONFIG_HOME="$K_TMP/config" bash -c 'HERE="$1/scripts"; . "$1/scripts/src/common.sh"; session_dir' _ "$PLUGIN")"
mkdir -p "$K_EVD"
ks status --json --repo "$K_REPO" | jq -c '.[] | select(.lane == "qa") | .root as $r | .nodes[] | select(.node == "impl")
    | {open: {q: {repo: $r, lane: "qa", node, run, ref: .drift.ref, stamp: .drift.stamp, reason: "question", drift: true, deliver: true, first_seen: 1, acked: true}}}' >"$K_EVD/kq.events.json"
check_eq "the orchestrator acknowledged it: it stays out of NEEDS YOU" "working After you play it, may I start M11?" "$(kq "$((K_QT + 90))")"
rm -f "${K_EVD:?}/kq.events.json"

echo "== stuck: a lane paused until another lane merges is not stuck =="
ks lane new --repo "$K_REPO" --lane pu --pattern solo --idea x --gate true >/dev/null
ks engine pause --repo "$K_REPO" --lane pu --until st >/dev/null 2>&1
kwait
out="$(ks engine tick --repo "$K_REPO" 2>&1)"
check_absent "no recovery line" "pu stuck" "$out"
check "no question" "0" "$(kl pu '[(.questions // [])[] | select(.kind == "stuck")] | length')"

echo "== stuck: a known cause with a safe action is steered, never a question =="
# landable under auto-merge with no GitHub facts: refresh them, again each limit
ks lane new --repo "$K_REPO" --lane lf --pattern solo --idea x --gate true --branch feat/lf >/dev/null
ks lane set --repo "$K_REPO" --lane lf --key pr --value https://github.com/o/r/pull/5 >/dev/null
for nd in impl tests; do ks lane node --repo "$K_REPO" --lane lf --node "$nd" --status "done" --result pass >/dev/null 2>&1; done
ks session automerge on --repo "$K_REPO" --lane lf --session graph >/dev/null
ks engine tick --repo "$K_REPO" >/dev/null 2>&1
check "the lane is landable" "landable" "$(kl lf .state)"
kwait
out="$(ks engine tick --repo "$K_REPO" 2>&1)"
check "unknown PR facts: the action refreshes them" "DO lf stuck in landable" "$out"
check "naming the command and the fetcher's error" "refresh the GitHub facts: engine.sh facts --refresh --lane lf (PR facts unknown: no GitHub facts yet" "$out"
kwait
out="$(ks engine tick --repo "$K_REPO" 2>&1)"
check "one limit later: the action again" "refresh the GitHub facts" "$out"
check_absent "not a question" "DO lf decide stuck" "$out"
check "no stuck question on the lane" "0" "$(kl lf '[(.questions // [])[] | select(.kind == "stuck")] | length')"
# a gate that fails only on main's baseline: pause until main is fixed
printf 'echo "FAIL old thing"\nexit 1\n' >"$K_REPO/fail.sh"
git -C "$K_REPO" add fail.sh && git -C "$K_REPO" -c user.name=t -c user.email=t@t commit -q -m fail
ks baseline run --repo "$K_REPO" --ref main --cmd "bash fail.sh" >/dev/null 2>&1
ks lane new --repo "$K_REPO" --lane bl --pattern solo --idea x --gate "bash fail.sh" >/dev/null
ks lane node --repo "$K_REPO" --lane bl --node impl --status "done" --result pass >/dev/null 2>&1
K_HOLD=1 ks lane node --repo "$K_REPO" --lane bl --node tests --status failed --result fail --exit 1 >/dev/null 2>&1
mkdir -p "$K_DIR/gates/bl"
printf 'FAIL old thing\n' >"$K_DIR/gates/bl/tests.1.log"
jq -n --arg l "$K_DIR/gates/bl/tests.1.log" --arg d "$K_REPO" '{lane: "bl", node: "tests", run: "1", log: $l, dir: $d, exit: 1}' >"$K_DIR/gates/bl/tests.json"
kwait
out="$(ks engine tick --repo "$K_REPO" 2>&1)"
check "a gate failing only on main's baseline: pause until main is fixed" "DO bl stuck in working" "$out"
check "the action names the pause and the comparison" "pause until main is fixed: gate tests fails only on main's baseline (VS MAIN" "$out"
check "the engine does not rerun impl on main's failures" "not retried by the engine: pause until main is fixed" "$out"
check "and the gate stays failed" "failed" "$(kl bl .nodes.tests.status)"
kwait
check_absent "never a question" "DO bl decide stuck" "$(ks engine tick --repo "$K_REPO" 2>&1)"
# a new failure is no known cause: the usual recovery, then a decision
printf 'FAIL new thing\n' >"$K_DIR/gates/bl/tests.1.log"
kwait
check_absent "a failure not on main is not steered" "pause until main is fixed" "$(ks engine tick --repo "$K_REPO" 2>&1)"

echo "== stuck: test_retry_loop_asks (the retry clock) =="
ks lane new --repo "$K_REPO" --lane rl --pattern solo --idea x --gate true >/dev/null
ks lane node --repo "$K_REPO" --lane rl --node impl --status "done" --result pass >/dev/null 2>&1
K_HOLD=1 ks lane node --repo "$K_REPO" --lane rl --node tests --status failed --result fail --exit 1 >/dev/null 2>&1
ks lane retry --repo "$K_REPO" --lane rl --node tests >/dev/null 2>&1
with_live "$K_TMP" claude-rl-impl ks lane node --repo "$K_REPO" --lane rl --node impl --status running --agent claude-rl-impl >/dev/null 2>&1
kwait 121
ks engine tick --repo "$K_REPO" >/dev/null 2>&1
check "a retry and the working plus reviewing limit: one note" "advice: retried 1 times" "$(kl rl '[.notes[].text] | join(" ")')"
check "no question" "0" "$(kl rl '[.questions[]?] | length')"
check "it holds nothing (no needs)" "" "$(kl rl '.question')"
ks lane node --repo "$K_REPO" --lane rl --node impl --status "done" --result pass >/dev/null 2>&1
K_HOLD=1 ks lane node --repo "$K_REPO" --lane rl --node tests --status failed --result fail --exit 1 >/dev/null 2>&1
check "the retries go on while it is open" "RETRY rl impl 2" "$(ks lane retry --repo "$K_REPO" --lane rl --node tests 2>&1)"
ks engine tick --repo "$K_REPO" >/dev/null 2>&1
check "still one note of that round" "1" "$(kl rl '[.notes[] | select(.text | test("retried 1 times"))] | length')"
# Addition 11: a lane queued long before it started: the clock counts from its start (queued -> working)
ks lane new --repo "$K_REPO" --lane rq --pattern solo --idea x --gate true >/dev/null
# the engine's clock from now on: the lane's own times are real ones
K_SKEW=0
K_OLD="$(jq -rn '(now - 2000) | floor | todate')" K_START="$(jq -rn 'now | floor | todate')"
K_OLD="$K_OLD" K_START="$K_START" yq -i '.history[0] |= sub("^[^ ]+"; strenv(K_OLD)) | .history += [strenv(K_START) + " state queued -> working: start condition holds: lane a merged"]' "$K_DIR/rq.yaml"
ks lane node --repo "$K_REPO" --lane rq --node impl --status "done" --result pass >/dev/null 2>&1
K_HOLD=1 ks lane node --repo "$K_REPO" --lane rq --node tests --status failed --result fail --exit 1 >/dev/null 2>&1
ks lane retry --repo "$K_REPO" --lane rq --node tests >/dev/null 2>&1
with_live "$K_TMP" claude-rq-impl ks lane node --repo "$K_REPO" --lane rq --node impl --status running --agent claude-rq-impl >/dev/null 2>&1
kwait 61
ks engine tick --repo "$K_REPO" >/dev/null 2>&1
check "the retry clock counts from the lane's start, not its creation (Addition 11)" "0" "$(kl rq '[(.notes // [])[] | select(.text | test("^advice"))] | length')"
kwait 61
ks engine tick --repo "$K_REPO" >/dev/null 2>&1
check "past the limit from its start: the note names the time since the start" "retried 1 times in 2 min" "$(kl rq '[(.notes // [])[].text] | join(" ")')"
ks lane new --repo "$K_REPO" --lane nr --pattern solo --idea x --gate true >/dev/null
with_live "$K_TMP" claude-nr-impl ks lane node --repo "$K_REPO" --lane nr --node impl --status running --agent claude-nr-impl >/dev/null 2>&1
kwait 121
ks engine tick --repo "$K_REPO" >/dev/null 2>&1
check "a long first round with no retry gets no note" "0" "$(kl nr '[(.notes // [])[] | select(.text | test("^advice"))] | length')"


echo "== stuck: a merged lane is decided too =="
ks lane new --repo "$K_REPO" --lane mg --pattern solo --idea x --gate true >/dev/null
K_SINCE="$(date -u +%Y-%m-%dT%H:%M:%SZ)" yq -i '.state = "merged" | .state_since = strenv(K_SINCE) | .facts.pr = {"state": "MERGED"}' "$K_DIR/mg.yaml"
kwait; ks engine tick --repo "$K_REPO" --lane mg >/dev/null 2>&1
kwait; check "past the limit after the recovery: decided" "DO mg decide stuck: in merged" "$(ks engine tick --repo "$K_REPO" --lane mg 2>&1)"
check "no question" "0" "$(kl mg '[(.questions // [])[]] | length')"
rm -rf "$K_TMP"
unset -f ks kl kq
