#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031,SC2016  # each runner sets PATH for its own subshell only; jq programs in single quotes
# section-flow.sh -- sourced by run-tests.sh; do not run standalone.
# The panel's lane flow (panel-ux PR 6): view.json carries what the engine counts over the whole
# lane file (src/view.sh): each node's role, its rounds with number and cause, its loops (only
# the retries lane.sh retry recorded), the lane file, the lane-state spans, the post-PR steps from
# the facts cache (checks with times, reviews, review threads, ready, queue, bump, merge, deploy),
# the why line (the same text as engine.sh why) and the next step; and the post history lines
# lane.sh facts writes when a pull request fact changes.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

W_TMP="$(mktemp -d)"
W_REPO="$W_TMP/repo"
git init -q -b main "$W_REPO" && git -C "$W_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$W_REPO" remote add origin https://github.com/o/f.git
W_DIR="$W_REPO/.git/herdr-graph"
mkdir -p "$W_TMP/gh"
echo '{}' >"$W_TMP/state.json"
W_NOW=1781533800 # 2026-06-15T14:30:00Z
wn() { local s="$1"; shift; (cd "$W_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$W_TMP" GH_STUB_DIR="$W_TMP/gh" NO_COLOR=1 TZ=UTC HERDR_GRAPH_CLOCK="$W_NOW" && gh_run "$s" "$@"); }
# wlane LANE PATTERN JQ: a paused lane (the tick starts nothing), then its file changed by a jq program
wlane() {
    wn lane new --repo "$W_REPO" --lane "$1" --pattern "$2" --words "a hotfix" --idea x --gate true --branch "feat/$1" >/dev/null
    wn engine pause --repo "$W_REPO" --lane "$1" --text "test fixture" >/dev/null 2>&1
    wset "$1" "$3"
}
wset() { yq -o=json '.' "$W_DIR/$1.yaml" | jq "$2" | yq -P -o=yaml '.' >"$W_DIR/$1.yaml.new" && mv "$W_DIR/$1.yaml.new" "$W_DIR/$1.yaml"; }
wtick() { wn engine tick --repo "$W_REPO" >/dev/null 2>&1; }
wview() { jq -c --arg l "$1" ".[] | select(.lane == \$l) | $2" "$W_DIR/view.json"; }
wnode() { wview "$1" ".nodes[] | select(.node == \"$2\") | $3"; }

echo "== flow: loops count only the retries lane.sh retry recorded, by source and target =="
# three review rounds that asked for changes, each retried; one tests failure retried; browser never
wlane lp pair '.history += [
    "2026-06-15T10:00:00Z review done changes r1.md", "2026-06-15T10:01:00Z review asked for changes, retry impl 1",
    "2026-06-15T10:05:00Z tests running", "2026-06-15T10:10:00Z tests failed EXIT=1 /tmp/log - 2 FAIL panel.test.ts", "2026-06-15T10:11:00Z tests failed, retry impl 2",
    "2026-06-15T11:00:00Z review done changes r2.md", "2026-06-15T11:01:00Z review asked for changes, retry impl 3",
    "2026-06-15T12:00:00Z review done changes r3.md", "2026-06-15T12:01:00Z review asked for changes, retry impl 4"]'
# a review that asked for changes, not retried yet
wlane pd pair '.history += ["2026-06-15T10:00:00Z review done changes r1.md"] | .nodes.review.status = "done" | .nodes.review.result = "changes"'
# one changes result followed by one retry: 1, not 2
wlane one pair '.history += ["2026-06-15T10:00:00Z review done changes r1.md", "2026-06-15T10:01:00Z review asked for changes, retry impl 1"]'
# two retries, then the limit stop with its open retry-limit question
wlane lm pair '.history += [
    "2026-06-15T10:00:00Z browser failed shot1.png", "2026-06-15T10:01:00Z browser failed, retry impl 1/2",
    "2026-06-15T11:00:00Z browser failed shot2.png", "2026-06-15T11:01:00Z browser failed, retry impl 2/2",
    "2026-06-15T12:00:00Z browser failed shot3.png", "2026-06-15T12:01:00Z browser failed, retry limit 2 reached for impl"]
  | .nodes.browser.status = "failed"
  | .questions += [{id: 1, node: "browser", kind: "retry-limit", text: "Retry limit reached", at: "2026-06-15T12:01:00Z", answer: null}]'
