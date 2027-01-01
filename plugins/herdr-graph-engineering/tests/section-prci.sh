#!/usr/bin/env bash
# section-prci.sh -- sourced by run-tests.sh; do not run standalone.
# pr-ci.sh: the CI state of a pull request from the facts cache alone, or a wait for it with a time
# limit. No gh call, the facts' age in every answer, no hang without the engine loop; and the texts
# that send agents to CI name it. The fake gh only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

Q_TMP="$(mktemp -d)"
Q_REPO="$Q_TMP/repo" Q_ST="$Q_TMP/state/herdr-graph" Q_PR=https://github.com/o/r/pull/7
Q_F="$Q_REPO/.git/herdr-graph/gh-facts.json"
mkdir -p "$Q_ST" "$Q_TMP/gh" "$Q_TMP/bin" "${Q_F%/*}"
ln -s "$FIX/stub-gh/gh" "$Q_TMP/bin/gh"
git init -q -b main "$Q_REPO"
qgit() { git -C "$Q_REPO" -c user.name=t -c user.email=t@t "$@"; }
qgit commit -q --allow-empty -m one; Q_H1="$(qgit rev-parse HEAD)"
qgit commit -q --allow-empty -m two; Q_H2="$(qgit rev-parse HEAD)"
pc() { (cd "$Q_REPO" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL XDG_STATE_HOME="$Q_TMP/state" PATH="$Q_TMP/bin:$PATH" GH_STUB_DIR="$Q_TMP/gh" bash "$PLUGIN/scripts/pr-ci.sh" "$@" 2>&1); }
# qfacts AGE STATUS CONCLUSION [HEAD] [PR-STATE]: the cached facts of pull request 7, AGE s old
qfacts() {
    jq -cn --argjson a "$1" --arg s "$2" --arg c "$3" --arg h "${4:-$Q_H1}" --arg p "${5:-OPEN}" '((now - $a) | floor | todate) as $t
        | {schema: 1, repo: "o/r", fetched_at: $t, ok_at: $t, stale_since: null, error: null, branches: {}, foreign: {},
           wants: {urls: ["https://github.com/o/r/pull/7"], branches: []},
           prs: {"7": {number: 7, url: "https://github.com/o/r/pull/7", state: $p, headRefOid: $h, headRefName: "feat/x", checksTotal: 2, checkState: "",
                 checks: [{__typename: "CheckRun", name: "lint", status: "COMPLETED", conclusion: "SUCCESS"},
                          {__typename: "CheckRun", name: "tests", status: $s, conclusion: (if $c == "" then null else $c end)}]}}}' >"$Q_F.n" && mv "$Q_F.n" "$Q_F"
}
qloop() { echo "$$" >"$Q_ST/loop.pid"; }

echo "== pr-ci: fresh facts =="
qloop
qfacts 10 COMPLETED SUCCESS; out="$(pc --pr "$Q_PR")"; rc=$?
check_rc "passed: exit 0" 0 "$rc"
check "passed: the line" "CI passed $Q_PR @${Q_H1:0:7}: every CI check passed; facts 1" "$out"
check "the facts' age" " s old" "$out"
qfacts 10 COMPLETED FAILURE; out="$(pc --pr "$Q_PR")"; rc=$?
check_rc "failed: exit 1" 1 "$rc"
check "failed: it names the check" "1 failed (tests)" "$out"
qfacts 10 IN_PROGRESS ""; out="$(pc --pr "$Q_PR/files")"; rc=$?
check_rc "running: exit 3" 3 "$rc"
check "running: the line" "CI running $Q_PR" "$out"
check "running: it names the check" "1 still running (tests)" "$out"
jq '.prs["7"].checks = [] | .prs["7"].checksTotal = 0' "$Q_F" >"$Q_TMP/c" && cp "$Q_TMP/c" "$Q_F"
out="$(pc --pr "$Q_PR")"; rc=$?
check_rc "no check at all: exit 5, never passed" 5 "$rc"
qfacts 10 COMPLETED SUCCESS
jq '.prs["7"].checksTotal = 120' "$Q_F" >"$Q_TMP/c" && cp "$Q_TMP/c" "$Q_F"
out="$(pc --pr "$Q_PR")"; rc=$?
check_rc "checks that were not read: not passed" 3 "$rc"

