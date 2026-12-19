#!/usr/bin/env bash
# section-ghlimits.sh -- sourced by run-tests.sh; do not run standalone.
# What counts as a GitHub limit (src/gh.sh gh_limit_read): the status code, the GraphQL error type or
# the message of a failed answer, never the words of a title, a branch or a check name. A network
# error has its own label and a shorter longest wait. The last limit answers stay in gh/limits.log.
# The session monitor's CI line goes through the limiter. The fake gh only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

N_TMP="$(mktemp -d)"
N_ST="$N_TMP/state/herdr-graph/gh"
N_GH="$N_TMP/gh" N_REPO="$N_TMP/repo"
N_F="$N_REPO/.git/herdr-graph/gh-facts.json"
mkdir -p "$N_GH" "$N_TMP/bin"
# the host's own engine loops do not count here: one loop, so only the CI line can warn
printf '#!/usr/bin/env bash\necho " 101 2000 bash /p/scripts/engine.sh loop"\n' >"$N_TMP/bin/ps"; chmod +x "$N_TMP/bin/ps"
printf '{"agents":{}}' >"$N_TMP/state.json"
nx() { local s="$1"; shift; (cd "$N_REPO" && env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL -u HERDR_PANE_ID \
    XDG_STATE_HOME="$N_TMP/state" PATH="$N_TMP/bin:$FIX/stub-herdr:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$N_TMP" GH_STUB_DIR="$N_GH" \
    HERDR_GRAPH_GH_PER_MIN=0 HERDR_GRAPH_SM_PROC_STAT="$N_TMP/none" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
# ncall ARGS...: one direct gh_call; nfn CODE: CODE with src/gh.sh sourced
# shellcheck disable=SC2016  # the script and its $1 are bash -c's own
ncall() { (cd "$N_REPO" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL HERDR_GRAPH_GH_PER_MIN=0 XDG_STATE_HOME="$N_TMP/state" GRAPH_GH="$FIX/stub-gh/gh" GH_STUB_DIR="$N_GH" \
    bash -c '. "$1/src/gh.sh"; shift; gh_call "$@"' _ "$PLUGIN/scripts" "$@" 2>&1); }
nfn() { XDG_STATE_HOME="$N_TMP/state" bash -c ". \"$PLUGIN/scripts/src/gh.sh\"; $1" 2>&1; }
nst() { jq -r "$1" "$N_ST/status.json" 2>/dev/null; }
ncalls() { grep -c . "$N_GH/gh.log" 2>/dev/null; }
# nreset: no backoff, no log, no canned answer, the facts old
nreset() {
    rm -rf "${N_ST:?}"; rm -f "$N_GH"/gh-answer* "$N_GH/gh-fail" "$N_GH/gh.log"
    [ ! -f "$N_F" ] || { jq '.fetched_at = "2000-01-01T00:00:00Z" | .stale_since = null' "$N_F" >"$N_TMP/c" && mv "$N_TMP/c" "$N_F"; }
}
# nwait: the seconds until the fetcher's next try
nwait() { jq -r '((.backoff_until | fromdateiso8601) - now) | floor' "$N_ST/status.json" 2>/dev/null; }
between() { if [ "${3:-x}" -ge "$1" ] 2>/dev/null && [ "$3" -le "$2" ]; then echo yes; else echo "no ($3)"; fi; }
npr() { # TITLE BRANCH CHECK: pull request 1 as GitHub has it
    jq -cn --arg t "$1" --arg b "$2" --arg c "$3" '{"https://github.com/o/r/pull/1": {number: 1, url: "https://github.com/o/r/pull/1", state: "OPEN",
        isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: "abc", baseRefName: "main", createdAt: "2999-01-01T00:00:00Z", title: $t,
        statusCheckRollup: [{name: $c, status: "COMPLETED", conclusion: "SUCCESS"}]}}' >"$N_GH/gh.json"
}
git init -q -b main "$N_REPO" && git -C "$N_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$N_REPO" remote add origin https://github.com/o/r.git
nx lane new --lane x1 --pattern solo --idea x --gate true --branch feat/x >/dev/null 2>&1
nx lane set --lane x1 --key pr --value https://github.com/o/r/pull/1 >/dev/null 2>&1

