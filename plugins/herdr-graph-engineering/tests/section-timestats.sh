#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031,SC2016  # each runner sets PATH for its own subshell only; jq programs in single quotes
# section-timestats.sh -- sourced by run-tests.sh; do not run standalone.
# The panel's time view and stats (panel-ux PR 4): view.json carries complete numbers the engine
# counts over the whole lane file (src/view.sh): stats_window, each node's last 10 runs with
# runs_total, runs_hourly, answer_stats and entered_today; and lane.sh answer --by user|afk.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

T_TMP="$(mktemp -d)"
T_REPO="$T_TMP/repo"
git init -q -b main "$T_REPO" && git -C "$T_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
T_DIR="$T_REPO/.git/herdr-graph"
mkdir -p "$T_TMP/gh"
echo '{}' >"$T_TMP/state.json"
# a fixed clock in UTC: 2026-06-15T14:30:00Z; today starts 00:00Z, the hour 14:00Z, the 12 hours at 03:00Z
T_NOW=1781533800
tn() { local s="$1"; shift; (cd "$T_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$T_TMP" GH_STUB_DIR="$T_TMP/gh" NO_COLOR=1 TZ=UTC HERDR_GRAPH_CLOCK="$T_NOW" && gh_run "$s" "$@"); }
# a lane with a paused open state (the tick starts nothing), then its file changed by a jq program
tlane() { # lane jq-program
    tn lane new --repo "$T_REPO" --lane "$1" --pattern solo --idea x --gate true >/dev/null
    tn engine pause --repo "$T_REPO" --lane "$1" --text "test fixture" >/dev/null 2>&1
    yq -o=json '.' "$T_DIR/$1.yaml" | jq "$2" | yq -P -o=yaml '.' >"$T_DIR/$1.yaml.new" && mv "$T_DIR/$1.yaml.new" "$T_DIR/$1.yaml"
}
tview() { jq -c --arg l "$1" ".[] | select(.lane == \$l) | $2" "$T_DIR/view.json"; }

echo "== timestats: lane.sh answer --by records who answered =="
tlane by '.'
for i in 1 2 3; do tn lane ask --person access --repo "$T_REPO" --lane by --text "q$i" >/dev/null; done
# question 2 is one of an older release, with no reason: the orchestrator may answer it
yq -i 'del(.questions[1].person)' "$T_DIR/by.yaml"
tn lane answer --repo "$T_REPO" --lane by --id 1 --text yes >/dev/null
tn lane answer --repo "$T_REPO" --lane by --id 2 --by afk --text yes >/dev/null
out="$(tn lane answer --repo "$T_REPO" --lane by --id 3 --by robot --text yes 2>&1)"; rc=$?
check_rc "an unknown --by is refused" 2 "$rc"
check "it names the values" "--by must be user or orchestrator" "$out"
check_eq "the default author is the user; --by afk of an old call is the orchestrator" "user orchestrator null" "$(yq -r '[.questions[] | .answered_by // "null"] | join(" ")' "$T_DIR/by.yaml")"

echo "== timestats: answer_stats counts every question answered today, never a sample =="
# 25 answered by the user today (waits 60 s to 1500 s), 3 by AFK, 2 old answers with no author,
# one withdrawn today, one answered yesterday
tlane qa '.questions = (
    [range(1; 26) as $i | {id: $i, text: "q\($i)", at: "2026-06-15T10:00:00Z", asked_at: "2026-06-15T10:00:00Z",
        answer: "yes", answered_at: ("2026-06-15T10:00:00Z" | fromdate + 60 * $i | todate), answered_by: "user"}]
  + [range(26; 29) as $i | {id: $i, text: "q\($i)", at: "2026-06-15T11:00:00Z", asked_at: null, answer: "yes", answered_at: "2026-06-15T11:05:00Z", answered_by: "afk"}]
  + [range(29; 31) as $i | {id: $i, text: "q\($i)", at: "2026-06-15T09:00:00Z", asked_at: "2026-06-15T09:00:00Z", answer: "yes", answered_at: "2026-06-15T09:10:00Z"}]
  + [{id: 31, text: "q31", at: "2026-06-15T08:00:00Z", asked_at: "2026-06-15T08:00:00Z", answer: "(withdrawn)", withdrawn: true, answered_at: "2026-06-15T08:30:00Z"}]
  + [{id: 32, text: "q32", at: "2026-06-14T08:00:00Z", asked_at: "2026-06-14T08:00:00Z", answer: "yes", answered_at: "2026-06-14T09:00:00Z", answered_by: "user"}])'
# 520 user answers today: 500 waits are sent with the total
tlane qb '.questions = [range(1; 521) as $i | {id: $i, text: "q\($i)", at: "2026-06-15T01:00:00Z", asked_at: null,
    answer: "yes", answered_at: ("2026-06-15T01:00:00Z" | fromdate + $i | todate), answered_by: "user"}]'
