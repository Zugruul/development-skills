#!/usr/bin/env bash
# section-terminalsside.sh -- sourced by run-tests.sh; do not run standalone.
# A side pane (terminal.sh side): a long program that a person watches, beside the agent of its lane. Where it opens
# (beside, below, in a tab), who may open it, what it refuses, that the lane owns it, and its end.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_terminals.sh
. "$HERE/_terminals.sh"

s_agent() { estub '.agents["claude-fix"] = {name: "claude-fix", pane_id: "w2:p1", agent: "claude", agent_status: "'"$1"'"} | .pane_list = [{pane_id: "w2:p1", tab_id: "w2:t2"}]'; }
s_wide() { estub '.rects = {"w2:p1": {width: '"$1"', height: '"$2"'}}'; } # columns, rows of the agent's pane
s_agent working
s_wide 200 50
estub '.tabs = {"w2:t2": {tab_id: "w2:t2", workspace_id: "w2"}}'
ex lane new --repo "$E_REPO" --lane fix --pattern investigate --idea "a fix" --owner graph --workspace w2 >/dev/null
ex lane node --repo "$E_REPO" --lane fix --node investigate --status running --agent claude-fix >/dev/null
side() { local t="$1" c="$2"; shift 2; ex terminal side --repo "$E_REPO" --lane fix --title "$t" --cwd "$E_REPO" --cmd "$c" "$@"; }
s_none() { eset '.terminals = []'; : >"$E_TMP/calls.log"; }
ssplit() { ecalls | grep -E '^(pane split|tab create)'; }
: >"$E_TMP/calls.log"

echo "== side pane: beside the agent of the lane =="
out="$(side "Dev server" "npm run dev")"; rc=$?
check_rc "exit 0" 0 "$rc"
check "it says where" "SIDE 1 beside claude-fix" "$out"
check "a split at the right of the agent, which keeps the larger part" "pane split --pane w2:p1 --direction right --ratio 0.6 --no-focus" "$(ssplit)"
s_p="$(ef '.terminals[0].pane')"
check "the pane has the name of the task" "pane rename $s_p Dev server" "$(ecalls)"
check_eq "no focus moves" "" "$(ecalls | grep ' focus ')"
check "only the program and its number are typed" "terminal.sh exec --id 1" "$(ecalls | grep '^pane run')"
check_absent "never the command" "npm run dev" "$(ecalls | grep '^pane run')"
check_eq "nothing is typed for the agent" "" "$(ecalls | grep -E '^(agent (prompt|send)|pane send)')"
check_eq "the lane owns it; no NEEDS YOU item" '["fix",true,"w2:t2"] []' "$(jq -c '.terminals[0] | [.lane, .side, .tab]' "$E_FILE") $(eneeds)"
check "the same task again is refused" "ALREADY OPEN 1" "$(side "Dev server" "npm run dev")"
check "the place below the chat is free" "OPENED 2 below the chat" "$(eadd "Install it" "sudo make install")"
ex terminal close --id 2 >/dev/null

echo "== side pane: a second task, and a small window =="
: >"$E_TMP/calls.log"
estub '.rects["'"$s_p"'"] = {width: 80, height: 50}'
check "a second task goes below the first one" "SIDE 3 below \"Dev server\"" "$(side "Live log" "tail -f log")"
check "the agent keeps its size" "pane split --pane $s_p --direction down --ratio 0.5 --no-focus" "$(ssplit)"
: >"$E_TMP/calls.log"
estub '.rects["'"$(ef '.terminals[-1].pane')"'"] = {width: 80, height: 20}'
check "no room for a third one: a tab of the lane" "SIDE 4 in a tab" "$(side "Metrics" "top")"
check "in the workspace of the lane, with the name of the task" "tab create --workspace w2" "$(ssplit | grep -- '--label Metrics')"
s_none
s_wide 120 50
check "a narrow window: below the agent" "SIDE 5 below claude-fix" "$(side "Dev server" "npm run dev")"
check "the agent keeps the larger part" "pane split --pane w2:p1 --direction down --ratio 0.65" "$(ssplit)"
s_none
s_wide 120 30
check "narrow and low: a tab" "SIDE 6 in a tab: the window is too small" "$(side "Dev server" "npm run dev")"
s_none
s_wide 200 50
estub '.pane_split = "fail"'
check "no split is possible: a tab" "SIDE 7 in a tab" "$(side "Dev server" "npm run dev")"
estub '.pane_split = "ok"'

