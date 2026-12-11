#!/usr/bin/env bash
# section-dispose.sh -- sourced by run-tests.sh; do not run standalone.
# MERGING to DONE (the agent disposed of: the user's yes, or auto-done) and DONE to CLOSED
# (the worktree removed: the user's yes, or auto-close). Both toggles are off by default.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

X_TMP="$(mktemp -d)"
X_REPO="$X_TMP/repo"
git init -q -b main "$X_REPO" && git -C "$X_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
export XDG_CONFIG_HOME="$X_TMP/config"
x() { local s="$1"; shift; (cd "$X_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_PLUGIN_ID && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$X_TMP" GH_STUB_DIR="$X_TMP" HERDR_ENV=1 NO_COLOR=1 && gh_run "$s" "$@"); }
X_DIR="$X_REPO/.git/herdr-graph"
xl() { local f="$X_DIR/$1.yaml"; [ -f "$f" ] || f="$X_DIR/closed/$1.yaml"; yq -r "$2" "$f"; }
xsec() { x status --json --repo "$X_REPO" | jq -r --arg l "$1" '.[] | select(.lane == $l) | .section'; }
xagent() { # lane state: its agent as herdr lists it
    jq -cn --arg l "$1" --arg s "$2" --arg c "$X_TMP/wt-$1" '{agents: {a: {name: "claude-\($l)", pane_id: "w-\($l):p2", workspace_id: "w-\($l)", agent: "claude", agent_status: $s, cwd: $c, agent_session: {kind: "id", value: "sess-\($l)"}}}}' >"$X_TMP/state.json"; : >"$X_TMP/calls.log"; }
# a finished solo lane with its merged pull request, on its own worktree, its agent idle
xlane() { # lane pr-number
    git -C "$X_REPO" worktree add -q -b "feat/$1" "$X_TMP/wt-$1" main
    git -C "$X_TMP/wt-$1" -c user.name=t -c user.email=t@t commit -q --allow-empty -m work
    x lane new --repo "$X_REPO" --lane "$1" --pattern solo --idea x --gate true --branch "feat/$1" --workspace "w-$1" --owner graph >/dev/null
    xagent "$1" idle
    x lane node --repo "$X_REPO" --lane "$1" --node impl --status running --agent "claude-$1" >/dev/null
    x lane node --repo "$X_REPO" --lane "$1" --node impl --status "done" --result pass >/dev/null
    x lane node --repo "$X_REPO" --lane "$1" --node tests --status "done" --result pass >/dev/null
    x lane set --repo "$X_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    jq -cn --arg u "https://github.com/o/r/pull/$2" --arg b "feat/$1" --arg h "$(git -C "$X_TMP/wt-$1" rev-parse HEAD)" --argjson n "$2" \
        '{($u): {number: $n, url: $u, state: "MERGED", isDraft: false, headRefName: $b, headRefOid: $h, createdAt: "2999-01-01T00:00:00Z"}}' >"$X_TMP/gh.json"
}

echo "== dispose: the agent's kind and session id are recorded when it starts =="
xlane a 1
check "kind and session id" "claude sess-a" "$(xl a '.agents["claude-a"] | .kind + " " + .session')"
x engine tick --repo "$X_REPO" >/dev/null 2>&1
check "toggles are off by default: merged, its agent kept" "merged" "$(xsec a)"
check "AUTODONE off" "AUTODONE off" "$(x session autodone status)"
check "AUTOCLOSE off" "AUTOCLOSE off" "$(x session autoclose status)"
out="$(x dispose --repo "$X_REPO" --lane a 2>&1)"; rc=$?
check_rc "without a yes it is refused" 6 "$rc"
check "and says why" "auto-done is off" "$out"
xagent a working
check "a working agent is never disposed of" "claude-a is working" "$(x dispose --repo "$X_REPO" --lane a --yes 2>&1)"

echo "== dispose: MERGED to DONE on the user's yes =="
xagent a idle
check "disposed" "DISPOSED a (claude-a; user)" "$(x dispose --repo "$X_REPO" --lane a --yes 2>&1)"
check "its pane is closed" "pane close w-a:p2" "$(cat "$X_TMP/calls.log")"
check "DONE" "done" "$(x engine tick --repo "$X_REPO" >/dev/null 2>&1; xsec a)"
check "the worktree stays" "wt-a" "$(git -C "$X_REPO" worktree list)"

