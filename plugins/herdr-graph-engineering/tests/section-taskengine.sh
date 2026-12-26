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

check "the trust item is gone once the agent is past the dialog" "0" "$(ks session show --json | jq '[.needs[] | select(.lane == "tr")] | length')"

echo "== engine fix 3b: a standing trust answer for this repository answers the dialog itself =="
ks lane new --repo "$K_REPO" --lane ts --pattern solo --idea "the standing idea" --gate true --branch feat/ts --owner graph >/dev/null 2>&1
kown ts
ks session add --list standing --text "trust lane worktrees and clones of this repository" --repo "$K_REPO" >/dev/null
kst '{"start": "not_ready"}'
out="$(ks engine start --repo "$K_REPO" --lane ts --node impl 2>&1)"
check "the engine answers the trust dialog" "DID ts answered the folder trust dialog of claude-ts-impl in pane" "$out"
check "with Enter in the agent's pane" "$(jq -r '.agents["claude-ts-impl"].pane_id' "$K_TMP/state.json")|enter" "$(jq -r '[.sent[] | select(.keys != null)][-1] | "\(.pane)|\(.keys)"' "$K_TMP/state.json")"
check "no NEEDS YOU item for it" "0" "$(ks session show --json | jq '[.needs[] | select(.lane == "ts")] | length')"
check "the node keeps the agent for the next start" "claude-ts-impl" "$(ks lane show --repo "$K_REPO" --lane ts --json | jq -r '.nodes.impl.trust.agent // ""')"
# the agent still shows the dialog on the next start (blocked): answered again, no second agent
out="$(ks engine start --repo "$K_REPO" --lane ts --node impl 2>&1)"
check "an agent still on the dialog is answered from the standing answer" "DID ts answered the folder trust dialog of claude-ts-impl" "$out"
check "and no second agent starts" "1" "$(grep -c 'agent start claude-ts-impl' "$K_TMP/calls.log")"
jq '.agents["claude-ts-impl"].agent_status = "idle" | .agents["claude-ts-impl"].screen = "" | .start = "ok"' "$K_TMP/state.json" >"$K_TMP/s.json" && mv "$K_TMP/s.json" "$K_TMP/state.json"
check "past the dialog the brief goes out" "STARTED ts impl claude-ts-impl" "$(ks engine start --repo "$K_REPO" --lane ts --node impl 2>&1)"
# a standing answer for another repository does not count
ks lane new --repo "$K_REPO" --lane tn --pattern solo --idea "x" --gate true --branch feat/tn --owner graph >/dev/null 2>&1
kown tn
ks session del --list standing --id "$(ks session show --json | jq -r '.standing[0].id')" >/dev/null
check "the standing answer is removed" "0" "$(ks session show --json | jq '.standing | length')"
ks session add --list standing --text "trust lane worktrees of the other repository" --repo "$K_TMP/other" >/dev/null
kst '{"start": "not_ready"}'
check "a standing answer for another repository: the user is asked" "WAIT tn claude-tn-impl waits on the folder trust dialog" "$(ks engine start --repo "$K_REPO" --lane tn --node impl 2>&1)"

echo "== engine fix 3b: the standing trust answer presses nothing in another dialog =="
ks session del --list standing --id "$(ks session show --json | jq -r '.standing[0].id')" >/dev/null
ks session add --list standing --text "trust lane worktrees and clones of this repository" --repo "$K_REPO" >/dev/null
K_PERM=$'Bash command\n  npm publish\nDo you want to proceed?\n ❯ 1. Yes\n   2. No'
kkeys() { jq -r '[.sent[]? | select(.keys != null)] | length' "$K_TMP/state.json"; }
kscreen() { jq --arg a "$1" --arg s "$2" '.agents[$a].screen = $s | .agents[$a].agent_status = "blocked"' "$K_TMP/state.json" >"$K_TMP/s.json" && mv "$K_TMP/s.json" "$K_TMP/state.json"; }
kneeds() { ks session show --json | jq -r --arg l "$1" '[.needs[] | select(.lane == $l) | .text] | join("\n")'; }
klane() { ks lane new --repo "$K_REPO" --lane "$1" --pattern solo --idea "x" --gate true --branch "feat/$1" --owner graph >/dev/null 2>&1; kown "$1"; }
# the first start: the agent is not ready, on a permission prompt
klane tp
kst "$(jq -cn --arg s "$K_PERM" '{start: "not_ready", start_screen: $s}')"
out="$(ks engine start --repo "$K_REPO" --lane tp --node impl 2>&1)"
check_eq "a permission prompt at the start: no key" "0" "$(kkeys)"
check "it waits on a dialog" "WAIT tp claude-tp-impl waits on a dialog in pane" "$out"
check_absent "it does not name the trust dialog" "trust" "$out$(kneeds tp)"
check "one NEEDS YOU item with the pane" "waits on a dialog in pane $(jq -r '.agents["claude-tp-impl"].pane_id' "$K_TMP/state.json")" "$(kneeds tp)"
# the next start, after the trust dialog was answered: now a permission prompt is open
klane tq
kst '{"start": "not_ready"}'
ks engine start --repo "$K_REPO" --lane tq --node impl >/dev/null 2>&1
check_eq "the trust dialog is answered" "1" "$(kkeys)"
kscreen claude-tq-impl "$K_PERM"
out="$(ks engine start --repo "$K_REPO" --lane tq --node impl 2>&1)"
check_eq "a permission prompt after it: no more key" "1" "$(kkeys)"
check "it waits on a dialog too" "WAIT tq claude-tq-impl waits on a dialog in pane" "$out"
check_absent "nor names the trust dialog" "trust" "$out$(kneeds tq)"
ks engine start --repo "$K_REPO" --lane tq --node impl >/dev/null 2>&1
check_eq "one NEEDS YOU item, also after one more start" "1" "$(ks session show --json | jq '[.needs[] | select(.lane == "tq")] | length')"
# what the old dialog left on the screen, a text that names it, the choice "No", and no screen: no key
for K_SCR in "$(printf 'Quick safety check: one you trust?\n ❯ 1. Yes, I trust this folder\n%s' "$K_PERM")" \
    "$(printf 'echo "Quick safety check: Yes, I trust this folder"\n%s' "$K_PERM")" \
    "$(printf 'Quick safety check: one you trust?\n   1. Yes, I trust this folder\n ❯ 2. No, exit')" ""; do
    kscreen claude-tq-impl "$K_SCR"
    ks engine start --repo "$K_REPO" --lane tq --node impl >/dev/null 2>&1
    check_eq "no key for the screen: $(tail -1 <<<"$K_SCR")" "1" "$(kkeys)"
