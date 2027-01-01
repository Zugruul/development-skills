#!/usr/bin/env bash
# section-ui-index.sh -- sourced by run-tests.sh; do not run standalone.
# The ui-mode index: one server that lists every active ui-mode card and redirects
# to it. Its handler is driven with raw HTTP on stdin (UI_INDEX_SEND runs it), the
# listeners are the stub socat, and plain `sleep` processes stand in for hubs and
# preview servers: no test binds a port, and none reaches a real index.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/ui-design/tests/run-tests.sh" >&2; exit 2; }
echo "== ui-index (register, heartbeat, redirect, teardown, restore) =="

HUB="$PLUGIN/scripts/ui-hub.sh"
INDEX="$PLUGIN/scripts/ui-index.sh"
HANDLER="$PLUGIN/scripts/src/hub-handler.sh"
IHANDLER="$PLUGIN/scripts/src/index-handler.sh"
_ixtmp="$(mktemp -d)"
_ix_saved=()
for _v in UI_HUB_STATE UI_INDEX_STATE UI_INDEX_OFF UI_INDEX_SEND UI_INDEX_PORT UI_HUB_PORT UI_HUB_PROBE STUB_SOCAT_DIR PATH; do
    _ix_saved+=("$_v=${!_v-__unset__}")
done
export UI_INDEX_STATE="$_ixtmp/index"
export UI_INDEX_OFF=0 UI_INDEX_SEND="$FIX/stub-index/send"
export UI_INDEX_PORT=$((20000 + RANDOM % 10000)) UI_HUB_PORT=$((30000 + RANDOM % 10000))
export UI_HUB_PROBE="$FIX/stub-probe/probe"
export STUB_SOCAT_DIR="$_ixtmp/socat"; mkdir -p "$STUB_SOCAT_DIR"
export PATH="$FIX/stub-socat:$PATH"
_ix_pids=()
# shellcheck disable=SC2217  # stdin closed so the stand-in holds no pipe of the test
ix_proc() { IX_PID="$(sleep 300 >/dev/null 2>&1 </dev/null & echo "$!")"; _ix_pids+=("$IX_PID"); }
ix_alive() { if kill -0 "$1" 2>/dev/null; then echo ALIVE; else echo GONE; fi; }
ireq() { # METHOD PATH [BODY] -- one raw request through the index handler
    local body="${3:-}"
    printf '%s %s HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nContent-Length: %s\r\n\r\n%s' \
        "$1" "$2" "${#body}" "$body" | UI_INDEX_STATE_DIR="$UI_INDEX_STATE" bash "$IHANDLER"
}
ibody() { awk 'body { print } /^\r?$/ { body = 1 }' <<<"$1"; }
# a hub state with one pending card, a stand-in hub process and its port
ix_hub() { # <state dir> <card id> <port>
    mkdir -p "$1/inbox" "$1/html" "$1/outbox" "$1/servers"
    echo "<h1>$2</h1>" >"$1/html/$2.html"
    jq -n --arg id "$2" '{id: $id, title: ("Card " + $id), created: 1700000000}' >"$1/inbox/$2.json"
    ix_proc; echo "$IX_PID" >"$1/pid"; echo "$3" >"$1/port"
}

# --- register, heartbeat, unregister ---------------------------------------
HA="$_ixtmp/hub-a"; ix_hub "$HA" card-a 4801
reg_a="{\"id\":\"card-a\",\"url\":\"http://127.0.0.1:4801/decision/card-a\",\"hubState\":\"$HA\",\"lane\":\"lane-x\",\"repo\":\"/src/demo\",\"title\":\"Card A\"}"
out="$(ireq POST /api/register "$reg_a")"
check "register indexes a card" "200 OK" "$out"
check "and says where it opens" '"go":"/go/card-a"' "$out"
check "the entry is on disk" "lane-x" "$(cat "$UI_INDEX_STATE/entries/card-a.json" 2>/dev/null)"
check "the index keeps the card's page" "<h1>card-a</h1>" "$(cat "$UI_INDEX_STATE/saved/card-a/page.html" 2>/dev/null)"
out="$(ibody "$(ireq GET /api/index)")"
check "the index lists the card with its lane, repository and title" \
    'card-a lane-x /src/demo Card A pending true' "$(jq -r '.entries[0] | "\(.id) \(.lane) \(.repo) \(.title) \(.state) \(.live)"' <<<"$out")"
