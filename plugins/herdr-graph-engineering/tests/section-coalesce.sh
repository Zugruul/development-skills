#!/usr/bin/env bash
# section-coalesce.sh -- sourced by run-tests.sh; do not run standalone.
# Unit tests of src/coalesce.sh (the event chains: stale locks, a hung holder past the maximum
# age, a flag set during the release) and of src/ticklock.sh tick_finish (the hand-off to a
# reader that waits for the lock).
# SC2016: the commands run by coalesce expand their own arguments; SC2030/SC2031: each run sets
# its state folder in its own subshell on purpose; SC2329: coalesce calls the functions by name
# SC1091: the plugin sources are found at run time
# shellcheck disable=SC1091,SC2016,SC2030,SC2031,SC2329
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

C_TMP="$(mktemp -d)"
C_LOCK="$C_TMP/herdr-graph/coalesce/t.run"
C_FLAG="$C_TMP/herdr-graph/coalesce/t.again"
C_RUNS="$C_TMP/runs"
# one coalesce call in a subshell, with this section's state folder; each run of CMD adds a line
crun() { (export XDG_STATE_HOME="$C_TMP"; . "$PLUGIN/scripts/src/coalesce.sh"; coalesce t bash -c 'echo run >>"$1"' _ "$C_RUNS"); }
runs() { if [ -f "$C_RUNS" ]; then wc -l <"$C_RUNS" | tr -d ' '; else echo 0; fi; }
reset() { rm -rf "${C_TMP:?}/herdr-graph" "$C_RUNS"; mkdir -p "$C_TMP/herdr-graph/coalesce"; }
# bash 3.2 has no EPOCHREALTIME: coalesce_ms then counts whole seconds, so a time it measures can read up
# to 1 s too long. C_RES (ms) is added to each upper limit of a measured time
C_RES=0; [ -n "${EPOCHREALTIME:-}" ] || C_RES=1000
dead_pid() { local p; sh -c 'exit 0' & p=$!; wait "$p"; echo "$p"; }

echo "== coalesce: free lock: the caller runs CMD once and releases =="
reset
crun
check "one run" "1" "$(runs)"
check "the lock is released" "no" "$([ -d "$C_LOCK" ] && echo yes || echo no)"
check "the flag is gone" "no" "$([ -e "$C_FLAG" ] && echo yes || echo no)"

echo "== coalesce: a lock whose pid is dead is stale =="
reset
mkdir "$C_LOCK" && dead_pid >"$C_LOCK/pid"
crun
check "the dead holder's lock is taken over: one run" "1" "$(runs)"

echo "== coalesce: a lock with no pid =="
reset
mkdir "$C_LOCK"
crun
check "younger than 2 min: held, the caller leaves (its event pending)" "0" "$(runs)"
check "the flag stays for the holder" "yes" "$([ -e "$C_FLAG" ] && echo yes || echo no)"
touch -t "$(date -d '-3 minutes' +%Y%m%d%H%M.%S 2>/dev/null || date -v-3M +%Y%m%d%H%M.%S)" "$C_LOCK"
crun
check "older than 2 min: stale, one run" "1" "$(runs)"

echo "== coalesce: a live holder =="
reset
sleep 30 & C_LIVE=$!
mkdir "$C_LOCK" && echo "$C_LIVE" >"$C_LOCK/pid" && date +%s >"$C_LOCK/since"
crun
check "within the maximum age: held, the caller leaves" "0" "$(runs)"
# the wall clock jumped (a sleep of the machine): the since file is 700 s old, the holder runs for
# seconds by its own clock (ps etime): no takeover (F9)
echo $(($(date +%s) - 700)) >"$C_LOCK/since"
crun
check "since 700 s old by the wall clock, the holder young by its own clock: held" "0" "$(runs)"
# a hung holder: it runs past the maximum age by its own clock
sleep 3
(export HERDR_GRAPH_COALESCE_MAX=2; crun)
check "past the maximum age (HERDR_GRAPH_COALESCE_MAX) by its run time: a hung holder's lock is stale, one run" "1" "$(runs)"
reset
mkdir "$C_LOCK" && echo "$C_LIVE" >"$C_LOCK/pid"
(export HERDR_GRAPH_COALESCE_MAX=2; crun)
check "a live holder with no since file: its run time counts" "1" "$(runs)"
kill "$C_LIVE" 2>/dev/null; wait "$C_LIVE" 2>/dev/null

