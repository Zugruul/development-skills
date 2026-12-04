#!/usr/bin/env bash
# src/herdr.sh -- sourced by the scripts one level up; not run by itself.
# Runs the herdr CLI and reads its JSON with jq. Helpers set variables instead
# of printing, so a failure can stop the calling script:
#   herdr_call ARGS...   -> HC_RC (exit code), HC_OUT (text), HC_JSON (1 when a JSON object)
#   agents_load          -> AGENTS_JSON (array of live agents)
#   agent_get TARGET     -> AGENT_JSON; returns 1 when the target hosts no agent
#   screen TARGET SOURCE LINES -> SCREEN_TEXT
#   herdr_bin            -> HERDR_BIN_FOUND (the binary, found once per process)
# Works with bash 3.2 (macOS), Linux, WSL and Git Bash on Windows. Needs jq.
# The variables are read by the scripts that source this file.
# shellcheck disable=SC2034

INTERVAL="${HERDR_CTL_INTERVAL:-2}"
HC_RC=0
HC_OUT=""
HC_JSON=0
AGENTS_JSON="[]"
AGENT_JSON="{}"
SCREEN_TEXT=""

die() { # message [exit code]
    printf '%s\n' "$1" >&2
    exit "${2:-1}"
}

usage() { # usage line
    printf 'usage: %s\n' "$1" >&2
    exit 2
}

need_value() { # flag, number of arguments left
    [ "$2" -ge 2 ] || die "$1 needs a value" 2
}

# herdr_bin -> HERDR_BIN_FOUND: the herdr binary, found once per process (the one place that looks
# for it; returns 1 with HERDR_BIN_ERROR when there is none). Order:
#   1. HERDR_BIN        set by the user; when it is not an executable file, stop (no other herdr)
#   2. PATH             herdr, then herdr.exe (Windows, Git Bash)
#   3. HERDR_BIN_PATH   the binary Herdr passes to its panes and plugin commands: the server's own,
#                       so it comes before the install folders, which may hold another version
#   4. install folders  ~/.local/bin; on Windows %LOCALAPPDATA%\Programs\Herdr\bin (the TUI
#                       installer's stable alias), then the newest release folder under
#                       %USERPROFILE%\.herdr\packages\standalone\releases
# A Windows path (C:\x) in these variables is converted with cygpath, else wslpath, else to /c/x.
HERDR_BIN_FOUND=""
HERDR_BIN_ERROR=""

herdr_posix_path() { # path: a Windows path in the form this shell opens; any other path unchanged
    local p="${1%$'\r'}" d
    case "$p" in
        [A-Za-z]:[\\/]*) ;;
        *) printf '%s\n' "$p"; return 0 ;;
    esac
    if command -v cygpath >/dev/null 2>&1 && cygpath -u "$p" 2>/dev/null; then return 0; fi
    if command -v wslpath >/dev/null 2>&1 && wslpath -u "$p" 2>/dev/null; then return 0; fi
    d="$(printf '%s' "${p%%:*}" | tr '[:upper:]' '[:lower:]')"
    p="${p#?:}"
    printf '/%s%s\n' "$d" "${p//\\//}"
}

herdr_exe() { # path: true when it is an executable file
    [ -n "$1" ] && [ -f "$1" ] && [ -x "$1" ]
}

herdr_bin() {
    local c n la up rel searched
    [ -z "$HERDR_BIN_FOUND" ] || return 0
    HERDR_BIN_ERROR=""
    if [ -n "${HERDR_BIN:-}" ]; then
        c="$(herdr_posix_path "$HERDR_BIN")"
        herdr_exe "$c" && { HERDR_BIN_FOUND="$c"; return 0; }
        HERDR_BIN_ERROR="HERDR UNAVAILABLE: HERDR_BIN=$HERDR_BIN is not an executable file. Set HERDR_BIN to the herdr binary, or unset it."
        return 1
    fi
    for n in herdr herdr.exe; do
        c="$(type -P "$n" 2>/dev/null)" && herdr_exe "$c" && { HERDR_BIN_FOUND="$c"; return 0; }
    done
    if [ -n "${HERDR_BIN_PATH:-}" ]; then
        c="$(herdr_posix_path "$HERDR_BIN_PATH")"
        herdr_exe "$c" && { HERDR_BIN_FOUND="$c"; return 0; }
    fi
    la="" up=""
    [ -z "${LOCALAPPDATA:-}" ] || la="$(herdr_posix_path "$LOCALAPPDATA")"
    [ -z "${USERPROFILE:-}" ] || up="$(herdr_posix_path "$USERPROFILE")"
    rel=""
    if [ -n "$up" ]; then # the newest release folder, by the time of its herdr.exe
        for c in "$up"/.herdr/packages/standalone/releases/*/herdr.exe "$up"/.herdr/packages/standalone/releases/*/bin/herdr.exe; do
            herdr_exe "$c" && { [ -z "$rel" ] || [ "$c" -nt "$rel" ]; } && rel="$c"
        done
    fi
    for c in "$HOME/.local/bin/herdr" "$HOME/.local/bin/herdr.exe" \
        ${la:+"$la/Programs/Herdr/bin/herdr.exe"} ${la:+"$la/Programs/Herdr/bin/herdr"} \
        ${rel:+"$rel"} ${up:+"$up/.local/bin/herdr.exe"}; do
        herdr_exe "$c" && { HERDR_BIN_FOUND="$c"; return 0; }
    done
    searched="HERDR_BIN (unset); PATH (herdr, herdr.exe); HERDR_BIN_PATH (${HERDR_BIN_PATH:-unset}); $HOME/.local/bin"
    searched="$searched; %LOCALAPPDATA%\\Programs\\Herdr\\bin (${la:-LOCALAPPDATA unset})"
    searched="$searched; %USERPROFILE%\\.herdr\\packages\\standalone\\releases (${up:-USERPROFILE unset})"
    HERDR_BIN_ERROR="HERDR UNAVAILABLE: no herdr binary found. Searched: $searched.
Fix, one of:
- Linux, macOS, WSL: install the Herdr TUI: curl -fsSL https://herdr.dev/install.sh | sh
- Windows: install the Herdr TUI from PowerShell: powershell -ExecutionPolicy Bypass -c \"irm https://herdr.dev/install.ps1 | iex\"
- Or point HERDR_BIN at the binary. bash, Git Bash: export HERDR_BIN=\"/c/Users/<you>/AppData/Local/Programs/Herdr/bin/herdr.exe\". PowerShell: \$env:HERDR_BIN = \"\$env:LOCALAPPDATA\\Programs\\Herdr\\bin\\herdr.exe\"
Then start the client in a pane of the Herdr TUI. The Herdr desktop app (herdr-app, on herdr-core) is a separate product with no herdr CLI, agents or worktrees: these plugins do not run in it yet."
    return 1
}

