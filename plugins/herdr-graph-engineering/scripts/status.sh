#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# status.sh -- the picture of every lane, read from view.json. It derives nothing: engine.sh tick
# writes each repository's <lane folder>/view.json (src/view.sh) and status.sh reads it.
# Used by the display skill, the tab bar line, drift.sh, the events and the hooks.
# Each lane's section is the engine's shown state: NEEDS YOU (an open question of the user's, a
# question its agent asks or a blocked node), PAUSED (the user's order), PLANNING, WORKING,
# REVIEWING, LANDABLE (every gate and review passed: the merge is next, with merge.sh's reason),
# MERGED, DONE, CLOSED.
# Usage: status.sh [--text | --line | --json] [--tokens] [--repo DIR]... [--open] [--cached] [--fetch] [--no-gh] [--wait | --no-wait]
# Without --repo: every repository that may hold lanes (lane_repos in src/common.sh). --repo:
# those, plus the current one. It first runs `engine.sh tick --no-gh` on them (while another tick
# runs, a bare --tokens waits for it; a call that asks for a picture (--text, --line, --json, with or
# without --tokens) or --no-wait only asks for a tick and reads the files: a busy lock leaves the
# again flag for its holder; --wait makes them wait too, at most one waiter per lane folder), so the
# file is current; --cached reads the files as they are. It never calls gh by default: the pull request
# facts are the cache's (ghfacts.sh, filled by the timer, engine.sh loop). --fetch first runs
# `ghfacts.sh fetch` (its own interval and backoff), for the display skill only; on the event, panel
# and hook paths src/gh.sh refuses gh even then.
# --no-gh is accepted and changes nothing.
#   --text   one block per section, one line per lane with its node chain (each pull request with its
#            CI checks, as the panel shows them; #12* has a merge conflict), then the CLOSED names, then one line per
#            orchestrator session: whether its chat uses the chat rules (src/chatrules.sh)
#   --line   one short line for Herdr's tab bar
#   --json   every lane, closed ones too, as view.json holds them
#   --open   (with --json) the open lanes only, without a read of the closed ones (view_read_open in
#            src/common.sh): the event pass (drift.sh, src/events.sh)
#   --tokens write each live node agent's step into Herdr's sidebar (pane tokens $lane, $node,
#            $step); display only, lost on a Herdr restart. Alone it writes the sidebar and prints
#            nothing. With --text, --line or --json it runs after that picture, in the same call: one
#            read of view.json for the report and the sidebar (the orchestrator ran this script twice)
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/style.sh
. "$HERE/src/style.sh"
# shellcheck source=src/goalline.sh
. "$HERE/src/goalline.sh"
# shellcheck source=src/chatrules.sh
. "$HERE/src/chatrules.sh"
# shellcheck source=src/tickskip.sh
. "$HERE/src/tickskip.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

mode="text" repos="" open=0 cached=0 nogh=--no-gh wait=--wait waitset=0 modeset=0 tokens=0
while [ $# -gt 0 ]; do
    case "$1" in
        --text) mode=text modeset=1; shift ;;
        --line) mode=line modeset=1; shift ;;
        --json) mode=json modeset=1; shift ;;
        # with no picture asked for, --tokens is the sidebar write it always was (panel-action.sh); with
        # one of them it runs after that picture, in this same call
        --tokens) tokens=1; shift ;;
        --open) open=1; shift ;;
        --cached) cached=1; shift ;;
        --no-gh) shift ;;
        --fetch) nogh=""; shift ;;
        --no-wait) wait="" waitset=1; shift ;;
        --wait) wait=--wait waitset=1; shift ;;
        --repo) need_value "$1" $#; repos="$repos
$(repo_or_home "$2")"; shift 2 ;;
        *) usage "status.sh [--text | --line | --json] [--tokens] [--repo DIR]... [--open] [--cached] [--fetch] [--no-gh] [--wait | --no-wait]" ;;
    esac
done
# --tokens with no picture of its own: the sidebar write and nothing printed, as before
[ "$modeset" -eq 1 ] || [ "$tokens" -eq 0 ] || mode=tokens
require_tools jq yq git
# --text and --line are for a person reading: they ask for a tick but never wait on another tick's
# lock (that held a reader for minutes); --json neither (drift.sh, hook.sh and the panel poll it, and
# their waiting ticks piled up behind the lock): a caller that needs the current view passes --wait
[ "$waitset" -eq 1 ] || case "$mode" in text | line | json) wait="" ;; esac

