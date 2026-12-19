#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031  # each runner sets PATH for its own subshell only
# section-standupbackfill.sh -- sourced by run-tests.sh; do not run standalone.
# lane.sh standup backfill: the automatic standup entries (started, in_review, done, the blocker
# trigger) of a lane that existed before the timeline, rebuilt from what its lane file already
# records (history, questions, PR facts) and the facts cache; each at its event's own time, by the
# engine, marked backfilled; once per source event. Never main, review, scope or In progress, and never
# the shared marker.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

BF_TMP="$(mktemp -d)"
BF_REPO="$BF_TMP/repo"
git init -q -b main "$BF_REPO" && git -C "$BF_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
BF_DIR="$BF_REPO/.git/herdr-graph"
printf '{}' >"$BF_TMP/state.json"
# no tick: only lane.sh writes (HERDR_GRAPH_IN_TICK=1)
bf() { (cd "$BF_REPO" && export PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$BF_TMP" HERDR_GRAPH_IN_TICK=1 NO_COLOR=1 && bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$BF_REPO" 2>&1); }
bfl() { yq -o=json '.' "$BF_DIR/$1.yaml" | jq -c "$2"; }
# an old lane: made, then its record set as a lane before the timeline would hold it
bfnew() { bf new --lane "$1" --pattern pair --idea "$2" --gate true --branch "feat/$1" >/dev/null
    jq -c '.' <<<"$3" >"$BF_TMP/$1.patch.json"
    yq -i -o=yaml ". *= load(\"$BF_TMP/$1.patch.json\") | del(.standup)" "$BF_DIR/$1.yaml"; }

echo "== backfill: every automatic type of an old lane, at its own time =="
bfnew old "rate limit the api" '{
  "state": "merged",
  "history": [
    "2026-11-01T09:00:00Z lane created from pattern pair (plugin)",
    "2026-11-01T10:00:00Z impl running",
    "2026-11-01T11:00:00Z impl blocked - waits for the api key",
    "2026-11-01T13:00:00Z paused: main is red (until fix-main merges)",
    "2026-11-02T09:00:00Z state working -> reviewing: current node review",
    "2026-11-02T12:00:00Z state reviewing -> working: current node impl",
    "2026-11-03T08:00:00Z post ready",
    "2026-11-03T09:00:00Z state working -> landable: every node finished",
    "2026-11-04T09:00:00Z post merged #5",
    "2026-11-04T09:00:01Z state landable -> merged: PR #5 merged"],
  "questions": [{"id": 1, "node": "impl", "title": "which name", "text": "which name do we use?", "at": "2026-11-01T12:00:00Z", "answer": "x"}],
  "facts": {"pr": {"number": 5, "url": "https://github.com/o/r/pull/5", "title": "rate limit", "state": "MERGED", "mergedAt": "2026-11-04T09:00:00Z"}}}'
out="$(bf standup backfill --lane old)"
check "says what it added" "BACKFILLED old 7" "$out"
check_eq "the entries, oldest first, ids in that order" \
    '[[1,"started","2026-11-01T09:00:00Z"],[2,"blocker","2026-11-01T11:00:00Z"],[3,"blocker","2026-11-01T12:00:00Z"],[4,"blocker","2026-11-01T13:00:00Z"],[5,"in_review","2026-11-02T09:00:00Z"],[6,"in_review","2026-11-03T08:00:00Z"],[7,"done","2026-11-04T09:00:00Z"]]' \
    "$(bfl old '[.standup.entries[] | [.id, .type, .at]] | .[0:7]')"
check_eq "every entry by the engine, marked backfilled" "true" "$(bfl old '[.standup.entries[] | .by == "engine" and .backfilled == true] | all')"
check_eq "started: the PR title, the PR as its ref" '["rate limit","https://github.com/o/r/pull/5"]' "$(bfl old '[.standup.entries[0].text, .standup.entries[0].ref]')"
check "blocker: the words the history line records" "blocked: waits for the api key" "$(bfl old '.standup.entries[1].text')"
check "blocker: the question's title" "blocked: which name" "$(bfl old '.standup.entries[2].text')"
check "blocker: the pause and what it waits for" "on hold until fix-main merges: main is red" "$(bfl old '.standup.entries[3].text')"
check "done: names the PR" "PR #5 merged" "$(bfl old '[.standup.entries[] | select(.type == "done")][0].text')"
check_eq "done: the PR is its ref" '"https://github.com/o/r/pull/5"' "$(bfl old '[.standup.entries[] | select(.type == "done")][0].ref')"
check_eq "never a word type, never In progress, never the marker" '[[],null,null]' \
    "$(bfl old '[[.standup.entries[] | select(.type | IN("main", "review", "scope"))], .standup.in_progress, .standup.shared]')"
check "one history line" "standup: backfilled 7" "$(bfl old '.history[-1]')"

