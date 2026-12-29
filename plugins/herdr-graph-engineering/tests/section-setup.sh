#!/usr/bin/env bash
# section-setup.sh -- sourced by run-tests.sh; do not run standalone.
# setup.sh without its screen: a good and a bad definition, the trial, who may open it, the pane, AFK, the event,
# the settings of the browser, the plain way without Node, and the guard that keeps agents out of the pane.
# shellcheck disable=SC2012,SC2016
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=SCRIPTDIR/_setup.sh
. "$HERE/_setup.sh"

echo "== guided set-up: the definition =="
out="$(gx setup check --file "$G_DEF")"
check_rc "check: a good one" 0 $?
check "check: it names the id and the steps" "GOOD: example-chat, 3 steps" "$out"
sed 's|https://chat.example.test/apps|javascript:x|; s|name: Room|nam: Room|' "$G_DEF" >"$G_TMP/work/bad.yaml"
out="$(gx setup check --file "$G_TMP/work/bad.yaml")"
check_rc "check: a bad one" 1 $?
check "check: the line of the address" "line 8: " "$out"
check "check: the line of the step" "line $(grep -n 'nam: Room' "$G_TMP/work/bad.yaml" | cut -d: -f1): " "$out"
printf 'id: a\nsteps: [\n' >"$G_TMP/work/bad.yaml"
out="$(gx setup check --file "$G_TMP/work/bad.yaml")"
check "check: no YAML at all" "NOT GOOD: the file cannot be read as JSON or YAML" "$out"
{ cat "$G_DEF"; printf '  - name: Install\n    why: A tool is missing.\n    command: sudo apt install example\n'; } >"$G_TMP/work/bad.yaml"
out="$(gx setup check --file "$G_TMP/work/bad.yaml")"
check_rc "check: a command that is only a text is refused" 1 $?
check "check: it says what a command step needs" "\"command\" must be an object" "$out"
{ echo "env_file: $G_REPO/tracked.env"; cat "$G_DEF"; } >"$G_TMP/work/bad.yaml"
out="$(gx setup check --file "$G_TMP/work/bad.yaml")"
check "check: an env file that Git does not ignore, with its line" "line 1: the env file cannot be used. Git does not ignore this file" "$out"
{ echo "values_file: $G_REPO/values.json"; cat "$G_DEF"; } >"$G_TMP/work/bad.yaml"
check "check: values in a repository" "in a repository" "$(gx setup check --file "$G_TMP/work/bad.yaml")"
check_eq "check: it ran no check of the definition" "" "$(cat "$G_TMP/check.args" 2>/dev/null)"

# the example of the reference page is a good definition, with an env file at a place that is there
sed -n '/^```yaml$/,/^```$/p' "$PLUGIN/references/guided-setup.md" | sed "/^\`\`\`/d; s|^env_file:.*|env_file: $G_REPO/.env.production|; s|cwd: /path.*|cwd: $G_REPO|" >"$G_TMP/work/page.yaml"
awk '/^steps:/ { print; print "  - {name: Application, why: x, do: [{text: x}], field: {id: app_id, label: ID, secret: false, env: EXAMPLE_APP_ID}}"; next } { print }' "$G_TMP/work/page.yaml" >"$G_TMP/work/page2.yaml"
check "check: the example of the reference page" "GOOD: example-chat, 3 steps" "$(gx setup check --file "$G_TMP/work/page2.yaml")"

echo "== guided set-up: the trial =="
out="$(gx setup trial --file "$G_DEF" --bad 3:2)"
check_rc "trial: it goes to the end" 0 $?
check "trial: OK" "TRIAL OK 3 steps" "$out"
check "trial: what would open" "WOULD OPEN https://chat.example.test/apps" "$out"
check "trial: the other step" "Go to step 2: Sign-in" "$out"
check_absent "trial: the invented secret does not show" "invented_example" "$out"
check_eq "trial: no browser, no clipboard, no check, no file" "" "$(cat "$G_TMP/opened" "$G_TMP/copied" "$G_TMP/check.args" 2>/dev/null; ls "$G_TMP/state/herdr-graph/setups" 2>/dev/null)"
out="$(gx setup trial --file "$G_DEF" --width 60 --height 20)"
check "trial: narrow and low" "TRIAL OK 3 steps" "$out"
check_eq "trial: no line is wider than the pane" "" "$(printf '%s\n' "$out" | grep -v '^WOULD\|^---' | LC_ALL=C.UTF-8 awk 'length($0) > 60' | head -2)"