echo "== gh limits: a successful answer that holds the words is no limit =="
for t in "title|API rate limit exceeded: say so|feat/x|test" "branch name|x|fix/secondary-rate limit-HTTP 429|test" "check name|x|feat/x|rate limit RATE_LIMITED"; do
    IFS='|' read -r what a b c <<<"$t"
    nreset; npr "$a" "$b" "$c"
    out="$(nx ghfacts fetch 2>&1)"; rc=$?
    check_rc "$what: the fetch succeeds" 0 "$rc"
    check "$what: the facts are fetched" "FETCHED $N_REPO o/r" "$out"
    check_eq "$what: no backoff" "0" "$(nfn gh_backoff_until)"
    check_eq "$what: the facts hold it" "$a|$b|$c" "$(jq -r '.prs["1"] | "\(.title)|\(.headRefName)|\(.checks[0].name)"' "$N_F")"
    check_absent "$what: no limit answer is logged" "Z" "$(cat "$N_ST/limits.log" 2>/dev/null)"
done
# gh exits 1 with partial data: one pull request is gone, the other has the words in its title
nreset
printf 'HTTP/2.0 200 OK\r\n\r\n{"data":{"r":{"p1":{"number":1,"url":"https://github.com/o/r/pull/1","title":"API rate limit exceeded","state":"OPEN"},"p2":null}},"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a PullRequest with the number of 2."}]}\n' >"$N_GH/gh-answer"
echo 1 >"$N_GH/gh-answer.rc"; echo "gh: Could not resolve to a PullRequest with the number of 2." >"$N_GH/gh-answer.err"
check "partial data with the words in a title: the facts are fetched" "FETCHED" "$(nx ghfacts fetch 2>&1)"
check_eq "and no call waits" "0" "$(nfn gh_backoff_until)"

echo "== gh limits: a partial answer names each pull request that GitHub did not return =="
N_FP=https://github.com/o2/r2/pull/5
nx lane pr --lane x1 --add "$N_FP" >/dev/null 2>&1
nfull() { printf 'HTTP/2.0 200 OK\r\n\r\n{"data":{"r":{"p1":{"number":1,"url":"https://github.com/o/r/pull/1","state":"OPEN"}},"f0":{"p5":{"number":5,"url":"%s","state":"OPEN"}}}}\n' "$N_FP" >"$N_GH/gh-answer"; }
nmissed() { jq -c '.missed' "$N_F"; }
nreset; nfull; nx ghfacts fetch >/dev/null 2>&1
check_eq "a full answer: both are wanted" '["https://github.com/o/r/pull/1","https://github.com/o2/r2/pull/5"]' "$(jq -c '.wants.urls' "$N_F")"
check_eq "a full answer: none is missed" "[]" "$(nmissed)"
nreset
printf 'HTTP/2.0 200 OK\r\n\r\n{"data":{"r":{"p1":{"number":1,"url":"https://github.com/o/r/pull/1","state":"OPEN"}},"f0":null},"errors":[{"type":"FORBIDDEN","message":"Resource protected by organization SAML enforcement."}]}\n' >"$N_GH/gh-answer"
echo 1 >"$N_GH/gh-answer.rc"; echo "gh: Resource protected by organization SAML enforcement." >"$N_GH/gh-answer.err"
check "a partial answer: the facts are fetched" "FETCHED" "$(nx ghfacts fetch 2>&1)"
check_eq "a pull request of another repository that is not in it" "[\"$N_FP\"]" "$(nmissed)"
check_eq "its old entry stays" "OPEN" "$(jq -r --arg u "$N_FP" '.foreign[$u].state' "$N_F")"
out="$(nx pr-ci --pr "$N_FP")"; rc=$?
check_rc "its CI state is unknown" 4 "$rc"
check "with the cause" "(Resource protected by organization SAML enforcement.)" "$out"
nreset
printf 'HTTP/2.0 200 OK\r\n\r\n{"data":{"r":{"p1":null},"f0":{"p5":{"number":5,"url":"%s","state":"OPEN"}}},"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a PullRequest with the number of 1."}]}\n' "$N_FP" >"$N_GH/gh-answer"
nx ghfacts fetch >/dev/null 2>&1
check_eq "a pull request of the repository itself that is not in it" '["https://github.com/o/r/pull/1"]' "$(nmissed)"
nreset; nfull; nx ghfacts fetch >/dev/null 2>&1
check_eq "the next full answer: none is missed" "[]" "$(nmissed)"
nx lane pr --lane x1 --remove "$N_FP" >/dev/null 2>&1

