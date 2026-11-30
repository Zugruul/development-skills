#!/usr/bin/env bash
# section-tickstorm.sh -- sourced by run-tests.sh; do not run standalone.
# A burst of Herdr events with a slow tick: the event chains coalesce (src/coalesce.sh), no event
# waits for the tick lock, the last event's change is still read, and a user's tick --wait gets
# the lock at the end of the running tick (src/ticklock.sh tick_waiter).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

S_TMP="$(mktemp -d)"
# a copy of the scripts: its path tells this section's processes from any other
mkdir -p "$S_TMP/p" && for x in "$PLUGIN"/*; do [ "${x##*/}" = tests ] || cp -R "$x" "$S_TMP/p/"; done
S_SCR="$S_TMP/p/scripts"
# a slow herdr: every call takes 0.3 s, so a tick takes seconds
mkdir -p "$S_TMP/slow"
printf '#!/usr/bin/env bash\nsleep 0.3\nexec "%s" "$@"\n' "$FIX/stub-herdr/herdr" >"$S_TMP/slow/herdr"
chmod +x "$S_TMP/slow/herdr"
S_REPO="$S_TMP/repo"
git init -q -b main "$S_REPO" && git -C "$S_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
S_STATE="$S_TMP/state"
sx() { local s="$1"; shift; (cd "$S_TMP" && env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT XDG_STATE_HOME="$S_STATE" PATH="$S_TMP/slow:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$S_TMP" GH_STUB_DIR="$S_TMP" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_PUSH_GRACE=0 HERDR_GRAPH_TICK_WAIT=30 bash "$S_SCR/$s.sh" "$@"); }
jq -cn '{agents: {o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "working", state_change_seq: 1},
    a: {name: "claude-a", pane_id: "w2:p1", agent: "claude", agent_status: "working", state_change_seq: 1}}}' >"$S_TMP/state.json"
sx session set --key pane --value w1:p1 >/dev/null 2>&1
sx session set --key orchestrator --value graph >/dev/null 2>&1
sx lane new --repo "$S_REPO" --lane a --pattern investigate --idea x --owner graph >/dev/null 2>&1
sx lane node --repo "$S_REPO" --lane a --node investigate --status running --agent claude-a >/dev/null 2>&1
mkdir -p "$S_STATE/herdr-graph/panes" && : >"$S_STATE/herdr-graph/panes/w2_p1.lane"
S_DIR="$S_REPO/.git/herdr-graph"
alive() { # the runs of one script of this section alive now: script name [argument]; a $(...)
    # subshell of a run carries its command line too, so a process whose parent has the same one
    # is not counted
    ps -ax -o pid=,ppid=,command= 2>/dev/null | awk -v want="bash $S_SCR/$1${2:+ $2}" '
        { pid = $1; ppid = $2; $1 = ""; $2 = ""; sub(/^  /, ""); cmd[pid] = $0; par[pid] = ppid }
        END { n = 0; for (p in cmd) if (index(cmd[p], want) == 1 && cmd[par[p]] != cmd[p]) n++; print n }'
}
peak_sig=0 peak_eng=0 peak_read=0
sample() {
    local n
    n="$(alive signal.sh)"; [ "$n" -le "$peak_sig" ] || peak_sig="$n"
    n="$(alive engine.sh tick)"; [ "$n" -le "$peak_eng" ] || peak_eng="$n"
    n=$(($(alive drift.sh) + $(alive status.sh))); [ "$n" -le "$peak_read" ] || peak_read="$n"
}
echo "== tick storm: 30 events with a slow tick =="
EV='{"event":"pane_agent_status_changed","data":{"pane_id":"w2:p1","agent_status":"idle","agent":"claude"}}'
for i in $(seq 1 30); do
    # the last event comes with a change of the lane file
    [ "$i" -lt 30 ] || yq -i '.question = "the last change"' "$S_DIR/a.yaml"
    (HERDR_PLUGIN_EVENT_JSON="$EV" sx signal herdr >/dev/null 2>&1 &)
    sleep 0.1; sample
