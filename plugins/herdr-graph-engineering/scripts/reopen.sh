#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# reopen.sh -- bring back one agent of a lane that was disposed of (prune.sh, dispose.sh), resuming its
# chat, so it can be asked about its work.
# Usage: reopen.sh --lane L --agent NAME [--repo DIR] [--pane P]
# The agent's kind and session id come from the lane (.agents.<name>, recorded by lane.sh agents
# before every disposal); an open or closed lane. Where it starts:
#   --pane P   in a new tab of that pane's workspace (yours: nothing is recorded as the lane's)
#   otherwise  in a new tab of the lane's own workspace, at the agent's old folder when it still
#              exists; the tab and the agent are recorded as the lane's own entries (lane.sh own), so
#              close releases them again; prune leaves an agent reopened here alone (owned_by: reopened)
#              until the lane closes or you dispose of it (dispose.sh --entry N --yes). A lane with no workspace of its own (a closed
#              one) needs --pane. Either tab is made with the lane-agent mark (HERDR_GRAPH_LANE_AGENT=1),
#              as every lane agent's.
# A new pane answers agent_pane_busy while its shell starts: retried every second, for up to
# HERDR_GRAPH_START_WAIT seconds (30). Prints REOPENED <lane> <name> (<kind>, session <id>, pane P),
# or ALREADY LIVE <name> in pane P. Exit codes: 0 ok, 1 error, 2 usage, 6 nothing to reopen.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/agy.sh
. "$HERE/src/agy.sh"
# shellcheck source=src/agentcmd.sh
. "$HERE/src/agentcmd.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="reopen.sh --lane L --agent NAME [--repo DIR] [--pane P]"
repo="$(pwd)" lane="" name="" pane=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --agent) need_value "$1" $#; name="$2"; shift 2 ;;
        --pane) need_value "$1" $#; pane="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$lane" ] && [ -n "$name" ] || usage "$USAGE"
require_tools jq yq git herdr
repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2
file="$(lane_file "$repo" "$lane")" closed=()
[ -f "$file" ] || { file="$(lane_dir "$repo")/closed/$lane.yaml"; closed=(--closed); }
[ -f "$file" ] || die "NO LANE: $lane" 6
lj="$(read_json "$file")" || die "could not read $file"
rec="$(jq -r --arg a "$name" '(.agents // {})[$a] // empty | [(.kind // ""), (.session // ""), (.cwd // "")] | @tsv' <<<"$lj")"
if [ -z "$rec" ]; then
    die "NOTHING TO REOPEN: lane $lane recorded no agent $name; recorded: $(jq -r '(.agents // {}) | keys | join(", ")' <<<"$lj")" 6
fi
IFS=$'\t' read -r kind sid cwd <<<"$rec"
[ -n "$kind" ] && [ -n "$sid" ] || die "NOTHING TO REOPEN: no kind and session id recorded for $name" 6
# the folder the agent starts in: the recorded one, else the lane's worktree, else the repository
[ -n "$cwd" ] && [ -d "$cwd" ] || cwd="$(jq -r '[(.owned // [])[] | select(.status == "owned" and .kind == "worktree" and (.extra | not))][-1].path // ""' <<<"$lj")"
[ -n "$cwd" ] && [ -d "$cwd" ] || cwd="$repo"
# the registered command it ran (src/agentcmd.sh): its chat resumes only there
acmd="$(agentcmd_of "$lj" "$name")"
[ -z "$acmd" ] || agentcmd_run "$acmd" >/dev/null || die "NOT REOPENED: $(agentcmd_missing "$acmd")" 6
AGY_WARN=""
case "$kind" in
    claude) args=(--resume "$sid" --settings "$LANE_CLAUDE_SETTINGS") ;; # see src/common.sh
    codex) args=(resume "$sid") ;;
    opencode) args=(--session "$sid") ;;
    agy)
        agy_signed_in || die "NOT REOPENED: $(agy_no_login)" 6
        co="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)" || co="$cwd"
        agy_resume_args "$repo" "$lj" "$name" "$sid" "$co"; read -r -a args <<<"$AGY_ARGS" ;;
    *) die "NOTHING TO REOPEN: no known way to resume a $kind agent (session id $sid)" 6 ;;
esac
extra_dirs "$lj"
case "$kind" in claude | codex) for d in ${EXTRA_DIRS[@]+"${EXTRA_DIRS[@]}"}; do args+=(--add-dir "$d"); done ;; esac
list="$(hx agent list 2>/dev/null)" || die "herdr does not say which agents are live"
live="$(jq -r --arg a "$name" '[.result.agents[]? | select(.name == $a) | .pane_id // "?"][0] // empty' <<<"$list")"
[ -z "$live" ] || { printf 'ALREADY LIVE %s in pane %s\n' "$name" "$live"; exit 0; }