echo "== gh limits: a failed call whose text only names a title is no limit =="
nreset
echo 'X Pull request o/r#1 (API rate limit exceeded (HTTP 429)) is not mergeable: the base branch policy prohibits the merge.' >"$N_GH/gh-fail"
ncall pr merge 1 >/dev/null
check_eq "a refused merge of such a pull request starts no backoff" "0" "$(nfn gh_backoff_until)"
for t in 'GraphQL: API rate limit exceeded for user ID 1.' 'gh: You have exceeded a secondary rate limit. Please wait a few minutes before you try again. (HTTP 403)' 'You have triggered an abuse detection mechanism.' 'was submitted too quickly' 'HTTP 429: Too Many Requests (https://api.github.com/graphql)'; do
    check_eq "gh_limited: $t" yes "$(nfn "gh_limited '$t' && echo yes")"
done
check_eq "gh_limited: a branch called rate-limit is none" no "$(nfn "gh_limited 'no pull requests found for branch \"rate limit\"' || echo no")"
nreset
printf 'HTTP/2.0 403 Forbidden\r\nX-Ratelimit-Remaining: 4000\r\n\r\n{"message":"Resource protected by organization SAML enforcement."}\n' >"$N_GH/gh-answer"; echo 1 >"$N_GH/gh-answer.rc"
nx ghfacts fetch >/dev/null 2>&1
check_eq "a 403 for another reason is an error, not a limit" "error" "$(nst .kind)"
nreset
printf 'HTTP/2.0 200 OK\r\n\r\n{"data":{"r":null},"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a Repository with the name '"'o/r'"'."}]}\n' >"$N_GH/gh-answer"
echo 1 >"$N_GH/gh-answer.rc"; echo "gh: Could not resolve to a Repository with the name 'o/r'." >"$N_GH/gh-answer.err"
nx ghfacts fetch >/dev/null 2>&1
check_eq "a repository that GitHub cannot find is an error, not the network" "error" "$(nst .kind)"
out="$(nx ghfacts stale-line)"
check "the panel line shows GitHub's message" "(Could not resolve to a Repository with the name 'o/r'.; next try" "$out"
check_absent "and no network error" "network error" "$out"
for t in 'Could not resolve host: github.com' 'Could not resolve proxy: p' 'ssh: Could not resolve hostname github.com' 'dial tcp: lookup api.github.com: no such host' 'Temporary failure in name resolution'; do
    check_eq "gh_network: $t" yes "$(nfn "gh_network '$t' && echo yes")"
done

echo "== gh limits: the real limits are found =="
nreset
reset=$(($(date +%s) + 700))
printf 'HTTP/2.0 403 Forbidden\r\nX-Ratelimit-Limit: 5000\r\nX-Ratelimit-Remaining: 0\r\nX-Ratelimit-Reset: %s\r\n\r\n{"message":"API rate limit exceeded for user ID 1. ghp_abcdefghij0123456789"}\n' "$reset" >"$N_GH/gh-answer"
echo 1 >"$N_GH/gh-answer.rc"; echo "gh: API rate limit exceeded for user ID 1. (HTTP 403)" >"$N_GH/gh-answer.err"
out="$(nx ghfacts fetch 2>&1)"; rc=$?
check_rc "primary limit: exit 4" 4 "$rc"
check_eq "primary limit: the kind" "ratelimit" "$(nst .kind)"
check_eq "primary limit: it waits until the reset" "$reset" "$(nfn gh_backoff_until)"
check "primary limit: the panel line" "(rate limited; next try" "$(nx ghfacts stale-line)"
check "primary limit: another call waits and says why" "GitHub limited the calls" "$(ncall pr view 1)"
nreset
printf 'HTTP/2.0 403 Forbidden\r\nRetry-After: 120\r\n\r\n{"message":"You have exceeded a secondary rate limit."}\n' >"$N_GH/gh-answer"; echo 1 >"$N_GH/gh-answer.rc"
nx ghfacts fetch >/dev/null 2>&1
check_eq "secondary limit with retry-after: the kind" "ratelimit" "$(nst .kind)"
check_eq "secondary limit with retry-after: it waits that long" yes "$(between 110 121 "$(nwait)")"
nreset
printf 'HTTP/2.0 403 Forbidden\r\nX-Ratelimit-Remaining: 4999\r\n\r\n{"message":"You have exceeded a secondary rate limit."}\n' >"$N_GH/gh-answer"; echo 1 >"$N_GH/gh-answer.rc"
nx ghfacts fetch >/dev/null 2>&1
check_eq "secondary limit without it: the kind" "ratelimit" "$(nst .kind)"
check_eq "secondary limit without it: 60 s" yes "$(between 50 61 "$(nwait)")"
for t in 'gh: HTTP 403' 'gh: HTTP 403 (https://api.github.com/graphql)'; do
    nreset
    printf 'HTTP/2.0 403 Forbidden\r\n\r\n' >"$N_GH/gh-answer"; echo 1 >"$N_GH/gh-answer.rc"; echo "$t" >"$N_GH/gh-answer.err"
    nx ghfacts fetch >/dev/null 2>&1
    check_eq "a 403 with no message ($t): the kind" "ratelimit" "$(nst .kind)"
    check "a 403 with no message ($t): gh's text is in the log" $'\t403\t-\t'"$t"$'\t' "$(cat "$N_ST/limits.log" 2>/dev/null)"
