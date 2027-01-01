#!/usr/bin/env bash
# index-lib.sh -- sourced helper: the ui-mode index (one server on :4747 that lists
# every active ui-mode card of every hub and redirects to it).
#
# Index state ($UI_INDEX_STATE, else $XDG_STATE_HOME/ui-design/index):
#   entries/<id>.json   one indexed card: {id, url, hub, lane, repo, title, state,
#                       started, heartbeat, hubState, worktree}
#   saved/<id>/         the card's state, so a torn-down hub can be restored with
#                       no answer lost: page.html, card.json, answers/*.json, and
#                       images/ (the images of its notes, which the answers name)
#   pid, port, hub-id   the running index
# The list is read from entries/ on every request: a restarted index rebuilds it.
#
# Settings: $UI_INDEX_PORT (default 4747), $UI_INDEX_TTL (seconds without a
# heartbeat before an entry is down, and before a hub that cannot reach the index
# tears down; default 45), $UI_INDEX_BEAT (seconds between heartbeats; default 15),
# $UI_INDEX_OFF=1 (no hub talks to the index), $UI_INDEX_SEND (a command that gets
# one raw HTTP request on stdin and prints the response: the tests use the handler).

ui_index_port() { echo "${UI_INDEX_PORT:-4747}"; }
ui_index_state() { echo "${UI_INDEX_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/ui-design/index}"; }
ui_index_ttl() { echo "${UI_INDEX_TTL:-45}"; }
ui_index_beat() { echo "${UI_INDEX_BEAT:-15}"; }
ui_index_off() { [[ "${UI_INDEX_OFF:-0}" == 1 ]]; }
ui_index_url() { echo "http://127.0.0.1:$(ui_index_port)"; }

# ui_index_id_ok <id> -- a card id that is safe in a path and a URL.
ui_index_id_ok() { [[ "$1" =~ ^[A-Za-z0-9._-]+$ && "$1" != *..* ]]; }

# ui_index_request <METHOD> <PATH> [BODY] -- one request to the index. Prints the
# status code on the first line and the body after it; exit 1 when nothing answers.
ui_index_request() {
    local req raw code
    req="$(printf '%s %s HTTP/1.0\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nContent-Length: %s\r\n\r\n%s' \
        "$1" "$2" "$(printf '%s' "${3:-}" | wc -c | tr -d ' ')" "${3:-}")"
    if [[ -n "${UI_INDEX_SEND:-}" ]]; then
        raw="$(printf '%s' "$req" | "$UI_INDEX_SEND" 2>/dev/null)" || return 1
    else
        raw="$( exec 3<>"/dev/tcp/127.0.0.1/$(ui_index_port)" || exit 1
            printf '%s' "$req" >&3
            while IFS= read -r -t 5 line <&3 || [[ -n "$line" ]]; do printf '%s\n' "$line"; line=""; done ) 2>/dev/null" || return 1
    fi
    [[ -n "$raw" ]] || return 1
    code="$(head -1 <<<"$raw" | awk '{print $2}')"
    [[ "$code" =~ ^[0-9]+$ ]] || return 1
    echo "$code"
    awk 'body { print } /^\r?$/ { body = 1 }' <<<"$raw"
}

# ui_index_entries <index-state> -- every entry as one JSON array, oldest first,
# each with live (a heartbeat within the TTL) and age (seconds since it).
ui_index_entries() {
    local f now
    now="$(date +%s)"
    for f in "$1"/entries/*.json; do [[ -f "$f" ]] && cat "$f" && echo; done \
        | jq -sc --argjson now "$now" --argjson ttl "$(ui_index_ttl)" \
            'map(. + {age: ($now - (.heartbeat // 0))} | . + {live: (.age <= $ttl)}) | sort_by(.started // 0)'
}

# ui_index_put <index-state> <id> <json> -- write an entry atomically.
ui_index_put() {
    mkdir -p "$1/entries"
    printf '%s\n' "$3" >"$1/entries/$2.json.tmp.$$" && mv -f "$1/entries/$2.json.tmp.$$" "$1/entries/$2.json"
}

# ui_index_superseded <answer file> -- the round that replaced this card; exit 1 when the
# file is no such record (ui-hub.sh supersede writes it; it is no answer of the human).
ui_index_superseded() { [[ -f "$1" ]] && jq -er '.superseded // empty' "$1" 2>/dev/null; }

# ui_index_images <from> <to> -- copy each image that is not there yet, whole or not at all.
ui_index_images() {
    local f n
    [[ -d "$1" ]] || return 0
    mkdir -p "$2"
    for f in "$1"/*; do
        n="${f##*/}"
        [[ -f "$f" && ! -f "$2/$n" ]] || continue
        cp -p "$f" "$2/.$n.$$" && mv -f "$2/.$n.$$" "$2/$n"
    done
    return 0
}

