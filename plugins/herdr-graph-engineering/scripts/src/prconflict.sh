#!/usr/bin/env bash
# src/prconflict.sh -- sourced by src/state.sh, src/gh.sh and src/standup.sh; not run by itself.
# PR_CONFLICT_JQ: the conflict mark of a pull request ("#12*") and its merge status (the colour of its
# number), one rule for the writer of each and its readers.
#   conflict_next($old)  a pull request as GitHub gives it now, $old its cached entry (or null): does it
#                        conflict with its base. GitHub says UNKNOWN for a short time after each push to
#                        the base: a known conflict of the same head commit stays until it answers
#   pr_conflict          the facts of a pull request (.facts.pr, an entry of .facts.mentioned): open and in
#                        conflict. A failed read (.error) keeps the last known answer
#   pr_status            what a pull request waits for: "ready" (open, no draft, GitHub can merge it now),
#                        "blocked" (open, no draft: a conflict, a check that failed or still runs, a review
#                        that is required or asks for changes), "draft", "merged", "closed", or null: not
#                        known. A mentioned pull request (.facts.mentioned) keeps only the word (.merge_status)
#   status_next($old)    pr_status for the cache, after .conflict is set: while GitHub works out mergeable, a
#                        "ready" of the same head commit stays
# The decisions of the engine and merge.sh read mergeable itself (src/state.sh conflicting), never these.
# shellcheck disable=SC2016,SC2034
PR_CONFLICT_JQ='def pr_conflict: (.state // "") == "OPEN" and (.conflict == true or (.conflict == null and (.mergeable // "") == "CONFLICTING"));
def conflict_next($old): if (.state // "") != "OPEN" then false elif .mergeable == "CONFLICTING" then true elif .mergeable == "MERGEABLE" then false
    else (($old | objects | pr_conflict) // false) and (.headRefOid // "") != "" and .headRefOid == $old.headRefOid end;
def pr_checks_pass: ((.checkState // "") | IN("", "SUCCESS")) and all((.checks | arrays | .[] | objects);
    if has("context") then .state == "SUCCESS" else .status == "COMPLETED" and (.conclusion | IN("SUCCESS", "NEUTRAL", "SKIPPED")) end);
def pr_status_now: if .state == "MERGED" then "merged" elif .state == "CLOSED" then "closed" elif .state != "OPEN" or .isDraft == null then null
    elif .isDraft then "draft"
    elif pr_conflict or ((.reviewDecision // "") | IN("REVIEW_REQUIRED", "CHANGES_REQUESTED")) or (pr_checks_pass | not) then "blocked"
    elif .mergeable == "MERGEABLE" then "ready" else null end;
def pr_status: pr_status_now // (if .state == "OPEN" then .merge_status else null end);
def status_next($old): pr_status_now // (if .state == "OPEN" and .isDraft == false and (($old | objects | .merge_status) // "") == "ready"
    and (.headRefOid // "") != "" and .headRefOid == $old.headRefOid then "ready" else null end);'
