#!/usr/bin/env bash
# section-start.sh -- sourced by run-tests.sh; do not run standalone.
# The engine starts what is ready (plan E.5): engine.sh start for an agent node (one code path for
# the tick and the chat: claim, kind, cap, the G.6 creates, the raw-text brief, the node running),
# a gate through gate.sh --detach when the lane has a gate pane, a DO line otherwise, and under AFK
# with auto-merge a human node gets a second-opinion DO line instead of a wait.
# test_engine_starts_agent, test_node_start_claim, test_gate_start_modes.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

E_TMP="$(mktemp -d)"
E_REPO="$E_TMP/repo"
git init -q -b main "$E_REPO" && git -C "$E_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
E_DIR="$E_REPO/.git/herdr-graph"
E_BIN="$E_TMP/bin" && mkdir -p "$E_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$E_BIN/$k"; chmod +x "$E_BIN/$k"; done
es() { local s="$1"; shift; (cd "$E_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$E_TMP/config" PATH="$FIX/stub-herdr:$E_BIN:$PATH" HERDR_STUB_DIR="$E_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_RESTORE_WAIT=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
el() { yq -r "$2" "$E_DIR/$1.yaml"; }
est() { printf '%s' "$1" >"$E_TMP/state.json"; : >"$E_TMP/calls.log"; }
est '{}'
elane() { # lane pattern [lane.sh new args]: a lane whose checkout the engine owns (workspace w-<lane>)
    es lane new --repo "$E_REPO" --lane "$1" --pattern "$2" --idea "build the $1 thing" --gate true --branch "feat/$1" "${@:3}" >/dev/null
    # recorded as the engine's own write: no tick starts the node before the test does
    (cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$E_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$E_REPO" >/dev/null)
}

echo "== start: test_engine_starts_agent (E.5, S3) =="
elane s1 solo
out="$(es engine start --repo "$E_REPO" --lane s1 --node impl 2>&1)"; rc=$?
check_rc "engine.sh start starts the node" 0 "$rc"
check "a tab in the lane's workspace" "tab create --workspace w-s1" "$(cat "$E_TMP/calls.log")"
check "then the agent, of the kind kind.sh picks" "agent start claude-s1-impl --kind claude" "$(cat "$E_TMP/calls.log")"
check "the tab and the agent are owned, each intent first" "own tab creating|own tab entry 2: created|own agent creating|own agent entry 3: created" "$(el s1 '[.history[] | capture("(?<o>own (tab|agent) (creating|entry [0-9]+: created))").o] | join("|")')"
check "the agent entry has its pane" "claude-s1-impl w-s1:p12" "$(el s1 '.owned[] | select(.kind == "agent") | "\(.name) \(.pane)"')"
check "the node runs with its agent, tab and kind" "running claude-s1-impl w-s1:t2 claude" "$(el s1 '.nodes.impl | "\(.status) \(.agent) \(.tab) \(.kind)"')"
brief="$(jq -r '.agents["claude-s1-impl"].last_prompt' "$E_TMP/state.json")"
check "the brief is raw text: the role brief" "$(sed -n '/^---$/,/^---$/!p' "$PLUGIN/roles/implementer.md" | grep -m1 .)" "$brief"
check "then the node brief with {idea} filled" "build the s1 thing" "$brief"
check "the agent's environment has no HERDR_GRAPH_IN_TICK" "env -u HERDR_GRAPH_IN_TICK" "$(grep -n 'agent start' "$PLUGIN/scripts/engine.sh")"
elane s2 solo
est '{"start": "fail"}'
out="$(es engine start --repo "$E_REPO" --lane s2 --node impl 2>&1)"; rc=$?
check_rc "a failed start" 1 "$rc"
check "is a DO line for the chat, with why" "DO s2 start impl implementer; why:" "$out"
check "the node is waiting again" "waiting" "$(el s2 .nodes.impl.status)"
: >"$E_TMP/calls.log"
es engine tick --repo "$E_REPO" >/dev/null 2>&1
check_absent "the tick does not start it again while the DO line is open" "agent start claude-s2" "$(cat "$E_TMP/calls.log")"
est '{}'
check "the chat's run of the same command starts it" "STARTED s2 impl claude-s2-impl" "$(es engine start --repo "$E_REPO" --lane s2 --node impl 2>&1)"
echo "== start: the brief text is sent as it is (no printf format) =="
es lane new --repo "$E_REPO" --lane s9 --pattern solo --idea 'Keep 50% complete, keep %s and % c, a back\slash and \n as text.' --gate true --branch feat/s9 >/dev/null
(cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$E_REPO" --lane s9 --kind worktree --id x --workspace w-s9 --path "$E_REPO" >/dev/null)
est '{}'
es engine start --repo "$E_REPO" --lane s9 --node impl >/dev/null 2>&1
s9f="$(find "$E_DIR/reports" -name 's9-impl-*.brief.md' 2>/dev/null | head -1)"
check "the brief file has the task word for word" 'Keep 50% complete, keep %s and % c, a back\slash and \n as text.' "$(cat "$s9f" 2>/dev/null)"
check_rc "the brief file has no NUL byte" 0 "$(tr -cd '\000' <"$s9f" 2>/dev/null | wc -c | tr -d ' ')"
check "the sent brief has the task word for word" 'Keep 50% complete, keep %s and % c, a back\slash and \n as text.' "$(jq -r '.agents["claude-s9-impl"].last_prompt' "$E_TMP/state.json")"
check "the sent brief ends with the brief section" "## Brief" "$(jq -r '.agents["claude-s9-impl"].last_prompt' "$E_TMP/state.json")"
elane s3 solo
check "cap reached: no start" "WAIT s3 agent cap 1 reached" "$(HERDR_GRAPH_CAP=1 es engine start --repo "$E_REPO" --lane s3 --node impl 2>&1)"

echo "== start: a node's brief names the files of the nodes it needs =="
# a preview lane's review must read the plan, not search the checkout for it
elane p1 preview
mkdir -p "$E_DIR/reports"
printf '# plan\n' >"$E_DIR/reports/p1-plan-20260101T000000.md"
es lane node --repo "$E_REPO" --lane p1 --node plan --status running --agent claude-p1-plan >/dev/null
es lane node --repo "$E_REPO" --lane p1 --node plan --status "done" --result pass --ref "$E_DIR/reports/p1-plan-20260101T000000.md" >/dev/null
es engine start --repo "$E_REPO" --lane p1 --node review >/dev/null 2>&1
brief="$(jq -r --arg a "$(el p1 .nodes.review.agent)" '.agents[$a].last_prompt' "$E_TMP/state.json")"
check "the review brief has an inputs section" "## Inputs" "$brief"
check "it names the plan node's file" "- plan: $E_DIR/reports/p1-plan-20260101T000000.md" "$brief"
check "the inputs come before the brief text" "## Inputs" "$(sed -n '/^## Inputs/,/^## Brief/p' <<<"$brief")"
# a need whose result names no file: its newest report in the lane's reports folder
elane p2 preview
printf '# old\n' >"$E_DIR/reports/p2-plan-20260101T000000.md"
printf '# new\n' >"$E_DIR/reports/p2-plan-20260102T000000.md"
printf 'brief\n' >"$E_DIR/reports/p2-plan-20260103T000000.brief.md"
es lane node --repo "$E_REPO" --lane p2 --node plan --status running --agent claude-p2-plan >/dev/null
es lane node --repo "$E_REPO" --lane p2 --node plan --status "done" --result pass >/dev/null
es engine start --repo "$E_REPO" --lane p2 --node review >/dev/null 2>&1
brief="$(jq -r --arg a "$(el p2 .nodes.review.agent)" '.agents[$a].last_prompt' "$E_TMP/state.json")"
check "without a ref: the need's newest report" "- plan: $E_DIR/reports/p2-plan-20260102T000000.md" "$brief"
# a node with no needs gets no inputs section
check_absent "a node without needs: no inputs section" "## Inputs" "$(jq -r '.agents["claude-s1-impl"].last_prompt' "$E_TMP/state.json" 2>/dev/null)"

echo "== start: the tick starts a ready agent node =="
elane s4 solo
es engine tick --repo "$E_REPO" >/dev/null 2>&1
check "the tick started impl" "running claude-s4-impl" "$(el s4 '.nodes.impl | "\(.status) \(.agent)"')"
es lane new --repo "$E_REPO" --lane s5 --pattern solo --idea x --gate true >/dev/null
out="$(es engine tick --repo "$E_REPO" 2>&1)"
check "a lane with no owned checkout: a DO line, no start" "DO s5 start impl implementer; why: the lane owns no workspace" "$out"

echo "== start: test_node_start_claim (E.5) =="
elane c1 solo
est '{"busy": 2}'
( es engine start --repo "$E_REPO" --lane c1 --node impl >"$E_TMP/c1a" 2>&1 & es engine start --repo "$E_REPO" --lane c1 --node impl >"$E_TMP/c1b" 2>&1 & wait )
check "two starts at once: one agent" "1" "$(grep -c 'agent start claude-c1-impl' "$E_TMP/calls.log" | awk '{print ($1 >= 1) ? 1 : 0}')"
check "the other is refused" "STARTED: impl" "$(cat "$E_TMP/c1a" "$E_TMP/c1b")"
elane c2 solo
sleep 30 & starter=$!
es lane claim --repo "$E_REPO" --lane c2 --node impl --pid "$starter" >/dev/null
check "ready.sh does not list a starting node" "NOTHING READY" "$(es ready --repo "$E_REPO" --lane c2)"
kill "$starter" 2>/dev/null; wait "$starter" 2>/dev/null
es engine tick --repo "$E_REPO" >/dev/null 2>&1
check "a claim whose pid is dead is cleared by the next tick" "claude-c2-impl" "$(el c2 '.nodes.impl.agent // "none"')"
elane c3 solo
est "$(jq -cn --arg c "$E_REPO" '{agents: {x: {name: "mine", pane_id: "w9:p1", agent: "claude", agent_status: "working", cwd: $c}}}')"
out="$(es engine start --repo "$E_REPO" --lane c3 --node impl 2>&1)"
check "an agent not started by the engine in the checkout: no start" "WAIT c3 an agent not started by the engine works in the checkout (mine, pane w9:p1)" "$out"
check_absent "no agent started" "agent start" "$(cat "$E_TMP/calls.log")"
check "the claim is cleared" "waiting" "$(el c3 .nodes.impl.status)"
est '{}'

echo "== start: test_gate_start_modes (E.5, S7) =="
elane g1 solo
es lane node --repo "$E_REPO" --lane g1 --node impl --status "done" --result pass >/dev/null 2>&1
out="$(es engine tick --repo "$E_REPO" 2>&1)"
check "no gate pane: a DO line" "DO g1 gate tests" "$out"
check_absent "and no gate.sh run" "gate.sh --exec" "$(cat "$E_TMP/calls.log")"
# written as the engine's own write, so no tick runs before the one below
(cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" set --repo "$E_REPO" --lane g1 --key gate_pane --value w-g1:p5 >/dev/null)
printf '{"pane_exec": false}' >"$E_TMP/state.json"; : >"$E_TMP/calls.log"
out="$(es engine tick --repo "$E_REPO" 2>&1)"
check "a recorded gate pane: the tick starts the gate" "DID g1 gate tests started" "$out"
check "through gate.sh in that pane" "pane run w-g1:p5" "$(cat "$E_TMP/calls.log")"

echo "== start: a human node under AFK with auto-merge (E.5, M3) =="
cat >"$E_TMP/hp.yaml" <<'YAML'
when: "x"
nodes:
  impl: {agent: implementer, access: write, brief: "{idea}"}
  tests: {gate: "{gate}", needs: [impl]}
  ok: {human: "Ship it?", needs: [tests]}
done: [draft-pr, {gate: tests}]
YAML
es lane new --repo "$E_REPO" --lane h1 --pattern-file "$E_TMP/hp.yaml" --idea x --gate true >/dev/null
for n in impl tests; do es lane node --repo "$E_REPO" --lane h1 --node "$n" --status "done" --result pass >/dev/null 2>&1; done
out="$(es engine tick --repo "$E_REPO" 2>&1)"
check "AFK off: the chat asks the question" "DO h1 ask ok: Ship it?" "$out"
es lane new --repo "$E_REPO" --lane h2 --pattern-file "$E_TMP/hp.yaml" --idea x --gate true >/dev/null
es session afk on >/dev/null 2>&1; es session automerge on --repo "$E_REPO" --lane h2 >/dev/null 2>&1
for n in impl tests; do es lane node --repo "$E_REPO" --lane h2 --node "$n" --status "done" --result pass >/dev/null 2>&1; done
out="$(es engine tick --repo "$E_REPO" 2>&1)"
check "AFK and auto-merge on: a second opinion decides" "DO h2 second-opinion ok" "$out"
check "never a question" "0" "$(el h2 '.questions | length')"
es session afk off >/dev/null 2>&1

rm -rf "$E_TMP"
unset -f es el est elane
