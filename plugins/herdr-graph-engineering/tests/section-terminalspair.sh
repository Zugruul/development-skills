#!/usr/bin/env bash
# section-terminalspair.sh -- sourced by run-tests.sh; do not run standalone.
# An item of NEEDS YOU for a pane and that pane live and end together, in both directions, and only terminal.sh and
# setup.sh make them: the removal of an item, a pane that is gone, the end of the program, the second way that is
# refused, and the repair of an old pair.
# shellcheck disable=SC2016
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_terminals.sh
. "$HERE/_terminals.sh"

# a process that looks like a shell at its prompt, and one that looks like a shell that runs a script
mkfifo "$E_TMP/idle"
(exec -a -bash cat <>"$E_TMP/idle" >/dev/null 2>&1 7>&-) &
T_SHELL=$!
(exec -a bash tail -f /dev/null >/dev/null 2>&1 7>&-) &
T_SCRIPT=$!
# told_need TITLE PANE: an item as an older version stored it, for a pane that was made by hand
told_need() {
    ex session add --list needs --person access --title "$1" --text "Type YES there" >/dev/null
    yq -i '.needs[-1].pane = "'"$2"'"' "$E_TMP/state/herdr-graph/sessions/graph.yaml"
    ex session add --list notes --text "a write makes the mirror again" >/dev/null
}
nid() { eneeds | jq -r '.[-1].id'; }
closed() { ecalls | grep -c "^pane close $1\$"; }
estub '.shells = {"w1:p80": '"$T_SHELL"', "w1:p81": '"$T_SHELL"', "w1:p82": '"$T_SCRIPT"'} | .busy_panes = ["w1:p81"]'

echo "== terminals pair: the item goes, the pane goes =="
told_need "Say YES" w1:p80
check "a shell at its prompt: removed" "DELETED needs 1" "$(ex session del --list needs --id "$(nid)")"
check_eq "and its pane is closed" 1 "$(closed w1:p80)"
check_eq "no item is left" 0 "$(eneeds | jq length)"
for p in w1:p81 w1:p82 w1:p83; do
    told_need "Say YES" "$p"
    out="$(ex session del --list needs --id "$(nid)")"; rc=$?
    check "$p, a program that runs, or no answer: refused" "NOT REMOVED" "$out"
    check_rc "$p: exit 6" 6 "$rc"
    check_eq "$p: the item stays, and the pane too" "1 0" "$(eneeds | jq length) $(closed "$p")"
    estub '.panes_gone += ["'"$p"'"]'
    ex session del --list needs --id "$(nid)" >/dev/null
    check_eq "$p is gone: the item can go" 0 "$(eneeds | jq length)"
done
told_need "Say YES" w1:p80
estub '.pane_close = "fail"'
check "a pane that does not close: the item stays" "NOT REMOVED" "$(ex session del --list needs --id "$(nid)")"
check_eq "it is there" 1 "$(eneeds | jq length)"
estub 'del(.pane_close)'
ex session del --list needs --id "$(nid)" >/dev/null
estub '.pane_list += [{pane_id: "w2:p1", tab_id: "w2:t1", agent: "claude"}] | .shells["w2:p1"] = '"$T_SHELL"
told_need "Sign in" w2:p1
ex session del --list needs --id "$(nid)" >/dev/null
check_eq "an item at the pane of an agent: only the item goes" "0 0" "$(eneeds | jq length) $(closed w2:p1)"

eadd "One" "sudo true" >/dev/null
P="$(ef '.terminals[-1].pane')" ID="$(ef '.terminals[-1].id')"
eset '.terminals[-1].pid = '"$$"
out="$(ex session del --list needs --id "$(nid)")"; rc=$?
check "a prepared terminal that waits: refused, with the right command" "terminal.sh close --id $ID" "$out"
check_rc "it waits: exit 6" 6 "$rc"
check_eq "both are there" "1 waiting" "$(eneeds | jq length) $(ef '.terminals[-1].state')"
eset '.terminals[-1].state = "running"'
check "it runs: refused" "NOT REMOVED" "$(ex session del --list needs --id "$(nid)")"
eset '.terminals[-1] += {state: "failed", exit: 2}'
check "it ended: removed" "DELETED needs 1" "$(ex session del --list needs --id "$(nid)")"
check_eq "with its pane and its entry" "0 1 0" "$(eneeds | jq length) $(closed "$P") $(ef '.terminals | length')"
check "the mark of a terminal is for terminal.sh only" "only terminal.sh" "$(ex session add --list needs --terminal 9 --text x)"
check "also to remove it" "only terminal.sh" "$(ex session del --list needs --terminal 9)"