echo "== backfill: twice adds nothing =="
cp "$BF_DIR/old.yaml" "$BF_TMP/old.before"
check "the second run says so" "BACKFILL NOTHING old" "$(bf standup backfill --lane old)"
check_eq "and writes nothing" "same" "$(cmp -s "$BF_DIR/old.yaml" "$BF_TMP/old.before" && echo same || echo changed)"

echo "== backfill: a lane with no PR =="
bfnew nopr "tidy the docs" '{"state": "reviewing", "history": [
    "2026-11-05T09:00:00Z lane created from pattern pair (plugin)",
    "2026-11-05T10:00:00Z state working -> reviewing: current node review"]}'
bf standup backfill --lane nopr >/dev/null
check_eq "started and in_review, no done" '["started","in_review"]' "$(bfl nopr '[.standup.entries[].type]')"
check_eq "started: the idea as a name" '"Tidy the docs"' "$(bfl nopr '.standup.entries[0].text')"
check_eq "no ref without a PR" '[null,null]' "$(bfl nopr '[.standup.entries[].ref]')"
check_eq "the open review period is the engine's: it adds no second one" "true" "$(bfl nopr '.standup.auto.review')"

echo "== backfill: CI red, from the PR facts =="
bfnew ci "fix the flake" '{"state": "working", "history": ["2026-11-06T09:00:00Z lane created from pattern pair (plugin)"],
  "facts": {"pr": {"number": 6, "url": "https://github.com/o/r/pull/6", "title": "flake", "state": "OPEN", "headRefOid": "abc1234def",
    "checks": [{"name": "lint", "status": "COMPLETED", "conclusion": "FAILURE", "completedAt": "2026-11-06T10:00:00Z"},
               {"name": "unit", "status": "COMPLETED", "conclusion": "SUCCESS", "completedAt": "2026-11-06T10:01:00Z"}]}}}'
bf standup backfill --lane ci >/dev/null
check_eq "blocker: how many checks fail, no names, no head" '"CI failing on 1 check"' "$(bfl ci '[.standup.entries[] | select(.type == "blocker")][0].text')"
check_eq "blocker: the PR is its ref" '"https://github.com/o/r/pull/6"' "$(bfl ci '[.standup.entries[] | select(.type == "blocker")][0].ref')"
check_eq "blocker: at the check's time" '"2026-11-06T10:00:00Z"' "$(bfl ci '[.standup.entries[] | select(.type == "blocker")][0].at')"
check_eq "keyed as the engine keys it" "true" "$(bfl ci '.standup.auto.keys | index("ci:abc1234def") != null')"

echo "== backfill: a lane still queued has not started =="
bfnew waiting "start later" '{"state": "queued", "history": ["2026-11-10T09:00:00Z lane created from pattern pair (plugin)"]}'
bf standup backfill --lane waiting >/dev/null
check_eq "a queued lane gets no started entry" "0" "$(bfl waiting '[(.standup.entries // [])[] | select(.type == "started")] | length')"
bfnew wasq "started late" '{"state": "working", "history": ["2026-11-10T09:00:00Z lane created from pattern pair (plugin)",
    "2026-11-11T09:00:00Z state queued -> working: started (slot)"]}'
bf standup backfill --lane wasq >/dev/null
check_eq "a lane that left the queue: started when it left" '"2026-11-11T09:00:00Z"' "$(bfl wasq '[.standup.entries[] | select(.type == "started")][0].at')"

echo "== backfill: one short line, no local path =="
bfnew longidea "Add the standup timeline to the panel and the engine. Then also the skill, and every doc that names it, and the roles that write it, and more words until it is long. Full brief (read it first): /home/someone/work/briefs/longidea.md" '{
  "state": "working", "history": ["2026-11-12T09:00:00Z lane created from pattern pair (plugin)",
    "2026-11-12T10:00:00Z impl blocked - see /home/someone/work/reports/impl.md for the log"],
  "questions": [{"id": 1, "node": "impl", "text": "Which of the two options in /tmp/x/plan.md do we take, the long one or the short one, given the extra cost of it all?", "at": "2026-11-12T11:00:00Z"}],
  "facts": {"pr": {"number": 9, "url": "https://github.com/o/r/pull/9", "state": "OPEN", "headRefOid": "f00d",
    "checks": [{"name": "a", "conclusion": "FAILURE"}, {"name": "b", "conclusion": "FAILURE"}, {"name": "c", "conclusion": "TIMED_OUT"}]}}}'