check "and when it started" 1 "$(jq '[.entries[0].started | numbers] | length' <<<"$out")"
out="$(ireq POST /api/register "{\"id\":\"card-a\",\"url\":\"http://127.0.0.1:4802/\",\"hubState\":\"$_ixtmp\"}")"
check "another hub cannot take an indexed id" "409" "$out"
out="$(ireq POST /api/register "{\"id\":\"card-z\",\"url\":\"https://example.com/\",\"hubState\":\"$HA\"}")"
check "register takes only a local url (no open redirect)" "400" "$out"
out="$(ireq POST /api/register '{"id":"../x","url":"http://127.0.0.1:1/","hubState":"/"}')"
check "register refuses an unsafe id" "400" "$out"
out="$(ireq POST /api/heartbeat "{\"id\":\"card-a\",\"hubState\":\"$HA\",\"state\":\"pending\"}")"
check "heartbeat of an indexed card" "200 OK" "$out"
out="$(ireq POST /api/heartbeat "{\"id\":\"card-a\",\"hubState\":\"$_ixtmp\"}")"
check "heartbeat from another hub: not indexed" "404" "$out"
out="$(ireq POST /api/heartbeat "{\"id\":\"card-none\",\"hubState\":\"$HA\"}")"
check "heartbeat of an unknown card: not indexed" '"not indexed"' "$out"
ireq POST /api/register "$(jq -c '.id = "card-u" | .url = "http://127.0.0.1:4801/decision/card-u"' <<<"$reg_a")" >/dev/null
out="$(ireq POST /api/unregister '{"id":"card-u"}')"
check "unregister drops a card" "200 OK" "$out"
check "its entry is gone" MISSING "$( [[ -f "$UI_INDEX_STATE/entries/card-u.json" ]] && echo PRESENT || echo MISSING)"
check "and the list holds the other one only" "card-a" "$(ibody "$(ireq GET /api/index)" | jq -r '[.entries[].id] | join(",")')"
check "unregister of an unknown card" "404" "$(ireq POST /api/unregister '{"id":"card-u"}')"

# --- redirect ---------------------------------------------------------------
# the heartbeat alone proves nothing: the hub must answer, or the link is an error page
out="$(ireq GET /go/card-a)"
check "a card with a fresh heartbeat but a dead hub does not redirect" "503" "$out"
echo id-a >"$HA/hub-id"; mkdir -p "$STUB_SOCAT_DIR/held-4801"
out="$(ireq GET /go/card-a)"
check "a live card redirects to its hub" "302 Found" "$out"
check "with its url" "Location: http://127.0.0.1:4801/decision/card-a" "$out"
jq '.heartbeat = 1' "$UI_INDEX_STATE/entries/card-a.json" >"$_ixtmp/e" && mv "$_ixtmp/e" "$UI_INDEX_STATE/entries/card-a.json"
check "a hub that answers needs no recent heartbeat" "302 Found" "$(ireq GET /go/card-a)"
rmdir "$STUB_SOCAT_DIR/held-4801"
out="$(ireq GET /go/card-a)"
check "a card whose hub is stopped does not redirect to an error page" "503" "$out"
check "its page brings the hub back by itself" "start();" "$out"
check "through the restore call" "/api/restore" "$out"
check "and names the card" '{"id":"card-a","title":"Card A"}' "$out"
check "the list marks it down" "false" "$(ibody "$(ireq GET /api/index)" | jq -r '.entries[0].live')"
check "an unknown card is not found" "404" "$(ireq GET /go/card-nope)"
check "the index page is served" "Waits for you" "$(ireq GET /)"
check_absent "the index page has no developer words" "heartbeat" "$(ireq GET /)"
check "/api/state says it is the index" '"index":true' "$(ireq GET /api/state)"