echo "== terminals pair: the pane goes, the item goes =="
told_need "Say YES" w1:p84
estub '.shells["w1:p84"] = '"$T_SHELL"
ex terminal check >/dev/null
check_eq "a pane that is there: the item stays" 1 "$(eneeds | jq length)"
estub '.panes_gone += ["w1:p84"]'
N="$(nid)"
estub '.panes_gone += ["w1:p1"]'
ex terminal check >/dev/null
check_eq "Herdr does not show the chat (it starts again): nothing changes" 1 "$(eneeds | jq length)"
estub '.panes_gone -= ["w1:p1"]'
ex terminal check >/dev/null
check_eq "a pane that is gone: no item" 0 "$(eneeds | jq length)"
check "the orchestrator is told" "session/- terminal-item-lost $N" "$(ex notify list --session graph)"
ex terminal check >/dev/null
check_eq "one time" 1 "$(ex notify list --session graph | grep -c terminal-item-lost)"

echo "== terminals pair: the check repairs a broken pair =="
eadd "Two" "sudo true" >/dev/null
P="$(ef '.terminals[-1].pane')" ID="$(ef '.terminals[-1].id')"
eset '.terminals[-1].pid = '"$$"
HERDR_GRAPH_TERMINAL_ITEM=1 ex session del --list needs --terminal "$ID" >/dev/null
check_eq "a pair without its item" 0 "$(eneeds | jq length)"
ex terminal check >/dev/null
ex terminal check >/dev/null
check_eq "the check brings it back, one time" "[$ID]" "$(eneeds | jq -c 'map(.terminal)')"
eset '.terminals = []'
estub '.shells["'"$P"'"] = '"$T_SHELL"
ex terminal check >/dev/null
check_eq "a pane of the plugin with no entry, whose program ended: closed, and its item goes" "1 0" "$(closed "$P") $(eneeds | jq length)"
estub '.pane_list += [{pane_id: "w1:p90", tab_id: "w1:t1", label: "Your turn: Old"}, {pane_id: "w1:p91", tab_id: "w1:t1", label: "My shell"}] | .shells["w1:p90"] = '"$T_SCRIPT"' | .shells["w1:p91"] = '"$T_SHELL"
ex terminal check >/dev/null
check_eq "a program runs there, or it is no pane of the plugin: it stays" "0 0" "$(closed w1:p90) $(closed w1:p91)"

echo "== terminals pair: with AFK on, one item, with a pane and without =="
edig() { ex decide list --session graph --json | jq '[.[] | select(.class == "needs-person")] | length'; }
ex session afk on --session graph >/dev/null
eadd "Away" "sudo true" >/dev/null
ID="$(ef '.terminals[-1].id')"
ex terminal check >/dev/null
ex terminal check >/dev/null
check_eq "no pane: one item and no digest line, also after two checks" "0 [$ID]" "$(edig) $(eneeds | jq -c 'map(.terminal)')"
# as an older release left it: a digest line and no item
HERDR_GRAPH_TERMINAL_ITEM=1 ex session del --list needs --terminal "$ID" --session graph >/dev/null
ex decide add --by engine --session graph --class needs-person --person access --lane session --what "Your turn: Away" --why x >/dev/null
ex terminal check >/dev/null
check_eq "one of an older release gets its item, and its line goes" "0 [$ID]" "$(ex decide list --session graph --unseen --json | jq '[.[] | select(.class == "needs-person")] | length') $(eneeds | jq -c 'map(.terminal)')"
ex terminal show --id "$ID" --panel >/dev/null
eset '.terminals[-1].pid = '"$$"
ex terminal check >/dev/null
check_eq "the user opened its pane: the pane has its item, and no second one" "1 [$ID]" "$(edig) $(eneeds | jq -c 'map(.terminal)')"
eset '.terminals[-1] += {state: "failed", exit: 2}'
HERDR_GRAPH_TERMINAL_ITEM=1 ex session del --list needs --terminal "$ID" >/dev/null
ex terminal check >/dev/null
check "it failed and its pane is open: the item says so, with AFK on too" "Failed: Away (exit 2)" "$(eneeds | jq -r '.[-1].title')"
ex session afk off --session graph >/dev/null
eset '.terminals = []'
ex terminal check >/dev/null

