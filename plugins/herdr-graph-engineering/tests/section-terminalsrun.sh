#!/usr/bin/env bash
# section-terminalsrun.sh -- sourced by run-tests.sh; do not run standalone.
# The program in the tab of a prepared terminal (terminal.sh exec), in a real pseudo terminal: nothing runs
# before a lone Enter, q declines, a changed command or watched file is shown again, `sudo -k` before and
# after, the exit code, the event, and nothing of the terminal is recorded. sudo is a stub.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

E_TMP="$(mktemp -d)"
E_REPO="$E_TMP/repo"
git init -q -b main "$E_REPO" && git -C "$E_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
data_rules_none "$E_TMP/config"
mkdir -p "$E_TMP/bin"
cat >"$E_TMP/bin/sudo" <<'STUB'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$HERDR_STUB_DIR/did"
[ "$1" = -k ] || "$@"
STUB
chmod +x "$E_TMP/bin/sudo"
E_FILE="$E_TMP/state/herdr-graph/terminals.json"
: >"$E_TMP/did"
E_ENV=(env -u HERDR_PLUGIN_ID -u HERDR_TAB_ID -u HERDR_GRAPH_LANE_AGENT -u HERDR_PANE_ID "PATH=$E_TMP/bin:$FIX/stub-herdr:$PATH" "HERDR_STUB_DIR=$E_TMP" HERDR_ENV=1 HERDR_WORKSPACE_ID=w1 NO_COLOR=1 TERM=xterm
    HERDR_GRAPH_NO_SIGNAL=1 "XDG_STATE_HOME=$E_TMP/state" "XDG_CONFIG_HOME=$E_TMP/config")
ex() { local s="$1"; shift; (cd "$E_REPO" && "${E_ENV[@]}" bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
ef() { jq -r "$1" "$E_FILE" 2>/dev/null; }
printf '%s' '{"agents": {"o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working"}}}' >"$E_TMP/state.json"
ex session set --key pane --value w1:p1 >/dev/null
ex session set --key orchestrator --value graph >/dev/null

if script -qec true /dev/null >/dev/null 2>&1 </dev/null; then E_TTY=linux
elif script -q /dev/null true >/dev/null 2>&1 </dev/null; then E_TTY=bsd
else E_TTY=""; fi
# eopen ID: the program of terminal ID in a pseudo terminal; ekey TEXT types into it; its screen is $E_TMP/scr
eopen() {
    local cmd
    rm -f "${E_TMP:?}/in" "${E_TMP:?}/scr"
    mkfifo "$E_TMP/in"
    cmd="exec bash $(printf '%q' "$PLUGIN/scripts/terminal.sh") exec --id $1"
    case "$E_TTY" in
        linux) (cd "$E_REPO" && "${E_ENV[@]}" script -qec "$cmd" /dev/null <"$E_TMP/in" >"$E_TMP/scr" 2>&1) & ;;
        bsd) (cd "$E_REPO" && "${E_ENV[@]}" script -q /dev/null bash -c "$cmd" <"$E_TMP/in" >"$E_TMP/scr" 2>&1) & ;;
    esac
    E_PID=$!
    exec 7>"$E_TMP/in"
}
ekey() { printf '%b' "$1" >&7; }
eclose() { exec 7>&-; wait "$E_PID" 2>/dev/null; }
# euntil COMMAND...: waits, 30 s at most, until the command holds
euntil() { local i=0; while [ "$i" -lt 150 ]; do "$@" >/dev/null 2>&1 && return 0; sleep 0.2; i=$((i + 1)); done; return 1; }
eshows() { grep -qaF -- "$1" "$E_TMP/scr"; }
estate() { [ "$(ef "[.terminals[] | select(.id == $1)][0].state")" = "$2" ]; }
eadd() { ex terminal add --title "$1" --why "The test needs it" --cwd "$E_REPO" --cmd "$2" ${3:+--watch "$3"} >/dev/null; }
eev() { ex notify list --session graph | grep -qF -- "$1"; }
enone() { [ "$(ex session show --session graph --json | jq '.needs | length')" = 0 ]; }

if [ -z "$E_TTY" ]; then
    echo "SKIP terminalsrun: script(1) gives no pseudo terminal here"
