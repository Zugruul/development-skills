#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# jq programs are single-quoted on purpose: $names in them are jq variables.
# shellcheck disable=SC2016
# panel.sh -- the graph panel: a Herdr plugin pane next to the orchestrator.
#
# Usage (Herdr starts it as the plugin pane "panel"):
#   panel.sh                       the interactive panel
#   panel.sh --frame [--width N] [--interval S] [--selected I] [--seen JSON] [--feed] [--height H]
#                                  print one frame and exit (tests, a quick look); --seen is
#                                  each lane's section at the last look ({"lane":"working"});
#                                  --feed first runs stdin (SGR mouse bytes, keys) through the
#                                  same input loop as the live panel; --height draws a pane of
#                                  H rows as the live panel does (scrolled, the footer last);
#                                  --view opens that lane's detail view first (tests)
#   panel.sh --next-interval S     the interval after S in the cycle (tests)
#   panel.sh --buttons [--width N] [--interval S] [--rows R] [--active N]
#                                  the bottom line's button columns and row, with N filter
#                                  groups active (tests)
#   panel.sh --reset-view          what the live panel does once at start: clear a sidebar
#                                  filter an older version of the panel may have left (tests)
#
# Click first: the panel acts on mouse clicks and the mouse wheel. In the list its keys are
# Shift+F (the filter sheet, below), Shift+G, Enter and the arrows; an element is a lane's first line, one of its lines,
# a pull request, a file reference, the CLOSED header, "… n more". Up and Down move the
# selection one element at a time, scrolling so it stays visible; Left folds the selected
# element's lane (or shows the first closed lanes again), Right unfolds it (or shows them all).
# The selected element's rows start with › in the padding column (a prompt line's with ┃,
# so it never stands as a second arrow beside ▶). With nothing selected, Down selects the first
# element (the top of NEEDS YOU) and Up the last. Enter acts on the selected element as a click
# would (enter_selected). While the filter sheet is closed, every
# other keystroke is read and ignored (no key quits, presses or disarms anything). The
# wheel scrolls the lanes (or the sheet under the pointer) three lines a notch; below the
# last line there is room of 30% of the visible height. The
# one other input is panel-action.sh refresh, which sends the private sequence ESC [ 99 ~
# (no key sends it).
# Shift+G opens the goals tab of the lane the selected element belongs to ("click a lane
# first" without one).
# Layout: no title (Herdr's pane border shows "Graph"), one column of padding each side; the
# lanes from the first line, each starting with its chevron and its lines hanging under it,
# NEEDS YOU, PAUSED, PLANNING, WORKING, REVIEWING, LANDABLE, QUEUED, MERGED, any state the panel does
# not know, DONE, CLOSED (one list, src/filters.sh); a thin divider; the footer pinned to the
# pane's bottom, its last line ending with the [filters], [◷ 5s] and [↻] buttons. The size is read from the terminal on
# every draw, and a resize (SIGWINCH) redraws at once.
# [detail] opens the lane's detail view in this pane (src/detailview.sh): the graph, the
# goals, the report's summary and the lane's facts, with [close]; there + = - 0, the arrows,
# Enter, Shift+G, Esc and a drag act too. A click on a goal line opens it on the goals tab.
# A lane's first line ends with its buttons, right-aligned: [detail] (the selected lane only),
# [go to] (the selected lane only, while it has a live agent: focuses it),
# [answer] (a lane that asks something), [restore] (the selected closed lane only), [x] (a
# DONE or CLOSED lane). When they do not all fit, they drop from the left. A NEEDS YOU lane shows each
# recorded question as a title line ("? <title>", from lane.sh ask --title, else the first words of
# its text) with [x] at its right end, its first line under it: [x] runs lane.sh withdraw --id N
# --reason "dismissed by the user in the panel" in the background, at once (never an answer). [x], [restore],
# [clear all reviews] and [clear all] ask first: the first click turns the button into
# [confirm] (green for [restore], red for the others), a second click on it acts, any other
# click puts it back.
# CLOSED: the closed lanes of every repository the panel reads, newest first, folded, the
# first five and then "… n more" (a click shows them all). The CLOSED header ends with
# [clear all reviews] (only while a closed review lane exists; it drops first when the two
# do not fit) and [clear all]. [x] on a DONE lane asks the lane's orchestrator to clean it up
# (it confirms with the user again and removes the worktree, never the panel); on a CLOSED
# lane, [clear all reviews] for every closed review lane and [clear all] for every closed
# lane, it runs lane.sh clear, which moves the lane file from closed/ to closed/cleared/.
# [restore] runs lane.sh restore: the lane's record comes back with its last status (open or
# done); never a worktree or a branch. A review lane: pattern review or review-stack; with
# no pattern or a custom one (a review stack's --pattern-file), a look/pr-<n> branch.
# At the top of NEEDS YOU: the orchestrators' own entries (session.sh add --list needs), each
# "● <title>" (session.sh --title, else the first words of the text) with [x] (removes it at once:
# session.sh del), what the user must do, and one
# "▶" line per prompt. A click on a prompt line runs notify.sh prompt: it clears the
# orchestrator's input box and types the text there, without Enter. While the orchestrator
# works, the line says it waits; the live panel looks every PROMPT_POLL seconds (and on a
# refresh) and types it once the orchestrator is idle. A second click cancels.
# It only reads: the lane files, the session files and Herdr, through status.sh. Every write still goes
# through lane.sh and every answer through the orchestrator.
# Refresh: automatic every interval; the interval cycles 5s, 10s, 15s, 30s, 1m, 5m with the
# [◷ 5s] button; [↻] refreshes now. The starting interval comes from the plugin's
# config file ($HERDR_PLUGIN_CONFIG_DIR/config, a line `refresh=10s`), default 5s; the
# button changes it for this panel only and writes nothing.
# Mouse: the panel asks the terminal for SGR mouse reports (Herdr passes them to pane apps
# that ask). A click on a lane selects it; a click on its fold chevron (▾ unfolded, ▸ folded)
# also folds it to its first line or unfolds its chain, question, references, last line and
# pull requests. A click on a pull request opens it in
# the browser; on a file reference (any of its wrapped rows) opens it (open_ref); on a button
# presses it.
# Filters: [filters] or Shift+F opens a sheet above the footer, with chips for state, pull
# requests, lane type and repository, two-key chords while it is open, and a saved file
# (src/filters.sh). A filtered footer row counts the hidden lanes ([reset]), and a red row
# shows the hidden lanes that need the user. The README's "Filters" has the rules.
# Pull requests: each lane's, as the engine last read them (its own, and those it mentions),
# coloured by state; the live panel refreshes the cache in the background.
# Goal line (src/goalline.sh): an unfolded lane's first child line is its current phase goal, or
# an old one with its result when none is open; a folded lane shows it, on one row, only while it
# is the selected lane (the selection is on one of its lines). Its element id is fixed
# (L<lane>/goal), so a goal that comes or goes moves no other line's id; when it goes while
# selected, the lane's first line is selected.
# Colour: plain ANSI SGR (src/style.sh); none when NO_COLOR is set.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# the panel never calls gh (src/gh.sh refuses it on this path)
export HERDR_GRAPH_PANEL=1
# shellcheck source=src/style.sh
. "$HERE/src/style.sh"
# shellcheck source=src/goalline.sh
. "$HERE/src/goalline.sh"
# shellcheck source=src/detailview.sh
. "$HERE/src/detailview.sh"
# shellcheck source=src/filters.sh
. "$HERE/src/filters.sh"

PANEL_TITLE="herdr-graph-panel"
CYCLE="5 10 15 30 60 300"
STYLE="$(style_json)"

next_interval() { # seconds -> the next value in the cycle
    local first="" found=0 v
    for v in $CYCLE; do
        [ -n "$first" ] || first="$v"
        if [ "$found" -eq 1 ]; then
            printf '%s\n' "$v"
            return 0
        fi
        [ "$v" = "$1" ] && found=1
    done
    printf '%s\n' "$first"
}

label_of() { # seconds -> 5s, 1m, 5m
    if [ "$1" -ge 60 ] && [ $(($1 % 60)) -eq 0 ]; then printf '%sm' $(($1 / 60)); else printf '%ss' "$1"; fi
}

configured_interval() {
    local f="${HERDR_PLUGIN_CONFIG_DIR:-}/config" v
    v="$(sed -n 's/^refresh=\([0-9][0-9]*\)\([sm]\)\{0,1\}$/\1 \2/p' "$f" 2>/dev/null | tail -1)"
    case "$v" in
        *" m") printf '%s\n' $((${v%% *} * 60)) ;;
        "") printf '5\n' ;;
        *) printf '%s\n' "${v%% *}" ;;
    esac
}