# ui_index_snapshot <index-state> <id> <hub-state> -- keep the card's page, its card
# file, every answer of it (final and kept fixes) and their images in saved/<id>/.
ui_index_snapshot() {
    local is="$1" id="$2" hs="$3" d f x
    d="$is/saved/$id"
    mkdir -p "$d/answers"
    [[ -f "$hs/html/$id.html" ]] && cp -p "$hs/html/$id.html" "$d/page.html"
    for x in inbox parked archive/asked; do
        if [[ -f "$hs/$x/$id.json" ]]; then cp -p "$hs/$x/$id.json" "$d/card.json"; break; fi
    done
    # a replaced round that is asked again: its old record must not come back as an answer
    [[ -f "$hs/inbox/$id.json" ]] && ui_index_superseded "$d/answers/$id.json" >/dev/null && rm -f "$d/answers/$id.json"
    ui_index_images "$hs/images/$id" "$d/images"
    for f in "$hs/outbox/$id.json" "$hs/outbox/$id".fix-*.json "$hs/archive/answers/$id.json" "$hs/archive/answers/$id".fix-*.json; do
        [[ -f "$f" ]] && cp -p "$f" "$d/answers/"
    done
    return 0
}

# ui_index_answers <index-state> -- each answered card as {id: {at, lines}}: when, and what
# the user answered in plain words (plain-answer.jq).
ui_index_answers() {
    local f here
    here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    for f in "$1"/saved/*/answers/*.json; do
        [[ -f "$f" && "$f" != *.fix-* ]] && cat "$f" && echo
    done | jq -sc -L "$here" 'include "plain-answer"; map({key: .id, value: {at: .answered, lines: (.selection | plain)}}) | from_entries'
}

# ui_index_hub_answers <hub-state> <url> -- 0 when that hub itself answers on the url's port
# (repo-root.sh must be sourced too).
ui_index_hub_answers() {
    local port="${2#http://127.0.0.1:}"
    port="${port%%/*}"
    [[ "$port" =~ ^[0-9]+$ ]] || return 1
    [[ "$(UI_HUB_STATE="$1" ui_design_hub_owner "$1" "$port")" == self ]]
}

# ui_index_restore <index-state> <id> <ui-hub.sh> -- bring a torn-down card back:
# its page, its answers (none is lost) and, without a final answer, its card; then
# start its hub and point the entry at the hub's new port.
ui_index_restore() {
    local is="$1" id="$2" hub="$3" entry hs d f n restored=0 state=pending out port url turn
    entry="$is/entries/$id.json"
    if ! ui_index_id_ok "$id" || [[ ! -f "$entry" ]]; then echo "no index entry '$id'"; return 1; fi
    hs="$(jq -r '.hubState // ""' "$entry")"
    if [[ -z "$hs" ]]; then echo "entry '$id' names no hub state"; return 1; fi
    d="$is/saved/$id"
    mkdir -p "$hs/inbox" "$hs/outbox" "$hs/html" "$hs/archive/answers" "$hs/parked"
    [[ ! -f "$hs/html/$id.html" && -f "$d/page.html" ]] && cp -p "$d/page.html" "$hs/html/$id.html"
    ui_index_images "$d/images" "$hs/images/$id"   # before the answers that name them
    for f in "$d/answers"/*.json; do
        [[ -f "$f" ]] || continue
        n="${f##*/}"
        if [[ ! -f "$hs/outbox/$n" && ! -f "$hs/archive/answers/$n" ]]; then
            if ui_index_superseded "$f" >/dev/null; then cp -p "$f" "$hs/archive/answers/$n"; continue; fi   # no answer to collect
            cp -p "$f" "$hs/outbox/$n"; restored=$((restored + 1))
        fi
    done
    if [[ -f "$hs/inbox/$id.json" ]]; then state=pending   # also a card asked again under its id
    elif [[ -f "$hs/outbox/$id.json" || -f "$hs/archive/answers/$id.json" ]]; then state=answered
    else
        if [[ -f "$hs/parked/$id.json" ]]; then mv -f "$hs/parked/$id.json" "$hs/inbox/$id.json"
        elif [[ -f "$d/card.json" ]]; then cp -p "$d/card.json" "$hs/inbox/$id.json"
        else echo "entry '$id' has no saved card"; return 1
        fi
    fi
    for turn in 1 2; do
        out="$(UI_HUB_STATE="$hs" bash "$hub" start --port auto </dev/null 2>&1)"
        port="$(cat "$hs/port" 2>/dev/null)"
        ui_index_hub_answers "$hs" "http://127.0.0.1:$port" && break
        # it says that it runs, but it does not answer: start it once more
        [[ $turn -eq 1 ]] && UI_HUB_STATE="$hs" bash "$hub" stop </dev/null >/dev/null 2>&1
    done
    if ! grep -q '^RUNNING ' <<<"$out" || [[ ! "$port" =~ ^[0-9]+$ ]]; then
        echo "FAILED to restore '$id': its hub did not start -- $(tail -1 <<<"$out")"
        return 1
    fi
    url="http://127.0.0.1:$port"
    ui_index_put "$is" "$id" "$(jq -c --arg h "$url" --arg u "$url/decision/$id" --arg s "$state" --argjson t "$(date +%s)" \
        '. + {hub: $h, url: $u, state: $s, heartbeat: $t}' "$entry")"
    echo "RESTORED $id: hub $url, card $state, answers restored $restored"
}