# --- teardown of an unindexed hub -------------------------------------------
HU="$_ixtmp/hub-u"; ix_hub "$HU" card-lost 4811
_hu_hub="$(cat "$HU/pid")"
ix_proc; _hu_srv="$IX_PID"
UI_HUB_STATE="$HU" bash "$HUB" serve --pid "$_hu_srv" --port 4812 --design card-lost >/dev/null
out="$(UI_HUB_STATE="$HU" bash "$HUB" beat --id card-lost)"; rc=$?
check_rc "beat of a card the index does not hold exits 4" 4 "$rc"
out="$(UI_HUB_STATE="$HU" bash "$HUB" keepalive --once)"; rc=$?
check_rc "keepalive tears an unindexed hub down" 1 "$rc"
check "it parks the unindexed card" "UNINDEXED card-lost" "$out"
check "and says the hub stopped" "TEARDOWN hub $_hu_hub: nothing on this hub is indexed" "$out"
check "the card's preview server stopped" GONE "$(ix_alive "$_hu_srv")"
check "the hub process stopped" GONE "$(ix_alive "$_hu_hub")"
check "the card is kept, parked" PRESENT "$( [[ -f "$HU/parked/card-lost.json" ]] && echo PRESENT || echo MISSING)"
# an indexed card keeps its hub
out="$(UI_HUB_STATE="$HA" bash "$HUB" keepalive --once)"; rc=$?
check_rc "keepalive keeps an indexed hub" 0 "$rc"
check "its hub still runs" ALIVE "$(ix_alive "$(cat "$HA/pid")")"
check "and the heartbeat makes the card live again" true "$(ibody "$(ireq GET /api/index)" | jq -r '.entries[0].live')"
# the index does not answer for the TTL: the hub tears down, its cards stay
_ha_hub="$(cat "$HA/pid")"
out="$(UI_INDEX_SEND=false UI_INDEX_TTL=0 UI_HUB_STATE="$HA" bash "$HUB" keepalive --once)"; rc=$?
check_rc "keepalive tears down when the index does not answer" 1 "$rc"
check "and says why" "the index did not answer" "$out"
check "the hub stopped" GONE "$(ix_alive "$_ha_hub")"
check "its card stays pending on disk" PRESENT "$( [[ -f "$HA/inbox/card-a.json" ]] && echo PRESENT || echo MISSING)"

# an index that died comes back by itself, so the hub of a waiting card stays
out="$(UI_INDEX_SEND=false UI_INDEX_AUTOSTART=1 UI_HUB_STATE="$HA" bash "$HUB" keepalive --once)"; rc=$?
check "keepalive starts a lost index again" "RUNNING" "$(bash "$INDEX" status)"
bash "$INDEX" stop >/dev/null
out="$(UI_INDEX_SEND=false UI_INDEX_AUTOSTART=1 UI_HUB_STATE="$HA" bash "$HUB" keepalive --once)"
check "but not one that was stopped by hand" "STOPPED" "$(bash "$INDEX" status)"

# a pid file that names another program (after a restart of the computer) is no hub
HS="$_ixtmp/hub-s"; ix_hub "$HS" card-s 4821; _hs_other="$(cat "$HS/pid")"
out="$(UI_HUB_STATE="$HS" bash "$HUB" start --port auto)"
check "start does not take another program for its hub" "SERVER socat" "$out"
check "and leaves that program alone" ALIVE "$(ix_alive "$_hs_other")"
UI_HUB_STATE="$HS" bash "$HUB" stop >/dev/null

# --- restore after teardown keeps every answer -------------------------------
HR="$_ixtmp/hub-r"
echo '<h1>round one</h1>' >"$_ixtmp/r.html"
out="$(UI_HUB_STATE="$HR" bash "$HUB" start --port auto)"
check "a hub starts beside the index" "RUNNING http://127.0.0.1:" "$out"
out="$(UI_HUB_STATE="$HR" bash "$HUB" ask card-r "Card R" "$_ixtmp/r.html" --lane lane-r)"
check "ask registers the card with the index" "indexed 'card-r'" "$out"
check "with the lane the ask names" "lane-r" "$(cat "$UI_INDEX_STATE/entries/card-r.json")"
fix='{"id":"card-r","selection":"### A11y fixes requested\nfix the contrast","keep":true}'
printf 'POST /api/answer HTTP/1.1\r\nContent-Length: %s\r\n\r\n%s' "${#fix}" "$fix" \
    | UI_HUB_STATE_DIR="$HR" bash "$HANDLER" >/dev/null
