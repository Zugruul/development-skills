#!/usr/bin/env bash
# section-terminals.sh -- sourced by run-tests.sh; do not run standalone.
# Prepared terminals (scripts/terminal.sh): the entry, its tab, its NEEDS YOU item, what is refused, the
# masked result, a restage, a close, a lost terminal and the lane hooks. The program in the tab is in
# section-terminalsrun.sh, what the rest of the engine does with a terminal in section-terminalslife.sh.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

P_TMP="$(mktemp -d)"
P_REPO="$P_TMP/repo"
git init -q -b main "$P_REPO" && git -C "$P_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
data_rules_none "$P_TMP/config"
P_FILE="$P_TMP/state/herdr-graph/terminals.json"
px() { local s="$1"; shift; (cd "$P_REPO" && env -u HERDR_PANE_ID -u HERDR_PLUGIN_ID -u HERDR_TAB_ID -u HERDR_GRAPH_LANE_AGENT PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" HERDR_ENV=1 HERDR_WORKSPACE_ID=w1 NO_COLOR=1 \
    HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_CLOCK="${P_CLOCK:-1000000}" XDG_STATE_HOME="$P_TMP/state" XDG_CONFIG_HOME="$P_TMP/config" bash "${P_PLUG:-$PLUGIN}/scripts/$s.sh" "$@" 2>&1); }
pt() { px terminal "$@"; }
pf() { jq -r "$1" "$P_FILE" 2>/dev/null; }                                # a value of terminals.json
pset() { jq -c "$1" "$P_FILE" >"$P_FILE.t" && mv "$P_FILE.t" "$P_FILE"; } # a fixture: the state the program in the tab writes
pcalls() { cat "$P_TMP/calls.log"; }
pneeds() { px session show --session graph --json | jq -c '.needs'; }
printf '%s' '{"agents": {"o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working"}}}' >"$P_TMP/state.json"
px session set --key pane --value w1:p1 >/dev/null
px session set --key orchestrator --value graph >/dev/null

echo "== terminals: add prepares a tab, and never takes the focus =="
: >"$P_TMP/calls.log"
out="$(pt add --title "Restart the resolver" --why "The name cache is stale" --cwd "$P_REPO" --cmd "sudo systemctl restart resolver")"; rc=$?
check_rc "add: exit 0" 0 "$rc"
check "add names the terminal" "PREPARED 1" "$out"
check_eq "it waits for the user" "waiting" "$(pf '.terminals[0].state')"
check_eq "the entry holds the command as given" "sudo systemctl restart resolver" "$(pf '.terminals[0].cmd')"
check_eq "it is for this session" "graph" "$(pf '.terminals[0].session')"
check "a tab of its own" "tab create --workspace w1" "$(pcalls)"
check "the tab opens with --no-focus" "--no-focus" "$(pcalls | grep '^tab create')"
check "the program replaces the shell of the tab" "exec bash" "$(pcalls | grep '^pane run')"
check "and it gets the number only" "terminal.sh exec --id 1" "$(pcalls | grep '^pane run')"
check_absent "the command itself is never typed" "systemctl" "$(pcalls | grep '^pane')"
check_eq "one text is typed, at the preparation" 1 "$(pcalls | grep -c '^pane run')"
check_eq "nothing switches the focus, splits, types a key or prompts an agent" "" "$(pcalls | grep -E '^(tab focus|pane focus|agent (focus|prompt|send)|workspace focus|pane split|pane send)')"
check "a notification tells the user" "notification show" "$(pcalls)"
check_eq "one NEEDS YOU item, marked with the terminal and its pane" '[1,"w1:p12"]' "$(pneeds | jq -c '[.[0].terminal, .[0].pane]')"
check "the item says why" "The name cache is stale" "$(pneeds)"
check "the item says what starts it" "Enter" "$(pneeds)"
check_eq "the file is the user's only" "600" "$(stat -c %a "$P_FILE" 2>/dev/null || stat -f %Lp "$P_FILE")"
check "list shows it" "1  waiting  Restart the resolver" "$(pt list)"
check_eq "list --json gives the entries" "waiting" "$(pt list --json | jq -r '.terminals[0].state')"

echo "== terminals: what add refuses =="
pref() { # name, wanted text, wanted code, add options...
    local n="$1" w="$2" c="$3" o r
    shift 3
    o="$(pt add "$@")"; r=$?
    check "$n" "$w" "$o"
    check_rc "$n: exit $c" "$c" "$r"
}
pref "no reason" "--why" 2 --title T --cwd "$P_REPO" --cmd "sudo true"
pref "no command" "--cmd" 2 --title T --why W --cwd "$P_REPO"
pref "a folder that is not there" "no such folder" 2 --title T --why W --cwd "$P_TMP/none" --cmd "sudo true"
pref "a credential in the command" "SECRET" 2 --title T --why W --cwd "$P_REPO" --cmd "login --token=abcdef0123456789"
pref "a credential in the reason" "SECRET" 2 --title T --why "the password: hunter2" --cwd "$P_REPO" --cmd "sudo true"
pref "a watched file that is not there" "no such file" 2 --title T --why W --cwd "$P_REPO" --cmd "sudo true" --watch "$P_TMP/none"
pref "a lane that is not there" "NO LANE" 6 --title T --why W --cwd "$P_REPO" --cmd "sudo true" --repo "$P_REPO" --lane nope
check_absent "a credential is not said again" "abcdef0123456789" "$(pt add --title T --why W --cwd "$P_REPO" --cmd "login --token=abcdef0123456789")"
check "a lane agent does not prepare one itself" "LANE AGENT" "$(cd "$P_REPO" && HERDR_GRAPH_LANE_AGENT=1 XDG_STATE_HOME="$P_TMP/state" XDG_CONFIG_HOME="$P_TMP/config" bash "$PLUGIN/scripts/terminal.sh" add --title T --why W --cwd "$P_REPO" --cmd "sudo true" 2>&1)"
check_eq "nothing refused left an entry" 1 "$(pf '.terminals | length')"
# the data rules look at the command as at any shell command of an agent: a copy of the plugin whose
# guard refuses, and keeps what it was asked
mkdir -p "$P_TMP/plug" && cp -R "$PLUGIN/scripts" "$P_TMP/plug/scripts" && cp -R "$PLUGIN/.claude-plugin" "$P_TMP/plug/.claude-plugin"
cat >"$P_TMP/plug/scripts/data-rules.sh" <<'STUB'
#!/usr/bin/env bash
cat >"$HERDR_STUB_DIR/guard.json"
echo "DENIED by data rules: test" >&2
exit 2
STUB
out="$(P_PLUG="$P_TMP/plug" pt add --title T --why W --cwd "$P_REPO" --cmd "sudo cat /srv/x")"; rc=$?
check "the data rules can refuse the command" "DENIED by data rules" "$out"
check_rc "the data rules: exit 2" 2 "$rc"
check_eq "they see the command" '["Bash","sudo cat /srv/x"]' "$(jq -c '[.tool_name, .tool_input.command]' "$P_TMP/guard.json")"
check_eq "and no entry is left" 1 "$(pf '.terminals | length')"

echo "== terminals: control characters are cleaned =="
out="$(pt add --title "$(printf 'A\033[31mred\007')" --why "$(printf 'one\ntwo')" --cwd "$P_REPO" --cmd "$(printf 'sudo true\033]0;x\007\n# more')")"
check_eq "no control character is stored" "none" "$(jq -r '.terminals[1] | [.title, .why, .cmd] | if any(.[]; test("[[:cntrl:]]")) then "some" else "none" end' "$P_FILE")"
check "a command that was changed is shown as it will run" "COMMAND sudo true" "$out"
pt close --id 2 >/dev/null

echo "== terminals: set replaces the command, with no key sent =="
: >"$P_TMP/calls.log"
pset '.terminals[0].pid = '"$$"
out="$(pt set --id 1 --cmd "sudo systemctl reload resolver")"
check "set says so" "STAGED 1" "$out"
check_eq "the new command" "sudo systemctl reload resolver" "$(pf '.terminals[0].cmd')"
check_eq "a new revision, so the screen draws again" 2 "$(pf '.terminals[0].rev')"
check_eq "nothing is typed into the tab" "" "$(pcalls | grep -E '^(pane run|pane send|tab create)')"
check "a credential is refused here too" "SECRET" "$(pt set --id 1 --cmd "x --token=abcdef0123456789")"
pset '.terminals[0].state = "running"'
out="$(pt set --id 1 --cmd "sudo true")"; rc=$?
check_rc "not while it runs" 6 "$rc"
check "no such terminal" "NO TERMINAL" "$(pt set --id 99 --cmd "sudo true")"

echo "== terminals: the result, masked =="
pset '.terminals[0] += {state: "failed", exit: 3}'
jq -c '.panes["w1:p12"].lines = ["restarting", "api_key=abcdef0123456789", "failed"]' "$P_TMP/state.json" >"$P_TMP/s" && mv "$P_TMP/s" "$P_TMP/state.json"
out="$(pt result --id 1)"
check "the state and the exit code" "TERMINAL 1 failed exit 3" "$out"
check "it says to report back to the user" "REPORT it to the user" "$out"
check "the last lines" "restarting" "$out"
check_absent "a secret in the output is masked" "abcdef0123456789" "$out"
check_absent "--no-output leaves the lines out" "restarting" "$(pt result --id 1 --no-output)"
check_absent "the output is never stored" "restarting" "$(cat "$P_FILE")"
check "wait gives an ended one at once" "FAILED 1 exit 3" "$(pt wait --id 1 --timeout 1)"

echo "== terminals: restage waits for Enter again =="
: >"$P_TMP/calls.log"
check "the same command again" "STAGED 1" "$(pt restage --id 1)"
check_eq "it waits for the user" "waiting" "$(pf '.terminals[0].state')"
check_eq "with no old exit code" "null" "$(pf '.terminals[0].exit')"
check_eq "its program still runs, so no second tab" "" "$(pcalls | grep '^tab create')"
check_eq "one item under NEEDS YOU" 1 "$(pneeds | jq length)"
out="$(pt wait --id 1 --timeout 1)"; rc=$?
check "wait ends at its limit" "TIMEOUT 1" "$out"
check_rc "wait: exit 3 at the limit" 3 "$rc"
pset '.terminals[0] += {state: "failed", exit: 1, pid: 0, ident: ""}'
: >"$P_TMP/calls.log"
pt restage --id 1 >/dev/null
check "a tab that is gone: a new one, with no focus" "--no-focus" "$(pcalls | grep '^tab create')"
pset '.terminals[0] += {state: "declined"}'
out="$(pt restage --id 1)"; rc=$?
check "a declined command is not asked again" "DECLINED" "$out"
check_rc "declined: exit 6" 6 "$rc"
check "nor with set" "DECLINED" "$(pt set --id 1 --cmd "sudo systemctl reload resolver")"
check "nor with add" "DECLINED" "$(pt add --title T --why W --cwd "$P_REPO" --cmd "sudo systemctl reload resolver")"

echo "== terminals: close =="
pset '.terminals[0] += {state: "running", pid: '"$$"'}'
out="$(pt close --id 1)"; rc=$?
check "a running one asks first" "NOT CLOSED" "$out"
check_rc "a running one: exit 6" 6 "$rc"
check_eq "it is still there" running "$(pf '.terminals[0].state')"
check "on the user's word it closes" "CLOSED 1" "$(pt close --id 1 --yes)"
check_eq "the entry is gone" 0 "$(pf '.terminals | length')"
check "its tab is closed" "tab close" "$(pcalls)"
check_eq "and its item" 0 "$(pneeds | jq length)"
pt add --title T --why W --cwd "$P_REPO" --cmd "sudo true" >/dev/null
check_eq "a number is never used again" 3 "$(pf '.terminals[0].id')"

echo "== terminals: a program that is gone is lost =="
P_CLOCK=1000030 pt check >/dev/null
check_eq "a tab that starts has its time" waiting "$(pf '.terminals[0].state')"
P_CLOCK=1000200 pt check >/dev/null
check_eq "it never started: lost" lost "$(pf '.terminals[0].state')"
check_eq "lost: no NEEDS YOU item" 0 "$(pneeds | jq length)"
check "lost: the orchestrator has an event" "session/- terminal-lost 3" "$(px notify list --session graph)"
P_CLOCK=1000300 pt check >/dev/null
check_eq "lost: one notification, also after the next check" 1 "$(pcalls | grep -c '^notification show Terminal lost: ')"
pset '.terminals[0] += {state: "running", pid: 2, ident: "another process"}'
pt check >/dev/null
check_eq "running, and its process is another one: lost" lost "$(pf '.terminals[0].state')"
check "result says to look at the effect first" "check its effect" "$(pt result --id 3)"
pt close --id 3 >/dev/null
check "closed: its event is handled" "acknowledged" "$(px notify list --session graph)"

echo "== terminals: the lane of a terminal =="
px lane new --repo "$P_REPO" --lane fix --pattern solo --idea x --gate true --owner graph --workspace w5 >/dev/null
px lane node --repo "$P_REPO" --lane fix --node impl --status running --agent claude-fix-impl >/dev/null
: >"$P_TMP/calls.log"
pt add --title "Install it" --why W --cwd "$P_REPO" --cmd "sudo make install" --repo "$P_REPO" --lane fix --node impl >/dev/null
check "the tab opens in the lane's workspace" "tab create --workspace w5" "$(pcalls)"
check_eq "it knows the agent that asked" claude-fix-impl "$(pf '.terminals[0].agent')"
check_eq "the lane owns the tab" owned "$(px lane show --repo "$P_REPO" --lane fix --json | jq -r '[.owned[] | select(.kind == "tab")][0].status')"
px lane rename --repo "$P_REPO" --lane fix --to fixed >/dev/null
check_eq "a renamed lane keeps its terminal" fixed "$(pf '.terminals[0].lane')"
pt close --id 4 >/dev/null
check_eq "closed: the lane's tab entry is released" released "$(px lane show --repo "$P_REPO" --lane fixed --json | jq -r '[.owned[] | select(.kind == "tab")][0].status')"

echo "== terminals: a result that nobody handled outlives its lane =="
pt add --title "Tune it" --why W --cwd "$P_REPO" --cmd "sudo true" --repo "$P_REPO" --lane fixed --node impl >/dev/null
P_CLOCK=1000500 pt check >/dev/null
pt lane-closed --repo "$P_REPO" --lane fixed >/dev/null
check_eq "the row keeps its final state, with no tab" "lost//" "$(pf '.terminals[] | select(.title == "Tune it") | "\(.state)/\(.pane)/\(.tab)"')"
check "its event still waits" "fixed/- terminal-lost 5" "$(px notify list --session graph)"
px notify ack --session graph --lane fixed --reason terminal-lost --note handled >/dev/null
pt lane-closed --repo "$P_REPO" --lane fixed >/dev/null
check_eq "handled: it leaves with its lane" 0 "$(pf '[.terminals[] | select(.title == "Tune it")] | length')"

echo "== terminals: the file matches the view contract =="
check_eq "terminals.json has the type of the contract" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def terminalsFile -f "$PLUGIN/tests/view-schema.jq" "$P_FILE" 2>&1)"

echo "== terminals: a file that cannot be read is never written over =="
printf 'not json' >"$P_FILE"
out="$(pt add --title T --why W --cwd "$P_REPO" --cmd "sudo true")"; rc=$?
check "it says so" "cannot be read" "$out"
check_rc "a file that cannot be read: exit 1" 1 "$rc"
check_eq "and leaves the file" "not json" "$(cat "$P_FILE")"

stop_loops "$P_TMP" 2>/dev/null || true
rm -rf "${P_TMP:?}"
