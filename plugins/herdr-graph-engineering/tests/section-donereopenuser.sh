#!/usr/bin/env bash
# section-donereopenuser.sh -- sourced by run-tests.sh; do not run standalone.
# A lane the user made done (engine.sh done), with no pull request: only a done item added after that
# opens it again, and it stays working, not landable, until the item is met or the user says done again.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_donereopen.sh
. "$HERE/_donereopen.sh"

echo "== donereopenuser: a lane the user made done, with no pull request =="
DR_QUIET=1 dr lane new --repo "$DR_REPO" --lane u --pattern solo --idea x --gate true --branch feat/u >/dev/null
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
