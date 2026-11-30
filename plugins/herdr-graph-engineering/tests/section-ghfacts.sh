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

echo "== ghfacts: a jq filter variable spliced into a larger filter is parenthesised =="
# PR_JQ ends in `if ... end`: jq 1.7 rejects `... end as $x` (#666). Every splice of it into a
# larger program wraps it: ($PR_JQ) or ('"$PR_JQ"').
bad="$(sed -e "s|('\"\$PR_JQ\"')|OK|g" -e "s|\"(\$PR_JQ)\"|OK|g" "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh | grep -nE "\"\\\$PR_JQ\"'|'\"\\\$PR_JQ\"")"
check_absent "no bare PR_JQ splice (lines)" "PR_JQ" "$bad"

rm -rf "$G_TMP"
