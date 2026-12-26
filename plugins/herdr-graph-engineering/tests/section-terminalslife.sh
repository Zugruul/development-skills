#!/usr/bin/env bash
# section-terminalslife.sh -- sourced by run-tests.sh; do not run standalone.
# What the rest of the plugin does with a terminal of the user (terminal.sh): its NEEDS YOU item is never held
# back by a working lane and never an ask-need event (no dialog), an agent that waits for it is not stopped, a
# renamed lane keeps it, the engine loop finds a lost one, and the tool guard keeps every agent out of the pane.
# shellcheck disable=SC2016
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_terminals.sh
. "$HERE/_terminals.sh"
E_ENV+=(HERDR_GRAPH_INTERVAL=0 HERDR_CTL_INTERVAL=0 HERDR_GRAPH_BRIEF_WAIT=1)
l_agent() { # the status of the lane's agent
    jq -c --arg s "$1" --arg t "$(printf 'I asked for it.\n────────────\n❯ \n────────────\n')" '.agents = {graph: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "working"},
        "claude-fix": {name: "claude-fix", pane_id: "w2:p1", agent: "claude", agent_status: $s, state_change_seq: 3, screen: $t}}' "$E_TMP/state.json" >"$E_TMP/s" && mv "$E_TMP/s" "$E_TMP/state.json"
    : >"$E_TMP/calls.log"
}
l_agent working
ex lane new --repo "$E_REPO" --lane fix --pattern investigate --idea "a fix" --owner graph --workspace w2 >/dev/null
ex lane node --repo "$E_REPO" --lane fix --node investigate --status running --agent claude-fix >/dev/null

echo "== terminals life: the item shows at once, also while its lane works =="
eadd "Install it" "sudo make install" --repo "$E_REPO" --lane fix --node investigate >/dev/null
eset '.terminals[0].pid = '"$$"
ex session add --list needs --title "Merge the fix" --text "Merge it" --lane fix --repo "$E_REPO" >/dev/null
check_eq "only the other item of the lane is held" '["Merge the fix"]' "$(ex status --json --repo "$E_REPO" --no-gh | jq -c '[.[] | select(.lane == "fix")][0].waiting_needs | map(.title)')"

echo "== terminals life: no dialog, and no message to the lane's agent =="
l_agent idle
ex notify reconcile --session graph >/dev/null
l_ev="$(ex notify list --session graph)"
check_eq "the other item is asked, the item of the terminal is not" 1 "$(grep -c 'ask-need' <<<"$l_ev")"
printf 'More\n' >"$E_TMP/more.md"
check_absent "a follow-up to the agent names no held terminal" "Your turn: " "$(ex brief send --agent claude-fix --file "$E_TMP/more.md")"

echo "== terminals life: an agent that waits for it is not stopped =="
l_agent idle
ex drift --repo "$E_REPO" >/dev/null
ex engine tick --repo "$E_REPO" --wait >/dev/null
l_node() { ex status --json --repo "$E_REPO" --no-gh | jq -c '[.[] | select(.lane == "fix")][0].nodes[] | select(.node == "investigate")'; }
check_absent "no nudge while it waits for the user" "Your turn ended" "$(ecalls)"
check_eq "the view names the terminal, and no stop" '[1,null]' "$(l_node | jq -c '[.terminal, .drift]')"
check "the resume text says it" "waits for terminal 1" "$(ex resume --session graph)"
check "and lists the terminal" "1  waiting  Install it" "$(ex resume --session graph)"
eset '.terminals[0] += {state: "failed", exit: 1}'
check_eq "ended: stopped again" '[null,"stopped"]' "$(l_node | jq -c '[.terminal, .drift.kind]')"

echo "== terminals life: a renamed lane keeps its terminal =="
ex lane rename --repo "$E_REPO" --lane fix --to fixed >/dev/null
check_eq "the new name" fixed "$(ef '.terminals[0].lane')"

echo "== terminals life: the guard keeps every agent out of the pane =="
l_guard() { # name, allow or deny, command
    local rc
    jq -cn --arg c "$3" --arg d "$E_REPO" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | (cd "$E_REPO" && "${E_ENV[@]}" HERDR_PANE_ID=w1:p1 bash "$PLUGIN/scripts/data-rules.sh" guard >/dev/null 2>&1)
    rc=$?
    check_eq "$1" "$2" "$(case "$rc" in 0) echo allow ;; 2) echo deny ;; *) echo "exit $rc" ;; esac)"
}
l_p="$(ef '.terminals[0].pane')"
eset '.terminals[0] += {state: "waiting", exit: null}'
l_guard "waiting: no keys" deny "herdr pane send-keys $l_p Enter"
l_guard "no text" deny "herdr pane send-text '$l_p' YES"
l_guard "no command" deny "bash scripts/hx.sh pane run $l_p x"
l_guard "no move" deny "herdr pane move $l_p --new-tab"
l_guard "no close behind another command" deny "true; herdr pane close $l_p"
l_guard "no prompt" deny "herdr agent prompt $l_p hello"
l_guard "an option before the verb hides nothing" deny "herdr --session main pane send-keys $l_p Enter"
l_guard "its terminal id" deny "herdr terminal attach $(ef '.terminals[0].terminal_id')"
l_guard "a target in a variable" deny 'herdr pane send-keys $P Enter'
l_guard "waiting: a read is permitted" allow "herdr pane read $l_p --lines 5"
l_guard "another pane is permitted" allow "herdr pane send-keys w1:p1 Enter"
l_guard "a prompt with a dollar sign to another agent" allow 'herdr agent prompt claude-fix "it costs $5"'
eset '.terminals[0].state = "running"'
l_guard "running: no read" deny "herdr pane read $l_p --lines 5"
l_guard "running: no wait on its output" deny "herdr pane wait-output $l_p --match x"
l_guard "running: another pane can be read" allow "herdr pane read w1:p1"
l_guard "no agent starts the program" deny "bash scripts/terminal.sh exec --id 1"
l_guard "no agent acts as the panel" deny "bash scripts/terminal.sh close --id 1 --yes --panel"
l_guard "nor opens it as the panel" deny "bash 'scripts/terminal.sh' show --id 1"
l_guard "a call that only names the script" allow "git add scripts/terminal.sh && shellcheck scripts/terminal.sh"
l_guard "the orchestrator's own calls" allow "bash scripts/terminal.sh result --id 1"
eset '.terminals[0].state = "failed"'
l_guard "ended: the pane can be read again" allow "herdr pane read $l_p"
ex terminal close --id 1 --yes >/dev/null

echo "== terminals life: the engine loop finds a lost one =="
eadd "Alone" "sudo true" >/dev/null
eset '.terminals[0] += {pid: 2, ident: "another process"}'
(cd "$E_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK "${E_ENV[@]}" HERDR_GRAPH_TICK_EVERY=1800 HERDR_GRAPH_LOOP_TICK_LIMIT=1 HERDR_GRAPH_LOOP_GH_LIMIT=1 GRAPH_GH=/nonexistent bash "$PLUGIN/scripts/engine.sh" loop </dev/null >/dev/null 2>&1 &)
euntil estate 2 lost
check_eq "the loop's check found it" lost "$(ef '.terminals[0].state')"
euntil eev "terminal-lost"
check "and raised its event" "session/- terminal-lost" "$(ex notify list --session graph)"

stop_loops
rm -rf "${E_TMP:?}"
