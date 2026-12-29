#!/usr/bin/env bash
# section-tldr.sh -- sourced by run-tests.sh; do not run standalone.
# Questions are TL;DR first: a recorded question's first line is the question and the lines after
# it are its detail. The panel and the bar show the first
# line of a recorded question, while the lane file keeps the whole text.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TL_TMP="$(mktemp -d)"
TL_REPO="$TL_TMP/repo"
git init -q -b main "$TL_REPO" && git -C "$TL_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
TL_DIR="$TL_REPO/.git/herdr-graph"
tl() { local s="$1"; shift; (cd "$TL_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$TL_TMP/config" PATH="$FIX/stub-herdr:$PATH" GRAPH_GH=/nonexistent HERDR_STUB_DIR="$TL_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
tll() { yq -r "$2" "$TL_DIR/$1.yaml"; }
printf '{}' >"$TL_TMP/state.json"

echo "== tldr: a recorded question's first line is the question, the rest its detail =="
tl lane new --repo "$TL_REPO" --lane q --pattern solo --idea x --gate true --branch feat/q >/dev/null
tl lane ask --person access --repo "$TL_REPO" --lane q --node impl --kind agent --text "$(printf 'q / impl: link the config repo, which holds secrets?\nThe agent asks: "May I link it?" DETAILLINE')" >/dev/null
st="$(tl status --text 2>/dev/null)"
check "status shows the first line" "? q / impl: link the config repo, which holds secrets?" "$st"
check_absent "and not the detail" "DETAILLINE" "$st"
check "the lane file keeps the whole text" "DETAILLINE" "$(tll q '.questions[0].text')"
check "the history keeps the first line" "question from impl: q / impl: link the config repo, which holds secrets?" "$(tll q '.history | join("\n")')"
check_absent "and not the detail" "DETAILLINE" "$(tll q '.history | join("\n")')"

echo "== tldr: a recorded question without text does not break the view =="
yq -i '.questions += [{"id": 99, "kind": "agent", "node": "impl"}]' "$TL_DIR/q.yaml"
st="$(tl status --text 2>/dev/null)"
check "status still shows the other question" "? q / impl: link the config repo, which holds secrets?" "$st"

[ -n "$TL_TMP" ] && [ -d "$TL_TMP" ] && rm -rf "$TL_TMP"
unset -f tl tll