echo "== side pane: no agent, no workspace, no lane =="
s_none
estub 'del(.agents["claude-fix"])'
check "the agent is gone: a tab of the lane" "SIDE 8 in a tab: no agent of the lane is open" "$(side "Dev server" "npm run dev")"
s_none
ex lane new --repo "$E_REPO" --lane bare --pattern investigate --idea "no place" --owner graph >/dev/null
out="$(ex terminal side --repo "$E_REPO" --lane bare --title T --cwd "$E_REPO" --cmd "npm run dev")"; rc=$?
check "no workspace: not opened, and what to do" "NOT OPENED: lane bare has no workspace" "$out"
check "it names the background shell" "background shell" "$out"
check_rc "exit 6" 6 "$rc"
out="$(ex terminal side --title T --cwd "$E_REPO" --cmd "npm run dev")"; rc=$?
check "no lane: the two other places" "a side pane belongs to a lane. With no lane: the background shell of your client, or terminal.sh add" "$out"
check_rc "exit 2" 2 "$rc"
check_eq "nothing is stored" 0 "$(ef '.terminals | length')"
s_agent working

echo "== side pane: who, and what =="
E_PANE=w9:p9 check "another pane is refused" "NOT YOUR LANE" "$(E_PANE=w9:p9 side "Dev server" "npm run dev")"
out="$(cd "$E_REPO" && "${E_ENV[@]}" HERDR_GRAPH_LANE_AGENT=1 HERDR_PANE_ID=w2:p1 bash "$PLUGIN/scripts/terminal.sh" side --repo "$E_REPO" --lane fix --title "Dev server" --cwd "$E_REPO" --cmd "npm run dev" 2>&1)"
check "the agent of the lane may open its own" "beside claude-fix" "$out"
check_eq "it belongs to the session of the lane" graph "$(ef '.terminals[0].session')"
s_id="$(ef '.terminals[0].id')"
out="$(cd "$E_REPO" && "${E_ENV[@]}" HERDR_GRAPH_LANE_AGENT=1 HERDR_PANE_ID=w9:p9 bash "$PLUGIN/scripts/terminal.sh" side --repo "$E_REPO" --lane fix --title "Other" --cwd "$E_REPO" --cmd "npm run dev" 2>&1)"
check "an agent of another lane may not" "NOT YOUR LANE" "$out"
s_no() { check "$1" "$2" "$(side "Other $1" "$3")"; }
s_no "a password" "terminal.sh add" "sudo make install"
s_no "a password later in the line" "terminal.sh add" "make && sudo make install"
s_no "sudo with its folder" "terminal.sh add" "/usr/bin/sudo make install"
s_no "pkexec" "terminal.sh add" "pkexec make install"
s_no "a credential" "SECRET" "serve --token=abcdef0123456789"
check "a folder that is not there" "no such folder" "$(ex terminal side --repo "$E_REPO" --lane fix --title T --cwd "$E_TMP/none" --cmd ls)"
check "it is never staged again" "NOT STAGED" "$(ex terminal restage --id "$s_id")"
check_eq "only the good one is there" 1 "$(ef '.terminals | length')"

echo "== side pane: a server =="
E_SERVERS="$E_TMP/state/herdr-graph/servers.json"
out="$(side "Game 7" "game-server" --port game=7777/udp --link app=http://localhost:4300)"
check "it says that it is a server of the lane" "SERVER local - fix-game-7" "$out"
check_eq "the entry keeps its port and link" '["--port","game=7777/udp","--link","app=http://localhost:4300"]' "$(ef '.terminals[-1].serve | tojson')"
check_eq "nothing is registered before its program runs" no "$([ -e "$E_SERVERS" ] && echo yes || echo no)"
n="$(ef '.terminals | length')"
check "a wrong port opens nothing" "NOT OPENED" "$(side "Bad port" "game-server" --port 7777)"
check "a link with a credential opens nothing" "NOT OPENED" "$(side "Bad link" "game-server" --link "app=http://localhost:4300/?token=abcdef0123456789")"
check_eq "no entry is left" "$n" "$(ef '.terminals | length')"
eset '.terminals |= .[:1]'

