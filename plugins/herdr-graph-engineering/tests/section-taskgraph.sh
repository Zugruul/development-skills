#!/usr/bin/env bash
# section-taskgraph.sh -- sourced by run-tests.sh; do not run standalone.
# The task lane writes its own graph: survey (task-surveyor, read-only) writes the middle as named
# step nodes (<report>.graph.yaml), the engine checks it and puts it into the lane (lane.sh graph:
# between approve and verify), the user approves it once (a plan approval), the engine runs it, and
# verify (task-checker) and report (task-reporter) end the lane. step.sh view shows a graph file.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

W_TMP="$(mktemp -d)"
W_REPO="$W_TMP/repo"
git init -q -b main "$W_REPO" && git -C "$W_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
W_DIR="$W_REPO/.git/herdr-graph"
ws() { local s="$1"; shift; (cd "$W_REPO" && env -u HERDR_PANE_ID HERDR_GRAPH_IN_TICK=1 XDG_CONFIG_HOME="$W_TMP/config" XDG_STATE_HOME="$W_TMP/state" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$W_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
wt() { (cd "$W_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$W_TMP/config" XDG_STATE_HOME="$W_TMP/state" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$W_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/engine.sh" tick --repo "$W_REPO" --no-gh "$@" 2>&1); }
wj() { ws lane show --repo "$W_REPO" --lane "$1" --json; }
printf '{}' >"$W_TMP/state.json"

echo "== task graph: the pattern =="
T_PJ="$(yq -o=json '.' "$PLUGIN/patterns/task.yaml")"
check "the fixed graph: survey, approve, verify, report" "survey:task-surveyor: approve:human:survey verify:task-checker:approve report:task-reporter:verify" \
    "$(jq -r '[.nodes | to_entries[] | "\(.key):\(.value | .agent // (if has("human") then "human" else "?" end)):\(.value.needs // [] | join(","))"] | join(" ")' <<<"$T_PJ")"
check "survey is read-only" "read" "$(jq -r '.nodes.survey.access' <<<"$T_PJ")"
check "a change request on the graph goes back to survey" "survey changes" "$(jq -r '.nodes.approve.retry | "\(.to) \(.on)"' <<<"$T_PJ")"
check "the report runs only after a verify pass" "pass" "$(jq -r '.nodes.report.when' <<<"$T_PJ")"
check "done is the report" '["report"]' "$(jq -c '.done' <<<"$T_PJ")"
check "inputs mode, target and limit are optional" '["mode","target","limit"]' "$(jq -c '.optional' <<<"$T_PJ")"
for r in task-surveyor task-checker task-reporter; do
    check "role $r ships" "yes" "$([ -f "$PLUGIN/roles/$r.md" ] && echo yes || echo no)"
done
check "the surveyor writes the graph file next to its report" "{output_path}.graph.yaml" "$(cat "$PLUGIN/roles/task-surveyor.md" 2>/dev/null)"
check "the surveyor finds the root cause first in mode fix" "root cause" "$(cat "$PLUGIN/roles/task-surveyor.md" 2>/dev/null)"
check "the reporter writes the undo list" "undo" "$(cat "$PLUGIN/roles/task-reporter.md" 2>/dev/null)"
check "the reporter writes the action items" "## Action items" "$(cat "$PLUGIN/roles/task-reporter.md" 2>/dev/null)"

echo "== task graph: lane.sh graph puts the written steps between approve and verify =="
ws lane new --repo "$W_REPO" --lane trellis --pattern task --idea "set up TRELLIS" --input "target=$W_TMP" >/dev/null
cat >"$W_TMP/g.yaml" <<'EOF'
nodes:
  stop-server:
    run: command
    cmd: "./stop.sh"
  accept-licence:
    run: user
    open: "https://example.org/licence"
    ask: "Accept the licence."
    needs: [stop-server]
  download-models:
    run: wait
    until: { file: models/trellis.safetensors }
    check: { json: config/component-install.json, key: trellis, equals: ready }
    needs: [accept-licence]
  start-server:
    run: command
    cmd: "./start.sh"
    needs: [download-models]
  test-queue:
    run: agent
    role: browser-validator
    brief: "Queue a test render at http://127.0.0.1:8188 and check it finishes."
    needs: [start-server]
EOF
out="$(ws lane graph --repo "$W_REPO" --lane trellis --file "$W_TMP/g.yaml" 2>&1)"
check "it is put into the lane" "GRAPH trellis 5 steps" "$out"
L="$(wj trellis)"
check "in order, between approve and verify" "survey approve stop-server accept-licence download-models start-server test-queue verify report" "$(jq -r '.graph | keys_unsorted | join(" ")' <<<"$L")"
check "the first step needs approve" '["approve"]' "$(jq -c '.graph["stop-server"].needs' <<<"$L")"
check "verify needs the last steps" '["test-queue"]' "$(jq -c '.graph.verify.needs' <<<"$L")"
check "a verify fail goes back to the first step" "stop-server fail 2" "$(jq -r '.graph.verify.retry | "\(.to) \(.on) \(.max)"' <<<"$L")"
check "each written step is marked written and waits" "true waiting" "$(jq -r '"\(.graph["download-models"].written) \(.nodes["download-models"].status)"' <<<"$L")"
check "a run: agent step is an agent node" "browser-validator" "$(jq -r '.graph["test-queue"].agent' <<<"$L")"
check "nothing written starts before the approval" "READY survey agent task-surveyor" "$(ws ready --repo "$W_REPO" --lane trellis)"
cat >"$W_TMP/g2.yaml" <<'EOF'
nodes:
  fix-config:
    run: agent
    role: step-agent
    brief: "Fix the config."
EOF
check "a new graph replaces the written steps" "GRAPH trellis 1 steps" "$(ws lane graph --repo "$W_REPO" --lane trellis --file "$W_TMP/g2.yaml" 2>&1)"
L="$(wj trellis)"
check "only the new steps stay" "survey approve fix-config verify report" "$(jq -r '.graph | keys_unsorted | join(" ")' <<<"$L")"
check "and their node states" "null" "$(jq -r '.nodes["stop-server"]' <<<"$L")"
printf 'nodes:\n  a:\n    run: dance\n' >"$W_TMP/bad.yaml"
check "an invalid graph is refused with its problems" "PROBLEM: node a: run must be agent, command, wait or user" "$(ws lane graph --repo "$W_REPO" --lane trellis --file "$W_TMP/bad.yaml" 2>&1)"
printf 'nodes:\n  verify:\n    run: command\n    cmd: x\n' >"$W_TMP/clash.yaml"
check "a step may not take a fixed node's name" "PROBLEM: step verify has the name of a fixed node" "$(ws lane graph --repo "$W_REPO" --lane trellis --file "$W_TMP/clash.yaml" 2>&1)"
printf 'nodes:\n  a:\n    gate: "true"\n' >"$W_TMP/gate.yaml"
check "only step nodes are written" "PROBLEM: node a: a written graph has only step nodes (run or preset)" "$(ws lane graph --repo "$W_REPO" --lane trellis --file "$W_TMP/gate.yaml" 2>&1)"
printf 'nodes:\n  web:\n    run: agent\n    role: browser-validator\n    brief: "Check https://shop.example.com works."\n' >"$W_TMP/far.yaml"
check "a browser step checks only a local URL" "PROBLEM: step web: a browser step checks only a local URL (localhost, 127.0.0.1, ::1)" "$(ws lane graph --repo "$W_REPO" --lane trellis --file "$W_TMP/far.yaml" 2>&1)"
check "lane.sh graph needs an approve and a verify node" "NOT A TASK GRAPH" "$(ws lane new --repo "$W_REPO" --lane plainsolo --pattern solo --idea x --gate true >/dev/null 2>&1; ws lane graph --repo "$W_REPO" --lane plainsolo --file "$W_TMP/g2.yaml" 2>&1)"
ws lane node --repo "$W_REPO" --lane trellis --node survey --status running >/dev/null 2>&1
ws lane node --repo "$W_REPO" --lane trellis --node survey --status "done" --result pass --ref x >/dev/null 2>&1
ws lane node --repo "$W_REPO" --lane trellis --node approve --status "done" --result pass >/dev/null 2>&1
ws lane node --repo "$W_REPO" --lane trellis --node fix-config --status running >/dev/null 2>&1
check "a graph whose steps started is not replaced" "NOT REPLACED: step fix-config is running" "$(ws lane graph --repo "$W_REPO" --lane trellis --file "$W_TMP/g.yaml" 2>&1)"

echo "== task graph: the engine puts the survey's graph in when the survey passes =="
ws lane new --repo "$W_REPO" --lane sv --pattern task --idea "repair the printer queue" --input mode=fix >/dev/null
jq -cn '{agents: {graph: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "working"},
    "claude-sv": {name: "claude-sv", pane_id: "w2:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"}}}' >"$W_TMP/state.json"
ws session set --key pane --value w1:p1 >/dev/null
ws session set --key orchestrator --value graph >/dev/null
SV="$W_TMP/sv-survey.md"
printf '# Survey\n\nRoot cause: the spooler is stopped.\n' >"$SV"
cp "$W_TMP/g.yaml" "$SV.graph.yaml"
ws lane node --repo "$W_REPO" --lane sv --node survey --status running --goal "survey" --agent claude-sv --output "$SV" >/dev/null
run="$(wj sv | jq -r '.nodes.survey.run')"
mkdir -p "$W_DIR/claims/sv"
jq -cn --arg r "$run" --arg ref "$SV" '{kind: "result", result: "pass", ref: $ref, name: "", line: "", source: "stop-hook", run: $r, at: "2026-12-01T00:00:00Z"}' >"$W_DIR/claims/sv/survey.json"
out="$(wt --lane sv)"
check "the engine puts the graph in" "DID sv graph: 5 steps from $SV.graph.yaml" "$out"
check "and records the survey's pass" "DID sv recorded survey pass $SV" "$out"
check "the steps are in the lane" "stop-server" "$(wj sv | jq -r '.graph | keys_unsorted | join(" ")')"
check "the approval of the graph is a plan approval" "QUESTION" "$(ws lane ask --person access --repo "$W_REPO" --lane sv --kind human --node approve --purpose plan-approval --ref "$SV" --text "Approve the task graph?" 2>&1)"
cp "$W_TMP/bad.yaml" "$W_TMP/sv2-survey.md.graph.yaml"
ws lane new --repo "$W_REPO" --lane sv2 --pattern task --idea "x" >/dev/null
printf '# Survey\n' >"$W_TMP/sv2-survey.md"
jq '.agents["claude-sv2"] = {name: "claude-sv2", pane_id: "w3:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"}' "$W_TMP/state.json" >"$W_TMP/s.json" && mv "$W_TMP/s.json" "$W_TMP/state.json"
ws lane node --repo "$W_REPO" --lane sv2 --node survey --status running --goal "survey" --agent claude-sv2 --output "$W_TMP/sv2-survey.md" >/dev/null
run="$(wj sv2 | jq -r '.nodes.survey.run')"
mkdir -p "$W_DIR/claims/sv2"
jq -cn --arg r "$run" --arg ref "$W_TMP/sv2-survey.md" '{kind: "result", result: "pass", ref: $ref, name: "", line: "", source: "stop-hook", run: $r, at: "2026-12-01T00:00:00Z"}' >"$W_DIR/claims/sv2/survey.json"
out="$(wt --lane sv2)"
check "an invalid survey graph is not recorded: a DO line with its problems" "DO sv2 survey-graph: node a: run must be agent, command, wait or user" "$out"
check "the survey stays running" "running" "$(wj sv2 | jq -r '.nodes.survey.status')"

echo "== task graph: a verify fail goes back to the root step, whatever the file order =="
ws lane new --repo "$W_REPO" --lane order --pattern task --idea "x" --input "target=$W_TMP" >/dev/null
printf 'nodes:\n  start-server:\n    run: command\n    cmd: "./start.sh"\n    needs: [download]\n  download:\n    run: command\n    cmd: "./get.sh"\n' >"$W_TMP/order.yaml"
check "a graph that lists a later step first is put in" "GRAPH order 2 steps" "$(ws lane graph --repo "$W_REPO" --lane order --file "$W_TMP/order.yaml" 2>&1)"
check "the retry goes to the root step" "download" "$(wj order | jq -r '.graph.verify.retry.to')"
printf 'nodes:\n  a:\n    run: command\n    cmd: "true"\n  b:\n    run: command\n    cmd: "true"\n' >"$W_TMP/roots.yaml"
check "a graph with two root steps is refused" "PROBLEM: steps a, b need nothing: a written graph has one root step" "$(ws lane graph --repo "$W_REPO" --lane order --file "$W_TMP/roots.yaml" 2>&1)"
check "step.sh view refuses it the same way" "PROBLEM: steps a, b need nothing: a written graph has one root step" "$(bash "$PLUGIN/scripts/step.sh" view --file "$W_TMP/roots.yaml" 2>&1)"

echo "== task graph: step.sh view =="
v="$(bash "$PLUGIN/scripts/step.sh" view --file "$W_TMP/g.yaml" 2>&1)"
check "a chain with each step's name and mode" "stop-server (command) -> accept-licence (user) -> download-models (wait) -> start-server (command) -> test-queue (agent)" "$v"
check "and a mermaid block" '```mermaid' "$v"

rm -rf "${W_TMP:?}"