echo "== guided set-up: who opens it, and where =="
out="$(G_PANE=w1:p9 gx setup open --file "$G_DEF")"
check_rc "open: not from another pane" 6 $?
out="$(cd "$G_TMP/work" && "${G_ENV[@]}" HERDR_PANE_ID=w1:p1 HERDR_GRAPH_LANE_AGENT=1 bash "$PLUGIN/scripts/setup.sh" open --file "$G_DEF" 2>&1)"
check "open: not by a lane agent" "LANE AGENT" "$out"
out="$(gx setup open --file "$G_DEF")"
check "open: below the chat" "OPENED example-chat below the chat" "$out"
check "open: the split" "pane split --pane w1:p1 --direction down" "$(cat "$G_TMP/calls.log")"
typed="$(jq -c '[.panes[].typed[]?]' "$G_TMP/state.json")"
check "open: only the program is typed" "setup.sh run --id example-chat" "$typed"
check_eq "open: one text" 1 "$(jq length <<<"$typed")"
check_eq "open: the record is for the user alone" "-rw-------" "$(ls -l "$G_DIR/run.json" | cut -c1-10)"
check "open: one at a time" "NOT OPENED" "$(gx setup open --file "$G_DEF")"
out="$(gx setup run --id example-chat </dev/null)"
check_rc "run: not outside its pane" 6 $?

echo "== guided set-up: the pane is the user's =="
P="$(gj .pane)"
guard() { jq -cn --arg c "$1" --arg d "$G_TMP/work" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | gx data-rules guard ${2:+--client "$2"}; }
for c in "herdr pane read $P" "herdr pane send-text $P abc" "herdr pane send-keys '$P' Enter" "bash x/scripts/hx.sh pane run \"$P\" ls" "herdr pane close $P" "echo a; herdr pane send-keys --pane $P Enter" "herdr pane wait-output $P --match x" 'herdr pane read $PANE' "bash x/scripts/setup.sh run --id example-chat" "cat $G_DIR/values.json"; do
    out="$(guard "$c")"
    check_rc "guard: refused: ${c%% --match*}" 2 $?
done
for cl in codex opencode; do
    guard "herdr pane read $P" "$cl" >/dev/null
    check_rc "guard: refused in $cl" 2 $?
done
for c in "herdr pane read w1:p1" "herdr pane list" "bash x/scripts/setup.sh trial --file run.yaml" "bash x/scripts/setup.sh result --id example-chat" "echo $P"; do
    guard "$c" >/dev/null
    check_rc "guard: permitted: $c" 0 $?
done
check_rc "guard: a read tool on the values" 2 "$(jq -cn --arg f "$G_DIR/values.json" '{tool_name: "Read", tool_input: {file_path: $f}}' | gx data-rules guard >/dev/null; echo $?)"
# the order of the words does not count, and each verb that reaches the pane does
T="$(gj .terminal_id)" B="$(gj .tab_id)"
check "open: the record has the tab" "w1:t" "$B"
for c in "herdr pane read --lines 200 $P" "herdr pane read --source recent $P" "herdr pane wait-output --match x $P" "herdr pane wait-output --match 'a b' $P" "herdr pane rename --clear $P" "herdr pane move --new-tab $P" \
    "herdr pane swap --source-pane w1:p1 --target-pane=$P" "herdr terminal session observe $T" "herdr terminal session control --cols 80 $T" "herdr terminal attach --takeover $T" "herdr agent prompt --timeout 500 $P hello" \
    "herdr agent explain --json $P" "herdr tab close $B" "herdr workspace close w1" "herdr worktree remove --force --workspace w1" 'herdr pane read --lines 200 $PANE' 'herdr pane read --lines $N "${PANE}"' "herdr pane read --lines \${N} $P" \
    "herdr pane read --lines \$(tput lines) $P" "herdr pane read --lines 200 "$'\\\n'" $P" 'herdr tab close $TAB' 'herdr terminal session observe $T'; do
    guard "$c" >/dev/null
    check_rc "guard: refused: ${c//$'\n'/ }" 2 $?
