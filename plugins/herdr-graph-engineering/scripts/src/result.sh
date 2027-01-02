#!/usr/bin/env bash
# src/result.sh -- sourced by the scripts one level up; not run by itself.
# What an agent finished with, read strictly, as a claim: {kind: result|step|none, result, ref,
# name, line}. A claim is never proof; the orchestrator checks the evidence before it records.
# A result is pass, changes (a reviewer's verdict), fail, question, or (the browser check)
# blocked or skipped, which the orchestrator records as a skip (--by blocked, --by agent). A pass may add the pull
# request an implementer opened after its commit: ref is then "<commit> <url>".
# Only a line that IS the protocol line counts: it starts with NODE (after spaces, a known
# bullet, or one pair of backticks around the whole line), so a quote, an example in prose or
# the brief's template never matches. Text after two or more spaces is screen decoration.
# The variables are read by the scripts that source this file.
# shellcheck disable=SC2016,SC2034

# the files an agent names with its ask (its FILE: lines)
# shellcheck source-path=SCRIPTDIR source=files.sh
. "${BASH_SOURCE[0]%/*}/files.sh"
# shellcheck source-path=SCRIPTDIR source=askwords.sh
. "${BASH_SOURCE[0]%/*}/askwords.sh"

CLAIM_JQ='
    def nothing: {kind: "none", result: "", ref: "", name: "", line: ""};
    def lineclaim($node):
        . as $raw
        | (sub("^\\s+"; "") | sub("^[⏺●•◦▪⬤]\\s*"; "") | sub("\\s+$"; "")
           | (if test("^`[^`]*`$") then .[1:-1] else . end) | sub("\\s{2,}.*$"; "")) as $l
        | ( [$l | capture("^NODE " + $node + " RESULT: (?<result>pass)( (?<ref>[^\\s<>\"`]+( https?://[^\\s<>\"`]+)?))?$") | . + {kind: "result"}]
          + [$l | capture("^NODE " + $node + " RESULT: (?<result>changes|question|blocked|skipped)( (?<ref>[^\\s<>\"`]+))?$") | . + {kind: "result"}]
          + [$l | capture("^NODE " + $node + " RESULT: (?<result>fail)( (?<ref>[^<>\"`]+))?$") | . + {kind: "result"}]
          + [$l | capture("^NODE " + $node + " STEP: (?<name>[A-Za-z0-9_.-]+) (?<result>pass|fail|question)( (?<ref>[^\\s<>\"`]+))?$") | . + {kind: "step"}] )
        | if length == 0 then empty else (nothing + (.[0] | with_entries(.value //= "")) + {line: $l}) end;'

# An ask in plain text: what an agent that settled without a question dialog or a RESULT line
# asks the user. askof reads one turn (an array of lines: the screen's last turn, or a final
# message) and gives {at, text} or null. Only the end of the turn counts:
#   a marker line `NEED <WHAT>: ...`, `ASK: ...` or `QUESTION: ...` (upper case, at the start of
#   the line, after a bullet) whose paragraph is the last of the turn (only decoration or a
#   protocol line after it), with the lines of that paragraph;
#   or its last line ending in "?", with its paragraph (4 lines at most).
# Tool output is never the agent's text: a tool call's line, its first output line (claude `⎿`,
# codex `└`) and the indented lines under it, up to the next bullet, prompt or unindented line.
# A template (`NEED <WHAT>:`), a quote in prose and a question in the middle of the turn are none.
# The files the ask is about stand on lines of their own, `FILE: LABEL | PATH` (references/file-refs.md),
# anywhere in the turn: the turn is read as if they were not there. A terminal may wrap a path: on a
# screen the lines under it (3 at most) give the other readings, the longest first, and only the lines of
# the reading that exists go with it (src/files.sh file_marks). A final message is never wrapped. Every
# other line stays a word of the agent.
# A RESULT question line says that the agent asks: without an ask at the end of the turn, its last
# marker line anywhere in the turn is the ask (asked_of).
ASK_JQ="$ASK_WORDS_JQ"'
    def ask_deco: test("^\\s*$") or test("───") or test("^\\s*[✻✽✶✳✢✦∗]\\s") or test("^\\s*[│╭╰]");
    def ask_body: sub("^\\s+"; "") | sub("^[⏺●•◦▪⬤]\\s*"; "") | gsub("\\*\\*"; "") | sub("\\s+$"; "");
    def ask_marker: ask_body | test("^(NEED|ASK|QUESTION)( [A-Z][A-Z0-9_-]*)*:\\s+\\S");
    def ask_protocol: ask_body | sub("^`"; "") | test("^NODE \\S+ (RESULT|STEP):");
    def ask_file: ask_body | test("^FILE:\\s+\\S");
    def ask_text: map(ask_body) | join(" ") | gsub("\\s+"; " ") | .[0:300];
    def ask_tools: # the indexes of the lines of tool calls in a list of lines
        . as $t
        | reduce range(0; $t | length) as $i ({in: false, prev: null, out: []};
            $t[$i] as $x
            | if ($x | test("^\\s*[⎿└]")) then
                  .in = true
                  | .out += [$i] + (if .prev != null and ($t[.prev] | test("^\\s*[⏺●•]")) then [.prev] else [] end)
              elif ($x | test("^\\s*$")) then .
              elif ($x | test("^\\s*[⏺●•◦▪⬤❯›]")) or ($x | test("^\\S")) then .in = false
              elif .in then .out += [$i]
              else . end
            | if ($x | test("\\S")) then .prev = $i else . end)
        | .out;
    def plain: gsub("\u001b\\[[0-9;?]*[A-Za-z]"; "");
    def file_lines($wrapped): # the FILE: lines of a text, {at, miss, raw: the readings {n: lines under it, text}}
        map(plain) as $t
        | ($t | ask_tools) as $tool
        | def tool($i): any($tool[]; . == $i);
          def rest($i): $t[$i] | (ask_deco or ask_protocol or ask_marker or ask_file or test("^\\s*[⏺●•◦▪⬤❯›]|\\?\\s*$") or tool($i)) | not;
          [range(0; $t | length) as $i | select($t[$i] | ask_file) | select(tool($i) | not)
           | (if $wrapped then [range($i + 1; [$i + 4, ($t | length)] | min)] else [] end) as $under
           | ([$under[] | select(rest(.) | not)] | first // ($i + 1 + ($under | length))) as $end
           | ([$t[$i] | ask_body | sub("^FILE:\\s+"; "")] + [$t[$i + 1:$end][] | ask_body]) as $p
           | {at: $i,
              # of a path that is nowhere: the lines under it that can only be its rest (one word, with a / or an extension)
              miss: ([range(1; $p | length) | select($p[.] | test("^\\S*(/\\S*|\\.[A-Za-z0-9]+)$") | not)] | first // ($p | length) | . - 1),
              raw: [range($p | length; 0; -1) as $n | {n: ($n - 1), text: ($p[:$n] | join(""))}, (select($n > 1) | {n: ($n - 1), text: ($p[:$n] | join(" "))})]}];
    def turn($marks; $a; $b): # the lines from $a to before $b, as if its FILE: lines were not there
        [range($a; $b) as $i | select(any($marks[]; .at <= $i and $i <= .at + .n) | not) | .[$i] | plain];
    def with_files($marks; $a; $b):
        (reduce ($marks[] | select(.at >= $a and .at < $b) | .file | values) as $f ([]; if any(.[]; .path == $f.path) then . else . + [$f] end)) as $f
        | if ($f | length) > 0 then . + {files: $f} else . end;
    # the ask at marker $m, up to $e: with the marker lines right before it (only their own lines and blank ones
    # between) they are several asks, numbered in order. A data request stands alone
    def asks_at($m; $e; $tool):
        . as $t
        | (reduce ([range(0; $m) | . as $i | select(($t[$i] | ask_marker) and (any($tool[]; . == $i) | not))] | reverse[]) as $i ({on: true, at: [$m]};
              if .on and ([range($i + 1; .at[0]) | select(($t[.] | ask_protocol) or (. as $x | any($tool[]; . == $x)))] | length) == 0
                 and ([$t[$i + 1:.at[0]][] | ask_deco] | (index(true) // length) as $b | all(.[$b:][]; .))
              then .at = [$i] + .at else .on = false end) | .at) as $at
        | (if any($at[]; $t[.] | ask_body | test("^NEED DATA:")) then [$m] else $at end) as $at
        | [range(0; $at | length) as $k | $t[$at[$k]:($at[$k + 1] // $e)] | map(select(ask_deco | not)) | ask_text] | number_asks;
    def askof:
        . as $t
        | ($t | ask_tools) as $tool
        | def tool($i): any($tool[]; . == $i);
          def stop($i): ($t[$i] | ask_deco) or ($t[$i] | ask_protocol) or tool($i);
          [range(0; $t | length) | select(($t[.] | ask_deco | not) and (tool(.) | not))] as $c
        | if ($c | length) == 0 then null else
            ([$c[-8:][] | select($t[.] | ask_marker)] | last) as $m
            | (if $m == null then null else
                  ([range($m + 1; $t | length) | select(stop(.))] | first // ($t | length)) as $e
                  | if all(range($e; $t | length); ($t[.] | ask_deco) or ($t[.] | ask_protocol))
                    then {at: $m, text: ($t | asks_at($m; $e; $tool))} else null end
              end) as $mk
            | if $mk != null then $mk
              elif ($c[-1] as $l | all(range($l + 1; $t | length); ($t[.] | ask_deco) or ($t[.] | ask_protocol)))
                   and ($t[$c[-1]] | ask_body | sub("[*_`)\\]]+$"; "") | test("\\?$")) then
                  $c[-1] as $l
                  | ([range($l - 1; ([$l - 4, -1] | max); -1) | select(($t[.] | ask_deco) or tool(.))] | first // ([$l - 4, -1] | max)) as $b
                  | {at: $l, text: ($t[$b + 1:$l + 1] | ask_text)}
              else null end
          end;
    def asked_of:
        . as $t | ($t | askof) as $a
        | if $a != null then $a else
            ($t | ask_tools) as $tool
            | ([range(0; $t | length) as $i | select(any($tool[]; . == $i) | not) | select($t[$i] | ask_marker) | $i] | last) as $m
            | if $m == null then null else
                ([range($m + 1; $t | length) | . as $i | select(($t[$i] | ask_deco) or ($t[$i] | ask_protocol) or any($tool[]; . == $i) or ($t[$i] | test("^\\s*[⏺●•◦▪⬤]")))] | first // ($t | length)) as $e
                | {at: $m, text: ($t | asks_at($m; $e; $tool))} end
          end;
    def askclaim: nothing + {kind: "question", result: "question", ref: .text, ask: .text, line: ""};'

# agy_prompts SCREEN: the screen, with the prompts and the input box of agy as "❯": agy shows a ">" at
# the start of a line right under a rule. A ">" elsewhere is a quote and stays.
agy_prompts() {
    case $'\n'"$1" in *$'\n>'*) ;; *) printf '%s' "$1"; return 0 ;; esac
    printf '%s\n' "$1" | awk '{ if (rule && /^>( |$)/) sub(/^>/, "❯"); rule = ($0 ~ /^──────────/); print }'
}

# The last protocol line anywhere in a screen. A question line followed by a newer prompt (the
# user's or the orchestrator's, "❯ text" or "› text") was already answered: it is nothing. The
# last prompt on a screen is its input box (empty, a placeholder or a draft), never a newer one.
# The last turn (after the newest prompt with text, from the first line the agent wrote there)
# may end with an ask in plain text (askof): with no protocol line in that turn it is a question
# claim {kind: question, ref: the asked text}; a RESULT question line of that turn carries it as
# "ask". A turn with no line of the agent's (a brief echoed in the prompt) has no ask.
screen_claim() { # node, text
    local marks
    set -- "$1" "$(agy_prompts "$2")"
    marks="$(file_marks "$2" true)"
    printf '%s' "$2" | jq -Rsc --arg n "$1" --argjson marks "${marks:-[]}" "$CLAIM_JQ$ASK_JQ"'
        def asked: test("^ ?[❯›][\\s ]+[^\\s ]");
        split("\n") as $lines
        | ([range(0; $lines | length) as $i | $lines[$i] | lineclaim($n) | {at: $i, claim: .}] | last) as $hit
        | [range(0; $lines | length) as $i | select($lines[$i] | test("^ ?[❯›]")) | $i] as $prompts
        | ($prompts | last // ($lines | length)) as $box
        | ([$prompts[:-1][] | select($lines[.] | asked)] | last) as $newest
        | (if $newest == null then 0
           else [range($newest + 1; $box) | select($lines[.] | test("^\\s*[⏺●•○]"))] | first // $box end) as $start
        | if $hit != null and $hit.at >= $start and $hit.at < $box then
              if $hit.claim.result == "question" then
                  ($lines | turn($marks; $start; $hit.at) | asked_of) as $a
                  | $hit.claim + (if $a != null then {ask: $a.text} else {} end) | with_files($marks; $start; $hit.at)
              else $hit.claim end
          else
              ($lines | turn($marks; $start; $box) | askof) as $a
              | if $a != null then $a | askclaim | with_files($marks; $start; $box)
                elif $hit == null then nothing
                elif $hit.claim.result == "question"
                     and any($prompts[:-1][]; . > $hit.at and ($lines[.] | asked)) then nothing
                else $hit.claim end
          end'
}

# screen_ask SCREEN: what the agent asks in the turn its screen shows, also while it still works (its
# report command runs after it wrote its ask): {ask?, files?}
screen_ask() {
    local marks
    set -- "$(agy_prompts "$1")"
    marks="$(file_marks "$1" true)"
    printf '%s' "$1" | jq -Rsc --argjson marks "${marks:-[]}" "$CLAIM_JQ$ASK_JQ"'
        split("\n") as $lines
        | ([range(0; $lines | length) as $i | select($lines[$i] | test("^ ?[❯›]")) | $i]) as $prompts
        | ($prompts | last // ($lines | length)) as $box
        | (([$prompts[:-1][] | select($lines[.] | test("^ ?[❯›][\\s ]+[^\\s ]"))] | last) // -1) as $newest
        | ([range($newest + 1; $box) | select($newest < 0 or ($lines[.] | test("^\\s*[⏺●•○]")))] | first // $box) as $start
        | ($lines | turn($marks; $start; $box) | asked_of) as $a
        | if $a == null then {} else {ask: $a.text} | with_files($marks; $start; $box) end'
}

# same_ask A B: 0 when both are one ask, as the readers above write it (no bold, one space, 300 characters), or
# when one holds each ask of the other (report.sh gave them with their options and numbers)
same_ask() {
    jq -ne --arg a "$1" --arg b "$2" "$CLAIM_JQ$ASK_JQ"'
        def one: ask_body | gsub("\\s+"; " ");
        def each: [one | splits("(^| )\\([0-9]+\\) ") | select(. != "") | .[0:300]];
        def holds($x; $y): ($y | each) as $p | ($p | length) > 0 and all($p[]; . as $q | $x | one | contains($q));
        holds($a; $b) or holds($b; $a)' >/dev/null 2>&1
}

# file_ask PATH: the question that a report holds, for an agent that gave only its path (an old brief, another
# client): the part under a heading such as "Question", "Open questions" or "For the owner", else each paragraph
# that ends with "?" or is a NEED line. Several are numbered. It is data: at most 200000 bytes are read, code
# blocks and control characters go, 9 asks of 300 characters and 1200 in all. A text like a secret gives nothing
file_ask() {
    local out
    case "$1" in /*) ;; *) return 0 ;; esac
    [ -f "$1" ] && [ -r "$1" ] || return 0
    out="$(head -c 200000 "$1" | jq -Rrs "$ASK_WORDS_JQ"'
        def clean: gsub("\u001b\\[[0-9;?]*[A-Za-z]"; "") | gsub("[\\p{Cc}\\p{Cf}]"; "");
        def head: capture("^#{1,6}\\s+(?<t>.*)$") // capture("^\\*\\*(?<t>[^*]+)\\*\\*:?\\s*$") // null | if . == null then null else .t end;
        def asks_head: test("^[\\s0-9.)*]*((the|my|an?|your)\\s+)?((open|unresolved)\\s+)?questions?\\b[^?]*$|^[\\s0-9.)*]*for the (owner|user)\\b"; "i");
        # a list item, and its text without its marks (their patterns stand outside the reduce: tests/section-lint.sh)
        def is_item: test("^\\s*([-*+]|[0-9]{1,2}[.)])\\s");
        def item_text: sub("^[\\s>]*(([-*+]|[0-9]{1,2}[.)])\\s+)?(\\[[ xX]\\]\\s+)?"; "") | gsub("\\*\\*|`"; "") | sub("\\s+$"; "");
        # blocks: {h: a heading, or null; t: the text of a paragraph or a list item, on one line}
        ([split("\n")[] | sub("\r$"; "") | clean] as $ls | reduce $ls[] as $l ({code: false, new: true, out: []};
            if $l | test("^\\s*(```|~~~)") then .code |= not | .new = true
            elif .code then .
            elif $l | test("^\\s*$") then .new = true
            elif ([$l | head] | first // null) != null then .out += [{h: ($l | head), t: ""}] | .new = true
            else ($l | is_item) as $item
                | ($l | item_text) as $x
                | if .new or $item then .out += [{h: null, t: $x}] | .new = false else .out[-1].t += " " + $x end
            end) | .out) as $b
        | ([range(0; $b | length) | select($b[.].h != null and ($b[.].h | asks_head))] | first) as $q
        | (if $q == null then [] else
              ([range($q + 1; $b | length) | select($b[.].h != null)] | first // ($b | length)) as $e
              | [$b[$q + 1:$e][].t]
              | if any(.[]; test("\\?")) then
                    # a line with no question mark belongs to the ask before it: its options, its reason
                    reduce .[] as $t ({out: [], lead: ""};
                        if $t | test("\\?") then .out += [.lead + $t] | .lead = ""
                        elif (.out | length) > 0 then .out[-1] += " " + $t else .lead += $t + " " end) | .out
                elif length > 0 then [join(" ")] else [] end
          end) as $part
        | (if ($part | length) > 0 then $part
           else [$b[] | select(.h == null) | .t | select(test("\\?[)\"_]*$") or test("^NEED [A-Z]+: \\S"))] end)
        | map(select(only_path | not) | .[0:300]) | .[:9] | number_asks | .[0:1200]' 2>/dev/null)" || return 0
    [ -z "$out" ] || looks_secret "$out" || printf '%s' "$out"
}

# claim_words CLAIM LANE-JSON: the claim; a question with no words gets those of the file it names (file_ask).
# The file of a lane with a data mark is not read (references/data-rules.md)
claim_words() {
    local ref ask
    ref="$(jq -r "$ASK_WORDS_JQ"'select(.result == "question" and ask_words == "") | if (.ref // "") != "" then .ref else .ask // "" end' <<<"$1" 2>/dev/null)" || ref=""
    if [ -n "$ref" ] && jq -e '((.data.tags // []) | length) == 0' >/dev/null 2>&1 <<<"$2"; then
        ask="$(file_ask "$ref")"
        if [ -n "$ask" ]; then jq -c --arg a "$ask" '.ask = $a' <<<"$1"; return 0; fi
    fi
    printf '%s\n' "$1"
}

# The text of `herdr agent read`: plain text, or the text field of a JSON answer.
screen_of() { # agent [source] [lines]
    local out
    out="$(hx agent read "$1" --source "${2:-recent-unwrapped}" --lines "${3:-120}" 2>/dev/null)" || return 0
    if jq -e 'type == "object"' >/dev/null 2>&1 <<<"$out"; then
        jq -r '((.result | objects) // {}) as $r | [$r.text, $r.content, $r.output] | map(strings) | .[0] // ""' <<<"$out"
    else
        printf '%s\n' "$out"
    fi
}

# What a final message (a Stop hook has it) claims: its last non-empty line when that is a
# protocol line (a RESULT question line carries the ask above it as "ask"), else an ask in plain
# text at its end (askof) as a question claim, else nothing.
message_claim() { # node, message
    local marks
    marks="$(file_marks "$2" false)"
    printf '%s' "$2" | jq -Rsc --arg n "$1" --argjson marks "${marks:-[]}" "$CLAIM_JQ$ASK_JQ"'
        split("\n") as $lines
        | ([range(0; $lines | length) | select($lines[.] | test("\\S"))] | last) as $l
        | (if $l == null then null else [$lines[$l] | lineclaim($n)] | .[0] end) as $hit
        | if $hit != null and $hit.result == "question" then
              ($lines | turn($marks; 0; $l) | asked_of) as $a
              | $hit + (if $a != null then {ask: $a.text} else {} end) | with_files($marks; 0; $l)
          elif $hit != null then $hit
          else ($lines | length) as $end
              | ($lines | turn($marks; 0; $end) | askof) as $a
              | if $a != null then $a | askclaim | with_files($marks; 0; $end) else nothing end end'
}

# Whether an idle agent's screen says work of its own still runs in the background. Only the
# client's own status lines count, never the transcript:
#   claude    the footer under the input box ("1 shell"), or the spinner line right above it
#             ("2 shells still running", "Waiting for 1 background agent")
#   codex     "N background terminal(s) running · /ps to view" among the last lines
#   agy       "N task(s)" or "N subagent(s)" in the footer, the last line (Herdr says idle while agy
#             waits for its own subagent), or a text that waits in its queue (agy_queue)
# No status text is known for other clients: for them nothing is background work.
background_work() { # client kind, screen text -> 0 when it does
    printf '%s' "$2" | jq -Rse --arg kind "$1" '
        def rule: test("^[\\s╭╰─]*───");
        [split("\n")[] | gsub("\u001b\\[[0-9;?]*[A-Za-z]"; "") | select(test("\\S"))] as $l
        | if $kind == "claude" then
              ([range(1; $l | length) as $i | select(($l[$i] | test("^\\s*[❯›]")) and ($l[$i - 1] | rule)) | $i] | last) as $box
              | $box != null
                and (any($l[$box + 1:][]; test("\\b[0-9]+ (shells?|bashes|monitors?|background (tasks?|agents?|shells?))\\b"))
                     or any($l[([$box - 4, 0] | max):$box - 1][];
                            test("^\\s*[✻✽✶✳✢✦∗*·].*\\b[0-9]+ (shells?|monitors?|background (tasks?|agents?|shells?|commands?))\\b")))
          elif $kind == "codex" then
              any($l[-8:][]; test("^\\s*[0-9]+ background terminals? running · /ps"))
          elif $kind == "agy" then
              ($l[-1] // "" | test("(^|\\s)[1-9][0-9]* (tasks?|subagents?)\\b"))
                or any($l[-12:][]; test("^\\s*Press up to edit queued messages"))
          else false end' >/dev/null 2>&1
}

# agy_box SCREEN: 0 when agy shows its input box, or when nothing could be read of the screen. The box is
# at the bottom: a ">" right under a rule (a "❯" is the prompt of a shell), only the indented lines of a
# draft, a closing rule, the list of its running tasks with a rule of its own (if any), then at most two
# footer lines. An earlier prompt in the transcript has the same ">" under a rule, but the answer follows it; a menu item or an answer after the closing rule is no footer
agy_box() {
    [ -z "${1//[[:space:]]/}" ] || awk '
        { line = ($0 ~ /^──────────/) }
        rule && /^>( |$)/ { at = "draft"; rule = 0; next }
        at == "draft" { if (line) { at = "footer"; n = t = 0 } else if (NF && !/^  /) at = ""; rule = line; next }
        at == "footer" && !n && t < 2 && /^[ \t]*(●|○) \[[0-9][0-9]:[0-9][0-9]:[0-9][0-9]\] / { t = 1; rule = 0; next }
        at == "footer" && t == 1 && line { t = 2; rule = 1; next }
        at == "footer" && NF { if (line || t == 1 || ++n > 2 || /^[ \t]*([0-9]+[.)]|>|❯|›|●|○)/) at = "" }
        { rule = line }
        END { exit (at != "footer" || (t && !n)) }' <<<"$1"
}
# agy_busy SCREEN: 0 when agy goes on by itself though Herdr says idle: a subagent of it runs (the last
# line), or a text waits in its queue. A task alone, such as a server, does not count: agy takes a text
agy_busy() {
    agy_queue "$1" || awk 'NF { l = $0 } END { exit !(l ~ /(^|[ \t])[1-9][0-9]* subagent/) }' <<<"$1"
}
# agy_queue SCREEN: 0 when a text waits in agy's queue; agy reads it only after its present work
agy_queue() { grep -q '^[[:space:]]*Press up to edit queued messages' <<<"$1"; }
# agent_turn AGENT STATUS AGENT-LIST-JSON: the Herdr status, but working for an agy that goes on by
# itself while Herdr says idle (agy_busy). The client is the one Herdr names: an agent can have any name
agent_turn() {
    case "$2" in idle | done)
        if [ "$(jq -r --arg a "$1" '[(.result.agents // .agents // [])[]? | select(.name == $a)][0].agent // ""' <<<"$3" 2>/dev/null)" = agy ] &&
            agy_busy "$(screen_of "$1" visible 40)"; then echo working; return 0; fi ;;
    esac
    printf '%s\n' "$2"
}

# What one more look says about a finished agent with background work, from the verdict kept for
# the same agent state and this reading: busy, clear or unknown (the screen could not be read).
# One read is not enough to end a "busy": reads of an unchanged agent were seen to differ. It ends
# when the screen read clear for <hold> seconds (a new turn is a new state, with no verdict yet).
# An unknown reading with no "busy" before holds for as long at most.
# -> {at, busy, seen: a busy reading was had, since: the first reading since then that was not}
busy_verdict() { # previous verdict or "", reading, now, hold seconds
    jq -cn --argjson p "${1:-null}" --arg r "$2" --argjson now "$3" --argjson hold "$4" '
        if $r == "busy" then {at: $now, busy: true, seen: true, since: null}
        elif ($p.seen // false) or $r == "unknown" then
            ($p.since // $now) as $s | {at: $now, busy: ($now - $s < $hold), seen: ($p.seen // false), since: $s}
        else {at: $now, busy: false, seen: false, since: null} end'
}

# Only the last non-empty line of an agent's final message (a Stop hook has it).
last_line_claim() { # node, message
    printf '%s' "$2" | jq -Rsc --arg n "$1" "$CLAIM_JQ"' ([split("\n")[] | select(test("\\S"))] | last // "") as $l | [$l | lineclaim($n)] | .[0] // nothing'
}

# The result file an agent writes last, <output path>.result.json: {node, run, result, ref,
# final}. Nothing unless it parses and names this node and this run. A retry runs as a new run: a
# file that names an older run id of this node (an epoch-pid run id from before the live one) counts
# when it was written after the live run started (the agent kept the run id of its first try).
file_claim() { # node, run, output path
    [ -n "$2" ] && [ -n "$3" ] && [ -f "$3.result.json" ] || return 0
    # stamp: when it was written, so a file written again is new evidence (mtime_of: src/gatefile.sh)
    jq -c --arg n "$1" --arg r "$2" --arg stamp "$(mtime_of "$3.result.json")" "$CLAIM_JQ"'
        def epoch: tostring | if test("^[0-9]+-[0-9]+$") then split("-")[0] | tonumber else null end;
        def thisrun: (.run | tostring) == $r
            or ((.run | epoch) as $o | ($r | epoch) as $c
                | $o != null and $c != null and $o < $c and (($stamp | tonumber? // 0) >= $c));
        select(type == "object" and .node == $n and thisrun and (.result | IN("pass", "changes", "fail", "question", "blocked", "skipped")))
        | nothing + {stamp: $stamp, kind: (if .final == false then "step" else "result" end), result: .result,
                     ref: (.ref // "" | tostring), name: (.name // (if .final == false then "step" else "" end)),
                     line: (. | tojson)}' "$3.result.json" 2>/dev/null
}

# The RESULT words a role's brief allows (roles/<role>.md, its RESULT line), as "pass|changes|question";
# nothing for an unknown role. HERE: the scripts folder of the sourcing script.
role_words() { # role
    [ -n "$1" ] || return 0
    grep -o 'NODE {node} RESULT: <[a-z|]*>' "$HERE/../roles/$1.md" 2>/dev/null | head -1 | sed 's/.*<\(.*\)>/\1/'
}

# Where report.sh keeps a result of a node that was not running (a late one).
late_file() { # lane folder, lane, node
    printf '%s/late/%s/%s.json\n' "$1" "$2" "$3"
}

# Where a hook keeps its claim about a node.
claim_file() { # lane folder, lane, node
    printf '%s/claims/%s/%s.json\n' "$1" "$2" "$3"
}
