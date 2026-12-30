#!/usr/bin/env bash
# src/lists.sh -- sourced by herdr-lists.sh and engine.sh; not run by itself.
# Is the text of `herdr-lists.sh config` in the user's Herdr configuration? Only then the plugin writes
# Herdr's lists. The configuration is only read here. Builtins only, so a user without the text
# pays no process. bash 3.2 (macOS), Linux and WSL.
# The variables are read by the scripts that source this file.
# shellcheck disable=SC2034

# lists_config: sets LISTS_CFG (the file, as Herdr finds it), LISTS_SPACES, LISTS_AGENTS and LISTS_CLI (1: our
# tokens are in it), LISTS_WIDTH, LISTS_MIN and LISTS_MAX (columns of the sidebar) and LISTS_GAP (row_gap of the spaces)
LISTS_CFG="" LISTS_SPACES=0 LISTS_AGENTS=0 LISTS_CLI=0 LISTS_WIDTH=26 LISTS_MIN=18 LISTS_MAX=36 LISTS_GAP=0
lists_config() {
    local line table="" key val
    LISTS_CFG="${HERDR_CONFIG_PATH:-${XDG_CONFIG_HOME:-$HOME/.config}/herdr/config.toml}"
    LISTS_SPACES=0 LISTS_AGENTS=0 LISTS_CLI=0 LISTS_WIDTH=26 LISTS_MIN=18 LISTS_MAX=36 LISTS_GAP=0
    [ -r "$LISTS_CFG" ] && [ -f "$LISTS_CFG" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line#"${line%%[![:space:]]*}"}"
        case "$line" in
            '' | '#'*) continue ;;
            '['[a-z]*']'*) table="${line#[}"; table="${table%%]*}."; continue ;;
        esac
        # both kinds of quotes of TOML; one line can hold both lists
        # shellcheck disable=SC2016  # the names of Herdr tokens
        case "$line" in *'"$epic_head"'* | *'"$epic_row"'* | *"'\$epic_head'"* | *"'\$epic_row'"*) LISTS_SPACES=1 ;; esac
        # shellcheck disable=SC2016
        case "$line" in *'"$task_step"'* | *"'\$task_step'"*) LISTS_AGENTS=1 ;; esac
        # shellcheck disable=SC2016
        case "$line" in *'"$task_cli"'* | *"'\$task_cli'"*) LISTS_AGENTS=1 LISTS_CLI=1 ;; esac
        case "$line" in *=*) ;; *) continue ;; esac
        key="$table${line%%=*}" val="${line#*=}"
        key="${key//[[:space:]]/}" val="${val%%#*}"
        val="${val//[[:space:]]/}"
        case "$val" in '' | *[!0-9]* | ?????*) continue ;; esac
        case "$key" in
            ui.sidebar_width) LISTS_WIDTH="$val" ;;
            ui.sidebar_min_width) LISTS_MIN="$val" ;;
            ui.sidebar_max_width) LISTS_MAX="$val" ;;
            ui.sidebar.spaces.row_gap) LISTS_GAP="$val" ;;
        esac
    done <"$LISTS_CFG"
    return 0
}

# lists_on: 0 when the plugin writes at least one of the two lists
lists_on() { lists_config; [ "$LISTS_SPACES$LISTS_AGENTS" != 00 ]; }
