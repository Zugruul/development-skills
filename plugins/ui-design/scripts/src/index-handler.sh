#!/usr/bin/env bash
# index-handler.sh — answers ONE HTTP request for the ui-mode index (ui-index.sh).
# The listener runs it once per connection, the connection on stdin and stdout.
#
#   GET  /                 the index page (templates/index.html)
#   GET  /api/state        {index: true, stateDir, hubId, entries: N}
#   GET  /api/index        {now, ttl, entries[]}: each card with live, age, design, round
#                          and, once answered, answer {at, lines} in plain words
#   GET  /go/<id>          302 to the card on its hub when that hub answers; else the
#                          opening page (templates/opening.html), which starts the hub
#                          and goes to the card by itself
#   POST /api/register     {id, url, hubState, lane?, repo?, title?, state?, started?,
#                          hub?, worktree?}: index the card (409 when another hub
#                          holds that id)
#   POST /api/heartbeat    {id, hubState, url?, state?}: 404 "not indexed" when the
#                          index has no entry of that hub (the hub then tears down)
#   POST /api/unregister   {id}: drop the entry and its saved state
#   POST /api/restore      {id}: bring the card and its hub back (index-lib.sh)
#
# Each register and heartbeat saves the card's page, card and answers in saved/<id>/.
# State dir: $UI_INDEX_STATE_DIR (set by ui-index.sh).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/../.." && pwd)"
# shellcheck source=plugins/ui-design/scripts/src/index-lib.sh
source "$HERE/index-lib.sh"
# shellcheck source=plugins/ui-design/scripts/src/repo-root.sh
source "$HERE/repo-root.sh"
IS="${UI_INDEX_STATE_DIR:?UI_INDEX_STATE_DIR must be set}"
PAGE="$PLUGIN/templates/index.html"
mkdir -p "$IS/entries" "$IS/saved"

reason() {
    case "$1" in
        200) echo OK ;; 302) echo Found ;; 400) echo "Bad Request" ;; 404) echo "Not Found" ;;
        409) echo Conflict ;; 501) echo "Not Implemented" ;; 503) echo "Service Unavailable" ;; *) echo Status ;;
    esac
}
send() { # <code> <content-type> <body> [extra header]
    printf 'HTTP/1.0 %s %s\r\nContent-Type: %s\r\nContent-Length: %s\r\n%sConnection: close\r\n\r\n%s' \
        "$1" "$(reason "$1")" "$2" "$(printf '%s' "$3" | wc -c | tr -d ' ')" "${4:-}" "$3"
}
send_json() { send "$1" "application/json" "$2"; }
html_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g' <<<"$1"; }

# body_id <body> -- the id of a JSON body, or nothing when it is no safe id.
body_id() {
    local id
    id="$(jq -r 'if type == "object" then (.id // "" | tostring) else "" end' <<<"$1" 2>/dev/null)"
    ui_index_id_ok "$id" && echo "$id"
}

