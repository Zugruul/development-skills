#!/usr/bin/env bash
# section-e2e-code.sh -- sourced by run-tests.sh; do not run standalone.
# End to end, happy path, through the real engine tick (tests/_e2e.sh): solo, fast and hotfix lanes
# from lane.sh new to CLOSED with auto-merge, auto-done and auto-close on. Each agent's RESULT line
# is recorded by the engine itself, the gate runs in its tab and records itself, the PR facts make
# the lane landable, merge.sh merges, auto-done and auto-close settle it. A hotfix lane merges with
# no gate and asserts after the merge.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_e2e.sh
. "$HERE/_e2e.sh"
e2e_init
e2e session automerge on >/dev/null; e2e session autodone on >/dev/null; e2e session autoclose on >/dev/null

echo "== e2e code: solo =="
e2e_lane c-solo solo >/dev/null
check "solo: the engine starts the implementer at once" "STARTED c-solo impl" "$(e2e_tick c-solo)"
t="$(e2e_drive c-solo)"
check "solo: impl, then the gate, landable, merged, closed" "step 1: impl ends pass" "$t"
e2e_happy c-solo "$t" squash
check "solo: the tab of its gate was released" "released" "$(e2e_l c-solo '[.owned[] | select(.kind == "tab")][0].status')"

echo "== e2e code: fast (the pr node is recorded by the engine) =="
e2e_lane c-fast fast >/dev/null
e2e_tick c-fast >/dev/null
t="$(e2e_drive c-fast)"
check "fast: the pr node is recorded with the PR url" "https://github.com/o/r/pull/" "$(e2e_l c-fast .nodes.pr.ref)"
e2e_happy c-fast "$t" squash

echo "== e2e code: hotfix (no gate; assert after the merge) =="
e2e_lane c-hot hotfix >/dev/null
e2e_tick c-hot >/dev/null
t="$(e2e_drive c-hot)"
check "hotfix: the assert waits for the merge" "WAIT c-hot after the merge: assert first" "$t"
check "hotfix: the assert runs after the merge, then the lane closes" "assert ends pass" "$t"
e2e_happy c-hot "$t" squash
check_absent "hotfix: no gate tab" "gate" "$(e2e_l c-hot '[.owned[] | select(.kind == "tab") | .name // ""] | join(" ")')"

e2e_done
unset t