done
kscreen claude-tq-impl $'Do you trust the files in this folder?\n ❯ 1. Yes, proceed\n   2. No, exit'
check "the trust dialog again is still answered" "DID tq answered the folder trust dialog" "$(ks engine start --repo "$K_REPO" --lane tq --node impl 2>&1)"
jq '.agents["claude-tq-impl"].agent_status = "idle" | .agents["claude-tq-impl"].screen = "" | .start = "ok"' "$K_TMP/state.json" >"$K_TMP/s.json" && mv "$K_TMP/s.json" "$K_TMP/state.json"
check "past the dialogs the brief goes out" "STARTED tq impl claude-tq-impl" "$(ks engine start --repo "$K_REPO" --lane tq --node impl 2>&1)"
check_eq "and its item goes" "" "$(kneeds tq)"
klane tc
kst '{"start": "not_ready"}'
check "the trust dialog of codex is answered" "DID tc answered the folder trust dialog of codex-tc-impl" "$(ks engine start --repo "$K_REPO" --lane tc --node impl --kind codex 2>&1)"

echo "== the verify and report briefs name every earlier node's file =="
kst '{}'
ks lane new --repo "$K_REPO" --lane tk --pattern task --idea "the task idea" --input "target=$K_TMP" --owner graph >/dev/null 2>&1
kown tk
printf 'nodes:\n  stop:\n    run: command\n    cmd: "true"\n  fetch:\n    run: agent\n    brief: "Fetch it."\n    needs: [stop]\n  start:\n    run: command\n    cmd: "true"\n    needs: [fetch]\n' >"$K_TMP/tk.yaml"
(cd "$K_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" graph --repo "$K_REPO" --lane tk --file "$K_TMP/tk.yaml" >/dev/null)
K_LD="$K_REPO/.git/herdr-graph"
mkdir -p "$K_LD/gates/tk" "$K_LD/reports"
kn() { (cd "$K_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" node --repo "$K_REPO" --lane tk "$@" >/dev/null 2>&1); }
for n in survey fetch; do printf '# %s\n' "$n" >"$K_TMP/$n.md"; done
kn --node survey --status running; kn --node survey --status "done" --result pass --ref "$K_TMP/survey.md"
kn --node approve --status "done" --result pass
for n in stop start; do
    kn --node "$n" --status running
    printf 'ran %s\n' "$n" >"$K_LD/gates/tk/$n.1.log"
    jq -cn --arg l "$K_LD/gates/tk/$n.1.log" '{finished: true, exit: 0, log: $l, started: 1, ended: 2}' >"$K_LD/gates/tk/$n.json"
    [ "$n" = start ] || { kn --node stop --status "done" --result pass; kn --node fetch --status running; kn --node fetch --status "done" --result pass --ref "$K_TMP/fetch.md"; }
done
kn --node start --status "done" --result pass
printf '# Snapshot\n' >"$K_LD/reports/tk-snapshot.md"
ks engine start --repo "$K_REPO" --lane tk --node verify >/dev/null 2>&1
vb="$(jq -r '[.agents[] | select(.name | test("tk-verify"))][0].last_prompt // ""' "$K_TMP/state.json")"
for want in "- survey: $K_TMP/survey.md" "- stop: $K_LD/gates/tk/stop.1.log" "- fetch: $K_TMP/fetch.md" "- start: $K_LD/gates/tk/start.1.log" "- snapshot: $K_LD/reports/tk-snapshot.md"; do
    check "the verify brief names ${want%%:*}" "$want" "$vb"
done
printf '# Verify\n' >"$K_TMP/verify.md"
kn --node verify --status "done" --result pass --ref "$K_TMP/verify.md"
ks engine start --repo "$K_REPO" --lane tk --node report >/dev/null 2>&1
rb="$(jq -r '[.agents[] | select(.name | test("tk-report"))][0].last_prompt // ""' "$K_TMP/state.json")"
for want in "- survey: $K_TMP/survey.md" "- stop: $K_LD/gates/tk/stop.1.log" "- fetch: $K_TMP/fetch.md" "- start: $K_LD/gates/tk/start.1.log" "- snapshot: $K_LD/reports/tk-snapshot.md" "- verify: $K_TMP/verify.md"; do
    check "the report brief names ${want%%:*}" "$want" "$rb"
done
rm -rf "${K_TMP:?}"
