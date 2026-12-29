#!/usr/bin/env bash
# section-donereopen.sh -- sourced by run-tests.sh; do not run standalone.
# A DONE lane goes back to WORKING, with no open pull request needed, when a done item added after it
# was done (lane.sh done-extra) is not met, or when one of its nodes runs again. It is done again once
# the work passed and the items are met. An item that was already there when the lane became done, a
# dropped or superseded one, and work planned after a merge that did not happen reopen nothing.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_donereopen.sh
. "$HERE/_donereopen.sh"

echo "== donereopen: an adopted lane, new done items =="
dradopt a
check "it is done, with no pull request" "done none" "$(drl a '.state + " " + (.pr // "none")')"
drx a --text "the runner is live"
drx a --text "the docs name it"
out="$(drtick)"
check "two unmet items: working" "working" "$(drl a .state)"
check "the tick says the move" "done -> working" "$out"
check "the reason names them" "not met: the runner is live, the docs name it" "$(drl a .state_reason)"
drtick >/dev/null
check "a second tick keeps it working" "working" "$(drl a .state)"
check "the next step names them" "not met: the runner is live" "$(jq -r '.[] | select(.lane == "a") | .next_step.waits_for' "$DR_DIR/view.json")"
drn a work running --agent claude-a
drtick >/dev/null
check "its work runs: working" "working current node work" "$(drl a '.state + " " + .state_reason')"
drx a --met 1
drn a work "done" --result pass --ref report.md
drtick >/dev/null
check "one item is still open: working" "working not met: the docs name it" "$(drl a '.state + " " + .state_reason')"
drx a --met 2
drtick >/dev/null
check "every item met: done again" "done" "$(drl a .state)"

echo "== donereopen: an adopted lane, its work runs again =="
dradopt b
drn b work running --agent claude-b
drtick >/dev/null
check "working" "working" "$(drl b .state)"
check "the reason names the node" "open again: work runs again" "$(drl b '.history | join("\n")')"
drn b work "done" --result pass --ref report.md
drtick >/dev/null
check "its work passed: done again" "done" "$(drl b .state)"

drend
