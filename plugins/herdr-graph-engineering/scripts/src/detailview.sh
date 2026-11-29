#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# src/detailview.sh -- sourced by panel.sh; not run by itself.
# The in-panel detail view of one lane, which [detail] opens: the tabs graph, goals, report
# and info. It draws in the panel's pane in place of the list; [close] and Esc go back. It uses
# panel.sh's VIEW, STYLE, MSG, interval, sel, CLICK_ROW/CLICK_COL and its button actions.
#
# Every row of the view is one screen row. Rows are built as parts {t: text, s: style,
# id: a click target}; one painter cuts them to the pane and records each target's columns,
# so a click always matches what was drawn. VROWS holds the lines, VMAPS each line's
# "id=from-to;..." map.
# The variables are shared with panel.sh.
# shellcheck disable=SC2034,SC2154

# shellcheck source=graphview.sh
. "$(dirname "${BASH_SOURCE[0]}")/graphview.sh"
# shellcheck source=doctext.sh
. "$(dirname "${BASH_SOURCE[0]}")/doctext.sh"

DV_MIN_H=10
V_OPEN=0 V_ROOT="" V_LANE="" V_JSON="" V_TYPE="" V_SECTION="" V_TAB=graph V_STEP=0 V_OFF=""
V_X=0 V_Y=0 V_SCROLL=0 V_PLACE=keep V_PX=0 V_PY=0 V_FOCUS=""
V_W=48 V_H=24 V_BH=1 V_GW=0 V_GH=0
V_DRAG=0 V_DCOL=0 V_DROW=0 V_DX=0 V_DY=0
V_CONTENT="" V_CKEY=""
VROWS=() VMAPS=() V_REFS=()

# The terminal's drag reports (mode 1002), only while the view is open; closing goes back to
# click reports. The live panel writes to its terminal, --frame to GRAPH_PANEL_TTY.
LIVE=0
tty_mode() { # printf format
    # shellcheck disable=SC2059  # the format is one of the two constants below
    if [ "$LIVE" -eq 1 ]; then printf "$1"; else printf "$1" >>"${GRAPH_PANEL_TTY:-/dev/null}"; fi
}
DV_DRAG_ON='\033[?1002h' DV_DRAG_OFF='\033[?1002l\033[?1000h'

view_lane() { # -> the open lane's JSON from VIEW, or nothing
    jq -c --arg r "$V_ROOT" --arg l "$V_LANE" 'first(.[] | select(.root == $r and .lane == $l)) // empty' <<<"$VIEW"
}

