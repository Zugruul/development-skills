#!/usr/bin/env bash
# section-gatepolicyci.sh -- sourced by run-tests.sh; do not run standalone.
# The gate-policy preset ci-browser (src/gatepolicy.sh, src/ci.sh): no browser tests on this computer, and
# the lane is landable only when CI passed, unless ignore-ci has an explicit value. A gate command that
# looks as if it breaks the policy is one WARNING line, never a stop.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

G_TMP="$(mktemp -d)"
G_REPO="$G_TMP/repo"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q -b main "$G_REPO" && git -C "$G_REPO" commit -q --allow-empty -m init
# gc SCRIPT ARGS...: a plugin script in the repository, stub herdr and gh, no pane
gc() { local s="$1"; shift; (cd "$G_REPO" && { [ "$s" != merge ] || gh_stub_cache "$G_REPO" "$G_TMP"; } && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$G_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$G_TMP" GH_STUB_DIR="$G_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
printf '{}' >"$G_TMP/state.json"
LINT='[{"__typename": "CheckRun", "status": "COMPLETED", "conclusion": "FAILURE", "name": "lint", "detailsUrl": "https://github.com/o/r/actions/runs/7/job/43"}]'
gc lane new --repo "$G_REPO" --lane g --pattern solo --idea x --gate true --branch feat/g >/dev/null
git -C "$G_REPO" worktree add -q -b feat/g "$G_TMP/wt-g" main
git -C "$G_TMP/wt-g" commit -q --allow-empty -m "docs: g"
gc lane set --repo "$G_REPO" --lane g --key pr --value https://github.com/o/r/pull/9 >/dev/null
for n in impl tests; do gc lane node --repo "$G_REPO" --lane g --node "$n" --status "done" --result pass >/dev/null 2>&1; done
gc session automerge on --repo "$G_REPO" --lane g >/dev/null
jq -cn --arg h "$(git -C "$G_TMP/wt-g" rev-parse HEAD)" --argjson c "$LINT" \
    '{"https://github.com/o/r/pull/9": {number: 9, url: "https://github.com/o/r/pull/9", state: "OPEN", isDraft: false, isCrossRepository: false, headRefName: "feat/g", headRefOid: $h, baseRefName: "main", reviewDecision: "", mergeable: "MERGEABLE", statusCheckRollup: $c, createdAt: "2999-01-01T00:00:00Z"}}' >"$G_TMP/gh.json"
: >"$G_TMP/gh.log"

echo "== gate-policy: ci-browser: landable only when CI passed =="
# gpr CHECKS-JSON: the pull request of lane g with these checks
gpr() { jq -c --argjson c "$1" '.[].statusCheckRollup = $c' "$G_TMP/gh.json" >"$G_TMP/gh.new" && mv "$G_TMP/gh.new" "$G_TMP/gh.json"; }
gmc() { gc merge check --repo "$G_REPO" --lane g 2>&1; }
gpr '[]'
check "no policy: a head with no check at all lands, as before" "MERGE READY g" "$(gmc)"
check "the preset is taken" "GATE-POLICY ci-browser for lane type solo" "$(gc session setting gate-policy ci-browser --pattern solo 2>&1)"
check "its status row" "  solo        local: no browser tests    remote: CI incl. browser (lane type)" "$(gc session setting gate-policy status --repo "$G_REPO" 2>&1)"
check "ci-browser: no check at all is no pass" "CI checks not passed: no CI check passed on head" "$(gmc)"
gpr "$LINT"
check "ci-browser: a failed check refuses" "CI checks not passed: lint" "$(gmc)"
gpr "${LINT//job\/43/job/44}"
printf '[{"message": "The job was not started because recent account payments have failed or your spending limit needs to be increased. x"}]' >"$G_TMP/annotations-44.json"
G_BILL="$(gc merge check --repo "$G_REPO" --lane g 2>&1)"
check "ci-browser: a job that GitHub never started is no pass" "CI checks not passed: lint" "$G_BILL"
rm -f "$G_TMP/annotations-44.json"
gpr '[{"__typename": "CheckRun", "status": "COMPLETED", "conclusion": "SKIPPED", "name": "e2e"}]'
check "ci-browser: only skipped checks are no pass" "no CI check passed on head" "$(gmc)"
gpr '[{"__typename": "CheckRun", "status": "IN_PROGRESS", "conclusion": "", "name": "e2e"}]'
check "ci-browser: a check that runs is waited for" "CI checks not passed: e2e" "$(gmc)"
gpr '[{"__typename": "CheckRun", "status": "COMPLETED", "conclusion": "SUCCESS", "name": "e2e"}]'
check "ci-browser: a passed CI lands" "MERGE READY g" "$(gmc)"
echo "== gate-policy: each script that loads src/ci.sh has the functions it calls =="
# the policy (ci-browser) is set and the head has no check: each one must see that CI is required
gpr '[]'
gmc >/dev/null # the facts cache of the engine and of pr-ci.sh
for s in $(cd "$PLUGIN/scripts" && grep -l '^ *\. .*/src/ci\.sh"' -- *.sh); do
    case "$s" in
        merge.sh) out="$(gmc)"; want="no CI check passed on head" ;;
        engine.sh) out="$(gc engine tick --no-gh --repo "$G_REPO" 2>&1; gc engine status --repo "$G_REPO" 2>&1)"; want="no CI check passed on head" ;;
        pr-ci.sh) out="$(gc pr-ci --pr https://github.com/o/r/pull/9 2>&1)"; want="CI running" ;;
        *) out="$s loads src/ci.sh: add its run to this test"; want="a run of $s" ;;
    esac
    check "$s sees the policy" "$want" "$out"
    check_absent "$s: no missing function" "command not found" "$out"