done
for c in "herdr pane read --lines 200 w1:p1" 'herdr pane read w1:p1 --lines $N' 'herdr pane read --lines $N w1:p1' 'herdr pane rename w1:p1 $NAME' "herdr pane send-text w1:p1 the pane is $P" "herdr agent prompt --wait w1:p1 look at $P" "herdr tab close w1:t77" "herdr workspace close w7" "herdr worktree remove --workspace w7"; do
    guard "$c" >/dev/null
    check_rc "guard: permitted: $c" 0 $?
done

echo "== guided set-up: no agent reads the values =="
S="$G_TMP/state/herdr-graph"
# gtool TOOL-NAME FOLDER [KEY VALUE]...: the exit code of the guard for that call, made in FOLDER
gtool() { local n="$1" d="$2"; shift 2; jq -cn --arg n "$n" --arg d "$d" '($ARGS.positional | [range(0; length; 2) as $i | {key: .[$i], value: .[$i + 1]}] | from_entries) as $i | {tool_name: $n, tool_input: $i, cwd: $d}' --args "$@" | gx data-rules guard >/dev/null; echo $?; }
for c in "cat $G_DIR/*.json" "cat $G_DIR/*" "cat $G_DIR/v*.json" "cat $G_DIR/{run,values}.json" "grep -r x $S/setups" "ls $G_DIR" "cat $G_DIR/result.json $G_DIR/values.json" "cat $G_DIR/../example-chat/values.json" "cat $S/*/*/*.json" "grep -rn x $S" "rg x $S/" \
    "cd $S && cat setups/example-chat/*" "cd $G_DIR; cat values.json" 'cat "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/setups/example-chat/"*' "cp -r $S /tmp/x" "find $S -type f -exec cat {} +" "cat $G_DIR/./values.json" "cd $S/setups && cat example-chat/values.json"; do
    guard "$c" >/dev/null
    check_rc "guard: refused: ${c//$G_TMP/T}" 2 $?
done
check_eq "guard: a search tool in the folder" "2 2 2" "$(gtool Grep "$G_TMP/work" pattern "x" path "$G_DIR") $(gtool Grep "$G_TMP/work" pattern "x" path "$S/setups") $(gtool grep "$G_TMP/work" pattern "x" path "$S")"
check_eq "guard: a relative path in the folder of the call" 2 "$(gtool Bash "$S" command "cat setups/example-chat/*")"
for c in "cat $G_DIR/result.json" "jq .state $G_DIR/run.json" "cat $G_DIR/definition.json $G_DIR/result.json" "bash x/scripts/setup.sh list" "ls $S" "find $S -name run.json" "grep -rn values.json $G_TMP/work" "cat $G_REPO/setups/*.json"; do
    guard "$c" >/dev/null
    check_rc "guard: permitted: ${c//$G_TMP/T}" 0 $?
done
check_eq "guard: a read tool on the result" 0 "$(gtool Read "$G_TMP/work" file_path "$G_DIR/result.json")"
check_eq "guard: a text that only names the folder is written" 0 "$(gtool Write "$G_TMP/work" file_path "$G_TMP/work/a.md" content "see $G_DIR/values.json")"
# a search or a glob from a folder above the state
A="$G_TMP/state"
for c in "grep -r x $A" "rg x $A" "cat $A/*/setups/*/*.json" "rg x $A/" "cd $A && rg x" "cd $A; grep -rn x ." "rg x $G_TMP" "rg x /" "rg x $G_TMP/sta*" "cat $A/**/values.json" "cat $G_TMP/**/*.json" "tar czf a.tgz $A" "cp -r $A /tmp/x" \
    "find $A -type f -exec cat {} +" "find $A -type f | xargs cat" 'rg x "$XDG_STATE_HOME"' "rg -l x src $A" "cd $G_TMP/work/.. && rg x"; do
    guard "$c" >/dev/null
    check_rc "guard: from above: refused: ${c//$G_TMP/T}" 2 $?
