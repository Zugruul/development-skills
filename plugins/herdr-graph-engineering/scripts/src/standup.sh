#!/usr/bin/env bash
# src/standup.sh -- the standup timeline of a lane (lane.sh standup; engine.sh reconcile; src/view.sh).
#
# A lane file's standup object, apart from history and notes:
#   standup.entries      oldest first, each {id, type, at, text, by, node?, reviewer?, ref?}; id 1, 2, ...
#   standup.in_progress  {at, text}: one line, replaced in place (lane.sh standup progress)
#   standup.shared       the id of the newest entry the user marked shared (lane.sh standup mark, the
#                        panel's [x]); absent when never shared or unmarked
#   standup.auto         the engine's own bookkeeping: keys (the events it wrote an entry for) and
#                        review (true while the lane's review period has its in_review entry)
# The types (STANDUP_TYPES): started, in_review, done and the blocker trigger come from the engine;
# scope from the orchestrator; main, review and the blocker reason in words from the lane's agents.
# No entry is ever made from history, and no script infers, summarises or rewrites an entry's text.
# shellcheck disable=SC2034  # STANDUP_TYPES and STANDUP_JQ are read by the scripts that source this file

STANDUP_TYPES="started main scope review blocker in_review done"

# shellcheck disable=SC2016
STANDUP_JQ='
    def su_entries: (.standup.entries // []);
    # the entries after the shared marker (B), or every entry when the lane was never shared (A)
    def su_unshared: (.standup.shared // null) as $m
        | if $m == null then su_entries else [su_entries[] | select(.id > $m)] end;
    # append entries (each {type, text, by, node?, reviewer?, ref?}) with the next ids, at $now
    def su_append($es; $now): .standup = ((.standup // {}) as $st
        | ([($st.entries // [])[].id] | max // 0) as $top
        | $st + {entries: (($st.entries // []) + [$es | to_entries[] | {id: ($top + .key + 1), at: $now} + .value])});
    # su_short: an engine-written text as one short human line: no brief pointer, no absolute path (a
    # GitHub pull request URL becomes "PR #N"), its first line and first sentence, at most 100 characters
    def su_short:
        (. // "") | tostring
        | gsub("Full brief[^\n]*"; ""; "i")
        | split("\n") | map(select(test("\\S"))) | (.[0] // "")
        | gsub("https?://github[.]com/[^/ ]+/[^/ ]+/pull/(?<n>[0-9]+)(/[^ :]*)?"; "PR #\(.n)")
        | gsub("(?<b>^|[ (\"`=])~?/[^ )\"`]+"; "\(.b)")
        | ((capture("^(?<x>.*?[.!?])( [A-Z]|$)") | .x) // .)
        | gsub("[ ]+"; " ") | sub("^ "; "") | sub(" $"; "")
        | if length > 100 then (.[0:100] | sub(" [^ ]*$"; "")) + "…" else . end;
    # the failed checks of the pull request facts
    def su_red: [(.facts.pr.checks // .facts.pr.statusCheckRollup // [])[]? | objects
        | select(((.conclusion // "") | ascii_upcase | IN("FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE"))
                 or ((.state // "") | ascii_upcase | IN("FAILURE", "ERROR")))];
    def su_ci_text($n): "CI failing on \($n) check\(if $n == 1 then "" else "s" end)";
    # started: the PR title, else the first sentence of the idea
    def su_started_text($pr): (if $pr != null and ($pr.title // "") != "" then $pr.title else (.idea // "") end) | su_short;
    # the engine work due now, from the lane and the CI hold text ($hold, engine.sh ci_hold):
    # {add: [entries with their key], review: true|false|null (the flag to set), keys: [...]}.
    # Once per event: an event whose key is in standup.auto.keys adds nothing. A monitor or ingest lane
    # has no timeline.
    def su_due($hold): . as $l
        | (.standup.auto.keys // []) as $seen
        | (.state // "") as $s
        | ((.facts.pr // {}) | if (.url // "") != "" then . else null end) as $pr
        | (if $pr != null then " (PR #\($pr.number // "?"))" else "" end) as $prn
        | if ((.pattern // "") | IN("monitor", "ingest")) or $s == "monitoring" then {add: [], review: null}
          else
            # started: the pull request of the lane is seen, or a node of the lane ran (work started, no PR yet)
            ([ (if $s != "queued" and ($pr != null or any((.nodes // {})[]; (.status // "waiting") | IN("starting", "running", "blocked", "done", "failed"))) then
                 {key: "started", type: "started", text: ($l | su_started_text($pr))} + (if $pr != null then {ref: $pr.url} else {} end)
               else empty end),
              (if $s == "merged" then {key: "done", type: "done", text: (if $pr != null then "PR #\($pr.number // "?") merged" else "merged" end)}
                   + (if $pr != null then {ref: $pr.url} else {} end) else empty end),
              ((.nodes // {}) | to_entries[] | select(.value.status == "blocked") | .key as $n
                 | ([($l.questions // [])[] | select(.answer == null and .node == $n)] | last) as $q
                 | {key: "blocker:\($n):\($q.id // "-")", type: "blocker", node: $n,
                    text: "\($n) blocked: \(($q.title // $q.text // "waits for an answer") | split("\n")[0])"}),
              (if ($hold | startswith("CI check failed")) then {key: "ci:\($pr.headRefOid // $hold)", type: "blocker",
                   text: su_ci_text([($l | su_red | length), ($hold | capture("^CI check failed: (?<c>.*?) [(]PR ")? | .c | split(", ") | length)] | max)}
                   + (if $pr != null then {ref: $pr.url} else {} end) else empty end),
              (if (.paused.until // "") != "" then {key: "paused:\(.paused.at // "")", type: "blocker",
                   text: "paused until \(.paused.until)\(if (.paused.text // "") != "" then ": \(.paused.text)" else "" end)"} else empty end)
            ] | map(. as $e | select(any($seen[]; . == $e.key) | not))) as $keyed
            # in_review: once per review period (reviewing or landable); back at work ends the period
            | ((.standup.auto.review // false) == true) as $inrev
            | if ($s | IN("reviewing", "landable")) and ($inrev | not) then
                {add: ($keyed + [{type: "in_review", text: "in review: waiting on CI or human review\($prn)"} + (if $pr != null then {ref: $pr.url} else {} end)]), review: true}
              elif ($s | IN("planning", "working")) and $inrev then {add: $keyed, review: false}
              else {add: $keyed, review: null} end
          end
        | .add |= map(.text |= su_short);
    # su_backfill($cache): the automatic entries of a lane made before the timeline (lane.sh standup
    # backfill), from what its file records and the facts cache ($cache, gh-facts.json, or {}): each at its
    # event time, keyed by its source event, the keys the engine itself uses where they match (started,
    # done, blocker:NODE:QUESTION, paused:AT, ci:HEAD). Never a word type (main, review, scope), never In
    # progress. Returns {add: [entries with key], review: true when the open review period got its entry}.
    def su_backfill($cache): . as $l
        | (.standup.auto.keys // []) as $seen
        | su_entries as $have
        | ((.facts.pr // {}) | if (.url // "") != "" then . else null end) as $pr
        | (if $pr != null then (($cache.prs // {})[$pr.url] // {}) else {} end) as $cp
        | (if $pr != null then " (PR #\($pr.number // "?"))" else "" end) as $prn
        | [(.history // [])[] | strings | capture("^(?<at>[0-9]{4}-[^ ]+) (?<t>.*)$")?] as $h
        # started: when the lane left the queue, else when it was made (a lane never queued starts then);
        # never while it is still queued
        | (if (.state // "") == "queued" then null
           else ([$h[] | select(.t | test("^state queued -> "))][0].at // $h[0].at // .created // null) end) as $born
        # the review periods: opened by "post ready" or a move into reviewing or landable, closed by a
        # move back to planning, working or queued
        | (reduce $h[] as $e ({open: null, ps: []};
              if ($e.t | test("^post ready$")) or ($e.t | test("^state [a-z]+ -> (reviewing|landable)(:|$)")) then
                  (if .open == null then .open = $e.at else . end)
              elif ($e.t | test("^state [a-z]+ -> (planning|working|queued)(:|$)")) and .open != null then
                  .ps += [{s: .open, e: $e.at}] | .open = null
              else . end)
           | .ps + (if .open != null then [{s: .open, e: null}] else [] end)) as $periods
        | ([$h[] | select((.t | test("^post merged ")) or (.t | test("^state [a-z]+ -> merged(:|$)")))][0].at
           // (if $pr != null and $pr.state == "MERGED" then ($pr.mergedAt // $cp.mergedAt // null) else null end)) as $merged
        | su_red as $red
        | ([(.questions // [])[] | select((.node // "") != "" and (.kind // "") != "close")]) as $nq
        | [ (if $born != null then
               {key: "started", type: "started", at: $born, text: ($l | su_started_text($pr))}
               + (if $pr != null then {ref: $pr.url} else {} end)
             else empty end),
            ($periods[] | . as $p
               | select(any($have[]; .type == "in_review" and (.at // "") >= $p.s and ($p.e == null or (.at // "") < $p.e)) | not)
               | {key: "in_review@\($p.s)", type: "in_review", at: $p.s, text: "in review: waiting on CI or human review\($prn)", open: ($p.e == null)}
                 + (if $pr != null then {ref: $pr.url} else {} end)),
            (if $merged != null and $merged != "" then {key: "done", type: "done", at: $merged,
                 text: (if $pr != null then "PR #\($pr.number // "?") merged" else "merged" end)} + (if $pr != null then {ref: $pr.url} else {} end)
             else empty end),
            ($nq[] | {key: "blocker:\(.node):\(.id)", type: "blocker", node: .node, at: (.at // null),
                 text: "\(.node) blocked: \((.title // .text // "waits for an answer") | split("\n")[0])"}),
            ($h[] | . as $e | (.t | capture("^(?<n>[A-Za-z0-9_.-]+) blocked( |$)")?) as $m
               | select(any($nq[]; .node == $m.n and .at == $e.at) | not)
               | {key: "blocker:\($m.n):@\($e.at)", type: "blocker", node: $m.n, at: $e.at, text: $e.t}),
            ($h[] | . as $e | (.t | capture("^paused(: (?<w>.*?))? [(]until (?<u>.+) merges[)]$")?) as $m
               | {key: "paused:\($e.at)", type: "blocker", at: $e.at, text: "paused until \($m.u)\(if ($m.w // "") != "" then ": \($m.w)" else "" end)"}),
            (if $pr != null and ($pr.state // "") == "OPEN" and ($red | length) > 0 then
                {key: "ci:\($pr.headRefOid // "-")", type: "blocker", at: ([$red[] | .completedAt // empty] | max),
                 text: su_ci_text($red | length),
                 ref: $pr.url}
             else empty end)
          ]
        | map(. as $e | select(any($seen[]; . == $e.key) | not))
        | {add: map(del(.open) | .text |= su_short), review: (if any(.[]; .open == true) and (($l.state // "") | IN("reviewing", "landable")) then true else null end)};
    # the plain-text timeline of one lane (lane.sh standup show): its name and PR or ticket, A or B,
    # the In progress line, then the entries oldest first
    def su_show: . as $l
        | ((.facts.pr.url // "") | if . != "" then . else ($l.pr // $l.inputs.ticket // $l.inputs.issue // "") end) as $ref
        | ((.standup.shared // null) == null) as $never
        | (if $never then su_entries else su_unshared end) as $es
        | "== \(.lane)\(if $ref != "" then " (\($ref))" else "" end)",
          (if $never then "A (never shared): every entry" else "B (since the last share): the entries after entry \(.standup.shared)" end),
          (if (.standup.in_progress.text // "") != "" then "In progress: \(.standup.in_progress.text)" else "In progress: -" end),
          (if ($es | length) == 0 then (if $never then "  no entries yet" else "  nothing new since the last share" end)
           else ($es[] | "  \(.at // "-")  \(.type)\(if .reviewer then " (\(.reviewer))" else "" end): \(.text)\(if .ref then "  \(.ref)" else "" end)") end);
'
