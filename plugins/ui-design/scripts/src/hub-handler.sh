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
#                           feedback and leaves the card pending. 409 when a newer round
#                           replaced the card. A final answer closes the older rounds.
#                           images? is [{note, data}]: the number of the element note
#                           (from 1) and the file as base64. The hub checks each one by its
#                           first bytes, saves it as images/<id>/<time>-<pid>-<n>.<ext>, names
#                           the path under its note, and saves nothing when it refuses one.
#
# Needs: bash, jq, cksum, head, base64, od, split. State dir: $UI_HUB_STATE_DIR (set by ui-hub.sh).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/../.." && pwd)"
S="${UI_HUB_STATE_DIR:?UI_HUB_STATE_DIR must be set}"
# One image, all images of an answer (bytes), and how many. The page reads them in /api/state.
IMAGE_ONE=5242880; IMAGE_ALL=20971520; IMAGE_COUNT=20
BODY_MAX=$((IMAGE_ALL * 4 / 3 + 1048576))
INBOX="$S/inbox"; OUTBOX="$S/outbox"; ARCHIVE="$S/archive"; HTML="$S/html"
HUB_PAGE="$PLUGIN/templates/hub.html"
AXE="$PLUGIN/scripts/vendor/axe.min.js"

reason() {
    case "$1" in
        200) echo OK ;; 400) echo "Bad Request" ;; 404) echo "Not Found" ;;
        409) echo Conflict ;; 413) echo "Payload Too Large" ;; 415) echo "Unsupported Media Type" ;;
        501) echo "Not Implemented" ;; 507) echo "Insufficient Storage" ;; *) echo Status ;;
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
        --argjson one "$IMAGE_ONE" --argjson all "$IMAGE_ALL" --argjson count "$IMAGE_COUNT" \
        '{hubRev: $rev, stateDir: $sd, hubId: $hid, indexUrl: $ix, images: {one: $one, all: $all, count: $count}, pending: .[0], answered: .[1]}'
}

# replaced_by <id> -- the last round that replaced this card (ui-hub.sh supersede); nothing
# when the card waits or has an answer of the human.
replaced_by() {
    local id="$1" by=""
    while [[ ! -f "$INBOX/$id.json" && ! -f "$OUTBOX/$id.json" && -f "$ARCHIVE/answers/$id.json" ]]; do
        id="$(jq -r '.superseded // empty' "$ARCHIVE/answers/$id.json" 2>/dev/null)"
        [[ -n "$id" ]] || break
        by="$id"
    done
    printf '%s' "$by"
}

