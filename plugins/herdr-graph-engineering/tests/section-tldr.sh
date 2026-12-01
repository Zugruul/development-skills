#!/usr/bin/env bash
# section-tldr.sh -- sourced by run-tests.sh; do not run standalone.
# Questions are TL;DR first: a recorded question's first line is the question and the lines after
# it are its detail. The close question counts the resources it releases on its first line, names
# lost build output there, and lists each entry after it; status and the panel show only the first
# line of a recorded question, while the lane file keeps the whole text.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TL_TMP="$(mktemp -d)"
TL_REPO="$TL_TMP/repo"
git init -q -b main "$TL_REPO" && git -C "$TL_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
TL_DIR="$TL_REPO/.git/herdr-graph"
tl() { local s="$1"; shift; (cd "$TL_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$TL_TMP/config" PATH="$FIX/stub-herdr:$PATH" GRAPH_GH=/nonexistent HERDR_STUB_DIR="$TL_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
tll() { yq -r "$2" "$TL_DIR/$1.yaml"; }
printf '{}' >"$TL_TMP/state.json"

echo "== tldr: the close question is TL;DR first, the resources are its detail =="
git -C "$TL_REPO" worktree add -q "$TL_TMP/wt" -b feat/own
printf 'build/\n' >>"$TL_REPO/.git/info/exclude"
mkdir -p "$TL_TMP/wt/build" && : >"$TL_TMP/wt/build/out.o"
tl lane new --repo "$TL_REPO" --lane own --pattern solo --idea x --gate true --branch feat/own >/dev/null
# the nodes are done before the lane owns a workspace, so no tick starts one
for nd in impl tests; do tl lane node --repo "$TL_REPO" --lane own --node "$nd" --status "done" --result pass >/dev/null 2>&1; done
tl lane own --repo "$TL_REPO" --lane own --kind worktree --workspace w-own --path "$TL_TMP/wt" >/dev/null
tl lane own --repo "$TL_REPO" --lane own --kind tab --id t-impl --workspace w-own >/dev/null
tl lane own --repo "$TL_REPO" --lane own --kind tab --id t-tests --workspace w-own >/dev/null
tl lane own --repo "$TL_REPO" --lane own --kind agent --id claude-own-impl --pane w-own:p2 >/dev/null
lane_done "$TL_DIR/own.yaml"
tl engine tick --repo "$TL_REPO" --no-gh >/dev/null 2>&1
cq="$(tll own '[.questions[] | select(.kind == "close") | .text] | join("")')"
check "the first line counts every resource it owns, by kind" "Close lane own? All 4 resources it owns are released (workspace and worktree, 2 tabs, 1 agent); the branch stays. Its build output is deleted." "$(head -1 <<<"$cq")"
check "the detail lists each entry" "- tab t-tests" "$cq"
check "the agent too" "- agent claude-own-impl" "$cq"
check "and the worktree with its path" "- worktree w-own: $TL_TMP/wt" "$cq"
check "and the kept branch" "- branch feat/own: kept" "$cq"
check "and the build output it deletes" "- build output: build/" "$cq"
check_absent "no command for the user in the question" "engine.sh close --yes" "$cq"

echo "== tldr: a lane with no build output and one tab =="
tl lane new --repo "$TL_REPO" --lane one --pattern solo --idea x --gate true --branch feat/one >/dev/null
tl lane own --repo "$TL_REPO" --lane one --kind tab --id t-one --workspace w-one >/dev/null
lane_done "$TL_DIR/one.yaml"
tl engine tick --repo "$TL_REPO" --no-gh >/dev/null 2>&1
cq="$(tll one '[.questions[] | select(.kind == "close") | .text] | join("")')"
check "one resource" "Close lane one? Its 1 resource is released (1 tab); the branch stays." "$(head -1 <<<"$cq")"
check_absent "no build output, no loss named" "build output" "$cq"

echo "== tldr: a recorded question's first line is the question, the rest its detail =="
tl lane new --repo "$TL_REPO" --lane q --pattern solo --idea x --gate true --branch feat/q >/dev/null
tl lane ask --repo "$TL_REPO" --lane q --node impl --kind agent --text "$(printf 'q / impl: link the config repo, which holds secrets?\nThe agent asks: "May I link it?" DETAILLINE')" >/dev/null
st="$(tl status --text 2>/dev/null)"
check "status shows the first line" "? q / impl: link the config repo, which holds secrets?" "$st"
check_absent "and not the detail" "DETAILLINE" "$st"
pf="$(tl panel --frame --width 200 2>/dev/null)"
check "the panel shows the first line" "link the config repo" "$pf"
check_absent "and not the detail" "DETAILLINE" "$pf"
check "the lane file keeps the whole text" "DETAILLINE" "$(tll q '.questions[0].text')"
check "the history keeps the first line" "question from impl: q / impl: link the config repo, which holds secrets?" "$(tll q '.history | join("\n")')"
check_absent "and not the detail" "DETAILLINE" "$(tll q '.history | join("\n")')"

echo "== tldr: a recorded question without text does not break the view =="
yq -i '.questions += [{"id": 99, "kind": "agent", "node": "impl"}]' "$TL_DIR/q.yaml"
st="$(tl status --text 2>/dev/null)"
check "status still shows the other question" "? q / impl: link the config repo, which holds secrets?" "$st"
check "the panel still shows the other question" "link the config repo" "$(tl panel --frame --width 200 2>/dev/null)"

[ -n "$TL_TMP" ] && [ -d "$TL_TMP" ] && rm -rf "$TL_TMP"
unset -f tl tll
