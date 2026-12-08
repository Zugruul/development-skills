#!/usr/bin/env bash
# section-bash32.sh -- sourced by run-tests.sh; do not run standalone.
# The commands a user runs first, under the bash that runs the suite (CI's macOS job puts the system
# bash 3.2 first on PATH): none prints a parse error or an unbound variable. bash 3.2 reads a
# $( ... ) only when it runs it, so `bash -n` passes where the command itself stops (lint: the
# bash32-scan.sh check finds the text; this one runs it): lane-types.sh --recommend, a tick with a
# closed lane (closed_unsettled, closed_spaces), engine.sh close, engine.sh facts --refresh.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== bash32: the first commands run whole under bash ${BASH_VERSION%%(*} =="

B3_TMP="$(cd "$(mktemp -d)" && pwd -P)"
B3_REPO="$B3_TMP/repo"
git init -q -b main "$B3_REPO" && git -C "$B3_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
jq -cn '{agents: {o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "idle", state_change_seq: 1, screen: "x"}}}' >"$B3_TMP/state.json"
b3() { local s="$1"; shift; (cd "$B3_REPO" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_PANEL PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" \
    HERDR_STUB_DIR="$B3_TMP" GH_STUB_DIR="$B3_TMP" XDG_STATE_HOME="$B3_TMP/state" XDG_CONFIG_HOME="$B3_TMP/config" \
    HERDR_GRAPH_JSON_CACHE="$B3_TMP/jcache" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/$s.sh" "$@" </dev/null 2>&1); }
# the errors bash prints when it cannot run the text it was given
b3_clean() { # name output
    check_absent "$1: no parse error" "syntax error" "$2"
    check_absent "$1: no unbound variable" "unbound variable" "$2"
    check_absent "$1: no bad substitution" "bad substitution" "$2"
}
b3 session set --key pane --value w1:p1 >/dev/null
b3 session set --key orchestrator --value graph >/dev/null
for l in b3-open b3-shut; do b3 lane new --repo "$B3_REPO" --lane "$l" --pattern solo --idea "x $l" --owner graph --gate true >/dev/null; done

out="$(b3 lane-types --repo "$B3_REPO" --recommend solo)"
b3_clean "lane-types.sh --recommend" "$out"
check "lane-types.sh --recommend: the recommended type is first" "solo" "$(head -1 <<<"$out" | cut -f1)"

out="$(b3 engine close --lane b3-shut --repo "$B3_REPO" --force --yes --text "the bash 3.2 check closes it")"
b3_clean "engine.sh close" "$out"
check "engine.sh close: the lane is closed" "1" "$(ls "$B3_REPO/.git/herdr-graph/closed/b3-shut.yaml" >/dev/null 2>&1 && echo 1)"

out="$(b3 engine tick --repo "$B3_REPO" --no-gh)"
b3_clean "a tick with a closed lane" "$out"
check "a tick with a closed lane: the open lane's line" "b3-open" "$out"

out="$(GRAPH_GH=/nonexistent b3 engine facts --refresh)"
b3_clean "engine.sh facts --refresh" "$out"

rm -rf "${B3_TMP:?}"
