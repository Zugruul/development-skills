#!/usr/bin/env bash
# section-ticklimit.sh -- sourced by run-tests.sh; do not run standalone.
# The timer's extra ticks are limited: a refresh request fetches at once, but its tick waits until
# HERDR_GRAPH_EXTRA_TICK_GAP seconds after the last tick (it is deferred, never dropped); a loop that
# starts again (a hand-over, a self-update) skips its first tick when the last loop tick ended less
# than HERDR_GRAPH_TICK_EVERY seconds ago (loop.tick-at).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TL_TMP="$(cd "$(mktemp -d)" && pwd -P)"
TL_REPO="$TL_TMP/repo"
git init -q -b main "$TL_REPO" && git -C "$TL_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '{}' >"$TL_TMP/state.json"
# a copy of the scripts whose tick and fetcher are spies: each tick adds its time (epoch s) to
# ticks.log; ghfacts.sh refresh takes the request away, as the real one does
TL_SC="$TL_TMP/plugin/scripts"
mkdir -p "$TL_TMP/plugin"
cp -R "$PLUGIN/scripts" "$TL_SC"
cp -R "$PLUGIN/.claude-plugin" "$TL_TMP/plugin/" 2>/dev/null
# shellcheck disable=SC2016  # expanded by the spy
sed -i.bak '2i\
[ "${1:-}" != tick ] || { date +%s >>"'"$TL_TMP"'/ticks.log"; exit 0; }' "$TL_SC/engine.sh" && rm -f "$TL_SC/engine.sh.bak"
# shellcheck disable=SC2016  # expanded by the spy
printf '#!/usr/bin/env bash\ncase "${1:-}" in refresh) rm -f "${XDG_STATE_HOME}/herdr-graph/gh/refresh.request"; date +%%s >>"%s/refresh.log" ;; esac\nexit 0\n' "$TL_TMP" >"$TL_SC/ghfacts.sh"
# tlloop RUN STATE ENV...: a loop of the spy copy, in the background
tlloop() {
    local run="$1" st="$2"
    shift 2
    mkdir -p "$run" "$st/herdr-graph"
    (cd "$TL_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$TL_TMP" \
        HERDR_GRAPH_TEST_RUN="$run" XDG_STATE_HOME="$st" GRAPH_GH=/nonexistent "$@" bash "$TL_SC/engine.sh" loop </dev/null >/dev/null 2>&1 &)
}
tlkill() { # run: end its loops
    local f
    for f in "$1"/.engine-loop.*; do [ -e "$f" ] && kill "${f##*.}" 2>/dev/null; done
    sleep 0.5
}
ticks() { if [ -f "$TL_TMP/ticks.log" ]; then wc -l <"$TL_TMP/ticks.log" | tr -d ' '; else echo 0; fi; }
# shellcheck disable=SC2329  # called through tlwait
has_ticks() { [ "$(ticks)" -ge "$1" ]; }
tlwait() { # seconds command...: until the command succeeds (bounded)
    local end=$((SECONDS + $1))
    shift
    while [ "$SECONDS" -lt "$end" ]; do "$@" && return 0; sleep 0.2; done
    return 1
}

echo "== ticklimit: a refresh request's tick waits for HERDR_GRAPH_EXTRA_TICK_GAP =="
rm -f "$TL_TMP/ticks.log" "$TL_TMP/refresh.log"
R1="$TL_TMP/run1" S1="$TL_TMP/st1"
tlloop "$R1" "$S1" HERDR_GRAPH_TICK_EVERY=600 HERDR_GRAPH_EXTRA_TICK_GAP=9
tlwait 20 has_ticks 1
check_eq "the loop's first tick" "1" "$(ticks)"
mkdir -p "$S1/herdr-graph/gh" && date +%s >"$S1/herdr-graph/gh/refresh.request"
tlwait 12 test -s "$TL_TMP/refresh.log"
check_eq "the refresh fetches at its next step (within 5 s)" "yes" "$([ -s "$TL_TMP/refresh.log" ] && echo yes || echo no)"
check_eq "but its tick waits: the last tick is less than the gap old" "1" "$(ticks)"
tlwait 15 has_ticks 2
check_eq "the tick comes once the gap has passed (deferred, not dropped)" "2" "$(ticks)"
check_eq "9 s or more after the first tick" "yes" "$([ $(($(sed -n 2p "$TL_TMP/ticks.log") - $(sed -n 1p "$TL_TMP/ticks.log"))) -ge 9 ] && echo yes || echo no)"
# two requests within the gap: one tick for both
date +%s >"$S1/herdr-graph/gh/refresh.request"
sleep 6
date +%s >"$S1/herdr-graph/gh/refresh.request"
tlwait 15 has_ticks 3
sleep 6
check_eq "two requests within the gap: one more tick" "3" "$(ticks)"
check_eq "the loop records when its last tick ended" "yes" "$([ -s "$S1/herdr-graph/loop.tick-at" ] && echo yes || echo no)"
tlkill "$R1"

echo "== ticklimit: a loop that starts again skips a tick that ran less than HERDR_GRAPH_TICK_EVERY ago =="
rm -f "$TL_TMP/ticks.log"
R2="$TL_TMP/run2" S2="$TL_TMP/st2"
mkdir -p "$S2/herdr-graph" && date +%s >"$S2/herdr-graph/loop.tick-at"
tlloop "$R2" "$S2" HERDR_GRAPH_TICK_EVERY=8
tlwait 10 test -s "$S2/herdr-graph/loop.pid"
sleep 3
check_eq "a loop tick 3 s ago: the new loop does not tick at once" "0" "$(ticks)"
tlwait 15 has_ticks 1
check_eq "it ticks when the interval since the last tick is up" "1" "$(ticks)"
tlkill "$R2"
rm -f "$TL_TMP/ticks.log"
R3="$TL_TMP/run3" S3="$TL_TMP/st3"
mkdir -p "$S3/herdr-graph" && echo $(($(date +%s) - 700)) >"$S3/herdr-graph/loop.tick-at"
tlloop "$R3" "$S3" HERDR_GRAPH_TICK_EVERY=600
tlwait 10 has_ticks 1
check_eq "a last loop tick older than the interval: the new loop ticks at once" "1" "$(ticks)"
tlkill "$R3"
rm -f "$TL_TMP/ticks.log"
R4="$TL_TMP/run4" S4="$TL_TMP/st4"
mkdir -p "$S4/herdr-graph" && echo $(($(date +%s) + 3600)) >"$S4/herdr-graph/loop.tick-at"
tlloop "$R4" "$S4" HERDR_GRAPH_TICK_EVERY=600
tlwait 10 has_ticks 1
check_eq "a last loop tick in the future (a clock jump): the new loop ticks at once" "1" "$(ticks)"
tlkill "$R4"

echo "== ticklimit: a decimal interval still works (tenths of a second) =="
rm -f "$TL_TMP/ticks.log"
R5="$TL_TMP/run5" S5="$TL_TMP/st5"
tlloop "$R5" "$S5" HERDR_GRAPH_TICK_EVERY=0.5
tlwait 10 has_ticks 3
check_eq "HERDR_GRAPH_TICK_EVERY=0.5: several ticks within a few seconds" "yes" "$([ "$(ticks)" -ge 3 ] && echo yes || echo no)"
tlkill "$R5"

# every loop this section started, by its path, until none is left (run-tests.sh: LEFTOVER)
stop_loops
rm -rf "${TL_TMP:?}"
unset -f tlloop tlkill ticks has_ticks tlwait
