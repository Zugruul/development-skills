#!/usr/bin/env bash
# section-ghscale.sh -- sourced by run-tests.sh; do not run standalone.
# GitHub cost grows with repositories, not with lanes: every read goes through the facts cache
# (ghfacts.sh, one batched GraphQL query per repository per cycle, with mergeable, the CI checks and
# who merged); merge.sh check and the sweep read the cache; the only direct calls are the writes and
# one fresh read of the one pull request right before a merge. Every gh call goes through one rate
# budget per user (src/gh.sh: a lock and a budget file, a per-minute rate and a burst cap); a 403/429
# or secondary-limit answer makes the next calls wait (no retry) and the facts show stale. gh's
# stderr stays in the stored error. Its own counting stub: every call is one line of gh.log.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

G_TMP="$(mktemp -d)"
G_BIN="$G_TMP/bin"
mkdir -p "$G_BIN" "$G_TMP/stub"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
# the counting stub: one line per call (the folder it ran in, the arguments)
#   $GH_STUB_DIR/limit   a secondary rate limit answer (HTTP 403; its content is the Retry-After)
#   api -i graphql       answers $GH_STUB_DIR/graphql-<folder>.json; the query goes to query-<folder>.txt
#   api -i repos/...     the ETag request: 304
#   pr view URL          answers $GH_STUB_DIR/pr.json[URL], else fails with gh's message on stderr
#   pr ready|merge       ok; repo view: o/<folder>; api .../annotations: $GH_STUB_DIR/annotations.json or []
cat >"$G_BIN/gh" <<'STUB'
#!/usr/bin/env bash
d="${GH_STUB_DIR:?}"
here="$(basename "$PWD")"
printf '%s\t%s\n' "$here" "$*" >>"$d/gh.log"
if [ -f "$d/limit" ]; then
    case "$1 $2" in "api -i") printf 'HTTP/2.0 403 Forbidden\r\nRetry-After: %s\r\n\r\n{"message":"You have exceeded a secondary rate limit."}\n' "$(cat "$d/limit")" ;; esac
    echo "gh: You have exceeded a secondary rate limit. Please wait a few minutes before you try again. (HTTP 403)" >&2
    exit 1
fi
case "$1 $2" in
"api -i")
    q="" path=""
    shift 2
    while [ $# -gt 0 ]; do case "$1" in -f) q="${2#query=}"; shift 2 ;; -H) shift 2 ;; *) path="$1"; shift ;; esac; done
    if [ "$path" = graphql ]; then
        printf '%s\n' "$q" >"$d/query-$here.txt"
        printf 'HTTP/2.0 200 OK\r\nContent-Type: application/json\r\n\r\n'
        cat "$d/graphql-$here.json"
        exit 0
    fi
    printf 'HTTP/2.0 304 Not Modified\r\nEtag: "e1"\r\n\r\n' ;;
"pr view")
    p="$(jq -c --arg u "$3" '.[$u] // empty' "$d/pr.json" 2>/dev/null)"
    [ -n "$p" ] || { echo "GraphQL: Could not resolve to a PullRequest with the number of ${3##*/}. (repository.pullRequest)" >&2; exit 1; }
    printf '%s\n' "$p" ;;
"pr ready" | "pr merge") echo "ok" ;;
"repo view") printf '{"nameWithOwner":"o/%s"}\n' "$here" ;;
*)
    case "$*" in
        api*/annotations*) if [ -f "$d/annotations.json" ]; then cat "$d/annotations.json"; else echo '[]'; fi ;;
        *) echo "stub: no answer for: $*" >&2; exit 1 ;;
    esac ;;
