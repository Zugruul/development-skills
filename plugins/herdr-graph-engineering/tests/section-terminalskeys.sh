#!/usr/bin/env bash
# section-terminalskeys.sh -- sourced by run-tests.sh; do not run standalone.
# The program in the pane below the chat (terminal.sh exec): the typed word of a step that cannot be undone,
# q declines, a script that changed is shown again, and a step on another computer.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_terminals.sh
. "$HERE/_terminals.sh"
kdid() { grep -v '^sudo -k$' "$E_TMP/did"; }

if [ -z "$E_TTY" ]; then
    check_eq "SKIP: script(1) gives no pseudo terminal here" "" ""
else
    echo "== terminals keys: only the exact word starts a step that cannot be undone =="
    eadd "Delete the volume" "echo ran >>'$E_TMP/did'" --confirm YES >/dev/null
    eopen 1
    check "the screen names the word" "Type YES" "$(cat "$E_TMP/scr")"
    check "and says that it cannot be undone" "cannot be undone" "$(cat "$E_TMP/scr")"
    ekey '\r'
    check_eq "Enter alone starts nothing" waiting "$(ef '.terminals[0].state')"
    ekeys "yes"; ekey '\r'
    check_eq "another spelling starts nothing" waiting "$(ef '.terminals[0].state')"
    ekey 'YES\r'
    ekey 'YES'; ekey '\r'
    check_eq "a pasted word starts nothing" waiting "$(ef '.terminals[0].state')"
    ekeys "YES"; ekeys "x"; ekey '\r'
    check_eq "a longer word starts nothing" waiting "$(ef '.terminals[0].state')"
    check_eq "nothing ran" "" "$(kdid)"
    ekeys "YES"; ekey '\r'
    euntil estate 1 "done"
    check_eq "the exact word and Enter start it" ran "$(kdid)"
    ekey '\r'
    eclose

    echo "== terminals keys: q declines =="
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

    echo "== terminals keys: a script that changed is shown again =="
    : >"$E_TMP/did"
    printf 'echo one >>"%s"\n' "$E_TMP/did" >"$E_TMP/w.sh"
    ex terminal add --title "Third" --why W --cwd "$E_REPO" --script "$E_TMP/w.sh" >/dev/null
    printf 'echo two >>"%s"\n' "$E_TMP/did" >"$E_TMP/w.sh"
    eopen 4
    check "a change since the item was made is said" "changed since" "$(cat "$E_TMP/scr")"
    check "and the new text is shown" "echo two" "$(cat "$E_TMP/scr")"
    printf 'echo three >>"%s"\n' "$E_TMP/did" >"$E_TMP/w.sh"
    ekey '\r'
    euntil eshows "echo three"
    check_eq "a change after the drawing: nothing ran" "" "$(cat "$E_TMP/did")"
    ekey '\r'
    euntil estate 4 "done"
    check_eq "the next Enter runs what is shown" three "$(kdid)"
    ekey '\r'
    eclose

    echo "== terminals keys: another computer =="
    : >"$E_TMP/did"
    mkdir -p "$E_TMP/far dir"
    printf 'pwd >>"%s"\necho "it'"'"'s sent" >>"%s"\n' "$E_TMP/did" "$E_TMP/did" >"$E_TMP/r.sh"
    ex terminal add --title "Fourth" --why W --cwd "$E_TMP/far dir" --script "$E_TMP/r.sh" --on build-01 >/dev/null
    eopen 5
    check "the user and the address that ssh uses" "build-01 (deploy@build-01.example.test)" "$(cat "$E_TMP/scr")"
    check "the text goes to the other computer" "Its text is sent" "$(cat "$E_TMP/scr")"
    echo "root other.example.test" >"$E_TMP/sshto"
    ekey '\r'
    euntil eshows "root@other.example.test"
    check_eq "another address at Enter: nothing ran" "" "$(cat "$E_TMP/did")"
    ekey '\r'
    euntil estate 5 "done"
    check_eq "through ssh, in the folder there, as it was shown" "ssh -t build-01|$E_TMP/far dir|it's sent" "$(kdid | paste -s -d '|' -)"
    check_eq "sudo -k before and after, on that computer" 2 "$(sed '1,/^ssh/d' "$E_TMP/did" | grep -c '^sudo -k$')"
    ekey '\r'
    eclose
    ex terminal add --title "Fifth" --why W --cwd /no/such/folder --on build-01 --cmd "bash x.sh" >/dev/null
    check_eq "a folder on the other computer is not looked for here" waiting "$(ef '.terminals[-1].state')"
    eopen 6
    check "a file there was not checked, and the screen says so" "was not checked" "$(cat "$E_TMP/scr")"
    ex terminal close --id 6 >/dev/null
    eclose
fi

stop_loops "$E_TMP" 2>/dev/null || true
rm -rf "${E_TMP:?}"