echo "== side pane: the lane owns it =="
eset '.terminals[0] += {state: "running", pid: '"$$"', started_at: "2026-01-01T00:00:00Z"}'
eset '.terminals[0].ident = "'"$(bash -c '. "$1/scripts/src/common.sh"; proc_ident "$2"' _ "$PLUGIN" "$$")"'"'
out="$(ex engine close --repo "$E_REPO" --lane fix --abandon --yes --text "not needed")"; rc=$?
check "the close of the lane sees it" "NOT CLOSED: terminal $s_id (Dev server) runs in lane fix" "$out"
check_rc "exit 6" 6 "$rc"
check "force does not skip it" "NOT CLOSED: terminal $s_id" "$(ex engine close --repo "$E_REPO" --lane fix --force --yes)"
check "a close of a running one needs the user's word" "ask the user first" "$(ex terminal close --id "$s_id")"
s_p="$(ef '.terminals[0].pane')"
s_guard() { jq -cn --arg c "$1" --arg d "$E_REPO" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | (cd "$E_REPO" && "${E_ENV[@]}" HERDR_PANE_ID=w2:p1 bash "$PLUGIN/scripts/data-rules.sh" guard >/dev/null 2>&1); echo $?; }
check_eq "an agent may read it, never type in it or close it" "0 2 2 2" "$(s_guard "herdr pane read $s_p") $(s_guard "herdr pane send-keys $s_p q") $(s_guard "herdr pane close $s_p") $(s_guard "herdr tab close w2:t2")"
# the tab of a finished agent stays while a side pane is in it
s_tab() { bash -c '. "$1/scripts/src/common.sh"; . "$1/scripts/src/userpane.sh"; side_in_tab "$2"' _ "$PLUGIN" "$1"; }
check_eq "its tab is busy, another one is not" "Dev server/" "$(XDG_STATE_HOME="$E_TMP/state" s_tab w2:t2)/$(XDG_STATE_HOME="$E_TMP/state" s_tab w2:t3)"
check "a side pane stops the close of that tab" "KEEP investigate" "$(ex lane node --repo "$E_REPO" --lane fix --node investigate --status "done" --result pass --tab w2:t2 >/dev/null; ex close-done --repo "$E_REPO" --lane fix)"
check_eq "that tab was not closed" "" "$(ecalls | grep '^tab close')"
eset '.terminals[0] += {state: "done", exit: 0, ended_at: "2026-01-01T00:00:00Z"}'
check_eq "ended: no event" 0 "$(ex notify list --session graph | grep -c 'terminal-')"
ex engine close --repo "$E_REPO" --lane fix --abandon --yes --text "not needed" >/dev/null
check_eq "an ended one goes with the lane" 0 "$(ef '.terminals | length')"