view_take() { # lane JSON: the open lane as just read; everything drawn from it is built again
    V_JSON="$1" V_CKEY="" V_GOALS=""
    IFS=$'\037' read -r V_TYPE V_SECTION <<<"$(jq -r '"\(.pattern // "")\u001f\(.section // "")"' <<<"$1")"
}

# The goals tab: its data, from the one lane file (closed/ for a closed lane), read when the
# tab is first drawn after a read of the lanes; the cursor (a goal's id), what the user
# opened or folded, and the follow flag, which asks the next draw to show the cursor's entry.
# Only a key that moves the cursor, opens or folds, and opening the tab set it: a scroll, a
# click and a refresh never do.
V_GOALS="" V_GCUR="" V_GSET='{}' V_FOLLOW=0
V_EID=() V_EOPEN=() V_EFIRST=() V_ELAST=()

view_goals_load() {
    local dir sub=""
    [ "$V_SECTION" != closed ] || sub=closed/
    dir="$(lane_dir "$V_ROOT" 2>/dev/null)" || return 1
    [ -f "$dir/$sub$V_LANE.yaml" ] || return 1
    # a lane can be larger than one argument may be: it goes through a pipe
    V_GOALS="$(read_json "$dir/$sub$V_LANE.yaml" | jq -c '{goals: (.goals // []),
        human: [(.graph // {}) | to_entries[] | select(.value.human != null) | .key],
        asking: [(.questions // [])[] | select(.answer == null) | .node // empty]}')"
}

# {"<path>": {there, sum}} of each file an open entry names; a sum only for a regular file
view_goal_facts() {
    local p path sum there
    while IFS= read -r p; do
        [ -n "$p" ] || continue
        path="$(view_path "$p")" sum="" there=false
        [ ! -e "$path" ] || there=true
        if [ -f "$path" ] && [ -r "$path" ]; then sum="$(cksum <"$path" | awk '{print $1 " " $2}')"; fi
        jq -cn --arg p "$p" --argjson t "$there" --arg s "$sum" '{($p): {there: $t, sum: $s}}'
    done < <(doc_goal_paths "$V_GOALS" "$V_GSET") | jq -sc 'add // {}'
}

view_goals_content() {
    local id open first last
    V_EID=() V_EOPEN=() V_EFIRST=() V_ELAST=()
    if [ -z "$V_GOALS" ] && ! view_goals_load; then
        V_GOALS=""
        V_CONTENT="$(doc_note "Cannot read the lane's goals." $((V_W - 2)))"
        V_CONTENT="$(jq -c '.u |= map([[" ", "grey", ""]] + .)' <<<"$V_CONTENT")"
        return 0
    fi
    V_CONTENT="$(doc_goals "$V_JSON" "$V_GOALS" "$(view_goal_facts)" "$V_GSET" "$V_GCUR" $((V_W - 1)))"
    V_GCUR="$(jq -r '.cur // ""' <<<"$V_CONTENT")"
    while read -r id open first last; do
        V_EID+=("$id") V_EOPEN+=("$open") V_EFIRST+=("$first") V_ELAST+=("$last")
    done < <(jq -r '.e[]? | "\(.id) \(.open) \(.first) \(.last)"' <<<"$V_CONTENT")
}

view_goal_at() { # -> GAT, the cursor's place in the entries, or fails
    local i
    for ((i = 0; i < ${#V_EID[@]}; i++)); do
        if [ "${V_EID[$i]}" = "$V_GCUR" ]; then GAT="$i"; return 0; fi
    done
    return 1
}

view_goal_set() { # true | false: the cursor's entry open or folded
    [ -n "$V_GCUR" ] || return 0
    V_GSET="$(jq -c --arg i "$V_GCUR" --argjson v "$1" '.[$i] = $v' <<<"$V_GSET")"
}

view_goal_toggle() {
    view_goal_at || return 0
    if [ "${V_EOPEN[$GAT]}" = true ]; then view_goal_set false; else view_goal_set true; fi
}

# Up or down: while a part of the cursor's open entry shows and it goes on past that edge,
# the view scrolls three rows through it; else the cursor moves, and the view follows it.
view_goal_move() { # -1 | 1
    local first last bottom
    view_goal_at || return 0
    first="${V_EFIRST[$GAT]}" last="${V_ELAST[$GAT]}" bottom=$((V_SCROLL + V_BH - 1))
    if [ "${V_EOPEN[$GAT]}" = true ] && [ "$first" -le "$bottom" ] && [ "$last" -ge "$V_SCROLL" ]; then
        if { [ "$1" -gt 0 ] && [ "$last" -gt "$bottom" ]; } || { [ "$1" -lt 0 ] && [ "$first" -lt "$V_SCROLL" ]; }; then
            view_scroll $((3 * $1))
            return 0
        fi
    fi
    GAT=$((GAT + $1))
    if [ "$GAT" -ge 0 ] && [ "$GAT" -lt "${#V_EID[@]}" ]; then V_GCUR="${V_EID[$GAT]}"; fi
    V_FOLLOW=1
}

view_goal_key() { # KEY, on the goals tab
    case "$1" in
        up) view_goal_move -1 ;;
        down) view_goal_move 1 ;;
        wheelup) view_scroll -3 ;;
        wheeldown) view_scroll 3 ;;
        right) view_goal_set true; V_FOLLOW=1 ;;
        left) view_goal_set false; V_FOLLOW=1 ;;
        char)
            case "$CHAR" in
                "") view_goal_toggle; V_FOLLOW=1 ;;
                G) V_FOLLOW=1 ;;
            esac ;;
    esac
}

view_tab() { # name
    V_TAB="$1" V_SCROLL=0 V_CKEY=""
    [ "$1" != goals ] || V_FOLLOW=1
}

view_open() { # lane JSON [tab: graph]
    view_take "$1"
    V_FILE=0
    V_OPEN=1 V_TAB=graph V_STEP=0 V_X=0 V_Y=0 V_SCROLL=0 V_PLACE=keep V_DRAG=0
    V_GCUR="" V_GSET='{}' V_FOLLOW=0
    [ "${2:-graph}" = graph ] || view_tab "$2"
    V_ROOT="$(jq -r .root <<<"$1")" V_LANE="$(jq -r .lane <<<"$1")"
    ARMED=""
    tty_mode "$DV_DRAG_ON"
}

