#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# ghfacts.sh -- the one reader of GitHub pull request facts: one fetcher per user, one batched
# GraphQL query per repository per cycle, a cache file per repository, backoff on failure.
# The engine's ticks, the panel and the events read only the cache; none of them calls gh.
#
# Usage:
#   ghfacts.sh fetch [--repo DIR]...     the timer's cycle (engine.sh loop): each repository whose
#       cache is older than HERDR_GRAPH_GH_EVERY seconds (60, at least 30) and that has an open lane
#       with a pull request or a branch gets ONE `gh api -i graphql` query. A repository whose wanted
#       pull requests are none OPEN (only branches waiting for one) waits HERDR_GRAPH_GH_IDLE_EVERY
#       seconds instead (150, at least HERDR_GRAPH_GH_EVERY). Nothing runs before
#       backoff_until. Prints FETCHED <repo> | UNCHANGED <repo> (the ETag gate, below) | SKIP <repo> <why> |
#       FAILED <repo> lane file F could not be read: <error> (no query; the cache gets error and stale_since; exit 1) | BACKOFF until <time> (<why>) (exit 4) |
#       BUSY (exit 5, another fetcher holds the lock) | FAILED <why> (exit 1).
#   ghfacts.sh refresh [--repo DIR]...   a forced fetch now (engine.sh facts --refresh): at most once
#       per 15 s per repository, never before backoff_until (BACKOFF until T (<why>), exit 4). Inside the 15 s it
#       still fetches a repository whose lanes want a pull request URL its last query did not hold
#       (a PR just attached to a lane, in any repository: lane.sh pr --add). Waits up to
#       30 s for a running fetcher.
#   ghfacts.sh request                   leave the refresh request file; the loop honours it at its
#       next check (every 5 s), with the same 15 s gap. No gh call (the panel's refresh key).
#   ghfacts.sh status                    the per-user status.json
#   ghfacts.sh stale-line                one line "GitHub facts stale since HH:MM (...; next try HH:MM)"
#       while the facts are stale, else nothing (the panel).
#
# Files:
#   <git-common-dir>/herdr-graph/gh-facts.json   per repository (schema 1):
#       {schema, repo, fetched_at, ok_at, stale_since, backoff_until, error,
#        prs: {"<number>": {number url title state isDraft mergedAt updatedAt headRefOid headRefName
#              baseRefName isCrossRepository reviewDecision createdAt mergeable conflict merge_status mergedBy checkState
#              checks: [gh pr view's statusCheckRollup shape, with startedAt completedAt of a
#              CheckRun, createdAt of a StatusContext] checksTotal reviews: [{login type state
#              commit submittedAt}] reviewsTotal threads: {total unresolved fetched}}},
#        settings: {rebaseMergeAllowed},
#        branches: {"<branch>": [numbers]}, foreign: {"<url>": {...same fields}},
#        etag: the ETag of the pull request list (the ETag gate), wants: {urls, branches} of the last query,
#        missed: [the URLs of wants that the last answer did not hold: their entries are old]}
#   ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/gh/status.json   per user:
#       {ok_at, stale_since, backoff_until, error, fails, next_at,
#        first_error: the error of the first failure of this episode, tries: [{at, kind, error}] the
#        last 10 failed tries of this episode (both cleared by a success; the panel's [why] and [fix]),
#        rate_limit: {cost remaining resetAt at}: the query's own rateLimit field, from the last query}
#   .../gh/fetch.lock (one fetcher at a time; the stale rule of lock_reap), .../gh/refresh.request
# Pull requests of other repositories that a lane mentions go in the same query, as another
# repository(...) field: still one request per repository per cycle.
# Backoff: on any failure the whole cycle stops (the limit is per user) and stale_since (the first
# failure, kept until a success) and backoff_until are written: retry-after when given, else
# x-ratelimit-reset when x-ratelimit-remaining is 0, else 60 s doubled per failure of the same kind.
# The kind (status.json .kind) and the longest wait: ratelimit 15 min (gh_limit_read, src/gh.sh: never
# the words of a title, a branch or a check name), network 2 min (no connection, DNS, a timeout, a
# 5xx), error 10 min (any other).
# Every repository of the cycle gets stale_since and backoff_until in its cache, also the ones the
# cycle had not reached when it stopped, and so does a cycle that starts during a backoff.
# It never retries in the same cycle. A success clears stale_since, and so does a cycle that finds
# a repository with no open lane that wants facts (nothing to fetch is no failure); when no repository
# wants any, status.json's clears too. A repository with no GitHub remote is skipped and never stale.
# ETag gate (fetch only, not refresh; OFF unless HERDR_GRAPH_GH_ETAG=1): before the GraphQL query, one conditional REST request
# `GET repos/O/R/pulls?state=all&sort=updated&direction=desc&per_page=50` with If-None-Match and the
# ETag stored in the cache (.etag). A 304 (no pull request of the repository changed: a push, a
# review or a state change updates it) skips the query and only moves fetched_at: UNCHANGED <repo>.
# The gate applies only while the wanted set (.wants) equals the one of the last query and no wanted
# pull request is in another repository; else, or on any other answer, the query runs as before.
# Why off by default: a CI check that finishes, or GitHub working out mergeable, does not change the
# pull request list, so a 304 would hide exactly the facts merge.sh decides on; and on a change it
# costs two requests where the query alone costs one.
# Every gh call goes through src/gh.sh: the per-user budget, and a backoff that a limited answer of
# any call sets (a cycle before it prints BACKOFF and sends nothing).
# bash 3.2 (macOS), Linux and WSL.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/gh.sh
. "$HERE/src/gh.sh"
# shellcheck source=src/queue.sh
. "$HERE/src/queue.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="ghfacts.sh fetch|refresh [--repo DIR]... | request | status | stale-line"
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
repos=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repos="$repos
$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done