wtick
check_eq "three retried review rounds: taken 3 on review" '[{"to":"impl","on":"changes","taken":3,"last_at":"2026-06-15T12:01:00Z","pending":false,"stopped":null}]' "$(wnode lp review .loops)"
check_eq "two edges into one target count apart: tests 1" '1' "$(wnode lp tests '.loops[0].taken')"
check_eq "an edge never taken: taken 0, not pending" '0 false null' "$(wnode lp browser '.loops[0] | "\(.taken) \(.pending) \(.last_at)"' | tr -d '"')"
check_eq "a node with no retry edge: no loops" '[]' "$(wnode lp impl .loops)"
check_eq "changes with no retry after it: taken 0, pending" '0 true' "$(wnode pd review '.loops[0] | "\(.taken) \(.pending)"' | tr -d '"')"
check_eq "one changes result and one retry: taken 1" '1' "$(wnode one review '.loops[0].taken')"
check_eq "two retries and a limit stop: taken 2 (never 3), stopped with max 2" '2 false {"at":"2026-06-15T12:01:00Z","max":2}' \
    "$(wnode lm browser '.loops[0] | "\(.taken) \(.pending) \(.stopped | tojson)"' | jq -r .)"

echo "== flow: each round has its number in the whole history and its cause =="
check_eq "a failed gate's failure ref is its round's cause" '"EXIT=1 /tmp/log - 2 FAIL panel.test.ts"' "$(wnode lp tests '.runs[0].cause')"
wlane rn solo '.history += ([range(1; 16)] | map(["2026-06-15T0\(. % 10):0\(. % 10):00Z impl running", "2026-06-15T0\(. % 10):0\(. % 10):30Z impl done \(if . < 15 then "changes c\(.)" else "pass" end)"]) | add)'
wtick
check_eq "15 rounds: 10 kept, numbered 15 down to 6, runs_total 15" '10 15 6 15' "$(wnode rn impl '"\(.runs | length) \(.runs[0].n) \(.runs[-1].n) \(.runs_total)"' | tr -d '"')"
check_eq "a pass has no cause; a changes round has its note" '"" "c14"' "$(wnode rn impl '.runs[0].cause, .runs[1].cause' | tr '\n' ' ' | sed 's/ $//')"

echo "== flow: each node's role and plan mark =="
wlane rl pair '.graph.plan = {agent: "planner", brief: "plan"} | .graph.approve = {human: "approve the plan?", needs: ["plan"]} | .nodes.plan = {status: "waiting"} | .nodes.approve = {status: "waiting"}'
wtick
check_eq "roles: the agent role, gate, human" 'implementer gate reviewer planner human' \
    "$(for n in impl tests review plan approve; do wnode rl "$n" .role; done | tr -d '"' | tr '\n' ' ' | sed 's/ $//')"
check_eq "plan: the planner and its approval, not the implementer" 'false true true' \
    "$(for n in impl plan approve; do wnode rl "$n" .plan; done | tr '\n' ' ' | sed 's/ $//')"
check_eq "the lane file's path" "\"$W_DIR/rl.yaml\"" "$(wview rl .lane_file)"

echo "== flow: the lane-state spans, bounded with their total =="
wlane st solo '.history += ["2026-06-15T09:00:00Z state planning -> working: x",
    "2026-06-15T09:10:00Z state working -> reviewing: x", "2026-06-15T09:20:00Z state reviewing -> working: x",
    "2026-06-15T09:30:00Z state working -> reviewing: x", "2026-06-15T09:40:00Z state reviewing -> working: x",
    "2026-06-15T09:50:00Z state working -> reviewing: x", "2026-06-15T10:00:00Z state reviewing -> working: x"]'
