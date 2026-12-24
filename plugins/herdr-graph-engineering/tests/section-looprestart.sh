#!/usr/bin/env bash
# section-looprestart.sh -- sourced by run-tests.sh; do not run standalone.
# The engine's timer (engine.sh loop) restarts on new code: self-update.sh leaves loop.restart after
# a change, and the running loop then starts the newest installed copy of the plugin beside its own
# (or its own folder, for a checkout that was updated in place) and ends. loop.code names the
# scripts folder the loop runs from (loop.pid holds only the pid). An older copy's engine.sh or
# report.sh runs the newest installed copy at once.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== looprestart: the loop restarts on the new code =="

LR_TMP="$(cd "$(mktemp -d)" && pwd -P)"
LR_REPO="$LR_TMP/repo"
git init -q -b main "$LR_REPO" && git -C "$LR_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
# installed versions of the plugin, side by side, as a client's plugin cache keeps them: 0.1.0 first,
# 0.2.0 only once the loop runs (a self-update installs it)
LR_OLD="$LR_TMP/cache/herdr-graph-engineering/0.1.0" LR_NEW="$LR_TMP/cache/herdr-graph-engineering/0.2.0"
lrcopy() { # dir version
    mkdir -p "$1"
    cp -R "$PLUGIN/scripts" "$PLUGIN/patterns" "$PLUGIN/roles" "$PLUGIN/references" "$PLUGIN/.claude-plugin" "$1/"
    jq --arg v "$2" '.version = $v' "$PLUGIN/.claude-plugin/plugin.json" >"$1/.claude-plugin/plugin.json"
}
lrcopy "$LR_OLD" 0.1.0
LR_PID="$XDG_STATE_HOME/herdr-graph/loop.pid" LR_CODE="$XDG_STATE_HOME/herdr-graph/loop.code"
printf '{}' >"$LR_TMP/state.json"
lrloop() { (cd "$LR_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$LR_TMP" \
    HERDR_GRAPH_TICK_EVERY=600 GRAPH_GH=/nonexistent bash "$1/scripts/engine.sh" loop --ensure >/dev/null 2>&1); }
lrwait() { # text: wait for loop.code to name it (bounded: 60 s, ends at once when it does)
    local end=$((SECONDS + 60))
    while [ "$SECONDS" -lt "$end" ]; do grep -qF -- "$1" "$LR_CODE" 2>/dev/null && return 0; sleep 0.1; done
    return 1
}
lrgone() { # pid: wait for it to end (bounded: 60 s)
    local end=$((SECONDS + 60))
    while kill -0 "${1:-0}" 2>/dev/null && [ "$SECONDS" -lt "$end" ]; do sleep 0.1; done
}

lrloop "$LR_OLD"
lrwait "$LR_OLD/scripts"
check "loop.code names the folder the loop runs from" "$LR_OLD/scripts" "$(cat "$LR_CODE" 2>/dev/null)"
old_pid="$(cat "$LR_PID" 2>/dev/null)"
lrcopy "$LR_NEW" 0.2.0
: >"$XDG_STATE_HOME/herdr-graph/loop.restart"
lrwait "$LR_NEW/scripts"
check "after a restart request the newest installed copy runs the loop" "$LR_NEW/scripts" "$(cat "$LR_CODE" 2>/dev/null)"
lrgone "$old_pid"
check "the old loop has ended" "gone" "$(kill -0 "${old_pid:-0}" 2>/dev/null && echo alive || echo gone)"
check "the request is taken" "absent" "$([ -e "$XDG_STATE_HOME/herdr-graph/loop.restart" ] && echo present || echo absent)"
new_pid="$(cat "$LR_PID" 2>/dev/null)"
check "the new loop is alive" "alive" "$(kill -0 "${new_pid:-0}" 2>/dev/null && echo alive || echo gone)"
check "--ensure sees the new loop running" "LOOP RUNNING $new_pid" "$(cd "$LR_REPO" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$LR_TMP" bash "$LR_NEW/scripts/engine.sh" loop --ensure 2>&1)"
{ [ -z "$new_pid" ] || kill9_tree "$new_pid"; sleep 0.2; } >/dev/null 2>&1

echo "== looprestart: an older copy's engine.sh runs the newest installed copy at once =="
rm -f "$LR_PID" "$LR_CODE"
lrloop "$LR_OLD"
lrwait "$LR_NEW/scripts"
check "the loop started from 0.1.0 runs from 0.2.0" "$LR_NEW/scripts" "$(cat "$LR_CODE" 2>/dev/null)"
new_pid="$(cat "$LR_PID" 2>/dev/null)"
{ [ -z "$new_pid" ] || kill9_tree "$new_pid"; sleep 0.2; } >/dev/null 2>&1
check "an agent's report.sh of an older copy runs the newest one" "$LR_NEW/scripts/report.sh" "$(cd "$LR_REPO" && bash -x "$LR_OLD/scripts/report.sh" --lane x --node y --result pass 2>&1 | grep -m1 'exec bash')"