tn engine tick --repo "$T_REPO" >/dev/null 2>&1
check_eq "stats_window: local midnight, the hour, 12 hours" '{"day_start":1781481600,"hour_start":1781532000,"hours":12}' "$(tview qa .stats_window)"
check_eq "25 answers by the user today, no cap at 20" "25" "$(tview qa .answer_stats.answered_user)"
check_eq "each of their 25 waits, sorted" "25 60 1500" "$(tview qa '.answer_stats.wait_s_user | "\(length) \(.[0]) \(.[-1])"' | tr -d '"')"
check_eq "3 AFK answers" "3" "$(tview qa .answer_stats.answered_afk)"
check_eq "2 answers with no author recorded" "2" "$(tview qa .answer_stats.answered_unknown)"
check_eq "a withdrawn question counts as withdrawn, not as an answer" "1" "$(tview qa .answer_stats.withdrawn)"
check_eq "no wait_total when every wait is sent" "null" "$(tview qa .answer_stats.wait_total)"
check_eq "520 waits: 500 sent, with wait_total 520" "500 520 520" "$(tview qb '.answer_stats | "\(.wait_s_user | length) \(.wait_total) \(.answered_user)"' | tr -d '"')"
check_eq "a lane answered today through lane.sh counts it by author" "1 1" "$(tview by '.answer_stats | "\(.answered_user) \(.answered_afk)"' | tr -d '"')"

echo "== timestats: each node's runs, runs_total and runs_hourly come from the whole history =="
# 14 runs of impl: 4 earlier today (05:10, 07:10, 09:10, 11:10) and 10 in the last hour, the last one running
tlane rn '.history += (
    [5, 7, 9, 11] | map("2026-06-15T\(if . < 10 then "0\(.)" else "\(.)" end):10:00Z") | map(., .) | to_entries
    | map(if .key % 2 == 0 then "\(.value) impl running" else "\(.value | sub(":10:"; ":20:")) impl done fail" end))
  + ([range(0; 10)] | map("2026-06-15T14:\(if . < 1 then "00" else "\(. * 3)" end):00Z") | to_entries
    | map(["\(.value) impl running"] + (if .key < 9 then ["\(.value | sub(":00Z$"; ":30Z")) impl done pass"] else [] end)) | add)
  | .nodes.impl.status = "running"'
tn engine tick --repo "$T_REPO" >/dev/null 2>&1
check_eq "runs_total counts all 14 runs" "14" "$(tview rn '.nodes[] | select(.node == "impl") | .runs_total')"
check_eq "runs keeps the last 10, newest first" '10 {"n":14,"s":"2026-06-15T14:27:00Z","e":null,"result":"running","cause":""} {"n":5,"s":"2026-06-15T14:00:00Z","e":"2026-06-15T14:00:30Z","result":"pass","cause":""}' \
    "$(tview rn '.nodes[] | select(.node == "impl") | .runs | "\(length) \(.[0] | tojson) \(.[-1] | tojson)"' | jq -r .)"
check_eq "runs_hourly: the 4 earlier runs in their own hours, 10 in this one" "[0,0,1,0,1,0,1,0,1,0,0,10]" "$(tview rn .runs_hourly)"
check_eq "a node that never ran: no runs" "0 []" "$(tview rn '.nodes[] | select(.node == "tests") | "\(.runs_total) \(.runs)"' | jq -r .)"

echo "== timestats: entered_today lists each end state the lane entered today =="
tlane em '.state = "done" | .history += ["2026-06-14T20:00:00Z state landable -> merged: test", "2026-06-15T09:00:00Z state merged -> done: test"]'
tlane dc '.state = "done" | .history += ["2026-06-15T08:00:00Z state landable -> done: test", "2026-06-15T10:00:00Z lane closed (close permission: test)", "2026-06-15T10:00:01Z state done -> closed: test (lane close writes both lines)"]'
tlane nt '.history += ["2026-06-14T08:00:00Z state working -> done: test", "2026-06-15T08:00:00Z state done -> working: test"]'
tn engine tick --repo "$T_REPO" >/dev/null 2>&1
check_eq "merged yesterday, done today: one entry" '[{"to":"done","at":"2026-06-15T09:00:00Z"}]' "$(tview em .entered_today)"
check_eq "done then closed today: two entries" '[{"to":"done","at":"2026-06-15T08:00:00Z"},{"to":"closed","at":"2026-06-15T10:00:00Z"}]' "$(tview dc .entered_today)"
check_eq "no end state entered today: none" "[]" "$(tview nt .entered_today)"