VIEW="[]"
# What the orchestrators themselves need from the user (session.sh add --list needs):
# [{session, id, text, prompts, mark}], drawn at the top of NEEDS YOU. mark: {n, state} of
# the entry's prompt that waits or was typed (<session>.prompt.json), or null.
ORCH="[]"
orch_needs() {
    local f mark
    for f in "$(session_dir)"/*.yaml; do
        [ -f "$f" ] || continue
        mark="$(jq -c 'objects' "${f%.yaml}.prompt.json" 2>/dev/null)"
        read_json "$f" | jq -c --arg s "$(basename "$f" .yaml)" --argjson m "${mark:-null}" '(.needs // [])[] | . as $e
            | {session: $s, id, title: (.title // ""), text, prompts: (.prompts // []),
               mark: (if $m != null and $m.id == $e.id and $e.prompts[$m.n] == $m.text then $m else null end)}'
    done 2>/dev/null | jq -cs '.'
}
UPDATED="" VIEW_READ=0 GH_STALE=""
refresh_view() {
    local key=""
    [ "$VIEW_READ" -eq 0 ] || key="$(sel_key)"
    fetch_prs
    # a refresh reads view.json as it is (--cached): the panel never runs or requests a tick; the
    # loop (engine.sh loop) and the events keep view.json current. A render only draws what was read
    VIEW="$(bash "$HERE/status.sh" --json --cached 2>/dev/null)" || VIEW="[]"
    [ -n "$VIEW" ] || VIEW="[]"
    # the GitHub facts' stale line (ghfacts.sh status.json), or nothing; no gh call
    GH_STALE="$(bash "$HERE/ghfacts.sh" stale-line 2>/dev/null)" || GH_STALE=""
    ORCH="$(orch_needs)"
    [ -n "$ORCH" ] || ORCH="[]"
    UPDATED="$(date +%H:%M:%S)"
    VIEW_READ=1
    reselect "$key"
}

# Each lane's section when the user last looked (the last key or click), for "Since last look".
SEEN="{}"
# Only the lanes the list shows are recorded; a hidden lane keeps its old value, so it is
# listed once it shows again. With no old values yet, every lane is recorded.
# A second call with the same view, filters and SEEN gives the same SEEN, so it runs no jq.
SEEN_KEY=""
mark_seen() {
    [ "$FILTER|$PEEK|$VIEW|$SEEN" != "$SEEN_KEY" ] || return 0
    SEEN="$(list_jq -c --argjson seen "$SEEN" "$STYLE_JQ_PR$FILTER_JQ"'
        (if $seen == {} then . else ordered(1; $f; $peek) end | map({(.lane): .section}) | add // {}) as $now | $seen + $now')"
    SEEN_KEY="$FILTER|$PEEK|$VIEW|$SEEN"
}

# CLOSED shows its newest five unless ALLCLOSED (a click on "… n more").
ALLCLOSED=0

# jq over the view, with what the display list needs: ordered($all; $f; $peek) is the list
# that body, lane_at, lane_count and the selection share (src/filters.sh).
list_jq() { # jq options and program
    jq --argjson all "$ALLCLOSED" --argjson f "$FILTER" --argjson peek "$PEEK" "$@" <<<"$VIEW"
}

hidden_needs() { # -> how many lanes that need the user the filter hides
    list_jq "$STYLE_JQ_PR$FILTER_JQ"' [.[] | select(.section == "needs" and (matches($f) | not))] | length'
}

# A new filter view: saved, no button stays armed, the list starts at the top.
filters_change() { # the new view
    local key
    key="$(sel_key)"
    FILTER="$1" ARMED="" SCROLL=0
    filters_save
    reselect "$key"
}

reset_filters() {
    PEEK=0 NOTE="reset: every lane shows" # the sheet's hint; opening the sheet clears it
    filters_change "$FILTER_DEFAULT"
}

toggle_peek() { # show or hide the hidden lanes that need the user; the filters stay
    local key
    key="$(sel_key)"
    PEEK=$((1 - PEEK)) SCROLL=0
    reselect "$key"
}

# The selected lane by identity (its repository root and name): two repositories may use
# one lane name, and a filter or a refresh moves the lanes.
sel_key() { # -> the selected lane's id, or nothing
    [ "${sel:--1}" -ge 0 ] || return 0
    list_jq -r --argjson i "$sel" "$STYLE_JQ_PR$FILTER_JQ"' ordered($all; $f; $peek)[$i] // empty | eid'
}

# After the list changed: the same lane is selected again. When it is no longer shown,
# nothing is selected, and neither is the element of it the arrows were on.
reselect() { # the lane's id before the change
    # the group of hidden lanes ends when no hidden lane needs the user
    if [ "$PEEK" -eq 1 ] && [ "$(hidden_needs)" -eq 0 ]; then PEEK=0; fi
    [ -n "$1" ] || return 0
    sel="$(list_jq --arg k "$1" "$STYLE_JQ_PR$FILTER_JQ"' [ordered($all; $f; $peek)[] | eid] | index($k) // -1')"
    [ "$sel" -ge 0 ] && return 0
    case "$CURID" in "$1" | "$1"/*) CUR=-1 CURID="" ;; esac
}

# A review lane, for [clear all reviews]: the recorded pattern when it says (review,
# review-stack, or another pattern: not a review); with no pattern or a custom one, its
# branch, look/pr-<n> as the review patterns name it.
# shellcheck disable=SC2016
REVIEW_JQ='
    def isreview: if .pattern_name == "review" or .pattern_name == "review-stack" then true
        elif (.pattern_name // "") == "" or .pattern_name == "custom" then (.branch // "") | test("^look/pr-[0-9]+$")
        else false end;'

# The armed button, shown as [confirm]: "x|root|lane" for a lane's [x], "restore|root|lane"
# for its [restore], "all" for [clear all], "reviews" for [clear all reviews].
ARMED="" PREV=""

# Lanes whose fold differs from their default, by name: |lane|lane|. Open lanes start
# unfolded, closed lanes folded.
FOLDED="|"
toggle_fold() { # lane name
    [ -n "$1" ] || return 0
    case "$FOLDED" in
        *"|$1|"*) FOLDED="${FOLDED/|$1|/|}" ;;
        *) FOLDED="$FOLDED$1|" ;;
    esac
}

# The columns of the footer's three buttons, which end the bottom line one column short of
# the right edge. Their symbols are one column wide everywhere (no emoji), so the columns
# come from the labels' lengths: "[filters] [◷ 5s] [↻]". Clicks use the drawn row map
# (see bottom); these are for --buttons.
BTN_IV_FROM=0 BTN_IV_TO=0 BTN_RF_FROM=0 BTN_RF_TO=0 BTN_ROW=0 BTN_FL_FROM=0 BTN_FL_TO=0
buttons() { # width, interval, row, active filter groups
    local label fl="[filters]"
    label="$(label_of "$2")"
    [ "${4:-0}" -eq 0 ] || fl="[filters $4]"
    BTN_IV_FROM=$(($1 - ${#label} - 8))
    [ "$BTN_IV_FROM" -ge 1 ] || BTN_IV_FROM=1
    BTN_IV_TO=$((BTN_IV_FROM + ${#label} + 3))
    BTN_RF_FROM=$((BTN_IV_TO + 2))
    BTN_RF_TO=$((BTN_RF_FROM + 2))
    BTN_FL_FROM=$((BTN_IV_FROM - 1 - ${#fl}))
    BTN_FL_TO=$((BTN_IV_FROM - 2))
    BTN_ROW="$3"
}

# The lanes, one "kind|element|width|line" per line. element names the selectable element a
# line starts (L<R>@<lane> on a lane's first line, L<R>@<lane>/<n> on the first row of its
# n-th line, R its repository root as a URI component; c, m), empty on a further row of the
# same element and on lines of no element; it names the element by repository and lane, so a
# selection survives a refresh that moves lanes. kind is the lane's display index, with an h
# on the lane's first line (the one with the fold chevron), u<URL> on a pull request's line,
# f<ref> on every row of a file reference; c on the CLOSED header, m on its "… n more" line;
# or -1 for lines of no lane (other section headers, blanks, hints). An h or c line with
# buttons adds @id=from-to;id=from-to, each button's columns as drawn. width is the line's
# length without the style codes. One column of padding on each side; a lane's lines
# hang under it on ├ and └, and long text wraps inside that, under its own start.
# shellcheck disable=SC2016
body() { # selected index, width
    jq -r --argjson sel "$1" --argjson w "$2" --argjson c "$STYLE" --arg folded "$FOLDED" --argjson seen "$SEEN" \
        --arg curid "$CURID" --arg armed "$ARMED" --argjson all "$ALLCLOSED" --argjson orch "$ORCH" --argjson f "$FILTER" --argjson peek "$PEEK" \
        "$STYLE_JQ_MARK$STYLE_JQ_PR$STYLE_JQ_PRCOLOUR$FILTER_JQ$REVIEW_JQ$RETRY_TEXT_JQ$TITLE_JQ"'
        def plain: gsub("\u001b\\[[0-9;]*[A-Za-z]"; "");
        def chain: [.nodes[] | "\(.node) \(markcolour)\(mark)"
                     + (retry_text(.retries; .max) | if . != "" then " " + ltrimstr("retry ") else "" end) + $c.fg]
                   | join(" \($c.grey)→\($c.fg) ");
        def isfolded: .lane as $n | ($folded | contains("|\($n)|")) != (.section == "closed");
        # a button: {id, key (armed as [confirm]; "" never), label, green} -> + {t: styled, n: columns}
        def button: . + (if .key != "" and $armed == .key
                           then {t: "\(if .green then $c.green else $c.red end)[confirm]\($c.fg)", n: 9}
                           else {t: "\($c.grey)\(.label)\($c.fg)", n: (.label | length)} end);
        # styled text (one column of padding before it), then the buttons, one space apart,
        # ending one column short of the right edge; those that do not fit drop from the left (all of them in a pane too narrow for even one).
        # -> {l: the line, m: "id=from-to;..." with the columns of each button}
        def withbuttons($bl): (plain | length) as $n
            | ($bl | map(button)
               | until(length == 0 or ((map(.n) | add) + length + $n) <= $w - 2; .[1:])) as $b
            | if ($b | length) == 0 then {l: ., m: ""} else
                (($b | map(.n) | add) + ($b | length) - 1) as $bn
                | ([1, $w - 2 - $n - $bn] | max) as $pad
                | {l: "\(.)\(" " * $pad)\($b | map(.t) | join(" "))",
                   m: (reduce $b[] as $x ({at: (2 + $n + $pad), m: []};
                         .m += ["\($x.id)=\(.at)-\(.at + $x.n - 1)"] | .at += $x.n + 1) | .m | join(";"))} end;
        def withmap($k): if .m == "" then "\($k)|\(.l)" else "\($k)@\(.m)|\(.l)" end;
        # text cut to $n columns, ending with … when cut
        def fitw($n): if length <= $n then . elif $n < 2 then .[:([$n, 0] | max)] else .[:$n - 1] + "…" end;
        # the open questions for the user that a NEEDS YOU lane shows with a title and [x] (not the close
        # question or the advice; an old view.json without their text keeps the one question line)
        def asked: (.questions // [])[] | select(((.kind // "") | IN("close", "advice") | not) and (.text // "") != "");
        # the title line of a question under its lane: 5 columns of tree before it, [x] ending one column short
        # of the right edge; its click map: x=from-to
        def qtitle($t): ("? \($t)" | fitw($w - 10)) as $s | ([1, $w - 9 - ($s | length)] | max) as $pad
            | {k: "w\(.id)@x=\(5 + ($s | length) + $pad + 1)-\(5 + ($s | length) + $pad + 3)",
               l: ["\($c.red)\($s)\($c.fg)\(" " * $pad)\($c.red)[x]\($c.fg)"]};
        def hasx: .finished == true or .section == "done" or .section == "closed";
        # plain text -> lines of at most $n columns, broken at spaces, long words cut
        def wrap($n): if $n < 8 or length <= $n then [.] else
            reduce (split(" ")[] | if length > $n then ([range(0; length; $n) as $i | .[$i:$i + $n]] | .[]) else . end) as $x
              ([]; if length > 0 and ((.[-1] + " " + $x) | length) <= $n then .[-1] += " " + $x else . + [$x] end) end;
        '"$GOAL_LINE_JQ"'
        # one child line of a lane: {k: kind suffix, l: [styled lines]}
        def styled($s; $n): wrap($n) | map("\($s)\(.)\($c.fg)");
        # in filter by PR, the lines of unticked states are hidden, except in the peek group
        def prs:
            (.prs // []) as $all_prs
            | (if $f.pr == "state" and .group != "peek" then [$all_prs[] | select(pr_shown($f))] else $all_prs end) as $p
            | (($all_prs | length) - ($p | length)) as $gone
            | ([$p[] | "● #\(.number) \(prword)" | length] | max // 0) as $hw
            | ($p[] | "● #\(.number) \(prword)" as $h
               | {k: "u\(.url)", l: ["\(prcolour)\($h)\($c.fg)\(" " * ($hw - ($h | length) + 2))\($c.grey)\(.url)\($c.fg)"]}),
              (if $gone > 0 then {k: "", l: ["\($c.grey)+\($gone) PR\(if $gone > 1 then "s" else "" end) hidden by the filter\($c.fg)"]} else empty end);
        def lane($i):
            ($w - 8) as $n | eid as $name
            | (if isfolded then "▸" else "▾" end) as $icon
            | "\($icon) \($c.bold)\(.lane)\($c.unbold)  \($c.grey)\(.pattern)\($c.fg)" as $head
            | [ (if $i == $sel then {id: "detail", key: "", label: "[detail]"} else empty end),
                (if $i == $sel and any(.nodes[]; .agent != "" and .live != "")
                 then {id: "goto", key: "", label: "[go to]"} else empty end),
                (if .question != "" then {id: "answer", key: "", label: "[answer]"} else empty end),
                (if .section == "closed" and $i == $sel
                 then {id: "restore", key: "restore|\(.root)|\(.lane)", label: "[restore]", green: true} else empty end),
                (if hasx then {id: "x", key: "x|\(.root)|\(.lane)", label: "[x]"} else empty end) ] as $bl
            | (if $i == $sel then
                 ("\($head)\($c.selmark)" | withbuttons($bl)) | .l |= "\($c.selbg) \(.)\($c.eol)\($c.reset)" | withmap("\($name)\u001f\($i)h")
               else ($head | withbuttons($bl)) | .l |= " \(.)" | withmap("\($name)\u001f\($i)h") end),
              # a done criterion left open shows even while the lane is folded
              ( ([(.open_criteria // [])[] | {k: "", l: ("open: \(.)" | styled($c.grey; $n))}]) as $open
              # a folded lane shows its goal only while it is the selected one
              | (if .goal == null or (isfolded and (($curid == $name or ($curid | startswith("\($name)/"))) | not)) then []
                 else [{k: "g", goal: true, l: goalline(if isfolded then 1 else 2 end; $n)}] end) as $goal
              # a queued lane says what it waits for, folded or not
              | (if (.start // null) == null then [] else [{k: "", l: ("queued: \(.start.text)" + (if (.start.error // "") != "" then "; its start failed: \(.start.error)" else "" end) | styled($c.grey; $n))}] end) as $start
              | $start + $goal + (if isfolded then $open else
                 [ {k: "", l: [chain]},
                   (if (.queue // "") != "" then {k: "", l: (.queue | styled($c.grey; $n))} else empty end),
                   (if (.waiting_merge // "") != "" then {k: "", l: ("waiting to merge: \(.waiting_merge)" | styled($c.grey; $n))} else empty end),
                   (if (.next // "") != "" then {k: "", l: ("next: \(.next)" | styled($c.grey; $n))} else empty end),
                   (if .section == "needs" and ([asked] | length) > 0 then
                      (asked | short_title(.title; .text) as $t | ((.text // "" | tostring | split("\n")[0]) // "") as $first
                       | qtitle($t), (if $first != "" and $first != $t then {k: "", l: ($first | styled($c.red; $n))} else empty end))
                    elif .question != "" then {k: "", l: ("? \(.question)" | styled($c.red; $n))} else empty end),
                   (.attention // [] | .[] | {k: "", l: ("! \(.)" | styled($c.red; $n))}),
                   (.nodes[] | select((.progress // "") != "") | {k: "", l: ("\(.node): \(.progress)" | styled($c.grey; $n))}),
                   (.nodes[] | select(.ref != "" and (.ref | test("/"))) | {k: "f\(.ref)", l: ("\(.node): \(.ref)" | styled($c.grey; $n))}),
                   ($open[]),
                   (if (.last // "") != "" then {k: "", l: ("last: \(.last)" | styled($c.grey; $n))} else empty end),
                   prs ]
                 end)
                 | . as $rows | length as $m | to_entries[] | .key as $j | .value as $v
                 # the goal line has a fixed id and is not counted in the others'"'"'
                 | ($j - ([$rows[:$j][] | select(.goal)] | length)) as $num
                 | (if $j == $m - 1 then ["└ ", "  "] else ["├ ", "│ "] end) as $tw
                 | $v.l | to_entries[]
                 | "\(if .key == 0 then "\($name)/\(if $v.goal then "goal" else $num end)\u001f" else "" end)\($i)\($v.k)| \($c.grey)  \(if .key == 0 then $tw[0] else $tw[1] end)\($c.fg)\(.value)");
        def needhead($n): "-1| \($c.head.needs)NEEDS YOU (\($n))\($c.reset)";
        # an orchestrator entry: its title and [x] (removes it at once), what to do, one clickable line per prompt
        def orchentry:
            "\(.session):\(.id)" as $k | short_title(.title; .text) as $t
            | (if .session != "graph" then "\(.session): " else "" end) as $sn
            | (.text | gsub("[\u0000-\u001f]+"; " ")) as $detail
            | ("● \($t)" | fitw($w - 6)) as $head
            | ("\($c.red)●\($c.fg) \($c.bold)\($head[2:])\($c.unbold)"
               | withbuttons([{id: "x", key: "", label: "[x]"}])
               | .l |= " \(.)" | withmap("o\($k)\u001fo\($k)")),
              (if $sn == "" and $detail == $t then empty else "\($sn)\($detail)" | wrap($w - 4)[] | "-1|   \(.)" end),
              (.mark as $m | .prompts | to_entries[] | .key as $n
               | (.value | wrap($w - 6) | to_entries[]
                  | "\(if .key == 0 then "p\($k):\($n)\u001f" else "" end)p\($k):\($n)|   \(if .key == 0 then "▶ " else "  " end)\(.value)"),
                 (select($m != null and $m.n == $n)
                  | if $m.state == "waiting" then "waiting: the orchestrator is busy" else "inserted: press Enter in the orchestrator" end
                  | wrap($w - 6)[] | "p\($k):\($n)|     \($c.grey)\(.)\($c.fg)"));
        length as $total
        | ([.[] | select(.section == "closed")] | length) as $nclosed
        | ([.[] | select(.section == "closed" and matches($f))] | length) as $vclosed
        | ([.[] | select(.section == "closed" and isreview)] | length) as $nreviews
        | ordered($all; $f; $peek) as $l
        | ([$l[] | select(.group == "peek")] | length) as $npeek
        | ([$l[] | select(.group == "needs")] | length) as $nneeds
        | ($orch | length) as $norch
        # the hidden lanes that need the user, then the orchestrator entries, then the rest
        | ( if $npeek == 0 then empty else "-1| \($c.head.needs)‼ HIDDEN, NEED YOU (\($npeek))\($c.reset)",
              (range(0; $npeek) as $i | $l[$i] | lane($i)) end ),
          ( if $norch == 0 then empty else
              (if $npeek > 0 then "-1|" else empty end),
              needhead($nneeds + $norch), ($orch[] | orchentry),
              (if ($l | length) > $npeek and $nneeds == 0 then "-1|" else empty end) end ),
          ( range($npeek; $l | length) as $i | $l[$i] as $x
            | (if $i == $npeek or $l[$i - 1].group != $x.group then
                 (if $x.group == "needs" and $norch > 0 then empty
                  else
                    (if $i > $npeek or ($npeek > 0 and $norch == 0) then "-1|" else empty end),
                    (if $x.group == "closed" then
                       # no bulk button while the filter hides a closed lane: it would clear it too;
                       # [clear all reviews] only while a closed review lane exists
                       "\($c.head.closed)CLOSED (\($vclosed)\(if $vclosed < $nclosed then " of \($nclosed)" else "" end))\($c.reset)"
                       | withbuttons(if $vclosed < $nclosed then [] else
                           [ (if $nreviews > 0 then {id: "reviews", key: "reviews", label: "[clear all reviews]"} else empty end),
                             {id: "all", key: "all", label: "[clear all]"} ] end)
                       | .l |= " \(.)" | withmap("c\u001fc")
                     else
                       "-1| \($c.head[$x.group] // $c.head.other)\($x.group | title_of) (\([$l[] | select(.group == $x.group)] | length))\($c.reset)"
                     end)
                  end)
               else empty end),
              ($x | lane($i)) ),
          ( if ($l | length) == $npeek and $total > 0 then
              (if $npeek > 0 or $norch > 0 then "-1|" else empty end),
              "-1| No lanes match.", "-1@reset=2-16| \($c.grey)[reset filters]\($c.fg)"
            elif $total == 0 and $norch == 0 then
              "-1| No lanes yet.", "-1| \($c.grey)Give the orchestrator an idea.\($c.fg)"
            else empty end ),
          ( ($vclosed - ([$l[] | select(.group == "closed")] | length)) as $more
            | if $more > 0 then "m\u001fm|   \($c.grey)… \($more) more\($c.fg)" else empty end ),
          ( if ($seen | length) == 0 then empty else
              [$l[] | select($seen[.lane] != .section) | "\(.lane) → \(.section | if . == "needs" then "needs you" else title_of | ascii_downcase end)"]
              | if length == 0 then empty
                else "-1|", ("Since last look: \(join(", "))" | wrap($w - 2) | .[] | "-1| \($c.grey)\(.)\($c.fg)") end
            end )
        | capture("^((?<e>[^\u001f|]*)\u001f)?(?<k>[^|]*)\\|(?<l>.*)$"; "s") | "\(.k)|\(.e // "")|\(.l | plain | length)|\(.l)"' <<<"$VIEW"
}

# The shortcut that toggles this panel, as install-keys.sh reads it from Herdr's config;
# nothing when none is bound (or the config cannot be read). Read once, when the panel starts.
KEY_HINT=""
key_hint() {
    local k
    k="$(bash "$HERE/install-keys.sh" --check 2>/dev/null)"
    case "$k" in "KEYS OK "* | "KEYS UNLABELED "*) ;; *) return 0 ;; esac
    k="${k#KEYS * }" k="${k%% -> *}"
    [ "$k" != "prefix+alt+g" ] || k="PREFIX Alt+G"
    KEY_HINT="$k: toggle panel"
}

# The bottom block, one "entry|line" per screen row, each cut to the pane: a thin grey
# divider, the message, the filtered count with [reset], the red line of the hidden lanes
# that need the user, and the grey footer ("updated HH:MM:SS · every 5s", then the panel's
# shortcut when Herdr's config binds one, see key_hint) wrapped at its " · " parts, its last line ending with the buttons (on a line of their own when they do
# not fit). entry is F, or F@id=from-to;... with the columns of what a click presses.
# shellcheck disable=SC2016
bottom() { # width, interval
    list_jq -r --argjson w "$1" --argjson c "$STYLE" --argjson open "$SHEET" --arg msg "${MSG:-}" \
        --arg key "$KEY_HINT" --arg upd "updated $UPDATED" --arg every "every $(label_of "$2")" --arg iv "$(label_of "$2")" \
        --arg ghstale "${GH_STALE:-}" \
        "$STYLE_JQ_PR$FILTER_JQ$ROW_JQ"'
        ($w - 2) as $max
        | def out: row_out("F"; $w);
          def right($left; $btn): [seg(" "; ""; ""), $left, seg(" " * ([1, $max - ($left.t | length) - ($btn.t | length)] | max); ""; ""), $btn];
        length as $total
        | ([.[] | select(matches($f) | not)] | length) as $hidden
        | ([.[] | select(.section == "needs" and (matches($f) | not))] | length) as $needs
        | ($f | active_groups) as $n
        | ([seg(" "; ""; ""), seg("─" * $max; $c.grey; "")] | out),
          (if $ghstale == "" then empty else $ghstale | wrap($max)[] | [seg(" "; ""; ""), seg(.; $c.yellow; "")] | out end),
          (if $msg == "" then empty else $msg | wrap($max)[] | [seg(" "; ""; ""), seg(.; ""; "")] | out end),
          (if $n == 0 then empty else
             "filtered: \($hidden) of \($total) lanes hidden" as $long
             | "\($hidden)/\($total) hidden" as $brief
             | (if $f.pr == "any" then "" else " · \($f.pr | view_name)" end) as $tail
             | def fits: length + 8 <= $max;
               first((($long + $tail, $brief + $tail) | select(fits)), null) as $both
             | (right(seg($both // (if $long | fits then $long else $brief end); $c.yellow; "");
                      seg("[reset]"; $c.grey; "reset")) | out),
               (if $tail != "" and $both == null then [seg(" "; ""; ""), seg("PRs: \($f.pr | view_name)"; $c.yellow; "")] | out else empty end),
               (if $needs == 0 then empty else
                  (if $peek == 1 then "[hide]" else "[show]" end) as $b
                  | "‼ \($needs) hidden lane\(if $needs > 1 then "s need" else " needs" end) you" as $r
                  | (if ($r | length) + ($b | length) + 1 > $max then "‼ \($needs) need you" else $r end) as $r
                  | right(seg($r; $c.bold + $c.red; "peek"); seg($b; $c.bold + $c.red; "peek"))
                  # the whole row presses it
                  | map(.id = "peek") | out
                end)
           end),
          (if $f.pr != "any" and (any(.[]; (.prs // []) | length > 0) | not)
           then NO_PR_DATA | wrap($max)[] | [seg(" "; ""; ""), seg(.; $c.yellow; "")] | out else empty end),
          ( (if $n > 0 then "[filters \($n)]" else "[filters]" end) as $fl
            | [seg($fl; (if $open == 1 then $c.bold elif $n > 0 then $c.yellow else $c.grey end); "filters"), seg(" "; ""; ""),
               seg("[◷ \($iv)]"; $c.grey; "interval"), seg(" "; ""; ""), seg("[↻]"; $c.grey; "refresh")] as $btns
            | ($btns | map(.t | length) | add) as $bn
            | reduce ($upd, $every, ($key | select(. != ""))) as $p ([];
                if length > 0 and ((.[-1] + " · " + $p) | length) <= $max then .[-1] += " · " + $p else . + [$p] end)
            | (if (.[-1] | length) + 3 + $bn > $max then . + [""] else . end)
            | . as $lines | to_entries[]
            | [seg(" "; ""; ""), seg(.value; $c.grey; "")]
              + (if .key == ($lines | length) - 1
                 then [seg(" " * ([0, $max - (.value | length) - $bn] | max); ""; "")] + $btns else [] end)
            | out )'
}

lane_count() { list_jq "$STYLE_JQ_PR$FILTER_JQ"' ordered($all; $f; $peek) | length'; }

# lane_count into LANE_COUNT, with no jq while the view and the list's filters stay the same
# (no subshell: the next call reuses it).
LANE_COUNT=0 LANE_COUNT_KEY=""
lane_count_cached() {
    [ "$ALLCLOSED|$FILTER|$PEEK|$VIEW" != "$LANE_COUNT_KEY" ] || return 0
    LANE_COUNT="$(lane_count)"
    LANE_COUNT_KEY="$ALLCLOSED|$FILTER|$PEEK|$VIEW"
}

# The lane at a display index, in the same order as body().
lane_at() { # index -> one line of JSON
    [ "$1" -ge 0 ] || return 0 # jq would take -1 as the last lane
    list_jq -c --argjson i "$1" "$STYLE_JQ_PR$FILTER_JQ"' ordered($all; $f; $peek)[$i] // empty'
}

# layout fills TOP (the lane lines), TOPKIND and TOPWIDTH (each line's kind and width,
# see body) and BOTTOM (the divider and the footer).
# PANE_H: the pane's rows (0: no limit); a pane lower than the footer keeps its last rows.
# body and bottom run again only when what they read changed (BODY_KEY, BOTTOM_KEY): a wheel
# notch, or a redraw with nothing new, reuses the last lines and runs no jq.
TOP=() TOPKIND=() TOPEL=() TOPWIDTH=() BOTTOM=() BOTTOMMAP=() PANE_H=0
BODY_KEY="" BOTTOM_KEY="" BOTTOM_ALL=() BOTTOMMAP_ALL=()
layout() { # width, interval, selected
    local l rest key
    key="$3|$1|$STYLE|$FOLDED|$SEEN|$CURID|$ARMED|$ALLCLOSED|$ORCH|$FILTER|$PEEK|$VIEW"
    if [ "$key" != "$BODY_KEY" ]; then
        TOP=() TOPKIND=() TOPEL=() TOPWIDTH=()
        while IFS= read -r l; do
            TOPKIND+=("${l%%|*}")
            rest="${l#*|}"
            TOPEL+=("${rest%%|*}")
            rest="${rest#*|}"
            TOPWIDTH+=("${rest%%|*}")
            TOP+=("${rest#*|}")
        done < <(body "$3" "$1")
        BODY_KEY="$key"
    fi
    key="$1|$2|$STYLE|$SHEET|${MSG:-}|$KEY_HINT|$UPDATED|${GH_STALE:-}|$ALLCLOSED|$FILTER|$PEEK|$VIEW"
    if [ "$key" != "$BOTTOM_KEY" ]; then
        BOTTOM_ALL=() BOTTOMMAP_ALL=()
        while IFS= read -r l; do
            BOTTOMMAP_ALL+=("${l%%|*}")
            BOTTOM_ALL+=("${l#*|}")
        done < <(bottom "$1" "$2")
        BOTTOM_KEY="$key"
    fi
    BOTTOM=(${BOTTOM_ALL[@]+"${BOTTOM_ALL[@]}"}) BOTTOMMAP=(${BOTTOMMAP_ALL[@]+"${BOTTOMMAP_ALL[@]}"})
    if [ "$PANE_H" -gt 0 ] && [ "${#BOTTOM[@]}" -gt "$PANE_H" ]; then
        l=$((${#BOTTOM[@]} - PANE_H))
        BOTTOM=("${BOTTOM[@]:$l}") BOTTOMMAP=("${BOTTOMMAP[@]:$l}")
    fi
    sheet_layout "$1" "${#BOTTOM[@]}"
}

list_room() { # the pane's rows -> LIST_ROOM, the rows above the sheet and the footer
    LIST_ROOM=$(($1 - ${#SHEET_ROWS[@]} - ${#BOTTOM[@]}))
    [ "$LIST_ROOM" -ge 0 ] || LIST_ROOM=0
}

rows_of() { # line index, width (0: one row per line) -> ROWS, the rows the line takes (no subshell:
    # it runs for every line of every draw)
    if [ "$2" -gt 0 ] && [ "${TOPWIDTH[$1]}" -gt "$2" ]; then ROWS=$(((TOPWIDTH[$1] + $2 - 1) / $2)); else ROWS=1; fi
}

# place decides how many TOP lines, from line SCROLL on, fit in the rows above the bottom
# block and maps each of their rows to its line's kind (ROWMAP; the h only on a lane line's
# first row) and its line (ROWLINE); screen_map adds the rows below. With a width, a line takes as many rows as it wraps
# into, as on the live pane; with width 0, one row per line (the text of --frame).
ROWMAP=() ROWLINE=() SHOWN=0
place() { # width (0: one row per line), rows available (-1: all)
    local i="$SCROLL" n rows r more k idx
    ROWMAP=() ROWLINE=() SHOWN=0
    n=${#TOP[@]}
    while [ "$i" -lt "$n" ]; do
        rows_of "$i" "$1"; rows="$ROWS"
        [ "$2" -lt 0 ] || [ $((${#ROWMAP[@]} + rows)) -le "$2" ] || break
        ROWMAP+=("${TOPKIND[$i]}") ROWLINE+=("$i")
        r=1
        # the further rows of a lane's first line are no longer its chevron or its buttons
        k="${TOPKIND[$i]}" idx="${TOPKIND[$i]%%[!0-9-]*}"
        case "${k#"$idx"}" in h*) more="$idx" ;; o*) more="${k%%@*}" ;; *) more="$k" ;; esac
        while [ "$r" -lt "$rows" ]; do ROWMAP+=("$more") ROWLINE+=("$i"); r=$((r + 1)); done
        i=$((i + 1))
    done
    SHOWN=$((i - SCROLL))
}

# The click map of every screen row: the list's rows (place), blank rows up to the list's
# room, then the sheet's entries and the footer's.
screen_map() { # the list's rows (-1: as many as it has)
    local r
    while [ "${#ROWMAP[@]}" -lt "$1" ]; do ROWMAP+=("-1") ROWLINE+=("-1"); done
    for ((r = 0; r < ${#SHEET_ROWS[@]}; r++)); do ROWMAP+=("${SHEET_MAPS[$r]}") ROWLINE+=("-1"); done
    for ((r = 0; r < ${#BOTTOM[@]}; r++)); do ROWMAP+=("${BOTTOMMAP[$r]}") ROWLINE+=("-1"); done
}

# The selection the arrows move: the element a click selected (CURID, see body), at line CUR
# of TOP (-1: none). FOLLOW asks the next view to scroll it into sight (an arrow or a
# click moved it; the wheel alone does not). SCROLL is the first TOP line drawn.
CUR=-1 CURID="" FOLLOW=0 SCROLL=0

el_end() { # line of an element's start -> EL_END, its last line (its further rows follow it; no subshell)
    local e="$1"
    while [ $((e + 1)) -lt "${#TOP[@]}" ] && [ -z "${TOPEL[$((e + 1))]}" ] && [ "${TOPKIND[$((e + 1))]}" != -1 ]; do e=$((e + 1)); done
    EL_END="$e"
}

el_start() { # line -> the line its element starts on, or -1 when the line is in no element
    local i="$1"
    [ "${TOPKIND[$i]:--1}" != -1 ] || { echo -1; return 0; }
    while [ "$i" -gt 0 ] && [ -z "${TOPEL[$i]}" ]; do i=$((i - 1)); done
    if [ -n "${TOPEL[$i]}" ]; then echo "$i"; else echo -1; fi
}

select_line() { # line of an element's start: select it, and its lane when it has one
    local idx
    CUR="$1" CURID="${TOPEL[$1]}" FOLLOW=1
    idx="${TOPKIND[$1]%%[!0-9-]*}"
    [ -z "$idx" ] || [ "$idx" -lt 0 ] || sel="$idx"
}

# After a new layout: find the selected element again by its id; when it is gone (folded
# away, cleared), the nearest element at or above where it was.
find_cursor() {
    local i n="${#TOP[@]}"
    [ "$CUR" -ge 0 ] || return 0
    for ((i = 0; i < n; i++)); do
        if [ "${TOPEL[$i]}" = "$CURID" ]; then CUR="$i"; return 0; fi
    done
    # a goal line that is gone: the lane's first line, above it
    case "$CURID" in
        L*/goal)
            for ((i = 0; i < n; i++)); do
                if [ "${TOPEL[$i]}" = "${CURID%/goal}" ]; then CUR="$i" CURID="${TOPEL[$i]}"; return 0; fi
            done ;;
    esac
    [ "$CUR" -lt "$n" ] || CUR=$((n - 1))
    while [ "$CUR" -ge 0 ] && [ -z "${TOPEL[$CUR]:-}" ]; do CUR=$((CUR - 1)); done
    if [ "$CUR" -ge 0 ]; then CURID="${TOPEL[$CUR]}"; else CURID=""; fi
}