# Back to the list, the lane selected again (the list may have moved while the view was
# open); the cursor, the folds and the scroll are as they were. A lane the list does not
# show leaves nothing selected, and the filters get named when they are why.
view_close() {
    local i
    V_OPEN=0 V_DRAG=0
    tty_mode "$DV_DRAG_OFF"
    # shellcheck disable=SC2016  # $names are jq variables
    i="$(list_jq -r --arg r "$V_ROOT" --arg l "$V_LANE" \
        "$STYLE_JQ_PR$FILTER_JQ"' ordered($all; $f; $peek) | map(.root == $r and .lane == $l) | index(true) // -1')"
    sel="$i"
    # shellcheck disable=SC2016  # $names are jq variables
    if [ "$i" -lt 0 ] && view_lane | jq -e --argjson f "$FILTER" "$STYLE_JQ_PR$FILTER_JQ"' matches($f) | not' >/dev/null; then
        MSG="lane $V_LANE is hidden by your filters"
    fi
}

# After a new read of the lanes: the open lane again, or the view closes when it is gone.
view_after_refresh() {
    local l
    [ "$V_OPEN" -eq 1 ] || return 0
    l="$(view_lane)"
    if [ -z "$l" ]; then
        view_close
        MSG="lane $V_LANE is gone"
        return 0
    fi
    view_take "$l"
}