all=0
if [ -z "$repos" ]; then
    repos="$(lane_repos)" all=1
else
    here_root="$(git rev-parse --show-toplevel 2>/dev/null)" && repos="$repos
$here_root"
    # the current folder of a trial can be a real checkout (src/common.sh)
    repos="$(trial_repos <<<"$repos")"
fi
if [ "$cached" -eq 0 ]; then
    rargs=()
    while IFS= read -r r; do [ -z "$r" ] || rargs+=(--repo "$r"); done <<<"$repos"
    [ ${#rargs[@]} -eq 0 ] || [ -n "$nogh" ] || bash "$HERE/ghfacts.sh" fetch ${rargs[@]+"${rargs[@]}"} >/dev/null 2>&1 || true
    # over all repositories, an idle one with no change is not ticked (src/tickskip.sh idle_due)
    if [ "$all" -eq 1 ]; then
        rargs=()
        while IFS= read -r r; do
            [ -n "$r" ] || continue
            if d="$(lane_dir "$r" 2>/dev/null)" && [ -d "$d" ] && ! idle_due "$d"; then continue; fi
            rargs+=(--repo "$r")
        done <<<"$repos"
    fi
    [ ${#rargs[@]} -eq 0 ] || bash "$HERE/engine.sh" tick ${wait:+"$wait"} --no-gh ${rargs[@]+"${rargs[@]}"} >/dev/null 2>&1 || true
fi
if [ "$open" -eq 1 ]; then view="$(view_read_open <<<"$repos")"; else view="$(view_read <<<"$repos")"; fi
agents="[]"
# --text, --line and --tokens are about the open lanes only
open_view="$(jq -c 'map(select(.section != "closed"))' <<<"$view")"

# tokens_write: each live node agent's step into Herdr's sidebar (pane tokens $lane, $node, $step). Its
# own function because --tokens may run beside a picture (--text --tokens), in the same read of view.json
tokens_write() {
    herdr_bin || return 0
    local a
    a="$(hx agent list 2>/dev/null)" && agents="$(jq -ce '[.result.agents[] | {name: (.name // ""), pane: (.pane_id // "")}]' <<<"$a" 2>/dev/null)" || agents="[]"
    jq -r --argjson agents "$agents" "$RETRY_TEXT_JQ"'
        ($agents | map({(.name): .pane}) | add // {}) as $pane
        | .[] | .lane as $lane | (.nodes | map("\(.node) \(.status)") | join(" > ")) as $chain
        | .nodes[] | select(.agent != "" and ($pane[.agent] // "") != "")
        | [$pane[.agent], $lane, .node, (if (.retries // 0) > 0 then "\(.status) \(retry_text(.retries; .max) | ltrimstr("retry "))" else .status end)] | @tsv' <<<"$open_view" |
        while IFS="$(printf '\t')" read -r pane lane node step; do
            hx pane report-metadata "$pane" --source herdr-graph --token "lane=$lane" --token "node=$node" --token "step=$step" >/dev/null 2>&1 || true
        done
}

case "$mode" in
json) printf '%s\n' "$view" ;;
tokens) tokens_write ;;
line)
    jq -r '
        (map(select(.section == "needs"))) as $n
        | (map(select(.section | IN("planning", "working", "reviewing", "merged", "paused"))) | length) as $w
        | (map(select(.section == "monitoring")) | length) as $mo
        | (map(select(.section == "done")) | length) as $d
        | (map(select(.section == "landable")) | length) as $m
        | if length == 0 then "graph: no lanes"
          else [ (if ($n | length) > 0 then "🔴 \($n | length) \($n[0].lane)" else empty end),
                 (if $mo > 0 then "◉ \($mo) monitoring" else empty end),
                 (if $w > 0 then "🟡 \($w)" else empty end), (if $m > 0 then "🔵 \($m)" else empty end),
                 (if $d > 0 then "🟢 \($d)" else empty end) ] | join("  ") end' <<<"$open_view" ;;
text)
    jq -r --argjson closed "$(jq -c 'map(select(.section == "closed") | .lane)' <<<"$view")" "$STYLE_JQ_PR$RETRY_TEXT_JQ"'
        def mark: if .status == "done" and .result == "changes" then "✗" elif .status == "done" then "✓"
                  elif .status == "running" then "⟳" elif .status == "failed" then "✗"
                  elif .status == "blocked" then "?" elif .status == "skipped" then "–" else "·" end;
        def chain: [.nodes[] | "\(.node)\(if (.mode // null) != null then " (\(.mode))" else "" end) \(mark)\(if .background == true then " (background)" else "" end)" + (retry_text(.retries; .max) | if . != "" then " " + . else "" end)] | join(" → ");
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
        # a monitor lane (view.json monitor): what it watches, its last check, its open findings (the
        # findings file), its until and the time left
        def left: if . >= 86400 then "\(. / 86400 | floor)d \((. % 86400) / 3600 | floor)h" elif . >= 3600 then "\(. / 3600 | floor)h \((. % 3600) / 60 | floor)m" else "\(. / 60 | floor)m" end;
        def monline: if .monitor == null then "" else .monitor as $m
            | "\n    watching: \($m.targets) · check \(($m.last_check // "none") | sub("^[0-9-]+T"; "") | sub(":[0-9]+Z$"; ""))"
              + " · \($m.findings_open) finding\(if $m.findings_open == 1 then "" else "s" end) · until \($m.until.text)"
              + (if $m.until.left_s != null then " (\($m.until.left_s | left) left)" else "" end)
              + (if $m.stopped then " · stopped by the user" else "" end)
              # a failed check (view.json monitor.check_failed): the item, as the panel card shows it
              + (if ($m.check_failed // null) == null then "" else $m.check_failed as $f
                  | "\n    \(if $f.tier == "needs" then "NEEDS YOU" else "NEXT" end): \($f.check) failed (\($f.fails) in a row)"
                    + (if $f.summary != "" then ": \($f.summary)" else "" end)
                    + (if $f.ref != "" then "\n    report: \($f.ref)" else "" end)
                    + "\n    fix: \($f.fix.text)" end) end;
        # under a lane that another one replaces: the new lane with its state, NEEDS YOU mark and pull requests, as
        # the panel (panel/src/model/rows.ts replacedLine). The new lane keeps its own row in its own section
        def replaced($all): . as $l | (.replaced_by // []) | map(. as $n | ([$all[] | select(.root == $l.root and .lane == $n)][0]) as $new
            | "\n    ↳ replaced by \($n)" + (if $new == null then "" else
                " · " + (if $new.section == "needs" then "\($new.base_section // "working") · NEEDS YOU" else $new.section end)
                + (($new.prs // []) | map(" · #\(.number)") | join("")) end)) | join("");
        def row($all): "  \(.lane)  \(.pattern)  \(chain)" + replaced($all) + monline + goalline
                 + (if (.model // "") != "" then "\n    model: \(.model)" else "" end)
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
                 + (.prs | map("\n    pr: #\(.number)\(if .conflict == true then "*" else "" end) \(prword)\(checkword) \(.url)") | join(""));
        (if length == 0 then "No lanes. Give the orchestrator an idea to start one." else . as $all |
        ([["needs", "NEEDS YOU"], ["monitoring", "MONITORING"], ["paused", "PAUSED"], ["planning", "PLANNING"], ["working", "WORKING"], ["reviewing", "REVIEWING"],
          ["landable", "LANDABLE"], ["merged", "MERGED"], ["done", "DONE"], ["not migrated", "NOT MIGRATED"]][] as [$k, $t]
         | [.[] | select(.section == $k)] | select(length > 0)
         | "\($t) (\(length))", (.[] | row($all)))
        end), (if ($closed | length) > 0 then "CLOSED (\($closed | length))", "  \($closed | join(", "))" else empty end)' <<<"$open_view"
    chat_rules_lines ;;
esac
# --tokens given with a picture: the sidebar write after it, from the view.json this call already read.
# The orchestrator ran status.sh twice per report for these two; one call now costs one tick and one read
if [ "$tokens" -eq 1 ] && [ "$mode" != tokens ]; then tokens_write; fi