check "the index keeps a copy of the kept answer" "fix the contrast" "$(cat "$UI_INDEX_STATE/saved/card-r/answers/"card-r.fix-*.json 2>/dev/null)"
_hr_hub="$(cat "$HR/pid")"
UI_INDEX_SEND=false UI_INDEX_TTL=0 UI_HUB_STATE="$HR" bash "$HUB" keepalive --once >/dev/null
check "the hub is torn down" GONE "$(ix_alive "$_hr_hub")"
# one click on a waiting card whose hub stopped: the opening page, the restart, the card
check "one click, 1: the card's hub is stopped, so the opening page shows" "start();" "$(ireq GET /go/card-r)"
out="$(ibody "$(ireq POST /api/restore '{"id":"card-r"}')")"
check "one click, 2: the restart answers with the card's address" "http://127.0.0.1:$(cat "$HR/port")/decision/card-r" "$(jq -r .url <<<"$out")"
check "one click, 3: the card still waits" pending "$(jq -r .state "$UI_INDEX_STATE/entries/card-r.json")"
check "one click, 4: and opens" "302 Found" "$(ireq GET /go/card-r)"
UI_HUB_STATE="$HR" bash "$HUB" stop >/dev/null
rm -f "$HR/outbox/"card-r.fix-*.json "$HR/inbox/card-r.json" "$HR/html/card-r.html"   # the hub's own copy is lost
out="$(ibody "$(ireq POST /api/restore '{"id":"card-r"}')")"
check "restore brings the card back" "RESTORED card-r" "$(jq -r '.message' <<<"$out")"
check "and its kept answer (no answer lost)" "answers restored 1" "$(jq -r '.message' <<<"$out")"
check "the hub runs again" RUNNING "$(UI_HUB_STATE="$HR" bash "$HUB" status | cut -d' ' -f1)"
check "the card is pending again" PRESENT "$( [[ -f "$HR/inbox/card-r.json" ]] && echo PRESENT || echo MISSING)"
check "with its page" "round one" "$(cat "$HR/html/card-r.html" 2>/dev/null)"
check "and its kept answer" "fix the contrast" "$(UI_HUB_STATE="$HR" bash "$HUB" answers --id card-r)"
check "the entry points at the restored hub" "http://127.0.0.1:$(cat "$HR/port")/decision/card-r" "$(jq -r .url "$UI_INDEX_STATE/entries/card-r.json")"
check "and is live" "302 Found" "$(ireq GET /go/card-r)"
# a final answer: the index records it; a restore gives the answer back, no new card
final='{"id":"card-r","selection":"Use: Option B (as-is, final)"}'
printf 'POST /api/answer HTTP/1.1\r\nContent-Length: %s\r\n\r\n%s' "${#final}" "$final" \
    | UI_HUB_STATE_DIR="$HR" bash "$HANDLER" >/dev/null
check "the index marks the card answered" answered "$(jq -r .state "$UI_INDEX_STATE/entries/card-r.json")"
out="$(ibody "$(ireq GET /api/index)" | jq -c '.entries[] | select(.id == "card-r")')"
check "the list says in plain words what the user answered" 'You approved Option B.' "$(jq -r '.answer.lines[0].text' <<<"$out")"
UI_HUB_STATE="$HR" bash "$HUB" stop >/dev/null
# asked again under the same id: it waits, although an older answer exists
jq -n '{id: "card-r", title: "Card R", created: 1700000001}' >"$HR/inbox/card-r.json"
ireq POST /api/restore '{"id":"card-r"}' >/dev/null
check "a card asked again under its id still waits after a restart" pending "$(jq -r .state "$UI_INDEX_STATE/entries/card-r.json")"
UI_HUB_STATE="$HR" bash "$HUB" stop >/dev/null
rm -f "$HR/inbox/card-r.json" "$HR/outbox/card-r.json"
out="$(UI_INDEX_STATE="$UI_INDEX_STATE" bash "$INDEX" restore --id card-r)"
check "restore of an answered card" "card answered" "$out"
check "gives the final answer back" "Use: Option B" "$(cat "$HR/outbox/card-r.json" 2>/dev/null)"
check "and asks nothing again" MISSING "$( [[ -f "$HR/inbox/card-r.json" ]] && echo PRESENT || echo MISSING)"
UI_HUB_STATE="$HR" bash "$HUB" stop >/dev/null

# --- the index survives a restart and rebuilds its list -----------------------
out="$(bash "$INDEX" start)"; rc=$?
check_rc "the index starts" 0 "$rc"
check "on its port" "RUNNING http://127.0.0.1:$UI_INDEX_PORT" "$out"
check "with the entries on disk" "entries=2" "$out"
check "the index start is idempotent" "RUNNING" "$(bash "$INDEX" start)"
check "stop" "stopped" "$(bash "$INDEX" stop)"
out="$(bash "$INDEX" status)"; rc=$?
check_rc "status of a stopped index exits 1" 1 "$rc"
check "list reads the entries while it is stopped" "ENTRY card-r answered" "$(bash "$INDEX" list)"
out="$(bash "$INDEX" start)"
check "a restarted index rebuilds its list" "entries=2" "$out"
check "and serves it" "card-a,card-r" "$(ibody "$(ireq GET /api/index)" | jq -r '[.entries[].id] | join(",")')"
out="$(bash "$INDEX" unregister --id card-a)"
check "unregister from the command line" "UNREGISTERED card-a" "$out"
check "drops its saved state" MISSING "$( [[ -d "$UI_INDEX_STATE/saved/card-a" ]] && echo PRESENT || echo MISSING)"
bash "$INDEX" stop >/dev/null

