#!/usr/bin/env bash
# section-viewslim.sh -- sourced by run-tests.sh; do not run standalone.
# The panel's slim view (src/view.sh view_slim, engine.sh write_view): view-panel.json beside
# view.json holds every lane, a CLOSED lane only as the summary its row draws; view.json, which every
# script reads, keeps the full records; a tick that changed nothing still skips with the new file there.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

VS_TMP="$(mktemp -d)"
SC="$PLUGIN/scripts"

echo "== viewslim: the slim form of 200 closed lanes =="
# 200 CLOSED lanes with the heavy fields of a real one (audit, decisions, flow, full nodes, PR checks),
# and 3 open lanes
jq -cn '
  def audit: [range(0; 69) | "2026-12-01T10:\(. % 60):00Z node impl: a line of the lane history that the audit tab shows, about eighty"];
  def node($n; $k): {node: $n, status: "done", agent: "impl-agent", ref: "abc1234", result: "pass", needs: ["plan"], retries: 1,
    progress: "a progress line of some length", gate: {ok: 120, fail: 0, last: "SECTION x 3s ok"},
    runs: [range(0; $k) | {s: "2026-12-01T10:\(10 + .):00Z", e: "2026-12-01T10:\(30 + .):00Z", result: "pass", n: ., cause: "a retry cause line that says why"}], runs_total: 12};
  def node($n): node($n; 3);
  def pr: {number: 7, url: "https://example.invalid/pr/7", state: "MERGED", isDraft: false, reviewDecision: "", mergedAt: "2026-12-01T11:00:00Z",
    headRefOid: "2a0f75ac03d202bec27e56d2ed04ec233a93c9f8", checks: [range(0; 9) | {name: "tests \(.)/8", status: "COMPLETED", conclusion: (if . == 0 then "FAILURE" else "SUCCESS" end), detailsUrl: "https://example.invalid/run/\(.)"}]};
  [range(0; 200) | {view_version: 1, lane: "old-\(.)", repo: "/r", root: "/r", pattern_name: "pair", section: "closed", state: "closed",
     branch: "feat/old-\(.)", owner: "graph", idea: ("an idea " * 40), why: ("closed: the reason " * 30), question: "", question_live: false,
     questions: [{id: 1, node: "plan", kind: "approval", answer: "yes", text: ("q " * 50)}], attention: [], recent: [range(0; 20) | "2026-12-01T10:00:00Z a recent line"],
     closed: "2026-12-01T12:00:00Z", lane_file: "/r/.git/herdr-graph/closed/old-\(.).yaml", prs: [pr],
     nodes: [node("plan"), node("impl"; (if . == 3 then 12 else 3 end)), node("review"), node("gate")], audit: audit, history: 69,
     decisions: [range(0; 10) | {id: ., at: "2026-12-01T10:00:00Z", tier: 2, class: "merge", node: "impl", what: "a decision", why: "its reason, a sentence long"}],
     decisions_total: 10, flow: {states: [range(0; 20) | {state: "working", since: "2026-12-01T10:00:00Z", until: null}], post: {pr: null, events: [], checks: []}},
     stats_window: {day_start: 1, hour_start: 2, hours: 12}, runs_hourly: [0,0,0,0,0,0,0,0,0,0,0,1],
     answer_stats: {answered_user: 1, answered_afk: 0, answered_unknown: 0, withdrawn: 0, wait_s_user: [30]}, entered_today: [],
     costs: {schema: 1, at: "2026-12-01T12:00:00Z", until: null, total: {cost: 1.5, tokens: {input: 1}}, runs: [range(0; 8) | {node: "impl", n: ., cost: 0.1}]}}]
  + [range(0; 3) | {view_version: 1, lane: "open-\(.)", repo: "/r", root: "/r", pattern_name: "pair", section: "working", audit: audit, nodes: [node("impl")]}]' >"$VS_TMP/view.json"
