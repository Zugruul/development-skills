#!/usr/bin/env bash
# section-gatesoff.sh -- sourced by run-tests.sh; do not run standalone.
# The gates setting (on by default; session, repository and lane scopes, the narrowest wins): while
# it is off, the engine records each ready gate node as skipped by the setting ("gates off")
# instead of starting it; merge.sh counts that skip as passed and says "(gates off)" in its MERGED
# line and in the decide.sh record; every other merge check stays. Turning it on again reruns no
# past skip. The view says a skipped gate under attention.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

G_TMP="$(mktemp -d)"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q --bare -b main "$G_TMP/origin.git"
git clone -q "$G_TMP/origin.git" "$G_TMP/repo" 2>/dev/null
G_REPO="$G_TMP/repo"
git -C "$G_REPO" commit -q --allow-empty -m init && git -C "$G_REPO" push -q origin main 2>/dev/null
G_DIR="$G_REPO/.git/herdr-graph"
ge() { local s="$1"; shift; (cd "$G_REPO" && unset HERDR_PANE_ID HERDR_GRAPH_IN_TICK && export XDG_CONFIG_HOME="$G_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$G_TMP" GH_STUB_DIR="$G_TMP" NO_COLOR=1 && gh_run "$s" "$@"); }
gl() { if [ -f "$G_DIR/$1.yaml" ]; then yq -r "$2" "$G_DIR/$1.yaml"; else yq -r "$2" "$G_DIR/closed/$1.yaml"; fi; }
glane() { # lane number: a solo lane with a real gate, its change pushed, its PR open
    git -C "$G_REPO" worktree add -q -b "feat/$1" "$G_TMP/wt-$1" main
    echo "$1" >"$G_TMP/wt-$1/$1.txt" && git -C "$G_TMP/wt-$1" add -A && git -C "$G_TMP/wt-$1" commit -qm "feat: $1"
    git -C "$G_TMP/wt-$1" push -q origin "feat/$1" 2>/dev/null
    ge lane new --repo "$G_REPO" --lane "$1" --pattern solo --idea "x $1" --gate "git --version" --branch "feat/$1" >/dev/null 2>&1
    ge lane set --repo "$G_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    jq -cn --arg b "feat/$1" --argjson n "$2" --arg h "$(git -C "$G_TMP/wt-$1" rev-parse HEAD)" \
        '{("https://github.com/o/r/pull/\($n)"): {number: $n, url: "https://github.com/o/r/pull/\($n)", state: "OPEN", isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: $h, baseRefName: "main", reviewDecision: "", mergeable: "MERGEABLE", statusCheckRollup: [], createdAt: "2999-01-01T00:00:00Z"}}' >"$G_TMP/gh.json"
}
printf '{}' >"$G_TMP/state.json"; : >"$G_TMP/gh.log"

echo "== gates: the setting, on by default, three scopes =="
check "on by default" "GATES on (default)" "$(ge session setting gates status)"
check "off for the repository" "GATES off for" "$(ge session setting gates off --repo "$G_REPO")"
check "status names the repository scope" "GATES off (repository)" "$(ge session setting gates status --repo "$G_REPO")"
check "a lane can turn it on again" "GATES on for lane gon" "$(ge session setting gates on --repo "$G_REPO" --lane gon)"
check "the lane scope wins" "GATES on (lane)" "$(ge session setting gates status --repo "$G_REPO" --lane gon)"
check "resume.sh SETTINGS lists it" "GATES off" "$(ge resume --settings 2>/dev/null; ge session setting gates status --repo "$G_REPO")"
check "resume.sh SETTINGS has a gates line" "GATES" "$(ge resume --settings 2>&1)"
# shellcheck disable=SC2016  # the backticks are the table's own
check "the settings skill's table has a gates row" '| `gates` |' "$(cat "$PLUGIN/skills/settings/SKILL.md")"
out="$(ge lane new --repo "$G_REPO" --lane gbad --pattern solo --idea x --gate true --branch feat/gbad 2>&1; ge lane node --repo "$G_REPO" --lane gbad --node tests --status skipped --by setting 2>&1)"
check "a skip by the setting keeps its reason" "a skip by setting keeps the reason" "$out"

