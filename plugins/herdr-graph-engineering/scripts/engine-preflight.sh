#!/usr/bin/env bash
# engine-preflight.sh -- the Rust toolchain of the engine's Rust binary (herdr-graph): check it,
# install it into the user's home, build the binary. The bash engine never needs any of it: it is
# the default, and the fallback whenever the binary is missing (src/bin.sh, docs/engine-rust.md).
# Usage: engine-preflight.sh check | install | build [--jobs N] | path
#   check    prints the toolchain and the binary, one line each; exit 0 when the pinned toolchain
#            with clippy and rustfmt is ready, else 3 with the install command
#   install  rustup into ${CARGO_HOME:-~/.cargo} when it is missing (the official installer over
#            https, no change to the shell profile, no sudo), then the toolchain pinned in
#            engine/rust-toolchain.toml with clippy and rustfmt; ends with the check
#   build    cargo build --release --locked with the pinned toolchain, CARGO_BUILD_JOBS jobs (--jobs
#            N, else CARGO_BUILD_JOBS, else 4: one heavy build must not take every core); prints
#            BUILT <binary>; exit 3 without a toolchain, 1 when the build fails
#   path     prints the binary the scripts would run (HERDR_GRAPH_BIN, else the build); exit 1: none
# Lines: RUST rustup <path|missing> | RUST toolchain <channel> <installed|missing> |
#   RUST cargo <version|missing> | RUST clippy <ok|missing> | RUST rustfmt <ok|missing> |
#   ENGINE binary <path> <fresh|stale> | ENGINE binary missing | ENGINE switch HERDR_GRAPH_ENGINE=<value> |
#   PREFLIGHT OK rust | PREFLIGHT NEEDS rust: <command>
# Without rustup, cargo, rustc, clippy and rustfmt on PATH count when rustc is the pinned version.
# $GRAPH_RUSTUP, $GRAPH_CARGO, $GRAPH_RUSTC and $GRAPH_CURL name other binaries (the tests' stubs).
# bash 3.2 (macOS), Linux and WSL.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENGINE="$(cd "$HERE/.." && pwd)/engine"
# shellcheck source-path=SCRIPTDIR source=src/bin.sh
. "$HERE/src/bin.sh"

usage() { echo "usage: engine-preflight.sh check | install | build [--jobs N] | path" >&2; exit 2; }
[ $# -ge 1 ] || usage
cmd="$1"
shift
jobs="${CARGO_BUILD_JOBS:-4}"
while [ $# -gt 0 ]; do
    case "$1" in
        --jobs) [ $# -ge 2 ] || usage; jobs="$2"; shift 2 ;;
        *) usage ;;
    esac
done
case "$jobs" in "" | *[!0-9]* | 0) usage ;; esac

CHANNEL="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "$ENGINE/rust-toolchain.toml" 2>/dev/null)"
[ -n "$CHANNEL" ] || { echo "engine-preflight.sh: no channel in $ENGINE/rust-toolchain.toml" >&2; exit 1; }
CARGO_HOME_DIR="${CARGO_HOME:-$HOME/.cargo}"
CURL="${GRAPH_CURL:-curl}"
NEEDS="bash $HERE/engine-preflight.sh install"

# find_tool VAR-VALUE NAME: the tool's path: the GRAPH_* value, else PATH, else CARGO_HOME/bin
find_tool() {
    if [ -n "$1" ]; then
        [ -x "$1" ] && printf '%s\n' "$1"
        return
    fi
    command -v "$2" 2>/dev/null && return
    [ -x "$CARGO_HOME_DIR/bin/$2" ] && printf '%s\n' "$CARGO_HOME_DIR/bin/$2"
}

# probe: sets RUSTUP, CARGO_BIN (cargo of PATH when there is no rustup) and the states; READY=1
# when the pinned toolchain with clippy and rustfmt is there
probe() {
    local rustc comps
    RUSTUP="$(find_tool "${GRAPH_RUSTUP:-}" rustup)" CARGO_BIN="" TOOLCHAIN=missing CARGO_V=missing CLIPPY=missing RUSTFMT=missing READY=0
    if [ -n "$RUSTUP" ]; then
        if "$RUSTUP" toolchain list 2>/dev/null | grep -q "^$CHANNEL-"; then
            TOOLCHAIN=installed
            CARGO_V="$("$RUSTUP" run "$CHANNEL" cargo --version 2>/dev/null)" || CARGO_V=missing
            comps="$("$RUSTUP" component list --installed --toolchain "$CHANNEL" 2>/dev/null)"
            case "$comps" in *clippy*) CLIPPY=ok ;; esac
            case "$comps" in *rustfmt*) RUSTFMT=ok ;; esac
        fi
    else
        rustc="$(find_tool "${GRAPH_RUSTC:-}" rustc)"
        CARGO_BIN="$(find_tool "${GRAPH_CARGO:-}" cargo)"
        if [ -n "$rustc" ] && [ -n "$CARGO_BIN" ]; then
            case "$("$rustc" --version 2>/dev/null)" in "rustc $CHANNEL "*) TOOLCHAIN=installed ;; esac
            CARGO_V="$("$CARGO_BIN" --version 2>/dev/null)" || CARGO_V=missing
            "$CARGO_BIN" clippy --version >/dev/null 2>&1 && CLIPPY=ok
            "$CARGO_BIN" fmt --version >/dev/null 2>&1 && RUSTFMT=ok
        fi
    fi
    [ "$TOOLCHAIN" = installed ] && [ "$CLIPPY" = ok ] && [ "$RUSTFMT" = ok ] && READY=1
}