echo "== coalesce: a holder whose lock was taken over leaves the new lock alone =="
reset
(export XDG_STATE_HOME="$C_TMP"; . "$PLUGIN/scripts/src/coalesce.sh"
    takeover() { rm -rf "$C_LOCK"; mkdir "$C_LOCK"; echo 999999 >"$C_LOCK/pid"; echo run >>"$C_RUNS"; }
    coalesce t takeover)
check "the old holder ran once" "1" "$(runs)"
check "the new holder's lock stays" "999999" "$(cat "$C_LOCK/pid" 2>/dev/null)"

echo "== coalesce: a flag set during the release runs once more =="
reset
(export XDG_STATE_HOME="$C_TMP"; . "$PLUGIN/scripts/src/coalesce.sh"
    # a caller that comes between the holder's last check and its release
    rmdir() { [ -e "$C_TMP/raced" ] || { : >"$C_TMP/raced"; : >"$C_FLAG"; }; command rmdir "$@"; }
    coalesce t bash -c 'echo run >>"$1"' _ "$C_RUNS")
check "the late flag's run is made: two runs" "2" "$(runs)"
check "the lock is released at the end" "no" "$([ -d "$C_LOCK" ] && echo yes || echo no)"

echo "== coalesce: a minimum gap between runs (coalesce --gap S), kept across holders =="
# each run's start time, to the tenth of a second (the gap is whole seconds)
grun() { (export XDG_STATE_HOME="$C_TMP"; . "$PLUGIN/scripts/src/coalesce.sh"; coalesce --gap "$1" t bash -c 'date +%s.%N | cut -c1-12 >>"$1"' _ "$C_RUNS"); }
gapof() { awk 'NR == 1 {a = $1} NR == 2 {b = $1} END {printf "%d\n", (b - a) * 10}' "$C_RUNS"; }
# a spy for sleep on PATH: "no wait" is no sleep call, whatever the speed of the runner
C_SPY="$C_TMP/spy-bin" C_SLEPT="$C_TMP/slept"
mkdir -p "$C_SPY"
printf "#!/usr/bin/env bash\necho \"\$*\" >>\"%s\"\nexec \"%s\" \"\$@\"\n" "$C_SLEPT" "$(command -v sleep)" >"$C_SPY/sleep"
chmod +x "$C_SPY/sleep"
slept() { if [ -s "$C_SLEPT" ]; then tr "\n" " " <"$C_SLEPT"; else echo none; fi; }
C_LAST="$C_TMP/herdr-graph/coalesce/t.last"
reset
grun 2
check_eq "a run records when it ended" "yes" "$([ -s "$C_LAST" ] && echo yes || echo no)"
rm -f "$C_SLEPT"; (export PATH="$C_SPY:$PATH"; grun 2)
check_eq "two runs" "2" "$(runs)"
check_eq "the wait is a sleep the spy sees (so no sleep below means no wait)" "yes" "$([ "$(slept)" != none ] && echo yes || echo no)"
check_eq "the next holder waits for the gap: 2 s or more between the runs" "yes" "$([ "$(gapof)" -ge 19 ] && echo yes || echo no)"
reset
echo $(($(date +%s) - 60)) >"$C_LAST"
rm -f "$C_SLEPT"; (export PATH="$C_SPY:$PATH"; grun 2)
check_eq "a last run older than the gap: no wait (no sleep)" "none" "$(slept)"
reset
date +%s >"$C_LAST"
rm -f "$C_SLEPT"; (export PATH="$C_SPY:$PATH"; crun)
check_eq "no --gap: no wait, as before (no sleep)" "none" "$(slept)"
rm -f "$C_RUNS"
(export XDG_STATE_HOME="$C_TMP"; . "$PLUGIN/scripts/src/coalesce.sh"; coalesce --gap 1 t bash -c 'echo "${COALESCE_GAP:-none}" >>"$1"' _ "$C_RUNS")
check_eq "the gap is an argument: it does not reach the command's environment" "none" "$(cat "$C_RUNS")"
reset
date +%s >"$C_LAST"
grun 3 & C_G=$!
sleep 0.5
# the sleep spy, not the wall time: a slow runner takes seconds to start the two callers
rm -f "$C_SLEPT"; (export PATH="$C_SPY:$PATH"; grun 3; grun 3)
check_eq "events during the wait leave at once (no sleep)" "none" "$(slept)"
wait "$C_G"
check_eq "and fold into the waiting run: one run for three events" "1" "$(runs)"
reset
echo "$(($(date +%s) + 3600))" >"$C_LAST"
# the sleep spy, not the wall time: a slow runner adds seconds of its own around the wait
rm -f "$C_SLEPT"; (export PATH="$C_SPY:$PATH"; grun 2)
check_eq "a last time in the future (a clock jump) waits no more than the gap" "2 " "$(slept)"