done
# shellcheck disable=SC2016  # the inner shell expands it
check_eq "src/ci.sh brings the policy itself, for a caller that loads only common.sh and gh.sh" "ok" \
    "$(bash -c '. "$1/common.sh" && . "$1/gh.sh" && . "$1/ci.sh" && declare -F setting_state gp_ci_ignored gp_ci_required >/dev/null && echo ok' _ "$PLUGIN/scripts/src" 2>&1)"
# shellcheck disable=SC2016
check_eq "and loads nothing a second time" "mine" \
    "$(bash -c '. "$1/common.sh" && . "$1/gh.sh" && . "$1/afk.sh" && gp_ci_required() { echo mine; } && . "$1/ci.sh" && gp_ci_required' _ "$PLUGIN/scripts/src" 2>&1)"

gpr '[]'
gc session setting ignore-ci on --repo "$G_REPO" --lane g >/dev/null
check "an explicit ignore-ci on wins" "MERGE READY g" "$(gmc)"
gc session setting ignore-ci clear --repo "$G_REPO" --lane g >/dev/null
gc session setting gate-policy clear >/dev/null
gpr "$LINT"

echo "== gate-policy: a gate command that looks as if it breaks the policy is one warning, never a stop =="
gw() { gc lane new --repo "$G_REPO" --lane "$1" --pattern solo --why x --idea x --gate-unchecked --gate "$2" ${3:+--gate-policy "$3"} 2>&1; }
gwn() { grep -c '^WARNING: GATE AGAINST POLICY' <<<"$1"; }
out="$(gw w1 "npm run lint && npx playwright test" ci-browser)"
check_eq "ci-browser and a browser test runner: one warning" 1 "$(gwn "$out")"
check "the lane is made" "LANE w1" "$out"
check_eq "with its command unchanged" "npm run lint && npx playwright test" "$(yq -r .gate "$G_REPO/.git/herdr-graph/w1.yaml")"
check_eq "a free text that says it" 1 "$(gwn "$(gw w2 "npm run test:e2e" "unit tests here, browser tests only on GitHub")")"
check_eq "another free text that says it" 1 "$(gwn "$(gw w3 "yarn cypress run" "never run e2e tests on this computer")")"
check_eq "unit tests are no browser tests" 0 "$(gwn "$(gw w4 "npm run lint && npx vitest run src/button" ci-browser)")"
check_eq "an excluded e2e folder is no e2e run" 0 "$(gwn "$(gw w5 "npx vitest run --exclude '**/e2e/**'" ci-browser)")"
check_eq "a lint of an e2e file is no e2e run" 0 "$(gwn "$(gw w6 "npx eslint e2e/login.ts" ci-browser)")"
check_eq "a text that wants browser tests here" 0 "$(gwn "$(gw w7 "npx playwright test" "browser tests here, not on GitHub")")"
check_eq "a text with no word on browser tests" 0 "$(gwn "$(gw w8 "npx playwright test" "all tests here, then CI")")"
check_eq "no policy: no warning" 0 "$(gwn "$(gw w9 "npx playwright test")")"
out="$(gc lane set --repo "$G_REPO" --lane w4 --key gate --value "npx cypress run" --gate-unchecked 2>&1)"; rc=$?
check_rc "a changed gate is never refused" 0 "$rc"
check_eq "and is one warning" 1 "$(gwn "$out")"
check_eq "the changed command is kept" "npx cypress run" "$(yq -r .gate "$G_REPO/.git/herdr-graph/w4.yaml")"
check_eq "a changed gate that fits: no warning" 0 "$(gwn "$(gc lane set --repo "$G_REPO" --lane w4 --key gate --value "npx vitest run" --gate-unchecked 2>&1)")"

echo "== gate-policy: ci-browser with ignore-ci on: nothing checks the browser tests =="
gni() { grep -c 'nothing checks the browser tests before the merge' <<<"$1"; }
check_eq "ignore-ci off: no line" 0 "$(gni "$(gw i1 true ci-browser)")"
gc session setting ignore-ci on --repo "$G_REPO" >/dev/null
check_eq "ignore-ci on: one line" 1 "$(gni "$(gw i2 true ci-browser)")"
check_eq "another policy: no line" 0 "$(gni "$(gw i3 true strict)")"
gc session setting ignore-ci clear --repo "$G_REPO" >/dev/null
check "the missing-gate question names the tests of ci-browser" "no browser tests" "$(gc lane new --repo "$G_REPO" --lane i4 --pattern solo --idea x --gate-policy ci-browser 2>&1)"
for w in w1 w2 w3 w4 w5 w6 w7 w8 w9 i1 i2 i3; do gc session setting gate-policy clear --repo "$G_REPO" --lane "$w" >/dev/null; rm -f "$G_REPO/.git/herdr-graph/$w.yaml"; done

for w in "$G_TMP"/wt-*; do git -C "$G_REPO" worktree remove --force "$w" 2>/dev/null; done
stop_loops
rm -rf "${G_TMP:?}"
unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
unset -f gc gpr gmc gw gwn gni