register() {
    local body="$1" id url hs old now
    id="$(body_id "$body")"
    url="$(jq -r '.url // ""' <<<"$body" 2>/dev/null)"
    hs="$(jq -r '.hubState // ""' <<<"$body" 2>/dev/null)"
    if [[ -z "$id" || ! "$url" =~ ^http://127\.0\.0\.1:[0-9]+(/.*)?$ || -z "$hs" ]]; then
        send_json 400 '{"error": "expected JSON {id, url (http://127.0.0.1:<port>/...), hubState}"}'
        return
    fi
    if [[ ! -d "$hs" ]]; then send_json 400 '{"error": "hubState is no folder"}'; return; fi
    old="$IS/entries/$id.json"
    if [[ -f "$old" && "$(jq -r '.hubState // ""' "$old")" != "$hs" ]]; then
        send_json 409 '{"error": "another hub holds this id"}'
        return
    fi
    now="$(date +%s)"
    ui_index_put "$IS" "$id" "$(jq -c --argjson now "$now" --slurpfile old <(cat "$old" 2>/dev/null) '
        {id, url, hub: (.hub // ""), lane: (.lane // ""), repo: (.repo // ""), title: (.title // .id),
         state: (.state // "pending"), hubState, worktree: (.worktree // "")}
        + {started: ($old[0].started // .started // $now), heartbeat: $now}' <<<"$body")"
    ui_index_snapshot "$IS" "$id" "$hs"
    send_json 200 "$(jq -cn --arg go "/go/$id" --argjson ttl "$(ui_index_ttl)" --argjson beat "$(ui_index_beat)" \
        '{ok: true, go: $go, ttl: $ttl, beat: $beat}')"
}

heartbeat() {
    local body="$1" id hs f
    id="$(body_id "$body")"
    hs="$(jq -r '.hubState // ""' <<<"$body" 2>/dev/null)"
    f="$IS/entries/$id.json"
    if [[ -z "$id" || ! -f "$f" || "$(jq -r '.hubState // ""' "$f")" != "$hs" ]]; then
        send_json 404 '{"error": "not indexed"}'
        return
    fi
    ui_index_put "$IS" "$id" "$(jq -c --argjson now "$(date +%s)" --argjson b "$body" '
        . + {heartbeat: $now}
        + (if ($b.url // "" | test("^http://127\\.0\\.0\\.1:[0-9]+(/.*)?$")) then {url: $b.url} else {} end)
        + (if ($b.hub // "") != "" then {hub: $b.hub} else {} end)
        + (if ($b.state // "") != "" then {state: $b.state} else {} end)' "$f")"
    ui_index_snapshot "$IS" "$id" "$hs"
    send_json 200 '{"ok": true}'
}

unregister() {
    local id
    id="$(body_id "$1")"
    if [[ -z "$id" || ! -f "$IS/entries/$id.json" ]]; then send_json 404 '{"error": "not indexed"}'; return; fi
    rm -f "$IS/entries/$id.json"
    rm -rf "${IS:?}/saved/${id:?}"
    send_json 200 '{"ok": true}'
}

restore() {
    local id out
    id="$(body_id "$1")"
    if [[ -z "$id" ]]; then send_json 400 '{"error": "expected JSON {id}"}'; return; fi
    if out="$(ui_index_restore "$IS" "$id" "$PLUGIN/scripts/ui-hub.sh")"; then
        send_json 200 "$(jq -c --arg m "$out" --arg go "/go/$id" '{ok: true, message: $m, go: $go, url}' "$IS/entries/$id.json")"
    else
        send_json 404 "$(jq -cn --arg m "$out" '{error: $m}')"
    fi
}

go() {
    local id="$1" e url card
    e="$(ui_index_entries "$IS" | jq -c --arg id "$id" '.[] | select(.id == $id)')"
    if [[ -z "$e" ]]; then
        send 404 "text/html; charset=utf-8" "<!doctype html><html lang=\"en\"><title>Not in the list</title><p>The design <b>$(html_escape "$id")</b> is not in the list any more. <a href=\"/\">All designs</a></p></html>"
        return
    fi
    url="$(jq -r '.url' <<<"$e")"
    # ask the hub itself: a recent heartbeat of a hub that died would lead to an error page
    if ui_index_hub_answers "$(jq -r '.hubState' <<<"$e")" "$url"; then
        send 302 "text/plain" "$url" "Location: $url"$'\r\n'
        return
    fi
    card="$(jq -c '{id, title} | tojson | gsub("<"; "\\u003c")' <<<"$e" | jq -r .)"
    send 503 "text/html; charset=utf-8" "$(CARD="$card" awk '
        i = index($0, "__CARD__") { print substr($0, 1, i - 1) ENVIRON["CARD"] substr($0, i + 8); next } { print }' "$PLUGIN/templates/opening.html")"
}

IFS= read -r line || exit 0
line="${line%$'\r'}"
method="${line%% *}"; rest="${line#* }"; path="${rest%% *}"; path="${path%%\?*}"
length=0
while IFS= read -r h; do
    h="${h%$'\r'}"
    [[ -z "$h" ]] && break
    name="$(tr '[:upper:]' '[:lower:]' <<<"${h%%:*}")"
    if [[ "$name" == content-length ]]; then length="${h#*:}"; length="${length//[^0-9]/}"; fi
done

case "$method" in
    GET)
        if [[ "$path" == "/" || "$path" == /index* ]]; then
            send "200" "text/html; charset=utf-8" "$(cat "$PAGE")"
        elif [[ "$path" == /api/state ]]; then
            send_json 200 "$(jq -cn --arg sd "$IS" --arg hid "$(cat "$IS/hub-id" 2>/dev/null)" \
                --argjson n "$(ui_index_entries "$IS" | jq length)" '{index: true, stateDir: $sd, hubId: $hid, entries: $n}')"
        elif [[ "$path" == /api/index ]]; then
            send_json 200 "$({ ui_index_entries "$IS"; ui_index_answers "$IS"; } \
                | jq -sc --argjson now "$(date +%s)" --argjson ttl "$(ui_index_ttl)" '.[1] as $a
                    | {now: $now, ttl: $ttl, entries: (.[0] | map(
                        . + (((.id | capture("^(?<design>.+)-r(?<round>[0-9]+)$")) // {design: .id, round: "1"}) | .round |= tonumber)
                        + (if .state == "answered" and $a[.id] then {answer: $a[.id]} else {} end)))}')"
        elif [[ "$path" =~ ^/go/([A-Za-z0-9._-]+)$ && "$path" != *..* ]]; then
            go "${BASH_REMATCH[1]}"
        else
            send_json 404 '{"error": "not found"}'
        fi ;;
    POST)
        body=""
        [[ "${length:-0}" -gt 0 ]] && body="$(head -c "$length")"
        case "$path" in
            /api/register) register "$body" ;;
            /api/heartbeat) heartbeat "$body" ;;
            /api/unregister) unregister "$body" ;;
            /api/restore) restore "$body" ;;
            *) send_json 404 '{"error": "not found"}' ;;
        esac ;;
    *) send_json 501 '{"error": "unsupported method"}' ;;
esac