# shellcheck source=/dev/null  # read in a subshell: what it sets stays there
out="$( (source "$SC/src/view.sh" && view_slim "$VS_TMP/view.json") 2>&1)"
printf '%s' "$out" >"$VS_TMP/view-panel.json"
full_b="$(wc -c <"$VS_TMP/view.json" | tr -d ' ')"
slim_b="$(wc -c <"$VS_TMP/view-panel.json" | tr -d ' ')"
closed_b="$(jq -c '[.[] | select(.section == "closed")]' "$VS_TMP/view-panel.json" 2>/dev/null | wc -c | tr -d ' ')"
check_eq "view_slim keeps every lane" "203" "$(jq 'length' <<<"$out" 2>&1)"
check "the slim view is at most a fifth of the full one ($slim_b of $full_b bytes)" "small" "$([ "$slim_b" -gt 0 ] && [ $((slim_b * 5)) -le "$full_b" ] && echo small || echo "$slim_b of $full_b")"
check "200 closed lanes take at most 2500 bytes each ($closed_b bytes)" "small" "$([ "$closed_b" -gt 2 ] && [ "$closed_b" -le 500000 ] && echo small || echo "$closed_b")"
check_eq "an open lane is the same in both files" "$(jq -c '.[] | select(.lane == "open-1")' "$VS_TMP/view.json")" "$(jq -c '.[] | select(.lane == "open-1")' <<<"$out" 2>&1)"
jq -c 'map(select(.lane == "old-1") | .data = {tags: ["baa"]})' "$VS_TMP/view.json" >"$VS_TMP/marked.json"
# shellcheck source=/dev/null  # read in a subshell: what it sets stays there
marked="$( (source "$SC/src/view.sh" && view_slim "$VS_TMP/marked.json") 2>&1)"
check_eq "a closed lane keeps its data mark (the panel locks its streams by it)" '{"tags":["baa"]}' "$(jq -c '.[0].data' <<<"$marked" 2>&1)"
check_eq "a closed lane is marked slim" "true" "$(jq -c '[.[] | select(.section == "closed") | .slim == true] | all' <<<"$out" 2>&1)"
check_eq "a closed lane has no audit, decisions, flow or recent history" "[]" \
    "$(jq -c '[.[] | select(.section == "closed") | keys[] | select(. == "audit" or . == "decisions" or . == "flow" or . == "history")] | unique' <<<"$out" 2>&1)"
check_eq "its row: name, pattern, repo, closed time, branch, lane file" "old-3 pair /r /r 2026-12-01T12:00:00Z feat/old-3 /r/.git/herdr-graph/closed/old-3.yaml" \
    "$(jq -r '.[] | select(.lane == "old-3") | "\(.lane) \(.pattern_name) \(.repo) \(.root) \(.closed) \(.branch) \(.lane_file)"' <<<"$out" 2>&1)"
check_eq "its PR: number, link, state and only the checks that do not pass (1 failed of 9)" '{"number":7,"url":"https://example.invalid/pr/7","state":"MERGED","isDraft":false,"reviewDecision":"","mergedAt":"2026-12-01T11:00:00Z","checks":[{"name":"tests 0/8","status":"COMPLETED","conclusion":"FAILURE"}]}' \
    "$(jq -c '.[] | select(.lane == "old-3") | .prs[0]' <<<"$out" 2>&1)"
# the stats popup's failed checks: a roll-up string stays; a status context keeps its state, never a null status
printf '%s' '[{"lane":"c","section":"closed","prs":[{"number":1,"checks":"fail"},{"number":2,"checks":[{"context":"ci/x","state":"ERROR","targetUrl":"u"},{"context":"ci/y","state":"SUCCESS"},{"name":"p","status":"IN_PROGRESS","conclusion":null},{"name":"n","status":"COMPLETED","conclusion":"NEUTRAL"},{"name":"k","status":"COMPLETED","conclusion":"SKIPPED"}]}]}]' >"$VS_TMP/checks.json"
# shellcheck source=/dev/null  # read in a subshell: what it sets stays there
check_eq "its PR checks: the roll-up stays, a failed context and a pending run stay, the passing ones go" '["fail",[{"context":"ci/x","state":"ERROR"},{"name":"p","status":"IN_PROGRESS"}]]' \
    "$( (source "$SC/src/view.sh" && view_slim "$VS_TMP/checks.json") 2>&1 | jq -c '[.[0].prs[].checks]' 2>&1)"
