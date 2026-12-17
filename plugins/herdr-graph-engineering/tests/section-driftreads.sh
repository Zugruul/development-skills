#!/usr/bin/env bash
# section-driftreads.sh -- sourced by run-tests.sh; do not run standalone.
# drift.sh --quiet (the event path, each Herdr event's pass) runs one tick, never more: it reads the
# screens first (from view.json as it is, with each agent's state from the agent list), so the tick
# sees them; a read or busy verdict that changes the view after the tick rewrites view.json with no
# lane step (engine.sh view). An agent read in the same state within --max-age is not read again.
# Without herdr nothing is read, and the run still ticks once, so view.json follows the lane files.
# The pass reads the open lanes only (status.sh --open): the files it reads and the processes it starts
# are the same with 2 and with 12 closed lanes. It runs at low priority, and the waiter (await.sh) makes
# no look of its own while the event chain looked within the last minute.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

DR_TMP="$(cd "$(mktemp -d)" && pwd -P)"
DR_REPO="$DR_TMP/repo"
git init -q -b main "$DR_REPO" && git -C "$DR_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
# a copy of the scripts whose status.sh logs each call, then runs the real one
DR_SC="$DR_TMP/plugin/scripts"
cp -R "$PLUGIN" "$DR_TMP/plugin"
mv "$DR_SC/status.sh" "$DR_SC/status-real.sh"
# shellcheck disable=SC2016  # expanded by the spy
printf '#!/usr/bin/env bash\necho "$*" >>"%s/status.log"\nexec bash "$(dirname "$0")/status-real.sh" "$@"\n' "$DR_TMP" >"$DR_SC/status.sh"
drx() { local s="$1"; shift; (cd "$DR_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$DR_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_NO_SIGNAL=1 XDG_STATE_HOME="$DR_TMP/state" bash "$DR_SC/$s.sh" "$@"); }
reads() { if [ -f "$DR_TMP/status.log" ]; then grep -vc -- '--cached' "$DR_TMP/status.log"; else echo 0; fi; }
# shellcheck disable=SC2030  # the export stays in the subshell on purpose
drift_quiet() { rm -f "$DR_TMP/status.log"; (export HERDR_GRAPH_EVENT=1; drx drift --quiet --repo "$DR_REPO" >/dev/null 2>&1); }
DR_DIR="$DR_REPO/.git/herdr-graph"
for l in a b; do
    drx lane new --repo "$DR_REPO" --lane "$l" --pattern investigate --idea x --goal g >/dev/null 2>&1
    drx lane node --repo "$DR_REPO" --lane "$l" --node investigate --status running --agent "claude-$l" >/dev/null 2>&1
done
agents() { # status of a, status of b
    jq -cn --arg a "$1" --arg b "$2" '{agents: {
        a: {name: "claude-a", pane_id: "w-a:p1", agent: "claude", agent_status: $a, state_change_seq: 3, screen: "NODE investigate RESULT: pass 1a2b3c4"},
        b: {name: "claude-b", pane_id: "w-b:p1", agent: "claude", agent_status: $b, state_change_seq: 3, screen: "working on it"}}}' >"$DR_TMP/state.json"
}

echo "== driftreads: every agent working: one view read, one tick =="
agents working working
drift_quiet
check_eq "the live cache is written" "yes" "$([ -s "$DR_DIR/live.json" ] && echo yes || echo no)"
check_eq "one view read (no second tick for an empty cache)" "1" "$(reads)"
drift_quiet
check_eq "again: one view read" "1" "$(reads)"

echo "== driftreads: an agent idle on a running node: the view is read again after the cache =="
agents idle working
drift_quiet
# the screens are read before the one tick (3 view reads before)
check_eq "one view read: the reads come before the one tick" "1" "$(reads)"
check_eq "the live cache holds the agent's claim" "pass 1a2b3c4" "$(jq -r '.agents["claude-a"] | "\(.result) \(.ref)"' "$DR_DIR/live.json")"
check_eq "and the view (read after the cache) shows it" "true" "$(drx status --json --no-gh --cached --repo "$DR_REPO" 2>/dev/null | jq -r '[.[] | select(.lane == "a") | .attention[]? | test("investigate finished: pass 1a2b3c4")] | any')"

echo "== driftreads: the agent works again: the cache empties, so the view is read again once =="
agents working working
drift_quiet
check_eq "one view read (the cache had a claim; 2 before)" "1" "$(reads)"
drift_quiet
check_eq "then one view read" "1" "$(reads)"

