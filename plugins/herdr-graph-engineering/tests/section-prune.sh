#!/usr/bin/env bash
# section-prune.sh -- sourced by run-tests.sh; do not run standalone.
# Prune (on by default): a running lane keeps one finished agent, the one of the farthest node reached
# (the node that started last), any whose node still runs, is blocked or asks, and a retry target's while its edge can still fire; the others are disposed of
# with their kind and session id recorded, and reopen.sh brings one back. A retry whose node's
# previous agent still holds the name gives that finished agent the new brief; a working one waits.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

P_TMP="$(mktemp -d)"
P_REPO="$P_TMP/repo"
git init -q -b main "$P_REPO" && git -C "$P_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
P_DIR="$P_REPO/.git/herdr-graph"
P_BIN="$P_TMP/bin" && mkdir -p "$P_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$P_BIN/$k"; chmod +x "$P_BIN/$k"; done
# the suite turns prune off for the other sections (HERDR_GRAPH_PRUNE): here it is on, its default
pr() { local s="$1"; shift; (cd "$P_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_PRUNE XDG_CONFIG_HOME="$P_TMP/config" PATH="$FIX/stub-herdr:$P_BIN:$PATH" HERDR_STUB_DIR="$P_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_START_WAIT=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
# lane.sh as the engine's own write: no tick starts a node before the test does
pn() { (cd "$P_REPO" && env -u HERDR_PANE_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$P_REPO" >/dev/null 2>&1); }
pl() { yq -r "$2" "$P_DIR/$1.yaml"; }
pagent() { # name pane status: the agent as herdr lists it
    jq --arg n "$1" --arg p "$2" --arg s "$3" '.agents[$n] = {name: $n, pane_id: $p, tab_id: ($p | sub(":p"; ":t")), workspace_id: ($p | split(":")[0]),
        agent: ($n | split("-")[0]), agent_status: $s, cwd: "/w", agent_session: {kind: "id", value: "sess-\($n)"}}' "$P_TMP/state.json" >"$P_TMP/s.tmp" && mv "$P_TMP/s.tmp" "$P_TMP/state.json"
}
printf '{"tabs": {"w-p:t1": {"tab_id": "w-p:t1", "workspace_id": "w-p"}}}' >"$P_TMP/state.json"
: >"$P_TMP/calls.log"

# a preview lane: plan, review, approve (human), impl, impl-review
pr lane new --repo "$P_REPO" --lane p --pattern preview --idea "build p" --gate true --branch feat/p --owner graph >/dev/null
pn own --lane p --kind worktree --id x --workspace w-p --path "$P_REPO"
pn own --lane p --kind tab --id w-p:t1 --workspace w-p
pagent claude-p-plan w-p:p1 idle
pn node --lane p --node plan --status running --agent claude-p-plan
pn node --lane p --node plan --status "done" --result pass
pagent codex-p-review w-p:p2 idle
pn node --lane p --node review --status running --agent codex-p-review
pn node --lane p --node review --status "done" --result pass
pn node --lane p --node approve --status "done" --result pass
pagent claude-p-impl w-p:p3 working
pn node --lane p --node impl --status running --agent claude-p-impl
yq -i '.nodes.plan.run = "100-1" | .nodes.review.run = "200-1" | .nodes.impl.run = "300-1"' "$P_DIR/p.yaml"

echo "== prune: which agents a running lane keeps =="
check "the agents are the lane's own" "claude-p-plan codex-p-review claude-p-impl" "$(pl p '[.owned[] | select(.kind == "agent") | .name] | join(" ")')"
check "PRUNE is on by default" "PRUNE on (default)" "$(pr session prune status)"
out="$(pr prune --repo "$P_REPO" --lane p --dry-run 2>&1)"
check "the approved plan's agent goes once impl runs" "WOULD PRUNE p claude-p-plan (node plan)" "$out"
check "and so does the finished reviewer: one agent per lane" "WOULD PRUNE p codex-p-review (node review)" "$out"
check "the farthest node's agent stays" "KEEP p claude-p-impl" "$out"
pagent claude-p-plan w-p:p1 working
check "a working agent is never pruned" "KEEP p claude-p-plan (node plan, working)" "$(pr prune --repo "$P_REPO" --lane p --dry-run 2>&1)"
pagent claude-p-plan w-p:p1 blocked
check "nor a blocked one" "KEEP p claude-p-plan (node plan, blocked)" "$(pr prune --repo "$P_REPO" --lane p --dry-run 2>&1)"
pagent claude-p-plan w-p:p1 idle

echo "== prune: the setting and the owner =="
pr session prune off --repo "$P_REPO" --lane p >/dev/null
out="$(pr prune --repo "$P_REPO" --lane p 2>&1)"; rc=$?
check_rc "off for the lane: refused" 6 "$rc"
check "and says why" "prune is off for this lane (off (lane))" "$out"
check_absent "the tick prunes nothing while it is off" "pruned" "$(pr engine tick --repo "$P_REPO" --lane p 2>&1)"
pr session prune clear --repo "$P_REPO" --lane p >/dev/null
yq -i '.owner = "other"' "$P_DIR/p.yaml"
out="$(pr prune --repo "$P_REPO" --lane p 2>&1)"; rc=$?
check_rc "another orchestrator's lane: refused" 6 "$rc"
check "and says whose" "belongs to orchestrator other" "$out"
yq -i '.owner = "graph"' "$P_DIR/p.yaml"
check_absent "no pane was closed" "pane close" "$(cat "$P_TMP/calls.log")"

echo "== prune: the tick disposes of the superseded agent, recoverably =="
# the feedback loop is on and the lane has no note yet: the done plan and review still go
pr session set --key feedback --value on >/dev/null
check "feedback is due for the lane" "FEEDBACK p" "$(pr feedback due --lane p 2>&1)"
out="$(pr engine tick --repo "$P_REPO" --lane p 2>&1)"
check_absent "the feedback loop does not hold the prune" "feedback due" "$out"
pr session set --key feedback --value off >/dev/null
check "the tick prunes it" "DID p pruned claude-p-plan (node plan)" "$out"
check "its pane is closed" "pane close w-p:p1" "$(cat "$P_TMP/calls.log")"
check "and its tab" "tab close w-p:t1" "$(cat "$P_TMP/calls.log")"
check "the tab entry is released" "released" "$(pl p '.owned[] | select(.kind == "tab" and .name == "w-p:t1") | .status')"
check "the agent entry is released" "released" "$(pl p '.owned[] | select(.kind == "agent" and .name == "claude-p-plan") | .status')"
check "its kind and session id stay on the lane" "claude sess-claude-p-plan plan" "$(pl p '.agents["claude-p-plan"] | "\(.kind) \(.session) \(.node)"')"
check "the finished reviewer too" "DID p pruned codex-p-review (node review)" "$out"
check_absent "the implementer's pane stays" "pane close w-p:p3" "$(cat "$P_TMP/calls.log")"

echo "== prune: the next node replaces the finished implementer once no edge can send work back =="
pagent claude-p-impl w-p:p3 idle
pn node --lane p --node impl --status "done" --result pass
pagent claude-p-impl-review w-p:p4 idle
pn node --lane p --node impl-review --status running --agent claude-p-impl-review
yq -i '.nodes["impl-review"].run = "400-1"' "$P_DIR/p.yaml"
check "the implementer stays while impl-review can still ask for changes" "KEEP p claude-p-impl (node impl" "$(pr prune --repo "$P_REPO" --lane p --dry-run 2>&1)"
pn node --lane p --node impl-review --status "done" --result pass
pn node --lane p --node tests --status "done" --result pass
out="$(pr prune --repo "$P_REPO" --lane p 2>&1)"
check "the implementer goes once impl-review and the tests passed" "PRUNED p claude-p-impl (node impl)" "$out"
check "with how to reopen it" "reopen.sh --lane p --agent claude-p-impl" "$out"
check_absent "the current reviewer stays" "claude-p-impl-review" "$out"
check "one agent of the lane is left live" "[claude-p-impl-review]" "$(jq -r '"[" + ([.agents[] | select(.workspace_id == "w-p") | .name] | join(" ")) + "]"' "$P_TMP/state.json")"
# one agent per node: an older agent of impl-review goes, the node's current one stays
pagent claude-p-impl-review-old w-p:p5 idle
pn own --lane p --kind agent --id claude-p-impl-review-old --pane w-p:p5
yq -i '.agents["claude-p-impl-review-old"].node = "impl-review"' "$P_DIR/p.yaml"
out="$(pr prune --repo "$P_REPO" --lane p --dry-run 2>&1)"
check "an older agent of the same node goes" "WOULD PRUNE p claude-p-impl-review-old (node impl-review)" "$out"
check "the node's newest agent stays" "KEEP p claude-p-impl-review (node impl-review" "$out"
pr prune --repo "$P_REPO" --lane p >/dev/null 2>&1

echo "== reopen: a pruned agent comes back with its chat =="
: >"$P_TMP/calls.log"
out="$(export CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40; pr reopen --repo "$P_REPO" --lane p --agent claude-p-plan 2>&1)"
check "reopened" "REOPENED p claude-p-plan (claude, session sess-claude-p-plan" "$out"
check "in a new tab of the lane's workspace" "tab create --workspace w-p" "$(cat "$P_TMP/calls.log")"
check "the reopened agent carries the lane-agent mark (data requests)" "--env HERDR_GRAPH_LANE_AGENT=1" "$(grep "tab create" "$P_TMP/calls.log")"
check "resuming its session" "agent start claude-p-plan --kind claude --pane w-p:p12 -- --resume sess-claude-p-plan --settings {\"idleCompaction\":false,\"env\":{\"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE\":\"\"}}" "$(cat "$P_TMP/calls.log")"
check_absent "an inherited override never reaches the reopened agent" "inherited CLAUDE_AUTOCOMPACT_PCT_OVERRIDE" "$(cat "$P_TMP/calls.log")"
check "recorded as the lane's, reopened" "owned reopened" "$(pl p '[.owned[] | select(.kind == "agent" and .name == "claude-p-plan")][-1] | "\(.status) \(.owned_by)"')"
check "prune leaves a reopened agent alone" "KEEP p claude-p-plan" "$(pr prune --repo "$P_REPO" --lane p --dry-run 2>&1)"
check "a live agent is not started twice" "ALREADY LIVE claude-p-plan" "$(pr reopen --repo "$P_REPO" --lane p --agent claude-p-plan 2>&1)"
out="$(pr reopen --repo "$P_REPO" --lane p --agent nobody 2>&1)"; rc=$?
check_rc "an agent the lane never recorded" 6 "$rc"
check "says which it recorded" "NOTHING TO REOPEN" "$out"

echo "== retry: the node's previous agent still holds the name =="
pr lane new --repo "$P_REPO" --lane r --pattern solo --idea "build r" --gate true --branch feat/r >/dev/null
pn own --lane r --kind worktree --id x --workspace w-r --path "$P_REPO"
check "the first run starts" "STARTED r impl claude-r-impl" "$(pr engine start --repo "$P_REPO" --lane r --node impl 2>&1)"
pn node --lane r --node impl --status "done" --result pass
pn node --lane r --node impl --status waiting
jq '.agents["claude-r-impl"].agent_status = "working"' "$P_TMP/state.json" >"$P_TMP/s.tmp" && mv "$P_TMP/s.tmp" "$P_TMP/state.json"
check "a working previous agent: the retry waits" "WAIT r the previous agent claude-r-impl is working" "$(pr engine start --repo "$P_REPO" --lane r --node impl 2>&1)"
jq '.agents["claude-r-impl"].agent_status = "idle"' "$P_TMP/state.json" >"$P_TMP/s.tmp" && mv "$P_TMP/s.tmp" "$P_TMP/state.json"
: >"$P_TMP/calls.log"
out="$(pr engine start --repo "$P_REPO" --lane r --node impl 2>&1)"; rc=$?
check_rc "the retry starts" 0 "$rc"
check "with the same name, no agent_name_taken" "STARTED r impl claude-r-impl" "$out"
check_absent "the finished agent is kept: no second start" "agent start claude-r-impl" "$(cat "$P_TMP/calls.log")"
check "it gets the new brief" "agent prompt claude-r-impl" "$(cat "$P_TMP/calls.log")"
check "its entry stays owned" "owned" "$(pl r '[.owned[] | select(.kind == "agent") | .status] | join(" ")')"


echo "== start: a long lane name keeps the node in each agent name =="
LL=implement-the-login-form
pr lane new --repo "$P_REPO" --lane "$LL" --pattern pair --idea "build l" --gate true --branch feat/l >/dev/null
pn own --lane "$LL" --kind worktree --id x --workspace w-l --path "$P_REPO"
out="$(pr engine start --repo "$P_REPO" --lane "$LL" --node impl 2>&1)"
ln_impl="$(awk '/^STARTED/ {print $4}' <<<"$out")"
check "the implementer's name ends with its node" "-impl" "${ln_impl: -5}"
check "and fits in 32 characters" "yes" "$([ "${#ln_impl}" -le 32 ] && [ -n "$ln_impl" ] && echo yes || echo "no (${ln_impl})")"
pn node --lane "$LL" --node impl --status "done" --result pass
pn node --lane "$LL" --node tests --status "done" --result pass
: >"$P_TMP/calls.log"
out="$(pr engine start --repo "$P_REPO" --lane "$LL" --node review 2>&1)"
ln_rev="$(awk '/^STARTED/ {print $4}' <<<"$out")"
check "the reviewer's name ends with its node" "-review" "${ln_rev: -7}"
check "the two names differ" "yes" "$([ -n "$ln_rev" ] && [ "$ln_rev" != "$ln_impl" ] && echo yes || echo "no ($ln_impl, $ln_rev)")"
check "the reviewer is a new agent" "agent start $ln_rev" "$(cat "$P_TMP/calls.log")"
check_absent "the implementer never gets the review brief" "agent prompt $ln_impl" "$(cat "$P_TMP/calls.log")"

echo "== start: a retry reuses only the node's own previous agent =="
pr lane new --repo "$P_REPO" --lane r3 --pattern solo --idea "build r3" --gate true --branch feat/r3 >/dev/null
pn own --lane r3 --kind worktree --id x --workspace w-r3 --path "$P_REPO"
pn own --lane r3 --kind tab --id w-r3:t1 --workspace w-r3
# an owned agent with the node's name, but the node never ran with it
pagent claude-r3-impl w-r3:p1 idle
pn own --lane r3 --kind agent --id claude-r3-impl --pane w-r3:p1
: >"$P_TMP/calls.log"
out="$(pr engine start --repo "$P_REPO" --lane r3 --node impl 2>&1)"
check "an agent that is not the node's previous one gets no brief: its pane is closed" "pane close w-r3:p1" "$(cat "$P_TMP/calls.log")"
check "the brief goes to a fresh agent in a new pane" "agent start claude-r3-impl --kind claude --pane w-r3:p12" "$(cat "$P_TMP/calls.log")"
check "it is disposed of and a fresh one starts" "DID r3 disposed of claude-r3-impl (pane w-r3:p1): node impl did not run with it last; a fresh one starts" "$out"
check "the fresh agent starts" "STARTED r3 impl claude-r3-impl" "$out"


echo "== prune: a retry target's agent stays while its edge can still fire =="
pr lane new --repo "$P_REPO" --lane sd --pattern pair --idea "build sd" --gate true --branch feat/sd --owner graph >/dev/null
pn own --lane sd --kind worktree --id x --workspace w-sd --path "$P_REPO"
pagent claude-sd-impl w-sd:p1 idle
pn node --lane sd --node impl --status running --agent claude-sd-impl
pn node --lane sd --node impl --status "done" --result pass
pn node --lane sd --node tests --status "done" --result pass
pagent codex-sd-review w-sd:p2 idle
pn node --lane sd --node review --status running --agent codex-sd-review
yq -i '.nodes.impl.run = "100-1" | .nodes.review.run = "200-1"' "$P_DIR/sd.yaml"
# the orchestrator writes the lane's feedback note while the lane is still reviewing
pr session set --key feedback --value on >/dev/null
pr feedback add --from orchestrator --lane sd --text "a note" >/dev/null
check "the note is written: feedback is no longer due" "1" "$(pr feedback due --lane sd >/dev/null 2>&1; echo $?)"
check "the implementer stays while the review can still ask for changes" "KEEP sd claude-sd-impl" "$(pr prune --repo "$P_REPO" --lane sd --dry-run 2>&1)"
check_absent "the tick does not prune it" "pruned claude-sd-impl" "$(pr engine tick --repo "$P_REPO" --lane sd 2>&1)"
check "its entry stays owned" "owned" "$(pl sd '[.owned[] | select(.kind == "agent" and .name == "claude-sd-impl")][-1].status')"
pagent codex-sd-review w-sd:p2 idle
pn node --lane sd --node review --status "done" --result pass
check "once the review passed, no edge can send work back: it goes" "WOULD PRUNE sd claude-sd-impl" "$(pr prune --repo "$P_REPO" --lane sd --dry-run 2>&1)"
pr session set --key feedback --value off >/dev/null

echo "== dispose: --superseded has its caller =="
# engine.sh start disposes of an agent that holds the node's name but is not the node's previous agent
check "engine.sh start is the caller of dispose.sh --superseded" "dispose.sh\" --repo \"\$r\" --lane \"\$n\" --superseded --entry" "$(cat "$PLUGIN/scripts/engine.sh")"
echo "== prune: a lane keeps one pair, the working agent and one reviewer =="
pr lane new --repo "$P_REPO" --lane q --pattern preview --idea "build q" --gate true --branch feat/q --owner graph >/dev/null
pn own --lane q --kind worktree --id x --workspace w-q --path "$P_REPO"
for a in plan:claude-q-plan:1 review:codex-q-review:2 impl:claude-q-impl:3 impl-review:codex-q-impl-review:4; do
    IFS=: read -r qn qa qp <<<"$a"
    pagent "$qa" "w-q:p$qp" idle
    pn node --lane q --node "$qn" --status running --agent "$qa"
    pn node --lane q --node "$qn" --status "done" --result pass
    [ "$qn" != review ] || pn node --lane q --node approve --status "done" --result pass
done
pn node --lane q --node impl-review --status running
yq -i '.nodes.plan.run = "100-1" | .nodes.review.run = "200-1" | .nodes.impl.run = "300-1" | .nodes["impl-review"].run = "400-1"' "$P_DIR/q.yaml"
out="$(pr prune --repo "$P_REPO" --lane q --dry-run 2>&1)"
check "the approved planner goes" "WOULD PRUNE q claude-q-plan (node plan)" "$out"
check "and the plan reviewer" "WOULD PRUNE q codex-q-review (node review)" "$out"
check "the implementer stays" "KEEP q claude-q-impl (node impl" "$out"
check "with its reviewer" "KEEP q codex-q-impl-review (node impl-review" "$out"
check "only impl and impl-review stay" "2" "$(grep -c '^KEEP' <<<"$out")"
# the review asks for changes: impl runs again, and the same reviewer stays to review the fix
pn node --lane q --node impl-review --status "done" --result changes
pn node --lane q --node impl --status running
yq -i '.nodes.impl.run = "500-1"' "$P_DIR/q.yaml"
out="$(pr prune --repo "$P_REPO" --lane q --dry-run 2>&1)"
check "a retry of impl keeps its reviewer" "KEEP q codex-q-impl-review (node impl-review" "$out"
check "still only the pair" "2" "$(grep -c '^KEEP' <<<"$out")"

rm -rf "$P_TMP"
