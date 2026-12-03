#!/usr/bin/env bash
# section-e2e-report.sh -- sourced by run-tests.sh; do not run standalone.
# End to end, through the real engine tick (tests/_e2e.sh): the lanes with no pull request of their
# own. investigate: the report is recorded, DONE, and it waits for the user's close (never closed by
# itself); plan: recorded, DONE, it waits for the user's close too (#751); review: the review, the user's yes, the
# post, closed; a review stack of 2 pull requests (make-review-stack.sh): both reviews, the
# cross check, the user's yes, one post per pull request, closed; adopt: the adopted agent's work, DONE, the user's close; a queued lane starts.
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
# a report-only lane with no pull request stays DONE under auto-close (#751): the user closes it
check "plan: done, it waits for the user's close" "done, waits for the user's close" "$t"
check "plan: never closed by itself" "done" "$(e2e_l p-pl .state)"
lane_close_fixture e2e "$E_REPO" p-pl >/dev/null 2>&1
e2e_happy p-pl "$t"

echo "== e2e report: review =="
e2e_lane p-rv review --input pr=https://github.com/o/r/pull/99 >/dev/null
e2e_tick p-rv >/dev/null
t="$(e2e_drive p-rv)"
check "review: the user is asked before the post" "DO p-rv ask approve: Post the review of https://github.com/o/r/pull/99?" "$t"
check "review: the post runs after the yes" "the user says yes to approve"$'\n'"step 3: post ends pass" "$(grep -A1 'says yes' <<<"$t")"
e2e_happy p-rv "$t"
check_absent "review: it never merges" "pr merge" "$(cat "$E_TMP/gh.log")"

echo "== e2e report: a review stack of 2 pull requests (make-review-stack.sh) =="
out="$(e2e make-review-stack --pr https://github.com/o/r/pull/97 --pr https://github.com/o/r/pull/98 --out "$E_TMP/p-rs.yaml" 2>&1)"
check "review stack: the generator writes the pattern file" "PATTERN FILE $E_TMP/p-rs.yaml" "$out"
check "review stack: the pattern file is valid" "PATTERN OK $E_TMP/p-rs.yaml" "$(e2e check-pattern "$E_TMP/p-rs.yaml" 2>&1)"
e2e_lane p-rs "$E_TMP/p-rs.yaml" >/dev/null
check "review stack: both reviews start at once" "STARTED p-rs review-1"$'\n'"STARTED p-rs review-2" "$(e2e_tick p-rs | grep '^STARTED' | sort)"
t="$(e2e_drive p-rs)"
check "review stack: the cross-PR check runs after both reviews" "step 2: review-2 ends pass"$'\n'"step 3: cross ends pass" "$(grep -E '^step [0-9]+: (review-2|cross) ends' <<<"$t")"
check "review stack: the user is asked before any post" "DO p-rs ask approve: Post the reviews of https://github.com/o/r/pull/97, https://github.com/o/r/pull/98?" "$t"
check "review stack: one post per pull request after the yes" "step 5: post-1 ends pass"$'\n'"step 6: post-2 ends pass" "$(sed -n '/says yes to approve/,$p' <<<"$t" | grep -E '^step [0-9]+: post-[0-9] ends')"
check_absent "review stack: no post before the user's yes" "post-" "$(sed -n '/says yes to approve/q;p' <<<"$t" | grep '^step')"
check "review stack: both posts are recorded" "2" "$(e2e_j p-rs '[.nodes | to_entries[] | select(.key | startswith("post-")) | select(.value.posted != null)] | length')"
e2e_happy p-rs "$t"
check_absent "review stack: it never merges" "pr merge" "$(cat "$E_TMP/gh.log")"

echo "== e2e report: adopt: the adopted agent's work, then the user's close =="
e2e_lane p-ad adopt >/dev/null
check "adopt: the work node runs" "STARTED p-ad work" "$(e2e_tick p-ad)"
t="$(e2e_drive p-ad 8)"
check "adopt: its RESULT is recorded by the engine" "recorded by the engine" "$(e2e_l p-ad '.history[]' | grep ' work done pass ')"
check "adopt: done, it waits for the user's close" "done" "$(e2e_l p-ad .state)"
check_absent "adopt: never still before done" "still:" "$t"
check "adopt: the user's close closes it" "closed" "$(lane_close_fixture e2e "$E_REPO" p-ad >/dev/null 2>&1; e2e_l p-ad .state)"

echo "== e2e report: a queued lane starts, then runs to done and the user's close =="
git -C "$E_REPO" branch feat/p-q main
e2e lane new --repo "$E_REPO" --lane p-q --pattern plan --idea "plan the queued thing" --owner graph --queued --after user \
    --branch feat/p-q --path "$E_TMP/wt-p-q" >/dev/null 2>&1
check "queued: the lane is queued" "queued" "$(e2e_l p-q .state)"
e2e lane set --repo "$E_REPO" --lane p-q --key after --value now >/dev/null 2>&1
check "queued: the engine starts it, the planner runs" "running" "$(e2e_tick p-q >/dev/null; e2e_l p-q .nodes.plan.status)"
t="$(e2e_drive p-q)"
check "queued: done, it waits for the user's close" "done" "$(e2e_l p-q .state)"
lane_close_fixture e2e "$E_REPO" p-q >/dev/null 2>&1
e2e_happy p-q "$t"

e2e_done
unset t out
