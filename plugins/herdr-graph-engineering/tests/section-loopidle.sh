#!/usr/bin/env bash
# section-loopidle.sh -- sourced by run-tests.sh; do not run standalone.
# The engine's timer (engine.sh loop) ends after 30 min with no open lane. An open lane counts by its
# lane file too, not only by view.json: a view.json written as [] made the loop end every 34-44 min
# with lanes open (F25). Every end of the loop writes one line in loop.log with its reason and parent.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== loopidle: an open lane file keeps the loop alive when view.json is empty =="

LI_TMP="$(cd "$(mktemp -d)" && pwd -P)"
LI_REPO="$LI_TMP/repo" LI_ST="$XDG_STATE_HOME/herdr-graph"
git init -q -b main "$LI_REPO" && git -C "$LI_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
LI_DIR="$LI_REPO/.git/herdr-graph"
mkdir -p "$LI_DIR"
printf '{}' >"$LI_TMP/state.json"
# HERDR_GRAPH_TICK_EVERY=1800: one idle tick is 30 min, so a loop that sees no open lane ends right
# after its first tick. HERDR_GRAPH_LOOP_TICK_LIMIT=1 stops that tick before it can write view.json.
lirun() { (cd "$LI_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$LI_TMP" \
    HERDR_GRAPH_TICK_EVERY=1800 HERDR_GRAPH_LOOP_TICK_LIMIT=1 HERDR_GRAPH_LOOP_GH_LIMIT=1 GRAPH_GH=/nonexistent \
    bash "$PLUGIN/scripts/engine.sh" loop </dev/null >/dev/null 2>&1 &); }
liwait() { # file [text]: wait for it (bounded: 60 s)
    local end=$((SECONDS + 60))
    while [ "$SECONDS" -lt "$end" ]; do
        if [ -f "$1" ] && { [ -z "${2:-}" ] || grep -qF -- "$2" "$1"; }; then return 0; fi
        sleep 0.1
    done
    return 1
}
ligone() { # pid seconds: wait for it to end (bounded)
    local end=$((SECONDS + $2))
    while kill -0 "${1:-0}" 2>/dev/null && [ "$SECONDS" -lt "$end" ]; do sleep 0.1; done
}

printf 'lane: li-open\nrepo: %s\nstate: open\n' "$LI_REPO" >"$LI_DIR/li-open.yaml"
printf '[]\n' >"$LI_DIR/view.json"
rm -f "$LI_ST/loop.tick-at" "$LI_ST/loop.log"
rm -f "$LI_ST/loop.pid"
lirun
liwait "$LI_ST/loop.pid"
li_pid="$(cat "$LI_ST/loop.pid" 2>/dev/null)"
liwait "$LI_ST/loop.tick-at"
ligone "$li_pid" 5
check "view.json is [] but a lane file is open: the loop is alive after its idle tick" "alive" "$([ -n "$li_pid" ] && kill -0 "$li_pid" 2>/dev/null && echo alive || echo gone)"
{ [ -z "$li_pid" ] || kill "$li_pid"; } >/dev/null 2>&1
liwait "$LI_ST/loop.log" "ends: signal TERM"
check "a TERM writes its reason and parent in loop.log" "loop pid $li_pid ends: signal TERM; parent pid" "$(cat "$LI_ST/loop.log" 2>/dev/null)"

echo "== loopidle: no open lane: the loop ends and says why =="
rm -f "$LI_DIR/li-open.yaml" "$LI_ST/loop.tick-at" "$LI_ST/loop.log"
lirun
liwait "$LI_ST/loop.tick-at"
li_pid2="$(cat "$LI_ST/loop.pid" 2>/dev/null)"
liwait "$LI_ST/loop.log" "ends:"
check "the idle end is in loop.log with its reason" "ends: no open lane for 30 min; parent pid" "$(cat "$LI_ST/loop.log" 2>/dev/null)"
{ [ -z "$li_pid2" ] || kill "$li_pid2"; } >/dev/null 2>&1

# every loop this section started, by its path, until none is left (run-tests.sh: LEFTOVER)
stop_loops
rm -rf "${LI_TMP:?}"
unset -f lirun liwait ligone
