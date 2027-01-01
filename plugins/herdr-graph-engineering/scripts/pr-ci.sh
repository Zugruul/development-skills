#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# pr-ci.sh -- the CI state of a pull request, or a wait for it, from the facts cache alone
# (<lane folder>/gh-facts.json, written by ghfacts.sh). It sends nothing to GitHub: one `gh pr checks`
# is 4 GraphQL requests, and a loop of them can use up the user's limit (docs/github.md).
#
# Usage: pr-ci.sh --pr URL [--repo DIR] [--head SHA] [--wait --timeout S [--every S]]
#   --pr URL      the pull request; a lane of the repository must name it, or no facts are read for it
#   --repo DIR    the repository whose facts to read (default: the current folder; a worktree is fine)
#   --head SHA    the commit the checks must be of. Default: the pushed commit this checkout knows
#                 (origin/<branch>), when the facts are of a commit before it or of one it replaced
#   --wait        look again every --every seconds (10) until CI passed or failed
#   --timeout S   required with --wait: stop after S whole seconds
# Prints one line: CI <state> <url> @<head>: <the checks in words>; facts <n> s old
# States and exit codes: passed 0, failed 1 (also while other checks still run), running 3, unknown 4
# (no facts, facts older than HERDR_GRAPH_CI_FACTS_MAX seconds (300), a pull request that the last
# fetch did not read or GitHub did not return, a merged or closed one; these with no age: it is not known), none 5 (no
# check reported). 2 usage, 124 TIMEOUT with the last state.
# With ignore-ci on for the lane, its repository or its session, --wait never waits: it prints the real
# state and "ignore-ci is on", and exits 0 (nothing to wait for; NOT "CI passed": read the state), or 1
# when CI failed. Without --wait the exit code is the state, as above.
# A conflict of the pull request and queued checks that no runner took are named in the line.
# The engine loop fills the cache about once a minute. When it does not run, the line says so, and a
# wait ends at once (exit 4) unless the facts already give the answer.
# The state is the real one: ignore-ci and a gate policy that does not wait for CI never make a failed
# check count less here (merge.sh applies those). With the gate policy ci-browser on the lane of the
# pull request, and ignore-ci not on, CI must really have passed, as for merge.sh: a job that GitHub
# never started over billing is failed, and no check or only skipped checks is running, not none or passed.
# bash 3.2 (macOS), Linux and WSL.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/gh.sh
. "$HERE/src/gh.sh"
# shellcheck source=src/ci.sh
. "$HERE/src/ci.sh"
# shellcheck source=src/queue.sh
. "$HERE/src/queue.sh" # PR_JQ
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard
# the checks as GitHub has them: no setting makes one count less here
# shellcheck disable=SC2317,SC2329  # ci_verdict (src/ci.sh) calls it
ci_ignored() { :; }
# shellcheck disable=SC2034  # ci_verdict reads it: no annotations call
CI_NO_GH=1

USAGE="pr-ci.sh --pr URL [--repo DIR] [--head SHA] [--wait --timeout S [--every S]]"
pr="" repo="$(pwd)" head="" wait=0 limit="" every=10
while [ $# -gt 0 ]; do
    case "$1" in
        --pr) need_value "$1" $#; pr="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --head) need_value "$1" $#; head="$2"; shift 2 ;;
        --timeout) need_value "$1" $#; limit="$2"; shift 2 ;;
        --every) need_value "$1" $#; every="$2"; shift 2 ;;
        --wait) wait=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
[[ "$pr" =~ ^https?://github\.com/[^/]+/[^/]+/pull/[0-9]+ ]] || usage "$USAGE"
pr="${BASH_REMATCH[0]}"
case "$every" in '' | *[!0-9]* | 0) usage "$USAGE" ;; esac
if [ "$wait" -eq 1 ]; then
    case "$limit" in '' | *[!0-9]*) echo "pr-ci.sh: --wait needs --timeout S (whole seconds): every wait ends" >&2; usage "$USAGE" ;; esac
fi
max="$(gh_num "${HERDR_GRAPH_CI_FACTS_MAX:-}" 300)"
require_tools jq git
cache="$(gh_cache_file "$repo")" || exit 1

# loop_runs: 0 when the engine loop's pid file names a live process (as engine.sh loop_pid_live)
loop_runs() {
    local p=""
    { read -r p <"$(state_root)/loop.pid"; } 2>/dev/null
    [ -n "$p" ] && kill -0 "$p" 2>/dev/null
}

