#!/usr/bin/env bash
# section-terminalsguided.sh -- sourced by run-tests.sh; do not run standalone.
# A command step of a guided set-up (setup.sh): the same program shows and runs it, in the pane of the set-up, with
# the same rules. It has no pane, no item and no event of its own: the set-up has them.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_terminals.sh
. "$HERE/_terminals.sh"
E_SET="$E_TMP/state/herdr-graph/setups/example-chat"
mkdir -p "$E_SET"
# s_run STATE [ROUND]: the record that setup.sh writes; result.json: what its screen writes
s_run() { jq -cn --arg s "$1" --argjson r "${2:-1}" '{v: 1, id: "example-chat", title: "Example Chat set-up", session: "graph", pane: "w1:p60", terminal_id: "term_g", state: $s, round: $r}' >"$E_SET/run.json"; }
s_run running
printf '%s' '{"v":1,"id":"example-chat","title":"Example Chat set-up","state":"running","at":{"step":2,"name":"Install"},"steps":[{"step":1,"name":"Application","state":"done","say":"x"},{"step":2,"name":"Install","state":"open","say":""},{"step":3,"name":"Room","state":"saved","say":""}],"questions":[]}' >"$E_SET/result.json"
sadd() { local n="$1" c="$2"; shift 2; ex terminal add --setup example-chat --step "$n" --title "Install" --why "Only root can install it" --does "One test step runs" --types "your password" --cwd "$E_REPO" --cmd "$c" "$@"; }

echo "== terminals guided: a step of a set-up opens nothing by itself =="
: >"$E_TMP/calls.log"
out="$(sadd 2 "sudo echo hello")"; rc=$?
check_rc "add: exit 0" 0 "$rc"
check "it is ready for the set-up" "READY 1" "$out"
check_eq "no pane, no tab, no focus, no notification" "" "$(ecalls | grep -E '^(pane|tab|agent focus|notification)')"
check_eq "no item: the set-up has its own" '[]' "$(eneeds)"
check_eq "it knows its set-up and its step" '["example-chat",2,1]' "$(jq -c '.terminals[0] | [.setup, .step, .round]' "$E_FILE")"
check_eq "terminals.json has the type of the contract" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def terminalsFile -f "$PLUGIN/tests/view-schema.jq" "$E_FILE" 2>&1)"
sadd 2 "sudo echo second" >/dev/null
check_eq "the same step again takes its place" "2 sudo echo second" "$(ef '.terminals | map("\(.id) \(.cmd)") | join("|")')"

echo "== terminals guided: the same refusals =="
out="$(sadd 3 "login --token=abcdef0123456789")"; rc=$?
check "a credential" "SECRET" "$out"
check_rc "a credential: exit 2" 2 "$rc"
check "another pane" "NOT THE ORCHESTRATOR" "$(E_PANE=w1:p9 sadd 3 "sudo true")"
check "a set-up that is not there" "NO SET-UP" "$(ex terminal add --setup other --step 1 --title T --why W --does D --cwd "$E_REPO" --cmd "sudo true")"
check "a step with no number" "--step" "$(ex terminal add --setup example-chat --title T --why W --does D --cwd "$E_REPO" --cmd "sudo true")"
s_refused() { # the command and its options: only the set-up has this step
    local o r
    o="$(ex terminal "$@")"; r=$?
    check "$1: only the set-up has it" "belongs to the set-up example-chat" "$o"
    check_rc "$1: exit 6" 6 "$r"
}
s_refused close --id 2
s_refused restage --id 2
s_refused set --id 2 --does D --cmd true
s_refused show --id 2 --panel
check_eq "nothing changed" "2 waiting" "$(ef '.terminals | map("\(.id) \(.state)") | join("|")')"

echo "== terminals guided: one place at a time =="
out="$(eadd "Another" "sudo true")"
check "a plain step waits while a set-up is open" "QUEUED 3" "$out"
check "and says for what" "Example Chat set-up" "$out"
s_run "done"
ex terminal check >/dev/null
check_eq "the set-up ended: its steps go" '[3]' "$(jq -c '[.terminals[].id]' "$E_FILE")"
check_eq "and the plain one opens" 1 "$(ecalls | grep -c '^pane split --pane w1:p1')"
ex terminal close --id 3 >/dev/null
s_run running 2

