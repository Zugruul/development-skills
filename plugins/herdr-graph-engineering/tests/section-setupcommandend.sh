#!/usr/bin/env bash
# section-setupcommandend.sh -- sourced by run-tests.sh; do not run standalone.
# A command step of a guided set-up: the word that starts it, and a pane that is closed before and in the command.
# shellcheck disable=SC2016
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=SCRIPTDIR/_setup.sh
. "$HERE/_setup.sh"
# shellcheck source=SCRIPTDIR/_setupcommand.sh
. "$HERE/_setupcommand.sh"
if [ -z "$G_TTY" ] || ! node -e 'process.exit(+process.versions.node.split(".")[0] >= 20 ? 0 : 1)' 2>/dev/null; then
    echo "SKIP the way through: no script(1) or no Node 20"
else
echo "== a command step: the word YES, and a pane that is closed =="
c_def "cmd: \"echo changed >>$G_TMP/did; [ ! -f $G_TMP/slow ] || sleep 4\", does: Live data changes, confirm: YES"
: >"$G_TMP/did"
gx setup open --file "$G_DEF" >/dev/null
gopen 40 100
gpaste "$G_ID"; gkey '\r'; guntil gvalue app_id "$G_ID"; gkey '\r'
guntil gshows "Open the command"
gkey '\r'
guntil gshows "type YES"
sleep 1.5; gkey '\r'; sleep 1
check_eq "Enter alone starts nothing" "" "$(cat "$G_TMP/did")"
for k in Y E S; do gkey "$k"; done
gkey '\r'
guntil gshows "Done (exit code 0)"
check_eq "the word starts it" changed "$(cat "$G_TMP/did")"
sleep 1.2; gclear; gkey '\r'; guntil gstep 2 "done"
# opened again, and the pane is closed there
sleep 1; gkey '\033[A'; gclear; gkey '\r'
guntil gshows "type YES"
c_gone() { ! kill -0 "$R_PID" 2>/dev/null; }
R_PID="$(gj .pid)"
ghup
gclose
guntil P_IS stopped
guntil c_gone
check_absent "it never started: nothing to warn of" "in part" "$(gx setup result --id example-chat)"
check_eq "a closed pane: the set-up stopped, and nothing ran again" "stopped changed" "$(gj .state) $(cat "$G_TMP/did")"
# closed while the command runs: it comes to its end, and the next opening knows how
touch "$G_TMP/slow"
gx setup open --file "$G_DEF" >/dev/null
gopen 40 100
check "the next opening is at the step, and says that nothing ran" "You did not start the command. Nothing ran." "$(gtext)"
gkey '\033[A'; gclear; gkey '\r'
guntil gshows "type YES"
sleep 1.5; for k in Y E S; do gkey "$k"; done
gkey '\r'
guntil c_state running
R_PID="$(gj .pid)"
ghup
gclose
guntil P_IS stopped
guntil c_gone
check "closed while it runs: the chat learns the end" "The pane was closed. The command of step 2 ended: done, exit code 0" "$(gx setup result --id example-chat)"
gx setup open --file "$G_DEF" >/dev/null
gopen 40 100
check "and the next opening has it" "The command ended well (exit code 0)" "$(gtext)"
gkey '\003'
gclose
# a program that is gone in the middle, as after a restart of the computer
jq -c '. + {run: 2}' "$G_DIR/result.json" >"$G_TMP/r" && cp "$G_TMP/r" "$G_DIR/result.json"
gset '. + {state: "running", pid: 999999, ident: "x"}'
gx setup sweep
check "no end on record: the chat learns it" "The command of step 2 has no end on record. It can have run in part" "$(gx setup result --id example-chat)"
gx setup open --file "$G_DEF" >/dev/null
gopen 40 100
check "and the next opening tells the user" "It can have run in part" "$(gtext)"
gkey '\003'
gclose
# another command in that place: the old end is not its own
jq -c '. + {run: 2}' "$G_DIR/result.json" >"$G_TMP/r" && cp "$G_TMP/r" "$G_DIR/result.json"
c_def "cmd: echo other, does: Something else"
gx setup open --file "$G_DEF" >/dev/null
check_eq "another command: nothing of the old one" "" "$(gj .how)"
gx setup close --id example-chat --yes >/dev/null
fi
exec 7>&- 2>/dev/null
rm -rf "${G_TMP:?}"
