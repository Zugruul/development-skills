#!/usr/bin/env bash
# section-terminals.sh -- sourced by run-tests.sh; do not run standalone.
# A step that only the user can do (scripts/terminal.sh): the pane below the chat, AFK, the queue, the tab when
# there is no room, who may make one, what is refused, the masked result, the close and a lost one. The program
# in the pane is in section-terminalsrun.sh, the rest of the engine in section-terminalslife.sh.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_terminals.sh
. "$HERE/_terminals.sh"

echo "== terminals: the user is present: the pane opens below the chat, with the focus =="
: >"$E_TMP/calls.log"
out="$(eadd "Restart the resolver" "sudo systemctl restart resolver")"; rc=$?
check_rc "add: exit 0" 0 "$rc"
check "add names it and its place" "OPENED 1 below the chat" "$out"
check "directly below the pane of the chat" "pane split --pane w1:p1 --direction down --ratio 0.55 --focus" "$(ecalls)"
check "with a clear name" "pane rename w1:p51 Your turn: Restart the resolver" "$(ecalls)"
check "the program replaces the shell of the pane, and gets the number only" "terminal.sh exec --id 1" "$(ecalls | grep '^pane run w1:p51 exec bash')"
check_absent "the command itself is never typed" "systemctl" "$(ecalls | grep '^pane')"
check_eq "nothing else is typed, and no agent is prompted" "" "$(ecalls | grep -E '^(pane send|agent (prompt|send)|tab |workspace focus)')"
check_eq "it waits" "waiting/w1:p51" "$(ef '.terminals[0] | "\(.state)/\(.pane)"')"
check_eq "one NEEDS YOU item, marked with its number" '[1]' "$(eneeds | jq -c 'map(.terminal)')"
check "the item says why" "The test needs it" "$(eneeds)"
check "the item says what the user types" "your password" "$(eneeds)"
check_eq "the file is the user's only" "600" "$(stat -c %a "$E_FILE" 2>/dev/null || stat -f %Lp "$E_FILE")"

echo "== terminals: a second one waits its turn =="
: >"$E_TMP/calls.log"
out="$(eadd "Mount the disk" "sudo true")"
check "it queues" "QUEUED 2" "$out"
check "and says behind which one" "terminal 1" "$out"
check_eq "no second pane opens" "" "$(ecalls | grep -E '^(pane split|tab create)')"
check_eq "its item waits under NEEDS YOU" '[1,2]' "$(eneeds | jq -c 'map(.terminal)')"
out="$(ex terminal show --id 2 --panel)"; rc=$?
check_rc "[focus] opens none over the first either: exit 6" 6 "$rc"
check "list shows both" "2  waiting  Mount the disk" "$(ex terminal list)"
check "close of the first" "CLOSED 1" "$(ex terminal close --id 1)"
check "its pane closes, and no tab does" "pane close w1:p51" "$(ecalls)"
check_absent "a close never closes a tab" "tab close" "$(ecalls)"
check_eq "then the next one opens below the chat" 1 "$(ecalls | grep -c '^pane split --pane w1:p1')"
check_eq "the item of the first is gone" '[2]' "$(eneeds | jq -c 'map(.terminal)')"
ex terminal close --id 2 >/dev/null

echo "== terminals: with AFK on nothing opens =="
ex session afk on --session graph >/dev/null
: >"$E_TMP/calls.log"
out="$(eadd "Trust the certificate" "sudo true")"
check "add says that it waits" "HELD 3" "$out"
check_eq "no pane, no tab, no focus, no notification" "" "$(ecalls | grep -E '^(pane|tab|agent focus|workspace|notification)')"
check_eq "only the item" '[3]' "$(eneeds | jq -c 'map(.terminal)')"
ex terminal check >/dev/null
check_eq "a check opens nothing" waiting/ "$(ef '.terminals[0] | "\(.state)/\(.pane)"')"
check "[focus] opens it below the chat" "OPENED w1:p53" "$(ex terminal show --id 3 --panel)"
check "with the focus" "pane split --pane w1:p1 --direction down --ratio 0.55 --focus" "$(ecalls)"
check "[focus] again only names its pane" "FOCUS w1:p53" "$(ex terminal show --id 3 --panel)"
check_eq "and opens no second pane" 1 "$(ecalls | grep -c '^pane split')"
ex terminal close --id 3 >/dev/null
ex session afk off --session graph >/dev/null

echo "== terminals: no room below the chat: a tab =="
estub '.chat_rows = 20'
: >"$E_TMP/calls.log"
out="$(eadd "Small window" "sudo true")"
check "add says it" "OPENED 4 in a tab: there is no room below the chat" "$out"
check "a tab with the focus" "--focus" "$(ecalls | grep '^tab create --workspace w1')"
check_eq "and no split" "" "$(ecalls | grep '^pane split')"
ex terminal close --id 4 >/dev/null
estub '.chat_rows = 60 | .pane_split = "fail"'
check "a split that Herdr refuses: a tab too" "OPENED 5 in a tab" "$(eadd "Refused split" "sudo true")"
ex terminal close --id 5 >/dev/null
estub 'del(.pane_split)'

