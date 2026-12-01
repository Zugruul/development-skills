#!/usr/bin/env bash
# section-looprestart.sh -- sourced by run-tests.sh; do not run standalone.
# The engine's timer (engine.sh loop) restarts on new code: self-update.sh leaves loop.restart after
# a change, and the running loop then starts the newest installed copy of the plugin beside its own
# (or its own folder, for a checkout that was updated in place) and ends. loop.code names the
# scripts folder the loop runs from (loop.pid holds only the pid).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== looprestart: the loop restarts on the new code =="

LR_TMP="$(cd "$(mktemp -d)" && pwd -P)"
LR_REPO="$LR_TMP/repo"
git init -q -b main "$LR_REPO" && git -C "$LR_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
# two installed versions of the plugin, side by side, as a client's plugin cache keeps them
LR_OLD="$LR_TMP/cache/herdr-graph-engineering/0.1.0" LR_NEW="$LR_TMP/cache/herdr-graph-engineering/0.2.0"
for d in "$LR_OLD" "$LR_NEW"; do
    mkdir -p "$d"
    cp -R "$PLUGIN/scripts" "$PLUGIN/patterns" "$PLUGIN/roles" "$PLUGIN/references" "$PLUGIN/.claude-plugin" "$d/"
done
jq '.version = "0.1.0"' "$PLUGIN/.claude-plugin/plugin.json" >"$LR_OLD/.claude-plugin/plugin.json"
jq '.version = "0.2.0"' "$PLUGIN/.claude-plugin/plugin.json" >"$LR_NEW/.claude-plugin/plugin.json"
LR_PID="$XDG_STATE_HOME/herdr-graph/loop.pid" LR_CODE="$XDG_STATE_HOME/herdr-graph/loop.code"
printf '{}' >"$LR_TMP/state.json"
lrloop() { (cd "$LR_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$LR_TMP" \
    HERDR_GRAPH_TICK_EVERY=600 GRAPH_GH=/nonexistent bash "$1/scripts/engine.sh" loop --ensure >/dev/null 2>&1); }
lrwait() { # text: wait up to 15 s for loop.code to name it
    for _ in $(seq 1 150); do grep -qF -- "$1" "$LR_CODE" 2>/dev/null && return 0; sleep 0.1; done
    return 1
}

lrloop "$LR_OLD"
lrwait "$LR_OLD/scripts"
check "loop.code names the folder the loop runs from" "$LR_OLD/scripts" "$(cat "$LR_CODE" 2>/dev/null)"
old_pid="$(cat "$LR_PID" 2>/dev/null)"
: >"$XDG_STATE_HOME/herdr-graph/loop.restart"
lrwait "$LR_NEW/scripts"
check "after a restart request the newest installed copy runs the loop" "$LR_NEW/scripts" "$(cat "$LR_CODE" 2>/dev/null)"
sleep 0.5
check "the old loop has ended" "gone" "$(kill -0 "${old_pid:-0}" 2>/dev/null && echo alive || echo gone)"
check "the request is taken" "absent" "$([ -e "$XDG_STATE_HOME/herdr-graph/loop.restart" ] && echo present || echo absent)"
new_pid="$(cat "$LR_PID" 2>/dev/null)"
check "the new loop is alive" "alive" "$(kill -0 "${new_pid:-0}" 2>/dev/null && echo alive || echo gone)"
check "--ensure sees the new loop running" "LOOP RUNNING $new_pid" "$(cd "$LR_REPO" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$LR_TMP" bash "$LR_NEW/scripts/engine.sh" loop --ensure 2>&1)"
{ [ -z "$new_pid" ] || { kill "$new_pid"; pkill -P "$new_pid"; }; sleep 0.2; } >/dev/null 2>&1

echo "== looprestart: a test run's loop ends once the run's scratch folder is gone =="
LR_RUN="$LR_TMP/run" LR_ST="$LR_TMP/run/state"
mkdir -p "$LR_ST"
(cd "$LR_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$LR_TMP" \
    HERDR_GRAPH_TEST_RUN="$LR_RUN" XDG_STATE_HOME="$LR_ST" HERDR_GRAPH_TICK_EVERY=600 GRAPH_GH=/nonexistent bash "$LR_NEW/scripts/engine.sh" loop --ensure >/dev/null 2>&1)
for _ in $(seq 1 150); do [ -s "$LR_ST/herdr-graph/loop.pid" ] && break; sleep 0.1; done
gone_pid="$(cat "$LR_ST/herdr-graph/loop.pid" 2>/dev/null)"
check "the test run's loop runs" "alive" "$(kill -0 "${gone_pid:-0}" 2>/dev/null && echo alive || echo gone)"
rm -rf "${LR_RUN:?}"
for _ in $(seq 1 100); do kill -0 "${gone_pid:-0}" 2>/dev/null || break; sleep 0.1; done
check "its scratch folder removed: the loop ends within its 5 s step" "gone" "$(kill -0 "${gone_pid:-0}" 2>/dev/null && echo alive || echo gone)"
{ [ -z "$gone_pid" ] || kill "$gone_pid"; } >/dev/null 2>&1
echo "== looprestart: the suite stops its loops on a signal too =="
for sig in "'exit 130' INT" "'exit 143' TERM" "'exit 129' HUP"; do
    check "run-tests.sh exits through its EXIT trap on $sig" "trap $sig" "$(cat "$HERE/run-tests.sh")"
done

rm -rf "${LR_TMP:?}"
unset -f lrloop lrwait
