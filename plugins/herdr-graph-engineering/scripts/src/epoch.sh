#!/usr/bin/env bash
# src/epoch.sh -- sourced by src/common.sh and signal.sh; not run by itself.
# The storage epoch of the state folder (multi-server plan, phase P1): the fence that a later
# release puts up before it moves the lanes to a new storage. This release knows epoch 1 only.
#   ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/epoch   absent, or "1": epoch 1, today
# Any other value (2, cutover-in-progress, rollback-in-progress, empty, unreadable) is a storage
# this release does not know: a script that writes or acts stops before it does anything.
#   epoch_ok           0 in epoch 1, else 1 (for a loop that ends quietly)
#   epoch_guard        epoch 1: returns; else "PLUGIN TOO OLD" on stderr and exit 9
#   epoch_guard --hook epoch 1: returns; else exit 0 with no output (a hook never fails its client)
# bash 3.2 (macOS), Linux and WSL.

epoch_file() {
    printf '%s/herdr-graph/epoch\n' "${XDG_STATE_HOME:-$HOME/.local/state}"
}

epoch_ok() {
    local f e
    f="$(epoch_file)"
    [ -e "$f" ] || return 0
    e="$(tr -d ' \t\r\n' <"$f" 2>/dev/null)" || return 1
    [ "$e" = 1 ]
}

epoch_guard() { # [--hook]
    local e
    epoch_ok && return 0
    [ "${1:-}" != --hook ] || exit 0
    e="$(head -c 40 "$(epoch_file)" 2>/dev/null | tr -d '\r\n')"
    printf 'PLUGIN TOO OLD: the state folder is at storage epoch "%s"; this plugin knows epoch 1 only, so it acts on nothing. Update the plugin and start a new chat.\n' "$e" >&2
    exit 9
}