done
for rc in 0 1; do
    nreset
    printf 'HTTP/2.0 200 OK\r\n\r\n{"errors":[{"type":"RATE_LIMITED","message":"API rate limit exceeded for user ID 1."}]}\n' >"$N_GH/gh-answer"; echo "$rc" >"$N_GH/gh-answer.rc"
    out="$(nx ghfacts fetch 2>&1)"
    check "RATE_LIMITED with HTTP 200 (gh exits $rc): it backs off" "BACKOFF until" "$out"
    check_eq "RATE_LIMITED with HTTP 200 (gh exits $rc): the kind" "ratelimit" "$(nst .kind)"
    check "RATE_LIMITED with HTTP 200 (gh exits $rc): it is logged" $'\t200\t' "$(cat "$N_ST/limits.log" 2>/dev/null)"
done

echo "== gh limits: a network error has its own label and a shorter longest wait =="
nreset
printf 'error connecting to api.github.com\ncheck your internet connection or https://githubstatus.com\n' >"$N_GH/gh-fail"
nx ghfacts fetch >/dev/null 2>&1
check_eq "the kind" "network" "$(nst .kind)"
check "the panel line says it" "(network error; next try" "$(nx ghfacts stale-line)"
out="$(nx ghfacts fetch 2>&1)"; rc=$?
check_rc "a second fetch in the backoff: exit 4" 4 "$rc"
check "its line keeps its start" "BACKOFF until 20" "$out"
check "and names the network error" "(network: error connecting to api.github.com" "$out"
out="$(ncall pr view 1)"
check "another call waits with the true reason" "GitHub could not be reached (network error)" "$out"
check_absent "and no word of a limit" "limited" "$out"
check_eq "it is no limit answer" "" "$(cat "$N_ST/limits.log" 2>/dev/null)"
nlift() { jq '.backoff_until = "2000-01-01T00:00:00Z"' "$N_ST/status.json" >"$N_TMP/s" && mv "$N_TMP/s" "$N_ST/status.json"; rm -f "$N_ST/budget"; }
for _ in 1 2 3 4; do nlift; nx ghfacts fetch >/dev/null 2>&1; done
check_eq "five in a row: at most 2 min" yes "$(between 100 121 "$(nwait)")"
nlift; rm -f "$N_GH/gh-fail"
printf 'HTTP/2.0 502 Bad Gateway\r\n\r\n{"message":"Server Error"}\n' >"$N_GH/gh-answer"; echo 1 >"$N_GH/gh-answer.rc"
nx ghfacts fetch >/dev/null 2>&1
check_eq "a 5xx counts as one" "network" "$(nst .kind)"
jq -n '{}' >"$N_ST/status.json"
printf '5000 1 %s 0 network: x\n' "$(($(date +%s) + 60))" >"$N_ST/budget"
check "the panel line from the budget alone" "GitHub could not be reached (network error)" "$(nx ghfacts stale-line)"
# an older failure's reason in status.json does not name the wait that a direct call set
jq -n '{kind: "error", error: "OLD", backoff_until: "2000-01-01T00:00:00Z"}' >"$N_ST/status.json"
out="$(nx ghfacts fetch 2>&1)"
check "a fetch in a direct call's backoff names its cause" "(GitHub could not be reached (network error): network: x)" "$out"
check_absent "and not an older one" "OLD" "$out"
check "the facts name it too" "GitHub could not be reached (network error)" "$(jq -r .error "$N_F")"
# a limit stays the reason while its time runs, whatever an older call reports after it
# shellcheck disable=SC2016  # nfn's shell expands it
nfn 'now=$(date +%s); gh_backoff_set $((now + 500)) "ratelimit: L"; gh_backoff_set $((now + 60)) "network: N"'
check "a shorter network wait does not rename a running limit" "ratelimit: L" "$(cat "$N_ST/budget")"

