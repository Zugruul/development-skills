#!/usr/bin/env bash
# section-noqueueend.sh -- sourced by run-tests.sh; do not run standalone.
# The end test: one session with AFK on and one lane for each class. After the ticks, and with each DO ... decide
# line done as it says, NEEDS YOU has only what a person must do, each one with its reason and once, and the digest
# names each decision.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"
NX_D="$NE_REPO/.git/herdr-graph"
nxdec() { local l="$1" c="$2" w="$3"; shift 3; ne decide add --repo "$NE_REPO" --lane "$l" --class "$c" --what "$w" --why "recommended" --reversible yes --undo "lane.sh retry" "$@"; }
ne session afk on >/dev/null
ne session add --list standing --text "I approve the plans of lane plan-kept myself" --limit plan-approval --lane plan-kept >/dev/null

# a choice, a failure, a plan, a plan that the user reserved, a post on another person's pull request, action items
printf '# Plan\n\n## TL;DR\n- one step\n' >"$NE_TMP/p-plan-r1.md"
printf '# A\n\n## Action items\n- [agent] other | Read the log | research | -\n- [user:money] other | Buy the licence | it costs | -\n' >"$NE_TMP/report.md"
export HERDR_GRAPH_IN_TICK=1 # the lanes first, then the ticks for all of them
nelane choice look; nenode choice first --status "done" --result pass
nelane failure gate; nenode failure impl --status "done" --result pass; nenode failure tests --status failed --result fail --exit 1
for l in plan-free plan-kept; do
    ne lane new --repo "$NE_REPO" --lane "$l" --pattern preview --idea x --gate true --owner graph >/dev/null
    for n in plan review; do nenode "$l" "$n" --status "done" --result pass --ref "$NE_TMP/p-plan-r1.md"; done
done
ne lane new --repo "$NE_REPO" --lane other-pr --pattern review --idea x --input pr=https://github.com/o/r/pull/7 --owner graph >/dev/null
nenode other-pr review --status "done" --result pass --ref "$NE_TMP/report.md"
ne lane new --repo "$NE_REPO" --lane report --pattern investigate --idea "why" --owner graph >/dev/null
nenode report investigate --status "done" --result pass --ref "$NE_TMP/report.md"
nelane agent-ask look; nenode agent-ask first --status running
unset HERDR_GRAPH_IN_TICK
out="$(netick)"

echo "== noqueue end: each line is a decision, none asks the user =="
check "the choice" "DO choice decide look" "$out"
check "the failure" "DO failure decide tests" "$out"
check "the plan that nobody reserved" "DO plan-free decide approve" "$out"
check "the post on another person's pull request waits for the user" "DO other-pr around approve" "$out"
check_absent "no line asks" " ask " "$(grep '^DO ' <<<"$out")"

# the orchestrator does what the lines say
nxdec choice human-node "the short list" --node look >/dev/null; nenode choice look --status "done" --result pass
nxdec failure retry "a fresh agent" --node tests >/dev/null; HERDR_GRAPH_IN_TICK=1 nenode failure impl --status running
nxdec plan-free plan-approval "the plan r1" --node approve >/dev/null; nenode plan-free approve --status "done" --result pass
# what an agent asks: a value that only a person has, a delete, a secret
for p in access:"log in to the shop" final:"delete the old bucket" secret:"send the key to the shop"; do
    check "an ask of an agent with a reason (${p%%:*}) is one item" "QUESTION" "$(ne lane ask --repo "$NE_REPO" --lane agent-ask --node first --person "${p%%:*}" --text "${p#*:}")"
done
netick >/dev/null; netick >/dev/null

echo "== noqueue end: only what a person must do waits for the user =="
check_eq "the session has one item, the licence" "money" "$(ne session show --json | jq -r '[.needs[].person] | join(" ")')"
check_eq "the open questions are the ones with a reason, each one once" "agent-ask:access agent-ask:final agent-ask:secret other-pr:final plan-kept:limit" \
    "$(for f in "$NX_D"/*.yaml; do yq -o=json '.' "$f" | jq -r '.lane as $l | (.questions // [])[] | select(.answer == null) | $l + ":" + .person'; done | sort | paste -sd ' ' -)"
v="$(ne status --json --repo "$NE_REPO" --no-gh)"
check_eq "only their lanes show under NEEDS YOU" "agent-ask other-pr plan-kept" "$(jq -r '[.[] | select(.section == "needs") | .lane] | sort | join(" ")' <<<"$v")"
check "the choice lane goes on" "READY last" "$(ne ready --repo "$NE_REPO" --lane choice)"
check "the plan lane builds" "READY impl" "$(ne ready --repo "$NE_REPO" --lane plan-free)"
check "the action item is a lane" "investigate" "$(yq -r .pattern "$NX_D/report-work.yaml")"

echo "== noqueue end: the digest names each one =="
dg="$(ne decide digest)"
for w in "the short list" "a fresh agent" "the plan r1"; do
    check "it names: $w" "$w" "$dg"
done
check_eq "and no second copy of an item" "" "$(ne decide list --json | jq -r '[.[].person // empty | select(. != "")] | join(" ")')"

unset -f nxdec
ne_end
