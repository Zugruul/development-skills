#!/usr/bin/env bash
# src/filters.sh -- sourced by panel.sh; not run by itself.
# The panel's filters: the one section list, which lanes pass, and the saved file.
# bash 3.2, jq. The jq text needs STYLE_JQ_PR (src/style.sh) before it.
# The variables are read by the scripts that source this file.
# shellcheck disable=SC2034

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
        {id: "merging", name: "merging", title: "MERGING", key: "M"},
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