echo "== coalesce: the gap follows the time of the last run (--gap S --gap-max M) =="
# a sleep that only writes its seconds down: the wait the code asks for, with no real wait
C_FAKE="$C_TMP/fake-bin"
mkdir -p "$C_FAKE"
printf '#!/usr/bin/env bash\necho "$*" >>"%s"\n' "$C_SLEPT" >"$C_FAKE/sleep"
chmod +x "$C_FAKE/sleep"
# waits TOOK ARG...: the wait after a run that ended now and took TOOK seconds. One second less when
# the clock moved between the two reads: 1 is added back
waits() {
    local took="$1" w; shift
    reset; rm -f "$C_SLEPT"
    echo "$(date +%s) $took" >"$C_LAST"
    (export XDG_STATE_HOME="$C_TMP" PATH="$C_FAKE:$PATH"; . "$PLUGIN/scripts/src/coalesce.sh"; coalesce "$@" t true)
    w="$(slept)"; echo "${w% }"
}
near() { [ "$1" != none ] && [ "$1" -le "$2" ] && [ "$1" -ge $(($2 - 1)) ] && echo yes || echo "no ($1)"; }
check_eq "a run of 8 s: the gap is 8 s" "yes" "$(near "$(waits 8 --gap 5 --gap-max 10)" 9)"
check_eq "a run of 40 s: the gap is the maximum, 10 s" "yes" "$(near "$(waits 40 --gap 5 --gap-max 10)" 11)"
check_eq "a run of 1 s: the gap is the minimum, 5 s" "yes" "$(near "$(waits 1 --gap 5 --gap-max 10)" 6)"
check_eq "no --gap-max: the gap is the minimum" "yes" "$(near "$(waits 40 --gap 5)" 6)"
check_eq "a gap of 0 stays 0" "none" "$(waits 40 --gap 0 --gap-max 10)"
reset
(export XDG_STATE_HOME="$C_TMP"; . "$PLUGIN/scripts/src/coalesce.sh"; coalesce --gap 1 t sleep 2)
check_eq "a run records the seconds it took" "yes" "$(read -r _ took _ <"$C_LAST"; [ "${took:-0}" -ge 1 ] && echo yes || echo "no (${took:-})")"
check_eq "a last line with the wait (END WORK WAIT) still gives the gap of the work" "yes" "$(near "$(reset; rm -f "$C_SLEPT"; echo "$(date +%s) 8 3" >"$C_LAST"; (export XDG_STATE_HOME="$C_TMP" PATH="$C_FAKE:$PATH"; . "$PLUGIN/scripts/src/coalesce.sh"; coalesce --gap 5 --gap-max 10 t true); w="$(slept)"; echo "${w% }")" 9)"

