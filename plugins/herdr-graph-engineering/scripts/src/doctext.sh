#!/usr/bin/env bash
# src/doctext.sh -- sourced by src/detailview.sh, after src/common.sh and src/style.sh;
# not run by itself. The text of the detail view's report and info tabs, wrapped to the
# pane, with every file path and web link in it clickable. Fixed jq rules: no model, no
# other tool.
#
# Report files and lane strings are not trusted. Control, direction and zero-width
# characters are removed before layout; wide characters become □, so one character is one
# column. Nothing in a file is run, followed or fetched. At most 256 KiB of a file is read.
#
# Both print {"g": [], "u": [row, ...]}, a row an array of [text, style, link].
# The variables are read by the scripts that source this file.
# shellcheck disable=SC2034

DOC_MAX=262144
# the summary gets this many lines of the file, and this many tenths of a second
DOC_MAX_LINES=2000 DOC_LIMIT=20

# clean: a string that is safe to lay out and print. A newline stays.
# shellcheck disable=SC2016
DOC_CLEAN_JQ='
    def class($ranges): "[" + ($ranges | map(if .[0] == .[1] then [.[0]] | implode else ([.[0]] | implode) + "-" + ([.[1]] | implode) end) | join("")) + "]";
    # controls but the newline; direction marks; zero-width and combining characters, which take no column
    def hidden: class([[1, 9], [11, 31], [127, 159], [173, 173], [768, 879], [1564, 1564], [6158, 6158],
        [8203, 8207], [8232, 8238], [8288, 8303], [8400, 8447], [65024, 65039], [65056, 65071], [65279, 65279],
        [65529, 65531], [917504, 917999]]);
    # East Asian wide and fullwidth, and the symbols a terminal draws as emoji
    def wide: class([[4352, 4447], [8986, 8987], [9001, 9002], [9193, 9196], [9200, 9200], [9203, 9203], [9725, 9726],
        [9748, 9749], [9800, 9811], [9855, 9855], [9875, 9875], [9889, 9889], [9898, 9899], [9917, 9918], [9924, 9925],
        [9934, 9934], [9940, 9940], [9962, 9962], [9970, 9971], [9973, 9973], [9978, 9978], [9981, 9981], [9989, 9989],
        [9994, 9995], [10024, 10024], [10060, 10060], [10062, 10062], [10067, 10069], [10071, 10071], [10133, 10135],
        [10160, 10160], [10175, 10175], [11035, 11036], [11088, 11088], [11093, 11093], [11904, 12350], [12353, 13311],
        [13312, 19903], [19968, 40959], [40960, 42191], [43360, 43391], [44032, 55203], [63744, 64255], [65040, 65049],
        [65072, 65135], [65280, 65376], [65504, 65510], [94176, 101631], [110576, 111359], [126980, 126980],
        [127183, 127183], [127374, 127374], [127377, 127386], [127488, 127743], [127744, 128591], [128640, 128767],
        [128992, 129003], [129292, 129535], [129648, 129791], [131072, 196605], [196608, 262141]]);
    def clean: tostring | gsub("\r\n?"; "\n") | gsub("\t"; "    ") | gsub(hidden; "") | gsub(wide; "□");
    # one line of a lane string
    def oneline: clean | gsub("\n"; " ");'

