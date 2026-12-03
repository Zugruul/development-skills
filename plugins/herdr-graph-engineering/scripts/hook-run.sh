#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# hook-run.sh -- runs one event hook for one event, then ends. src/events.sh starts it detached
# (nohup, in the background) for each hook whose filter matches an event: it never runs in the
# engine's, a tick's or the panel's own process, and nothing waits for it.
# Usage: hook-run.sh NAME EVENT-JSON-LINE
# The hook's command (events.sh hook add) runs with bash -c, with the event's JSON line on stdin
# and in HERDR_GRAPH_EVENT_JSON, and its fields in HERDR_GRAPH_EVENT_KIND, _SESSION, _REPO, _LANE,
# _NODE, _REASON, _RUN, _REF. HERDR_GRAPH_EVENT, HERDR_GRAPH_PANEL and HERDR_GRAPH_IN_TICK are
# unset for it, so its own gh calls are not refused. Its output goes nowhere. Past its timeout
# (30 s by default) its process group gets TERM, and KILL 2 s later.
# A failure (an exit code other than 0, or the timeout) is one line in hooks.log:
#   <time> <name> exit N|timeout Ns <kind> <lane>/<node or -> <reason>
# hooks.log keeps its last 500 lines.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

[ $# -eq 2 ] || usage "hook-run.sh NAME EVENT-JSON-LINE"
name="$1" line="$2"
case "$name" in "" | *[!A-Za-z0-9._-]*) usage "hook-run.sh NAME EVENT-JSON-LINE" ;; esac
dir="$(event_hooks_dir)"
hook="$(jq -c 'objects' "$dir/$name.json" 2>/dev/null)" || exit 0
[ -n "$hook" ] || exit 0
cmd="$(jq -r '.command // ""' <<<"$hook")" limit="$(jq -r '.timeout // 30' <<<"$hook")"
[ -n "$cmd" ] || exit 0
case "$limit" in "" | *[!0-9]*) limit=30 ;; esac
fields="$(jq -r '[.kind, .session, .repo, .lane, .node, .reason, .run, .ref] | map(. // "" | tostring | gsub("[\n\u001f]"; " ")) | join("\u001f")' <<<"$line" 2>/dev/null)" || exit 0
IFS=$'\037' read -r kind session repo lane node reason run ref <<<"$fields"
export HERDR_GRAPH_EVENT_JSON="$line" HERDR_GRAPH_EVENT_KIND="$kind" HERDR_GRAPH_EVENT_SESSION="$session" \
    HERDR_GRAPH_EVENT_REPO="$repo" HERDR_GRAPH_EVENT_LANE="$lane" HERDR_GRAPH_EVENT_NODE="$node" \
    HERDR_GRAPH_EVENT_REASON="$reason" HERDR_GRAPH_EVENT_RUN="$run" HERDR_GRAPH_EVENT_REF="$ref"

# its own process group, so the timeout stops what the command started too
set -m
# no mark of the event, panel or tick path that started it: the hook is the user's own command
env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_IN_TICK bash -c "$cmd" <<<"$line" >/dev/null 2>&1 &
pid=$!
set +m
timed_out="$dir/.$name.$$.timeout"
( sleep "$limit"; : >"$timed_out"; kill -TERM -- "-$pid" 2>/dev/null; sleep 2; kill -KILL -- "-$pid" 2>/dev/null ) >/dev/null 2>&1 &
watch=$!
wait "$pid"; rc=$?
kids="$(pgrep -P "$watch" 2>/dev/null)"; kill "$watch" 2>/dev/null
# shellcheck disable=SC2086  # one pid per word
[ -z "$kids" ] || kill $kids 2>/dev/null

what=""
if [ -e "$timed_out" ]; then what="timeout ${limit}s"; rm -f "$timed_out"
elif [ "$rc" -ne 0 ]; then what="exit $rc"; fi
[ -n "$what" ] || exit 0
log="${dir%/*}/hooks.log"
printf '%s %s %s %s %s/%s %s\n' "$(now)" "$name" "$what" "$kind" "$lane" "${node:--}" "$reason" >>"$log" 2>/dev/null
if [ "$(wc -l <"$log" 2>/dev/null | tr -d ' ')" -gt 500 ]; then
    tail -n 500 "$log" >"$log.$$" 2>/dev/null && mv -f "$log.$$" "$log"
fi
exit 0