# SCROLL for a pane of `room` rows: the selection in sight when FOLLOW, and no further down
# than the last line with room of 30% of the visible height below it.
scroll_view() { # width, room
    local end s rows total pad
    find_cursor
    if [ "$FOLLOW" -eq 1 ] && [ "$CUR" -ge 0 ]; then
        if [ "$CUR" -lt "$SCROLL" ]; then
            # with the header or blank lines right above it
            SCROLL="$CUR"
            while [ "$SCROLL" -gt 0 ] && [ "${TOPKIND[$((SCROLL - 1))]}" = -1 ]; do SCROLL=$((SCROLL - 1)); done
        fi
        el_end "$CUR"; end="$EL_END" total=0 s="$end"
        while [ "$s" -ge "$SCROLL" ]; do rows_of "$s" "$1"; total=$((total + ROWS)); s=$((s - 1)); done
        while [ "$total" -gt "$2" ] && [ "$SCROLL" -lt "$CUR" ]; do
            rows_of "$SCROLL" "$1"; total=$((total - ROWS)) SCROLL=$((SCROLL + 1))
        done
    fi
    FOLLOW=0
    pad=$(($2 * 30 / 100)) total="$pad" s="${#TOP[@]}"
    while [ "$s" -gt 0 ]; do
        rows_of $((s - 1)) "$1"; rows="$ROWS"
        [ $((total + rows)) -le "$2" ] || break
        total=$((total + rows)) s=$((s - 1))
    done
    [ "$SCROLL" -le "$s" ] || SCROLL="$s"
    [ "$SCROLL" -ge 0 ] || SCROLL=0
}