echo "== driftreads: an idle agent in the same state is read once per --max-age =="
agents idle working
drift_quiet
: >"$DR_TMP/calls.log"
drift_aged() { HERDR_GRAPH_EVENT=1 drx drift --quiet --max-age 30 --repo "$DR_REPO" >/dev/null 2>&1; }
drift_aged
drift_aged
check_eq "two passes within --max-age: no screen read of claude-a" "0" "$(grep -c '^agent read claude-a' "$DR_TMP/calls.log")"
# a new state (seq) is read at once, within --max-age all the same
jq '.agents.a.state_change_seq = 4' "$DR_TMP/state.json" >"$DR_TMP/s.json" && mv "$DR_TMP/s.json" "$DR_TMP/state.json"
: >"$DR_TMP/calls.log"
drift_aged
check "a new state: read again within --max-age" "read" "$(grep -q '^agent read claude-a' "$DR_TMP/calls.log" && echo read || echo "not read")"

echo "== driftreads: no herdr: the run still ticks once =="
yq -i '.idea = "changed-idea"' "$DR_DIR/b.yaml"
rm -f "$DR_TMP/status.log"
# shellcheck disable=SC2031  # each run sets the event flag in its own subshell
(export HERDR_GRAPH_EVENT=1; HERDR_BIN=/nonexistent drx drift --quiet --repo "$DR_REPO" >/dev/null 2>&1)
check_eq "a lane-file change reaches view.json after one run" "1" "$(grep -c changed-idea "$DR_DIR/view.json")"
check_eq "and the run ticked once" "1" "$(reads)"

echo "== driftreads: closed lanes add no work to a pass =="
DR_VD="$DR_DIR/view.d"
drx lane new --repo "$DR_REPO" --lane old-0 --pattern investigate --idea x --goal g >/dev/null 2>&1
lane_close_fixture drx "$DR_REPO" old-0 >/dev/null 2>&1
old_lanes() { # from to: closed lanes old-FROM .. old-TO, copies of old-0, and two ticks to cache them
    local i
    for i in $(seq "$1" "$2"); do sed "s/old-0/old-$i/g" "$DR_DIR/closed/old-0.yaml" >"$DR_DIR/closed/old-$i.yaml"; done
    drx engine tick --repo "$DR_REPO" --no-gh >/dev/null 2>&1
    drx engine tick --repo "$DR_REPO" --no-gh >/dev/null 2>&1
}
# each start of these tools, with its arguments, goes to work.log; the real tool does the work
mkdir -p "$DR_TMP/shim"
for c in jq yq awk cat git; do
    # shellcheck disable=SC2016  # expanded by the shim
    printf '#!/bin/bash\nprintf "%%s\\n" "%s $(printf "%%s " "$@" | tr "\\n" " ")" >>"%s/work.log"\nexec "%s" "$@"\n' "$c" "$DR_TMP" "$(command -v "$c")" >"$DR_TMP/shim/$c"
    chmod +x "$DR_TMP/shim/$c"
done
# one read of the event pass with no tick (HERDR_GRAPH_PANEL: view.json as it is), then its work
# shellcheck disable=SC2030,SC2031  # each run sets its environment in its own subshell
read_work() { : >"$DR_TMP/work.log"; (export HERDR_GRAPH_PANEL=1 PATH="$DR_TMP/shim:$PATH"; drx drift --quiet --repo "$DR_REPO" >/dev/null 2>&1); }
starts() { wc -l <"$DR_TMP/work.log" | tr -d ' '; }
agents idle working
drift_quiet # the idle agent is read and judged before the count
old_lanes 1 1
read_work; few="$(starts)"
old_lanes 2 11
check_eq "the view holds the 12 closed lanes" "12" "$(jq '[.[] | select(.section == "closed")] | length' "$DR_DIR/view.json")"
read_work; many="$(starts)"
check_eq "the spy counts the work" "yes" "$([ "$many" -gt 5 ] && echo yes || echo "no ($many)")"
check_eq "the same number of processes with 2 and with 12 closed lanes" "$few" "$many"
check_eq "no read of the full view" "0" "$(grep -c 'herdr-graph/view\.json' "$DR_TMP/work.log")"
check_eq "the open lanes' files are read" "a.json b.json" "$(grep -o 'view\.d/[a-z0-9-]*\.json' "$DR_TMP/work.log" | sed 's|.*/||' | grep -v '^index' | sort -u | tr '\n' ' ' | sed 's/ $//')"

