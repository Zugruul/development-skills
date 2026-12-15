#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# ui-asks.sh -- the ui-design hub decisions the lanes wait on (src/uiasks.sh), and the user's [x] on one.
# Usage:
#   ui-asks.sh list [--json]                     every open decision of every open lane: lane, card id, title, hub URL
#   ui-asks.sh dismiss --repo DIR --lane L --id ID --created N
#                                                the panel's [x]: the item leaves NEEDS YOU. The agent still waits and
#                                                the hub keeps the card; a new ask of the card (a new round) shows again
# Exit codes: 0, 2 usage.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/uiasks.sh
. "$HERE/src/uiasks.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="ui-asks.sh list [--json] | dismiss --repo DIR --lane L --id ID --created N"
cmd="${1:-}"
[ $# -eq 0 ] || shift
repo="" lane="" id="" created="" as_json=0
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --id) need_value "$1" $#; id="$2"; shift 2 ;;
        --created) need_value "$1" $#; created="$2"; shift 2 ;;
        --json) as_json=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq

case "$cmd" in
    list)
        all="$(bash "$HERE/status.sh" --json --no-gh 2>/dev/null)" || all='[]'
        asks="$(jq -c '[.[] | select(.section != "closed") | . as $l | (.ui_asks // [])[] | {repo: $l.root, lane: $l.lane} + .]' <<<"${all:-[]}" 2>/dev/null)" || asks='[]'
        if [ "$as_json" -eq 1 ]; then printf '%s\n' "${asks:-[]}"
        elif [ "$(jq length <<<"${asks:-[]}")" -eq 0 ]; then echo "NO UI DECISIONS"
        else jq -r '.[] | "\(.lane) \(.id) \(.url) \(.title)"' <<<"$asks"; fi ;;
    dismiss)
        [ -n "$repo" ] && [ -n "$lane" ] && [ -n "$id" ] || usage "$USAGE"
        case "$created" in '' | *[!0-9]*) die "--created must be the card's ask time (epoch seconds)" 2 ;; esac
        case "$repo$lane$id" in *[[:cntrl:]]*) die "--repo, --lane and --id are one line each" 2 ;; esac
        f="$(ui_dismissed_file)"
        mkdir -p "$(dirname "$f")" || die "could not create $(dirname "$f")"
        line="$repo"$'\t'"$lane"$'\t'"$id"$'\t'"$created"
        lock_in "$(dirname "$f")"
        grep -qxF -- "$line" "$f" 2>/dev/null || printf '%s\n' "$line" >>"$f"
        unlock
        echo "DISMISSED $lane $id" ;;
    *) usage "$USAGE" ;;
esac
