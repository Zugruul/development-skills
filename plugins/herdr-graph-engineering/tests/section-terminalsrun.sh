#!/usr/bin/env bash
# section-terminalsrun.sh -- sourced by run-tests.sh; do not run standalone.
# The program in the pane below the chat (terminal.sh exec), in a real pseudo terminal: nothing runs before a
# lone Enter, a paste starts nothing, `sudo -k` before and after, the exit code and the time, the event, and
# nothing that the user typed is kept.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_terminals.sh
. "$HERE/_terminals.sh"

if [ -z "$E_TTY" ]; then
    check_eq "SKIP: script(1) gives no pseudo terminal here" "" ""
else
    echo "== terminals run: nothing runs before Enter =="
    : >"$E_TMP/ask"
    eadd "First" "sudo echo out-line; exit 4" >/dev/null
    out="$(ex terminal exec --id 1 </dev/null)"; rc=$?
    check "with no terminal it refuses" "only in its own pane" "$out"
    check_rc "no terminal: exit 6" 6 "$rc"
    eopen 1
    scr="$(cat "$E_TMP/scr")"
    check "the screen says why" "The test needs it" "$scr"
    check "on which computer it runs" "this computer ($(id -un)@$(uname -n))" "$scr"
    check "what the user types" "your password" "$scr"
    check "the exact command" "sudo echo out-line; exit 4" "$scr"
    check "that no file was checked" "No file was checked" "$scr"
    ekey 'some text\r'
    sleep 1
    check_eq "a pasted text that ends with Enter starts nothing" "" "$(cat "$E_TMP/did")"
    ekey '\033[200~\r\033[201~'
    check_eq "a pasted Enter starts nothing" waiting "$(ef '.terminals[0].state')"
    ekey '\r'
    euntil eshows "[sudo] password"
    check_eq "it runs" running "$(ef '.terminals[0].state')"
    ekey 'hunter2-typed\r'
    euntil estate 1 failed
    check_eq "the exit code is kept" 4 "$(ef '.terminals[0].exit')"
    check_eq "and the time" yes "$(ef '.terminals[0] | if (.started_at | length) > 0 and (.ended_at | length) > 0 then "yes" else "no" end')"
    check_eq "sudo -k before and after the command" "sudo -k|sudo echo out-line|sudo -k" "$(paste -s -d '|' "$E_TMP/did")"
    check "the user sees the output" "out-line" "$(cat "$E_TMP/scr")"
    euntil eev "terminal-failed 1"
    check "the end is an event for the orchestrator" "session/- terminal-failed 1" "$(ex notify list --session graph)"
    check "its message holds the number, never a text" "graph: session/- terminal-failed #1" "$(ex notify take --session graph)"
    euntil enone
    check_rc "the NEEDS YOU item is gone" 0 $?
    check_eq "what the user typed is in no file, no event and not on the screen" "" "$(grep -rl "hunter2-typed" "$E_TMP/state" "$E_TMP/scr" "$E_TMP/calls.log" "$E_TMP/did")"
    check_absent "the state holds no output" "out-line" "$(ef 'del(.terminals[].cmd)')"
    check "a failed one says that it stays open" "stays open" "$(cat "$E_TMP/scr")"
    ex terminal check >/dev/null
    check_eq "and it stays" failed "$(ef '.terminals[0].state')"
    ekey '\r'
    eclose
    check_eq "Enter ended the program, its result stays" "failed 0" "$(ef '.terminals[0] | "\(.state) \(.pid)"')"
    ex terminal close --id 1 >/dev/null

    echo "== terminals run: a success, then the close ends the program =="
    rm -f "${E_TMP:?}/ask"
    eadd "Second" "echo fine" >/dev/null
    eopen 2
    ekey '\r'
    euntil estate 2 "done"
    check_eq "exit code 0" 0 "$(ef '.terminals[0].exit')"
    euntil eev "terminal-done 2"
    ex terminal close --id 2 >/dev/null
    eclose
    check_eq "closed: no entry" 0 "$(ef '.terminals | length')"
    check_absent "and no event of a lost one" "terminal-lost" "$(ex notify list --session graph)"

    echo "== terminals run: a pane that was closed before the start is lost =="
    eadd "Third" "echo other >>'$E_TMP/did'" >/dev/null
    eopen 3
    pid="$(ef '.terminals[0].pid')"
    check_eq "its program is known by its process" yes "$(eours "$pid" && echo yes)"
    ehup "$pid"
    euntil estate 3 lost
    check_eq "lost" lost "$(ef '.terminals[0].state')"
    eclose
    check_absent "nothing ran" "other" "$(cat "$E_TMP/did")"
fi

stop_loops "$E_TMP" 2>/dev/null || true
rm -rf "${E_TMP:?}"
