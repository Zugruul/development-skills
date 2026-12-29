#!/usr/bin/env bash
# section-noqueueitems.sh -- sourced by run-tests.sh; do not run standalone.
# The action items of a report are one lane that starts, with AFK on and off; an item marked with one of the 5
# reasons is for the user.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"
ND_D="$NE_REPO/.git/herdr-graph"
printf '# A\n\n## Action items\n- [agent] new-lane | Add the parser | part one | -\n- [user] other | Pick the colour of the parser | a choice | -\n- [user:access] other | Accept the licence of the shop | only you can | -\n\n## Split suggestion\n- the parser | lands alone\n- the colour | another reviewer\n' >"$NE_TMP/build.md"
printf '# B\n\n## Action items\n- [agent] other | Read the shop log | research | -\n' >"$NE_TMP/look.md"
mkdir -p "$NE_REPO/.herdr-graph"; printf 'gate: git --version\n' >"$NE_REPO/.herdr-graph/settings.yaml"
ne session ci-local on --repo "$NE_REPO" >/dev/null 2>&1

for afk in off on; do
    ne session afk "$afk" >/dev/null
    # each mode has its own items: an item that an earlier decision covers is skipped
    sed "s/parser/parser-$afk/; s/the shop/the shop $afk/" "$NE_TMP/build.md" >"$NE_TMP/build-$afk.md"; sed "s/log/log $afk/" "$NE_TMP/look.md" >"$NE_TMP/look-$afk.md"
    nditems "bu-$afk" "$NE_TMP/build-$afk.md"; nditems "re-$afk" "$NE_TMP/look-$afk.md"
    netick >/dev/null
    echo "== noqueue, AFK $afk: action items are one lane that starts =="
    check "the build items are one build lane, now" "solo now 2" "$(nel "bu-$afk-work" '.pattern + " " + .queue.after') $(grep -c '^[0-9]\. ' "$ND_D/briefs/bu-$afk-work-items.md")"
    check "research stays investigate" "investigate now" "$(nel "re-$afk-work" '.pattern + " " + .queue.after')"
    check "the choice is in the brief, to be decided" "Pick the colour of the parser-$afk" "$(cat "$ND_D/briefs/bu-$afk-work-items.md" 2>/dev/null)"
    check "one lane, not split, is recorded" "one lane, not split" "$(ne decide list --json | jq -r --arg l "bu-$afk" '.[] | select(.class == "split" and .lane == $l) | .what')"
    check_eq "the suggestion is a digest line only with AFK on" "$([ "$afk" = on ] && echo 1 || echo 0)" "$(ne decide list --json | jq --arg l "bu-$afk" '[.[] | select(.class == "needs-person" and .person == "limit" and .lane == $l and (.what | contains("Split")))] | length')"
    check_eq "only the licence is an item" "Accept the licence of the shop $afk" "$(ne session show --json | jq -r --arg l "bu-$afk" '.needs[] | select(.lane == $l) | .prompts[] | capture("(?<t>Accept the licence of the shop [a-z]+)").t')"
    check_eq "with its reason, and it stays after its lane" "access true" "$(ne session show --json | jq -r --arg l "bu-$afk" '.needs[] | select(.lane == $l) | .person + " " + (.stays | tostring)')"
done
echo "== noqueue: the type of the lane =="
ne session afk off >/dev/null
printf '# D\n\n## Action items\n- [agent:fast] new-lane | Fix the typo | small | -\n- [agent] new-lane | Add the exporter | part one | -\n' >"$NE_TMP/mixed.md"
printf '# E\n\n## Action items\n- [agent:fast] new-lane | Fix the title | small | -\n- [agent:fast] other | Fix the label | small | -\n' >"$NE_TMP/fast.md"
nditems mi "$NE_TMP/mixed.md"; nditems fa "$NE_TMP/fast.md"; netick >/dev/null
check "one fast item among others: a build lane" "solo" "$(nel mi-work .pattern)"
check "all fast: a fast lane" "fast" "$(nel fa-work .pattern)"

rm "$NE_REPO/.herdr-graph/settings.yaml"
printf "# C\n\n## Action items\n- [agent] new-lane | Add the writer | part two | -\n" >"$NE_TMP/nogate.md"
nditems ng "$NE_TMP/nogate.md"
check "no approved gate: the orchestrator decides it" "DO ng decide action-items: 1 item(s)" "$(netick ng)"
ne decide add --repo "$NE_REPO" --lane ng --class action-items --what "a solo lane" --why w --reversible yes --undo "close it" >/dev/null
check_absent "decided: quiet" "decide action-items" "$(netick ng)"

ne_end
