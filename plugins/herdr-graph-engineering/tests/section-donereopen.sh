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

echo "== donereopen: a lane the user made done, with no pull request =="
DR_QUIET=1 dr lane new --repo "$DR_REPO" --lane u --pattern pair --idea x --gate true --branch feat/u >/dev/null
for k in $(drl u '.graph | keys | .[]'); do drn u "$k" "done" --result pass; done
drx u --text "an old wish"
dr engine "done" --repo "$DR_REPO" --lane u --yes --text "not needed" >/dev/null 2>&1
drage u
yq -i '.done_extra[0].at = "2000-01-01T00:00:00Z"' "$DR_DIR/u.yaml"
drtick >/dev/null
check "an item from before the done reopens nothing" "done" "$(drl u .state)"
drx u --text "only after the merge" --after-merge
drtick >/dev/null
check "nor does work after a merge that did not happen" "done" "$(drl u .state)"
drx u --text "a new wish"
drtick >/dev/null
check "a new item: working, not landable" "working" "$(drl u .state)"
check "only the new item holds it" "not met: a new wish" "$(drl u .state_reason)"
check_absent "not the old one" "an old wish" "$(drl u .state_reason)"
drtick >/dev/null
check "it stays working" "working" "$(drl u .state)"
dr engine "done" --repo "$DR_REPO" --lane u --yes --text "enough" >/dev/null 2>&1
drtick >/dev/null
check "the user's new done stands" "done" "$(drl u .state)"

drend
