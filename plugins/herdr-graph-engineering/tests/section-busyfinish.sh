#!/usr/bin/env bash
# section-busyfinish.sh -- sourced by run-tests.sh; do not run standalone.
# An agent with background work has not finished, in every place that says "finished": events,
# drift.sh and status.sh. One screen read that shows nothing does not undo a "busy" while the
# agent's state is the same; a new turn does at once.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

B_TMP="$(mktemp -d)"
B_REPO="$B_TMP/repo"
git init -q -b main "$B_REPO" && git -C "$B_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
B_CLOCK=3000000
bx() { local s="$1"; shift; (cd "$B_REPO" && env -u HERDR_PANE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$B_TMP" GH_STUB_DIR="$B_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_CLOCK="$B_CLOCK" XDG_CONFIG_HOME="$B_TMP/config" bash "$PLUGIN/scripts/$s.sh" "$@"); }
printf '{}' >"$B_TMP/gh.json"
B_BUSY="$(cat "$FIX/screen-claude-background.txt")"
# the same agent, read with no count anywhere
B_BLANK="$(sed -e 's/1 shell, 1 monitor · ↓/↓/' -e 's/waiting on 1 shell, 1 monitor · //' -e '/Waiting for 1 background agent/d' "$FIX/screen-claude-background.txt")"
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
bquiet() { # name
    check_absent "$1: no event" "finished-pass" "$B_OUT"
    check_absent "$1: drift.sh agrees" "finished pass" "$B_OUT"
    check_absent "$1: status agrees" "finished: pass" "$B_OUT"
}
bsays() { # name
    check "$1: an event" "bf/investigate finished-pass" "$B_OUT"
    check "$1: drift.sh agrees" "finished pass abc1234" "$B_OUT"
    check "$1: status agrees" "finished: pass abc1234" "$B_OUT"
}

bagent "$B_BUSY" 5
bx session set --key pane --value w1:p1 >/dev/null
bx session set --key orchestrator --value graph >/dev/null
bx lane new --repo "$B_REPO" --lane bf --pattern investigate --idea x --owner graph >/dev/null
bx lane node --repo "$B_REPO" --lane bf --node investigate --status running --agent claude-bf >/dev/null

echo "== busy finish: the saved screen of a lane with a shell and a monitor =="
blook; bquiet "footer and agent list"

echo "== busy finish: one odd read of the same state =="
bagent "$B_BLANK" 5; B_CLOCK=$((B_CLOCK + 100)); blook; bquiet "a read without any count"
B_MISS="$B_REPO/.git/herdr-graph/busy-miss-claude-bf.txt"
check "that read is kept, to see why it differs" "NODE investigate RESULT: pass abc1234" "$(cat "$B_MISS" 2>/dev/null)"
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
check_absent "nothing known: no event" "finished-pass" "$B_OUT"

echo "== busy finish: a hook's claim is held too =="
B_RUN="$(bx lane show --repo "$B_REPO" --lane bf --json | jq -r .nodes.investigate.run)"
mkdir -p "$B_REPO/.git/herdr-graph/claims/bf"
jq -cn --arg r "$B_RUN" '{kind: "result", result: "pass", ref: "abc1234", name: "", line: "", source: "stop-hook", run: $r, at: "2026-11-29T00:00:00Z"}' >"$B_REPO/.git/herdr-graph/claims/bf/investigate.json"
bagent "$B_BUSY" 9; B_CLOCK=$((B_CLOCK + 100)); blook; bquiet "hook claim with a busy screen"

rm -rf "$B_TMP"
unset -f bx bagent blook bquiet bsays
