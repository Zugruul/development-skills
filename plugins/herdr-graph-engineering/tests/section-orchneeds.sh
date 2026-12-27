#!/usr/bin/env bash
# section-orchneeds.sh -- sourced by run-tests.sh; do not run standalone.
# The orchestrator's own NEEDS YOU entry: session.sh's needs list and typing one of its
# prompts (notify.sh prompt, what the panel runs) against the stub herdr.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

N_TMP="$(mktemp -d)"
NSC="$PLUGIN/scripts"
ng() { local s="$1"; shift; (cd "$N_TMP" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$N_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_KEY_WAIT=0 XDG_CONFIG_HOME="$N_TMP/config" bash "$NSC/$s.sh" "$@"); }
RULE='────────────'
EMPTY_BOX="$RULE"$'\n''❯ '$'\n'"$RULE"
DRAFT_BOX="$RULE"$'\n''❯ half a draft'$'\n'"$RULE"
# agent_state status [kind] [pane] [screen] [screen after the clear keys]
nstate() {
    jq -cn --arg s "$1" --arg k "${2:-claude}" --arg p "${3:-w1:p1}" --arg scr "${4:-$DRAFT_BOX}" --arg after "${5-$EMPTY_BOX}" \
        '{agents: {graph: ({name: "graph", pane_id: $p, agent: $k, agent_status: $s, screen: $scr}
            + (if $after != "" then {cleared: $after} else {} end))}}' >"$N_TMP/state.json"
    : >"$N_TMP/calls.log"
}
nsent() { jq -r '.sent // [] | .[] | "\(.pane) \(if .keys then "keys \(.keys)" else "text \(.text)" end)"' "$N_TMP/state.json"; }

echo "== orchestrator needs: the session list =="
nstate idle
ng session set --key pane --value w1:p1 >/dev/null
out="$(ng session add --list needs --person access --text "Reload the plugins" --prompt "/reload-plugins" --prompt "go on with the lanes")"
check "an entry is added" "ADDED needs 1" "$out"
check "with its prompts, in order" '["/reload-plugins","go on with the lanes"]' "$(ng session show --json | jq -c '.needs[0].prompts')"
ng session add --list needs --person access --text x --prompt $'two\nlines' >/dev/null 2>&1
check_rc "a prompt with a newline is refused (it would submit itself)" 2 $?
ng session add --list needs --person access --text x --prompt "-flag" >/dev/null 2>&1
check_rc "a prompt starting with - is refused (herdr would read a flag)" 2 $?
ng session add --list notes --text x --prompt y >/dev/null 2>&1
check_rc "--prompt is only for the needs list" 2 $?
mkdir -p "$XDG_STATE_HOME/herdr-graph"
echo '{"v": 1, "next_id": 2, "declined": [], "terminals": [{"id": 1, "session": "graph", "pane": "w9:p3", "state": "waiting", "pid": 0}]}' >"$XDG_STATE_HOME/herdr-graph/terminals.json"
out="$(ng session add --list needs --person access --title "Look at the step" --text "the step in pane w9:p3" --pane w9:p3)"
check "an entry with a pane that terminal.sh opened is added" "ADDED needs 2" "$out"
check "it keeps the pane the user must act in ([focus] in the panel)" "w9:p3" "$(ng session show --json | jq -r '.needs[1].pane')"
check "an entry without --pane has no pane" "null" "$(ng session show --json | jq -c '.needs[0].pane')"
ng session add --list notes --text x --pane w9:p3 >/dev/null 2>&1
check_rc "--pane is only for the needs list" 2 $?
ng session add --list needs --person access --text x --pane $'w9\np3' >/dev/null 2>&1
check_rc "a pane id with a newline is refused" 2 $?
rm -f "${XDG_STATE_HOME:?}/herdr-graph/terminals.json"
ng session add --list needs --text x --pane w9:p3 >/dev/null 2>&1
check_rc "a pane that was made by hand is refused" 6 $?
nstate idle && jq -c '.panes_gone = ["w9:p3"]' "$N_TMP/state.json" >"$N_TMP/s" && mv "$N_TMP/s" "$N_TMP/state.json"
ng session del --list needs --id 2 >/dev/null

