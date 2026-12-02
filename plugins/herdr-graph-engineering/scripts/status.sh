#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# status.sh -- the picture of every lane, read from view.json. It derives nothing: engine.sh tick
# writes each repository's <lane folder>/view.json (src/view.sh) and status.sh reads it.
# Used by the display skill, the tab bar line, drift.sh, the events and the hooks.
# Each lane's section is the engine's shown state: NEEDS YOU (an open question of the user's, a
# question its agent asks or a blocked node), PAUSED (the user's order), PLANNING, WORKING,
# REVIEWING, LANDABLE (every gate and review passed: the merge is next, with merge.sh's reason),
# MERGED, DONE, CLOSED.
# Usage: status.sh [--text | --line | --json | --tokens] [--repo DIR]... [--cached] [--fetch] [--no-gh] [--wait | --no-wait]
# Without --repo: every repository that may hold lanes (lane_repos in src/common.sh). --repo:
# those, plus the current one. It first runs `engine.sh tick --no-gh` on them (while another tick
# runs --json and --tokens wait for it; --text and --line, or --no-wait, only ask for a tick and
# read the files; --wait makes them wait too), so the file is current. --text and --line wait for
# their own tick at most HERDR_GRAPH_STATUS_WAIT seconds (10), then read the files as they are while
# the tick goes on; --cached reads the files as they
# are. It never calls gh by default: the pull request facts are the cache's (ghfacts.sh, filled by
# the timer, engine.sh loop). --fetch first runs `ghfacts.sh fetch` (its own interval and backoff),
# for the display skill only; on the event, panel and hook paths src/gh.sh refuses gh even then.
# --no-gh is accepted and changes nothing.
#   --text   one block per section, one line per lane with its node chain (each pull request with its
#            CI checks, as the panel shows them), then the CLOSED names
#   --line   one short line for Herdr's tab bar
#   --json   every lane, closed ones too, as view.json holds them
#   --tokens write each live node agent's step into Herdr's sidebar (pane tokens $lane, $node,
#            $step); display only, lost on a Herdr restart
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/style.sh
. "$HERE/src/style.sh"
# shellcheck source=src/goalline.sh
. "$HERE/src/goalline.sh"

mode="text" repos="" cached=0 nogh=--no-gh wait=--wait waitset=0
while [ $# -gt 0 ]; do
    case "$1" in
        --text) mode=text; shift ;;
        --line) mode=line; shift ;;
        --json) mode=json; shift ;;
        --tokens) mode=tokens; shift ;;
        --cached) cached=1; shift ;;
        --no-gh) shift ;;
        --fetch) nogh=""; shift ;;
        --no-wait) wait="" waitset=1; shift ;;
        --wait) wait=--wait waitset=1; shift ;;
        --repo) need_value "$1" $#; repos="$repos
$2"; shift 2 ;;
        *) usage "status.sh [--text | --line | --json | --tokens] [--repo DIR]... [--cached] [--fetch] [--no-gh] [--wait | --no-wait]" ;;
    esac
done
require_tools jq yq git
# --text and --line are for a person reading: they ask for a tick but never wait on another tick's
# lock (that held a reader for minutes); --json (drift.sh, the events) waits, unless told otherwise
[ "$waitset" -eq 1 ] || case "$mode" in text | line) wait="" ;; esac

if [ -z "$repos" ]; then
    repos="$(lane_repos)"
else
    here_root="$(git rev-parse --show-toplevel 2>/dev/null)" && repos="$repos