wlane s25 solo '.history += [range(0; 25) | "2026-06-15T1\(. / 10 | floor):\(. % 10)0:00Z state \(if . % 2 == 0 then "working -> reviewing" else "reviewing -> working" end): x"]'
wtick
check_eq "WORKING and REVIEWING three times: 8 spans, the first from the lane's start" '8 planning working reviewing working null' \
    "$(wview st '.flow | "\(.states_total) \(.states[0].state) \(.states[1].state) \(.states[2].state) \(.states[-1].state) \(.states[-1].until)"' | tr -d '"')"
check_eq "a span ends where the next starts" '"2026-06-15T09:10:00Z"' "$(wview st '.flow.states[1].until')"
check_eq "25 state changes: 20 spans kept, 26 in all (the first state and the 25 entered)" '20 26' "$(wview s25 '"\(.flow.states | length) \(.flow.states_total)"' | tr -d '"')"

echo "== flow: the post-PR steps from the facts cache =="
# pull request 7: a draft, 3 checks (2 passed, 1 running), a bot approval, 2 unresolved threads of 5
cat >"$W_TMP/gh/pr-7.json" <<'EOF'
{"number": 7, "url": "https://github.com/o/f/pull/7", "state": "OPEN", "isDraft": true, "isCrossRepository": false,
 "headRefName": "feat/pp", "headRefOid": "abc", "baseRefName": "main", "createdAt": "2026-06-15T08:00:00Z", "mergedAt": null,
 "reviewDecision": "REVIEW_REQUIRED", "mergeable": "MERGEABLE",
 "statusCheckRollup": [
   {"name": "lint", "status": "COMPLETED", "conclusion": "SUCCESS", "detailsUrl": "https://ci/1", "startedAt": "2026-06-15T08:01:00Z", "completedAt": "2026-06-15T08:01:41Z"},
   {"name": "shellcheck", "status": "IN_PROGRESS", "conclusion": null, "detailsUrl": "https://ci/2", "startedAt": "2026-06-15T08:02:00Z", "completedAt": null},
   {"context": "deploy/preview", "state": "SUCCESS", "targetUrl": "https://ci/3", "createdAt": "2026-06-15T08:03:00Z"}],
 "reviewThreads": {"totalCount": 5, "nodes": [{"isResolved": false}, {"isResolved": false}, {"isResolved": true}, {"isResolved": true}, {"isResolved": true}]}}
EOF
echo '[{"user": {"login": "bot", "type": "Bot"}, "state": "APPROVED", "commit_id": "abc", "submitted_at": "2026-06-15T09:00:00Z"}]' >"$W_TMP/gh/reviews-7.json"
wlane pp solo '.pr = "https://github.com/o/f/pull/7" | .definition = {pr: "merged", base: ""} | .nodes |= map_values(.status = "done" | .result = "pass")'
wtick
check_eq "the pull request with its opened time" '{"number":7,"url":"https://github.com/o/f/pull/7","draft":true,"state":"OPEN","opened_at":"2026-06-15T08:00:00Z","merged_at":null,"conflict":false}' "$(wview pp .flow.post.pr)"
check_eq "a completed check run has both times" '{"name":"lint","state":"COMPLETED","conclusion":"SUCCESS","url":"https://ci/1","started_at":"2026-06-15T08:01:00Z","completed_at":"2026-06-15T08:01:41Z","created_at":null}' "$(wview pp '.flow.post.checks[0]')"
check_eq "a running check has no end yet" '"2026-06-15T08:02:00Z" null' "$(wview pp '.flow.post.checks[1] | .started_at, .completed_at' | tr '\n' ' ' | sed 's/ $//')"
check_eq "a status context has created_at only" 'deploy/preview null "2026-06-15T08:03:00Z"' "$(wview pp '.flow.post.checks[2] | "\(.name) \(.started_at) \(.created_at | tojson)"' | jq -r .)"
check_eq "checks_total from the query's total" '3' "$(wview pp .flow.post.checks_total)"
check_eq "reviews: the decision and the bot approval" '{"decision":"REVIEW_REQUIRED","by":[{"login":"bot[bot]","state":"APPROVED","at":"2026-06-15T09:00:00Z"}],"events":[{"login":"bot[bot]","state":"APPROVED","at":"2026-06-15T09:00:00Z"}],"reviewers_total":1,"reviews_fetched":1,"reviews_total":1}' "$(wview pp .flow.post.reviews)"
check_eq "review threads: 2 unresolved of 5" '{"unresolved":2,"total":5,"fetched":5}' "$(wview pp .flow.post.threads)"
check_eq "a draft: ready waits for the engine (auto-merge off, no team definition)" '{"draft":true,"waits":"engine"}' "$(wview pp .flow.post.ready)"
check_eq "merge: auto-merge off" 'false' "$(wview pp .flow.post.merge.auto)"
check_eq "the deploy slot is there, null" '[true,null]' "$(wview pp '.flow.post | [has("deploy"), .deploy]')"
check_eq "bump: no decidable fact" '{"state":"n/a","level":null}' "$(wview pp .flow.post.bump)"
check_eq "no post event yet" '0 []' "$(wview pp '"\(.flow.post.events_total) \(.flow.post.events)"' | tr -d '"')"
# draft to ready: one post ready line; an unchanged read writes none
jq '.isDraft = false | .reviewDecision = "APPROVED"' "$W_TMP/gh/pr-7.json" >"$W_TMP/gh/pr-7.tmp" && mv "$W_TMP/gh/pr-7.tmp" "$W_TMP/gh/pr-7.json"
wtick
wtick
check_eq "draft to ready: one post ready line, one review-decision line" '1 1' \
    "$(yq -r '[.history[] | select(test(" post ready$"))] | length' "$W_DIR/pp.yaml") $(yq -r '[.history[] | select(test(" post review-decision APPROVED$"))] | length' "$W_DIR/pp.yaml")"
