#!/usr/bin/env bash
# section-reload.sh -- sourced by run-tests.sh; do not run standalone.
# After a self-update (reload.want), notify.sh types /reload-plugins into the Claude Code
# orchestrator once per update, only while it is idle with an empty input box (src/events.sh reload_push).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== reload after a self-update =="

R_TMP="$(mktemp -d)"
rg() { local s="$1"; shift; (cd "$R_TMP" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$R_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$R_TMP/config" bash "$PLUGIN/scripts/$s.sh" "$@"); }
R_EMPTY=$'────────\n› \n────────'
R_DRAFT=$'────────\n› my own words\n────────'
rstate() { # status [screen] [kind]
    jq -cn --arg s "$1" --arg scr "${2:-$R_EMPTY}" --arg k "${3:-claude}" \
        '{agents: {graph: {name: "graph", pane_id: "w1:p1", agent: $k, agent_status: $s, screen: $scr}}}' >"$R_TMP/state.json"
}
rsent() { jq -r '.agents.graph.last_prompt // "none"' "$R_TMP/state.json"; }
rwant() { printf '%s\n' "$1" >"$XDG_STATE_HOME/herdr-graph/sessions/reload.want"; }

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

rstate idle
rg notify push --session graph >/dev/null 2>&1
check "the same update: never typed twice" "none" "$(rsent)"

rwant 222
rg notify push --session graph >/dev/null 2>&1
check "a new update: typed once more" "/reload-plugins" "$(rsent)"

rwant 333
rstate idle "$R_EMPTY" codex
rg notify push --session graph >/dev/null 2>&1
check "a Codex orchestrator: nothing is typed" "none" "$(rsent)"

rm -rf "${R_TMP:?}"