done
check_eq "guard: from above: a search tool" "2 2" "$(gtool Grep "$G_TMP/work" pattern x path "$A") $(gtool Grep "$A" pattern x)"
for c in "rg x" "rg x src" "rg x src | tr / _" "cd $G_TMP && rg x work/src" "cd $A/.. ; cd work && rg x" "grep x $A" "ls $G_TMP/*" "cat **/*.json" "cat $G_TMP/work/**/*.json" "find $G_TMP -name a.json" "cp -r src $G_TMP" "tar xzf a.tgz -C $G_TMP" "git log --oneline"; do
    guard "$c" >/dev/null
    check_rc "guard: from above: permitted: ${c//$G_TMP/T}" 0 $?
done
check_eq "guard: from above: a search tool in a work folder" "0 0" "$(gtool Grep "$G_TMP/work" pattern x) $(gtool Grep "$G_TMP/work" pattern x path src glob "*.ts")"
# another place for the values
mkdir -p "$G_TMP/safe" "$G_TMP/home/keep"
jq -c --arg v "$G_TMP/safe/chat-data" '. + {values_file: $v}' "$G_DIR/definition.json" >"$G_TMP/r" && cp "$G_TMP/r" "$G_DIR/definition.json"
for c in "cat $G_TMP/safe/chat-data" "cat $G_TMP/safe/*" "cat $G_TMP/safe/chat-d?ta" "grep -r x $G_TMP/safe" "cd $G_TMP/safe && cat chat-data" "rg x $G_TMP" "cat $G_TMP/*/chat-data" "head -5 <$G_TMP/safe/chat-data"; do
    guard "$c" >/dev/null
    check_rc "guard: values_file: refused: ${c//$G_TMP/T}" 2 $?
done
check_eq "guard: values_file: a read tool, a search tool" "2 2" "$(gtool Read "$G_TMP/work" file_path "$G_TMP/safe/chat-data") $(gtool Grep "$G_TMP/work" pattern "x" path "$G_TMP/safe")"
for c in "cat $G_TMP/safe/chat-data2" "ls $G_TMP/*" "cat $G_TMP/work/setup.yaml"; do
    guard "$c" >/dev/null
    check_rc "guard: values_file: permitted: ${c//$G_TMP/T}" 0 $?
done
jq -c --arg v "$G_TMP/home/keep/chat" '. + {values_file: $v}' "$G_DIR/definition.json" >"$G_TMP/r" && cp "$G_TMP/r" "$G_DIR/definition.json"
for c in "cat ~/keep/chat" 'cat "$HOME/keep/chat"' 'cat ${HOME}/keep/*'; do
    guard "$c" >/dev/null
    check_rc "guard: values_file: refused: $c" 2 $?
done
jq -c 'del(.values_file)' "$G_DIR/definition.json" >"$G_TMP/r" && cp "$G_TMP/r" "$G_DIR/definition.json"

echo "== guided set-up: the browser and the settings =="
gurl() { printf '%s' "$1" | gx setup open-url --id example-chat; }
out="$(gurl 'file:///etc/passwd')"
check "open-url: only a web address" "it is no web address" "$out"
gx session setting auto-open-files off --session graph >/dev/null
out="$(gurl 'https://chat.example.test/apps')"
check "open-url: the user's setting forbids it" "auto-open-files is off" "$out"
check_eq "open-url: nothing opened" "" "$(cat "$G_TMP/opened" 2>/dev/null)"