if [ -n "$E_TTY" ]; then
    echo "== terminals guided: it runs in the pane of the set-up =="
    sadd 2 "sudo echo hello; exit 4" >/dev/null
    E_IN=w1:p7 eopen 4
    eclose
    check "in another pane it refuses" "only in its own pane" "$(cat "$E_TMP/scr")"
    : >"$E_TMP/calls.log"; : >"$E_TMP/did"
    E_IN=w1:p60 eopen 4
    check "the title names the step and the set-up" "Install · step 2 of 3 of Example Chat set-up" "$(cat "$E_TMP/scr")"
    check "the index of the set-up stays on the screen" "✓ 1 Application done" "$(cat "$E_TMP/scr")"
    check "the active step has the mark" "▶ 2 Install open" "$(cat "$E_TMP/scr")"
    check "each state has its sign and its word" "• 3 Room saved" "$(cat "$E_TMP/scr")"
    check "q goes back" "q back to the set-up" "$(cat "$E_TMP/scr")"
    check_eq "the guard knows the pane" "w1:p60" "$(ef '.terminals[0].pane')"
    ekey 'q'
    euntil estate 4 declined
    eclose
    check_eq "q runs nothing" "" "$(cat "$E_TMP/did")"
    check_eq "it is no refusal of the command" 0 "$(ef '.declined | length')"
    E_IN=w1:p60 eopen 4
    check_eq "opened again, it waits again" waiting "$(ef '.terminals[0].state')"
    ekeys "text"; sleep 1.2; ekey '\r'; sleep 1.2
    check_eq "a typed text starts nothing here too" "" "$(cat "$E_TMP/did")"
    ekey '\r'
    euntil estate 4 failed
    euntil eshows "Enter go back to the set-up"
    check "a failure: what comes next" "! Failed (exit code 4)" "$(cat "$E_TMP/scr")"
    check_eq "sudo -k before and after" "sudo -k|sudo echo hello|sudo -k" "$(paste -s -d '|' "$E_TMP/did")"
    sleep 1.2
    ekey '\r'
    eclose
    check_eq "the exit code is kept for the set-up" "failed 4 0" "$(ef '.terminals[0] | "\(.state) \(.exit) \(.pid)"')"
    check_eq "no event and no notification of its own" "" "$(ex notify list --session graph | grep terminal-; grep '^notification' "$E_TMP/calls.log")"
    check_eq "the pane of the set-up was not closed" "" "$(grep '^pane close' "$E_TMP/calls.log")"
    s_run stopped 2
    E_IN=w1:p60 eopen 4
    eclose
    check "a set-up that ended starts no step" "NOT RUN" "$(cat "$E_TMP/scr")"
fi

echo "== terminals guided: the script says when a guided set-up is the better way =="
mkdir -p "$E_TMP/plug" && cp -R "$PLUGIN/scripts" "$PLUGIN/.claude-plugin" "$E_TMP/plug/"
[ -f "$E_TMP/plug/scripts/setup.sh" ] || printf '#!/usr/bin/env bash\n' >"$E_TMP/plug/scripts/setup.sh"
printf '#!/bin/sh\necho v22.1.0\n' >"$E_TMP/bin/node" && chmod +x "$E_TMP/bin/node"
s_run stopped 2
p_add() { E_PLUG="$E_TMP/plug" ex terminal add --title T --why W --does D --cwd "$E_REPO" --cmd "sudo true" "$@"; }
out="$(p_add --types "the API token of the shop")"; rc=$?
check "a secret: guided" "USE A GUIDED SET-UP" "$out"
check_rc "a secret: exit 2" 2 "$rc"
check "the program asks for it itself: --plain" "OPENED" "$(p_add --types "the API token of the shop" --plain)"
out="$(p_add --types "your password" --title Second)"
check "a password of the computer is plain" "QUEUED" "$out"
check "two steps: it names the guided set-up" "setup.sh" "$out"
printf '#!/bin/sh\necho v18.0.0\n' >"$E_TMP/bin/node"
out="$(p_add --types "the API token of the shop")"
check "an old Node: the plain way" "QUEUED" "$out"
check "with a clear sentence" "needs Node 20" "$out"

stop_loops "$E_TMP" 2>/dev/null || true
rm -rf "${E_TMP:?}"
