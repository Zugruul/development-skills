#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# cleanup.sh -- an alias for one release: the engine settles and closes lanes now.
#   cleanup.sh run --lane L [--repo DIR] [--yes]   runs engine.sh close (E.8)
#   cleanup.sh check | facts                        refused: engine.sh tick settles a merged lane,
#                                                   engine.sh why --lane L says what a lane waits for
# Exit codes: as engine.sh close; 6 for check and facts.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cmd="${1:-}"
[ $# -eq 0 ] || shift
case "$cmd" in
run)
    args=()
    while [ $# -gt 0 ]; do
        case "$1" in
            --lane | --repo | --question) args+=("$1" "${2:-}"); shift 2 ;;
            --yes) args+=(--yes); shift ;;
            *) shift ;;
        esac
    done
    exec bash "$HERE/engine.sh" close "${args[@]}" ;;
check | facts)
    echo "MOVED: cleanup.sh $cmd is gone; engine.sh tick settles a merged lane, engine.sh why --lane L says what it waits for" >&2
    exit 6 ;;
*)
    echo "usage: cleanup.sh run --lane L [--repo DIR] [--yes]  (an alias of engine.sh close)" >&2
    exit 2 ;;
esac
