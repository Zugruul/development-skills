#!/usr/bin/env bash
# section-noqueuedone.sh -- sourced by run-tests.sh; do not run standalone.
# A finished lane queues nothing: an open pull request is one digest line "ready to merge", a close that a check
# stops keeps the folder and names it in one digest line, and findings
# at the review round limit are a lane.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"
ND_D="$NE_REPO/.git/herdr-graph"
ndready() { ne decide list --json | jq --arg l "$1" '[.[] | select(.class == "ready-to-merge" and .lane == $l)] | length'; }

# a lane that is DONE, its own worktree dirty, its pull request merged
git init -q --bare -b main "$NE_TMP/o.git"; git -C "$NE_REPO" remote add origin "$NE_TMP/o.git"; git -C "$NE_REPO" push -q origin main 2>/dev/null
# a tick that reads GitHub (the stub)
ndtick() { (cd "$NE_REPO" && unset HERDR_PANE_ID HERDR_GRAPH_IN_TICK && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$NE_TMP" GH_STUB_DIR="$NE_TMP" NO_COLOR=1 HERDR_GRAPH_NO_SIGNAL=1 && gh_run engine tick --repo "$NE_REPO" 2>&1); }
ndclose() {
    git -C "$NE_REPO" worktree add -q -b "feat/$1" "$NE_TMP/wt-$1" 2>/dev/null; echo work >"$NE_TMP/wt-$1/new.txt"
    # written as in a tick: no tick of its own starts an agent
    export HERDR_GRAPH_IN_TICK=1
    ne lane new --repo "$NE_REPO" --lane "$1" --pattern solo --idea x --gate true --branch "feat/$1" >/dev/null
    ne lane own --repo "$NE_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$NE_TMP/wt-$1" >/dev/null
    unset HERDR_GRAPH_IN_TICK
    jq --arg w "w-$1" --arg p "$NE_TMP/wt-$1" '.workspaces += [{workspace_id: $w, worktree: {checkout_path: $p}}]' "$NE_TMP/state.json" >"$NE_TMP/s" && mv "$NE_TMP/s" "$NE_TMP/state.json"
    ndset "$1" "$2" MERGED merged
}
ndset() { # lane number state definition
    jq --arg b "feat/$1" --argjson n "$2" --arg s "$3" '. + {("https://github.com/o/r/pull/\($n)"): {number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: "abc", baseRefName: "main", createdAt: "2999-01-01T00:00:00Z"}}' "$NE_TMP/gh.json" >"$NE_TMP/g" && mv "$NE_TMP/g" "$NE_TMP/gh.json"
    yq -i ".state = \"done\" | .state_since = \"2026-01-01T00:00:00Z\" | .definition.pr = \"$4\" | .pr = \"https://github.com/o/r/pull/$2\" | .nodes[].status = \"done\" | .nodes[].result = \"pass\" | .facts.pr = {\"url\": \"https://github.com/o/r/pull/$2\", \"number\": $2, \"state\": \"$3\", \"headRefName\": \"feat/$1\"}" "$ND_D/$1.yaml"
}
ne session autoclose on >/dev/null
num=3
for afk in off on; do
    ne session afk "$afk" >/dev/null
    ne lane new --repo "$NE_REPO" --lane "pr-$afk" --pattern solo --idea x --gate true --branch "feat/pr-$afk" --definition none >/dev/null
    num=$((num + 2)); ndset "pr-$afk" "$num" OPEN draft
    ndclose "cl-$afk" "$((num + 1))"
    out="$(ndtick)"; ndtick >/dev/null
    echo "== noqueue, AFK $afk: a done lane with an open pull request =="
    check "the tick says it is ready to merge" "WAIT pr-$afk PR #$num is ready to merge" "$out"
    check_eq "one digest line after 2 ticks" 1 "$(ndready "pr-$afk")"
    check_eq "no question" 0 "$(neopen "pr-$afk")"
    ne lane node --repo "$NE_REPO" --lane "pr-$afk" --node impl --status waiting >/dev/null 2>&1
    yq -i '.state = "working"' "$ND_D/pr-$afk.yaml"
    (cd "$NE_REPO" && ne engine tick --act --repo "$NE_REPO" --lane "pr-$afk" --no-gh >/dev/null 2>&1)
    check_eq "the lane works again: its line goes" 0 "$(ndready "pr-$afk")"
    ne lane new --repo "$NE_REPO" --lane "me-$afk" --pattern solo --idea x --gate true --branch "feat/me-$afk" --definition none >/dev/null
    ndset "me-$afk" "$((num + 20))" OPEN draft; ndtick >/dev/null
    check_eq "another one is ready" 1 "$(ndready "me-$afk")"
    ndset "me-$afk" "$((num + 20))" MERGED draft; ndtick >/dev/null
    check_eq "the user merged it on GitHub: its line goes" 0 "$(ndready "me-$afk")"
    echo "== noqueue, AFK $afk: a close that a check stops =="
    check "the lane closes" "yes" "$([ -f "$ND_D/closed/cl-$afk.yaml" ] && echo yes || echo "no: $(grep "cl-" <<<"$out")")"
    check "the folder is still there, with its work" "work" "$(cat "$NE_TMP/wt-cl-$afk/new.txt")"
    check "one digest line names it" "wt-cl-$afk: the checkout has uncommitted changes stays" "$(ne decide list --json | jq -r '.[] | select(.class == "needs-person") | .what')"
done

echo "== noqueue: review rounds at their limit =="
ne session afk on >/dev/null
printf '%s\n' 'when: "x"' 'nodes:' '  impl: {agent: implementer, access: write, brief: "{idea}"}' '  review: {agent: reviewer, access: read, brief: "{idea}", needs: [impl], retry: {to: impl, on: changes}}' 'done: [draft-pr]' >"$NE_TMP/rev.yaml"
nelane rl rev
nenode rl impl --status "done" --result pass
nenode rl review --status running
echo "a finding" >"$NE_TMP/findings.md"
yq -i '.history += ["2026-01-01T00:00:00Z review asked for changes, retry impl 1", "2026-01-01T00:00:01Z review asked for changes, retry impl 2", "2026-01-01T00:00:02Z review asked for changes, retry impl 3", "2026-01-01T00:00:03Z review asked for changes, retry impl 4", "2026-01-01T00:00:04Z review asked for changes, retry impl 5"]' "$ND_D/rl.yaml"
printf '%s' "$(jq -c --arg r "$(nel rl .nodes.review.run)" '.agents.rv = {name: "claude-rv", pane_id: "w2:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"}' "$NE_TMP/state.json")" >"$NE_TMP/state.json"
nenode rl review --status running --agent claude-rv
mkdir -p "$ND_D/claims/rl"
jq -cn --arg r "$(nel rl .nodes.review.run)" --arg f "$NE_TMP/findings.md" '{kind: "result", result: "changes", ref: $f, name: "", line: "", source: "stop-hook", run: $r, at: "2026-12-01T00:00:00Z"}' >"$ND_D/claims/rl/review.json"
n0="$(ne session show --json | jq '.needs | length')"
check "the findings are a lane" "its findings go to lane rl-findings" "$(netick rl)"
check "with the findings file in its brief" "$NE_TMP/findings.md" "$(cat "$ND_D/briefs/rl-findings-items.md" 2>/dev/null)"
check_eq "no item" "$n0" "$(ne session show --json | jq '.needs | length')"

unset -f ndtick ndready ndclose ndset
ne_end