done
i=0
while [ "$i" -lt 600 ] && [ "$(alive signal.sh)$(alive notify.sh)$(alive engine.sh)" != 000 ]; do sample; sleep 0.2; i=$((i + 1)); done
check "a burst keeps at most 3 event chains alive (signal.sh: $peak_sig)" "yes" "$([ "$peak_sig" -le 3 ] && echo yes || echo "no ($peak_sig)")"
check "and at most 3 ticks alive, none waiting per event (engine.sh tick: $peak_eng)" "yes" "$([ "$peak_eng" -le 3 ] && echo yes || echo "no ($peak_eng)")"
check "and at most 3 drift.sh and status.sh readers ($peak_read)" "yes" "$([ "$peak_read" -le 3 ] && echo yes || echo "no ($peak_read)")"
check "the pending run reads the last event's change" "the last change" "$(jq -r '.[] | select(.lane == "a") | .question // ""' "$S_DIR/view.json")"

echo "== tick storm: the panel's refreshes with a slow tick =="
peak_read=0 peak_eng=0
yq -i '.question = "the panel change"' "$S_DIR/a.yaml"
for i in $(seq 1 20); do (sx notify tick >/dev/null 2>&1 &); sleep 0.1; sample; done
i=0
while [ "$i" -lt 600 ] && [ "$(alive notify.sh)$(alive engine.sh)" != 00 ]; do sample; sleep 0.2; i=$((i + 1)); done
check "20 panel refreshes keep at most 3 drift.sh and status.sh readers ($peak_read)" "yes" "$([ "$peak_read" -le 3 ] && echo yes || echo "no ($peak_read)")"
check "and at most 3 ticks ($peak_eng)" "yes" "$([ "$peak_eng" -le 3 ] && echo yes || echo "no ($peak_eng)")"
check "the last refresh's change is read" "the panel change" "$(jq -r '.[] | select(.lane == "a") | .question // ""' "$S_DIR/view.json")"

echo "== tick storm: a user's tick --wait is not starved by event requests =="
# a slow tick holds the lock while events keep asking; the user's --wait tick runs next
(sx engine tick --repo "$S_REPO" >/dev/null 2>&1 &)
sleep 0.5
for i in $(seq 1 5); do (cd "$S_TMP" && HERDR_GRAPH_EVENT=1 XDG_STATE_HOME="$S_STATE" PATH="$S_TMP/slow:$PATH" HERDR_STUB_DIR="$S_TMP" bash "$S_SCR/engine.sh" tick --repo "$S_REPO" >/dev/null 2>&1 &); done
start=$SECONDS
sx engine tick --repo "$S_REPO" --wait >/dev/null 2>&1
check "the --wait tick ran (it holds no lock afterwards)" "no" "$([ -d "$S_DIR/.tick" ] && [ "$(cat "$S_DIR/.tick/pid" 2>/dev/null)" = "" ] && echo yes || echo no)"
check "the holder handed it the lock: no waiter mark is left" "0" "$(find "$S_DIR" -maxdepth 1 -name '.tick-waiter.*' | wc -l | tr -d ' ')"
check "within the wait (30 s)" "yes" "$([ $((SECONDS - start)) -lt 30 ] && echo yes || echo no)"
# shellcheck disable=SC2016  # the grep pattern is the literal source text tick_wait "$d"
check "an event's tick never waits (engine.sh honours HERDR_GRAPH_EVENT)" 'HERDR_GRAPH_EVENT' "$(grep 'tick_wait "$d"' "$PLUGIN/scripts/engine.sh")"
i=0; while [ "$i" -lt 300 ] && [ "$(alive engine.sh)" != 0 ]; do sleep 0.2; i=$((i + 1)); done

rm -rf "$S_TMP"
unset -f sx alive sample
