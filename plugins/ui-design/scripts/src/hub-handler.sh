#!/usr/bin/env bash
# hub-handler.sh — answers ONE HTTP request for the decision hub.
# The listener (socat, started by ui-hub.sh) runs this once per connection with
# the connection on stdin and stdout. It reads the request, answers it, and
# exits; every response closes the connection (HTTP/1.0).
#
#   GET  /, /index...       the hub page (templates/hub.html)
#   GET  /api/state         {hubRev, stateDir, hubId, indexUrl, pending[], answered[last 20]}
#                           (drafts are not pending: they wait in drafts/)
#   GET  /decision/<id>     the page asked for that card; once answered, with an
#                           Answered box first (the answer in plain words, the next pending round)
#   GET  /vendor/axe.min.js the vendored axe-core the options page loads
#   GET  /shots/<id>/<file>.png  a screenshot ui-gate.sh --shots wrote
#   POST /api/answer        {id, selection, keep?} — keep=true files partial
#                           feedback and leaves the card pending
#
# Needs: bash, jq, cksum, head. State dir: $UI_HUB_STATE_DIR (set by ui-hub.sh).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/../.." && pwd)"
S="${UI_HUB_STATE_DIR:?UI_HUB_STATE_DIR must be set}"
INBOX="$S/inbox"; OUTBOX="$S/outbox"; ARCHIVE="$S/archive"; HTML="$S/html"
HUB_PAGE="$PLUGIN/templates/hub.html"
AXE="$PLUGIN/scripts/vendor/axe.min.js"

reason() {
    case "$1" in
        200) echo OK ;; 400) echo "Bad Request" ;; 404) echo "Not Found" ;;
        501) echo "Not Implemented" ;; *) echo Status ;;
    esac
}

# send_file <code> <content-type> <file>
send_file() {
    printf 'HTTP/1.0 %s %s\r\nContent-Type: %s\r\nContent-Length: %s\r\nConnection: close\r\n\r\n' \
        "$1" "$(reason "$1")" "$2" "$(wc -c <"$3" | tr -d ' ')"
    cat "$3"
}

# send <code> <content-type> <body>
send() {
    printf 'HTTP/1.0 %s %s\r\nContent-Type: %s\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s' \
        "$1" "$(reason "$1")" "$2" "$(printf '%s' "$3" | wc -c | tr -d ' ')" "$3"
}

send_json() { send "$1" "application/json" "$2"; }

mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; }