echo "== coalesce: NAME.last holds the work and the wait apart, NAME.jsonl the last 50 runs =="
C_HIST="$C_TMP/herdr-graph/coalesce/t.jsonl"
reset
date +%s >"$C_LAST"
# a gap of 1 s right after a run: the holder waits about 2 s, then the command works 1 s
(export XDG_STATE_HOME="$C_TMP"; . "$PLUGIN/scripts/src/coalesce.sh"; coalesce --gap 1 t sleep 1)
check_eq "NAME.last: the work of 1 s and the wait of 1 s or more, apart" "yes" "$(read -r _ work wait <"$C_LAST"; [ "${work:-0}" -ge 1 ] && [ "$work" -le $((1 + C_RES / 1000)) ] && [ "${wait:-0}" -ge 1 ] && echo yes || echo "no ($work $wait)")"
check_eq "NAME.jsonl: one line with work_ms and wait_ms" "true" "$(jq -s --argjson r "$C_RES" 'length == 1 and (.[0].work_ms >= 1000 and .[0].work_ms < 1900 + $r) and .[0].wait_ms >= 1000 and (.[0].end | type) == "number"' "$C_HIST")"
reset
crun
check_eq "no --gap: the run is recorded too, with no wait" "true" "$(jq -s --argjson r "$C_RES" 'length == 1 and .[0].wait_ms < 500 + $r' "$C_HIST")"
for _ in $(seq 1 54); do crun; done
check_eq "the history keeps the last 50 runs" "50" "$(wc -l <"$C_HIST" | tr -d ' ')"
check_eq "every line is JSON" "50" "$(jq -s 'length' "$C_HIST")"
# the pass of the event chain: 8 s after a pass of 8 s, and an event of the wait is not lost
mkdir -p "$C_TMP/ns2/herdr-graph/coalesce"
echo "$(date +%s) 8" >"$C_TMP/ns2/herdr-graph/coalesce/notify-signal.last"
rm -f "$C_SLEPT"
(export XDG_STATE_HOME="$C_TMP/ns2" PATH="$C_FAKE:$PATH"; unset HERDR_GRAPH_SIGNAL_GAP; bash "$PLUGIN/scripts/notify.sh" signal >/dev/null 2>&1)
check_eq "notify.sh signal waits as long as its last pass took" "yes" "$(w="$(head -1 "$C_SLEPT" 2>/dev/null)"; [ "${w:-0}" -ge 7 ] && [ "$w" -le 9 ] && echo yes || echo "no (${w:-none})")"
check_eq "and no event is left waiting" "no" "$([ -e "$C_TMP/ns2/herdr-graph/coalesce/notify-signal.again" ] && echo yes || echo no)"

echo "== coalesce: a wait inside CMD is wait, not work (the lanes pass, monitor finding F29) =="
# signal.sh's lanes pass runs notify.sh signal, whose own coalesce waits the gap of the event chain
# (5-10 s), and it sleeps the stop hold (31 s): both were counted as the pass's work
C_DIR="$C_TMP/herdr-graph/coalesce"
reset
date +%s >"$C_DIR/i.last"
(export XDG_STATE_HOME="$C_TMP"; . "$PLUGIN/scripts/src/coalesce.sh"
    coalesce o bash -c '. "$1"; coalesce --gap 1 i sleep 0.2' _ "$PLUGIN/scripts/src/coalesce.sh")
check_eq "a nested coalesce's gap wait: the outer run's wait, its work only the real work" "true" \
    "$(jq -s --argjson r "$C_RES" 'length == 1 and .[0].work_ms < 1000 + $r and .[0].wait_ms >= 1000' "$C_DIR/o.jsonl")"
check_eq "and the nested run records its own work and wait" "true" \
    "$(jq -s --argjson r "$C_RES" 'length == 1 and .[0].work_ms < 1000 + $r and .[0].wait_ms >= 1000' "$C_DIR/i.jsonl")"
check_eq "the holder's note is gone after the run" "" "$(find "$C_DIR" -name '*.nest.*')"
reset
(export XDG_STATE_HOME="$C_TMP"; . "$PLUGIN/scripts/src/coalesce.sh"
    hold() { coalesce_sleep 1; sleep 0.2; }
    coalesce o hold)
check_eq "coalesce_sleep inside CMD (the stop hold): wait, not work" "true" \
    "$(jq -s --argjson r "$C_RES" 'length == 1 and .[0].work_ms < 900 + $r and .[0].wait_ms >= 1000' "$C_DIR/o.jsonl")"
