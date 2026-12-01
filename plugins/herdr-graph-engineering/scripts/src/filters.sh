#!/usr/bin/env bash
# src/filters.sh -- sourced by panel.sh; not run by itself.
# The panel's filters: the one section list, which lanes pass, and the saved file.
# bash 3.2, jq. The jq text needs STYLE_JQ_PR (src/style.sh) before it.
# The variables are read by the scripts that source this file.
# jq programs are single-quoted on purpose: $names in them are jq variables.
# shellcheck disable=SC2034,SC2016

# FILTER is the current view, as the saved file holds it. Only the unticked values are
# stored, so a new type, repository or state shows by default.
FILTER_DEFAULT='{"version":1,"pr":"any","hidden":{"sections":[],"prStates":[],"patterns":[],"repos":[]}}'
FILTER="$FILTER_DEFAULT"
# PEEK: 1 while the hidden lanes that need the user show in their own group (never saved).
PEEK=0

# The one section list: ordered(), the headers, the State chips and "since last look" use
# it. An unknown state shows above DONE and CLOSED, sorted by id, its id in capitals.
#   ordered($all; $f; $peek): the display list, each lane with its .group (its section, or
#   "peek" for a hidden lane that needs the user, shown first while $peek is 1).
# shellcheck disable=SC2016
FILTER_JQ='
    def known_sections: [
        {id: "needs", name: "needs you", title: "NEEDS YOU", key: "N"},
        {id: "planning", name: "planning", title: "PLANNING", key: "P"},
        {id: "working", name: "working", title: "WORKING", key: "W"},
        {id: "reviewing", name: "reviewing", title: "REVIEWING", key: "V"},
        {id: "landable", name: "landable", title: "LANDABLE", key: "A"},
        {id: "queued", name: "queued", title: "QUEUED", key: "Q"},
        {id: "paused", name: "paused", title: "PAUSED", key: "U"},
        {id: "merged", name: "merged", title: "MERGED", key: "E"},
        {id: "done", name: "done", title: "DONE", key: "D"},
        {id: "closed", name: "closed", title: "CLOSED", key: "C"}];
    def section_list($f): . as $v | known_sections as $k | [$k[].id] as $ids
        | ([$v[].section, $f.hidden.sections[]] | unique
           | map(select(. as $x | any($ids[]; . == $x) | not)
                 | {id: ., name: ., title: ascii_upcase, key: ""})) as $unknown
        | ($ids | index("done")) as $at | $k[:$at] + $unknown + $k[$at:];
    def title_of: . as $id | first((known_sections[] | select(.id == $id) | .title), ($id | ascii_upcase));
    def pr_group: prstate | if . == "approved" or . == "changes" then "open" else . end;
    def among($list): . as $x | any($list[]; . == $x);
    def pr_shown($f): pr_group | among($f.hidden.prStates) | not;
    def matches($f): (.prs // []) as $p
        | (.section | among($f.hidden.sections) | not)
          and (.pattern | among($f.hidden.patterns) | not)
          and (.root | among($f.hidden.repos) | not)
          and (if $f.pr == "has" then ($p | length) > 0
               elif $f.pr == "none" then ($p | length) == 0
               elif $f.pr == "state" then any($p[]; pr_shown($f))
               else true end);
    def ordered($all; $f; $peek): . as $v
        | (if $peek == 1 then [$v[] | select(.section == "needs" and (matches($f) | not)) | . + {group: "peek"}] else [] end)
          + [section_list($f)[].id as $id
             | [$v[] | select(.section == $id and matches($f))]
             | (if $id == "closed" then sort_by([.closed, .lane]) | reverse | if $all == 1 then . else .[:5] end else . end)
             | .[] | . + {group: .section}];
    def view_name: {any: "any", has: "has PRs", state: "filter by PR", none: "has NO PRs"}[.];
    def active_groups: [(.hidden.sections | length) > 0, .pr != "any", (.hidden.patterns | length) > 0, (.hidden.repos | length) > 0]
        | map(select(.)) | length;
    def NO_PR_DATA: "no lane has PR data (none, or not fetched yet)";
    # A group of chips, in the order they are numbered. $order keeps the type and repository
    # numbers while the sheet is open: new values go to the end.
    def pr_states: [{v: "open", key: "O"}, {v: "draft", key: "D"}, {v: "merged", key: "M"}, {v: "closed", key: "C"}];
    def group_field: {S: "sections", P: "prStates", T: "patterns", G: "repos"}[.];
    # repository roots -> {root: its folder name, with the parent folder when two are equal}
    def repo_names: . as $roots | def last_of($n): split("/") | .[-$n:] | join("/");
        map({key: ., value: (last_of(1) as $a | if ([$roots[] | select(last_of(1) == $a)] | length) > 1 then last_of(2) else $a end)})
        | from_entries;
    def kept_order($kept): . as $all | [$kept[] | select(among($all))] as $k | $k + [$all[] | select(among($k) | not)];
    def values_of($g; $f; $order): . as $v
        | if $g == "T" then ([$v[].pattern, $f.hidden.patterns[]] | unique | kept_order($order.T))
          else ([$v[].root, $f.hidden.repos[]] | unique) as $r | ($r | repo_names) as $names
            | $r | sort_by([$names[.], .]) | kept_order($order.G) end;
    # -> [{key, v: the saved value, label, n: lanes with it}]
    def chips($g; $f; $order): . as $v
        | if $g == "S" then [section_list($f)[] as $s | {key: $s.key, v: $s.id, label: $s.name, n: ([$v[] | select(.section == $s.id)] | length)}]
          elif $g == "P" then [pr_states[] as $s | {key: $s.key, v: $s.v, label: $s.v,
                n: ([$v[] | select(any((.prs // [])[]; pr_group == $s.v))] | length)}]
          else values_of($g; $f; $order) as $vals | ($vals | if $g == "G" then repo_names else {} end) as $names
            | [$vals | to_entries[] | .value as $x
               | {key: (if .key < 9 then "\(.key + 1)" else "" end), v: $x, label: (if $g == "G" then $names[$x] else $x end),
                  n: ([$v[] | select((if $g == "T" then .pattern else .root end) == $x)] | length)}]
          end;
    # a lane in element ids and selections: its repository root (no / | @ or \u001f left) and name
    def eid: "L\(.root | @uri)@\(.lane)";'

# A row of the footer or the sheet: segments {t: text, s: style, id: what a click on it
# presses}. row_out prints "entry|line": the row cut to the pane (trailing spaces are not
# measured), and entry the kind, then @id=from-to;... with each id'"'"'s columns.
# The jq text needs --argjson c, the styles.
# shellcheck disable=SC2016
ROW_JQ='
    def seg($t; $s; $id): {t: $t, s: $s, id: $id};
    def wrap($n): if $n < 8 or length <= $n then [.] else
        reduce (split(" ")[] | if length > $n then ([range(0; length; $n) as $i | .[$i:$i + $n]] | .[]) else . end) as $x
          ([]; if length > 0 and ((.[-1] + " " + $x) | length) <= $n then .[-1] += " " + $x else . + [$x] end) end;
    def row_len: map(.t | length) | add // 0;
    def fit($w): until(length == 0 or (.[-1].t | test("^ *$") | not); .[:-1])
        | (if length > 0 then .[-1].t |= sub(" +$"; "") else . end)
        | if row_len <= $w - 1 then . else
            reduce .[] as $x ({left: ([0, $w - 2] | max), out: [], cut: false};
                if .cut then .
                elif ($x.t | length) <= .left then .left -= ($x.t | length) | .out += [$x]
                else .out += [$x | .t = $x.t[:.left] + "…"] | .cut = true end) | .out
          end;
    def row_map: reduce .[] as $x ({at: 1, m: []};
          (.at) as $a | ($a + ($x.t | length)) as $next
          | (if $x.id == "" or $next == $a then .
             elif (.m | length) > 0 and .m[-1].id == $x.id then .m[-1].to = $next - 1
             else .m += [{id: $x.id, from: $a, to: ($next - 1)}] end)
          | .at = $next)
        | .m | map("\(.id)=\(.from)-\(.to)") | join(";");
    def paint: map(if .s == "" or .t == "" then .t else "\(.s)\(.t)\($c.unbold)\($c.fg)" end) | add // "";
    def row_out($kind; $w): fit($w) | row_map as $m
        | "\($kind)\(if $m == "" then "" else "@\($m)" end)|\(paint)";'

filters_file() {
    printf '%s/herdr-graph/panel-filters.json\n' "${XDG_STATE_HOME:-$HOME/.local/state}"
}

# The filter sheet, drawn by the panel above its footer. SHEET: 1 while it is open. PREFIX:
# the pending group letter. TFOR: the group a further T still toggles. NOTE: what the last
# key did not do. SHEET_ORDER: the type and repository numbers, kept while it is open.
SHEET=0 PREFIX="" TFOR="" NOTE="" SHEET_SCROLL=0 SHEET_FOLLOW="" SHEET_MAX=0 TOO_SHORT=0
SHEET_ORDER='{"T":[],"G":[]}'
SHEET_ROWS=() SHEET_MAPS=()

open_sheet() {
    SHEET=1 PREFIX="" TFOR="" NOTE="" SHEET_SCROLL=0 SHEET_FOLLOW="" SHEET_ORDER='{"T":[],"G":[]}'
}

close_sheet() {
    SHEET=0 PREFIX="" TFOR="" NOTE="" TOO_SHORT=0
}

# The sheet's rows: "o|order", then the title ("t|..", and "u|.." for a scrolled sheet), the
# body ("b|group|.."), the full hint ("f|..") and the one-line hint ("s|.."). Each ends
# "entry|line" as row_out prints it.
# shellcheck disable=SC2016
SHEET_JQ='
    def row($segs): $segs | row_out("S"; $w);
    def pad: seg(" " * 10; ""; "");
    def chip_text($name; $count): ($w - 15) as $room | " \($count)" as $tail
        | if ($name + $tail | length) <= $room then $name + $tail
          else $name[:([1, $room - ($tail | length) - 1] | max)] + "…" + $tail end;
    def chip($key; $on; $text; $id; $hot):
        [seg(if $key == "" then " " else $key end; $c.bold + (if $hot then $c.yellow else $c.grey end); $id), seg(" "; ""; $id),
         seg(if $on then "✓ " else "· " end; if $on then $c.green else $c.grey end; $id), seg($text; if $on then "" else $c.grey end; $id)];
    # chips after the 10-column group label; a new row only when the next chip does not fit
    def flow($label): reduce .[] as $chip ([[$label]];
            if (.[-1] | row_len) > 10 and (.[-1] | row_len) + ($chip | row_len) > $w - 1 then . + [[pad]] else . end
            | .[-1] += $chip + [seg("  "; ""; "")]);
    def glabel($g; $name): " \($g) \($name)" as $t
        | seg($t + " " * (10 - ($t | length)); $c.bold + (if $prefix == $g or $tfor == $g then $c.yellow else "" end); "");
    . as $v
    | (values_of("T"; $f; $order)) as $types | (values_of("G"; $f; $order)) as $repos
    | {T: $types, G: $repos} as $now
    | def group_chips($g): [$v | chips($g; $f; $now) | to_entries[] | .key as $i | .value
          | chip(.key; (.v | among($f.hidden[$g | group_field]) | not); chip_text(.label; .n); "chip.\($g).\($i + 1)"; $prefix == $g)];
      def body($g; $rows): $rows[] | "b|\($g)|\(row(.))";
    ([$v[] | select(matches($f))] | length) as $shown
    | ($w - 1 >= 38) as $long
    | (if $long then " ── Filters " else " Filters " end) as $t1
    | (if $long then " \($shown) of \($v | length) lanes " else "\($shown)/\($v | length)" end) as $t2
    | ([1, $w - ($t1 | length) - ($t2 | length) - 8] | max) as $fill
    | def title($a; $n): [seg($a; $c.bold; ""), seg((if $long then "─" else " " end) * $n; $c.grey; ""), seg($t2; ""; ""), seg("[close]"; $c.grey; "close")];
      def next_view: {any: "has", has: "state", state: "none", none: "any"}[$f.pr] | view_name;
      {S: "states", P: "PR states", T: "types", G: "repos"}[$tfor] as $what
    | (if $prefix != "" then
         (if $prefix == "P" then (if $f.pr == "state" then "R next · O D M C state · T all on/off" else "R next: \(next_view)" end)
          elif $prefix == "S" then "N P W V M A E D C · T all on/off" else "1-9 · T all on/off" end) as $keys
         | (if $prefix == "P" then (if $f.pr == "state" then "R ODMC T" else "R next" end)
            elif $prefix == "S" then "N P W V M A E D C T" else "1-9 T" end) as $few
         | {long: [["\($prefix) … then \($keys)", $c.bold + $c.yellow], ["Esc cancels · ↑↓ scroll", $c.grey]],
            short: ["\($prefix)… \($few) · ↑↓", $c.bold + $c.yellow]}
       elif $tfor != "" then
         {long: [["T: all \($what) on/off · other keys as usual", $c.bold + $c.yellow], ["Esc ends this · ↑↓ scroll", $c.grey]],
          short: ["T: all \($what) · Esc", $c.bold + $c.yellow]}
       else
         {long: [["S P T G, then a key · T all on/off · R reset", $c.grey], ["P R next PR view · P M merged · ↑↓ · Shift+F/Esc close", $c.grey]],
          short: ["SPTG T=all · R · Shift+F", $c.grey]}
       end) as $hint
    | (if $note == "" then $hint else $hint | .long[1] = [$note, $c.yellow] | .short = [$note, $c.yellow] end) as $hint
    | "o|\($now | tojson)",
      "t|\(row(title($t1; $fill)))",
      "u|\(row(if $long then title(" ── Filters ↕ "; [1, $fill - 2] | max) else title(" Filters↕ "; [1, $fill - 1] | max) end))",
      body("S"; group_chips("S") | flow(glabel("S"; "state"))),
      body("P"; ([chip("R"; $f.pr != "any"; $f.pr | view_name; "chip.P.0"; $prefix == "P")] | flow(glabel("P"; "PRs")))
                + (if $f.pr == "state" then group_chips("P") | flow(pad) else [] end)
                + (if any($v[]; (.prs // []) | length > 0) then [] else [NO_PR_DATA | wrap($w - 11)[] | [pad, seg(.; $c.yellow; "")]] end)),
      body("T"; group_chips("T") | flow(glabel("T"; "type"))),
      body("G"; group_chips("G") | flow(glabel("G"; "repo"))),
      "f|\(row([seg(" " + "┄" * ($w - 2); $c.grey; "")]))",
      ($hint.long[] as [$text, $style] | $text | wrap($w - 2)[] | "f|\(row([seg(" "; ""; ""), seg(.; $style; "")]))"),
      "s|\(row([seg(" "; ""; ""), seg($hint.short[0]; $hint.short[1]; "")]))"'

sheet_add() { # "entry|line"
    SHEET_MAPS+=("${1%%|*}")
    SHEET_ROWS+=("$S_SHEETBG${1#*|}$S_EOL$S_RESET")
}

# SHEET_ROWS and SHEET_MAPS for a pane of PANE_H rows (0: no limit) with a footer of $2
# rows. The list keeps six rows when the height permits; a short pane gets a one-line hint,
# and below the footer plus five rows there is one row and no sheet.
sheet_layout() { # width, footer rows
    local l rest title="" scrolled="" i n nlong room from=-1 to=0 first groups=() body=() long=() short="" foot=()
    SHEET_ROWS=() SHEET_MAPS=() SHEET_MAX=0 TOO_SHORT=0
    [ "$SHEET" -eq 1 ] || return 0
    if [ "$PANE_H" -gt 0 ] && [ "$PANE_H" -lt $(($2 + 5)) ]; then
        TOO_SHORT=1 PREFIX="" TFOR=""
        [ "$PANE_H" -gt "$2" ] || return 0
        sheet_add "$(jq -rn --argjson w "$1" --argjson c "$STYLE" "$ROW_JQ"'
            [seg(" " + (if $w >= 40 then "pane too short for filters " else "too short " end); $c.yellow; ""),
             seg("[close]"; $c.grey; "close")] | row_out("S"; $w)')"
        return 0
    fi
    while IFS= read -r l; do
        rest="${l#*|}"
        case "${l%%|*}" in
            o) SHEET_ORDER="$rest" ;;
            t) title="$rest" ;;
            u) scrolled="$rest" ;;
            b) groups+=("${rest%%|*}"); body+=("${rest#*|}") ;;
            f) long+=("$rest") ;;
            s) short="$rest" ;;
        esac
    done < <(list_jq -r --argjson w "$1" --argjson c "$STYLE" --argjson order "$SHEET_ORDER" --arg prefix "$PREFIX" --arg tfor "$TFOR" \
        --arg note "$NOTE" "$STYLE_JQ_PR$FILTER_JQ$ROW_JQ$SHEET_JQ")
    n=${#body[@]} nlong=${#long[@]}
    if [ "$PANE_H" -eq 0 ]; then
        sheet_add "$title"
        for ((i = 0; i < n; i++)); do sheet_add "${body[$i]}"; done
        for ((i = 0; i < nlong; i++)); do sheet_add "${long[$i]}"; done
        return 0
    fi
    foot=("${long[@]}")
    [ $((PANE_H - $2 - 1 - nlong - 6)) -ge 3 ] || foot=("$short")
    room=$((PANE_H - $2 - 1 - ${#foot[@]} - 6))
    [ "$room" -ge 3 ] || room=3
    [ "$room" -le "$n" ] || room="$n"
    SHEET_MAX=$((n - room))
    if [ -n "$SHEET_FOLLOW" ]; then # all rows of the group in sight, or its first row at the top
        for ((i = 0; i < n; i++)); do
            [ "${groups[$i]}" = "$SHEET_FOLLOW" ] || continue
            [ "$from" -ge 0 ] || from="$i"
            to=$((i + 1))
        done
        if [ "$from" -ge 0 ]; then
            if [ "$from" -lt "$SHEET_SCROLL" ] || [ $((to - from)) -gt "$room" ]; then SHEET_SCROLL="$from"
            elif [ "$to" -gt $((SHEET_SCROLL + room)) ]; then SHEET_SCROLL=$((to - room)); fi
        fi
        SHEET_FOLLOW=""
    fi
    [ "$SHEET_SCROLL" -le "$SHEET_MAX" ] || SHEET_SCROLL="$SHEET_MAX"
    [ "$SHEET_SCROLL" -ge 0 ] || SHEET_SCROLL=0
    first="$title"
    [ "$SHEET_MAX" -eq 0 ] || first="$scrolled"
    sheet_add "$first"
    for ((i = SHEET_SCROLL; i < SHEET_SCROLL + room; i++)); do sheet_add "${body[$i]}"; done
    for ((i = 0; i < ${#foot[@]}; i++)); do sheet_add "${foot[$i]}"; done
}

group_chips() { # S|P|T|G -> the group's chips as JSON
    list_jq -c --arg g "$1" --argjson order "$SHEET_ORDER" "$STYLE_JQ_PR$FILTER_JQ"' chips($g; $f; $order)'
}

toggle_value() { # group, value
    filters_change "$(jq -cn --argjson f "$FILTER" --arg g "$1" --arg v "$2" "$STYLE_JQ_PR$FILTER_JQ"'
        $f | .hidden[$g | group_field] |= if any(.[]; . == $v) then . - [$v] else . + [$v] end')"
}

# T after a group letter: all of its chips ticked -> none; if not, all.
toggle_all() { # group
    filters_change "$(jq -cn --argjson f "$FILTER" --arg g "$1" --argjson chips "$(group_chips "$1")" "$STYLE_JQ_PR$FILTER_JQ"'
        ($g | group_field) as $k | $f | .hidden[$k] = (if (.hidden[$k] | length) > 0 then [] else [$chips[].v] end)')"
}

next_pr_view() { # any -> has PRs -> filter by PR -> has NO PRs -> any
    filters_change "$(jq -cn --argjson f "$FILTER" '$f | .pr = {any: "has", has: "state", state: "none", none: "any"}[.pr]')"
}

# A click on chip.<group>.<number>; chip.P.0 is the PR view.
chip_click() { # group.number
    local v
    PREFIX="" NOTE=""
    if [ "$1" = P.0 ]; then next_pr_view; return 0; fi
    v="$(group_chips "${1%.*}" | jq -r --argjson i "${1#*.}" '.[$i - 1].v // empty')"
    [ -z "$v" ] || toggle_value "${1%.*}" "$v"
}

# One key while the sheet is open: Esc, or a byte (empty: Enter). Letters in either case.
sheet_key() { # esc|char, the byte
    local k g bound v
    if [ "$1" = esc ]; then k=ESC
    else
        case "$2" in
            "") k=ENTER ;;
            [a-z]) k="$(printf '%s' "$2" | LC_ALL=C tr '[:lower:]' '[:upper:]')" ;;
            [A-Z0-9]) k="$2" ;;
            *) return 0 ;; # space and the rest do nothing: a pending letter stays
        esac
    fi
    # below the minimum height there is no sheet: only the keys that close it act
    if [ "$TOO_SHORT" -eq 1 ]; then case "$k" in ESC | ENTER | F) ;; *) return 0 ;; esac; fi
    bound="$TFOR" TFOR=""
    case "$k" in
        ESC) if [ -n "$PREFIX$bound" ]; then PREFIX="" NOTE=""; else close_sheet; fi
             return 0 ;;
        ENTER | F) close_sheet; return 0 ;;
    esac
    NOTE=""
    if [ -n "$bound" ] && [ "$k" = T ]; then
        TFOR="$bound" SHEET_FOLLOW="$bound"
        toggle_all "$bound"
        return 0
    fi
    if [ -z "$PREFIX" ]; then
        case "$k" in
            R) reset_filters ;;
            S | P | T | G) PREFIX="$k" SHEET_FOLLOW="$k" ;;
            *) NOTE="$k: not a filter key" ;;
        esac
        return 0
    fi
    g="$PREFIX" PREFIX=""
    [ "$k" != "$g" ] || [ "$k" = T ] || return 0
    if [ "$g" = P ]; then
        if [ "$k" = R ]; then
            next_pr_view
            if [ "$(jq -r .pr <<<"$FILTER")" = state ]; then TFOR=P SHEET_FOLLOW=P; fi
            return 0
        fi
        if [ "$(jq -r .pr <<<"$FILTER")" != state ]; then NOTE="first choose filter by PR: P R"; return 0; fi
    fi
    if [ "$k" = T ]; then
        TFOR="$g" SHEET_FOLLOW="$g"
        toggle_all "$g"
        return 0
    fi
    v="$(group_chips "$g" | jq -r --arg k "$k" 'first(.[] | select(.key == $k) | .v) // empty')"
    if [ -n "$v" ]; then toggle_value "$g" "$v"; else NOTE="$g $k: no such chord"; fi
}

# Write the view: a temporary file of its own, then a rename, so two panels never share one.
filters_save() {
    local file tmp
    file="$(filters_file)"
    if mkdir -p "${file%/*}" 2>/dev/null && tmp="$(mktemp "$file.XXXXXX" 2>/dev/null)"; then
        if printf '%s\n' "$FILTER" >"$tmp" 2>/dev/null && mv "$tmp" "$file" 2>/dev/null; then return 0; fi
        rm -f "$tmp"
    fi
    MSG="could not save the filters"
}

# Read the saved view. A file that fails any check gives the full default view, says so,
# and stays as it is until the user changes a filter.
filters_load() {
    local file out
    file="$(filters_file)"
    FILTER="$FILTER_DEFAULT"
    [ -e "$file" ] || return 0
    if out="$(jq -ces '
            def strings_only: type == "array" and all(.[]; type == "string");
            select(length == 1) | .[0]
            | select(type == "object" and .version == 1
                     and (.pr == "any" or .pr == "has" or .pr == "state" or .pr == "none")
                     and (.hidden | type == "object")
                     and (.hidden | (.sections | strings_only) and (.prStates | strings_only)
                          and (.patterns | strings_only) and (.repos | strings_only)))
            | {version, pr, hidden: (.hidden | {sections, prStates, patterns, repos})}' "$file" 2>/dev/null)"; then
        FILTER="$out"
    else
        MSG="saved filters not readable; showing all"
    fi
}