echo "== gh limits: the last limit answers are kept =="
nreset
printf 'HTTP/2.0 403 Forbidden\r\nRetry-After: 1\r\nX-Ratelimit-Remaining: 0\r\nX-Ratelimit-Resource: graphql\r\nX-Secret: no\r\n\r\n{"message":"API rate limit exceeded. ghp_abcdefghij0123456789"}\n' >"$N_GH/gh-answer"; echo 1 >"$N_GH/gh-answer.rc"
nx ghfacts fetch >/dev/null 2>&1
L="$(cat "$N_ST/limits.log" 2>/dev/null)"
check_eq "one line: time, code, headers, message, caller" "ok" "$(awk -F'\t' 'NF == 5 && $1 ~ /^20[0-9-]+T/ && $2 == "403" && $5 ~ /^ghfacts\.sh:[0-9]+ fetch_repo$/ {print "ok"}' <<<"$L")"
check "with the limit headers" "retry-after: 1; x-ratelimit-remaining: 0; x-ratelimit-resource: graphql" "$L"
check "with the message" "API rate limit exceeded." "$L"
check_absent "no token" "ghp_" "$L"
check_absent "no other header" "X-Secret" "$L"
check_absent "no query text" "pullRequest" "$L"
nlift; rm -f "$N_GH"/gh-answer*; npr x feat/x test
check "then a fetch that works" "FETCHED" "$(nx ghfacts fetch 2>&1)"
check_eq "does not clear the log" "$L" "$(cat "$N_ST/limits.log")"
for i in $(seq 1 70); do printf 'old %s\t403\t\tm\tc\n' "$i"; done >"$N_ST/limits.log"
echo "gh: API rate limit exceeded for user ID 1. (HTTP 403)" >"$N_GH/gh-fail"
ncall pr view 1 >/dev/null
check_eq "at most 50 lines" "50" "$(grep -c . "$N_ST/limits.log")"
check "the newest last, its code from gh's text" $'\t403\t' "$(tail -1 "$N_ST/limits.log" | grep '^20')"
check "the README says where to look" "gh/limits.log" "$(cat "$PLUGIN/README.md")"

echo "== gh limits: the session monitor's CI line goes through the limiter =="
nreset
printf '[{"status":"completed","conclusion":"success","headSha":"abcdef1234567","workflowName":"CI"}]' >"$N_GH/gh-answer"
out="$(nx session-monitor health)"
check "the CI line" "main CI: success (CI, abcdef1)" "$out"
check_eq "and no warning" "HEALTH ok" "$(head -1 <<<"$out")"
check_eq "one gh call" "1" "$(ncalls)"
# shellcheck disable=SC2016  # nfn's shell expands it
nfn 'gh_backoff_set $(($(date +%s) + 300)) "ratelimit: L"'
out="$(nx session-monitor health)"
check_eq "in a backoff: no gh call" "1" "$(ncalls)"
check "the last known state, with its age" "main CI: success (CI, abcdef1), read " "$out"
check "its age in seconds, and why" "s ago (GitHub calls wait: GitHub limited the calls" "$out"
for f in "$N_ST"/main-ci/*; do [ -f "$f" ] || continue; printf '%s\t%s\n' 1000 "failure (CI, 0123456)" >"$f"; done
out="$(nx session-monitor health)"
check "a last known failure still warns" "main CI: failure (CI, 0123456), read " "$out"
check "in the first line too" "HEALTH WARN" "$(head -1 <<<"$out")"
rm -rf "${N_ST:?}/main-ci"
check "in a backoff with no known state" "main CI: unknown (GitHub calls wait: GitHub limited the calls" "$(nx session-monitor health)"
check_eq "still no gh call" "1" "$(ncalls)"

rm -rf "${N_TMP:?}"
unset -f nx ncall nfn nst ncalls nreset nwait between npr nlift