echo "== dispose: auto-done =="
xlane b 2
x session autodone on --repo "$X_REPO" --lane b >/dev/null
check "the tick disposes of the agent" "DISPOSED b (claude-b; auto)" "$(x engine tick --repo "$X_REPO" 2>&1)"
check "DONE, not CLOSED: auto-close is off" "done" "$(xsec b)"
check "logged for the user" "agent-dispose b" "$(x decide list --session graph)"
x lane node --repo "$X_REPO" --lane b --node impl --status running >/dev/null
check "work again takes the disposal back" "null" "$(xl b .disposed)"

echo "== dispose: a paused merged lane holds before auto-done (finish_owner: user paused) =="
xlane ph 18
x session autodone on --repo "$X_REPO" --lane ph >/dev/null
x engine pause --repo "$X_REPO" --lane ph --text "hold it" >/dev/null
out="$(HERDR_GRAPH_CLOSE_ON_MERGE=off x engine tick --repo "$X_REPO" --lane ph 2>&1)"
check_absent "paused: the tick disposes of nothing" "DISPOSED ph (" "$out"
check "paused: still merged" "merged" "$(xl ph .state)"
check "paused: its agent is kept" "none" "$(xl ph '.disposed.by // "none"')"
out="$(HERDR_GRAPH_CLOSE_ON_MERGE=off x engine resume --repo "$X_REPO" --lane ph 2>&1; HERDR_GRAPH_CLOSE_ON_MERGE=off x engine tick --repo "$X_REPO" --lane ph 2>&1)"
check "resumed: auto-done releases the agent" "DISPOSED ph (claude-ph; auto)" "$out"
check "resumed: done" "done" "$(xl ph .state)"

echo "== dispose: the engine and finish_owner agree (auto-done, auto-close, close-on-merge, paused) =="
# xfo LANE COM: finish_owner (settings only, as the engine asks it) for the lane as its file is now
xfo() {
    # shellcheck disable=SC2016  # the inner script expands its own arguments
    HERDR_GRAPH_CLOSE_ON_MERGE="$2" bash -c '
        HERE="$1/scripts"; . "$HERE/src/common.sh"; . "$HERE/src/state.sh"; . "$HERE/src/afk.sh"; . "$HERE/src/done.sh"
        finish_owner "$(lane_session "" graph)" "$2" "$3" "$4" settings' _ "$PLUGIN" "$X_REPO" "$1" "$(yq -o=json '.' "$X_DIR/$1.yaml")" 2>&1
}
# xagree STATE LANE AD AC COM PZ: the lane, brought to STATE with every setting off, then the settings
# given; one tick moves it on exactly when finish_owner says "engine"
xagree() {
    local st="$1" l="$2" ad="$3" ac="$4" com="$5" pz="$6" fo moved=no want=no
    x session autodone off --repo "$X_REPO" --lane "$l" >/dev/null; x session autoclose off --repo "$X_REPO" --lane "$l" >/dev/null
    HERDR_GRAPH_CLOSE_ON_MERGE=off x engine tick --repo "$X_REPO" --lane "$l" >/dev/null 2>&1
    if [ "$st" = "done" ]; then
        x dispose --repo "$X_REPO" --lane "$l" --yes >/dev/null 2>&1
        HERDR_GRAPH_CLOSE_ON_MERGE=off x engine tick --repo "$X_REPO" --lane "$l" >/dev/null 2>&1
    fi
    check_eq "$l: starts $st" "$st" "$(xl "$l" .state)"
    x session autodone "$ad" --repo "$X_REPO" --lane "$l" >/dev/null; x session autoclose "$ac" --repo "$X_REPO" --lane "$l" >/dev/null
    [ "$pz" = 0 ] || x engine pause --repo "$X_REPO" --lane "$l" --text "hold it" >/dev/null
    fo="$(xfo "$l" "$com")"
    case "$fo" in engine*) want=yes ;; esac
    HERDR_GRAPH_CLOSE_ON_MERGE="$com" x engine tick --repo "$X_REPO" --lane "$l" >/dev/null 2>&1
    [ "$(xl "$l" .state)" = "$st" ] || moved=yes
    check_eq "$l ($st, auto-done $ad, auto-close $ac, close-on-merge $com, paused $pz; finish_owner: $fo): the engine moves it on exactly when finish_owner says engine" "$want" "$moved"
}
i=0
for st in merged "done"; do
    for set in on off; do
        for com in on off; do
            for pz in 0 1; do
                i=$((i + 1))
                xlane "fa$i" "$((40 + i))"
                if [ "$st" = merged ]; then xagree "$st" "fa$i" "$set" off "$com" "$pz"; else xagree "$st" "fa$i" off "$set" "$com" "$pz"; fi
            done
        done
    done
