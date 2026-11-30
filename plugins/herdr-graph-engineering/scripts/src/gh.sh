#!/usr/bin/env bash
# src/gh.sh -- sourced by the scripts one level up; not run by itself.
# The one way to call gh. Every gh call of this plugin goes through gh_call.
# GRAPH_GH names the gh binary (default gh).
#
# The guard: gh_call refuses on the event, panel and hook paths, where a call costs the user's
# GitHub rate limit once per Herdr event or panel refresh. These paths are marked by
#   HERDR_GRAPH_EVENT=1  (signal.sh, notify.sh: one Herdr event or hook signal)
#   HERDR_GRAPH_PANEL=1  (panel.sh, panel-action.sh, hook.sh)
# A refused call does not run gh. It exits 75 (EX_TEMPFAIL), prints "gh refused ..." on stderr and
# writes one line to ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/gh-refused.log: the time, the
# path, the caller (script:line function) and the gh arguments, with values that look secret masked.
# No other variable lifts the refusal on these paths.
# bash 3.2 (macOS), Linux and WSL.

GH_REFUSED_EXIT=75

# gh_refused: 0 (and the reason on stdout) when gh must not run here, else 1
gh_refused() {
    if [ -n "${HERDR_GRAPH_EVENT:-}" ]; then printf 'event path (HERDR_GRAPH_EVENT)'; return 0; fi
    if [ -n "${HERDR_GRAPH_PANEL:-}" ]; then printf 'panel or hook path (HERDR_GRAPH_PANEL)'; return 0; fi
    return 1
}

# gh_refuse_log WHY ARGS...: one line in gh-refused.log; never fails its caller
gh_refuse_log() {
    local why="$1" log caller a args=""
    shift
    log="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/gh-refused.log"
    # the first frame outside this file
    caller="$(basename "${BASH_SOURCE[2]:-${0:-?}}"):${BASH_LINENO[1]:-?} ${FUNCNAME[2]:-main}"
    for a in "$@"; do
        case "$a" in
            *[Tt][Oo][Kk][Ee][Nn]*=* | *[Ss][Ee][Cc][Rr][Ee][Tt]*=* | *[Pp][Aa][Ss][Ss]*=* | *[Aa]uthorization:*) a="${a%%[=:]*}=***" ;;
            gh[pousr]_* | github_pat_*) a="***" ;;
        esac
        args="$args ${a//[$'\t\r\n']/ }"
    done
    mkdir -p "$(dirname "$log")" 2>/dev/null || return 0
    printf '%s\t%s\t%s\tpid %s\tgh%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$why" "$caller" "$$" "$args" >>"$log" 2>/dev/null || true
}

# gh_installed: 0 when the gh binary is on PATH
gh_installed() { command -v "${GRAPH_GH:-gh}" >/dev/null 2>&1; }

# gh_call ARGS...: gh ARGS, or exit 75 on a refused path (see above)
gh_call() {
    local why
    if why="$(gh_refused)"; then
        gh_refuse_log "$why" "$@"
        printf 'gh refused on the %s: gh %s\n' "$why" "${1:-}${2:+ $2}" >&2
        return "$GH_REFUSED_EXIT"
    fi
    "${GRAPH_GH:-gh}" "$@"
}
