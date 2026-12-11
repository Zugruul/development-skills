#!/usr/bin/env bash
# section-start.sh -- sourced by run-tests.sh; do not run standalone.
# The engine starts what is ready (plan E.5): engine.sh start for an agent node (one code path for
# the tick and the chat: claim, kind, cap, the G.6 creates, the raw-text brief, the node running),
# a gate of "true" passing at once, a gate through gate.sh --detach in its gate pane (opened by the
# engine when the lane has none), and under AFK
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
out="$(export CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40; es engine start --repo "$E_REPO" --lane s1 --node impl 2>&1)"; rc=$?
check_rc "engine.sh start starts the node" 0 "$rc"
check "a tab in the lane's workspace" "tab create --workspace w-s1" "$(cat "$E_TMP/calls.log")"
check "every lane agent carries the lane-agent mark, also with no profile (data requests)" "--env HERDR_GRAPH_LANE_AGENT=1" "$(grep "tab create" "$E_TMP/calls.log")"
check "then the agent, of the kind kind.sh picks" "agent start claude-s1-impl --kind claude" "$(cat "$E_TMP/calls.log")"
check_absent "an override the orchestrator inherits never reaches the lane agent" "inherited CLAUDE_AUTOCOMPACT_PCT_OVERRIDE" "$(cat "$E_TMP/calls.log")"
check "the lane agent starts with the override cleared" "-- --settings {\"idleCompaction\":false,\"env\":{\"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE\":\"\"}}" "$(grep 'agent start claude-s1-impl' "$E_TMP/calls.log")"
check "the tab and the agent are owned, each intent first" "own tab creating|own tab entry 2: created|own agent creating|own agent entry 3: created" "$(el s1 '[.history[] | capture("(?<o>own (tab|agent) (creating|entry [0-9]+: created))").o] | join("|")')"
check "the agent entry has its pane" "claude-s1-impl w-s1:p12" "$(el s1 '.owned[] | select(.kind == "agent") | "\(.name) \(.pane)"')"
check "the node runs with its agent, tab and kind" "running claude-s1-impl w-s1:t2 claude" "$(el s1 '.nodes.impl | "\(.status) \(.agent) \(.tab) \(.kind)"')"
brief="$(jq -r '.agents["claude-s1-impl"].last_prompt' "$E_TMP/state.json")"
check "the brief is raw text: the role brief" "$(sed -n '/^---$/,/^---$/!p' "$PLUGIN/roles/implementer.md" | grep -m1 .)" "$brief"
check "then the node brief with {idea} filled" "build the s1 thing" "$brief"
check "the agent's environment has no HERDR_GRAPH_IN_TICK" "hx -u HERDR_GRAPH_IN_TICK" "$(grep -n 'agent start' "$PLUGIN/scripts/engine.sh")"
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