echo "== timestats: an open question carries its at time (the overview strip's oldest ask) =="
tn lane ask --person access --repo "$T_REPO" --lane nt --text "open one" >/dev/null
tn engine tick --repo "$T_REPO" >/dev/null 2>&1
check "the open question has at" "Z" "$(tview nt '.questions[0].at')"

echo "== timestats: one run of a node is one run, also when its running record is written twice =="
# the documented gate start: lane.sh node --status running --tab, then gate.sh start records running
# again with its run number (the same run: lane.sh keeps .run and counts .runs once)
tlane gs '.history += ["2026-06-15T13:00:00Z tests running tab t9", "2026-06-15T13:00:05Z tests running - run 17815284051234",
    "2026-06-15T13:20:00Z tests done pass EXIT=0",
    "2026-06-15T13:30:00Z impl running", "2026-06-15T13:35:00Z impl waiting", "2026-06-15T13:40:00Z impl running", "2026-06-15T13:45:00Z impl running - again",
    "2026-06-15T13:50:00Z impl done pass"]'
tn engine tick --repo "$T_REPO" >/dev/null 2>&1
check_eq "the gate ran once: one run, from its first running record to its end" '1 [{"n":1,"s":"2026-06-15T13:00:00Z","e":"2026-06-15T13:20:00Z","result":"pass","cause":""}]' \
    "$(tview gs '.nodes[] | select(.node == "tests") | "\(.runs_total) \(.runs | tojson)"' | jq -r .)"
check_eq "a run reset to waiting ends with no record; running after it is a new run, a second running record is not" \
    '2 [{"n":2,"s":"2026-06-15T13:40:00Z","e":"2026-06-15T13:50:00Z","result":"pass","cause":""},{"n":1,"s":"2026-06-15T13:30:00Z","e":null,"result":"unknown","cause":""}]' \
    "$(tview gs '.nodes[] | select(.node == "impl") | "\(.runs_total) \(.runs | tojson)"' | jq -r .)"
check_eq "runs_hourly counts 3 starts at 13:00, not 5" "[0,0,0,0,0,0,0,0,0,0,3,0]" "$(tview gs .runs_hourly)"
# the same sequence through lane.sh itself: its runs counter and the view agree
tlane gl '.'
tn lane node --repo "$T_REPO" --lane gl --node tests --status running --tab t1 >/dev/null 2>&1
tn lane node --repo "$T_REPO" --lane gl --node tests --status running --note "run 42" >/dev/null 2>&1
tn engine tick --repo "$T_REPO" >/dev/null 2>&1
check_eq "lane.sh counts one run; the view too" "1 1" "$(yq -r '.nodes.tests.runs' "$T_DIR/gl.yaml") $(tview gl '.nodes[] | select(.node == "tests") | .runs_total')"