echo "== pr-ci: the facts are of an older commit than the pushed one =="
qfacts 10 COMPLETED SUCCESS "$Q_H1"
qgit update-ref refs/remotes/origin/feat/x "$Q_H2"
out="$(pc --pr "$Q_PR")"; rc=$?
check_rc "an older head than origin's branch: still running" 3 "$rc"
check "it says so" "the facts are of ${Q_H1:0:7}, not of head ${Q_H2:0:7}" "$out"
qfacts 10 COMPLETED SUCCESS "$Q_H2"
pc --pr "$Q_PR" >/dev/null; check_rc "the pushed head: passed" 0 $?
pc --pr "$Q_PR" --head "$Q_H1" >/dev/null; check_rc "--head names another commit: still running" 3 $?
qgit update-ref refs/remotes/origin/feat/x "$Q_H1"
pc --pr "$Q_PR" >/dev/null; check_rc "origin's branch is behind the facts: passed" 0 $?
# a rewritten branch (a rebase, an amend): the facts are of a sibling of the pushed commit
Q_H3="$(qgit commit-tree -p "$Q_H1" -m amended "$Q_H1^{tree}")"
qgit update-ref refs/remotes/origin/feat/x "$Q_H3"
out="$(pc --pr "$Q_PR")"; rc=$?
check_rc "a rewritten branch: still running" 3 "$rc"
check "it says so" "the facts are of ${Q_H2:0:7}, not of head ${Q_H3:0:7}" "$out"
jq '.prs["7"].isCrossRepository = true' "$Q_F" >"$Q_TMP/c" && cp "$Q_TMP/c" "$Q_F"
pc --pr "$Q_PR" >/dev/null; check_rc "a fork's branch is not origin's branch of that name: passed" 0 $?
qfacts 10 COMPLETED SUCCESS 1111111111111111111111111111111111111111
pc --pr "$Q_PR" >/dev/null; check_rc "the facts are of a commit this checkout does not know: passed" 0 $?
qgit update-ref -d refs/remotes/origin/feat/x

echo "== pr-ci: the last fetch did not read this pull request =="
qfacts 10 COMPLETED SUCCESS
jq '.wants.urls = ["https://github.com/o/r/pull/9"]' "$Q_F" >"$Q_TMP/c" && cp "$Q_TMP/c" "$Q_F"
out="$(pc --pr "$Q_PR")"; rc=$?
check_rc "no lane names it any more: exit 4, not the old state" 4 "$rc"
check "it says how to get the facts" "a lane must name it (lane.sh pr --add)" "$out"
check_absent "it gives no age that is not true" " s old" "$out"
jq '.wants.branches = ["feat/x"] | .branches = {"feat/x": [7]}' "$Q_TMP/c" >"$Q_F"
pc --pr "$Q_PR" >/dev/null; check_rc "read through its lane's branch: passed" 0 $?
jq '.prs["7"].state = "MERGED"' "$Q_TMP/c" >"$Q_F"
out="$(pc --pr "$Q_PR")"
check "a merged one keeps its own line" "the pull request is MERGED" "$out"
check_absent "and gives no age that is not true" " s old" "$out"

echo "== pr-ci: the last answer did not hold this pull request =="
qfacts 10 COMPLETED SUCCESS
jq --arg u "$Q_PR" '.missed = [$u] | .error = "Resource protected by organization SAML enforcement."' "$Q_F" >"$Q_TMP/c" && cp "$Q_TMP/c" "$Q_F"
out="$(pc --pr "$Q_PR")"; rc=$?
check_rc "GitHub did not return it: exit 4, not the old state" 4 "$rc"
check "it gives the cause" "CI unknown $Q_PR @${Q_H1:0:7}: GitHub did not return this pull request in the last answer (Resource protected by organization SAML enforcement.)" "$out"
check_absent "it gives no age that is not true" " s old" "$out"
check_absent "it does not ask for a lane that names it" "a lane must name it" "$out"
jq '.wants.branches = ["feat/x"] | .branches = {"feat/x": [7]}' "$Q_TMP/c" >"$Q_F"
pc --pr "$Q_PR" >/dev/null; check_rc "its lane's branch gives no state either" 4 $?
jq '.missed = []' "$Q_TMP/c" >"$Q_F"
pc --pr "$Q_PR" >/dev/null; check_rc "the next answer holds it: passed" 0 $?