# The report tab's files (view_files): F_NODE, F_REF (as recorded) and F_PATH (absolute).
V_FILE=0 F_NODE=() F_REF=() F_PATH=()
view_files() { # the files the lane's nodes name: existing ones, newest first, then missing ones
    local node ref path i j
    F_NODE=() F_REF=() F_PATH=()
    while IFS=$'\037' read -r node ref; do
        [ -n "$ref" ] || continue
        path="$(view_path "$ref")"
        for ((i = 0; i < ${#F_PATH[@]}; i++)); do
            [ "${F_PATH[$i]}" != "$path" ] || continue 2
        done
        # before the first one that is missing, or not newer (equal times: the later node first)
        j=0
        while [ "$j" -lt "${#F_PATH[@]}" ]; do
            if [ -e "$path" ]; then
                [ -e "${F_PATH[$j]}" ] && [ "${F_PATH[$j]}" -nt "$path" ] || break
            fi
            j=$((j + 1))
        done
        F_NODE=(${F_NODE[@]+"${F_NODE[@]:0:$j}"} "$node" ${F_NODE[@]+"${F_NODE[@]:$j}"})
        F_REF=(${F_REF[@]+"${F_REF[@]:0:$j}"} "$ref" ${F_REF[@]+"${F_REF[@]:$j}"})
        F_PATH=(${F_PATH[@]+"${F_PATH[@]:0:$j}"} "$path" ${F_PATH[@]+"${F_PATH[@]:$j}"})
    done < <(jq -r '.nodes[] | .node as $n | (.ref, .output) | strings
        | gsub("[\u0000-\u001f\u007f-\u009f]"; "")
        | select(test("\\.(md|markdown|txt)$"; "i") and (test("^[a-z][a-z0-9+.-]*://"; "i") | not))
        | "\($n)\u001f\(.)"' <<<"$V_JSON")
    [ "$V_FILE" -lt "${#F_PATH[@]}" ] || V_FILE=0
}

# shellcheck disable=SC2088  # a written ~/ is text here, expanded by hand
view_path() { # a recorded or written path -> absolute; a relative one starts at the repository
    case "$1" in
        /*) printf '%s\n' "$1" ;;
        '~/'*) printf '%s\n' "$HOME/${1#??}" ;;
        *) printf '%s\n' "$V_ROOT/$1" ;;
    esac
}

# The footer's buttons of the shown tab: DV_LEFT, a JSON array of [id, label], and
# DV_LEFTW, their width in columns.
view_buttons() {
    DV_LEFT='[]' DV_LEFTW=0
    case "$V_TAB" in
        graph)
            [ -n "$V_OFF" ] || DV_LEFT='[["zo","[−]"],["zi","[+]"],["fit","[fit]"]]' DV_LEFTW=13 ;;
        report)
            local n=${#F_PATH[@]} next label items="" w=0
            if [ "$n" -gt 1 ]; then
                next=$(((V_FILE + 1) % n + 1))
                label="[next $next/$n]"
                items="[\"next\",\"$label\"]" w=${#label}
            fi
            if [ "$n" -gt 0 ] && [ -f "${F_PATH[$V_FILE]}" ] && [ ! -L "${F_PATH[$V_FILE]}" ]; then
                if [ -n "$items" ]; then items="$items," w=$((w + 1)); fi
                items="${items}[\"open\",\"[open]\"]" w=$((w + 6))
            fi
            DV_LEFT="[$items]" DV_LEFTW=$w ;;
        info)
            [ "$(jq -r '.question // ""' <<<"$V_JSON")" = "" ] || DV_LEFT='[["answer","[answer]"]]' DV_LEFTW=8 ;;
    esac
}

view_body_rows() { # -> DV_NF (footer rows) and V_BH (body rows) for the buttons shown
    local label right
    view_buttons
    label="$(label_of "$interval")"
    right=$((${#label} + 8))
    DV_NF=1
    if [ "$DV_LEFTW" -gt 0 ] && [ $((DV_LEFTW + 1 + right)) -gt $((V_W - 2)) ]; then DV_NF=2; fi
    V_BH=$((V_H - 5 - DV_NF))
}

view_rows_fit() { # -> do the rendered boxes fit the body?
    [ "$(jq --argjson w $((V_W - 2)) --argjson h "$V_BH" \
        'length <= $h and ([.[] | map(.[0] | length) | add // 0] | max // 0) <= $w' <<<"$GV_ROWS")" = true ]
}

off_text() { # reason -> OFF_LONG, OFF_SHORT
    case "$1" in
        shape) OFF_LONG="boxes off: lines would mislead" OFF_SHORT="boxes off: wrong lines" ;;
        missing) OFF_LONG="boxes off: no termaid" OFF_SHORT="$OFF_LONG" ;;
        timeout) OFF_LONG="boxes off: timed out" OFF_SHORT="$OFF_LONG" ;;
        *) OFF_LONG="boxes off: render error" OFF_SHORT="$OFF_LONG" ;;
    esac
}

view_static() { # what the footer needs: V_OFF, why boxes cannot be shown ("" when they can),
    # and the report tab's files
    [ "$V_TAB" != report ] || view_files
    if gv_static "$V_JSON"; then V_OFF=""; else V_OFF="$GV_WHY"; fi
}

# The first view: the boxes at step 2 when all of them fit, else the list.
view_first() {
    view_static
    V_STEP=1
    [ -z "$V_OFF" ] || return 0
    view_body_rows
    if gv_render "$V_JSON" 2; then
        ! view_rows_fit || V_STEP=2
    else
        V_OFF="$GV_WHY"
    fi
}

# V_CONTENT: {g: the graph's rows (they pan), u: the rows under it or the tab's text (they
# only scroll)}, each row an array of [text, style, link]. Built again only when the lane,
# the tab, the step or the width changes.
view_content() {
    local key="$V_TAB|$V_STEP|$V_W"
    case "$V_TAB" in
        graph)
            if [ "$V_STEP" -ge 2 ] && ! gv_render "$V_JSON" "$V_STEP"; then
                off_text "$GV_WHY"
                MSG="step $V_STEP: ${OFF_LONG#boxes off: }"
                V_STEP=1 key="$V_TAB|1|$V_W"
                view_static
                view_body_rows
            fi
            local rows
            if [ "$V_STEP" -ge 2 ]; then rows="$GV_ROWS"; else rows="$(gv_list <<<"$V_JSON" | jq -cs .)"; fi
            V_CONTENT="$(jq -cn --argjson g "$rows" --arg u "$(gv_under <<<"$V_JSON")" --argjson w $((V_W - 2)) "$DOC_CLEAN_JQ$DOC_WRAP_JQ"'
                {g: ($g | map(map([.[0], .[1], ""]))),
                 u: [$u | split("\n")[] | select(. != "") | oneline | words("grey"; "") | wrap($w)[]]}
                | if (.u | length) > 0 then .u |= [[]] + . else . end')" ;;
        report)
            if [ "${#F_PATH[@]}" -eq 0 ]; then
                V_CONTENT="$(doc_note "No report or plan file yet." $((V_W - 2)))"
            else
                gv_cache # here, not in the subshell: it keeps what was too slow
                V_CONTENT="$(doc_report "${F_NODE[$V_FILE]}" "${F_REF[$V_FILE]}" "${F_PATH[$V_FILE]}" "$((V_FILE + 1))/${#F_PATH[@]}" $((V_W - 2)))"
            fi ;;
        info) V_CONTENT="$(doc_info "$V_JSON" $((V_W - 2)))" ;;
        goals) view_goals_content; key="$(view_ckey)" ;;
    esac
    V_CKEY="$key"
}

# what V_CONTENT was built from
view_ckey() {
    if [ "$V_TAB" = goals ]; then printf '%s\n' "goals|$V_W|$V_GCUR|$V_GSET"; else printf '%s\n' "$V_TAB|$V_STEP|$V_W"; fi
}

# The frame: every row of the view, from V_CONTENT. Output lines:
#   M <x> <y> <graph width> <graph height>    the position, limited to the content
#   R <target>                                the link targets, in the order of ref.<n>
#   V <map> <line>                            one screen row
# (separated by the unit separator)
# shellcheck disable=SC2016
DV_DRAW_JQ='
    def part($t; $s): {t: $t, s: $s, id: ""};
    def btn($id; $t; $s): {t: $t, s: $s, id: $id};
    def width: map(.t | length) | add // 0;
    def sgr:
        if . == "grey" or . == "edge" or . == "arrow" or . == "waiting" or . == "skipped" or . == "other" then [$c.grey, $c.fg]
        elif . == "bold" or . == "head" then [$c.bold, $c.unbold]
        elif . == "red" or . == "failed" or . == "blocked" or . == "changes" then [$c.red, $c.fg]
        elif . == "done" then [$c.green, $c.fg]
        elif . == "running" then [$c.yellow, $c.fg]
        elif . == "active" then [$c.bold + $c.selbg, $c.unbold + $c.reset]
        elif startswith("class:") then (if endswith(":text") then ["", ""] else (.[6:] | sgr) end)
        else ["", ""] end;
    # parts -> {map, line}: cut to the pane, and the columns of each target
    def paint:
        reduce .[] as $p ({at: 0, line: "", map: []};
            if .at >= $w or $p.t == "" then . else
                $p.t[0:$w - .at] as $t | ($p.s | sgr) as $sg
                | (if ($p.id | startswith("ref.")) and $c.link != "" then [$c.link + $c.blue, $c.fg + $c.unlink] else $sg end) as $sg
                | .line += $sg[0] + $t + $sg[1]
                | (if $p.id != "" then .map += [{id: $p.id, from: (.at + 1), to: (.at + ($t | length))}] else . end)
                | .at += ($t | length)
            end)
        | {map: (reduce .map[] as $m ([]; if length > 0 and .[-1].id == $m.id and .[-1].to + 1 == $m.from then .[-1].to = $m.to else . + [$m] end)
                 | map("\(.id)=\(.from)-\(.to)") | join(";")), line};
    def pad($n): part(" " * ([$n, 0] | max); "");
    # the parts of a graph row from column $x, $n columns
    def slice($x; $n):
        reduce .[] as $s ({at: 0, out: []};
            ($s[0] | length) as $k
            | ([$x - .at, 0] | max) as $from | ([$x + $n - .at, $k] | min) as $to
            | (if $to > $from then .out += [[$s[0][$from:$to], $s[1], $s[2]]] else . end)
            | .at += $k)
        | .out;
    def cut($n): if length <= $n then . elif $n < 1 then "" else .[0:$n - 1] + "…" end;
    . as $content
    | ($content.g | map(map(.[0] | length) | add // 0) | max // 0) as $gw
    | ($content.g | length) as $gh
    # a goals header names a target, not a link
    | def goaltarget: $tab == "goals" and test("^goal:[0-9]+$");
    ([$content.g[], $content.u[] | .[] | .[2] | select(. != "" and (goaltarget | not))] | reduce .[] as $l ([]; if index($l) then . else . + [$l] end)) as $refs
    | ($w - 2) as $vw
    | ($gh + ($content.u | length)) as $total
    # where the graph is: as it was, centred on the node that needs a look, or on the same spot
    | (if $place == "keep" then [$x, $y] else
         ([range(0; $gh) as $r | $content.g[$r] | . as $row | range(0; length) as $i
           | select($focus != "" and ($row[$i][1] | endswith(":text")) and ($row[$i][0] | split(" ") | index($focus)))
           | [(($row[0:$i] | map(.[0] | length) | add // 0) + (($row[$i][0] | length) / 2 | floor)), $r]] | .[0]) as $at
         | (if $at != null then $at else [($px * $gw / 1000 | floor), ($py * $gh / 1000 | floor)] end) as $mid
         | [$mid[0] - ($vw / 2 | floor), $mid[1] - ($bh / 2 | floor)] end) as $want
    # follow the goals cursor: its header in sight, with as much of the entry as fits; the
    # first entry keeps the heading above it
    | ([$content.e // [] | .[] | select(.id == $cursor)][0]) as $ce
    | (if $follow and $tab == "goals" and $ce != null then
         (if $ce.first <= $want[1] then (if $ce.first == 1 then 0 else $ce.first end)
          elif $ce.last >= $want[1] + $bh then [$ce.first, $ce.last - $bh + 1] | min
          else $want[1] end) as $wy | [$want[0], $wy]
       else $want end) as $want
    | ([[$want[0], $gw - $vw] | min, 0] | max) as $x
    | ([[$want[1], $total - $bh] | min, 0] | max) as $y
    | (if $tab == "graph" then $x else 0 end) as $x
    | def row($i):
        (if $i < $gh then ($content.g[$i] | slice($x; $vw)) elif $i < $total then $content.u[$i - $gh] else [] end)
        # (the goals tab draws its own first column, the cursor'"'"'s)
        | (if $tab == "goals" then [] else [part(" "; "")] end)
          + map(. as $s | {t: $s[0], s: $s[1], id: (if $s[2] == "" then "" elif ($s[2] | goaltarget) then $s[2]
                else "ref.\(. as $_ | $refs | index($s[2]))" end)});
    # title: lane, type and section, cut so [close] always shows
      ($section | title_of) as $sec
    | ("\($lane | oneline) · \($type | oneline) · \($sec)" | cut($w - 10)) as $title
    # four tabs need 32 columns: below that, short names
    | def tabpart($name):
        (if $w >= 32 then $name else {graph: "grf", goals: "gls", report: "rpt", info: "inf"}[$name] end) as $label
        | if $tab == $name then (if $c.bold == "" then btn("tab.\($name)"; "‹\($label)›"; "") else btn("tab.\($name)"; "[\($label)]"; "active") end)
        else btn("tab.\($name)"; "[\($label)]"; "grey") end;
      # status: a message, else the tab'"'"'s long text (with the directions left to pan), else its short one
      (if $tab == "graph" then
         ([(if $x > 0 then "←" else empty end), (if $x < $gw - $vw then "→" else empty end),
           (if $y > 0 then "↑" else empty end), (if $y < $total - $bh then "↓" else empty end)] | join("")) as $more
         | [(if $more != "" then "\($long) · pan \($more)" else empty end), $long, $short]
       elif $total == 0 or ($tab == "goals" and $total <= $bh) then [$long, $short]
       else ["rows \($y + 1)-\([$y + $bh, $total] | min) of \($total)"] end) as $st
    | (if $msg != "" then ($msg | oneline | cut($vw))
       else ([$st[] | select(. != "" and length <= $vw)] | .[0]) // ($st[-1] | cut($vw)) end) as $status
    | ($right | map(.[1] | length) | add + ($right | length) - 1) as $rn
    | def buttons: . as $b | [range(0; $b | length) as $i | (if $i > 0 then part(" "; "") else empty end), btn($b[$i][0]; $b[$i][1]; "grey")];
      (if $nf == 2 then
         [[part(" "; "")] + ($left | buttons), [pad($w - 1 - $rn)] + ($right | buttons)]
       else
         [[part(" "; "")] + ($left | buttons) | . + [pad($w - 1 - width - $rn)] + ($right | buttons)] end) as $foot
    | [ [part(" "; ""), part($title; "bold")] | . + [pad($w - 8 - width), btn("close"; "[close]"; "grey")],
        [part(" "; ""), tabpart("graph"), part(" "; ""), tabpart("goals"), part(" "; ""), tabpart("report"), part(" "; ""), tabpart("info")],
        [part(" "; ""), part("─" * $vw; "grey")],
        (range(0; $bh) as $i | row($y + $i)),
        [part(" "; ""), part("─" * $vw; "grey")],
        [part(" "; ""), part($status; "grey")],
        $foot[] ] as $rows
    | "M\u001f\($x)\u001f\($y)\u001f\($gw)\u001f\($gh)",
      ($refs[] | "R\u001f\(.)"),
      ($rows[] | paint | "V\u001f\(.map)\u001f\(.line)")'

# view_build: VROWS, VMAPS and V_REFS for a pane of WIDTH by HEIGHT.
view_build() { # width, height
    local long short tag a b c d label scroll
    V_W="$1" V_H="$2" VROWS=() VMAPS=() V_REFS=()
    if [ "$V_H" -lt "$DV_MIN_H" ]; then
        V_BH=0
        long="pane too short for detail [close]"
        [ "$V_W" -ge 34 ] || long="too short [close]"
        VROWS=(" $long")
        short="${long%\[close\]}"
        VMAPS=("close=$((${#short} + 2))-$((${#short} + 8))")
        return 0
    fi
    if [ "$V_CKEY" != "$(view_ckey)" ]; then
        if [ "$V_TAB" = graph ] && [ "$V_STEP" -eq 0 ]; then view_first; else view_static; fi
        view_body_rows
        view_content
    else
        view_body_rows
    fi
    long="" short=""
    if [ "$V_TAB" = graph ]; then
        if [ -n "$V_OFF" ]; then
            off_text "$V_OFF"
            long="$OFF_LONG" short="$OFF_SHORT"
        else
            case "$V_STEP" in
                1) long="step 1/3: list" short="1/3 list" ;;
                2) long="step 2/3: boxes" short="2/3 boxes" ;;
                *) long="step 3/3: details" short="3/3 details" ;;
            esac
        fi
    fi
    [ "$V_TAB" != goals ] || long="↑↓ move · Enter open · Esc close" short="Enter open"
    label="$(label_of "$interval")"
    scroll="$V_Y"
    [ "$V_TAB" = graph ] || scroll="$V_SCROLL"
    while IFS=$'\037' read -r tag a b c d; do
        case "$tag" in
            M) # the other tabs scroll only: the graph keeps its position for the way back
                if [ "$V_TAB" = graph ]; then V_X="$a" V_Y="$b" V_GW="$c" V_GH="$d"; else V_SCROLL="$b"; fi ;;
            R) V_REFS+=("$a") ;;
            V) VMAPS+=("$a") VROWS+=("$b") ;;
        esac
    done < <(jq -r --argjson c "$STYLE" --argjson w "$V_W" --argjson bh "$V_BH" --argjson nf "$DV_NF" \
        --argjson x "$V_X" --argjson y "$scroll" --arg place "$V_PLACE" --arg focus "$V_FOCUS" \
        --argjson px "$V_PX" --argjson py "$V_PY" --arg tab "$V_TAB" \
        --arg cursor "$V_GCUR" --argjson follow "$([ "$V_FOLLOW" -eq 1 ] && echo true || echo false)" \
        --arg lane "$V_LANE" --arg type "$V_TYPE" --arg section "$V_SECTION" \
        --arg long "$long" --arg short "$short" --arg msg "${MSG:-}" --argjson left "$DV_LEFT" \
        --arg iv "[◷ $label]" "$DOC_CLEAN_JQ$STYLE_JQ_PR$FILTER_JQ"' ["interval", $iv] as $i | [$i, ["refresh", "[↻]"]] as $right | '"$DV_DRAW_JQ" <<<"$V_CONTENT")
    V_PLACE=keep V_FOCUS="" V_FOLLOW=0
}

view_frame() { # width, height: the view as text
    view_build "$1" "$2"
    printf '%s\n' "${VROWS[@]}"
}

# Show a step of the graph, keeping the spot in the middle of the screen; from the list to
# boxes, centred on the first node that needs a look.
view_step() { # step
    local from="$V_STEP"
    [ "$V_TAB" = graph ] && [ -z "$V_OFF" ] || return 0
    if [ "$1" -lt 1 ] || [ "$1" -gt 3 ] || [ "$1" -eq "$from" ]; then return 0; fi
    if [ "$1" -ge 2 ] && ! gv_render "$V_JSON" "$1"; then
        off_text "$GV_WHY"
        MSG="step $1: ${OFF_LONG#boxes off: }"
        V_CKEY=""
        return 0
    fi
    V_PX=0 V_PY=0
    [ "$V_GW" -le 0 ] || V_PX=$(((V_X * 2 + V_W - 2) * 500 / V_GW))
    [ "$V_GH" -le 0 ] || V_PY=$(((V_Y * 2 + V_BH) * 500 / V_GH))
    [ "$V_PX" -le 1000 ] || V_PX=1000
    [ "$V_PY" -le 1000 ] || V_PY=1000
    V_PLACE=center V_FOCUS=""
    if [ "$from" -eq 1 ]; then
        V_FOCUS="$(jq -r '. as $l | first(("blocked", "failed", "running", "waiting") as $s | $l.nodes[] | select(.status == $s) | .node) // ""' <<<"$V_JSON")"
    fi
    V_STEP="$1" V_CKEY=""
}

# The largest step whose graph fits: 3, 2, else the list.
view_fit() {
    local s
    [ "$V_TAB" = graph ] && [ -z "$V_OFF" ] || return 0
    V_STEP=1
    for s in 3 2; do
        if gv_render "$V_JSON" "$s" && view_rows_fit; then V_STEP="$s"; break; fi
    done
    V_X=0 V_Y=0 V_CKEY=""
}

# A click on a link in the view. Its text came from a file or the lane, so it is not
# trusted: only http(s) goes to the browser, and a local target must be a regular file that
# is not a symbolic link, a program or a launcher. Then it opens as a file click in the list
# does, and the status says what opened.
view_open_link() { # target
    local t="$1" path
    case "$t" in
        http://* | https://*)
            browse "$t"
            MSG="${MSG:-opened $t}"
            return 0 ;;
    esac
    path="$(view_path "$t")"
    # a path the repository has not may be relative to the report that names it
    if [ ! -e "$path" ] && [ "$V_TAB" = report ] && [ "${#F_PATH[@]}" -gt 0 ] && [ -e "${F_PATH[$V_FILE]%/*}/$t" ]; then
        path="${F_PATH[$V_FILE]%/*}/$t"
    fi
    [ -e "$path" ] || { MSG="no such file: $t"; return 0; }
    if [ -L "$path" ] || [ ! -f "$path" ]; then MSG="not opened: not a regular file: $t"; return 0; fi
    if is_launcher "$path"; then MSG="not opened: a program or launcher: $t"; return 0; fi
    open_ref "$path" "$V_JSON"
    MSG="${MSG:-opened $t}"
}

# A file the system's opener would run rather than show.
is_launcher() { # path
    local name="${1##*/}"
    case "$(printf '%s' "$name" | LC_ALL=C tr '[:upper:]' '[:lower:]')" in
        *.command | *.tool | *.terminal | *.workflow | *.scpt | *.applescript | *.app | *.desktop | *.appimage | *.jar | \
            *.exe | *.com | *.bat | *.cmd | *.ps1 | *.msi | *.scr | *.hta | *.vbs | *.vbe | *.wsf | *.lnk | *.url | *.webloc | *.reg) return 0 ;;
        *.*) return 1 ;;
    esac
    # no extension: macOS opens an executable in a terminal, which runs it
    [ -z "${VISUAL:-}${EDITOR:-}" ] && [ -x "$1" ]
}

view_click() {
    local id=""
    PREV="" ARMED=""
    V_DRAG=0
    if [ "$CLICK_ROW" -ge 1 ] && [ "$CLICK_ROW" -le "${#VMAPS[@]}" ]; then
        id="$(button_at "${VMAPS[$((CLICK_ROW - 1))]}" "$CLICK_COL")"
    fi
    if [ "$V_H" -lt "$DV_MIN_H" ]; then
        [ "$id" != close ] || view_close
        return 0
    fi
    case "$id" in
        close) view_close ;;
        tab.*) view_tab "${id#tab.}" ;;
        goal:*) V_GCUR="${id#goal:}"; view_goal_toggle ;;
        zi) view_step $((V_STEP + 1)) ;;
        zo) view_step $((V_STEP - 1)) ;;
        fit) view_fit ;;
        interval) interval="$(next_interval "$interval")" ;;
        next) V_FILE=$(((V_FILE + 1) % ${#F_PATH[@]})) V_SCROLL=0 V_CKEY="" ;;
        open) view_open_link "${F_PATH[$V_FILE]}" ;; # checked again: the file may have changed
        answer) open_popup answer "$V_JSON" ;;
        ref.*) view_open_link "${V_REFS[${id#ref.}]}" ;;
        refresh) refresh_view; view_after_refresh ;;
        "") # a press on the graph starts a drag
            if [ "$V_TAB" = graph ] && [ "$CLICK_ROW" -ge 4 ] && [ "$CLICK_ROW" -le $((3 + V_BH)) ]; then
                V_DRAG=1 V_DCOL="$CLICK_COL" V_DROW="$CLICK_ROW" V_DX="$V_X" V_DY="$V_Y"
            fi ;;
    esac
}

