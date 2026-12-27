#!/usr/bin/env bash
# section-investigatedone.sh -- sourced by run-tests.sh; do not run standalone.
# A finished agent's RESULT line on a running node never sits: the engine records an investigator's
# (or planner's) pass whose report file exists and moves the lane to DONE, never CLOSED (even with
# auto-close on); any other finished RESULT is a DO line "record <node> <result> <ref>". On DONE the
# report's "## Action items" are handled once: the items marked with a reason ([user:access]) are ONE grouped
# session need per lane (--group, --lane, --ref the report, one prompt per item), all others are ONE lane that
# starts (section-noqueueitems.sh), never one per item. An item already answered or decided, or the idea of a
# closed lane, is skipped, and the DONE lane shows "N action items open" until the user resolved them.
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
# the repository's own gate: a build lane of the items starts by itself
mkdir -p "$I_REPO/.herdr-graph"; printf 'gate: git --version\n' >"$I_REPO/.herdr-graph/settings.yaml"
ix session ci-local on --repo "$I_REPO" >/dev/null 2>&1
I_REPORT="$I_TMP/inv-report.md"
cat >"$I_REPORT" <<'EOF'
# Why the lane stayed WORKING

The answer.

## Action items
- [user:access] new-lane | Record finished reports in the engine | the orchestrator missed the RESULT line | -
- [user:access] add-to-lane | Show open items on DONE lanes | the panel hides them | stuck-lanes
- none of this line is an item
- [agent] other | Read the herdr-app mod API | read-only research | -
- [agent:fast] other | Fix the engine doc wording | a small doc fix | -
- [user] new-lane | Follow up round 3 findings | already decided by the user | -

## Unknown
Nothing.
EOF

echo "== investigate done: a finished investigator's pass with its report is recorded by the engine =="
ix session autoclose on >/dev/null
ix session add --list standing --text "Follow up round 3 findings: the user decided it, after the merge" >/dev/null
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

echo "== investigate done: a lane file above 128 KiB (long notes) is recorded too =="
# Linux refuses one exec argument above 128 KiB: the lane JSON never goes on a command line
ix lane new --repo "$I_REPO" --lane big --pattern investigate --idea "a long lane" --owner graph >/dev/null
ix lane node --repo "$I_REPO" --lane big --node investigate --status running --goal "find it" --agent claude-gone --output "$I_REPORT" >/dev/null
# (from a file: an argument or an environment string has the same 128 KiB limit)
jq -cn --arg p "$(printf 'padding %.0s' $(seq 1 120))" '[range(0; 220) | {at: "2026-01-01T00:00:00Z", text: $p}]' >"$I_TMP/pad.json"
P="$I_TMP/pad.json" yq -i '.notes = ((.notes // []) + load(strenv(P)))' "$I_DIR/big.yaml"
check "the lane file is above 200 KB" "yes" "$([ "$(wc -c <"$I_DIR/big.yaml")" -gt 200000 ] && echo yes || echo no)"
iclaim big investigate "$I_REPORT"
check "the engine records the big lane's pass" "DID big recorded investigate pass $I_REPORT" "$(ix engine tick --repo "$I_REPO" --lane big --no-gh 2>&1)"

echo "== investigate done: the user items are one grouped session need, added once =="
I_NEEDS="$(ix session show --json | jq -c '[.needs[] | select(.lane == "inv")]')"
check_rc "one NEEDS YOU entry for the lane" 1 "$(jq length <<<"$I_NEEDS")"
check "titled with the count and the lane" "2 action items from lane inv" "$(jq -r '.[0].title' <<<"$I_NEEDS")"
check "a grouped entry" "true" "$(jq -r '.[0].group' <<<"$I_NEEDS")"
check "the report once, as ref" "$I_REPORT" "$(jq -r '.[0].ref' <<<"$I_NEEDS")"
I_P="$(jq -r '.[0].prompts[]' <<<"$I_NEEDS")"
check "one short line per item: kind and title" "new-lane: Record finished reports in the engine (action item of lane inv)" "$I_P"
check "an add-to-lane item names its lane" "add-to-lane: Show open items on DONE lanes (action item of lane inv, target lane stuck-lanes)" "$I_P"
check_absent "an agent item is no NEEDS YOU line" "herdr-app mod API" "$I_P"
check_absent "nor an item already decided" "round 3" "$I_P"
check "the decided item is skipped" "DID inv action item skipped: already answered or decided: Follow up round 3 findings" "$I_OUT"
check "the others are one lane that starts, no fast one: not each item is [agent:fast]" "solo now" "$(ix lane show --repo "$I_REPO" --lane inv-work --json | jq -r '"\(.pattern) \(.queue.after)"')"
I_BRIEF="$(yq -r '.queue.brief // ""' "$I_DIR/inv-work.yaml")"
check "its brief names the report" "$I_REPORT" "$(cat "$I_BRIEF" 2>/dev/null)"
check "a line with no marker is in it" "none of this line is an item" "$(cat "$I_BRIEF" 2>/dev/null)"
check "and so is the agent item" "Read the herdr-app mod API" "$(cat "$I_BRIEF" 2>/dev/null)"
check_absent "no lane per item" "inv-item" "$(ls "$I_DIR")"
ix engine tick --repo "$I_REPO" --no-gh >/dev/null 2>&1
check_rc "a second tick adds none" 1 "$(ix session show --json | jq '[.needs[] | select(.lane == "inv")] | length')"

