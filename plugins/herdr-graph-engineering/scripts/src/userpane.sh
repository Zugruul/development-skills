#!/usr/bin/env bash
# src/userpane.sh -- sourced by terminal.sh and setup.sh; not run by itself.
# Where a pane of the user opens: below the chat of the orchestrator (a prepared terminal and a guided set-up share it,
# also when it gets the focus), or beside the agent of a lane (a side pane).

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

# a side pane beside the agent of a lane: the agent keeps at least 80 columns and 24 rows, the side pane 60 and 12
SIDE_MIN_COLS=140 SIDE_MIN_ROWS=38 SIDE_SPLIT_ROWS=24
# side_size PANE: COLS and ROWS of PANE; 0 when its tab is zoomed or nothing says it
COLS=0 ROWS=0
side_size() {
    IFS=' ' read -r COLS ROWS < <(hx pane layout --pane "$1" 2>/dev/null | jq -r --arg p "$1" '.result.layout | select(.zoomed | not) | .panes[] | select(.pane_id == $p) | .rect | "\(.width) \(.height)"' 2>/dev/null) || :
    COLS="${COLS:-0}" ROWS="${ROWS:-0}"
}
# side_pane_new AGENT NAME LAST TITLE WORKSPACE FOLDER LABEL: beside the pane AGENT (of the agent NAME), or below it in a
# narrow window; below LAST, the side pane that is open already (its TITLE); else a tab of WORKSPACE. No focus.
# UP_* as user_pane_new
# shellcheck disable=SC2034  # the UP_* are for the caller
side_pane_new() {
    local out="" envs=() at="" dir ratio why="the window is too small"
    UP_PANE="" UP_TERMINAL="" UP_TAB="" UP_IN="" UP_SAY=""
    [ -z "${XDG_STATE_HOME:-}" ] || envs+=(--env "XDG_STATE_HOME=$XDG_STATE_HOME")
    [ -z "${XDG_CONFIG_HOME:-}" ] || envs+=(--env "XDG_CONFIG_HOME=$XDG_CONFIG_HOME")
    if [ -n "$3" ]; then
        side_size "$3"
        [ "$ROWS" -lt "$SIDE_SPLIT_ROWS" ] || { at="$3" dir=down ratio=0.5; UP_SAY="below \"$4\""; }
    elif [ -n "$1" ]; then
        side_size "$1"
        if [ "$COLS" -ge "$SIDE_MIN_COLS" ]; then at="$1" dir=right ratio=0.6; UP_SAY="beside $2"
        elif [ "$ROWS" -ge "$SIDE_MIN_ROWS" ]; then at="$1" dir=down ratio=0.65; UP_SAY="below $2"; fi
    else why="no agent of the lane is open"; fi
    if [ -n "$at" ]; then
        out="$(hx pane split --pane "$at" --direction "$dir" --ratio "$ratio" --no-focus --cwd "$6" ${envs[@]+"${envs[@]}"} 2>&1)" && out="$(jq -c '.result.pane' <<<"$out" 2>/dev/null)" && UP_PANE="$(jq -r '.pane_id // ""' <<<"$out")"
        why="Herdr could not split the pane"
    fi
    if [ -z "$UP_PANE" ]; then
        UP_SAY="in a tab: $why"
        [ -n "$5" ] || { UP_SAY="no workspace"; return 1; }
        out="$(hx tab create --workspace "$5" --cwd "$6" --label "$7" --no-focus ${envs[@]+"${envs[@]}"} 2>&1)" || { UP_SAY="$(head -1 <<<"$out")"; return 1; }
        UP_TAB="$(jq -r '.result.tab.tab_id // ""' <<<"$out" 2>/dev/null)"
        out="$(jq -c '.result.root_pane' <<<"$out" 2>/dev/null)"
        UP_PANE="$(jq -r '.pane_id // ""' <<<"$out" 2>/dev/null)"
        [ -n "$UP_PANE" ] || { UP_SAY="Herdr gave no pane"; return 1; }
    fi
    UP_TERMINAL="$(jq -r '.terminal_id // ""' <<<"$out")"
    UP_IN="${UP_TAB:-$(jq -r '.tab_id // ""' <<<"$out")}"
    [ -n "$UP_IN" ] || UP_IN="$(hx pane get "$UP_PANE" 2>/dev/null | jq -r '.result.pane.tab_id // ""' 2>/dev/null)"
}
# side_in_tab TAB: the title of a side pane in this tab whose program runs or starts; 1: none. Nothing closes such a tab
# without a word (prune.sh, close-done.sh)
side_in_tab() {
    local f
    f="$(state_root)/terminals.json"
    [ -n "$1" ] && [ -f "$f" ] || return 1
    jq -er --arg t "$1" '[.terminals[]? | select(.side == true and .tab == $t and (.state | IN("waiting", "running"))) | .title][0] // empty' "$f" 2>/dev/null
}

