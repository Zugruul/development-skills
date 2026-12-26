#!/usr/bin/env bash
# section-terminalskeys.sh -- sourced by run-tests.sh; do not run standalone.
# The program in the pane of a prepared terminal (terminal.sh exec): q declines, a watched file that changed is
# shown again, close ends the program, and a pane closed before Enter is lost.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_terminals.sh
. "$HERE/_terminals.sh"

if [ -z "$E_TTY" ]; then
    echo "SKIP: script(1) gives no pseudo terminal here"
else
    echo "== terminals: q declines =="
    : >"$E_TMP/did"
    eadd "Second" "echo ran >>'$E_TMP/did'" >/dev/null
    eopen 1
    euntil eshows "Enter runs it"
    sleep 1
    ekey 'q'
    euntil estate 1 declined
    eclose
    check_eq "declined" declined "$(ef '.terminals[0].state')"
    check_eq "nothing ran" "" "$(cat "$E_TMP/did")"
    euntil eev "terminal-declined 1"
    check "an event says so" "terminal-declined 1" "$(ex notify list --session graph)"
    euntil enoted "Terminal declined"
    check_eq "and one notification" 1 "$(enotes "Terminal declined: Second")"

    echo "== terminals: a watched file that changed is shown again =="
    printf 'echo one\n' >"$E_TMP/w.sh"
    eadd "Third" "bash '$E_TMP/w.sh' >>'$E_TMP/did'" --watch "$E_TMP/w.sh" >/dev/null
    eopen 2
    euntil eshows "Enter runs it"
    sleep 1
    printf 'echo two\n' >"$E_TMP/w.sh"
    ekey '\r'
    euntil eshows "changed since"
    check "it says which file" "w.sh" "$(grep -aF 'changed since' "$E_TMP/scr")"
    check_eq "a changed file: nothing ran" "" "$(cat "$E_TMP/did")"
    sleep 1.5
    ekey '\r'
    euntil estate 2 "done"
    check_eq "the next Enter runs it" two "$(grep -v sudo "$E_TMP/did")"

    echo "== terminals: close ends the program, and a closed pane is lost =="
    ex terminal close --id 2 >/dev/null
    eclose
    check_absent "close: no event of a lost terminal" "terminal-lost 2" "$(ex notify list --session graph)"
    check_eq "close: no notification of a lost one" 0 "$(enotes "Terminal lost")"
    eadd "Fourth" "echo other >>'$E_TMP/did'" >/dev/null
    eopen 3
    euntil eshows "Enter runs it"
    pid="$(ef ".terminals[-1].pid")"
    check_eq "its program is known by its process" yes "$([ "${pid:-0}" -gt 1 ] && echo yes)"
    ehup "$pid"
    euntil estate 3 lost
    check_eq "the pane was closed before Enter: lost" lost "$(ef '.terminals[-1].state')"
    euntil enoted "Terminal lost"
    ex terminal check >/dev/null
    check_eq "lost: one notification in all" 1 "$(enotes "Terminal lost: Fourth")"
    eclose
fi

stop_loops "$E_TMP" 2>/dev/null || true
rm -rf "${E_TMP:?}"
