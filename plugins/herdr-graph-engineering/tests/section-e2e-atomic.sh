#!/usr/bin/env bash
# section-e2e-atomic.sh -- sourced by run-tests.sh; do not run standalone.
# End to end, happy path, through the real engine tick (tests/_e2e.sh): an atomic lane, its pr nodes
# done by the orchestrator (references/running.md), its commits gate and tests gate, its review
# round with the post step, a rebase merge, closed under auto-merge, auto-done and auto-close.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_e2e.sh
. "$HERE/_e2e.sh"
e2e_init
e2e session automerge on >/dev/null; e2e session autodone on >/dev/null; e2e session autoclose on >/dev/null

echo "== e2e atomic: the orchestrator's pr nodes, a rebase merge =="
e2e_lane a-at atomic --input quick=true --input base=main --input remote=origin >/dev/null
out="$(e2e_tick a-at)"
# KNOWN FAILURE (engine): a ready pr node of an atomic lane is the orchestrator's step
# (references/running.md), but the tick says nothing about it: no DO line and no attention line,
# so the lane waits with nothing running and nothing asked until the orchestrator looks by itself.
check "atomic: the tick says what the ready pr node needs" "DO a-at pr open" "$out"
t="$(e2e_drive a-at)"
check "atomic: open, impl, publish, in that order" "pr node open"$'\n'"step 2: impl ends pass"$'\n'"step 3: the orchestrator does pr node publish" "$t"
check "atomic: the commits gate checked each commit" "done pass" "$(e2e_l a-at '.nodes.commits.status + " " + .nodes.commits.result')"
e2e_happy a-at "$t" rebase

e2e_done
unset t out
