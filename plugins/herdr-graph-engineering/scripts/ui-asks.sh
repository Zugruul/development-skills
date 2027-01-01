#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# ui-asks.sh -- the ui-design hub decisions the lanes wait on (src/uiasks.sh), and the user's [x] on one.
# Usage:
#   ui-asks.sh list [--json]                     every open decision of every open lane: lane, card id, title, hub URL
#   ui-asks.sh dismiss --repo DIR --lane L --id ID --created N
#                                                the panel's [x]: the item leaves NEEDS YOU. The agent still waits and
#                                                the hub keeps the card; a new ask of the card (a new round) shows again
#   ui-asks.sh dismiss-live --repo DIR --lane L --node N --agent A --gen G
#                                                the card's [dismiss] on an agent's live ask: that ask leaves NEEDS YOU.
#                                                Nothing is sent, answered or recorded on the node; its next ask shows
#   ui-asks.sh dismiss-block --repo DIR --lane L --node N --agent A --gen G
#                                                the card's [dismiss] on an agent that waits in its own pane (view.json
#                                                blocks): that item leaves NEEDS YOU. Nothing is sent and the prompt or
#                                                dialog stays open in the pane; the agent's next one shows
#   ui-asks.sh dismiss-card --repo DIR --lane L --card ID
#                                                the [dismiss] of a lane's own card (a failed, landable, merged or done lane, a
#                                                NEEDS YOU lane with no question): the card stays away while it is about the same
#                                                thing (ID, the front end's own words). The lane itself goes on as before
# Exit codes: 0, 2 usage.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/uiasks.sh
. "$HERE/src/uiasks.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="ui-asks.sh list [--json] | dismiss --repo DIR --lane L --id ID --created N | dismiss-live --repo DIR --lane L --node N --agent A --gen G | dismiss-block --repo DIR --lane L --node N --agent A --gen G | dismiss-card --repo DIR --lane L --card ID"
cmd="${1:-}"
[ $# -eq 0 ] || shift
repo="" lane="" id="" created="" node="" agent="" gen="" card="" as_json=0
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --id) need_value "$1" $#; id="$2"; shift 2 ;;
        --created) need_value "$1" $#; created="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --agent) need_value "$1" $#; agent="$2"; shift 2 ;;
        --gen) need_value "$1" $#; gen="$2"; shift 2 ;;
        --card) need_value "$1" $#; card="$2"; shift 2 ;;
        --json) as_json=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq

# keep_dismissed LINE -- adds one line to the dismissed file, once
keep_dismissed() {
    local f
    f="$(ui_dismissed_file)"
    mkdir -p "$(dirname "$f")" || die "could not create $(dirname "$f")"
    lock_in "$(dirname "$f")"
    grep -qxF -- "$1" "$f" 2>/dev/null || printf '%s\n' "$1" >>"$f" || { unlock; die "could not write $f"; }
    unlock
}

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
        keep_dismissed "$repo"$'\t'"$lane"$'\t'"$id"$'\t'"$created"
        echo "DISMISSED $lane $id" ;;
    dismiss-live | dismiss-block)
        [ -n "$repo" ] && [ -n "$lane" ] && [ -n "$node" ] && [ -n "$gen" ] || usage "$USAGE"
        case "$repo$lane$node$agent$gen" in *[[:cntrl:]]*) die "--repo, --lane, --node, --agent and --gen are one line each" 2 ;; esac
        keep_dismissed "$repo"$'\t'"$lane"$'\t'"${cmd#dismiss-}"$'\t'"$node"$'\t'"$agent"$'\t'"$gen"
        if [ "$cmd" = dismiss-block ]; then echo "DISMISSED $lane $node pane item"; else echo "DISMISSED $lane $node live ask"; fi ;;
    dismiss-card)
        [ -n "$repo" ] && [ -n "$lane" ] && [ -n "$card" ] || usage "$USAGE"
        case "$repo$lane$card" in *[[:cntrl:]]*) die "--repo, --lane and --card are one line each" 2 ;; esac
        keep_dismissed "$repo"$'\t'"$lane"$'\tcard\t-\t'"$card"
        echo "DISMISSED $lane card" ;;
    *) usage "$USAGE" ;;
esac
