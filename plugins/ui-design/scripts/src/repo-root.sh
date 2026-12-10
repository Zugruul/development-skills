#!/usr/bin/env bash
# repo-root.sh -- sourced helper: the PRIMARY repository root.
# Local, gitignored state (.claude/ui-hub/, .claude/ITERATIVE_UI_OFF) lives once
# per repository, in the main checkout, so every linked worktree sees the same
# hub and the same flag. Resolution order:
#   1. $UI_DESIGN_REPO_ROOT (explicit override, for callers and tests);
#   2. the parent of `git rev-parse --git-common-dir` (the main checkout, even
#      when called from a linked worktree);
#   3. `git rev-parse --show-toplevel`;
#   4. the current directory.
# Paths are canonicalized (macOS /tmp is /private/tmp) so callers can compare them.

# _ui_design_canon <path> -- physical path; a path that does not exist yet is
# resolved through its deepest existing parent.
_ui_design_canon() {
    local p="$1" tail="" existing canon
    if [[ -d "$p" ]]; then
        ( cd -P "$p" && pwd -P )
        return 0
    fi
    existing="$p"
    while [[ "$existing" != "/" && -n "$existing" && ! -d "$existing" ]]; do
        tail="$(basename "$existing")${tail:+/$tail}"
        existing="$(dirname "$existing")"
    done
    if [[ -d "$existing" ]]; then
        canon="$(cd -P "$existing" && pwd -P)"
        if [[ -n "$tail" ]]; then
            printf '%s/%s\n' "${canon%/}" "$tail"
        else
            printf '%s\n' "$canon"
        fi
        return 0
    fi
    printf '%s\n' "$p"
}

ui_design_repo_root() {
    local common_dir toplevel
    if [[ -n "${UI_DESIGN_REPO_ROOT:-}" ]]; then
        _ui_design_canon "$UI_DESIGN_REPO_ROOT"
        return 0
    fi
    common_dir="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
    if [[ -n "$common_dir" ]]; then
        _ui_design_canon "$(dirname "$common_dir")"
        return 0
    fi
    toplevel="$(git rev-parse --show-toplevel 2>/dev/null || true)"
    if [[ -n "$toplevel" ]]; then
        _ui_design_canon "$toplevel"
        return 0
    fi
    pwd -P
}

# ui_design_hub_state -- the hub's state folder: $UI_HUB_STATE, else
# <PRIMARY repo root>/.claude/ui-hub (#463: one hub for every worktree).
ui_design_hub_state() {
    if [[ -n "${UI_HUB_STATE:-}" ]]; then printf '%s\n' "$UI_HUB_STATE"
    else printf '%s/.claude/ui-hub\n' "$(ui_design_repo_root)"; fi
}

# ui_design_hub_probe <port> -- the body of GET /api/state on 127.0.0.1:<port>
# ($UI_HUB_PROBE <port> instead, for the tests); fails when nothing answers.
ui_design_hub_probe() {
    if [[ -n "${UI_HUB_PROBE:-}" ]]; then
        "$UI_HUB_PROBE" "$1" 2>/dev/null
        return
    fi
    ( exec 3<>"/dev/tcp/127.0.0.1/$1" || exit 1
      printf 'GET /api/state HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n' >&3
      body=0
      while IFS= read -r -t 3 line <&3 || [[ -n "$line" ]]; do
          if [[ $body -eq 1 ]]; then printf '%s\n' "$line"
          elif [[ "${line%$'\r'}" == "" ]]; then body=1; fi
      done ) 2>/dev/null
}

# ui_design_hub_owner <state-dir> <port> -- who answers on the port: none,
# self (the hub of <state-dir>: same stateDir and hub id), "hub unknown" (an
# older hub that does not say), "hub <its state dir>", or other (not a hub).
ui_design_hub_owner() {
    local body sd hid
    body="$(ui_design_hub_probe "$2")" || { echo none; return; }
    sd="$(jq -r '.stateDir // empty' <<<"$body" 2>/dev/null)"
    hid="$(jq -r '.hubId // empty' <<<"$body" 2>/dev/null)"
    if [[ -z "$sd" ]]; then
        if jq -e 'has("pending")' >/dev/null 2>&1 <<<"$body"; then echo "hub unknown"; else echo other; fi
    elif [[ "$sd" == "$1" && -n "$hid" && "$hid" == "$(cat "$1/hub-id" 2>/dev/null)" ]]; then echo self
    else echo "hub $sd"
    fi
}