# cargo_run ARGS...: cargo of the pinned toolchain (rustup run), else cargo of PATH, in engine/
cargo_run() {
    if [ -n "$RUSTUP" ]; then
        (cd "$ENGINE" && "$RUSTUP" run "$CHANNEL" cargo "$@")
    else
        (cd "$ENGINE" && "$CARGO_BIN" "$@")
    fi
}

# binary_state: fresh, or stale when a source file of engine/ is newer than the binary
binary_state() {
    local newer
    newer="$(find "$ENGINE" -path "$ENGINE/target" -prune -o -type f -newer "$1" -print 2>/dev/null | head -1)"
    if [ -n "$newer" ]; then echo stale; else echo fresh; fi
}

report() {
    local b
    probe
    printf 'RUST rustup %s\n' "${RUSTUP:-missing}"
    printf 'RUST toolchain %s %s\n' "$CHANNEL" "$TOOLCHAIN"
    printf 'RUST cargo %s\n' "$CARGO_V"
    printf 'RUST clippy %s\n' "$CLIPPY"
    printf 'RUST rustfmt %s\n' "$RUSTFMT"
    if b="$(bin_path)"; then
        printf 'ENGINE binary %s %s\n' "$b" "$(binary_state "$b")"
    else
        echo "ENGINE binary missing"
    fi
    printf 'ENGINE switch HERDR_GRAPH_ENGINE=%s\n' "${HERDR_GRAPH_ENGINE:-bash (default)}"
    if [ "$READY" = 1 ]; then
        echo "PREFLIGHT OK rust"
        return 0
    fi
    printf 'PREFLIGHT NEEDS rust: %s\n' "$NEEDS"
    echo "engine-preflight.sh: no Rust $CHANNEL toolchain with clippy and rustfmt; run: $NEEDS (rustup into your home, no sudo); the bash engine keeps working without it" >&2
    return 3
}

case "$cmd" in
    check) report; exit $? ;;
    path) bin_path; exit $? ;;
    install)
        probe
        if [ -z "$RUSTUP" ]; then
            command -v "$CURL" >/dev/null 2>&1 || [ -x "$CURL" ] || {
                echo "engine-preflight.sh: curl is missing; install rustup by hand (https://rustup.rs), then run this again" >&2
                exit 3
            }
            echo "engine-preflight.sh: installing rustup into $CARGO_HOME_DIR (no sudo, no shell profile change)" >&2
            # the official rustup installer, over https only; it installs into CARGO_HOME and RUSTUP_HOME
            "$CURL" --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs |
                CARGO_HOME="$CARGO_HOME_DIR" sh -s -- -y --no-modify-path --profile minimal --default-toolchain none || {
                echo "engine-preflight.sh: the rustup installer failed; the bash engine keeps working" >&2
                exit 1
            }
            RUSTUP="$CARGO_HOME_DIR/bin/rustup"
            [ -x "$RUSTUP" ] || { echo "engine-preflight.sh: no rustup in $CARGO_HOME_DIR/bin after the install" >&2; exit 1; }
            export GRAPH_RUSTUP="$RUSTUP"
        fi
        "$RUSTUP" toolchain install "$CHANNEL" --profile minimal --component clippy --component rustfmt || {
            echo "engine-preflight.sh: rustup could not install $CHANNEL; the bash engine keeps working" >&2
            exit 1
        }
        report
        exit $?
        ;;
    build)
        probe
        if [ "$TOOLCHAIN" != installed ]; then
            report >/dev/null
            printf 'PREFLIGHT NEEDS rust: %s\n' "$NEEDS"
            echo "engine-preflight.sh: no Rust $CHANNEL toolchain; run: $NEEDS; the bash engine keeps working" >&2
            exit 3
        fi
        CARGO_BUILD_JOBS="$jobs" cargo_run build --release --locked
        rc=$?
        if [ "$rc" -ne 0 ]; then
            echo "FAILED engine build (cargo exit $rc); the bash engine keeps working"
            exit 1
        fi
        printf 'BUILT %s\n' "$ENGINE/target/release/herdr-graph"
        ;;
    *) usage ;;
esac
