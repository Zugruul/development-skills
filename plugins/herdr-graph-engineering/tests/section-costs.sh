#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031,SC2016  # each runner sets PATH for its own subshell only; jq programs in single quotes
# section-costs.sh -- sourced by run-tests.sh; do not run standalone.
# costs.sh: the estimated cost and tokens of a lane per node run, from fake Claude Code and Codex
# transcripts (a scratch CLAUDE_CONFIG_DIR and CODEX_HOME, fake paths only) and a lane history:
# attribution by run time, a retry as its own run, the subagent file, one count per message id,
# usage after DONE left out, a missing transcript as unknown (never $0), a model without a price,
# a Codex agent with no session id found by its folder, the orchestrator split by the lanes its
# tool calls name, incremental reads, and view.json "costs".
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

C_TMP="$(mktemp -d)"
C_REPO="$C_TMP/repo"
git init -q -b main "$C_REPO" && git -C "$C_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
C_DIR="$C_REPO/.git/herdr-graph"
mkdir -p "$C_DIR" "$C_TMP/gh" "$C_TMP/claude/projects/-fake-wt-cst/S-PLAN/subagents" "$C_TMP/codex/sessions/2026/06/15" "$C_TMP/claude/projects/-fake-orch"
# the orchestrator: its session file names its pane; herdr (the stub) says which session runs there
sdir="$XDG_STATE_HOME/herdr-graph/sessions"
mkdir -p "$sdir"
printf 'session: s1\npane: "w1:p1"\n' >"$sdir/s1.yaml"
echo '{"agents": {"o": {"name": "graph", "agent": "claude", "pane_id": "w1:p1", "agent_session": {"value": "S-ORCH"}}}}' >"$C_TMP/state.json"
crun() { local s="$1"; shift; (cd "$C_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$C_TMP" GH_STUB_DIR="$C_TMP/gh" CLAUDE_CONFIG_DIR="$C_TMP/claude" CODEX_HOME="$C_TMP/codex" NO_COLOR=1 TZ=UTC && gh_run "$s" "$@"); }
cj() { jq -c "$1" "$C_DIR/costs/cst.json"; }

# a Claude Code assistant line: id time model input output [tool command]
cl() {
    jq -cn --arg id "$1" --arg t "$2" --arg m "$3" --argjson i "$4" --argjson o "$5" --arg cmd "${6:-}" \
        '{type: "assistant", timestamp: $t, message: {id: $id, model: $m, usage: {input_tokens: $i, output_tokens: $o, cache_read_input_tokens: 0, cache_creation_input_tokens: 0},
          content: (if $cmd == "" then [{type: "text", text: "x"}] else [{type: "tool_use", name: "Bash", input: {command: $cmd}}] end)}}'
}

echo "== costs: a lane with a retry, a Codex review, a missing transcript, and DONE =="
{
    echo '{"lane": "cst", "repo": "/fake/repo", "state": "done", "created": "2026-06-15T10:00:00Z",'
    echo ' "graph": {"plan": {}, "review": {"needs": ["plan"]}, "impl": {"needs": ["review"]}, "gate": {"needs": ["impl"]}},'
    echo ' "nodes": {"plan": {"status": "done"}, "review": {"status": "done"}, "impl": {"status": "done"}, "gate": {"status": "done"}},'
    echo ' "owned": [{"n": 1, "kind": "worktree", "path": "/fake/wt/cst"}],'
    echo ' "agents": {"claude-cst-plan": {"node": "plan", "kind": "claude", "session": "S-PLAN"}, "codex-cst-review": {"node": "review", "kind": "codex"}},'
    echo ' "history": ['
    echo '  "2026-06-15T10:00:00Z lane created from pattern x",'
    echo '  "2026-06-15T10:01:00Z plan running tab w:t1", "2026-06-15T10:01:00Z agents recorded: claude-cst-plan claude S-PLAN", "2026-06-15T10:01:00Z plan runs as claude",'
    echo '  "2026-06-15T10:10:00Z plan done pass r",'
    echo '  "2026-06-15T10:11:00Z review running tab w:t2", "2026-06-15T10:11:00Z agents recorded: codex-cst-review codex no session id", "2026-06-15T10:11:00Z review runs as codex",'
    echo '  "2026-06-15T10:20:00Z review done changes fix it", "2026-06-15T10:20:00Z review asked for changes, retry plan 1/3",'
    echo '  "2026-06-15T10:21:00Z plan running tab w:t1", "2026-06-15T10:21:00Z plan runs as claude", "2026-06-15T10:30:00Z plan done pass r",'
    echo '  "2026-06-15T10:31:00Z impl running tab w:t3", "2026-06-15T10:31:00Z agents recorded: claude-cst-impl claude S-GONE", "2026-06-15T10:31:00Z impl runs as claude",'
    echo '  "2026-06-15T10:40:00Z impl done pass r", "2026-06-15T10:41:00Z gate running", "2026-06-15T10:45:00Z gate done pass",'
    echo '  "2026-06-15T10:50:00Z state working -> done: settled"]}'
} | yq -P -o=yaml '.' >"$C_DIR/cst.yaml"

