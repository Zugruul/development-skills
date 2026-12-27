#!/usr/bin/env bash
# section-noqueuelimit.sh -- sourced by run-tests.sh; do not run standalone.
# A node held by one of the 5 reasons is never decided: with AFK off one question with its reason, with AFK on
# one digest line, and the lane works around it. Asked when the user is back.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"

echo "== noqueue engine: the user's own limit, a post for another person, protected data =="
ne session add --list standing --text "only I approve the list of lane own" --limit human-node --lane own-off >/dev/null
ne session add --list standing --text "only I approve the list of lane own" --limit human-node --lane own-on >/dev/null
for afk in off on; do
    ne session afk "$afk" >/dev/null
    nelane "own-$afk" look; nenode "own-$afk" first --status "done" --result pass
    ne lane new --repo "$NE_REPO" --lane "po-$afk" --pattern review --idea x --input pr=https://github.com/o/r/pull/7 --owner graph >/dev/null; nenode "po-$afk" review --status "done" --result pass --ref r.md
    nelane "ma-$afk" look; ne lane mark --repo "$NE_REPO" --lane "ma-$afk" --tags phi --from test >/dev/null; yq -i '.nodes.first.status = "done" | .nodes.first.result = "pass"' "$NE_REPO/.git/herdr-graph/ma-$afk.yaml"
    netick >"$NE_TMP/out"; netick >/dev/null
    for l in own:limit po:final ma:secret; do
        check_absent "AFK $afk: ${l%%:*} is never decided by the engine's line" "decide it" "$(grep "decide look\|decide approve" "$NE_TMP/out" | grep "${l%%:*}-" | grep -v 'do not post')"
        if [ "$afk" = off ]; then
            check "AFK off: one question, ${l#*:}" "1 ${l#*:}" "$(nel "${l%%:*}-off" '([.questions[] | select(.answer == null)] | length | tostring) + " " + .questions[0].person')"
        else
            check_eq "AFK on: one digest line, ${l#*:}" "${l#*:}" "$(nedig "${l%%:*}-on")"
            check "AFK on: no question, ${l#*:}" "0" "$(neopen "${l%%:*}-on")"
        fi
    done
    [ "$afk" = off ] || check "AFK on: the lane goes on: do not post" "DO po-on decide approve: do not post" "$(cat "$NE_TMP/out")"
    [ "$afk" = off ] || check "AFK on: the lane works around the limit" "DO own-on around look: " "$(cat "$NE_TMP/out")"
done
ne session afk off >/dev/null
netick own-on >/dev/null
check "back: what still waits is asked now" "1" "$(neopen own-on)"
ne_end