line_out() { # line index -> the line as drawn: the selected element's rows start with ›, except
    # a lane's first line, which shows its selection already (◂ and the background); a prompt
    # line's start with ┃, which is no second arrow beside its ▶
    local l="${TOP[$1]}" mark="›"
    [ "$CUR" -lt 0 ] || case "${TOPKIND[$CUR]}" in p*) mark="┃" ;; esac
    if [ "$CUR" -ge 0 ] && ! [[ "${TOPEL[$CUR]}" =~ ^L[^/]*$ ]] && [ "$1" -ge "$CUR" ] && el_end "$CUR" && [ "$1" -le "$EL_END" ]; then l="${l/ /$mark}"; fi
    printf '%s' "$l"
}

# remap: the row map of the next draw, with nothing printed. A wheel burst skips its draws; a click
# read in the same burst must hit the rows the notches scrolled to. The layout is reused (no jq).
remap() { # width, height (0: every line, unscrolled)
    local h="$2"
    if [ "$V_OPEN" -eq 1 ]; then
        [ "$h" -gt 0 ] || h=24
        view_build "$1" "$h"
        return 0
    fi
    PANE_H="$h"
    layout "$1" "$interval" "$sel"
    if [ "$h" -eq 0 ]; then
        SCROLL=0
        find_cursor
        place 0 -1
        screen_map -1
    else
        list_room "$h"
        scroll_view "$1" "$LIST_ROOM"
        place "$1" "$LIST_ROOM"
        screen_map "$LIST_ROOM"
    fi
}