check_eq "the view's post events, seen by the engine" 'ready review-decision true' \
    "$(wview pp '.flow.post.events | map(.kind) + [.[0].seen] | join(" ")' | tr -d '"')"
# 120 contexts, 41 reviews from 12 logins, 60 threads
jq '.number = 8 | .url = "https://github.com/o/f/pull/8" | .headRefName = "feat/big"
    | .statusCheckRollup = [range(0; 120) | {name: "c\(.)", status: "COMPLETED", conclusion: "SUCCESS", detailsUrl: "u", startedAt: null, completedAt: null}]
    | .reviewThreads = {totalCount: 60, nodes: [range(0; 50) | {isResolved: (. % 2 == 0)}]}' "$W_TMP/gh/pr-7.json" >"$W_TMP/gh/pr-8.json"
jq -n '[range(0; 30) | {user: {login: "u\(. % 12)", type: "User"}, state: "COMMENTED", commit_id: "abc", submitted_at: "2026-06-15T09:\(. + 10):00Z"}]' >"$W_TMP/gh/reviews-8.json"
echo 41 >"$W_TMP/gh/reviews-8.total"
wlane big solo '.pr = "https://github.com/o/f/pull/8"'
wtick
check_eq "120 contexts: 30 checks, checks_total 120" '30 120' "$(wview big '"\(.flow.post.checks | length) \(.flow.post.checks_total)"' | tr -d '"')"
check_eq "41 reviews from 12 logins: 30 fetched, 10 in by, 12 reviewers" '30 41 10 12 u5' \
    "$(wview big '.flow.post.reviews | "\(.reviews_fetched) \(.reviews_total) \(.by | length) \(.reviewers_total) \(.by[0].login)"' | tr -d '"')"
check_eq "41 reviews, 12 reviewers: 30 review events for the time view, oldest first, 3 of them by u0" '30 u0 u5 3' \
    "$(wview big '.flow.post.reviews.events | "\(length) \(.[0].login) \(.[-1].login) \([.[] | select(.login == "u0")] | length)"' | tr -d '"')"
check_eq "60 threads: 50 fetched, 25 unresolved among them" '{"unresolved":25,"total":60,"fetched":50}' "$(wview big .flow.post.threads)"