echo "== investigate done: the DONE lane shows its open action items until all are resolved =="
check "the view counts the grouped items" "2 action items open" "$(jq -r '.[] | select(.lane == "inv") | .attention[]' "$I_DIR/view.json")"
check "status shows them" "2 action items open" "$(ix status --text --repo "$I_REPO" 2>&1)"
ix session del --list needs --lane inv >/dev/null
ix engine tick --repo "$I_REPO" --no-gh >/dev/null 2>&1
check_absent "all resolved: no line" "action item" "$(jq -r '.[] | select(.lane == "inv") | .attention[]' "$I_DIR/view.json")"
check "still not closed" "done" "$(yq -r .state "$I_DIR/inv.yaml" 2>/dev/null)"
ix session autoclose off >/dev/null

echo "== investigate done: three agent items are one lane; a split is recorded, never lanes =="
ix lane new --repo "$I_REPO" --lane oldport --pattern solo --idea "Port the cache" --owner graph --gate true >/dev/null
ix engine close --lane oldport --repo "$I_REPO" --force --yes --text "the test closes it" >/dev/null 2>&1
check "the covering lane is closed" "closed" "$(yq -r .state "$I_DIR/closed/oldport.yaml" 2>/dev/null)"
I_REPORT3="$I_TMP/three-report.md"
cat >"$I_REPORT3" <<'R3'
# Three parts

## Action items
- [agent] new-lane | Add the parser | part one | -
- [agent] new-lane | Add the writer | part two | -
- [agent] new-lane | Add the docs | part three | -
- [agent] new-lane | Port the cache | merged already | -

## Split suggestion
- the parser | independent, lands alone
- the writer and the docs | a large diff

## Unknown
Nothing.
R3
ix lane new --repo "$I_REPO" --lane three --pattern investigate --idea "three parts" --owner graph >/dev/null
ix lane node --repo "$I_REPO" --lane three --node investigate --status running --goal "find it" --agent claude-gone --output "$I_REPORT3" >/dev/null
iclaim three investigate "$I_REPORT3"
I_OUT="$(ix engine tick --repo "$I_REPO" --lane three --no-gh 2>&1)"
check "the item a closed lane covers is skipped" "DID three action item skipped: already answered or decided: Port the cache" "$I_OUT"
check "three items: one lane" "as lane three-work" "$I_OUT"
check_rc "exactly one follow-up lane" 1 "$(find "$I_DIR" -maxdepth 1 -name 'three-*.yaml' | wc -l | tr -d ' ')"
I_BRIEF="$(yq -r '.queue.brief // ""' "$I_DIR/three-work.yaml")"
check "the brief lists item 1" "1. Add the parser" "$(cat "$I_BRIEF" 2>/dev/null)"
check "the brief lists item 2" "2. Add the writer" "$(cat "$I_BRIEF" 2>/dev/null)"
check "the brief lists item 3" "3. Add the docs" "$(cat "$I_BRIEF" 2>/dev/null)"
check_absent "the brief leaves out the skipped item" "Port the cache" "$(cat "$I_BRIEF" 2>/dev/null)"
check "no NEEDS YOU entry" "0" "$(ix session show --json | jq '[.needs[]? | select(.lane == "three")] | length')"
check "the split is a recorded decision: one lane" "one lane" "$(ix decide list --json | jq -r '.[] | select(.lane == "three" and .class == "split") | .what')"

echo "== investigate done: a pass without its report file is a DO line =="
ix lane new --repo "$I_REPO" --lane inv2 --pattern investigate --idea "x" --owner graph >/dev/null
ix lane node --repo "$I_REPO" --lane inv2 --node investigate --status running --goal "find it" --agent claude-gone >/dev/null
iclaim inv2 investigate "$I_TMP/missing.md"
I_OUT="$(ix engine tick --repo "$I_REPO" --no-gh 2>&1)"
check "the tick says record it" "DO inv2 record investigate pass $I_TMP/missing.md" "$I_OUT"
check "the node still runs" "running" "$(yq -r .nodes.investigate.status "$I_DIR/inv2.yaml")"

echo "== investigate done: an implementer's pass without its pushed head and pull request is a DO line =="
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

echo "== investigate done: a marked lane's action items go through the placeholders (data rules, phase 6) =="
I_PREP="$I_TMP/pinv-report.md"
printf '# Why\n\nThe answer.\n\n## Action items\n- new-lane | Call back jane.roewen@example.org about the intake | she asked | -\n' >"$I_PREP"
ix lane new --repo "$I_REPO" --lane pinv --pattern investigate --idea "why it failed" --owner graph >/dev/null
ix lane mark --repo "$I_REPO" --lane pinv --tags phi --from "test" >/dev/null
ix lane node --repo "$I_REPO" --lane pinv --node investigate --status "done" --result pass --ref "$I_PREP" >/dev/null
I_OUT="$(ix engine tick --repo "$I_REPO" --lane pinv --no-gh 2>&1)"
I_P="$(ix session show --json | jq -r '[.needs[] | select(.lane == "pinv")][0].prompts[]?')"
check "marked: the action item is a NEEDS YOU line" "new-lane: Call back" "$I_P"
check "marked: with the placeholder" "[email]" "$I_P"
check_absent "marked: no raw value in the session" "jane.roewen" "$(ix session show --json)"
check_absent "marked: nor in the tick output" "jane.roewen" "$I_OUT"

rm -rf "$I_TMP"
unset -f ix iclaim
