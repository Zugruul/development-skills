#!/usr/bin/env bash
# section-e2e-report.sh -- sourced by run-tests.sh; do not run standalone.
# End to end, through the real engine tick (tests/_e2e.sh): the lanes with no pull request of their
# own. investigate: the report is recorded, DONE, and it waits for the user's close (never closed by
# itself); plan: recorded, DONE, closed under auto-close; review: the review, the user's yes, the
# post, closed; adopt: the adopted agent's work, DONE, the user's close; a queued lane starts.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_e2e.sh
. "$HERE/_e2e.sh"
e2e_init
e2e session autodone on >/dev/null; e2e session autoclose on >/dev/null

echo "== e2e report: investigate =="
e2e_lane p-inv investigate >/dev/null
check "investigate: the investigator starts" "STARTED p-inv investigate" "$(e2e_tick p-inv)"
t="$(e2e_drive p-inv)"
check "investigate: done, it waits for the user's close" "done, waits for the user's close" "$t"
check "investigate: never closed by itself" "done" "$(e2e_l p-inv .state)"
check_absent "investigate: never still before done" "still:" "$t"
check "investigate: its report is recorded by the engine" "recorded by the engine" "$(e2e_l p-inv '.history[]' | grep ' investigate done pass ')"
check "investigate: the user's close closes it" "closed" "$(lane_close_fixture e2e "$E_REPO" p-inv >/dev/null 2>&1; e2e_l p-inv .state)"

echo "== e2e report: plan =="
e2e_lane p-pl plan >/dev/null
e2e_tick p-pl >/dev/null
t="$(e2e_drive p-pl)"
e2e_happy p-pl "$t"

echo "== e2e report: review =="
e2e_lane p-rv review --input pr=https://github.com/o/r/pull/99 >/dev/null
e2e_tick p-rv >/dev/null
t="$(e2e_drive p-rv)"
check "review: the user is asked before the post" "DO p-rv ask approve: Post the review of https://github.com/o/r/pull/99?" "$t"
check "review: the post runs after the yes" "the user says yes to approve"$'\n'"step 3: post ends pass" "$(grep -A1 'says yes' <<<"$t")"
e2e_happy p-rv "$t"
check_absent "review: it never merges" "pr merge" "$(cat "$E_TMP/gh.log")"

echo "== e2e report: adopt: the adopted agent's work, then the user's close =="
e2e_lane p-ad adopt >/dev/null
check "adopt: the work node runs" "STARTED p-ad work" "$(e2e_tick p-ad)"
t="$(e2e_drive p-ad 8)"
check "adopt: its RESULT is recorded by the engine" "recorded by the engine" "$(e2e_l p-ad '.history[]' | grep ' work done pass ')"
check "adopt: done, it waits for the user's close" "done" "$(e2e_l p-ad .state)"
check_absent "adopt: never still before done" "still:" "$t"
check "adopt: the user's close closes it" "closed" "$(lane_close_fixture e2e "$E_REPO" p-ad >/dev/null 2>&1; e2e_l p-ad .state)"

echo "== e2e report: a queued lane starts, then runs to closed =="
git -C "$E_REPO" branch feat/p-q main
e2e lane new --repo "$E_REPO" --lane p-q --pattern plan --idea "plan the queued thing" --owner graph --queued --after user \
    --branch feat/p-q --path "$E_TMP/wt-p-q" >/dev/null 2>&1
check "queued: the lane is queued" "queued" "$(e2e_l p-q .state)"
e2e lane set --repo "$E_REPO" --lane p-q --key after --value now >/dev/null 2>&1
check "queued: the engine starts it, the planner runs" "running" "$(e2e_tick p-q >/dev/null; e2e_l p-q .nodes.plan.status)"
t="$(e2e_drive p-q)"
e2e_happy p-q "$t"

e2e_done
unset t out