echo "== start: a fast lane's implementer brief says to push and open the draft pull request, with its run id =="
elane f1 fast
es engine start --repo "$E_REPO" --lane f1 --node impl >/dev/null 2>&1
brief="$(jq -r '.agents["claude-f1-impl"].last_prompt' "$E_TMP/state.json" 2>/dev/null)"
check "the fast brief has a pull request section" "## Pull request"$'\n'"You open the draft pull request" "$brief"
check "it pushes the lane branch" 'git push -u origin HEAD:refs/heads/feat/f1' "$brief"
check "and opens the draft pull request" "gh pr create --draft" "$brief"
check "the brief gives the node's run id" "Run id: $(el f1 .nodes.impl.run)" "$brief"
check "the run id is a real one" "true" "$(el f1 '(.nodes.impl.run // "") != ""')"
check "the brief text stays last" "## Brief" "$(sed -n '/^## Pull request/,$p' <<<"$brief" | grep '^## ' | tail -1)"
check_absent "a solo implementer (no pr node) gets no pull request section" "You open the draft pull request" "$(cat "$(find "$E_DIR/reports" -name 's1-impl-*.brief.md' | head -1)")"
check "the solo brief gives its run id too" "Run id: " "$(cat "$(find "$E_DIR/reports" -name 's1-impl-*.brief.md' | head -1)")"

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
echo "== start: a start whose process is gone is taken over and resumed (Addition 8) =="
# the start stopped after it created the agent: the node is starting, its claimer is gone, the
# agent of the node's engine name sits idle in the checkout with no brief
elane c4 solo
sleep 30 & starter=$!
es lane claim --repo "$E_REPO" --lane c4 --node impl --pid "$starter" >/dev/null
(cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$E_REPO" --lane c4 --kind agent --intent --id claude-c4-impl >/dev/null)
kill "$starter" 2>/dev/null; wait "$starter" 2>/dev/null
est "$(jq -cn --arg c "$E_REPO" '{agents: {"claude-c4-impl": {name: "claude-c4-impl", pane_id: "w-c4:p12", agent: "claude", agent_status: "idle", cwd: $c}}}')"
out="$(es engine start --repo "$E_REPO" --lane c4 --node impl 2>&1)"
check "engine.sh start takes over a claim whose process is gone" "STARTED c4 impl claude-c4-impl" "$out"
check_absent "it is not refused as started" "STARTED: impl" "$out"
check "the history says the claim was taken over" "impl claim of gone process $starter taken over" "$(el c4 '.history | join("\n")')"
check_absent "no second agent is started" "agent start claude-c4-impl" "$(cat "$E_TMP/calls.log")"
check "the agent the gone start created gets the brief" "build the c4 thing" "$(jq -r '.agents["claude-c4-impl"].last_prompt // ""' "$E_TMP/state.json")"
check "the node runs with it" "running claude-c4-impl" "$(el c4 '.nodes.impl | "\(.status) \(.agent)"')"
check "the gone start's creating agent entry is settled, so it never holds a release (Addition 12)" "0" "$(el c4 '[.owned[] | select(.kind == "agent" and .status == "creating")] | length')"
check "as a half-finished start" "half-finished start" "$(el c4 '[.owned[] | select(.kind == "agent" and .status == "failed") | .error] | join(" ")')"
# a claim that names no process (pid 0: kill -0 0 signals the whole group) is no live claim
elane c5 solo
es lane claim --repo "$E_REPO" --lane c5 --node impl --pid 0 >/dev/null
est '{}'
es engine tick --repo "$E_REPO" >/dev/null 2>&1
check "a claim with no process is released by the next tick and the node starts" "running claude-c5-impl" "$(el c5 '.nodes.impl | "\(.status) \(.agent)"')"
est '{}'
elane c3 solo
est "$(jq -cn --arg c "$E_REPO" '{agents: {x: {name: "mine", pane_id: "w9:p1", agent: "claude", agent_status: "working", cwd: $c}}}')"
out="$(es engine start --repo "$E_REPO" --lane c3 --node impl 2>&1)"
check "an agent not started by the engine in the checkout: no start" "WAIT c3 an agent not started by the engine works in the checkout (mine, pane w9:p1)" "$out"
check_absent "no agent started" "agent start" "$(cat "$E_TMP/calls.log")"
check "the claim is cleared" "waiting" "$(el c3 .nodes.impl.status)"
est '{}'

echo "== start: a node that runs again reuses its agent =="
elane r1 solo
est '{"unique_names": true}'
es engine start --repo "$E_REPO" --lane r1 --node impl >/dev/null 2>&1
es lane node --repo "$E_REPO" --lane r1 --node impl --status "done" --result pass >/dev/null 2>&1
es lane node --repo "$E_REPO" --lane r1 --node tests --status failed --result fail --exit 1 >/dev/null 2>&1
# the agent finished its first run: idle
jq -c '.agents["claude-r1-impl"].agent_status = "idle"' "$E_TMP/state.json" >"$E_TMP/s.json" && mv "$E_TMP/s.json" "$E_TMP/state.json"
: >"$E_TMP/calls.log"
# the retry's write runs a tick, which starts impl again (else the chat's engine.sh start does)
es lane retry --repo "$E_REPO" --lane r1 --node tests >/dev/null 2>&1
es engine start --repo "$E_REPO" --lane r1 --node impl >/dev/null 2>&1
check_absent "no second agent start (agent_name_taken)" "agent start claude-r1-impl" "$(cat "$E_TMP/calls.log")"
check_absent "no new tab" "tab create" "$(cat "$E_TMP/calls.log")"
check "the node runs with its agent again" "running claude-r1-impl" "$(el r1 '.nodes.impl | "\(.status) \(.agent)"')"
check "the new brief is sent to the agent" "agent prompt claude-r1-impl" "$(cat "$E_TMP/calls.log")"
check "one agent entry, still owned" "1" "$(el r1 '[.owned[] | select(.kind == "agent" and .status == "owned")] | length')"
est '{}'

echo "== start: a retry brief of a lane with an open pull request and no pr node says to push =="
elane r2 solo
es lane set --repo "$E_REPO" --lane r2 --key pr --value https://github.com/o/r/pull/7 >/dev/null 2>&1
es engine start --repo "$E_REPO" --lane r2 --node impl >/dev/null 2>&1
es lane node --repo "$E_REPO" --lane r2 --node impl --status "done" --result pass >/dev/null 2>&1
jq -c '.agents["claude-r2-impl"].agent_status = "idle"' "$E_TMP/state.json" >"$E_TMP/s.json" && mv "$E_TMP/s.json" "$E_TMP/state.json"
# the failure retries impl (its tick starts it, else engine.sh start does)
es lane node --repo "$E_REPO" --lane r2 --node tests --status running >/dev/null 2>&1
es lane node --repo "$E_REPO" --lane r2 --node tests --status failed --result fail --exit 1 >/dev/null 2>&1
es engine start --repo "$E_REPO" --lane r2 --node impl >/dev/null 2>&1
brief="$(jq -r '.agents["claude-r2-impl"].last_prompt' "$E_TMP/state.json")"
check "the retry brief has findings" "## Findings" "$brief"
check "and a pull request section with the open pull request" "## Pull request"$'\n'"The pull request of this branch is open: https://github.com/o/r/pull/7" "$brief"
check "it pushes the lane branch" 'git push -u origin HEAD:refs/heads/feat/r2' "$brief"
check "it opens no new pull request" "Do not open a new pull request." "$brief"
check_absent "not the open-a-draft text" "gh pr create --draft" "$brief"
est '{}'

echo "== start: an older lane without a recorded checkout path =="
eown() { # lane kind workspace: an owned workspace entry without a path (the engine's own write)
    es lane new --repo "$E_REPO" --lane "$1" --pattern solo --idea x --gate true --branch "feat/$1" >/dev/null
    (cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$E_REPO" --lane "$1" --kind workspace --id x --workspace "w-$1" >/dev/null)
}
orch() { jq -cn --arg c "$E_REPO" --argjson ws "${1:-[]}" '{agents: {o: {name: "orchestrator", pane_id: "w1:p1", agent: "claude", agent_status: "working", cwd: $c}}, workspaces: $ws}'; }
mkdir -p "$E_TMP/wt-o1"
eown o1
est "$(orch "$(jq -cn --arg p "$E_TMP/wt-o1" '[{workspace_id: "w-o1", worktree: {checkout_path: $p}}]')")"
out="$(es engine start --repo "$E_REPO" --lane o1 --node impl 2>&1)"
check "the orchestrator in the main checkout does not block a lane with no recorded path" "STARTED o1 impl" "$out"
check "the checkout comes from Herdr's workspace" "tab create --workspace w-o1 --cwd $E_TMP/wt-o1" "$(cat "$E_TMP/calls.log")"
eown o2
est "$(orch)"
out="$(es engine start --repo "$E_REPO" --lane o2 --node impl 2>&1)"
check "no checkout known anywhere: the main checkout is not used, the start goes on" "STARTED o2 impl" "$out"
check_absent "the tab is not opened in the main checkout" "--cwd $E_REPO " "$(cat "$E_TMP/calls.log") "
eown o3
est "$(jq -cn --arg c "$E_TMP/elsewhere" '{agents: {x: {name: "intruder", pane_id: "w-o3:p4", agent: "claude", agent_status: "working", cwd: $c}}, workspaces: []}')"
out="$(es engine start --repo "$E_REPO" --lane o3 --node impl 2>&1)"
check "no checkout known: an agent the engine did not start in the lane's workspace still blocks" "WAIT o3 an agent not started by the engine works in the checkout (intruder, pane w-o3:p4)" "$out"
elane o4 solo
(cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$E_REPO" --lane o4 --kind agent --id claude-o4-old >/dev/null)
est "$(jq -cn --arg c "$E_REPO" '{agents: {x: {name: "claude-o4-old", pane_id: "w-o4:p3", agent: "claude", agent_status: "idle", cwd: $c}}}')"
out="$(es engine start --repo "$E_REPO" --lane o4 --node impl 2>&1)"
check "an owned agent entry without a pane is the lane's own: no block" "STARTED o4 impl" "$out"
est '{}'

echo "== start: test_gate_start_modes (E.5, S7) =="
elane g1 solo
(cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" node --repo "$E_REPO" --lane g1 --node impl --status "done" --result pass >/dev/null 2>&1)
: >"$E_TMP/calls.log"
out="$(es engine tick --repo "$E_REPO" --lane g1 2>&1)"
check "a gate of true passes at once" "DID g1 gate tests passed at once (true)" "$out"
check "it is recorded done, pass" "done pass" "$(el g1 '.nodes.tests | "\(.status) \(.result)"')"
check_absent "with no tab" "tab create --workspace w-g1" "$(cat "$E_TMP/calls.log")"
check_absent "and no DO line" "DO g1 gate" "$out"
# a gate with a real command and no gate pane: the engine opens the gate tab itself
es lane new --repo "$E_REPO" --lane g2 --pattern solo --idea x --gate "true && true" --branch feat/g2 >/dev/null
(cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$E_REPO" --lane g2 --kind worktree --id x --workspace w-g2 --path "$E_REPO" >/dev/null)
(cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" node --repo "$E_REPO" --lane g2 --node impl --status "done" --result pass >/dev/null 2>&1)
printf '{"pane_exec": false}' >"$E_TMP/state.json"; : >"$E_TMP/calls.log"
out="$(es engine tick --repo "$E_REPO" --lane g2 2>&1)"
check "no gate pane: the engine opens the gate tab in the lane's workspace" "tab create --workspace w-g2 --cwd $E_REPO --label gate tests" "$(cat "$E_TMP/calls.log")"
check "the tab is the lane's, recorded around its create" "own tab creating|own tab entry 2: created" "$(el g2 '[.history[] | capture("(?<o>own tab (creating|entry [0-9]+: created))").o] | join("|")')"
g2pane="$(el g2 '.gate_pane // ""')"
check "its pane is kept as the lane's gate pane" "w-g2:" "$g2pane"
check "the tick starts the gate" "DID g2 gate tests started" "$out"
check "through gate.sh in that pane" "pane run $g2pane" "$(cat "$E_TMP/calls.log")"
check_absent "no DO line" "DO g2 gate" "$out"
# a recorded gate pane is used as it is
es lane new --repo "$E_REPO" --lane g3 --pattern solo --idea x --gate "true && true" --branch feat/g3 >/dev/null
(cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$E_REPO" --lane g3 --kind worktree --id x --workspace w-g3 --path "$E_REPO" >/dev/null)
(cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" node --repo "$E_REPO" --lane g3 --node impl --status "done" --result pass >/dev/null 2>&1)
(cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" set --repo "$E_REPO" --lane g3 --key gate_pane --value w-g3:p5 >/dev/null)
printf '{"pane_exec": false}' >"$E_TMP/state.json"; : >"$E_TMP/calls.log"
out="$(es engine tick --repo "$E_REPO" --lane g3 2>&1)"
check "a recorded gate pane: the tick starts the gate" "DID g3 gate tests started" "$out"
check "through gate.sh in that pane" "pane run w-g3:p5" "$(cat "$E_TMP/calls.log")"
check_absent "no new tab" "tab create --workspace w-g3" "$(cat "$E_TMP/calls.log")"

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

echo "== start: a node whose needs have not passed is refused, unless --force =="
est '{}'
elane nd preview
out="$(es engine start --repo "$E_REPO" --lane nd --node impl 2>&1)"; rc=$?
check_rc "impl before approve passed: refused" 6 "$rc"
check "it names the open need and its state" "NOT STARTED: nd impl needs approve (waiting), not passed yet" "$out"
check_absent "no agent starts" "agent start" "$(cat "$E_TMP/calls.log")"
check "the node stays waiting" "waiting" "$(el nd '.nodes.impl.status // "waiting"')"
out="$(es engine start --repo "$E_REPO" --lane nd --node impl --force 2>&1)"; rc=$?
check "--force starts it anyway" "STARTED nd impl claude-nd-impl" "$out"
check "plan needs nothing: it starts" "STARTED nd plan" "$(es engine start --repo "$E_REPO" --lane nd --node plan 2>&1)"

echo "== start: a lane step with too little tick budget left defers the agent start to the next tick =="
# The watchdog of a lane step stops it at the lane budget, which a late step gets clamped to what is
# left of the tick budget. A start that began there was stopped in the middle of herdr agent start:
# the agent existed, the engine never recorded it (a creating entry, a half-finished start).
# Lane a0 goes first; its tab create takes 16 s once, so lane r1's step comes late in the run (about
# 11 s left of 28 s) while an agent start of r1 takes 14 s (the stub's start_delay).
R2_TMP="$E_TMP/r2" R2="$E_TMP/r2/repo"
mkdir -p "$R2_TMP/slow"
git init -q -b main "$R2" && git -C "$R2" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
R2_DIR="$R2/.git/herdr-graph"
# shellcheck disable=SC2016 # the wrapper expands its own arguments
printf '#!/usr/bin/env bash\nif [ "${1:-} ${2:-}" = "tab create" ] && [ -e "$HERDR_STUB_DIR/slow-once" ]; then case " $* " in *" w-a0 "*) rm -f "$HERDR_STUB_DIR/slow-once"; sleep 16 ;; esac; fi\nexec %q "$@"\n' "$FIX/stub-herdr/herdr" >"$R2_TMP/slow/herdr" && chmod +x "$R2_TMP/slow/herdr"
er() { local s="$1"; shift; (cd "$R2" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT XDG_CONFIG_HOME="$E_TMP/config" PATH="$R2_TMP/slow:$E_BIN:$PATH" HERDR_STUB_DIR="$R2_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_RESTORE_WAIT=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 HERDR_GRAPH_TICK_BUDGET=28 HERDR_GRAPH_START_RESERVE=15 bash "$PLUGIN/scripts/$s.sh" "$@"); }
for l in a0 r1; do
    er lane new --repo "$R2" --lane "$l" --pattern solo --idea "build the $l thing" --gate true --branch "feat/$l" >/dev/null
    (cd "$R2" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$R2" --lane "$l" --kind worktree --id x --workspace "w-$l" --path "$R2" >/dev/null)
done
printf '{"start_delay": {"claude-r1-impl": 14}}' >"$R2_TMP/state.json"; : >"$R2_TMP/calls.log"; : >"$R2_TMP/slow-once"
out="$(er engine tick --repo "$R2" --no-gh 2>&1)"
check "the late step waits: not enough tick budget left for an agent start" "WAIT r1 impl: not enough tick budget left for an agent start" "$out"
check_absent "it is not stopped by its watchdog" "DO r1 look" "$out"
check "the first step of the run started its agent, however late" "running claude-a0-impl" "$(yq -r '.nodes.impl | "\(.status) \(.agent)"' "$R2_DIR/a0.yaml")"
check "the wait reason is kept with the node" "not enough tick budget left for an agent start" "$(yq -r '.history | join("\n")' "$R2_DIR/r1.yaml")"
# the run handed the lane to the next tick, which has a full budget and starts it
i=0; while [ "$i" -lt 600 ] && [ "$(yq -r '.nodes.impl.status' "$R2_DIR/r1.yaml")" != running ]; do sleep 0.1; i=$((i + 1)); done
i=0; while [ "$i" -lt 300 ] && { [ -d "$R2_DIR/.tick" ] || [ -e "$R2_DIR/.tick-again" ]; }; do sleep 0.1; i=$((i + 1)); done
check "the next tick starts the node" "running claude-r1-impl" "$(yq -r '.nodes.impl | "\(.status) \(.agent)"' "$R2_DIR/r1.yaml")"
check_eq "with one agent start" "1" "$(grep -c 'agent start claude-r1-impl' "$R2_TMP/calls.log")"
check_eq "and no half-finished start: no creating or failed agent entry" "0" "$(yq -r '[.owned[] | select(.kind == "agent" and .status != "owned")] | length' "$R2_DIR/r1.yaml")"

echo "== start: a tick begins no new round with less than the start reserve left =="
R3="$E_TMP/r3"
git init -q -b main "$R3" && git -C "$R3" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p "$R3/.git/herdr-graph"
rm -f "$E_TMP/r3-stop"
( end=$((SECONDS + 20)); while [ "$SECONDS" -lt "$end" ] && [ ! -e "$E_TMP/r3-stop" ]; do : >"$R3/.git/herdr-graph/.tick-again"; sleep 0.2; done ) &
r3s=$!
t0=$SECONDS
(cd "$R3" && env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT -u HERDR_PANE_ID XDG_CONFIG_HOME="$E_TMP/config" PATH="$FIX/stub-herdr:$E_BIN:$PATH" HERDR_STUB_DIR="$R2_TMP" GRAPH_GH=/nonexistent HERDR_GRAPH_NO_LOOP_ENSURE=1 HERDR_GRAPH_START_RESERVE="${HERDR_GRAPH_TICK_BUDGET:-60}" bash "$PLUGIN/scripts/engine.sh" tick --repo "$R3" --no-gh >/dev/null 2>&1)
took=$((SECONDS - t0))
: >"$E_TMP/r3-stop"; wait "$r3s" 2>/dev/null
check "under a stream of requests, a reserve as large as the budget: one round, then the lock goes to a detached tick" "yes" "$([ "$took" -lt 12 ] && echo yes || echo "no: ${took}s")"
i=0; while [ "$i" -lt 300 ] && { [ -d "$R3/.git/herdr-graph/.tick" ] || [ -e "$R3/.git/herdr-graph/.tick-again" ]; }; do sleep 0.1; i=$((i + 1)); done
check "the requests left are run by the detached tick" "gone" "$([ -e "$R3/.git/herdr-graph/.tick-again" ] && echo left || echo gone)"
unset -f er

rm -rf "$E_TMP"
unset -f es el est elane
