#!/usr/bin/env bash
# wait.sh -- the one safe wait of a lane agent: on a pid or a file, always with a time limit.
# Usage: wait.sh --timeout S (--pid PID | --file PATH [--contains TEXT] | --gone PATH) [--every S]
#   --pid PID         until process PID no longer runs (kill -0); a pid of another shell works too
#   --file PATH       until PATH exists; with --contains TEXT, until PATH holds TEXT (fixed text)
#   --gone PATH       until PATH no longer exists
#   --timeout S       required: stop after S whole seconds
#   --every S         look every S seconds (default 2)
# Prints DONE <what> when the condition holds (exit 0), else TIMEOUT wait.sh: <what> after S s (exit 124).
# Why a script: an agent's `until ! pgrep -f "<path>"` loop found its own shell, whose command line
# holds the same path, and ran to the tool's limit; an `until grep -q ...` loop had no limit at all.
# This one never searches process command lines, and it always ends.
# The Rust binary runs it when HERDR_GRAPH_ENGINE is auto or rust (src/bin.sh); the body below is the
# bash engine and the fallback.
# shellcheck source-path=SCRIPTDIR source=src/bin.sh
. "$(dirname "${BASH_SOURCE[0]}")/src/bin.sh" && bin_exec wait "$@"
set -uo pipefail

usage() { echo "usage: wait.sh --timeout S (--pid PID | --file PATH [--contains TEXT] | --gone PATH) [--every S]" >&2; exit 2; }
limit="" every=2 pid="" file="" text="" gone=""
while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || usage
    case "$1" in
        --timeout) limit="$2" ;;
        --every) every="$2" ;;
        --pid) pid="$2" ;;
        --file) file="$2" ;;
        --contains) text="$2" ;;
        --gone) gone="$2" ;;
        *) usage ;;
    esac
    shift 2
done
case "$limit" in "" | *[!0-9]*) echo "wait.sh: --timeout S (whole seconds) is required: every wait ends" >&2; usage ;; esac
case "$every" in "" | *[!0-9]* | 0) usage ;; esac
[ -n "$pid$file$gone" ] || usage
case "$pid" in *[!0-9]*) usage ;; esac

met() {
    if [ -n "$pid" ]; then ! kill -0 "$pid" 2>/dev/null
    elif [ -n "$gone" ]; then [ ! -e "$gone" ]
    elif [ -n "$text" ]; then [ -f "$file" ] && grep -qF -- "$text" "$file"
    else [ -e "$file" ]; fi
}
what() {
    if [ -n "$pid" ]; then printf 'pid %s' "$pid"
    elif [ -n "$gone" ]; then printf 'file %s' "$gone"
    else printf 'file %s' "$file"; fi
}

end=$((SECONDS + limit))
while :; do
    if met; then printf 'DONE %s\n' "$(what)"; exit 0; fi
    [ "$SECONDS" -lt "$end" ] || break
    left=$((end - SECONDS))
    sleep "$((every < left ? every : left))"
done
if [ -n "$pid" ]; then printf 'TIMEOUT wait.sh: pid %s still runs after %s s\n' "$pid" "$limit"
elif [ -n "$gone" ]; then printf 'TIMEOUT wait.sh: file %s still there after %s s\n' "$gone" "$limit"
elif [ -n "$text" ]; then printf 'TIMEOUT wait.sh: file %s does not hold "%s" after %s s\n' "$file" "$text" "$limit"
else printf 'TIMEOUT wait.sh: file %s not there after %s s\n' "$file" "$limit"; fi
exit 124