if [ -n "$E_TTY" ]; then
echo "== side pane: its program =="
ex lane new --repo "$E_REPO" --lane fix2 --pattern investigate --idea "a fix" --owner graph --workspace w2 >/dev/null
ex lane node --repo "$E_REPO" --lane fix2 --node investigate --status running --agent claude-fix >/dev/null
s2() { ex terminal side --repo "$E_REPO" --lane fix2 --title "$1" --cwd "$E_REPO" --cmd "$2" >/dev/null; s_id="$(ef '.terminals[-1].id')"; E_WAIT='Runs in' E_IN="$(ef '.terminals[-1].pane')" eopen "$s_id"; }
: >"$E_TMP/calls.log"
s2 "Dev server" "echo up >>'$E_TMP/did'; echo listening; read -r x; echo got-\$x; exit 3"
euntil eshows "listening"
check_eq "it starts at once, with no key" up "$(cat "$E_TMP/did")"
check "the pane says what runs" "echo listening" "$(cat "$E_TMP/scr")"
check_eq "it takes no focus" "" "$(ecalls | grep ' focus ')"
check_eq "the record says running" running "$(ef '.terminals[-1].state')"
ekey 'hello\r'
euntil eshows "Ended (exit code 3)"
check "a person can type in it" "got-hello" "$(cat "$E_TMP/scr")"
check "its end: the lines and the exit code stay" "Enter close this pane" "$(cat "$E_TMP/scr")"
check_eq "the record has it, with no event and no notification" "failed 3 0 0" "$(ef '.terminals[-1] | "\(.state) \(.exit)"') $(ex notify list --session graph | grep -c 'terminal-') $(ecalls | grep -c '^notification')"
sleep 1
ekey '\r'
eclose
ex terminal check
check_eq "after Enter it leaves the list" 0 "$(ef '.terminals | length')"
echo "== side pane: a server is in SERVERS while its program runs =="
s_server() { jq -r '.servers[0] | "\(.id) \(.lane) \(if (.until // "") == "" then "runs" else "ended" end) \([(.ports // [])[] | "\(.port)/\(.proto)"] | join(" "))"' "$E_SERVERS" 2>/dev/null; }
s_is() { [ "$(s_server)" = "$1" ]; }
s3() { ex terminal side --repo "$E_REPO" --lane fix2 --title "Game" --cwd "$E_REPO" --cmd "$1" --port 47777/udp >/dev/null; s_id="$(ef '.terminals[-1].id')"; E_WAIT='Runs in' E_IN="$(ef '.terminals[-1].pane')" eopen "$s_id"; }
s3 "echo listening; read -r x; exit 3"
euntil eshows "listening"
check_eq "registered with its lane and port" "fix2-game fix2 runs 47777/udp" "$(s_server)"
ekey '\r'
euntil eshows "Ended (exit code 3)"
check "the exit code is the one of the program" "Ended (exit code 3)" "$(cat "$E_TMP/scr")"
euntil s_is "fix2-game fix2 ended 47777/udp"
check_eq "its entry ends with the program" "fix2-game fix2 ended 47777/udp" "$(s_server)"
sleep 1
ekey '\r'
eclose
ex terminal check
s3 "echo \$\$ >'$E_TMP/pid3'; sleep 60"
euntil test -s "$E_TMP/pid3"
euntil s_is "fix2-game fix2 runs 47777/udp"
check_eq "a new start: the same entry runs again" "fix2-game fix2 runs 47777/udp" "$(s_server)"
s_up="$(ps -o ppid= -p "$(ef '.terminals[-1].pid')" | tr -d ' ')"
case "$(ps -o args= -p "$s_up")" in script*) kill -KILL "$s_up" ;; esac
euntil s_is "fix2-game fix2 ended 47777/udp"
check_eq "a closed pane ends the entry too" "fix2-game fix2 ended 47777/udp" "$(s_server)"
exec 7>&-
ex terminal check
echo "== side pane: Ctrl+C while its server is registered =="
ex terminal side --repo "$E_REPO" --lane fix2 --title "Game" --cwd "$E_REPO" --cmd "echo ran >'$E_TMP/ran'; exec sleep 5" --port 47778/udp >/dev/null
s_id="$(ef '.terminals[-1].id')"
# servers.sh add waits at its clock (Ctrl+C ends the wait), and it writes the file early first
cat >"$E_TMP/bin/date" <<STUB
#!/usr/bin/env bash
case "\$(ps -o args= -p \$PPID)" in *"servers.sh add"*) : >"\$HERDR_STUB_DIR/early"; sleep 10 ;; esac
exec $(command -v date) "\$@"
STUB
chmod +x "$E_TMP/bin/date"
E_WAIT='Runs in' E_IN="$(ef '.terminals[-1].pane')" eopen "$s_id"
euntil test -e "$E_TMP/early"
ekey '\003'
euntil eshows "Ended (exit code"
rm -f "${E_TMP:?}/bin/date" "${E_TMP:?}/early"
check_eq "the command never ran" "failed 130 no" "$(ef '.terminals[-1] | "\(.state) \(.exit)"') $([ -e "$E_TMP/ran" ] && echo ran || echo no)"
sleep 1
ekey '\r'
eclose
echo "== side pane: Ctrl+C, and a pane that is closed =="
# the state says running before the command starts, so the command itself says that it runs
s2 "Dev server" "echo up >'$E_TMP/up'; exec sleep 60"
euntil test -s "$E_TMP/up"
ekey '\003'
euntil eshows "Ended (exit code"
check "Ctrl+C ends the program, and the pane says it" "Ended (exit code 130)" "$(cat "$E_TMP/scr")"
sleep 1
ekey '\r'
eclose
# a Ctrl+C in the moment before the command starts counts too
: >"$E_TMP/slow"
s2 "Dev server" "echo ran >'$E_TMP/ran'; exec sleep 5"
euntil test -e "$E_TMP/early"
ekey '\003'
euntil eshows "Ended (exit code"
rm -f "${E_TMP:?}/slow" "${E_TMP:?}/early"
check "Ctrl+C before the start: the pane says the end" "Ended (exit code 130)" "$(cat "$E_TMP/scr")"
check_eq "and the command never ran" "failed 130 no" "$(ef '.terminals[-1] | "\(.state) \(.exit)"') $([ -e "$E_TMP/ran" ] && echo ran || echo no)"
sleep 1
ekey '\r'
eclose
s2 "Dev server" "echo \$\$ >'$E_TMP/pid'; sleep 60; echo late >>'$E_TMP/did'"
euntil estate "$s_id" running
euntil test -s "$E_TMP/pid"
s_pid="$(cat "$E_TMP/pid")"
s_up="$(ps -o ppid= -p "$(ef '.terminals[-1].pid')" | tr -d ' ')"
case "$(ps -o args= -p "$s_up")" in script*) kill -KILL "$s_up" ;; esac
s_gone() { ! kill -0 "$s_pid" 2>/dev/null; }
euntil s_gone
check_eq "a closed pane ends its program too: nothing runs on unseen" up "$(s_gone && cat "$E_TMP/did")"
exec 7>&-
ex terminal check
check_eq "and it leaves the list, with no event" "0 0" "$(ef '.terminals | length') $(ex notify list --session graph | grep -c 'terminal-')"
fi
rm -rf "${E_TMP:?}"