bf standup backfill --lane longidea >/dev/null
check_eq "started: the first sentence of the idea as a name (no PR title)" '"Add the standup timeline to the panel and the engine"' "$(bfl longidea '[.standup.entries[] | select(.type == "started")][0].text')"
check_eq "no engine entry holds an absolute path" "[]" "$(bfl longidea '[.standup.entries[] | select(.text | test("(^|[^A-Za-z0-9])/[A-Za-z0-9._-]+/"))]')"
check_eq "no engine entry points to a brief" "[]" "$(bfl longidea '[.standup.entries[] | select(.text | test("Full brief"; "i"))]')"
check_eq "every engine entry is one short line (at most 120 characters)" "[]" "$(bfl longidea '[.standup.entries[] | select((.text | length) > 120 or (.text | test("\n")))]')"
check_eq "blocker: CI failing on 3 checks" '"CI failing on 3 checks"' "$(bfl longidea '[.standup.entries[] | select(.type == "blocker" and (.text | startswith("CI")))][0].text')"

echo "== backfill: beside entries the timeline already has =="
bfnew mixed "add the tab" '{"state": "working", "history": [
    "2026-11-07T09:00:00Z lane created from pattern pair (plugin)",
    "2026-11-07T11:00:00Z impl blocked - needs a decision"],
  "standup": {"entries": [{"id": 1, "type": "started", "at": "2026-11-08T09:00:00Z", "text": "work started: add the tab", "by": "engine"},
                          {"id": 2, "type": "main", "at": "2026-11-08T10:00:00Z", "text": "one model, two views", "by": "agent"}],
              "auto": {"keys": ["started"]}}}'
yq -i '.standup = load("'"$BF_TMP"'/mixed.patch.json").standup' "$BF_DIR/mixed.yaml"
bf standup backfill --lane mixed >/dev/null
check_eq "an event the engine recorded is not added again; the rest in time order" '[[1,"blocker",true],[2,"started",null],[3,"main",null]]' \
    "$(bfl mixed '[.standup.entries[] | [.id, .type, .backfilled]]')"
check "an agent's words stay as written" "one model, two views" "$(bfl mixed '.standup.entries[2].text')"

echo "== the live step and backfill agree: done for a lane DONE before its PR merged =="
bfnew early "draft only" '{"state": "done", "history": ["2026-11-13T09:00:00Z lane created from pattern pair (plugin)"],
  "facts": {"pr": {"number": 12, "url": "https://github.com/o/r/pull/12", "title": "draft only", "state": "OPEN"}},
  "standup": {"entries": [{"id": 1, "type": "started", "at": "2026-11-13T09:00:00Z", "text": "draft only", "by": "engine"}], "auto": {"keys": ["started"]}}}'
yq -i '.standup = load("'"$BF_TMP"'/early.patch.json").standup' "$BF_DIR/early.yaml"
check_eq "an open PR: no done yet" "" "$(bf standup auto --lane early)"
yq -i '.facts.pr.state = "MERGED" | .facts.pr.mergedAt = "2026-11-14T09:00:00Z"' "$BF_DIR/early.yaml"
check "its PR merged while the lane shows DONE: the engine writes done" "STANDUP early done" "$(bf standup auto --lane early)"
check_eq "once: a second run adds nothing" "" "$(bf standup auto --lane early)"
check_eq "one done entry, naming the PR" '[1,"PR #12 merged"]' "$(bfl early '[([.standup.entries[] | select(.type == "done")] | length), ([.standup.entries[] | select(.type == "done")][0].text)]')"

echo "== backfill: a shared marker is never touched =="
bfnew marked "x" '{"state": "working", "history": ["2026-11-09T09:00:00Z lane created from pattern pair (plugin)"],
  "standup": {"entries": [{"id": 1, "type": "main", "at": "2026-11-09T10:00:00Z", "text": "t", "by": "agent"}], "shared": 1}}'
yq -i '.standup = load("'"$BF_TMP"'/marked.patch.json").standup' "$BF_DIR/marked.yaml"
cp "$BF_DIR/marked.yaml" "$BF_TMP/marked.before"
check "a lane with a shared marker is skipped" "SKIPPED marked" "$(bf standup backfill --lane marked)"
check_eq "and left as it was" "same" "$(cmp -s "$BF_DIR/marked.yaml" "$BF_TMP/marked.before" && echo same || echo changed)"

echo "== backfill: --all =="
out="$(bf standup backfill --all)"
check "every open lane: done ones add nothing" "BACKFILL NOTHING old" "$out"
check "a skipped one says so" "SKIPPED marked" "$out"
bf standup backfill >/dev/null 2>&1; rc=$?
check_rc "without --lane or --all: usage" 2 "$rc"
check "lane.sh usage names backfill" "standup backfill" "$(sed -n '1,/^set -uo pipefail/p' "$PLUGIN/scripts/lane.sh")"
check "README: backfill" "standup backfill" "$(cat "$PLUGIN/README.md")"

[ -n "$BF_TMP" ] && [ -d "$BF_TMP" ] && rm -rf "${BF_TMP:?}"
unset -f bf bfl bfnew
