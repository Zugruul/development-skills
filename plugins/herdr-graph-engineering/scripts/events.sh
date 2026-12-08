#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# events.sh -- read, watch and hook the events of graph engineering, for anyone (a person, a
# script, another tool). It reads the event log that notify.sh writes; log and watch change
# nothing, and no command starts a process that stays.
# Usage:
#   events.sh log   [filters] [--last N] [--json]
#                   print the logged events that match, the oldest first (exit 1: none matches)
#   events.sh watch [filters] [--from-start] [--count N] [--timeout S] [--json]
#                   print each new event that matches, as it is logged, until stopped (Ctrl-C).
#                   --from-start: the logged ones first. --count N: stop after N (exit 0).
#                   --timeout S: stop after S seconds (exit 1 when fewer than --count, or none,
#                   matched)
#                   HERDR_GRAPH_EVENTS_WATCH_READY=FILE: FILE is written once the starting point is
#                   taken, so a caller can write the next event without a race
#   events.sh hook add --name NAME --command CMD [filters] [--timeout S]
#                   run CMD for each new event that matches (hook-run.sh): detached, with the
#                   event's JSON line on stdin and its fields in HERDR_GRAPH_EVENT_* variables,
#                   stopped after S seconds (30). A failure is logged, never an error of the
#                   engine. The same NAME again replaces the hook. NAME: letters, digits, . _ -
#                   At most HERDR_GRAPH_HOOK_RUNNERS (4) runners of one hook live at a time; a
#                   later event waits in the hook's queue and a runner takes it before it ends.
#   events.sh hook list                 the hooks, one line each: NAME FILTERS -> CMD
#   events.sh hook remove --name NAME   (exit 1: no such hook)
#   events.sh hook log [--last N]       the hooks' failures (hooks.log)
# Filters, each a comma list (any of them), all together:
#   --session S  --repo R  --lane L  --node N  --reason R  --kind K
#   kinds: opened, delivered, reminder, acked, closed
#   reasons: the reason codes of notify.sh (finished-pass, finished-fail, finished-changes,
#   question, blocked, stopped, gate-stalled, awaiting-user, cleanup-ready, held, ...)
#   --node - matches a lane's own events (no node).
# A line: <time> <session> <kind> <lane>/<node or -> <reason> [<ref>] [(reminder N)] [(by B)].
# --json prints the log's JSON lines as they are: {at, time, session, kind, repo, lane, node,
# reason, run, ref, reminders, manual}, and by (engine, orchestrator or user) on acked and closed lines.
# Files, in ${XDG_STATE_HOME:-~/.local/state}/herdr-graph: events.jsonl (older lines in
# events.jsonl.1), hooks/NAME.json, hooks.log. watch reads the log every HERDR_GRAPH_WATCH_POLL
# seconds (1); across a rotation it reads the old log to its end first, then the new one.
# Exit codes: 0 ok, 1 nothing matched, 2 usage.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="events.sh log|watch|hook [add|list|remove|log] [--session S] [--repo R] [--lane L] [--node N] [--reason R] [--kind K] [--json] [--last N] [--from-start] [--count N] [--timeout S] [--name NAME] [--command CMD] (see the header of events.sh)"
cmd="${1:-}"
case "$cmd" in log | watch) shift ;; hook) sub="${2:-}"; case "$sub" in add | list | remove | log) shift 2 ;; *) usage "$USAGE" ;; esac ;; *) usage "$USAGE" ;; esac
session="" repo="" lane="" node="" reason="" kind="" json=0 last="" from_start=0 count="" timeout="" name="" command=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --reason) need_value "$1" $#; reason="$2"; shift 2 ;;
        --kind) need_value "$1" $#; kind="$2"; shift 2 ;;
        --json) json=1; shift ;;
        --last) need_value "$1" $#; last="$2"; shift 2 ;;
        --from-start) from_start=1; shift ;;
        --count) need_value "$1" $#; count="$2"; shift 2 ;;
        --timeout) need_value "$1" $#; timeout="$2"; shift 2 ;;
        --name) need_value "$1" $#; name="$2"; shift 2 ;;
        --command) need_value "$1" $#; command="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
for n in "$last" "$count" "$timeout"; do
    case "$n" in "" | *[!0-9]*) [ -z "$n" ] || usage "$USAGE" ;; esac
done
require_tools jq

LOG="$(event_log_file)"
HOOKS="$(event_hooks_dir)"
POLL="${HERDR_GRAPH_WATCH_POLL:-1}"
FILTER_JSON="$(jq -cn --arg session "$session" --arg repo "$repo" --arg lane "$lane" --arg node "$node" \
    --arg reason "$reason" --arg kind "$kind" '{session: $session, repo: $repo, lane: $lane, node: $node, reason: $reason, kind: $kind} | with_entries(select(.value != ""))')"

