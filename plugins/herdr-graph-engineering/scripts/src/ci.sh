#!/usr/bin/env bash
# src/ci.sh -- sourced by merge.sh and engine.sh (ci_hold); not run by itself.
# ci_verdict: the one place that decides whether a GitHub CI check of a pull request counts (plan
# G.3, M13). A check that did not pass counts as skipped when (1) GitHub never started it over
# billing (every annotation of its check run says so; automatic, always on), or (2) ignore-ci is on
# for the lane (session.sh setting ignore-ci, or the committed repository file), or (3) ignore-ci has
# no explicit value and a set gate-policy's remote part does not wait for CI (gp_ci_ignored,
# src/gatepolicy.sh; the reason is then "(gate-policy)"). Every other check
# that did not pass blocks the merge. The local gate stays the gate. It changes only this plugin's
# merge check: a check GitHub itself requires (branch protection, a ruleset) still makes GitHub
# refuse the merge, and merge.sh reports that.
# Needs: $repo, gh_read and the cache helpers (src/gh.sh), and setting_state (src/afk.sh).
# shellcheck disable=SC2154,SC2034  # $repo comes from merge.sh; merge.sh reads the CI_ results
# A head younger than HERDR_GRAPH_CI_GRACE seconds (900) with no check at all, in a repository with
# workflows at that head, has "no CI run yet": it counts as a check that still runs, never as green.
# Sets CI_FAILED (names that block), CI_RUNNING (1 when every blocking one still runs), CI_SKIPPED
# (names with their reason, "lint (ignore-ci)" / "build (billing)") and CI_BILLED (names skipped for
# billing).

# did GitHub never start this job over billing? Only when every annotation of the check run says
# so: a job that ran and failed has others. An unreadable or empty answer is no.
billing_not_started() { # owner/repo, check run id
    local notes v
    # a completed check run never changes: its verdict is read once, kept in the facts cache
    v="$(jq -r --arg i "$2" '(.billing // {}) | if has($i) then .[$i] | tostring else empty end' "$(gh_cache_file "$repo")" 2>/dev/null)"
    if [ -z "$v" ]; then
        # a caller with no GitHub call (engine.sh tick --no-gh): an unread check run is no billing skip
        [ -z "${CI_NO_GH:-}" ] || return 1
        gh_read "$repo" api "repos/$1/check-runs/$2/annotations" </dev/null || return 1
        notes="$GH_OUT"
        if jq -e --arg m "The job was not started because recent account payments have failed or your spending limit needs to be increased" \
            'type == "array" and length > 0 and all(.[]; (.message // "") | startswith($m))' >/dev/null 2>&1 <<<"$notes"; then v=true; else v=false; fi
        # shellcheck disable=SC2016  # a jq program: $i and $v are jq variables
        gh_cache_update "$repo" --arg i "$2" --argjson v "$v" '.billing[$i] = $v'
    fi
    [ "$v" = true ]
}

# ci_ignored SESSION REPO-ROOT LANE: why a check that did not pass does not count for the lane, "ignore-ci" or
# "gate-policy"; nothing when it counts. The view carries it as ci_ignored (src/view.sh).
ci_ignored() {
    case "$(setting_state ignore-ci "$1" "$2" "$3" 2>/dev/null)" in
        "on"*) echo ignore-ci ;;
        # no explicit ignore-ci value: a set gate-policy whose remote part does not wait for CI
        off) ! gp_ci_ignored "$1" "$2" "$3" || echo gate-policy ;;
    esac
}

ci_verdict() { # pr-json session repo-root lane
    local pj="$1" slug checks id verdict_of name ignore=0 why
    CI_FAILED="" CI_RUNNING=1 CI_SKIPPED="" CI_BILLED=""
    why="$(ci_ignored "$2" "$3" "$4")"
    [ -z "$why" ] || ignore=1
    # one line per check that did not pass: its check run's id when it is a failed job whose
    # annotations may say it never started (an Actions job's id is its check run's id), else "-";
    # "bad" when it failed, "run" while it has no verdict yet; its name
    # a CANCELLED check run with a later run of the same name on this head is superseded (a
    # workflow's concurrency group cancelled it for the newer run): the newer run counts, not it
    checks="$(jq -r '(.statusCheckRollup // []) as $all | $all[]
        | select(. as $c | ($c.conclusion // "") != "CANCELLED"
            or ([$all[] | select((.name // "") == ($c.name // "") and (.startedAt // "") > ($c.startedAt // ""))] | length) == 0)
        | select(if has("conclusion") or has("status")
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
            CI_SKIPPED="${CI_SKIPPED:+$CI_SKIPPED, }$name ($why)"
        else
            CI_FAILED="${CI_FAILED:+$CI_FAILED, }$name"
            [ "$verdict_of" = run ] || CI_RUNNING=0
        fi
    done <<<"$checks"
    # a fresh head with no check yet is not green: GitHub may start its CI run minutes after the push.
    # When the repository has workflows at that head and its commit is younger than
    # HERDR_GRAPH_CI_GRACE seconds (900), "no CI run yet" counts as a check that still runs
    local h t
    h="$(jq -r '.headRefOid // ""' <<<"$pj")"
    if [ "$ignore" -eq 0 ] && [ -n "$h" ] && [ "$(jq '(.statusCheckRollup // []) | length' <<<"$pj")" = 0 ] &&
        [ -n "$(git -C "$3" ls-tree --name-only "$h" .github/workflows/ 2>/dev/null)" ] &&
        t="$(git -C "$3" log -1 --format=%ct "$h" 2>/dev/null)" && [ -n "$t" ] &&
        [ $(($(date +%s) - t)) -lt "${HERDR_GRAPH_CI_GRACE:-900}" ]; then
        CI_FAILED="no CI run yet on head ${h:0:7}" CI_RUNNING=1
    fi
    return 0
}