own() { bash "$HERE/lane.sh" own --repo "$repo" --lane "$lane" ${closed[@]+"${closed[@]}"} "$@"; }
record=0
if [ -n "$pane" ]; then
    # a lane agent carries the mark HERDR_GRAPH_LANE_AGENT (the data guard denies it the user's
    # decisions), and a given pane may have none: the agent starts in a new tab made with the mark, in
    # that pane's workspace; yours, as the pane is: nothing is recorded as the lane's
    pws="$(hx pane get "$pane" 2>/dev/null | jq -r '.result.pane | .workspace_id // ((.pane_id // "") | if contains(":") then split(":")[0] else "" end)' 2>/dev/null)"
    [ -n "$pws" ] || die "NOT REOPENED: herdr does not say the workspace of pane $pane"
    out="$(hx tab create --workspace "$pws" --cwd "$cwd" --label "$name" --no-focus --env HERDR_GRAPH_LANE_AGENT=1 2>&1)" ||
        die "NOT REOPENED: herdr tab create: $(head -1 <<<"$out")"
    pane="$(jq -r '.result.root_pane.pane_id // ""' <<<"$out")"
    [ -n "$pane" ] || die "NOT REOPENED: herdr gave no pane for the new tab in workspace $pws"
else
    [ "${#closed[@]}" -eq 0 ] || die "NOT REOPENED: lane $lane is closed and owns no workspace: pass --pane P (reopen.sh opens a new tab with the lane-agent mark in the workspace of P)" 6
    ws="$(jq -r '[(.owned // [])[] | select(.status == "owned" and (.kind == "worktree" or .kind == "workspace") and (.workspace // "") != "")][-1].workspace // ""' <<<"$lj")"
    [ -n "$ws" ] || die "NOT REOPENED: lane $lane owns no workspace: pass --pane P" 6
    entry="$(own --kind tab --intent --workspace "$ws" | awk '/^ENTRY/ {print $2}')"
    [ -n "$entry" ] || die "the intent of a tab create could not be recorded; nothing was created"
    if ! out="$(hx tab create --workspace "$ws" --cwd "$cwd" --label "$name" --no-focus --env HERDR_GRAPH_LANE_AGENT=1 2>&1)"; then
        own --kind tab --entry "$entry" --failed "$(head -1 <<<"$out")" >/dev/null
        die "NOT REOPENED: herdr tab create: $(head -1 <<<"$out")"
    fi
    pane="$(jq -r '.result.root_pane.pane_id // ""' <<<"$out")"
    tab="$(jq -r '.result.tab.tab_id // ""' <<<"$out")"
    own --kind tab --entry "$entry" --id "$tab" --workspace "$ws" >/dev/null
    [ -n "$pane" ] || die "NOT REOPENED: herdr gave no pane for tab $tab"
    record=1
fi
[ "$record" -eq 0 ] || { entry="$(own --kind agent --intent --id "$name" ${acmd:+--agent-command "$acmd"} | awk '/^ENTRY/ {print $2}')"; [ -n "$entry" ] || die "the intent of an agent start could not be recorded"; }
wait_s="${HERDR_GRAPH_START_WAIT:-30}"
case "$wait_s" in '' | *[!0-9]*) wait_s=30 ;; esac
if [ -n "$acmd" ] && ! out="$(agentcmd_pane "$pane" "$acmd" "$kind" "$wait_s")"; then
    [ "$record" -eq 0 ] || own --kind agent --entry "$entry" --failed "$out" >/dev/null
    die "NOT REOPENED: $out"
fi
deadline=$((SECONDS + wait_s))
until err="$(hx -u CLAUDE_AUTOCOMPACT_PCT_OVERRIDE agent start "$name" --kind "$kind" --pane "$pane" -- ${args[@]+"${args[@]}"} 2>&1 >/dev/null)"; do
    if [[ "$err" != *agent_pane_busy* ]] || [ "$SECONDS" -ge "$deadline" ]; then
        [ "$record" -eq 0 ] || own --kind agent --entry "$entry" --failed "$(head -1 <<<"$err")" >/dev/null
        die "NOT REOPENED: herdr agent start $name (kind $kind, session id $sid): $(head -1 <<<"$err")"
    fi
    sleep 1
done
[ "$record" -eq 0 ] || own --kind agent --entry "$entry" --owned-by reopened --id "$name" --pane "$pane" >/dev/null
printf 'REOPENED %s %s (%s, session %s, pane %s)\n' "$lane" "$name" "$kind" "$sid" "$pane"
[ -z "$AGY_WARN" ] || printf '%s\n' "$AGY_WARN"