# plan's transcript: run 1 ($4.00 of input, its line written twice: one message), run 2 ($2.00 of
# output), a model with no price, and $1.00 after DONE; its subagent file adds $0.10 to run 1
{
    cl m1 2026-06-15T10:02:00.123Z claude-opus-5-5 1000000 0
    cl m1 2026-06-15T10:02:00.456Z claude-opus-5-5 1000000 0
    cl m2 2026-06-15T10:22:00Z claude-opus-5-5 0 100000
    cl m3 2026-06-15T10:25:00Z claude-unknown-9 500 0
    cl m4 2026-06-15T10:55:00Z claude-opus-5-5 0 50000
    echo '{"type": "user", "timestamp": "2026-06-15T10:02:01Z", "message": {"content": "x"}}'
} >"$C_TMP/claude/projects/-fake-wt-cst/S-PLAN.jsonl"
cl s1 2026-06-15T10:05:00Z claude-haiku-5-5 1000000 0 >"$C_TMP/claude/projects/-fake-wt-cst/S-PLAN/subagents/agent-a.jsonl"
# the Codex review: no session id in the lane; its rollout started in the lane's folder; the same
# running total twice is one event
{
    echo '{"type": "session_meta", "payload": {"id": "SIDX", "cwd": "/fake/wt/cst", "timestamp": "2026-06-15T10:10:58Z"}}'
    echo '{"type": "turn_context", "payload": {"model": "gpt-test"}}'
    echo '{"timestamp": "2026-06-15T10:12:00Z", "type": "event_msg", "payload": {"type": "token_count", "info": {"total_token_usage": {"total_tokens": 1050}, "last_token_usage": {"input_tokens": 1000, "cached_input_tokens": 400, "output_tokens": 50}}}}'
    echo '{"timestamp": "2026-06-15T10:12:01Z", "type": "event_msg", "payload": {"type": "token_count", "info": {"total_token_usage": {"total_tokens": 1050}, "last_token_usage": {"input_tokens": 1000, "cached_input_tokens": 400, "output_tokens": 50}}}}'
} >"$C_TMP/codex/sessions/2026/06/15/rollout-2026-06-15T10-10-58-SIDX.jsonl"
# a rollout of another folder is not this lane's
echo '{"type": "session_meta", "payload": {"id": "SOTHER", "cwd": "/fake/elsewhere", "timestamp": "2026-06-15T10:12:00Z"}}' >"$C_TMP/codex/sessions/2026/06/15/rollout-2026-06-15T10-12-00-SOTHER.jsonl"
# the orchestrator: a message for this lane ($0.20), one for this lane and another (half: $0.10),
# one that names no lane (shared, $1.00), and one before the lane was created
{
    cl o1 2026-06-15T10:05:00Z claude-opus-5-5 0 10000 'bash lane.sh ask --lane cst --text x'
    cl o2 2026-06-15T10:06:00Z claude-opus-5-5 0 10000 'bash brief.sh --lane cst; bash lane.sh show --lane "other"'
    cl o3 2026-06-15T10:07:00Z claude-opus-5-5 0 50000 'herdr agent list'
    cl o4 2026-06-15T09:00:00Z claude-opus-5-5 0 10000 'bash lane.sh new --lane cst'
} >"$C_TMP/claude/projects/-fake-orch/S-ORCH.jsonl"