frame() { # width, interval, selected, height (0: every line, unscrolled): one frame as text, the footer on its last lines
    local h="${4:-0}" r room
    PANE_H="$h"
    if [ "$V_OPEN" -eq 1 ]; then
        [ "$h" -gt 0 ] || h=24
        view_frame "$1" "$h"
        return 0
    fi
    layout "$1" "$2" "$3"
    if [ "$h" -eq 0 ]; then
        SCROLL=0
        find_cursor
        place 0 -1
        screen_map -1
        room="${#TOP[@]}"
    else
        list_room "$h"; room="$LIST_ROOM"
        scroll_view "$1" "$room"
        place "$1" "$room"
        screen_map "$room"
    fi
    for ((r = 0; r < SHOWN; r++)); do line_out $((SCROLL + r)); printf '\n'; done
    # a short pane: blank rows down to the bottom block, as the live pane leaves them
    r="$SHOWN"
    if [ "$h" -gt 0 ]; then
        local used=0 i
        for ((i = 0; i < SHOWN; i++)); do rows_of $((SCROLL + i)) "$1"; used=$((used + ROWS)); done
        for ((r = used; r < room; r++)); do printf '\n'; done
    fi
    for ((r = 0; r < ${#SHEET_ROWS[@]}; r++)); do printf '%s\n' "${SHEET_ROWS[$r]}"; done
    printf '%s\n' "${BOTTOM[@]}"
}

# Once at start: clear a sidebar filter that an older version of the panel (which had the
# f/n/F keys) may have left set. Herdr's agent view lives on the socket only, reached with
# nc -U; without nc or a socket this is skipped, and an error is ignored.
reset_view() {
    command -v nc >/dev/null 2>&1 && [ -n "${HERDR_SOCKET_PATH:-}" ] || return 0
    printf '%s\n' '{"id":"graph-view","method":"agent.view.clear","params":{"source":"graph-panel"}}' |
        nc -U -w 1 "$HERDR_SOCKET_PATH" >/dev/null 2>&1 || true
}

open_popup() { # entrypoint, lane JSON
    local lane repo
    lane="$(jq -r '.lane' <<<"$2")" repo="$(jq -r '.repo' <<<"$2")"
    herdr plugin pane open --plugin "${HERDR_PLUGIN_ID:-herdr-graph-engineering.graph}" --entrypoint "$1" \
        --env "GRAPH_LANE=$lane" --env "GRAPH_REPO=$repo" >/dev/null 2>&1 || MSG="could not open the $1 popup"
}

# Opens a pull request, a URL or an .html file in the browser, in the background
# (GRAPH_BROWSER, else open or xdg-open).
browse() { # URL or path
    local b="${GRAPH_BROWSER:-}"
    if [ -z "$b" ]; then
        if command -v open >/dev/null 2>&1; then b=open
        elif command -v xdg-open >/dev/null 2>&1; then b=xdg-open
        else MSG="no browser opener (open or xdg-open) for $1"; return 0; fi
    fi
    "$b" "$1" >/dev/null 2>&1 &
}

# Editors that need a terminal: they cannot run inside the panel, so they get a Herdr tab.
# GRAPH_EDITOR_TERMINAL=yes|no overrides the guess.
is_terminal_editor() { # editor command
    local words
    case "${GRAPH_EDITOR_TERMINAL:-}" in yes) return 0 ;; no) return 1 ;; esac
    read -r -a words <<<"$1"
    case "$(basename "${words[0]:-}")" in
        vi | vim | nvim | nano | pico | micro | hx | helix | kak | joe | ne | mg | ed | jed) return 0 ;;
        emacs | emacsclient) case " $1 " in *" -nw "* | *" -t "* | *" --tty "*) return 0 ;; esac ;;
    esac
    return 1
}

# Opens a file in the user's editor: $VISUAL, else $EDITOR, else the system opener
# (GRAPH_OPENER, else open on macOS or xdg-open on Linux). A terminal editor runs in a new
# Herdr tab in the panel's workspace (the tab closes when the editor exits); any other one
# just runs, in the background.
edit_file() { # path
    local ed="${VISUAL:-${EDITOR:-}}" words pane tab
    if [ -z "$ed" ]; then
        ed="${GRAPH_OPENER:-}"
        if [ -z "$ed" ]; then
            if command -v open >/dev/null 2>&1; then ed=open
            elif command -v xdg-open >/dev/null 2>&1; then ed=xdg-open
            else MSG="no editor: set VISUAL or EDITOR to open $1"; return 0; fi
        fi
    fi
    if is_terminal_editor "$ed"; then
        tab=(herdr tab create --label edit --cwd "$(dirname "$1")" --focus)
        [ -z "${HERDR_WORKSPACE_ID:-}" ] || tab=(herdr tab create --workspace "$HERDR_WORKSPACE_ID" --label edit --cwd "$(dirname "$1")" --focus)
        pane="$("${tab[@]}" 2>/dev/null | jq -r '.result.root_pane.pane_id // empty')"
        if [ -z "$pane" ]; then MSG="could not open a tab for $ed"; return 0; fi
        herdr pane run "$pane" "$ed $(printf '%q' "$1"); exit" >/dev/null 2>&1 || MSG="could not start $ed"
    else
        read -r -a words <<<"$ed"
        "${words[@]}" "$1" >/dev/null 2>&1 &
    fi
}

