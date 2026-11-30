#!/usr/bin/env bash
# section-stuck.sh -- sourced by run-tests.sh; do not run standalone.
# The stuck rule and the retry clock (plan E.10): past the state's limit with no progress the engine
# first does the state's recovery action, then asks the user; a paused lane never escalates; a lane
# that keeps retrying gets one advice question after the working plus reviewing limit, which holds
# nothing, while the retries go on (test_retry_loop_asks).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

K_TMP="$(mktemp -d)"
K_REPO="$K_TMP/repo"
git init -q -b main "$K_REPO" && git -C "$K_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
K_DIR="$K_REPO/.git/herdr-graph"
ks() { local s="$1"; shift; (cd "$K_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$K_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$K_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_STUCK="planning=2,working=2,reviewing=2,landable=2,merged=2,done=2" bash "$PLUGIN/scripts/$s.sh" "$@"); }
kl() { yq -r "$2" "$K_DIR/$1.yaml"; }
printf '{}' >"$K_TMP/state.json"

echo "== stuck: no progress past the limit: recovery first, then the user =="
ks lane new --repo "$K_REPO" --lane st --pattern solo --idea x --gate true >/dev/null
ks lane node --repo "$K_REPO" --lane st --node impl --status running --agent claude-st-impl >/dev/null 2>&1
check "within the limit: nothing" "" "$(ks engine tick --repo "$K_REPO" 2>&1 | grep 'stuck')"
sleep 3
out="$(ks engine tick --repo "$K_REPO" 2>&1)"
check "past the limit: the recovery action first" "DO st stuck in working" "$out"
check "it pings the running agent" "ping impl claude-st-impl" "$out"
check "no question yet" "0" "$(kl st '[.questions[] | select(.answer == null)] | length')"
check "the engine's own record is no progress: one more limit, then it asks" "ASK st stuck in working" "$(sleep 3; ks engine tick --repo "$K_REPO" 2>&1)"
check "still no progress after the recovery: the user is asked" "stuck in working" "$(kl st '[.questions[] | select(.answer == null) | .text] | join(" ")')"
ks engine tick --repo "$K_REPO" >/dev/null 2>&1
check "once" "1" "$(kl st '[.questions[] | select(.answer == null)] | length')"
ks lane new --repo "$K_REPO" --lane ps --pattern solo --idea x --gate true >/dev/null
ks engine pause --repo "$K_REPO" --lane ps >/dev/null 2>&1
sleep 3
check "a paused lane never escalates" "" "$(ks engine tick --repo "$K_REPO" 2>&1 | grep 'DO ps stuck')"

echo "== stuck: test_retry_loop_asks (the retry clock) =="
ks lane new --repo "$K_REPO" --lane rl --pattern solo --idea x --gate true >/dev/null
ks lane node --repo "$K_REPO" --lane rl --node impl --status "done" --result pass >/dev/null 2>&1
ks lane node --repo "$K_REPO" --lane rl --node tests --status failed --result fail --exit 1 >/dev/null 2>&1
ks lane retry --repo "$K_REPO" --lane rl --node tests >/dev/null 2>&1
ks lane node --repo "$K_REPO" --lane rl --node impl --status running --agent claude-rl-impl >/dev/null 2>&1
sleep 5
ks engine tick --repo "$K_REPO" >/dev/null 2>&1
check "a retry and the working plus reviewing limit: one advice question" "retried 1 times" "$(kl rl '[.questions[] | select(.kind == "advice" and .answer == null) | .text] | join(" ")')"
check "it holds nothing (no needs)" "" "$(kl rl '.question')"
ks lane node --repo "$K_REPO" --lane rl --node impl --status "done" --result pass >/dev/null 2>&1
ks lane node --repo "$K_REPO" --lane rl --node tests --status failed --result fail --exit 1 >/dev/null 2>&1
check "the retries go on while it is open" "RETRY rl impl 2" "$(ks lane retry --repo "$K_REPO" --lane rl --node tests 2>&1)"
ks engine tick --repo "$K_REPO" >/dev/null 2>&1
check "still one advice question" "1" "$(kl rl '[.questions[] | select(.kind == "advice" and .answer == null)] | length')"
ks lane node --repo "$K_REPO" --lane rl --node impl --status "done" --result pass >/dev/null 2>&1
ks lane node --repo "$K_REPO" --lane rl --node tests --status "done" --result pass >/dev/null 2>&1
ks lane node --repo "$K_REPO" --lane rl --node review --status "done" --result pass >/dev/null 2>&1
ks engine tick --repo "$K_REPO" >/dev/null 2>&1
check "withdrawn when the lane is landable" "0" "$(kl rl '[.questions[] | select(.kind == "advice" and .answer == null)] | length')"
ks lane new --repo "$K_REPO" --lane nr --pattern solo --idea x --gate true >/dev/null
ks lane node --repo "$K_REPO" --lane nr --node impl --status running --agent claude-nr-impl >/dev/null 2>&1
sleep 5
ks engine tick --repo "$K_REPO" >/dev/null 2>&1
check "a long first round with no retry gets no advice question" "0" "$(kl nr '[.questions[] | select(.kind == "advice")] | length')"

rm -rf "$K_TMP"
unset -f ks kl
