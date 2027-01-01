#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# dispose.sh -- release a lane's agents: the step from MERGED (or a finished report lane) to DONE.
# Usage: dispose.sh --lane L [--repo DIR] [--yes | --close-on-merge | --prune | --superseded | --data-rules] [--session S] [--entry N] [--force]
#   --yes    the user said yes to releasing this lane's agents. Without it, only while auto-done is
#            on for the lane (session.sh autodone; off by default), only for a lane whose own pull
#            request is verified merged (or a done report lane), never an adopted one; the release
#            is recorded for the user (decide.sh). Refused while an after-merge criterion is not met or a
#            node of the lane runs again (finish_hold, src/done.sh).
#   --close-on-merge  engine.sh, while close-on-merge is on (on by default) and nothing is planned
#            after the merge: the same checks as auto-done, with that setting as the permission.
#   --prune  prune.sh, with --entry: one superseded, finished agent of a running lane, while the prune
#            setting is on (on by default); never an adopted lane's, never a working or blocked one.
#   --superseded  engine.sh start, with --entry: the finished agent of a node that starts again holds
#            the name the new one needs; the same checks as --prune, without the setting.
#   --data-rules  engine.sh, with --entry: an agent whose data rules profile does not cover the lane's
#            mark, or that did not verify its profile (references/data-rules.md). No setting needed; a
#            working or blocked agent is stopped too, also in an adopted lane: the data rules win.
#   --entry N  release one owned agent entry (lane.sh own) in any lane state, closed included: the
#            user's "release" answer to the old-resources question named it. Its busy check stays.
#   --force  with --yes and --entry: engine.sh close --force (the user's explicit word to force-close
#            the lane): the busy check is skipped, a working or blocked agent is stopped and disposed of.
# Which agents: only the lane's `owned` agent entries, each only while `herdr agent list` shows that
# name in the recorded pane; an agent of that name in another pane is not the lane's and is left
# alone. While an agent entry is `creating` or `unconfirmed`, nothing is released: the user is
# asked about it first.
# With the feedback loop on, a gone agent gives no notes: while feedback.sh due names the lane,
# auto-done refuses (NOT DISPOSED: feedback due) and --yes releases with a WARNING on stderr.
# --prune and --superseded do not wait for it: the agent of a node that can never run again, or of a
# node that starts again, goes without its notes.
# No agent of the lane may be working or blocked (an agy that waits for its own subagent
# counts as working, though Herdr says idle: agent_turn in src/result.sh). First each
# live agent's kind and session id are recorded (lane.sh agents), then its pane is closed, then
# `herdr agent list` must show it gone. Worktrees and branches are never touched. With the last agent, the
# servers of the lane on this computer stop and leave the graph panel (servers.sh cleanup); not with --entry.
# Prints DISPOSED <lane> (...). Exit codes: 0 ok, 1 error, 2 usage, 6 not allowed.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/state.sh
. "$HERE/src/state.sh"
# shellcheck source=src/done.sh
. "$HERE/src/done.sh"
# shellcheck source=src/result.sh
. "$HERE/src/result.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="dispose.sh --lane L [--repo DIR] [--yes | --close-on-merge | --prune | --superseded | --data-rules] [--session S] [--entry N] [--force]"
repo="$(pwd)" lane="" yes=0 session="" entry="" com=0 prune="" force=0
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --yes) yes=1; shift ;;
        --close-on-merge) com=1; shift ;;
        --prune) prune=prune; shift ;;
        --superseded) prune=superseded; shift ;;
        --data-rules) prune=data-rules force=1; shift ;;
        --force) force=1; shift ;;
        --entry) need_value "$1" $#; entry="$2"; shift 2 ;;
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$lane" ] || usage "$USAGE"
[ "$force" -eq 0 ] || [ "$prune" = data-rules ] || { [ "$yes" -eq 1 ] && [ -n "$entry" ]; } || usage "$USAGE"
[ -z "$prune" ] || { [ -n "$entry" ] && [ "$yes" -eq 0 ] && [ "$com" -eq 0 ]; } || usage "$USAGE"
require_tools jq yq git herdr
repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2
file="$(lane_file "$repo" "$lane")"
[ -f "$file" ] || [ -z "$entry" ] || file="$(lane_dir "$repo")/closed/$lane.yaml"
[ -f "$file" ] || die "NO LANE: $lane" 6
lst="$(yq -r '.state // ""' "$file")"
if [ -z "$entry" ]; then
    case "$lst" in merged | done) ;; *) [ "$(lane_status "$file")" = "done" ] || die "NOT DISPOSED: lane $lane is not merged or done ($lst)" 6 ;; esac
    held="$(read_json "$file" | jq -r '[(.owned // [])[] | select(.kind == "agent" and (.status | IN("creating", "unconfirmed"))) | "\(.name // "?") (entry \(.n), \(.status))"] | join(", ")')"
    [ -z "$held" ] || die "NOT DISPOSED: agent entries not confirmed: $held; ask the user first" 6
fi

by=user state=""
session="$(lane_session "$session" "$(yq -r '.owner // ""' "$file")")"
due="$(bash "$HERE/feedback.sh" due --lane "$lane" --session "$session" 2>/dev/null)" || due=""
if [ "$yes" -eq 0 ]; then
    by=auto
    if [ "$prune" = data-rules ]; then
        state="data rules: its profile may not handle the lane's mark, or it did not verify its profile"
    elif [ "$prune" = superseded ]; then
        state="superseded: its node starts again"
    elif [ -n "$prune" ]; then
        state="$(prune_state "$session" "$repo" "$lane")"
        case "$state" in "on "*) ;; *) die "NOT ALLOWED: prune is off for this lane ($state)" 6 ;; esac
        state="prune $state"
    elif [ "$com" -eq 1 ]; then
        state="$(closeonmerge_state "$session" "$repo" "$lane")"
        case "$state" in "on "*) ;; *) die "NOT ALLOWED: close-on-merge is off for this lane ($state): ask the user, then pass --yes" 6 ;; esac
        state="close-on-merge $state"
    else
        state="$(toggle_state autodone "$session" "$repo" "$lane")"
        case "$state" in "on "*) ;; *) die "NOT ALLOWED: auto-done is off for this lane ($state): ask the user, then pass --yes" 6 ;; esac
        state="auto-done $state"
    fi
    [ "$prune" = data-rules ] || [ "$(yq -r '.adopted // false' "$file")" != true ] || die "NOT ALLOWED: an adopted lane's agent is the user's" 6
    [ -n "$entry" ] || read_json "$file" | jq -e "$STATE_JQ$DONE_JQ"' settled or report_lane' >/dev/null ||
        die "NOT DISPOSED: the lane's own pull request is not verified merged" 6
    # an after-merge criterion not met, or a node that runs again: the lane keeps its agents (src/done.sh)
    if [ -z "$entry" ]; then
        held="$(read_json "$file" | jq -r "$STATE_JQ$DONE_JQ finish_hold")" || die "could not read $file"
        [ -z "$held" ] || die "NOT DISPOSED: $held" 6
    fi
    [ -z "$due" ] || [ -n "$prune" ] || die "NOT DISPOSED: feedback due: $due" 6
