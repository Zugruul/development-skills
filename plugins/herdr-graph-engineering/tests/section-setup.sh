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
check_rc "check: a step with a command is refused" 1 $?
check "check: it names the plain way" "terminal" "$out"
{ echo "env_file: $G_REPO/tracked.env"; cat "$G_DEF"; } >"$G_TMP/work/bad.yaml"
out="$(gx setup check --file "$G_TMP/work/bad.yaml")"
check "check: an env file that Git does not ignore, with its line" "line 1: the env file cannot be used. Git does not ignore this file" "$out"
{ echo "values_file: $G_REPO/values.json"; cat "$G_DEF"; } >"$G_TMP/work/bad.yaml"
check "check: values in a repository" "in a repository" "$(gx setup check --file "$G_TMP/work/bad.yaml")"
check_eq "check: it ran no check of the definition" "" "$(cat "$G_TMP/check.args" 2>/dev/null)"

# the example of the reference page is a good definition, with an env file at a place that is there
sed -n '/^```yaml$/,/^```$/p' "$PLUGIN/references/guided-setup.md" | sed "/^\`\`\`/d; s|^env_file:.*|env_file: $G_REPO/.env.production|" >"$G_TMP/work/page.yaml"
awk '/^steps:/ { print; print "  - {name: Application, why: x, do: [{text: x}], field: {id: app_id, label: ID, secret: false, env: EXAMPLE_APP_ID}}"; next } { print }' "$G_TMP/work/page.yaml" >"$G_TMP/work/page2.yaml"
check "check: the example of the reference page" "GOOD: example-chat, 2 steps" "$(gx setup check --file "$G_TMP/work/page2.yaml")"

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
check "a tab gets the focus at the end" "tab focus w1:t" "$(cat "$G_TMP/calls.log")"
gstub '.pane_split = "ok"'

echo "== guided set-up: the focus comes only when its program runs =="
: >"$G_TMP/calls.log"
ran() { grep -q "pane run" "$G_TMP/calls.log"; }
# the program of the pane starts 1 s after its text was typed; until then no focus
(guntil ran; sleep 1; grep -c "pane focus" "$G_TMP/calls.log" >"$G_TMP/early"; gset '. + {state: "running", pid: 999999, ident: "x"}') &
t=$SECONDS
G_CLAIM=5 gx setup open --file "$G_DEF" >/dev/null
wait $!
check "the split has no focus" "--no-focus" "$(grep 'pane split' "$G_TMP/calls.log")"
check_eq "no focus while the shell of the pane still reads keys" 0 "$(cat "$G_TMP/early")"
check "then the focus" "pane focus --pane w1:p1 --direction down" "$(cat "$G_TMP/calls.log")"
check_eq "the focus comes as soon as it runs" yes "$([ $((SECONDS - t)) -lt 5 ] && echo yes)"
gx setup close --id example-chat --yes >/dev/null
gx session afk on >/dev/null
before="$(grep -c 'pane split' "$G_TMP/calls.log")"
out="$(gx setup open --file "$G_DEF")"
check "AFK: held" "HELD example-chat: AFK is on" "$out"
check_eq "AFK: no pane" "$before" "$(grep -c 'pane split' "$G_TMP/calls.log")"
check "AFK: an item under NEEDS YOU" "Your turn: Example Chat set-up" "$(gx session show --session graph --json | jq -c .needs)"
gx session afk off >/dev/null
gx setup open --file "$G_DEF" >/dev/null
check_eq "AFK: the item goes when it opens" 0 "$(gx session show --session graph --json | jq '.needs // [] | length')"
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
