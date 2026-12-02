#!/usr/bin/env bash
# section-e2e-review.sh -- sourced by run-tests.sh; do not run standalone.
# End to end, happy path, through the real engine tick (tests/_e2e.sh): pair and improve lanes with
# a review round and its post step, the browser node of pair skipped without a url,
# from lane.sh new to CLOSED under auto-merge, auto-done and auto-close.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_e2e.sh
. "$HERE/_e2e.sh"
e2e_init
e2e session automerge on >/dev/null; e2e session autodone on >/dev/null; e2e session autoclose on >/dev/null

echo "== e2e review: pair (no url: its browser node is skipped by when) =="
e2e_lane r-pair pair >/dev/null
e2e_tick r-pair >/dev/null
t="$(e2e_drive r-pair)"
check "pair: impl, review, its post step, in that order" "review ends pass"$'\n'"step 4: review-post ends pass" "$(grep -A1 'review ends pass' <<<"$t")"
check "pair: the browser node is skipped without a url" "skipped when" "$(e2e_l r-pair '.nodes.browser.status + " " + .nodes.browser.by')"
e2e_happy r-pair "$t" squash

echo "== e2e review: improve =="
e2e_lane r-imp improve >/dev/null
e2e_tick r-imp >/dev/null
t="$(e2e_drive r-imp)"
check "improve: the preservation review runs" "review ends pass" "$t"
e2e_happy r-imp "$t" squash

e2e_done
unset t