echo "== flow: why equals engine.sh why; next_step =="
wlane wk solo '.'
wn engine resume --repo "$W_REPO" --lane wk >/dev/null 2>&1
wlane qd solo '.state = "queued" | .queue = {after: "user"}'
wlane mg solo '.state = "merged" | .pr = "https://github.com/o/f/pull/9" | .facts.pr = {number: 9, url: "https://github.com/o/f/pull/9", state: "MERGED", mergedAt: "2026-06-15T12:00:00Z"}
    | .nodes |= map_values(.status = "done" | .result = "pass") | .nodes.impl.agent = "m1"'
wlane ld solo '.state = "landable" | .nodes |= map_values(.status = "done" | .result = "pass")'
wtick
for l in wk qd pp mg ld; do
    w="$(wn engine why --repo "$W_REPO" --lane "$l" 2>/dev/null | grep -v '^tick lock held')"
    check_eq "why of lane $l equals engine.sh why" "$(jq -c -n --arg w "$w" '$w')" "$(wview "$l" .why)"
done
check_eq "a working lane heads to its first node" '"impl"' "$(wview wk .next_step.station)"
check_eq "a queued lane heads to its first node, waiting for its start" '"impl"' "$(wview qd .next_step.station)"
check "the queued lane waits for its start condition" "the user" "$(wview qd .next_step.waits_for)"
# the engine releases the merged lane's agents in the same tick (it shows done then): the shared def
# for a lane shown merged
check_eq "a merged lane heads to done" '{"station":"done","kind":"post","waits_for":"the engine releases its agents"}' \
    "$(yq -o=json '.' "$W_DIR/mg.yaml" | bash -c '. "$1/src/state.sh"; . "$1/src/done.sh"; . "$1/src/startwhen.sh"
        jq -c "$STATE_JQ$DONE_JQ$START_TEXT_JQ$WHY_JQ"'\'' next_step_of("merged"; "off"; ""; null)'\''' _ "$PLUGIN/scripts")"
check_eq "a done lane has no next step" 'null' "$(wview mg .next_step)"
check_eq "a merged lane: its merged time" '"2026-06-15T12:00:00Z"' "$(wview mg .flow.post.pr.merged_at)"
check_eq "a paused lane with a ready pull request heads to a post-PR step" 'true' "$(wview pp '.next_step.station | IN("ci", "reviews", "ready", "queue", "bump", "merge")')"
check_eq "a landable lane with no pull request heads to the pr step" '"pr"' "$(wview ld .next_step.station)"

echo "== flow: the merge queue counts only lanes that can join it, with the toggles already read too =="
q_lanes='[{"root":"r","lane":"a","pr":"https://github.com/o/f/pull/1","state":"landable","pattern":"solo","branch":"feat/a","created":"2026-06-15T01:00:00Z"},
 {"root":"r","lane":"b","pr":"https://github.com/o/f/pull/2","state":"merged","pattern":"solo","branch":"feat/b","created":"2026-06-15T00:00:00Z"},
 {"root":"r","lane":"c","pr":"https://github.com/o/f/pull/3","state":"done","pattern":"solo","branch":"feat/c","created":"2026-06-15T00:00:00Z"},
 {"root":"r","lane":"d","pr":"https://github.com/o/f/pull/4","state":"landable","pattern":"review","branch":"feat/d","created":"2026-06-15T00:00:00Z"},
 {"root":"r","lane":"e","pr":"https://github.com/o/f/pull/5","state":"landable","pattern":"solo","branch":"look/pr-5","created":"2026-06-15T00:00:00Z"},
 {"root":"r","lane":"f","pr":"https://github.com/o/f/pull/6","state":"landable","pattern":"solo","branch":"feat/f","created":"2026-06-15T00:00:00Z","facts":{"pr":{"state":"MERGED"}}},
 {"root":"r","lane":"g","pr":"","state":"landable","pattern":"solo","branch":"feat/g","created":"2026-06-15T00:00:00Z"}]'
q_on='{"r|a":"on (lane)","r|b":"on (lane)","r|c":"on (lane)","r|d":"on (lane)","r|e":"on (lane)","r|f":"on (lane)","r|g":"on (lane)"}'
check_eq "merged, done, review, look/pr-, merged-PR and no-PR lanes hold no place: the eligible lane is 1 of 1" '[{"root":"r","lane":"a","pos":1,"of":1}]' \
    "$(bash -c '. "$1/src/queue.sh"; queue_json "" "" "$2" <<<"$3"' _ "$PLUGIN/scripts" "$q_on" "$q_lanes")"

