#!/usr/bin/env bash
# src/ci.sh -- sourced by merge.sh; not run by itself.
# ci_verdict: the one place that decides whether a GitHub CI check of a pull request counts (plan
# G.3, M13). A check that did not pass counts as skipped when (1) GitHub never started it over
# billing (every annotation of its check run says so; automatic, always on), or (2) ignore-ci is on
# for the lane (session.sh setting ignore-ci, or the committed repository file). Every other check
# that did not pass blocks the merge. The local gate stays the gate. It changes only this plugin's
# merge check: a check GitHub itself requires (branch protection, a ruleset) still makes GitHub
# refuse the merge, and merge.sh reports that.
# Needs: $repo, gh_call (src/gh.sh), and setting_state (src/afk.sh).
# shellcheck disable=SC2154,SC2034  # $repo comes from merge.sh; merge.sh reads the CI_ results
# Sets CI_FAILED (names that block), CI_RUNNING (1 when every blocking one still runs), CI_SKIPPED
# (names with their reason, "lint (ignore-ci)" / "build (billing)") and CI_BILLED (names skipped for
# billing).

# did GitHub never start this job over billing? Only when every annotation of the check run says
# so: a job that ran and failed has others. An unreadable or empty answer is no.
billing_not_started() { # owner/repo, check run id
    local notes
    notes="$(cd "$repo" && gh_call api "repos/$1/check-runs/$2/annotations" 2>/dev/null </dev/null)" || return 1
    jq -e --arg m "The job was not started because recent account payments have failed or your spending limit needs to be increased" \
        'type == "array" and length > 0 and all(.[]; (.message // "") | startswith($m))' >/dev/null 2>&1 <<<"$notes"
}

ci_verdict() { # pr-json session repo-root lane
    local pj="$1" slug checks id verdict_of name ignore=0
    CI_FAILED="" CI_RUNNING=1 CI_SKIPPED="" CI_BILLED=""
    case "$(setting_state ignore-ci "$2" "$3" "$4" 2>/dev/null)" in "on"*) ignore=1 ;; esac
    # one line per check that did not pass: its check run's id when it is a failed job whose
    # annotations may say it never started (an Actions job's id is its check run's id), else "-";
    # "bad" when it failed, "run" while it has no verdict yet; its name
    checks="$(jq -r '(.statusCheckRollup // [])[] | select(if has("conclusion") or has("status")
            then (.status != "COMPLETED" or ((.conclusion // "") | IN("SUCCESS", "NEUTRAL", "SKIPPED") | not))
            else (.state != "SUCCESS") end)
        | [(if .status == "COMPLETED" and ((.conclusion // "") | IN("FAILURE", "STARTUP_FAILURE"))
              then [.detailsUrl // "" | capture("/(job|runs)/(?<id>[0-9]+)/?$").id][0] else null end // "-"),
           (if (.status == "COMPLETED") or ((.state // "") | IN("FAILURE", "ERROR")) then "bad" else "run" end),
           .name // .context // "check"] | @tsv' <<<"$pj")"
    slug="$(jq -r '.url // "" | capture("^https?://[^/]+/(?<r>[^/]+/[^/]+)/pull/").r' <<<"$pj" 2>/dev/null)"
    while IFS=$'\t' read -r id verdict_of name; do
        [ -n "$id" ] || continue
        if [ "$id" != - ] && [ -n "$slug" ] && billing_not_started "$slug" "$id"; then
            CI_BILLED="${CI_BILLED:+$CI_BILLED, }$name"
            CI_SKIPPED="${CI_SKIPPED:+$CI_SKIPPED, }$name (billing)"
        elif [ "$ignore" -eq 1 ]; then
            CI_SKIPPED="${CI_SKIPPED:+$CI_SKIPPED, }$name (ignore-ci)"
        else
            CI_FAILED="${CI_FAILED:+$CI_FAILED, }$name"
            [ "$verdict_of" = run ] || CI_RUNNING=0
        fi
    done <<<"$checks"
    return 0
}