else
    [ -z "$due" ] || echo "WARNING: feedback due: $due" >&2
fi

list="$(hx agent list 2>/dev/null)" || die "NOT DISPOSED: herdr does not say which agents are live" 6
# the owned agent entries, each live only in its recorded pane: [entry, name, pane, state]
mine="$(read_json "$file" | jq -r --argjson l "$list" --arg e "$entry" '
    [(.owned // [])[] | select(.kind == "agent" and .status == "owned") | select($e == "" or (.n | tostring) == $e)] as $own
    | $own[] as $o | ($l.result.agents[] | select(.name == $o.name and (.pane_id // "") == ($o.pane // ""))) as $a
    | [($o.n | tostring), $a.name, $a.pane_id, ($a.agent_status // "unknown")] | @tsv')" ||
    die "could not read the agents of lane $lane"
gone="$(read_json "$file" | jq -r --argjson l "$list" --arg e "$entry" '
    [(.owned // [])[] | select(.kind == "agent" and .status == "owned") | select($e == "" or (.n | tostring) == $e)
     | . as $o | select(any($l.result.agents[]; .name == $o.name and (.pane_id // "") == ($o.pane // "")) | not) | .n] | .[]')"
if [ "$force" -eq 0 ]; then
    # agent_turn: an agy whose subagent works is working, though Herdr says idle
    busy="$(while IFS=$'\t' read -r name st; do
        [ -n "$name" ] || continue
        st="$(agent_turn "$name" "$st" "$list" </dev/null)"
        if [ "$st" = working ] || [ "$st" = blocked ]; then printf '%s is %s\n' "$name" "$st"; fi
    done < <(awk -F'\t' '{print $2 "\t" $4}' <<<"$mine") | paste -sd ',' -)"
    [ -z "$busy" ] || die "NOT DISPOSED: $busy" 6
fi

own_sh() { if [ -f "$(lane_file "$repo" "$lane")" ]; then bash "$HERE/lane.sh" own "$@" --repo "$repo" --lane "$lane"; else bash "$HERE/lane.sh" own "$@" --repo "$repo" --lane "$lane" --closed; fi; }
[ ! -f "$(lane_file "$repo" "$lane")" ] || bash "$HERE/lane.sh" agents --repo "$repo" --lane "$lane" >/dev/null || die "could not record the agents of lane $lane"
# an owned agent already gone (a successful list proves it) is released as found absent
for n in $gone; do own_sh --kind agent --entry "$n" --released "found absent" >/dev/null || exit 1; done
names=""
while IFS=$'\t' read -r n name pane _; do
    [ -n "$name" ] || continue
    [ -n "$pane" ] && [ "$pane" != "${HERDR_PANE_ID:-}" ] || die "NOT DISPOSED: no pane of its own to close for $name" 6
    if ! hx pane close "$pane" >/dev/null 2>&1; then
        # a pane closed already (herdr answers pane_not_found) is released, never a lane held in MERGED
        out="$(hx pane get "$pane" 2>&1)" || ! grep -q pane_not_found <<<"$out" || {
            own_sh --kind agent --entry "$n" --released "pane $pane found closed" >/dev/null || exit 1
            names="$names${names:+, }$name"
            continue
        }
        die "NOT DISPOSED: herdr pane close $pane ($name) failed" 6
    fi
    # checked: the agent is gone from that pane
    after="$(hx agent list 2>/dev/null)" || die "NOT DISPOSED: herdr does not say whether $name is gone" 6
    ! jq -e --arg a "$name" --arg p "$pane" 'any(.result.agents[]; .name == $a and (.pane_id // "") == $p)' >/dev/null <<<"$after" ||
        die "NOT DISPOSED: $name is still live in pane $pane" 6
    own_sh --kind agent --entry "$n" --released "pane $pane closed" >/dev/null || exit 1
    names="$names${names:+, }$name"
done <<<"$mine"
if [ -n "$entry" ]; then printf 'DISPOSED %s entry %s (%s)\n' "$lane" "$entry" "${names:-found absent}"; exit 0; fi
bash "$HERE/lane.sh" disposed --repo "$repo" --lane "$lane" --value "$by" >/dev/null || exit 1
# its servers on this computer stop, and leave the graph panel
[ ! -e "$(state_root)/servers.json" ] || bash "$HERE/servers.sh" cleanup --repo "$repo" --lane "$lane" </dev/null >/dev/null || printf 'WARNING: a server of %s was not stopped (servers.sh list)\n' "$lane" >&2
if [ "$by" = auto ]; then
    bash "$HERE/decide.sh" add --by dispose --session "$session" --class agent-dispose --lane "$lane" --repo "$repo" \
        --what "disposed of the agents of lane $lane (${names:-none live})" --why "the lane is done and ready" --source "$state" \
        --reversible partly --undo "start the agent again from its recorded kind and session id (lane.sh show --lane $lane)" >/dev/null ||
        echo "NOT RECORDED: tell the user the agents of lane $lane were disposed of" >&2
fi
printf 'DISPOSED %s (%s; %s)\n' "$lane" "${names:-no live agent}" "$by"