reset
crun
check_eq "a run with no wait inside: all of it is work, as before" "true" "$(jq -s --argjson r "$C_RES" 'length == 1 and .[0].wait_ms < 500 + $r' "$C_DIR/t.jsonl")"
(. "$PLUGIN/scripts/src/coalesce.sh"; coalesce_note "$C_DIR/gone.nest.1" 5; COALESCE_NEST="" coalesce_sleep 0)
check_eq "a note of a holder that is gone is not made again" "no" "$([ -e "$C_DIR/gone.nest.1" ] && echo yes || echo no)"
# the lanes pass times its steps in the time log (src/optime.sh ot_step)
# shellcheck disable=SC2034  # OT_STEPS is read by src/optime.sh ot_step
(export XDG_STATE_HOME="$C_TMP"; . "$PLUGIN/scripts/src/common.sh"; ot_step_begin; ot_step none; OT_STEPS=1; ot_step_begin; sleep 0.1; ot_step scan-drift; ot_step scan-view)
if [ -n "${EPOCHREALTIME:-}" ]; then
    check_eq "ot_step: no line without OT_STEPS (a panel scan), then one step:NAME line per step, the first with its time" "step:scan-drift step:scan-view yes" \
        "$(jq -rs '[.[].op] + [if .[0].ms >= 90 and .[1].ms < 90 then "yes" else "no" end] | join(" ")' "$C_TMP/herdr-graph/optime.jsonl")"
else
    # bash 3.2 has no EPOCHREALTIME: the time log times nothing there (src/optime.sh)
    check_eq "ot_step: bash with no EPOCHREALTIME writes no line" "none" "$([ -e "$C_TMP/herdr-graph/optime.jsonl" ] && cat "$C_TMP/herdr-graph/optime.jsonl" || echo none)"
fi
rm -f "$C_TMP/herdr-graph/optime.jsonl"

echo "== the Herdr event chain waits HERDR_GRAPH_SIGNAL_GAP between its passes =="
C_SC="$C_TMP/scripts-copy"
cp -R "$PLUGIN/scripts" "$C_SC"
# a spy for notify.sh: each call, its time
# shellcheck disable=SC2016  # the spy expands it when it runs
printf '#!/usr/bin/env bash\ndate +%%s.%%N | cut -c1-12 >>"%s"\necho "${COALESCE_GAP:-none}" >"%s"\necho "$1 ${HERDR_GRAPH_PANEL:-none}" >>"%s"\n' "$C_RUNS" "$C_TMP/spy.env" "$C_TMP/spy.panel" >"$C_SC/notify.sh"
mkdir -p "$C_TMP/herdr-graph/sessions" "$C_TMP/herdr-graph/panes"
printf 'pane: w1:p1\n' >"$C_TMP/herdr-graph/sessions/graph.yaml"
echo graph >"$C_TMP/herdr-graph/panes/w1_p1.orch"
echo lane >"$C_TMP/herdr-graph/panes/w2_p1.lane"
sig() { (export XDG_STATE_HOME="$C_TMP" HERDR_GRAPH_NO_SIGNAL=1 HERDR_PLUGIN_EVENT_JSON="{\"event\":\"pane.agent_status_changed\",\"data\":{\"pane_id\":\"$1\",\"agent_status\":\"working\"}}"
    unset HERDR_GRAPH_SIGNAL_GAP; [ -z "${2:-}" ] || export HERDR_GRAPH_SIGNAL_GAP="$2"
    bash "$C_SC/signal.sh" herdr >/dev/null 2>&1); }