herdr_call() {
    local errfile err
    herdr_bin || { HC_RC=127; HC_OUT="$HERDR_BIN_ERROR"; HC_JSON=0; return 0; }
    errfile="$(mktemp "${TMPDIR:-/tmp}/herdr-call.XXXXXX")" || die "could not create a temporary file"
    HC_OUT="$("$HERDR_BIN_FOUND" "$@" 2>"$errfile")"
    HC_RC=$?
    if [ "$HC_RC" -ne 0 ]; then
        err="$(cat "$errfile")"
        [ -n "$err" ] && HC_OUT="$err"
    fi
    rm -f "$errfile"
    HC_OUT="${HC_OUT//$'\r'/}" # a Windows herdr may end its lines with CRLF
    if printf '%s' "$HC_OUT" | jq -e 'type == "object"' >/dev/null 2>&1; then
        HC_JSON=1
    else
        HC_JSON=0
    fi
}

hj() { # jq arguments, applied to the last herdr answer
    printf '%s' "$HC_OUT" | jq "$@"
}

err_code() {
    [ "$HC_JSON" -eq 1 ] || return 0
    hj -r '(.error | objects | .code) // ""'
}

err_text() {
    if [ "$HC_JSON" -eq 1 ] && hj -e '.error | type == "object"' >/dev/null 2>&1; then
        hj -r '.error | "\(.code // "error"): \(.message // "")"'
    elif [ -n "$HC_OUT" ]; then
        printf '%s\n' "$HC_OUT"
    else
        printf 'no output\n'
    fi
}

agents_load() {
    herdr_call agent list
    [ "$HC_RC" -eq 0 ] || die "herdr agent list failed: $(err_text)"
    AGENTS_JSON="[]"
    [ "$HC_JSON" -eq 1 ] && AGENTS_JSON="$(hj -c '[.result | objects | .agents | arrays | .[] | objects]')"
    return 0
}


agent_get() { # target
    AGENT_JSON="{}"
    herdr_call agent get "$1"
    if [ "$HC_RC" -ne 0 ]; then
        [ "$(err_code)" = "agent_not_found" ] && return 1
        die "herdr agent get $1 failed: $(err_text)"
    fi
    [ "$HC_JSON" -eq 1 ] || return 1
    AGENT_JSON="$(hj -c '.result | objects | .agent | objects')"
    [ -n "$AGENT_JSON" ] && return 0
    AGENT_JSON="{}"
    return 1
}

af() { # field of AGENT_JSON, empty when absent
    printf '%s' "$AGENT_JSON" | jq -r --arg k "$1" '.[$k] // "" | tostring'
}


screen() { # target source lines
    local text
    herdr_call agent read "$1" --source "$2" --lines "$3"
    if [ "$HC_RC" -ne 0 ]; then
        SCREEN_TEXT="(could not read $2: $(err_text))"
        return 0
    fi
    # shellcheck disable=SC2016  # $r is a jq variable
    if [ "$HC_JSON" -eq 1 ] && text="$(hj -er '((.result | objects) // {}) as $r | [$r.text, $r.content, $r.output, ($r.read | objects | .text)] | map(strings) | .[0] // empty')"; then
        SCREEN_TEXT="$text"
    else
        SCREEN_TEXT="$HC_OUT"
    fi
    return 0
}
