#!/usr/bin/env bash
# section-e2e-settings.sh -- sourced by run-tests.sh; do not run standalone.
# End to end, the settings that change a lane's path, through the real engine tick (tests/_e2e.sh):
# auto-done on with auto-close off ends at DONE and waits for the user's close; close-on-merge
# closes a merged lane with auto-close off; AFK with auto-merge decides a human node by a second
# opinion instead of asking; gates off skips the gate and merge.sh says "(gates off)".
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_e2e.sh
. "$HERE/_e2e.sh"
e2e_init
e2e session automerge on >/dev/null

echo "== e2e settings: auto-done on, auto-close off: DONE, then the user's close =="
e2e session autodone on >/dev/null
e2e_lane s-done solo >/dev/null
e2e_tick s-done >/dev/null
t="$(e2e_drive s-done)"
check "auto-close off: the lane ends at done" "done" "$(e2e_l s-done .state)"
check "it waits for the user's close" "done, waits for the user's close" "$t"
check_absent "never still before" "still:" "$t"
check "the user's close closes it" "closed" "$(lane_close_fixture e2e "$E_REPO" s-done >/dev/null 2>&1; e2e_l s-done .state)"

echo "== e2e settings: close-on-merge closes a merged lane with auto-close off =="
e2e session setting close-on-merge on >/dev/null
e2e_lane s-com solo >/dev/null
e2e_tick s-com >/dev/null
t="$(e2e_drive s-com)"
check "close-on-merge: closed" "closed" "$(e2e_l s-com .state)"
check "by close-on-merge" "close-on-merge" "$(e2e_l s-com '.close_permission.by')"
e2e session setting close-on-merge clear >/dev/null
e2e session autodone off >/dev/null

echo "== e2e settings: AFK with auto-merge: a human node gets a second opinion, not a question =="
e2e session afk on >/dev/null 2>&1
e2e_lane s-afk preview >/dev/null
e2e_tick s-afk >/dev/null
e2e_finish s-afk plan pass >/dev/null
out="$(e2e_finish s-afk review pass)"
check "AFK: the tick asks for a second opinion" "DO s-afk second-opinion approve; why: AFK and auto-merge are on" "$out"
check "AFK: nothing asks the user" "0" "$(e2e_l s-afk '[.questions[] | select(.answer == null)] | length')"
e2e session afk off >/dev/null 2>&1

echo "== e2e settings: gates off: the gate is skipped and the merge says so =="
e2e session autodone on >/dev/null; e2e session autoclose on >/dev/null
e2e session setting gates off --repo "$E_REPO" >/dev/null
e2e_lane s-gof solo >/dev/null
e2e_tick s-gof >/dev/null
t="$(e2e_drive s-gof)"
check "gates off: the gate node is skipped by the setting" "skipped setting" "$(e2e_l s-gof '.nodes.tests.status + " " + .nodes.tests.by')"
check "gates off: closed" "closed" "$(e2e_l s-gof .state)"
check "gates off: merged through merge.sh" "pr merge https://github.com/o/r/pull/$(cat "$E_TMP/prn-s-gof") --squash" "$(cat "$E_TMP/gh.log")"
check "gates off: the merge record says (gates off)" "(gates off)" "$(e2e decide list 2>&1 | grep "pull/$(cat "$E_TMP/prn-s-gof")")"
check_absent "gates off: never still" "still:" "$t"
e2e session setting gates clear --repo "$E_REPO" >/dev/null

e2e_done
unset t out
