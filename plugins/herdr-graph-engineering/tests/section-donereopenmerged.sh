#!/usr/bin/env bash
# section-donereopenmerged.sh -- sourced by run-tests.sh; do not run standalone.
# A DONE lane whose own pull request merged goes back to WORKING for a new done item or a node that runs
# again (section-donereopen.sh has the lanes with no pull request). The old merge does not take it back,
# and it settles the lane again once a new item alone is met with no new commit.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_donereopen.sh
. "$HERE/_donereopen.sh"

echo "== donereopenmerged: a done lane whose pull request merged =="
drmerged m 71
drtick >/dev/null
check "with nothing new it stays done" "done" "$(drl m .state)"
drx m --text "part two is merged" --after-merge
drtick >/dev/null
check "an item for after the merge opens nothing" "done" "$(drl m .state)"
drx m --met 1
drx m --text "the version runs here"
out="$(drtick)"
check_absent "the tick has no jq error" "jq: error" "$out"
check "the history says what the re-opened work is" "re-opened work after https://github.com/o/r/pull/71: a done item" "$(drl m '.history | join("\n")')"
check "a new item: working" "working" "$(drl m .state)"
drtick >/dev/null
check "the old merge does not take it back" "working" "$(drl m .state)"
check_absent "not even for one move" "working -> merged" "$(drafter m)"
check "the nodes the merge skipped do not run for an item alone" "skipped" "$(drl m .nodes.review.status)"
drx m --met 2
drtick >/dev/null
check "met, with no new commit: the old merge settles it, done again" "done" "$(drl m .state)"
check "through merged" "working -> merged" "$(drafter m)"

drmerged r 72
drn r impl running --agent claude-r
drtick >/dev/null
check "a node runs again: working" "working" "$(drl r .state)"
check "re-opened work on the merged pull request" "https://github.com/o/r/pull/72 impl" "$(drl r '.facts.rework.pr + " " + .facts.rework.node')"
check_absent "it never goes through merged" "working -> merged" "$(drafter r)"
check "the run is not skipped by the old merge" "running" "$(drl r .nodes.impl.status)"

drmerged s 73
drx s --text "one more thing"
drtick >/dev/null
drn s impl running --agent claude-s
drtick >/dev/null
check "an item, then its work: the work is the re-opened work" "working node" "$(drl s '.state + " " + .facts.rework.via')"
check "and the checks the merge skipped run again" "waiting" "$(drl s .nodes.review.status)"

# a lane whose merge has no settle record: the old merge must not skip the run and finish the lane under it
drmerged t 74
yq -i 'del(.settled)' "$DR_DIR/t.yaml"
drn t impl running --agent claude-t
drtick >/dev/null
check "no settle record: working" "working" "$(drl t .state)"
check "and the run goes on" "running" "$(drl t .nodes.impl.status)"
drtick >/dev/null
check "also in the next tick" "working running" "$(drl t '.state + " " + .nodes.impl.status')"

drend
