#!/usr/bin/env bash
# section-ghfacts.sh -- sourced by run-tests.sh; do not run standalone.
# The GitHub facts fetcher (ghfacts.sh): one batched GraphQL query per repository per interval, one
# fetcher at a time, merged pull requests left out, backoff with a stale marker instead of retries,
# the forced refresh's gap and backoff (engine.sh facts --refresh), and one repo view per repository.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

K_TMP="$(mktemp -d)"
K_STATE="$K_TMP/state"
K_GH="$K_TMP/gh"
mkdir -p "$K_GH"
printf '{"agents":{}}' >"$K_TMP/state.json"
# K_GHBIN: the gh the scripts call (the stub, or a slow one)
K_GHBIN="$FIX/stub-gh/gh"
kx() { local s="$1"; shift; (cd "$K_TMP" && env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL -u HERDR_PANE_ID \
    XDG_STATE_HOME="$K_STATE" PATH="$FIX/stub-herdr:$PATH" GRAPH_GH="$K_GHBIN" HERDR_STUB_DIR="$K_TMP" GH_STUB_DIR="$K_GH" \
    HERDR_GRAPH_NO_SIGNAL=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
kq() { grep -c '^api -i graphql' "$K_GH/gh.log" 2>/dev/null; }      # the GraphQL queries so far
kcalls() { grep -c . "$K_GH/gh.log" 2>/dev/null; }                   # every gh call so far
kclear() { : >"$K_GH/gh.log"; }
kcache() { printf '%s/.git/herdr-graph/gh-facts.json' "$K_TMP/$1"; }
# kold REPO...: the cache's last fetch long ago (the interval has passed)
kold() { local r; for r in "$@"; do [ -f "$(kcache "$r")" ] && jq '.fetched_at = "2000-01-01T00:00:00Z"' "$(kcache "$r")" >"$K_TMP/c.tmp" && mv "$K_TMP/c.tmp" "$(kcache "$r")"; done; }
kst() { jq -r "$1" "$K_STATE/herdr-graph/gh/status.json" 2>/dev/null; }
# klift: the backoff is over, in the fetcher's status and in the per-user gh budget (src/gh.sh)
klift() {
    jq '.backoff_until = "2000-01-01T00:00:00Z"' "$K_STATE/herdr-graph/gh/status.json" >"$K_TMP/s.tmp" && mv "$K_TMP/s.tmp" "$K_STATE/herdr-graph/gh/status.json"
    rm -f "${K_STATE:?}/herdr-graph/gh/budget"
}
# krepo NAME ORIGIN LANES: a repository with LANES open lanes, each with its own pull request
# (numbers from the name's base: a 1..8, b 11..18) and branch; the first through lane.sh (it
# registers the repository), the others copies of its lane file
krepo() {
    local r="$K_TMP/$1" base i
    base=0; [ "$1" = a ] || base=10
    git init -q -b main "$r" && git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
    [ -z "$2" ] || git -C "$r" remote add origin "$2"
    kx lane new --repo "$r" --lane x1 --pattern solo --idea x --gate true --branch "feat/$1-1" >/dev/null 2>&1
    kx lane set --repo "$r" --lane x1 --key pr --value "https://github.com/o/$1/pull/$((base + 1))" >/dev/null 2>&1
    for i in $(seq 2 "$3"); do
        yq ".lane = \"x$i\" | .branch = \"feat/$1-$i\" | .pr = \"https://github.com/o/$1/pull/$((base + i))\"" "$r/.git/herdr-graph/x1.yaml" >"$r/.git/herdr-graph/x$i.yaml"
    done
}
kpr() { # REPO NUMBER STATE: the pull request in gh.json
    local j='{}'
    [ -f "$K_GH/gh.json" ] && j="$(cat "$K_GH/gh.json")"
    jq -c --arg u "https://github.com/o/$1/pull/$2" --argjson n "$2" --arg s "$3" --arg b "feat/$1-$(($2 % 10))" \
        '.[$u] = {number: $n, url: $u, state: $s, isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: "abc", baseRefName: "main", createdAt: "2999-01-01T00:00:00Z", title: "change \($n)"}' <<<"$j" >"$K_GH/gh.json"
}
krepo a https://github.com/o/a.git 8
krepo b git@github.com:o/b.git 8
for i in 1 2 3 4 5 6 7 8; do kpr a "$i" OPEN; kpr b $((10 + i)) OPEN; done

echo "== gh facts: test 5, one batched query per repository per interval =="
kclear
out="$(kx ghfacts fetch 2>&1)"
check "both repositories fetched" "FETCHED $K_TMP/b o/b" "$out"
check "2 repositories x 8 lanes: exactly 2 GraphQL queries" "[2]" "[$(kq)]"
check "each asks for its 8 pull requests in one query" "[8]" "[$(grep '^api -i graphql' "$K_GH/gh.log" | head -1 | grep -o 'pullRequest(number: ' | wc -l | tr -d ' ')]"
check "the cache holds them" "[8]" "[$(jq '.prs | length' "$(kcache b)")]"
check "the query asks for each pull request's title (the standup's started line)" "title" "$(grep '^api -i graphql' "$K_GH/gh.log" | head -1)"
check_eq "the cache keeps the title" '"change 11"' "$(jq -c '.prs["11"].title' "$(kcache b)")"
check "no repo view: owner/name come from the origin URL" "[0]" "[$(grep -c '^repo view' "$K_GH/gh.log")]"
kclear
out="$(kx ghfacts fetch 2>&1)"
check "a second cycle within the interval skips" "SKIP $K_TMP/a fetched" "$out"
check "and makes no gh call at all" "[0]" "[$(kcalls)]"
# two fetchers at once (a slow gh, so they overlap): one runs, the other leaves BUSY
printf '#!/usr/bin/env bash\nsleep 1\nexec "%s" "$@"\n' "$FIX/stub-gh/gh" >"$K_TMP/slow-gh"; chmod +x "$K_TMP/slow-gh"
K_GHBIN="$K_TMP/slow-gh"
kold a b; kclear
kx ghfacts fetch >"$K_TMP/f1" 2>&1 &
p1=$!
sleep 0.3
kx ghfacts fetch >"$K_TMP/f2" 2>&1 &
p2=$!
wait "$p1" "$p2"
K_GHBIN="$FIX/stub-gh/gh"
check "two fetchers started together: one leaves BUSY" "BUSY" "$(cat "$K_TMP/f1" "$K_TMP/f2")"
check "and only one cycle's queries ran" "[2]" "[$(kq)]"
check "the lock is gone after it" "gone" "$([ -d "$K_STATE/herdr-graph/gh/fetch.lock" ] && echo there || echo gone)"
# a merged pull request is not asked for again
kpr a 1 MERGED
kold a; kx ghfacts fetch --repo "$K_TMP/a" >/dev/null 2>&1
kx engine tick --repo "$K_TMP/a" >/dev/null 2>&1
check "the tick records the merge from the cache" "MERGED" "$(yq -r '.facts.pr.state' "$K_TMP/a/.git/herdr-graph/x1.yaml")"
kold a; kclear
kx ghfacts fetch --repo "$K_TMP/a" >/dev/null 2>&1
check "the next query is sent" "[1]" "[$(kq)]"
check_absent "without the merged pull request" "p1: pullRequest(number: 1)" "$(cat "$K_GH/gh.log")"
check "with the open ones" "p2: pullRequest(number: 2)" "$(cat "$K_GH/gh.log")"

echo "== gh facts: the query asks for its rateLimit cost; status.json keeps it =="
check "the query asks for rateLimit { cost remaining resetAt }" "rateLimit { cost remaining resetAt }" "$(grep '^api -i graphql' "$K_GH/gh.log" | tail -1)"
check "status.json keeps the cost of the last query" "1 4999 2999-01-01T00:00:00Z" "$(kst '"\(.rate_limit.cost) \(.rate_limit.remaining) \(.rate_limit.resetAt)"')"
check "and the time it was read" "ok" "$(kst 'if (.rate_limit.at // "") | test("^[0-9]{4}-") then "ok" else "missing" end')"

echo "== gh facts: HERDR_GRAPH_GH_LOG=on logs one line per gh call (time, caller, first two args) =="
K_CALLS="$K_STATE/herdr-graph/gh/calls.log"
rm -f "$K_CALLS"
kold a; kx ghfacts fetch --repo "$K_TMP/a" >/dev/null 2>&1
check "the setting off (the default): no calls.log" "none" "$([ -e "$K_CALLS" ] && echo there || echo none)"
kold a; kclear
HERDR_GRAPH_GH_LOG=on kx ghfacts fetch --repo "$K_TMP/a" >/dev/null 2>&1
check "on: one line per gh call" "[$(kcalls)]" "[$(grep -c . "$K_CALLS" 2>/dev/null)]"
check "the line holds the time, the caller and the first two arguments" "ok" \
    "$(awk -F'\t' 'NF == 3 && $1 ~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}T/ && $2 ~ /^ghfacts\.sh:[0-9]+ fetch_repo$/ && $3 == "gh api -i" {print "ok"; exit}' "$K_CALLS")"
check_absent "never the query text (the third argument on)" "graphql" "$(cat "$K_CALLS")"

echo "== gh facts: resume.sh --fetch refreshes the facts first (ghfacts.sh refresh) =="
kold a b; kclear
kx resume --fetch --repo "$K_TMP/a" --repo "$K_TMP/b" >/dev/null 2>&1
check "--fetch sends one query per repository before its tick" "[2]" "[$(kq)]"

echo "== gh facts: test 6, backoff with a stale marker instead of retries =="
: >"$K_GH/gh-ratelimit"
kold a b; kclear
out="$(kx ghfacts fetch 2>&1)"; rc=$?
check_rc "a rate-limit answer: exit 4" 4 "$rc"
check "it backs off" "BACKOFF until" "$out"
check "one gh call, no retry" "[1]" "[$(kcalls)]"
check "stale_since is set" "Z" "$(kst '.stale_since // ""')"
check "backoff_until is set" "Z" "$(kst '.backoff_until // ""')"
check "the cache of the repository is marked stale too" "Z" "$(jq -r '.stale_since // ""' "$(kcache a)")"
check "the last good facts stay in the cache" "[8]" "[$(jq '.prs | length' "$(kcache a)")]"
check "a repository the cycle never reached is marked stale too" "Z" "$(jq -r '.stale_since // ""' "$(kcache b)")"
check "with the same backoff_until" "$(kst .backoff_until)" "$(jq -r '.backoff_until // ""' "$(kcache b)")"
kclear
for i in 1 2 3; do kold a b; kx ghfacts fetch >/dev/null 2>&1; done
check "three more cycles before backoff_until: no gh call" "[0]" "[$(kcalls)]"
kx engine tick --repo "$K_TMP/a" >/dev/null 2>&1
check "a tick marks the lane's facts unknown, nothing moves on them" "GitHub facts stale since" "$(yq -r '.facts.pr.error // ""' "$K_TMP/a/.git/herdr-graph/x2.yaml")"
kx engine tick --repo "$K_TMP/b" >/dev/null 2>&1
check "the lane facts of that repository are unknown too" "GitHub facts stale since" "$(yq -r '.facts.pr.error // ""' "$K_TMP/b/.git/herdr-graph/x2.yaml")"
rm -f "$K_GH/gh-ratelimit"
klift
kold a b; kclear
out="$(kx ghfacts fetch 2>&1)"
check "the time passed and the limit is gone: it fetches again" "FETCHED" "$out"
check "one query per repository" "[2]" "[$(kq)]"
check "stale_since is cleared" "[]" "[$(kst '.stale_since // ""')]"
check "and in the cache" "[]" "[$(jq -r '.stale_since // ""' "$(kcache a)")]"
check "the panel's stale line is gone" "[]" "[$(kx ghfacts stale-line 2>&1)]"
printf '120' >"$K_GH/gh-ratelimit"
kold a b
now="$(date -u +%s)"
kx ghfacts fetch >/dev/null 2>&1
bu="$(jq -rn --arg t "$(kst .backoff_until)" '$t | fromdateiso8601' 2>/dev/null || echo 0)"
check "retry-after: 120 gives backoff_until = now + 120" "yes" "$([ "$bu" -ge $((now + 118)) ] && [ "$bu" -le $((now + 125)) ] && echo yes || echo "no ($((bu - now)) s)")"
rm -f "$K_GH/gh-ratelimit"

echo "== gh facts: test 8, the forced refresh keeps its gap and the backoff =="
kclear
out="$(kx engine facts --refresh 2>&1)"; rc=$?
check_rc "during backoff: exit 4" 4 "$rc"
check "it says until when" "BACKOFF until" "$out"
check "and makes no gh call" "[0]" "[$(kcalls)]"
klift
kold a b; kclear
out="$(kx engine facts --refresh 2>&1)"; rc=$?
check_rc "a forced refresh: exit 0" 0 "$rc"
check "it fetches now" "FETCHED" "$out"
# the 15 s gap reads the real clock; a slow machine's first refresh (it ticks too) can take longer,
# so the second one counts within a wide test gap (HERDR_GRAPH_GH_GAP)
out="$(export HERDR_GRAPH_GH_GAP=600; kx engine facts --refresh 2>&1)"
check "a second one within 15 s skips" "SKIP" "$out"
check "two refreshes within 15 s: one fetch (one query per repository)" "[2]" "[$(kq)]"
check "the refresh request file is honoured and removed" "gone" "$(kx ghfacts request >/dev/null; kx engine facts --refresh >/dev/null 2>&1; [ -f "$K_STATE/herdr-graph/gh/refresh.request" ] && echo there || echo gone)"

echo "== gh facts: gh's hint block on stderr changes nothing =="
klift; gh_hint >"$K_GH/gh-hint-err"
kold a b; kclear
out="$(kx ghfacts fetch 2>&1)"; rc=$?
check_rc "the hint on stderr: the fetch succeeds" 0 "$rc"
check "the hint on stderr: the facts are fetched" "FETCHED $K_TMP/a o/a" "$out"
printf '120' >"$K_GH/gh-ratelimit"
kold a b
out="$(kx ghfacts fetch 2>&1)"; rc=$?
check_rc "the hint and a rate limit: exit 4" 4 "$rc"
check "the hint and a rate limit: the kind and the message stay" "(ratelimit: API rate limit already exceeded for user ID 1.)" "$out"
rm -f "$K_GH/gh-ratelimit"; klift
echo "error connecting to api.github.com" >"$K_GH/gh-fail"
kold a b
check "the hint and a network error: the error is gh's" "(network: error connecting to api.github.com)" "$(kx ghfacts fetch 2>&1)"
rm -f "$K_GH/gh-fail" "$K_GH/gh-hint-err"; klift
kx ghfacts fetch >/dev/null 2>&1

echo "== gh facts: the panel's [why] facts - the first error of the episode, each try, cleared by a success =="
echo "Could not resolve hostname github.com" >"$K_GH/gh-fail"
kold a b; kx ghfacts fetch >/dev/null 2>&1; klift
echo "dial tcp: lookup api.github.com: no such host" >"$K_GH/gh-fail"
kold a b; kx ghfacts fetch >/dev/null 2>&1
check "the first error of the episode stays" "Could not resolve hostname github.com" "$(kst '.first_error // ""')"
check "the last error is the newest" "no such host" "$(kst '.error // ""')"
check "each try with its time and its error" "[2]" "[$(kst '[.tries[] | select(.at != null and .error != null)] | length')]"
check "the tries in order" "Could not resolve hostname github.com|dial tcp: lookup api.github.com: no such host" "$(kst '[.tries[].error] | join("|")')"
# a direct gh call backs off longer than the fetcher: the next try the panel shows is that later time
klift
later=$(( $(date -u +%s) + 900 ))
printf '5000 %s %s 1 ratelimit: limited\n' "$(date -u +%s)" "$later" >"$K_STATE/herdr-graph/gh/budget"
kold a b; kx ghfacts fetch >/dev/null 2>&1
check "the next try follows the later gh backoff" "$(jq -rn --argjson s "$later" '$s | todate')" "$(kst '.backoff_until // ""')"
rm -f "$K_GH/gh-fail"; klift
kold a b; kx ghfacts fetch >/dev/null 2>&1
check "a success clears the stale mark (the alert ends by itself)" "[]" "[$(kst '.stale_since // ""')]"
check "and the first error" "[]" "[$(kst '.first_error // ""')]"
check "and the tries" "[0]" "[$(kst '.tries | length')]"

echo "== gh facts: one repo view per repository (repo_nwo) =="
krepo c "" 3
kpr c 11 OPEN
kclear
kx ghfacts fetch --repo "$K_TMP/c" >/dev/null 2>&1
check "no GitHub origin: one repo view for 3 lanes" "[1]" "[$(grep -c '^repo view' "$K_GH/gh.log")]"
kold c
kx ghfacts fetch --repo "$K_TMP/c" >/dev/null 2>&1
kx engine tick --repo "$K_TMP/c" >/dev/null 2>&1
check "the next cycle and the tick read it from the cache: still one" "[1]" "[$(grep -c '^repo view' "$K_GH/gh.log")]"

echo "== gh facts: branch-only wants wait HERDR_GRAPH_GH_IDLE_EVERY (150 s), an OPEN pull request 60 s =="
# kago REPO SECONDS: the cache's last fetch SECONDS ago
kago() { jq --arg t "$(jq -rn --argjson s $(($(date -u +%s) - $2)) '$s | todate')" '.fetched_at = $t' "$(kcache "$1")" >"$K_TMP/c.tmp" && mv "$K_TMP/c.tmp" "$(kcache "$1")"; }
git init -q -b main "$K_TMP/d" && git -C "$K_TMP/d" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$K_TMP/d" remote add origin https://github.com/o/d.git
kx lane new --repo "$K_TMP/d" --lane y1 --pattern solo --idea x --gate true --branch feat/d-1 >/dev/null 2>&1
klift; kold d; kclear
kx ghfacts fetch --repo "$K_TMP/d" >/dev/null 2>&1
check "a branch never read is fetched at once" "[1]" "[$(kq)]"
kago d 90; kclear
out="$(kx ghfacts fetch --repo "$K_TMP/d" 2>&1)"
check "branch only, no pull request, 90 s ago: skipped" "no open pull request (every 150s)" "$out"
check "and no gh call" "[0]" "[$(kcalls)]"
kago d 160
out="$(kx ghfacts fetch --repo "$K_TMP/d" 2>&1)"
check "160 s ago: fetched" "FETCHED $K_TMP/d" "$out"
kago d 90; kclear
out="$(HERDR_GRAPH_GH_IDLE_EVERY=80 kx ghfacts fetch --repo "$K_TMP/d" 2>&1)"
check "HERDR_GRAPH_GH_IDLE_EVERY=80 sets the interval" "FETCHED $K_TMP/d" "$out"
kago d 20; kclear
out="$(kx engine facts --refresh --repo "$K_TMP/d" 2>&1)"
check "a refresh still fetches at once (15 s gap)" "[1]" "[$(kq)]"
kx lane set --repo "$K_TMP/d" --lane y1 --key pr --value "https://github.com/o/d/pull/31" >/dev/null 2>&1
kpr d 31 OPEN
kold d; kx ghfacts fetch --repo "$K_TMP/d" >/dev/null 2>&1
kago d 90; kclear
out="$(kx ghfacts fetch --repo "$K_TMP/d" 2>&1)"
check "a wanted OPEN pull request, 90 s ago: fetched (60 s)" "FETCHED $K_TMP/d" "$out"
kpr d 31 CLOSED
kold d; kx ghfacts fetch --repo "$K_TMP/d" >/dev/null 2>&1
kago d 90; kclear
out="$(kx ghfacts fetch --repo "$K_TMP/d" 2>&1)"
check "the pull request CLOSED, 90 s ago: skipped" "no open pull request" "$out"
unset -f kago

echo "== gh facts: the ETag gate (HERDR_GRAPH_GH_ETAG=1): 304, changed wants, 403 =="
klift; rm -f "$K_GH/gh-ratelimit"
printf '"e1"' >"$K_GH/etag"
kold a; kclear
out="$(HERDR_GRAPH_GH_ETAG=1 kx ghfacts fetch --repo "$K_TMP/a" 2>&1)"
check "no ETag in the cache yet: the query runs" "FETCHED $K_TMP/a" "$out"
check "the cache keeps the ETag" '"e1"' "$(jq -r '.etag // ""' "$(kcache a)")"
check "and the wanted set of that query" "[7]" "[$(jq '.wants.urls | length' "$(kcache a)")]"
kold a; kclear
out="$(HERDR_GRAPH_GH_ETAG=1 kx ghfacts fetch --repo "$K_TMP/a" 2>&1)"
check "a 304 with the same wants: UNCHANGED" "UNCHANGED $K_TMP/a o/a" "$out"
check "the conditional request sends the stored ETag" 'If-None-Match: "e1"' "$(cat "$K_GH/gh.log")"
check "and no GraphQL query" "[0]" "[$(kq)]"
check "fetched_at moves" "yes" "$(jq -r 'if .fetched_at != "2000-01-01T00:00:00Z" then "yes" else "no" end' "$(kcache a)")"
yq 'del(.facts) | .lane = "x9" | .branch = "feat/a-9" | .pr = "https://github.com/o/a/pull/9"' "$K_TMP/a/.git/herdr-graph/x2.yaml" >"$K_TMP/a/.git/herdr-graph/x9.yaml"
kpr a 9 OPEN
kold a; kclear
out="$(HERDR_GRAPH_GH_ETAG=1 kx ghfacts fetch --repo "$K_TMP/a" 2>&1)"
check "a 304 with changed wants: the query runs" "FETCHED $K_TMP/a" "$out"
check "one query, for the new pull request too" "p9: pullRequest(number: 9)" "$(grep '^api -i graphql' "$K_GH/gh.log")"
: >"$K_GH/gh-ratelimit"
kold a; kclear
out="$(HERDR_GRAPH_GH_ETAG=1 kx ghfacts fetch --repo "$K_TMP/a" 2>&1)"; rc=$?
check_rc "a 403 on the conditional request: exit 4" 4 "$rc"
check "it backs off" "BACKOFF until" "$out"
check "the query is not sent" "[0]" "[$(kq)]"
check "the cache is marked stale" "Z" "$(jq -r '.stale_since // ""' "$(kcache a)")"
rm -f "$K_GH/gh-ratelimit" "$K_GH/etag" "$K_TMP/a/.git/herdr-graph/x9.yaml"
klift

echo "== gh facts: a repository with no GitHub remote is never stale =="
krepo e "" 2
: >"$K_GH/repo.json" # gh names no repository, as the real one without a GitHub remote
git init -q --bare "$K_TMP/e-origin.git"
kclear
out="$(kx ghfacts fetch --repo "$K_TMP/e" 2>&1)"
check "no remote: skipped" "SKIP $K_TMP/e not a GitHub repository" "$out"
check "and no query" "[0]" "[$(kq)]"
: >"$K_GH/gh-ratelimit"
kold a b
# a mark an earlier release left
mkdir -p "$(dirname "$(kcache e)")"
printf '{"schema":1,"stale_since":"2026-12-01T01:13:00Z","backoff_until":"2026-12-01T02:02:00Z","error":"x"}\n' >"$(kcache e)"
kx ghfacts fetch >/dev/null 2>&1
check "a failed cycle marks a GitHub repository stale" "Z" "$(jq -r '.stale_since // ""' "$(kcache a)")"
check "and clears the mark of the one with no remote" "[]" "[$(jq -r '.stale_since // ""' "$(kcache e)")]"
kx ghfacts fetch >/dev/null 2>&1
check "a cycle during the backoff does not mark it either" "[]" "[$(jq -r '.stale_since // ""' "$(kcache e)")]"
git -C "$K_TMP/e" remote add origin "$K_TMP/e-origin.git"
kx ghfacts fetch >/dev/null 2>&1
check "a remote that is a local folder is no GitHub remote" "[]" "[$(jq -r '.stale_since // ""' "$(kcache e)")]"
rm -f "$K_GH/gh-ratelimit"; klift; kclear
check "the alert is there until a fetch works" "Z" "$(kst '.stale_since // ""')"
out="$(kx ghfacts fetch --repo "$K_TMP/e" 2>&1)"
check "its fetch sends no query" "[0]" "[$(kq)]"
check "a fetch of one repository that wants nothing does not clear the alert" "Z" "$(kst '.stale_since // ""')"
for r in a b c d; do rm -f "$K_TMP/$r/.git/herdr-graph/"*.yaml; done
kx ghfacts fetch >/dev/null 2>&1
check "no repository wants facts any more: the alert clears" "[]" "[$(kst '.stale_since // ""')]"

unset -f kx kq kcalls kclear kcache kold kst krepo kpr
rm -rf "$K_TMP"

# The fetcher on real lane files and the real jq: an open lane's recorded pull request and its
# branch go into the one GraphQL query, so its facts can be read; gh.log holds what was asked.
G_TMP="$(mktemp -d)"
G_REPO="$G_TMP/repo"
git init -q -b main "$G_REPO" && git -C "$G_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$G_REPO" remote add origin https://github.com/o/r.git
G_DIR="$G_REPO/.git/herdr-graph"
gf() { local s="$1"; shift; (cd "$G_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$G_TMP/config" XDG_STATE_HOME="$G_TMP/state" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$G_TMP" GH_STUB_DIR="$G_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
gq() { (cd "$G_REPO" && env -u HERDR_PANE_ID XDG_CONFIG_HOME="$G_TMP/config" XDG_STATE_HOME="$G_TMP/state" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$G_TMP" HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" "$@"); }
printf '{}' >"$G_TMP/state.json"

echo "== ghfacts: the fetcher asks for an open lane's pull request and a lane's branch =="
gq new --repo "$G_REPO" --lane withpr --pattern pair --idea x --gate true --branch feat/withpr >/dev/null
gq set --repo "$G_REPO" --lane withpr --key pr --value "https://github.com/o/r/pull/7" >/dev/null
gq new --repo "$G_REPO" --lane onlybranch --pattern pair --idea x --gate true --branch feat/onlybranch >/dev/null
out="$(gf ghfacts fetch --repo "$G_REPO" 2>&1)"
check_absent "the repository is not skipped as without lanes" "no open lane with a pull request or branch" "$out"
check "the query asks for the recorded pull request" "pullRequest(number: 7)" "$(cat "$G_TMP/gh.log" 2>/dev/null)"
check "and for the branch of the lane without one" 'headRefName: "feat/onlybranch"' "$(cat "$G_TMP/gh.log" 2>/dev/null)"
check_absent "a lane with a pull request does not ask for its branch" 'headRefName: "feat/withpr"' "$(cat "$G_TMP/gh.log" 2>/dev/null)"

echo "== ghfacts: a read-only lane is not polled for its branch, only for the pull requests it names =="
gq new --repo "$G_REPO" --lane inv --pattern investigate --idea "why https://github.com/o/r/pull/41" --branch chore/inv >/dev/null
gq new --repo "$G_REPO" --lane fst --pattern fast --idea x --gate true --branch fix/fst >/dev/null
rm -f "$G_TMP/gh.log" "$G_DIR/gh-facts.json"
gf ghfacts fetch --repo "$G_REPO" >/dev/null 2>&1
check_absent "an investigate lane's branch is not asked for" 'headRefName: "chore/inv"' "$(cat "$G_TMP/gh.log" 2>/dev/null)"
check "its named pull request is" "pullRequest(number: 41)" "$(cat "$G_TMP/gh.log" 2>/dev/null)"
check "a fast lane's branch (a write node, a pr node, draft-pr) is" 'headRefName: "fix/fst"' "$(cat "$G_TMP/gh.log" 2>/dev/null)"
rm -f "$G_DIR/inv.yaml" "$G_DIR/fst.yaml"
gq new --repo "$G_REPO" --lane imp --pattern investigate --idea x --branch feat/imp >/dev/null
yq -i '.graph.build = {"agent": "implementer", "access": "read"}' "$G_DIR/imp.yaml"
rm -f "$G_TMP/gh.log" "$G_DIR/gh-facts.json"
gf ghfacts fetch --repo "$G_REPO" >/dev/null 2>&1
check "a lane with an implementer node (the lane.sh rule) is polled for its branch" 'headRefName: "feat/imp"' "$(cat "$G_TMP/gh.log" 2>/dev/null)"
rm -f "$G_DIR/imp.yaml"

echo "== ghfacts: a lane file the fetcher cannot read is a visible failure, never 'no open lane' =="
rm -rf "$G_TMP/state" "$G_TMP/gh.log" "$G_DIR/gh-facts.json"
cp "$G_DIR/withpr.yaml" "$G_TMP/withpr.yaml"
printf 'lane: [unclosed\n' >"$G_DIR/withpr.yaml"
out="$(gf ghfacts fetch --repo "$G_REPO" 2>&1)"; rc=$?
check "the cycle says it failed, naming the lane file" "FAILED $G_REPO lane file withpr.yaml could not be read" "$out"
check_absent "the repository is not skipped as without lanes" "no open lane with a pull request or branch" "$out"
check_rc "the cycle fails" 1 "$rc"
check "the cache records why the facts are unknown" "lane file withpr.yaml could not be read" "$(jq -r '.error // ""' "$G_DIR/gh-facts.json" 2>/dev/null)"
check "and marks them stale, so no lane moves on them" "true" "$(jq -r '.stale_since != null' "$G_DIR/gh-facts.json" 2>/dev/null)"
check "and names the repository, so the engine shows this error" "o/r" "$(jq -r '.repo // ""' "$G_DIR/gh-facts.json" 2>/dev/null)"
check_absent "no gh call is made on a partial read" "graphql" "$(cat "$G_TMP/gh.log" 2>/dev/null)"
cp "$G_TMP/withpr.yaml" "$G_DIR/withpr.yaml"
# a lane with only a branch: the stale cache's error is the reason, not "no facts yet for the branch"
gf engine tick --repo "$G_REPO" >/dev/null 2>&1
check "a branch-only lane shows the stale facts' error" "GitHub facts stale since" "$(yq -r '.facts.pr.error // ""' "$G_DIR/onlybranch.yaml")"
check_absent "not that the branch has no facts yet" "no GitHub facts yet for branch" "$(yq -r '.facts.pr.error // ""' "$G_DIR/onlybranch.yaml")"

echo "== ghfacts: the repository's definition of done in the lane folder is no lane file =="
# done.sh set --level repo writes <lane folder>/done.yaml, a list: the fetcher must not fail on it
rm -rf "$G_TMP/state" "$G_TMP/gh.log" "$G_DIR/gh-facts.json"
printf -- '- gate: tests\n- draft-pr\n' >"$G_DIR/done.yaml"
out="$(gf ghfacts fetch --repo "$G_REPO" 2>&1)"
check_absent "done.yaml is not read as a lane file" "lane file done.yaml could not be read" "$out"
check "the query is still sent" "pullRequest(number: 7)" "$(cat "$G_TMP/gh.log" 2>/dev/null)"
rm -f "$G_DIR/done.yaml"

echo "== ghfacts: a repository with only closed lanes loses its stale mark (nothing to fetch is no failure) =="
C_REPO="$G_TMP/closedonly"
git init -q -b main "$C_REPO" && git -C "$C_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$C_REPO" remote add origin https://github.com/o/c.git
gq new --repo "$C_REPO" --lane gone --pattern pair --idea x --gate true --branch feat/gone >/dev/null
gq set --repo "$C_REPO" --lane gone --key pr --value "https://github.com/o/c/pull/3" >/dev/null
yq -i '.state = "closed"' "$C_REPO/.git/herdr-graph/gone.yaml"
printf '%s\n' '{"schema":1,"repo":"o/c","fetched_at":"2000-01-01T00:00:00Z","stale_since":"2000-01-01T00:00:00Z","backoff_until":"2000-01-01T00:01:00Z","error":"rate limited","prs":{},"branches":{},"foreign":{}}' >"$C_REPO/.git/herdr-graph/gh-facts.json"
rm -rf "$G_TMP/state" "$G_TMP/gh.log"
out="$(gf ghfacts fetch --repo "$C_REPO" 2>&1)"
check "the repository is skipped as without open lanes" "no open lane with a pull request or branch" "$out"
check "its stale mark is cleared" "null" "$(jq -r '.stale_since' "$C_REPO/.git/herdr-graph/gh-facts.json")"
check "and its old error with it" "null" "$(jq -r '.error' "$C_REPO/.git/herdr-graph/gh-facts.json")"
check_absent "no gh call is made" "graphql" "$(cat "$G_TMP/gh.log" 2>/dev/null)"

echo "== ghfacts: a review lane reads the pull request it reviews (input pr) =="
U12="https://github.com/o/r/pull/12"
gq new --repo "$G_REPO" --lane rv --pattern review --idea "review 12" --input pr="$U12" >/dev/null
rm -f "$G_TMP/gh.log" "$G_DIR/gh-facts.json"
gf ghfacts fetch --repo "$G_REPO" >/dev/null 2>&1
check "the query asks for the reviewed pull request" "pullRequest(number: 12)" "$(cat "$G_TMP/gh.log" 2>/dev/null)"
# the engine before the first fetch: no facts yet, recorded on the lane
rm -f "$G_DIR/gh-facts.json"
gf engine tick --repo "$G_REPO" --no-gh >/dev/null 2>&1
check "before the cache: PR facts unknown" "no GitHub facts yet" "$(yq -r '.facts.pr.error // ""' "$G_DIR/rv.yaml")"
# the fetcher read the reviewed PR (the cache as it writes it)
jq -cn --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{schema: 1, repo: "o/r", fetched_at: $now, ok_at: $now, stale_since: null, error: null,
    prs: {"12": {number: 12, url: "https://github.com/o/r/pull/12", state: "OPEN", isDraft: false, isCrossRepository: false, headRefName: "feat/x", headRefOid: "abc", baseRefName: "main", mergedAt: ""}},
    branches: {}, foreign: {}}' >"$G_DIR/gh-facts.json"
gf engine tick --repo "$G_REPO" --no-gh >/dev/null 2>&1
check "after the fetch: the review lane's PR facts are no longer unknown" "none" "$(yq -r '.facts.pr.error // "none"' "$G_DIR/rv.yaml")"
check "the reviewed pull request is a fact on the lane" "12 OPEN" "$(yq -r '.facts.mentioned[] | select(.number == 12) | "\(.number) \(.state)"' "$G_DIR/rv.yaml")"
check_absent "why says no unknown PR facts" "PR facts unknown" "$(gf engine why --repo "$G_REPO" --lane rv 2>&1)"

echo "== ghfacts: each pull request shows once under a lane =="
gq new --repo "$G_REPO" --lane dup --pattern pair --idea x --gate true --branch feat/dup >/dev/null
gq set --repo "$G_REPO" --lane dup --key pr --value "https://github.com/o/r/pull/668" >/dev/null
for t in "merged https://github.com/O/R/pull/668" "see https://github.com/o/r/pull/669" "again https://github.com/o/r/pull/669#discussion_r1" "https://github.com/O/r/pull/669 once more"; do
    gq note --repo "$G_REPO" --lane dup --text "$t" >/dev/null
done
jq -cn --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{schema: 1, repo: "o/r", fetched_at: $now, ok_at: $now, stale_since: null, error: null,
    prs: {"668": {number: 668, url: "https://github.com/o/r/pull/668", state: "MERGED", isDraft: false, isCrossRepository: false, headRefName: "feat/dup", headRefOid: "abc", baseRefName: "main", mergedAt: "x"},
          "669": {number: 669, url: "https://github.com/o/r/pull/669", state: "MERGED", isDraft: false, isCrossRepository: false, headRefName: "feat/y", headRefOid: "abd", baseRefName: "main", mergedAt: "x"}},
    branches: {}, foreign: {}}' >"$G_DIR/gh-facts.json"
gf engine tick --repo "$G_REPO" --no-gh >/dev/null 2>&1
# recorded before the lane knew its own PR: the own PR is in .facts.mentioned too (a merged lane is read no more)
gq facts --repo "$G_REPO" --lane dup --key mentioned --value '[{"number": 668, "url": "https://github.com/o/r/pull/668", "state": "MERGED"}, {"number": 669, "url": "https://github.com/o/r/pull/669", "state": "MERGED"}, {"number": 669, "url": "https://github.com/O/R/pull/669", "state": "MERGED"}]' >/dev/null
gf engine tick --repo "$G_REPO" --no-gh >/dev/null 2>&1
check "view.json lists each pull request of the lane once" "count 2: 668 669" "$(jq -r '[.[] | select(.lane == "dup") | .prs[].number] | sort | map(tostring) | "count \(length): \(join(" "))"' "$G_DIR/view.json")"

echo "== ghfacts: PR facts with no pull request read 'no pull request yet', never '#null null' =="
gq new --repo "$G_REPO" --lane nopr --pattern pair --idea x --gate true --branch feat/nopr >/dev/null
gq facts --repo "$G_REPO" --lane nopr --key pr --value '{}' >/dev/null
check "no PR: the history line says so" "PR facts: no pull request yet" "$(yq -r '.history[-1]' "$G_DIR/nopr.yaml")"
check_absent "no PR: no '#null' in the history" "#null" "$(yq -r '.history[]' "$G_DIR/nopr.yaml")"
gq facts --repo "$G_REPO" --lane nopr --key pr --value '{"number": 7, "url": "https://github.com/o/r/pull/7", "state": "OPEN"}' >/dev/null
check "a PR: the history line is unchanged" "PR facts: #7 OPEN" "$(yq -r '.history[-1]' "$G_DIR/nopr.yaml")"

echo "== ghfacts: engine.sh facts expands its repository list with a guard (bash 3.2, set -u) =="
# shellcheck disable=SC2016  # the literal text of an unguarded expansion
check_absent "no bare \"\${rargs[@]}\" in engine.sh facts" '"${rargs[@]}"' "$(sed -n '/^facts)/,/^done)/p' "$PLUGIN/scripts/engine.sh" | sed 's/\${rargs\[@\]+"\${rargs\[@\]}"}/GUARDED/g')"

echo "== ghfacts: a jq filter variable spliced into a larger filter is parenthesised =="
# PR_JQ ends in `if ... end`: jq 1.7 rejects `... end as $x` (#666). Every splice of it into a
# larger program wraps it: ($PR_JQ) or ('"$PR_JQ"').
bad="$(sed -e "s|('\"\$PR_JQ\"')|OK|g" -e "s|\"(\$PR_JQ)\"|OK|g" "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh | grep -nE "\"\\\$PR_JQ\"'|'\"\\\$PR_JQ\"")"
check_absent "no bare PR_JQ splice (lines)" "PR_JQ" "$bad"

rm -rf "$G_TMP"
