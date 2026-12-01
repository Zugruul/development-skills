#!/usr/bin/env bash
# section-investigatedone.sh -- sourced by run-tests.sh; do not run standalone.
# A finished agent's RESULT line on a running node never sits: the engine records an investigator's
# (or planner's) pass whose report file exists and moves the lane to DONE, never CLOSED (even with
# auto-close on); any other finished RESULT is a DO line "record <node> <result> <ref>". On DONE each
# line of the report's "## Action items" section becomes one session need (--lane, --ref the report),
# once, and the DONE lane shows "N action items open" until the user resolved them all.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

I_TMP="$(mktemp -d)"
I_REPO="$I_TMP/repo"
git init -q -b main "$I_REPO" && git -C "$I_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
ix() { local s="$1"; shift; (cd "$I_REPO" && env -u HERDR_PANE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$I_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$I_TMP/config" bash "$PLUGIN/scripts/$s.sh" "$@"); }
I_DIR="$I_REPO/.git/herdr-graph"
# finished agents: their screens show nothing in the background
jq -cn '{agents: {graph: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "working"},
    "claude-inv": {name: "claude-inv", pane_id: "w2:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"},
    "claude-gone": {name: "claude-gone", pane_id: "w3:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"},
    "claude-impl": {name: "claude-impl", pane_id: "w4:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"}}}' >"$I_TMP/state.json"
ix session set --key pane --value w1:p1 >/dev/null
ix session set --key orchestrator --value graph >/dev/null
iclaim() { # lane node ref [result]: the node's hook claim of this run (scripts/hook.sh writes it)
    local run
    run="$(ix lane show --repo "$I_REPO" --lane "$1" --json | jq -r --arg n "$2" '.nodes[$n].run')"
    mkdir -p "$I_DIR/claims/$1"
    jq -cn --arg r "$run" --arg ref "$3" --arg res "${4:-pass}" '{kind: "result", result: $res, ref: $ref, name: "", line: "", source: "stop-hook", run: $r, at: "2026-12-01T00:00:00Z"}' >"$I_DIR/claims/$1/$2.json"
}
I_REPORT="$I_TMP/inv-report.md"
cat >"$I_REPORT" <<'EOF'
# Why the lane stayed WORKING

The answer.

## Action items
- new-lane | Record finished reports in the engine | the orchestrator missed the RESULT line | -
- add-to-lane | Show open items on DONE lanes | the panel hides them | stuck-lanes
- none of this line is an item

## Unknown
Nothing.
EOF

echo "== investigate done: a finished investigator's pass with its report is recorded by the engine =="
ix session autoclose on >/dev/null
ix lane new --repo "$I_REPO" --lane inv --pattern investigate --idea "why WORKING" --owner graph >/dev/null
ix lane node --repo "$I_REPO" --lane inv --node investigate --status running --goal "find it" --agent claude-inv --output "$I_REPORT" >/dev/null
iclaim inv investigate "$I_REPORT"
I_OUT="$(ix engine tick --repo "$I_REPO" --no-gh 2>&1)"
check "the engine records it" "DID inv recorded investigate pass $I_REPORT" "$I_OUT"
I_LANE="$(ix lane show --repo "$I_REPO" --lane inv --json)"
check "the node is done with the report" "done pass $I_REPORT" "$(jq -r '"\(.nodes.investigate.status) \(.nodes.investigate.result) \(.nodes.investigate.ref)"' <<<"$I_LANE")"
check "the lane is DONE" "done" "$(jq -r .state <<<"$I_LANE")"
check "not closed under auto-close: the lane file stays open" "yes" "$([ -f "$I_DIR/inv.yaml" ] && echo yes)"
check_absent "no close ran" "under auto-close" "$I_OUT"