echo "== terminals: only the orchestrator of the session makes one =="
check "a lane agent is refused" "LANE AGENT" "$(cd "$E_REPO" && "${E_ENV[@]}" HERDR_PANE_ID=w1:p1 HERDR_GRAPH_LANE_AGENT=1 bash "$PLUGIN/scripts/terminal.sh" add --title T --why W --cwd "$E_REPO" --cmd "sudo true" 2>&1)"
out="$(E_PANE=w1:p9 eadd T "sudo true")"; rc=$?
check "another pane is refused" "NOT THE ORCHESTRATOR" "$out"
check_rc "another pane: exit 6" 6 "$rc"
check "no pane is refused" "NOT THE ORCHESTRATOR" "$(E_PANE="" eadd T "sudo true")"
check "another session is refused" "NOT THE ORCHESTRATOR" "$(eadd T "sudo true" --session other)"
check_eq "none of them left an entry" 0 "$(ef '.terminals | length')"

echo "== terminals: what add refuses =="
eref() { # name, wanted text, wanted code, add options...
    local n="$1" w="$2" c="$3" o r
    shift 3
    o="$(ex terminal add "$@")"; r=$?
    check "$n" "$w" "$o"
    check_rc "$n: exit $c" "$c" "$r"
}
printf 'echo hello\n' >"$E_TMP/s.sh"
E_OK=(--title T --why W --cwd "$E_REPO")
eref "no reason" "--why" 2 --title T --cwd "$E_REPO" --cmd "sudo true"
eref "no command" "--cmd" 2 "${E_OK[@]}"
eref "a command and a script" "not both" 2 "${E_OK[@]}" --cmd "sudo true" --script "$E_TMP/s.sh"
eref "a folder that is not there" "no such folder" 2 --title T --why W --cwd "$E_TMP/none" --cmd "sudo true"
eref "a credential in the command" "SECRET" 2 "${E_OK[@]}" --cmd "login --token=abcdef0123456789"
eref "a credential in the reason" "SECRET" 2 --title T --why "the password: hunter2" --cwd "$E_REPO" --cmd "sudo true"
eref "a script that is not there" "no such file" 2 "${E_OK[@]}" --script "$E_TMP/none"
printf 'echo a\033[2Jb\n' >"$E_TMP/bad.sh"
eref "a script with control characters" "control character" 2 "${E_OK[@]}" --script "$E_TMP/bad.sh"
printf '#!/usr/bin/env python3\nprint(1)\n' >"$E_TMP/py.sh"
eref "a script of another program" "bash" 2 "${E_OK[@]}" --script "$E_TMP/py.sh"
eref "a command of two lines" "one line" 2 "${E_OK[@]}" --cmd $'sudo true\nsudo false'
eref "ssh in the command" "--on" 2 "${E_OK[@]}" --cmd "ssh build-01 sudo true"
eref "a host that is an option" "--on" 2 "${E_OK[@]}" --cmd "sudo true" --on "-oProxyCommand=x"
eref "a word with a space" "--confirm" 2 "${E_OK[@]}" --cmd "sudo true" --confirm "YES NOW"
eref "a word that starts with q" "--confirm" 2 "${E_OK[@]}" --cmd "sudo true" --confirm quit
eref "a lane that is not there" "NO LANE" 6 "${E_OK[@]}" --cmd "sudo true" --repo "$E_REPO" --lane nope
check_absent "a credential is not said again" "abcdef0123456789" "$(ex terminal add "${E_OK[@]}" --cmd "login --token=abcdef0123456789")"
check_eq "nothing refused left an entry" 0 "$(ef '.terminals | length')"
# the data rules look at the command as at any shell command of an agent: a copy of the plugin whose guard
# refuses, and keeps what it was asked
mkdir -p "$E_TMP/plug" && cp -R "$PLUGIN/scripts" "$PLUGIN/.claude-plugin" "$E_TMP/plug/"
cat >"$E_TMP/plug/scripts/data-rules.sh" <<'STUB'
#!/usr/bin/env bash
cat >"$HERDR_STUB_DIR/guard.json"
echo "DENIED by data rules: test" >&2
exit 2
STUB
out="$(E_PLUG="$E_TMP/plug" ex terminal add "${E_OK[@]}" --script "$E_TMP/s.sh" --on build-01)"; rc=$?
check "the data rules can refuse it" "DENIED by data rules" "$out"
check_rc "the data rules: exit 2" 2 "$rc"
check "they see the computer" "build-01" "$(jq -r '.tool_input.command' "$E_TMP/guard.json")"
check "and the text of the script" "echo hello" "$(jq -r '.tool_input.command' "$E_TMP/guard.json")"

