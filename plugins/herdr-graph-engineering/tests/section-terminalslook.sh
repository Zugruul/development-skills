#!/usr/bin/env bash
# section-terminalslook.sh -- sourced by run-tests.sh; do not run standalone.
# The screen of a prepared terminal looks like the guided set-up (panel/src/setup/screen.ts): the title first, the same
# signs and words, one marked line for what the user does, one line under it that answers, and the keys at the bottom.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_terminals.sh
. "$HERE/_terminals.sh"
# elast: the last line of the output, with no moves of the cursor
elast() { tail -n 1 "$E_TMP/scr" | sed $'s/\x1b\\[[0-9;?]*[a-zA-Z]//g'; }

if [ -z "$E_TTY" ]; then
    check_eq "SKIP: script(1) gives no pseudo terminal here" "" ""
else
    echo "== terminals look: a normal command =="
    eadd "First" "echo ran >>'$E_TMP/did'; exit 3" >/dev/null
    eopen 1
    check "the title is first" "First · your turn" "$(sed -n 1,3p "$E_TMP/scr")"
    check "what the user does has the mark of the active line" "▶ Start it" "$(cat "$E_TMP/scr")"
    check "the keys are the last line" "Enter start it   q decline it" "$(elast)"
    check_absent "NO_COLOR: no colour" $'\x1b[1m' "$(cat "$E_TMP/scr")"
    ekey 'x'
    euntil eshows "Press Enter once to go on"
    check "a text: the line under it answers" "! Text was typed here" "$(cat "$E_TMP/scr")"
    ekey '\r'
    sleep 1.2
    ekey '\r'
    euntil estate 1 failed
    euntil eshows "Enter close this pane"
    check "a bad end has the sign and the words" "! Failed (exit code 3)" "$(cat "$E_TMP/scr")"
    eend

    echo "== terminals look: a typed word =="
    : >"$E_TMP/did"
    eadd "Second" "echo ran >>'$E_TMP/did'" --confirm YES >/dev/null
    eopen 2
    check "the word has a field of its own" "▶ The word: " "$(cat "$E_TMP/scr")"
    check "it says that nothing is there yet" "Nothing typed yet" "$(cat "$E_TMP/scr")"
    check "the keys" "type YES, then Enter start it   q decline it" "$(elast)"
    ekeys "YE"
    check "each right key shows in the field" "▶ The word: YE" "$(cat "$E_TMP/scr")"
    ekeys "Z"
    check "a wrong key: what to do" "! Type exactly YES" "$(cat "$E_TMP/scr")"
    check_absent "and it never shows" "YEZ" "$(cat "$E_TMP/scr")"
    ekeys "YES"
    check "the whole word: what comes next" "✓ Press Enter to start it" "$(cat "$E_TMP/scr")"
    ekey '\r'
    euntil estate 2 "done"
    euntil eshows "Enter close this pane"
    check "a good end has the sign and the words" "✓ Done (exit code 0)" "$(cat "$E_TMP/scr")"
    eend

    echo "== terminals look: colours only where they are wanted =="
    eadd "Third" "true" >/dev/null
    E_ENV=("${E_ENV[@]/NO_COLOR=1/NO_COLOR=}")
    eopen 3
    check "the title is bold" $'\x1b[1mThird' "$(cat "$E_TMP/scr")"
    check "the sign and the word stay" "▶ Start it" "$(cat "$E_TMP/scr")"
    ex terminal close --id 3 >/dev/null
    eclose
fi

stop_loops "$E_TMP" 2>/dev/null || true
rm -rf "${E_TMP:?}"