echo "== driftreads: status.sh --open gives the open lanes of view.json =="
opened() { drx status --json --open --cached --repo "$DR_REPO" 2>/dev/null; }
want="$(jq -cS '[.[] | select(.section != "closed")]' "$DR_DIR/view.json")"
check_eq "the entries are those of view.json" "$want" "$(opened | jq -cS .)"
check_eq "without --open: every lane" "14" "$(drx status --json --cached --repo "$DR_REPO" 2>/dev/null | jq length)"
# shellcheck disable=SC2030,SC2031
check_eq "with the per-lane files off (HERDR_GRAPH_VIEW_D=0): from view.json" "$want" "$( (export HERDR_GRAPH_VIEW_D=0; opened) | jq -cS .)"
cp "$DR_VD/index.json" "$DR_TMP/index.keep"
echo '{"lanes": [' >"$DR_VD/index.json"
check_eq "an index jq cannot read: from view.json" "$want" "$(opened | jq -cS .)"
rm -f "$DR_VD/index.json"
check_eq "no index: from view.json" "$want" "$(opened | jq -cS .)"
cp "$DR_TMP/index.keep" "$DR_VD/index.json"
cp "$DR_VD/b.json" "$DR_TMP/b.keep"
jq -c '.section = "closed"' "$DR_TMP/b.keep" >"$DR_VD/b.json"
check_eq "a lane that closed after the index was written is left out" "a" "$(opened | jq -r '[.[].lane] | join(" ")')"
cp "$DR_TMP/b.keep" "$DR_VD/b.json"

echo "== driftreads: the passes run at low priority =="
# the status.sh spy says its own priority too
# shellcheck disable=SC2016  # expanded by the spy
printf '#!/usr/bin/env bash\necho "$*" >>"%s/status.log"\nps -o ni= -p $$ | tr -d " " >>"%s/nice.log"\nexec bash "$(dirname "$0")/status-real.sh" "$@"\n' "$DR_TMP" "$DR_TMP" >"$DR_SC/status.sh"
drx session set --key pane --value w1:p1 >/dev/null 2>&1
low() { if [ -s "$DR_TMP/nice.log" ] && awk '$1 < 10 { exit 1 }' "$DR_TMP/nice.log"; then echo yes; else echo "no ($(tr '\n' ' ' <"$DR_TMP/nice.log" 2>/dev/null))"; fi; }
for c in "reconcile --session graph" signal tick sweep; do
    rm -f "$DR_TMP/nice.log"
    # shellcheck disable=SC2086  # words on purpose
    drx notify $c >/dev/null 2>&1
    check_eq "notify.sh $c" "yes" "$(low)"
done

echo "== driftreads: the waiter makes no look of its own while the event chain looks =="
# a clock the test moves: date +%s is the real time plus the offset in clock.off
DR_SCAN="$DR_TMP/state/herdr-graph/sessions/graph.scanned"
mkdir -p "$DR_TMP/clock"
# shellcheck disable=SC2016  # expanded by the shim
printf '#!/bin/bash\n[ "$*" = +%%s ] || exec "%s" "$@"\necho $(($("%s" +%%s) + $(cat "%s/clock.off")))\n' "$(command -v date)" "$(command -v date)" "$DR_TMP" >"$DR_TMP/clock/date"
chmod +x "$DR_TMP/clock/date"
echo 0 >"$DR_TMP/clock.off"
agents working working
rm -f "$DR_SCAN" "$DR_TMP/nice.log"
# shellcheck disable=SC2030,SC2031
(export PATH="$DR_TMP/clock:$PATH" HERDR_GRAPH_TICK=0.2 HERDR_GRAPH_BATCH=600; drx await --session graph >/dev/null 2>&1) &
DR_W=$!
looked() { # seconds: 0 once the waiter's look ended (a new graph.scanned) within them
    local i=0
    while [ "$i" -lt $(($1 * 5)) ]; do [ ! -s "$DR_SCAN" ] || return 0; sleep 0.2; i=$((i + 1)); done
    return 1
}
check_eq "its first look" "yes" "$(looked 60 && echo yes || echo no)"
check_eq "at low priority" "yes" "$(low)"
sleep 1 # its "checked" time is set
# 70 s later by the clock; the event chain looked 5 s before that
echo "$(($(date +%s) + 65))" >"$DR_SCAN"
echo 70 >"$DR_TMP/clock.off"
rm -f "$DR_TMP/status.log"
sleep 2
check_eq "a look of the event chain 5 s ago: none of its own" "none" "$([ -e "$DR_TMP/status.log" ] && echo looked || echo none)"
rm -f "$DR_SCAN"; echo 200 >"$DR_TMP/clock.off"
check_eq "no look by anyone for a minute: its own" "yes" "$(looked 60 && echo yes || echo no)"
DR_WP="$(cat "$DR_TMP/state/herdr-graph/sessions/graph.waiter" 2>/dev/null)"
[ -z "$DR_WP" ] || kill "$DR_WP" 2>/dev/null
wait "$DR_W" 2>/dev/null

stop_loops
rm -rf "${DR_TMP:?}"
unset -f old_lanes read_work starts opened low looked
unset -f drx reads drift_quiet drift_aged agents
