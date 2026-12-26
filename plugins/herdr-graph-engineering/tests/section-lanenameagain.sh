#!/usr/bin/env bash
# section-lanenameagain.sh -- sourced by run-tests.sh; do not run standalone.
# A lane name that was used before: lane.sh new takes the next free branch by itself when the branch is
# the one of an earlier CLOSED lane whose pull request ended, and refuses as before in each other case; a
# refused queued lane is one event for its owner's session; no record of the earlier lane counts for the new one.
# test_again_free, test_again_refused, test_again_event, test_again_records, test_again_acks.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

NA_TMP="$(mktemp -d)"
NA_REPO="$NA_TMP/repo"
NA_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$NA_TMP/state"
nag() { git -C "$NA_REPO" -c user.name=t -c user.email=t@t "$@"; }
git init -q -b main "$NA_REPO" && nag commit -q --allow-empty -m init
NA_DIR="$NA_REPO/.git/herdr-graph"
NA_EV="$XDG_STATE_HOME/herdr-graph/sessions/graph.events.json"
NA_CLOCK=2000000
# HERDR_GRAPH_IN_TICK=1: a write asks for no tick, so the section stays short
nas() { local s="$1"; shift; (cd "$NA_TMP" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK=1 XDG_CONFIG_HOME="$NA_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$NA_TMP" HERDR_ENV=1 GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_CLOCK="$NA_CLOCK" HERDR_GRAPH_NO_SIGNAL=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
jq -cn '{agents: {o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "working", state_change_seq: 1}}}' >"$NA_TMP/state.json"
: >"$NA_TMP/calls.log"
nas session set --key pane --value w1:p1 >/dev/null
nas session set --key orchestrator --value graph >/dev/null
nal() { yq -r "$2" "$NA_DIR/$1.yaml"; }
# nanew LANE BRANCH [ARGS]: a queued lane that waits for the user
nanew() { local l="$1" b="$2"; shift 2; nas lane new --repo "$NA_REPO" --lane "$l" --pattern solo --why t --idea x --gate "git status" --branch "$b" --base main --owner graph --queued --after user "$@" 2>&1; }
# naold LANE BRANCH FACTS [closed|closed/cleared]: an earlier closed lane, and its branch behind main
naold() {
    local to="$NA_DIR/${4:-closed}"
    nanew "$1" "$2" --reuse-branch >/dev/null
    nag branch -q "$2" main 2>/dev/null
    mkdir -p "$to"
    F="$3" yq '.state = "closed" | .created = "2026-01-01T00:00:00Z" | .facts.pr = (strenv(F) | from_json)' "$NA_DIR/$1.yaml" >"$to/$1.yaml" && rm -f "${NA_DIR:?}/$1.yaml"
}
NA_MERGED='{"number": 7, "url": "https://github.com/o/r/pull/7", "state": "MERGED"}'
NA_CLOSED='{"number": 8, "url": "https://github.com/o/r/pull/8", "state": "CLOSED"}'
NA_OPEN='{"number": 9, "url": "https://github.com/o/r/pull/9", "state": "OPEN"}'
NA_ERROR='{"number": 7, "url": "https://github.com/o/r/pull/7", "state": "MERGED", "error": "stale"}'
naold m1 fix/m1 "$NA_MERGED"
naold c1 fix/c1 "$NA_CLOSED" closed/cleared
naold o1 fix/o1 "$NA_OPEN"
naold u1 fix/u1 null
naold e1 fix/e1 "$NA_ERROR"
naold s1 fix/s1 "$NA_MERGED"
naold f1 fix/f1 "$NA_MERGED"
nag branch -q fix/nolane main
nanew holder fix/s1 --reuse-branch >/dev/null
nag commit -q --allow-empty -m m1

echo "== lanenameagain: test_again_free =="
out="$(nanew m1 fix/m1)"; rc=$?
check_rc "the branch of a merged, closed lane: the lane is made" 0 "$rc"
check "it says which branch it takes" "BRANCH NEW: fix/m1 exists (local, 1 commits behind main); the lane takes fix/m1-2" "$out"
check_eq "the lane records the free name" "fix/m1-2" "$(nal m1 .branch)"
out="$(nanew c1 fix/c1)"; rc=$?
check_rc "the same for a cleared lane with a closed pull request" 0 "$rc"
check_eq "on its free name" "fix/c1-2" "$(nal c1 .branch)"
out="$(nanew m2 fix/m1)"; rc=$?
check_rc "a third lane for that branch is made too" 0 "$rc"
check_eq "never on the name that a waiting lane has" "fix/m1-3" "$(nal m2 .branch)"

echo "== lanenameagain: test_again_refused =="
narefused() { # name, lane, branch
    out="$(nanew "$2" "$3")"; rc=$?
    check_rc "$1: refused" 6 "$rc"
    check "$1: with the text as before" "BRANCH EXISTS: $3 (local, 1 commits behind main); pass another --branch, for example $3-2 (--branch-new takes it; --reuse-branch keeps $3)" "$out"
    check_eq "$1: no lane" "no" "$([ -e "$NA_DIR/$2.yaml" ] && echo yes || echo no)"
}
narefused "an open lane uses the branch" s1 fix/s1
narefused "the pull request of the closed lane is open" o1 fix/o1
narefused "the closed lane has no pull request facts" u1 fix/u1
narefused "its facts are marked unknown" e1 fix/e1
narefused "a branch that no lane made" n1 fix/nolane
jq -cn '{repo: "o/r", prs: {"12": {number: 12, state: "OPEN", headRefName: "fix/f1"}}}' >"$NA_DIR/gh-facts.json"
narefused "the facts cache has an open pull request of the branch" f1 fix/f1
printf 'not json' >"$NA_DIR/gh-facts.json"
narefused "the facts cache cannot be read" f1 fix/f1
rm -f "${NA_DIR:?}/gh-facts.json"

echo "== lanenameagain: test_again_event =="
naev() { jq -r --arg l "$1" '[.open[] | select(.lane == $l and .reason == "new-refused" and .acked != true)] | length' "$NA_EV" 2>/dev/null; }
check_eq "a refused queued lane is one event" "1" "$(naev n1)"
check "with its reason" "n1/- new-refused BRANCH EXISTS: fix/nolane" "$(nas notify list --session graph)"
nag commit -q --allow-empty -m m2
nanew n1 fix/nolane >/dev/null
check_eq "the same refusal again is no second event" "1" "$(naev n1)"
nas notify reconcile --session graph >/dev/null 2>&1
check_eq "it stays after a look at the facts" "1" "$(naev n1)"
check "the orchestrator gets it as a message" "n1/- new-refused" "$(nas notify take --session graph)"
out="$(nanew g1 fix/g1 --brief "$NA_TMP/none.md")"; rc=$?
check_rc "another refusal keeps its exit code" 2 "$rc"
check_eq "and its text" "NO FILE: --brief $NA_TMP/none.md" "$out"
check_eq "it is an event too" "1" "$(naev g1)"
nas lane new --repo "$NA_TMP/nowhere" --lane w1 --pattern solo --idea x --branch b --owner graph --queued --after now >/dev/null 2>&1
check_eq "a folder that is not there is an event too" "1" "$(naev w1)"
nas lane new --repo "$NA_REPO" --lane q9 --pattern solo --idea x --branch fix/nolane --owner graph >/dev/null 2>&1
check_eq "a lane that is not queued has no event" "0" "$(naev q9)"
nas notify ack --session graph --lane g1 >/dev/null
nanew g1 fix/g1 --brief "$NA_TMP/none.md" >/dev/null
check_eq "a refusal after the ack is a new event" "1" "$(naev g1)"
nanew n1 fix/n1 >/dev/null
check_eq "a lane that is made clears it" "0" "$(naev n1)"
check_eq "and only its own" "1" "$(naev g1)"

echo "== lanenameagain: test_again_records =="
naold r1 fix/r1 "$NA_MERGED"
mkdir -p "$NA_DIR"/{merge,costs,autoresolve,lifecycle,snapshots,reports} "$NA_DIR/claims/r1" "$NA_DIR/gates/r1" "$NA_DIR/late/r1"
for f in merge/r1 costs/r1 autoresolve/r1 lifecycle/r1 claims/r1/impl late/r1/impl; do printf '{"old": true}\n' >"$NA_DIR/$f.json"; done
printf '{"lane": "r1", "node": "tests", "run": "1-1", "finished": true, "exit": 0}\n' >"$NA_DIR/gates/r1/tests.json"
printf 'ok\n' >"$NA_DIR/gates/r1/tests.1-1.log"
printf 'old\n' | tee "$NA_DIR/snapshots/r1.tsv" "$NA_DIR/reports/r1-snapshot.md" "$NA_DIR/reports/r1-findings.md" "$NA_DIR/r1-status.json" "$NA_DIR/reports/r1-impl-20260101T000000.md" >/dev/null
printf '{}\n' >"$NA_DIR/merge/r1-x.json"
printf '%s\tr1\tcard\t-\tneeds x\n%s\tr1-x\tcard\t-\tneeds x\n' "$NA_REPO" "$NA_REPO" >"$XDG_STATE_HOME/herdr-graph/ui-dismissed.tsv"
nanew r1 fix/r1 >/dev/null
for f in merge/r1.json costs/r1.json autoresolve/r1.json lifecycle/r1.json claims/r1/impl.json late/r1/impl.json gates/r1/tests.json snapshots/r1.tsv reports/r1-snapshot.md reports/r1-findings.md r1-status.json; do
    if [ -e "$NA_DIR/$f" ]; then got=there; elif [ -e "$NA_DIR/earlier/r1/$f" ]; then got=kept; else got=lost; fi
    check_eq "the new lane does not find the old $f" "kept" "$got"
done
check_eq "a log and a report that the old lane names stay" "yes" "$([ -e "$NA_DIR/gates/r1/tests.1-1.log" ] && [ -e "$NA_DIR/reports/r1-impl-20260101T000000.md" ] && echo yes)"
check_eq "another lane keeps its records" "yes" "$([ -e "$NA_DIR/merge/r1-x.json" ] && echo yes)"
check_eq "a dismissed card of the old lane is forgotten, not one of another lane" "r1-x" "$(cut -f2 "$XDG_STATE_HOME/herdr-graph/ui-dismissed.tsv")"
# the files that stay are read only when they are of this lane
touch -t 202601010000 "$NA_DIR/reports/r1-impl-20260101T000000.md"
# shellcheck disable=SC2016  # $1 is of the inner bash
nasince() { bash -c 'HERE="$1/scripts"; . "$HERE/src/common.sh"; . "$HERE/src/gatefile.sh"; newest_since "$2" "$3" "$4"' _ "$PLUGIN" "$@"; }
check_eq "a report from before the lane is not the lane's" "" "$(nasince "$NA_DIR/reports" 'r1-impl-*.md' 2026-06-01T00:00:00Z)"
printf 'new\n' >"$NA_DIR/reports/r1-impl-20261201T000000.md"
check_eq "its own report is" "$NA_DIR/reports/r1-impl-20261201T000000.md" "$(nasince "$NA_DIR/reports" 'r1-impl-*.md' 2026-06-01T00:00:00Z)"

# the engine's own readers of those files, with a stub reader of the threads
mkdir -p "$NA_TMP/eng/src" "$NA_DIR/threads"
# shellcheck disable=SC2016  # $4 is of the stub
printf '#!/bin/sh\nprintf fresh >"$4"\n' >"$NA_TMP/eng/pr-threads.sh"
sed -n '/^brief_inputs() {/,/^}/p; /^threads_inputs() {/,/^}/p' "$PLUGIN/scripts/engine.sh" >"$NA_TMP/eng/readers.sh"
# shellcheck disable=SC2016  # $1 is of the inner bash
naengine() { bash -c '. "$1/scripts/src/common.sh"; . "$1/scripts/src/gatefile.sh"; . "$2/readers.sh"; HERE="$2"; shift 2; "$@"' _ "$PLUGIN" "$NA_TMP/eng" "$@"; }
rm -f "${NA_DIR:?}/reports/r1-impl-20261201T000000.md"
nalj='{"created": "2026-06-01T00:00:00Z", "inputs": {"pr": "https://github.com/o/r/pull/7"}, "nodes": {"impl": {"ref": ""}},
    "graph": {"impl": {"agent": "implementer"}, "rev": {"agent": "pr-reviewer", "needs": ["impl"]}}}'
check_absent "a brief names no report of the earlier lane" "r1-impl-20260101T000000.md" "$(naengine brief_inputs "$NA_REPO" r1 rev "$nalj")"
printf 'old' >"$NA_DIR/threads/r1-o-r-7-r0.json"; touch -t 202601010000 "$NA_DIR/threads/r1-o-r-7-r0.json"
naengine threads_inputs "$NA_REPO" r1 rev "$nalj" 0 >/dev/null
check_eq "a review round reads the threads again, not the file of the earlier lane" "fresh" "$(cat "$NA_DIR/threads/r1-o-r-7-r0.json")"

echo "== lanenameagain: test_again_acks =="
# the earlier lane's first question and its conflict were acknowledged: neither counts for the new lane
# shellcheck disable=SC2016  # $r is a jq variable
naack='{"\($r)|z1|q|q1": {repo: $r, lane: "z1", node: "", reason: "awaiting-user", run: "", stamp: "", drift: false, at: 1},
    "\($r)|z1||pr-conflicts|||": {repo: $r, lane: "z1", node: "", reason: "pr-conflicts", run: "", stamp: "", drift: false, at: 1},
    "\($r)|z2|q|q1": {repo: $r, lane: "z2", node: "", reason: "awaiting-user", run: "", stamp: "", drift: false, at: 1}}'
jq -c --arg r "$NA_REPO" ".acks += $naack | .sent[\"\\(\$r)|z1||x\"] = {repo: \$r, lane: \"z1\", closed_at: 1}" "$NA_EV" >"$NA_EV.new" && mv "$NA_EV.new" "$NA_EV"
nanew z1 fix/z1 >/dev/null
check_eq "no acknowledgement of the earlier lane is left" "0" "$(jq '[(.acks, .sent)[] | select(.lane == "z1")] | length' "$NA_EV")"
check_eq "another lane keeps its own" "1" "$(jq '[.acks[] | select(.lane == "z2")] | length' "$NA_EV")"

stop_loops "$NA_REPO" 2>/dev/null || true
export XDG_STATE_HOME="$NA_STATE_OLD"
rm -rf "${NA_TMP:?}"