# A click on a file reference. URLs and .html/.htm files open in the browser; every other
# file in the editor (edit_file). A relative path is read from the lane's repository.
# Format-specific panes (a viewer for some formats) would hook in at the case below.
open_ref() { # reference, lane JSON
    local ref="$1" path
    case "$ref" in
        http://* | https://*) browse "$ref"; return 0 ;;
        /*) path="$ref" ;;
        *) path="$(jq -r '.root' <<<"$2")/$ref" ;;
    esac
    [ -e "$path" ] || { MSG="no such file: $path"; return 0; }
    case "$path" in
        *.html | *.htm) browse "$path" ;;
        *) edit_file "$path" ;;
    esac
}

# The pull requests come from the engine's facts, the finished agents' RESULT lines from drift.sh's.
# The panel never calls gh (HERDR_GRAPH_PANEL, src/gh.sh): the pull request facts are the ones the
# timer's tick (engine.sh loop) read. A render never waits on gh, the network or an agent's screen.
# request_tick: [↻] asks the loop for a tick (ghfacts.sh request: the loop honours it within 5 s
# with a facts refresh and a tick) instead of running one in the panel's foreground
request_tick() { bash "$HERE/ghfacts.sh" request >/dev/null 2>&1 || true; }
FETCH_PRS=0
fetch_prs() {
    [ "$FETCH_PRS" -eq 0 ] && return 0
    # reads the finished agents (drift.sh), brings each orchestrator's events up to date and pushes
    # what no waiter took (notify.sh)
    (bash "$HERE/notify.sh" tick >/dev/null 2>&1 &)
}

jump() { # lane JSON: focus the agent that needs the user, else a running one
    local agent
    agent="$(jq -r '[.nodes[] | select(.agent != "" and .live != "")] | (map(select(.live == "blocked")) + map(select(.status == "running")) + .)[0].agent // empty' <<<"$1")"
    if [ -n "$agent" ]; then
        herdr agent focus "$agent" >/dev/null 2>&1 || MSG="could not focus $agent"
    else
        MSG="no live agent in this lane"
    fi
}

# The [x] of a DONE or CLOSED lane, pressed and confirmed. A DONE lane: its orchestrator is
# asked to clean it up, and confirms with the user before it removes anything. A CLOSED
# lane: lane.sh clear moves its file to closed/cleared/.
close_lane() { # lane JSON
    local name root owner
    name="$(jq -r '.lane' <<<"$1")" root="$(jq -r '.root' <<<"$1")" owner="$(jq -r '.owner' <<<"$1")"
    case "$(jq -r '.section' <<<"$1")" in
        closed)
            bash "$HERE/lane.sh" clear --repo "$root" --lane "$name" >/dev/null 2>&1 || MSG="could not clear $name"
            refresh_view ;;
        *)
            [ "$(jq -r '.finished // false' <<<"$1")" = true ] || return 0
            if [ -z "$owner" ]; then
                MSG="no orchestrator owns $name; close it in its chat"
            elif herdr agent prompt "$owner" "Clean up lane $name ($root): the user pressed close on it in the graph panel. Confirm with the user, then engine.sh close --lane $name --repo $root --yes (it releases what the lane created; a worktree with changes stops the close)." >/dev/null 2>&1; then
                MSG="asked $owner to clean up $name"
            else
                MSG="could not reach $owner; close $name in its chat"
            fi ;;
    esac
}

# The [restore] of a closed lane, confirmed: restore.sh brings back its record with its last
# status, its worktree from the kept branch and its agent from the recorded session.
restore_lane() { # lane JSON
    local name root out
    name="$(jq -r '.lane' <<<"$1")" root="$(jq -r '.root' <<<"$1")"
    if out="$(bash "$HERE/restore.sh" --repo "$root" --lane "$name" 2>&1)"; then
        case "$out" in
            *"RECORD ONLY: "*) MSG="restored $name (the record only: ${out##*RECORD ONLY: })" ;;
            *"AGENT NOT RESTORED: "*) MSG="restored $name, but not its agent: ${out##*AGENT NOT RESTORED: }" ;;
            *) MSG="restored $name with its worktree and agent" ;;
        esac
    else
        MSG="could not restore $name: ${out#*: }"
    fi
    refresh_view
}

# [clear all] (every closed lane, shown or not) or [clear all reviews] (every closed review
# lane), confirmed. Open lanes, worktrees and branches are never touched.
clear_closed() { # all | reviews
    local root name
    # never a lane the filter hides: a refresh may have hidden one since the first click
    list_jq -e "$STYLE_JQ_PR$FILTER_JQ"' all(.[] | select(.section == "closed"); matches($f))' >/dev/null || return 0
    while IFS="$(printf '\t')" read -r root name; do
        [ -n "$name" ] || continue
        bash "$HERE/lane.sh" clear --repo "$root" --lane "$name" >/dev/null 2>&1 || MSG="could not clear $name"
    done < <(jq -r --arg which "$1" "$REVIEW_JQ"'
        .[] | select(.section == "closed" and ($which == "all" or isreview)) | [.root, .lane] | @tsv' <<<"$VIEW")
    refresh_view
}

# A click on a prompt line of an orchestrator entry (session:id:index): notify.sh types it in the
# orchestrator's input box, never submitted, or says why not.
type_orch_prompt() {
    local entry="${1%:*}" out
    out="$(bash "$HERE/notify.sh" prompt --session "${entry%:*}" --id "${entry##*:}" --index "${1##*:}" 2>&1)"
    MSG="${out##*$'\n'}"
    ORCH="$(orch_needs)"
}

# Types a prompt that waits for its orchestrator (notify.sh prompt --retry). Exit 0 when a
# prompt line changed, so it needs a redraw.
PROMPT_POLL=2
prompt_waits() { # whether any session has a waiting or typed prompt to watch
    local f
    for f in "$(session_dir)"/*.prompt.json; do [ ! -f "$f" ] || return 0; done
    return 1
}
prompt_retry() {
    local f out changed=1
    for f in "$(session_dir)"/*.prompt.json; do
        [ -f "$f" ] || continue
        if out="$(bash "$HERE/notify.sh" prompt --session "$(basename "$f" .prompt.json)" --retry 2>&1)"; then
            changed=0
            [ -z "$out" ] || MSG="${out##*$'\n'}"
        fi
    done
    [ "$changed" -ne 0 ] || ORCH="$(orch_needs)"
    return "$changed"
}

# The [x] of an orchestrator entry: it leaves NEEDS YOU at once (session.sh del).
orch_dismiss() { # session, id
    bash "$HERE/session.sh" del --session "$1" --list needs --id "$2" >/dev/null 2>&1 || MSG="could not remove the entry"
    ORCH="$(orch_needs)"
    refresh_view
}

# The [x] of a lane question: lane.sh withdraw, with the reason recorded, never an answer. It runs in
# the background (its engine tick may take a while): the panel draws on, and the next refresh shows it.
DISMISS_REASON="dismissed by the user in the panel"
question_dismiss() { # lane JSON, question id
    local root name
    { IFS= read -r root; IFS= read -r name; } < <(jq -r '.root, .lane' <<<"$1")
    [ -n "$name" ] && [ -n "$2" ] || return 0
    ( bash "$HERE/lane.sh" withdraw --repo "$root" --lane "$name" --id "$2" --reason "$DISMISS_REASON" >/dev/null 2>&1 & )
    MSG="question $2 of $name withdrawn: $DISMISS_REASON"
}

# A press of a button that asks first ([x]: x|root|lane, [restore]: restore|root|lane,
# [clear all]: all, [clear all reviews]: reviews): the first arms it, a press of the armed
# button acts. act has already put any armed button back in PREV.
press() { # key, lane JSON (for [x] and [restore])
    if [ "$PREV" = "$1" ]; then
        case "$1" in
            all | reviews) clear_closed "$1" ;;
            restore\|*) restore_lane "$2" ;;
            *) close_lane "$2" ;;
        esac
    else
        ARMED="$1"
    fi
}

# The button of a lane's first line or the CLOSED header under a column, from the
# "id=from-to;..." map body() drew; prints its id.
button_at() { # map, column
    local b from to IFS=';'
    for b in $1; do
        from="${b#*=}" to="${from#*-}" from="${from%-*}"
        if [ "$2" -ge "$from" ] && [ "$2" -le "$to" ]; then printf '%s\n' "${b%%=*}"; return 0; fi
    done
}

fold_state() { # lane JSON -> folded or unfolded, as body() draws it
    local name section toggled=0 closed=0
    { IFS= read -r name; IFS= read -r section; } < <(jq -r '.lane, .section' <<<"$1")
    case "$FOLDED" in *"|$name|"*) toggled=1 ;; esac
    [ "$section" != closed ] || closed=1
    if [ "$toggled" -ne "$closed" ]; then echo folded; else echo unfolded; fi
}

# An arrow, once a click selected an element: up/down move to the previous/next element;
# left folds the element's lane (the selection goes to its first line) or shows the first
# closed lanes again on "… n more", right unfolds it or shows them all.
arrow() { # up | down | left | right
    local i idx lane
    # with nothing selected, down starts at the first element and up at the last
    [ "$CUR" -ge 0 ] || case "$1" in up | down) ;; *) return 0 ;; esac
    case "$1" in
        up | down)
            i="$CUR"
            if [ "$CUR" -lt 0 ]; then if [ "$1" = down ]; then i=-1; else i="${#TOP[@]}"; fi; fi
            while :; do
                if [ "$1" = up ]; then i=$((i - 1)); else i=$((i + 1)); fi
                [ "$i" -ge 0 ] && [ "$i" -lt "${#TOP[@]}" ] || return 0
                [ -z "${TOPEL[$i]}" ] || break
            done
            select_line "$i" ;;
        left | right)
            FOLLOW=1
            if [ "${TOPEL[$CUR]}" = m ]; then
                [ "$1" = right ] && ALLCLOSED=1
                return 0
            fi
            idx="${TOPKIND[$CUR]%%[!0-9-]*}"
            [ -n "$idx" ] && [ "$idx" -ge 0 ] || return 0
            lane="$(lane_at "$idx")"
            [ -n "$lane" ] || return 0
            case "$1:$(fold_state "$lane")" in
                left:unfolded)
                    toggle_fold "$(jq -r '.lane' <<<"$lane")"
                    CURID="$(jq -r "$STYLE_JQ_PR$FILTER_JQ"' eid' <<<"$lane")" ;;
                right:folded) toggle_fold "$(jq -r '.lane' <<<"$lane")" ;;
            esac ;;
    esac
}

# Shift+G: the goals tab of the selected lane, the one the selected element belongs to. The
# lane drawn as selected before any click does not count.
selected_goals() {
    local idx=""
    case "$CURID" in
        L*) [ "$CUR" -lt 0 ] || idx="${TOPKIND[$CUR]%%[!0-9-]*}" ;;
    esac
    if [ -z "$idx" ] || [ "$idx" -lt 0 ]; then
        MSG="click a lane first"
        return 0
    fi
    sel="$idx"
    view_open "$(lane_at "$idx")" goals
}

toggle_sheet() { # what a click on [filters] and Shift+F do
    ARMED="" MSG=""
    if [ "$SHEET" -eq 1 ]; then close_sheet; else open_sheet; fi
}

click_footer() { # the id under the click, or nothing
    case "$1" in
        filters) toggle_sheet ;;
        interval) interval="$(next_interval "$interval")" ;;
        refresh) request_tick; refresh_view ;;
        reset) reset_filters ;;
        peek) [ "$SHEET" -eq 0 ] || close_sheet
              toggle_peek ;;
    esac
}

click_sheet() { # the id under the click, or nothing
    case "$1" in
        close) close_sheet ;;
        chip.*) chip_click "${1#chip.}" ;;
    esac
}

wheel() { # rows: the sheet when the pointer is on it, else the list
    local k=""
    [ "$CLICK_ROW" -lt 1 ] || [ "$CLICK_ROW" -gt "${#ROWMAP[@]}" ] || k="${ROWMAP[$((CLICK_ROW - 1))]}"
    case "$k" in
        S*) SHEET_SCROLL=$((SHEET_SCROLL + $1)) ;; # sheet_layout keeps it in range
        *) SCROLL=$((SCROLL + $1)); [ "$SCROLL" -ge 0 ] || SCROLL=0 ;; # the next view keeps it in range
    esac
}

act() { # key: click, wheel, the arrows, Shift+F, Shift+G and the sheet's keys (and refresh, from panel-action.sh)
    local k
    case "$1" in
        refresh) prompt_retry; refresh_view; return 0 ;;
        wheelup) wheel -3; return 0 ;;
        wheeldown) wheel 3; return 0 ;;
        up | down | left | right)
            if [ "$SHEET" -eq 0 ]; then arrow "$1"
            elif [ "$1" = up ]; then SHEET_SCROLL=$((SHEET_SCROLL - 1))
            elif [ "$1" = down ]; then SHEET_SCROLL=$((SHEET_SCROLL + 1)); fi
            return 0 ;;
        char)
            # closed, only Shift+F and Shift+G act
            if [ "$CHAR" = F ]; then toggle_sheet; elif [ "$SHEET" -eq 1 ]; then sheet_key char "$CHAR"
            elif [ "$CHAR" = G ]; then selected_goals
            elif [ -z "$CHAR" ] || [ "$CHAR" = $'\r' ]; then enter_selected; fi
            return 0 ;;
        esc) [ "$SHEET" -eq 0 ] || sheet_key esc ""
             return 0 ;;
        click) ;;
        *) return 0 ;;
    esac
    # any click puts an armed button back (press arms it again) and ends a bound T
    PREV="$ARMED" ARMED="" TFOR=""
    k=""
    [ "$CLICK_ROW" -lt 1 ] || [ "$CLICK_ROW" -gt "${#ROWMAP[@]}" ] || k="${ROWMAP[$((CLICK_ROW - 1))]}"
    case "$k" in
        "") ;;
        F*) click_footer "$(button_at "${k#*@}" "$CLICK_COL")" ;;
        S*) click_sheet "$(button_at "${k#*@}" "$CLICK_COL")" ;;
        *) if [ "$SHEET" -eq 1 ]; then close_sheet # a click on the list only closes the sheet
           else click_list "$k"; fi ;;
    esac
    lane_count_cached
    [ "$sel" -lt "$LANE_COUNT" ] || sel=0
}

# Enter: acts on the selected element as a click on it would: an orchestrator title types its
# first prompt, a prompt line types it, a lane question opens its answer popup, a pull request or
# a file opens, a goal opens the goals tab, "… n more" shows them all, a lane opens its detail.
enter_selected() {
    local k idx rest
    [ "$CUR" -ge 0 ] || return 0
    k="${TOPKIND[$CUR]}" idx="${TOPKIND[$CUR]%%[!0-9-]*}"
    rest="${k#"$idx"}" rest="${rest%%@*}"
    case "$rest" in
        o*) rest="${rest#o}"
            if jq -e --arg s "${rest%:*}" --arg id "${rest##*:}" 'any(.[]; .session == $s and (.id | tostring) == $id and (.prompts | length) > 0)' <<<"$ORCH" >/dev/null 2>&1
            then type_orch_prompt "$rest:0"; else MSG="nothing to type here; [x] dismisses it"; fi ;;
        p*) type_orch_prompt "${rest#p}" ;;
        w*) open_popup answer "$(lane_at "$idx")" ;;
        g) view_open "$(lane_at "$idx")" goals ;;
        u*) browse "${rest#u}" ;;
        f*) open_ref "${rest#f}" "$(lane_at "$idx")" ;;
        m) ALLCLOSED=1 ;;
        *) [ -z "$idx" ] || [ "$idx" -lt 0 ] || view_open "$(lane_at "$idx")" ;;
    esac
}

click_list() { # the row's entry
    local lane k="$1" idx rest map hit line
    case "$k" in
        -1@*) [ "$(button_at "${k#*@}" "$CLICK_COL")" != reset ] || reset_filters ;;
        *)
        idx="${k%%[!0-9-]*}" rest="${k#"$idx"}" map="" hit=""
        case "$rest" in h*@* | c@* | o*@* | w*@*) map="${rest#*@}" rest="${rest%%@*}" ;; esac
        [ -z "$map" ] || hit="$(button_at "$map" "$CLICK_COL")"
        [ "$rest" = h ] && [ -z "$hit" ] && [ "$CLICK_COL" -ge 2 ] && [ "$CLICK_COL" -le 3 ] && hit="fold"
        # a click on an element selects it for the arrows (a press of a CLOSED header button is
        # only that press)
        line="${ROWLINE[$((CLICK_ROW - 1))]}"
        [ "$line" -lt 0 ] || line="$(el_start "$line")"
        [ "$line" -lt 0 ] || { [ "$rest" = c ] && [ -n "$hit" ]; } || select_line "$line"
        case "$rest" in
            o*) rest="${rest#o}"
                [ "$hit" != "x" ] || orch_dismiss "${rest%:*}" "${rest##*:}" ;;
            w*) sel="$idx"
                [ "$hit" != "x" ] || question_dismiss "$(lane_at "$idx")" "${rest#w}" ;;
            p*) type_orch_prompt "${rest#p}" ;;
            g) sel="$idx"; view_open "$(lane_at "$idx")" goals ;;
            u*) sel="$idx"; browse "${rest#u}" ;;
            f*) sel="$idx"; open_ref "${rest#f}" "$(lane_at "$idx")" ;;
            c) case "$hit" in all | reviews) press "$hit" "" ;; esac ;;
            m) ALLCLOSED=1 ;;
            h | "")
                if [ "$idx" -lt 0 ]; then :
                elif [ -z "$hit" ]; then sel="$idx"
                else
                    sel="$idx"
                    lane="$(lane_at "$idx")"
                    case "$hit" in
                        fold) toggle_fold "$(jq -r '.lane' <<<"$lane")" ;;
                        detail) view_open "$lane" ;;
                        goto) jump "$lane" ;;
                        answer) open_popup answer "$lane" ;;
                        x | restore) press "$hit|$(jq -r '"\(.root)|\(.lane)"' <<<"$lane")" "$lane" ;;
                    esac
                fi ;;
        esac ;;
    esac
}

# Waits up to $1 seconds for input; sets KEY and returns nonzero only at the end of the
# input (--feed) or on a timeout. KEY: click, drag, release, wheelup, wheeldown (with
# CLICK_ROW/CLICK_COL), up, down, left, right, refresh, esc, char (the byte in CHAR; empty:
# Enter), or empty (a sequence the panel ignores, or one that stopped half way). A byte that
# follows ESC and starts no sequence is not lost: KEY is esc (ESC_KEPT=1) and the byte is
# the next call's first. Every other sequence is read to its final byte, so no part of it
# can act as a key.
PENDING="" HAS_PENDING=0 ESC_KEPT=0 CHAR="" CLICK_ROW=0 CLICK_COL=0
read_key() {
    local LC_ALL=C c rest="" rc end="" b xy
    KEY="" ESC_KEPT=0 CHAR=""
    if [ "$HAS_PENDING" -eq 1 ]; then
        c="$PENDING" HAS_PENDING=0
    else
        IFS= read -rsn1 -t "$1" c
        rc=$?
        [ "$rc" -eq 0 ] || return "$rc"
    fi
    if [ "$c" != $'\033' ]; then
        KEY=char CHAR="$c"
        return 0
    fi
    IFS= read -rsn1 -t 1 c || { KEY=esc; return 0; }
    case "$c" in
        "[") ;;
        O) # an arrow in the terminal's application cursor mode: ESC O A
            IFS= read -rsn1 -t 1 c || return 0
            case "$c" in A) KEY=up ;; B) KEY=down ;; C) KEY=right ;; D) KEY=left ;; esac
            return 0 ;;
        *)
            PENDING="$c" HAS_PENDING=1 ESC_KEPT=1 KEY=esc
            return 0 ;;
    esac
    IFS= read -rsn1 -t 1 c || return 0
    if [ "$c" = "<" ]; then # SGR mouse: button;col;row then M (press, drag) or m (release)
        while IFS= read -rsn1 -t 1 c; do
            case "$c" in M | m) end="$c"; break ;; *) rest="$rest$c" ;; esac
        done
        [ -n "$end" ] || return 0
        b="${rest%%;*}" xy="${rest#*;}"
        CLICK_COL="${xy%%;*}" CLICK_ROW="${xy##*;}"
        case "$CLICK_COL$CLICK_ROW" in "" | *[!0-9]*) CLICK_COL=0 CLICK_ROW=0; return 0 ;; esac
        case "$end$b" in
            M0) KEY=click ;;
            M32) KEY=drag ;; # a move with the left button held (mode 1002)
            m0) KEY=release ;;
            M64) KEY=wheelup ;;
            M65) KEY=wheeldown ;;
        esac
        return 0
    fi
    # parameter and intermediate bytes, up to the final byte (@ to ~)
    while :; do
        case "$c" in [@-~]) break ;; esac
        rest="$rest$c"
        IFS= read -rsn1 -t 1 c || return 0
    done
    case "$rest$c" in
        A) KEY=up ;;
        B) KEY=down ;;
        C) KEY=right ;;
        D) KEY=left ;;
        "99~") KEY=refresh ;; # panel-action.sh refresh; no key sends it
    esac
}

# One input, for the live loop and --feed. In the list a click or Shift+F records what it
# showed before it acts ("since last look"); a chord does not. While the view is open it
# takes every input and nothing marks the list as seen, so "since last look" keeps what you
# did not see. The filter sheet and the view are never open together: a click on the list
# only closes the sheet, and Shift+F is no key of the view. An Esc that closed the sheet or
# the view with a byte already waiting drops a click right after it: it was aimed at what
# closed, and the list may have a [x] there.
DROP_CLICK=0
look_and_act() { # KEY
    local was="$SHEET"
    if [ "$DROP_CLICK" -eq 1 ]; then
        DROP_CLICK=0
        [ "$1" != click ] || return 0
    fi
    if [ "$V_OPEN" -eq 1 ]; then
        view_key "$1"
        if [ "$1" = esc ] && [ "$ESC_KEPT" -eq 1 ] && [ "$V_OPEN" -eq 0 ]; then DROP_CLICK=1; fi
        return 0
    fi
    if [ "$1" = click ] || { [ "$1" = char ] && [ "$CHAR" = F ]; }; then mark_seen; fi
    act "$1"
    if [ "$1" = esc ] && [ "$ESC_KEPT" -eq 1 ] && [ "$was" -eq 1 ] && [ "$SHEET" -eq 0 ]; then DROP_CLICK=1; fi
}

# Does the loop act on this input? Clicks, the wheel, the arrows and the refresh sequence;
# while the sheet is open also Esc and the other keys, and with it closed only Shift+F and
# Shift+G (capitals) and Enter. The view also takes drags, Esc and characters.
wanted() { # KEY
    case "$1" in
        click | refresh | wheelup | wheeldown | up | down | left | right) return 0 ;;
        drag | release) [ "$V_OPEN" -eq 1 ] || [ "$DROP_CLICK" -eq 1 ] ;;
        char) [ "$V_OPEN" -eq 1 ] || [ "$SHEET" -eq 1 ] || [ "$CHAR" = F ] || [ "$CHAR" = G ] || [ -z "$CHAR" ] || [ "$CHAR" = $'\r' ] || [ "$DROP_CLICK" -eq 1 ] ;;
        esc) [ "$V_OPEN" -eq 1 ] || [ "$SHEET" -eq 1 ] || [ "$DROP_CLICK" -eq 1 ] ;;
        *) return 1 ;;
    esac
}

# The automatic refresh, checked after every input, so a stream of them cannot stop it. It
# waits while a drag is held and moved within the last second: a read would block the drag.
LAST_READ=0 EVENT_AT=0
tick() { # -> true when it read the lanes again
    [ $((SECONDS - LAST_READ)) -ge "$interval" ] || return 1
    if [ "$V_DRAG" -eq 1 ] && [ $((SECONDS - EVENT_AT)) -le 1 ]; then return 1; fi
    refresh_view
    view_after_refresh
    LAST_READ=$SECONDS
}

case "${1:-}" in
--next-interval) next_interval "${2:?}"; exit 0 ;;
--reset-view) reset_view; exit 0 ;;
--buttons)
    shift
    w=48 iv=5 rows=24 active=0
    while [ $# -gt 0 ]; do
        case "$1" in
            --width) w="$2"; shift 2 ;;
            --interval) iv="$2"; shift 2 ;;
            --rows) rows="$2"; shift 2 ;;
            --active) active="$2"; shift 2 ;;
            *) usage "panel.sh --buttons [--width N] [--interval S] [--rows R] [--active N]" ;;
        esac
    done
    buttons "$w" "$iv" "$rows" "$active"
    printf 'IV %s-%s RF %s-%s ROW %s FL %s-%s\n' "$BTN_IV_FROM" "$BTN_IV_TO" "$BTN_RF_FROM" "$BTN_RF_TO" "$BTN_ROW" "$BTN_FL_FROM" "$BTN_FL_TO"
    exit 0 ;;
--frame)
    shift
    w=48 interval="$(configured_interval)" sel=0 feed=0 rowmap=0 height=0 view="" MSG="${GRAPH_PANEL_NOTE:-}"
    while [ $# -gt 0 ]; do
        case "$1" in
            --width) w="$2"; shift 2 ;;
            --interval) interval="$2"; shift 2 ;;
            --selected) sel="$2"; shift 2 ;;
            --seen) SEEN="$2"; shift 2 ;;
            --feed) feed=1; shift ;;
            --view) view="$2"; shift 2 ;;
            --rowmap) rowmap=1; shift ;;
            --height) height="$2"; shift 2 ;;
            *) usage "panel.sh --frame [--width N] [--interval S] [--selected I] [--seen JSON] [--feed] [--height H] [--rowmap] [--view LANE]" ;;
        esac
    done
    trap gv_cleanup EXIT
    filters_load
    key_hint
    refresh_view
    LAST_READ=$SECONDS
    [ "$SEEN" != "{}" ] || mark_seen
    if [ -n "$view" ]; then
        l="$(jq -c --arg l "$view" 'first(.[] | select(.lane == $l)) // empty' <<<"$VIEW")"
        [ -n "$l" ] || die "no lane $view"
        view_open "$l"
    fi
    if [ "$feed" -eq 1 ]; then
        frame "$w" "$interval" "$sel" "$height" >/dev/null
        while read_key 5; do
            if wanted "$KEY"; then
                look_and_act "$KEY"
                tick
            else
                tick || continue
            fi
            # a burst of wheel notches is drawn once, as in the live loop
            case "$KEY" in
                wheelup | wheeldown)
                    [ "${BASH_VERSINFO[0]}" -lt 4 ] || ! { [ "$HAS_PENDING" -eq 1 ] || read -t 0; } || { remap "$w" "$height"; continue; } ;;
            esac
            frame "$w" "$interval" "$sel" "$height" >/dev/null
        done
    fi
    if [ "$rowmap" -eq 1 ] && [ "$V_OPEN" -eq 1 ]; then
        [ "$height" -gt 0 ] || height=24
        view_build "$w" "$height"
        for r in "${!VMAPS[@]}"; do printf '%s V@%s\n' $((r + 1)) "${VMAPS[$r]}"; done
        exit 0
    fi
    if [ "$rowmap" -eq 1 ]; then
        PANE_H="$height"
        layout "$w" "$interval" "$sel"
        room=-1
        if [ "$height" -gt 0 ]; then list_room "$height"; room="$LIST_ROOM"; scroll_view "$w" "$room"; fi
        place "$w" "$room"
        screen_map "$room"
        for r in "${!ROWMAP[@]}"; do printf '%s %s\n' $((r + 1)) "${ROWMAP[$r]}"; done
        exit 0
    fi
    frame "$w" "$interval" "$sel" "$height"
    wait
    exit 0 ;;
"") ;;
*) usage "panel.sh [--frame ... | --next-interval S | --buttons ... | --reset-view]" ;;
esac

# ---- interactive ----
require_tools jq yq git herdr
FETCH_PRS=1
interval="$(configured_interval)"
sel=0 MSG="${GRAPH_PANEL_NOTE:-}" # the launcher's reason when the Ink panel did not start (panel-ink.sh)
reset_view
filters_load
key_hint
old_stty="$(stty -g 2>/dev/null)"
restore() {
    printf '\033[?1002l\033[?1000l\033[?1006l\033[?25h\033[?1049l'
    gv_cleanup
    [ -n "$old_stty" ] && stty "$old_stty" 2>/dev/null
}
trap 'restore; exit 0' EXIT INT TERM HUP
stty -echo -icanon 2>/dev/null
printf '\033[?1049h\033[?25l\033[?1000h\033[?1006h\033]0;%s\007' "$PANEL_TITLE"

# The pane's size, read from the terminal itself: Herdr may resize the pane after starting
# the panel, and tput can answer from the environment or terminfo instead.
term_size() { # sets TERM_ROWS and TERM_COLS
    local size
    size="$(stty size </dev/tty 2>/dev/null)"
    TERM_ROWS="${size%% *}" TERM_COLS="${size##* }"
    case "$TERM_ROWS$TERM_COLS" in "" | *[!0-9]*) TERM_ROWS="$(tput lines 2>/dev/null || echo 24)" TERM_COLS="$(tput cols 2>/dev/null || echo 48)" ;; esac
}

draw() {
    local w h r
    term_size
    w="$TERM_COLS" h="$TERM_ROWS"
    if [ "$V_OPEN" -eq 1 ]; then
        view_build "$w" "$h"
        MSG=""
        printf '\033[H\033[2J'
        printf '%s' "${VROWS[0]:-}"
        for ((r = 1; r < ${#VROWS[@]}; r++)); do printf '\n%s' "${VROWS[$r]}"; done
        return 0
    fi
    PANE_H="$h"
    layout "$w" "$interval" "$sel"
    MSG=""
    list_room "$h"
    scroll_view "$w" "$LIST_ROOM"
    place "$w" "$LIST_ROOM"
    screen_map "$LIST_ROOM"
    printf '\033[H\033[2J'
    r=0
    while [ "$r" -lt "$SHOWN" ]; do
        line_out $((SCROLL + r))
        printf "\n"
        r=$((r + 1))
    done
    # The sheet and the bottom block on the pane's last rows; no newline after the last, so
    # nothing scrolls.
    printf '\033[%s;1H' $((h - ${#SHEET_ROWS[@]} - ${#BOTTOM[@]} + 1))
    for ((r = 0; r < ${#SHEET_ROWS[@]}; r++)); do printf '%s\n' "${SHEET_ROWS[$r]}"; done
    r=0
    while [ "$r" -lt "${#BOTTOM[@]}" ]; do
        [ "$r" -eq 0 ] || printf '\n'
        printf '%s' "${BOTTOM[$r]}"
        r=$((r + 1))
    done
}

# A resize redraws at once, at the new size.
RESIZED=0
trap 'RESIZED=1' WINCH

LIVE=1
refresh_view
mark_seen
LAST_READ=$SECONDS polled=$SECONDS
draw
DIRTY=0
while :; do
    # a burst of drag reports or wheel notches is drawn once, when no more input waits (bash 4
    # can ask; bash 3.2 draws each one). The wheel only moves SCROLL, so the notches add up.
    if [ "$DIRTY" -eq 1 ] && ! { case "$KEY" in drag | wheelup | wheeldown) true ;; *) false ;; esac && [ "${BASH_VERSINFO[0]}" -ge 4 ] && { [ "$HAS_PENDING" -eq 1 ] || read -t 0; }; }; then
        draw
        DIRTY=0
    elif [ "$DIRTY" -eq 1 ]; then
        case "$KEY" in wheelup | wheeldown) remap "$TERM_COLS" "$TERM_ROWS" ;; esac
    fi
    wait_s=$((interval - (SECONDS - LAST_READ)))
    [ "$wait_s" -ge 1 ] || wait_s=1
    if [ "$wait_s" -gt "$PROMPT_POLL" ] && prompt_waits; then wait_s="$PROMPT_POLL"; fi
    read_key "$wait_s"
    if [ "$RESIZED" -eq 1 ]; then
        RESIZED=0
        draw
    fi
    if wanted "$KEY"; then
        EVENT_AT=$SECONDS
        look_and_act "$KEY"
        [ "$KEY" != refresh ] || LAST_READ=$SECONDS
        DIRTY=1
    elif [ $((SECONDS - polled)) -ge "$PROMPT_POLL" ]; then
        # a timeout or an ignored keystroke: a waiting prompt is looked at only now. Never
        # before a click is acted on: a redraw would move the rows under it.
        polled=$SECONDS
        ! prompt_retry || DIRTY=1
    fi
    ! tick || DIRTY=1
done