done
unset -f xfo xagree

echo "== dispose: an agent whose pane is closed already is released, and the lane moves to DONE ==" 
# herdr still lists the agent in its recorded pane, but the pane is gone: its close fails with pane_not_found
xlane pg 17
x session autodone on --repo "$X_REPO" --lane pg >/dev/null
jq -c '.pane_close = "fail" | .panes_gone = ["w-pg:p2"]' "$X_TMP/state.json" >"$X_TMP/s.json" && mv "$X_TMP/s.json" "$X_TMP/state.json"
out="$(x engine tick --repo "$X_REPO" 2>&1)"
check "the tick releases it" "DISPOSED pg (claude-pg; auto)" "$out"
check_absent "not held by the failed close" "pane close w-pg:p2 (claude-pg) failed" "$out"
check "the entry is recorded as released, its pane found closed" "pane w-pg:p2 found closed" "$(xl pg '.history[]')"
check "DONE, not stuck in MERGED" "done" "$(xsec pg)"

echo "== dispose: auto-done waits for the feedback loop =="
xlane d 4
x session set --key feedback --value on >/dev/null
x session autodone on --repo "$X_REPO" --lane d >/dev/null
x session set --key pane --value w1:p1 >/dev/null
: >"$X_TMP/calls.log"
out="$(HERDR_GRAPH_NO_SIGNAL=1 x engine tick --repo "$X_REPO" 2>&1)"
check "the tick says why the agent stays" "NOT DISPOSED: feedback due: FEEDBACK d" "$out"
check "as a DO line for the orchestrator" "DO d feedback due: ask the live agents, then write the note" "$out"
check "one feedback-due event reaches the orchestrator" "d/- feedback-due feedback due: ask the live agents" "$(x notify list --session graph)"
check_absent "and no second event for its DO line (double events)" "do-feedback" "$(x notify list --session graph)"
HERDR_GRAPH_NO_SIGNAL=1 x engine tick --repo "$X_REPO" >/dev/null 2>&1
check_eq "still one after the next tick" "1" "$(x notify list --session graph | grep -c 'd/- feedback-due')"
check_absent "nothing is disposed of" "DISPOSED d (" "$out"
check_absent "no pane is closed" "pane close" "$(cat "$X_TMP/calls.log")"
out="$(x dispose --repo "$X_REPO" --lane d 2>&1)"; rc=$?
check_rc "dispose.sh alone refuses too" 6 "$rc"
x feedback add --from orchestrator --lane d --text x >/dev/null
check "after the note the tick disposes of the agent" "DISPOSED d (claude-d; auto)" "$(x engine tick --repo "$X_REPO" 2>&1)"
HERDR_GRAPH_NO_SIGNAL=1 x notify reconcile --session graph >/dev/null 2>&1
check_absent "the note written: the feedback-due event ends at the next reconcile, no reminder after its cause" "d/- feedback-due" "$(x notify list --session graph)"
xlane e 5
x engine tick --repo "$X_REPO" >/dev/null 2>&1
out="$(x dispose --repo "$X_REPO" --lane e --yes 2>&1)"
check "the user's yes still disposes" "DISPOSED e (claude-e; user)" "$out"
check "with a warning that feedback is due" "WARNING: feedback due: FEEDBACK e" "$out"