echo "== investigate done: each action item is one session need, added once =="
I_NEEDS="$(ix session show --json | jq -c '[.needs[] | select(.lane == "inv")]')"
check_rc "three items: a line without a kind is other" 3 "$(jq length <<<"$I_NEEDS")"
check "a new-lane item" "new-lane: Record finished reports in the engine" "$(jq -r '.[].title' <<<"$I_NEEDS")"
check "an add-to-lane item names its lane" "lane stuck-lanes" "$(jq -r '.[].text' <<<"$I_NEEDS")"
check "an unknown kind is other" "other: none of this line is an item" "$(jq -r '.[].title' <<<"$I_NEEDS")"
check "each holds the report as ref" "$I_REPORT" "$(jq -r '[.[].ref] | unique | join(",")' <<<"$I_NEEDS")"
check "each holds a prompt to act on it" "Start a lane for action item: Record finished reports in the engine" "$(jq -r '.[].prompts[]?' <<<"$I_NEEDS")"
ix engine tick --repo "$I_REPO" --no-gh >/dev/null 2>&1
check_rc "a second tick adds none" 3 "$(ix session show --json | jq '[.needs[] | select(.lane == "inv")] | length')"

echo "== investigate done: the DONE lane shows its open action items until all are resolved =="
check "the view counts them" "3 action items open" "$(jq -r '.[] | select(.lane == "inv") | .attention[]' "$I_DIR/view.json")"
check "status shows them" "3 action items open" "$(ix status --text --repo "$I_REPO" 2>&1)"
ix session del --list needs --id "$(jq -r '.[0].id' <<<"$I_NEEDS")" >/dev/null
ix engine tick --repo "$I_REPO" --no-gh >/dev/null 2>&1
check "one resolved" "2 action items open" "$(jq -r '.[] | select(.lane == "inv") | .attention[]' "$I_DIR/view.json")"
ix session del --list needs --lane inv >/dev/null
ix engine tick --repo "$I_REPO" --no-gh >/dev/null 2>&1
check_absent "all resolved: no line" "action item" "$(jq -r '.[] | select(.lane == "inv") | .attention[]' "$I_DIR/view.json")"
check "still not closed" "done" "$(yq -r .state "$I_DIR/inv.yaml" 2>/dev/null)"
ix session autoclose off >/dev/null

echo "== investigate done: a pass without its report file is a DO line =="
ix lane new --repo "$I_REPO" --lane inv2 --pattern investigate --idea "x" --owner graph >/dev/null
ix lane node --repo "$I_REPO" --lane inv2 --node investigate --status running --goal "find it" --agent claude-gone >/dev/null
iclaim inv2 investigate "$I_TMP/missing.md"
I_OUT="$(ix engine tick --repo "$I_REPO" --no-gh 2>&1)"
check "the tick says record it" "DO inv2 record investigate pass $I_TMP/missing.md" "$I_OUT"
check "the node still runs" "running" "$(yq -r .nodes.investigate.status "$I_DIR/inv2.yaml")"

echo "== investigate done: an implementer's finished RESULT is a DO line, never recorded by the engine =="
ix lane new --repo "$I_REPO" --lane fix --pattern solo --idea "x" --owner graph --gate true >/dev/null
ix lane node --repo "$I_REPO" --lane fix --node impl --status running --goal "find it" --agent claude-impl >/dev/null
iclaim fix impl abc1234
I_OUT="$(ix engine tick --repo "$I_REPO" --no-gh 2>&1)"
check "the tick says record it" "DO fix record impl pass abc1234" "$I_OUT"
check "the engine did not record it" "running" "$(yq -r .nodes.impl.status "$I_DIR/fix.yaml")"
iclaim fix impl "checks failed" fail
check "a fail too" "DO fix record impl fail" "$(ix engine tick --repo "$I_REPO" --no-gh 2>&1)"

echo "== investigate done: a planner's pass with its draft is recorded too =="
printf "nodes: {}\n" >"$I_TMP/plan.yaml"
ix lane new --repo "$I_REPO" --lane pl --pattern plan --idea "x" --owner graph >/dev/null
ix lane node --repo "$I_REPO" --lane pl --node plan --status running --goal "draft it" --agent claude-gone >/dev/null
iclaim pl plan "$I_TMP/plan.yaml"
check "recorded" "DID pl recorded plan pass $I_TMP/plan.yaml" "$(ix engine tick --repo "$I_REPO" --no-gh 2>&1)"
check "the plan lane is DONE" "done" "$(yq -r .state "$I_DIR/pl.yaml")"

rm -rf "$I_TMP"
unset -f ix iclaim
