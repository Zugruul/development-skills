#!/usr/bin/env bash
# section-ticklatency.sh -- sourced by run-tests.sh; do not run standalone.
# What a tick does not spend (the tick latency fixes; ticktime.jsonl counts the calls per lane):
# - ready.sh runs only for a lane with a node that can start: a waiting node whose needs are done or
#   skipped, one with an input, or a poster. Else it can only print NOTHING READY or ALL NODES DONE.
# - prune.sh runs only for a lane that owns a live agent that is idle or done (only such an agent
#   goes), and not again while its inputs are what they were at its last run that pruned nothing.
# - a lane step that ends in time is stopped without pgrep (its watchdog is stopped directly).
# - the run keeps time for its steps after the lanes: it stops starting lane steps when the time
#   used plus the least time those steps took in the last 3 full runs reaches the tick budget. That
#   time is at most half the budget: a lane step still gets the rest (never cut to 5 s by it).
# - the call watch does not write <lane folder>/calls/<agent>.json again when nothing in it changed.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TLA_TMP="$(cd "$(mktemp -d)" && pwd -P)"
TLA_REPO="$TLA_TMP/repo"
git init -q -b main "$TLA_REPO" && git -C "$TLA_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
TLA_DIR="$TLA_REPO/.git/herdr-graph"
TLA_F="$TLA_DIR/ticktime.jsonl"
mkdir -p "$TLA_TMP/shim"
# a pgrep that counts its starts
printf '#!/usr/bin/env bash\necho x >>"%s/pgrep.count"\nexec "%s" "$@"\n' "$TLA_TMP" "$(command -v pgrep || echo /bin/false)" >"$TLA_TMP/shim/pgrep"
chmod +x "$TLA_TMP/shim/pgrep"
# a herdr whose agent list takes 6 s while the file slow exists (a slow lane step)
# shellcheck disable=SC2016  # expanded by the shim when it runs
printf '#!/usr/bin/env bash\n[ ! -f "%s/slow" ] || [ "${1:-} ${2:-}" != "agent list" ] || sleep 6\nexec "%s" "$@"\n' "$TLA_TMP" "$FIX/stub-herdr/herdr" >"$TLA_TMP/shim/herdr"
chmod +x "$TLA_TMP/shim/herdr"
printf '{"agents": {}}' >"$TLA_TMP/state.json"
# prune is on here (its default); the suite turns it off for the other sections
tla() { local s="$1"; shift; (cd "$TLA_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_PRUNE -u HERDR_GRAPH_EVENT XDG_CONFIG_HOME="$TLA_TMP/config" PATH="$TLA_TMP/shim:$FIX/stub-herdr:$PATH" \
    HERDR_STUB_DIR="$TLA_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_TICKTIME=calls HERDR_GRAPH_JSON_CACHE="$TLA_TMP/jcache" bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
# lane.sh as the engine's own write: no tick starts a node before the test does
tln() { (cd "$TLA_REPO" && env -u HERDR_PANE_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$TLA_TMP" HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$TLA_REPO" >/dev/null 2>&1); }
tlagent() { # name pane status: the agent as herdr lists it
    jq --arg n "$1" --arg p "$2" --arg s "$3" '.agents[$n] = {name: $n, pane_id: $p, tab_id: ($p | sub(":p"; ":t")), workspace_id: ($p | split(":")[0]),
        agent: ($n | split("-")[0]), agent_status: $s, state_change_seq: 7, cwd: "/w", screen: "working", agent_session: {kind: "id", value: "sess-\($n)"}}' "$TLA_TMP/state.json" >"$TLA_TMP/s.tmp" && mv "$TLA_TMP/s.tmp" "$TLA_TMP/state.json"
}
# calls N LANE TOOL: the calls of TOOL noted under LANE in the last tick run
tlcalls() { tail -n 1 "$TLA_F" 2>/dev/null | jq -r --arg w "$1" --arg t "$2" '[.top[] | select(.where == $w and .tool == $t) | .n] | add // 0'; }
tltick() { tla engine tick --repo "$TLA_REPO" --no-gh; }
# tltickw: a tick that waits for the lock and runs itself (a detached tick may hold it)
tltickw() { tla engine tick --repo "$TLA_REPO" --no-gh --wait; }
# tlidle: until no tick holds the folder's lock (a detached tick a run past its budget started), at most 120 s
tlidle() { local i=0; while [ -d "$TLA_DIR/.tick" ] && [ "$i" -lt 600 ]; do sleep 0.2; i=$((i + 1)); done; }

# lane rs: impl runs (its agent works), its gate waits for it: nothing can start
tla lane new --repo "$TLA_REPO" --lane rs --pattern solo --idea x --gate true --owner graph >/dev/null
tlagent claude-rs-impl w1:p2 working
tln node --lane rs --node impl --status running --agent claude-rs-impl
# lane rg: impl is done, its gate can start
tla lane new --repo "$TLA_REPO" --lane rg --pattern solo --idea y --gate "bash -c true" --owner graph >/dev/null
tln node --lane rg --node impl --status "done" --result pass

if [ -n "${EPOCHREALTIME:-}" ]; then
    echo "== ticklatency: ready.sh only for a lane with a node that can start =="
    tltick >/dev/null
    check_eq "a lane whose waiting node's needs are not met: no ready.sh" "0" "$(tlcalls rs bash:ready.sh)"
    check_eq "a lane with a node that can start: ready.sh" "yes" "$([ "$(tlcalls rg bash:ready.sh)" -gt 0 ] && echo yes || echo no)"

    echo "== ticklatency: prune.sh only for a lane with a live idle or done agent =="
    check_eq "its one agent works: no prune.sh" "0" "$(tlcalls rs bash:prune.sh)"
    tlagent claude-rs-impl w1:p2 idle
    tltick >/dev/null
    check_eq "its agent is idle: prune.sh runs" "yes" "$([ "$(tlcalls rs bash:prune.sh)" -gt 0 ] && echo yes || echo no)"
    tltick >/dev/null
    check_eq "nothing changed since its run that pruned nothing: no prune.sh" "0" "$(tlcalls rs bash:prune.sh)"
    tlagent claude-rs-impl w1:p2 "done"
    tltick >/dev/null
    check_eq "its agent's state changed: prune.sh runs again" "yes" "$([ "$(tlcalls rs bash:prune.sh)" -gt 0 ] && echo yes || echo no)"
    tlagent claude-rs-impl w1:p2 working
fi

echo "== ticklatency: a lane step that ends in time is stopped without pgrep =="
: >"$TLA_TMP/pgrep.count"
tltick >/dev/null
check_eq "no pgrep in a tick whose lane steps end in time" "0" "$(wc -l <"$TLA_TMP/pgrep.count" | tr -d ' ')"

echo "== ticklatency: the run keeps time for its steps after the lanes, at most half the budget =="
tail_lines() { for i in 1 2 3; do printf '{"ts":%s,"scope":"full","total_ms":999999,"phases":{"lanes":10,"closed":400000,"view":599989},"lanes":[],"calls":{},"top":[]}\n' "$i"; done >>"$TLA_F"; }
# the agent list of each lane step takes 6 s: the first lane step needs more than 5 s
tlagent claude-rs-impl w1:p2 idle
rm -f "$TLA_DIR/.tick-skip/rs.prune"
tail_lines
: >"$TLA_TMP/slow"
out="$(HERDR_GRAPH_TICK_BUDGET=60 tltick)"
check_absent "the last 3 full runs spent the budget after their lanes: the kept time is capped, so the first lane step (over 6 s) is not stopped" "DO rs look" "$out"
check_absent "and the tick prints no error" "No such file" "$out"
check_absent "and with 30 s kept of 60, both lane steps start" "tick budget" "$out"
rm -f "$TLA_DIR/.tick-next" "$TLA_DIR/.tick-skip/rs.prune"
tail_lines
out="$(HERDR_GRAPH_TICK_BUDGET=20 tltick)"
check "a budget of 20 s with 10 s kept: after a slow first lane step the next lane waits for the next run" "tick budget of 20s spent" "$out"
check_eq "and one lane is left for the next run" "1" "$(grep -c 'tick budget of 20s spent' <<<"$out")"
rm -f "$TLA_TMP/slow"
tlidle
rm -f "$TLA_DIR/.tick-next"
tlagent claude-rs-impl w1:p2 working
tail_lines
printf '{"ts":4,"scope":"full","total_ms":20,"phases":{"lanes":10,"closed":5,"view":5},"lanes":[],"calls":{},"top":[]}\n' >>"$TLA_F"
out="$(HERDR_GRAPH_TICK_BUDGET=60 tltickw)"
check "one of the last 3 was short: the least time counts" "OK rs" "$out"
check_absent "and every lane steps" "tick budget" "$out"
rm -f "$TLA_DIR/.tick-next"

echo "== ticklatency: the call watch writes calls/<agent>.json only on a change =="
tlagent claude-rs-impl w1:p2 working
HERDR_GRAPH_CALL_WATCH=0 tltickw >/dev/null
HERDR_GRAPH_CALL_WATCH=0 tltickw >/dev/null
cf="$TLA_DIR/calls/claude-rs-impl.json"
check_eq "the call watch keeps a record" "yes" "$([ -f "$cf" ] && echo yes || echo no)"
touch -d "@$(($(date +%s) - 1000))" "$cf"
m0="$(stat -c %Y "$cf" 2>/dev/null || stat -f %m "$cf")"
HERDR_GRAPH_CALL_WATCH=0 tltickw >/dev/null
check_eq "no call on the screen, none recorded: the record is not written again" "$m0" "$(stat -c %Y "$cf" 2>/dev/null || stat -f %m "$cf")"

rm -rf "${TLA_TMP:?}"
