#!/usr/bin/env bash
# src/herdr.sh -- sourced by the scripts one level up; not run by itself.
# Runs the herdr CLI and reads its JSON with jq. Helpers set variables instead
# of printing, so a failure can stop the calling script:
#   herdr_call ARGS...   -> HC_RC (exit code), HC_OUT (text), HC_JSON (1 when a JSON object)
#   agents_load          -> AGENTS_JSON (array of live agents)
#   agent_get TARGET     -> AGENT_JSON; returns 1 when the target hosts no agent
#   screen TARGET SOURCE LINES -> SCREEN_TEXT
# Works with bash 3.2 (macOS), Linux and WSL on Windows. Needs jq.
# The variables are read by the scripts that source this file.
# shellcheck disable=SC2034

# shellcheck source-path=SCRIPTDIR source=testguard.sh
. "$(dirname "${BASH_SOURCE[0]}")/testguard.sh"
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

# hx [-u NAME]... [NAME=VALUE]... VERB ARGS...: the one way to run the herdr CLI (multi-server plan,
# phase P1). Every Herdr call of the plugin goes through it; tests/section-hx.sh fails on a bare one.
# The call goes to exactly one endpoint, chosen here and nowhere else:
#   HERDR_GRAPH_SOCKET   the pinned endpoint of a scope (an absolute socket path; set by the scope
#                        code of later phases, unset today)
#   HERDR_SOCKET_PATH    else the pane's own socket (Herdr sets it in every pane)
#   HERDR_SESSION        else the session name, when that is the only selector
#   none                 else the default socket, as a bare herdr call would use
# With a socket chosen, HERDR_SESSION is removed (herdr ignores it beside a socket path, so this
# changes nothing today). HC_SOCKET and HC_SESSION (herdr-core, the Herdr app) never reach herdr.
# Refused with exit 2 and "HX REFUSED", before anything runs: --session or --remote (or their =
# forms) in any argument before a "--", --machine before the verb, a selector variable in -u or
# NAME=VALUE, and a pinned endpoint that is not an absolute path. herdr 0.9.5 reads --session and
# --remote anywhere in its arguments, also in a text position ("herdr agent prompt T --session=foo"
# goes to session foo), so a prompt or pane text that is only such a selector is refused too: it
# would reach another server. herdr reads --machine only before the verb; later it is plain text.
# -u and NAME=VALUE work as in env (env -u X herdr ...).
# The output, the error output and the exit code are herdr's own.
hx() {
    local a envs=() sock="" sel
    while [ $# -gt 0 ]; do
        case "$1" in
            -u)
                [ $# -ge 2 ] || { printf 'HX REFUSED: -u needs a name\n' >&2; return 2; }
                sel="$2" envs+=(-u "$2"); shift 2 ;;
            [A-Za-z_]*=*)
                sel="${1%%=*}"
                case "$sel" in *[!A-Za-z0-9_]*) break ;; esac
                envs+=("$1"); shift ;;
            *) break ;;
        esac
        case "$sel" in
            HERDR_SOCKET_PATH | HERDR_SESSION | HC_SOCKET | HC_SESSION | HERDR_GRAPH_SOCKET)
                printf 'HX REFUSED: selector variable %s (hx chooses the endpoint)\n' "$sel" >&2
                return 2 ;;
        esac
    done
    case "${1:-}" in
        --machine | --machine=*)
            printf 'HX REFUSED: selector argument %s (hx chooses the endpoint)\n' "$1" >&2
            return 2 ;;
    esac
    for a in "$@"; do
        [ "$a" != -- ] || break
        case "$a" in
            --session | --session=* | --remote | --remote=*)
                printf 'HX REFUSED: selector argument %s (hx chooses the endpoint)\n' "$a" >&2
                return 2 ;;
        esac
    done
    if [ -n "${HERDR_GRAPH_SOCKET:-}" ]; then
        case "$HERDR_GRAPH_SOCKET" in
            /*) sock="$HERDR_GRAPH_SOCKET" ;;
            *) printf 'HX REFUSED: endpoint %s is not an absolute socket path\n' "$HERDR_GRAPH_SOCKET" >&2; return 2 ;;
        esac
    else
        sock="${HERDR_SOCKET_PATH:-}"
    fi
    if [ -n "$sock" ]; then
        env -u HERDR_SESSION -u HC_SOCKET -u HC_SESSION ${envs[@]+"${envs[@]}"} HERDR_SOCKET_PATH="$sock" herdr "$@"
    else
        env -u HC_SOCKET -u HC_SESSION ${envs[@]+"${envs[@]}"} herdr "$@"
    fi
}

herdr_call() {
    local errfile err
    errfile="$(mktemp "${TMPDIR:-/tmp}/herdr-call.XXXXXX")" || die "could not create a temporary file"
    HC_OUT="$(hx "$@" 2>"$errfile")"
    HC_RC=$?
    if [ "$HC_RC" -ne 0 ]; then
        err="$(cat "$errfile")"
        [ -n "$err" ] && HC_OUT="$err"
    fi
    rm -f "$errfile"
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
