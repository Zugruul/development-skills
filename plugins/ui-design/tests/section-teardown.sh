#!/usr/bin/env bash
# section-teardown.sh -- sourced by run-tests.sh; do not run standalone.
# ui-mode servers a lane or skill starts: recorded with their owner (ui-hub.sh serve),
# listed (servers), and stopped when no longer needed (release): a design's final
# answer, a node that finishes, a lane that closes. The shared hub stays while any
# design is pending or another owner's server runs. Plain `sleep` processes stand in
# for the servers: no test binds a port.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/ui-design/tests/run-tests.sh" >&2; exit 2; }
echo "== teardown (recorded ui-mode servers stop when unused) =="

HUB="$PLUGIN/scripts/ui-hub.sh"
HANDLER="$PLUGIN/scripts/src/hub-handler.sh"
_tdtmp="$(mktemp -d)"
_td_saved_state="${UI_HUB_STATE:-}"
export UI_HUB_STATE="$_tdtmp/hub"
_td_pids=()
# td_server -- a stand-in server process, not a child of this shell (so a stopped one is
# reaped at once, never a zombie): its pid in TD_PID
# shellcheck disable=SC2217  # stdin closed so the stand-in holds no pipe of the test
td_server() { TD_PID="$(sleep 300 >/dev/null 2>&1 </dev/null & echo "$!")"; _td_pids+=("$TD_PID"); }
td_alive() { if kill -0 "$1" 2>/dev/null; then echo ALIVE; else echo GONE; fi; }

# the hub: a stand-in process in its pid file
bash "$HUB" status >/dev/null 2>&1
td_server; _td_hub="$TD_PID"
echo "$_td_hub" >"$UI_HUB_STATE/pid"; echo 4799 >"$UI_HUB_STATE/port"

# --- serve: record a server with its owner --------------------------------
out="$(bash "$HUB" serve --port 4801 2>&1)"; rc=$?
check_rc "serve needs --pid" 1 "$rc"
out="$(bash "$HUB" serve --pid "$_td_hub" --port 4799 2>&1)"; rc=$?
check_rc "serve refuses the hub's own pid" 1 "$rc"
td_server; s1="$TD_PID"; td_server; s2="$TD_PID"; td_server; s3="$TD_PID"
out="$(bash "$HUB" serve --pid "$s1" --port 4801 --design card-a --lane lane-x --node impl)"
check "serve records the server" "RECORDED server $s1 port 4801" "$out"
check "with its owner" "design=card-a lane=lane-x node=impl" "$out"
rec="$(cat "$UI_HUB_STATE/servers/$s1.json" 2>/dev/null)"
check "the record holds the pid" "\"pid\": $s1" "$rec"
check "and the port" '"port": 4801' "$rec"
bash "$HUB" serve --pid "$s2" --port 4802 --lane lane-x --node design >/dev/null
bash "$HUB" serve --pid "$s3" --port 4803 --design card-b --lane lane-y >/dev/null
check "serve notes the hub script for other tools" "ui-hub.sh" "$(cat "$UI_HUB_STATE/script" 2>/dev/null)"

# --- servers: list with owner and state -----------------------------------
echo '<h1>a</h1>' >"$_tdtmp/a.html"
bash "$HUB" ask card-a "A" "$_tdtmp/a.html" >/dev/null 2>&1
bash "$HUB" ask card-b "B" "$_tdtmp/a.html" >/dev/null 2>&1
out="$(bash "$HUB" servers)"
check "servers lists the hub" "HUB $_td_hub port 4799 running in-use" "$out"
check "and each recorded server with its owner" "SERVER $s1 port 4801 running in-use design=card-a lane=lane-x node=impl" "$out"
check "servers --json gives the records" "\"pid\": $s3" "$(bash "$HUB" servers --json)"

# --- a design answered: its server stops, the hub stays -------------------
printf 'POST /api/answer HTTP/1.1\r\nContent-Length: 40\r\n\r\n{"id":"card-a","selection":"Use: Opt B"}' \
    | UI_HUB_STATE_DIR="$UI_HUB_STATE" bash "$HANDLER" >/dev/null
