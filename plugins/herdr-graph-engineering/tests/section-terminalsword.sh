#!/usr/bin/env bash
# section-terminalsword.sh -- sourced by run-tests.sh; do not run standalone.
# The program in the pane of a prepared terminal: the typed word of a step that cannot be undone, a declined step, a
# script that changed, a step on another computer, and a password that nothing keeps.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_terminals.sh
. "$HERE/_terminals.sh"
kdid() { grep -v '^sudo -k$' "$E_TMP/did"; }

if [ -z "$E_TTY" ]; then
    check_eq "SKIP: script(1) gives no pseudo terminal here" "" ""
else
    echo "== terminals word: only the exact word starts a step that cannot be undone =="
    eadd "Delete the volume" "echo ran >>'$E_TMP/did'" --confirm YES >/dev/null
    eopen 1
    check "the screen names the word" "type YES" "$(cat "$E_TMP/scr")"
    check "and says that it cannot be undone" "cannot be undone" "$(cat "$E_TMP/scr")"
    ekey '\r'
    check_eq "Enter alone starts nothing" waiting "$(ef '.terminals[0].state')"
    ekeys "yes"; ekey '\r'
    check_eq "another spelling starts nothing" waiting "$(ef '.terminals[0].state')"
    ekey 'YES\r'
    sleep 1
    ekey 'YES'; ekey '\r'
    sleep 1
    check_eq "a pasted word starts nothing" waiting "$(ef '.terminals[0].state')"
    ekeys "YES"; ekeys "x"; ekey '\r'
    check_eq "a longer word starts nothing" waiting "$(ef '.terminals[0].state')"
    check_eq "nothing ran" "" "$(kdid)"
    ekeys "YES"; ekey '\r'
    euntil estate 1 "done"
    check_eq "the exact word and Enter start it" ran "$(kdid)"
    eend

    echo "== terminals word: q declines =="
    : >"$E_TMP/did"
    eadd "Second" "echo ran >>'$E_TMP/did'" >/dev/null
    eopen 2
    ekey 'q'
    euntil estate 2 declined
    eclose
    check_eq "declined" declined "$(ef '.terminals[-1].state')"
    check_eq "nothing ran" "" "$(cat "$E_TMP/did")"
    euntil eev "terminal-declined 2"
    check "an event says so" "terminal-declined 2" "$(ex notify list --session graph)"
    out="$(eadd "Again" "echo ran >>'$E_TMP/did'")"; rc=$?
    check "the same command is not asked again" "DECLINED" "$out"
    check_rc "declined: exit 6" 6 "$rc"
    ex terminal close --id 2 >/dev/null
    check "also after the close" "DECLINED" "$(eadd "Again" "echo ran >>'$E_TMP/did'")"
    check "on the user's own word it is" "OPENED 3" "$(eadd "Again" "echo ran >>'$E_TMP/did'" --again)"
    ex terminal close --id 3 >/dev/null

    echo "== terminals word: a script that changed is shown again =="
    : >"$E_TMP/did"
    printf 'echo one >>"%s"\n' "$E_TMP/did" >"$E_TMP/w.sh"
    ex terminal add --title "Third" --why W --does D --cwd "$E_REPO" --script "$E_TMP/w.sh" >/dev/null
    printf 'echo two >>"%s"\n' "$E_TMP/did" >"$E_TMP/w.sh"
    eopen 4
    check "a change since the item was made is said" "changed since" "$(cat "$E_TMP/scr")"
    check "and the new text is shown" "echo two" "$(cat "$E_TMP/scr")"
    printf 'echo three >>"%s"\n' "$E_TMP/did" >"$E_TMP/w.sh"
    ekey '\r'
    euntil eshows "echo three"
    sleep 1.2
    check_eq "a change after the drawing: nothing ran" "" "$(cat "$E_TMP/did")"
    ekey '\r'
    euntil estate 4 "done"
    check_eq "the next Enter runs what is shown" three "$(kdid)"
    eend

    echo "== terminals word: another computer =="
    : >"$E_TMP/did"
    mkdir -p "$E_TMP/far dir"
    printf 'pwd >>"%s"\necho "it'"'"'s sent" >>"%s"\n' "$E_TMP/did" "$E_TMP/did" >"$E_TMP/r.sh"
    ex terminal add --title "Fourth" --why W --does D --cwd "$E_TMP/far dir" --script "$E_TMP/r.sh" --on build-01 >/dev/null
    eopen 5
    check "the user and the address that ssh uses" "build-01 (deploy@build-01.example.test)" "$(cat "$E_TMP/scr")"
    check "the text goes to the other computer" "Its text is sent" "$(cat "$E_TMP/scr")"
    echo "root other.example.test" >"$E_TMP/sshto"
    ekey '\r'
    euntil eshows "root@other.example.test"
    sleep 1.2
    check_eq "another address at Enter: nothing ran" "" "$(cat "$E_TMP/did")"
    ekey '\r'
    euntil estate 5 "done"
    check_eq "through ssh, in the folder there, as it was shown" "ssh -t build-01|$E_TMP/far dir|it's sent" "$(kdid | paste -s -d '|' -)"
    check_eq "sudo -k before and after on that computer, then on this one" 3 "$(sed '1,/^ssh/d' "$E_TMP/did" | grep -c '^sudo -k$')"
    eend
    ex terminal add --title "Fifth" --why W --does D --cwd /no/such/folder --on build-01 --cmd "bash x.sh" >/dev/null
    check_eq "a folder on the other computer is not looked for here" waiting "$(ef '.terminals[-1].state')"
    eopen 6
    check "a file there was not checked, and the screen says so" "was not checked" "$(cat "$E_TMP/scr")"
    ex terminal close --id 6 >/dev/null
    eclose

    echo "== terminals word: nothing runs before Enter =="
    : >"$E_TMP/did"; : >"$E_TMP/ask"
    for id in 1 4 5; do ex terminal close --id "$id" >/dev/null; done
    eadd "First" "sudo echo out-line; exit 4" >/dev/null
    out="$(ex terminal exec --id 7 </dev/null)"; rc=$?
    check "with no terminal it refuses" "only in its own pane" "$out"
    check_rc "no terminal: exit 6" 6 "$rc"
    eopen 7
    scr="$(cat "$E_TMP/scr")"
    check "the screen says why" "The test needs it" "$scr"
    check "on which computer it runs" "this computer ($(id -un)@$(uname -n))" "$scr"
    check "what will happen" "One test step runs" "$scr"
    check "what the user types" "your password" "$scr"
    check "the exact command" "sudo echo out-line; exit 4" "$scr"
    check "that its files were not checked" "were not checked" "$scr"
    ekey 'some text\r'
    sleep 1
    check_eq "a pasted text that ends with Enter starts nothing" "" "$(cat "$E_TMP/did")"
    sleep 1
    ekey '\033[200~\r\033[201~'
    sleep 1
    check_eq "a pasted Enter starts nothing" waiting "$(ef '.terminals[-1].state')"
    ekey '\r'
    sleep 1.5
    check_eq "nor does the first Enter after a paste" waiting "$(ef '.terminals[-1].state')"
    ekey '\r'
    euntil eshows "[sudo] password"
    check_eq "it runs" running "$(ef '.terminals[-1].state')"
    ekey 'hunter2-typed\r'
    euntil estate 7 failed
    check_eq "the exit code is kept" 4 "$(ef '.terminals[-1].exit')"
    check_eq "and the time" yes "$(ef '.terminals[-1] | if (.started_at | length) > 0 and (.ended_at | length) > 0 then "yes" else "no" end')"
    check_eq "sudo -k before and after the command" "sudo -k|sudo echo out-line|sudo -k" "$(paste -s -d '|' "$E_TMP/did")"
    check "the user sees the output" "out-line" "$(cat "$E_TMP/scr")"
    euntil eev "terminal-failed 7"
    check "the end is an event for the orchestrator" "session/- terminal-failed 7" "$(ex notify list --session graph)"
    check "its message holds the number, never a text" "graph: session/- terminal-failed #7" "$(ex notify take --session graph)"
    fneed() { [ "$(eneeds | jq -r ".[0].title")" = "Failed: First (exit 4)" ]; }; euntil fneed
    check_rc "the NEEDS YOU item stays with the pane, and says it" 0 $?
    check_eq "what the user typed is in no file, no event and not on the screen" "" "$(grep -rl "hunter2-typed" "$E_TMP/state" "$E_TMP/scr" "$E_TMP/calls.log" "$E_TMP/did")"
    check_absent "the state holds no output" "out-line" "$(ef 'del(.terminals[].cmd)')"
    check "a failed one says that it stays open" "stays open" "$(cat "$E_TMP/scr")"
    ex terminal check >/dev/null
    check_eq "and it stays" failed "$(ef '.terminals[-1].state')"
    eend
    check_eq "Enter ended the program, its result stays" "failed 0" "$(ef '.terminals[-1] | "\(.state) \(.pid)"')"
    ex terminal close --id 7 >/dev/null

    echo "== terminals word: a success, then the close ends the program =="
    rm -f "${E_TMP:?}/ask"
    eadd "Second" "echo fine" >/dev/null
    eopen 8
    ekey '\r'
    euntil estate 8 "done"
    check_eq "exit code 0" 0 "$(ef '.terminals[-1].exit')"
    euntil eev "terminal-done 8"
    ex terminal close --id 8 >/dev/null
    eclose
    check_eq "closed: no entry" 0 "$(ef '.terminals | length')"
    check_absent "and no event of a lost one" "terminal-lost 8" "$(ex notify list --session graph)"
    echo "== terminals word: an Enter at the moment of a new staging does not close the pane =="
    eadd "Ninth" "exit 3" >/dev/null
    id="$(ef '.terminals[-1].id')"
    eopen "$id"
    ekey '\r'
    euntil eshows "Enter close this pane"
    sleep 2
    ex terminal restage --id "$id" >/dev/null
    ekey '\r'
    sleep 3
    check_eq "it waits, and its program runs" "waiting yes" "$(ef '.terminals[-1].state') $(eours "$(ef '.terminals[-1].pid')" && echo yes)"
    ex terminal close --id "$id" >/dev/null
    eclose

    echo "== terminals word: a word with a q in it =="
    : >"$E_TMP/did"
    eadd "Sequence" "echo ran >>'$E_TMP/did'" --confirm SEQ >/dev/null
    id="$(ef '.terminals[-1].id')"
    eopen "$id"
    ekeys "faq"; ekey '\r'
    check_eq "text for another place that ends in q declines nothing" waiting "$(ef '.terminals[-1].state')"
    ekeys "SEQ"; ekey '\r'
    euntil estate "$id" "done"
    check_eq "the whole word starts it" ran "$(kdid)"
    eend
    ex terminal close --id "$id" >/dev/null
fi

stop_loops "$E_TMP" 2>/dev/null || true
rm -rf "${E_TMP:?}"