echo "== pr-ci: old facts, no facts, no loop =="
qfacts 4000 COMPLETED SUCCESS; out="$(pc --pr "$Q_PR")"; rc=$?
check_rc "old facts: exit 4" 4 "$rc"
check "old facts: the age and the last known state" "the facts are too old; last known: every CI check passed; facts 400" "$out"
jq '.stale_since = "2026-12-01T01:00:00Z" | .backoff_until = "2026-12-01T01:17:00Z" | .error = "API rate limit exceeded"' "$Q_F" >"$Q_TMP/c" && cp "$Q_TMP/c" "$Q_F"
check "old facts during a backoff: why" "GitHub facts stale: API rate limit exceeded" "$(pc --pr "$Q_PR")"
out="$(pc --pr https://github.com/o/r/pull/8)"; rc=$?
check_rc "a pull request the facts do not hold: exit 4" 4 "$rc"
check "it says how to get them" "lane.sh pr" "$out"
rm -f "$Q_ST/loop.pid"
SECONDS=0
out="$(pc --pr "$Q_PR" --wait --timeout 60)"; rc=$?
check_rc "a wait with old facts and no loop: exit 4" 4 "$rc"
check "it says the loop does not run" "the engine loop does not run" "$out"
check_eq "at once, no hang" yes "$([ "$SECONDS" -lt 20 ] && echo yes || echo "no ($SECONDS s)")"
qfacts 10 IN_PROGRESS ""; pc --pr "$Q_PR" --wait --timeout 60 >/dev/null; check_rc "a running check and no loop: exit 4" 4 $?
qfacts 10 COMPLETED SUCCESS; pc --pr "$Q_PR" --wait --timeout 60 >/dev/null; check_rc "fresh facts that passed need no loop" 0 $?
rm -f "$Q_F"; out="$(pc --pr "$Q_PR" --wait --timeout 60)"; rc=$?
check_rc "no facts file and no loop: exit 4" 4 "$rc"
check "no facts file: it says so" "no GitHub facts" "$out"

echo "== pr-ci: the wait =="
qloop
qfacts 5 IN_PROGRESS ""
(sleep 2; qfacts 0 COMPLETED FAILURE) &
q_pid=$!
out="$(pc --pr "$Q_PR" --wait --timeout 60 --every 1)"; rc=$?
wait "$q_pid"
check_rc "it ends when CI ends" 1 "$rc"
check_eq "it prints one line" "1" "$(grep -c . <<<"$out")"
qfacts 5 IN_PROGRESS ""
out="$(pc --pr "$Q_PR" --wait --timeout 2 --every 1)"; rc=$?
check_rc "past the time limit: exit 124" 124 "$rc"
check "it says so, with the last state" "TIMEOUT pr-ci.sh after 2 s: CI running" "$out"
pc --pr "$Q_PR" --wait >/dev/null; check_rc "--wait needs --timeout" 2 $?
pc --pr nonsense >/dev/null; check_rc "not a pull request URL" 2 $?
qfacts 4000 COMPLETED SUCCESS "$Q_H1" MERGED
out="$(pc --pr "$Q_PR" --wait --timeout 60)"; rc=$?
check_rc "a merged pull request is read no more: no wait" 4 "$rc"
check "it says so" "the pull request is MERGED" "$out"
check_eq "no gh call at all" "" "$(cat "$Q_TMP/gh/gh.log" 2>/dev/null)"
check_absent "the script names no gh call" "gh_call" "$(grep -v '^#' "$PLUGIN/scripts/pr-ci.sh")"

