#!/usr/bin/env bash
# section-tickidledue.sh -- sourced by run-tests.sh; do not run standalone.
# When an idle repository's tick is due (src/tickskip.sh idle_due): each change in it, its age, and the
# callers that pass over all repositories: the engine loop's tick, status.sh and the event path
# (drift.sh). section-tickidle.sh has the lanes that open there.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TD_TMP="$(cd "$(mktemp -d)" && pwd -P)"
TD_REPO="$TD_TMP/repo" TD_ST="$XDG_STATE_HOME/herdr-graph"
git init -q -b main "$TD_REPO" && git -C "$TD_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
TD_DIR="$TD_REPO/.git/herdr-graph"
mkdir -p "$TD_DIR/closed/cleared" "$TD_ST"
printf '%s\n' "$TD_REPO" >>"$TD_ST/repos"
printf '{}' >"$TD_TMP/state.json"
tds() { local s="$1"; shift; (cd "$TD_TMP" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$TD_TMP" GH_STUB_DIR="$TD_TMP" \
    HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
# tdevent: the event path over all repositories
tdevent() { (cd "$TD_TMP" && env -u HERDR_GRAPH_IN_TICK HERDR_GRAPH_EVENT=1 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$TD_TMP" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/drift.sh" --quiet) >/dev/null 2>&1; }

echo "== tickidledue: idle_due, one change at a time =="
# due: "due" or "idle", for the folder as it is
due() { bash -c 'set -u; . "$1/scripts/src/tickskip.sh"; if idle_due "$2"; then echo due; else echo idle; fi' _ "$PLUGIN" "$TD_DIR" 2>&1; }
# settle: every file is old, the last full tick started now
settle() {
    rm -f "$TD_DIR"/.tick-again*
    [ -f "$TD_DIR/view.json" ] || printf '[]\n' >"$TD_DIR/view.json"
    find "$TD_REPO/.git" -exec touch -h -t 202001010000 {} +
    date +%s >"$TD_DIR/.tick-idle"; touch -t 202001020000 "$TD_DIR/.tick-idle"
}
settle
check_eq "nothing changed" "idle" "$(due)"
rm -f "$TD_DIR/.tick-idle"
check_eq "no full tick yet" "due" "$(due)"
settle; rm -f "$TD_DIR/view.json"
check_eq "no view.json" "due" "$(due)"
settle; : >"$TD_DIR/.tick-again-all"
check_eq "a request waits" "due" "$(due)"
settle; printf 'lane: a\nstate: open\n' >"$TD_DIR/a.yaml"; touch -t 202001010000 "$TD_DIR/a.yaml"
check_eq "an open lane file, however old" "due" "$(due)"
rm -f "$TD_DIR/a.yaml"
settle; printf 'lane: c\nstate: closed\n' >"$TD_DIR/closed/c.yaml"
check_eq "a closed lane file is new" "due" "$(due)"
settle; printf '# x\n' >>"$TD_DIR/closed/c.yaml"
check_eq "a closed lane file is written" "due" "$(due)"
settle; mv "$TD_DIR/closed/c.yaml" "$TD_DIR/closed/cleared/c.yaml"
check_eq "a closed lane is cleared" "due" "$(due)"
settle; mkdir -p "$TD_DIR/late"; printf x >"$TD_DIR/late/c.json"
check_eq "another file of the lane folder is written" "due" "$(due)"
settle; printf 3 >"$TD_DIR/closed-keep"
check_eq "a setting of the repository is written" "due" "$(due)"
settle; git -C "$TD_REPO" branch other
check_eq "a branch is made" "due" "$(due)"
settle; git -C "$TD_REPO" worktree add -q "$TD_TMP/wt" other
check_eq "a worktree is made" "due" "$(due)"
settle; printf x >"$TD_DIR/ticktime.jsonl"; printf x >"$TD_DIR/view-closed.json"; printf x >"$TD_DIR/gh-facts.json"
check_eq "what a tick or the fetcher writes is no change" "idle" "$(due)"
settle; printf '%s\n' $(($(date +%s) - 530)) >"$TD_DIR/.tick-idle"; touch -t 202001020000 "$TD_DIR/.tick-idle"
check_eq "530 s after the last full tick" "idle" "$(due)"
printf '%s\n' $(($(date +%s) - 541)) >"$TD_DIR/.tick-idle"; touch -t 202001020000 "$TD_DIR/.tick-idle"
check_eq "541 s after it: due, so one 60 s pass later is still inside 10 min" "due" "$(due)"
settle
check_eq "HERDR_GRAPH_IDLE_TICK=0: on every pass" "due" "$(HERDR_GRAPH_IDLE_TICK=0 due)"
check_eq "HERDR_GRAPH_EVENT_TICK_ALL=1: every repository, as it says" "due" "$(HERDR_GRAPH_EVENT_TICK_ALL=1 due)"
printf '%s\n' $(($(date +%s) + 9999)) >"$TD_DIR/.tick-idle"
check_eq "a last tick in the future (the clock moved back)" "due" "$(due)"

echo "== tickidledue: the callers =="
# tdn: the full ticks since the last tdn
tdn() { local n; n="$(jq -s 'map(select(.scope == "full")) | length' "$TD_DIR/ticktime.jsonl" 2>/dev/null)"; rm -f "$TD_DIR/ticktime.jsonl"; echo "${n:-0}"; }
rm -f "$TD_DIR/.tick-idle" "$TD_DIR/view.json" "$TD_DIR/view-closed.json" "$TD_DIR/gh-facts.json" "$TD_DIR/ticktime.jsonl"
tds engine tick --act >/dev/null 2>&1
check_eq "the loop's tick: the first pass" "1" "$(tdn)"
tds engine tick --act >/dev/null 2>&1; tdn >/dev/null
tds engine tick --act >/dev/null 2>&1
check_eq "the loop's tick: nothing changed" "0" "$(tdn)"
tds status --json --wait >/dev/null 2>&1
check_eq "status.sh over all repositories" "0" "$(tdn)"
tds status --json --wait --repo "$TD_REPO" >/dev/null 2>&1
check_eq "status.sh --repo ticks it" "1" "$(tdn)"
# the event path: a session file, written many times a minute, and a view older than its age (120 s)
touch -t 202001010000 "$TD_DIR/view.json"
mkdir -p "$TD_ST/sessions"; printf 'x: 1\n' >"$TD_ST/sessions/other.yaml"
tdevent
check_eq "the event path: an old view and a session file make no idle repository due" "0" "$(tdn)"
git -C "$TD_REPO" branch third
tdevent
check_eq "a change in the repository does" "1" "$(tdn)"

rm -rf "${TD_TMP:?}"
unset -f tds tdevent due settle tdn
