#!/usr/bin/env bash
# section-reload.sh -- sourced by run-tests.sh; do not run standalone.
# After a self-update (reload.want), notify.sh types /reload-plugins into the Claude Code
# orchestrator once per update, only while it is idle with an empty input box (src/events.sh reload_push),
# then wakes it once the reload has finished, or after a bounded wait (src/events.sh reload_wake).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== reload after a self-update =="

R_TMP="$(mktemp -d)"
rg() { local s="$1"; shift; (cd "$R_TMP" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$R_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$R_TMP/config" HERDR_GRAPH_RELOAD_WAIT=2 HERDR_GRAPH_RELOAD_POLL=0.2 HERDR_GRAPH_RELOAD_RECHECK="${R_RECHECK:-1}" bash "$PLUGIN/scripts/$s.sh" "$@"); }
R_EMPTY=$'────────\n› \n────────'
R_DRAFT=$'────────\n› my own words\n────────'
R_DONE=$'❯ /reload-plugins\n  ⎿  Reloaded: 5 plugins\n────────\n› \n────────'
R_STYLED=$'❯ /reload-plugins\n  ⎿  \e[1mReloaded\e[22m: 5 plugins\n────────\n› \n────────'
R_WOKE=$'❯ /reload-plugins\n  ⎿  Reloaded: 5 plugins\n❯ graph: plugins reloaded. Resume: ...\n⏺ Resumed.\n────────\n› \n────────'
rstate() { # status [screen] [kind]
    jq -cn --arg s "$1" --arg scr "${2:-$R_EMPTY}" --arg k "${3:-claude}" \
        '{agents: {graph: {name: "graph", pane_id: "w1:p1", agent: $k, agent_status: $s, screen: $scr}}}' >"$R_TMP/state.json"
}
rsent() { jq -r '.agents.graph.last_prompt // "none"' "$R_TMP/state.json"; }
rwant() { printf '%s\n' "$1" >"$XDG_STATE_HOME/herdr-graph/sessions/reload.want"; }
rwoken() { bash "$PLUGIN/scripts/wait.sh" --timeout 10 --every 1 --file "$R_TMP/state.json" --contains "Resume:" >/dev/null 2>&1; rsent; }

rstate idle
rg session set --key pane --value w1:p1 >/dev/null
rg notify push --session graph >/dev/null 2>&1
check "no update: nothing is typed" "none" "$(rsent)"

rwant 111
rstate working
rg notify push --session graph >/dev/null 2>&1
check "a working orchestrator: not typed yet" "none" "$(rsent)"
rstate idle "$R_DRAFT"
rg notify push --session graph >/dev/null 2>&1
check "a draft in the input box: not typed" "none" "$(rsent)"
rstate idle
rg notify push --session graph >/dev/null 2>&1
check "idle at a later pass: /reload-plugins is typed" "/reload-plugins" "$(rsent)"
rstate idle "$R_DONE"
check "the reload finished: the wake follows it" "graph: plugins reloaded after an update. Resume: run the after-a-compaction steps" "$(rwoken)"

rstate idle
rg notify push --session graph >/dev/null 2>&1
check "the same update: never typed twice" "none" "$(rsent)"
sleep 3
rg notify push --session graph >/dev/null 2>&1
check "the same update: never woken twice" "none" "$(rsent)"

rwant 222
rg notify push --session graph >/dev/null 2>&1
check "a new update: typed once more" "/reload-plugins" "$(rsent)"
rstate working "$R_DONE"
sleep 3
check "a working orchestrator: no wake" "none" "$(rsent)"
rstate idle
rg notify push --session graph >/dev/null 2>&1
check "the wait ended while it worked: the first later pass checks again first" "none" "$(rsent)"
sleep 1.2
rstate idle
rg notify push --session graph >/dev/null 2>&1
check "the wait ended while it worked: a later pass wakes it" "the reload was not confirmed" "$(rsent)"

rwant 333
rstate idle
rg notify push --session graph >/dev/null 2>&1
check "a third update: typed" "/reload-plugins" "$(rsent)"
rstate idle
check "no Reloaded line within the wait: the wake still goes, and says so" "graph: /reload-plugins was typed after an update; the reload was not confirmed: if the new version is not loaded, ask the user to type /reload-plugins in this chat. Resume:" "$(rwoken)"
rstate idle
sleep 3
rg notify push --session graph >/dev/null 2>&1
check "the timed-out update: woken once only" "none" "$(rsent)"

rwant 444
rstate idle "$R_EMPTY" codex
rg notify push --session graph >/dev/null 2>&1
check "a Codex orchestrator: nothing is typed" "none" "$(rsent)"
sleep 3
rg notify push --session graph >/dev/null 2>&1
check "a Codex orchestrator: no wake" "none" "$(rsent)"
rstate idle "$R_DONE" codex
rg notify push --session graph >/dev/null 2>&1
check "a Codex orchestrator with a Reloaded line: no wake" "none" "$(rsent)"

rstate idle "$R_DONE"
rg notify push --session graph >/dev/null 2>&1
check "a reload the user typed: one wake" "graph: plugins reloaded. Resume: run the after-a-compaction steps" "$(rsent)"
rstate idle "$R_DONE"
rg notify push --session graph >/dev/null 2>&1
check "two reloads close together: woken once" "none" "$(rsent)"
sleep 3
rstate idle "$R_WOKE"
rg notify push --session graph >/dev/null 2>&1
check "the wake answered the reload: not woken again" "none" "$(rsent)"
rstate idle "$R_DONE"
rg notify push --session graph >/dev/null 2>&1
check "a later reload the user typed: woken again" "graph: plugins reloaded. Resume:" "$(rsent)"

rwant 555
sleep 3
rstate idle
rg notify push --session graph >/dev/null 2>&1
check "a fifth update: typed" "/reload-plugins" "$(rsent)"
rstate idle "$R_STYLED"
check "a Reloaded line split by styles: confirmed" "graph: plugins reloaded after an update. Resume:" "$(rwoken)"

rwant 666
rstate idle
R_RECHECK=3 rg notify push --session graph >/dev/null 2>&1
check "a sixth update: typed" "/reload-plugins" "$(rsent)"
rstate idle
sleep 3.5
check "the first check missed the reload: no wake yet" "none" "$(rsent)"
rstate idle "$R_DONE"
check "the second check sees it: confirmed" "graph: plugins reloaded after an update. Resume:" "$(rwoken)"

rm -rf "${R_TMP:?}"
