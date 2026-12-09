#!/usr/bin/env bash
# section-datarulesstart.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules, phase 2: the state at the orchestrator's start (start.sh) and at its SessionStart hook
# (resume.sh --hook session-start): in state missing or unconfirmed they print it and add one NEEDS
# YOU item that names the data-rules skill; once the rules are set, the item goes. The skill.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: the state at the orchestrator's start, the skill =="

T_TMP="$(cd "$(mktemp -d)" && pwd -P)"
T_REPO="$T_TMP/repo" T_CFG="$T_TMP/config"
mkdir -p "$T_TMP/home" "$T_CFG" "$T_TMP/state" "$T_TMP/scratch"
git init -q -b main "$T_REPO" && git -C "$T_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
ts() {
    local s="$1"; shift
    (cd "$T_REPO" && env HOME="$T_TMP/home" XDG_CONFIG_HOME="$T_CFG" XDG_STATE_HOME="$T_TMP/state" \
        PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$T_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 HERDR_GRAPH_NO_SIGNAL=1 \
        HERDR_GRAPH_HOOK_WAIT=2 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1)
}
jq -cn --arg d "$T_REPO" '{agents: {o: {name: "graph", pane_id: "w1:p1", tab_id: "w1:t1", workspace_id: "w1", agent: "claude", agent_status: "idle", state_change_seq: 1, cwd: $d, foreground_cwd: $d}}}' >"$T_TMP/state.json"
needs() { ts session show --session graph --json | jq -r '[(.needs // [])[] | select(.title == "Set the data rules")] | length'; }

echo "-- data-rules.sh needs"
out="$(ts data-rules needs --session graph)"; rc=$?
check "missing: the state line says what to do" "DATA RULES missing: Set the data rules for this computer. Run: /herdr-graph-engineering:data-rules" "$out"
check_rc "needs exits 0" 0 "$rc"
check_eq "missing: one NEEDS YOU item" "1" "$(needs)"
check "the item names the skill as its prompt" "/herdr-graph-engineering:data-rules" "$(ts session show --session graph --json | jq -r '.needs[] | select(.title == "Set the data rules") | .prompts[]')"
ts data-rules needs --session graph >/dev/null
check_eq "a second call adds no second item" "1" "$(needs)"

echo "-- start.sh and the SessionStart hook"
out="$(ts start --scratch "$T_TMP/scratch")"
check "start.sh prints the state" "DATA RULES missing" "$out"
check_eq "start.sh keeps one item" "1" "$(needs)"
out="$(printf '{"hook_event_name":"SessionStart","source":"startup"}' | ts resume --hook session-start)"
check "the SessionStart hook gives the state to the chat" "DATA RULES missing" "$(jq -r '.hookSpecificOutput.additionalContext // ""' <<<"$out")"

echo "-- unconfirmed"
data_rules_none "$T_CFG"
yq -i '.marks.sources.x = ["pii"]' "$T_CFG/herdr-graph/data-rules.yaml"
check "unconfirmed: the line says to confirm again" "DATA RULES unconfirmed: The data rules changed. Confirm them again. Run: /herdr-graph-engineering:data-rules" "$(ts data-rules needs --session graph)"

echo "-- set: the item goes"
data_rules_none "$T_CFG"
out="$(ts start --scratch "$T_TMP/scratch")"
check "none: start.sh prints the state" "DATA RULES none" "$out"
check_absent "none: no word to set them" "Set the data rules for this computer" "$out"
check_eq "none: the item is gone" "0" "$(needs)"

echo "-- the skill"
SK="$PLUGIN/skills/data-rules/SKILL.md"
check "the skill exists" "name: data-rules" "$(sed -n '2,/^---$/p' "$SK" 2>/dev/null)"
sk="$(cat "$SK" 2>/dev/null)"
check "the skill runs the setup in a terminal, not in the chat" "data-rules.sh\" setup" "$sk"
check "the skill says the typed text goes to the script, not the chat" "never type" "$sk"
check "the skill shows the state" "data-rules.sh\" status" "$sk"
check "the skill names the --words fallback for stricter changes" "--words" "$sk"
check "the skill says --words never runs under AFK" "AFK" "$sk"
check "the skill asks the setup question in the chat, TL;DR first" "May agents on this computer handle PHI, PII or BAA-only data?" "$sk"
check "the skill offers None as the recommended answer" "None (Recommended)" "$sk"
check "the skill offers the terminal setup for Some" "Some (terminal setup)" "$sk"
check "the skill runs the chat setup of the answer none" "setup --none --words" "$sk"

stop_loops
rm -rf "${T_TMP:?}"
