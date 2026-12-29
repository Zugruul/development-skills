#!/usr/bin/env bash
# section-terminalslife.sh -- sourced by run-tests.sh; do not run standalone.
# What the rest of the engine does with a prepared terminal (terminal.sh): its NEEDS YOU item is never held
# back by a working lane and never an ask-need event (no dialog), an agent that waits for it is not nudged,
# a close of its lane asks first while it runs, and the engine loop finds a lost one.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

L_TMP="$(cd "$(mktemp -d)" && pwd -P)"
L_REPO="$L_TMP/repo"
git init -q -b main "$L_REPO" && git -C "$L_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
data_rules_none "$L_TMP/config"
L_FILE="$L_TMP/state/herdr-graph/terminals.json"
lx() { local s="$1"; shift; (cd "$L_REPO" && env -u HERDR_PLUGIN_ID -u HERDR_TAB_ID -u HERDR_GRAPH_LANE_AGENT -u HERDR_GRAPH_AUTO_ASK HERDR_PANE_ID=w1:p1 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$L_TMP" HERDR_ENV=1 HERDR_WORKSPACE_ID=w1 NO_COLOR=1 \
    HERDR_GRAPH_INTERVAL=0 HERDR_CTL_INTERVAL=0 HERDR_GRAPH_BRIEF_WAIT=1 HERDR_GRAPH_NO_SIGNAL=1 XDG_STATE_HOME="$L_TMP/state" XDG_CONFIG_HOME="$L_TMP/config" bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
lset() { jq -c "$1" "$L_FILE" >"$L_FILE.t" && mv "$L_FILE.t" "$L_FILE"; }
l_agent() { # the status of the lane's agent; the other state (tabs, panes) stays
    local old='{}'
    [ ! -s "$L_TMP/state.json" ] || old="$(cat "$L_TMP/state.json")"
    jq -c --arg s "$1" --arg t "$(printf 'I asked for it.\n────────────\n❯ \n────────────\n')" '.agents = {graph: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "working"},
        "claude-fix": {name: "claude-fix", pane_id: "w2:p1", agent: "claude", agent_status: $s, state_change_seq: 3, screen: $t}}' <<<"$old" >"$L_TMP/state.json"
    : >"$L_TMP/calls.log"
}
l_agent working
lx session set --key pane --value w1:p1 >/dev/null
lx session set --key orchestrator --value graph >/dev/null
lx lane new --repo "$L_REPO" --lane fix --pattern investigate --idea "a fix" --owner graph --workspace w2 >/dev/null
lx lane node --repo "$L_REPO" --lane fix --node investigate --status running --agent claude-fix >/dev/null

echo "== terminals life: the item shows at once, also while its lane works =="
lx terminal add --title "Install it" --why "It needs root" --does "It installs" --cwd "$L_REPO" --cmd "sudo make install" --repo "$L_REPO" --lane fix --node investigate >/dev/null
lx session add --list needs --person access --title "Merge the fix" --text "Merge it" --lane fix --repo "$L_REPO" >/dev/null
check_eq "only the other item of the lane is held" '["Merge the fix"]' "$(lx status --json --repo "$L_REPO" --no-gh | jq -c '[.[] | select(.lane == "fix")][0].waiting_needs | map(.title)')"
check "the items of the lane do not go while a step waits for the user" "NOT REMOVED" "$(lx session del --list needs --lane fix 2>&1)"
lx terminal close --id 1 >/dev/null
lx session del --list needs --lane fix >/dev/null
lx session add --list needs --person access --title "Merge the fix" --text "Merge it" --lane fix --repo "$L_REPO" >/dev/null
lx terminal add --title "Install it" --why "It needs root" --does "It installs" --cwd "$L_REPO" --cmd "sudo make install" --repo "$L_REPO" --lane fix --node investigate >/dev/null
lset '.terminals[0].pid = '"$$"

echo "== terminals life: no dialog, and no message to the lane's agent =="
lx notify reconcile --session graph >/dev/null
l_ev="$(lx notify list --session graph)"
check "the other item is still asked" "fix/- ask-need" "$l_ev"
check_eq "the terminal's item is not" 1 "$(grep -c 'ask-need' <<<"$l_ev")"
l_agent idle
printf 'More\n' >"$L_TMP/more.md"
check_absent "a follow-up to the agent names no held terminal" "Your turn: " "$(lx brief send --agent claude-fix --file "$L_TMP/more.md")"

echo "== terminals life: an agent that waits for a terminal is not nudged =="
l_agent idle
lx drift --repo "$L_REPO" >/dev/null
l_out="$(lx engine tick --repo "$L_REPO" --wait)"
check_absent "no nudge while it waits for the user" "Your turn ended" "$(cat "$L_TMP/calls.log")"
check "the tick says why" "waits for terminal 2" "$l_out"
lset '.terminals[0].state = "running"'
lx engine tick --repo "$L_REPO" --wait >/dev/null
check_absent "nor while the command runs" "Your turn ended" "$(cat "$L_TMP/calls.log")"

echo "== terminals life: a lane with a running terminal asks first =="
l_out="$(lx engine close --repo "$L_REPO" --lane fix --abandon --yes --text "not needed")"; rc=$?
check "the close names the terminal" "NOT CLOSED: terminal 2 (Install it) runs" "$l_out"
check_rc "exit 6" 6 "$rc"
check "force does not skip it" "NOT CLOSED: terminal 2" "$(lx engine close --repo "$L_REPO" --lane fix --force --yes)"
check "nor does a release" "NOT RELEASED: terminal 2" "$(lx engine release --repo "$L_REPO" --lane fix)"
check_eq "nothing was closed" "" "$(grep '^tab close' "$L_TMP/calls.log")"
lset '.terminals[0].state = "failed" | .terminals[0].exit = 1'
lx drift --repo "$L_REPO" >/dev/null
lx engine tick --repo "$L_REPO" --wait >/dev/null
check "ended: the nudge is back" "Your turn ended" "$(cat "$L_TMP/calls.log")"
lx engine close --repo "$L_REPO" --lane fix --abandon --yes --text "not needed" >/dev/null
check_eq "an ended one closes with its lane" 0 "$(jq '.terminals | length' "$L_FILE")"
check_absent "with no event of a lost terminal" "terminal-lost" "$(lx notify list --session graph)"

echo "== terminals life: the engine loop finds a lost one =="
lx terminal add --title "Alone" --why "It needs root" --does "It installs" --cwd "$L_REPO" --cmd "sudo true" >/dev/null
lset '.terminals[0] += {pid: 2, ident: "another process"}'
(cd "$L_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$L_TMP" XDG_STATE_HOME="$L_TMP/state" XDG_CONFIG_HOME="$L_TMP/config" HERDR_GRAPH_NO_SIGNAL=1 \
    HERDR_GRAPH_TICK_EVERY=1800 HERDR_GRAPH_LOOP_TICK_LIMIT=1 HERDR_GRAPH_LOOP_GH_LIMIT=1 GRAPH_GH=/nonexistent bash "$PLUGIN/scripts/engine.sh" loop </dev/null >/dev/null 2>&1 &)
for _ in $(seq 150); do [ "$(jq -r '.terminals[0].state' "$L_FILE" 2>/dev/null)" != lost ] || break; sleep 0.2; done
check_eq "the loop's check found it" lost "$(jq -r '.terminals[0].state' "$L_FILE")"
for _ in $(seq 50); do lx notify list --session graph | grep -q terminal-lost && break; sleep 0.2; done
check "and raised its event" "session/- terminal-lost" "$(lx notify list --session graph)"

stop_loops
rm -rf "${L_TMP:?}"
