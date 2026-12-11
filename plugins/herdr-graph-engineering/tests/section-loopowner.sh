#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: code that lowait evaluates each round
# section-loopowner.sh -- sourced by run-tests.sh; do not run standalone.
# The engine's timer runs only the newest copy of the plugin it knows (engine.sh loop):
# - a loop whose own copy was removed hands over to another known copy, or ends and frees loop.lock;
# - a loop of an older copy hands over when a newer copy asks (loop --ensure) or ran a tick;
# - a restart request (loop.restart) that names a copy restarts the loop from that copy;
# - a child that exits 127 (its script is missing) makes the loop back off, as 126 does;
# - every loop child (herdr agent list, ghfacts.sh fetch, the tick) runs under a watchdog (no
#   `timeout` on macOS): one that hangs is stopped, with its children, and the loop goes on;
# - loop.log says which copy started and who asked for it.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

LO_TMP="$(cd "$(mktemp -d)" && pwd -P)"
LO_REPO="$LO_TMP/repo"
git init -q -b main "$LO_REPO" && git -C "$LO_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '{}' >"$LO_TMP/state.json"
locopy() { # dir version: a copy of the plugin, as a client installs it
    mkdir -p "$1"
    cp -R "$PLUGIN/scripts" "$PLUGIN/patterns" "$PLUGIN/roles" "$PLUGIN/references" "$PLUGIN/.claude-plugin" "$1/"
    jq --arg v "$2" '.version = $v' "$PLUGIN/.claude-plugin/plugin.json" >"$1/.claude-plugin/plugin.json"
}
# loe RUN STATE SCRIPTS ARGS...: an engine command with its own test-run mark folder and state folder
loe() {
    local run="$1" st="$2" sc="$3"
    shift 3
    (cd "$LO_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="${LO_PATH:-$FIX/stub-herdr}:$PATH" HERDR_STUB_DIR="$LO_TMP" \
        HERDR_GRAPH_TEST_RUN="$run" XDG_STATE_HOME="$st" HERDR_GRAPH_TICK_EVERY=1 HERDR_GRAPH_LOOP_OWNER_EVERY=1 HERDR_GRAPH_LOOP_TICK_LIMIT=60 GRAPH_GH=/nonexistent bash "$sc/engine.sh" "$@" </dev/null 2>&1)
}
lowait() { # seconds command... | seconds 'CODE': until the command (or the code, run again each round) succeeds (bounded)
    local end=$((SECONDS + $1))
    shift
    while [ "$SECONDS" -lt "$end" ]; do
        if [ $# -eq 1 ]; then eval "$1" && return 0; else "$@" && return 0; fi
        sleep 0.2
    done
    return 1
}
lolive() { # state: the live pid of its loop, or nothing
    local p=""
    { read -r p <"$1/herdr-graph/loop.pid"; } 2>/dev/null
    [ -n "$p" ] && kill -0 "$p" 2>/dev/null && echo "$p"
    return 0
}
locode() { cat "$1/herdr-graph/loop.code" 2>/dev/null; }
lokill() { # run: end its loops
    local f
    for f in "$1"/.engine-loop.*; do [ -e "$f" ] && kill "${f##*.}" 2>/dev/null; done
    return 0
}

echo "== loopowner: a loop whose copy was removed frees loop.lock, and a new --ensure starts a loop =="
A="$LO_TMP/a/herdr-graph-engineering"
locopy "$A" 0.1.0
R1="$LO_TMP/run1" S1="$LO_TMP/st1"
mkdir -p "$R1" "$S1"
loe "$R1" "$S1" "$A/scripts" loop --ensure >/dev/null
lowait 30 'test -n "$(lolive "$S1")"'
p1="$(lolive "$S1")"
check "the loop of copy a runs" "$A/scripts" "$(locode "$S1")"
rm -rf "${A:?}"
# the loop removes loop.pid first, then frees loop.lock and writes loop.log: wait for its process
lowait 30 'test -z "$(lolive "$S1")" && ! kill -0 "${p1:-0}" 2>/dev/null'
check "its copy removed: the loop ends" "gone" "$(kill -0 "${p1:-0}" 2>/dev/null && echo alive || echo gone)"
check "and frees loop.lock" "free" "$([ -d "$S1/herdr-graph/loop.lock" ] && echo held || echo free)"
check "and says why in loop.log" "its copy is gone" "$(cat "$S1/herdr-graph/loop.log" 2>/dev/null)"
lo_out="$(loe "$R1" "$S1" "$PLUGIN/scripts" loop --ensure)"
check "a new --ensure starts a loop" "LOOP STARTED" "$lo_out"
# bash 3.2 parses the loop mode's $(case ...) only when it runs it (lint: bash32-scan.sh)
check_absent "and --ensure parses under this bash" "syntax error" "$lo_out"
lowait 30 'test -n "$(lolive "$S1")"'
check "from the copy that asked" "$PLUGIN/scripts" "$(locode "$S1")"
lokill "$R1"

echo "== loopowner: a loop whose copy was removed hands over to another known copy =="
A="$LO_TMP/a/herdr-graph-engineering" B="$LO_TMP/b/herdr-graph-engineering"
locopy "$A" 0.1.0
locopy "$B" 0.1.0
R2="$LO_TMP/run2" S2="$LO_TMP/st2"
mkdir -p "$R2" "$S2"
# copy b ran a tick, so the state folder knows it
HERDR_GRAPH_NO_LOOP_ENSURE=1 loe "$R2" "$S2" "$B/scripts" tick --no-gh >/dev/null
check "a tick records its copy in the state folder" "$B/scripts" "$(cat "$S2/herdr-graph/copies" 2>/dev/null)"
loe "$R2" "$S2" "$A/scripts" loop --ensure >/dev/null
lowait 30 'test "$(locode "$S2")" = "$A/scripts"'
check "the loop of copy a runs (equal versions: no hand-over)" "$A/scripts" "$(locode "$S2")"
rm -rf "${A:?}"
lowait 30 'test "$(locode "$S2")" = "$B/scripts"'
check "copy a removed: the loop runs from copy b" "$B/scripts" "$(locode "$S2")"
lowait 30 'test -n "$(lolive "$S2")"'
check "and one loop is alive" "alive" "$([ -n "$(lolive "$S2")" ] && echo alive || echo gone)"
lokill "$R2"

echo "== loopowner: a newer copy's --ensure makes an older copy's loop hand over =="
O="$LO_TMP/old/herdr-graph-engineering" N="$LO_TMP/new/herdr-graph-engineering"
locopy "$O" 0.1.0
locopy "$N" 0.2.0
R3="$LO_TMP/run3" S3="$LO_TMP/st3"
mkdir -p "$R3" "$S3"
loe "$R3" "$S3" "$O/scripts" loop --ensure >/dev/null
lowait 30 'test "$(locode "$S3")" = "$O/scripts"'
po="$(lolive "$S3")"
out="$(loe "$R3" "$S3" "$N/scripts" loop --ensure)"
check "--ensure of the newer copy sees the old loop" "LOOP RUNNING" "$out"
check "and asks it to hand over" "hand over to $N/scripts" "$out"
lowait 30 'test "$(locode "$S3")" = "$N/scripts"'
check "the loop runs from the newer copy" "$N/scripts" "$(locode "$S3")"
lowait 30 'test "$(kill -0 "${po:-0}" 2>/dev/null && echo alive || echo gone)" = gone'
check "the old loop has ended" "gone" "$(kill -0 "${po:-0}" 2>/dev/null && echo alive || echo gone)"
check "an older copy's --ensure asks for no hand-over" "LOOP RUNNING" "$(loe "$R3" "$S3" "$O/scripts" loop --ensure)"
sleep 3
check "and the newer loop stays" "$N/scripts" "$(locode "$S3")"
lokill "$R3"

echo "== loopowner: a newer copy that only ran a tick takes the loop over =="
R4="$LO_TMP/run4" S4="$LO_TMP/st4"
mkdir -p "$R4" "$S4"
loe "$R4" "$S4" "$O/scripts" loop --ensure >/dev/null
lowait 30 'test "$(locode "$S4")" = "$O/scripts"'
HERDR_GRAPH_NO_LOOP_ENSURE=1 loe "$R4" "$S4" "$N/scripts" tick --no-gh >/dev/null
lowait 30 'test "$(locode "$S4")" = "$N/scripts"'
check "the loop runs from the newer copy within its owner check" "$N/scripts" "$(locode "$S4")"
lokill "$R4"

echo "== loopowner: a restart request that names a copy restarts the loop from that copy (F17) =="
C="$LO_TMP/c/herdr-graph-engineering"
locopy "$C" 0.3.0
R5="$LO_TMP/run5" S5="$LO_TMP/st5"
mkdir -p "$R5" "$S5"
loe "$R5" "$S5" "$O/scripts" loop --ensure >/dev/null
lowait 30 'test "$(locode "$S5")" = "$O/scripts"'
printf '%s\n' "$C/scripts" >"$S5/herdr-graph/loop.restart"
lowait 30 'test "$(locode "$S5")" = "$C/scripts"'
check "loop.restart names copy c: the loop runs from it" "$C/scripts" "$(locode "$S5")"
lokill "$R5"

echo "== loopowner: a copy in a linked worktree (a lane's checkout) is never recorded or chosen =="
# a lane worktree whose branch bumped the version: newer than the installed copy, still never chosen
git -C "$LO_REPO" worktree add -q -b lane "$LO_TMP/wt" 2>/dev/null
W="$LO_TMP/wt/herdr-graph-engineering" I="$LO_TMP/inst/herdr-graph-engineering"
locopy "$W" 0.9.0
locopy "$I" 0.1.0
check "the copy sits in a linked worktree" "gitdir:" "$(cat "$LO_TMP/wt/.git")"
R9="$LO_TMP/run9" S9="$LO_TMP/st9"
mkdir -p "$R9" "$S9"
HERDR_GRAPH_NO_LOOP_ENSURE=1 loe "$R9" "$S9" "$W/scripts" tick --no-gh >/dev/null
check_absent "a tick of the worktree copy records no copy" "$W" "$(cat "$S9/herdr-graph/copies" 2>/dev/null)"
HERDR_GRAPH_NO_LOOP_ENSURE=1 loe "$R9" "$S9" "$I/scripts" tick --no-gh >/dev/null
loe "$R9" "$S9" "$W/scripts" loop --ensure >/dev/null
lowait 30 'test "$(locode "$S9")" = "$I/scripts"'
check "the worktree copy's --ensure starts the loop of the installed copy" "$I/scripts" "$(locode "$S9")"
# the incident: a merge in the lane worktree asked for a restart that names the worktree copy
printf '%s\n' "$W/scripts" >"$S9/herdr-graph/loop.restart"
lowait 30 'test ! -e "$S9/herdr-graph/loop.restart" && test -n "$(lolive "$S9")"'
sleep 2
check "a restart request that names the worktree copy keeps the installed copy" "$I/scripts" "$(locode "$S9")"
check "and a loop is alive" "alive" "$([ -n "$(lolive "$S9")" ] && echo alive || echo gone)"
lokill "$R9"

echo "== loopowner: an engine command by the path of a linked worktree's copy runs the installed copy =="
# the copy the timer runs is known (copies): a tick started by the worktree copy's path (an event scan
# of a lane pane) runs the installed copy's code, never the code of the lane's checkout
lomark() { awk '/^case "\$cmd" in$/ { print "[ -z \"${LO_MARK:-}\" ] || printf \"%s\\n\" \"$HERE\" >>\"$LO_MARK\"" } { print }' "$PLUGIN/scripts/engine.sh" >"$1/scripts/engine.sh"; }
lomark "$W"
lomark "$I"
rm -f "$LO_TMP/mark"
LO_MARK="$LO_TMP/mark" HERDR_GRAPH_NO_LOOP_ENSURE=1 loe "$R9" "$S9" "$W/scripts" tick --repo "$LO_REPO" --no-gh >/dev/null
check "the tick runs the installed copy's code" "$I/scripts" "$(sort -u "$LO_TMP/mark" 2>/dev/null)"
check_absent "and no code of the worktree copy" "$W/scripts" "$(cat "$LO_TMP/mark" 2>/dev/null)"

echo "== loopowner: a loop that runs from a linked worktree hands over at the next --ensure =="
R10="$LO_TMP/run10" S10="$LO_TMP/st10"
mkdir -p "$R10" "$S10"
# no allowed copy known: the worktree copy's own loop runs (an older engine started it so)
loe "$R10" "$S10" "$W/scripts" loop --ensure >/dev/null
lowait 30 'test "$(locode "$S10")" = "$W/scripts"'
pw="$(lolive "$S10")"
check "the loop runs from the worktree copy" "$W/scripts" "$(locode "$S10")"
out="$(loe "$R10" "$S10" "$I/scripts" loop --ensure)"
check "an installed copy's --ensure asks it to hand over (its version is older)" "hand over to $I/scripts" "$out"
lowait 30 'test "$(locode "$S10")" = "$I/scripts"'
check "the loop runs from the installed copy" "$I/scripts" "$(locode "$S10")"
lowait 30 'test "$(kill -0 "${pw:-0}" 2>/dev/null && echo alive || echo gone)" = gone'
check "the worktree copy's loop has ended" "gone" "$(kill -0 "${pw:-0}" 2>/dev/null && echo alive || echo gone)"
lokill "$R10"
git -C "$LO_REPO" worktree remove --force "$LO_TMP/wt" 2>/dev/null

echo "== loopowner: the loop runs only from an installed Herdr copy, never a development checkout (F30) =="
# Herdr's plugin folder (copy_installed) under the test's own XDG_CONFIG_HOME; the dev copy is elsewhere
HI="${XDG_CONFIG_HOME:-$HOME/.config}/herdr/plugins/github-installations/hge-test/1-0/checkout/herdr-graph-engineering"
DV="$LO_TMP/dev/herdr-graph-engineering"
locopy "$HI" 0.5.0
locopy "$DV" 0.5.0
R11="$LO_TMP/run11" S11="$LO_TMP/st11"
mkdir -p "$R11" "$S11"
# the incident: the checkout is first in `copies`, and both copies have the same version
HERDR_GRAPH_NO_LOOP_ENSURE=1 loe "$R11" "$S11" "$DV/scripts" tick --no-gh >/dev/null
HERDR_GRAPH_NO_LOOP_ENSURE=1 loe "$R11" "$S11" "$HI/scripts" tick --no-gh >/dev/null
check "the checkout is the first copy known" "$DV/scripts" "$(head -n 1 "$S11/herdr-graph/copies" 2>/dev/null)"
loe "$R11" "$S11" "$DV/scripts" loop --ensure >/dev/null
lowait 30 'test "$(locode "$S11")" = "$HI/scripts"'
check "same version: the checkout's --ensure starts the loop of the installed copy" "$HI/scripts" "$(locode "$S11")"
# the restart after a merge, from the checkout's copy (self-update.sh): a tie goes to the installed copy
printf '%s\n' "$DV/scripts" >"$S11/herdr-graph/loop.restart"
lowait 30 'test ! -e "$S11/herdr-graph/loop.restart" && test -n "$(lolive "$S11")"'
sleep 2
check "same version: a restart that names the checkout runs the installed copy" "$HI/scripts" "$(locode "$S11")"
# the checkout gets ahead (an edit, a branch with a bump): still the installed copy
locopy "$DV" 0.6.0
HERDR_GRAPH_NO_LOOP_ENSURE=1 loe "$R11" "$S11" "$DV/scripts" tick --no-gh >/dev/null
check "a newer checkout's tick asks no hand-over" "absent" "$([ -e "$S11/herdr-graph/loop.restart" ] && echo present || echo absent)"
check "a newer checkout's --ensure asks no hand-over" "LOOP RUNNING" "$(loe "$R11" "$S11" "$DV/scripts" loop --ensure)"
printf '%s\n' "$DV/scripts" >"$S11/herdr-graph/loop.restart"
lowait 30 'test ! -e "$S11/herdr-graph/loop.restart" && test -n "$(lolive "$S11")"'
sleep 2
check "checkout newer: the loop still runs the installed copy" "$HI/scripts" "$(locode "$S11")"
check "and its loop never started from the checkout" "absent" "$(grep -q "loop started from $DV/scripts" "$S11/herdr-graph/loop.log" 2>/dev/null && echo present || echo absent)"
lokill "$R11"

R12="$LO_TMP/run12" S12="$LO_TMP/st12"
mkdir -p "$R12" "$S12"
# no installed copy known: the checkout's own loop runs and keeps running
loe "$R12" "$S12" "$DV/scripts" loop --ensure >/dev/null
lowait 30 'test "$(locode "$S12")" = "$DV/scripts"'
pd="$(lolive "$S12")"
sleep 3
check "no installed copy: the checkout's loop keeps its own copy" "$DV/scripts" "$(locode "$S12")"
check "and stays alive" "alive" "$(kill -0 "${pd:-0}" 2>/dev/null && echo alive || echo gone)"
# an installed copy (older) becomes known: the checkout's loop hands over at its next owner check
locopy "$HI" 0.4.0
HERDR_GRAPH_NO_LOOP_ENSURE=1 loe "$R12" "$S12" "$HI/scripts" tick --no-gh >/dev/null
lowait 30 'test "$(locode "$S12")" = "$HI/scripts"'
check "a loop of the checkout hands over to the installed copy at its owner check" "$HI/scripts" "$(locode "$S12")"
check "and says why in loop.log" "it runs from a copy Herdr did not install ($DV/scripts); hand over to $HI/scripts" "$(cat "$S12/herdr-graph/loop.log" 2>/dev/null)"
lokill "$R12"
rm -rf "${XDG_CONFIG_HOME:-$HOME/.config}/herdr/plugins/github-installations/hge-test"

echo "== loopowner: a child that exits 127 makes the loop back off =="
D="$LO_TMP/d/herdr-graph-engineering"
locopy "$D" 0.1.0
rm -f "$D/scripts/ghfacts.sh"
R6="$LO_TMP/run6" S6="$LO_TMP/st6"
mkdir -p "$R6" "$S6"
loe "$R6" "$S6" "$D/scripts" loop --ensure >/dev/null
lowait 30 grep -qs "could not start a child" "$S6/herdr-graph/loop.log"
check "a missing ghfacts.sh (exit 127): the loop backs off" "could not start a child" "$(cat "$S6/herdr-graph/loop.log" 2>/dev/null)"
lokill "$R6"

echo "== loopowner: a hanging ghfacts.sh fetch is stopped by the watchdog, and the loop goes on =="
E="$LO_TMP/e/herdr-graph-engineering"
locopy "$E" 0.1.0
printf '#!/usr/bin/env bash\nsleep 300 &\necho $! >"%s/gh-sleep.pid"\nwait\n' "$LO_TMP" >"$E/scripts/ghfacts.sh"
R7="$LO_TMP/run7" S7="$LO_TMP/st7"
mkdir -p "$R7" "$S7"
(export HERDR_GRAPH_LOOP_GH_LIMIT=2; loe "$R7" "$S7" "$E/scripts" loop --ensure >/dev/null)
lowait 40 grep -qs "ghfacts.sh fetch ran past 2 s" "$S7/herdr-graph/loop.log"
check "the loop log names the stopped child" "ghfacts.sh fetch ran past 2 s and was stopped" "$(cat "$S7/herdr-graph/loop.log" 2>/dev/null)"
lowait 10 'test "$(kill -0 "$(cat "$LO_TMP/gh-sleep.pid" 2>/dev/null || echo 0)" 2>/dev/null && echo alive || echo gone)" = gone'
check "and its child process too" "gone" "$(kill -0 "$(cat "$LO_TMP/gh-sleep.pid" 2>/dev/null || echo 0)" 2>/dev/null && echo alive || echo gone)"
check "the loop is still alive" "alive" "$([ -n "$(lolive "$S7")" ] && echo alive || echo gone)"
lokill "$R7"

echo "== loopowner: a hanging herdr agent list is stopped by the watchdog =="
mkdir -p "$LO_TMP/hangbin"
printf '#!/usr/bin/env bash\nif [ "$1 $2" = "agent list" ]; then sleep 300; fi\nexec "%s/stub-herdr/herdr" "$@"\n' "$FIX" >"$LO_TMP/hangbin/herdr"
chmod +x "$LO_TMP/hangbin/herdr"
R8="$LO_TMP/run8" S8="$LO_TMP/st8"
mkdir -p "$R8" "$S8"
(export HERDR_GRAPH_LOOP_HERDR_LIMIT=2 LO_PATH="$LO_TMP/hangbin:$FIX/stub-herdr"; loe "$R8" "$S8" "$PLUGIN/scripts" loop --ensure >/dev/null)
lowait 40 grep -qs "herdr agent list ran past 2 s" "$S8/herdr-graph/loop.log"
check "the loop log names the stopped herdr call" "herdr agent list ran past 2 s and was stopped" "$(cat "$S8/herdr-graph/loop.log" 2>/dev/null)"
lowait 40 'test -z "$(lolive "$S8")"'
check "three stopped calls count as failed: the loop ends" "gone" "$([ -n "$(lolive "$S8")" ] && echo alive || echo gone)"
lokill "$R8"

echo "== loopowner: loop.log says which copy started the loop and who asked =="
check "a start line with the copy and its version" "loop started from $PLUGIN/scripts (version $(jq -r .version "$PLUGIN/.claude-plugin/plugin.json"))" "$(cat "$S1/herdr-graph/loop.log" 2>/dev/null)"
check "and the command that asked for it" "asked by: " "$(cat "$S1/herdr-graph/loop.log" 2>/dev/null)"

echo "== loopowner: run_limit, the portable watchdog (src/proc.sh) =="
# shellcheck source=/dev/null
lorl() { (. "$PLUGIN/scripts/src/proc.sh"; run_limit "$@"); }
t0=$SECONDS
lorl 1 sleep 30; rc=$?
check_rc "a command past its limit: exit 124" 124 "$rc"
check "stopped near the limit" "yes" "$([ $((SECONDS - t0)) -lt 10 ] && echo yes || echo "no: $((SECONDS - t0))s")"
lorl 5 true; rc=$?
check_rc "a command within its limit: its own exit" 0 "$rc"
lorl 5 bash -c 'exit 3'; rc=$?
check_rc "its own exit code" 3 "$rc"
check_absent "no script uses timeout(1) for a loop child (macOS has none)" "timeout " "$(sed -n '/^loop() {/,/^}/p' "$PLUGIN/scripts/engine.sh")"

echo "== loopowner: a hook or feeder started from a checkout copy runs the installed copy =="
# The Claude Code marketplace points at the repository checkout, Herdr runs its installed copy: a
# hook entry (hook.sh, await.sh, resume.sh, data-rules.sh, signal.sh) and what hooks and monitors
# start (notify.sh, drift.sh, feeder.sh) hand over to the copy the loop runs (loop_newest), so one
# plugin version runs. Each copy's script marks its own folder right after the handover and leaves.
LO_CFG="$LO_TMP/cfg"
IN="$LO_CFG/herdr/plugins/github-installations/hge/1-0/herdr-graph-engineering"
P="$LO_TMP/prim/herdr-graph-engineering"
locopy "$IN" 0.1.0
locopy "$P" 0.9.0
lohook() { # copy: mark the copy's folder right after its handover (copy_handover), then leave
    local s
    for s in hook await resume data-rules signal notify drift feeder; do
        awk '{ print } /^copy_handover / { print "[ -z \"${LO_MARK:-}\" ] || { printf \"%s\\n\" \"$HERE\" >>\"$LO_MARK\"; exit 0; }" }' "$PLUGIN/scripts/$s.sh" >"$1/scripts/$s.sh"
    done
}
git -C "$LO_REPO" worktree add -q -b lane2 "$LO_TMP/wt2" 2>/dev/null
W2="$LO_TMP/wt2/herdr-graph-engineering"
locopy "$W2" 0.9.0
lohook "$IN"
lohook "$P"
lohook "$W2"
lomark "$W2"
S11="$LO_TMP/st11"
mkdir -p "$S11/herdr-graph/panes" "$S11/herdr-graph/sessions"
: >"$S11/herdr-graph/panes/w1_p1.lane"
printf 'name: graph\n' >"$S11/herdr-graph/sessions/graph.yaml"
# lorun STATE SCRIPTS NAME ARGS...: one entry script of that copy, as a hook starts it; prints the marks
lorun() {
    local st="$1" sc="$2" s="$3"
    shift 3
    rm -f "$LO_TMP/hmark"
    (cd "$LO_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_USE_LOCAL PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$LO_TMP" \
        XDG_STATE_HOME="$st" XDG_CONFIG_HOME="$LO_CFG" HERDR_PANE_ID=w1:p1 HERDR_PLUGIN_EVENT_JSON='{"event":"pane.agent_status_changed","data":{"pane_id":"w1:p1"}}' \
        HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 ${LO_ENV:+"$LO_ENV"} LO_MARK="$LO_TMP/hmark" bash "$sc/$s.sh" "$@" </dev/null >/dev/null 2>&1)
    sort -u "$LO_TMP/hmark" 2>/dev/null
}
lohooks() { # state scripts: each entry script, one line "name copy-folder"
    local st="$1" sc="$2"
    printf 'hook %s\n' "$(lorun "$st" "$sc" hook stop)"
    printf 'await %s\n' "$(lorun "$st" "$sc" await --hook)"
    printf 'resume %s\n' "$(lorun "$st" "$sc" resume --hook session-start)"
    printf 'data-rules %s\n' "$(lorun "$st" "$sc" data-rules guard)"
    printf 'signal %s\n' "$(lorun "$st" "$sc" signal herdr)"
    printf 'notify %s\n' "$(lorun "$st" "$sc" notify signal)"
    printf 'drift %s\n' "$(lorun "$st" "$sc" drift --quiet)"
    printf 'feeder %s\n' "$(lorun "$st" "$sc" feeder run --monitor m --stream s --repo "$LO_REPO")"
}
lowant() { local s; for s in hook await resume data-rules signal notify drift feeder; do printf '%s %s\n' "$s" "$1"; done; }
# no installed copy known yet: the checkout copy runs as it is (tests and a development machine)
check_eq "no installed copy known: every entry runs the checkout copy" "$(lowant "$P/scripts")" "$(lohooks "$S11" "$P/scripts")"
# the loop of the installed copy recorded it (copies), as engine.sh copies_note does
printf '%s\n' "$IN/scripts" "$P/scripts" >"$S11/herdr-graph/copies"
check_eq "an installed copy known: every entry of the primary checkout runs the installed copy" "$(lowant "$IN/scripts")" "$(lohooks "$S11" "$P/scripts")"
check "and the copy that ran the hook is recorded for the health check" "$IN/scripts" "$(cat "$S11/herdr-graph/hook.code" 2>/dev/null)"
check_eq "every entry of a linked worktree runs the installed copy" "$(lowant "$IN/scripts")" "$(lohooks "$S11" "$W2/scripts")"
check_eq "the installed copy runs as it is" "$(lowant "$IN/scripts")" "$(lohooks "$S11" "$IN/scripts")"
check_eq "HERDR_GRAPH_USE_LOCAL=1 keeps the checkout copy" "$(lowant "$P/scripts")" "$(LO_ENV=HERDR_GRAPH_USE_LOCAL=1 lohooks "$S11" "$P/scripts")"
check "and records it, so the health check warns" "$P/scripts" "$(cat "$S11/herdr-graph/hook.code" 2>/dev/null)"
# the engine's own handover (#931) keeps the local copy too under the escape
rm -f "$LO_TMP/mark"
LO_MARK="$LO_TMP/mark" HERDR_GRAPH_USE_LOCAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 loe "$R9" "$S11" "$W2/scripts" tick --repo "$LO_REPO" --no-gh >/dev/null
check "HERDR_GRAPH_USE_LOCAL=1: an engine command of a linked worktree runs its own copy" "$W2/scripts" "$(sort -u "$LO_TMP/mark" 2>/dev/null)"
rm -f "$LO_TMP/mark"
LO_MARK="$LO_TMP/mark" HERDR_GRAPH_NO_LOOP_ENSURE=1 loe "$R9" "$S11" "$W2/scripts" tick --repo "$LO_REPO" --no-gh >/dev/null
check_absent "and without it, another copy runs the command" "$W2/scripts" "$(cat "$LO_TMP/mark" 2>/dev/null)"
git -C "$LO_REPO" worktree remove --force "$LO_TMP/wt2" 2>/dev/null
unset -f lohook lorun lohooks lowant

echo "== loopowner: two installed copies of the same version: the later commit wins everywhere (F87) =="
# An update that keeps the version: the loop, the hooks and live-scripts must all name the newer
# copy. Herdr's folder numbers are not in install order, so the newer copy has the lower number.
TB="$LO_CFG/herdr/plugins/github-installations/tie"
TOLD="$TB/300-0/checkout/herdr-graph-engineering" TNEW="$TB/200-0/checkout/herdr-graph-engineering"
lotie() { # dir version commit-time: an installed copy in a git checkout committed at that time
    locopy "$1" "$2"
    git init -q "${1%/*}" && git -C "${1%/*}" add -A &&
        GIT_COMMITTER_DATE="@$3 +0000" GIT_AUTHOR_DATE="@$3 +0000" git -C "${1%/*}" -c user.name=t -c user.email=t@t commit -q -m c
}
lotie "$TOLD" 0.3.0 1700000000
lotie "$TNEW" 0.3.0 1700001000
TST="$LO_TMP/tiest"
mkdir -p "$TST/herdr-graph"
printf '%s\n' "$TOLD/scripts" "$TNEW/scripts" >"$TST/herdr-graph/copies"
# lopick COPY HELPER: which copy a helper of that copy names (newest_scripts, loop_newest, live_scripts)
lopick() {
    HERE="$1/scripts" XDG_CONFIG_HOME="$LO_CFG" XDG_STATE_HOME="$TST" LT="$LO_TMP/tielane" bash -c '. "$HERE/src/common.sh"; . "$HERE/src/copies.sh"
        case "$0" in live_scripts) rm -f "$LT/live-scripts"; mkdir -p "$LT"; ln -s "$HERE" "$LT/live-scripts"; readlink "$(live_scripts "$LT")" ;; *) "$0" ;; esac' "$2" 2>/dev/null
}
for h in newest_scripts loop_newest live_scripts; do
    check "same version, $h of the older copy: the later commit" "$TNEW/scripts" "$(lopick "$TOLD" "$h")"
    check "same version, $h of the newer copy: itself" "$TNEW/scripts" "$(lopick "$TNEW" "$h")"
done
# a higher version beats a later commit
jq '.version = "0.3.1"' "$TOLD/.claude-plugin/plugin.json" >"$LO_TMP/pj" && cat "$LO_TMP/pj" >"$TOLD/.claude-plugin/plugin.json"
for h in newest_scripts loop_newest live_scripts; do
    check "higher version, $h of the newer commit: the higher version" "$TOLD/scripts" "$(lopick "$TNEW" "$h")"
done
rm -rf "${TB:?}"
unset -f lotie lopick

for r in "$LO_TMP"/run*; do lokill "$r"; done
# every loop this section started, by its path, until none is left (run-tests.sh: LEFTOVER)
stop_loops
rm -rf "${LO_TMP:?}"
unset -f locopy loe lowait lolive locode lokill lorl