echo "== flow: the next step names a graph node or a post-PR step apart =="
wlane fk fast '.nodes.impl.status = "done" | .nodes.impl.result = "pass"'
wlane hk hotfix '.nodes |= map_values(.status = "done" | .result = "pass") | .nodes.pr = {status: "waiting"}'
wlane fr fast '.nodes.impl.status = "done" | .nodes.impl.result = "pass" | .nodes.pr.status = "running"'
wtick
check_eq "fast: its graph node pr is next, kind node" '"pr" "node"' "$(wview fk '.next_step | .station, .kind' | tr '\n' ' ' | sed 's/ $//')"
check_eq "hotfix: its graph node pr is next, kind node" '"pr" "node"' "$(wview hk '.next_step | .station, .kind' | tr '\n' ' ' | sed 's/ $//')"
check_eq "a running next node keeps its identity" '"pr" "node" "runs"' "$(wview fr '.next_step | .station, .kind, .waits_for' | tr '\n' ' ' | sed 's/ $//')"
check_eq "a landable lane with no pull request: the post-PR step pr, kind post" '"pr" "post"' "$(wview ld '.next_step | .station, .kind' | tr '\n' ' ' | sed 's/ $//')"

echo "== flow: CI from the commit's rollup, not from the bounded check list =="
# 31 checks: the 30 the view keeps pass, the 31st failed; the rollup says FAILURE
jq '.number = 10 | .url = "https://github.com/o/f/pull/10" | .headRefName = "feat/ci10" | .isDraft = false | .reviewDecision = "APPROVED" | .checkState = "FAILURE"
    | .statusCheckRollup = ([range(0; 30) | {name: "c\(.)", status: "COMPLETED", conclusion: "SUCCESS", detailsUrl: "u", startedAt: null, completedAt: null}]
        + [{name: "c30", status: "COMPLETED", conclusion: "FAILURE", detailsUrl: "u", startedAt: null, completedAt: null}])' "$W_TMP/gh/pr-7.json" >"$W_TMP/gh/pr-10.json"
# 120 contexts, the query reads the first 100 (all pass); the rollup says FAILURE
jq '.number = 11 | .url = "https://github.com/o/f/pull/11" | .headRefName = "feat/ci11" | .checkState = "FAILURE" | .contextsTotal = 120
    | .statusCheckRollup = [range(0; 100) | {name: "c\(.)", status: "COMPLETED", conclusion: "SUCCESS", detailsUrl: "u", startedAt: null, completedAt: null}]' "$W_TMP/gh/pr-10.json" >"$W_TMP/gh/pr-11.json"
# the same with no rollup state (an old cache): unknown, never a pass
jq '.number = 12 | .url = "https://github.com/o/f/pull/12" | .headRefName = "feat/ci12" | del(.checkState)' "$W_TMP/gh/pr-11.json" >"$W_TMP/gh/pr-12.json"
for k in 10 11 12; do
    wlane "ci$k" solo '.pr = "https://github.com/o/f/pull/'"$k"'" | .definition = {pr: "merged", base: ""} | .nodes |= map_values(.status = "done" | .result = "pass")'
done
wtick
check_eq "31 checks, the 31st failed: ci_state FAILURE, 30 shown" '"FAILURE" 30 31' "$(wview ci10 '.flow.post | .ci_state, (.checks | length), .checks_total' | tr '\n' ' ' | sed 's/ $//')"
check_eq "a failure past the first 30: the next step is ci" '"ci" "post"' "$(wview ci10 '.next_step | .station, .kind' | tr '\n' ' ' | sed 's/ $//')"
check_eq "a failure past the first 100: the next step is ci, failed" '"ci" true' "$(wview ci11 '.next_step | .station, (.waits_for | test("failed"))' | tr '\n' ' ' | sed 's/ $//')"
check_eq "no rollup and 100 of 120 read: ci_state null, the next step is ci, unknown" 'null "ci" true' \
    "$(wview ci12 '.flow.post.ci_state, .next_step.station, (.next_step.waits_for | test("CI state unknown"))' | tr '\n' ' ' | sed 's/ $//')"