check_eq "its reason and idea are short (200 characters)" "200 200" "$(jq -r '.[] | select(.lane == "old-3") | "\(.why | length) \(.idea | length)"' <<<"$out" 2>&1)"
check_eq "its last recent line only (the panel's change mark)" "1" "$(jq -r '.[] | select(.lane == "old-3") | .recent | length' <<<"$out" 2>&1)"
check_eq "its answered questions are gone" "0" "$(jq -r '.[] | select(.lane == "old-3") | .questions | length' <<<"$out" 2>&1)"
check_eq "its nodes keep the run times of the slow mark: the newest 10 of 12, as view.json's reader keeps" '{"node":"impl","status":"done","runs_total":12,"runs":10,"first":{"s":"2026-12-01T10:10:00Z","e":"2026-12-01T10:30:00Z","result":"pass"},"last":"2026-12-01T10:19:00Z"}' \
    "$(jq -c '.[] | select(.lane == "old-3") | .nodes[1] | {node, status, runs_total, runs: (.runs | length), first: .runs[0], last: .runs[-1].s}' <<<"$out" 2>&1)"
check_eq "its stats fields stay" '[{"day_start":1,"hour_start":2,"hours":12},12,[30],[]]' \
    "$(jq -c '.[] | select(.lane == "old-3") | [.stats_window, (.runs_hourly | length), .answer_stats.wait_s_user, .entered_today]' <<<"$out" 2>&1)"
check_eq "its costs keep the totals only" '{"schema":1,"at":"2026-12-01T12:00:00Z","until":null,"total":{"cost":1.5,"tokens":{"input":1}}}' \
    "$(jq -c '.[] | select(.lane == "old-3") | .costs' <<<"$out" 2>&1)"
# shellcheck source=/dev/null  # read in a subshell: what it sets stays there
check_rc "a file that is not a JSON array: view_slim fails" 1 "$(printf '{' >"$VS_TMP/bad.json"; (source "$SC/src/view.sh" && view_slim "$VS_TMP/bad.json") >/dev/null 2>&1; echo $?)"

echo "== viewslim: a tick writes both files =="
VR="$VS_TMP/repo"
git init -q -b main "$VR" && git -C "$VR" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
vg() { local s="$1"; shift; (cd "$VR" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$VS_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$VS_TMP/config" XDG_STATE_HOME="$VS_TMP/state" bash "$SC/$s.sh" "$@"); }
printf '{"agents":{},"workspaces":[{"workspace_id":"w1","worktree":{"repo_root":"%s"}}]}' "$VR" >"$VS_TMP/state.json"
VD="$(git -C "$VR" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
vg lane new --repo "$VR" --lane live-one --pattern investigate --idea a >/dev/null
vg lane new --repo "$VR" --lane gone-one --pattern investigate --idea b >/dev/null
lane_close_fixture vg "$VR" gone-one >/dev/null
vg engine tick --repo "$VR" >/dev/null 2>&1
check "the tick writes view-panel.json" "1" "$([ -s "$VD/view-panel.json" ] && echo 1 || echo 0)"
check_eq "view-panel.json: the closed lane is slim, the open one is not" "gone-one:true live-one:false" \
    "$(jq -r '[.[] | "\(.lane):\(.slim == true)"] | sort | join(" ")' "$VD/view-panel.json" 2>&1)"
check_eq "view.json keeps the closed lane's full record (its history and nodes)" "false true" \
    "$(jq -r '.[] | select(.lane == "gone-one") | "\(.slim == true) \(has("history") and has("nodes") and has("audit"))"' "$VD/view.json" 2>&1)"
# every script reader reads view.json: status.sh --json gives the full closed record
check_eq "status.sh --json gives the full closed record" "true" \
    "$(vg status --repo "$VR" --json --cached 2>/dev/null | jq -r '[.[] | select(.lane == "gone-one") | has("audit") and (.slim != true)] | all and length == 1' 2>&1)"
# skip_init: a view-panel.json written after the stamp is the tick's own output, not a change
check_eq "skip_init: a new view-panel.json alone is no change" "1" \
    "$( (cd "$VR" && XDG_STATE_HOME="$VS_TMP/state" XDG_CONFIG_HOME="$VS_TMP/config" bash -c 'source "$1"; skip_init "$2"; sleep 1; touch "$2/view-panel.json" "$2/view.json"; skip_init "$2"; printf %s "$SKIP_SAME"' _ "$SC/src/tickskip.sh" "$VD") 2>&1)"

rm -rf "${VS_TMP:?}"
