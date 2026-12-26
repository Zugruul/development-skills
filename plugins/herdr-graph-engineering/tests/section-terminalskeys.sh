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
    euntil eshows "Enter start it"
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
    euntil eshows "Enter start it"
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
    euntil eshows "Enter start it"
    pid="$(ef ".terminals[-1].pid")"
    check_eq "its program is known by its process" yes "$([ "${pid:-0}" -gt 1 ] && echo yes)"
    ehup "$pid"
    euntil estate 3 lost
    check_eq "the pane was closed before Enter: lost" lost "$(ef '.terminals[-1].state')"
    euntil enoted "Terminal lost"
    ex terminal check >/dev/null
    check_eq "lost: one notification in all" 1 "$(enotes "Terminal lost: Fourth")"
    eclose

    echo "== terminals: text that the user typed for the chat starts and declines nothing =="
    : >"$E_TMP/did"
    eadd "Fifth" "echo five >>'$E_TMP/did'" >/dev/null
    eopen 4
    ekeys "logs"
    sleep 1.5
    check "the screen says it" "Text was typed here. Nothing runs." "$(cat "$E_TMP/scr")"
    ekey 'q'
    sleep 1.5
    check_eq "a q after a pause declines nothing" waiting "$(ef '.terminals[-1].state')"
    ekey '\r'
    sleep 1.5
    check_eq "the Enter after it starts nothing" "waiting " "$(ef '.terminals[-1].state') $(cat "$E_TMP/did")"
    ekey 'q'; ekey 'u'
    sleep 1.5
    check_eq "nor is a text that starts with q an answer" waiting "$(ef '.terminals[-1].state')"
    ekey '\r'
    sleep 1.5
    ex terminal set --id 4 --does "One test step runs" --cmd "echo other >>'$E_TMP/did'" >/dev/null
    euntil eshows "echo other"
    ekey 'x'
    sleep 1.5
    ekey '\r'
    sleep 1.5
    check_eq "a key while the screen is drawn counts as text too" "waiting " "$(ef '.terminals[-1].state') $(cat "$E_TMP/did")"
    ekey '\r'
    euntil estate 4 "done"
    check_eq "a lone Enter on a clean screen starts it" other "$(grep -v sudo "$E_TMP/did")"
    eend

    echo "== terminals: a long script leaves the title on the screen =="
    awk 'BEGIN { for (i = 1; i <= 60; i++) print "echo line " i }' >"$E_TMP/long.sh"
    ex terminal add --title "Sixth" --why "$(printf 'a long reason %.0s' 1 2 3 4 5 6 7 8 9 10)" --does "$(printf 'a long step %.0s' 1 2 3 4 5 6 7 8 9 10)" \
        --types "YES" --confirm YES --cwd "$E_REPO" --script "$E_TMP/long.sh" >/dev/null
    E_SIZE="rows 26 cols 80" eopen 5
    check "the title is in the last 26 lines" "Sixth · your turn" "$(tail -n 26 "$E_TMP/scr")"
    check "and the rest of the script is named" "more lines: open the file" "$(tail -n 26 "$E_TMP/scr")"
    ex terminal close --id 5 >/dev/null
    eclose
fi

stop_loops "$E_TMP" 2>/dev/null || true
rm -rf "${E_TMP:?}"
