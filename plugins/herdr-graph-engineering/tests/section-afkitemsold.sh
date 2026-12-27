#!/usr/bin/env bash
# section-afkitemsold.sh -- sourced by run-tests.sh; do not run standalone.
# A digest line that an older release wrote in place of an item is not lost: the digest and resume.sh name it, and it
# is never made an item. When the same thing comes as a real item, its old line goes, so nothing is there twice.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"
ne session afk on >/dev/null
export HERDR_GRAPH_IN_TICK=1
nelane l look
need() { ne session add --list needs --person access --title "$1" --text "Only you" --lane l --repo "$NE_REPO"; }
ai_old access l "Sign in to the shop" >/dev/null
ai_old money l "Buy the licence" >/dev/null
ai_old access l "Open the vault" >/dev/null

echo "== afk items: a line of an older release is not lost =="
check "the digest names it" "(access) l: Sign in to the shop" "$(ne decide digest)"
check "so does resume.sh" "Sign in to the shop" "$(ne resume --session graph)"
check_eq "it is not made an item" 0 "$(ai_needs)"

echo "== afk items: a line of an older release never comes twice =="
ai_ask l --person access --text "Sign in to the shop" >/dev/null
need "Open the vault" >/dev/null
dg="$(ne decide digest)"
check_absent "the same thing as a lane question: its old line goes" "Sign in to the shop" "$dg"
check_absent "the same thing as a session need: its old line goes" "Open the vault" "$dg"
check "a line with no item stays" "Buy the licence" "$dg"
need "Buy the licence" >/dev/null
check "an item with another reason leaves the line" "Buy the licence" "$(ne decide digest)"
out="$(ne decide add --class needs-person --person access --lane l --repo "$NE_REPO" --what "Sign in" --why "x")"; rc=$?
check_rc "a new line in place of an item is refused" 6 "$rc"
check "it names the command" "lane.sh ask" "$out"
ne session afk off >/dev/null
check "back: the old line is still in the digest" "Buy the licence" "$(ne decide digest)"

unset HERDR_GRAPH_IN_TICK
unset -f need
ne_end