echo "== flow: ignored checks: the next step is what the lane really waits for =="
check_eq "a failed check counts by default" 'false' "$(wview ci10 .ci_ignored)"
wn session ignore-ci on --repo "$W_REPO" --lane ci10 >/dev/null
wtick
check_eq "the view gives the stuck limit" '7200' "$(wview ci10 .stuck_after)"
check_eq "ignore-ci on: the view says so" 'true' "$(wview ci10 .ci_ignored)"
check_eq "ignore-ci on: the next step is past ci" 'false' "$(wview ci10 '.next_step.station == "ci"')"
check_eq "another lane's failed check still counts" 'false "ci"' "$(wview ci11 '.ci_ignored, .next_step.station' | tr '\n' ' ' | sed 's/ $//')"

echo "== flow: an unknown check total is never a complete list; missing review facts are unknown =="
# 100 checks read, all pass, no rollup state and no total (an incomplete cache): unknown, never a pass
jq '.number = 13 | .url = "https://github.com/o/f/pull/13" | .headRefName = "feat/ci13" | del(.checkState) | .contextsTotal = null' "$W_TMP/gh/pr-11.json" >"$W_TMP/gh/pr-13.json"
# no checks at all (no rollup, no total): no CI to wait for
jq '.number = 14 | .url = "https://github.com/o/f/pull/14" | .headRefName = "feat/ci14" | .statusCheckRollup = []' "$W_TMP/gh/pr-13.json" >"$W_TMP/gh/pr-14.json"
# reviews: the cache entry loses its review list (15) or only its total (16)
jq '.number = 15 | .url = "https://github.com/o/f/pull/15" | .headRefName = "feat/ci15"' "$W_TMP/gh/pr-14.json" >"$W_TMP/gh/pr-15.json"
jq '.number = 16 | .url = "https://github.com/o/f/pull/16" | .headRefName = "feat/ci16"' "$W_TMP/gh/pr-14.json" >"$W_TMP/gh/pr-16.json"
cp "$W_TMP/gh/reviews-7.json" "$W_TMP/gh/reviews-16.json"
for k in 13 14 15 16; do
    wlane "ci$k" solo '.pr = "https://github.com/o/f/pull/'"$k"'" | .definition = {pr: "merged", base: ""} | .nodes |= map_values(.status = "done" | .result = "pass")'
done
wtick
check_eq "100 checks, no total, no rollup: 30 shown, checks_total null, ci_state null" '30 null null' "$(wview ci13 '.flow.post | "\(.checks | length) \(.checks_total) \(.ci_state)"' | tr -d '"')"
check_eq "no total and no rollup: the next step is ci, unknown" '"ci" true' "$(wview ci13 '.next_step | .station, (.waits_for | test("CI state unknown"))' | tr '\n' ' ' | sed 's/ $//')"
check_eq "no checks at all: the next step goes past ci" 'false' "$(wview ci14 '.next_step.station == "ci"')"
jq '(.prs[] | objects | select(.number == 15)) |= del(.reviews, .reviewsTotal) | (.prs[] | objects | select(.number == 16)) |= del(.reviewsTotal)' \
    "$W_DIR/gh-facts.json" >"$W_DIR/gh-facts.json.new" && mv "$W_DIR/gh-facts.json.new" "$W_DIR/gh-facts.json"
: >"$W_TMP/gh/gh-fail"
wtick
rm -f "$W_TMP/gh/gh-fail"
check_eq "no review list in the cache: reviewers and fetched unknown, not 0" '{"decision":"APPROVED","by":[],"events":[],"reviewers_total":null,"reviews_fetched":null,"reviews_total":null}' "$(wview ci15 .flow.post.reviews)"
check_eq "a review list with no total: fetched 1, total null" '1 1 null' "$(wview ci16 '.flow.post.reviews | "\(.reviewers_total) \(.reviews_fetched) \(.reviews_total)"' | tr -d '"')"

rm -rf "${W_TMP:?}"