echo "== gates off: the engine skips a ready gate; merge.sh merges and says (gates off) =="
glane goff 51
(cd "$G_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" node --repo "$G_REPO" --lane goff --node impl --status "done" --result pass --ref https://github.com/o/r/pull/51 >/dev/null 2>&1)
out="$(ge engine tick --repo "$G_REPO" --lane goff 2>&1)"
check "the tick says the gate is skipped" "DID goff gate tests skipped (gates off)" "$out"
check "the gate node is skipped" "skipped" "$(gl goff .nodes.tests.status)"
check "by the setting" "setting" "$(gl goff .nodes.tests.by)"
check "with its reason" "gates off" "$(gl goff .nodes.tests.words)"
check_absent "no gate tab is opened" "gate tests started" "$out"
check "the view says it" "tests: gate skipped (gates off)" "$(jq -r '.[] | select(.lane == "goff") | .attention[]' "$G_DIR/view.json")"
ge session automerge on >/dev/null
out="$(ge merge run --repo "$G_REPO" --lane goff 2>&1)"
ge session automerge off >/dev/null
check "merge.sh merges" "MERGED goff https://github.com/o/r/pull/51" "$out"
check "and says (gates off)" "(gates off)" "$out"
check "the merge went through gh" "pr merge https://github.com/o/r/pull/51 --squash" "$(cat "$G_TMP/gh.log")"
check "the decide.sh record says (gates off)" "gates off" "$(ge decide list 2>&1 | grep 'merged https://github.com/o/r/pull/51')"

echo "== gates off: a gate skipped by the setting satisfies the needs of the review after it =="
ge lane new --repo "$G_REPO" --lane grev --pattern pair --idea "x grev" --gate "git --version" --branch feat/grev >/dev/null 2>&1
(cd "$G_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" node --repo "$G_REPO" --lane grev --node impl --status "done" --result pass >/dev/null 2>&1)
out="$(ge engine tick --repo "$G_REPO" --lane grev 2>&1)"
check "the tick skips the gate (gates off)" "DID grev gate tests skipped (gates off)" "$out"
out="$(ge ready --repo "$G_REPO" --lane grev 2>&1)"
check "the review is ready" "READY review agent reviewer" "$out"
check_absent "the review is not skipped" "SKIP review" "$out"
out="$(ge engine start --repo "$G_REPO" --lane grev --node review 2>&1)"
check_absent "engine.sh start does not refuse the review" "NOT STARTED" "$out"
ge lane new --repo "$G_REPO" --lane gusr --pattern pair --idea "x gusr" --gate true --branch feat/gusr >/dev/null 2>&1
ge lane node --repo "$G_REPO" --lane gusr --node impl --status "done" --result pass >/dev/null 2>&1
ge lane node --repo "$G_REPO" --lane gusr --node tests --status skipped --by user --text "not now" >/dev/null 2>&1
check "another skip keeps the rule: engine.sh start refuses" "NOT STARTED: gusr review needs tests (skipped)" "$(ge engine start --repo "$G_REPO" --lane gusr --node review 2>&1)"
check "another skip keeps the rule: the review is skipped" "SKIP review" "$(ge ready --repo "$G_REPO" --lane gusr 2>&1)"

echo "== gates off: every other merge check stays =="
glane gdirty 52
ge lane node --repo "$G_REPO" --lane gdirty --node impl --status "done" --result pass --ref https://github.com/o/r/pull/52 >/dev/null 2>&1
ge engine tick --repo "$G_REPO" >/dev/null 2>&1
echo dirty >"$G_TMP/wt-gdirty/dirty.txt"
ge session automerge on >/dev/null
out="$(ge merge check --repo "$G_REPO" --lane gdirty 2>&1)"
ge session automerge off >/dev/null
check "a dirty checkout still blocks the merge" "uncommitted changes" "$out"
rm -f "$G_TMP/wt-gdirty/dirty.txt"

echo "== gates on again: no past skip runs again; a lane scope on starts its gate =="
ge session setting gates on --repo "$G_REPO" >/dev/null
ge engine tick --repo "$G_REPO" >/dev/null 2>&1
check "the past skip stays" "skipped" "$(gl gdirty .nodes.tests.status)"
ge session setting gates off --repo "$G_REPO" >/dev/null
glane gon 53
ge lane node --repo "$G_REPO" --lane gon --node impl --status "done" --result pass --ref https://github.com/o/r/pull/53 >/dev/null 2>&1
out="$(ge engine tick --repo "$G_REPO" 2>&1)"
check_absent "the lane with gates on is not skipped" "DID gon gate tests skipped" "$out"
check "its gate waits to start (no workspace to open a tab in)" "DO gon gate tests" "$out"
ge session setting gates clear --repo "$G_REPO" >/dev/null
ge session setting gates clear --repo "$G_REPO" --lane gon >/dev/null

for w in "$G_TMP"/wt-*; do git -C "$G_REPO" worktree remove --force "$w" 2>/dev/null; done
rm -rf "${G_TMP:?}"
unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
unset -f ge gl glane
