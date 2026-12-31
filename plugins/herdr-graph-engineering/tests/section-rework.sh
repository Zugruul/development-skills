#!/usr/bin/env bash
# section-rework.sh -- sourced by run-tests.sh; do not run standalone.
# Re-opened work and linked PRs (references/rework.md): a lane whose own PR merged or closed and that
# gets new work (a node runs again, a follow-up round) shows the state of that work, not landable or
# merged; a new own PR replaces the old one and the state follows it; every PR an agent names on a
# RESULT line (pending too, any repository), reports through report.sh, or closes (gh pr close) is
# linked to the lane at once, with no GitHub facts needed; a plain merged lane still goes MERGED -> DONE;
# close-on-merge never closes a lane with a running node. Fixture facts only: no gh call.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

RW_TMP="$(cd "$(mktemp -d)" && pwd -P)"
RW_REPO="$RW_TMP/repo"
git init -q -b main "$RW_REPO" && git -C "$RW_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
RW_DIR="$RW_REPO/.git/herdr-graph"
# close-on-merge on (the default) only where a check says so; off otherwise (as the suite has it)
rw() { local s="$1"; shift; (cd "$RW_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$RW_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$RW_TMP" GH_STUB_DIR="$RW_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
rwl() { if [ -f "$RW_DIR/$1.yaml" ]; then yq -r "$2" "$RW_DIR/$1.yaml"; else yq -r "$2" "$RW_DIR/closed/$1.yaml"; fi; }
rpr() { # number branch state [created]
    jq -cn --argjson n "$1" --arg b "$2" --arg s "$3" --arg c "${4:-2999-01-01T00:00:00Z}" \
        '{number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: "abc", baseRefName: "main", mergedAt: "", createdAt: $c, mergedBy: {login: "x"}}'; }
# the GitHub facts cache: this repository's PRs (an object by URL) and another repository's (foreign)
rgh() { local fr="${2:-}"; [ -n "$fr" ] || fr='{}'; mkdir -p "$RW_DIR"; printf '%s' "$1" >"$RW_TMP/gh.json"
    jq -c --argjson f "$fr" '{repo: "o/r", prs: (to_entries | map({key: (.value.number | tostring), value: .value}) | from_entries),
        branches: (reduce (to_entries[] | .value) as $p ({}; .[$p.headRefName] += [$p.number])), foreign: $f}' <<<"$1" >"$RW_DIR/gh-facts.json"; }
printf '{}' >"$RW_TMP/state.json"; rgh '{}'
rlane() { # lane pr-number: a pair lane, its impl done with its own PR recorded
    rw lane new --repo "$RW_REPO" --lane "$1" --pattern pair --idea x --gate true --branch "feat/$1" >/dev/null
    printf '%s' "$(jq -cn --arg a "claude-$1" --arg p "p-$1" '{agents: {($a): {name: $a, pane_id: $p, agent: "claude", agent_status: "idle", cwd: "/x"}}}')" >"$RW_TMP/state.json"
    rw lane node --repo "$RW_REPO" --lane "$1" --node impl --status running --agent "claude-$1" >/dev/null 2>&1
    rw lane set --repo "$RW_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    rw lane node --repo "$RW_REPO" --lane "$1" --node impl --status "done" --result pass >/dev/null 2>&1
}
tick() { HERDR_GRAPH_CLOSE_ON_MERGE="${COM:-off}" rw engine tick --repo "$RW_REPO" 2>&1; }

echo "== rework: a merged lane whose impl node runs again shows working, not landable or merged =="
rlane a 31
rgh "{\"https://github.com/o/r/pull/31\": $(rpr 31 feat/a MERGED)}"
tick >/dev/null
check "the merge is read: merged" "merged" "$(rwl a .state)"
rw lane node --repo "$RW_REPO" --lane a --node impl --status running --agent claude-a >/dev/null 2>&1
out="$(tick)"
check "impl runs again: working" "working" "$(rwl a .state)"
check "the re-opened work is recorded against the old PR" "https://github.com/o/r/pull/31" "$(rwl a .facts.rework.pr)"
check "the reason names the re-opened work" "re-opened work after PR #31 merged" "$(rwl a .state_reason)"
check_absent "never back to merged on the old merge" "-> merged" "$(rwl a '.history[-1]')"
rw lane node --repo "$RW_REPO" --lane a --node impl --status "done" --result pass >/dev/null 2>&1
tick >/dev/null
check "impl done, no new PR yet: still working, not landable or merged" "working" "$(rwl a .state)"
check_absent "the next step is not the release of a merged lane" "the engine releases its agents" "$(rw status --json --no-gh --cached 2>/dev/null | jq -r '.[] | select(.lane == "a") | .next_step.waits_for // ""')"
check "the nodes the merge skipped run again (its gate)" "done pass" "$(rwl a '.nodes.tests.status + " " + .nodes.tests.result')"

echo "== rework: a new own PR replaces the old one, and the state follows it =="
# the agent names its new PR on a pending RESULT line after a follow-up: report.sh links it at once
out="$(rw report --repo "$RW_REPO" --lane a --node impl --result pending --ref "abc1234 https://github.com/o/r/pull/32" 2>&1)"
check "a pending result links its PR before refusing the word" "https://github.com/o/r/pull/32" "$(rwl a '.attached_prs | join(" ")')"
rgh "{\"https://github.com/o/r/pull/31\": $(rpr 31 feat/a MERGED), \"https://github.com/o/r/pull/32\": $(rpr 32 feat/a2 OPEN)}"
git -C "$RW_REPO" branch -q feat/a2
git -C "$RW_REPO" worktree add -q "$RW_TMP/wt-a" feat/a2 2>/dev/null
HERDR_GRAPH_IN_TICK=1 rw lane own --repo "$RW_REPO" --lane a --kind worktree --id w-a --workspace w-a --path "$RW_TMP/wt-a" >/dev/null
tick >/dev/null
check "the new PR of the worktree's branch is the lane's own PR" "https://github.com/o/r/pull/32" "$(rwl a .pr)"
check "its facts are read" "OPEN" "$(rwl a .facts.pr.state)"
check "the lane's branch follows it" "feat/a2" "$(rwl a .branch)"
check "the old merged PR stays listed as history" "MERGED" "$(rwl a '.facts.own_prs[] | select(.number == 31) | .state')"
check "the state follows the new open PR: its review of the new work" "reviewing" "$(rwl a .state)"
check_absent "no longer re-opened work on the old PR" "re-opened work" "$(rwl a .state_reason)"
prim="$(rw status --json --no-gh --cached 2>/dev/null | jq -r '.[] | select(.lane == "a") | (.prs | (map(select(.state == "OPEN"))[0] // .[0]) | .url)')"
check "the panel's primary PR is the new open one" "https://github.com/o/r/pull/32" "$prim"
rgh "{\"https://github.com/o/r/pull/31\": $(rpr 31 feat/a MERGED), \"https://github.com/o/r/pull/32\": $(rpr 32 feat/a2 MERGED)}"
tick >/dev/null
check "the new PR merges: merged again" "merged" "$(rwl a .state)"
check "settled on the new PR" "32" "$(rwl a .settled.pr)"

echo "== rework: a re-plan node running shows planning =="
printf '%s\n' "when: \"plan then build\"" "inputs: [idea]" "nodes:" "  replan:" "    agent: planner" "    access: read" "    brief: \"{idea}\"" \
    "  impl:" "    agent: implementer" "    access: write" "    brief: \"{idea}\"" "    needs: [replan]" "done:" "  - draft-pr" >"$RW_TMP/pp.yaml"
rw lane new --repo "$RW_REPO" --lane p --pattern-file "$RW_TMP/pp.yaml" --idea x --branch feat/p >/dev/null
pn=replan
with_live "$RW_TMP" claude-p rw lane node --repo "$RW_REPO" --lane p --node "$pn" --status running --agent claude-p >/dev/null 2>&1
rw lane node --repo "$RW_REPO" --lane p --node "$pn" --status "done" --result pass --ref plan.md >/dev/null 2>&1
rw lane set --repo "$RW_REPO" --lane p --key pr --value "https://github.com/o/r/pull/41" >/dev/null
rgh "{\"https://github.com/o/r/pull/41\": $(rpr 41 feat/p CLOSED)}"
tick >/dev/null
with_live "$RW_TMP" claude-p rw lane node --repo "$RW_REPO" --lane p --node "$pn" --status running --agent claude-p >/dev/null 2>&1
tick >/dev/null
check "a closed own PR, the plan node runs again: planning" "planning" "$(rwl p .state)"

echo "== rework: a follow-up round to a finished agent counts as new work =="
rlane f 51
rgh "{\"https://github.com/o/r/pull/51\": $(rpr 51 feat/f CLOSED)}"
tick >/dev/null
mkdir -p "$XDG_STATE_HOME/herdr-graph/followups"
jq -cn --argjson at "$(($(date +%s) + 5))" '{at: $at, seq: 1}' >"$XDG_STATE_HOME/herdr-graph/followups/claude-f.json"
tick >/dev/null
check "a follow-up round after the PR closed: working, not landable" "working" "$(rwl f .state)"
check "recorded with its node" "impl" "$(rwl f .facts.rework.node)"
rm -f "${XDG_STATE_HOME:?}/herdr-graph/followups/claude-f.json"

echo "== rework: closed and cross-repository PRs are linked to the lane =="
mkdir -p "$XDG_STATE_HOME/herdr-graph/panes"
jq -cn --arg r "$RW_REPO" '{repo: $r, lane: "f", node: "impl", agent: "claude-f"}' >"$XDG_STATE_HOME/herdr-graph/panes/p_f.lane"
hk() { (cd "$RW_REPO" && HERDR_PANE_ID=p_f HERDR_GRAPH_NO_SIGNAL=1 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$RW_TMP" bash "$PLUGIN/scripts/hook.sh" "$1" <<<"$2"); }
hk tool "$(jq -cn '{tool_name: "Bash", cwd: "/nowhere", tool_input: {command: "gh pr close 107 -R o/k8s-jobs --comment replaced && gh pr close https://github.com/o/plat/pull/3384"}}')"
check "gh pr close N -R OWNER/REPO is attached" "https://github.com/o/k8s-jobs/pull/107" "$(rwl f '.attached_prs | join(" ")')"
check "gh pr close URL is attached" "https://github.com/o/plat/pull/3384" "$(rwl f '.attached_prs | join(" ")')"
hk stop "$(jq -cn '{last_assistant_message: "opened the stacked PR\nNODE impl RESULT: pending abc1234 https://github.com/o/k8s-platform/pull/12670"}')"
check "a cross-repository PR on a pending RESULT line is attached, outside a run" "https://github.com/o/k8s-platform/pull/12670" "$(rwl f '.attached_prs | join(" ")')"
rw report --repo "$RW_REPO" --lane f --node impl --result pass --ref x --closed https://github.com/o/k8s-jobs/pull/96 >/dev/null 2>&1
check "report.sh --closed attaches it" "https://github.com/o/k8s-jobs/pull/96" "$(rwl f '.attached_prs | join(" ")')"
check "never its own PR" "https://github.com/o/r/pull/51" "$(rwl f .pr)"
rgh "{\"https://github.com/o/r/pull/51\": $(rpr 51 feat/f CLOSED)}" '{"https://github.com/o/k8s-jobs/pull/107": {"number": 107, "url": "https://github.com/o/k8s-jobs/pull/107", "state": "CLOSED"}}'
tick >/dev/null
check "listed with its CLOSED state" "CLOSED" "$(rwl f '.facts.mentioned[] | select(.number == 107) | .state')"
check "one with no facts yet is listed too (link first, facts later)" "UNKNOWN" "$(rwl f '.facts.mentioned[] | select(.number == 3384) | .state')"

echo "== rework: a plain merged lane goes MERGED -> DONE; close-on-merge skips a running node =="
rlane m 61
rgh "{\"https://github.com/o/r/pull/61\": $(rpr 61 feat/m MERGED)}"
COM=on tick >/dev/null
check "nothing runs: closed through merged and done" "closed" "$(rwl m .state)"
check "through merged -> done" "state merged -> done" "$(rwl m '.history | join("\n")')"
FO_DIR="$RW_TMP/fo"; mkdir -p "$FO_DIR/state/herdr-graph/sessions"; printf '{}\n' >"$FO_DIR/state/herdr-graph/sessions/s.yaml"
fo_lane="$(jq -cn '{lane: "a", state: "merged", pattern: "pair", paused: null, pr: "https://github.com/o/r/pull/7",
    facts: {pr: {number: 7, url: "https://github.com/o/r/pull/7", state: "MERGED"}}, graph: {impl: {agent: "implementer"}},
    nodes: {impl: {status: "running"}}, done: ["pr-merged"], owned: [], notes: [], questions: []}')"
# shellcheck disable=SC2016  # the inner script expands its own arguments
out="$(env -u HERDR_GRAPH_CLOSE_ON_MERGE XDG_STATE_HOME="$FO_DIR/state" XDG_CONFIG_HOME="$FO_DIR/config" bash -c '
    HERE="$1/scripts"; . "$HERE/src/common.sh"; . "$HERE/src/state.sh"; . "$HERE/src/afk.sh"; . "$HERE/src/done.sh"
    finish_owner s /r a "$2"' _ "$PLUGIN" "$fo_lane" 2>&1)"
check_eq "a merged lane with a running node: close-on-merge does not finish it" "engine node impl runs" "$out"

echo "== rework: a node the pattern places after the merge (hotfix assert) is not re-opened work =="
# impl pass, pr merged, then assert (after_merge) runs: merged, not working; its pass goes done, then closed
hlane() { # lane pr-number: a hotfix lane, impl and pr done, its own PR recorded and merged
    rw lane new --repo "$RW_REPO" --lane "$1" --pattern hotfix --words "a hotfix" --idea x --branch "fix/$1" >/dev/null
    printf '%s' "$(jq -cn --arg a "claude-$1" --arg p "p-$1" '{agents: {($a): {name: $a, pane_id: $p, agent: "claude", agent_status: "idle", cwd: "/x"}}}')" >"$RW_TMP/state.json"
    rw lane node --repo "$RW_REPO" --lane "$1" --node impl --status running --agent "claude-$1" >/dev/null 2>&1
    rw lane set --repo "$RW_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    rw lane node --repo "$RW_REPO" --lane "$1" --node impl --status "done" --result pass >/dev/null 2>&1
    rw lane node --repo "$RW_REPO" --lane "$1" --node pr --status "done" --result pass --ref "https://github.com/o/r/pull/$2" >/dev/null 2>&1
    rgh "{\"https://github.com/o/r/pull/$2\": $(rpr "$2" "fix/$1" MERGED)}"
    tick >/dev/null
}
hlane h 71
check "the hotfix PR merged: merged" "merged" "$(rwl h .state)"
with_live "$RW_TMP" claude-h-assert rw lane node --repo "$RW_REPO" --lane h --node assert --status running --agent claude-h-assert >/dev/null 2>&1
tick >/dev/null
check "assert runs after the merge: still merged, not working" "merged" "$(rwl h .state)"
check "no re-opened work is recorded for it" "null" "$(rwl h .facts.rework)"
rw lane node --repo "$RW_REPO" --lane h --node assert --status "done" --result pass >/dev/null 2>&1
printf '{}' >"$RW_TMP/state.json"
COM=on tick >/dev/null
check "assert passes: the lane closes through done (auto-close)" "closed" "$(rwl h .state)"
check "through merged -> done" "state merged -> done" "$(rwl h '.history | join("\n")')"
echo "== rework: a follow-up round after the hotfix merged that brings no new work ends; the lane closes =="
# the case of the stuck lane: a round sent to the finished impl agent after the merge marked re-opened work
# that nothing cleared, so the lane stayed working through the assert pass and never closed
hlane hq 74
printf '%s' '{"agents": {"i": {"name": "claude-hq", "pane_id": "p-hq", "agent": "claude", "agent_status": "idle", "cwd": "/x"}}}' >"$RW_TMP/state.json"
jq -cn --argjson at "$(($(date +%s) + 5))" '{at: $at, seq: 1}' >"$XDG_STATE_HOME/herdr-graph/followups/claude-hq.json"
tick >/dev/null
check "while the round to impl is open it is new work: working" "working" "$(rwl hq .state)"
check "marked as a follow-up round" "followup" "$(rwl hq .facts.rework.via)"
rm -f "${XDG_STATE_HOME:?}/herdr-graph/followups/claude-hq.json"
with_live "$RW_TMP" claude-hq-assert rw lane node --repo "$RW_REPO" --lane hq --node assert --status running --agent claude-hq-assert >/dev/null 2>&1
tick >/dev/null
check "the round ended with nothing new: back to merged while assert runs" "merged" "$(rwl hq .state)"
check "the mark is withdrawn" "https://github.com/o/r/pull/74" "$(rwl hq .facts.rework.withdrawn)"
jq -cn --argjson at "$(($(date +%s) + 5))" '{at: $at, seq: 1}' >"$XDG_STATE_HOME/herdr-graph/followups/claude-hq-assert.json"
rw lane node --repo "$RW_REPO" --lane hq --node assert --status "done" --result pass >/dev/null 2>&1
printf '{}' >"$RW_TMP/state.json"
COM=on tick >/dev/null
check "assert passes: the lane closes" "closed" "$(rwl hq .state)"
check "a round to the asserter marks no new work" "https://github.com/o/r/pull/74" "$(rwl hq .facts.rework.withdrawn)"
rm -f "${XDG_STATE_HOME:?}/herdr-graph/followups/claude-hq-assert.json"
hlane hr 72
rw lane node --repo "$RW_REPO" --lane hr --node impl --status running --agent claude-hr >/dev/null 2>&1
tick >/dev/null
check "a re-run impl after the hotfix merged still shows working" "working" "$(rwl hr .state)"
check "recorded against the merged PR" "impl" "$(rwl hr .facts.rework.node)"
hlane hf 73
with_live "$RW_TMP" claude-hf-assert rw lane node --repo "$RW_REPO" --lane hf --node assert --status running --agent claude-hf-assert >/dev/null 2>&1
tick >/dev/null
rw lane node --repo "$RW_REPO" --lane hf --node assert --status "done" --result fail >/dev/null 2>&1
out="$(tick)"
check "a failed assert is not re-opened work" "null" "$(rwl hf .facts.rework)"
check "a failed assert still shows: the lane is not done" "merged" "$(rwl hf .state)"

git -C "$RW_REPO" worktree remove --force "$RW_TMP/wt-a" 2>/dev/null
rm -rf "${RW_TMP:?}"
unset -f rw rwl rpr rgh rlane tick hk