echo "== terminals: control characters are cleaned from the words =="
ex terminal add --title "$(printf 'A\033[31mred\007')" --why "$(printf 'one\ntwo')" --cwd "$E_REPO" --script "$E_TMP/s.sh" >/dev/null
check_eq "no control character is stored" "none" "$(ef '.terminals[0] | [.title, .why] | if any(.[]; test("[[:cntrl:]]")) then "some" else "none" end')"
check_eq "the script opens from the item" "$E_TMP/s.sh" "$(eneeds | jq -r '.[0].files[0].path')"
check_eq "terminals.json has the type of the contract" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def terminalsFile -f "$PLUGIN/tests/view-schema.jq" "$E_FILE" 2>&1)"

echo "== terminals: the result: nothing while it runs, then masked =="
E_ID="$(ef '.terminals[0].id')" E_P="$(ef '.terminals[0].pane')"
jq -c --arg p "$E_P" '.panes[$p].lines = ["restarting", "api_key=abcdef0123456789", "failed"]' "$E_TMP/state.json" >"$E_TMP/s" && mv "$E_TMP/s" "$E_TMP/state.json"
eset '.terminals[0] += {state: "running", pid: '"$$"'}'
: >"$E_TMP/calls.log"
out="$(ex terminal result --id "$E_ID")"
check "the state only" "TERMINAL $E_ID running" "$out"
check_eq "the pane is not read while the command runs" "" "$(ecalls | grep '^pane read')"
out="$(ex terminal close --id "$E_ID")"; rc=$?
check "a running one asks first" "NOT CLOSED" "$out"
check_rc "a running one: exit 6" 6 "$rc"
eset '.terminals[0] += {state: "failed", exit: 3, ended_at: "2026-01-01T00:00:00Z"}'
out="$(ex terminal result --id "$E_ID")"
check "the state and the exit code" "TERMINAL $E_ID failed exit 3" "$out"
check "it says to report back to the user" "REPORT" "$out"
check "the last lines" "restarting" "$out"
check_absent "a secret in the output is masked" "abcdef0123456789" "$out"
check_absent "the output is never stored" "restarting" "$(cat "$E_FILE")"
check "a failed one stays open for the user" "NOT CLOSED" "$(ex terminal close --id "$E_ID")"
check "on the user's word it closes" "CLOSED $E_ID" "$(ex terminal close --id "$E_ID" --yes)"

echo "== terminals: a success closes by itself once the result was handled =="
eadd "Tune it" "sudo true" >/dev/null
E_ID="$(ef '.terminals[0].id')"
eset '.terminals[0] += {state: "done", exit: 0, pid: '"$$"', ended_at: "2026-01-01T00:00:00Z"}'
ex notify terminal --session graph --id "$E_ID" --reason "done" >/dev/null
ex terminal check >/dev/null
check_eq "not before the orchestrator reported" "done" "$(ef '.terminals[0].state')"
ex notify ack --session graph --lane session --reason terminal-done --note reported >/dev/null
ex terminal check >/dev/null
check_eq "then its entry and its pane go" 0 "$(ef '.terminals | length')"
check "the pane closed" "pane close" "$(ecalls | tail -5)"

echo "== terminals: a program that is gone is lost =="
E_CLOCK=1000000 eadd "Gone" "sudo true" >/dev/null
E_ID="$(ef '.terminals[0].id')"
E_CLOCK=1000030 ex terminal check >/dev/null
check_eq "a pane that starts has its time" waiting "$(ef '.terminals[0].state')"
E_CLOCK=1000200 ex terminal check >/dev/null
check_eq "it never started: lost" lost "$(ef '.terminals[0].state')"
check_eq "lost: no NEEDS YOU item" 0 "$(eneeds | jq length)"
check "lost: the orchestrator has an event" "session/- terminal-lost $E_ID" "$(ex notify list --session graph)"
check "result says to look at the effect first" "check its effect" "$(ex terminal result --id "$E_ID")"
ex terminal close --id "$E_ID" >/dev/null
check "a number is never used again" "OPENED $((E_ID + 1))" "$(eadd "Next" "sudo true")"

echo "== terminals: a file that cannot be read is never written over =="
printf 'not json' >"$E_FILE"
out="$(eadd T "sudo true")"; rc=$?
check "it says so" "cannot be read" "$out"
check_rc "a file that cannot be read: exit 1" 1 "$rc"
check_eq "and leaves the file" "not json" "$(cat "$E_FILE")"

stop_loops "$E_TMP" 2>/dev/null || true
rm -rf "${E_TMP:?}"
