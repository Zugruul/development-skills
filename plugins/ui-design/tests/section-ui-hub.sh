#!/usr/bin/env bash
# section-ui-hub.sh -- sourced by run-tests.sh; do not run standalone.
# The decision hub: its request handler (driven with raw HTTP on stdin, no
# port), its CLI (ask/answers/status/start/stop) against a stub socat, and its
# state dir in the main checkout when called from a linked worktree.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/ui-design/tests/run-tests.sh" >&2; exit 2; }
echo "== ui-hub (handler on stdin, CLI on a stub socat) =="

HUB="$PLUGIN/scripts/ui-hub.sh"
HANDLER="$PLUGIN/scripts/src/hub-handler.sh"
_hubtmp="$(mktemp -d)"
export UI_HUB_STATE="$_hubtmp/hub"
# The handshake probe (GET /api/state on the port) answers only for a port a
# stub listener holds, so no test opens a socket.
export UI_HUB_PROBE="$FIX/stub-probe/probe"

# req METHOD PATH [BODY] -- one raw HTTP/1.1 request through the handler.
req() {
    local body="${3:-}"
    if [[ -n "$body" ]]; then
        printf '%s %s HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nContent-Length: %s\r\n\r\n%s' \
            "$1" "$2" "${#body}" "$body" | UI_HUB_STATE_DIR="$UI_HUB_STATE" bash "$HANDLER"
    else
        printf '%s %s HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n' "$1" "$2" | UI_HUB_STATE_DIR="$UI_HUB_STATE" bash "$HANDLER"
    fi
}

# --- CLI without a server -------------------------------------------------
out="$(bash "$HUB" status)"; rc=$?
check "status with no server: STOPPED" "STOPPED" "$out"
check_rc "status with no server exits 1" 1 "$rc"
for d in inbox outbox html archive/asked archive/answers; do
    r=MISSING; [[ -d "$UI_HUB_STATE/$d" ]] && r=PRESENT
    check "state dir has $d/" PRESENT "$r"
done
# --- wait: what every client can run to catch the human's Send ----------------
# A live process stands in for the hub: wait ends with exit 4 once it is gone.
sleep 300 & _fakehub=$!
echo "$_fakehub" >"$UI_HUB_STATE/pid"; echo 4798 >"$UI_HUB_STATE/port"
out="$(bash "$HUB" wait --id w1 --timeout 1 2>&1)"; rc=$?
check_rc "wait with no answer ends at its timeout with exit 5" 5 "$rc"
check "and says it is still waiting" "WAITING w1" "$out"
( sleep 1; echo '{"id":"w1"}' >"$UI_HUB_STATE/outbox/w1.json" ) & _w=$!
out="$(UI_HUB_WAIT_TICK=0.2 bash "$HUB" wait --id w1 --timeout 20 2>&1)"; rc=$?
wait "$_w"
check_rc "wait ends with exit 0 when the answer arrives" 0 "$rc"
check "naming the round" "ANSWERED w1" "$out"
check "and leaves the answer for answers --consume" "w1" "$(bash "$HUB" answers --consume --id w1)"
echo '{"id":"w10"}' >"$UI_HUB_STATE/outbox/w10.json"
out="$(bash "$HUB" wait --id w1 --timeout 1 2>&1)"; rc=$?
check_rc "another round's answer does not end it" 5 "$rc"
rm -f "$UI_HUB_STATE/outbox/w10.json"
bash "$HUB" wait --timeout 1 >/dev/null 2>&1; rc=$?
check_rc "wait needs --id" 1 "$rc"
bash "$HUB" wait --id w1 --timeout soon >/dev/null 2>&1; rc=$?
check_rc "and a whole number of seconds" 1 "$rc"
# D10: a hub that dies while wait runs ends it with exit 4, never a wait forever.
( sleep 1; kill "$_fakehub" ) & _w=$!
out="$(UI_HUB_WAIT_TICK=0.2 bash "$HUB" wait --id w2 --timeout 0 2>&1)"; rc=$?
wait "$_w"; wait "$_fakehub" 2>/dev/null
check_rc "wait exits 4 when the hub stops while it waits" 4 "$rc"
check "and says the hub is gone" "HUB GONE" "$out"
out="$(bash "$HUB" wait --id w2 --timeout 0 2>&1)"; rc=$?
check_rc "wait --timeout 0 on a stopped hub exits 4 at once" 4 "$rc"
echo '{"id":"w3"}' >"$UI_HUB_STATE/outbox/w3.json"
out="$(bash "$HUB" wait --id w3 --timeout 0 2>&1)"; rc=$?
check_rc "an answer already there ends wait with 0, hub or not" 0 "$rc"
rm -f "$UI_HUB_STATE/outbox/w3.json" "$UI_HUB_STATE/pid"