# was_read FACTS: 0 when the last fetch read this pull request: a lane named its URL, or its branch.
# The fetcher keeps the entry of a pull request it reads no more, and fetched_at is the repository's.
was_read() {
    jq -e --arg u "$pr" 'def key: ascii_downcase | capture("github\\.com/(?<r>[^/]+/[^/]+)/pull/(?<k>[0-9]+)");
        ($u | key) as $m | . as $c
        | any((.wants.urls // [])[]; key == $m)
          or ($m.r == ((.repo // "") | ascii_downcase)
              and any((.wants.branches // [])[]; ($c.branches[.] // []) | index($m.k | tonumber) != null))' >/dev/null 2>&1 <<<"$1"
}

# was_missed FACTS: 0 when the last answer did not hold this pull request, although the fetch asked for
# it (a partial answer: no access, not found): its entry is of an earlier fetch
was_missed() {
    jq -e --arg u "$pr" 'any((.missed // [])[]; ascii_downcase == ($u | ascii_downcase))' >/dev/null 2>&1 <<<"$1"
}

# the open lane whose own pull request this is, no review lane, and the session of its owner; or nothing
lane="" session=""
for f in "${cache%/*}"/*.yaml; do
    [ -f "$f" ] || continue
    IFS=$'\t' read -r lane owner < <(read_json "$f" 2>/dev/null | jq -r --arg u "$pr" "objects | select((.state // \"\") != \"closed\" and .pattern != \"review\")
        | select(($PR_JQ) | ascii_downcase | . == (\$u | ascii_downcase) or startswith((\$u | ascii_downcase) + \"/\")) | [.lane // \"\", .owner // \"\"] | @tsv" 2>/dev/null)
    [ -z "$lane" ] || { session="$(lane_session "" "$owner")"; break; }
done
session="${session:-$(default_session)}"

# policy_lane: the lane whose gate policy counts now: none with ignore-ci on, which wins over the policy
policy_lane() { [ -n "$IGN" ] || printf '%s' "$lane"; }

# queued PR-JSON: the checks that wait for a runner, in words, or nothing
queued() {
    jq -r '[(.checks // [])[] | select((.status // "") | IN("QUEUED", "REQUESTED", "PENDING")) | .name // "check"] | if length == 0 then empty
        else ", of these \(length) queued, no runner took \(if length == 1 then "it" else "them" end) yet (\(join(", ")))" end' <<<"$1"
}

# look: look_facts, and what ignore-ci says now (the user can turn it on during a wait): END=1 then
look() {
    IGN="$(setting_state ignore-ci "$session" "$repo" "$lane" 2>/dev/null)"
    case "$IGN" in "on"*) ;; *) IGN="" ;; esac
    look_facts
    [ -z "$IGN" ] || { END=1; LINE="$LINE; ignore-ci is $IGN: do not wait for CI"; }
}

# look_facts: one read of the cache; sets STATE, LINE, and END=1 when more waiting cannot change the answer
look_facts() {
    local c pj h want="$head" age stale loop="" pushed st conflict=""
    STATE=unknown END=0
    loop_runs || { END=1 loop="; the engine loop does not run, so the facts do not change: engine.sh loop --ensure starts it"; }
    c="$(cat "$cache" 2>/dev/null)"
    if ! jq -e 'objects | .fetched_at // empty' >/dev/null 2>&1 <<<"$c"; then
        LINE="CI unknown $pr: no GitHub facts yet$loop"; return
    fi
    age="$(jq -r '(now - (.fetched_at | fromdateiso8601)) | floor' <<<"$c" 2>/dev/null)"
    age="$(gh_num "$age" 999999)"
    stale="$(jq -r 'if (.stale_since // null) != null then "; GitHub facts stale: \(.error // "error"), next try \(.backoff_until // "?")" else "" end' <<<"$c")"
    pj="$(gh_cache_pr "$repo" "$pr")"
    if [ -z "$pj" ]; then
        LINE="CI unknown $pr: the facts do not hold this pull request; a lane must name it (lane.sh pr --add); facts $age s old$stale$loop"; return
    fi
    pj="$(jq -c '. + {statusCheckRollup: .checks}' <<<"$pj")"
    h="$(jq -r '.headRefOid // ""' <<<"$pj")"
    # right after a push the facts are of the commit before it, or of the one a rebase or an amend
    # replaced: those checks say nothing about this one. The facts are the newer ones when this
    # checkout does not know their commit, or when it comes after origin's. A fork's branch is not origin's.
    if [ -z "$want" ]; then
        pushed="$(git -C "$repo" rev-parse -q --verify "refs/remotes/origin/$(jq -r 'if .isCrossRepository == true then "" else .headRefName // "" end' <<<"$pj")" 2>/dev/null)"
        if [ -n "$pushed" ] && [ "$pushed" != "$h" ] && git -C "$repo" cat-file -e "$h^{commit}" 2>/dev/null &&
            ! git -C "$repo" merge-base --is-ancestor "$pushed" "$h" 2>/dev/null; then want="$pushed"; fi
    elif [ "${h#"$want"}" != "$h" ]; then want="$h"; fi
    ci_verdict "$pj" "$session" "$repo" "$(policy_lane)" "$want"
    CI_TEXT="$CI_TEXT$(queued "$pj")"
    st="$(jq -r '.state // ""' <<<"$pj")"
    if [ "$st" != OPEN ]; then
        END=1 LINE="CI unknown $pr @${h:0:7}: the pull request is $st, its facts are read no more; last known: $CI_TEXT"; return
    fi
    ! jq -e "$PR_CONFLICT_JQ pr_conflict" >/dev/null 2>&1 <<<"$pj" ||
        conflict="the pull request has a conflict with its base, and GitHub starts no CI run for it until that is resolved"
    stale="${conflict:+; $conflict}$stale"
    if was_missed "$c"; then
        LINE="CI unknown $pr @${h:0:7}: GitHub did not return this pull request in the last answer ($(jq -r '.error // "no reason given" | gsub("[\r\n\t]+"; " ")' <<<"$c")); last known: $CI_TEXT$stale$loop"; return
    fi
    if ! was_read "$c"; then
        LINE="CI unknown $pr @${h:0:7}: the last fetch did not read this pull request; a lane must name it (lane.sh pr --add); last known: $CI_TEXT$stale$loop"; return
    fi
    if [ "$age" -gt "$max" ]; then
        LINE="CI unknown $pr @${h:0:7}: ${conflict:+$conflict; }the facts are too old; last known: $CI_TEXT; facts $age s old${stale#"${conflict:+; $conflict}"}$loop"; return
    fi
    if [ -n "$want" ] && [ "$want" != "$h" ]; then STATE=running
    elif [ -n "$CI_FAILED" ]; then if [ "$CI_RUNNING" -eq 1 ]; then STATE=running; else STATE=failed; fi
    elif [ "$(jq '(.checks // []) | length' <<<"$pj")" -lt "$(jq '.checksTotal // 0' <<<"$pj")" ]; then
        # more checks than the query reads (100): GitHub's own sum of them decides
        case "$(jq -r '.checkState // ""' <<<"$pj")" in SUCCESS) STATE=passed ;; FAILURE | ERROR) STATE=failed ;; *) STATE=running ;; esac
    elif [ "$(jq '(.checks // []) | length' <<<"$pj")" -eq 0 ]; then STATE=none END=1
    else STATE=passed; fi
    # a conflict and no check on this head: none comes
    [ -z "$conflict" ] || [ "$STATE" != running ] || { [ -n "$want" ] && [ "$want" != "$h" ]; } || [ "$(jq '[(.checks // [] | length), .checksTotal // 0] | max' <<<"$pj")" -gt 0 ] || END=1
    case "$STATE" in passed | failed) END=1 loop="" ;; esac
    LINE="CI $STATE $pr @${h:0:7}: $CI_TEXT; facts $age s old$stale$loop"
}
code() { case "$STATE" in passed) echo 0 ;; failed) echo 1 ;; running) echo 3 ;; none) echo 5 ;; *) echo 4 ;; esac; }

end=$((SECONDS + ${limit:-0}))
while :; do
    look
    if [ "$wait" -eq 0 ] || [ "$END" -eq 1 ]; then
        printf '%s\n' "$LINE"
        if [ "$wait" -eq 1 ] && [ -n "$IGN" ]; then [ "$STATE" != failed ] || exit 1; exit 0; fi
        # a wait that cannot go on (no loop) has no answer, also with a check that still ran
        [ "$wait" -eq 0 ] || [ "$STATE" != running ] || exit 4
        exit "$(code)"
    fi
    [ "$SECONDS" -lt "$end" ] || break
    left=$((end - SECONDS))
    sleep "$((every < left ? every : left))"
done
printf 'TIMEOUT pr-ci.sh after %s s: %s\n' "$limit" "$LINE"
exit 124
