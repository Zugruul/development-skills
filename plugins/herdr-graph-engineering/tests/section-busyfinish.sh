#!/usr/bin/env bash
# section-busyfinish.sh -- sourced by run-tests.sh; do not run standalone.
# An agent with background work that printed its RESULT line has finished, in every place that
# says "finished" (events, drift.sh, status.sh), so its RESULT is seen and recorded. One that stopped
# without a RESULT line has not: one screen read that shows nothing does not undo a "busy" while the
# agent's state is the same; a new turn does at once.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

B_TMP="$(mktemp -d)"
B_REPO="$B_TMP/repo"
git init -q -b main "$B_REPO" && git -C "$B_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
B_CLOCK=3000000
bx() { local s="$1"; shift; (cd "$B_REPO" && env -u HERDR_PANE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$B_TMP" GH_STUB_DIR="$B_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_CLOCK="$B_CLOCK" XDG_CONFIG_HOME="$B_TMP/config" bash "$PLUGIN/scripts/$s.sh" "$@"); }
printf '{}' >"$B_TMP/gh.json"
B_DONE="$(cat "$FIX/screen-claude-background.txt")"
# the same agent without its RESULT line: stopped, with background work
B_BUSY="$(grep -v "RESULT:" "$FIX/screen-claude-background.txt")"
# the same agent, read with no count anywhere
B_BLANK="$(sed -e 's/1 shell, 1 monitor · ↓/↓/' -e 's/waiting on 1 shell, 1 monitor · //' -e '/Waiting for 1 background agent/d' "$FIX/screen-claude-background.txt" | grep -v "RESULT:")"
bagent() { # screen, seq, [read fails]
    jq -cn --arg s "$1" --argjson q "$2" --argjson f "${3:-false}" \
        '{agents: {graph: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "working"},
            "claude-bf": {name: "claude-bf", pane_id: "w2:p1", agent: "claude", agent_status: "done", state_change_seq: $q, screen: $s, read_fails: $f}}}' >"$B_TMP/state.json"
}
# what each place says after a look
blook() {
    bx notify reconcile --session graph >/dev/null 2>&1
    B_OUT="events: $(bx notify list --session graph)
drift: $(bx drift --repo "$B_REPO")
status: $(bx status --text --repo "$B_REPO")"
}
bquiet() { # name: a stopped with background work is not said yet
    check_absent "$1: no event" "bf/investigate stopped" "$B_OUT"
    check_absent "$1: drift.sh agrees" "stopped: claude-bf" "$B_OUT"
    check_absent "$1: status agrees" "stopped without a RESULT line" "$B_OUT"
}
bsays() { # name: the stopped is said (its event waits for the stop hold)
    check "$1: drift.sh says it" "stopped: claude-bf" "$B_OUT"
    check "$1: status agrees" "stopped without a RESULT line" "$B_OUT"
}
bresult() { # name: a RESULT line is said at once, background work or not
    check "$1: an event" "bf/investigate finished-pass" "$B_OUT"
    check "$1: drift.sh agrees" "finished pass abc1234" "$B_OUT"
    check "$1: status agrees" "finished: pass abc1234" "$B_OUT"
}

bagent "$B_DONE" 4
bx session set --key pane --value w1:p1 >/dev/null
bx session set --key orchestrator --value graph >/dev/null
bx lane new --repo "$B_REPO" --lane bf --pattern investigate --idea x --owner graph >/dev/null
bx lane node --repo "$B_REPO" --lane bf --node investigate --status running --agent claude-bf >/dev/null
# nudged once already (engine.sh nudge_stopped, #716): a said stopped stays said
lane_nudged_fixture bx "$B_REPO" bf investigate

echo "== busy finish: a RESULT line with a shell and a monitor still running is seen at once =="
blook; bresult "footer and agent list"

echo "== busy finish: stopped without a RESULT line, with a shell and a monitor =="
bagent "$B_BUSY" 5; B_CLOCK=$((B_CLOCK + 100)); blook; bquiet "footer and agent list"

echo "== busy finish: one odd read of the same state =="
bagent "$B_BLANK" 5; B_CLOCK=$((B_CLOCK + 100)); blook; bquiet "a read without any count"
B_MISS="$B_REPO/.git/herdr-graph/busy-miss-claude-bf.txt"
check "that read is kept, to see why it differs" "Goal not yet met" "$(cat "$B_MISS" 2>/dev/null)"
bagent "" 5 true; B_CLOCK=$((B_CLOCK + 100)); blook; bquiet "a failed read"
bagent "$B_BUSY" 5; B_CLOCK=$((B_CLOCK + 100)); blook; bquiet "busy again"
bagent "$B_BLANK" 5; B_CLOCK=$((B_CLOCK + 100)); blook; bquiet "clear, the hold starts again"
B_CLOCK=$((B_CLOCK + 599)); blook; bquiet "clear for under 600 s"
B_CLOCK=$((B_CLOCK + 2)); blook; bsays "clear for 600 s (a shell ended without a new turn)"

echo "== busy finish: a new turn counts at once =="
bagent "$B_BUSY" 6; B_CLOCK=$((B_CLOCK + 100)); blook; bquiet "new turn, busy"
bagent "$B_BLANK" 7; B_CLOCK=$((B_CLOCK + 100)); blook; bsays "next turn, nothing in the background"

echo "== busy finish: a read that fails before any busy one =="
bagent "" 8 true; B_CLOCK=$((B_CLOCK + 100)); blook
check_absent "nothing known: no event" "bf/investigate stopped" "$B_OUT"

echo "== busy finish: drift.sh --quiet (an event) rebuilds view.json with the busy verdict =="
# a new turn that stopped with a shell and a monitor; only the event path looks (#685)
bagent "$B_BUSY" 20; B_CLOCK=$((B_CLOCK + 100))
(export HERDR_GRAPH_EVENT=1; bx drift --quiet >/dev/null 2>&1)
B_VNODE="$(jq -c '.[] | select(.lane == "bf") | .nodes[] | select(.node == "investigate") | {drift: (.drift.kind // null), background}' "$B_REPO/.git/herdr-graph/view.json")"
check "the verdict was judged for this turn" '"busy":true' "$(jq -c 'to_entries[] | select(.key | contains("|20|")) | .value' "$B_REPO/.git/herdr-graph/busy.json" 2>/dev/null)"
check_eq "view.json after the event: no stopped drift, the node works in the background" '{"drift":null,"background":true}' "$B_VNODE"
check "status shows the node as running (background), not done" "investigate ⟳ (background)" "$(bx status --text --repo "$B_REPO")"
check_absent "and raises no finished event for it" "bf/investigate finished-" "$(bx notify list --session graph)"

echo "== busy finish: a hook's RESULT claim with a busy screen is seen at once =="
B_RUN="$(bx lane show --repo "$B_REPO" --lane bf --json | jq -r .nodes.investigate.run)"
mkdir -p "$B_REPO/.git/herdr-graph/claims/bf"
jq -cn --arg r "$B_RUN" '{kind: "result", result: "pass", ref: "abc1234", name: "", line: "", source: "stop-hook", run: $r, at: "2026-11-29T00:00:00Z"}' >"$B_REPO/.git/herdr-graph/claims/bf/investigate.json"
bagent "$B_BUSY" 9; B_CLOCK=$((B_CLOCK + 100)); blook; bresult "hook claim with a busy screen"

rm -rf "$B_TMP"
unset -f bx bagent blook bquiet bsays bresult