echo "== looprestart: versions compare without sort -V =="
check_absent "no script uses sort -V (old macOS sort lacks it)" "sort -V" "$(grep -rn 'sort -V' "$PLUGIN/scripts" 2>/dev/null)"
vg() { ( # shellcheck source=/dev/null
    . "$PLUGIN/scripts/src/common.sh" && version_gt "$1" "$2" && echo newer || echo "not newer") 2>/dev/null; }
check "0.10.0 is newer than 0.9.0" "newer" "$(vg 0.10.0 0.9.0)"
check "0.60.0 is newer than 0.59.1" "newer" "$(vg 0.60.0 0.59.1)"
check "1.0.0 is newer than 0.99.9" "newer" "$(vg 1.0.0 0.99.9)"
check "0.9.0 is not newer than 0.10.0" "not newer" "$(vg 0.9.0 0.10.0)"
check "0.2.0 is not newer than itself" "not newer" "$(vg 0.2.0 0.2.0)"
check "0.2.1 is newer than 0.2" "newer" "$(vg 0.2.1 0.2)"
unset -f vg

echo "== looprestart: a test run's loop ends once the run's scratch folder is gone =="
LR_RUN="$LR_TMP/run" LR_ST="$LR_TMP/run/state"
mkdir -p "$LR_ST"
(cd "$LR_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$LR_TMP" \
    HERDR_GRAPH_TEST_RUN="$LR_RUN" XDG_STATE_HOME="$LR_ST" HERDR_GRAPH_TICK_EVERY=600 GRAPH_GH=/nonexistent bash "$LR_NEW/scripts/engine.sh" loop --ensure >/dev/null 2>&1)
# bounded waits on the condition, never a fixed count of short sleeps: on a loaded CI machine a tick
# of the loop takes longer than its 5 s step, and the loop looks again only after that tick
LR_END=$((SECONDS + 60))
while [ ! -s "$LR_ST/herdr-graph/loop.pid" ] && [ "$SECONDS" -lt "$LR_END" ]; do sleep 0.1; done
gone_pid="$(cat "$LR_ST/herdr-graph/loop.pid" 2>/dev/null)"
# its mark in the scratch folder comes after its pid file: a folder removed and made again before that would look
# whole to the loop
while [ ! -e "$LR_RUN/.engine-loop.$gone_pid" ] && [ "$SECONDS" -lt "$LR_END" ]; do sleep 0.1; done
check "the test run's loop runs" "alive" "$(kill -0 "${gone_pid:-0}" 2>/dev/null && echo alive || echo gone)"
rm -rf "${LR_RUN:?}"
# a tick of the loop that runs at that moment writes its state folder again (mkdir -p): the folder
# exists again, but the loop's own mark in it is gone, so the loop still ends (Addition 1)
mkdir -p "$LR_ST/herdr-graph"
LR_END=$((SECONDS + 60))
while kill -0 "${gone_pid:-0}" 2>/dev/null && [ "$SECONDS" -lt "$LR_END" ]; do sleep 0.2; done
check "its scratch folder removed: the loop ends after its current step (at most 60 s)" "gone" "$(kill -0 "${gone_pid:-0}" 2>/dev/null && echo alive || echo gone)"
{ [ -z "$gone_pid" ] || kill "$gone_pid"; } >/dev/null 2>&1
echo "== looprestart: a test copy's loop refuses the real home (item 27) =="
# HERDR_GRAPH_REAL_HOME stands in for the user's real home (a scratch folder here): the loop must
# refuse before it writes anything there
LR_HOME="$LR_TMP/realhome" && mkdir -p "$LR_HOME"
out="$(cd "$LR_REPO" && env -u XDG_STATE_HOME -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK HOME="$LR_HOME" HERDR_GRAPH_REAL_HOME="$LR_HOME" \
    PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$LR_TMP" HERDR_GRAPH_TEST_RUN="$LR_TMP" HERDR_GRAPH_TICK_EVERY=600 GRAPH_GH=/nonexistent \
    timeout 20 bash "$LR_NEW/scripts/engine.sh" loop 2>&1)"; rc=$?
check_rc "a test run's loop with the real home: refused" 6 "$rc"
check "and says why" "LOOP REFUSED: a test run's engine.sh loop with the real home" "$out"
check "nothing is written in the real home" "empty" "$([ -z "$(find "$LR_HOME" -mindepth 1 2>/dev/null)" ] && echo empty || echo written)"
out="$(cd "$LR_REPO" && env -u XDG_STATE_HOME -u HERDR_GRAPH_TEST_RUN -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK HOME="$LR_HOME" HERDR_GRAPH_REAL_HOME="$LR_HOME" \
    PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$LR_TMP" HERDR_GRAPH_TICK_EVERY=600 GRAPH_GH=/nonexistent \
    bash "$LR_NEW/scripts/engine.sh" loop --ensure 2>&1)"; rc=$?
check_rc "a loop with a stub herdr (HERDR_STUB_DIR) and the real home: refused too" 6 "$rc"

echo "== looprestart: the suite stops its loops on a signal too =="
for sig in "'exit 130' INT" "'exit 143' TERM" "'exit 129' HUP"; do
    check "run-tests.sh exits through its EXIT trap on $sig" "trap $sig" "$(cat "$HERE/run-tests.sh")"
done

stop_loops
rm -rf "${LR_TMP:?}"
unset -f lrloop lrwait lrcopy lrgone