# --- an item of NEEDS YOU for a pane and that pane live and end together ---
# pane_state PANE: what is there now. gone; agent: a client of an agent; shell: a shell at its prompt, so its program
# ended; busy: a program has the terminal; unknown: Herdr or the system gives no answer. Only shell may be closed
pane_state() {
    local out pid name
    if ! out="$(hx pane get "$1" 2>&1)"; then
        case "$out" in *pane_not_found*) echo gone ;; *) echo unknown ;; esac
        return 0
    fi
    ! jq -e '(.result.pane.agent // "") != ""' <<<"$out" >/dev/null 2>&1 || { echo agent; return 0; }
    out="$(hx pane process-info --pane "$1" 2>/dev/null | jq -r '.result.process_info | "\(.shell_pid // "") \(.foreground_process_group_id // "")"' 2>/dev/null)"
    pid="${out%% *}"
    case "$pid" in '' | *[!0-9]*) echo unknown; return 0 ;; esac
    [ "$out" = "$pid $pid" ] || { echo busy; return 0; }
    # a program can have the place of the shell (exec), or be stopped behind it (Ctrl+Z)
    out="$(ps -ww -o args= -p "$pid" 2>/dev/null)"
    [ -n "$out" ] || { echo unknown; return 0; }
    name="${out%% *}" name="${name##*/}" name="${name#-}"
    case "$name" in bash | zsh | sh | dash | ksh | fish | nu | tcsh | csh) ;; *) echo busy; return 0 ;; esac
    [[ "$out" =~ ^[^[:space:]]+([[:space:]]+-[^[:space:]]+)*[[:space:]]*$ ]] || { echo busy; return 0; }
    ! ps -A -o ppid= -o stat= 2>/dev/null | awk -v p="$pid" '$1 == p && $2 ~ /^T/ {f = 1} END {exit !f}' || { echo busy; return 0; }
    echo shell
}
# step_pane SESSION PANE: 0: terminal.sh or setup.sh opened this pane for a step of the user, and it is still open
step_pane() {
    local d f
    d="$(state_root)"
    ! jq -e --arg s "$1" --arg p "$2" 'any(.terminals[]?; .pane == $p and .session == $s and .side != true and ((.state | IN("waiting", "running")) or .pid != 0))' "$d/terminals.json" >/dev/null 2>&1 || return 0
    for f in "$d"/setups/*/run.json; do
        [ ! -f "$f" ] || ! jq -e --arg s "$1" --arg p "$2" '.pane == $p and .session == $s and (.state | IN("opening", "running"))' "$f" >/dev/null 2>&1 || return 0
    done
    return 1
}
# ONE_WAY: the right command, in one line, for each refusal of a pane that was made by hand
# shellcheck disable=SC2034  # for session.sh and hook.sh
ONE_WAY="a pane for a step of the user opens only with terminal.sh add (one command, also one that asks for its own YES) or setup.sh open (several steps, or a value that the user gives). Each makes the pane and its NEEDS YOU item, and ends both together (references/prepared-terminals.md)"
