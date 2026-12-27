#!/usr/bin/env bash
# section-setupcommand.sh -- sourced by run-tests.sh; do not run standalone.
# A command step of a guided set-up: what check and open refuse, one place below the chat, and the way through in a real
# pseudo terminal: the screen, the plain program of the step (terminal.sh exec) in the same pane, and back.
# shellcheck disable=SC2012,SC2016
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=SCRIPTDIR/_setup.sh
. "$HERE/_setup.sh"
# shellcheck source=SCRIPTDIR/_setupcommand.sh
. "$HERE/_setupcommand.sh"
c_def "$C_GOOD"

echo "== a command step: check, trial and plain =="
check "check: good" "GOOD: example-chat, 3 steps" "$(gx setup check --file "$G_DEF")"
check "trial: it runs nothing" "WOULD OPEN THE COMMAND" "$(gx setup trial --file "$G_DEF")"
check_eq "and nothing ran" "" "$(cat "$G_TMP/did" 2>/dev/null)"
check "plain: it says what to do with a command" "terminal.sh add" "$(gx setup plain --file "$G_DEF")"
c_bad() { # name, wanted text, the words of the command
    local o r
    c_def "$3"
    o="$(gx setup check --file "$G_DEF")"; r=$?
    check "$1" "$2" "$o"
    check "$1: it names the step" "step 2 (Driver)" "$o"
    check_rc "$1: exit 1" 1 "$r"
}
c_bad "check: a credential in the command" "SECRET" "cmd: login --token=abcdef0123456789, does: x, cwd: $G_TMP/work"
c_bad "check: a folder that is not there" "no such folder" "cmd: sudo true, does: x, cwd: $G_TMP/none"
c_bad "check: a script that is not there" "no such file" "script: $G_TMP/none.sh, does: x"
c_bad "check: ssh in the command" "--on" "cmd: ssh db-01 true, does: x"
# setup.sh and terminal.sh have one rule for the name of another computer
for n in db-01 deploy@db-01 db_01.example.test; do
    c_def "cmd: sudo true, does: x, cwd: /srv, on: $n"
    check "check: on $n is good" "GOOD: example-chat" "$(gx setup check --file "$G_DEF")"
    check "terminal.sh takes it too" "GOOD" "$(gx terminal add --check --title T --why W --does D --cwd /srv --cmd "sudo true" --on "$n")"
done
c_bad "check: on with an option" "one ssh name" "cmd: sudo true, does: x, cwd: /srv, on: -oProxyCommand=x"
check "terminal.sh refuses it too" "one ssh name" "$(gx terminal add --check --title T --why W --does D --cwd /srv --cmd "sudo true" --on -oProxyCommand=x)"
check_eq "check stores nothing" "" "$(cat "$C_FILE" 2>/dev/null)"
c_def "$C_GOOD"

echo "== a command step: one place below the chat =="
gx terminal add --title Plain --why W --does D --cwd "$G_TMP/work" --cmd "sudo true" >/dev/null
out="$(gx setup open --file "$G_DEF")"; rc=$?
check "a plain pane is open first" "the prepared terminal 1 (Plain) is open" "$out"
check_rc "exit 6" 6 "$rc"
gx terminal close --id 1 >/dev/null
: >"$G_TMP/calls.log"
check "then it opens" "OPENED example-chat" "$(gx setup open --file "$G_DEF")"
check_eq "one pane for both" 1 "$(grep -c '^pane split' "$G_TMP/calls.log")"
check_eq "the step is ready, with no item of its own" "example-chat 2 waiting 0" "$(cf '.terminals[] | "\(.setup) \(.step) \(.state)"') $(gx session show --session graph --json | jq '.needs // [] | length')"
gx setup close --id example-chat --yes >/dev/null
gx terminal check
check_eq "a closed set-up takes its steps with it" 0 "$(cf '.terminals | length')"