echo "== pr-ci: the gate policy of the pull request's lane =="
qs() { local s="$1"; shift; (cd "$Q_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK XDG_STATE_HOME="$Q_TMP/state" XDG_CONFIG_HOME="$Q_TMP/config" PATH="$FIX/stub-herdr:$Q_TMP/bin:$PATH" HERDR_STUB_DIR="$Q_TMP" GH_STUB_DIR="$Q_TMP/gh" bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
printf '{}' >"$Q_TMP/state.json"
rm -f "$Q_ST/loop.pid" # it names this test, and stop_loops stops what it names
qs lane new --repo "$Q_REPO" --lane p --pattern solo --idea x --gate true --branch feat/x >/dev/null
qs lane set --repo "$Q_REPO" --lane p --key pr --value "$Q_PR" >/dev/null
check_eq "the lane has the pull request" "$Q_PR" "$(yq -r .pr "$Q_REPO/.git/herdr-graph/p.yaml")"
# qpol NAME RC-NONE RC-SKIPPED RC-BILLED: the exit code for no check, only skipped checks, a job GitHub
# never started, a failed check (always 1) and a passed CI (always 0), and no error line in any answer
qpol() {
    local all="" out
    qfacts 10 COMPLETED SUCCESS; cp "$Q_F" "$Q_TMP/c"
    jq '.prs["7"].checks = [] | .prs["7"].checksTotal = 0' "$Q_TMP/c" >"$Q_F"
    out="$(pc --pr "$Q_PR")"; check_rc "$1: no check at all" "$2" $?; all="$all$out"$'\n'
    jq '.prs["7"].checks[].conclusion = "SKIPPED"' "$Q_TMP/c" >"$Q_F"
    out="$(pc --pr "$Q_PR")"; check_rc "$1: only skipped checks" "$3" $?; all="$all$out"$'\n'
    jq '.billing = {"44": true} | .prs["7"].checks[1] += {conclusion: "FAILURE", detailsUrl: "https://github.com/o/r/actions/runs/7/job/44"}' "$Q_TMP/c" >"$Q_F"
    out="$(pc --pr "$Q_PR")"; check_rc "$1: a job that GitHub never started" "$4" $?; all="$all$out"$'\n'
    qfacts 10 COMPLETED FAILURE
    out="$(pc --pr "$Q_PR")"; check_rc "$1: a failed check stays failed" 1 $?; all="$all$out"$'\n'
    qfacts 10 COMPLETED SUCCESS
    out="$(pc --pr "$Q_PR")"; check_rc "$1: a passed CI" 0 $?; all="$all$out"$'\n'
    check_eq "$1: one line for each answer, no error" "5 5" "$(grep -c . <<<"$all") $(grep -c '^CI ' <<<"$all")"
}
qpol "no policy" 5 0 0
qs session setting gate-policy ci-browser --repo "$Q_REPO" --lane p >/dev/null
qpol "ci-browser" 3 3 1
qs session setting ignore-ci on --repo "$Q_REPO" --lane p >/dev/null
qpol "ci-browser with ignore-ci on" 5 0 0
qs session setting ignore-ci clear --repo "$Q_REPO" --lane p >/dev/null
qs session setting gate-policy fast --repo "$Q_REPO" --lane p >/dev/null
qpol "fast, which does not wait for CI" 5 0 0
qs session setting gate-policy clear --repo "$Q_REPO" --lane p >/dev/null

echo "== pr-ci: ignore-ci on: no wait, and the real state =="
qloop
# qnow WANT-RC NAME ARGS...: a wait of 60 s that must end at once; its line is in $out
qnow() {
    local want="$1" name="$2" rc; shift 2
    SECONDS=0
    out="$(pc "$@" --wait --timeout 60 --every 1)"; rc=$?
    check_rc "$name: the exit code" "$want" "$rc"
    check_eq "$name: at once" yes "$([ "$SECONDS" -lt 20 ] && echo yes || echo "no ($SECONDS s)")"
    check "$name: it says why" "ignore-ci is on" "$out"
}
for scope in lane repo session; do
    case "$scope" in lane) set -- --repo "$Q_REPO" --lane p ;; repo) set -- --repo "$Q_REPO" ;; session) set -- ;; esac
    qs session setting ignore-ci on "$@" >/dev/null
    qfacts 10 IN_PROGRESS ""
    qnow 0 "on for the $scope, a running check" --pr "$Q_PR"
    check "on for the $scope: the real state stays" "CI running $Q_PR" "$out"
    qs session setting ignore-ci clear "$@" >/dev/null
