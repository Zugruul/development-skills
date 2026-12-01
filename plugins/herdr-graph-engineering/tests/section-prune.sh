#!/usr/bin/env bash
# section-prune.sh -- sourced by run-tests.sh; do not run standalone.
# Prune (on by default): a running lane keeps one finished agent, the one of the farthest node reached
# (the node that started last), and any whose node still runs, is blocked or asks; the others are disposed of
# with their kind and session id recorded, and reopen.sh brings one back. A retry whose node's
# previous agent still holds the name disposes of that finished agent before it starts.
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
out="$(pr engine tick --repo "$P_REPO" --lane p 2>&1)"
check "the tick prunes it" "DID p pruned claude-p-plan (node plan)" "$out"
check "its pane is closed" "pane close w-p:p1" "$(cat "$P_TMP/calls.log")"
check "and its tab" "tab close w-p:t1" "$(cat "$P_TMP/calls.log")"
check "the tab entry is released" "released" "$(pl p '.owned[] | select(.kind == "tab" and .name == "w-p:t1") | .status')"
check "the agent entry is released" "released" "$(pl p '.owned[] | select(.kind == "agent" and .name == "claude-p-plan") | .status')"
check "its kind and session id stay on the lane" "claude sess-claude-p-plan plan" "$(pl p '.agents["claude-p-plan"] | "\(.kind) \(.session) \(.node)"')"
check "the finished reviewer too" "DID p pruned codex-p-review (node review)" "$out"
check_absent "the implementer's pane stays" "pane close w-p:p3" "$(cat "$P_TMP/calls.log")"

echo "== prune: the next node replaces the finished implementer =="
pagent claude-p-impl w-p:p3 idle
pn node --lane p --node impl --status "done" --result pass
pagent claude-p-impl-review w-p:p4 idle
pn node --lane p --node impl-review --status running --agent claude-p-impl-review
yq -i '.nodes["impl-review"].run = "400-1"' "$P_DIR/p.yaml"
out="$(pr prune --repo "$P_REPO" --lane p 2>&1)"
check "the implementer goes once impl-review starts" "PRUNED p claude-p-impl (node impl)" "$out"
check "with how to reopen it" "reopen.sh --lane p --agent claude-p-impl" "$out"
check_absent "the current reviewer stays" "claude-p-impl-review" "$out"
check "one agent of the lane is left live" "[claude-p-impl-review]" "$(jq -r '"[" + ([.agents[] | select(.workspace_id == "w-p") | .name] | join(" ")) + "]"' "$P_TMP/state.json")"

echo "== reopen: a pruned agent comes back with its chat =="
: >"$P_TMP/calls.log"
out="$(pr reopen --repo "$P_REPO" --lane p --agent claude-p-plan 2>&1)"
check "reopened" "REOPENED p claude-p-plan (claude, session sess-claude-p-plan" "$out"
check "in a new tab of the lane's workspace" "tab create --workspace w-p" "$(cat "$P_TMP/calls.log")"
check "resuming its session" "agent start claude-p-plan --kind claude --pane w-p:p12 -- --resume sess-claude-p-plan" "$(cat "$P_TMP/calls.log")"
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
check "the finished agent was disposed of first" "pane close w-r:p12" "$(cat "$P_TMP/calls.log")"
check "before the new start" "pane close w-r:p12|agent start claude-r-impl" "$(grep -E '^(pane close|agent start)' "$P_TMP/calls.log" | paste -sd '|' -)"
check "the old entry released, the new one owned" "released owned" "$(pl r '[.owned[] | select(.kind == "agent") | .status] | join(" ")')"

rm -rf "$P_TMP"
