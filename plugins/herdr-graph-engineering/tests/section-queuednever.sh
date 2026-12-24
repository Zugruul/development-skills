#!/usr/bin/env bash
# section-queuednever.sh -- sourced by run-tests.sh; do not run standalone.
# A queued lane that does not start by its condition: one whose agent runs already leaves QUEUED, and one whose
# start condition can never hold (the lane it waits for ended without a merge, or does not exist) says why and
# asks the user once. The start itself: section-queuedmove.sh.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

M_TMP="$(mktemp -d)"
M_REPO="$M_TMP/repo"
git init -q -b main "$M_REPO" && git -C "$M_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
M_DIR="$M_REPO/.git/herdr-graph"
M_BIN="$M_TMP/bin" && mkdir -p "$M_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$M_BIN/$k"; chmod +x "$M_BIN/$k"; done
mv_() { local s="$1"; shift; (cd "$M_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$M_TMP/config" PATH="$M_BIN:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$M_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
ml() { yq -r "$2" "$M_DIR/$1.yaml"; }
mst() { printf '%s' "$1" >"$M_TMP/state.json"; : >"$M_TMP/calls.log"; }
# mnew LANE COND: a queued lane, written with no tick
mnew() {
    git -C "$M_REPO" branch "feat/$1" main
    HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" new --repo "$M_REPO" --lane "$1" --pattern solo --idea "work $1" --gate true --branch "feat/$1" \
        --queued --after "$2" --path "$M_TMP/wt-$1" >/dev/null 2>&1
}
mafter() { HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" set --repo "$M_REPO" --lane "$1" --key after --value "$2" >/dev/null 2>&1; }
# mrow FILE LANE: the lane's rows in a view file, as "section section ..."
mrow() { jq -r --arg l "$2" '[.[] | select(.lane == $l) | .section] | join(" ") | if . == "" then "none" else . end' "$M_DIR/$1"; }
mst '{}'

echo "== queuednever: a queued lane with a running agent repairs itself =="
mnew m7 user
yq -i '.nodes.impl.status = "running" | .nodes.impl.agent = "claude-m7-impl" | .owned = [{"n": 1, "kind": "worktree", "status": "owned", "workspace": "w-m7", "path": "/elsewhere/m7", "at": "2026-01-01T00:00:00Z"}]' "$M_DIR/m7.yaml"
out="$(mv_ engine tick --repo "$M_REPO" 2>&1)"
check "the next tick moves it out of queued" "working" "$(ml m7 .state)"
check "and says so" "DID m7 left queued" "$out"
check_absent "with no second worktree" "feat/m7" "$(grep 'worktree create' "$M_TMP/calls.log")"

echo "== queuednever: a lane that waits for a lane that is over =="
# the lane it waits for merged, closed and was cleared (closed-keep): it merged
mnew dep1 user; mnew dep2 user
mkdir -p "$M_DIR/closed/cleared"
yq '.state = "closed" | .facts.pr = {"number": 7, "state": "MERGED"}' "$M_DIR/dep1.yaml" >"$M_DIR/closed/cleared/dep1.yaml"; rm -f "$M_DIR/dep1.yaml"
yq '.state = "closed"' "$M_DIR/dep2.yaml" >"$M_DIR/closed/dep2.yaml"; rm -f "$M_DIR/dep2.yaml"
mnew m8 merged:dep1
mnew m9 done:dep1
mv_ engine tick --repo "$M_REPO" >/dev/null 2>&1
check "merged:LANE holds for a merged lane that was cleared" "working" "$(ml m8 .state)"
check "done:LANE too" "working" "$(ml m9 .state)"
# closed without a merge: it never comes
mnew n1 merged:dep2
out="$(mv_ engine tick --repo "$M_REPO" 2>&1)"
check "a lane that waits for a lane closed without a merge says so" "DO n1 start-never: lane dep2 closed without a merge" "$out"
check "it stays queued" "queued" "$(ml n1 .state)"
check "its row says why" "lane dep2 closed without a merge" "$(jq -r '.[] | select(.lane == "n1") | .start.text' "$M_DIR/view.json")"
check "it waits under needs you" "=needs=" "=$(mrow view.json n1)="
check "with one question and its two answers" "1 start Start it now,Close it" "$(yq -o=json -I0 .questions "$M_DIR/n1.yaml" | jq -r '"\(length) \(.[0].kind) \(.[0].options | join(","))"')"
mv_ engine tick --repo "$M_REPO" >/dev/null 2>&1
check "the next tick asks no second one" "=1=" "=$(ml n1 '.questions | length')="
mv_ lane answer --repo "$M_REPO" --lane n1 --id 1 --text "leave it" --by user >/dev/null 2>&1
mv_ engine tick --repo "$M_REPO" >/dev/null 2>&1
check "nor after an answer" "=1=" "=$(ml n1 '.questions | length')="
mafter n1 user
check "a new condition clears the reason" "=null=" "=$(ml n1 '.queue.never')="
# no lane of that name: it can still be made, so the question comes only after 10 minutes
mnew n2 merged:later
out="$(mv_ engine tick --repo "$M_REPO" 2>&1)"
check "a lane that does not exist yet is a wait" "WAIT n2 queued: starts after lane later merges (no lane later in this repository yet)" "$out"
check "with no question" "=0=" "=$(ml n2 '.questions | length')="
yq -i '.queue.since = "2026-01-01T00:00:00Z"' "$M_DIR/n2.yaml"
out="$(mv_ engine tick --repo "$M_REPO" 2>&1)"
check "after 10 minutes it is a question" "DO n2 start-never: no lane later in this repository" "$out"
check "one" "=1=" "=$(ml n2 '.questions | length')="
mafter n2 now
check "the start withdraws it" "=0=" "=$(ml n2 '[.questions[] | select(.answer == null)] | length')="
mv_ engine tick --repo "$M_REPO" >/dev/null 2>&1
check "and the lane is one row in its new group" "=working=" "=$(mrow view.json n2)="

rm -rf "${M_TMP:?}"
unset -f mv_ ml mst mnew mafter mrow