# --- no server but the index binds the index port ------------------------------
out="$(UI_HUB_STATE="$_ixtmp/hub-p" bash "$HUB" start --port "$UI_INDEX_PORT" 2>&1)"; rc=$?
check_rc "a hub refuses the index port" 1 "$rc"
check "and says why" "ui-mode index port" "$out"
out="$(UI_HUB_STATE="$_ixtmp/hub-p" UI_HUB_PORT="$UI_INDEX_PORT" bash "$HUB" start --port auto 2>&1)"
check "--port auto skips the index port" "RUNNING http://127.0.0.1:$((UI_INDEX_PORT + 1))" "$out"
UI_HUB_STATE="$_ixtmp/hub-p" bash "$HUB" stop >/dev/null
ix_proc
out="$(UI_HUB_STATE="$_ixtmp/hub-p" bash "$HUB" serve --pid "$IX_PID" --port "$UI_INDEX_PORT" 2>&1)"; rc=$?
check_rc "serve refuses a server on the index port" 1 "$rc"

# --- a new round replaces the older rounds of its design ------------------------
HN="$_ixtmp/hub-n"
ix_state() { jq -r .state "$UI_INDEX_STATE/entries/$1.json" 2>/dev/null; }
ix_ask() { UI_HUB_STATE="$HN" bash "$HUB" ask "$1" "Card $1" "$_ixtmp/r.html" --lane lane-n 2>&1; }
UI_HUB_STATE="$HN" bash "$HUB" start --port auto >/dev/null
ix_ask site-r1 >/dev/null; ix_ask other-r1 >/dev/null; ix_ask site-r2 >/dev/null
check "r2 opens: r1 does not wait in the index" answered "$(ix_state site-r1)"
check "r2 waits" pending "$(ix_state site-r2)"
check "another design of the lane still waits" pending "$(ix_state other-r1)"
ix_ask site-r3 >/dev/null
check "r1, r2, r3: only r3 waits" "answered answered pending" "$(ix_state site-r1) $(ix_state site-r2) $(ix_state site-r3)"
UI_HUB_STATE="$HN" bash "$HUB" keepalive --once >/dev/null
check "a heartbeat round keeps it so" "answered answered pending" "$(ix_state site-r1) $(ix_state site-r2) $(ix_state site-r3)"
check "the list says in plain words what happened" "site-r2" "$(ibody "$(ireq GET /api/index)" | jq -r '.entries[] | select(.id == "site-r1") | .answer.lines[0].text')"
ireq POST /api/restore '{"id":"site-r1"}' >/dev/null
check "a restore does not make a replaced round wait again" "answered site-r3" "$(ix_state site-r1) $(cd "$HN/inbox" && ls site-* | sed 's/\.json//')"
# the index does not answer while the round opens: the next heartbeat round tells it
UI_INDEX_SEND=false ix_ask site-r4 >/dev/null
check "no index at that moment: it still holds the old state" pending "$(ix_state site-r3)"
UI_HUB_STATE="$HN" bash "$HUB" keepalive --once >/dev/null
check "the next heartbeat round corrects it" answered "$(ix_state site-r3)"
# the live incident: r10 waits in the hub and the index while r11 gets its final answer
ix_ask live-r11 >/dev/null; ix_ask live-r10 >/dev/null
check "an older round that lingers" "pending pending" "$(ix_state live-r10) $(ix_state live-r11)"
final='{"id":"live-r11","selection":"Use: Option A (as-is, final)"}'
printf 'POST /api/answer HTTP/1.1\r\nContent-Length: %s\r\n\r\n%s' "${#final}" "$final" \
    | UI_HUB_STATE_DIR="$HN" bash "$HANDLER" >/dev/null
check "waits no more once the later round is answered" "answered answered" "$(ix_state live-r10) $(ix_state live-r11)"
# asked again after it was replaced: the old record never comes back as an answer
ix_ask site-r1 >/dev/null
UI_HUB_STATE="$HN" bash "$HUB" stop >/dev/null
ireq POST /api/restore '{"id":"site-r1"}' >/dev/null
check "a replaced round that is asked again waits after a restore" pending "$(ix_state site-r1)"
check "with no answer" MISSING "$( [[ -f "$HN/outbox/site-r1.json" ]] && echo PRESENT || echo MISSING)"
UI_HUB_STATE="$HN" bash "$HUB" stop >/dev/null

for p in "${_ix_pids[@]}"; do kill "$p" 2>/dev/null; done
for _kv in "${_ix_saved[@]}"; do
    if [[ "${_kv#*=}" == __unset__ ]]; then unset "${_kv%%=*}"; else export "${_kv%%=*}=${_kv#*=}"; fi
done
rm -rf "${_ixtmp:?}"
