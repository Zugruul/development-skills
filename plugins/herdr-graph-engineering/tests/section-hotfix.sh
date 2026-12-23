#!/usr/bin/env bash
# section-hotfix.sh -- sourced by run-tests.sh; do not run standalone.
# The hotfix lane type: one hotfix-implementer node (the smallest fix, a focused test, one quick
# self-review, then the draft pull request), no gate node, no review node. With auto-merge on,
# merge.sh merges it without a gate pass (hotfix lanes only; the other conditions stay); input
# merge=off ends the lane at the open pull request. After the merge its assert node (after_merge)
# checks the fix on the base; a failed assert asks the user. The lane has priority emergency.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

echo "== hotfix: the pattern and its after_merge nodes pass the pattern check =="
check "the hotfix pattern is valid" "PATTERN OK" "$(bash "$PLUGIN/scripts/check-pattern.sh" --name hotfix 2>&1)"
check "it has no gate node" "0" "$(yq '[.nodes[] | select(has("gate"))] | length' "$PLUGIN/patterns/hotfix.yaml")"
check "and no review node" "0" "$(yq '[.nodes[] | select((.agent // "") | test("review"))] | length' "$PLUGIN/patterns/hotfix.yaml")"
check "its assert node runs after the merge" "true" "$(yq '.nodes.assert.after_merge' "$PLUGIN/patterns/hotfix.yaml")"
H_TMP="$(mktemp -d)"
printf 'when: "x"\nnodes:\n  a:\n    agent: implementer\n    after_merge: yes-please\n    brief: "{idea}"\n' >"$H_TMP/p1.yaml"
check "after_merge is true or false" "PROBLEM: node a: after_merge must be true or false" "$(bash "$PLUGIN/scripts/check-pattern.sh" "$H_TMP/p1.yaml" 2>&1)"
printf 'when: "x"\nnodes:\n  a:\n    agent: implementer\n    after_merge: true\n    brief: "{idea}"\n  b:\n    agent: implementer\n    needs: [a]\n    brief: "{idea}"\n' >"$H_TMP/p2.yaml"
check "a node before the merge cannot need one after it" "PROBLEM: node b: needs a, which runs after the merge; mark b after_merge too" "$(bash "$PLUGIN/scripts/check-pattern.sh" "$H_TMP/p2.yaml" 2>&1)"