view_scroll() { # rows: the text of the goals, report and info tabs
    V_SCROLL=$((V_SCROLL + $1))
    [ "$V_SCROLL" -ge 0 ] || V_SCROLL=0
}

# Input while the view is open. Pan and scroll only move the position; the next draw keeps
# it inside the content.
view_key() { # KEY
    case "$1" in
        click) view_click; return 0 ;;
        release) V_DRAG=0; return 0 ;;
        refresh) prompt_retry; refresh_view; view_after_refresh; return 0 ;; # the sequence, as in the list
        esc) view_close; return 0 ;;
    esac
    [ "$V_H" -ge "$DV_MIN_H" ] || return 0
    if [ "$1" = char ] && [ "$CHAR" = G ] && [ "$V_TAB" != goals ]; then
        view_tab goals
        return 0
    fi
    if [ "$V_TAB" = goals ]; then
        view_goal_key "$1"
        return 0
    fi
    if [ "$V_TAB" != graph ]; then
        case "$1" in
            up) view_scroll -1 ;;
            down) view_scroll 1 ;;
            wheelup) view_scroll -3 ;;
            wheeldown) view_scroll 3 ;;
        esac
        return 0
    fi
    case "$1" in
        drag)
            [ "$V_DRAG" -eq 1 ] || return 0
            # from the drag's start and the pointer now, so late events add no error
            V_X=$((V_DX - CLICK_COL + V_DCOL)) V_Y=$((V_DY - CLICK_ROW + V_DROW)) ;;
        up) V_Y=$((V_Y - 2)) ;;
        down) V_Y=$((V_Y + 2)) ;;
        left) V_X=$((V_X - 4)) ;;
        right) V_X=$((V_X + 4)) ;;
        wheelup) view_step $((V_STEP + 1)) ;;
        wheeldown) view_step $((V_STEP - 1)) ;;
        char)
            case "$CHAR" in
                + | =) view_step $((V_STEP + 1)) ;;
                -) view_step $((V_STEP - 1)) ;;
                0) view_fit ;;
            esac ;;
    esac
}
