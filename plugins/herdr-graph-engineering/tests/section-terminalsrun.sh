#!/usr/bin/env bash
# section-terminalsrun.sh -- sourced by run-tests.sh; do not run standalone.
# The program in the pane of a prepared terminal (terminal.sh exec), in a real pseudo terminal: nothing runs
# before a lone Enter, a changed command is shown again, `sudo -k` before and after, the exit code, the
# event, and nothing of the terminal is recorded.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_terminals.sh
. "$HERE/_terminals.sh"

emode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }

if [ -z "$E_TTY" ]; then
    echo "SKIP: script(1) gives no pseudo terminal here"
else
    echo "== terminals: nothing runs before Enter =="
    eadd "First" "echo ran >>'$E_TMP/did'; echo out-line; exit 4" >/dev/null
    out="$(ex terminal exec --id 1 </dev/null)"; rc=$?
    check "with no terminal it refuses" "only in its own pane" "$out"
    check_rc "no terminal: exit 6" 6 "$rc"
    check_eq "and nothing ran" "" "$(cat "$E_TMP/did")"
    : >"$E_TMP/calls.log"
    # what the program had when the focus came: its number is in the entry, so no shell reads the keys
    # shellcheck disable=SC2016
    printf '#!/usr/bin/env bash\ncase "$1 $2" in "pane focus" | "tab focus") jq -r ".terminals[0].pid > 0" "%s" >>"%s/focus-saw" ;; esac\nexec "%s/stub-herdr/herdr" "$@"\n' "$E_FILE" "$E_TMP" "$FIX" >"$E_TMP/bin/herdr"
    chmod +x "$E_TMP/bin/herdr"
    E_TEXT='text for the chat\r' eopen 1
    euntil eshows "Enter start it   q decline it"
    check_eq "the program takes the focus, one time" "pane focus --pane w1:p1 --direction down" "$(ecalls | grep " focus ")"
    check_eq "it has the pane by then: no shell reads a key" "true" "$(cat "$E_TMP/focus-saw")"
    sleep 1
    check_eq "a text that was typed for the chat until then runs nothing" "waiting " "$(ef '.terminals[0].state') $(cat "$E_TMP/did")"
    rm -f "${E_TMP:?}/bin/herdr"
    check "the screen shows the reason" "The test needs it" "$(cat "$E_TMP/scr")"
    check "the exact command" "echo out-line; exit 4" "$(cat "$E_TMP/scr")"
    ekey 'some text\r'
    sleep 3
    check_eq "a pasted text that ends with Enter starts nothing" "" "$(cat "$E_TMP/did")"
    ex terminal set --id 1 --does "Another step runs" --cmd "sudo echo second; echo out-line; exit 4" >/dev/null
    euntil eshows "sudo echo second"
    check "set: the screen shows the new command" "sudo echo second" "$(cat "$E_TMP/scr")"
    sleep 1.5
    check_eq "set runs nothing" "" "$(cat "$E_TMP/did")"
    ekey '\r'
    sleep 1.5
    check_eq "the first Enter after a typed text starts nothing, also after set" "" "$(cat "$E_TMP/did")"
    ekey '\r'
    euntil estate 1 failed
    check_eq "the exit code is kept" 4 "$(ef '.terminals[0].exit')"
    check_eq "sudo -k before and after the command" "sudo -k|sudo echo second|sudo -k" "$(paste -s -d '|' "$E_TMP/did")"
    check "the user sees the output" "out-line" "$(cat "$E_TMP/scr")"
    check_absent "the state holds no output" "out-line" "$(jq -c 'del(.terminals[].cmd)' "$E_FILE")"
    euntil eev "terminal-failed 1"
    check "the end is an event for the orchestrator" "session/- terminal-failed 1" "$(ex notify list --session graph)"
    check "its message holds the number, never the text" "graph: session/- terminal-failed #1" "$(ex notify take --session graph)"
    fneed() { [ "$(eneeds | jq -r ".[0].title")" = "Failed: First (exit 4)" ]; }; euntil fneed
    check_rc "the NEEDS YOU item stays with the pane, and says it" 0 $?
    euntil enoted "Terminal failed"
    check_eq "one notification tells the user, with the title and the exit code" 1 "$(enotes "Terminal failed: First (exit 4)")"
    check_absent "it holds no output" "out-line" "$(grep '^notification show Terminal' "$E_TMP/calls.log")"
    check_eq "the end switches no focus and prompts no agent: only the first focus is there" "pane focus --pane w1:p1 --direction down" "$(grep -E '^(tab focus|pane focus|agent (focus|prompt|send)|workspace focus|pane send)' "$E_TMP/calls.log")"

    echo "== terminals: a new command in the same pane, then done =="
    ex terminal set --id 1 --does "Another step runs" --cmd "echo third" >/dev/null
    euntil eshows "echo third"
    check_eq "it waits again" waiting "$(ef '.terminals[0].state')"
    sleep 1.5
    ekey '\r'
    euntil estate 1 "done"
    check_eq "exit code 0" 0 "$(ef '.terminals[0].exit')"
    euntil eshows "exit code 0"
    sleep 1.5
    ekey '\r'
    eclose
    check_eq "Enter ended the program, its result stays" "done 0" "$(ef '.terminals[0] | "\(.state) \(.pid)"')"
    ex terminal check >/dev/null
    check_eq "a check later leaves the final state" "done" "$(ef '.terminals[0].state')"
    check_eq "done: one notification in all" 1 "$(enotes "Terminal done: First")"

    echo "== terminals: the step has the file mode mask of the user =="
    eadd "Modes" "umask >'$E_TMP/mask'; : >'$E_TMP/made'" >/dev/null
    old="$(umask)"
    umask 022
    eopen 2
    umask "$old"
    ekey '\r'
    euntil estate 2 "done"
    check_eq "the mask of the user, not of the script" 0022 "$(cat "$E_TMP/mask")"
    check_eq "a file of the step can be read by others" 644 "$(emode "$E_TMP/made")"
    check_eq "the file of the terminals cannot" 600 "$(emode "$E_FILE")"
    eend

    echo "== terminals: Ctrl+C in the moment before the step starts =="
    eadd "Stopped" "echo ran >'$E_TMP/ran'" >/dev/null
    e_id="$(ef '.terminals[-1].id')"
    : >"$E_TMP/slow"
    eopen "$e_id"
    ekey '\r'
    euntil test -e "$E_TMP/early"
    ekey '\003'
    euntil estate "$e_id" failed
    rm -f "${E_TMP:?}/slow" "${E_TMP:?}/early"
    check_eq "the step never ran, and its end is kept" "failed 130 no" "$(ef '.terminals[-1] | "\(.state) \(.exit)"') $([ -e "$E_TMP/ran" ] && echo ran || echo no)"
    eend
fi

stop_loops "$E_TMP" 2>/dev/null || true
rm -rf "${E_TMP:?}"