echo "== hotfix: the lane type question and the docs offer it =="
check "lane-types: hotfix is a changing type, after fast" "fast hotfix" "$(bash "$PLUGIN/scripts/lane-types.sh" --recommend solo 2>&1 | cut -f1 | grep -xE 'fast|hotfix' | tr '\n' ' ' | sed 's/ $//')"
check "lane-types: a recommended hotfix is first" "hotfix" "$(bash "$PLUGIN/scripts/lane-types.sh" --recommend hotfix 2>&1 | sed -n 1p | cut -f1)"
check "router: hotfix or urgent routes to hotfix" "says hotfix or urgent | \`hotfix\`" "$(cat "$PLUGIN/references/router.md")"
check "router: never by default" "Never pick \`hotfix\` by default" "$(cat "$PLUGIN/references/router.md")"
check "router: points to the hotfix reference" "hotfix.md" "$(cat "$PLUGIN/references/router.md")"
check "settings: the merge step is in the table" "| \`merge\` (a hotfix lane's input) |" "$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "README: lists hotfix" "| \`hotfix\` |" "$(plugin_docs)"
check "hotfix role: one quick self-review" "## Self-review (once, before the push)" "$(cat "$PLUGIN/roles/hotfix-implementer.md")"
check "asserter: checks on the base, not in the lane's checkout" "temporary worktree of the base" "$(cat "$PLUGIN/roles/asserter.md")"

export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q --bare -b main "$H_TMP/origin.git"
git clone -q "$H_TMP/origin.git" "$H_TMP/repo" 2>/dev/null
H_REPO="$H_TMP/repo"
mkdir -p "$H_REPO/.claude-plugin" "$H_REPO/plugins/demo/.claude-plugin" "$H_REPO/plugins/demo/.codex-plugin"
printf '{"name": "mkt", "plugins": [{"name": "demo", "version": "0.3.0"}]}\n' | jq . >"$H_REPO/.claude-plugin/marketplace.json"
for f in .claude-plugin .codex-plugin; do printf '{"name": "demo", "version": "0.3.0"}\n' | jq . >"$H_REPO/plugins/demo/$f/plugin.json"; done
git -C "$H_REPO" add -A && git -C "$H_REPO" commit -qm init && git -C "$H_REPO" push -q origin main 2>/dev/null
git -C "$H_REPO" remote set-head origin main >/dev/null 2>&1
H_DIR="$H_REPO/.git/herdr-graph"
hd() { local s="$1"; shift; (cd "$H_REPO" && unset HERDR_PANE_ID HERDR_GRAPH_IN_TICK && export XDG_CONFIG_HOME="$H_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$H_TMP" GH_STUB_DIR="$H_TMP" NO_COLOR=1 && if [ "$s" = fill ]; then gh_fill "$H_REPO"; else gh_run "$s" "$@"; fi); }
hl() { yq -r "$2" "$H_DIR/$1.yaml"; }
printf '{}' >"$H_TMP/state.json"
hpr() { # lane number draft ci (a conclusion, or IN_PROGRESS): the stub answers the lane's open PR at the branch head as it is now
    jq -cn --arg b "fix/$1" --argjson n "$2" --argjson d "$3" --arg c "$4" --arg h "$(git -C "$H_TMP/wt-$1" rev-parse HEAD)" \
        '{("https://github.com/o/r/pull/\($n)"): {number: $n, url: "https://github.com/o/r/pull/\($n)", state: "OPEN", isDraft: $d, isCrossRepository: false, headRefName: $b, headRefOid: $h, baseRefName: "main", reviewDecision: "", mergeable: "MERGEABLE", statusCheckRollup: [{__typename: "CheckRun", name: "ci", status: (if $c == "IN_PROGRESS" then $c else "COMPLETED" end), conclusion: (if $c == "IN_PROGRESS" then "" else $c end)}], createdAt: "2999-01-01T00:00:00Z"}}' >"$H_TMP/gh.json"
}
hlane() { # lane number [input] [nobump]: a hotfix lane, its fix pushed and bumped, impl and pr done
    hd lane new --repo "$H_REPO" --lane "$1" --pattern hotfix --words "a hotfix" --idea x --branch "fix/$1" ${3:+--input "$3"} >/dev/null
    git -C "$H_REPO" worktree add -q -b "fix/$1" "$H_TMP/wt-$1" main
    echo "$1" >"$H_TMP/wt-$1/plugins/demo/$1.sh" && git -C "$H_TMP/wt-$1" add -A && git -C "$H_TMP/wt-$1" commit -qm "fix: $1"
    [ -n "${4:-}" ] || bash "$PLUGIN/scripts/bump-at-merge.sh" --repo "$H_TMP/wt-$1" >/dev/null 2>&1
    git -C "$H_TMP/wt-$1" push -q origin "fix/$1" 2>/dev/null
    (cd "$H_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$H_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$H_TMP/wt-$1" >/dev/null)
    hd lane node --repo "$H_REPO" --lane "$1" --node impl --status "done" --result pass >/dev/null 2>&1
    hd lane node --repo "$H_REPO" --lane "$1" --node pr --status "done" --result pass --ref "https://github.com/o/r/pull/$2" >/dev/null 2>&1
}

echo "== hotfix: a lane starts with priority emergency and pr: merged =="
hlane on 7
# the implementer's report: the assert brief names it through the pr node it needs
mkdir -p "$H_DIR/reports" && printf '# impl\nFocused test: tests/x.sh\n' >"$H_DIR/reports/on-impl-20260101T000000.md"
check "priority emergency (never held in the merge queue)" "emergency" "$(hl on .priority)"
check "its definition ends with the merge" "merged" "$(hl on .definition.pr)"
check "no review node is added to it" "assert impl pr" "$(hl on '.graph | keys | sort | join(" ")')"
check "the assert node does not start before the merge" "NOTHING READY (after the merge: assert)" "$(cd "$H_REPO" && bash "$PLUGIN/scripts/ready.sh" --repo "$H_REPO" --lane on 2>&1)"

echo "== hotfix: auto-merge off: the lane waits for the user =="
hpr on 7 false SUCCESS
out="$(hd engine tick --repo "$H_REPO" 2>&1)"
check "landable without a gate" "landable" "$(hl on .state)"
check "its line says the user merges" "WAIT on waits for the user to merge" "$out"
check_absent "nothing is merged" "pr merge" "$(cat "$H_TMP/gh.log" 2>/dev/null)"

echo "== hotfix: auto-merge on: a failed CI check blocks it (it has no gate: CI is its only check) =="
hpr on 7 false FAILURE
hd session automerge on --repo "$H_REPO" --lane on >/dev/null 2>&1
: >"$H_TMP/gh.log"
hd engine tick --repo "$H_REPO" >/dev/null 2>&1
check_absent "a failed CI check: not merged" "pr merge" "$(cat "$H_TMP/gh.log")"
check "and merge.sh says why" "CI checks not passed: ci" "$(hd merge check --repo "$H_REPO" --lane on 2>&1)"

echo "== hotfix: auto-merge on: merged without a gate pass, and without waiting for CI that still runs =="
hpr on 7 false IN_PROGRESS
: >"$H_TMP/gh.log"
out="$(hd engine tick --repo "$H_REPO" 2>&1)"
check "merge.sh merges it" "pr merge https://github.com/o/r/pull/7" "$(cat "$H_TMP/gh.log")"
check "the line says so" "DID on merged" "$out"
check "the record names the check that still ran" "CI: 0 passed, 1 still running (ci), not waited for: hotfix lane" "$(hd session show --json | jq -r '[.decisions[] | select(.class == "merge" and .lane == "on") | .why] | last')"
hd engine tick --repo "$H_REPO" >/dev/null 2>&1
check "the lane is merged" "merged" "$(hl on .state)"
check "the assert node is not skipped by the merge: the engine starts it" "running" "$(hl on .nodes.assert.status)"
H_AB="$(cat "$(find "$H_DIR/reports" -name 'on-assert-*.brief.md' | LC_ALL=C sort | tail -1)" 2>/dev/null)"
check "the assert brief names the implementer's report (through the pr node it needs)" "- impl: $H_DIR/reports/on-impl-20260101T000000.md" "$H_AB"
check "the assert brief fills the base" 'git fetch origin main' "$H_AB"
check_absent "no <base> is left in the assert brief" "<base>" "$H_AB"
check_absent "no undefined \$TMP in the assert brief" "\$TMP" "$H_AB"
check_absent "no {scratch} is left in the assert brief" "{scratch}" "$H_AB"
check "the worktree goes to a defined scratch folder" "git worktree add --detach \"${TMPDIR:-/tmp}/herdr-graph/on-assert-" "$H_AB"

echo "== hotfix: an assert whose agent is gone holds the lane with a DO line, never a silent WAIT =="
cp "$H_TMP/state.json" "$H_TMP/state.keep.json"
jq --arg a "$(hl on .nodes.assert.agent)" 'del(.agents[$a]) | .agents.other = {name: "other", pane_id: "w9:p1", agent: "claude", agent_status: "idle", state_change_seq: 1, screen: "idle"}' \
    "$H_TMP/state.keep.json" >"$H_TMP/state.json"
out="$(hd engine tick --repo "$H_REPO" 2>&1)"
check "the tick says the assert agent is gone, with the action" "DO on after the merge: assert agent gone; next: record its result (lane.sh node --lane on --node assert) or start it again" "$out"
check_absent "no plain WAIT for it" "WAIT on after the merge: assert first" "$out"
check "the lane stays merged" "merged" "$(hl on .state)"
cp "$H_TMP/state.keep.json" "$H_TMP/state.json"

echo "== hotfix: a failed assert asks the user =="
hd lane node --repo "$H_REPO" --lane on --node assert --status "done" --result fail --ref /tmp/assert.md >/dev/null 2>&1
hd engine tick --repo "$H_REPO" >/dev/null 2>&1
check "the user is asked" "assert failed" "$(hl on '[.questions[] | select(.kind == "failed" and .answer == null) | .text] | join(" ")')"
check "one open question of kind failed" "1" "$(hl on '[.questions[] | select(.kind == "failed" and .answer == null)] | length')"
check "the lane stays merged, not done" "merged" "$(hl on .state)"

echo "== hotfix: after the merge no node commits to or pushes the lane branch =="
yq -i ".facts.pr.headRefOid = \"$(git -C "$H_TMP/wt-on" rev-parse HEAD)\"" "$H_DIR/on.yaml"
git -C "$H_TMP/wt-on" commit -q --allow-empty -m "chore(release): after the merge" && git -C "$H_TMP/wt-on" push -q origin fix/on 2>/dev/null
out="$(hd lane node --repo "$H_REPO" --lane on --node assert --status "done" --result pass --ref /tmp/assert.md 2>&1)"; rc=$?
check_rc "an assert pass with a commit pushed after the merge is refused" 6 "$rc"
check "it names the moved branch" "BRANCH MOVED AFTER MERGE: heads/fix/on has 1 commit(s) beyond the merged head" "$out"
check_absent "the assert is not recorded done" "done" "$(hl on .nodes.assert.status)"
git -C "$H_TMP/wt-on" reset -q --hard HEAD~1 && git -C "$H_TMP/wt-on" push -q -f origin fix/on 2>/dev/null
out="$(hd lane node --repo "$H_REPO" --lane on --node assert --status "done" --result pass --ref /tmp/assert.md 2>&1)"; rc=$?
check_rc "the branch at the merged head: the assert pass is recorded" 0 "$rc"
check "asserter: never commits to or pushes the lane branch" "Never commit to or push the lane branch" "$(cat "$PLUGIN/roles/asserter.md")"

echo "== hotfix: the other merge conditions stay =="
hlane cr 8
hd session automerge on --repo "$H_REPO" --lane cr >/dev/null 2>&1
hpr cr 8 false SUCCESS
jq '.[].reviewDecision = "CHANGES_REQUESTED"' "$H_TMP/gh.json" >"$H_TMP/gh.tmp" && mv "$H_TMP/gh.tmp" "$H_TMP/gh.json"
hd engine tick --repo "$H_REPO" >/dev/null 2>&1
check "changes requested: not merged" "the pull request's review is CHANGES_REQUESTED" "$(hd merge check --repo "$H_REPO" --lane cr 2>&1)"
hpr cr 8 false SUCCESS
echo dirt >"$H_TMP/wt-cr/dirt"
hd engine tick --repo "$H_REPO" >/dev/null 2>&1
check "a dirty checkout: not merged" "the checkout has uncommitted changes" "$(hd merge check --repo "$H_REPO" --lane cr 2>&1)"
rm -f "$H_TMP/wt-cr/dirt"
hlane nv 10 "" nobump
hd session automerge on --repo "$H_REPO" --lane nv >/dev/null 2>&1
hpr nv 10 false SUCCESS
hd fill
check "a version not above the base: not merged" "the version is not set" "$(hd merge check --repo "$H_REPO" --lane nv 2>&1)"
echo "== hotfix: merge.sh run sets the version itself, pushes, waits for GitHub's head, then merges =="
: >"$H_TMP/gh.log"
out="$(GH_STUB_ORIGIN="$H_TMP/origin.git" HERDR_GRAPH_MERGE_POLL=0 hd merge run --repo "$H_REPO" --lane nv 2>&1)"
check "it merges in one command" "MERGED nv" "$out"
check "the bump is pushed first" "0.3.1" "$(git --git-dir="$H_TMP/origin.git" show fix/nv:plugins/demo/.claude-plugin/plugin.json | jq -r .version)"
check "and the merge is pinned to the pushed head" "--match-head-commit $(git --git-dir="$H_TMP/origin.git" rev-parse fix/nv)" "$(cat "$H_TMP/gh.log")"

echo "== hotfix: a broken lane checkout: head and versions from origin, the bump in a temporary worktree =="
hlane bw 12 "" nobump
hd session automerge on --repo "$H_REPO" --lane bw >/dev/null 2>&1
hpr bw 12 false SUCCESS
hd fill
# git keeps only the record's gitdir file: ".git: gitfile does not point to a valid repository"
BWR="$(git -C "$H_TMP/wt-bw" rev-parse --path-format=absolute --git-dir)"
find "$BWR" -mindepth 1 -maxdepth 1 ! -name gitdir -exec rm -rf {} +
check "the checkout is broken" "gitfile does not point to a valid repository" "$(git -C "$H_TMP/wt-bw" status 2>&1)"
bwgit="$(cat "$H_TMP/wt-bw/.git")"
out="$(GH_STUB_ORIGIN="$H_TMP/origin.git" HERDR_GRAPH_MERGE_POLL=0 TMPDIR="$H_TMP/tmp" hd merge run --repo "$H_REPO" --lane bw 2>&1)"
check "it merges from origin/fix/bw" "MERGED bw" "$out"
check "the bump is pushed to the branch" "0.3.1" "$(git --git-dir="$H_TMP/origin.git" show fix/bw:plugins/demo/.claude-plugin/plugin.json | jq -r .version)"
check "the merge is pinned to the pushed head" "--match-head-commit $(git --git-dir="$H_TMP/origin.git" rev-parse fix/bw)" "$(cat "$H_TMP/gh.log")"
check "the user's checkout is not touched" "$bwgit|0" "$(cat "$H_TMP/wt-bw/.git")|$(find "$BWR" -mindepth 1 -maxdepth 1 ! -name gitdir | wc -l | tr -d ' ')"
check "the temporary worktree is gone" "0" "$(git -C "$H_REPO" worktree list --porcelain | grep -c merge-bump)"
check_absent "and its temporary branch" "herdr-graph-merge-bump" "$(git -C "$H_REPO" branch --list)"
check "and its folder" "0" "$(find "$H_TMP/tmp" -mindepth 2 -maxdepth 2 -name 'merge-bump.*' 2>/dev/null | wc -l | tr -d ' ')"
rm -rf "${H_TMP:?}/wt-bw" "${BWR:?}"

echo "== hotfix: a commit the lane never recorded is not merged =="
hlane ur 11
hd session automerge on --repo "$H_REPO" --lane ur >/dev/null 2>&1
echo later >"$H_TMP/wt-ur/plugins/demo/later.sh" && git -C "$H_TMP/wt-ur" add -A && git -C "$H_TMP/wt-ur" commit -qm "fix: a follow-up nobody recorded"
git -C "$H_TMP/wt-ur" push -q origin fix/ur 2>/dev/null
hpr ur 11 false SUCCESS
hd fill
check "the implementer's record does not hold on the head" "impl passed on an older commit than the branch head" "$(hd merge check --repo "$H_REPO" --lane ur 2>&1)"

check_absent "a solo lane still needs a gate" "hotfix" "$(grep -n 'graph has no gate' "$PLUGIN/scripts/merge.sh" | grep -v 'hotfix')"

echo "== hotfix: input merge=off ends the lane at the open pull request =="
hlane off 9 merge=off
check "its definition ends at the draft" "draft" "$(hl off .definition.pr)"
hpr off 9 true SUCCESS
hd session automerge on --repo "$H_REPO" --lane off >/dev/null 2>&1
: >"$H_TMP/gh.log"
hd engine tick --repo "$H_REPO" >/dev/null 2>&1
check "merge.sh does not merge it" "the definition ends before the merge (pr: draft)" "$(hd merge check --repo "$H_REPO" --lane off 2>&1)"
check_absent "nothing is merged" "pr merge" "$(cat "$H_TMP/gh.log")"
check "the lane is done at the open pull request" "done" "$(hl off .state)"
check "its assert node is skipped from the start" "skipped" "$(hl off .nodes.assert.status)"

for w in "$H_TMP"/wt-*; do git -C "$H_REPO" worktree remove --force "$w" 2>/dev/null; done
rm -rf "${H_TMP:?}"
unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
unset -f hd hl hpr hlane
