#!/usr/bin/env bash
# section-terminalspane.sh -- sourced by run-tests.sh; do not run standalone.
# Prepared terminals: the pane below the chat, AFK, the queue, the tab when there is no room, who may make one, what
# is refused, no read while it runs, and the close by itself. The entry itself is in section-terminals.sh.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_terminals.sh
. "$HERE/_terminals.sh"

# eorder: the start of the program and each change of the focus, in their order
eorder() { ecalls | sed -n "s/^pane run .*/pane run/p; /^tab create/d; /^pane split/d; / focus /p; s/^claimed$/claimed/p" | paste -s -d "|" -; }

echo "== terminals: the user is present: the pane opens below the chat, with the focus =="
: >"$E_TMP/calls.log"
out="$(eadd "Restart the resolver" "sudo systemctl restart resolver")"; rc=$?
check_rc "add: exit 0" 0 "$rc"
check "add names it and its place" "OPENED 1 below the chat" "$out"
check "directly below the pane of the chat" "pane split --pane w1:p1 --direction down --ratio 0.55 --no-focus" "$(ecalls)"
check_eq "the focus comes after the start of the program" "pane run|pane focus --pane w1:p1 --direction down" "$(eorder)"
check "with a clear name" "pane rename w1:p51 Your turn: Restart the resolver" "$(ecalls)"
check "the program replaces the shell of the pane, and gets the number only" "terminal.sh exec --id 1" "$(ecalls | grep '^pane run w1:p51 exec bash')"
check_absent "the command itself is never typed" "systemctl" "$(ecalls | grep '^pane')"
check_eq "nothing else is typed, and no agent is prompted" "" "$(ecalls | grep -E '^(pane send|agent (prompt|send)|tab |workspace focus)')"
check_eq "it waits" "waiting/w1:p51" "$(ef '.terminals[0] | "\(.state)/\(.pane)"')"
check_eq "one NEEDS YOU item, marked with its number" '[1]' "$(eneeds | jq -c 'map(.terminal)')"
check "the item says why" "The test needs it" "$(eneeds)"
check "the item says what the user types" "your password" "$(eneeds)"
check "the item says what happens" "One test step runs" "$(eneeds)"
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
check_eq "with the focus, after the start of the program" "pane run|pane focus --pane w1:p1 --direction down" "$(eorder)"
check "[focus] again only names its pane" "FOCUS w1:p53" "$(ex terminal show --id 3 --panel)"
check_eq "and opens no second pane" 1 "$(ecalls | grep -c '^pane split')"
ex terminal close --id 3 >/dev/null
ex session afk off --session graph >/dev/null

echo "== terminals: no room below the chat: a tab =="
estub '.chat_rows = 20'
: >"$E_TMP/calls.log"
out="$(eadd "Small window" "sudo true")"
check "add says it" "OPENED 4 in a tab: there is no room below the chat" "$out"
check "a tab" "--no-focus" "$(ecalls | grep '^tab create --workspace w1')"
check_eq "it gets the focus after the start of the program" "pane run|tab focus $(ef '.terminals[-1].tab')" "$(eorder)"
check_eq "and the entry knows the tab" yes "$(ef '.terminals[-1].tab | if test("^w1:t[0-9]+$") then "yes" else "no" end')"
check_eq "and no split" "" "$(ecalls | grep '^pane split')"
ex terminal close --id 4 >/dev/null
estub '.chat_rows = 60 | .pane_split = "fail"'
check "a split that Herdr refuses: a tab too" "OPENED 5 in a tab" "$(eadd "Refused split" "sudo true")"
ex terminal close --id 5 >/dev/null
estub 'del(.pane_split)'

echo "== terminals: the focus waits until the program has the pane =="
: >"$E_TMP/calls.log"
(euntil grep -q "^pane run" "$E_TMP/calls.log"; sleep 1; echo claimed >>"$E_TMP/calls.log"; eset ".terminals[-1].pid = $$") &
out="$(E_CLAIM=20 eadd "Slow shell" "sudo true")"
wait $!
check "it opens" "OPENED 6 below the chat" "$out"
check_eq "text typed in this time stays in the chat" "pane run|claimed|pane focus --pane w1:p1 --direction down" "$(eorder)"
eset '.terminals[-1] += {pid: 0}'
ex terminal close --id 6 >/dev/null

