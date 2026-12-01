#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# events.sh -- read and watch the events of graph engineering, for anyone (a person, a script,
# another tool). It reads the event log that notify.sh writes; it starts nothing and changes
# nothing.
# Usage:
#   events.sh log   [filters] [--last N] [--json]
#                   print the logged events that match, the oldest first (exit 1: none matches)
#   events.sh watch [filters] [--from-start] [--count N] [--timeout S] [--json]
#                   print each new event that matches, as it is logged, until stopped (Ctrl-C).
#                   --from-start: the logged ones first. --count N: stop after N (exit 0).
#                   --timeout S: stop after S seconds (exit 1 when fewer than --count, or none,
#                   matched)
# Filters, each a comma list (any of them), all together:
#   --session S  --repo R  --lane L  --node N  --reason R  --kind K
#   kinds: opened, delivered, reminder, acked, closed
#   reasons: the reason codes of notify.sh (finished-pass, finished-fail, finished-changes,
#   question, blocked, stopped, gate-stalled, awaiting-user, cleanup-ready, held, ...)
#   --node - matches a lane's own events (no node).
# A line: <time> <session> <kind> <lane>/<node or -> <reason> [<ref>] [(reminder N)].
# --json prints the log's JSON lines as they are: {at, time, session, kind, repo, lane, node,
# reason, run, ref, reminders, manual}.
# The log: ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/events.jsonl (older lines in
# events.jsonl.1). watch reads it every HERDR_GRAPH_WATCH_POLL seconds (1).
# Exit codes: 0 ok, 1 nothing matched, 2 usage.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"

USAGE="events.sh log|watch [--session S] [--repo R] [--lane L] [--node N] [--reason R] [--kind K] [--json] [--last N] [--from-start] [--count N] [--timeout S] (see the header of events.sh)"
cmd="${1:-}"
case "$cmd" in log | watch) shift ;; *) usage "$USAGE" ;; esac
session="" repo="" lane="" node="" reason="" kind="" json=0 last="" from_start=0 count="" timeout=""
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
        *) usage "$USAGE" ;;
    esac
done
for n in "$last" "$count" "$timeout"; do
    case "$n" in "" | *[!0-9]*) [ -z "$n" ] || usage "$USAGE" ;; esac
done
require_tools jq

LOG="$(event_log_file)"
POLL="${HERDR_GRAPH_WATCH_POLL:-1}"

# the filter and the output, in one jq program over JSON lines; a line that is no JSON is skipped
# shellcheck disable=SC2016
FILTER='
    def any_of($list; $v): $list == "" or ($list | split(",") | index($v) != null);
    fromjson? | objects
    | select(any_of($session; .session) and any_of($repo; .repo) and any_of($lane; .lane)
             and ($node == "" or any_of($node; if (.node // "") == "" then "-" else .node end))
             and any_of($reason; .reason) and any_of($kind; .kind))
    | if $json == 1 then tojson
      else "\(.time) \(.session) \(.kind) \(.lane)/\(if (.node // "") != "" then .node else "-" end) \(.reason)"
           + (if (.ref // "") != "" then " \(.ref)" else "" end)
           + (if .kind == "reminder" then " (reminder \(.reminders))" else "" end) end'

matches() { # JSON lines on stdin -> the matching lines, formatted
    jq -Rr --arg session "$session" --arg repo "$repo" --arg lane "$lane" --arg node "$node" \
        --arg reason "$reason" --arg kind "$kind" --argjson json "$json" "$FILTER"
}

size_of() { wc -c <"$1" 2>/dev/null | tr -d ' '; }

case "$cmd" in
log)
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
    while :; do
        size="$(size_of "$LOG")" size="${size:-0}"
        # a smaller log was moved to events.jsonl.1: read on from its start
        [ "$size" -ge "$off" ] || off=0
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
esac