echo "== orchestrator needs: typing a prompt (notify.sh prompt, what the panel runs) =="
nprompt() { ng notify prompt --session graph --id 1 --index "${1:-0}" 2>&1; }
nstate idle
out="$(nprompt)"
check "the clear keys go first" "w1:p1 keys ctrl+e ctrl+u" "$(nsent | head -1)"
check "then the text, in the orchestrator's pane" "w1:p1 text /reload-plugins" "$(nsent | sed -n 2p)"
check "the text is sent once" "1" "$(nsent | grep -c ' text ')"
check "then it is submitted with one Enter, as [start] submits" "w1:p1 keys enter" "$(nsent | tail -1)"
check "Enter is pressed once" "1" "$(nsent | grep -c ' keys enter$')"
check "it says it was sent" "sent" "$out"
check_absent "never ctrl+c or esc" "ctrl+c" "$(cat "$N_TMP/calls.log")"
nstate "done" opencode
out="$(nprompt)"
check "OpenCode: the same keys and text" "w1:p1 text /reload-plugins" "$(nsent | tail -1)"
check_absent "OpenCode: a box that cannot be seen empty is not submitted" "keys enter" "$(nsent)"
check "OpenCode: it says to check the box" "typed: check the box, then press Enter" "$out"
nstate idle codex
nprompt 1 >/dev/null
check "the second index sends the second prompt" "w1:p1 text go on with the lanes" "$(nsent | grep " text " | tail -1)"
nstate working
out="$(nprompt)"; rc=$?
check "working: no key and no text goes into its box" "0" "$(nsent | grep -c .)"
check "working: the prompt reaches it as a queued message (herdr agent prompt)" "/reload-plugins" "$(jq -r '.agents.graph.last_prompt // ""' "$N_TMP/state.json")"
check_rc "working: a queued delivery is a success (the panel marks [send] done)" 0 "$rc"
check "working: it says it was queued" "sent: queued for the busy orchestrator" "$out"
check "working: nothing waits for an idle orchestrator" "none" "$([ -e "$XDG_STATE_HOME/herdr-graph/sessions/graph.prompt.json" ] && echo waits || echo none)"
nstate working
jq -c '.prompt = "blocked"' "$N_TMP/state.json" >"$N_TMP/s.json" && mv "$N_TMP/s.json" "$N_TMP/state.json"
out="$(nprompt)"; rc=$?
check_rc "working, and herdr cannot queue it: a failure, never a done [send]" 1 "$rc"
check "it says why, and to press [send] again" "not sent: orchestrator busy and herdr could not queue the prompt; press [send] to retry" "$out"
nstate "done" opencode
out="$(nprompt)"; rc=$?
check_rc "a prompt typed but not submitted is no done [send]" 1 "$rc"
# a click from before this change left a waiting mark: the poll delivers it, also while the orchestrator works
jq -cn '{id: 1, n: 0, text: "/reload-plugins", state: "waiting", since: 4102444800}' >"$XDG_STATE_HOME/herdr-graph/sessions/graph.prompt.json"
nstate working
out="$(ng notify prompt --session graph --retry 2>&1)"
check "a waiting prompt reaches a busy orchestrator as a queued message" "/reload-plugins" "$(jq -r '.agents.graph.last_prompt // ""' "$N_TMP/state.json")"
check "and its waiting mark ends" "none" "$([ -e "$XDG_STATE_HOME/herdr-graph/sessions/graph.prompt.json" ] && echo waits || echo none)"
jq -cn '{id: 1, n: 0, text: "/reload-plugins", state: "waiting", since: 4102444800}' >"$XDG_STATE_HOME/herdr-graph/sessions/graph.prompt.json"
nstate idle
ng notify prompt --session graph --retry >/dev/null 2>&1
check "idle again: the waiting prompt is typed" "w1:p1 text /reload-plugins" "$(nsent | grep " text " | tail -1)"
check "and submitted with one Enter" "w1:p1 keys enter" "$(nsent | tail -1)"
for st in blocked unknown; do
    nstate "$st"
    out="$(nprompt)"
    check "$st: nothing is sent" "0" "$(nsent | grep -c ' text ')"
done
# another session records that pane: it is not this orchestrator moved there (#836), so no rebind
ng session set --session other --key pane --value w2:p2 >/dev/null
nstate idle claude w2:p2
out="$(nprompt)"
check "the agent is in a pane another session records: nothing is sent" "0" "$(nsent | grep -c .)"
nstate idle claude w1:p1 "$DRAFT_BOX" ""
out="$(nprompt)"
check "a box that does not clear gets no text" "0" "$(nsent | grep -c ' text ')"

NREPO="$N_TMP/repo"
git init -q -b main "$NREPO" && git -C "$NREPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
ng lane new --repo "$NREPO" --lane why-slow --pattern investigate --idea y >/dev/null
ng lane ask --person access --repo "$NREPO" --lane why-slow --node investigate --text "Staging or production?" >/dev/null
nstate idle
check "next-needs-me goes to the orchestrator when only it needs you" "FOCUSED graph" "$(cd "$N_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$N_TMP" XDG_STATE_HOME="$XDG_STATE_HOME" HERDR_PLUGIN_STATE_DIR="$N_TMP/plugin" bash -c 'bash "$1/panel-action.sh" next-needs-me' _ "$NSC")"

echo "== orchestrator needs: it leaves =="
ng session del --list needs --id 1 >/dev/null
check "session.sh del removes it" "0" "$(ng session show --json | jq '.needs | length')"
check "the orchestrate skill records such entries" "session.sh add --list needs --person REASON" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"


echo "== orchestrator needs: no test writes to the real state folder (Item 5) =="
check "the suite names the real state folder" "/herdr-graph" "${HERDR_GRAPH_TEST_REAL_STATE:-}"
check_absent "and this section's state is not it" "$HERDR_GRAPH_TEST_REAL_STATE" "$XDG_STATE_HOME/herdr-graph"
# a stand-in for the real folder (never the real one): a script run against it is refused
out="$(HERDR_GRAPH_TEST_REAL_STATE="$N_TMP/real/herdr-graph" XDG_STATE_HOME="$N_TMP/real" ng session add --list needs --person access --title t --text x --prompt p1 --prompt p2 2>&1)"; rc=$?
check_rc "session.sh against the real state folder under the suite: refused" 97 "$rc"
check "it says why" "TEST GUARD: session.sh runs under the test suite against the real state folder" "$out"
check "and writes nothing there" "empty" "$([ -e "$N_TMP/real/herdr-graph" ] && echo written || echo empty)"
out="$(HERDR_GRAPH_TEST_REAL_STATE="$N_TMP/real/herdr-graph" XDG_STATE_HOME="$N_TMP/real" ng brief send --agent a --file /nonexistent 2>&1)"; rc=$?
check_rc "brief.sh too (src/herdr.sh)" 97 "$rc"
out="$(HERDR_GRAPH_TEST_REAL_STATE="$N_TMP/real/herdr-graph" ng session add --list needs --person access --title t --text x --prompt p1 2>&1)"; rc=$?
check_rc "a scratch state folder runs as before" 0 "$rc"

rm -rf "$N_TMP"