state() {
    local f id rev hub_rev
    hub_rev="$(cksum <"$HUB_PAGE" | cut -d' ' -f1)"
    {
        # pending: oldest first; rev = the page's mtime, so an open hub tab
        # hot-reloads a card whose page was regenerated.
        for f in "$INBOX"/*.json; do
            [[ -f "$f" ]] || continue
            id="$(jq -r '.id' "$f")" || continue
            rev=0
            [[ -f "$HTML/$id.html" ]] && rev="$(mtime "$HTML/$id.html")"
            jq -c --argjson rev "${rev:-0}" '. + {rev: $rev}' "$f"
        done | jq -s 'sort_by(.created)'
        # answered: outbox + consumed answers, newest last, the last 20.
        for f in "$OUTBOX"/*.json "$ARCHIVE/answers"/*.json; do
            [[ -f "$f" ]] && cat "$f" && echo
        done | jq -s 'sort_by(.answered // 0) | .[-20:]'
    } | jq -s --arg rev "$hub_rev" --arg sd "$S" --arg hid "$(cat "$S/hub-id" 2>/dev/null)" \
        --arg ix "$([[ "${UI_INDEX_OFF:-0}" == 1 ]] || echo "http://127.0.0.1:${UI_INDEX_PORT:-4747}")" \
        '{hubRev: $rev, stateDir: $sd, hubId: $hid, indexUrl: $ix, pending: .[0], answered: .[1]}'
}

# answered_banner <id> -- the "Answered" box of a card the human sent a final answer for
# (outbox/<id>.json; archive/answers/<id>.json once the agent read it): the answer, and a link to the
# next pending round of the same design (<design>-r<M> in inbox/, the lowest M above this round's N).
# The answer shows in plain words (plain-answer.jq), with the text the agent reads behind a summary.
# The options page (template v5) takes the box over; an older page shows it as it is.
# Prints nothing for a card with no final answer, or one that waits again under the same id.
answered_banner() {
    local did="$1" f got base n m c cid best="" next="" later=""
    [[ -f "$INBOX/$did.json" ]] && return 0
    if [[ -f "$ARCHIVE/answers/$did.json" ]]; then f="$ARCHIVE/answers/$did.json"; got=yes
    elif [[ -f "$OUTBOX/$did.json" ]]; then f="$OUTBOX/$did.json"; got=no
    else return 0; fi
    if [[ "$did" =~ ^(.+)-r([0-9]+)$ ]]; then
        base="${BASH_REMATCH[1]}"; n="${BASH_REMATCH[2]}"
        for c in "$INBOX/$base"-r*.json; do
            [[ -f "$c" ]] || continue
            cid="${c##*/}"; cid="${cid%.json}"; m="${cid##*-r}"
            [[ "$cid" == "$base-r$m" && "$m" =~ ^[0-9]+$ ]] || continue
            if (( 10#$m > 10#$n )) && { [[ -z "$best" ]] || (( 10#$m < 10#$best )); }; then best="$m"; next="$cid"; fi
        done
        # no round waits, but a newer one was answered: the page must not promise a next round
        for c in "$OUTBOX/$base"-r*.json "$ARCHIVE/answers/$base"-r*.json; do
            m="${c##*-r}"; m="${m%.json}"
            [[ -f "$c" && "${c##*/}" == "$base-r$m.json" && "$m" =~ ^[0-9]+$ ]] || continue
            if (( 10#$m > 10#$n )); then later="$base-r$m"; n="$m"; fi
        done
    fi
    jq -r -L "$HERE" --arg got "$got" --arg next "$next" --arg later "$later" 'include "plain-answer";
        "<div id=\"hub-answered\" role=\"status\" data-next=\"" + ($next | @html) + "\" data-later=\"" + ($later | @html) + "\" style=\"margin: 0 0 12px; padding: 12px 16px; border: 1px solid #2e7d32; border-radius: 8px; background: #e8f5e9; color: #1b1b1b; font: 15px/1.4 system-ui, sans-serif;\">"
        + "<p style=\"margin: 0 0 6px;\"><b>Answered.</b> "
        + (if $got == "yes" then "The agent received your answer." else "Your answer is sent. The agent picks it up from the hub." end) + "</p>"
        + "<ul style=\"margin: 0 0 6px; padding: 0 0 0 20px;\">" + (.selection | plain | map("<li"
            + (if .kind == "note" then " data-option=\"\(.option | @html)\" data-path=\"\(.path | @html)\" data-quote=\"\(.quote | @html)\" data-note=\"\(.note | @html)\" data-state=\"\(.state // "" | @html)\" data-part=\"\(.testid // "" | @html)\""
               elif .kind == "approve" then " data-approve" else "" end)
            + ">" + (.text | @html) + "</li>") | join("")) + "</ul>"
        + "<details><summary style=\"cursor: pointer;\">The text that the agent reads</summary>"
        + "<pre style=\"margin: 6px 0 0; white-space: pre-wrap; font: 13px/1.4 ui-monospace, monospace;\">" + ((.selection // "") | tostring | @html) + "</pre></details>"
        + (if $next != "" then "<p style=\"margin: 8px 0 0;\"><a style=\"color: #0b57d0;\" href=\"/decision/" + ($next | @uri) + "\">Next round: " + ($next | @html) + "</a></p>" else "" end)
        + "</div>"' "$f" 2>/dev/null
}

# index_beat <id> <state> -- tell the ui-mode index (ui-index.sh) of an answer, so it keeps
# a copy; nothing when the index is off or down.
index_beat() {
    [[ "${UI_INDEX_OFF:-0}" == 1 ]] && return 0
    UI_HUB_STATE="$S" bash "$PLUGIN/scripts/ui-hub.sh" beat --id "$1" --state "$2" </dev/null >/dev/null 2>&1
    return 0
}

answer() {
    local body="$1" did selection keep now meta req_file
    if ! jq -e 'type == "object" and has("id") and has("selection")' >/dev/null 2>&1 <<<"$body"; then
        send_json 400 '{"error": "expected JSON {id, selection}"}'
        return
    fi
    did="$(jq -r '.id | tostring' <<<"$body")"
    selection="$(jq -r '.selection | tostring' <<<"$body")"
    keep="$(jq -r '.keep | if . == null or . == false or . == 0 or . == "" or . == [] or . == {} then "no" else "yes" end' <<<"$body")"
    now="$(date +%s)"
    req_file="$INBOX/$did.json"
    if [[ -f "$req_file" ]]; then meta="$(cat "$req_file")"; else meta="$(jq -n --arg id "$did" '{id: $id}')"; fi
    meta="$(jq --indent 1 --arg s "$selection" --argjson t "$now" '. + {selection: $s, answered: $t}' <<<"$meta")"
    if [[ "$keep" == yes ]]; then
        # partial feedback (e.g. "fix these a11y issues") — deliver it to the
        # agent but keep the card pending so the human can still decide.
        printf '%s' "$meta" >"$OUTBOX/$did.fix-$now.json"
        send_json 200 '{"ok": true, "kept": true}'
        index_beat "$did" pending
        return
    fi
    printf '%s' "$meta" >"$OUTBOX/$did.json"
    [[ -f "$req_file" ]] && mv "$req_file" "$ARCHIVE/asked/$did.json"
    send_json 200 '{"ok": true}'
    # the final answer: the preview servers recorded for this design stop (ui-hub.sh
    # serve --design); the hub stays, it is answering this request
    if ls "$S/servers"/*.json >/dev/null 2>&1; then
        UI_HUB_STATE="$S" bash "$PLUGIN/scripts/ui-hub.sh" release --design "$did" --keep-hub </dev/null >/dev/null 2>&1
    fi
    index_beat "$did" answered
}

IFS= read -r line || exit 0
line="${line%$'\r'}"
method="${line%% *}"; rest="${line#* }"; path="${rest%% *}"
length=0
while IFS= read -r h; do
    h="${h%$'\r'}"
    [[ -z "$h" ]] && break
    name="$(tr '[:upper:]' '[:lower:]' <<<"${h%%:*}")"
    if [[ "$name" == content-length ]]; then
        length="${h#*:}"; length="${length//[^0-9]/}"
    fi
done

case "$method" in
    GET)
        if [[ "$path" == "/" || "$path" == /index* ]]; then
            send_file 200 "text/html; charset=utf-8" "$HUB_PAGE"
        elif [[ "$path" == "/api/state" ]]; then
            send_json 200 "$(state)"
        elif [[ "$path" == "/vendor/axe.min.js" ]]; then
            if [[ -f "$AXE" ]]; then send_file 200 "text/javascript; charset=utf-8" "$AXE"
            else send_json 404 '{"error": "axe.min.js not vendored"}'; fi
        elif [[ "$path" =~ ^/shots/([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+\.png)$ && "$path" != *..* ]]; then
            # N21: per-option screenshots ui-gate.sh --shots wrote into the state dir
            shot="$S/shots/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
            if [[ -f "$shot" ]]; then send_file 200 "image/png" "$shot"
            else send_json 404 '{"error": "no such screenshot"}'; fi
        elif [[ "$path" == /decision/* ]]; then
            p="${path%%\?*}"; did="${p##*/}"
            if [[ -n "$did" && -f "$HTML/$did.html" ]]; then
                banner="$(answered_banner "$did")"
                if [[ -z "$banner" ]]; then send_file 200 "text/html; charset=utf-8" "$HTML/$did.html"
                else
                    # an answered card: its page with the Answered box first in <body> (first of all without one)
                    if grep -q '<body' "$HTML/$did.html"; then
                        send 200 "text/html; charset=utf-8" "$(B="$banner" awk 'BEGIN { b = ENVIRON["B"] }
                            !done && match($0, /<body[^>]*>/) { print substr($0, 1, RSTART + RLENGTH - 1) b substr($0, RSTART + RLENGTH); done = 1; next }
                            { print }' "$HTML/$did.html")"
                    else send 200 "text/html; charset=utf-8" "$(printf '%s\n' "$banner"; cat "$HTML/$did.html")"; fi
                fi
            else send_json 404 '{"error": "unknown decision"}'; fi
        else
            send_json 404 '{"error": "not found"}'
        fi ;;
    POST)
        body=""
        [[ "${length:-0}" -gt 0 ]] && body="$(head -c "$length")"
        if [[ "$path" == "/api/answer" ]]; then answer "$body"
        else send_json 404 '{"error": "not found"}'; fi ;;
    *)
        send_json 501 '{"error": "unsupported method"}' ;;
esac