rm -f "$C_RUNS"; rm -rf "${C_TMP:?}/herdr-graph/coalesce"
sig w1:p1 2; sig w1:p1 2
check_eq "the orchestrator's look: two passes" "2" "$(runs)"
check_eq "the second 2 s or more after the first (HERDR_GRAPH_SIGNAL_GAP=2)" "yes" "$([ "$(gapof)" -ge 19 ] && echo yes || echo no)"
check_eq "the look's command gets no COALESCE_GAP in its environment" "none" "$(cat "$C_TMP/spy.env" 2>/dev/null)"
# monitor finding F27: a look that ticked every due repository (drift.sh's event tick, 30-130 s on a
# busy host, up to 3 scans) made the look's work p95 28-68 s; the look reads view.json as it is
# (the cached path), while the lanes pass and the engine loop keep ticking
check_eq "the look's reconcile runs on the cached view (HERDR_GRAPH_PANEL=1: no tick)" "reconcile 1" "$(tail -1 "$C_TMP/spy.panel" 2>/dev/null)"
rm -f "$C_TMP/spy.panel"; sig w2:p1 0
check_eq "the lanes pass still ticks (no HERDR_GRAPH_PANEL)" "signal none" "$(tail -1 "$C_TMP/spy.panel" 2>/dev/null)"
rm -f "$C_RUNS"; rm -rf "${C_TMP:?}/herdr-graph/coalesce"
# the real gap between the passes for the lower bound, the sleep spy for the upper one (a slow
# runner stretches the wall time, never the sleep the code asks for: at most the gap + 1 s)
rm -f "$C_SLEPT"; (export PATH="$C_SPY:$PATH"; sig w1:p1; sig w1:p1)
check_eq "the default gap is a few seconds (5): the second look waits" "yes" "$([ "$(gapof)" -ge 40 ] && [ "$(slept)" != none ] && awk "{for (i = 1; i <= NF; i++) if (\$i > 6) exit 1}" <<<"$(slept)" && echo yes || echo "no: gap $(gapof)/10 s, slept $(slept)")"
rm -f "$C_RUNS"; rm -rf "${C_TMP:?}/herdr-graph/coalesce"
rm -f "$C_SLEPT"; (export PATH="$C_SPY:$PATH"; sig w1:p1 0; sig w1:p1 0)
check_eq "HERDR_GRAPH_SIGNAL_GAP=0: two passes" "2" "$(runs)"
check_eq "HERDR_GRAPH_SIGNAL_GAP=0: no wait (no sleep)" "none" "$(slept)"
# notify.sh signal itself: the lanes' pass (a session with no pane: the pass reads nothing)
rm -rf "${C_TMP:?}/herdr-graph/coalesce"
nsig() { (export XDG_STATE_HOME="$C_TMP/ns" HERDR_GRAPH_SIGNAL_GAP=2; mkdir -p "$C_TMP/ns"; bash "$PLUGIN/scripts/notify.sh" signal >/dev/null 2>&1); }
nsig
t0=$SECONDS; nsig
check_eq "notify.sh signal: the next pass waits the gap" "yes" "$([ $((SECONDS - t0)) -ge 1 ] && echo yes || echo no)"
check_eq "notify.sh signal records its last pass" "yes" "$([ -s "$C_TMP/ns/herdr-graph/coalesce/notify-signal.last" ] && echo yes || echo no)"

echo "== tick_finish: the hand-off to a waiting reader =="
T_DIR="$C_TMP/lanes"
tfin() { # run tick_finish in a subshell; prints its exit code, then whether the lock is held
    (. "$PLUGIN/scripts/src/common.sh"; . "$PLUGIN/scripts/src/ticklock.sh"
        tick_take "$T_DIR"; tick_finish "$T_DIR"; echo "rc=$?")
    [ -d "$T_DIR/.tick" ] && echo held || echo free
}
treset() { rm -rf "${C_TMP:?}/lanes"; mkdir -p "$T_DIR"; }
treset
check "no flag: released, nothing more" "rc=1 free" "$(tfin | tr '\n' ' ' | sed 's/ $//')"
treset; : >"$T_DIR/.tick-again"
check "a flag and no reader: the holder runs once more" "rc=0 held" "$(tfin | tr '\n' ' ' | sed 's/ $//')"
treset; : >"$T_DIR/.tick-again"
sleep 0.4 & C_W=$!
: >"$T_DIR/.tick-waiter.$C_W"
check "a reader that leaves at its deadline: the flagged run is not lost, the holder takes the lock" "rc=0 held" "$(tfin | tr '\n' ' ' | sed 's/ $//')"
wait "$C_W" 2>/dev/null
treset; : >"$T_DIR/.tick-again"
sleep 30 & C_W=$!
: >"$T_DIR/.tick-waiter.$C_W"
check "a live reader that never takes the lock: after a grace the holder takes it" "rc=0 held" "$(tfin | tr '\n' ' ' | sed 's/ $//')"
kill "$C_W" 2>/dev/null; wait "$C_W" 2>/dev/null
treset; : >"$T_DIR/.tick-again"
out="$( (. "$PLUGIN/scripts/src/common.sh"; . "$PLUGIN/scripts/src/ticklock.sh"
    tick_take "$T_DIR"
    ( tick_wait "$T_DIR" 5 && echo "reader got it" ) &
    sleep 0.3
    tick_finish "$T_DIR"; echo "holder rc=$?"
    wait) )"
check "a reader that waits gets the lock: the holder hands over" "holder rc=1" "$out"
check "and the reader holds it" "reader got it" "$out"
rm -rf "${C_TMP:?}"
