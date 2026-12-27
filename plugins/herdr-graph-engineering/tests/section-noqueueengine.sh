#!/usr/bin/env bash
# section-noqueueengine.sh -- sourced by run-tests.sh; do not run standalone.
# The engine queues nothing for the user, with AFK on and off: a human node, a failure, a stuck lane, a hold
# whose until holds and a start that never comes are a DO ... decide line or are done. Only a node held by one
# of the 5 reasons is asked (AFK off) or is a digest line (AFK on).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

NE_TMP="$(mktemp -d)"
NE_REPO="$NE_TMP/repo"
git init -q -b main "$NE_REPO" && git -C "$NE_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
NE_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$NE_TMP/state" XDG_CONFIG_HOME="$NE_TMP/config"
ne() { local s="$1"; shift; (cd "$NE_REPO" && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$NE_TMP" GH_STUB_DIR="$NE_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 HERDR_GRAPH_NO_SIGNAL=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
netick() { ne engine tick --repo "$NE_REPO" --lane "$1" --no-gh; }
nel() { yq -r "$2" "$NE_REPO/.git/herdr-graph/$1.yaml"; }
neopen() { nel "$1" '[.questions[] | select(.answer == null)] | length'; }
nenode() { local l="$1" n="$2"; shift 2; ne lane node --repo "$NE_REPO" --lane "$l" --node "$n" "$@" >/dev/null; }
nedig() { ne decide list --json | jq -r --arg l "$1" '[.[] | select(.class == "needs-person" and .lane == $l) | .person] | join(" ")'; }
nelane() { ne lane new --repo "$NE_REPO" --lane "$1" --pattern-file "$NE_TMP/$2.yaml" --idea x --gate false --owner graph >/dev/null; }
printf '{}' >"$NE_TMP/gh.json"
printf '%s' '{"agents": {"o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "idle"}}}' >"$NE_TMP/state.json"
ne session set --key pane --value w1:p1 >/dev/null
ne session set --key orchestrator --value graph >/dev/null
printf '%s\n' 'when: "x"' 'nodes:' '  first: {agent: implementer, access: write, brief: "{idea}"}' '  look: {human: "Which list do we take?", needs: [first]}' '  last: {agent: implementer, access: write, brief: "{idea}", needs: [look], when: pass}' 'done: [draft-pr]' >"$NE_TMP/look.yaml"
printf '%s\n' 'when: "x"' 'nodes:' '  impl: {agent: implementer, access: write, brief: "{idea}"}' '  tests: {gate: "{gate}", needs: [impl]}' 'done: [draft-pr, {gate: tests}]' >"$NE_TMP/gate.yaml"
sed 's/needs: \[impl\]}/needs: [impl], retry: {to: impl, max: 1}}/' "$NE_TMP/gate.yaml" >"$NE_TMP/max.yaml"
printf '%s\n' 'when: "x"' 'nodes:' '  look: {agent: reviewer, access: read, brief: "{idea}"}' '  approve: {human: "Post it?", needs: [look]}' '  post: {agent: poster, access: post, needs: [approve], when: pass, brief: "{idea}"}' 'done: [posted-review]' >"$NE_TMP/post.yaml"

for afk in off on; do
    ne session afk "$afk" >/dev/null
    echo "== noqueue engine: a choice is decided, AFK $afk =="
    nelane "lk-$afk" look
    nenode "lk-$afk" first --status "done" --result pass
    out="$(netick "lk-$afk")"
    check "AFK $afk: the tick says to decide it" "DO lk-$afk decide look: Which list do we take?" "$out"
    check "AFK $afk: no question" "0" "$(neopen "lk-$afk")"
    check "AFK $afk: ready.sh says it too" "DECIDE look" "$(ne ready --repo "$NE_REPO" --lane "lk-$afk")"
    check "AFK $afk: the event" "lk-$afk/look do-decide" "$(ne notify list --session graph)"
    netick "lk-$afk" >/dev/null
    check "AFK $afk: more ticks add none" "0" "$(neopen "lk-$afk")"
    check "AFK $afk: the decision" "DECIDED" "$(ne decide add --repo "$NE_REPO" --lane "lk-$afk" --node look --class human-node --what "the short list" --why "it is recommended" --reversible yes --undo "lane.sh retry")"
    nenode "lk-$afk" look --status "done" --result pass --note "decided: the short list"
    check "AFK $afk: the next node is ready" "READY last" "$(ne ready --repo "$NE_REPO" --lane "lk-$afk")"

    echo "== noqueue engine: a failure is decided, AFK $afk =="
    nelane "fg-$afk" gate
    nenode "fg-$afk" impl --status "done" --result pass
    HERDR_GRAPH_IN_TICK=1 nenode "fg-$afk" tests --status failed --result fail --exit 1
    check "AFK $afk: a failure with no retry edge" "DO fg-$afk decide tests: " "$(netick "fg-$afk")"
    netick "fg-$afk" >/dev/null
    check "AFK $afk: no question for it" "0" "$(neopen "fg-$afk")"
    check "AFK $afk: the lane works, it is not under NEEDS YOU" "working" "$(ne status --json --repo "$NE_REPO" --no-gh | jq -r --arg l "fg-$afk" '.[] | select(.lane == $l) | .section')"
    nelane "mx-$afk" max
    yq -i '.nodes.impl.retries = 1' "$NE_REPO/.git/herdr-graph/mx-$afk.yaml"
    nenode "mx-$afk" impl --status "done" --result pass
    HERDR_GRAPH_IN_TICK=1 nenode "mx-$afk" tests --status failed --result fail --exit 1
    check "AFK $afk: the retry limit" "DO mx-$afk decide tests: the retry limit is reached" "$(netick "mx-$afk")"
    netick "mx-$afk" >/dev/null
    check "AFK $afk: no question for it" "0" "$(neopen "mx-$afk")"

    echo "== noqueue engine: a stuck lane, AFK $afk =="
    nelane "sk-$afk" look
    HERDR_GRAPH_TEST_SKEW=4000 netick "sk-$afk" >/dev/null
    yq -i '(.history[] | select(test("note: stuck: recovery"))) |= sub("^[^ ]+"; "2020-01-01T00:00:00Z") | .state_since = "2019-01-01T00:00:00Z" | (.history[] | select(test("stuck") | not)) |= sub("^[^ ]+"; "2019-01-01T00:00:00Z")' "$NE_REPO/.git/herdr-graph/sk-$afk.yaml"
    a="$(netick "sk-$afk" | grep 'decide stuck')"
    check "AFK $afk: it is a decision" "DO sk-$afk decide stuck: " "$a"
    check "AFK $afk: the same line at the next tick, so one event" "$a" "$(netick "sk-$afk" | grep 'decide stuck')"
    check "AFK $afk: no question" "0" "$(neopen "sk-$afk")"
    ne decide add --repo "$NE_REPO" --lane "sk-$afk" --class stuck --what "a fresh agent" --why w --reversible yes --undo "dispose.sh" >/dev/null
    check_absent "AFK $afk: decided, it is quiet" "decide stuck" "$(netick "sk-$afk")"

    echo "== noqueue engine: a hold whose until holds, AFK $afk =="
    ne lane new --repo "$NE_REPO" --lane "up-$afk" --pattern solo --idea x --gate true --branch "feat/up-$afk" >/dev/null
    nelane "ho-$afk" look
    ne engine pause --repo "$NE_REPO" --lane "ho-$afk" --text "wait for the other one" --until "up-$afk" >/dev/null
    netick "ho-$afk" >/dev/null
    check "AFK $afk: it waits" "wait for the other one" "$(nel "ho-$afk" '.paused.text')"
    yq -i '.facts.pr = {"state": "MERGED"}' "$NE_REPO/.git/herdr-graph/up-$afk.yaml"
    check "AFK $afk: the engine lifts it" "DID ho-$afk resumed: lane up-$afk merged" "$(netick "ho-$afk")"
    check "AFK $afk: the lane works again" "null" "$(nel "ho-$afk" '.paused')"
    ne engine pause --repo "$NE_REPO" --lane "ho-$afk" --text "until I say so" >/dev/null
    netick "ho-$afk" >/dev/null
    check "AFK $afk: a hold with no until stays" "until I say so" "$(nel "ho-$afk" '.paused.text')"

    echo "== noqueue engine: a start that never comes, AFK $afk =="
    ne lane new --repo "$NE_REPO" --lane "nv-$afk" --pattern solo --idea x --gate true --branch "feat/nv-$afk" --queued --after "merged:gone-$afk" >/dev/null
    yq -i '.created = "2020-01-01T00:00:00Z" | .history[0] = "2020-01-01T00:00:00Z created" | .queue.at = "2020-01-01T00:00:00Z" | .state_since = "2020-01-01T00:00:00Z"' "$NE_REPO/.git/herdr-graph/nv-$afk.yaml"
    check "AFK $afk: it is decided" "DO nv-$afk decide start-never: " "$(netick "nv-$afk")"
    check "AFK $afk: no question" "0" "$(neopen "nv-$afk")"

    echo "== noqueue engine: a question of an older release, AFK $afk =="
    nelane "od-$afk" look
    yq -i '.questions = [{"id": 1, "text": "Red or blue?", "at": "2026-01-01T00:00:00Z", "asked_at": null, "answer": null, "kind": "agent"}] | .question = "Red or blue?"' "$NE_REPO/.git/herdr-graph/od-$afk.yaml"
    check "AFK $afk: it is decided now" "DO od-$afk decide q1: Red or blue?" "$(netick "od-$afk")"
    check "AFK $afk: nothing is deleted" "1" "$(neopen "od-$afk")"
    ne lane answer --repo "$NE_REPO" --lane "od-$afk" --id 1 --by orchestrator --text "blue" >/dev/null
    check "AFK $afk: the orchestrator answers it" "blue orchestrator" "$(nel "od-$afk" '.questions[0].answer + " " + .questions[0].answered_by')"
done

echo "== noqueue engine: the user's own limit, a post for another person, protected data =="
ne session add --list standing --text "only I approve the list of lane own" --limit human-node --lane own-off >/dev/null
ne session add --list standing --text "only I approve the list of lane own" --limit human-node --lane own-on >/dev/null
for afk in off on; do
    ne session afk "$afk" >/dev/null
    nelane "own-$afk" look; nenode "own-$afk" first --status "done" --result pass
    nelane "po-$afk" post; nenode "po-$afk" look --status "done" --result pass --ref r.md
    nelane "ma-$afk" look; ne lane mark --repo "$NE_REPO" --lane "ma-$afk" --tags phi --from test >/dev/null; yq -i '.nodes.first.status = "done" | .nodes.first.result = "pass"' "$NE_REPO/.git/herdr-graph/ma-$afk.yaml"
    for l in own po ma; do netick "$l-$afk" >"$NE_TMP/$l.out"; netick "$l-$afk" >/dev/null; done
    for l in own:limit po:final ma:secret; do
        check_absent "AFK $afk: ${l%%:*} is never decided by the engine's line" "decide it" "$(grep "decide look\|decide approve" "$NE_TMP/${l%%:*}.out" | grep -v 'do not post')"
        if [ "$afk" = off ]; then
            check "AFK off: one question, ${l#*:}" "1 ${l#*:}" "$(nel "${l%%:*}-off" '([.questions[] | select(.answer == null)] | length | tostring) + " " + .questions[0].person')"
        else
            check_eq "AFK on: one digest line, ${l#*:}" "${l#*:}" "$(nedig "${l%%:*}-on")"
            check "AFK on: no question, ${l#*:}" "0" "$(neopen "${l%%:*}-on")"
        fi
    done
    [ "$afk" = off ] || check "AFK on: the lane goes on: do not post" "DO po-on decide approve: do not post" "$(cat "$NE_TMP/po.out")"
    [ "$afk" = off ] || check "AFK on: the lane works around the limit" "DO own-on around look: " "$(cat "$NE_TMP/own.out")"
done
ne session afk off >/dev/null
netick own-on >/dev/null
check "back: what still waits is asked now" "1" "$(neopen own-on)"

export XDG_STATE_HOME="$NE_STATE_OLD"
unset XDG_CONFIG_HOME out a
rm -rf "${NE_TMP:?}"
unset -f ne netick nel neopen nenode nedig nelane