echo '<h1>d</h1>' >"$_hubtmp/d.html"
out="$(bash "$HUB" ask d1 "T" "$_hubtmp/d.html" --blocking)"; rc=$?
check "hub ask" "asked 'd1'" "$out"
check "ask with no server says how to start it" "server STOPPED" "$out"
check_rc "ask with no server exits 3 (D10)" 3 "$rc"
check "ask copies the page into html/" "<h1>d</h1>" "$(cat "$UI_HUB_STATE/html/d1.html" 2>/dev/null)"
card="$(cat "$UI_HUB_STATE/inbox/d1.json" 2>/dev/null)"
check "ask writes the card id" '"id": "d1"' "$card"
check "ask writes the card title" '"title": "T"' "$card"
check "ask --blocking flags the card" '"blocking": true' "$card"
check "ask stamps the card's creation time" '"created": ' "$card"
# the worktree that asks: the graph engine shows the card under that lane's NEEDS YOU
mkdir -p "$_hubtmp/wt" && git -C "$_hubtmp/wt" init -q 2>/dev/null
_wt="$(cd -P "$_hubtmp/wt" && pwd -P)"
( cd "$_hubtmp/wt" && bash "$HUB" ask d2 "T2" "$_hubtmp/d.html" >/dev/null 2>&1 )
check "ask names the worktree that asks" "$_wt" "$(jq -r '.worktree' "$UI_HUB_STATE/inbox/d2.json" 2>/dev/null)"
mkdir -p "$_hubtmp/nogit"
( cd "$_hubtmp/nogit" && GIT_CEILING_DIRECTORIES="$_hubtmp" bash "$HUB" ask d3 "T3" "$_hubtmp/d.html" >/dev/null 2>&1 )
check "outside a repository the card has no worktree" "null" "$(jq -r '.worktree' "$UI_HUB_STATE/inbox/d3.json" 2>/dev/null)"
rm -f "$UI_HUB_STATE/inbox/d2.json" "$UI_HUB_STATE/inbox/d3.json"
out="$(bash "$HUB" ask 2>&1)"; rc=$?
check_rc "ask without arguments exits 1" 1 "$rc"
out="$(bash "$HUB" bogus 2>&1)"; rc=$?
check_rc "an unknown command exits 1" 1 "$rc"
check "an unknown command prints the usage" "ui-hub.sh ask" "$out"

# --- handler: GET ---------------------------------------------------------
out="$(req GET /)"
check "GET / answers 200" "HTTP/1.0 200 OK" "$out"
check "GET / serves the hub page as html" "Content-Type: text/html; charset=utf-8" "$out"
check "GET / is the decision hub" "Decision hub" "$out"
check "GET /index.html is the hub page too" "Decision hub" "$(req GET /index.html)"
out="$(req GET /api/state)"
check "GET /api/state answers json" "Content-Type: application/json" "$out"
check "hub state has pending" '"id": "d1"' "$out"
check "hub state carries the hub revision" '"hubRev": "' "$out"
check "a pending card carries its page revision" '"rev": ' "$out"
check "a pending card keeps its blocking flag" '"blocking": true' "$out"
out="$(req GET '/decision/d1?rev=1')"
check "GET /decision/<id> serves the asked page" "<h1>d</h1>" "$out"
check "the decision page is html" "Content-Type: text/html; charset=utf-8" "$out"
out="$(req GET /decision/nope)"
check "an unknown decision is 404" "HTTP/1.0 404 Not Found" "$out"
check "an unknown decision says so" "unknown decision" "$out"
out="$(req GET /vendor/axe.min.js)"
check "axe-core is served to the options page" "Content-Type: text/javascript; charset=utf-8" "$out"
check "axe-core is the vendored engine" "axe" "$out"
mkdir -p "$UI_HUB_STATE/shots/d1"; printf '\211PNG\r\n' >"$UI_HUB_STATE/shots/d1/A-light.png"
out="$(req GET /shots/d1/A-light.png)"
check "a screenshot is served from the hub state (N21)" "Content-Type: image/png" "$out"
check "a missing screenshot is 404" "HTTP/1.0 404" "$(req GET /shots/d1/Z-dark.png)"
check "a screenshot path cannot leave shots/" "HTTP/1.0 404" "$(req GET /shots/../pid)"
out="$(req GET /nowhere)"
check "an unknown path is 404" "HTTP/1.0 404 Not Found" "$out"
len="$(req GET /decision/d1 | sed -n 's/^Content-Length: \([0-9]*\).*/\1/p')"
check_rc "Content-Length is the body's byte count" "$(wc -c <"$UI_HUB_STATE/html/d1.html" | tr -d ' ')" "${len:-0}"