esac
STUB
chmod +x "$G_BIN/gh"
gx() { # script args...: a plugin script with the counting stub; the budget off unless the test sets it
    local s="$1"; shift
    env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL \
        XDG_CONFIG_HOME="$G_TMP/config" PATH="$FIX/stub-herdr:$G_BIN:$PATH" GRAPH_GH="$G_BIN/gh" \
        HERDR_STUB_DIR="$G_TMP" GH_STUB_DIR="$G_TMP/stub" NO_COLOR=1 \
        HERDR_GRAPH_GH_PER_MIN="${G_PER_MIN:-0}" HERDR_GRAPH_GH_BURST="${G_BURST:-}" HERDR_GRAPH_GH_WAIT="${G_WAIT:-}" \
        bash "$PLUGIN/scripts/$s.sh" "$@"
}
calls() { # [pattern]: the stub's calls (matching the pattern)
    grep -c -- "${1:-.}" "$G_TMP/stub/gh.log" 2>/dev/null || true
}
n_is() { # name expected-number actual: exact, not a substring
    check "$1" "[$2]" "[$3]"
}
reset_calls() { : >"$G_TMP/stub/gh.log"; }
budget_reset() { rm -rf "${XDG_STATE_HOME:?}/herdr-graph/gh"; }
printf '{}' >"$G_TMP/state.json"
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# pr_node NUMBER REPO BRANCH HEAD CHECK-STATUS: one pull request as the GraphQL query answers it
pr_node() {
    jq -cn --argjson n "$1" --arg r "$2" --arg b "$3" --arg h "$4" --arg s "$5" '{number: $n, url: "https://github.com/o/\($r)/pull/\($n)",
        state: "OPEN", isDraft: false, mergedAt: null, updatedAt: "2026-01-01T00:00:00Z", headRefOid: $h, headRefName: $b,
        baseRefName: "main", isCrossRepository: false, reviewDecision: "", createdAt: "2000-01-01T00:00:00Z",
        mergeable: "MERGEABLE", mergedBy: null, reviews: {nodes: []},
        commits: {nodes: [{commit: {statusCheckRollup: {state: (if $s == "COMPLETED" then "SUCCESS" else "PENDING" end),
            contexts: {nodes: [{__typename: "CheckRun", name: "build", status: $s, conclusion: (if $s == "COMPLETED" then "SUCCESS" else null end),
                                detailsUrl: "https://github.com/o/\($r)/actions/runs/1/job/\($n)"}]}}}}]}}'
}

# ---- 50 lanes in 2 repositories -------------------------------------------------------------
LANES=25
for r in ra rb; do
    git init -q -b main "$G_TMP/$r" && git -C "$G_TMP/$r" commit -q --allow-empty -m init
    (cd "$G_TMP/$r" && gx lane new --repo . --lane tmpl --pattern solo --idea x --gate true --branch feat/tmpl >/dev/null &&
        gx lane set --repo . --lane tmpl --key pr --value "https://github.com/o/$r/pull/999" >/dev/null &&
        for n in impl tests; do gx lane node --repo . --lane tmpl --node "$n" --status "done" --result pass >/dev/null 2>&1; done)
    d="$G_TMP/$r/.git/herdr-graph"
    head="$(git -C "$G_TMP/$r" rev-parse HEAD)"
    nodes=""
    for i in $(seq 1 "$LANES"); do
        name="$r$(printf '%02d' "$i")"
        sed -e "s/tmpl/$name/g" -e "s#pull/999#pull/$i#" "$d/tmpl.yaml" >"$d/$name.yaml"
        git -C "$G_TMP/$r" branch "feat/$name"
        nodes="$nodes\"p$i\": $(pr_node "$i" "$r" "feat/$name" "$head" IN_PROGRESS),"
    done
    rm -f "$d/tmpl.yaml"
    printf '{"data": {"r": {%s "rebaseMergeAllowed": true}}}\n' "$nodes" >"$G_TMP/stub/graphql-$r.json"
    # the repository's name is known (no repo view): the origin is not GitHub here
    printf '{"schema": 1, "repo": "o/%s"}\n' "$r" >"$d/gh-facts.json"
    gx session automerge on --repo "$G_TMP/$r" >/dev/null
done

echo "== ghscale: one batched query per repository, with merge facts =="
reset_calls
gx ghfacts fetch --repo "$G_TMP/ra" --repo "$G_TMP/rb" >/dev/null 2>&1
n_is "one cycle: one GraphQL query per repository (2 for 50 lanes)" "2" "$(calls 'graphql')"
n_is "and no other call" "2" "$(calls)"
n_is "the ETag request is off by default (CI results do not change the pull request list)" "0" "$(calls 'pulls?state=all')"
q="$(cat "$G_TMP/stub/query-ra.txt" 2>/dev/null)"
check "the query asks for mergeable" "mergeable" "$q"
check "and the CI checks (statusCheckRollup)" "statusCheckRollup" "$q"
check "and who merged" "mergedBy" "$q"
check "and whether the repository permits rebase" "rebaseMergeAllowed" "$q"
c="$G_TMP/ra/.git/herdr-graph/gh-facts.json"
check "the cache keeps mergeable" "MERGEABLE" "$(jq -r '.prs["3"].mergeable' "$c" 2>/dev/null)"
check "and the checks in gh's statusCheckRollup shape" "build IN_PROGRESS" "$(jq -r '.prs["3"].checks[0] | "\(.name) \(.status)"' "$c" 2>/dev/null)"
check "and the repository's rebase setting" "true" "$(jq -r '.settings.rebaseMergeAllowed' "$c" 2>/dev/null)"

