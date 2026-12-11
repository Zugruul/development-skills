#!/usr/bin/env bash
# section-driftreads.sh -- sourced by run-tests.sh; do not run standalone.
# drift.sh --quiet (the event path, each Herdr event's pass) runs one tick, never more: it reads the
# screens first (from view.json as it is, with each agent's state from the agent list), so the tick
# sees them; a read or busy verdict that changes the view after the tick rewrites view.json with no
# lane step (engine.sh view). An agent read in the same state within --max-age is not read again.
# Without herdr nothing is read, and the run still ticks once, so view.json follows the lane files.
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

rm -rf "${DR_TMP:?}"
unset -f drx reads drift_quiet drift_aged agents