out="$(crun costs collect --repo "$C_REPO" --lane cst 2>&1)"
check "collect prints the lane and a floor (a run is unknown)" "COSTS cst at least \$6.1" "$out"
check_eq "runs in order: plan 1, review 1, plan 2, impl 1 (the gate ran no agent)" '["plan#1","review#1","plan#2","impl#1"]' "$(cj '[.runs[] | "\(.node)#\(.n)"]')"
check_eq "plan run 1: its input, its subagent's, one count for the line written twice" '4.1' "$(cj '.runs[0].cost * 100 | round / 100')"
check_eq "plan run 1: tokens" '{"input":2000000,"output":0,"cache_read":0,"cache_write":0}' "$(cj '.runs[0].tokens')"
check_eq "plan run 2: a retry is its own run" '2' "$(cj '.runs[2].cost * 100 | round / 100')"
check_eq "a model without a price: tokens counted, cost not, named" 'claude-unknown-9 500' "$(cj '"\(.runs[2].unpriced | join(",")) \(.runs[2].tokens.input)"' | tr -d '"')"
check_eq "after DONE: left out, counted apart" '1' "$(cj '.after_done.cost')"
check_eq "codex review found by folder: input less cached, cached as cache read, one event" '{"input":600,"output":50,"cache_read":400,"cache_write":0}' "$(cj '.runs[1].tokens')"
check_eq "codex review: its model has no price" '["gpt-test"]' "$(cj '.runs[1].unpriced')"
check_eq "a missing transcript: unknown, cost null, never 0" 'true null' "$(cj '"\(.runs[3].unknown) \(.runs[3].cost)"' | tr -d '"')"
check "the missing agent says why" '"why":"transcript not found"' "$(cj '.missing')"
check_eq "total: the known runs, flagged unknown" '6.1 true' "$(cj '"\(.total.cost * 100 | round / 100) \(.total.unknown)"' | tr -d '"')"
check_eq "orchestrator: its lane share (whole + half), messages of the lane's time only" '0.3 2' "$(cj '"\(.orchestrator.lane.cost * 100 | round / 100) \(.orchestrator.lane.messages)"' | tr -d '"')"
check_eq "orchestrator: shared spend, not split" '1 1' "$(cj '"\(.orchestrator.shared.cost) \(.orchestrator.shared.messages)"' | tr -d '"')"
check_eq "total with the orchestrator's share" '6.4' "$(cj '.total.with_orchestrator.cost * 100 | round / 100')"
check_eq "estimate, with the price table's date" 'true 2026-11-03' "$(cj '"\(.estimate) \(.prices.date)"' | tr -d '"')"
check_eq "rest: nothing after the last agent run ended" '0 0' "$(cj '"\(.rest.cost) \(.rest.messages)"' | tr -d '"')"
check_eq "loops: the retry edge that fired, with the nodes on its path" '[{"from":"review","to":"plan","fired":1,"nodes":["plan","review"]}]' "$(cj '.loops')"

echo "== costs: rest: the usage after the last agent run ended, up to DONE =="
cl m7 2026-06-15T10:46:00Z claude-opus-5-5 0 10000 >>"$C_TMP/claude/projects/-fake-wt-cst/S-PLAN.jsonl"
crun costs collect --repo "$C_REPO" --lane cst >/dev/null 2>&1
check_eq "rest: the plan agent's message after impl ended, not in a run" '0.2 1 2' "$(cj '"\(.rest.cost * 100 | round / 100) \(.rest.messages) \(.runs[2].cost * 100 | round / 100)"' | tr -d '"')"
check_eq "rest: in the total" '6.3' "$(cj '.total.cost * 100 | round / 100')"

