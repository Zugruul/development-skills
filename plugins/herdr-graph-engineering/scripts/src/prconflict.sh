#!/usr/bin/env bash
# src/prconflict.sh -- sourced by src/state.sh, src/gh.sh and src/standup.sh; not run by itself.
# PR_CONFLICT_JQ: the conflict mark of a pull request ("#12*"), one rule for its writer and its readers.
#   conflict_next($old)  a pull request as GitHub gives it now, $old its cached entry (or null): does it
#                        conflict with its base. GitHub says UNKNOWN for a short time after each push to
#                        the base: a known conflict of the same head commit stays until it answers
#   pr_conflict          the facts of a pull request (.facts.pr, an entry of .facts.mentioned): open and in
#                        conflict. A failed read (.error) keeps the last known answer
# The decisions of the engine and merge.sh read mergeable itself (src/state.sh conflicting), never this.
# shellcheck disable=SC2016,SC2034
PR_CONFLICT_JQ='def pr_conflict: (.state // "") == "OPEN" and (.conflict == true or (.conflict == null and (.mergeable // "") == "CONFLICTING"));
def conflict_next($old): if (.state // "") != "OPEN" then false elif .mergeable == "CONFLICTING" then true elif .mergeable == "MERGEABLE" then false
    else (($old | objects | pr_conflict) // false) and (.headRefOid // "") != "" and .headRefOid == $old.headRefOid end;'