GHDIR="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/gh"
STATUS="$GHDIR/status.json"
LOCK="$GHDIR/fetch.lock"
REQUEST="$GHDIR/refresh.request"
EVERY="${HERDR_GRAPH_GH_EVERY:-60}"
case "$EVERY" in '' | *[!0-9]*) EVERY=60 ;; esac
[ "$EVERY" -ge 30 ] || EVERY=30
# a repository whose wanted set has no OPEN pull request (only branches waiting for one): a longer
# interval (150 s, 24 queries per hour, at least EVERY); a refresh still fetches at once (GAP)
IDLE_EVERY="${HERDR_GRAPH_GH_IDLE_EVERY:-150}"
case "$IDLE_EVERY" in "" | *[!0-9]*) IDLE_EVERY=150 ;; esac
[ "$IDLE_EVERY" -ge "$EVERY" ] || IDLE_EVERY="$EVERY"
# the gap between two forced refreshes; HERDR_GRAPH_GH_GAP is for tests only (a slow machine's
# tick can take longer than 15 s between their two refreshes)
GAP="${HERDR_GRAPH_GH_GAP:-15}"
case "$GAP" in "" | *[!0-9]*) GAP=15 ;; esac
# the ETag gate (below): off unless HERDR_GRAPH_GH_ETAG=1
ETAG_GATE=0
[ "${HERDR_GRAPH_GH_ETAG:-0}" != 1 ] || ETAG_GATE=1

epoch() { date -u +%s; }
# iso_epoch ISO: seconds, or 0
iso_epoch() { [ -n "$1" ] && [ "$1" != null ] && jq -rn --arg t "$1" '$t | fromdateiso8601' 2>/dev/null || echo 0; }
epoch_iso() { jq -rn --argjson s "$1" '$s | todate'; }

status_read() { jq -c '.' "$STATUS" 2>/dev/null || echo '{}'; }
status_write() { # JSON
    local tmp
    mkdir -p "$GHDIR" || return 0
    tmp="$(mktemp "$GHDIR/status.json.XXXXXX")" || return 0
    printf '%s\n' "$1" >"$tmp" && mv "$tmp" "$STATUS"
}

cache_file() { printf '%s/gh-facts.json' "$(lane_dir "$1")"; }
cache_read() { jq -c '.' "$(cache_file "$1")" 2>/dev/null || echo '{}'; }
cache_write() { # repo JSON
    local f tmp
    f="$(cache_file "$1")"
    mkdir -p "$(dirname "$f")" || return 0
    tmp="$(mktemp "$f.XXXXXX")" || return 0
    printf '%s\n' "$2" >"$tmp" && mv "$tmp" "$f"
}

lock_take() {
    mkdir -p "$GHDIR"
    if ! lock_mkdir "$LOCK"; then
        lock_reap "$LOCK" || return 1
        lock_mkdir "$LOCK" || return 1
    fi
    lock_pid_write "$LOCK"
    trap 'rm -rf "$LOCK"' EXIT
}

repo_list() {
    if [ -n "$repos" ]; then
        printf '%s\n' "$repos" | awk 'NF && !seen[$0]++' | while IFS= read -r r; do (cd "$r" 2>/dev/null && pwd); done
    else
        lane_repos
    fi
}