echo "== timestats: a restart after a question is a new run (panel-time review round 3) =="
# through lane.sh: impl starts, asks, its agent is gone; the answer returns impl to waiting; impl starts again
tlane qr '.'
tn lane node --repo "$T_REPO" --lane qr --node impl --status running >/dev/null 2>&1
tn lane ask --person access --repo "$T_REPO" --lane qr --node impl --text "which db?" >/dev/null 2>&1
tn lane answer --repo "$T_REPO" --lane qr --text postgres >/dev/null 2>&1
check_eq "the answer returns the stopped node to waiting" "waiting" "$(yq -r '.nodes.impl.status' "$T_DIR/qr.yaml")"
check "the history records it as a status line" "impl waiting" "$(yq -r '.history[]' "$T_DIR/qr.yaml")"
tn lane node --repo "$T_REPO" --lane qr --node impl --status running >/dev/null 2>&1
tn engine tick --repo "$T_REPO" >/dev/null 2>&1
check_eq "lane.sh counts two runs; the view too" "2 2" "$(yq -r '.nodes.impl.runs' "$T_DIR/qr.yaml") $(tview qr '.nodes[] | select(.node == "impl") | .runs_total')"
check_eq "the first run has no end: unknown; the second runs" '["running","unknown"]' "$(tview qr '[.nodes[] | select(.node == "impl") | .runs[].result]')"
# a live agent: the answer returns the node to running (the same run); a later running record is no restart
tlane ql '.'
tn lane node --repo "$T_REPO" --lane ql --node impl --status running --agent claude-ql >/dev/null 2>&1
tn lane ask --person access --repo "$T_REPO" --lane ql --node impl --text "which db?" >/dev/null 2>&1
echo '{"agents": {"a1": {"name": "claude-ql"}}}' >"$T_TMP/state.json"
tn lane answer --repo "$T_REPO" --lane ql --text postgres >/dev/null 2>&1
check_eq "a live agent: the answer returns the node to running" "running" "$(yq -r '.nodes.impl.status' "$T_DIR/ql.yaml")"
check_absent "a live agent: no waiting line" "impl waiting" "$(yq -r '.history[]' "$T_DIR/ql.yaml")"
tn lane node --repo "$T_REPO" --lane ql --node impl --status running --note "running again" >/dev/null 2>&1
echo '{}' >"$T_TMP/state.json"
tn engine tick --repo "$T_REPO" >/dev/null 2>&1
check_eq "a live answer, then a running record: lane.sh and the view count one run" "1 1" "$(yq -r '.nodes.impl.runs' "$T_DIR/ql.yaml") $(tview ql '.nodes[] | select(.node == "impl") | .runs_total')"
# a withdrawal with the agent gone: the same waiting line, so the next start is a new run
tlane qw '.'
tn lane node --repo "$T_REPO" --lane qw --node impl --status running --agent claude-qw >/dev/null 2>&1
tn lane ask --person access --repo "$T_REPO" --lane qw --node impl --text "which db?" >/dev/null 2>&1
tn lane withdraw --repo "$T_REPO" --lane qw --id 1 --reason "not needed" >/dev/null 2>&1
check "a withdrawal with the agent gone writes the waiting line" "impl waiting" "$(yq -r '.history[]' "$T_DIR/qw.yaml")"
tn lane node --repo "$T_REPO" --lane qw --node impl --status running >/dev/null 2>&1
tn engine tick --repo "$T_REPO" >/dev/null 2>&1
check_eq "a withdrawal, then a start: two runs" "2 2" "$(yq -r '.nodes.impl.runs' "$T_DIR/qw.yaml") $(tview qw '.nodes[] | select(.node == "impl") | .runs_total')"
# an older history (before the waiting line): a question between two running records proves no stop
# (the agent may have stayed live), so the view keeps one run, as lane.sh could not tell either
tlane qo '.history += ["2026-06-15T13:00:00Z impl running", "2026-06-15T13:05:00Z question from impl: which db?",
    "2026-06-15T13:10:00Z answer: postgres", "2026-06-15T13:20:00Z impl running - again", "2026-06-15T13:40:00Z impl done pass"]'
tn engine tick --repo "$T_REPO" >/dev/null 2>&1
check_eq "an older history: a question alone proves no restart: one run" \
    '1 [{"n":1,"s":"2026-06-15T13:00:00Z","e":"2026-06-15T13:40:00Z","result":"pass","cause":""}]' \
    "$(tview qo '.nodes[] | select(.node == "impl") | "\(.runs_total) \(.runs | tojson)"' | jq -r .)"
check_eq "an older history: one start in its hour" "1" "$(tview qo '.runs_hourly[10]')"

echo "== timestats: local midnight and the hour on clock-change days =="
# tz_window TZ CLOCK: the stats_window of a view the engine writes with that zone and clock
tz_window() {
    (cd "$T_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$T_TMP" GH_STUB_DIR="$T_TMP/gh" NO_COLOR=1 TZ="$1" HERDR_GRAPH_CLOCK="$2" && gh_run engine tick --repo "$T_REPO" >/dev/null 2>&1)
    tview gs '.stats_window | "\(.day_start) \(.hour_start)"' | tr -d '"'
}
if [ -f /usr/share/zoneinfo/America/New_York ] && [ -f /usr/share/zoneinfo/Australia/Lord_Howe ]; then
    # New York, 2026-03-08 (EST to EDT at 02:00): at 12:00 EDT midnight is 05:00Z, not 04:00Z
    check_eq "spring forward: midnight at the offset of midnight" "1772946000 1772985600" "$(tz_window America/New_York 1772985600)"
    # 03:30 EDT, the first hour after the change: the hour starts at 07:00Z
    check_eq "spring forward: the hour after the change" "1772946000 1772953200" "$(tz_window America/New_York 1772955000)"
    # New York, 2026-11-01 (EDT to EST at 02:00): at 11:00 EST midnight is 04:00Z, not 05:00Z
    check_eq "fall back: midnight at the offset of midnight" "1793505600 1793548800" "$(tz_window America/New_York 1793548800)"
    # Lord Howe, 2026-04-05 (+11 to +10:30 at 02:00): at 12:00 +10:30 midnight is 13:00Z the day before
    check_eq "a 30 minute change: midnight at +11" "1775307600 1775352600" "$(tz_window Australia/Lord_Howe 1775352600)"
    # 01:40 +10:30, ten minutes after the change: the hour the clock shows began at 01:00 +10:30 (14:30Z)
    check_eq "a 30 minute change: the hour is the one the clock shows now" "1775307600 1775313000" "$(tz_window Australia/Lord_Howe 1775315400)"
else
    echo "SKIP the clock-change cases: no tz database"
fi

rm -rf "${T_TMP:?}"
