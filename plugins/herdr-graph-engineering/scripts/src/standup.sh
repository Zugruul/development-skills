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
            ([ (if $pr != null or any((.nodes // {})[]; (.status // "waiting") | IN("starting", "running", "blocked", "done", "failed")) then
                 (if $pr != null then {key: "started", type: "started", text: "PR #\($pr.number // "?") opened: \($pr.title // (($l.idea // "") | split("\n")[0]))", ref: $pr.url}
                  else {key: "started", type: "started", text: "work started: \(($l.idea // "") | split("\n")[0])"} end)
               else empty end),
              (if $s == "merged" then {key: "done", type: "done", text: (if $pr != null then "PR #\($pr.number // "?") merged" else "merged" end)}
                   + (if $pr != null then {ref: $pr.url} else {} end) else empty end),
              ((.nodes // {}) | to_entries[] | select(.value.status == "blocked") | .key as $n
                 | ([($l.questions // [])[] | select(.answer == null and .node == $n)] | last) as $q
                 | {key: "blocker:\($n):\($q.id // "-")", type: "blocker", node: $n,
                    text: "\($n) blocked: \(($q.title // $q.text // "waits for an answer") | split("\n")[0])"}),
              (if ($hold | startswith("CI check failed")) then {key: "ci:\($pr.headRefOid // $hold)", type: "blocker", text: $hold}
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
          end;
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