echo "== ghscale: a minute of ticks, sweeps, merge checks and panel refreshes =="
# the facts are fresh: another fetch cycle in the same minute sends nothing
reset_calls
gx ghfacts fetch --repo "$G_TMP/ra" --repo "$G_TMP/rb" >/dev/null 2>&1
gx engine tick --act --repo "$G_TMP/ra" --repo "$G_TMP/rb" >/dev/null 2>&1
gx merge sweep --repo "$G_TMP/ra" >/dev/null 2>&1
gx merge sweep --repo "$G_TMP/rb" >/dev/null 2>&1
for l in ra01 ra02 rb01 rb02; do gx merge check --repo "$G_TMP/${l:0:2}" --lane "$l" >/dev/null 2>&1; done
for _ in 1 2 3; do gx status --json --repo "$G_TMP/ra" --repo "$G_TMP/rb" >/dev/null 2>&1; done
HERDR_GRAPH_EVENT=1 gx status --json >/dev/null 2>&1
n_is "50 lanes, a whole minute: no gh call besides the cycle's batched reads" "0" "$(calls)"
out="$(gx merge check --repo "$G_TMP/ra" --lane ra05 2>&1)"
check "merge.sh check decides from the cache" "CI checks not passed: build" "$out"
n_is "with no gh call" "0" "$(calls)"

echo "== ghscale: merge.sh with no cached facts =="
rm -f "$G_TMP/rb/.git/herdr-graph/gh-facts.json"
out="$(gx merge check --repo "$G_TMP/rb" --lane rb03 2>&1)"
check "no facts yet: it says so and how to get them" "no GitHub facts yet" "$out"
n_is "still no gh call" "0" "$(calls)"

# ---- the one lane that is ready: the one fresh read right before the merge -------------------
M="$G_TMP/m"
git init -q -b main "$M" && git -C "$M" commit -q --allow-empty -m init
git -C "$M" worktree add -q -b feat/c "$G_TMP/wt-c" main
git -C "$G_TMP/wt-c" commit -q --allow-empty -m "docs: c"
(cd "$M" && gx lane new --repo . --lane c --pattern solo --idea x --gate true --branch feat/c >/dev/null &&
    gx lane set --repo . --lane c --key pr --value https://github.com/o/m/pull/9 >/dev/null &&
    for n in impl tests; do gx lane node --repo . --lane c --node "$n" --status "done" --result pass >/dev/null 2>&1; done)
gx session automerge on --repo "$M" --lane c >/dev/null
MH="$(git -C "$G_TMP/wt-c" rev-parse HEAD)"
mcache() { # head check-status [conclusion]: the cached facts of PR 9
    jq -cn --arg h "$1" --arg s "$2" --arg c "${3:-SUCCESS}" --arg now "$NOW" '{schema: 1, repo: "o/m", fetched_at: $now, ok_at: $now,
        prs: {"9": {number: 9, url: "https://github.com/o/m/pull/9", state: "OPEN", isDraft: false, headRefOid: $h, headRefName: "feat/c",
            baseRefName: "main", isCrossRepository: false, reviewDecision: "", createdAt: "2000-01-01T00:00:00Z", mergeable: "MERGEABLE",
            mergedBy: "", reviews: [],
            checks: [{__typename: "CheckRun", name: "build", status: $s, conclusion: (if $s == "COMPLETED" then $c else null end),
                      detailsUrl: "https://github.com/o/m/actions/runs/1/job/43"}]}}}' >"$M/.git/herdr-graph/gh-facts.json"
}
fresh() { # head: what gh pr view answers right now
    jq -cn --arg h "$1" '{"https://github.com/o/m/pull/9": {number: 9, url: "https://github.com/o/m/pull/9", state: "OPEN", isDraft: false,
        headRefOid: $h, headRefName: "feat/c", baseRefName: "main", reviewDecision: "", mergeable: "MERGEABLE",
        statusCheckRollup: [{__typename: "CheckRun", name: "build", status: "COMPLETED", conclusion: "SUCCESS"}]}}' >"$G_TMP/stub/pr.json"
}

echo "== ghscale: the merge-time read =="
mcache "$MH" COMPLETED
fresh "$MH"
reset_calls
check "check: ready from the cache" "MERGE READY c" "$(gx merge check --repo "$M" --lane c 2>&1)"
n_is "with no gh call" "0" "$(calls)"
reset_calls
out="$(gx merge run --repo "$M" --lane c 2>&1)"
check "run merges" "MERGED c" "$out"
check "after one fresh read and the merge, nothing else" "pr view https://github.com/o/m/pull/9|pr merge https://github.com/o/m/pull/9" \
    "$(cut -f2 "$G_TMP/stub/gh.log" | awk '{print $1, $2, $3}' | paste -sd'|')"