# --- handler: POST --------------------------------------------------------
out="$(req POST /api/answer '{"id":"d1","selection":"- Use: Option A"}')"
check "hub answer accepted" '"ok": true' "$out"
r=GONE; [[ -f "$UI_HUB_STATE/inbox/d1.json" ]] && r=STILL
check "an answered card leaves the inbox" GONE "$r"
r=MISSING; [[ -f "$UI_HUB_STATE/archive/asked/d1.json" ]] && r=ARCHIVED
check "an answered card is archived" ARCHIVED "$r"
ans="$(cat "$UI_HUB_STATE/outbox/d1.json" 2>/dev/null)"
check "the answer keeps the card title" '"title": "T"' "$ans"
check "the answer carries the selection" '"selection": "- Use: Option A"' "$ans"
check "the answer is time-stamped" '"answered": ' "$ans"
out="$(req GET /api/state)"
check "an answered card shows under answered" "Use: Option A" "$out"
# an answered card's page (a reload after Send) says Answered, with the answer; no next round: no link
out="$(req GET /decision/d1)"
check "an answered page says Answered" '<b>Answered.</b> Your answer is sent.' "$out"
check "an answered page shows the answer" '- Use: Option A</pre>' "$out"
check "a page without <body>: the Answered box comes first" '<div id="hub-answered"' "$(sed -n $'/^\r$/{n;p;q;}' <<<"$out" | cut -c1-24)"
check_absent "no later round pending: no next-round link" 'Next round' "$out"
len="$(sed -n 's/^Content-Length: \([0-9]*\).*/\1/p' <<<"$out")"
check_rc "an answered page's Content-Length is its byte count" "$(printf '%s' "${out#*$'\r\n\r\n'}" | wc -c | tr -d ' ')" "${len:-0}"
# a later round of the same design is pending: the answered round links to it, the lowest round above it
printf '<html><body><h1>r1</h1></body></html>' >"$UI_HUB_STATE/html/des-r1.html"
printf '{"id": "des-r1", "selection": "- Favorite: <B> & more", "answered": 1}' >"$UI_HUB_STATE/outbox/des-r1.json"
for r in des-r3 des-r2 des-r10 desx-r2; do printf '{"id": "%s", "created": 1}' "$r" >"$UI_HUB_STATE/inbox/$r.json"; done
out="$(req GET /decision/des-r1)"
check "the Answered box is first in the body" '<body><div id="hub-answered"' "$out"
printf '<html><body><h1>r2</h1></body></html>' >"$UI_HUB_STATE/html/des-r2.html"
check_absent "a pending round's page has no Answered box" 'hub-answered' "$(req GET /decision/des-r2)"
check "an answered round links to the next pending round" '<a style="color: #0b57d0;" href="/decision/des-r2">Next round: des-r2</a>' "$out"
check "the answer text is escaped" '- Favorite: &lt;B&gt; &amp; more' "$out"
check_absent "a pending round of another design is not linked" 'desx-r2' "$out"
mkdir -p "$UI_HUB_STATE/archive/answers"; mv "$UI_HUB_STATE/outbox/des-r1.json" "$UI_HUB_STATE/archive/answers/des-r1.json"
check "a consumed answer says the agent received it" 'The agent received your answer.' "$(req GET /decision/des-r1)"
rm -f "$UI_HUB_STATE/archive/answers/des-r1.json" "$UI_HUB_STATE"/inbox/des-r{2,3,10}.json "$UI_HUB_STATE/inbox/desx-r2.json" "$UI_HUB_STATE/html/des-r1.html" "$UI_HUB_STATE/html/des-r2.html"
# what was sent, in plain words, with the raw text behind a summary
printf '%s' '{"id": "pl-r1", "selection": "### UI selection — pl\n- Favorite: Option B — Airy\n- Liked aspects:\n  - Option A (Compact): dense layout\n- Element notes:\n  - Option B [ul.list > li.row > svg.noted] \"\": make it green\n  - Option B [button.b] \"Save <it>\": bigger: please\n- Notes: less blue\nand calm", "answered": 1}' >"$UI_HUB_STATE/outbox/pl-r1.json"
echo '<body>pl</body>' >"$UI_HUB_STATE/html/pl-r1.html"
out="$(req GET /decision/pl-r1)"
check "plain words: the favorite" '<li>Closest to what you want: Airy.</li>' "$out"
check "plain words: the liked aspects" '<li>You like in Compact: dense layout.</li>' "$out"
check "plain words: a note on an icon, with no selector in the text" '>Your note on an icon: make it green</li>' "$out"
check "plain words: a note on an element with text" '>Your note on “Save &lt;it&gt;”: bigger: please</li>' "$out"
check "the note keeps its place for the page" 'data-path="button.b"' "$out"
check "plain words: the free text, all lines" '<li>You wrote: less blue and calm</li>' "$out"
check_absent "no newer round: none is named" 'data-later="pl' "$out"
echo '{"id": "pl-r3", "selection": "x"}' >"$UI_HUB_STATE/outbox/pl-r3.json"
check "an old round names the newer one that was answered too" 'data-later="pl-r3"' "$(req GET /decision/pl-r1)"
rm -f "$UI_HUB_STATE/outbox/pl-r3.json"
printf '{"id": "pl-r1", "created": 2}' >"$UI_HUB_STATE/inbox/pl-r1.json"
check_absent "a card asked again under its id is not shown as answered" 'hub-answered' "$(req GET /decision/pl-r1)"
rm -f "$UI_HUB_STATE/inbox/pl-r1.json" "$UI_HUB_STATE/outbox/pl-r1.json" "$UI_HUB_STATE/html/pl-r1.html"
# the options page reloads after a final Send (not after a kept fix request), so the Answered box shows
check "the options page reloads after a final Send" 'if (!keep) setTimeout(() => location.reload(), 800);' "$(cat "$PLUGIN/templates/ui-options.html")"
out="$(bash "$HUB" answers --consume 2>&1)"; rc=$?
check_rc "a bare answers --consume is refused (D9)" 2 "$rc"
check "and names --id and --all" "--id" "$out"
check "the refused consume archived nothing" "Use: Option A" "$(bash "$HUB" answers)"
out="$(bash "$HUB" answers --consume --all)"
check "hub answer collected" "Use: Option A" "$out"
check_rc "an answer prints on one line" 1 "$(wc -l <<<"$out" | tr -d ' ')"
out="$(bash "$HUB" answers)"
check_absent "hub consume archived it" "d1" "$out"
r=MISSING; [[ -f "$UI_HUB_STATE/archive/answers/d1.json" ]] && r=ARCHIVED
check "a consumed answer lands in archive/answers" ARCHIVED "$r"

out="$(req POST /api/answer '{"id":"d1"')"
check "a malformed answer is 400" "HTTP/1.0 400 Bad Request" "$out"
check "a malformed answer names the expected shape" "expected JSON {id, selection}" "$out"
out="$(req POST /api/answer '{"id":"d1"}')"
check "an answer without a selection is 400" "HTTP/1.0 400 Bad Request" "$out"
out="$(req POST /api/elsewhere '{"id":"d1","selection":"x"}')"
check "POST to another path is 404" "HTTP/1.0 404 Not Found" "$out"

# keep: partial feedback goes to the agent, the card stays pending.
bash "$HUB" ask d2 "Two" "$_hubtmp/d.html" >/dev/null
out="$(req POST /api/answer '{"id":"d2","selection":"### A11y fixes requested","keep":true}')"
check "a kept answer is accepted" '"kept": true' "$out"
r=STILL; [[ -f "$UI_HUB_STATE/inbox/d2.json" ]] || r=GONE
check "a kept answer leaves the card pending" STILL "$r"
kept="$(cd "$UI_HUB_STATE/outbox" && ls d2.fix-*.json 2>/dev/null)"
check "a kept answer is filed as <id>.fix-<time>.json" "d2.fix-" "$kept"

# answers --id matches the id and its kept fixes, never a longer id.
bash "$HUB" ask d20 "Twenty" "$_hubtmp/d.html" >/dev/null
req POST /api/answer '{"id":"d20","selection":"- Use: Option B"}' >/dev/null
out="$(bash "$HUB" answers --id d2)"
check "answers --id includes the id's kept fix" "A11y fixes requested" "$out"
check_absent "answers --id never matches a longer id" "Option B" "$out"
out="$(bash "$HUB" answers --consume --id d2)"
out="$(bash "$HUB" answers)"
check "a scoped consume leaves other cards' answers" "Option B" "$out"
check_absent "a scoped consume took its own answer" "A11y fixes requested" "$out"

# --- a new round replaces the older rounds of its design that still wait --------
_sp_old="$UI_HUB_STATE"; export UI_HUB_STATE="$_hubtmp/rounds"
sp_ask() { bash "$HUB" ask "$1" "Title $1" "$_hubtmp/d.html" 2>&1; }
sp_pending() { bash "$HUB" status --json | jq -r '[.pending[].id] | sort | join(",")'; } # every id that waits
for r in shop-r1 shop shop-admin-r1 shop-swipe-r1 other-r1 shop-rx; do sp_ask "$r" >/dev/null; done
check "an id without a round replaces nothing" "other-r1,shop,shop-admin-r1,shop-r1,shop-rx,shop-swipe-r1" "$(sp_pending)"
out="$(sp_ask shop-r2)"
check "opening r2 says that it replaced r1" "superseded 'shop-r1'" "$out"
check "r1 and the bare id wait no more; other designs and other endings still do" \
    "other-r1,shop-admin-r1,shop-r2,shop-rx,shop-swipe-r1" "$(sp_pending)"
rec="$(cat "$UI_HUB_STATE/archive/answers/shop-r1.json" 2>/dev/null)"
check "the record of r1 names the round that replaced it" "shop-r2" "$(jq -r .superseded <<<"$rec")"
check "and keeps its title" "Title shop-r1" "$(jq -r .title <<<"$rec")"
check "the card of r1 is archived" PRESENT "$( [[ -f "$UI_HUB_STATE/archive/asked/shop-r1.json" ]] && echo PRESENT || echo MISSING)"
check "answers never gives r1 as an answer of the human" "none" "none$(bash "$HUB" answers)"
out="$(bash "$HUB" wait --id shop-r1 --timeout 0 2>&1)"; rc=$?
check_rc "a wait on r1 ends with exit 0, also with the hub stopped" 0 "$rc"
check "and says that no answer comes" "SUPERSEDED shop-r1 by shop-r2" "$out"
out="$(req GET /api/state)"
check "the hub page does not show r1 as pending" "false" "$(awk 'body { print } /^\r?$/ { body = 1 }' <<<"$out" | jq 'any(.pending[]; .id == "shop-r1")')"
out="$(req GET /decision/shop-r1)"
check "the page of r1 links to the open round" 'href="/decision/shop-r2"' "$out"
check_absent "and does not say that the human answered it" "Answered." "$out"
out="$(req POST /api/answer '{"id":"shop-r1","selection":"- Use: Option A"}')"
check "a late Send on r1 is refused, never lost in silence" "HTTP/1.0 409 Conflict" "$out"
check "and names the open round" "shop-r2" "$out"
check "nothing is filed for it" MISSING "$( [[ -f "$UI_HUB_STATE/outbox/shop-r1.json" ]] && echo PRESENT || echo MISSING)"
sp_ask shop-r10 >/dev/null
check "r10 replaces r2 (rounds compare as numbers)" "other-r1,shop-admin-r1,shop-r10,shop-rx,shop-swipe-r1" "$(sp_pending)"
check "a late Send on r1 names the last round" "shop-r10" "$(req POST /api/answer '{"id":"shop-r1","selection":"x"}')"
sp_ask shop-r9 >/dev/null
check "an older round that is asked again replaces no newer one" "shop-r10" "$(sp_pending)"
# a draft is not open yet: r10 waits until publish
bash "$HUB" ask shop-r11 "T" "$_hubtmp/d.html" --draft >/dev/null 2>&1
check "a draft of the next round replaces nothing" "shop-r10" "$(sp_pending)"
bash "$HUB" publish shop-r11 --force >/dev/null 2>&1
check "publish replaces every older round" "other-r1,shop-admin-r1,shop-r11,shop-rx,shop-swipe-r1" "$(sp_pending)"
# asked again under its id: it waits like a new card
sp_ask shop-r1 >/dev/null
sleep 300 & _sp_pid=$!
echo "$_sp_pid" >"$UI_HUB_STATE/pid"; echo 4798 >"$UI_HUB_STATE/port"
out="$(bash "$HUB" wait --id shop-r1 --timeout 1 2>&1)"; rc=$?
check_rc "a replaced round that is asked again waits again" 5 "$rc"
check "and takes an answer" '"ok": true' "$(req POST /api/answer '{"id":"shop-r1","selection":"- Use: Option A"}')"
check "which a wait finds" "ANSWERED shop-r1" "$(bash "$HUB" wait --id shop-r1 --timeout 1 2>&1)"
# an answer that the human gave before stays, and a server of a replaced round stops
bash "$HUB" answers --consume --id shop-r1 >/dev/null
sp_ask shop-r1 >/dev/null
( sleep 300 >/dev/null 2>&1 </dev/null & echo "$!" >"$_hubtmp/sp-srv" )
bash "$HUB" serve --pid "$(cat "$_hubtmp/sp-srv")" --port 4797 --design shop-r1 >/dev/null
sp_ask shop-r12 >/dev/null
check "an earlier answer of the human to that round is kept" "Use: Option A" "$(cat "$UI_HUB_STATE/archive/answers"/shop-r1.fix-*.json 2>/dev/null)"
check "the preview server of a replaced round stops" GONE "$(kill -0 "$(cat "$_hubtmp/sp-srv")" 2>/dev/null && echo ALIVE || echo GONE)"
# the human's Send came first: it stays the answer
sp_ask late-r1 >/dev/null
jq '. + {selection: "- Use: Option B", answered: (.created + 1)}' "$UI_HUB_STATE/inbox/late-r1.json" >"$UI_HUB_STATE/outbox/late-r1.json"
sp_ask late-r2 >/dev/null
check "a Send that came just before the new round stays the answer" "ANSWERED late-r1" "$(bash "$HUB" wait --id late-r1 --timeout 1 2>&1)"
check "with no record over it" MISSING "$( [[ -f "$UI_HUB_STATE/archive/answers/late-r1.json" ]] && echo PRESENT || echo MISSING)"
rm -f "$UI_HUB_STATE"/inbox/*.json
# an older round that the heartbeat loop parked closes too
sp_ask park-r1 >/dev/null; mv "$UI_HUB_STATE/inbox/park-r1.json" "$UI_HUB_STATE/parked/park-r1.json"
sp_ask park-r2 >/dev/null
check "a parked older round closes too" "MISSING park-r2" "$( [[ -f "$UI_HUB_STATE/parked/park-r1.json" ]] && echo PRESENT || echo MISSING) $(jq -r .superseded "$UI_HUB_STATE/archive/answers/park-r1.json" 2>/dev/null)"
rm -f "$UI_HUB_STATE"/inbox/*.json
# rounds left from an older version: the answer to a later round closes them
sp_ask left-r13 >/dev/null
for r in left-r10 left-r12 left-r14 lefty-r1; do jq --arg id "$r" '.id = $id' "$UI_HUB_STATE/inbox/left-r13.json" >"$UI_HUB_STATE/inbox/$r.json"; done
mv "$UI_HUB_STATE/inbox/left-r10.json" "$UI_HUB_STATE/parked/left-r10.json"
req POST /api/answer '{"id":"left-r13","selection":"fix this","keep":true}' >/dev/null
check "a kept answer closes no round" "left-r12,left-r13,left-r14,lefty-r1" "$(sp_pending)"
req POST /api/answer '{"id":"left-r13","selection":"Use: Option A (as-is, final)"}' >/dev/null
check "the final answer to r13 closes the older rounds only" "left-r14,lefty-r1" "$(sp_pending)"
check "a parked one too" left-r13 "$(jq -r .superseded "$UI_HUB_STATE/archive/answers/left-r10.json" 2>/dev/null)"
check "the answer to r13 stays" "Use: Option A" "$(bash "$HUB" answers --id left-r13)"
rm -f "$UI_HUB_STATE"/inbox/*.json
# the same name in another lane and worktree is another design; one lane may use two worktrees
sp_card() { jq -n --arg id "$1" --arg w "$2" --arg l "$3" '{id: $id, title: $id, created: 1, worktree: $w, lane: $l}' >"$UI_HUB_STATE/inbox/$1.json"; }
sp_card login-r1 /wt/a lane-a; sp_card login-r2 /wt/b lane-a; sp_card login-r3 /wt/c lane-c; sp_card login-r4 /wt/b lane-a
out="$(bash "$HUB" supersede --id login-r4)"
check "supersede --id closes the older rounds of that lane" "superseded 'login-r1'" "$out"
check "not one of another lane and worktree" "login-r3,login-r4" "$(sp_pending)"
bash "$HUB" supersede >/dev/null 2>&1; rc=$?
check_rc "supersede needs --id" 1 "$rc"
bash "$HUB" supersede --id nope-r9 >/dev/null 2>&1; rc=$?
check_rc "and a round that the hub knows" 1 "$rc"
kill "$_sp_pid" "$(cat "$_hubtmp/sp-srv")" 2>/dev/null; wait "$_sp_pid" 2>/dev/null
export UI_HUB_STATE="$_sp_old"

# --- lifecycle on the stub socat -----------------------------------------
export STUB_SOCAT_DIR="$_hubtmp/socat"; mkdir -p "$STUB_SOCAT_DIR"
_oldpath="$PATH"
export PATH="$FIX/stub-socat:$PATH"
port=$((20000 + RANDOM % 20000))
out="$(bash "$HUB" start --port "$port")"; rc=$?
check "hub starts" "RUNNING http://127.0.0.1:$port" "$out"
check "start says socat is the server" "SERVER socat" "$out"
check_rc "start exits 0" 0 "$rc"
# the stub is a bash script: give it time to record and "bind" under load
for _ in $(seq 1 50); do [[ -d "$STUB_SOCAT_DIR/held-$port" ]] && break; sleep 0.1; done
args="$(cat "$STUB_SOCAT_DIR/args" 2>/dev/null)"
check "the listener binds 127.0.0.1 only" "TCP-LISTEN:$port,bind=127.0.0.1" "$args"
check "the listener forks one handler per connection" ",fork" "$args"
check "each connection runs the handler" "SYSTEM:" "$args"
out="$(bash "$HUB" status)"
check "status reports the running hub" "RUNNING http://127.0.0.1:$port pending=" "$out"
out="$(bash "$HUB" start --port "$port")"
check "start is idempotent" "RUNNING http://127.0.0.1:$port" "$out"
out="$(bash "$HUB" ask d3 "Three" "$_hubtmp/d.html")"
check "ask names the running hub" "hub: http://127.0.0.1:$port" "$out"

# D8 (#298): /api/state names its state dir and hub id; ask checks them.
st="$(req GET /api/state)"
check "/api/state names the state dir" "\"stateDir\": \"$UI_HUB_STATE\"" "$st"
check "/api/state carries the hub id" "\"hubId\": \"$(cat "$UI_HUB_STATE/hub-id" 2>/dev/null)\"" "$st"
r=EMPTY; [[ -s "$UI_HUB_STATE/hub-id" ]] && r=SET
check "start writes a hub id" SET "$r"
printf '{"hubRev": "1", "stateDir": "/elsewhere/ui-hub", "hubId": "other", "pending": [], "answered": []}' >"$_hubtmp/other-state.json"
out="$(STUB_PROBE_ANSWER="$_hubtmp/other-state.json" bash "$HUB" ask d4 "Four" "$_hubtmp/d.html" 2>&1)"; rc=$?
check_rc "ask to a port that answers as another hub exits 3" 3 "$rc"
check "and names the other hub's state dir" "/elsewhere/ui-hub" "$out"
out="$(UI_HUB_PROBE=false bash "$HUB" ask d4 "Four" "$_hubtmp/d.html" 2>&1)"; rc=$?
check_rc "ask to a live pid whose port answers nothing exits 3" 3 "$rc"
check "and says nothing answers" "nothing answers on port $port" "$out"

# D11: status --json for callers (pending cards with ids and ages).
out="$(bash "$HUB" status --json)"; rc=$?
check_rc "status --json exits 0 while running" 0 "$rc"
check "status --json: running" '"running":true' "$(jq -c '{running}' <<<"$out")"
check "status --json: the url" "\"url\":\"http://127.0.0.1:$port\"" "$(jq -c '{url}' <<<"$out")"
check "status --json: pending ids" '"d3"' "$(jq -c '[.pending[].id]' <<<"$out")"
check "status --json: each card has an age" "number" "$(jq -r '.pending[0].ageSeconds | type' <<<"$out")"
check "status --json: the state dir" "$UI_HUB_STATE" "$(jq -r .stateDir <<<"$out")"

# D2: a draft card is served but not shown, until the gate passed and publish.
out="$(bash "$HUB" ask d5 "Five" "$_hubtmp/d.html" --draft)"; rc=$?
check_rc "ask --draft exits 0" 0 "$rc"
check "ask --draft says it is a draft and what comes next" "drafted 'd5'" "$out"
check "ask --draft names the gate" "ui-gate.sh d5" "$out"
check_absent "a draft is not pending on the hub" '"id": "d5"' "$(req GET /api/state)"
check "a draft page is served for the gate" "<h1>d</h1>" "$(req GET /decision/d5)"
check "status --json lists drafts" '"d5"' "$(bash "$HUB" status --json | jq -c '[.drafts[].id]')"
out="$(bash "$HUB" publish d5 2>&1)"; rc=$?
check_rc "publish without a passing gate is refused" 1 "$rc"
check "and says to run the gate" "ui-gate.sh d5" "$out"
_dom="$_hubtmp/clean-dom.html"
printf '<html><body><pre id="audit-result" hidden="" data-done="1">{"done":true,"template":"2","axe":"ran","runs":[{"theme":"light","lang":"en","issues":[]}]}</pre></body></html>\n' >"$_dom"
mkdir -p "$_hubtmp/chrome"
STUB_CHROME_DIR="$_hubtmp/chrome" STUB_CHROME_DOM="$_dom" UI_GATE_CHROME="$FIX/stub-chrome/chrome" bash "$PLUGIN/scripts/ui-gate.sh" d5 >/dev/null 2>&1
out="$(bash "$HUB" publish d5 2>&1)"; rc=$?
check_rc "publish after a passing gate exits 0" 0 "$rc"
check "publish names the hub" "published 'd5'" "$out"
check "a published card is pending" '"id": "d5"' "$(req GET /api/state)"
r=STILL; [[ -f "$UI_HUB_STATE/drafts/d5.json" ]] || r=GONE
check "publish moves the card out of drafts" GONE "$r"
bash "$HUB" ask d6 "Six" "$_hubtmp/d.html" --draft >/dev/null
STUB_CHROME_DIR="$_hubtmp/chrome" STUB_CHROME_DOM="$_dom" UI_GATE_CHROME="$FIX/stub-chrome/chrome" bash "$PLUGIN/scripts/ui-gate.sh" d6 >/dev/null 2>&1
echo '<h1>changed after the gate</h1>' >"$_hubtmp/d6.html"
bash "$HUB" ask d6 "Six" "$_hubtmp/d6.html" --draft >/dev/null
out="$(bash "$HUB" publish d6 2>&1)"; rc=$?
check_rc "a page changed after its gate cannot be published" 1 "$rc"
out="$(bash "$HUB" publish d6 --force 2>&1)"; rc=$?
check_rc "publish --force publishes anyway" 0 "$rc"
check "and says it skipped the gate" "without a passing gate" "$out"
out="$(bash "$HUB" publish nope 2>&1)"; rc=$?
check_rc "publish of an unknown id exits 1" 1 "$rc"
bash "$HUB" ask d5 "Five" "$_hubtmp/d.html" --draft >/dev/null
check_absent "a re-ask with --draft takes a pending card off the hub" '"id": "d5"' "$(req GET /api/state)"
# review #3: a re-ask with --draft hides the open card before it changes the served page
bash "$HUB" ask d7 "Seven" "$_hubtmp/d.html" >/dev/null
bash "$HUB" ask d7 "Seven" "$_hubtmp/no-such-page.html" --draft >/dev/null 2>&1
check_absent "a re-ask with --draft hides the open card first (even when the copy fails)" '"id": "d7"' "$(req GET /api/state)"

# D7: doctor -- one table of what the hub and the gate need.
out="$(UI_GATE_CHROME="$FIX/stub-chrome/chrome" bash "$HUB" doctor 2>&1)"; rc=$?
check_rc "doctor exits 0 when the gate can run" 0 "$rc"
for row in jq server chrome state hub port; do check "doctor shows the $row row" "$row" "$out"; done
check "doctor names the server type" "socat" "$out"
check "doctor names the port owner" "this hub" "$out"
out="$(UI_GATE_CHROME=/nonexistent/chrome bash "$HUB" doctor 2>&1)"; rc=$?
check_rc "doctor exits 1 when no Chrome can run the gate" 1 "$rc"
check "and says the gate cannot run" "gate cannot run" "$out"

# #55: start must fail loudly when its port is held by someone else.
out="$(UI_HUB_STATE="$_hubtmp/other" bash "$HUB" start --port "$port" 2>&1)"; rc=$?
check_rc "hub start reports failure on an already-bound port" 1 "$rc"
check "the failure names the port" "FAILED to start on port $port" "$out"
r=NONE; [[ -s "$_hubtmp/other/pid" ]] && r=WRITTEN
check "a failed start writes no pid file" NONE "$r"

out="$(bash "$HUB" stop)"; check "hub stop confirms exit (normal path)" "stopped" "$out"
out="$(bash "$HUB" status)"; check "hub status shows STOPPED after confirmed exit" "STOPPED" "$out"
out="$(bash "$HUB" status --json)"; rc=$?
check_rc "status --json exits 1 when stopped" 1 "$rc"
check "status --json says it is not running" '"running":false' "$(jq -c '{running}' <<<"$out")"
out="$(bash "$HUB" stop)"; check "stop with nothing running" "not running" "$out"

# The port defaults to $UI_HUB_PORT, then 4747.
port2=$((20000 + RANDOM % 20000)); [[ "$port2" == "$port" ]] && port2=$((port + 1))
out="$(UI_HUB_PORT="$port2" bash "$HUB" start)"
check "start honours UI_HUB_PORT" "RUNNING http://127.0.0.1:$port2" "$out"
# D8: --port auto skips a held port; a port another hub holds fails loudly.
out="$(UI_HUB_STATE="$_hubtmp/auto" UI_HUB_PORT="$port2" bash "$HUB" start --port auto 2>&1)"; rc=$?
check_rc "start --port auto exits 0" 0 "$rc"
check "start --port auto takes the next free port" "RUNNING http://127.0.0.1:$((port2 + 1))" "$out"
UI_HUB_STATE="$_hubtmp/auto" bash "$HUB" stop >/dev/null
_main_state="$UI_HUB_STATE"
out="$(STUB_PROBE_STATE="$_main_state" UI_HUB_STATE="$_hubtmp/third" bash "$HUB" start --port "$port2" 2>&1)"; rc=$?
check_rc "start on a port another hub holds exits 1" 1 "$rc"
check "and names that hub's state dir" "another hub (state dir $UI_HUB_STATE)" "$out"
check "and offers --port auto" "--port auto" "$out"
bash "$HUB" stop >/dev/null

# #98: stop is truthful against a process that ignores SIGTERM.
_ignoretmp="$(mktemp -d)/hub"; mkdir -p "$_ignoretmp"
bash -c 'trap "" TERM; echo $$ >"$1/pid"; echo 1 >"$1/port"; for _ in $(seq 1 300); do sleep 0.1; done' _ "$_ignoretmp" &
_ignore_pid=$!
for _ in $(seq 1 30); do [[ -s "$_ignoretmp/pid" ]] && break; sleep 0.1; done
out="$(UI_HUB_STATE="$_ignoretmp" bash "$HUB" stop 2>&1)"; rc=$?
check "hub stop is truthful when target ignores SIGTERM" "still running after SIGTERM" "$out"
check_rc "hub stop exits non-zero when target survives SIGTERM" 1 "$rc"
kill -9 "$_ignore_pid" 2>/dev/null
wait "$_ignore_pid" 2>/dev/null

# Without socat, node or python3, start says what is missing.
out="$(UI_HUB_SOCAT=/nonexistent/socat UI_HUB_NODE=/nonexistent/node UI_HUB_PYTHON=/nonexistent/python3 bash "$HUB" start --port "$port" 2>&1)"; rc=$?
check_rc "start without socat, node or python3 exits 1" 1 "$rc"
check "start without a server names socat" "socat" "$out"
check "and the node fallback" "node" "$out"
check "and the python3 fallback" "python3" "$out"

# Without socat: the fallback server in node, else python3, with the same
# handler contract and the 127.0.0.1-only bind, and start says which one runs.
export STUB_SERVER_DIR="$_hubtmp/server"; mkdir -p "$STUB_SERVER_DIR"
_srv="$FIX/stub-server/server"
printf 'GET /api/state HTTP/1.1\r\nHost: x\r\n\r\n' >"$_hubtmp/req-fb"
out="$(UI_HUB_SOCAT=/nonexistent/socat UI_HUB_NODE="$_srv" UI_HUB_PYTHON=/nonexistent/python3 STUB_SERVER_REQUEST="$_hubtmp/req-fb" \
    bash "$HUB" start --port "$port" 2>&1)"; rc=$?
check_rc "socat missing, node present: start exits 0" 0 "$rc"
check "start says the node server runs" "SERVER node (socat is not installed)" "$out"
check "and the hub runs" "RUNNING http://127.0.0.1:$port" "$out"
args="$(cat "$STUB_SERVER_DIR/args" 2>/dev/null)"
check "node runs the server code" "-e" "$args"
check "the node server binds 127.0.0.1 only" "'127.0.0.1'" "$args"
for _ in $(seq 1 30); do [[ -s "$STUB_SERVER_DIR/response" ]] && break; sleep 0.1; done
check "the node server's per-connection command runs the handler" '"hubRev": "' "$(cat "$STUB_SERVER_DIR/response" 2>/dev/null)"
check "stop stops the node server" "stopped" "$(bash "$HUB" stop)"
rm -f "$STUB_SERVER_DIR/response"
out="$(UI_HUB_SOCAT=/nonexistent/socat UI_HUB_NODE=/nonexistent/node UI_HUB_PYTHON="$_srv" STUB_SERVER_REQUEST="$_hubtmp/req-fb" \
    bash "$HUB" start --port "$port" 2>&1)"; rc=$?
check_rc "socat and node missing, python3 present: start exits 0" 0 "$rc"
check "start says the python3 server runs" "SERVER python3 (socat is not installed)" "$out"
args="$(cat "$STUB_SERVER_DIR/args" 2>/dev/null)"
check "python3 runs the server code" "-c" "$args"
check "the python3 server binds 127.0.0.1 only" "'127.0.0.1'" "$args"
for _ in $(seq 1 30); do [[ -s "$STUB_SERVER_DIR/response" ]] && break; sleep 0.1; done
check "the python3 server's per-connection command runs the handler" '"hubRev": "' "$(cat "$STUB_SERVER_DIR/response" 2>/dev/null)"
bash "$HUB" stop >/dev/null
unset STUB_SERVER_DIR

# End to end through the listener's SYSTEM command, from a plugin path with
# a space in it: the handler must still run and answer.
_spaced="$_hubtmp/with space"; mkdir -p "$_spaced"; cp -R "$PLUGIN" "$_spaced/ui-design"
printf 'GET /api/state HTTP/1.1\r\nHost: x\r\n\r\n' >"$_hubtmp/req"
out="$(STUB_SOCAT_REQUEST="$_hubtmp/req" bash "$_spaced/ui-design/scripts/ui-hub.sh" start --port "$port")"
check "start from a path with a space" "RUNNING" "$out"
for _ in $(seq 1 30); do [[ -s "$STUB_SOCAT_DIR/response" ]] && break; sleep 0.1; done
check "the listener's command runs the handler (path with a space)" '"hubRev": "' "$(cat "$STUB_SOCAT_DIR/response" 2>/dev/null)"
bash "$_spaced/ui-design/scripts/ui-hub.sh" stop >/dev/null
export PATH="$_oldpath"
unset STUB_SOCAT_DIR

# --- state dir from a linked worktree (#463) ------------------------------
# With no $UI_HUB_STATE, cards asked from two worktrees land in the MAIN
# checkout's .claude/ui-hub, never in a worktree's own .claude/.
_rr="$_hubtmp/rr"; git_repo "$_rr/main"
(cd "$_rr/main" && git worktree add -q "$_rr/wt-a" -b wt-a && git worktree add -q "$_rr/wt-b" -b wt-b) >/dev/null 2>&1
echo '<p>a</p>' >"$_rr/wt-a/card-a.html"; echo '<p>b</p>' >"$_rr/wt-b/card-b.html"
out="$(cd "$_rr/wt-a" && env -u UI_HUB_STATE bash "$HUB" ask card-a "Card A" "$_rr/wt-a/card-a.html" 2>&1)"
check "ask from worktree A: card accepted" "asked 'card-a'" "$out"
out="$(cd "$_rr/wt-b" && env -u UI_HUB_STATE bash "$HUB" ask card-b "Card B" "$_rr/wt-b/card-b.html" 2>&1)"
check "ask from sibling worktree B: card accepted" "asked 'card-b'" "$out"
r=SPLIT; [[ -f "$_rr/main/.claude/ui-hub/inbox/card-a.json" && -f "$_rr/main/.claude/ui-hub/inbox/card-b.json" ]] && r=SHARED
check "cards from two worktrees land in the main checkout's inbox" SHARED "$r"
r=CLEAN; [[ -d "$_rr/wt-a/.claude/ui-hub" || -d "$_rr/wt-b/.claude/ui-hub" ]] && r=SILOED
check "no state dir under a worktree's own .claude/" CLEAN "$r"

unset UI_HUB_STATE
rm -rf "$_hubtmp"
