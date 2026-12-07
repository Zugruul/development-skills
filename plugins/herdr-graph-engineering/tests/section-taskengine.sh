#!/usr/bin/env bash
# section-taskengine.sh -- sourced by run-tests.sh; do not run standalone.
# Engine fixes found by the first task lanes: a prepared brief (lane.sh new --brief) reaches the
# first agent node also in a lane that is not queued, with --pattern or --pattern-file; a new agent
# on the folder trust dialog is one NEEDS YOU item with its pane, and gets its brief once past it.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

K_TMP="$(mktemp -d)"
K_REPO="$K_TMP/repo"
git init -q -b main "$K_REPO" && git -C "$K_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
K_BIN="$K_TMP/bin" && mkdir -p "$K_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$K_BIN/$k"; chmod +x "$K_BIN/$k"; done
ks() { local s="$1"; shift; (cd "$K_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$K_TMP/config" XDG_STATE_HOME="$K_TMP/state" PATH="$FIX/stub-herdr:$K_BIN:$PATH" HERDR_STUB_DIR="$K_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_RESTORE_WAIT=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
kst() { printf '%s' "$1" >"$K_TMP/state.json"; : >"$K_TMP/calls.log"; }
kown() { (cd "$K_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$K_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$K_REPO" >/dev/null); }
kst '{}'

echo "== engine fix 2: a prepared brief reaches the first agent node of a lane that is not queued =="
printf 'The prepared brief: download the models to the empty folder first.\n' >"$K_TMP/brief.md"
printf 'when: "A hand-made graph."\ninputs: [idea]\nnodes:\n  work:\n    agent: implementer\n    access: write\n    brief: "{idea}"\ndone:\n  - report\n' >"$K_TMP/one.yaml"
out="$(ks lane new --repo "$K_REPO" --lane pf --pattern-file "$K_TMP/one.yaml" --idea "the idea only" --gate true --branch feat/pf --brief "$K_TMP/brief.md" 2>&1)"
check "lane.sh new takes --brief without --queued" "LANE pf" "$out"
kown pf
ks engine start --repo "$K_REPO" --lane pf --node work >/dev/null 2>&1
brief="$(jq -r '.agents["claude-pf-work"].last_prompt // ""' "$K_TMP/state.json")"
check "the agent gets the prepared brief" "The prepared brief: download the models" "$brief"
ks lane new --repo "$K_REPO" --lane pp --pattern solo --idea "the solo idea" --gate true --branch feat/pp --brief "$K_TMP/brief.md" >/dev/null 2>&1
kown pp
kst '{}'
ks engine start --repo "$K_REPO" --lane pp --node impl >/dev/null 2>&1
check "also with a shipped pattern" "The prepared brief: download the models" "$(jq -r '.agents["claude-pp-impl"].last_prompt // ""' "$K_TMP/state.json")"
check "a missing brief file is refused at lane start" "NO FILE: --brief" "$(ks lane new --repo "$K_REPO" --lane px --pattern solo --idea x --gate true --branch feat/px --brief "$K_TMP/nope.md" 2>&1)"
rm -f "$K_TMP/brief.md"
kst '{}'
ks lane new --repo "$K_REPO" --lane pg --pattern solo --idea "the gone idea" --gate true --branch feat/pg --brief "$K_TMP/brief2.md" >/dev/null 2>&1 || true
printf 'A brief that is removed after the lane started.\n' >"$K_TMP/brief2.md"
ks lane new --repo "$K_REPO" --lane pg --pattern solo --idea "the gone idea" --gate true --branch feat/pg --brief "$K_TMP/brief2.md" >/dev/null 2>&1
rm -f "$K_TMP/brief2.md"
kown pg
ks engine start --repo "$K_REPO" --lane pg --node impl >/dev/null 2>&1
check "the brief is kept with the lane: a removed file still reaches the agent" "A brief that is removed after the lane started." "$(jq -r '.agents["claude-pg-impl"].last_prompt // ""' "$K_TMP/state.json")"

echo "== engine fix 3: a new agent on the folder trust dialog is one NEEDS YOU item, then gets its brief =="
ks session set --key pane --value w1:p1 >/dev/null
ks session set --key orchestrator --value graph >/dev/null
ks lane new --repo "$K_REPO" --lane tr --pattern solo --idea "the trust idea" --gate true --branch feat/tr --owner graph >/dev/null 2>&1
kown tr
kst '{"start": "not_ready"}'
out="$(ks engine start --repo "$K_REPO" --lane tr --node impl 2>&1)"
check "the start waits on the trust dialog" "WAIT tr claude-tr-impl waits on the folder trust dialog in pane" "$out"
TL="$(ks lane show --repo "$K_REPO" --lane tr --json)"
check "the node does not count as started" "waiting" "$(jq -r '.nodes.impl.status' <<<"$TL")"
check "the node keeps the agent" "claude-tr-impl" "$(jq -r '.nodes.impl.trust.agent // ""' <<<"$TL")"
check "the agent stays the lane's" "owned" "$(jq -r '[.owned[] | select(.kind == "agent" and .name == "claude-tr-impl")][-1].status' <<<"$TL")"
needs="$(ks session show --json | jq -c '[.needs[] | select(.lane == "tr")]')"
check "one NEEDS YOU item about the trust dialog" "trust dialog" "$(jq -r '.[0].text // ""' <<<"$needs")"
check "with the pane" "$(jq -r '.agents["claude-tr-impl"].pane_id' "$K_TMP/state.json")" "$(jq -r '.[0].text // ""' <<<"$needs")"
ks engine start --repo "$K_REPO" --lane tr --node impl >/dev/null 2>&1
check "a second try while it waits adds no second item" "1" "$(ks session show --json | jq '[.needs[] | select(.lane == "tr")] | length')"
check "and starts no second agent" "1" "$(grep -c 'agent start claude-tr-impl' "$K_TMP/calls.log")"
check_absent "and sends no brief yet" "the trust idea" "$(jq -r '.agents["claude-tr-impl"].last_prompt // ""' "$K_TMP/state.json")"
jq '.agents["claude-tr-impl"].agent_status = "idle" | .agents["claude-tr-impl"].screen = "" | .start = "ok"' "$K_TMP/state.json" >"$K_TMP/s.json" && mv "$K_TMP/s.json" "$K_TMP/state.json"
out="$(ks engine start --repo "$K_REPO" --lane tr --node impl 2>&1)"
check "past the dialog the node starts with that agent" "STARTED tr impl claude-tr-impl" "$out"
check "the brief is sent once" "the trust idea" "$(jq -r '.agents["claude-tr-impl"].last_prompt // ""' "$K_TMP/state.json")"
check "the trust mark is gone" "null running" "$(ks lane show --repo "$K_REPO" --lane tr --json | jq -r '"\(.nodes.impl.trust) \(.nodes.impl.status)"')"

rm -rf "${K_TMP:?}"
