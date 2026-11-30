#!/usr/bin/env bash
# section-table.sh -- sourced by run-tests.sh; do not run standalone.
# The transition table is plan table D, enforced where the state is written (lane.sh transition):
# only the engine moves a lane by facts; done -> closed only through engine.sh close (the file in
# closed/); closed -> a state only through a restore (lane.sh restore, its marker); no other move.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TB_TMP="$(mktemp -d)"
TB_REPO="$TB_TMP/repo"
git init -q -b main "$TB_REPO" && git -C "$TB_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
TB_DIR="$TB_REPO/.git/herdr-graph"
tb() { local s="$1"; shift; (cd "$TB_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$TB_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$TB_TMP" GH_STUB_DIR="$TB_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
# as the engine calls it: with HERDR_GRAPH_IN_TICK=1
tbe() { local s="$1"; shift; (cd "$TB_REPO" && env -u HERDR_PANE_ID HERDR_GRAPH_IN_TICK=1 XDG_CONFIG_HOME="$TB_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$TB_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
tbl() { yq -r "$2" "$TB_DIR/$1.yaml"; }
printf '{}' >"$TB_TMP/state.json"
tbmove() { # name lane to expected-rc [engine]
    local out rc
    if [ "${5:-}" = engine ]; then out="$(tbe lane transition --repo "$TB_REPO" --lane "$2" --to "$3" --reason test 2>&1)"; rc=$?
    else out="$(tb lane transition --repo "$TB_REPO" --lane "$2" --to "$3" --reason test 2>&1)"; rc=$?; fi
    check_rc "$1" "$4" "$rc"
    [ "$4" -eq 0 ] || check "$1: says why" "BAD MOVE" "$out"
}

echo "== table: fact-based moves only inside the engine =="
tb lane new --repo "$TB_REPO" --lane w --pattern solo --idea x --gate true --branch feat/w >/dev/null
tbmove "a direct working -> landable is refused" w landable 6
check "the state stays" "working" "$(tbl w .state)"
tbmove "the engine's working -> landable is in the table" w landable 0 engine

echo "== table: only the moves of table D =="
tb lane new --repo "$TB_REPO" --lane p --pattern preview --idea x --gate true >/dev/null
check "a plan lane is planning" "planning" "$(tbl p .state)"
tbmove "planning -> landable is not in the table" p landable 6 engine
tbmove "planning -> reviewing is not in the table" p reviewing 6 engine
tbmove "landable -> reviewing is not in the table" w reviewing 6 engine
tbmove "landable -> planning is not in the table" w planning 6 engine
tbmove "landable -> closed is not in the table" w closed 6 engine

echo "== table: done -> closed only through engine.sh close =="
tb lane new --repo "$TB_REPO" --lane d --pattern investigate --idea x >/dev/null
tb lane node --repo "$TB_REPO" --lane d --node investigate --status "done" --result pass --ref report.md >/dev/null 2>&1
check "a finished report lane is done" "done" "$(tbl d .state)"
tbmove "a direct done -> closed is refused, also as the engine" d closed 6 engine
check "the lane file stays open" "1" "$([ -f "$TB_DIR/d.yaml" ] && echo 1 || echo 0)"
tbmove "done -> working (the old reopen) is not in the table" d working 6 engine
tbmove "done -> merged is not in the table" d merged 6 engine

echo "== table: closed -> a state only through a restore =="
tb lane new --repo "$TB_REPO" --lane c --pattern solo --idea x --gate true --branch feat/c >/dev/null
yq -i '.state = "closed"' "$TB_DIR/c.yaml"
tbmove "closed -> working without a restore is refused" c working 6 engine
tbmove "closed -> done without a restore is refused" c "done" 6 engine
tb engine tick --repo "$TB_REPO" --no-gh >/dev/null 2>&1
check "the engine does not reopen it either" "closed" "$(tbl c .state)"
yq -i '.restored = "open"' "$TB_DIR/c.yaml"
tbmove "a restore to open does not reach done" c "done" 6 engine
tbmove "a restore to open reaches the state of the facts" c working 0 engine
tb engine close --repo "$TB_REPO" --lane d --yes >/dev/null 2>&1
check "engine.sh close closes a done lane" "closed" "$(yq -r .state "$TB_DIR/closed/d.yaml")"
tb lane restore --repo "$TB_REPO" --lane d >/dev/null
tb engine tick --repo "$TB_REPO" --no-gh >/dev/null 2>&1
check "lane.sh restore brings it back to done" "done" "$(tbl d .state)"
check "paused by the user" "restored by the user" "$(tbl d .paused.text)"

rm -rf "$TB_TMP"
unset -f tb tbe tbl tbmove