# replaced_banner <new id> -- the box of a replaced round. Its place is fixed, so the options
# page leaves it where it is.
replaced_banner() {
    jq -rn --arg by "$1" '"<div id=\"hub-superseded\" role=\"status\" style=\"position: fixed; left: 12px; right: 12px; bottom: 12px; z-index: 2147483000; padding: 12px 16px; border: 1px solid #8a5a00; border-radius: 8px; background: #fff4de; color: #1b1b1b; font: 15px/1.4 system-ui, sans-serif;\">"
        + "<b>A newer round replaced this one.</b> It takes no answer. <a style=\"color: #0b57d0;\" href=\"/decision/" + ($by | @uri) + "\">Open the newer round</a></div>"'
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
            jq -e .superseded "$c" >/dev/null 2>&1 && continue   # replaced, not answered
            if (( 10#$m > 10#$n )); then later="$base-r$m"; n="$m"; fi
        done
    fi
    jq -r -L "$HERE" --arg got "$got" --arg next "$next" --arg later "$later" 'include "plain-answer";
        "<div id=\"hub-answered\" role=\"status\" data-next=\"" + ($next | @html) + "\" data-later=\"" + ($later | @html) + "\" style=\"margin: 0 0 12px; padding: 12px 16px; border: 1px solid #2e7d32; border-radius: 8px; background: #e8f5e9; color: #1b1b1b; font: 15px/1.4 system-ui, sans-serif;\">"
        + "<p style=\"margin: 0 0 6px;\"><b>Answered.</b> "
        + (if $got == "yes" then "The agent received your answer." else "Your answer is sent. The agent picks it up from the hub." end) + "</p>"
        + "<ul style=\"margin: 0 0 6px; padding: 0 0 0 20px;\">" + (.selection | plain | map("<li"
            + (if .kind == "note" then " data-option=\"\(.option | @html)\" data-path=\"\(.path | @html)\" data-quote=\"\(.quote | @html)\" data-note=\"\(.note | @html)\" data-state=\"\(.state // "" | @html)\" data-part=\"\(.testid // "" | @html)\"" + (if .images then " data-images=\"\(.images | length)\"" else "" end)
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

# refuse <code> <words> -- an error that the page shows as it is
refuse() { send_json "$1" "$(jq -cn --arg e "$2" '{error: $e}')"; }

b64d() { base64 -d <"$1" 2>/dev/null || base64 -D <"$1" 2>/dev/null; } # an older macOS knows -D only

# image_ext <file> -- png, jpg, webp or gif by its first bytes; nothing for any other file.
image_ext() {
    local hex
    hex="$(head -c 12 "$1" | od -An -tx1 | tr -d ' \n')"
    case "$hex" in
        89504e470d0a1a0a*) echo png ;;
        ffd8ff*) echo jpg ;;
        474946383761*|474946383961*) echo gif ;;
        52494646????????57454250) echo webp ;;
    esac
}

# save_images <request file> <request without the data> <card id> <time> -- check every image,
# then save them all. Sets IMAGES to [{note, path, type, bytes}]; answers the request and
# returns 1 when it refuses one: then the answer is not saved.
IMAGES='[]'
save_images() {
    local req="$1" body="$2" did="$3" now="$4" bad dir part n=0 total=0 bytes ext type path list="$WORK/list"
    bad="$(jq -r -L "$HERE" --argjson one "$IMAGE_ONE" --argjson count "$IMAGE_COUNT" 'include "plain-answer";
        (.selection | tostring | note_count) as $notes
        | if (.images | type) != "array" then "400 The images of this answer cannot be read."
          elif (.images | length) > $count then "413 There are too many images: an answer takes \($count)."
          elif any(.images[]; .chars < 1) then "400 An image cannot be read."
          elif any(.images[]; (.note | type) != "number" or .note < 1 or .note > $notes or .note != (.note | floor)) then "400 There is no such note for an image."
          elif any(.images[]; .chars > ($one * 4 / 3 + 4)) then "413 An image is too large: the limit is \($one / 1048576 | floor) MB."
          else "" end' <<<"$body")" || bad="400 The images of this answer cannot be read."
    if [[ -n "$bad" ]]; then refuse "${bad%% *}" "${bad#* }"; return 1; fi
    # the name of the folder: the card id when it is a safe name; never a path
    if [[ "$did" == */* || "$did" == .* ]]; then refuse 400 "This card takes no images: its id is no safe name."; return 1; fi
    dir="$did"
    [[ "$dir" =~ ^[A-Za-z0-9._-]+$ ]] || dir="card-$(cksum <<<"$did" | cut -d' ' -f1)"
    dir="$(cd "$S" && pwd)/images/$dir"
    if ! jq -r '.images[].data' "$req" >"$WORK/data" || ! split -l 1 -a 3 "$WORK/data" "$WORK/part."; then
        refuse 507 "The hub cannot save the images: its disk may be full."; return 1
    fi
    : >"$list"
    for part in "$WORK"/part.*; do
        n=$((n + 1))
        if ! b64d "$part" >"$WORK/image.$n" || [[ ! -s "$WORK/image.$n" ]]; then refuse 400 "Image $n cannot be read."; return 1; fi
        bytes="$(wc -c <"$WORK/image.$n" | tr -d ' ')"; total=$((total + bytes))
        if [[ $bytes -gt $IMAGE_ONE ]]; then refuse 413 "Image $n is too large: the limit is $((IMAGE_ONE / 1048576)) MB."; return 1; fi
        if [[ $total -gt $IMAGE_ALL ]]; then refuse 413 "The images are too large together: the limit is $((IMAGE_ALL / 1048576)) MB."; return 1; fi
        ext="$(image_ext "$WORK/image.$n")"
        if [[ -z "$ext" ]]; then refuse 415 "Image $n is not a PNG, JPEG, WebP or GIF image."; return 1; fi
        type="$ext"; [[ "$ext" == jpg ]] && type=jpeg
        jq -cn --arg p "$dir/$now-$$-$n.$ext" --arg t "image/$type" --argjson b "$bytes" '{path: $p, type: $t, bytes: $b}' >>"$list"
    done
    n=0
    while IFS= read -r path; do
        n=$((n + 1))
        if ! mkdir -p "$dir" || ! mv "$WORK/image.$n" "$path"; then refuse 507 "The hub cannot save the images: its disk may be full."; return 1; fi
    done < <(jq -r .path "$list")
    IMAGES="$(jq -c --slurpfile f "$list" '[.images, $f] | transpose | map({note: .[0].note} + .[1])' <<<"$body")"
}

# put_answer <json> <name> -- write the answer whole or not at all, and say when it cannot be written.
put_answer() {
    printf '%s' "$1" >"$WORK/answer" && mv "$WORK/answer" "$OUTBOX/$2.json" && return 0
    refuse 507 "The hub cannot save the answer: its disk may be full."
    return 1
}

answer() { # <request file>
    local req="$1" body did selection keep now meta req_file by
    # the request without the data of its images: some MB stay in the file
    if ! body="$(jq -ce 'select(type == "object" and has("id") and has("selection"))
        | if .images == null or .images == [] then del(.images)
          elif (.images | type) != "array" then .images = "bad"
          else .images |= map({note: (.note? // null), chars: ((.data? // null) as $d
            | if ($d | type) == "string" and ($d | contains("\n") | not) then $d | length else 0 end)}) end' "$req" 2>/dev/null)"; then
        send_json 400 '{"error": "expected JSON {id, selection}"}'
        return
    fi
    did="$(jq -r '.id | tostring' <<<"$body")"
    by="$(replaced_by "$did")"
    if [[ -n "$by" ]]; then refuse 409 "A newer round replaced this one. Open $by and answer there."; return; fi
    selection="$(jq -r '.selection | tostring' <<<"$body")"
    keep="$(jq -r '.keep | if . == null or . == false or . == 0 or . == "" or . == [] or . == {} then "no" else "yes" end' <<<"$body")"
    now="$(date +%s)"
    if jq -e 'has("images")' >/dev/null <<<"$body"; then
        save_images "$req" "$body" "$did" "$now" || return
        selection="$(jq -r -L "$HERE" --argjson i "$IMAGES" 'include "plain-answer"; .selection | tostring | with_images($i)' <<<"$body")"
    fi
    req_file="$INBOX/$did.json"
    if [[ -f "$req_file" ]]; then meta="$(cat "$req_file")"; else meta="$(jq -n --arg id "$did" '{id: $id}')"; fi
    meta="$(jq --indent 1 --arg s "$selection" --argjson t "$now" --argjson i "$IMAGES" \
        '. + {selection: $s, answered: $t} + (if $i == [] then {} else {images: $i} end)' <<<"$meta")"
    if [[ "$keep" == yes ]]; then
        # partial feedback (e.g. "fix these a11y issues") — deliver it to the
        # agent but keep the card pending so the human can still decide.
        put_answer "$meta" "$did.fix-$now" || return
        send_json 200 '{"ok": true, "kept": true}'
        index_beat "$did" pending
        return
    fi
    put_answer "$meta" "$did" || return
    [[ -f "$req_file" ]] && mv "$req_file" "$ARCHIVE/asked/$did.json"
    send_json 200 '{"ok": true}'
    # the final answer: the preview servers recorded for this design stop (ui-hub.sh
    # serve --design); the hub stays, it is answering this request
    if ls "$S/servers"/*.json >/dev/null 2>&1; then
        UI_HUB_STATE="$S" bash "$PLUGIN/scripts/ui-hub.sh" release --design "$did" --keep-hub </dev/null >/dev/null 2>&1
    fi
    index_beat "$did" answered
    # no older round of this design may wait after this answer
    UI_HUB_STATE="$S" bash "$PLUGIN/scripts/ui-hub.sh" supersede --id "$did" </dev/null >/dev/null 2>&1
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
                by="$(replaced_by "$did")"
                if [[ -n "$by" ]]; then banner="$(replaced_banner "$by")"; else banner="$(answered_banner "$did")"; fi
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
        # more than 9 digits is no size of an answer
        [[ ${#length} -gt 9 ]] && length=999999999
        length=$((10#${length:-0}))
        if [[ "$path" != "/api/answer" ]]; then
            head -c "$length" >/dev/null
            send_json 404 '{"error": "not found"}'
        elif [[ $length -gt $BODY_MAX ]]; then
            head -c "$length" >/dev/null   # read it, so that the page gets the answer
            refuse 413 "This answer is too large: the limit is $((IMAGE_ALL / 1048576)) MB of images."
        elif ! WORK="$(mktemp -d "$S/.in.XXXXXX")"; then
            head -c "$length" >/dev/null
            refuse 507 "The hub cannot save the answer: its disk may be full."
        else
            trap 'rm -rf "${WORK:?}"' EXIT
            head -c "$length" >"$WORK/request"
            answer "$WORK/request"
        fi ;;
    *)
        send_json 501 '{"error": "unsupported method"}' ;;
esac