if [ -z "$G_TTY" ] || ! node -e 'process.exit(+process.versions.node.split(".")[0] >= 20 ? 0 : 1)' 2>/dev/null; then
    echo "SKIP the way through: no script(1) or no Node 20"
else
echo "== a command step: from the screen to the command =="
echo 3 >"$G_TMP/code"
: >"$G_TMP/did"
: >"$G_TMP/calls.log"
gx setup open --file "$G_DEF" >/dev/null
P="$(gj .pane)"
umask 022
gopen 40 100
umask 077
gpaste "$G_ID"; gkey '\r'; guntil gvalue app_id "$G_ID"; gkey '\r'
guntil gshows "Open the command"
check "the index has the command step" "2 Driver" "$(gtext)"
check "the screen says what will happen" "The driver is installed" "$(gtext)"
gclear
# text that comes with the Enter, or while the two programs change, starts nothing
gkey '\r'; gkey 'text for the chat\r'
guntil gshows "q back to the set-up"
check "the plain program has the same pane" "step 2 of 3 of Example Chat set-up" "$(gtext)"
check "with the index on top" "✓ 1 Application done" "$(gtext)"
check_eq "the set-up is still open, and the guard still refuses" "running 2 2" "$(gj .state) $(c_guard "herdr pane read $P") $(c_guard "herdr pane send-text $P x")"
sleep 2
check_eq "nothing ran" "" "$(cat "$G_TMP/did")"
check_eq "no focus moves at the change" 1 "$(grep -c ' focus ' "$G_TMP/calls.log")"

echo "== a command step: q, a failure, and again =="
gclear
gkey '\r'; sleep 1; gkey 'q'
guntil gshows "You did not start the command"
check "q goes back to the step" "Step 2 of 3: Driver" "$(gtext)"
check_eq "and the step is open" open "$(jq -r '.steps[1].state' "$G_DIR/result.json")"
sleep 1; gclear; gkey '\r'
guntil gshows "q back to the set-up"
sleep 1.5; gkey '\r'
guntil gshows "[sudo] password"
gkey 'hidden-word\r'
guntil gshows "Failed (exit code 3)"
check_eq "the password shows nowhere, and is stored nowhere" "" "$(gtext | grep -F hidden-word; grep -rlF hidden-word "$G_TMP/state")"
check "terminal.sh reads no pane of a set-up" "OUTPUT none" "$(gx terminal result --id "$(cf '.terminals[-1].id')")"
sleep 1.2; gclear; gkey '\r'
guntil gshows "The command failed (exit code 3)"
check "a failure: back in the step, with the code" "The command failed (exit code 3)" "$(gtext)"
echo 0 >"$G_TMP/code"
sleep 1; gclear; gkey '\r'
guntil gshows "q back to the set-up"
sleep 1.5; gkey '\r'
guntil gshows "[sudo] password"; gkey 'x\r'
guntil gshows "Done (exit code 0)"
sleep 1.2; gclear; gkey '\r'
guntil gstep 2 "done"
guntil gshows "Next: Room"
check "a success: the step is done" "The command ended well (exit code 0)" "$(gtext)"
check_eq "the command has the umask of the user" "0022 0022" "$(paste -s -d ' ' "$G_TMP/did")"
sleep 1; gkey '\r'; gpaste "$G_ROOM"; gkey '\r'; guntil gstep 3 "done"
gkey '\r'; gkey '\r'; gkey '\r'
gclose
check_eq "the end: done" "done" "$(gj .state)"
ev="$(gx notify list --session graph | grep -v acknowledged)"
check_eq "one event for all of it" "1 0" "$(grep -c setup-done <<<"$ev") $(grep -c terminal- <<<"$ev")"
check_eq "one pane, never closed by a step" "1 0" "$(grep -c '^pane split' "$G_TMP/calls.log") $(grep -c '^pane close' "$G_TMP/calls.log")"

fi
exec 7>&- 2>/dev/null
rm -rf "${G_TMP:?}"
