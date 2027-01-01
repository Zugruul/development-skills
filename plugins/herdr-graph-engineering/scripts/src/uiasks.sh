#!/usr/bin/env bash
# src/uiasks.sh -- sourced by engine.sh (src/view.sh) and ui-asks.sh after src/common.sh; not run by itself.
# The ui-design hub decisions each open lane waits on (the "ui_asks" of view.json).
# The ui-design plugin keeps one hub per repository, in <primary checkout>/.claude/ui-hub:
# its port in "port", its server's pid in "pid", and each open decision as one card in inbox/<id>.json.
# A card asked from a lane's worktree names that worktree ("worktree", ui-hub.sh ask); an older card
# without it belongs to the lane its id starts with ("<lane>-").
# A hub counts only while its pid is alive; a hub with no card in inbox/ shows nothing.
# A card leaves inbox/ when the user's pick is sent back, or when it goes back to a draft: its item clears.
# The user's [x] on an item (ui-asks.sh dismiss) is kept in <state>/herdr-graph/ui-dismissed.tsv,
# one line per card and ask time: a new round (a new ask) shows again.
# Without the ui-design plugin there is no hub folder, and every lane has no ui_asks.
# shellcheck disable=SC2016,SC2034

ui_dismissed_file() { printf '%s/ui-dismissed.tsv\n' "$(state_root)"; }

# live_dismissed_json -- the live asks (ui-asks.sh dismiss-live) and the agents that wait in their own pane
# (ui-asks.sh dismiss-block) that the user dismissed, from the same file: a JSON array of
# "<root> <lane> <node> <agent> <gen>" strings, tab separated. A new ask, prompt or dialog has a new gen, so it
# shows. The gen of a pane item starts with its kind ("dialog:"), so it is never the gen of an ask.
live_dismissed_json() {
    local out
    out="$(jq -Rcn '[inputs | split("\t") | select(length == 6 and (.[2] | IN("live", "block"))) | del(.[2]) | join("\t")]' "$(ui_dismissed_file)" 2>/dev/null)" || out=""
    printf '%s\n' "${out:-[]}"
}

# card_dismissed_json -- the lane cards the user dismissed (ui-asks.sh dismiss-card, the same file): a JSON array
# of {root, lane, id}. The id says what the card is about (panel/src/model/lane-next.ts cardId): the engine only
# keeps it and gives it back, and a front end hides the card while the id is the same.
card_dismissed_json() {
    local out
    out="$(jq -Rcn '[inputs | split("\t") | select(length == 5 and .[2] == "card") | {root: .[0], lane: .[1], id: .[4]}]' "$(ui_dismissed_file)" 2>/dev/null)" || out=""
    printf '%s\n' "${out:-[]}"
}

# CARDS_DISMISSED_JQ: puts each open lane's dismissed cards in .dismissed_cards; input the view, $cf[0] the list.
CARDS_DISMISSED_JQ='$cf[0] as $c | map(. as $l | [$c[] | select(.root == $l.root and .lane == $l.lane) | .id] as $ids
    | if ($ids | length) == 0 or $l.section == "closed" then . else .dismissed_cards = $ids end)'

# ui_hub_live <state dir> -- 0 while the hub's server runs (its pid file names a live process).
ui_hub_live() {
    local pid
    pid="$(cat "$1/pid" 2>/dev/null)" || return 1
    case "$pid" in '' | *[!0-9]*) return 1 ;; esac
    kill -0 "$pid" 2>/dev/null
}

# ui_asks_collect <view JSON> -- JSON array, one object per open decision of an open lane:
# {root, lane, id, title, url, created}. The url is the hub's own address, from its port file.
ui_asks_collect() {
    local view="$1" root hub port lane lf wt card cid ctitle ccreated cwt dis out='[]'
    dis="$(cat "$(ui_dismissed_file)" 2>/dev/null)"
    while IFS= read -r root; do
        [ -n "$root" ] || continue
        hub="$root/.claude/ui-hub"
        ls "$hub"/inbox/*.json >/dev/null 2>&1 || continue
        port="$(cat "$hub/port" 2>/dev/null)"
        case "$port" in '' | *[!0-9]*) continue ;; esac
        ui_hub_live "$hub" || continue
        while IFS=$'\t' read -r lane lf; do
            [ -n "$lane" ] || continue
            wt=""
            [ -f "$lf" ] && wt="$(yq -r '[(.owned // [])[] | select(.kind == "worktree" and .status == "owned") | .path // ""][0] // ""' "$lf" 2>/dev/null)"
            [ -z "$wt" ] || [ ! -d "$wt" ] || wt="$(cd -P "$wt" && pwd -P)"
            for card in "$hub"/inbox/*.json; do
                [ -f "$card" ] || continue
                IFS=$'\037' read -r cid ctitle ccreated cwt < <(jq -r '[(.id // "" | tostring), (.title // "" | tostring | gsub("[\u001f\n\r]"; " ")),
                    (.created // 0 | tostring), (.worktree // "" | tostring)] | join("\u001f")' "$card" 2>/dev/null) || continue
                [ -n "$cid" ] || continue
                if [ -n "$cwt" ]; then [ -n "$wt" ] && [ "$cwt" = "$wt" ] || continue
                else case "$cid" in "$lane"-*) ;; *) continue ;; esac; fi
                case $'\n'"$dis"$'\n' in *$'\n'"$root"$'\t'"$lane"$'\t'"$cid"$'\t'"$ccreated"$'\n'*) continue ;; esac
                out="$(jq -c --arg r "$root" --arg l "$lane" --arg i "$cid" --arg t "$ctitle" --arg c "$ccreated" --arg u "http://127.0.0.1:$port" \
                    '. + [{root: $r, lane: $l, id: $i, title: $t, url: $u, created: ($c | tonumber? // 0)}]' <<<"$out")"
            done
        done < <(jq -r --arg r "$root" '.[] | select(.root == $r and .section != "closed") | [.lane, (.lane_file // "")] | @tsv' <<<"$view")
    done < <(jq -r '[.[] | select(.section != "closed") | .root // empty] | unique[]' <<<"$view")
    printf '%s\n' "$out"
}

# UI_ASKS_JQ: puts each lane's decisions in .ui_asks (oldest first) and the lane under NEEDS YOU
# (base_section stays); input the view, $uf[0] the collected decisions.
UI_ASKS_JQ='$uf[0] as $u | map(. as $l | ([$u[] | select(.root == $l.root and .lane == $l.lane) | del(.root, .lane)] | sort_by(.created)) as $a
    | if ($a | length) == 0 or $l.section == "closed" then . else .ui_asks = $a | .section = "needs" end)'

# ui_hub_release <repository root> <release args...> -- stops the ui-mode servers that a lane or a node
# recorded on the repository's hub (ui-hub.sh serve: servers/<pid>.json), and the hub itself once nothing
# uses it (ui-hub.sh release; not with --keep-hub). It runs the ui-hub.sh the hub noted in its "script"
# file. Best effort: no hub folder, no noted script (a hub older than this) or a failed stop changes
# nothing here. Prints the STOP, GONE and FAILED lines.
ui_hub_release() {
    local hub="$1/.claude/ui-hub" script
    shift
    script="$(cat "$hub/script" 2>/dev/null)"
    [ -f "$script" ] || return 0
    UI_HUB_STATE="$hub" bash "$script" release "$@" </dev/null 2>/dev/null | grep -E '^(STOP|GONE|FAILED) ' || :
}
