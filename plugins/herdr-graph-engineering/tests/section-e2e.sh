#!/usr/bin/env bash
# section-e2e.sh -- sourced by run-tests.sh; do not run standalone.
# End to end per pattern (plan K.1): each lane runs through the engine with auto-merge, auto-done and
# auto-close on, from its nodes to CLOSED, with every resource it created released and its branch
# kept: solo, fast, pair, improve, preview (one changes round back to the plan), atomic (a rebase
# merge); investigate and plan (report, recorded done, they wait for the user's close); review (under AFK with auto-merge
# it never posts: a second opinion decides). The draft and ready definitions and landable-forever
# with auto-merge off are in section-definition*, section-owned and section-land.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

X_TMP="$(mktemp -d)"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q --bare -b main "$X_TMP/origin.git"
git clone -q "$X_TMP/origin.git" "$X_TMP/repo" 2>/dev/null
X_REPO="$X_TMP/repo"
git -C "$X_REPO" commit -q --allow-empty -m init && git -C "$X_REPO" push -q origin main 2>/dev/null
X_DIR="$X_REPO/.git/herdr-graph"
xe() { local s="$1"; shift; (cd "$X_REPO" && unset HERDR_PANE_ID HERDR_GRAPH_IN_TICK && export XDG_CONFIG_HOME="$X_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$X_TMP" GH_STUB_DIR="$X_TMP" NO_COLOR=1 && gh_run "$s" "$@"); }
xl() { if [ -f "$X_DIR/$1.yaml" ]; then yq -r "$2" "$X_DIR/$1.yaml"; else yq -r "$2" "$X_DIR/closed/$1.yaml"; fi; }
xe session automerge on >/dev/null; xe session autodone on >/dev/null; xe session autoclose on >/dev/null
printf '{"allow_rebase_merge": true}' | jq '{"repos/o/r": .}' >"$X_TMP/gh-api.json"
xpr() { # lane number: the lane's own open PR at its branch head
    jq -cn --arg b "feat/$1" --argjson n "$2" --arg h "$(git -C "$X_TMP/wt-$1" rev-parse HEAD)" \
        '{("https://github.com/o/r/pull/\($n)"): {number: $n, url: "https://github.com/o/r/pull/\($n)", state: "OPEN", isDraft: true, isCrossRepository: false, headRefName: $b, headRefOid: $h, baseRefName: "main", reviewDecision: "", mergeable: "MERGEABLE", statusCheckRollup: [], createdAt: "2999-01-01T00:00:00Z"}}' >"$X_TMP/gh.json"
    jq --arg k "repos/o/r/pulls/$2" '.[$k] = {rebaseable: true}' "$X_TMP/gh-api.json" >"$X_TMP/gh-api.new" && mv "$X_TMP/gh-api.new" "$X_TMP/gh-api.json"
}
xdone() { # lane node [result]
    local ref=(--ref "report-$2.md")
    [ "$(xl "$1" ".graph[\"$2\"] | has(\"pr\")")" != true ] || ref=(--ref "$(xl "$1" .pr)")
    [ ! -f "$X_DIR/$1.yaml" ] || fixture_posted "$X_DIR/$1.yaml" "$2"
    xe lane node --repo "$X_REPO" --lane "$1" --node "$2" --status "done" --result "${3:-pass}" ${ref[@]+"${ref[@]}"} >/dev/null 2>&1
}
xrun() { # lane: tick until closed (at most 8), print the states it moved through, from its history
    # (one tick may pass more than one state: landable, then merged by auto-merge in the same tick)
    for _ in 1 2 3 4 5 6 7 8; do
        xe engine tick --repo "$X_REPO" >/dev/null 2>&1
        [ "$(xl "$1" .state)" != closed ] || break
    done
    xl "$1" '.history[]' | sed -n 's/.* state [a-z]* -> \([a-z]*\):.*/\1/p' | tr '\n' ' '
}
xlane() { # lane pattern number [lane.sh new args]: a code lane, its change pushed, its PR open, a tab it created
    local l="$1" p="$2" n="$3"
    shift 3
    xe lane new --repo "$X_REPO" --lane "$l" --pattern "$p" --idea "x $l" --gate true --branch "feat/$l" "$@" >/dev/null
    git -C "$X_REPO" worktree add -q -b "feat/$l" "$X_TMP/wt-$l" main
    echo "$l" >"$X_TMP/wt-$l/$l.txt" && git -C "$X_TMP/wt-$l" add -A && git -C "$X_TMP/wt-$l" commit -qm "feat: $l"
    git -C "$X_TMP/wt-$l" push -q origin "feat/$l" 2>/dev/null
    xe lane set --repo "$X_REPO" --lane "$l" --key pr --value "https://github.com/o/r/pull/$n" >/dev/null
    (cd "$X_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$X_REPO" --lane "$l" --kind tab --id "t-$l" --workspace w1 >/dev/null)
    jq --arg t "t-$l" '.tabs[$t] = {tab_id: $t, workspace_id: "w1"}' "$X_TMP/state.json" >"$X_TMP/state.new" && mv "$X_TMP/state.new" "$X_TMP/state.json"
    xpr "$l" "$n"
}
xcheck() { # lane method seen
    check "$1: landable, merged, done, closed" "landable" "$3"
    check "$1: it reached closed" "closed" "$(xl "$1" .state)"
    check "$1: merged through merge.sh ($2)" "pr merge https://github.com/o/r/pull/$(xl "$1" '.pr | split("/") | .[-1]') --$2" "$(cat "$X_TMP/gh.log")"
    check "$1: the tab it created is released" "released" "$(xl "$1" '.owned[] | select(.kind == "tab") | .status')"
    check "$1: its branch is kept" "feat/$1" "$(git -C "$X_REPO" branch --list "feat/$1" | tr -d ' *+')"
}
printf '{}' >"$X_TMP/state.json"; : >"$X_TMP/gh.log"

echo "== e2e: code patterns to CLOSED (K.1) =="
n=10
for p in solo fast pair improve; do
    n=$((n + 1)); : >"$X_TMP/gh.log"
    xlane "e-$p" "$p" "$n"
    for node in $(xl "e-$p" '.graph | keys | .[]'); do xdone "e-$p" "$node"; done
    xcheck "e-$p" squash "$(xrun "e-$p")"
done

echo "== e2e: preview, one changes round back to the plan =="
: >"$X_TMP/gh.log"
xlane e-pv preview 20
xdone e-pv plan; xdone e-pv review changes
check "preview: changes go back to the plan" "RETRY e-pv plan 1" "$(xe lane retry --repo "$X_REPO" --lane e-pv --node review 2>&1)"
check "preview: in planning" "planning" "$(xe engine tick --repo "$X_REPO" >/dev/null 2>&1; xl e-pv .state)"
for node in plan review approve impl impl-review impl-review-post tests; do xdone e-pv "$node"; done
xcheck e-pv squash "$(xrun e-pv)"

echo "== e2e: atomic, a rebase merge =="
: >"$X_TMP/gh.log"
xlane e-at atomic 21 --input "quick=true" --input base=main --input remote=origin
for node in $(xl e-at '.graph | keys | .[]'); do xdone e-at "$node"; done
xcheck e-at rebase "$(xrun e-at)"

echo "== e2e: investigate and plan: report, done, the user closes them =="
for p in investigate plan; do
    xe lane new --repo "$X_REPO" --lane "e-$p" --pattern "$p" --idea x >/dev/null
    for node in $(xl "e-$p" '.graph | keys | .[]'); do xdone "e-$p" "$node"; done
    xrun "e-$p" >/dev/null
    # a report-only lane with no pull request (investigate, plan) never closes by itself (#751)
    check "$p: done, stays done under auto-close" "done" "$(xl "e-$p" .state)"
done

echo "== e2e: review under AFK with auto-merge never posts =="
xe session afk on >/dev/null 2>&1
xe lane new --repo "$X_REPO" --lane e-rv --pattern review --idea x --input pr=https://github.com/o/r/pull/99 >/dev/null
xdone e-rv review
out="$(xe engine tick --repo "$X_REPO" 2>&1)"
check "review: under AFK the post waits for the user" "DO e-rv around approve" "$out"
check_absent "review: nobody is asked now" "DO e-rv ask" "$out"
check_eq "review: one item under NEEDS YOU, with its reason" "final" "$(xl e-rv '[.questions[] | select(.answer == null) | .person] | join(" ")')"
check "review: the post node does not run" "waiting" "$(xl e-rv .nodes.post.status)"
xe session afk off >/dev/null 2>&1

for w in "$X_TMP"/wt-*; do git -C "$X_REPO" worktree remove --force "$w" 2>/dev/null; done
rm -rf "$X_TMP"
unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
unset -f xe xl xpr xdone xrun xlane xcheck