# nwo_of REPO: owner/name from the origin URL, else the cache, else one gh repo view
nwo_of() {
    local u n
    u="$(git -C "$1" remote get-url origin 2>/dev/null)"
    n="$(sed -nE 's#^(https?://|ssh://)?([^@/]*@)?github\.com[:/]([^/]+/[^/]+)$#\3#p' <<<"$u")"
    n="${n%.git}"
    [ -n "$n" ] || n="$(cache_read "$1" | jq -r '.repo // empty')"
    [ -n "$n" ] || { gh_read "$1" repo view --json nameWithOwner && n="$(jq -r '.nameWithOwner // empty' <<<"$GH_OUT")"; }
    printf '%s' "$n"
}

# has_github REPO: a remote on github.com, or a repository that gh named (the cache's .repo, or this
# cycle's DONE_REPOS: an SSH host alias, GitHub Enterprise). Asks gh nothing.
DONE_REPOS=()
has_github() {
    local r
    git -C "$1" remote -v 2>/dev/null | grep -E $'\t''([a-z+]+://)?([^/@]*@)?github\.com[:/]' >/dev/null && return 0
    for r in ${DONE_REPOS[@]+"${DONE_REPOS[@]}"}; do [ "$r" != "$1" ] || return 0; done
    [ -n "$(cache_read "$1" | jq -r '.repo // empty')" ]
}
# clear_stale REPO: takes the stale mark off its cache (nothing to fetch there is no failure)
clear_stale() {
    local c
    c="$(cache_read "$1")"
    [ "$(jq -r '.stale_since // ""' <<<"$c")" = "" ] ||
        cache_write "$1" "$(jq -c '.stale_since = null | .backoff_until = null | .error = null' <<<"$c")"
}

# wants REPO: {urls: [...], branches: [...]}: what the open lanes of the repository need read now.
# A recorded or mentioned pull request already known MERGED (or a final mentioned CLOSED) is left out.
# The branch is wanted only for a lane that can open a pull request: a graph node with access write,
# a pr node or an implementer agent (the rule lane.sh node uses to set queued_at), or a done criterion
# draft-pr or pr. A read-only lane (investigate, plan) keeps its urls.
# Only YAML objects are lane files (the repository's done.yaml, a list, lives here too). A lane
# file that yq or jq cannot read is never left out silently: "lane file F could not be read:
# <error>" on stderr and exit 1, after the other files (the cycle then marks the facts unknown).
wants() {
    local d f one ef all="" rc=0
    d="$(lane_dir "$1")"
    ef="$(mktemp)" || return 1
    for f in "$d"/*.yaml; do
        [ -f "$f" ] || continue
        if ! one="$(yq -o=json '.' "$f" 2>"$ef" | jq -c "objects | ($PR_JQ)"' as $url | select((.lane // "") != "" and (.state // "") != "closed")
            | (if .facts.pr.error then "" else .facts.pr.state // "" end) as $ps
            | ([(.facts.mentioned // [])[] | select(.state == "MERGED" or .state == "CLOSED") | .url]) as $final
            | (.facts.pr.url // $url) as $own
            | (([(.graph // {}) | to_entries[] | select(.key == "pr" or (.value | objects | .pr != null or .access == "write" or ((.agent // "") | test("implementer"))))] | length > 0)
               or any((.done // [])[]; . == "draft-pr" or . == "pr")) as $can_pr
            | {urls: ((if $own != "" and $ps != "MERGED" then [$own] else [] end)
                      + [.. | strings | scan("https?://github\\.com/[^/ ]+/[^/ ]+/pull/[0-9]+") | select(. != $own)]
                      + (if (.paused.until.pr // "") | test("/pull/[0-9]+") then [.paused.until.pr] else [] end)
                      | unique | map(select(. as $u | $final | index($u) | not))),
               branches: (if $can_pr and (.branch // "") != "" and $ps != "MERGED" and ($own == "" or $ps == "CLOSED") then [.branch] else [] end)}' 2>>"$ef")"; then
            printf 'lane file %s could not be read: %s\n' "${f##*/}" "$(tr '\n' ' ' <"$ef" | cut -c1-200)" >&2
            rc=1
            continue
        fi
        all="$all$one"$'\n'
    done
    rm -f "$ef"
    printf '%s' "$all" | jq -cs '{urls: ([.[].urls[]] | unique), branches: ([.[].branches[]] | unique)}' || rc=1
    return "$rc"
}

FIELDS='number url title state isDraft mergedAt updatedAt headRefOid headRefName baseRefName isCrossRepository reviewDecision createdAt mergeable mergedBy { login } reviews(last: 30) { totalCount nodes { author { login __typename } state commit { oid } submittedAt } } reviewThreads(first: 50) { totalCount nodes { isResolved } } commits(last: 1) { nodes { commit { statusCheckRollup { state contexts(first: 100) { totalCount nodes { __typename ... on CheckRun { name status conclusion detailsUrl startedAt completedAt } ... on StatusContext { context state targetUrl createdAt } } } } } } }'

