#!/usr/bin/env bash
# src/bin.sh -- the engine switch of the Rust move (plan revision 3, docs/engine-rust.md): a ported
# script sources this file and calls bin_exec NAME "$@" on one line (see wait.sh), and keeps its bash
# body below that line. bin_exec runs the Rust binary herdr-graph in place of the
# script (exec: the same pid, stdin, stdout, stderr and exit code) or returns, and the bash body runs.
#
# HERDR_GRAPH_ENGINE   bash (the default, also when unset or empty): always the bash body
#                      auto: the binary when it resolves and runs, else the bash body (quietly when
#                      none resolves; a binary that cannot run leaves bash's own exec error line)
#                      rust: the binary, else one line on stderr and exit 127 (none resolves) or 126
#                      (it cannot run) (CI proves each port)
#                      any other value: the bash body, with one line on stderr
# HERDR_GRAPH_ENGINE_BASH  command names that always run their bash body ("lane wait"): the way back
#                      for one command
# HERDR_GRAPH_BIN      the binary; else engine/target/release/herdr-graph of this plugin, which
#                      scripts/engine-preflight.sh build makes
# HERDR_GRAPH_SIGPIPE  set by bin_exec for the binary, never by a caller: default or ignore, how
#                      the caller left SIGPIPE (a caller's own value is replaced)
# A command that is not in BIN_PORTED never reaches the binary: every other script runs its bash body
# in each mode, so a change to it needs no port (docs/engine-rust.md, "State").
# bash 3.2 (macOS), Linux and WSL. Sourcing this file starts no process.

# the commands the binary runs (the Rust command table, engine/crates/cli/src/commands.rs, lists the
# same: section-bin.sh checks both)
BIN_PORTED="wait"

# bin_path: prints the binary that resolves (an absolute path), else returns 1
bin_path() {
    local b="${HERDR_GRAPH_BIN:-}" here="${BASH_SOURCE[0]}"
    if [ -n "$b" ]; then
        [ -f "$b" ] && [ -x "$b" ] || return 1
        case "$b" in
            /*) ;;
            */*) b="$(cd "${b%/*}" && pwd)/${b##*/}" ;;
            *) b="$PWD/$b" ;;
        esac
        printf '%s\n' "$b"
        return 0
    fi
    # this file's folder with a builtin, not dirname (section-forks.sh): src/ of the plugin
    case "$here" in */*) here="${here%/*}" ;; *) here=. ;; esac
    here="$(cd "$here/../.." && pwd)" || return 1
    b="$here/engine/target/release/herdr-graph"
    [ -f "$b" ] && [ -x "$b" ] || return 1
    printf '%s\n' "$b"
}

# bin_exec NAME ARGS...: exec the binary for command NAME, or return 0 so the bash body runs
bin_exec() {
    local name="$1" mode="${HERDR_GRAPH_ENGINE:-bash}" b
    shift
    case "$mode" in
        bash) return 0 ;;
        auto | rust) ;;
        *)
            printf 'herdr-graph: HERDR_GRAPH_ENGINE=%s is not auto, rust or bash; using the bash engine\n' "$mode" >&2
            return 0
            ;;
    esac
    case " $BIN_PORTED " in *" $name "*) ;; *) return 0 ;; esac
    case " ${HERDR_GRAPH_ENGINE_BASH:-} " in *" $name "*) return 0 ;; esac
    if b="$(bin_path)"; then
        # HERDR_GRAPH_SIGPIPE: how the caller left SIGPIPE. A bash body dies of it (exit 141) when
        # it is at its default action, and goes on after a write error when the caller ignored it
        # (a parent such as the macOS CI runner). The Rust runtime ignores SIGPIPE in both cases, so the binary reads
        # this instead. bash cannot trap a signal that was ignored when it started: the trap below
        # takes only when SIGPIPE was not ignored.
        local pipe=ignore
        trap : PIPE
        case "$(trap -p PIPE)" in "trap -- ':' "*) pipe=default ;; esac
        trap - PIPE
        # execfail: a failed exec (a wrong architecture, a truncated file, a noexec mount) returns
        # here and does not end the shell
        shopt -s execfail
        HERDR_GRAPH_SIGPIPE="$pipe" exec "$b" "$name" "$@"
        shopt -u execfail
        [ "$mode" = rust ] || return 0
        printf 'herdr-graph: HERDR_GRAPH_ENGINE=rust but %s cannot run (exec failed); rebuild it with scripts/engine-preflight.sh build, or unset HERDR_GRAPH_ENGINE to use the bash engine\n' "$b" >&2
        exit 126
    fi
    [ "$mode" = rust ] || return 0
    printf 'herdr-graph: HERDR_GRAPH_ENGINE=rust but no engine binary for %s (HERDR_GRAPH_BIN=%s); build it with scripts/engine-preflight.sh build, or unset HERDR_GRAPH_ENGINE to use the bash engine\n' \
        "$name" "${HERDR_GRAPH_BIN:-unset}" >&2
    exit 127
}
