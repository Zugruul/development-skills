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

# The last protocol line anywhere in a screen. A question line followed by a newer prompt (the
# user's or the orchestrator's, "❯ text" or "› text") was already answered: it is nothing. The
# last prompt on a screen is its input box (empty, a placeholder or a draft), never a newer one.
screen_claim() { # node, text
    printf '%s' "$2" | jq -Rsc --arg n "$1" "$CLAIM_JQ"'
        split("\n") as $lines
        | ([range(0; $lines | length) as $i | $lines[$i] | lineclaim($n) | {at: $i, claim: .}] | last) as $hit
        | [range(0; $lines | length) as $i | select($lines[$i] | test("^ ?[❯›]")) | $i] as $prompts
        | if $hit == null then nothing
          elif $hit.claim.result == "question"
               and any($prompts[:-1][]; . > $hit.at and ($lines[.] | test("^ ?[❯›][\\s\u00a0]+[^\\s\u00a0]"))) then nothing
          else $hit.claim end'
}

# Whether an idle agent's screen says work of its own still runs in the background. Only the
# client's own status lines count, never the transcript:
#   claude    the footer under the input box ("1 shell"), or the spinner line right above it
#             ("2 shells still running", "Waiting for 1 background agent")
#   codex     "N background terminal(s) running · /ps to view" among the last lines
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
          else false end' >/dev/null 2>&1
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
# final}. Nothing unless it parses and names this node and this run.
file_claim() { # node, run, output path
    [ -n "$2" ] && [ -n "$3" ] && [ -f "$3.result.json" ] || return 0
    # stamp: when it was written, so a file written again is new evidence (mtime_of: src/gatefile.sh)
    jq -c --arg n "$1" --arg r "$2" --arg stamp "$(mtime_of "$3.result.json")" "$CLAIM_JQ"'
        select(type == "object" and .node == $n and (.run | tostring) == $r and (.result | IN("pass", "changes", "fail", "question", "blocked", "skipped")))
        | nothing + {stamp: $stamp, kind: (if .final == false then "step" else "result" end), result: .result,
                     ref: (.ref // "" | tostring), name: (.name // (if .final == false then "step" else "" end)),
                     line: (. | tojson)}' "$3.result.json" 2>/dev/null
}

# Where a hook keeps its claim about a node.
claim_file() { # lane folder, lane, node
    printf '%s/claims/%s/%s.json\n' "$1" "$2" "$3"
}