else
    echo "== terminals: nothing runs before Enter =="
    eadd "First" "echo ran >>'$E_TMP/did'; echo out-line; exit 4"
    out="$(ex terminal exec --id 1 </dev/null)"; rc=$?
    check "with no terminal it refuses" "only in its own tab" "$out"
    check_rc "no terminal: exit 6" 6 "$rc"
    check_eq "and nothing ran" "" "$(cat "$E_TMP/did")"
    eopen 1
    euntil eshows "Enter runs it, q declines"
    check "the screen shows the reason" "The test needs it" "$(cat "$E_TMP/scr")"
    check "the exact command" "echo out-line; exit 4" "$(cat "$E_TMP/scr")"
    ekey 'some text\r'
    sleep 3
    check_eq "a pasted text that ends with Enter starts nothing" "" "$(cat "$E_TMP/did")"
    ex terminal set --id 1 --cmd "sudo echo second; echo out-line; exit 4" >/dev/null
    euntil eshows "sudo echo second"
    check "set: the screen shows the new command" "sudo echo second" "$(cat "$E_TMP/scr")"
    sleep 1
    check_eq "set runs nothing" "" "$(cat "$E_TMP/did")"
    ekey '\r'
    euntil estate 1 failed
    check_eq "the exit code is kept" 4 "$(ef '.terminals[0].exit')"
    check_eq "sudo -k before and after the command" "sudo -k|sudo echo second|sudo -k" "$(paste -s -d '|' "$E_TMP/did")"
    check "the user sees the output" "out-line" "$(cat "$E_TMP/scr")"
    check_absent "the state holds no output" "out-line" "$(jq -c 'del(.terminals[].cmd)' "$E_FILE")"
    euntil eev "terminal-failed 1"
    check "the end is an event for the orchestrator" "session/- terminal-failed 1" "$(ex notify list --session graph)"
    check "its message holds the number, never the text" "graph: session/- terminal-failed #1" "$(ex notify take --session graph)"
    euntil enone
    check_rc "the NEEDS YOU item is gone" 0 $?

    echo "== terminals: a new command in the same tab, then done =="
    ex terminal set --id 1 --cmd "echo third" >/dev/null
    euntil eshows "echo third"
    check_eq "it waits again" waiting "$(ef '.terminals[0].state')"
    sleep 1
    ekey '\r'
    euntil estate 1 "done"
    check_eq "exit code 0" 0 "$(ef '.terminals[0].exit')"
    euntil eshows "exit code 0"
    sleep 1
    ekey '\r'
    eclose
    check_eq "Enter ended the program, its result stays" "done 0" "$(ef '.terminals[0] | "\(.state) \(.pid)"')"

    echo "== terminals: q declines =="
    : >"$E_TMP/did"
    eadd "Second" "echo ran >>'$E_TMP/did'"
    eopen 2
    euntil eshows "Enter runs it"
    sleep 1
    ekey 'q'
    euntil estate 2 declined
    eclose
    check_eq "declined" declined "$(ef '.terminals[1].state')"
    check_eq "nothing ran" "" "$(cat "$E_TMP/did")"
    euntil eev "terminal-declined 2"
    check "an event says so" "terminal-declined 2" "$(ex notify list --session graph)"

    echo "== terminals: a watched file that changed is shown again =="
    printf 'echo one\n' >"$E_TMP/w.sh"
    eadd "Third" "bash '$E_TMP/w.sh' >>'$E_TMP/did'" "$E_TMP/w.sh"
    eopen 3
    euntil eshows "Enter runs it"
    sleep 1
    printf 'echo two\n' >"$E_TMP/w.sh"
    ekey '\r'
    euntil eshows "changed since"
    check "it says which file" "w.sh" "$(grep -aF 'changed since' "$E_TMP/scr")"
    check_eq "a changed file: nothing ran" "" "$(cat "$E_TMP/did")"
    sleep 1
    ekey '\r'
    euntil estate 3 "done"
    check_eq "the next Enter runs it" two "$(grep -v sudo "$E_TMP/did")"

    echo "== terminals: close ends the program, and a closed tab is lost =="
    ex terminal close --id 3 >/dev/null
    eclose
    check_absent "close: no event of a lost terminal" "terminal-lost 3" "$(ex notify list --session graph)"
    eadd "Fourth" "echo ran >>'$E_TMP/did'"
    eopen 4
    euntil eshows "Enter runs it"
    kill -HUP "$(ef '.terminals[-1].pid')"
    euntil estate 4 lost
    check_eq "the tab was closed before Enter: lost" lost "$(ef '.terminals[-1].state')"
    eclose
fi

stop_loops "$E_TMP" 2>/dev/null || true
rm -rf "${E_TMP:?}"
