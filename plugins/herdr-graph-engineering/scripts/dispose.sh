#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# dispose.sh -- dispose of a finished lane's agents: the step from MERGING (or REVIEWING) to DONE.
# Usage: dispose.sh --lane L [--repo DIR] [--yes] [--session S]
#   --yes   the user said yes to disposing of this lane's agents. Without it, only while auto-done
#           is on for the lane (session.sh autodone; off by default), and then only for a lane
#           cleanup.sh finds ready (merged or posted, the checkout clean and pushed), never an
#           adopted one; the disposal is recorded for the user (decide.sh).
# With the feedback loop on, a gone agent gives no notes: while feedback.sh due names the lane,
# auto-done refuses (NOT DISPOSED: feedback due) and --yes disposes with a WARNING on stderr.
# The lane must be recorded done, with no agent of it working or blocked. First each live agent's
# kind and session id are recorded (lane.sh agents: lane.sh restore brings it back with them), then
# its pane is closed. Worktrees and branches are never touched.
# Prints DISPOSED <lane> (...). Exit codes: 0 ok, 1 error, 2 usage, 6 not allowed.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"

USAGE="dispose.sh --lane L [--repo DIR] [--yes] [--session S]"
repo="$(pwd)" lane="" yes=0 session=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --yes) yes=1; shift ;;
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$lane" ] || usage "$USAGE"
require_tools jq yq git herdr
repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2
file="$(lane_file "$repo" "$lane")"
[ -f "$file" ] || die "NO LANE: $lane" 6
[ "$(yq -r '.status' "$file")" = "done" ] || die "NOT DISPOSED: lane $lane is not recorded done" 6

by=user state=""
session="$(lane_session "$session" "$(yq -r '.owner // ""' "$file")")"
due="$(bash "$HERE/feedback.sh" due --lane "$lane" --session "$session" 2>/dev/null)" || due=""
if [ "$yes" -eq 0 ]; then
    by=auto
    state="$(toggle_state autodone "$session" "$repo" "$lane")"
    case "$state" in "on "*) ;; *) die "NOT ALLOWED: auto-done is off for this lane ($state): ask the user, then pass --yes" 6 ;; esac
    [ "$(yq -r '.adopted // false' "$file")" != true ] || die "NOT ALLOWED: an adopted lane's agent is the user's" 6
    facts="$(bash "$HERE/cleanup.sh" facts --lane "$lane" --repo "$repo")" || die "could not check lane $lane"
    case "$facts" in "lane $lane: READY ("*) ;; *) die "NOT DISPOSED: $(head -1 <<<"$facts")" 6 ;; esac
    [ -z "$due" ] || die "NOT DISPOSED: feedback due: $due" 6
else
    [ -z "$due" ] || echo "WARNING: feedback due: $due" >&2
fi

list="$(herdr agent list 2>/dev/null)" || die "NOT DISPOSED: herdr does not say which agents are live" 6
mine="$(read_json "$file" | jq -r --argjson l "$list" '[.nodes[].agent // empty] as $m
    | $l.result.agents[] | select(.name as $n | $m | index($n) != null) | [.name, .pane_id // "", .agent_status // "unknown"] | @tsv')" ||
    die "could not read the agents of lane $lane"
busy="$(awk -F'\t' '$3 == "working" || $3 == "blocked" {print $1 " is " $3}' <<<"$mine" | paste -sd ',' -)"
[ -z "$busy" ] || die "NOT DISPOSED: $busy" 6

bash "$HERE/lane.sh" agents --repo "$repo" --lane "$lane" >/dev/null || die "could not record the agents of lane $lane"
names=""
while IFS=$'\t' read -r name pane _; do
    [ -n "$name" ] || continue
    [ -n "$pane" ] && [ "$pane" != "${HERDR_PANE_ID:-}" ] || die "NOT DISPOSED: no pane of its own to close for $name" 6
    herdr pane close "$pane" >/dev/null 2>&1 || die "NOT DISPOSED: herdr pane close $pane ($name) failed" 6
    names="$names${names:+, }$name"
done <<<"$mine"
bash "$HERE/lane.sh" disposed --repo "$repo" --lane "$lane" --value "$by" >/dev/null || exit 1
if [ "$by" = auto ]; then
    bash "$HERE/decide.sh" add --by dispose --session "$session" --class agent-dispose --lane "$lane" --repo "$repo" \
        --what "disposed of the agents of lane $lane (${names:-none live})" --why "the lane is done and ready" --source "auto-done $state" \
        --reversible partly --undo "start the agent again from its recorded kind and session id (lane.sh show --lane $lane)" >/dev/null ||
        echo "NOT RECORDED: tell the user the agents of lane $lane were disposed of" >&2
fi
printf 'DISPOSED %s (%s; %s)\n' "$lane" "${names:-no live agent}" "$by"
