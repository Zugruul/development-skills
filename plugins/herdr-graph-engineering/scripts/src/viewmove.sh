#!/usr/bin/env bash
# src/viewmove.sh -- sourced by engine.sh, after src/view.sh and src/epics.sh; not run by itself. Bash 3.2.
# A tick writes the view at its end, up to a minute after a queued lane started: Herdr shows the new
# workspace while the panel still has the row under QUEUED. view_move writes that one row at once.

# view_move DIR ROOT LANE-FILE: the lane's row in the view files on disk (view.json, view-panel.json, view.d,
# the counts per epic) gets the state its file has now; the tick that calls it holds the tick lock. The
# row is this tick's own entry ($VIEW), so a lane that no written view has yet gets its first row. Only what
# the state decides is set: the tick's last view builds the whole entry. Any failure leaves the files as they were.
view_move() {
    local d="$1" r="$2" lj w n v
    lj="$(read_json "$3" 2>/dev/null)" && [ -s "$d/view.json" ] || return 0
    n="${3##*/}" n="${n%.yaml}"
    view_entry "$n" null
    w="$(mktemp -d)" && [ -n "$w" ] || return 0
    tick_tmp "$w/lines"; tick_tmp "$w/view.json"; tick_tmp "$w/view-panel.json"
    for v in view.json view-panel.json; do
        [ -s "$d/$v" ] || continue
        # the entry through files: a large one is past the argument limit
        jq -c --arg n "$n" --slurpfile j <(printf '%s' "$lj") --slurpfile e <(printf '%s' "$VE") "$STATE_JQ$DONE_JQ$START_TEXT_JQ$WHY_JQ"'
            $j[0] as $l | ([.[] | select(.lane == $n and .section != "closed")][0]) as $old
            | ($e[0] // $old) as $row
            | if $row == null then . else
                ($l.state // "working") as $st
                # under NEEDS YOU it stays there
                | (if $row.section == "needs" and $l.queue.claim == null then "needs" else $st end) as $sec
                | ($row + {section: $sec, base_section: $st, state: $st, state_since: ($l.state_since // ""), state_reason: ($l.state_reason // ""),
                    why: ($l | why_text($sec; "off") | .[0:400]), next_step: ($l | next_step_of($sec; "off"; ""; null)),
                    start: (if $st == "queued" then ($row.start // {after: ($l.queue.after // "user"), text: ($l.queue.after // "user" | start_text), brief: ($l.queue.brief // "")})
                        + {error: ($l.queue.error // "")} else null end)}) as $new
                | if $old != null then map(if .lane == $n and .section != "closed" then $new else . end)
                  else map(select(.section != "closed")) + [$new] + map(select(.section == "closed")) end
              end' "$d/$v" >"$w/$v" 2>/dev/null && [ -s "$w/$v" ] || { rm -rf "${w:?}"; return 0; }
    done
    view_put "$w/view.json" "$d/view.json"
    if view_d_on && jq -cr "$VIEW_D_JQ" "$w/view.json" >"$w/lines" 2>/dev/null; then view_d_write "$d" "$w/lines"; fi
    [ ! -s "$w/view-panel.json" ] || view_put "$w/view-panel.json" "$d/view-panel.json"
    rm -rf "${w:?}"
    epics_view_write "$d" "$r" ""
    return 0
}
