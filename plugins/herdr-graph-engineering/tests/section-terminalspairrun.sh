#!/usr/bin/env bash
# section-terminalspairrun.sh -- sourced by run-tests.sh; do not run standalone.
# An item of NEEDS YOU and its pane end together, with the real program of a prepared terminal in a pseudo terminal: a
# success, a failure, a pane that the user closes. The three steps for which a person made a pane by hand each work in one
# terminal.sh add: a program that asks for its own YES, a file with settings, a result to read later.
# shellcheck disable=SC2016
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_terminals.sh
. "$HERE/_terminals.sh"

if [ -z "$E_TTY" ]; then
    echo "SKIP: script(1) gives no pseudo terminal here"
else
    ntitle() { [ "$(eneeds | jq -r '.[0].title // ""')" = "$1" ]; }

    echo "== terminals pair: a program that ends well: both go, with no act of the orchestrator =="
    E_ENV+=(HERDR_GRAPH_TERMINAL_DONE_LIMIT=3)
    eadd "Four" "read -r a; echo \"got \$a\"" --types "YES, when it asks" >/dev/null
    ID="$(ef '.terminals[-1].id')"
    eopen "$ID"
    ekey '\r'
    euntil estate "$ID" running
    sleep 1
    check_eq "the program asks for its own YES: the item is still there" "[$ID]" "$(eneeds | jq -c 'map(.terminal)')"
    ekey 'YES\r'
    euntil estate "$ID" "done"
    check "it got the answer" "got YES" "$(cat "$E_TMP/scr")"
    euntil enone
    check_rc "the item goes" 0 $?
    euntil jq -e '.terminals[-1].pid == 0' "$E_FILE"
    check_rc "and the program ends, so its pane closes" 0 $?
    eclose
    check "its event still waits for the chat" "terminal-done $ID" "$(ex notify list --session graph)"

    echo "== terminals pair: a program that fails: both stay, and the item says so =="
    eadd "Five" "exit 7" >/dev/null
    ID="$(ef '.terminals[-1].id')"
    eopen "$ID"
    ekey '\r'
    euntil ntitle "Failed: Five (exit 7)"
    check_eq "the item says it" "Failed: Five (exit 7)" "$(eneeds | jq -r '.[0].title')"
    sleep 4
    ex terminal check >/dev/null
    check_eq "both stay" "1 yes" "$(eneeds | jq length) $(eours "$(ef '.terminals[-1].pid')" && echo yes)"
    eend
    euntil enone
    check_rc "Enter closes the pane, and the item goes" 0 $?

    echo "== terminals pair: the user closes the pane =="
    eadd "Six" "sleep 30" >/dev/null
    ID="$(ef '.terminals[-1].id')"
    eopen "$ID"
    ekey '\r'
    euntil estate "$ID" running
    ehup "$(ef '.terminals[-1].pid')"
    euntil estate "$ID" lost
    euntil enone
    check_rc "the item goes" 0 $?
    euntil eev "terminal-lost $ID"
    check "the orchestrator is told" "terminal-lost $ID" "$(ex notify list --session graph)"
    eclose

    echo "== terminals pair: a file with settings, and a result to read later =="
    printf 'TARGET=blue\n' >"$E_REPO/.env"
    printf 'echo "to $TARGET"\n' >"$E_REPO/release.sh"
    check "one command loads the file" "OPENED" "$(eadd "Seven" "set -a; . ./.env; set +a; bash release.sh" --keep-output)"
    ID="$(ef '.terminals[-1].id')"
    estub '.panes["'"$(ef '.terminals[-1].pane')"'"].lines = ["to blue", "api_key=abcdef0123456789"]'
    eopen "$ID"
    check "the pane says that the lines are kept" "for the chat" "$(cat "$E_TMP/scr")"
    ekey '\r'
    euntil estate "$ID" "done"
    check "the program read the file" "to blue" "$(cat "$E_TMP/scr")"
    eend
    estub '.panes_gone += ["'"$(ef '.terminals[-1].pane')"'"]'
    out="$(ex terminal result --id "$ID")"
    check "the result is there after the pane closed" "to blue" "$out"
    check_absent "with its secret masked" "abcdef0123456789" "$out"
    check_absent "terminals.json holds no output" "to blue" "$(cat "$E_FILE")"
    ex terminal close --id "$ID" >/dev/null
    check_eq "closed: the kept lines are gone" "" "$(ls "$E_TMP/state/herdr-graph/terminal-output" 2>/dev/null)"
fi

stop_loops "$E_TMP" 2>/dev/null || true
rm -rf "${E_TMP:?}"
