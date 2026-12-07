#!/usr/bin/env bash
# section-prnode.sh -- sourced by run-tests.sh; do not run standalone.
# The pr node: the lane's implementer opens the draft pull request (the fast pattern), the
# orchestrator only checks and records it, before the gate; a retry to the implementer runs it
# again so fixes reach the same pull request.
# shellcheck disable=SC2016  # single quotes: literal Markdown text
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== graph: pr node =="

P_TMP="$(mktemp -d)"
P_REPO="$P_TMP/repo"
git init -q -b main "$P_REPO" && git -C "$P_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
pg() { local s="$1"; shift; XDG_CONFIG_HOME="$P_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 bash "$PLUGIN/scripts/$s.sh" "$@"; }
plf() { yq -r "$1" "$(git -C "$P_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/$2.yaml"; }

PB="$P_TMP/p.yaml"
printf 'when: x\nnodes:\n  a: {agent: implementer, brief: "{idea}"}\n  p: {pr: draft, needs: [a]}\ndone: [draft-pr]\n' >"$PB"
check "a pr node is a node kind" "PATTERN OK" "$(pg check-pattern "$PB" 2>&1)"
printf 'when: x\nnodes:\n  a: {agent: implementer, brief: "{idea}"}\n  p: {pr: ready, needs: [a]}\n  q: {pr: draft, agent: implementer}\n  r: {pr: draft, needs: [a], access: write}\n' >"$PB"
out="$(pg check-pattern "$PB" 2>&1)"; rc=$?
check_rc "a bad pr node is refused" 6 "$rc"
check "a pr node only opens drafts" "node p: pr must be draft" "$out"
check "a pr node is one kind only" "node q: needs exactly one of agent, gate, human, pr" "$out"
check "a pr node takes no access" "node r: access is only for agent nodes" "$out"

pg lane new --repo "$P_REPO" --lane fix-x --pattern fast --idea "fix the crash" --gate "npm test" >/dev/null 2>&1
check "a fast lane starts with the implementer" "READY impl agent fast-implementer" "$(pg ready --repo "$P_REPO" --lane fix-x)"
pg lane node --repo "$P_REPO" --lane fix-x --node impl --status "done" --result pass --ref a1b2c3 >/dev/null
out="$(pg ready --repo "$P_REPO" --lane fix-x)"
check "the draft pull request is next, before the gate" "READY pr pr draft" "$out"
check_absent "the gate waits for the pull request" "READY tests" "$out"
out="$(pg lane node --repo "$P_REPO" --lane fix-x --node pr --status "done" --result pass 2>&1)"; rc=$?
check_rc "a pr node is not done without a pull request URL" 6 "$rc"
check "the refusal says whose pull request is missing" "NO PR URL: pr node pr" "$out"
pg lane node --repo "$P_REPO" --lane fix-x --node pr --status "done" --result pass --ref a1b2c3 >/dev/null 2>&1
check_rc "a commit id is no pull request URL" 6 $?
pg lane node --repo "$P_REPO" --lane fix-x --node pr --status "done" --result pass --ref "a1b2c3 https://example.test/pull/1" >/dev/null 2>&1
check_rc "the implementer's whole ref is no pull request URL" 6 $?
check "a refused record changes nothing" "waiting" "$(plf '.nodes.pr.status' fix-x)"
pg lane node --repo "$P_REPO" --lane fix-x --node pr --status "done" --result pass --ref https://example.test/pull/1 >/dev/null
check "the pr node records the implementer's pull request" "done https://example.test/pull/1" "$(plf '[.nodes.pr.status, .nodes.pr.ref] | join(" ")' fix-x)"
check "the gate runs once the pull request is open" "READY tests gate npm test" "$(pg ready --repo "$P_REPO" --lane fix-x)"
# the tick held: since #834 each tick retries a failed gate itself (as #849)
HERDR_GRAPH_IN_TICK=1 pg lane node --repo "$P_REPO" --lane fix-x --node tests --status failed --result fail --exit 1 >/dev/null
check "a failing gate retries the implementer" "RETRY fix-x impl 1" "$(pg lane retry --repo "$P_REPO" --lane fix-x --node tests 2>&1)"
check "the pr node runs again after the fix, so it reaches the open pull request" "waiting waiting waiting" "$(plf '[.nodes.impl.status, .nodes.pr.status, .nodes.tests.status] | join(" ")' fix-x)"

# the implementer's result line carries the commit and the pull request URL
pc() { bash -c '. "$1"; "$2" impl "$3"' _ "$PLUGIN/scripts/src/result.sh" "$1" "$2" | jq -r '[.kind, .result, .ref] | join("|")'; }
for how in last_line_claim screen_claim; do
    check "$how: pass with the commit and the pull request URL" "result|pass|a1b2c3 https://example.test/o/r/pull/1" \
        "$(pc "$how" 'NODE impl RESULT: pass a1b2c3 https://example.test/o/r/pull/1')"
    check "$how: pass with the commit alone still counts" "result|pass|a1b2c3" "$(pc "$how" 'NODE impl RESULT: pass a1b2c3')"
    check "$how: a second word that is no URL is no result" "none||" "$(pc "$how" 'NODE impl RESULT: pass a1b2c3 done')"
    check "$how: the template is no result" "none||" "$(pc "$how" 'NODE impl RESULT: pass <commit> <pr-url>')"
    check "$how: only a pass carries a pull request" "none||" "$(pc "$how" 'NODE impl RESULT: question /tmp/q.md https://example.test/o/r/pull/1')"
done

# who opens the pull request: written once, in the brief format; the roles and skill point to it
bf="$(cat "$PLUGIN/references/brief-format.md")"
orch="$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"
sec="$(sed -n '/^## The pull request section/,/^## Sending/p' "$PLUGIN/references/brief-format.md")"
check "brief format: the implementer opens the draft pull request" "gh pr create --draft" "$sec"
check "brief format: an open pull request is updated" "gh pr edit" "$sec"
check "brief format: only the lane's own branch is pushed" "git push -u origin HEAD:refs/heads/<lane branch>" "$sec"
check "brief format: never the default branch, never force" "Never push another branch or the default branch, never force" "$sec"
check "brief format: the repository's conventions" "pull request template" "$sec"
check "brief format: the result carries the URL" "RESULT: pass <last commit id> <pull request url>" "$sec"
check "brief format: without gh the agent says why and waits" "RESULT: question" "$sec"
check "brief format: covers the three clients" "Claude Code, Codex and OpenCode" "$bf"
check_rc "brief format: the rule is written once" 1 "$(grep -rl -- 'gh pr create --draft' "$PLUGIN/roles" "$PLUGIN/references" "$PLUGIN/skills" "$PLUGIN/patterns" | wc -l | tr -d ' ')"
for r in implementer fast-implementer; do
    role="$(cat "$PLUGIN/roles/$r.md")"
    check "$r: opens the pull request as the brief's section says" 'as the `## Pull request` section of your brief says' "$role"
    check "$r: without that section it does not push" "Without that section, do not push" "$role"
    check_absent "$r: no orchestrator opens it" "the orchestrator does that" "$(grep -i 'pull request' <<<"$role")"
    check_absent "$r: no orchestrator pushes it" "the orchestrator pushes" "$role"
done
check "orchestrate: never opens or edits a pull request" "**You never open or edit a pull request**, except in an \`atomic\` lane (its pr nodes, running.md)." "$orch"
check "orchestrate: stops before gh pr create" 'About to run `gh pr create`' "$orch"
check "orchestrate: pastes the section into the implementer's brief" 'paste the `## Pull request` section' "$orch"
check "orchestrate: an improvement lane gets it only after its checks" 'leave the `## Pull request` section out of its first brief' "$orch"
check_absent "orchestrate: no draft-pr check that pushes and opens" '`draft-pr`: push the branch and open' "$orch"
check_absent "orchestrate: writes no pull request body" "Before you open or update a pull request" "$orch"
rm -rf "$P_TMP"
