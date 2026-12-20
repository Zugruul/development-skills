#!/usr/bin/env bash
# shellcheck disable=SC2016  # the checks match literal shell text
# section-autoresolve.sh -- sourced by run-tests.sh; do not run standalone.
# auto-resolve-conflicts (src/autoresolve.sh, engine.sh autoresolve_step): off by default; on, off,
# status and clear per scope (session, repository, lane type, lane); the method defaults to merge.
# Off: a conflicting pull request gets only the merge-base DO line, as before. On: its implementer
# gets one brief per head and base commit, and a gone implementer is reopened first. Stub GitHub
# facts and a stub herdr: no real gh, no real agent.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

R_TMP="$(mktemp -d)"
R_REPO="$R_TMP/repo" R_ORIGIN="$R_TMP/origin.git"
git init -q -b main "$R_REPO" && git -C "$R_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git init -q --bare -b main "$R_ORIGIN"
git -C "$R_REPO" remote add origin "$R_ORIGIN" && git -C "$R_REPO" push -q origin main
R_DIR="$R_REPO/.git/herdr-graph"
rf() { local s="$1"; shift; (cd "$R_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$R_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$R_TMP" GH_STUB_DIR="$R_TMP" HERDR_GRAPH_TEST_RUN=1 HERDR_GRAPH_AUTORESOLVE_FETCH=0 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
rl() { yq -r "$2" "$R_DIR/$1.yaml"; }
rset() { rf session setting auto-resolve-conflicts "$@" --session graph; }
rpr() { # number branch mergeable head
    jq -cn --argjson n "$1" --arg b "$2" --arg m "$3" --arg h "$4" \
        '{number: $n, url: "https://github.com/o/r/pull/\($n)", state: "OPEN", mergeable: $m, isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: $h, baseRefName: "main", mergedAt: "", createdAt: "2999-01-01T00:00:00Z", mergedBy: {login: "leo"}}'; }
rgh() { mkdir -p "$R_DIR"; printf '%s' "$1" >"$R_TMP/gh.json"
    jq -c '{repo: "o/r", prs: (to_entries | map({key: (.value.number | tostring), value: .value}) | from_entries)}' <<<"$1" >"$R_DIR/gh-facts.json"; }
# the base moves: one commit more on origin/main
rbase() { local c="$R_TMP/clone"; [ -d "$c" ] || git clone -q "$R_ORIGIN" "$c"
    git -C "$c" pull -q origin main 2>/dev/null; git -C "$c" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "base $1" && git -C "$c" push -q origin HEAD:main; }
# rprompts AGENT: how many times the agent was prompted with the conflict brief
rprompts() { grep -c "^agent prompt $1 .*## Pull request conflict" "$R_TMP/calls.log" 2>/dev/null || true; }
R_LIVE='{"agents": {"i": {"name": "claude-cf-impl", "pane_id": "w1:p4", "agent": "claude", "agent_status": "idle", "cwd": "/x"}}}'
printf '%s' "$R_LIVE" >"$R_TMP/state.json"; rgh '{}'
rf session set --key orchestrator --value graph >/dev/null

echo "== autoresolve: on, off, status and clear per scope; the method defaults to merge =="
check "off by default" "AUTO-RESOLVE-CONFLICTS off (default), method merge" "$(rset status)"
out="$(rset on)"
check "on for the session: the method is merge" "AUTO-RESOLVE-CONFLICTS on for this session, method merge" "$out"
check_absent "merge: no force-push line" "force-with-lease" "$out"
check "status: on (session), merge" "AUTO-RESOLVE-CONFLICTS on (session), method merge" "$(rset status)"
out="$(rset on --repo "$R_REPO" --method rebase --text "keep the lockfile of main")"
check "on for the repository with rebase" "method rebase (extra: keep the lockfile of main)" "$out"
check "rebase says it needs a push with lease" "force-with-lease" "$out"
check "status of the repository: rebase wins over the session" "on (repository), method rebase" "$(rset status --repo "$R_REPO")"
check "the extra text is listed" "extra: keep the lockfile of main" "$(rset status --repo "$R_REPO")"
check "off for one lane" "AUTO-RESOLVE-CONFLICTS off for lane cf of" "$(rset off --repo "$R_REPO" --lane cf)"
check "on for a lane type" "AUTO-RESOLVE-CONFLICTS on for lane type hotfix, method merge" "$(rset on --pattern hotfix)"
check_rc "a wrong method is refused" 2 "$(rset on --method squash >/dev/null 2>&1; echo $?)"
check_rc "off takes no method" 2 "$(rset off --method merge >/dev/null 2>&1; echo $?)"
check "clear the lane" "cleared for lane cf of" "$(rset clear --repo "$R_REPO" --lane cf)"
check "clear the repository" "cleared for $R_REPO" "$(rset clear --repo "$R_REPO")"
check "clear the session clears every scope" "cleared for this session" "$(rset clear)"
check "off again (default)" "AUTO-RESOLVE-CONFLICTS off (default), method merge" "$(rset status)"
check "the settings command takes the alias too" "AUTO-RESOLVE-CONFLICTS off (default)" "$(rf session autoresolve status --session graph)"

echo "== autoresolve: off, a conflicting PR gets only the merge-base DO line =="
rf lane new --repo "$R_REPO" --lane cf --pattern solo --idea x --gate "bash t.sh" --branch feat/cf --owner graph >/dev/null
rf lane set --repo "$R_REPO" --lane cf --key pr --value https://github.com/o/r/pull/31 >/dev/null
rf lane node --repo "$R_REPO" --lane cf --node impl --status running --agent claude-cf-impl >/dev/null 2>&1
for nd in impl tests; do rf lane node --repo "$R_REPO" --lane cf --node "$nd" --status "done" --result pass >/dev/null 2>&1; done
rgh "{\"https://github.com/o/r/pull/31\": $(rpr 31 feat/cf CONFLICTING h1)}"
out="$(rf engine tick --repo "$R_REPO" 2>&1)"
check "off: the DO line of before" "DO cf merge-base: PR #31 conflicts with main" "$out"
check_eq "off: no brief to the implementer" "0" "$(rprompts claude-cf-impl)"

echo "== autoresolve: on, the implementer gets one brief per head and base commit =="
rset on >/dev/null
out="$(rf engine tick --repo "$R_REPO" 2>&1)"
check "on: the brief is sent" "DID cf auto-resolve-conflicts: sent impl (claude-cf-impl) the merge brief for PR #31" "$out"
check_absent "on: no merge-base DO line" "DO cf merge-base" "$out"
check_eq "one brief" "1" "$(rprompts claude-cf-impl)"
brief="$(cat "$R_DIR"/reports/cf-impl-autoresolve-*.md 2>/dev/null)"
check "the brief merges origin/main" 'git merge --no-edit origin/main' "$brief"
check "the brief fetches the base first" '1. `git fetch origin main`.' "$brief"
check "the brief runs the lane's gate" 'bash t.sh' "$brief"
check "the brief pushes plainly" 'plain `git push`' "$brief"
check "the brief ends with a RESULT line" 'NODE impl RESULT: pass' "$brief"
check "the brief says how to ask" 'NEED DECISION:' "$brief"
check "the lane history records it" "auto-resolve-conflicts: sent claude-cf-impl the merge brief for PR #31" "$(rl cf '.history[]')"
out="$(rf engine tick --repo "$R_REPO" 2>&1)"
rf notify reconcile --session graph >/dev/null 2>&1
rf engine tick --repo "$R_REPO" >/dev/null 2>&1
check "the pr-conflicts event is acked" "pr-conflicts [acknowledged: auto-resolve-conflicts" "$(rf notify list --session graph 2>&1 | grep pr-conflicts)"
check "the next tick waits for it" "WAIT cf auto-resolve-conflicts: impl (claude-cf-impl) has the merge brief" "$out"
check_eq "still one brief (no loop)" "1" "$(rprompts claude-cf-impl)"
# the implementer ended its turn: idle again
printf '%s' "$R_LIVE" >"$R_TMP/state.json"
rbase 2
out="$(rf engine tick --repo "$R_REPO" 2>&1)"
check_eq "a new base commit: one brief more" "2" "$(rprompts claude-cf-impl)"
rf engine tick --repo "$R_REPO" >/dev/null 2>&1
check_eq "and no third one for the same base" "2" "$(rprompts claude-cf-impl)"

echo "== autoresolve: rebase only where the user set it =="
rset on --repo "$R_REPO" --lane cf --method rebase >/dev/null
printf '%s' "$R_LIVE" >"$R_TMP/state.json"
rgh "{\"https://github.com/o/r/pull/31\": $(rpr 31 feat/cf CONFLICTING h2)}"
rf engine tick --repo "$R_REPO" >/dev/null 2>&1
brief="$(cat "$R_DIR"/reports/cf-impl-autoresolve-h2-*.md 2>/dev/null)"
check "a new head with rebase set: the rebase brief" 'git rebase origin/main' "$brief"
check "rebase pushes with lease" 'git push --force-with-lease' "$brief"
rset clear --repo "$R_REPO" --lane cf >/dev/null

echo "== autoresolve: a gone implementer is reopened, then gets the brief =="
yq -i '.agents["claude-cf-impl"] = {"kind": "claude", "session": "sid-1", "cwd": ""}' "$R_DIR/cf.yaml"
rf lane own --repo "$R_REPO" --lane cf --kind worktree --id x --workspace w-cf --path "$R_TMP" >/dev/null 2>&1
printf '{}' >"$R_TMP/state.json"
rgh "{\"https://github.com/o/r/pull/31\": $(rpr 31 feat/cf CONFLICTING h3)}"
out="$(rf engine tick --repo "$R_REPO" 2>&1)"
check "the gone agent is reopened" "DID cf auto-resolve-conflicts: REOPENED cf claude-cf-impl" "$out"
check "with its session" "agent start claude-cf-impl --kind claude" "$(cat "$R_TMP/calls.log")"
check "then it gets the brief" "DID cf auto-resolve-conflicts: sent impl (claude-cf-impl)" "$out"
rset clear >/dev/null
rm -rf "${R_TMP:?}"