echo "== terminals pair: no second way =="
out="$(ex session add --list needs --person access --title "Say YES" --text "Type YES" --pane w1:p91)"; rc=$?
check "an item for a pane made by hand: refused, with the right command" "terminal.sh add" "$out"
check "and the guided set-up" "setup.sh open" "$out"
check_eq "it is one line" 1 "$(wc -l <<<"$out" | tr -d ' ')"
check_rc "exit 6" 6 "$rc"
check_eq "no item" 0 "$(eneeds | jq length)"
eadd "Three" "sudo true" >/dev/null
P="$(ef '.terminals[-1].pane')"
eset '.terminals[-1].pid = '"$$"
check "a pane that terminal.sh opened: taken" "ADDED needs" "$(ex session add --list needs --person access --text "Look there" --pane "$P")"
mkdir -p "$E_TMP/state/herdr-graph/setups/one"
echo '{"id": "one", "session": "graph", "state": "running", "pane": "w1:p95", "title": "x", "pid": 0}' >"$E_TMP/state/herdr-graph/setups/one/run.json"
check "a pane of a guided set-up: taken" "ADDED needs" "$(ex session add --list needs --person access --text "Look there" --pane w1:p95)"
rm -rf "${E_TMP:?}/state/herdr-graph/setups"

mkdir -p "$E_TMP/state/herdr-graph/panes"
echo graph >"$E_TMP/state/herdr-graph/panes/w1_p1.orch"
estub '.pane_list += [{pane_id: "w1:p1", tab_id: "w1:t1", agent: "claude"}, {pane_id: "w2:p5", tab_id: "w2:t1"}] | .shells["w2:p5"] = '"$T_SHELL"
HK_INPUT='{command: $c}'
hk() { # name, allow or deny, command [, option of the hook]
    local out rc
    out="$(jq -cn --arg c "$3" --arg d "$E_REPO" '{tool_name: "Bash", tool_input: '"$HK_INPUT"', cwd: $d}' | (cd "$E_REPO" && "${E_ENV[@]}" HERDR_PANE_ID="${E_PANE-w1:p1}" bash "$PLUGIN/scripts/hook.sh" send ${4:+"$4" "$5"} 2>&1))"
    rc=$?
    check_eq "hook: $1" "$2" "$(case "$rc" in (0) echo allow ;; (2) echo deny ;; (*) echo "exit $rc" ;; esac)"
    [ "$2" = allow ] || check "hook: $1: it names the command" "terminal.sh add" "$out"
}
hk "a pane below the chat" deny 'herdr pane split --pane w1:p1 --direction down --no-focus'
hk "for OpenCode too" deny 'herdr pane split --pane w1:p1 --direction down' --client opencode
HK_INPUT='{cmd: $c}' hk "for Codex, one text" deny 'herdr pane split --pane w1:p1 --direction down'
HK_INPUT='{command: ["bash", "-lc", $c]}' hk "for Codex, a list with a shell" deny 'herdr pane split --pane w1:p1 --direction down'
hk "with --current" deny 'herdr pane split --current --direction=down'
hk "with the variable of the chat" deny 'herdr pane split "$HERDR_PANE_ID" --direction down'
hk "with no pane named" deny 'cd /tmp && herdr --session main pane split --direction down'
hk "in a substitution" deny 'P="$(herdr pane split --pane w1:p1 --direction down | jq -r .result.pane.pane_id)"; echo "$P"'
hk "with hx.sh" deny 'bash /p/herdr-graph-engineering/scripts/hx.sh pane split --pane w1:p1 --direction down'
hk "at the right, and a command typed there" deny 'P=$(herdr pane split --current --direction right | jq -r .x); herdr pane run "$P" ./release.sh'
hk "a command typed in a shell beside the chat" deny 'herdr pane run w1:p91 "./release.sh"'
hk "at the right, for another agent" allow 'herdr pane split --current --direction right --cwd "$PWD" --no-focus'
hk "below another pane" allow 'herdr pane split --pane w2:p5 --direction down'
hk "a command in the tab of a lane" allow 'herdr pane run w2:p5 "npm test"'
hk "a pane where a program runs" allow 'herdr pane run w1:p90 x'
hk "a text that only names it" allow 'git commit -m "herdr pane split --current --direction down"'
hk "a here-document that names it" allow $'cat >/tmp/x <<\'EOF\'\nherdr pane split --current --direction down\nEOF'
hk "terminal.sh itself" allow 'bash /p/herdr-graph-engineering/scripts/terminal.sh add --title x --cmd "herdr pane split"'
E_PANE=w3:p3 hk "another chat" allow 'herdr pane split --current --direction down'

kill "$T_SHELL" "$T_SCRIPT" 2>/dev/null
wait "$T_SHELL" "$T_SCRIPT" 2>/dev/null
stop_loops "$E_TMP" 2>/dev/null || true
rm -rf "${E_TMP:?}"