check "a design answered: its server stops" GONE "$(td_alive "$s1")"
check "and its record is removed" MISSING "$( [[ -f "$UI_HUB_STATE/servers/$s1.json" ]] && echo PRESENT || echo MISSING)"
check "the hub stays while another design is pending" ALIVE "$(td_alive "$_td_hub")"
check "and the other servers stay" ALIVE "$(td_alive "$s2")"
# a kept fix is no final answer
printf 'POST /api/answer HTTP/1.1\r\nContent-Length: 50\r\n\r\n{"id":"card-b","selection":"fix this","keep":true}' \
    | UI_HUB_STATE_DIR="$UI_HUB_STATE" bash "$HANDLER" >/dev/null
check "a kept fix stops nothing" ALIVE "$(td_alive "$s3")"

# --- a node finished: its servers stop ------------------------------------
out="$(bash "$HUB" release --lane lane-x --node design --dry-run)"
check "release --dry-run says what it would stop" "WOULD STOP server $s2" "$out"
check "and stops nothing" ALIVE "$(td_alive "$s2")"
out="$(bash "$HUB" release --lane lane-x --node design)"
check "release of a finished node stops its server" "STOP server $s2" "$out"
check "the process is gone" GONE "$(td_alive "$s2")"
check "the hub is kept while a design is pending" "KEEP hub" "$out"
check "the hub still runs" ALIVE "$(td_alive "$_td_hub")"
out="$(bash "$HUB" release 2>&1)"; rc=$?
check_rc "release needs an owner or --unused" 1 "$rc"

# --- unused: a server whose process is gone, or whose design was answered --
td_server; s4="$TD_PID"; td_server; s5="$TD_PID"
bash "$HUB" serve --pid "$s4" --port 4804 --design card-old --lane lane-z >/dev/null
bash "$HUB" serve --pid "$s5" --port 4805 --lane lane-z >/dev/null
echo '{"id":"card-old","selection":"Use: A"}' >"$UI_HUB_STATE/outbox/card-old.json"
kill "$s5"; for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$s5" 2>/dev/null || break; sleep 0.1; done
out="$(bash "$HUB" servers)"
check "servers marks an answered design's server unused" "SERVER $s4 port 4804 running unused" "$out"
check "and a dead one gone" "SERVER $s5 port 4805 gone unused" "$out"
out="$(bash "$HUB" release --unused --dry-run)"
check "release --unused --dry-run names the unused server" "WOULD STOP server $s4" "$out"
check "and stops nothing" ALIVE "$(td_alive "$s4")"
out="$(bash "$HUB" release --unused)"
check "release --unused stops it" GONE "$(td_alive "$s4")"
check "and drops the dead one's record" "GONE server $s5" "$out"
check "and keeps the servers still in use" ALIVE "$(td_alive "$s3")"

# --- a lane closed: its servers stop; the hub stops once nothing uses it ---
td_server; s6="$TD_PID"
bash "$HUB" serve --pid "$s6" --port 4806 --lane lane-w >/dev/null
rm -f "$UI_HUB_STATE/inbox/card-b.json"   # the last pending design went away
out="$(bash "$HUB" release --lane lane-y)"
check "a lane closed: its servers stop" GONE "$(td_alive "$s3")"
check "the hub stays while another lane's server runs" ALIVE "$(td_alive "$_td_hub")"
check "and says why" "KEEP hub" "$out"
out="$(bash "$HUB" release --lane lane-w)"
check "the last lane closed: its server stops" GONE "$(td_alive "$s6")"
check "and the unused hub stops" "STOP hub $_td_hub" "$out"
check "the hub process is gone" GONE "$(td_alive "$_td_hub")"
check "servers shows the hub stopped" "HUB - stopped" "$(bash "$HUB" servers)"

for p in "${_td_pids[@]}"; do kill "$p" 2>/dev/null; done
rm -rf "${_tdtmp:?}"
if [[ -n "$_td_saved_state" ]]; then export UI_HUB_STATE="$_td_saved_state"; else unset UI_HUB_STATE; fi