# the filter and the output, in one jq program over JSON lines; a line that is no JSON is skipped
# shellcheck disable=SC2016
FORMAT='
    fromjson? | objects | select(event_match($f))
    | if $json == 1 then tojson
      else "\(.time) \(.session) \(.kind) \(.lane)/\(if (.node // "") != "" then .node else "-" end) \(.reason)"
           + (if (.ref // "") != "" then " \(.ref)" else "" end)
           + (if .kind == "reminder" then " (reminder \(.reminders))" else "" end)
           + (if (.by // "") != "" then " (by \(.by))" else "" end) end'

matches() { # JSON lines on stdin -> the matching lines, formatted
    jq -Rr --argjson f "$FILTER_JSON" --argjson json "$json" "$EVENT_MATCH_JQ$FORMAT"
}

# a missing log is size 0, without a shell error (the redirection fails before 2> of wc applies)
size_of() { [ -f "$1" ] || return 0; wc -c <"$1" 2>/dev/null | tr -d ' '; }

valid_name() { case "$1" in "" | *[!A-Za-z0-9._-]*) return 1 ;; esac; }

case "$cmd" in
log)
    [ -f "$LOG" ] || [ -f "$LOG.1" ] || { echo "no events logged yet" >&2; exit 1; }
    out="$(cat "$LOG.1" "$LOG" 2>/dev/null | matches)"
    [ -z "$last" ] || out="$(tail -n "$last" <<<"$out")"
    [ -n "$out" ] || exit 1
    printf '%s\n' "$out" ;;
watch)
    # the offset of the next unread byte; only whole lines are read, a line being written waits
    export LC_ALL=C
    found=0 start="$(date +%s)" off=0 rotated=""
    if [ "$from_start" -eq 1 ]; then
        rotated="$(cat "$LOG.1" 2>/dev/null)"
    else
        off="$(size_of "$LOG")"
    fi
    off="${off:-0}"
    # the starting point is taken: a caller that writes the next event (a test) waits for this file
    [ -z "${HERDR_GRAPH_EVENTS_WATCH_READY:-}" ] || : >"$HERDR_GRAPH_EVENTS_WATCH_READY"
    # no log yet: wait for it quietly, and say so once
    [ -f "$LOG" ] || echo "no events logged yet" >&2
    while :; do
        size="$(size_of "$LOG")" size="${size:-0}"
        # a smaller log was moved to events.jsonl.1: first the whole lines written to the old log
        # since the last poll (events.jsonl.1 from the offset), then the new log from its start
        if [ "$size" -lt "$off" ]; then
            old="$(tail -c +"$((off + 1))" "$LOG.1" 2>/dev/null; printf x)"
            old="${old%x}"
            case "$old" in *$'\n'*) old="${old%$'\n'*}" ;; *) old="" ;; esac
            rotated="$rotated${rotated:+$'\n'}$old"
            off=0
        fi
        chunk=""
        if [ "$size" -gt "$off" ]; then
            chunk="$(tail -c +"$((off + 1))" "$LOG" 2>/dev/null | head -c "$((size - off))"; printf x)"
            chunk="${chunk%x}"
            case "$chunk" in
                *$'\n'*) chunk="${chunk%$'\n'*}"; off=$((off + ${#chunk} + 1)) ;;
                *) chunk="" ;;
            esac
        fi
        if [ -n "$rotated$chunk" ]; then
            out="$(printf '%s\n%s\n' "$rotated" "$chunk" | matches)"
            rotated=""
            while IFS= read -r line; do
                [ -n "$line" ] || continue
                printf '%s\n' "$line"
                found=$((found + 1))
                [ -z "$count" ] || [ "$found" -lt "$count" ] || exit 0
            done <<<"$out"
        fi
        if [ -n "$timeout" ] && [ $(($(date +%s) - start)) -ge "$timeout" ]; then
            [ -z "$count" ] && [ "$found" -gt 0 ] && exit 0
            exit 1
        fi
        sleep "$POLL"
    done ;;
hook)
    case "$sub" in
    add)
        valid_name "$name" || usage "events.sh hook add --name NAME (letters, digits, . _ -) --command CMD [filters] [--timeout S]"
        [ -n "$command" ] || usage "events.sh hook add --name NAME --command CMD [filters] [--timeout S]"
        ! looks_secret "$command" || die "SECRET: that looks like a token, key or password; it is never stored" 2
        mkdir -p "$HOOKS" || die "CANNOT WRITE $HOOKS" 1
        { jq -cn --arg name "$name" --arg command "$command" --argjson filter "$FILTER_JSON" --argjson timeout "${timeout:-30}" \
            '{name: $name, command: $command, filter: $filter, timeout: $timeout}' >"$HOOKS/.$name.$$" &&
            mv -f "$HOOKS/.$name.$$" "$HOOKS/$name.json"; } || die "CANNOT WRITE $HOOKS/$name.json" 1
        printf 'HOOK %s\n' "$name" ;;
    list)
        set -- "$HOOKS"/*.json
        [ -f "$1" ] || { echo "No hooks."; exit 1; }
        jq -r '"\(.name) \(.filter // {} | to_entries | map("\(.key)=\(.value)") | join(" ") | if . == "" then "(every event)" else . end) timeout=\(.timeout // 30)s -> \(.command)"' "$@" ;;
    remove)
        valid_name "$name" || usage "events.sh hook remove --name NAME"
        [ -f "$HOOKS/$name.json" ] || die "NO HOOK $name (events.sh hook list)" 1
        rm -f "$HOOKS/$name.json"
        printf 'REMOVED %s\n' "$name" ;;
    log)
        [ -s "${HOOKS%/*}/hooks.log" ] || exit 1
        if [ -n "$last" ]; then tail -n "$last" "${HOOKS%/*}/hooks.log"; else cat "${HOOKS%/*}/hooks.log"; fi ;;
    esac ;;
esac