echo "== terminals: only the orchestrator of the session makes one =="
check "a lane agent is refused" "LANE AGENT" "$(cd "$E_REPO" && "${E_ENV[@]}" HERDR_PANE_ID=w1:p1 HERDR_GRAPH_LANE_AGENT=1 bash "$PLUGIN/scripts/terminal.sh" add --title T --why W --does D --cwd "$E_REPO" --cmd "sudo true" 2>&1)"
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
E_OK=(--title T --why W --does D --cwd "$E_REPO")
eref "no words on what happens" "--does" 2 --title T --why W --cwd "$E_REPO" --cmd "sudo true"
eref "a watched file on another computer" "--watch" 2 "${E_OK[@]}" --cmd "sudo true" --on build-01 --watch "$E_TMP/s.sh"
eref "no command" "--cmd" 2 "${E_OK[@]}"
eref "a command and a script" "not both" 2 "${E_OK[@]}" --cmd "sudo true" --script "$E_TMP/s.sh"
eref "a script that is not there" "no such file" 2 "${E_OK[@]}" --script "$E_TMP/none"
printf 'echo a\033[2Jb\n' >"$E_TMP/bad.sh"
eref "a script with control characters" "control character" 2 "${E_OK[@]}" --script "$E_TMP/bad.sh"
printf '#!/usr/bin/env python3\nprint(1)\n' >"$E_TMP/py.sh"
eref "a script of another program" "bash" 2 "${E_OK[@]}" --script "$E_TMP/py.sh"
eref "ssh in the command" "--on" 2 "${E_OK[@]}" --cmd "ssh build-01 sudo true"
eref "a host that is an option" "--on" 2 "${E_OK[@]}" --cmd "sudo true" --on "-oProxyCommand=x"
eref "a word with a space" "--confirm" 2 "${E_OK[@]}" --cmd "sudo true" --confirm "YES NOW"
eref "a word that starts with q" "--confirm" 2 "${E_OK[@]}" --cmd "sudo true" --confirm quit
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

echo "== terminals: never a way around an action that a check refused =="
# hook.sh denied keeps the hash of each refused command beside the claims of the lane (<node>.refused.json)
mkdir -p "$E_REPO/.git/herdr-graph/claims/fix"
esum() { printf '%s' "$1" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1; }
jq -nc --arg a "$(esum "sudo rm -r /srv/old")" --arg b "$(esum "ssh build-01 'sudo reboot'")" '{kind: "refused", open: false, sums: [$a, $b]}' >"$E_REPO/.git/herdr-graph/claims/fix/impl.refused.json"
eref "the refused command of an agent" "REFUSED BEFORE" 6 "${E_OK[@]}" --cmd "sudo rm -r /srv/old"
eref "also on another computer" "REFUSED BEFORE" 6 "${E_OK[@]}" --cmd "sudo reboot" --on build-01
eref "also with --again" "REFUSED BEFORE" 6 "${E_OK[@]}" --cmd "sudo rm -r /srv/old" --again
printf 'sudo rm -r /srv/old' >"$E_TMP/way.sh"
eref "also as a script" "REFUSED BEFORE" 6 "${E_OK[@]}" --script "$E_TMP/way.sh"

echo "== terminals: control characters are cleaned from the words =="
ex terminal add --title "$(printf 'A\033[31mred\007')" --why "$(printf 'one\ntwo')" --does "$(printf 'three\007')" --cwd "$E_REPO" --script "$E_TMP/s.sh" >/dev/null
check_eq "no control character is stored" "none" "$(ef '.terminals[0] | [.title, .why, .does] | if any(.[]; test("[[:cntrl:]]")) then "some" else "none" end')"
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
check "a failed one stays open for the user" "NOT CLOSED" "$(ex terminal close --id "$E_ID")"
check "on the user's word it closes" "CLOSED $E_ID" "$(ex terminal close --id "$E_ID" --yes)"

echo "== terminals: a success closes by itself once the result was handled =="
eadd "Tune it" "sudo true" >/dev/null
E_ID="$(ef '.terminals[0].id')"
eset '.terminals[0] += {state: "done", exit: 0, pid: '"$$"', ended_at: "2026-01-01T00:00:00Z"}'
check "a next one waits while its pane is open" "QUEUED $((E_ID + 1))" "$(eadd "After it" "sudo true")"
ex notify terminal --session graph --id "$E_ID" --round 1 --reason "done" >/dev/null
ex terminal check >/dev/null
check_eq "not before the orchestrator reported" "done" "$(ef '.terminals[0].state')"
ex notify ack --session graph --lane session --reason terminal-done --note reported >/dev/null
ex terminal check >/dev/null
check_eq "then its entry and its pane go" "After it" "$(ef '[.terminals[].title] | join(",")')"
check_eq "and the next one opens" yes "$(ef '.terminals[0] | if .opened_at != "" and .pane != "" then "yes" else "no" end')"
check "the pane closed" "pane close" "$(ecalls | tail -9)"

stop_loops "$E_TMP" 2>/dev/null || true
rm -rf "${E_TMP:?}"
