#!/usr/bin/env bash
# section-e2e-flow.sh -- sourced by run-tests.sh; do not run standalone.
# End to end, happy path, through the real engine tick (tests/_e2e.sh): preview (plan, its review,
# the user's yes, then the implementation with its review round and the gate) and pair with a url
# (the browser node runs after the review), from lane.sh new to CLOSED under auto-merge, auto-done
# and auto-close.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_e2e.sh
. "$HERE/_e2e.sh"
e2e_init
e2e session automerge on >/dev/null; e2e session autodone on >/dev/null; e2e session autoclose on >/dev/null

echo "== e2e flow: preview =="
e2e_lane f-pv preview >/dev/null
check "preview: the plan starts first" "STARTED f-pv plan" "$(e2e_tick f-pv)"
t="$(e2e_drive f-pv)"
check "preview: the approval is asked of the user" "DO f-pv ask approve: Approve the plan and the HTML preview?" "$t"
check "preview: the implementation starts only after the user's yes" "the user says yes to approve"$'\n'"step 4: impl ends pass" "$(grep -A1 'says yes' <<<"$t")"
e2e_happy f-pv "$t" squash

echo "== e2e flow: pair with a url: the browser node runs after the review =="
e2e_lane f-web pair --input url=http://localhost:3000 --not-production "a local dev server" >/dev/null
e2e_tick f-web >/dev/null
t="$(e2e_drive f-web)"
check "pair+url: the browser node runs and passes" "browser ends pass" "$t"
e2e_happy f-web "$t" squash

e2e_done
unset t out
