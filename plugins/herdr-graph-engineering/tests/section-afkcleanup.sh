#!/usr/bin/env bash
# section-afkcleanup.sh -- sourced by run-tests.sh; do not run standalone.
# AFK worktree removal (Addition 2): `cleanup.sh run --afk` removes a lane's worktree only when all
# nine conditions of the afk rules hold (docs/settings.md); the first that does not hold is one
# `AFK WAIT <lane>: <n>. <condition>` line, exit 6, and nothing is removed. A review or report lane,
# and a merged-early lane, always wait. When all hold, engine.sh close runs with the AFK permission
# recorded, and herdr removes the worktree without --force.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

K_TMP="$(mktemp -d)"
K_REPO="$K_TMP/repo"
git init -q -b main "$K_REPO" && git -C "$K_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '.env\nbuild/\n' >>"$K_REPO/.git/info/exclude"
K_DIR="$K_REPO/.git/herdr-graph"
K_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$K_TMP/state" XDG_CONFIG_HOME="$K_TMP/config"
k() { local s="$1"; shift; (cd "$K_REPO" && env -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$K_TMP" GRAPH_GH=/nonexistent HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
k session set --key pane --value w1:p1 >/dev/null
k session set --key orchestrator --value graph >/dev/null
kstate() { # lane: the stub knows the lane's workspace and its checkout
    jq -cn --arg w "w-$1" --arg c "$K_TMP/wt-$1" --arg r "$K_REPO" '{workspaces: [{workspace_id: $w, worktree: {repo_root: $r, checkout_path: $c}}], agents: {}}' >"$K_TMP/state.json"
}
klane() { # lane [pattern]: a done lane whose pull request merged from its branch, with its linked worktree
    local head
    k lane new --repo "$K_REPO" --lane "$1" --pattern "${2:-solo}" --idea x --gate true --branch "feat/$1" --owner graph >/dev/null
    git -C "$K_REPO" worktree add -q -b "feat/$1" "$K_TMP/wt-$1" main
    git -C "$K_TMP/wt-$1" -c user.name=t -c user.email=t@t commit -q --allow-empty -m work
    head="$(git -C "$K_TMP/wt-$1" rev-parse HEAD)"
    (cd "$K_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$K_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$K_TMP/wt-$1" >/dev/null)
    k lane set --repo "$K_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/9" >/dev/null
    (cd "$K_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" facts --repo "$K_REPO" --lane "$1" --key pr --value \
        "$(jq -cn --arg b "feat/$1" --arg h "$head" '{number: 9, url: "https://github.com/o/r/pull/9", state: "MERGED", headRefName: $b, headRefOid: $h, baseRefName: "main"}')" >/dev/null)
    # a done lane has no node that runs (the engine started one while the lane was working)
    yq -i '.nodes[] |= (.status = "done" | .result = "pass" | del(.claim))' "$K_DIR/$1.yaml"
    lane_done "$K_DIR/$1.yaml"
    kstate "$1"
}
kwait() { # name lane condition-text
    local out rc
    out="$(k cleanup run --afk --repo "$K_REPO" --lane "$2")"; rc=$?
    check_rc "$1: waits (exit 6)" 6 "$rc"
    check "$1: says which condition" "AFK WAIT $2: $3" "$out"
    check "$1: the worktree stays" "kept" "$([ -d "$K_TMP/wt-$2" ] && echo kept || echo removed)"
    check "$1: the lane file stays open" "open" "$([ -f "$K_DIR/$2.yaml" ] && echo open || echo moved)"
}

echo "== afkcleanup: each of the nine conditions holds the removal =="
klane c
kwait "AFK off" c "1. AFK is on with worktree removal for this lane"
k session afk on --tiers 1 >/dev/null
kwait "AFK on without worktree removal" c "1. AFK is on with worktree removal for this lane"
k session afk off >/dev/null
k session afk on --tiers 1 --cleanup --lanes other >/dev/null
kwait "AFK for other lanes only" c "1. AFK is on with worktree removal for this lane"
k session afk off >/dev/null
k session afk on --tiers 1 --cleanup >/dev/null
yq -i '.state = "working"' "$K_DIR/c.yaml"
kwait "a lane that is not done" c "2. the lane is done"
lane_done "$K_DIR/c.yaml"
yq -i '.facts.pr.state = "OPEN"' "$K_DIR/c.yaml"
kwait "a pull request that did not merge" c "3. its pull request merged from the lane's branch"
yq -i '.facts.pr.state = "MERGED" | .facts.pr.headRefName = "other"' "$K_DIR/c.yaml"
kwait "a merge from another branch" c "3. its pull request merged from the lane's branch"
yq -i '.facts.pr.headRefName = "feat/c"' "$K_DIR/c.yaml"
echo x >"$K_TMP/wt-c/new.txt"
kwait "an untracked file" c "4. the checkout has no changed or untracked file and no commit beyond its head"
rm -f "$K_TMP/wt-c/new.txt"
git -C "$K_TMP/wt-c" -c user.name=t -c user.email=t@t commit -q --allow-empty -m later
kwait "a commit beyond the merged head" c "4. the checkout has no changed or untracked file and no commit beyond its head"
git -C "$K_TMP/wt-c" reset -q --hard HEAD~1
echo secret >"$K_TMP/wt-c/.env"
kwait "an ignored file that is not build output" c "5. the checkout has no ignored file but build output"
rm -f "$K_TMP/wt-c/.env"
jq --arg c "$K_TMP/wt-c" '.agents = {a: {name: "claude-c-impl", pane_id: "w-c:p1", agent: "claude", agent_status: "working", cwd: $c}}' "$K_TMP/state.json" >"$K_TMP/s" && mv "$K_TMP/s" "$K_TMP/state.json"
kwait "an agent that works in the folder" c "6. no agent works in the folder and no other lane uses it"
kstate c
yq -i '.questions += [{"id": 9, "text": "one more thing?", "kind": "human", "answer": null}]' "$K_DIR/c.yaml"
kwait "an open question" c "7. no other question is open and the feedback is collected"
yq -i '.questions = []' "$K_DIR/c.yaml"
yq -i '(.owned[] | select(.kind == "worktree")).path = "'"$K_REPO"'"' "$K_DIR/c.yaml"
kwait "the main checkout" c "8. the folder is a linked worktree, not a main or adopted checkout"
yq -i '(.owned[] | select(.kind == "worktree")).path = "'"$K_TMP/wt-c"'" | (.owned[] | select(.kind == "worktree")).adopted = true' "$K_DIR/c.yaml"
kwait "an adopted checkout" c "8. the folder is a linked worktree, not a main or adopted checkout"
yq -i 'del((.owned[] | select(.kind == "worktree")).adopted)' "$K_DIR/c.yaml"

echo "== afkcleanup: a report lane and a merged-early lane always wait =="
klane rv investigate
kwait "a report lane (investigate)" rv "never for a review or report lane"
klane me
yq -i '.questions += [{"id": 9, "text": "merged early", "kind": "merged-early", "answer": null}]' "$K_DIR/me.yaml"
kwait "a merged-early lane" me "never for a merged-early, blocked, kept or dismissed lane"

echo "== afkcleanup: all nine hold: removed, recorded, never with --force =="
kstate c
: >"$K_TMP/calls.log"
out="$(k cleanup run --afk --repo "$K_REPO" --lane c)"; rc=$?
check_rc "all nine hold: exit 0" 0 "$rc"
check "the lane is closed" "CLOSED c" "$out"
check "the worktree is removed" "removed" "$([ -d "$K_TMP/wt-c" ] && echo kept || echo removed)"
check "the AFK permission is recorded" "close: AFK worktree removal: its nine checks held" "$(yq -r '.history[]' "$K_DIR/closed/c.yaml")"
check_absent "9. herdr worktree remove runs without --force" "--force" "$(grep 'worktree remove' "$K_TMP/calls.log")"
check_absent "the engine never removes a worktree with --force" "worktree remove --force" "$(grep -v '^ *#' "$PLUGIN/scripts/engine.sh")"

echo "== afkcleanup: the skill text names what the script does =="
check "the settings skill names cleanup.sh run --afk" "cleanup.sh\" run --afk" "$(cat "$PLUGIN/skills/settings/SKILL.md")"
check_absent "the settings doc no longer says the checks are missing" "does not check them today" "$(cat "$PLUGIN/docs/settings.md")"

for w in c rv me; do git -C "$K_REPO" worktree remove --force "$K_TMP/wt-$w" >/dev/null 2>&1; done
rm -rf "${K_TMP:?}"
export XDG_STATE_HOME="$K_STATE_OLD"; unset XDG_CONFIG_HOME
unset -f k kstate klane kwait
