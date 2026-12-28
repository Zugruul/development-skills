#!/usr/bin/env bash
# _noqueue.sh -- the fixtures and the shared cases of section-noqueueoff.sh, section-noqueueon.sh and
# section-noqueuelimit.sh (sourced by them; do not run standalone).
# shellcheck disable=SC2034
# The engine queues nothing for the user, with AFK on and off: a human node, a failure, a stuck lane, a hold
# whose until holds and a start that never comes are a DO ... decide line or are done. Only a node held by one
# of the 5 reasons is an item for the user (AFK off: asked at once; AFK on: it waits under NEEDS YOU).

NE_TMP="$(mktemp -d)"
NE_REPO="$NE_TMP/repo"
git init -q -b main "$NE_REPO" && git -C "$NE_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
NE_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$NE_TMP/state" XDG_CONFIG_HOME="$NE_TMP/config"
ne() { local s="$1"; shift; (cd "$NE_REPO" && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$NE_TMP" GH_STUB_DIR="$NE_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 HERDR_GRAPH_NO_SIGNAL=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
netick() { ne engine tick --repo "$NE_REPO" ${1:+--lane "$1"} --no-gh; }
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
# an investigate lane whose agent passed with that report
nditems() {
    ne lane new --repo "$NE_REPO" --lane "$1" --pattern investigate --idea "why $1" --owner graph >/dev/null
    nenode "$1" investigate --status "done" --result pass --ref "$2"
}
# the review round limit (section-noqueuefindings.sh, section-noqueuereserved.sh): a lane with two reviews
NF_D="$NE_REPO/.git/herdr-graph"
nfsetup() { printf '%s\n' 'when: "x"' 'nodes:' '  impl: {agent: implementer, access: write, brief: "{idea}"}' '  review: {agent: reviewer, access: read, brief: "{idea}", needs: [impl], retry: {to: impl, on: changes}}' '  second: {agent: reviewer, access: read, brief: "{idea}", needs: [impl], retry: {to: impl, on: changes}}' 'done: [draft-pr]' >"$NE_TMP/two.yaml"; }
# nfasks LANE NODE N: the reviewer NODE asked for changes, its findings are $NE_TMP/LANE-N.md
nfasks() {
    local a="claude-$1-$2" ref="$NE_TMP/$1-$3.md"
    echo "finding $3" >"$ref"
    # as in a tick: no tick of its own, which would count the rounds with the default limit
    HERDR_GRAPH_IN_TICK=1 nenode "$1" "$2" --status running
    jq --arg a "$a" '.agents[$a] = {name: $a, pane_id: ("p:" + $a), agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"}' "$NE_TMP/state.json" >"$NE_TMP/s" && mv "$NE_TMP/s" "$NE_TMP/state.json"
    HERDR_GRAPH_IN_TICK=1 nenode "$1" "$2" --status running --agent "$a"
    mkdir -p "$NF_D/claims/$1"
    jq -cn --arg r "$(nel "$1" ".nodes.$2.run")" --arg f "$ref" '{kind: "result", result: "changes", ref: $f, name: "", line: "", source: "stop-hook", run: $r, at: "2026-12-01T00:00:00Z"}' >"$NF_D/claims/$1/$2.json"
}
nftick() { HERDR_GRAPH_REVIEW_ROUNDS=1 netick "$1"; }
nflane() { nelane "$1" two; nenode "$1" impl --status "done" --result pass; }
# nfbrief LANE: the text of the brief that the queued lane names, or "no brief"
nfbrief() { cat "$(nel "$1" '.queue.brief // .brief // "/none"')" 2>/dev/null || echo "no brief"; }
# NEEDS YOU under AFK (section-afkitems*.sh): the session needs and one by title, the events after a scan, a lane as
# the panel gets it, a question of an agent, and a digest line as an older release wrote it
ai_needs() { ne session show --json | jq '(.needs // []) | length'; }
ai_need() { ne session show --json | jq -r --arg t "$1" '[.needs[]? | select(.title == $t)][0].id // "none"'; }
ai_events() { ne notify reconcile --session graph >/dev/null; ne notify list --session graph; }
ai_view() { ne status --json --repo "$NE_REPO" --no-gh | jq -c --arg l "$1" '[.[] | select(.lane == $l)][0]'; }
ai_ask() { local l="$1"; shift; ne lane ask --repo "$NE_REPO" --lane "$l" --kind agent "$@"; }
ai_old() { ne decide add --by engine --class needs-person --person "$1" --lane "$2" --repo "$NE_REPO" --what "$3" --why "an older release wrote it"; }
ne_end() {
    export XDG_STATE_HOME="$NE_STATE_OLD"
    unset XDG_CONFIG_HOME
    rm -rf "${NE_TMP:?}"
    unset -f ne netick nel neopen nenode nedig nelane necases ne_end nditems nfsetup nfasks nftick nflane nfbrief ai_needs ai_need ai_events ai_view ai_ask ai_old
}

# necases AFK: every case of the engine in one repository: the lanes first, then 3 ticks for all of them
necases() {
    local afk="$1" n f l t1 t2 t3 d="$NE_REPO/.git/herdr-graph"
    ne session afk "$afk" >/dev/null
    nelane lk look; nenode lk first --status "done" --result pass
    nelane fg gate; nenode fg impl --status "done" --result pass
    HERDR_GRAPH_IN_TICK=1 nenode fg tests --status failed --result fail --exit 1
    nelane mx max; yq -i ".nodes.impl.retries = 1" "$d/mx.yaml"; nenode mx impl --status "done" --result pass
    HERDR_GRAPH_IN_TICK=1 nenode mx tests --status failed --result fail --exit 1
    nelane sk look; nenode sk first --status running
    f="$d/sk.yaml"
    yq -i ".history = [\"2019-01-01T00:00:00Z created\", \"2020-01-01T00:00:00Z note: stuck: recovery (ping)\"] | .state_since = \"2019-01-01T00:00:00Z\"" "$f"
    ne lane new --repo "$NE_REPO" --lane up --pattern solo --idea x --gate true --branch feat/up >/dev/null
    yq -i ".facts.pr = {\"state\": \"MERGED\"}" "$d/up.yaml"
    nelane ho look; ne engine pause --repo "$NE_REPO" --lane ho --text "wait for the other one" --until up >/dev/null
    nelane hs look; ne engine pause --repo "$NE_REPO" --lane hs --text "until I say so" >/dev/null
    ne lane new --repo "$NE_REPO" --lane nv --pattern solo --idea x --gate true --branch feat/nv --queued --after merged:gone >/dev/null
    yq -i ".created = \"2020-01-01T00:00:00Z\" | .history[0] = \"2020-01-01T00:00:00Z created\" | .queue.since = \"2020-01-01T00:00:00Z\" | .state_since = \"2020-01-01T00:00:00Z\"" "$d/nv.yaml"
    nelane od look
    yq -i ".questions = [{\"id\": 1, \"text\": \"Red or blue?\", \"at\": \"2026-01-01T00:00:00Z\", \"asked_at\": null, \"answer\": null, \"kind\": \"agent\"}] | .question = \"Red or blue?\"" "$d/od.yaml"
    # the pause of ho ran its own tick: that one can lift the hold already
    t1="$(netick)"; t2="$(netick)"; t3="$(netick)"

    echo "== noqueue, AFK $afk: a choice is decided =="
    check "the tick says to decide it" "DO lk decide look: Which list do we take?" "$t1"
    check "with the class to record" "decide.sh add --class human-node" "$(grep "^DO lk decide look" <<<"$t1")"
    check "ready.sh says it too" "DECIDE look" "$(ne ready --repo "$NE_REPO" --lane lk)"
    check "the event" "lk/look do-decide" "$(ne notify list --session graph)"
    check "the decision" "DECIDED" "$(ne decide add --repo "$NE_REPO" --lane lk --node look --class human-node --what "the short list" --why "it is recommended" --reversible yes --undo "lane.sh retry")"
    nenode lk look --status "done" --result pass --note "decided: the short list"
    check "the next node is ready" "READY last" "$(ne ready --repo "$NE_REPO" --lane lk)"
    echo "== noqueue, AFK $afk: a failure is decided =="
    check "a failure with no retry edge" "DO fg decide tests: " "$t1"
    check "the retry limit" "DO mx decide tests: the retry limit is reached" "$t1"
    ne lane retry --repo "$NE_REPO" --lane mx --node tests --text "another way" >/dev/null
    nenode mx impl --status "done" --result pass
    HERDR_GRAPH_IN_TICK=1 nenode mx tests --status failed --result fail --exit 1
    out="$(netick mx)"
    check "the last try failed too: end the lane" "DO mx decide tests: the last try is used; end the lane with what works" "$out"
    check_absent "it offers no more try" "one more try" "$out"
    check "the failed lane is not under NEEDS YOU" "working" "$(ne status --json --repo "$NE_REPO" --no-gh | jq -r ".[] | select(.lane == \"fg\") | .section")"
    echo "== noqueue, AFK $afk: a stuck lane, a hold, a start that never comes, an old question =="
    check "stuck is a decision" "DO sk decide stuck: " "$t1"
    check_eq "the same line at each tick, so one event" "$(grep "^DO sk decide stuck" <<<"$t1")" "$(grep "^DO sk decide stuck" <<<"$t3")"
    check "a hold whose until holds is lifted" "null" "$(nel ho .paused)"
    check "with its reason" "lane up merged" "$(nel ho ".history | join(\" \")")"
    check "a hold with no until stays" "until I say so" "$(nel hs .paused.text)"
    check "a start that never comes is decided" "DO nv decide start-never: " "$t1"
    check "a question of an older release is decided now" "DO od decide q1: Red or blue?" "$t1"
    check_eq "nothing is deleted" 1 "$(neopen od)"
    ne lane answer --repo "$NE_REPO" --lane od --id 1 --by orchestrator --text blue >/dev/null
    check "the orchestrator answers it" "blue orchestrator" "$(nel od ".questions[0].answer + \" \" + .questions[0].answered_by")"
    ne decide add --repo "$NE_REPO" --lane sk --class stuck --what "a fresh agent" --why w --reversible yes --undo "dispose.sh" >/dev/null
    check_absent "stuck and decided: quiet" "decide stuck" "$(netick sk)"
    echo "== noqueue, AFK $afk: nothing is queued =="
    for l in lk fg mx sk ho nv od; do check_eq "$l has no open question after 3 ticks" 0 "$(neopen "$l")"; done
    check_eq "no item for the user" 0 "$(ne session show --json | jq "(.needs // []) | length")"
}
