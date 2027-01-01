#!/usr/bin/env bash
# section-ci.sh -- sourced by run-tests.sh; do not run standalone.
# CI (plan G.1, G.3; M13): src/ci.sh ci_verdict is the one place that decides whether a GitHub check
# counts (billing, always; ignore-ci, by lane, session, repository or the committed repository
# file); session.sh setting is the one store; the committed .herdr-graph/settings.yaml may hold only
# ignore-ci and gate; GitHub refusing a merge is a question, never --admin; ci-local takes the
# repository's gate. test_repo_settings_allowlist, test_ci_local_setting.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

Q_TMP="$(mktemp -d)"
Q_REPO="$Q_TMP/repo"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q -b main "$Q_REPO" && git -C "$Q_REPO" commit -q --allow-empty -m init
qc() { local s="$1"; shift; (cd "$Q_REPO" && { [ "$s" != merge ] || gh_stub_cache "$Q_REPO" "$Q_TMP"; } && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$Q_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$Q_TMP" GH_STUB_DIR="$Q_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
printf '{}' >"$Q_TMP/state.json"
qgh() { # lane checks-json: the lane's open PR at its branch head with these checks
    jq -cn --arg h "$(git -C "$Q_TMP/wt-$1" rev-parse HEAD)" --arg b "feat/$1" --argjson c "$2" \
        '{"https://github.com/o/r/pull/9": {number: 9, url: "https://github.com/o/r/pull/9", state: "OPEN", isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: $h, baseRefName: "main", reviewDecision: "", mergeable: "MERGEABLE", statusCheckRollup: $c, createdAt: "2999-01-01T00:00:00Z"}}' >"$Q_TMP/gh.json"
    : >"$Q_TMP/gh.log"
}
LINT='[{"__typename": "CheckRun", "status": "COMPLETED", "conclusion": "FAILURE", "name": "lint", "detailsUrl": "https://github.com/o/r/actions/runs/7/job/43"}]'
git -C "$Q_REPO" worktree add -q -b feat/c "$Q_TMP/wt-c" main
git -C "$Q_TMP/wt-c" commit -q --allow-empty -m "docs: c"
qc lane new --repo "$Q_REPO" --lane c --pattern solo --idea x --gate true --branch feat/c --reuse-branch >/dev/null
qc lane set --repo "$Q_REPO" --lane c --key pr --value https://github.com/o/r/pull/9 >/dev/null
for n in impl tests review; do qc lane node --repo "$Q_REPO" --lane c --node "$n" --status "done" --result pass >/dev/null 2>&1; done
qc session automerge on --repo "$Q_REPO" --lane c >/dev/null

echo "== ci: ignore-ci (M13) =="
qgh c "$LINT"
check "off: a failed check refuses" "CI checks not passed: lint" "$(qc merge check --repo "$Q_REPO" --lane c 2>&1)"
# status.sh --text names the checks as the panel does (item 11)
check "status --text names each CI check of the pull request" "pr: #9 open · checks lint failure" "$(gh_stub_cache "$Q_REPO" "$Q_TMP"; qc status --text --repo "$Q_REPO" 2>&1)"
# a read-only --text never waits on another tick's lock (item 12): a live holder, a 30 s wait
sleep 60 & Q_HOLD=$!
mkdir -p "$Q_REPO/.git/herdr-graph/.tick" && echo "$Q_HOLD" >"$Q_REPO/.git/herdr-graph/.tick/pid"
Q_T0=$SECONDS; HERDR_GRAPH_TICK_WAIT=30 qc status --text --repo "$Q_REPO" >/dev/null 2>&1
check "status --text does not wait on a held tick lock" "yes" "$([ $((SECONDS - Q_T0)) -lt 10 ] && echo yes || echo "no ($((SECONDS - Q_T0)) s)")"
kill "$Q_HOLD" 2>/dev/null; wait "$Q_HOLD" 2>/dev/null; rm -rf "${Q_REPO:?}/.git/herdr-graph/.tick"
qc session setting ignore-ci on --repo "$Q_REPO" --lane c >/dev/null
out="$(qc merge check --repo "$Q_REPO" --lane c 2>&1)"
check "on for the lane: it merges" "MERGE READY c" "$out"
check "and names the failed check" "(CI: 0 passed, 1 failed (lint), ignored: ignore-ci is on)" "$out"
qc session setting ignore-ci clear --repo "$Q_REPO" --lane c >/dev/null
qc session setting ignore-ci on --repo "$Q_REPO" >/dev/null
check "on for the repository" "MERGE READY c" "$(qc merge check --repo "$Q_REPO" --lane c 2>&1)"
check "the lane's off wins over the repository's on" "CI checks not passed: lint" "$(qc session setting ignore-ci off --repo "$Q_REPO" --lane c >/dev/null; qc merge check --repo "$Q_REPO" --lane c 2>&1)"
qc session setting ignore-ci clear --repo "$Q_REPO" --lane c >/dev/null 2>&1
qc session setting ignore-ci clear --repo "$Q_REPO" >/dev/null
qc session setting ignore-ci on >/dev/null
check "on for the session" "MERGE READY c" "$(qc merge check --repo "$Q_REPO" --lane c 2>&1)"
qc session setting ignore-ci clear >/dev/null

echo "== ci: ignore-ci on for the session: an off that wins over it is said =="
qc session setting ignore-ci off --repo "$Q_REPO" >/dev/null
qc session setting ignore-ci off --repo "$Q_REPO" --lane c >/dev/null
out="$(qc session setting ignore-ci on)"
check "on: it names the repository that stays off" "WARNING: ignore-ci stays off for repository $Q_REPO" "$out"
check "and how to remove it" "session.sh setting ignore-ci clear --repo $Q_REPO --session graph" "$out"
check "and the lane" "WARNING: ignore-ci stays off for lane c of $Q_REPO" "$out"
check "status says it too" "WARNING: ignore-ci stays off for repository $Q_REPO" "$(qc session setting ignore-ci status)"
check "status of the repository says it" "WARNING: ignore-ci stays off for repository $Q_REPO" "$(qc session setting ignore-ci status --repo "$Q_REPO")"
out="$(qc session setting ignore-ci on --repo "$Q_REPO")"
check "on for the repository: the lane stays off" "WARNING: ignore-ci stays off for lane c of $Q_REPO" "$out"
check_absent "the repository is on now" "off for repository" "$out"
qc session setting ignore-ci clear --repo "$Q_REPO" --lane c >/dev/null
qc session setting ignore-ci clear --repo "$Q_REPO" >/dev/null
check_absent "no off: no warning" "WARNING" "$(qc session setting ignore-ci on)"

echo "== ci: ignore-ci on for the session: every state of a check lets the merge go =="
for pol in "" "on GitHub: the browser tests run in CI"; do
    [ -z "$pol" ] || qc session setting gate-policy custom --text "$pol" >/dev/null
    for st in QUEUED PENDING WAITING IN_PROGRESS; do
        qgh c "[{\"__typename\": \"CheckRun\", \"status\": \"$st\", \"conclusion\": \"\", \"name\": \"e2e\"}]"
        check "$st${pol:+ with a custom policy}: it merges" "MERGE READY c" "$(qc merge check --repo "$Q_REPO" --lane c 2>&1)"
    done
    qgh c "$LINT"
    check "failed${pol:+ with a custom policy}: it merges, and names the check" "1 failed (lint), ignored: ignore-ci is on" "$(qc merge check --repo "$Q_REPO" --lane c 2>&1)"
done
qc session setting gate-policy clear >/dev/null
qc session setting ignore-ci clear >/dev/null
check "ci_verdict is the one place: merge.sh reads no check itself" "0" "$(grep -c 'statusCheckRollup // \[\])\[\]' "$PLUGIN/scripts/merge.sh")"

echo "== ci: a superseded cancelled run does not block =="
qgh c '[{"__typename": "CheckRun", "status": "COMPLETED", "conclusion": "CANCELLED", "name": "test", "startedAt": "2026-01-01T00:00:00Z"},
        {"__typename": "CheckRun", "status": "COMPLETED", "conclusion": "SUCCESS", "name": "test", "startedAt": "2026-01-01T00:05:00Z"}]'
check "a cancelled run with a newer run of the same name: the newer run counts" "MERGE READY c" "$(qc merge check --repo "$Q_REPO" --lane c 2>&1)"
qgh c '[{"__typename": "CheckRun", "status": "COMPLETED", "conclusion": "CANCELLED", "name": "test", "startedAt": "2026-01-01T00:00:00Z"}]'
check "a cancelled run with no newer run still blocks" "CI checks not passed: test" "$(qc merge check --repo "$Q_REPO" --lane c 2>&1)"

echo "== ci: test_repo_settings_allowlist (G.1) =="
mkdir -p "$Q_REPO/.herdr-graph"
printf 'ignore-ci: on\nauto-merge: on\nafk: on\nci-local: on\n' >"$Q_REPO/.herdr-graph/settings.yaml"
out="$(qc session setting ignore-ci status --repo "$Q_REPO" 2>&1)"
check "ignore-ci from the committed file" "IGNORE-CI on (repository file)" "$out"
check "auto-merge in the file is ignored and said" "ignored repository setting auto-merge" "$out"
check "afk too" "ignored repository setting afk" "$out"
check "auto-merge stays off" "AUTOMERGE off" "$(qc session setting auto-merge status --repo "$Q_REPO" --lane x 2>/dev/null)"
check "the committed default lets the lane merge" "MERGE READY c" "$(qc merge check --repo "$Q_REPO" --lane c 2>&1)"
check "the allowed keys are one list (browser-forbid and monitor_allow: restrictions, plan-format and pr-abbrev: how a plan and a PR show; they start nothing)" "REPO_SETTING_KEYS=\"ignore-ci gate gate-policy browser-forbid monitor_allow plan-format pr-abbrev build_output\"" "$(cat "$PLUGIN/scripts/src/common.sh")"

echo "== ci: the setting command and the old toggles are one store (G.2) =="
qc session setting auto-close on --repo "$Q_REPO" --lane c >/dev/null
check "setting auto-close writes what autoclose reads" "AUTOCLOSE on (lane)" "$(qc session autoclose status --repo "$Q_REPO" --lane c)"
check "a name it does not know is refused" "2" "$(qc session setting magic on >/dev/null 2>&1; echo $?)"

echo "== ci: billing still counts as skipped with ignore-ci off =="
rm -f "$Q_REPO/.herdr-graph/settings.yaml"
printf '[{"message": "The job was not started because recent account payments have failed or your spending limit needs to be increased."}]' >"$Q_TMP/annotations-43.json"
qgh c "$LINT"
check "billing" "(CI: 0 passed, 1 not started by GitHub for billing (lint))" "$(qc merge check --repo "$Q_REPO" --lane c 2>&1)"
rm -f "$Q_TMP/annotations-43.json"

echo "== ci: GitHub refusing the merge =="
qgh c '[]'
echo "X Pull request o/r#9 is not mergeable: the base branch policy prohibits the merge." >"$Q_TMP/merge-fail"
out="$(qc merge run --repo "$Q_REPO" --lane c 2>&1)"
check "it says GitHub refused, with its message" "GitHub refused: X Pull request o/r#9 is not mergeable: the base branch policy prohibits the merge." "$out"
check "and what the user can do" "the user changes the repository rule or lets the check run" "$out"
check "the lane asks the user" "GitHub refused" "$(yq -r '[.questions[] | select(.answer == null) | .text] | join(" ")' "$Q_REPO/.git/herdr-graph/c.yaml")"
check_absent "never --admin" "--admin" "$(cat "$Q_TMP/gh.log")"
rm -f "$Q_TMP/merge-fail"

echo "== ci: test_ci_local_setting (G.3, S20) =="
printf 'gate: bash build.sh\n' >"$Q_REPO/.herdr-graph/settings.yaml"
out="$(qc lane new --repo "$Q_REPO" --lane l1 --pattern solo --idea x 2>&1)"
check "ci-local off: the repository's gate is proposed" "the repository's gate: bash build.sh" "$out"
qc session setting ci-local on --repo "$Q_REPO" >/dev/null
qc lane new --repo "$Q_REPO" --lane l2 --pattern solo --idea x >/dev/null 2>&1
check "ci-local on: the new lane takes it" "bash build.sh" "$(yq -r .gate "$Q_REPO/.git/herdr-graph/l2.yaml")"
rm -f "$Q_REPO/.herdr-graph/settings.yaml"
check "on with no repository gate: asked" "ci-local on: no repository gate" "$(qc lane new --repo "$Q_REPO" --lane l3 --pattern solo --idea x 2>&1)"
printf 'ci-local: on\n' >"$Q_REPO/.herdr-graph/settings.yaml"
qc session setting ci-local off --repo "$Q_REPO" >/dev/null
check "ci-local in the committed file is ignored and said" "ignored repository setting ci-local" "$(qc session setting ci-local status --repo "$Q_REPO" 2>&1)"
qc session setting ci-local on --repo "$Q_REPO" >/dev/null
qc lane answer --repo "$Q_REPO" --lane c --text "it runs again" >/dev/null 2>&1
qgh c "$LINT"
check "ci-local does not change ci_verdict" "CI checks not passed: lint" "$(qc merge check --repo "$Q_REPO" --lane c 2>&1)"

echo "== ci: the ignore-ci-gates skill =="
sk="$PLUGIN/skills/ignore-ci-gates/SKILL.md"
check "it is an alias of the settings skill" "\`ignore-ci\`" "$(cat "$sk" 2>/dev/null)"
check "which runs the one setting command" 'session.sh" setting' "$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "and says GitHub's own rules still apply" "GitHub refuses the merge" "$(cat "$PLUGIN/skills/settings/SKILL.md")"

echo "== ci: a fresh head with no CI run yet is not green (item 31) =="
mkdir -p "$Q_TMP/wt-c/.github/workflows" && echo "on: push" >"$Q_TMP/wt-c/.github/workflows/ci.yml"
git -C "$Q_TMP/wt-c" add -A && git -C "$Q_TMP/wt-c" commit -q -m "ci: a workflow"
for n in impl tests review; do qc lane node --repo "$Q_REPO" --lane c --node "$n" --status "done" --result pass >/dev/null 2>&1; done
qgh c '[]'
check "0 checks on a young head with workflows: it waits" "CI checks not passed: no CI run yet on head" "$(qc merge check --repo "$Q_REPO" --lane c 2>&1)"
check "past the grace it counts as no CI" "MERGE READY c" "$(HERDR_GRAPH_CI_GRACE=0 qc merge check --repo "$Q_REPO" --lane c 2>&1)"

echo "== ci: a network error is not a refusal to merge =="
Q_DNS='error connecting to api.github.com
check your internet connection or https://githubstatus.com'
Q_POLICY='X Pull request o/r#9 is not mergeable: the base branch policy prohibits the merge.'
qopen() { yq -r '[(.questions // [])[] | select(.answer == null) | .text] | join(" | ")' "$Q_REPO/.git/herdr-graph/$1.yaml"; }
qmerges() { grep -c '^pr merge' "$Q_TMP/gh.log"; }
qlane() { # lane: a landable lane with auto-merge on and an open pull request
    git -C "$Q_REPO" worktree add -q -b "feat/$1" "$Q_TMP/wt-$1" main
    git -C "$Q_TMP/wt-$1" commit -q --allow-empty -m "docs: $1"
    qc lane new --repo "$Q_REPO" --lane "$1" --pattern solo --idea x --gate true --branch "feat/$1" --reuse-branch >/dev/null 2>&1
    qc lane set --repo "$Q_REPO" --lane "$1" --key pr --value https://github.com/o/r/pull/9 >/dev/null
    for n in impl tests review; do qc lane node --repo "$Q_REPO" --lane "$1" --node "$n" --status "done" --result pass >/dev/null 2>&1; done
    qc session automerge on --repo "$Q_REPO" --lane "$1" >/dev/null
    qgh "$1" '[]'
}
qc session automerge off --repo "$Q_REPO" --lane c >/dev/null
qlane n
for e in "$Q_DNS" "HTTP 502: Bad Gateway (https://api.github.com/graphql)" 'Post "https://api.github.com/graphql": dial tcp: lookup api.github.com: i/o timeout' "GraphQL: API rate limit exceeded for user ID 1."; do
    printf '%s\n' "$e" >"$Q_TMP/merge-fail"
    out="$(qc merge sweep --repo "$Q_REPO" 2>&1)"
    check "wait, not a refusal: ${e%%$'\n'*}" "WAIT n GitHub could not be reached: ${e%%$'\n'*}; next: sweep again later" "$out"
    check "and no question" "none" "$(q="$(qopen n)"; echo "${q:-none}")"
    rm -f "$Q_TMP/merge-fail" "${XDG_STATE_HOME:?}/herdr-graph/gh/budget"
done
printf '%s\n' "$Q_DNS" >"$Q_TMP/gh-fail"
check "the read before the merge says the same" "NOT MERGEABLE: n: GitHub could not be reached: error connecting to api.github.com" "$(gh_stub_cache() { :; }; qc merge run --repo "$Q_REPO" --lane n 2>&1)"
rm -f "$Q_TMP/gh-fail"
jq -c '.[].isDraft = true' "$Q_TMP/gh.json" >"$Q_TMP/gh.json.t" && mv "$Q_TMP/gh.json.t" "$Q_TMP/gh.json"
printf '%s\n' "$Q_DNS" >"$Q_TMP/ready-fail"
check "marking a draft ready: a wait too" "WAIT n GitHub could not be reached: error connecting to api.github.com" "$(qc merge sweep --repo "$Q_REPO" 2>&1)"
rm -f "$Q_TMP/ready-fail"
qgh n '[]'
printf '%s\n' "$Q_DNS" >"$Q_TMP/merge-fail"
check "the user's word: a wait too" "NOT MERGEABLE: n: GitHub could not be reached: error connecting to api.github.com" "$(qc merge run --repo "$Q_REPO" --lane n --bypass-checks --text "merge now" 2>&1)"

echo "== ci: an error nobody knows names no cause =="
echo "something odd happened" >"$Q_TMP/merge-fail"
# with gh's hint block on stderr before the error: the message is still the error
gh_hint >"$Q_TMP/gh-hint-err"
out="$(qc merge run --repo "$Q_REPO" --lane n 2>&1)"
rm -f "$Q_TMP/gh-hint-err"
check "it says what was printed" "the merge failed: something odd happened" "$out"
check_absent "not that GitHub refused" "refused" "$out$(qopen n)"
check "the question too" "The merge of https://github.com/o/r/pull/9 failed: something odd happened" "$(qopen n)"

echo "== ci: the merge question leaves by itself =="
qc lane withdraw --repo "$Q_REPO" --lane n --id 1 --reason test >/dev/null 2>&1
printf '%s\n' "$Q_POLICY" >"$Q_TMP/merge-fail"
qc merge run --repo "$Q_REPO" --lane n >/dev/null 2>&1
check "a real refusal asks" "GitHub refused to merge https://github.com/o/r/pull/9: $Q_POLICY" "$(qopen n)"
m="$(qmerges)"
check "right after it, it waits for the user" "the lane has an open question" "$(qc merge sweep --repo "$Q_REPO" 2>&1)"
check "with no new merge call" "$m" "$(qmerges)"
HERDR_GRAPH_MERGE_RETRY=0 qc merge sweep --repo "$Q_REPO" >/dev/null 2>&1
check "after the retry time it tries again" "$((m + 1))" "$(qmerges)"
check "the same refusal is asked once" "1" "$(yq -r '[.questions[] | select(.answer == null)] | length' "$Q_REPO/.git/herdr-graph/n.yaml")"
rm -f "$Q_TMP/merge-fail"
check "past it: merged" "MERGED n https://github.com/o/r/pull/9" "$(HERDR_GRAPH_MERGE_RETRY=0 qc merge sweep --repo "$Q_REPO" 2>&1)"
check_absent "and the question is gone" "refused" "$(qopen n)"

echo "== ci: an old question with a network cause, and a merge whose answer was lost =="
qlane o
qc lane ask --person access --repo "$Q_REPO" --lane o --kind human --text "Which colour?" >/dev/null
qc lane ask --person access --repo "$Q_REPO" --lane o --kind human --text "GitHub refused to merge https://github.com/o/r/pull/9: error connecting to api.github.com. Change the repository rule, or let the check run?" >/dev/null
check "another question still holds the merge" "the lane has an open question" "$(qc merge sweep --repo "$Q_REPO" 2>&1)"
check "the network one is gone, the other stays" "Which colour?" "$(qopen o)"
check_absent "really gone" "refused" "$(qopen o)"
qc lane answer --repo "$Q_REPO" --lane o --id 1 --text blue >/dev/null 2>&1
qc lane ask --person access --repo "$Q_REPO" --lane o --kind human --text "GitHub refused to merge https://github.com/o/r/pull/9: error connecting to api.github.com. Change the repository rule, or let the check run?" >/dev/null
: >"$Q_TMP/gh.log"
printf '%s\n' "$Q_DNS" >"$Q_TMP/merge-lost"
check "the old question does not stop the merge, and the pull request is read after the error" "MERGED o https://github.com/o/r/pull/9" "$(qc merge sweep --repo "$Q_REPO" 2>&1)"
check "one merge call" "1" "$(qmerges)"
rm -f "$Q_TMP/merge-lost"

echo "== ci: the record of a merge tells the real state of CI =="
qrun() { # name, conclusion (RUN: it still runs): one check run
    jq -cn --arg n "$1" --arg c "$2" '{__typename: "CheckRun", name: $n, status: (if $c == "RUN" then "IN_PROGRESS" else "COMPLETED" end), conclusion: (if $c == "RUN" then "" else $c end)}'; }
qmerge() { # lane checks-json [ignore-ci]: merges the lane; $out its output, $why its record, $note its lane note
    qlane "$1"
    [ -z "${3:-}" ] || qc session setting ignore-ci on --repo "$Q_REPO" --lane "$1" >/dev/null
    qgh "$1" "$2"
    out="$(qc merge run --repo "$Q_REPO" --lane "$1" 2>&1)"
    why="$(qc session show --json | jq -r --arg l "$1" '[.decisions[] | select(.class == "merge" and .lane == $l) | .why] | last')"
    note="$(yq -r '[.notes[].text | select(test("^auto-merged "))] | join(" ")' "$Q_REPO/.git/herdr-graph/$1.yaml")"
}
qmerge t1 "[$(qrun lint SUCCESS), $(qrun test SUCCESS)]"
check "all passed: the record says so" "hold for that commit; every CI check passed" "$why"
check "the lane note too" "; every CI check passed" "$note"
check_absent "the MERGED line needs no CI text" "CI" "$(grep '^MERGED ' <<<"$out")"
qmerge t2 "[$(qrun lint SUCCESS), $(qrun test FAILURE)]" on
want="CI: 1 passed, 1 failed (test), ignored: ignore-ci is on"
check "one failed with ignore-ci on: the record names it" "$want" "$why"
check "the MERGED line too" "MERGED t2 https://github.com/o/r/pull/9 ($want)" "$out"
check "the lane note too" "$want" "$note"
check_absent "and never says that all passed" "every CI check" "$why$out$note"
qmerge t3 "[$(qrun lint SUCCESS), $(qrun test RUN), $(qrun build RUN), $(qrun docs SKIPPED)]" on
check "some still run: the record names them" "CI: 1 passed, 2 still running (test, build), 1 skipped (docs), ignored: ignore-ci is on" "$why"
check_absent "and never says that all passed" "every CI check" "$why$out$note"
qmerge t4 '[]' on
check "no check yet: the record says so" "CI: no check reported on head $(git -C "$Q_TMP/wt-t4" rev-parse --short=7 HEAD), ignored: ignore-ci is on" "$why"
check_absent "and never says that all passed" "every CI check" "$why$out$note"
qmerge t5 "[$(qrun lint SUCCESS), $(qrun docs SKIPPED)]"
check "a skipped check is no passed check" "CI: 1 passed, 1 skipped (docs)" "$why"
qtext() { # pull request json, expected head: the text of ci_verdict (the facts merge.sh refuses, or cannot read in full)
    # shellcheck source=/dev/null
    (. "$PLUGIN/scripts/src/ci.sh"; ci_verdict "$1" "" "$Q_REPO" x "$2"; printf '%s' "$CI_TEXT"); }
qfacts() { # check-list-json total: the facts of head aaaaaaaaaa
    jq -cn --argjson c "$1" --argjson t "$2" '{headRefOid: "aaaaaaaaaa", statusCheckRollup: $c, checksTotal: $t}'; }
Q_ONE="[$(qrun lint SUCCESS)]"
Q_NULL="$(qfacts null null)" Q_FULL="$(qfacts "$Q_ONE" 1)" Q_CUT="$(qfacts "$Q_ONE" 3)"
check "no check list: unknown" "CI: state unknown" "$(qtext "$Q_NULL" aaaaaaaaaa)"
check "facts of an older head: unknown" "CI: state unknown, the facts are of aaaaaaa, not of head bbbbbbb" "$(qtext "$Q_FULL" bbbbbbbbbb)"
check "a list that was not read in full: the missing ones" "CI: 1 passed, 2 missing (not read)" "$(qtext "$Q_CUT" aaaaaaaaaa)"

for w in "$Q_TMP"/wt-*; do git -C "$Q_REPO" worktree remove --force "$w" 2>/dev/null; done
rm -rf "$Q_TMP"
unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
unset -f qc qgh qopen qmerges qlane qrun qmerge qtext qfacts
