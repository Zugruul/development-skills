#!/usr/bin/env bash
# section-noqueuereserved.sh -- sourced by run-tests.sh; do not run standalone.
# The lane that the engine makes from action items or findings never starts past a limit of the user, and the
# findings of a lane with a data mark never get a lane: both are for the user, with AFK on and off.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"
mkdir -p "$NE_REPO/.herdr-graph"; printf 'gate: git --version\n' >"$NE_REPO/.herdr-graph/settings.yaml"
ne session ci-local on --repo "$NE_REPO" >/dev/null 2>&1
nfsetup

for lim in start-queued all; do
    ne session add --list standing --text "I start each lane after li-$lim myself" --limit "$lim" --lane "li-$lim-off" >/dev/null
    ne session add --list standing --text "I start each lane after li-$lim myself" --limit "$lim" --lane "li-$lim-on" >/dev/null
    for afk in off on; do
        echo "== noqueue, AFK $afk: the user reserved the start (--limit $lim) =="
        ne session afk "$afk" >/dev/null
        l="li-$lim-$afk"
        printf '# F\n\n## Action items\n- [agent] new-lane | Add the reader %s | part | -\n' "$l" >"$NE_TMP/$l.md"
        nditems "$l" "$NE_TMP/$l.md"; netick "$l" >/dev/null
        w="$(cd "$NF_D" && grep -l "reader $l\|lane $l\$" briefs/*-work-items.md | head -1)"; w="${w#briefs/}"; w="${w%-items.md}"
        check_eq "the lane waits for the user" "user" "$(nel "${w:-none}" .queue.after)"
        check_eq "no start is recorded" 0 "$(ne decide list --json | jq --arg l "$w" '[.[] | select(.class == "start-queued" and .lane == $l)] | length')"
        if [ "$afk" = off ]; then check "one item with the user's words" "I start each lane after li-$lim myself" "$(ne session show --json | jq -r --arg l "$w" '.needs[] | select(.person == "limit" and .lane == $l) | .text')"
        else check "one digest line" "limit" "$(ne decide list --json | jq -r --arg l "$w" '.[] | select(.class == "needs-person" and .lane == $l) | .person')"; fi
    done
done

for afk in off on; do
    echo "== noqueue, AFK $afk: the findings of a lane with a data mark =="
    ne session afk "$afk" >/dev/null
    nflane "mk-$afk"; ne lane mark --repo "$NE_REPO" --lane "mk-$afk" --tags phi --from test >/dev/null
    # its reviewer is on an allowed profile: the engine has no agent of it to stop
    nfasks "mk-$afk" review 1; yq -i "del(.owned)" "$NF_D/mk-$afk.yaml"
    out="$(nftick "mk-$afk")"
    check "the review still counts as passed" "review round limit 1" "$out"
    check_eq "no lane is made" "no" "$([ -e "$NF_D/mk-$afk-findings.yaml" ] && echo yes || echo no)"
    if [ "$afk" = off ]; then check "one item (secret) names the file" "mk-off-1.md" "$(ne session show --json | jq -r '.needs[] | select(.person == "secret" and .lane == "mk-off") | .text')"
    else check "one digest line (secret) names the file" "mk-on-1.md" "$(ne decide list --json | jq -r '.[] | select(.person == "secret" and .lane == "mk-on") | .what')"; fi
    check_absent "and nothing is left to decide" "decide findings" "$(nftick "mk-$afk")"

    echo "== noqueue, AFK $afk: a findings lane whose start the user reserved =="
    ne session add --list standing --text "I start the lanes after re-$afk" --limit start-queued --lane "re-$afk" >/dev/null
    nflane "re-$afk"; nfasks "re-$afk" review 1; nftick "re-$afk" >/dev/null
    check_eq "it waits for the user" "user" "$(nel "re-$afk-findings" .queue.after)"
done
ne session afk off >/dev/null


ne_end
