#!/usr/bin/env bash
# section-steprun.sh -- sourced by run-tests.sh; do not run standalone.
# Running step nodes (references/steps.md): step.sh's conditions, the user step's window and the
# snapshot preset; the engine starts a command step through gate.sh in the gate pane, a wait step
# that step.sh tick finishes when its until holds (or fails past its timeout), a user step that opens
# its window and asks the user once (done or not done; never answered for them), checks each step's
# check for its run, and retries a failed step along its retry edge by itself.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

R_TMP="$(mktemp -d)"
R_REPO="$R_TMP/repo"
git init -q -b main "$R_REPO" && git -C "$R_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
R_DIR="$R_REPO/.git/herdr-graph"
R_WORK="$R_TMP/work" && mkdir -p "$R_WORK"
R_OPENED="$R_TMP/opened.txt"
# shellcheck disable=SC2016  # the opener stub reads its own $1
printf '#!/bin/sh\nprintf "%%s\\n" "$1" >>"%s"\n' "$R_OPENED" >"$R_TMP/opener" && chmod +x "$R_TMP/opener"
rs() { local s="$1"; shift; (cd "$R_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$R_TMP/config" XDG_STATE_HOME="$R_TMP/state" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$R_TMP" HERDR_GRAPH_OPENER="$R_TMP/opener" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
rsq() { local s="$1"; shift; (cd "$R_REPO" && env -u HERDR_PANE_ID HERDR_GRAPH_IN_TICK=1 XDG_CONFIG_HOME="$R_TMP/config" XDG_STATE_HOME="$R_TMP/state" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$R_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
rl() { yq -r "$2" "$R_DIR/$1.yaml"; }
rwait() { # lane yq-expression: up to 10 s for it to print true
    local i=0
    while [ "$i" -lt 50 ] && [ "$(rl "$1" "$2")" != true ]; do sleep 0.2; i=$((i + 1)); done
}
rpat() { printf 'when: "A step run test."\ninputs: [idea]\noptional: [target]\nnodes:\n%s\ndone:\n  - report\n' "$2" >"$R_TMP/$1.yaml"; printf '%s' "$R_TMP/$1.yaml"; }
rlane() { # lane pattern-file: a lane on the work folder, its checkout owned (no tick of its own: the test ticks)
    rsq lane new --repo "$R_REPO" --lane "$1" --pattern-file "$2" --idea "step $1" --input "target=$R_WORK" >/dev/null
    (cd "$R_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$R_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$R_REPO" >/dev/null)
}
# each tick of the test is a --wait tick: a tick that does not wait folds into a tick that is still
# running (src/tickgate.sh), and the check would read the lane before that tick has served it
printf '{"pane_exec":true}' >"$R_TMP/state.json"

echo "== step run: conditions =="
cond() { bash "$PLUGIN/scripts/step.sh" cond --dir "$R_WORK" --json "$1" 2>&1; }
printf 'hello' >"$R_WORK/a.bin"
check "a file that exists" "MET file a.bin" "$(cond '{"file": "a.bin"}')"
check_rc "exit 0 when met" 0 "$(cond '{"file": "a.bin"}' >/dev/null; echo $?)"
check "a missing file" "NOT MET file b.bin does not exist" "$(cond '{"file": "b.bin"}')"
check_rc "exit 1 when not met" 1 "$(bash "$PLUGIN/scripts/step.sh" cond --dir "$R_WORK" --json '{"file": "b.bin"}' >/dev/null 2>&1; echo $?)"
check "a file smaller than size_min" "NOT MET file a.bin has 5 bytes, less than 6" "$(cond '{"file": "a.bin", "size_min": 6}')"
sha="$(printf 'hello' | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)"
# the condition in a variable first: bash 3.2 brace-expands "{a, b}" in a "$( )" that is a command's argument
r_c="{\"file\": \"a.bin\", \"sha256\": \"$sha\"}"
check "a file with its sha256" "MET file a.bin" "$(cond "$r_c")"
check "a file with another sha256" "NOT MET file a.bin has another sha256" "$(cond '{"file": "a.bin", "sha256": "0000000000000000000000000000000000000000000000000000000000000000"}')"
mkdir -p "$R_WORK/config" && printf '{"trellis": "installing", "a": {"b": 2}}' >"$R_WORK/config/c.json"
check "a json key not equal yet" "NOT MET config/c.json: trellis is installing, not ready" "$(cond '{"json": "config/c.json", "key": "trellis", "equals": "ready"}')"
check "a nested json key" "MET config/c.json: a.b is 2" "$(cond '{"json": "config/c.json", "key": "a.b", "equals": 2}')"
check "a command that exits 0" "MET command exits 0" "$(cond '{"cmd": "test -f a.bin"}')"
check "a command that fails" "NOT MET command fails" "$(cond '{"cmd": "false"}')"
sleep 30 & spid=$!
check "a running process" "NOT MET process $spid runs" "$(cond "{\"process_gone\": $spid}")"
kill "$spid" 2>/dev/null; wait "$spid" 2>/dev/null
check "a process that ended" "MET process $spid is gone" "$(cond "{\"process_gone\": $spid}")"
check "a port nothing listens on" "NOT MET port 127.0.0.1:1 does not answer" "$(cond '{"port": 1}')"
# a process name longer than the 15 characters the kernel keeps (comm): it still counts as running.
# On Linux a script with a #! line gets its comm from its own file name, so no copy of a binary is
# needed: a multicall coreutils (uutils, as on Ubuntu 26.04) exits at once under an unknown name,
# with argv[0] set to sleep too. Elsewhere (macOS) a copy of a binary: macOS kills a copy of an Apple
# (platform) binary such as sleep at its start (137), so the copy is of the first tool that runs from
# there, sleep or yq (a Homebrew one), each kept running 30 s.
if [ "$(uname -s)" = Linux ]; then
    printf '#!/bin/sh\nwhile :; do sleep 1; done\n' >"$R_TMP/a-very-long-downloader-name"
    chmod +x "$R_TMP/a-very-long-downloader-name"
    "$R_TMP/a-very-long-downloader-name" & lpid=$!
else
    for r_t in sleep yq jq; do
        rm -f "${R_TMP:?}/a-very-long-downloader-name"  # a new file: macOS keeps the code signature of one written over
        cp "$(command -v "$r_t")" "$R_TMP/a-very-long-downloader-name" 2>/dev/null || continue
        ( "$R_TMP/a-very-long-downloader-name" </dev/null >/dev/null 2>&1 ) 2>/dev/null
        [ $? -lt 126 ] && break
    done
    if [ "$r_t" = sleep ]; then "$R_TMP/a-very-long-downloader-name" 30 & lpid=$!
    else "$R_TMP/a-very-long-downloader-name" . < <(sleep 30) >/dev/null 2>&1 & lpid=$!; fi
fi
sleep 1
check "a running process with a name longer than 15 characters" "NOT MET process a-very-long-downloader-name runs" "$(cond '{"process_gone": "a-very-long-downloader-name"}')"
kill "$lpid" 2>/dev/null; wait "$lpid" 2>/dev/null
check "and gone once it ended" "MET process a-very-long-downloader-name is gone" "$(cond '{"process_gone": "a-very-long-downloader-name"}')"
# a condition has a time limit (HERDR_GRAPH_COND_TIMEOUT): a slow one is not met, it never holds the tick
t0=$SECONDS
out="$(HERDR_GRAPH_COND_TIMEOUT=1 bash "$PLUGIN/scripts/step.sh" cond --dir "$R_WORK" --json '{"cmd": "sleep 30"}' 2>&1)"
check "a slow command condition is not met" "NOT MET command took more than 1 s: sleep 30" "$out"
check "it ends at the limit, not with the command" "yes" "$([ $((SECONDS - t0)) -lt 10 ] && echo yes || echo "no: $((SECONDS - t0)) s")"

echo "== step run: the user step's window and the snapshot preset =="
check "open says what it opened" "OPENED https://example.org/licence" "$(HERDR_GRAPH_OPENER="$R_TMP/opener" bash "$PLUGIN/scripts/step.sh" open --what https://example.org/licence 2>&1)"
bash "$PLUGIN/scripts/wait.sh" --timeout 10 --file "$R_OPENED" --contains licence >/dev/null 2>&1
check "the opener got the URL" "https://example.org/licence" "$(cat "$R_OPENED" 2>/dev/null)"
rlane snap "$(rpat snap '  before:
    preset: snapshot-before
    paths: [models]')"
mkdir -p "$R_WORK/models" && printf 'one' >"$R_WORK/models/keep.txt" && printf 'two' >"$R_WORK/models/gone.txt" && printf 'x' >"$R_WORK/models/edit.txt"
out="$(cd "$R_WORK" && GRAPH_REPO="$R_REPO" GRAPH_LANE=snap bash "$PLUGIN/scripts/step.sh" snapshot before -- models 2>&1)"
check "before hashes the files under the paths" "SNAPSHOT before: 3 files under models" "$out"
rm "$R_WORK/models/gone.txt"; printf 'new' >"$R_WORK/models/new.txt"; printf 'y' >"$R_WORK/models/edit.txt"
out="$(cd "$R_WORK" && GRAPH_REPO="$R_REPO" GRAPH_LANE=snap bash "$PLUGIN/scripts/step.sh" snapshot after -- models 2>&1)"
check "after counts the changes" "SNAPSHOT after: 1 added, 1 removed, 1 changed" "$out"
check "and names each one" "ADDED models/new.txt|REMOVED models/gone.txt|CHANGED models/edit.txt" "$(grep -E '^(ADDED|REMOVED|CHANGED)' <<<"$out" | tr '\n' '|' | sed 's/|$//')"
check "the change list is a report of the lane" "- models/edit.txt" "$(cat "$R_DIR/reports/snap-snapshot.md" 2>/dev/null)"

echo "== step run: a command step runs through gate.sh in the gate pane, then its check =="
rlane cmd "$(rpat cmd '  make:
    run: command
    cmd: "printf done >made.txt"
    check: { file: made.txt }
  after:
    run: wait
    until: { file: made.txt }
    needs: [make]')"
out="$(rs engine tick --wait --repo "$R_REPO" --lane cmd --no-gh 2>&1)"
check "the engine starts the command step" "DID cmd step make started (command)" "$out"
check "in the gate tab it opened" "tab create --workspace w-cmd" "$(cat "$R_TMP/calls.log")"
rwait cmd '.nodes.make.status == "done"'
check "gate.sh recorded its pass" "done pass" "$(rl cmd '.nodes.make.status + " " + .nodes.make.result')"
# gate.sh records through lane.sh, which runs a tick itself: that tick may check and go on first
check "it ran in the target folder" "done" "$(cat "$R_WORK/made.txt" 2>/dev/null)"
rs engine tick --wait --repo "$R_REPO" --lane cmd --no-gh >/dev/null 2>&1
rs engine tick --wait --repo "$R_REPO" --lane cmd --no-gh >/dev/null 2>&1
check "the tick checks it for its run" "pass file made.txt yes" "$(rl cmd '.nodes.make | .check.result + " " + .check.text + " " + (.check.run == .run | tostring | sub("true"; "yes"))')"
check "the next step started once the check passed" "make check pass: file made.txt" "$(rl cmd '.history | join("\n")')"
check "a wait whose until holds is done" "done pass" "$(rl cmd '.nodes.after.status + " " + .nodes.after.result')"
check "with what met it" "wait met: file made.txt" "$(rl cmd '.history | join("\n")')"

echo "== step run: a failed check fails the step, and its retry edge runs without the orchestrator =="
rm -f "$R_WORK/never.txt"
rlane chk "$(rpat chk '  make:
    run: command
    cmd: "true"
    check: { file: never.txt }
    retry: { to: make, max: 1 }')"
rs engine tick --wait --repo "$R_REPO" --lane chk --no-gh >/dev/null 2>&1
rwait chk '.nodes.make.retries == 1'
for _ in 1 2 3; do rs engine tick --wait --repo "$R_REPO" --lane chk --no-gh >/dev/null 2>&1; done
hist="$(rl chk '.history | join("\n")')"
check "the check fails" "make check fail: file never.txt does not exist" "$hist"
check "the engine retried the step itself, once (its max)" "1" "$(rl chk '.nodes.make.retries')"
rs engine tick --wait --repo "$R_REPO" --lane chk --no-gh >/dev/null 2>&1
check "at its max the user is asked" "retry-limit make" "$(rl chk '(.questions // [])[0] | .kind + " " + .node')"

echo "== step run: a wait step past its timeout fails =="
rlane wto "$(rpat wto '  slow:
    run: wait
    until: { file: never.txt }
    timeout: 4')"
rs engine tick --wait --repo "$R_REPO" --lane wto --no-gh >/dev/null 2>&1
check "it runs" "running" "$(rl wto '.nodes.slow.status')"
sleep 5
out="$(rs engine tick --wait --repo "$R_REPO" --lane wto --no-gh 2>&1)"
check "past its timeout it failed" "slow failed fail" "$(rl wto '.history | join("\n")')"
check "with why" "wait timed out after 4s: file never.txt does not exist" "$(rl wto '.history | join("\n")')"
check "with no retry edge the user is asked" "ask slow" "$out$(rs engine tick --wait --repo "$R_REPO" --lane wto --no-gh 2>&1)"

echo "== step run: a user step opens its window and waits for the user's word =="
: >"$R_OPENED"
rlane usr "$(rpat usr '  accept:
    run: user
    open: "https://example.org/accept"
    ask: "Accept the licence in the page that opened."')"
out="$(rs engine tick --wait --repo "$R_REPO" --lane usr --no-gh 2>&1)"
check "the engine starts it and opens the page" "DID usr step accept started (user): opened https://example.org/accept" "$out"
bash "$PLUGIN/scripts/wait.sh" --timeout 10 --file "$R_OPENED" --contains accept >/dev/null 2>&1
check "the page opened" "https://example.org/accept" "$(cat "$R_OPENED")"
q="$(rs lane show --repo "$R_REPO" --lane usr --json | jq -c '[.questions[] | select(.node == "accept")] | last')"
check "one question to the user, with its text" "Accept the licence in the page that opened." "$(jq -r '.text' <<<"$q")"
check "with done and not done" '["done","not done"]' "$(jq -c '.options' <<<"$q")"
out="$(rs engine tick --wait --repo "$R_REPO" --lane usr --no-gh 2>&1)"
check_absent "the engine never answers it" "step accept done" "$out"
check "it stays open" "null" "$(rs lane show --repo "$R_REPO" --lane usr --json | jq -r '[.questions[] | select(.node == "accept")] | last | .answer')"
rsq lane answer --repo "$R_REPO" --lane usr --id "$(jq -r '.id' <<<"$q")" --text "done" >/dev/null 2>&1
out="$(rs engine tick --wait --repo "$R_REPO" --lane usr --no-gh 2>&1)"
check "the user's done finishes it" "DID usr step accept done: the user said done" "$out"
check "the step is done with pass" "done pass" "$(rl usr '.nodes.accept.status + " " + .nodes.accept.result')"

echo "== step run: a command step's timeout holds with no timeout command (stock macOS) =="
rlane ctm "$(rpat ctm '  slow:
    run: command
    cmd: "sleep 30"
    timeout: 1')"
R_NOTO="$R_TMP/notimeout" && mkdir -p "$R_NOTO"
for pd in /usr/local/bin /usr/bin /bin "$(dirname "$(command -v jq)")" "$(dirname "$(command -v yq)")" "$(dirname "$(command -v git)")"; do
    for f in "$pd"/*; do
        b="${f##*/}"
        [ "$b" != timeout ] && [ -x "$f" ] && [ ! -e "$R_NOTO/$b" ] && ln -s "$f" "$R_NOTO/$b" 2>/dev/null
    done
done
check "the test PATH has no timeout" "none" "$(PATH="$R_NOTO" command -v timeout || echo none)"
t0=$SECONDS
out="$(cd "$R_REPO" && env PATH="$R_NOTO" XDG_CONFIG_HOME="$R_TMP/config" XDG_STATE_HOME="$R_TMP/state" bash "$PLUGIN/scripts/step.sh" run --repo "$R_REPO" --lane ctm --node slow 2>&1; echo "EXIT=$?")"
check "past its timeout the step stops" "STEP slow: timed out after 1 s" "$out"
check "with exit 124" "EXIT=124" "$out"
check "within a few seconds" "yes" "$([ $((SECONDS - t0)) -lt 10 ] && echo yes || echo "no: $((SECONDS - t0)) s")"

echo "== step run: a slow until condition never holds the tick; the wait step's timeout fails it =="
rlane wcl "$(rpat wcl '  hang:
    run: wait
    until: { cmd: "sleep 30" }
    timeout: 1')"
HERDR_GRAPH_COND_TIMEOUT=2 rs engine tick --wait --repo "$R_REPO" --lane wcl --no-gh >/dev/null 2>&1
sleep 2
t0=$SECONDS
HERDR_GRAPH_COND_TIMEOUT=2 rs engine tick --wait --repo "$R_REPO" --lane wcl --no-gh >/dev/null 2>&1
check "the tick ends near the condition limit" "yes" "$([ $((SECONDS - t0)) -lt 20 ] && echo yes || echo "no: $((SECONDS - t0)) s")"
check "the wait step failed on its timeout" "hang failed fail" "$(rl wcl '.history | join("\n")')"
check "with why" "command took more than 2 s" "$(rl wcl '.history | join("\n")')"

echo "== step run: a running command step is watched like a gate =="
rlane lost "$(rpat lost '  dl:
    run: command
    cmd: "true"')"
rsq lane node --repo "$R_REPO" --lane lost --node dl --status running >/dev/null 2>&1
sleep 0 & dpid=$!; wait "$dpid" 2>/dev/null
mkdir -p "$R_DIR/gates/lost"
jq -cn --argjson p "$dpid" --argjson s "$(date +%s)" '{pid: $p, started: $s, log: ""}' >"$R_DIR/gates/lost/dl.json"
rs engine tick --wait --repo "$R_REPO" --no-gh >/dev/null 2>&1
check "a command step whose runner died is gate-lost" "gate-lost" "$(jq -r '[.[] | select(.lane == "lost") | .nodes[] | select(.node == "dl") | .drift.kind // "none"] | first' "$R_DIR/view.json")"

echo "== step run: the view and the status show each step's name and run mode =="
rs engine tick --wait --repo "$R_REPO" --no-gh >/dev/null 2>&1
vn="$(jq -c '[.[] | select(.lane == "cmd") | .nodes[] | {node, mode, role}]' "$R_DIR/view.json")"
check "view.json gives a command step its mode" '{"node":"make","mode":"command","role":"step command"}' "$vn"
check "and a wait step" '{"node":"after","mode":"wait","role":"step wait"}' "$vn"
check "status shows the step name and its mode" "make (command)" "$(rs status --repo "$R_REPO" 2>&1)"

rm -rf "${R_TMP:?}"