echo "== costs: incremental reads; a line still being written waits =="
before="$(cat "$C_DIR"/costs/usage/claude-*.off | sort | tr '\n' ' ')"
cl m5 2026-06-15T10:23:00Z claude-opus-5-5 0 50000 >>"$C_TMP/claude/projects/-fake-wt-cst/S-PLAN.jsonl"
cl m6 2026-06-15T10:24:00Z claude-opus-5-5 0 50000 | tr -d '\n' >>"$C_TMP/claude/projects/-fake-wt-cst/S-PLAN.jsonl"
crun costs collect --repo "$C_REPO" --lane cst >/dev/null 2>&1
check_eq "the new message adds to plan run 2 once; the unfinished line is not read" '3' "$(cj '.runs[2].cost * 100 | round / 100')"
check_absent "the offsets moved on" "$before" "$(cat "$C_DIR"/costs/usage/claude-*.off | sort | tr '\n' ' ')"
echo >>"$C_TMP/claude/projects/-fake-wt-cst/S-PLAN.jsonl"
crun costs collect --repo "$C_REPO" --lane cst >/dev/null 2>&1
check_eq "the line, once finished, counts" '4' "$(cj '.runs[2].cost * 100 | round / 100')"
crun costs collect --repo "$C_REPO" --lane cst >/dev/null 2>&1
check_eq "a collect with nothing new counts nothing twice" '4' "$(cj '.runs[2].cost * 100 | round / 100')"

echo "== costs: a price table without the model; show; view.json carries the cache =="
echo '{"date": "2000-01-01", "source": "x", "models": {}}' >"$C_TMP/prices.json"
HERDR_GRAPH_PRICES="$C_TMP/prices.json" crun costs collect --repo "$C_REPO" --lane cst >/dev/null 2>&1
check_eq "no price for any model: cost 0, every model named" '0 claude-haiku-5-5,claude-opus-5-5,claude-unknown-9' "$(cj '"\(.total.cost) \(.runs[0].unpriced + .runs[2].unpriced | unique | join(","))"' | tr -d '"')"
crun costs collect --repo "$C_REPO" --lane cst >/dev/null 2>&1
check "show prints the cache" '"lane":"cst"' "$(crun costs show --repo "$C_REPO" --lane cst | jq -c '{lane}')"
crun engine tick --repo "$C_REPO" >/dev/null 2>&1
check_eq "view.json: the lane's costs" '8.3' "$(jq -c '.[] | select(.lane == "cst") | .costs.total.cost * 100 | round / 100' "$C_DIR/view.json")"
crun costs show --repo "$C_REPO" --lane nope >/dev/null 2>&1
check_rc "show: no cache, exit 6" 6 $?

echo "== costs: transcripts are only read =="
check_eq "the transcripts are unchanged by a collect" "$(cat "$C_TMP/claude/projects/-fake-orch/S-ORCH.jsonl" | cksum)" "$(crun costs collect --repo "$C_REPO" --lane cst >/dev/null 2>&1; cat "$C_TMP/claude/projects/-fake-orch/S-ORCH.jsonl" | cksum)"

echo "== costs: the test guard: no transcript outside the temp folder under the suite =="
(cd "$C_REPO" && HERDR_GRAPH_TEST_RUN="${HERDR_GRAPH_TEST_RUN:-$C_TMP}" CLAUDE_CONFIG_DIR=/fake/home/.claude CODEX_HOME="$C_TMP/codex" bash "$PLUGIN/scripts/costs.sh" collect --repo "$C_REPO" --lane cst >/dev/null 2>&1)
check_rc "a Claude folder outside the temp folder: refused" 97 $?

rm -rf "${C_TMP:?}"