echo "== guided set-up: a program that is gone, the event, the close =="
gset '. + {state: "running", pid: 999999, ident: "x"}'
gx setup sweep
check_eq "sweep: lost" lost "$(gj .state)"
ev="$(gx notify list --session graph)"
check "event: setup-stopped with the id" "setup-stopped" "$ev"
check "event: the id" "example-chat" "$ev"
gx setup sweep
check_eq "event: one time" 1 "$(gx notify list --session graph | grep -c setup-stopped)"
herdrread="$(guard "herdr pane read $P"; echo "rc $?")"
check "guard: after the end the pane is a usual one" "rc 0" "$herdrread"
out="$(gx setup open --file "$G_DEF")"
check "open again" "OPENED" "$out"
check_eq "open again: the old event is handled" 0 "$(gx notify list --session graph | grep 'setup-stopped' | grep -vc 'acknowledged')"
out="$(gx setup close --id example-chat)"
check "close: not while the user is in it" "NOT CLOSED" "$out"
out="$(gx setup close --id example-chat --yes)"
check "close: on the user's word" "CLOSED example-chat" "$out"
gstub '.pane_split = "fail"'
check "open: no room, a tab" "in a tab" "$(gx setup open --file "$G_DEF")"
gx setup close --id example-chat --yes >/dev/null
check "a tab opens with no focus" "--no-focus" "$(grep 'tab create' "$G_TMP/calls.log" | tail -1)"
check_absent "nor does the opening move it" " focus " "$(grep -E '^(tab|pane) ' "$G_TMP/calls.log")"
gstub '.pane_split = "ok"'

echo "== guided set-up: the opening moves no focus: a shell still has the pane =="
: >"$G_TMP/calls.log"
gx setup open --file "$G_DEF" >/dev/null
check "the split has no focus" "--no-focus" "$(grep 'pane split' "$G_TMP/calls.log")"
check_absent "and none comes, also when the program does not start" "pane focus" "$(cat "$G_TMP/calls.log")"
gx setup close --id example-chat --yes >/dev/null
gx session afk on >/dev/null
before="$(grep -c 'pane split' "$G_TMP/calls.log")"
out="$(gx setup open --file "$G_DEF")"
check "AFK: held" "HELD example-chat: AFK is on" "$out"
check_eq "AFK: no pane" "$before" "$(grep -c 'pane split' "$G_TMP/calls.log")"
check "AFK: it says where it waits" "It waits under NEEDS YOU" "$out"
gnum() { gx session show --session graph --json | jq -r ".needs[0].id"; }
num="$(gnum)"
gx setup open --file "$G_DEF" >/dev/null
check_eq "AFK: opened again, the item keeps its number" "$num" "$(gnum)"
unset -f gnum
check_eq "AFK: one item, no digest line" "Your turn: Example Chat set-up 0" "$(gx session show --session graph --json | jq -r '[.needs[].title] | join(" | ")') $(gx decide list --session graph --json | jq '[.[] | select(.class == "needs-person")] | length')"
check "AFK: the user pressed [start]: it opens" "OPENED example-chat" "$(gx setup open --file "$G_DEF" --click)"
check_eq "AFK: the item goes when it opens" 0 "$(gx session show --session graph --json | jq '.needs // [] | length')"
gx session afk off >/dev/null
gx setup close --id example-chat --yes >/dev/null

echo "== guided set-up: no Node, or an old one =="
printf '#!/bin/sh\necho v18.0.0\n' >"$G_TMP/bin/node"; chmod +x "$G_TMP/bin/node"
out="$(gx setup open --file "$G_DEF")"
check_rc "old Node: its own exit code" 4 $?
check "old Node: the plain way" "Use the plain way: setup.sh plain" "$out"
out="$(gx setup plain --file "$G_DEF")"
check_rc "plain: without Node" 0 $?
check "plain: a step" "Step 2: Sign-in (The site needs its secret.)" "$out"
check "plain: an address" "the applications: https://chat.example.test/apps" "$out"
check "plain: the value goes in a file, not in the chat" "Put it in your own file, not in the chat: EXAMPLE_APP_SECRET=" "$out"
rm -f "${G_TMP:?}/bin/node"
rm -rf "${G_TMP:?}"