echo "== dispose: a merged lane that only waits for feedback is not stuck; past the feedback limit auto-done goes on =="
xlane f 6
x session autodone on --repo "$X_REPO" --lane f >/dev/null
HERDR_GRAPH_NO_SIGNAL=1 x engine tick --repo "$X_REPO" >/dev/null 2>&1
check "the lane is merged" "merged" "$(xl f .state)"
out=""
for _ in 1 2; do out="$out$(HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_STUCK=merged=60 HERDR_GRAPH_TEST_SKEW=600 x engine tick --repo "$X_REPO" --lane f 2>&1)"; done
check "at 10 min it waits for feedback, with the time left" "WAIT f waiting for feedback: 20 min left" "$out"
check_absent "no stuck recovery line" "stuck in merged" "$out"
check "no stuck question" "0" "$(xl f '[(.questions // [])[] | select(.kind == "stuck")] | length')"
out="$(HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_STUCK=merged=60 HERDR_GRAPH_TEST_SKEW=1900 x engine tick --repo "$X_REPO" --lane f 2>&1)"
check "past the feedback limit the missing notes are recorded" "DID f feedback time limit passed: the missing notes recorded" "$out"
check "and auto-done disposes of the agent, with no question" "DISPOSED f (claude-f; auto)" "$out"
check "still no stuck question" "0" "$(xl f '[(.questions // [])[] | select(.kind == "stuck")] | length')"