echo "== ghscale: a fresh read that disagrees updates the cache =="
lane_reopen() { yq -i '.state = "landable" | del(.facts.pr) | .history += ["test: reopened"]' "$M/.git/herdr-graph/c.yaml"; }
lane_reopen
mcache "$MH" COMPLETED
fresh "0000000000000000000000000000000000000000"
reset_calls
out="$(gx merge run --repo "$M" --lane c 2>&1)"
check "the fresh head wins over the cache" "is not the checked branch head" "$out"
n_is "one read, no merge" "1" "$(calls)"
reset_calls
out="$(gx merge run --repo "$M" --lane c 2>&1)"
check "the next run reads the updated cache: same verdict" "is not the checked branch head" "$out"
n_is "and calls nothing" "0" "$(calls)"

echo "== ghscale: gh's stderr stays in the stored error =="
mcache "$MH" COMPLETED
rm -f "$G_TMP/stub/pr.json"
reset_calls
out="$(gx merge run --repo "$M" --lane c 2>&1)"
check "the merge-time read names gh's message" "Could not resolve to a PullRequest" "$out"
check "the merge record keeps it too" "Could not resolve to a PullRequest" "$(jq -r .reason "$M/.git/herdr-graph/merge/c.json" 2>/dev/null)"
out="$(cd "$M" && gx review-owner --pr https://github.com/o/m/pull/77 2>&1)"
check "review-owner.sh names gh's message" "Could not resolve to a PullRequest" "$out"
n_is "no gh read anywhere drops its stderr into /dev/null" "0" \
    "$(grep -n 'gh_call[^|]*2>/dev/null' "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh | grep -vc "^[^:]*:[0-9]*:[[:space:]]*#")"
n_is "the engine itself calls gh nowhere (the close reads the cache)" "0" "$(grep -c 'gh_call' "$PLUGIN/scripts/engine.sh")"

echo "== ghscale: billing annotations are read once per check run =="
mcache "$MH" COMPLETED FAILURE
reset_calls
gx merge check --repo "$M" --lane c >/dev/null 2>&1
gx merge check --repo "$M" --lane c >/dev/null 2>&1
n_is "two checks of a failed job: one annotations read" "1" "$(calls annotations)"

echo "== ghscale: one rate budget per user =="
budget_reset
reset_calls
G_PER_MIN=6 G_BURST=2 G_WAIT=0
for _ in 1 2 3 4 5; do (cd "$M" && gx review-owner --pr https://github.com/o/m/pull/77 >/dev/null 2>&1); done
out="$(cd "$M" && gx review-owner --pr https://github.com/o/m/pull/77 2>&1)"
n_is "a burst cap of 2: only 2 calls reach gh" "2" "$(calls)"
check "the rest wait, and say why" "budget" "$out"
check "the budget file is per user" "budget" "$(ls "$XDG_STATE_HOME/herdr-graph/gh" 2>/dev/null)"
unset G_PER_MIN G_BURST G_WAIT

echo "== ghscale: a secondary limit makes the next calls wait, without retry =="
budget_reset
rm -f "$XDG_STATE_HOME/herdr-graph/gh/status.json"
printf '120' >"$G_TMP/stub/limit"
jq '.fetched_at = null' "$G_TMP/ra/.git/herdr-graph/gh-facts.json" >"$G_TMP/c.json" && mv "$G_TMP/c.json" "$G_TMP/ra/.git/herdr-graph/gh-facts.json"
reset_calls
out="$(gx ghfacts fetch --repo "$G_TMP/ra" 2>&1)"
check "the limited cycle backs off" "BACKOFF until" "$out"
n_is "with one call" "1" "$(calls)"
n_is "Retry-After sets the wait" "1" "$(jq -rn --arg t "$(jq -r .backoff_until "$XDG_STATE_HOME/herdr-graph/gh/status.json" 2>/dev/null)" \
    '(($t | fromdateiso8601) - now) | if . > 100 and . <= 121 then 1 else 0 end' 2>/dev/null)"
rm -f "$G_TMP/stub/limit"
mcache "$MH" COMPLETED
fresh "$MH"
for _ in 1 2 3; do gx ghfacts fetch --repo "$G_TMP/ra" >/dev/null 2>&1; done
out="$(gx merge run --repo "$M" --lane c 2>&1)"
check "a merge waits too" "GitHub calls wait" "$out"
out="$(cd "$M" && gx review-owner --pr https://github.com/o/m/pull/77 2>&1)"
check "so does any other gh call" "GitHub calls wait" "$out"
n_is "no call reached gh during the backoff" "1" "$(calls)"
check "the panel shows the facts stale" "GitHub facts stale since" "$(gx ghfacts stale-line 2>&1)"
check "a limited direct call backs off as well" "secondary rate limit" "$(cat "$XDG_STATE_HOME/herdr-graph/gh/budget" 2>/dev/null)"

rm -rf "${G_TMP:?}"
unset G_TMP G_BIN M MH LANES NOW