# query NWO WANTS: {query, branches: {alias: branch}}
query_of() {
    jq -nc --arg nwo "$1" --argjson w "$2" --arg fields "$FIELDS" '
        def parts($u): $u | capture("github\\.com/(?<o>[^/]+)/(?<n>[^/]+)/pull/(?<k>[0-9]+)");
        def repo($o; $n): "repository(owner: \($o | tojson), name: \($n | tojson))";
        ($nwo | split("/")) as [$o, $n]
        | ([$w.urls[] | parts(.)]) as $ps
        | ([$w.branches | to_entries[] | {a: "b\(.key)", b: .value}]) as $bs
        | ([$ps[] | select("\(.o)/\(.n)" == $nwo) | "p\(.k): pullRequest(number: \(.k)) { ...F }"]
           + [$bs[] | "\(.a): pullRequests(headRefName: \(.b | tojson), states: [OPEN, CLOSED, MERGED], last: 5) { nodes { ...F } }"]) as $own
        | ([$ps[] | select("\(.o)/\(.n)" != $nwo)] | group_by("\(.o)/\(.n)") | to_entries
           | map("f\(.key): \(repo(.value[0].o; .value[0].n)) { \([.value[] | "p\(.k): pullRequest(number: \(.k)) { ...F }"] | join(" ")) }")) as $foreign
        | {query: ("query { r: \(repo($o; $n)) { rebaseMergeAllowed \($own | join(" ")) } \($foreign | join(" ")) rateLimit { cost remaining resetAt } } fragment F on PullRequest { \($fields) }"),
           branches: ($bs | map({(.a): .b}) | add // {})}'
}

# norm: one pull request node in the cache's shape
NORM='def norm: {number, url, title: (.title // ""), state, isDraft, mergedAt, updatedAt, headRefOid, headRefName, baseRefName, isCrossRepository,
        reviewDecision: (.reviewDecision // ""), createdAt,
        mergeable: (.mergeable // ""), mergedBy: (.mergedBy.login // ""),
        checkState: ((.commits.nodes // [])[0].commit.statusCheckRollup.state // ""),
        checks: [(.commits.nodes // [])[0].commit.statusCheckRollup.contexts.nodes[]? | if .__typename == "StatusContext"
                 then {__typename, context, state, targetUrl, createdAt: (.createdAt // null)}
                 else {__typename: "CheckRun", name, status, conclusion, detailsUrl, startedAt: (.startedAt // null), completedAt: (.completedAt // null)} end],
        # the totals of the two bounded lists (contexts first 100, reviews last 30), null when not read
        checksTotal: ((.commits.nodes // [])[0].commit.statusCheckRollup.contexts.totalCount // null),
        reviewsTotal: (.reviews.totalCount // null),
        reviews: [(.reviews.nodes // [])[] | (.author.__typename // "") as $typ | {login: (.author.login // "" | if . != "" and $typ == "Bot" and (endswith("[bot]") | not) then . + "[bot]" else . end),
                  type: (.author.__typename // ""), state, commit: (.commit.oid // ""), submittedAt}],
        # the review threads (first 50): unresolved counts the fetched ones only
        threads: (if .reviewThreads == null then null
                  else {unresolved: ([(.reviewThreads.nodes // [])[] | select(.isResolved != true)] | length), total: (.reviewThreads.totalCount // null),
                        fetched: ((.reviewThreads.nodes // []) | length)} end)};'

# mark_stale SINCE UNTIL ERROR: every repository of the cycle (repo_list, with a lane folder) gets
# the backoff in its cache, also the ones the cycle did not reach before it stopped: their facts
# are unknown too, never shown as current. SINCE is kept where the cache already has one.
# A repository with no GitHub remote has no facts to fetch: never stale.
mark_stale() {
    local r
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        lane_dir "$r" >/dev/null 2>&1 && [ -d "$(lane_dir "$r")" ] || continue
        has_github "$r" || { clear_stale "$r"; continue; }
        cache_write "$r" "$(jq -c --arg s "$1" --arg u "$2" --arg e "$3" '. + {schema: 1, stale_since: (.stale_since // $s), backoff_until: $u, error: $e}
            | .prs //= {} | .branches //= {} | .foreign //= {}' <<<"$(cache_read "$r")")"
    done < <(repo_list)
}

# fail_cycle KIND HEADERS MESSAGE: backoff written to status.json and every repository's cache
fail_cycle() {
    local kind="$1" hdr="$2" msg="$3" st fails delay cap ra rem reset now until
    now="$(epoch)" st="$(status_read)"
    # the failures in a row of this kind: a limit after network errors starts at 60 s again
    fails=$(($(jq -r --arg k "$kind" 'if (.kind // $k) == $k then .fails // 0 else 0 end' <<<"$st") + 1))
    ra="$(gh_header retry-after "$hdr")" rem="$(gh_header x-ratelimit-remaining "$hdr")" reset="$(gh_header x-ratelimit-reset "$hdr")"
    if [ -n "$ra" ] && [ -z "${ra//[0-9]/}" ]; then until=$((now + ra))
    elif [ "$rem" = 0 ] && [ -n "$reset" ] && [ -z "${reset//[0-9]/}" ] && [ "$reset" -gt "$now" ]; then until="$reset"
    else
        case "$kind" in ratelimit) cap=900 ;; network) cap=120 ;; *) cap=600 ;; esac
        delay=60 c=1
        while [ "$c" -lt "$fails" ] && [ "$delay" -lt "$cap" ]; do delay=$((delay * 2)) c=$((c + 1)); done
        [ "$delay" -le "$cap" ] || delay="$cap"
        until=$((now + delay))
    fi
    msg="$(printf '%s' "$msg" | tr '\r\n\t' '   ' | cut -c1-300)"
    st="$(jq -c --arg now "$(epoch_iso "$now")" --arg until "$(epoch_iso "$until")" --arg e "$msg" --arg k "$kind" --argjson f "$fails" \
        '. + {stale_since: (.stale_since // $now), backoff_until: $until, next_at: $until, error: $e, kind: $k, fails: $f,
            first_error: (if .stale_since then (.first_error // $e) else $e end),
            tries: ((if .stale_since then (.tries // []) else [] end) + [{at: $now, kind: $k, error: $e}])[-10:]}' <<<"$st")"
    status_write "$st"
    # every gh call of the user waits as long (src/gh.sh), not only the next cycle
    gh_backoff_set "$until" "$kind: $msg" same
    mark_stale "$(jq -r '.stale_since' <<<"$st")" "$(jq -r '.backoff_until' <<<"$st")" "$(jq -r '.error' <<<"$st")"
    printf 'BACKOFF until %s (%s: %s)\n' "$(epoch_iso "$until")" "$kind" "$msg"
}

# fetch_repo REPO NWO WANTS: one query; 0 on success, 1 on failure (FAIL_KIND FAIL_HDR FAIL_MSG set)
FAIL_KIND="" FAIL_HDR="" FAIL_MSG=""
fetch_repo() {
    local r="$1" nwo="$2" w="$3" q out rc body c now
    q="$(query_of "$nwo" "$w")"
    # stdout alone is the answer; gh's own error text stays apart from it (GH_ERR)
    HERDR_GRAPH_GH=fetch gh_read "$r" api -i graphql -f query="$(jq -r .query <<<"$q")"
    rc="$GH_RC" out="$GH_OUT"
    # the per-user budget or backoff of src/gh.sh: nothing was sent
    if [ "$rc" -eq "$GH_DEFER_EXIT" ]; then FAIL_KIND=deferred FAIL_HDR="" FAIL_MSG="$GH_ERR"; return 3; fi
    if [ "$rc" -eq "$GH_REFUSED_EXIT" ]; then FAIL_KIND=refused FAIL_HDR="" FAIL_MSG="gh refused on this path"; return 2; fi
    if gh_limit_read "$rc" "$out" "$GH_ERR"; then
        FAIL_KIND=ratelimit FAIL_HDR="$GH_L_HDR" FAIL_MSG="${GH_L_MSG:-rate limited (HTTP ${GH_L_CODE:-?})}"
        return 1
    fi
    body="$(awk 'f {print} /^\r?$/ {f = 1}' <<<"$out")"
    jq -e 'objects' >/dev/null 2>&1 <<<"$body" || body="$(sed -n '/^{/,$p' <<<"$out")"
    if ! jq -e '.data.r | objects' >/dev/null 2>&1 <<<"$body"; then
        # GH_L_* as gh_limit_read left them (a failed call), else the errors of an answer with HTTP 200
        FAIL_KIND=error FAIL_HDR="$GH_L_HDR" FAIL_MSG="${GH_L_MSG:-$(jq -r '[(.errors // [])[].message, .message] | map(select(.)) | first // empty' <<<"$body" 2>/dev/null)}"
        [ -n "$FAIL_MSG" ] || FAIL_MSG="gh api graphql failed (exit $rc)"
        case "$GH_L_CODE" in 5[0-9][0-9]) FAIL_KIND=network ;; *) ! gh_network "$FAIL_MSG $GH_ERR" || FAIL_KIND=network ;; esac
        return 1
    fi
    # a pull request number that does not exist gives a null field and an error; the rest stands
    now="$(now)" c="$(cache_read "$r")"
    c="$(jq -c --argjson d "$(jq -c .data <<<"$body")" --argjson w "$w" --argjson b "$(jq -c .branches <<<"$q")" --arg nwo "$nwo" --arg now "$now" \
        --arg e "$(jq -r '[(.errors // [])[].message] | join("; ")' <<<"$body")" "$PR_CONFLICT_JQ$NORM"'
        # the conflict mark and the merge status: a known one stays while GitHub works out mergeable (src/prconflict.sh)
        def kept($old): norm | .conflict = conflict_next($old) | .merge_status = status_next($old);
        .schema = 1 | .repo = $nwo | .fetched_at = $now | .ok_at = $now | .stale_since = null | .backoff_until = null
        | .error = (if $e == "" then null else $e end)
        | .prs //= {} | .branches //= {} | .foreign //= {}
        | .settings = {rebaseMergeAllowed: ($d.r.rebaseMergeAllowed // null)}
        | reduce ($d.r | to_entries[] | select(.key | startswith("p")) | .value | select(objects)) as $p (.; .prs[($p.number | tostring)] |= (. as $o | $p | kept($o)))
        | reduce ($d.r | to_entries[] | select(.key | startswith("b"))) as $e (.;
            ([($e.value.nodes // [])[] | select(objects)]) as $ns
            | reduce $ns[] as $p (.; .prs[($p.number | tostring)] |= (. as $o | $p | kept($o)))
            | .branches[$b[$e.key]] = [$ns[].number])
        | reduce ($d | to_entries[] | select(.key | startswith("f")) | .value | objects | to_entries[] | .value | select(objects)) as $p (.;
            .foreign[$p.url] |= (. as $o | $p | kept($o)))
        # a partial answer: what it did not return keeps its old entry, and fetched_at is not its time
        | ([$d.r | to_entries[] | if (.key | startswith("p")) then .value else (.value | objects | .nodes // [])[] end | objects | .url]
           + [$d | to_entries[] | select(.key | startswith("f")) | .value | objects | .[] | objects | .url] | map(strings | ascii_downcase)) as $got
        | .missed = [$w.urls[] | select(ascii_downcase as $u | $got | index($u) | not)]' <<<"$c")" || { FAIL_KIND=error FAIL_HDR="" FAIL_MSG="the answer could not be read"; return 1; }
    cache_write "$r" "$c"
    # the GraphQL points of this query (the last query's cost, kept per user)
    if jq -e '.data.rateLimit | objects' >/dev/null 2>&1 <<<"$body"; then
        status_write "$(jq -c --argjson l "$(jq -c '.data.rateLimit | {cost, remaining, resetAt}' <<<"$body")" --arg now "$now" \
            '.rate_limit = ($l + {at: $now})' <<<"$(status_read)")"
    fi
    return 0
}

# unchanged REPO NWO WANTS: 0 when the ETag gate proves no pull request changed since the last query
# (fetched_at moves, nothing else); 1 when the query must run (ETAG holds the new ETag, or empty);
# 2 on a rate-limit answer: the cycle backs off without the query
ETAG=""
unchanged() {
    local r="$1" nwo="$2" w="$3" c old out code args=(api -i)
    ETAG=""
    c="$(cache_read "$r")"
    old="$(jq -r '.etag // ""' <<<"$c")"
    [ -z "$old" ] || args+=(-H "If-None-Match: $old")
    # an error here only means the query runs; gh_read keeps its stderr in GH_ERR
    HERDR_GRAPH_GH=fetch gh_read "$r" ${args[@]+"${args[@]}"} "repos/$nwo/pulls?state=all&sort=updated&direction=desc&per_page=50"
    out="$GH_OUT"
    code="$(head -1 <<<"$out" | awk '/^HTTP/ {print $2}')"
    ETAG="$(awk -F': *' '{sub(/\r$/, "")} /^$/ {exit} tolower($1) == "etag" {print $2; exit}' <<<"$out")"
    # a rate-limit answer stops the cycle here: the query is not sent (FAIL_KIND FAIL_HDR FAIL_MSG set)
    if gh_limit_read "$GH_RC" "$out" "$GH_ERR"; then
        FAIL_KIND=ratelimit FAIL_HDR="$GH_L_HDR" FAIL_MSG="${GH_L_MSG:-rate limited (HTTP ${GH_L_CODE:-?})}"
        return 2
    fi
    [ "$code" = 304 ] || return 1
    [ "$(jq -c '.wants // null' <<<"$c")" = "$(jq -c '.' <<<"$w")" ] || return 1
    jq -e --arg nwo "$nwo" 'any(.urls[]; contains("github.com/" + $nwo + "/pull/") | not)' >/dev/null <<<"$w" && return 1
    cache_write "$r" "$(jq -c --arg now "$(now)" '.fetched_at = $now | .ok_at = $now | .stale_since = null | .backoff_until = null | .error = null' <<<"$c")"
    return 0
}

# cycle FORCE: one fetch cycle over the repositories
cycle() {
    local force="$1" st now bu gbu r nwo w c last gap why wanted=0 rc=0
    DONE_REPOS=()
    gh_installed || { echo "FAILED gh is not installed"; return 1; }
    now="$(epoch)" st="$(status_read)"
    bu="$(iso_epoch "$(jq -r '.backoff_until // ""' <<<"$st")")"
    # a backoff that a direct gh call set (src/gh.sh) stops the cycle too
    gbu="$(gh_backoff_until)"
    why="$(jq -r '[.kind, .error] | map(strings) | join(": ")' <<<"$st")"
    if [ "$gbu" -gt "$bu" ]; then
        bu="$gbu"
        gh_budget_read
        why="$(gh_wait_why "$B_WHY")${B_WHY:+: $B_WHY}"
        st="$(jq -c --arg e "$why" '.error = $e' <<<"$st")"
        # the panel shows the true next try: the later backoff of the direct gh call, not the fetcher's own
        [ "$(jq -r '.stale_since // ""' <<<"$st")" = "" ] ||
            status_write "$(jq -c --arg u "$(epoch_iso "$gbu")" '.backoff_until = $u | .next_at = $u' <<<"$(status_read)")"
    fi
    if [ "$bu" -gt "$now" ]; then
        mark_stale "$(jq -r --arg now "$(epoch_iso "$now")" '.stale_since // $now' <<<"$st")" "$(epoch_iso "$bu")" \
            "$(jq -r '.error // "GitHub calls wait (backoff)"' <<<"$st")"
        printf 'BACKOFF until %s%s\n' "$(epoch_iso "$bu")" "${why:+ ($why)}"; return 4
    fi
    gap="$EVERY"; [ "$force" -eq 0 ] || gap="$GAP"
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        lane_dir "$r" >/dev/null 2>&1 || continue
        [ -d "$(lane_dir "$r")" ] || continue
        c="$(cache_read "$r")"
        last="$(iso_epoch "$(jq -r '.fetched_at // ""' <<<"$c")")"
        # a forced refresh inside the gap still fetches a pull request URL its last query did not hold
        # (a PR just attached to a lane, lane.sh pr): read now, not at the timer's next cycle
        if [ $((now - last)) -lt "$gap" ] && { [ "$force" -eq 0 ] || ! wants "$r" >"$GHDIR/wants.$$" 2>/dev/null ||
            ! jq -e --argjson c "$(jq -c '.wants.urls // []' <<<"$c")" 'any(.urls[]; . as $u | $c | index($u) | not)' "$GHDIR/wants.$$" >/dev/null 2>&1; }; then
            rm -f "$GHDIR/wants.$$"
            wanted=1
            printf 'SKIP %s fetched %ss ago\n' "$r" $((now - last)); continue
        fi
        # a lane file that cannot be read: FAILED, the facts marked unknown (stale, with why), no query
        if ! w="$(wants "$r" 2>&1 >"$GHDIR/wants.$$")"; then
            w="$(printf '%s' "$w" | tr '\n' ' ' | sed 's/ *$//' | cut -c1-300)"
            # the repository too, so the engine shows this error, not "no GitHub facts yet"
            nwo="$(nwo_of "$r")"
            rm -f "$GHDIR/wants.$$"
            [ -n "$nwo" ] || { clear_stale "$r"; printf 'SKIP %s not a GitHub repository\n' "$r"; continue; }
            cache_write "$r" "$(jq -c --arg now "$(now)" --arg e "$w" --arg nwo "$nwo" '. + {schema: 1, stale_since: (.stale_since // $now), error: $e}
                | .repo = $nwo
                | .prs //= {} | .branches //= {} | .foreign //= {}' <<<"$c")"
            printf 'FAILED %s %s\n' "$r" "$w"
            wanted=1 rc=1; continue
        fi
        w="$(cat "$GHDIR/wants.$$")"; rm -f "$GHDIR/wants.$$"
        if [ "$(jq '(.urls | length) + (.branches | length)' <<<"$w")" -eq 0 ]; then
            # nothing to fetch is no failure: a stale mark left from an earlier failure clears, else
            # it never would (no query runs here again until a lane wants facts)
            clear_stale "$r"
            printf 'SKIP %s no open lane with a pull request or branch\n' "$r"; continue
        fi
        # no wanted pull request OPEN (or not yet read): only branches waiting for one, IDLE_EVERY
        if [ "$force" -eq 0 ] && [ $((now - last)) -lt "$IDLE_EVERY" ] && ! jq -e --argjson w "$w" '
            (.prs // {}) as $p | (.foreign // {}) as $f | (.branches // {}) as $b
            | any($w.urls[]; . as $u | (($f[$u] // ([$p[] | select(.url == $u)] | first)) // {state: "OPEN"}).state == "OPEN")
              or any($w.branches[]; $b[.] == null or any($b[.][]; ($p[tostring].state // "") == "OPEN"))' >/dev/null <<<"$c"; then
            printf 'SKIP %s fetched %ss ago, no open pull request (every %ss)\n' "$r" $((now - last)) "$IDLE_EVERY"; wanted=1; continue
        fi
        nwo="$(nwo_of "$r")"
        [ -n "$nwo" ] || { clear_stale "$r"; printf 'SKIP %s not a GitHub repository\n' "$r"; continue; }
        DONE_REPOS+=("$r")
        if [ "$force" -eq 0 ] && [ "$ETAG_GATE" = 1 ]; then
            unchanged "$r" "$nwo" "$w"
            case $? in
                0) printf 'UNCHANGED %s %s\n' "$r" "$nwo"; continue ;;
                2) fail_cycle "$FAIL_KIND" "$FAIL_HDR" "$FAIL_MSG"; return 4 ;;
            esac
        fi
        fetch_repo "$r" "$nwo" "$w"
        case $? in
            0) cache_write "$r" "$(jq -c --arg e "$ETAG" --argjson w "$w" '.etag = (if $e == "" then .etag else $e end) | .wants = $w' <<<"$(cache_read "$r")")"
               printf 'FETCHED %s %s\n' "$r" "$nwo" ;;
            2) printf 'FAILED %s\n' "$FAIL_MSG"; return 1 ;;
            3) gbu="$(gh_backoff_until)"
               [ "$gbu" -le "$now" ] || mark_stale "$(epoch_iso "$now")" "$(epoch_iso "$gbu")" "$FAIL_MSG"
               printf 'BACKOFF %s\n' "$FAIL_MSG"; return 4 ;;
            *) fail_cycle "$FAIL_KIND" "$FAIL_HDR" "$FAIL_MSG"; return 4 ;;
        esac
    done < <(repo_list)
    if [ ${#DONE_REPOS[@]} -gt 0 ]; then
        status_write "$(jq -c --arg now "$(now)" --arg next "$(epoch_iso $(($(epoch) + EVERY)))" \
            '. + {ok_at: $now, stale_since: null, backoff_until: null, error: null, kind: null, fails: 0, next_at: $next, first_error: null, tries: []}' <<<"$(status_read)")"
    elif [ "$wanted" -eq 0 ] && [ -z "$repos" ] && [ "$(jq -r '.stale_since // ""' <<<"$st")" != "" ]; then
        # no repository wants facts any more: the panel's stale alert clears, no later fetch would do it
        status_write "$(jq -c '. + {stale_since: null, backoff_until: null, error: null, kind: null, fails: 0, first_error: null, tries: []}' <<<"$(status_read)")"
    fi
    return "$rc"
}

case "$cmd" in
fetch)
    require_tools jq yq git
    lock_take || { echo "BUSY"; exit 5; }
    cycle 0; exit $? ;;
refresh)
    require_tools jq yq git
    end=$((SECONDS + 30))
    until lock_take; do
        [ "$SECONDS" -lt "$end" ] || { echo "BUSY"; exit 5; }
        sleep 1
    done
    rm -f "$REQUEST"
    cycle 1; exit $? ;;
request)
    mkdir -p "$GHDIR" && now >"$REQUEST" && echo "REQUESTED" ;;
status)
    status_read ;;
stale-line)
    st="$(status_read)"
    if [ "$(jq -r '.stale_since // ""' <<<"$st")" = "" ]; then
        # a backoff that a direct gh call set (a merge, a ready): the cached facts age meanwhile
        gh_budget_read
        [ "$B_UNTIL" -gt "$(epoch)" ] || exit 0
        jq -rn --argjson t "$B_UNTIL" --arg y "$(gh_wait_why "$B_WHY")" --arg w "$B_WHY" '"GitHub facts stale: \($y) (\($w)); next try \($t | localtime | strftime("%H:%M"))"'
        exit 0
    fi
    jq -r 'def hm: if . == null or . == "" then "?" else (fromdateiso8601 | localtime | strftime("%H:%M")) end;
        "GitHub facts stale since \(.stale_since | hm) (\(if .kind == "ratelimit" then "rate limited" elif .kind == "network" then "network error" else (.error // "error") end); next try \(.backoff_until | hm))"' <<<"$st" ;;
*) usage "$USAGE" ;;
esac
