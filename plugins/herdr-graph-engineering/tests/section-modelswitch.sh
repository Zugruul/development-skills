#!/usr/bin/env bash
# section-modelswitch.sh -- sourced by run-tests.sh; do not run standalone.
# lane.sh set --key model[.<node>] switches the running agent the lane owns (model-switch.sh): it types
# /model only into a ready pane with an empty input box, and believes only what the screen then says.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

W_TMP="$(mktemp -d)"
W_REPO="$W_TMP/repo"
git init -q -b main "$W_REPO" && git -C "$W_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
ws() { local s="$1"; shift; (cd "$W_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID XDG_CONFIG_HOME="$W_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$W_TMP" HERDR_GRAPH_MODEL_WAIT=1 HERDR_CTL_INTERVAL=0.1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
ws lane new --repo "$W_REPO" --lane s1 --pattern solo --idea x --gate true --branch feat/s1 >/dev/null
(cd "$W_REPO" && HERDR_GRAPH_IN_TICK=1 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$W_TMP" bash "$PLUGIN/scripts/lane.sh" own --repo "$W_REPO" --lane s1 --kind agent --id a1 --pane w1:p2 >/dev/null)
yq -i '.nodes.impl.agent = "a1" | .nodes.impl.status = "running"' "$W_REPO/.git/herdr-graph/s1.yaml"
RULE='────────────────'
box() { printf '%s\n❯ %s\n%s' "$RULE" "${1:-}" "$RULE"; }
done_screen="$(printf '❯ /model haiku\n  ⎿  Set model to Haiku\n%s' "$(box)")"
# agent: kind status screen [screen after the keys]
agent_is() {
    jq -n --arg k "$1" --arg s "$2" --arg a "$3" --arg c "${4:-}" '{agents: {a1: ({name: "a1", agent: $k, agent_status: $s, pane_id: "w1:p2", screen: $a} + (if $c != "" then {cleared: $c} else {} end))}}' >"$W_TMP/state.json"
}
typed() { jq -c '[(.sent // [])[] | .text // .keys]' "$W_TMP/state.json"; }
setm() { ws lane set --repo "$W_REPO" --lane s1 --key "${2:-model.impl}" --value "$1"; }

echo "== model switch: a running claude agent =="
agent_is claude working "$(box)" "$done_screen"
out="$(setm haiku)"
check "switched, confirmed by the screen" "MODEL s1 impl haiku (running agent switched)" "$out"
check "it says the default was saved" "default for new sessions" "$out"
check_eq "the command and one Enter" '["/model haiku","enter"]' "$(typed)"
agent_is claude idle "$(box)" "$done_screen"
setm "" >/dev/null # the node's own model would win over the lane's
check "the lane key switches it too" "MODEL s1 impl haiku (running agent switched)" "$(setm haiku model)"
agent_is claude idle "$(box)"
check "no confirmation on the screen: not confirmed" "MODEL s1 impl opus[1m] (not confirmed:" "$(setm 'opus[1m]')"

agent_is claude idle "$(box)" "$(printf 'Switch model?\n❯ 1. Yes, switch to Haiku\n  2. No, go back')"
setm haiku >/dev/null
check_eq "claude's own Switch model? question gets one Enter" '["/model haiku","enter","enter"]' "$(typed)"
agent_is codex working '› ' '• Model changed to gpt-x high for this conversation'
check "codex is confirmed by its line" "MODEL s1 impl gpt-x (running agent switched)" "$(setm gpt-x)"

echo "== model switch: nothing is typed =="
agent_is claude blocked "$(box)"
check "blocked" "not switched: it is blocked" "$(setm haiku)"
check_eq "blocked: no keys" '[]' "$(typed)"
agent_is claude idle "$(box 'a draft')"
check "unsent text" "not switched: its input box holds unsent text" "$(setm haiku)"
check_eq "unsent text: no keys" '[]' "$(typed)"
agent_is claude idle "$(box)"
out="$(setm 'a b')"; rc=$?
check_rc "a bad value is refused" 2 "$rc"
check_eq "bad value: no keys" '[]' "$(typed)"
agent_is opencode idle "$(box)"
out="$(setm haiku)"
check "a client without a command: stored" "MODEL s1 model.impl haiku" "$out"
check "a client without a command: says so" "not switched: opencode has no command" "$out"
check_eq "opencode: no keys" '[]' "$(typed)"
printf '{}' >"$W_TMP/state.json"
check_eq "no running agent: today's output" "MODEL s1 model.impl haiku" "$(setm haiku)"

echo "== model switch: a storage of a later release =="
agent_is claude idle "$(box)" "$done_screen"
out="$(mkdir -p "$W_TMP/late/herdr-graph" && echo 2 >"$W_TMP/late/herdr-graph/epoch" && XDG_STATE_HOME="$W_TMP/late" ws model-switch --agent a1 --pane w1:p2 --model haiku)"; rc=$?
check_rc "a later storage epoch stops it" 9 "$rc"
check "it says why" "PLUGIN TOO OLD" "$out"
check_eq "a later storage epoch: no keys" '[]' "$(typed)"
check_eq "a later storage epoch: nothing written in the state folder" "epoch" "$(ls -A "$W_TMP/late/herdr-graph")"

stop_loops
rm -rf "${W_TMP:?}"