$here_root"
fi
if [ "$cached" -eq 0 ]; then
    rargs=()
    while IFS= read -r r; do [ -z "$r" ] || rargs+=(--repo "$r"); done <<<"$repos"
    [ ${#rargs[@]} -eq 0 ] || [ -n "$nogh" ] || bash "$HERE/ghfacts.sh" fetch "${rargs[@]}" >/dev/null 2>&1 || true
    if [ ${#rargs[@]} -eq 0 ]; then :
    elif [ "$waitset" -eq 0 ] && { [ "$mode" = text ] || [ "$mode" = line ]; }; then
        # a person reading: the tick runs, and the reader waits for it at most HERDR_GRAPH_STATUS_WAIT
        # seconds (10); then it reads the files as they are, and the tick goes on and writes them
        bash "$HERE/engine.sh" tick --no-gh "${rargs[@]}" >/dev/null 2>&1 &
        tpid=$! limit="${HERDR_GRAPH_STATUS_WAIT:-10}" n=0
        case "$limit" in '' | *[!0-9]*) limit=10 ;; esac
        while kill -0 "$tpid" 2>/dev/null && [ "$n" -lt $((limit * 10)) ]; do sleep 0.1; n=$((n + 1)); done
        kill -0 "$tpid" 2>/dev/null || wait "$tpid" 2>/dev/null
    else
        bash "$HERE/engine.sh" tick ${wait:+"$wait"} --no-gh "${rargs[@]}" >/dev/null 2>&1 || true
    fi
fi
view="$(view_read <<<"$repos")"
agents="[]"
# --text, --line and --tokens are about the open lanes only
open_view="$(jq -c 'map(select(.section != "closed"))' <<<"$view")"

case "$mode" in
json) printf '%s\n' "$view" ;;
tokens)
    command -v herdr >/dev/null 2>&1 || exit 0
    a="$(herdr agent list 2>/dev/null)" && agents="$(jq -ce '[.result.agents[] | {name: (.name // ""), pane: (.pane_id // "")}]' <<<"$a" 2>/dev/null)" || agents="[]"
    jq -r --argjson agents "$agents" "$RETRY_TEXT_JQ"'
        ($agents | map({(.name): .pane}) | add // {}) as $pane
        | .[] | .lane as $lane | (.nodes | map("\(.node) \(.status)") | join(" > ")) as $chain
        | .nodes[] | select(.agent != "" and ($pane[.agent] // "") != "")
        | [$pane[.agent], $lane, .node, (if (.retries // 0) > 0 then "\(.status) \(retry_text(.retries; .max) | ltrimstr("retry "))" else .status end)] | @tsv' <<<"$open_view" |
        while IFS="$(printf '\t')" read -r pane lane node step; do
            herdr pane report-metadata "$pane" --source herdr-graph --token "lane=$lane" --token "node=$node" --token "step=$step" >/dev/null 2>&1 || true
        done ;;
line)
    jq -r '
        (map(select(.section == "needs"))) as $n
        | (map(select(.section | IN("planning", "working", "reviewing", "merged", "paused"))) | length) as $w
        | (map(select(.section == "done")) | length) as $d
        | (map(select(.section == "landable")) | length) as $m
        | if length == 0 then "graph: no lanes"
          else [ (if ($n | length) > 0 then "🔴 \($n | length) \($n[0].lane)" else empty end),
                 (if $w > 0 then "🟡 \($w)" else empty end), (if $m > 0 then "🔵 \($m)" else empty end),
                 (if $d > 0 then "🟢 \($d)" else empty end) ] | join("  ") end' <<<"$open_view" ;;
text)
    jq -r --argjson closed "$(jq -c 'map(select(.section == "closed") | .lane)' <<<"$view")" "$STYLE_JQ_PR$RETRY_TEXT_JQ"'
        def mark: if .status == "done" and .result == "changes" then "✗" elif .status == "done" then "✓"
                  elif .status == "running" then "⟳" elif .status == "failed" then "✗"
                  elif .status == "blocked" then "?" elif .status == "skipped" then "–" else "·" end;
        def chain: [.nodes[] | "\(.node) \(mark)" + (retry_text(.retries; .max) | if . != "" then " " + . else "" end)] | join(" → ");
        def goalline: if .goal == null then ""
            elif .goal.state == "current" then "\n    goal: \(.goal.node): \(.goal.text)"
                + (if .goal.answered then " (answered, not yet recorded)" else "" end)
                + (if .goal.more > 0 then " (+\(.goal.more) more)" else "" end)
            else "\n    last goal \(.goal.node): \(.goal.text) · \(.goal.result)" end;
        # its CI checks as the panel says them: "checks test failure, lint success"
        def checkword: if (.checks | type) == "string" then " · checks \(.checks)"
            elif (.checks | type) == "array" and (.checks | length) > 0 then
                " · checks " + ([.checks[] | "\(.name // .context // "?")" + (((.conclusion // "") | if . == "" then null else . end) // ((.status // "") | if . == "" then null else . end) // (.state // "")
                    | ascii_downcase | if . != "" then " " + . else "" end)] | join(", "))
            else "" end;
        def row: "  \(.lane)  \(.pattern)  \(chain)" + goalline
                 + (if .queue != "" then "\n    \(.queue)" else "" end)
                 + (if (.waiting_merge // "") != "" then "\n    waiting to merge: \(.waiting_merge)" else "" end)
                 + (if (.error // "") != "" then "\n    \(.error)" else "" end)
                 + (if .next != "" then "\n    next: \(.next)" else "" end)
                 + (if .question != "" then "\n    ? \(.question)" else "" end)
                 + (.attention | map("\n    ! \(.)") | join(""))
                 + (if .cleanup != "" and .cleanup != "declined" then "\n    cleanup: \(.cleanup)" else "" end)
                 + ((.open_criteria // []) | map("\n    open: \(.)") | join(""))
                 + ([.nodes[] | select(.progress != "")] | map("\n    \(.node): \(.progress)") | join(""))
                 + ([.nodes[] | select(.ref != "" and (.ref | test("/")))] | map("\n    \(.node): \(.ref)") | join(""))
                 + "\n    last: \(.last)"
                 + (.prs | map("\n    pr: #\(.number) \(prword)\(checkword) \(.url)") | join(""));
        (if length == 0 then "No lanes. Give the orchestrator an idea to start one." else
        ([["needs", "NEEDS YOU"], ["paused", "PAUSED"], ["planning", "PLANNING"], ["working", "WORKING"], ["reviewing", "REVIEWING"],
          ["landable", "LANDABLE"], ["merged", "MERGED"], ["done", "DONE"], ["not migrated", "NOT MIGRATED"]][] as [$k, $t]
         | [.[] | select(.section == $k)] | select(length > 0)
         | "\($t) (\(length))", (.[] | row))
        end), (if ($closed | length) > 0 then "CLOSED (\($closed | length))", "  \($closed | join(", "))" else empty end)' <<<"$open_view" ;;
esac