done
qs session setting ignore-ci on >/dev/null
qs session setting gate-policy custom --text "on GitHub: the browser tests run in CI" >/dev/null
qnow 0 "with a gate policy that names CI" --pr "$Q_PR"
qs session setting gate-policy clear >/dev/null
qfacts 10 COMPLETED FAILURE
qnow 1 "a failed check stays failed" --pr "$Q_PR"
check "it is named" "CI failed $Q_PR @${Q_H1:0:7}: CI: 1 passed, 1 failed (tests)" "$out"
qfacts 4000 QUEUED ""
qnow 0 "old facts" --pr "$Q_PR"
qnow 0 "a pull request that no lane names" --pr https://github.com/o/r/pull/8
rm -f "$Q_F"
qnow 0 "no facts file" --pr "$Q_PR"
qfacts 10 IN_PROGRESS ""
out="$(pc --pr "$Q_PR")"; check_rc "with no --wait the exit code is the state" 3 $?
check "and the line says it too" "ignore-ci is on" "$out"
qs session setting ignore-ci off --repo "$Q_REPO" >/dev/null
out="$(pc --pr "$Q_PR" --wait --timeout 1)"; check_rc "the repository's off wins over the session: it waits" 124 $?
check_absent "and it does not say on" "ignore-ci is on" "$out"
qs session setting ignore-ci clear --repo "$Q_REPO" >/dev/null
qs session setting ignore-ci clear >/dev/null

echo "== pr-ci: a conflict and queued checks =="
qfacts 10 QUEUED ""
out="$(pc --pr "$Q_PR" --wait --timeout 1)"; check_rc "a queued check is waited for" 124 $?
check "it says that no runner took it" "1 queued, no runner took it yet (tests)" "$out"
qfacts 4000 QUEUED ""
check "old facts: the queued check is named too" "1 queued, no runner took it yet (tests)" "$(pc --pr "$Q_PR")"
# qconf: the pull request of the facts conflicts with its base
qconf() { jq '.prs["7"].mergeable = "CONFLICTING"'"${1:-}" "$Q_F" >"$Q_TMP/c" && cp "$Q_TMP/c" "$Q_F"; }
qfacts 4000 COMPLETED SUCCESS; qconf
out="$(pc --pr "$Q_PR")"; check_rc "old facts with a conflict: unknown" 4 $?
check "the conflict comes first" "CI unknown $Q_PR @${Q_H1:0:7}: the pull request has a conflict with its base" "$out"
qfacts 10 COMPLETED SUCCESS; qconf
out="$(pc --pr "$Q_PR")"; check_rc "a conflict does not change a passed CI" 0 $?
check "but it is said" "the pull request has a conflict with its base" "$out"
qs session setting gate-policy ci-browser --repo "$Q_REPO" --lane p >/dev/null
qconf ' | .prs["7"].checks = [] | .prs["7"].checksTotal = 0'
SECONDS=0
out="$(pc --pr "$Q_PR" --wait --timeout 60)"; check_rc "a conflict and no check: CI starts none, no wait" 4 $?
check_eq "at once" yes "$([ "$SECONDS" -lt 20 ] && echo yes || echo "no ($SECONDS s)")"
qs session setting gate-policy clear --repo "$Q_REPO" --lane p >/dev/null
rm -f "$Q_ST/loop.pid"
unset -f qnow qconf
stop_loops

echo "== pr-ci: the texts that send agents to CI name it =="
for r in implementer fast-implementer hotfix-implementer atomic-implementer reviewer pr-reviewer investigator monitor poster step-agent; do
    check "role $r names it" "{scripts}/pr-ci.sh --pr" "$(cat "$PLUGIN/roles/$r.md")"
    check "role $r forbids the loops" "never a loop with \`gh pr checks\`, \`gh pr view\` or \`gh run\`" "$(cat "$PLUGIN/roles/$r.md")"
done
check "concurrency.md names it where it says to wait for CI" "pr-ci.sh" "$(grep -F 'Push the lane branch' "$PLUGIN/references/concurrency.md")"
check "the brief format names it" "pr-ci.sh" "$(cat "$PLUGIN/references/brief-format.md")"
check "the orchestrate skill names it" "pr-ci.sh" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check_eq "the pull request section of a brief names it, for both cases" "2" "$(sed -n '/^brief_pr()/,/^}/p' "$PLUGIN/scripts/engine.sh" | grep -c 'pr-ci.sh')"

rm -rf "${Q_TMP:?}"
unset -f pc qgit qfacts qloop qs qpol
