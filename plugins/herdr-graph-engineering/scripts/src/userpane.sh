#!/usr/bin/env bash
# src/userpane.sh -- sourced by terminal.sh and setup.sh; not run by itself.
# The pane of the user below the chat of the orchestrator: where it opens, and when it gets the focus. The two scripts
# share it, so a prepared terminal and a guided set-up behave the same.

# a chat that is lower than this has no room below it
USER_PANE_MIN_ROWS=40
# user_pane_new CHAT RATIO FOLDER: a pane directly below the pane CHAT; a tab when there is no room. It never moves the
# focus: a shell has the new pane until its program runs. UP_SAY: where, or (1) why there is none
UP_PANE="" UP_TERMINAL="" UP_TAB="" UP_IN="" UP_SAY=""
# shellcheck disable=SC2034  # UP_*: for the scripts that source this file. UP_TAB: a tab of its own; UP_IN: its tab
user_pane_new() {
    local rows out="" envs=()
    UP_PANE="" UP_TERMINAL="" UP_TAB="" UP_IN="" UP_SAY="below the chat"
    # the program must find this state folder
    [ -z "${XDG_STATE_HOME:-}" ] || envs+=(--env "XDG_STATE_HOME=$XDG_STATE_HOME")
    [ -z "${XDG_CONFIG_HOME:-}" ] || envs+=(--env "XDG_CONFIG_HOME=$XDG_CONFIG_HOME")
    # a zoomed tab shows one pane only
    rows="$(hx pane layout --pane "$1" 2>/dev/null | jq -r --arg p "$1" '.result.layout | if .zoomed then 0 else ([.panes[] | select(.pane_id == $p) | .rect.height][0] // empty) end' 2>/dev/null)"
    if [ -z "$rows" ] || [ "$rows" -ge "$USER_PANE_MIN_ROWS" ]; then
        out="$(hx pane split --pane "$1" --direction down --ratio "$2" --no-focus --cwd "$3" ${envs[@]+"${envs[@]}"} 2>&1)" && out="$(jq -c '.result.pane' <<<"$out" 2>/dev/null)" && UP_PANE="$(jq -r '.pane_id // ""' <<<"$out")"
    fi
    if [ -z "$UP_PANE" ]; then
        UP_SAY="in a tab: there is no room below the chat"
        out="$(hx tab create --workspace "${1%%:*}" --cwd "$3" --label "Your turn" --no-focus ${envs[@]+"${envs[@]}"} 2>&1)" || { UP_SAY="$(head -1 <<<"$out")"; return 1; }
        UP_TAB="$(jq -r '.result.tab.tab_id // ""' <<<"$out" 2>/dev/null)"
        out="$(jq -c '.result.root_pane' <<<"$out" 2>/dev/null)"
        UP_PANE="$(jq -r '.pane_id // ""' <<<"$out" 2>/dev/null)"
        [ -n "$UP_PANE" ] || { UP_SAY="Herdr gave no pane"; return 1; }
    fi
    UP_TERMINAL="$(jq -r '.terminal_id // ""' <<<"$out")"
    UP_IN="${UP_TAB:-$(jq -r '.tab_id // ""' <<<"$out")}"
}
# user_pane_focus SESSION TAB: the program in the pane calls it, when it has the terminal and shows no key: only then no
# text that the user types for the chat can reach a shell. TAB: its own tab, or empty below the chat
user_pane_focus() {
    if [ -n "$2" ]; then hx tab focus "$2"; else hx pane focus --pane "$(session_json "$1" | jq -r '.pane // ""')" --direction down; fi </dev/null >/dev/null 2>&1
}
