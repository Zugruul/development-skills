#!/usr/bin/env bash
# section-driftreads.sh -- sourced by run-tests.sh; do not run standalone.
# drift.sh --quiet (the event path, each Herdr event's pass) reads the view through a tick, and once
# more after it wrote the live cache. The second read, a whole tick, is made only when the cache can
# change the view: an agent that is idle or done on a running node, now or at the last read. With no
# such agent the first read stands, so a pass of working agents runs one tick, not two.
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
# the first read, the read after the cache, and the read with the busy verdict of the idle agent
check_eq "three view reads: the second one after the cache stays" "3" "$(reads)"
check_eq "the live cache holds the agent's claim" "pass 1a2b3c4" "$(jq -r '.agents["claude-a"] | "\(.result) \(.ref)"' "$DR_DIR/live.json")"
check_eq "and the view (read after the cache) shows it" "true" "$(drx status --json --no-gh --cached --repo "$DR_REPO" 2>/dev/null | jq -r '[.[] | select(.lane == "a") | .attention[]? | test("investigate finished: pass 1a2b3c4")] | any')"

echo "== driftreads: the agent works again: the cache empties, so the view is read again once =="
agents working working
drift_quiet
check_eq "two view reads (the cache had a claim)" "2" "$(reads)"
drift_quiet
check_eq "then one view read" "1" "$(reads)"

rm -rf "${DR_TMP:?}"
unset -f drx reads drift_quiet agents