# A word is {t, s: style, l: link, sp: spaces before it}; a row is [[text, style, link]].
# shellcheck disable=SC2016
DOC_WRAP_JQ='
    def word($t; $s; $l; $sp): {t: $t, s: $s, l: $l, sp: $sp};
    def words($s; $l): [splits(" +") | select(. != "") | word(.; $s; $l; 1)];
    def wrap($n): ([$n, 1] | max) as $n
        | reduce .[] as $x ({rows: [], len: 0};
            ($x.t | length) as $k
            | (if .len == 0 then 0 else $x.sp end) as $sp
            | if (.rows | length) > 0 and .len + $sp + $k <= $n then
                (.rows[-1][-1] // ["", "", ""]) as $p
                | .rows[-1] += (if $sp > 0 then [[" " * $sp, $x.s, (if $p[2] == $x.l then $x.l else "" end)]] else [] end) + [[$x.t, $x.s, $x.l]]
                | .len += $sp + $k
              else reduce range(0; ([$k, 1] | max); $n) as $i (.;
                    ($x.t[$i:$i + $n]) as $c | .rows += [[[$c, $x.s, $x.l]]] | .len = ($c | length))
              end)
        | .rows;
    def textrow($t; $s): [[$t, $s, ""]];
    # words wrapped under a marker: the first row starts with it, the others as far in
    def hang($lead; $ls; $n): ($lead | length) as $l | wrap($n - $l) | to_entries
        | map([[(if .key == 0 then $lead else " " * $l end), $ls, ""]] + .value);'

# Which words are links: a http(s) URL; a path that starts at /, ./, ../ or ~/; a path with
# a / whose last part has an extension; a bare file name with an extension a lane writes.
# A trailing :line and #part are not part of the path.
# shellcheck disable=SC2016
DOC_LINK_JQ='
    def pathchars: test("^[\\p{L}\\p{N}_./~@+%=,-]+$");
    def bare: sub("#[^/]*$"; "") | sub("(:[0-9]+){1,2}:?$"; "");
    def ext: test("[^/.]\\.[A-Za-z][A-Za-z0-9]{0,7}$");
    def target:
        if test("^https?://[^\\s\"<>`]+$") then .
        else bare
          | if (pathchars | not) then ""
            elif test("^(\\.\\.?|~)/.*[\\p{L}\\p{N}_]") then .
            elif startswith("/") then (if test("^/[^/]+/[^/]") or ext then . else "" end)
            elif contains("/") then (if ext then . else "" end)
            elif test("^[\\p{L}\\p{N}_.-]*[\\p{L}\\p{N}_]\\.(md|markdown|txt|sh|json|yaml|yml|toml|html|htm|log|jq)$"; "i") then .
            else "" end
        end;
    # the target of a Markdown link: any other scheme and a link inside the page are none
    def mdtarget:
        if test("^https?://[^\\s\"<>`]+$") then .
        elif startswith("#") or test("^[A-Za-z][A-Za-z0-9+.-]*:") then ""
        else bare | if pathchars then . else "" end end;
    # one word, its brackets and punctuation split off a link
    def autoword($w; $s; $sp):
        ($w | capture("^(?<a>[(\\[{<\"\u201c\u2018\u0027]*)(?<c>.*?)(?<b>[)\\]}>\"\u201d\u2019\u0027.,;:!?]*)$")) as $p
        | ($p.c | target) as $l
        | if $l == "" then [word($w; $s; ""; $sp)]
          else (if $p.a != "" then [word($p.a; $s; ""; $sp), word($p.c; $s; $l; 0)] else [word($p.c; $s; $l; $sp)] end)
             + (if $p.b != "" then [word($p.b; $s; ""; 0)] else [] end) end;
    def autowords($s): [splits(" +") | select(. != "") | autoword(.; $s; 1)[]];
    def unmark: gsub("\\*\\*"; "") | gsub("`"; "");
    def mdlink: "!?\\[(?<t>[^\\[\\]]*)\\]\\((?<u>(?:[^()\\s]|\\([^()\\s]*\\))*)(?:\\s+\"[^\"]*\")?\\)";
    # a line of Markdown as words: a link shows its text only; ** and backticks go
    def inline($s):
        . as $line
        | [splits(mdlink)] as $plain
        | [match(mdlink; "g") | {t: .captures[0].string, u: .captures[1].string}] as $links
        | [range(0; $plain | length) as $i
           | ({x: ($plain[$i] | unmark), l: null}),
             (if $i < ($links | length) then {x: ($links[$i].t | unmark), l: ($links[$i].u | mdtarget)} else empty end)]
        | map(select(.x != ""))
        | reduce .[] as $piece ({out: [], space: true};
            ($piece.x | if $piece.l == null then autowords($s) else words($s; $piece.l) end) as $ws
            | (if .space or ($piece.x | startswith(" ")) then 1 else 0 end) as $sp
            | .out += (if ($ws | length) > 0 then [$ws[0] + {sp: $sp}] + $ws[1:] else [] end)
            | .space = ($piece.x | endswith(" ")))
        | .out;'

# The summary of a report, fixed rules: the title and all text up to the second "## "
# heading (the introduction and the first section), at most 40 rows; then the later
# headings. Front matter and one-line comments are skipped. input: the file (jq -R -s).
# shellcheck disable=SC2016
DOC_SUMMARY_JQ='
    def cutrow($n): reduce .[] as $p ({at: 0, out: []};
            if .at >= $n then .over = true else
              ($p[0][0:$n - .at]) as $t | .over = (.over or ($t | length) < ($p[0] | length))
              | .out += [[$t, $p[1], $p[2]]] | .at += ($t | length) end)
        | if .over then (.out | .[-1][0] |= .[0:-1]) + [["…", "grey", ""]] else .out end;
    def cuttext($n): if length <= $n then . else .[0:$n - 1] + "…" end;
    # a code line keeps its spaces; its paths and URLs are links
    def coderow: [["  ", "grey", ""]] + [scan(" +|[^ ]+") | if startswith(" ") then [., "grey", ""]
        else autoword(.; "grey"; 0)[] | [.t, "grey", .l] end];
    def cells: sub("^\\s*\\|"; "") | sub("\\|\\s*$"; "") | [splits("(?<!\\\\)\\|") | sub("^\\s+"; "") | sub("\\s+$"; "") | inline("plain")];
    def celltext: reduce .[] as $x (""; . + (if . == "" then "" else " " * $x.sp end) + $x.t);
    def cellrow: wrap(1000000)[0] // [];
    # aligned columns when they fit, else a wrapped item for each row: "• head: cell · ..."
    def table:
        map(select(test("^\\s*\\|[\\s:|-]*-[\\s:|-]*\\|\\s*$") | not) | cells) as $d
        | if ($d | length) == 0 then [] else
          ($d[0] | length) as $nc
          | [range(0; $nc) as $c | [$d[] | (.[$c] // []) | celltext | length] | max] as $cw
          | if ($cw | add // 0) + 2 * ($nc - 1) <= $w then
              $d | to_entries | map(.key as $i | .value as $row
                | [range(0; $nc) as $c | ($row[$c] // []) as $cell
                   | ($cell | cellrow | if $i == 0 then map([.[0], "bold", .[2]]) else . end)[],
                     (if $c < $nc - 1 then [" " * ($cw[$c] - ($cell | celltext | length) + 2), "plain", ""] else empty end)])
            else
              [$d[1:][] as $row
               | [range(0; $nc) as $c
                  | (if $c > 0 then [word("·"; "grey"; ""; 1)] else [] end)[],
                    (($d[0][$c] // []) | celltext | words("grey"; "") | if length > 0 then .[-1].t += ":" else . end)[],
                    ($row[$c] // [])[]]
               | hang("• "; "plain"; $w)[]]
            end
          end;
    def block:
        if .k == "code" then
            (if .lang == "mermaid" then [textrow(("[mermaid block, \(.l | length) lines: not drawn]" | cuttext($w)); "grey")]
             else (.l[0:8] | map(coderow | cutrow($w)))
                + (if (.l | length) > 8 then [textrow(("  … \((.l | length) - 8) more code lines" | cuttext($w)); "grey")] else [] end) end)
        elif .k == "table" then (.l | table)
        else .l[0] as $t
          | if ($t | test("^\\s*$")) then [[]]
            elif ($t | test("^#{1,6} ")) then ($t | sub("^#+ +"; "") | inline("head") | wrap($w))
            elif ($t | test("^\\s*([-*+]|[0-9]+\\.) ")) then
                ($t | capture("^(?<i>\\s*)(?<m>[-*+]|[0-9]+\\.) +(?<x>.*)$")) as $m
                | $m.x | inline("plain")
                | hang((" " * ([($m.i | length), 6] | min)) + (if ($m.m | test("^[0-9]")) then $m.m else "•" end) + " "; "plain"; $w)
            elif ($t | test("^>")) then ($t | sub("^> ?"; "") | inline("grey") | hang("│ "; "grey"; $w))
            else ($t | inline("plain") | wrap($w)) end
        end;
    clean | split("\n")
    | (if .[0] == "---" then (.[1:] | index("---")) as $e | if $e != null then .[$e + 2:] else . end else . end)
    | reduce .[] as $line ({out: [], fence: null};
        if .fence != null then
            (if ($line | test("^\\s*(```|~~~)\\s*$")) then .out += [.fence] | .fence = null else .fence.l += [$line] end)
        elif ($line | test("^\\s*(```|~~~)")) then
            .fence = {k: "code", lang: ($line | sub("^\\s*(```|~~~)\\s*"; "") | split(" ")[0] // ""), l: []}
        elif ($line | test("^\\s*<!--.*-->\\s*$")) then .
        elif ($line | test("^\\s*\\|.*\\|\\s*$")) then
            (if (.out[-1].k // "") == "table" then .out[-1].l += [$line] else .out += [{k: "table", l: [$line]}] end)
        else .out += [{k: "text", l: [$line | gsub("<!--.*?-->"; "")]}] end)
    | (if .fence != null then .out + [.fence] else .out end) as $b
    | [$b | to_entries[] | select(.value.k == "text" and (.value.l[0] | test("^## "))) | .key] as $h2
    | (if ($h2 | length) >= 2 then $h2[1] else ($b | length) end) as $end
    | ([$b[0:$end][] | block[]]
       | reduce .[] as $r ([]; if ($r | length) == 0 and (length == 0 or (.[-1] | length) == 0) then . else . + [$r] end)
       | if length > 0 and (.[-1] | length) == 0 then .[:-1] else . end) as $body
    | [$b[$end:][] | select(.k == "text" and (.l[0] | test("^#{1,3} "))) | .l[0] | capture("^(?<h>#+) +(?<t>.*)$")
       | textrow(((if (.h | length) > 2 then "    " else "  " end) + (.t | inline("grey") | celltext) | cuttext($w)); "grey")] as $rest
    | $body[0:40]
      + (if ($body | length) > 40 then [textrow(("… \(($body | length) - 40) more rows: [open]" | cuttext($w)); "grey")] else [] end)
      + (if ($rest | length) > 0 then [[], textrow("Other sections:"; "bold")] + $rest[0:20]
         + (if ($rest | length) > 20 then [textrow("  … \(($rest | length) - 20) more"; "grey")] else [] end) else [] end)'

doc_note() { # text, width
    jq -cn --arg t "$1" --argjson w "$2" "$DOC_CLEAN_JQ$DOC_WRAP_JQ"'
        {g: [], u: ($t | oneline | words("grey"; "") | wrap($w))}'
}

# The report tab: "node: path (1/2)", then the file's summary or why there is none.
doc_report() { # node, recorded path, absolute path, "k/n", width
    local why="" size=0 link=""
    if [ ! -e "$3" ] && [ ! -L "$3" ]; then
        why="The file is gone: $2"
    else
        link="$3"
        if [ -L "$3" ] || [ ! -f "$3" ] || [ ! -r "$3" ]; then
            why="Cannot show this file: not a regular file"
        else
            size="$(wc -c <"$3")"
        fi
    fi
    # shellcheck disable=SC2016
    local program="$DOC_CLEAN_JQ$DOC_WRAP_JQ$DOC_LINK_JQ"'
        def head: [word(($node | oneline) + ":"; "bold"; ""; 1), word($ref | oneline; "plain"; $link; 1), word("(\($count))"; "grey"; ""; 1)] | wrap($w);'
    # shellcheck disable=SC2016
    if [ -n "$why" ]; then
        jq -cn --arg node "$1" --arg ref "$2" --arg link "$link" --arg count "$4" --argjson w "$5" --arg why "$why" "$program"'
            {g: [], u: (head + [[]] + ($why | oneline | words("grey"; "") | wrap($w)))}'
    else
        gv_cache
        local note="" sum slow
        head -c "$DOC_MAX" "$3" >"$GV_CACHE/doc.cap"
        head -n "$DOC_MAX_LINES" "$GV_CACHE/doc.cap" >"$GV_CACHE/doc.in"
        if [ "$(wc -c <"$GV_CACHE/doc.in")" -lt "$(wc -c <"$GV_CACHE/doc.cap")" ]; then
            note="Only the first $DOC_MAX_LINES lines are shown."
        elif [ "$size" -gt "$DOC_MAX" ]; then
            note="Only the first 256 KiB are shown."
        fi
        # a text that was too slow is not tried again; a changed text has another sum
        sum="$(cksum <"$GV_CACHE/doc.in")"
        slow="$GV_CACHE/doc-slow-${sum%% *}-${sum##* }"
        if [ ! -f "$slow" ]; then
            run_limited "$DOC_LIMIT" "$GV_CACHE/doc.in" "$GV_CACHE/doc.out" \
                jq -R -s -c --arg node "$1" --arg ref "$2" --arg link "$link" --arg count "$4" --argjson w "$5" --arg note "$note" "$program"'
                def summary: '"$DOC_SUMMARY_JQ"';
                . as $file | {g: [], u: (head + [[]]
                    + (if $note != "" then ($note | words("red"; "") | wrap($w)) + [[]] else [] end)
                    + ($file | summary))}'
            case $? in
                0) cat "$GV_CACHE/doc.out"; return 0 ;;
                124) echo "The summary takes too long to build: [open] shows the file." >"$slow" ;;
                *) echo "Cannot build a summary: [open] shows the file." >"$slow" ;;
            esac
        fi
        jq -cn --arg node "$1" --arg ref "$2" --arg link "$link" --arg count "$4" --argjson w "$5" --arg why "$(cat "$slow")" "$program"'
            {g: [], u: (head + [[]] + ($why | words("grey"; "") | wrap($w)))}'
    fi
}

# The info tab: what the old detail popup showed, and the lane's pull requests.
doc_info() { # lane JSON, width
    # shellcheck disable=SC2016
    jq -c --argjson w "$2" "$DOC_CLEAN_JQ$DOC_WRAP_JQ$DOC_LINK_JQ$STYLE_JQ_MARK$STYLE_JQ_PR$FILTER_JQ"'
        def field($k; $v): ($v | oneline | autowords("plain")) | hang($k + " " * (8 - ($k | length)); "grey"; $w)[];
        def heading($t): [], textrow($t; "bold");
        def state: if .status == "done" and .result == "changes" then "changes" else .status end;
        {g: [], u: [
            field("type"; .pattern // ""),
            field("status"; "\(.status // "") · \(.section | title_of)"),
            field("idea"; .idea // ""),
            (if (.branch // "") != "" then field("branch"; .branch) else empty end),
            (if (.gate // "") != "" then field("gate"; .gate) else empty end),
            heading("nodes"),
            (.nodes[]
             | ([word(.node | oneline; "plain"; ""; 1), word(mark; state; ""; 1),
                 word(.status + (if .result != "" then " " + .result else "" end) | oneline; "grey"; ""; 2)]
                + (if .retries > 0 then [word("retries \(.retries)"; "grey"; ""; 2)] else [] end)
                + ((.ref | oneline | autowords("grey")) | if length > 0 then [.[0] + {sp: 2}] + .[1:] else . end))
             | wrap($w - 2) | to_entries[] | if .key == 0 then .value else [["  ", "plain", ""]] + .value end),
            (if .question != "" then [], ("? " + .question | oneline | autowords("red") | wrap($w)[]) else empty end),
            (if (.prs | length) > 0 then heading("pull requests"),
                (.prs[] | ([word("●"; "plain"; ""; 1), word("#\(.number)"; "plain"; ""; 1), word(prword; "grey"; ""; 1)]
                   + [word(.url | oneline; "grey"; (.url | oneline | target); 2)]) | wrap($w)[]) else empty end),
            heading("history"),
            (.recent[] | oneline | autowords("grey") | hang("  "; "grey"; $w)[])
        ]}' <<<"$1"
}