echo "== dispose: a feedback-due event that closed while its cause holds is raised again =="
# auto-done off: the engine never raises the event; the events read the cause themselves
X_EV="$XDG_STATE_HOME/herdr-graph/sessions/graph.events.json"
xev() { jq -r "$1" "$X_EV"; }
xrec() { HERDR_GRAPH_NO_SIGNAL=1 x notify reconcile --session graph "$@" >/dev/null 2>&1; }
xclose() { # lane: its feedback-due event closed 2 minutes ago (as before #758), its cause still holding
    jq -c --arg l "$1" --argjson t "$(($(date +%s) - 120))" '(.open | with_entries(select(.value.lane == $l and .value.reason == "feedback-due"))) as $c
        | .open |= with_entries(select(.key | in($c) | not)) | .sent += ($c | map_values(. + {closed_at: $t}))' "$X_EV" >"$X_EV.new" && mv "$X_EV.new" "$X_EV"; }
xlane m 9
x engine tick --repo "$X_REPO" >/dev/null 2>&1
xrec
check "a merged lane due for feedback has its event without the engine" "m/- feedback-due" "$(x notify list --session graph)"
x notify take --session graph >/dev/null 2>&1
xclose m
check_absent "closed" "m/- feedback-due" "$(x notify list --session graph)"
xrec --full
check "the next tick (a full scan too) raises it again" "true" "$(xev '[.open[] | select(.lane == "m" and .reason == "feedback-due")][0].reraised')"
check "with the reason" "the cause still holds: feedback-due" "$(xev '[.open[] | select(.lane == "m" and .reason == "feedback-due")][0].reraise_why')"
check "the waiter delivers it like a new one" "m/- feedback-due" "$(x notify take --session graph 2>&1)"
check "the event log says it was raised again" "true" "$(jq -r 'select(.lane == "m" and .kind == "opened" and .reason == "feedback-due") | .reraised // empty' "$XDG_STATE_HOME/herdr-graph/events.jsonl" | tail -1)"
xclose m
xrec
check_absent "no flood: raised again once, it waits the merged stuck limit" "m/- feedback-due" "$(x notify list --session graph)"
HERDR_GRAPH_STUCK=merged=0 xrec
check "past that limit it comes again" "m/- feedback-due" "$(x notify list --session graph)"
x feedback add --from orchestrator --lane m --text x >/dev/null
xrec --full
check_absent "the note written: it closes" "m/- feedback-due" "$(x notify list --session graph)"
xrec --full
check_absent "and is not raised again" "m/- feedback-due" "$(x notify list --session graph)"
xlane n 10
x engine tick --repo "$X_REPO" >/dev/null 2>&1
xrec
x notify ack --session graph --lane n --reason feedback-due --note "the user dismissed it: no note for this lane" >/dev/null
xrec --full; xrec
check "a cause the user dismissed is not raised again" "n/- feedback-due feedback due: ask the live agents, then write the note (FEEDBACK n" "$(x notify list --session graph)"
check "it stays acknowledged" "[acknowledged: the user dismissed it" "$(x notify list --session graph | grep 'n/- feedback-due')"
check_absent "nothing to deliver" "n/- feedback-due" "$(x notify take --session graph 2>&1)"
x session set --key feedback --value off >/dev/null

echo "== dispose: an agent entry a stopped start left creating holds auto-done, and the tick says so (Addition 12) =="
xlane g 7
x session autodone on --repo "$X_REPO" --lane g >/dev/null
x session set --key pane --value w1:p1 >/dev/null
(cd "$X_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$X_REPO" --lane g --kind agent --intent --id claude-g >/dev/null)
X_ENT="$(xl g '[.owned[] | select(.kind == "agent" and .status == "creating")][0].n')"
out="$(HERDR_GRAPH_NO_SIGNAL=1 x engine tick --repo "$X_REPO" 2>&1)"
check_absent "nothing is disposed of" "DISPOSED g (" "$out"
check "the tick names the entry, as a DO line for the orchestrator" "DO g confirm-agents claude-g: agent entry $X_ENT is creating" "$out"
check "with how to settle it" "lane.sh own --lane g --kind agent --entry $X_ENT" "$out"
check "the DO line raises an event" "do-confirm-agents" "$(x notify list --session graph)"
check "dispose.sh names the entry number" "claude-g (entry $X_ENT, creating)" "$(x dispose --repo "$X_REPO" --lane g 2>&1)"
x lane own --repo "$X_REPO" --lane g --kind agent --entry "$X_ENT" --failed "a start that stopped" >/dev/null 2>&1
x engine tick --repo "$X_REPO" >/dev/null 2>&1
check "once it is settled, auto-done releases the agent (the tick of that write, or the next)" "auto" "$(xl g '.disposed.by // "none"')"

echo "== dispose: DONE to CLOSED with auto-close =="
xlane c 3
x session autoclose on >/dev/null
out="$(x engine tick --repo "$X_REPO" 2>&1)"
check "a live agent: merged, auto-close waits" "merged" "$(xsec c)"
check_absent "nothing closed" "CLOSED c" "$out"
x session autodone on >/dev/null
out="$(x engine tick --repo "$X_REPO" 2>&1)"
check "with both on it goes to CLOSED" "CLOSED c under auto-close" "$out"
check_absent "never forced" "--force" "$(cat "$X_TMP/calls.log")"
check "CLOSED" "closed" "$(xsec c)"
check "logged" "lane-close c" "$(x decide list --session graph)"
undo="$(x decide list --session graph --json | jq -r '[.[] | select(.class == "lane-close" and .lane == "c")][0].undo')"
check "the undo is restore.sh" "restore.sh --lane c --repo $X_REPO" "$undo"
echo "== restore: CLOSED to DONE, with the worktree and the agent =="
git -C "$X_REPO" worktree remove "$X_TMP/wt-c"
printf '{}' >"$X_TMP/state.json"; : >"$X_TMP/calls.log"
out="$(export CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40; x restore --repo "$X_REPO" --lane c 2>&1)"
check "the worktree is made again from the kept branch" "worktree create --cwd $X_REPO --branch feat/c --path $X_TMP/wt-c" "$(cat "$X_TMP/calls.log")"
check "it is on that branch" "feat/c" "$(git -C "$X_TMP/wt-c" branch --show-current)"
# it resumes in a tab of its own made with the lane-agent mark (the stub gives its root pane w-new1:p12), never in the workspace root pane
check "the agent resumes its recorded session" "agent start claude-c --kind claude --pane w-new1:p12 -- --resume sess-c --settings {\"idleCompaction\":false,\"env\":{\"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE\":\"\"}}" "$(cat "$X_TMP/calls.log")"
check_absent "an inherited override never reaches the restored agent" "inherited CLAUDE_AUTOCOMPACT_PCT_OVERRIDE" "$(cat "$X_TMP/calls.log")"
check "and says so" "AGENT claude-c (claude, session sess-c)" "$out"
check "DONE" "done" "$(xsec c)"
x cleanup check --repo "$X_REPO" --lane c >/dev/null 2>&1
check "auto-close does not take it again" "done" "$(xsec c)"

skill="$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "skill auto-close: restore.sh brings a lane back" 'restore.sh" --lane L --repo R' "$skill"
check_absent "skill auto-close: not lane.sh restore" "lane.sh restore\` brings" "$skill"

rm -rf "$X_TMP"
unset XDG_CONFIG_HOME
unset -f x xl xsec xagent xlane
