#!/usr/bin/env bash
# section-ghfacts.sh -- sourced by run-tests.sh; do not run standalone.
# The facts fetcher (ghfacts.sh fetch) on real lane files and the real jq: an open lane's recorded
# pull request and its branch go into the one GraphQL query, so its facts can be read. The stub gh
# fails every call, so the cycle backs off after the query; gh.log holds what was asked.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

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

echo "== ghfacts: a review lane reads the pull request it reviews (input pr) =="
U12="https://github.com/o/r/pull/12"
gq new --repo "$G_REPO" --lane rv --pattern review --idea "review 12" --input pr="$U12" >/dev/null
rm -f "$G_TMP/gh.log" "$G_DIR/gh-facts.json"
gf ghfacts fetch --repo "$G_REPO" >/dev/null 2>&1
check "the query asks for the reviewed pull request" "pullRequest(number: 12)" "$(cat "$G_TMP/gh.log" 2>/dev/null)"
# the engine before the first fetch: no facts yet, recorded on the lane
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

echo "== ghfacts: a jq filter variable spliced into a larger filter is parenthesised =="
# PR_JQ ends in `if ... end`: jq 1.7 rejects `... end as $x` (#666). Every splice of it into a
# larger program wraps it: ($PR_JQ) or ('"$PR_JQ"').
bad="$(sed -e "s|('\"\$PR_JQ\"')|OK|g" -e "s|\"(\$PR_JQ)\"|OK|g" "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh | grep -nE "\"\\\$PR_JQ\"'|'\"\\\$PR_JQ\"")"
check_absent "no bare PR_JQ splice (lines)" "PR_JQ" "$bad"

rm -rf "$G_TMP"
