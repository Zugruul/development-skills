#!/usr/bin/env bash
# section-ticksweeprun.sh -- sourced by run-tests.sh; do not run standalone.
# Whole ticks over the files of closed lanes (section-ticksweep.sh has the sweep alone): a change of
# an open lane's claim, gate or merge file runs the lanes at the next tick, a change of a closed
# lane's does not, and the skip entries (.tick-skip) of closed lanes are removed.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SW_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SW_REPO="$SW_TMP/repo"
git init -q -b main "$SW_REPO" && git -C "$SW_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '{}' >"$SW_TMP/state.json"
swp() { local s="$1"; shift; (cd "$SW_TMP" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$SW_TMP" GH_STUB_DIR="$SW_TMP" \
    HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
swtick() { swp engine tick --repo "$SW_REPO" --no-gh >/dev/null 2>&1; }
# swskip: how the last tick treated its lanes: "skipped" (all of them) or "ran"
swskip() { tail -n 1 "$SW_DIR/ticktime.jsonl" | jq -r 'if (.lanes | length) == 2 and all(.lanes[]; .skip) then "skipped" else "ran" end'; }
SW_DIR="$SW_REPO/.git/herdr-graph"
swp session set --key orchestrator --value graph >/dev/null
for l in op1 op2; do HERDR_GRAPH_IN_TICK=1 PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$SW_TMP" bash "$PLUGIN/scripts/lane.sh" new --repo "$SW_REPO" --lane "$l" --pattern solo --idea x --owner graph --gate true >/dev/null 2>&1; done
mkdir -p "$SW_DIR/merge" "$SW_DIR/claims/op1" "$SW_DIR/gates/op1" "$SW_DIR/claims/old1" "$SW_DIR/gates/old1"

echo "== ticksweeprun: a change of an open lane runs the lanes at the next tick =="
swtick
swtick
swtick
check_eq "unchanged lanes are skipped" "skipped" "$(swskip)"
for f in claims/op1/impl.json gates/op1/tests.json merge/op1.json; do
    sleep 0.1; printf '{"x":1}' >"$SW_DIR/$f"
    swtick
    check_eq "a write of $f: the next tick runs the lanes" "ran" "$(swskip)"
done

echo "== ticksweeprun: a change of a closed lane does not, and its skip entries are removed =="
sleep 0.1
for f in claims/old1/impl.json gates/old1/tests.json merge/old1.json; do printf '{"x":1}' >"$SW_DIR/$f"; done
for f in old1.tick old1.pr old1.prune old.dot.tick; do printf 'k\n1\n' >"$SW_DIR/.tick-skip/$f"; done
swtick
check_eq "writes of a closed lane's files: the next tick skips the lanes" "skipped" "$(swskip)"
check_eq "only the open lanes' skip entries and the stamps stay" "op1 op2 stamp" \
    "$(for f in "$SW_DIR"/.tick-skip/*; do f="${f##*/}"; echo "${f%%.*}"; done | sort -u | tr '\n' ' ' | sed 's/ $//')"

rm -rf "${SW_TMP:?}"
unset -f swp swtick swskip
