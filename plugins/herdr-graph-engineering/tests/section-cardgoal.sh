#!/usr/bin/env bash
# shellcheck disable=SC2154  # PLUGIN, FIX, check, check_eq come from run-tests.sh
# The lane card's goal line (monitor items 10 and 13): a MERGED lane shows no goal of a node the merge
# stopped, and a follow-up recorded with lane.sh note --node N --goal G replaces the node's open goal,
# so the brief it names and the panel's goal line follow the new scope.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

C_TMP="$(mktemp -d)"
C_REPO="$C_TMP/repo"
git init -q -b main "$C_REPO" && git -C "$C_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
C_DIR="$C_REPO/.git/herdr-graph"
echo '{}' >"$C_TMP/state.json"
cg() { local s="$1"; shift; (cd "$C_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK && export PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$C_TMP" NO_COLOR=1 && bash "$PLUGIN/scripts/$s.sh" "$@"); }
cnew() { cg lane new --repo "$C_REPO" --lane "$1" --pattern solo --idea x --gate true >/dev/null 2>&1; cg engine pause --repo "$C_REPO" --lane "$1" --text "test fixture" >/dev/null 2>&1; }
cview() { jq -c --arg l "$1" ".[] | select(.lane == \$l) | $2" "$C_DIR/view.json"; }

echo "== cardgoal: a follow-up note with --goal replaces the running node's goal (item 13) =="
cnew fu
cg lane node --repo "$C_REPO" --lane fu --node impl --status running --goal "watch three lanes" >/dev/null 2>&1
printf 'watch six lanes\n' >"$C_TMP/followup.md"
cg lane note --repo "$C_REPO" --lane fu --node impl --text "follow-up: six lanes" --ref "$C_TMP/followup.md" --goal "watch six lanes" >/dev/null 2>&1
check_eq "the open goal is the follow-up's" "watch six lanes|follow-up|$C_TMP/followup.md" \
    "$(yq -r '[.goals[] | select(.node == "impl" and .ended == null)][0] | "\(.text)|\(.why)|\(.brief)"' "$C_DIR/fu.yaml")"
check_eq "the old goal is closed as replaced" "replaced" "$(yq -r '[.goals[] | select(.text == "watch three lanes")][0].result' "$C_DIR/fu.yaml")"
check_eq "the note is kept" "follow-up: six lanes" "$(yq -r '.notes[-1].text' "$C_DIR/fu.yaml")"
cg engine tick --repo "$C_REPO" >/dev/null 2>&1
check_eq "the panel's goal line follows" '"watch six lanes"' "$(cview fu '.goal.text')"
# the same goal text with a new brief: the open goal keeps its text and takes the new brief
printf 'six lanes, new detail\n' >"$C_TMP/followup2.md"
cg lane note --repo "$C_REPO" --lane fu --node impl --text "follow-up: more detail" --ref "$C_TMP/followup2.md" --goal "watch six lanes" >/dev/null 2>&1
check_eq "the same goal, a new brief: the open goal takes the brief" "watch six lanes|$C_TMP/followup2.md" \
    "$(yq -r '[.goals[] | select(.node == "impl" and .ended == null)][0] | "\(.text)|\(.brief)"' "$C_DIR/fu.yaml")"
check_eq "the same goal: still one open goal, no new one" "1" "$(yq -r '[.goals[] | select(.node == "impl" and .ended == null)] | length' "$C_DIR/fu.yaml")"
# the same goal with no --ref keeps the brief it has
cg lane note --repo "$C_REPO" --lane fu --node impl --text "ping" --goal "watch six lanes" >/dev/null 2>&1
check_eq "the same goal, no --ref: the brief stays" "$C_TMP/followup2.md" "$(yq -r '[.goals[] | select(.node == "impl" and .ended == null)][0].brief' "$C_DIR/fu.yaml")"
out="$(cg lane note --repo "$C_REPO" --lane fu --node tests --text x --goal y 2>&1)"; rc=$?
check_eq "a node that does not run: refused" "6" "$rc"
check "the refusal says how to start it" "lane.sh node" "$out"
out="$(cg lane note --repo "$C_REPO" --lane fu --text x --goal y 2>&1)"; rc=$?
check_eq "--goal without --node: refused" "2" "$rc"

echo "== cardgoal: a MERGED lane keeps no goal of a stopped node (item 10) =="
cnew mg
cg lane node --repo "$C_REPO" --lane mg --node impl --status "done" --result pass >/dev/null 2>&1
cg lane node --repo "$C_REPO" --lane mg --node tests --status running >/dev/null 2>&1
cg lane node --repo "$C_REPO" --lane mg --node tests --status waiting >/dev/null 2>&1
cg engine tick --repo "$C_REPO" >/dev/null 2>&1
check_eq "before the merge: the stopped gate is the last goal" '"last tests"' "$(cview mg '.goal | "\(.state) \(.node)"')"
yq -i '.state = "merged"' "$C_DIR/mg.yaml"
cg engine tick --repo "$C_REPO" >/dev/null 2>&1
check_eq "the lane is MERGED" '"merged"' "$(cview mg '.section')"
check_eq "MERGED: no goal line of the stopped node" "null" "$(cview mg '.goal')"

rm -rf "${C_TMP:?}"
