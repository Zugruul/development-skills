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
# One more type, title (lane.sh standup title, by the orchestrator): the item's human name in the
# standup summary; the newest one wins, and it is never shown or counted as an entry (su_entries).
# The engine writes started and done once per own pull request (facts.own_prs, else facts.pr), keyed
# started:URL and done:URL at the pull request's own createdAt and mergedAt; the old keys started and
# done count for the first own pull request.
# No entry is ever made from history, and no script infers, summarises or rewrites an entry's text.
# shellcheck disable=SC2034  # STANDUP_TYPES and STANDUP_JQ are read by the scripts that source this file

# the conflict mark of a pull request (PR_CONFLICT_JQ)
# shellcheck source-path=SCRIPTDIR source=prconflict.sh
. "${BASH_SOURCE[0]%/*}/prconflict.sh"
STANDUP_TYPES="started main scope review blocker in_review done"
# the standup summary looks at most this many days back (su_summary): a constant, not a setting
STANDUP_SUMMARY_DAYS=14

# shellcheck disable=SC2016
STANDUP_JQ="$PR_CONFLICT_JQ"'
    # the entries a standup tells or counts: every entry but the title (the name of the item, su_title)
    def su_entries: [(.standup.entries // [])[] | select(.type != "title")];
    # the newest title in words (lane.sh standup title), else null
    def su_title: ([(.standup.entries // [])[] | select(.type == "title") | .text] | last // null);
    def su_nz: if . == "" then null else . end;
    # the own pull requests of the lane, oldest first: facts.own_prs (engine.sh own_pr), else facts.pr for a
    # lane from before the record. Never facts.mentioned: a PR the lane only names is not its own
    def su_own_prs: if ((.facts.own_prs // []) | length) > 0 then .facts.own_prs
        elif (.facts.pr.url // "") != "" then [.facts.pr] else [] end;
    # su_scope: the conventional-commit scope of a pull request title (feat(x): ..., fix(x)!: ...), else null
    def su_scope: (. // "") | tostring | ((capture("^[a-z]+\\((?<s>[^)]+)\\)!?:") | .s) // null);
    # su_group: the group of a lane, {repo, project}. repo: the name of its repository (_repo, the name
    # git gives, standup_lane_extra; else the last folder of .repo; else the repository of an own PR URL).
    # project: the scope of an own PR title (a monorepo names its project there), else the one plugin or
    # package folder its branch changes (_project, standup_lane_extra), else null: the repository alone
    def su_group: . as $l
        | ([su_own_prs[] | .title | su_scope] + [(.facts.pr.title // null) | su_scope] | map(select(. != null)) | .[0]) as $sc
        | {repo: ((($l._repo // "") | su_nz)
                  // (($l.repo // "") | sub("/+$"; "") | split("/") | last // "" | su_nz)
                  // ([su_own_prs[] | .url // "" | capture("github[.]com/[^/]+/(?<r>[^/]+)/") | .r] | .[0])
                  // ""),
           project: ($sc // (($l._project // "") | su_nz))};
    # su_glabel: a group heading: the repository alone (the items under it show no project heading)
    def su_glabel: .repo;
    # su_gorder: the groups of a list of items (each with repo and project), one per repository, by
    # repository: [{repo, project: null, label}]
    def su_gorder: map({repo: (.repo // ""), project: null}) | unique_by(.repo) | map(. + {label: su_glabel});
    # su_ingroup($g): the item belongs to group $g (its repository)
    def su_ingroup($g): (.repo // "") == $g.repo;
    # su_porder: the items of one repository ordered by project, an item with no project last; the order
    # inside a project kept (sort_by is stable)
    def su_porder: sort_by([((.project // null) == null), (.project // "")]);
    # su_bygroup: a list of items as [{group, items}], one per repository (su_gorder order), its items in
    # su_porder order
    def su_bygroup: . as $is | [($is | su_gorder)[] as $g | {group: $g, items: ([$is[] | select(su_ingroup($g))] | su_porder)}];
    # the entries a key list has not seen: the key of an entry, or one of its also keys (the old key of the
    # same event), in $seen
    def su_unseen($seen): map(. as $e | ([$e.key] + ($e.also // [])) as $ks
        | select(any($seen[]; . as $k | any($ks[]; . == $k)) | not) | del(.also));
    # the entries after the shared marker (B), or every entry when the lane was never shared (A)
    # the entries the standup tells: every entry the user did not exclude (lane.sh standup exclude)
    def su_live: [su_entries[] | select((.excluded // false) != true)];
    def su_unshared: (.standup.shared // null) as $m
        | if $m == null then su_live else [su_live[] | select(.id > $m)] end;
    # a human label for each type: a standup speaks to humans, in no tool word
    def su_label: {started: "Started", main: "Approach", scope: "Scope", review: "Review", blocker: "Blocked",
        in_review: "In review", done: "Done"}[.] // .;
    # append entries (each {type, text, by, node?, reviewer?, ref?}) with the next ids, at $now
    # (an id is never used twice: the archived entries count too, standup.archived.top)
    def su_append($es; $now): .standup = ((.standup // {}) as $st
        | ([($st.entries // [])[].id] + [($st.archived.top // 0)] | max // 0) as $top
        | $st + {entries: (($st.entries // []) + [$es | to_entries[] | {id: ($top + .key + 1), at: $now} + .value])});
    # su_short: an engine-written text as one short human line: no brief pointer, no absolute path (a
    # GitHub pull request URL becomes "PR #N"), its first line and first sentence. Never cut in the middle:
    # a text over 100 characters ends at its last clause boundary (";" or " - ") that keeps it at 100 or
    # fewer, else it stays whole.
    def su_clause:
        if length <= 100 then .
        else . as $t
            | ([match("; | - "; "g") | .offset | select(. > 0 and . <= 100)] | max) as $at
            | if $at == null then $t else $t[0:$at] | sub("[ ,;]+$"; "") end
        end;
    def su_short:
        (. // "") | tostring
        | gsub("Full brief[^\n]*"; ""; "i")
        | split("\n") | map(select(test("\\S"))) | (.[0] // "")
        | gsub("https?://github[.]com/[^/ ]+/[^/ ]+/pull/(?<n>[0-9]+)(/[^ :]*)?"; "PR #\(.n)")
        | gsub("(?<b>^|[ (\"`=])~?/[^ )\"`]+"; "\(.b)")
        | ((capture("^(?<x>.*?[.!?])( [A-Z]|$)") | .x) // .)
        | gsub("[ ]+"; " ") | sub("^ "; "") | sub(" $"; "")
        | su_clause;
    # su_unquote: a pasted ask without its "User DATE:" prefix and the quotes around it
    def su_unquote: sub("^\\s*[Uu]ser,? [0-9]{4}-[0-9]{2}-[0-9]{2}[):,]*\\s*"; "")
        | sub("^[\"\u0027\u201c\u2018]+"; "")
        | gsub("(?<p>[.!?])[\"\u0027\u201d\u2019]+"; "\(.p)")
        | sub("[\"\u0027\u201d\u2019]+(?<e>…?)$"; "\(.e)");
    # su_plain: a name or status line in plain words, by mechanical rules only (no word is invented):
    # no "User DATE:" prefix of a pasted ask, no quotes around it, no note in brackets meant for the
    # orchestrator ("(user 2026-12-09, need 397)", "(after F36)", "(G2 now; ...)", "(SC2319)", "(one by
    # one, ...)"), no PR number in brackets at the end (the PR link shows it), no backticks, "$?" in words,
    # a [label] as "label"; spaces tidied, first letter upper case. See skills/standup/references/language.md
    # su_plain_text: su_plain, the first letter as it is (a status line)
    def su_plain_text: (. // "") | tostring
        | if test("^\\s*[Uu]ser,? [0-9]{4}-[0-9]{2}-[0-9]{2}") then su_unquote else . end
        | gsub("\\s*\\([^()]*(\\b[Uu]ser\\b|\\bneed [0-9]+|\\b[A-Z]{1,2}[0-9]+\\b|\\bone by one\\b|\\bnow;)[^()]*\\)?"; "")
        | sub("\\s*\\(#[0-9]+\\)$"; "")
        | gsub("`"; "")
        | gsub("\\$\\?"; "the exit status")
        | gsub("\\[(?<w>[^\\]\\[]{1,30})\\]"; "\"\(.w)\"")
        | gsub("\\s+"; " ") | sub("^ "; "") | sub("[ ,;:]+$"; "");
    def su_plain: su_plain_text | (.[0:1] | ascii_upcase) + .[1:];
    # su_brief($since; $done; $today; $going): the summary on top of every standup, 1 to 3 plain
    # sentences: what moved ($done changes finished; $since: the day text of the window, or null; $today:
    # how many of them today, or null), what is still going ($going: [{name, status}], named when 3 or
    # fewer, else counted by status) and each blocker with what it waits for, else "No blockers."
    def su_brief($since; $done; $today; $going):
        def n($k; $w): "\($k) \($w)\(if $k == 1 then "" else "s" end)";
        def lbl: {in_progress: "in progress", in_review: "in review", blocked: "blocked", needs_you: "waits for you"}[.] // "in progress";
        def and_list: if length <= 1 then join("") else (.[:-1] | join(", ")) + " and " + .[-1] end;
        ($going | map(select(.status | IN("blocked", "needs_you")))) as $blk
        | (if $since != null then " since \($since)" else "" end) as $w
        | [(if $done == 0 then "Nothing finished\($w)."
            else "\(n($done; "change")) finished\($w)\(if ($today // 0) == 0 or $done == 1 then "" elif $today == $done then ", all today" else ", \($today) of them today" end)." end),
           (if ($going | length) == 0 then "Nothing is in progress."
            elif ($going | length) <= 3 then "Still going: " + ([$going[] | "\(.name) (\(.status | lbl))"] | and_list) + "."
            else "\(n($going | length; "change")) still going: "
                + ([$going | group_by(.status | {needs_you: 0, blocked: 1, in_review: 2, in_progress: 3}[.] // 3)[] | "\(length) \(.[0].status | lbl)"] | and_list) + "." end),
           (if ($blk | length) == 0 then "No blockers."
            else "Blocked: " + ([$blk[] | "\(.name)\(if (.now // "") != "" then ": \(.now | sub("^blocked:? *"; ""; "i"))" else "" end)"] | join("; ")) + "." end)]
        | map(gsub("[.]+[.]$"; ".")) | join(" ");
    # su_name($ticket): a pull request title as a human name, by mechanical rules only: one leading
    # type(scope)!: prefix and the ticket key left out, su_short, su_plain, no final full stop. No word is
    # invented
    # su_idea_name: the idea as an item name: no "User DATE:" prefix of a pasted ask, no quotes around it,
    # no "new lane ...:" instruction before the work, no "Hotfix (user ...):" label, "reopen lane X, ..."
    # as "X: ...", only the first sentence and the part before a "; " (the rest is instructions), then su_plain
    def su_idea_name: (. // "") | tostring
        | su_unquote
        | sub("^(new lane|lane)( (investigate|plan|fix|fast|hotfix)( only)?)?: *"; ""; "i")
        | sub("^(investigate|plan) only: *"; ""; "i")
        | sub("^(hotfix|fix)? *\\([^)]*\\): *"; ""; "i")
        | sub("^re-?open lane (?<l>[a-z0-9-]+)[,:.]? *(it )?"; "\(.l): "; "i")
        | sub("(?<x>[a-z0-9][.!?]) [a-z].*$"; "\(.x)")
        | sub(";\\s.*$"; "")
        | su_short | su_unquote | su_plain | sub("[.]$"; "");
    def su_name($ticket): (. // "") | tostring
        | sub("^[a-z]+(\\([^)]*\\))?!?: *"; "")
        | (if $ticket != null then gsub("[\\[(]?" + $ticket + "[\\])]?[:. -]*"; "") else . end)
        | su_short | su_plain | sub("[.]$"; "");
    # the failed checks of the pull request facts
    def su_red: [(.facts.pr.checks // .facts.pr.statusCheckRollup // [])[]? | objects
        | select(((.conclusion // "") | ascii_upcase | IN("FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE"))
                 or ((.state // "") | ascii_upcase | IN("FAILURE", "ERROR")))];
    def su_ci_text($n): "CI failing on \($n) check\(if $n == 1 then "" else "s" end)";
    # started: the PR title, else the first sentence of the idea
    def su_started_text($pr): if $pr != null and ($pr.title // "") != "" then $pr.title | su_short else (.idea // "") | su_idea_name end;
    # the engine work due now, from the lane and the CI hold text ($hold, engine.sh ci_hold):
    # {add: [entries with their key], review: true|false|null (the flag to set), keys: [...]}.
    # Once per event: an event whose key is in standup.auto.keys adds nothing. A monitor or ingest lane
    # has no timeline.
    def su_due($hold): . as $l
        | (.standup.auto.keys // []) as $seen
        | (.state // "") as $s
        | ((.facts.pr // {}) | if (.url // "") != "" then . else null end) as $pr
        | (if $pr != null then " (PR #\($pr.number // "?"))" else "" end) as $prn
        | su_own_prs as $own
        | [$own[] | select((.state // "") == "MERGED")] as $merged
        | ($merged[0].url // null) as $m0
        | if ((.pattern // "") | IN("monitor", "ingest")) or $s == "monitoring" then {add: [], review: null}
          else
            # started: a node of the lane ran (work started, no PR yet); then one per own pull request, at
            # its createdAt (the old key started counts for the first)
            ([ (if $s != "queued" and ($own | length) == 0 and any((.nodes // {})[]; (.status // "waiting") | IN("starting", "running", "blocked", "done", "failed")) then
                 {key: "started", type: "started", text: ($l | su_started_text(null))}
               else empty end),
              (if $s != "queued" then ($own | to_entries[] | .key as $i | .value as $p
                 | {key: "started:\($p.url)", also: (if $i == 0 then ["started"] else [] end), type: "started", text: ($l | su_started_text($p)), ref: $p.url}
                   + (if ($p.createdAt // "") != "" then {at: $p.createdAt} else {} end)) else empty end),
              # done: one per merged own pull request, at its mergedAt (the old key done counts for the
              # first merged one, whatever its place); a lane that moved to merged with no merged own PR
              # seen yet: done under the key of the current PR, so its later MERGED read is the same event
              ($merged[] | . as $p
                 | {key: "done:\($p.url)", also: (if $p.url == $m0 then ["done"] else [] end), type: "done", text: "PR #\($p.number // "?") merged", ref: $p.url}
                   + (if ($p.mergedAt // "") != "" then {at: $p.mergedAt} else {} end)),
              (if $s == "merged" and ($merged | length) == 0 then
                   (if $pr != null then {key: "done:\($pr.url)", also: (["done"] + [$own[] | "done:\(.url)"]), text: "PR #\($pr.number // "?") merged", ref: $pr.url}
                    else {key: "done", also: [$own[] | "done:\(.url)"], text: "change merged"} end) + {type: "done"}
               else empty end),
              ((.nodes // {}) | to_entries[] | select(.value.status == "blocked") | .key as $n
                 | ([($l.questions // [])[] | select(.answer == null and .node == $n)] | last) as $q
                 | {key: "blocker:\($n):\($q.id // "-")", type: "blocker", node: $n,
                    text: "blocked: \(($q.title // $q.text // "waits for an answer") | split("\n")[0])"}),
              (if ($hold | startswith("CI check failed")) then {key: "ci:\($pr.headRefOid // $hold)", type: "blocker",
                   text: su_ci_text([($l | su_red | length), ($hold | capture("^CI check failed: (?<c>.*?) [(]PR ")? | .c | split(", ") | length)] | max)}
                   + (if $pr != null then {ref: $pr.url} else {} end) else empty end),
              (if (.paused.until // "") != "" then {key: "paused:\(.paused.at // "")", type: "blocker",
                   text: "on hold until \(.paused.until) merges\(if (.paused.text // "") != "" then ": \(.paused.text)" else "" end)"} else empty end)
            ] | su_unseen($seen)) as $keyed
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
        # the first own pull request: the started and done of the lane (a later one has its own, below)
        | (su_own_prs[0] // $pr) as $p0
        # the merged one: the first own pull request that merged (a closed unmerged one never is)
        | (([su_own_prs[] | select((.state // "") == "MERGED")][0]) // (if $pr != null and ($pr.state // "") == "MERGED" then $pr else null end)) as $pm
        | (if $pm != null then (($cache.prs // {})[$pm.url] // {}) else {} end) as $cpm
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
           // (if $pm != null then (($pm.mergedAt // "" | su_nz) // $cpm.mergedAt // null) else null end)) as $merged
        | su_red as $red
        | ([(.questions // [])[] | select((.node // "") != "" and (.kind // "") != "close")]) as $nq
        | [ (if $born != null then
               {key: "started", also: [su_own_prs[0:1][] | "started:\(.url)"], type: "started", at: $born, text: ($l | su_started_text($p0))}
               + (if $p0 != null then {ref: $p0.url} else {} end)
             else empty end),
            # each later own pull request: its own started and done, at its createdAt and mergedAt
            (su_own_prs[1:][] | . as $p | (($cache.prs // {})[$p.url] // {}) as $cq
               | ((if ($p.createdAt // $cq.createdAt // "") != "" then {key: "started:\($p.url)", type: "started", at: ($p.createdAt // $cq.createdAt),
                      text: ($l | su_started_text($p)), ref: $p.url} else empty end),
                  (if ($p.state // "") == "MERGED" and $p.url != ($pm.url // null) and ($p.mergedAt // $cq.mergedAt // "") != "" then {key: "done:\($p.url)", type: "done",
                      at: ($p.mergedAt // $cq.mergedAt), text: "PR #\($p.number // "?") merged", ref: $p.url} else empty end))),
            ($periods[] | . as $p
               | select(any($have[]; .type == "in_review" and (.at // "") >= $p.s and ($p.e == null or (.at // "") < $p.e)) | not)
               | {key: "in_review@\($p.s)", type: "in_review", at: $p.s, text: "in review: waiting on CI or human review\($prn)", open: ($p.e == null)}
                 + (if $pr != null then {ref: $pr.url} else {} end)),
            (if $merged != null and $merged != "" then {key: "done", also: [$pm // empty | "done:\(.url)"], type: "done", at: $merged,
                 text: (if $pm != null then "PR #\($pm.number // "?") merged" else "change merged" end)} + (if $pm != null then {ref: $pm.url} else {} end)
             else empty end),
            ($nq[] | {key: "blocker:\(.node):\(.id)", type: "blocker", node: .node, at: (.at // null),
                 text: "blocked: \((.title // .text // "waits for an answer") | split("\n")[0])"}),
            # a history line "<node> blocked[ ... - <words>]": the words after " - ", never the node name
            ($h[] | . as $e | (.t | capture("^(?<n>[A-Za-z0-9_.-]+) blocked( |$)")?) as $m
               | select(any($nq[]; .node == $m.n and .at == $e.at) | not)
               | {key: "blocker:\($m.n):@\($e.at)", type: "blocker", node: $m.n, at: $e.at,
                  text: ($e.t | (capture(" - (?<w>.+)$")? | .w) // null | if . == null then "blocked" else "blocked: \(.)" end)}),
            ($h[] | . as $e | (.t | capture("^paused(: (?<w>.*?))? [(]until (?<u>.+) merges[)]$")?) as $m
               | {key: "paused:\($e.at)", type: "blocker", at: $e.at, text: "on hold until \($m.u) merges\(if ($m.w // "") != "" then ": \($m.w)" else "" end)"}),
            (if $pr != null and ($pr.state // "") == "OPEN" and ($red | length) > 0 then
                {key: "ci:\($pr.headRefOid // "-")", type: "blocker", at: ([$red[] | .completedAt // empty] | max),
                 text: su_ci_text($red | length),
                 ref: $pr.url}
             else empty end)
          ]
        | su_unseen($seen)
        | {add: map(del(.open) | .text |= su_short), review: (if any(.[]; .open == true) and (($l.state // "") | IN("reviewing", "landable")) then true else null end)};
    # su_copy: one change for the note to paste into Slack (lane.sh standup copy), from the entries the
    # standup tells (A or B, no excluded entry). Its ticket: the ticket input, the ingest item, else a
    # ticket key (ABC-123) in the branch, the PR title or the idea; its name: the PR title (the key
    # left out), else the first sentence of the idea. Its one status: Blocked while a blocker is the
    # newest update or the work is blocked now (an older one is Fixed), else In review while in review,
    # else In progress. Context: Fixed, Scope change, Review changes, Approach.
    def su_copy: . as $l
        | ((.facts.pr // {}) | if (.url // "") != "" then . else null end) as $pr
        | ([$l.inputs.ticket, $l.inputs.issue, $l.ingest_from.id] | map(select(. != null and . != "") | tostring) | .[0]) as $given
        | ([($l.branch // ""), ($pr.title // ""), ($l.idea // "")] | map([scan("[A-Z][A-Z0-9]+-[0-9]+")]) | flatten | .[0]) as $found
        | ($given // $found) as $ticket
        | ((if $pr != null and ($pr.title // "") != "" then $pr.title else ($l.idea // "") end)
           | (if $ticket != null then gsub("[\\[(]?" + $ticket + "[\\])]?[:. -]*"; "") else . end)
           | if $pr != null and ($pr.title // "") != "" then su_name(null) else su_idea_name end) as $name
        | su_unshared as $es
        | (.standup.in_progress.text // "") as $now
        | [$es[] | select(.type == "blocker") | .text | sub("^blocked: "; "")] as $bt
        | ([$es[] | select(.type | IN("blocker", "main", "scope", "review", "in_review", "done", "started"))] | last) as $newest
        | (($bt | length) > 0 and ((($newest // {}).type == "blocker") or any((.nodes // {})[]; .status == "blocked") or (.paused.until // "") != "")) as $blocked
        | ([$es[] | select(.type == "in_review")] | last) as $rev
        | ($l | su_group) as $g
        | {key: ($ticket // ($pr.url // null) // .lane), ticket: $ticket, name: $name, repo: $g.repo, project: $g.project,
           prs: (([su_own_prs[] | select((.state // "") | ascii_upcase != "CLOSED")] | if length > 0 then . else [$l | su_own_prs[-1:][]] end
                 | map({n: (.number // "?"), url}))
                 # the PRs of the lane in any repository (lane.sh pr, a PR URL of a result): links only, never a done
                 # or started entry; one its facts read CLOSED is left out
                 | . as $o | reduce (($l.attached_prs // [])[] | ascii_downcase as $a
                     | select(any(($l.facts.mentioned // [])[]; ((.url // "") | ascii_downcase) == $a and .state == "CLOSED") | not)) as $u
                     ($o; if any(.[]; ((.url // "") | ascii_downcase) == ($u | ascii_downcase)) then . else . + [{n: ($u | capture("/pull/(?<k>[0-9]+)") | .k | tonumber), url: $u}] end)),
           done: any($es[]; .type == "done"),
           done_at: ([$es[] | select(.type == "done") | .at // empty] | max),
           next: ($ticket == null and $pr == null),
           # the action items of another lane, with no PR of their own, are bookkeeping, no change
           show: ((($es | length) > 0 or $now != "") and (($pr == null and (($l.idea // "") | test("^\\W*action items of lane"; "i"))) | not)),
           status: ((if $blocked then {kind: "Blocked", text: $bt[-1]}
                    elif ((.state // "") | IN("reviewing", "landable")) or (($newest // {}).type == "in_review") then
                        {kind: "In review", text: ((($rev // {}).text // "waiting on CI or human review") | sub("^in review: "; ""))}
                    else {kind: "In progress", text: (if $now != "" then $now
                        else ([$es[] | select(.type | IN("main", "scope")) | .text] | last // "started") end)} end) | .text |= su_plain_text),
           fixed: (if $blocked then $bt[:-1] else $bt end),
           scope: [$es[] | select(.type == "scope") | .text],
           review: [$es[] | select(.type == "review") | "\(.text)\(if .reviewer then " (from \(.reviewer))" else "" end)"],
           approach: [$es[] | select(.type == "main") | .text]};
    # su_note_secs: the sections of a list of su_copy records: [[name, lines]], an empty one left out
    def su_note_secs:
        reduce .[] as $r ([];
            if any(.[]; .key == $r.key) then map(if .key == $r.key then .prs += $r.prs | .done = (.done and $r.done) | .parts += [$r] else . end)
            else . + [{key: $r.key, ticket: $r.ticket, name: $r.name, prs: $r.prs, done: $r.done, next: $r.next, parts: [$r]}] end)
        | def head: "- **\(.name)**\(if .ticket != null then " (\(.ticket))" else "" end)\(if (.prs | length) > 0 then ": " + ([.prs[] | "[#\(.n)](\(.url))"] | join(", ")) else "" end)";
          def status: [.parts[] | select(.done | not) | .status] as $st
              | first(($st[] | select(.kind == "Blocked")), ($st[] | select(.kind == "In progress")), ($st[] | select(.kind == "In review")));
          ([.[] | select(.done) | head]) as $done
        | ([.[] | select((.done | not) and (.next | not))
            | [head, "  - **\(status.kind):** \(status.text)"]
              + [.parts[] | (.fixed[] | "  - Fixed: \(.)"), (.scope[] | "  - Scope change: \(.)"),
                            (.review[] | "  - Review changes: \(.)"), (.approach[] | "  - Approach: \(.)")]] | flatten) as $work
        | ([.[] | select((.done | not) and .next) | "- \(.name)"]) as $next
        | [["Done", $done], ["Working", $work], ["Next", $next]] | map(select((.[1] | length) > 0));
    # the plain-text timeline of one change (lane.sh standup show), for humans: its PR (or ticket, or its
    # own words), not shared yet or new since the last share, the In progress line, then the entries
    # oldest first with a human label. $all: the excluded entries too, marked
    def su_show($all): . as $l
        | ((.facts.pr // {}) | if (.url // "") != "" then . else null end) as $pr
        | (if $pr != null then "PR #\($pr.number // "?")\(if ($pr.title // "") != "" then ": \($pr.title | su_short)" else "" end)  \($pr.url)"
           elif ($l.inputs.ticket // $l.inputs.issue // "") != "" then ($l.inputs.ticket // $l.inputs.issue)
           else (($l.idea // "") | su_short) end) as $head
        | ((.standup.shared // null) == null) as $never
        | (if $never then su_live else su_unshared end) as $es
        | (if $all then [su_entries[] | select((.excluded // false) == true)] else [] end) as $out
        | "== \($head)",
          (if $never then "Not shared yet: every update" else "New since the last share" end),
          (if (.standup.in_progress.text // "") != "" then "In progress: \(.standup.in_progress.text)" else "In progress: -" end),
          (if ($es | length) == 0 then (if $never then "  no updates yet" else "  nothing new since the last share" end)
           else ($es[] | "  \(.at // "-")  \(.type | su_label)\(if .reviewer then " (\(.reviewer))" else "" end): \(.text)\(if .ref then "  \(.ref)" else "" end)") end),
          ($out[] | "  \(.at // "-")  \(.type | su_label): \(.text) (excluded)");
    # times: an RFC 3339 UTC text as epoch seconds (null when it is not one), the local day of it
    # ($off: the local UTC offset in seconds), the epoch of a day at 00:00
    def su_epoch: (. // "") | tostring | sub("[.][0-9]+Z$"; "Z") | (try fromdateiso8601 catch null);
    def su_day($off): su_epoch | if . == null then null else (. + $off | strftime("%Y-%m-%d")) end;
    def su_day_epoch: "\(.)T00:00:00Z" | fromdateiso8601;
    def su_wday: su_day_epoch | strftime("%a %b %e") | gsub("  +"; " ");
    # su_summary_brief: su_brief of a standup summary object: the changes done in its days (today: the
    # local day of today), its Still going and their blockers
    def su_summary_brief: . as $s
        | su_brief(.since | su_wday; [.days[].done[]] | length; [.days[] | select(.day == $s.today) | .done[]] | length;
                   [.still_going[] | {name, status, now}]);
    # su_sum_lane: one lane, as the standup summary reads it (the lane carries _where: open, closed or
    # cleared, its folder). Its item key (the su_copy ticket, else its first own PR, else the lane), its
    # name (a title in words, else su_name of an own PR title, else the first sentence of the idea), its
    # own PRs, finished or not (state merged, done or closed, or a file in closed/), its status and now line
    def su_sum_lane: . as $l
        | su_own_prs as $own
        | su_entries as $all
        | [$all[] | select((.excluded // false) != true)] as $es
        | ([$l.inputs.ticket, $l.inputs.issue, $l.ingest_from.id] | map(select(. != null and . != "") | tostring) | .[0]) as $given
        | ([($l.branch // "")] + [$own[] | (.title // "")] + [($l.idea // "")] | map([scan("[A-Z][A-Z0-9]+-[0-9]+")]) | flatten | .[0]) as $found
        | ($given // $found) as $ticket
        | ([$own[] | select((.title // "") != "")][0]) as $tpr
        | su_title as $title
        | ([$es[] | select(.type == "main") | .text // ""] | map(select(test("\\S"))) | .[0]) as $main
        | (if ($title // "") != "" then {name: ($title | su_short | su_plain | sub("[.]$"; "")), from: "title"}
           elif $tpr != null then {name: ($tpr.title | su_name($ticket)), from: "pr"}
           elif $main != null then {name: ($main | su_name($ticket)), from: "main"}
           else {name: (($l.idea // "") | (if $ticket != null then gsub("[\\[(]?" + $ticket + "[\\])]?[:. -]*"; "") else . end) | su_idea_name),
                 from: "idea"} end) as $nm
        | ((($l.state // "") | IN("merged", "done", "closed")) or ($l._where // "open") != "open") as $fin
        | ([($l.history // [])[] | strings | select(test("^\\S+ lane closed( \\(.*\\))?$"))][-1] // "" | split(" ")[0] // "") as $closed
        | (if ($l.state // "") == "done" and ($l.state_since // "") != "" then $l.state_since
           elif $closed != "" then $closed else (($l.state_since // "") | su_nz) end) as $finat
        | ([($l.questions // [])[] | select(.answer == null and ((.kind // "") | IN("close", "advice") | not))]) as $openq
        | ([$es[] | select(.type | IN("blocker", "main", "scope", "review", "in_review", "done", "started"))] | last) as $newest
        | ([$es[] | select(.type == "blocker")] | last) as $blk
        | (any(($l.nodes // {})[]; .status == "blocked") or ($l.paused.until // "") != "" or (($newest // {}).type == "blocker")) as $blocked
        | [$own[] | select((.state // "") | IN("MERGED", "CLOSED") | not)] as $openprs
        | (if ($openq | length) > 0 then "needs_you"
           elif $blocked then "blocked"
           elif (($l.state // "") | IN("reviewing", "landable")) or ($fin and ($openprs | length) > 0) then "in_review"
           else "in_progress" end) as $status
        | ($l.standup.in_progress.text // "") as $ip
        | (($blk.text // "") | sub("^blocked: "; "")) as $bt
        | (if $status == "needs_you" then (($openq[-1].title // $openq[-1].text // "") | split("\n")[0]) as $q
               | (if $q != "" then $q elif $bt != "" then $bt else "waits for your answer" end)
           elif $status == "blocked" then (if $bt != "" then $bt elif $ip != "" then $ip else "waits" end)
           elif $ip != "" then $ip
           else ((([$es[] | select(.type == "in_review")] | last) // ([$es[] | select(.type | IN("main", "scope"))] | last) // {}).text // "") end
          | sub(" [(]PR #[0-9]+[)]$"; "") | su_short | su_plain_text) as $now
        | ([$all[] | select(.type == "started") | .at // empty] | min) as $st0
        | ($l | su_group) as $grp
        | {lane: $l.lane, where: ($l._where // "open"), created: ($l.created // ""), ticket: $ticket, repo: $grp.repo, project: $grp.project,
           key: ($ticket // ($own[0].url // null) // $l.lane), name: $nm.name, from: $nm.from, own: $own,
           # the pull requests of an open lane that conflict with their base (pr_conflict), by URL
           conflicts: (if ($l._where // "open") != "open" then [] else [($l.facts.pr // empty), ($l.facts.mentioned // [])[] | objects | select(pr_conflict) | .url // empty | ascii_downcase] end),
           # the merge status of each pull request (pr_status), by URL: those of a closed lane are not read again
           statuses: (if ($l._where // "open") != "open" then {} else [($l.facts.pr // empty), ($l.facts.mentioned // [])[] | objects | select(.url) | {(.url | ascii_downcase): pr_status}] | add // {} end),
           fin: $fin, finat: $finat,
           status: $status, now: $now, start: ($st0 // ([$own[] | (.createdAt // "") | su_nz | select(. != null)] | min) // ($l.created | su_nz)),
           started_ats: [$all[] | select(.type == "started") | .at // empty],
           dones: [$all[] | select(.type == "done") | {ref: (.ref // null), at: ((.at // "") | su_nz), excluded: ((.excluded // false) == true)}],
           has: ((($all | length) > 0 or $ip != "" or ($own | length) > 0) and ($l.state // "") != "queued"),
           # a bookkeeping lane holds no change: no own PR, and the action items of another lane, or an
           # investigate or plan lane that finished, or a lane of no ticket closed before it was done, with no
           # work of its own (no approach, scope, review or done entry: closed or reopened by the orchestrator only).
           # su_sum_part leaves it out
           book: (($own | length) == 0 and ((($l.idea // "") | test("^\\W*action items of lane"; "i"))
                  or ($fin and ((($l.pattern // "") | IN("investigate", "plan")) or (($l.idea // "") | test("investigate only"; "i"))
                                 or ($ticket == null and ($l.state // "") != "done"
                                     and ([($l.history // [])[] | strings | select(test("^\\S+ state (migrated: )?\\S+ -> done(:|$)"))] | length) == 0
                                     and ([$all[] | select(.type | IN("main", "scope", "review", "done"))] | length) == 0))))),
           # what su_summary_opts reads for the project of an item with none: its idea, branch and lane name
           hint: ([(($l.idea // "") | tostring | .[0:400]), ($l.branch // ""), ($l.lane // "")] | join(" ") | ascii_downcase)};
    def su_where_rank: {open: 0, closed: 1, cleared: 2}[.] // 3;
    # su_sum_item: the lanes of one item key, as su_sum_lane gives them: done (every lane finished; with
    # own PRs, each one merged or closed and at least one merged), abandoned (every lane finished, every
    # own PR closed unmerged: left out), else going. A done line for each merged own PR (also while the
    # item is still going), placed by its done entry, else its mergedAt, else the finish time; an
    # excluded done entry hides its line
    def su_sum_item($off):
        (sort_by(.created) | reverse | sort_by(.where | su_where_rank)) as $ls
        | $ls[0] as $h
        | ([$ls[].own[]] | unique_by(.url | ascii_downcase) | sort_by([(.createdAt // ""), (.number // 0)])) as $own
        | all($ls[]; .fin) as $fin
        | [$own[] | select(.state == "MERGED")] as $merged
        | [$own[] | select((.state // "") | IN("MERGED", "CLOSED") | not)] as $open
        | [$ls[].dones[]] as $dones
        | ([$ls[].finat | select(. != null)] | max) as $finat
        | (if ($own | length) == 0 then (if $fin then "done" else "going" end)
           elif $fin and ($open | length) == 0 then (if ($merged | length) > 0 then "done" else "abandoned" end)
           else "going" end) as $kind
        | ({needs_you: 0, blocked: 1, in_review: 2, in_progress: 3}) as $rk
        | ([$ls[] | select(.fin | not)] | if length == 0 then $ls else . end | sort_by($rk[.status]) | .[0]) as $top
        | {key: $h.key, name: $h.name, from: $h.from, kind: $kind, lanes: [$ls[] | {lane, where}], repo: ($h.repo // ""), project: ($h.project // null),
           start: ([$ls[].start | select(. != null)] | min),
           status: $top.status, now: $top.now,
           pr: (($open | last) // ($own | last) | if . == null then null else {n: .number, url: .url}
               + (if (.url // "" | ascii_downcase) as $u | any($ls[].conflicts[]; . == $u) then {conflict: true} else {} end)
               + (([(.url // "" | ascii_downcase) as $u | $ls[].statuses[$u] // empty][0] // pr_status) as $ms | if $ms then {merge_status: $ms} else {} end) end),
           lines: (if $kind == "abandoned" then []
                   elif ($own | length) == 0 then
                       (if $kind != "done" then []
                        else ($dones | last) as $d
                          | if ($d.excluded // false) then [] else [{at: ($d.at // $finat), name: $h.name, name_from: $h.from, pr: null}] end end)
                   else [$merged[] | . as $p
                       | ([$dones[] | select(((.ref // "") | ascii_downcase) == ($p.url | ascii_downcase))] | last) as $d
                       | select(($d.excluded // false) | not)
                       | (($kind == "done" and ($merged | length) == 1) or ($p.title // "") == "") as $own_name
                       | {at: ($d.at // (($p.mergedAt // "") | su_nz) // $finat),
                          name: (if $own_name then $h.name else ($p.title | su_name($h.ticket)) end),
                          name_from: (if $own_name then $h.from else "pr" end),
                          pr: {n: $p.number, url: $p.url, merge_status: "merged"}}] end)};
    # su_summary($now; $off; $days): the standup summary of a list of lanes (each with _where), the object
    # of view-standup.json: since (the day of the oldest started change, at most $days back), today (the
    # local day of $now), still_going (newest start first) and days (newest first, each with its done
    # lines, newest first). A monitor or ingest lane never counts
    # su_sum_part: the part of one lane record in the summary (null: it adds nothing). It reads only the lane
    # (and its _where), never the time, so the engine keeps it per lane file (view-standup.lanes)
    def su_sum_part: . as $l0 |
        if (((.pattern // "") | IN("monitor", "ingest")) or (.state // "") == "monitoring") then null
        else (su_sum_lane | if .has and (.book | not) then . else null end) end
        # a lane that adds nothing still counts for the start day (su_summary_opts $opt.start)
        | if . == null then {skip: true, created: ($l0.created // ""), where: ($l0._where // "open")} else . end;
    def su_summary($now; $off; $days): map(su_sum_part) | su_summary_parts($now; $off; $days);
    # su_summary_parts: the summary from the lane parts (su_sum_part; a null is left out)
    def su_summary_parts($now; $off; $days): su_summary_opts($now; $off; $days; {});
    # su_hint_project($known): the one known project the hint names as a whole word, else null
    # A name with a dash counts as a whole word; a plain word (herdr) only as a folder (plugins/herdr) or
    # a scope ((herdr)), since it is also an everyday word of the ideas
    def su_hint_project($known): (.hint // "") as $h
        | [$known[] | . as $p | ($p | gsub("[^a-z0-9-]"; ".")) as $q
           | select(if ($p | test("-")) then ($h | test("(^|[^a-z0-9-])" + $q + "($|[^a-z0-9-])"))
                    else ($h | test("(^|[^a-z0-9-])[a-z]+/" + $q + "($|[^a-z0-9-])|[(]" + $q + "[)]")) end)]
        | if length == 1 then .[0] else null end;
    # su_summary_opts($now; $off; $days; $opt): su_summary_parts with options. $opt.start: since the start
    # (the day the oldest CLOSED lane was made, else the oldest lane; no window), with the done lines of
    # the archived days ($opt.archive_days, the "day" records of standup-archive.jsonl) no lane gives.
    # $opt.exclude: projects left out (a killed project: every item and archived line of it). An item
    # with no project gets the one project of its repository its idea, branch or lane name names
    def su_summary_opts($now; $off; $days; $opt):
        (($now | su_epoch) + $off | strftime("%Y-%m-%d")) as $today
        | ($today | su_day_epoch) as $t0
        | ($opt.exclude // []) as $ex
        | ($opt.titles // {}) as $tt
        | [.[] | select(. != null)] as $all
        # $opt.titles: the subject of each merged PR on the main branch by number (a squash merge "feat(x):
        # title (#N)"), for an own PR the lane file knows without its title: the name and the project
        | [$all[] | select((.skip // false) | not)
            | .ticket as $tk
            | .own = [(.own // [])[] | (($tt[((.number // 0) | tostring)]) // null) as $t
                | if (.title // "") == "" and $t != null then .title = $t else . end]
            | ([.own[] | select((.title // "") != "")][0]) as $tp
            | (if ((.from // "") | IN("idea", "main")) and $tp != null then .name = ($tp.title | su_name($tk)) | .from = "pr" else . end)
            | (if .project == null then .project = ([.own[] | .title | su_scope] | map(select(. != null)) | .[0]) else . end)] as $ps
        | ($ps | map(select(.project != null)) | group_by(.repo) | map({key: .[0].repo, value: ([.[].project] + $ex + ($opt.projects // []) | unique)}) | from_entries) as $known
        | [$ps[] | if .project == null then . + {project: su_hint_project($known[.repo] // ($ex + ($opt.projects // []) | unique))} else . end
            | select((.project // null) as $p | $p == null or ($ex | index($p) | not))] as $ls
        | ([$ls[].started_ats[] | su_day($off) // empty] | min) as $first
        | (($t0 - $days * 86400) | strftime("%Y-%m-%d")) as $floor
        | (if ($opt.start // false) then
               (([$all[] | select(.where != "open") | .created | su_day($off) // empty] | min)
                // ([$all[] | .created | su_day($off) // empty] | min) // $first // $today) as $s0
               | ([$s0] + [$first // empty] | min)
           elif $first == null then $today elif $first < $floor then $floor else $first end) as $since
        | [$ls | group_by(.key)[] | su_sum_item($off)] as $items
        | {view_version: 1, since: $since, today: $today,
           still_going: ([$items[] | select(.kind == "going")] | sort_by(.start // "") | reverse
               | map((.start | su_day($off)) as $sd
                   | {key, name, name_from: .from, repo, project, status, started: $sd,
                      age_days: (if $sd == null then 0 else ((($t0 - ($sd | su_day_epoch)) / 86400) | floor | if . < 0 then 0 else . end) end),
                      now, pr, lanes})),
           days: ([$items[] | . as $i | .lines[] | select(.at != null) | . + {day: (.at | su_day($off)), key: $i.key, lanes: $i.lanes, repo: $i.repo, project: $i.project}
                   | select(.day != null and .day >= $since)]
               | group_by(.day) | reverse
               | map({day: .[0].day, done: (sort_by(.at) | reverse | map({key, name, name_from, repo, project, pr, lanes, at}))}))}
        # since the start: the done lines of the archived days that no lane gives (by PR, else key), kept out
        # of an excluded project
        | if ($opt.start // false) and (($opt.archive_days // []) | length) > 0 then
            ([.days[].done[] | (.pr.url // .key // "") | ascii_downcase]) as $have
            | ([($opt.archive_days // [])[] | .day as $d | (.done // [])[] | . + {day: $d}
                | . + {repo: (.repo // $opt.repo // ($ls[0].repo) // ""), project: (.project // null)}
                | select((.project // null) as $p | $p == null or ($ex | index($p) | not))
                | select(((.pr.url // .key // "") | ascii_downcase) as $k | $k == "" or ($have | index($k) | not))]
               | unique_by([.day, (.pr.url // .key // .name)])) as $old
            | .days = ((.days | map({day, done: .done}))
                + ($old | group_by(.day) | map({day: .[0].day, done: map(del(.day))}))
                | group_by(.day) | map({day: .[0].day, done: ([.[].done[]] | sort_by(.at // "") | reverse)})
                | sort_by(.day) | reverse | map(select(.day >= $since)))
          else . end
        # the groups the items fall in (su_gorder): a front end shows one heading for each, in this order
        | . + {groups: ([.still_going[], .days[].done[]] | su_gorder)}
        # the plain summary on top of every standup (su_brief)
        | . + {summary: su_summary_brief};
    def su_glyph: {in_progress: "◐", in_review: "◐", blocked: "■", needs_you: "■"}[.] // "◐";
    def su_age: if . == 0 then "today" elif . == 1 then "1 day" else "\(.) days" end;
    def su_dlabel($today): . as $d | ((($today | su_day_epoch) - ($d | su_day_epoch)) / 86400) as $n
        | if $n == 0 then "Today · \($d | su_wday)" elif $n == 1 then "Yesterday · \($d | su_wday)" else ($d | su_wday) end;
    def su_status_label: {in_progress: "In progress", in_review: "In review", blocked: "Blocked", needs_you: "Waits for you"}[.] // .;
    def su_going_lines: "   \(.status | su_glyph) \(.name)  \(.age_days | su_age)",
        "     \(if (.status | IN("blocked", "needs_you")) then "blocked: " else "" end)\(if .now != "" then .now else "started" end)\(if .pr then "  #\(.pr.n)" else "" end)";
    # the plain text of the standup summary (lane.sh standup summary): the blocks of the panel screen
    # Day first: Still going (started earlier, not finished; left out when it has none), then one block
    # per day, newest first; under each block one heading per repository (su_gorder), its
    # items under it by project (su_porder); a blank line between blocks only
    def su_summary_text:
        . as $s
        | ([(if (.still_going | length) > 0 then
                [["Still going (started earlier, not finished)"] + [.still_going | su_bygroup | .[] | "  \(.group.label)", (.items[] | su_going_lines)]]
             else [] end)[],
            (.days[] | select((.done | length) > 0)
                | [.day | su_dlabel($s.today)] + [.done | su_bygroup | .[] | "  \(.group.label)", (.items[] | "   ✓ \(.name)\(if .pr then "  #\(.pr.n)" else "" end)")])]) as $blocks
        | "Standup since \(.since | su_wday)", "",
        (.summary // su_summary_brief), "",
        (if ($blocks | length) == 0 then "Still going (started earlier, not finished)", " nothing"
         else ($blocks | to_entries[] | (if .key > 0 then "" else empty end), .value[]) end),
        (.archive // null | select(. != null and ((.entries // 0) + (.days // 0)) > 0)
            | "", "Archive: \(.entries) update\(if .entries == 1 then "" else "s" end), \(.days) day\(if .days == 1 then "" else "s" end)\(if .through then " before \(.through | su_wday)" else "" end) (lane.sh standup archive)");
    # The archive (lane.sh standup archive; standup_archive_run): standup-archive.jsonl beside the lane
    # files, one record a line, never rewritten: {kind: "entry", lane, created, key, name, archived_at, day,
    # entry} for an entry moved out of a lane file; {kind: "day", day, archived_at, done} for a summary day
    # older than the window; {kind: "run", at, through, entries, days} for a run that moved something
    # (through: the first day of the window then; the days before it are archived).
    # su_floor: the first local day of the window, $days days before the local day of $now
    def su_floor($now; $off; $days): ((((($now | su_epoch) + $off) | strftime("%Y-%m-%d")) | su_day_epoch) - $days * 86400) | strftime("%Y-%m-%d");
    # su_archive_split($floor; $off): the entries of a lane (with _where) that stay and those that move. An
    # entry moves when it is shared (at or before standup.shared) or its local day is before $floor; it
    # stays when it is the newest of its type and the lane still runs, or that entry is in the window, or
    # it is the newest title: the summary reads the status, the now line and the done lines from them.
    # A monitor or ingest lane keeps everything
    def su_archive_split($floor; $off):
        (.standup.entries // []) as $all
        | (.standup.shared // null) as $m
        | ((((.state // "") | IN("merged", "done", "closed")) or (._where // "open") != "open")) as $fin
        | if ((.pattern // "") | IN("monitor", "ingest")) or (.state // "") == "monitoring" then {keep: $all, move: []}
          else [$all[] | . as $e | (($e.at // "") | su_day($off)) as $d
                | (($e.id // 0) == ([$all[] | select(.type == $e.type) | .id // 0] | max)) as $newest
                | (($m != null and ($e.id // 0) <= $m) or ($d != null and $d < $floor)) as $due
                | ($newest and ($e.type == "title" or ($fin | not) or $d == null or $d >= $floor)) as $keep
                | {e: $e, move: ($due and ($keep | not))}]
            | {keep: [.[] | select(.move | not) | .e], move: [.[] | select(.move) | .e]} end;
    # su_archive_records: the archive records of the entries that move (the lane carries _where)
    def su_archive_records($floor; $off; $now): . as $l
        | su_archive_split($floor; $off).move as $mv
        | if ($mv | length) == 0 then empty else
            su_sum_lane as $s
            | $mv[] | {kind: "entry", lane: $l.lane, created: ($l.created // ""), key: $s.key, name: $s.name, repo: $s.repo, project: $s.project,
                       archived_at: $now, day: ((.at // "") | su_day($off)), entry: .} end;
    # su_archive_apply: the lane without the entries that move, and standup.archived {n, top, at}
    def su_archive_apply($floor; $off; $now): su_archive_split($floor; $off) as $s
        | if ($s.move | length) == 0 then . else
            .standup.entries = $s.keep
            | .standup.archived = ((.standup.archived // {}) as $a
                | {n: (($a.n // 0) + ($s.move | length)), top: ([($a.top // 0)] + [$s.move[].id // 0] | max), at: $now}) end;
    # su_archive_view($since): the archive records (slurped) as one object, the days newest first, each
    # with its done lines and its entries (a title entry never shown); $since "" for every day. counts:
    # every archived entry shown and every archived day; through: the window start of the newest run
    # A record from before the groups has no repo: $repo (the repository of the lane folder), no project.
    # groups: the groups of the done lines and entries shown (su_gorder)
    def su_archive_view($since; $repo):
        def grp: . + {repo: (.repo // $repo), project: (.project // null)};
        . as $rs
        | ([$rs[] | select(.kind == "run") | .through // empty] | max) as $through
        | ([$rs[] | select(.kind == "entry" and (.entry.type // "") != "title")] | unique_by([.lane, .created, .entry.id])) as $es
        | ([$rs[] | select(.kind == "day")] | unique_by(.day)) as $ds
        | ([$ds[].day] + [$es[] | .day // ""] | unique | map(select($since == "" or (. != "" and . >= $since))) | sort | reverse
           | (map(select(. != "")) + map(select(. == ""))) ) as $days
        | {view_version: 1, through: $through, counts: {entries: ($es | length), days: ($ds | length)},
           days: [$days[] as $d | {day: $d,
               done: [$ds[] | select(.day == $d) | .done[] | grp],
               entries: ([$es[] | select((.day // "") == $d)] | sort_by(.entry.at // "")
                   | map(grp | {lane, key, name, repo, project} + (.entry | {id, type, at: (.at // null), text}
                       + (if .reviewer then {reviewer} else {} end) + (if .ref then {ref} else {} end) + (if .excluded then {excluded} else {} end))))}]}
        | . + {groups: ([.days[] | .done[], .entries[]] | su_gorder)};
    # the plain text of the archive (lane.sh standup archive)
    def su_archive_text:
        if (.days | length) == 0 then "Standup archive: nothing archived"
        else . as $a
            | "Standup archive\(if .through then " (before \(.through | su_wday))" else "" end)",
            ((.groups // ([.days[] | .done[], .entries[]] | su_gorder))[] as $g
                | "", $g.label,
                  ($a.days[] | {day, done: ([.done[] | select(su_ingroup($g))] | su_porder), entries: [.entries[] | select(su_ingroup($g))]}
                   | select((.done | length) + (.entries | length) > 0)
                   | "  \(if .day == "" then "No date" else (.day | su_wday) end)",
                     (.done[] | "   ✓ \(.name)\(if .pr then "  #\(.pr.n)" else "" end)"),
                     (.entries[] | "   · \(.type | su_label) · \(.name): \(.text)\(if .reviewer then " (from \(.reviewer))" else "" end)\(if .excluded then " (excluded)" else "" end)")))
        end;
    # su_note($title; $off; $today): the note from a list of su_copy records: each ticket once (its changes
    # and PR links together); an empty block left out; a blank line after the title and between blocks.
    # Day first: Still going (Working: one bold status line, then context), then one block per day of the
    # tickets done (merged, no summary; the local day of their newest done update, else $today), newest
    # first, then Next (work tied to no ticket and no PR). Under each bold block heading one italic
    # heading per repository (su_gorder), its items under it by project
    def su_note($title; $off; $today):
        map(select(.show)) as $rs
        | ([$rs | group_by(.key)[] | select(all(.[]; .done)) | .[0].key]) as $dk
        | ([$rs[] | select(.key as $k | $dk | index([$k]))] | group_by(.key)
            | map(([.[].done_at // empty] | max) as $at | (($at // "") | su_day($off)) as $d | map(. + {day: ($d // $today)})) | flatten) as $done
        | ([$rs[] | select(.key as $k | $dk | index([$k]) | not)]) as $open
        | def blk($h; $sec; $items):
            [$items | su_bygroup | .[] | (.items | su_note_secs | map(select(.[0] == $sec)) | (.[0][1] // [])) as $ls
                | .group.label as $gl | select(($ls | length) > 0) | (["_\($gl)_"] + $ls) | join("\n")] as $ps
            | if ($ps | length) == 0 then empty else "**\($h)**\n" + ($ps | join("\n")) end;
          ([blk("Still going"; "Working"; $open),
            ([$done[].day] | unique | reverse | .[] as $d | blk($d | su_dlabel($today); "Done"; [$done[] | select(.day == $d)])),
            blk("Next"; "Next"; $open)]) as $blocks
        # the summary on top (su_brief): each ticket once, done when all its parts are, else its status as
        # in su_note_secs (Blocked, then In progress, then In review)
        | ([$rs | group_by(.key)[] | {name: .[0].name, done: all(.[]; .done),
               st: ([.[] | select(.done | not) | .status] as $st | first(($st[] | select(.kind == "Blocked")), ($st[] | select(.kind == "In progress")), ($st[] | select(.kind == "In review"))) // {kind: "In progress", text: ""})}]) as $its
        | su_brief(null; [$its[] | select(.done)] | length; null;
                   [$its[] | select(.done | not) | {name, status: ({"Blocked": "blocked", "In review": "in_review"}[.st.kind] // "in_progress"), now: .st.text}]) as $brief
        | "**\($title)**", "",
          $brief, "",
          (if ($blocks | length) == 0 then "nothing new since the last share" else ($blocks | join("\n\n")) end);
    # the note to paste into Slack of the same items (lane.sh standup summary --note): Still going (one
    # bold status line each), then one block per day of finished changes, newest first.
    # Day first: one bold heading per block, under it one italic heading per repository, its items by project
    def su_sum_head: "- **\(.name)**\(if .pr then ": [#\(.pr.n)](\(.pr.url))" else "" end)";
    def su_day_block($today): "**\(.day | su_dlabel($today))**\n"
        + ([.done | su_bygroup | .[] | (["_\(.group.label)_"] + [.items[] | su_sum_head]) | join("\n")] | join("\n"));
    def su_summary_note($title):
        . as $s
        | ([(if (.still_going | length) > 0 then
                "**Still going**\n" + ([.still_going | su_bygroup | .[] | (["_\(.group.label)_"]
                    + [.items[] | su_sum_head, "  - **\(.status | su_status_label):** \(if .now != "" then .now else "started" end)"]) | join("\n")] | join("\n"))
             else empty end),
            (.days[] | select((.done | length) > 0) | su_day_block($s.today))]) as $blocks
        | "**\($title)**", "",
          (.summary // su_summary_brief), "",
          (if ($blocks | length) == 0 then "nothing done or going since \(.since | su_wday)" else ($blocks | join("\n\n")) end);
    # su_day_brief($d): the summary line of one day of a standup summary object: how many changes
    # finished that day, in how many projects
    def su_day_brief($d):
        ([.days[] | select(.day == $d) | .done[]]) as $ds
        | ($ds | su_gorder | length) as $np
        | if ($ds | length) == 0 then "Nothing finished on \($d | su_wday)."
          else "\($ds | length) change\(if ($ds | length) == 1 then "" else "s" end) finished on \($d | su_wday)\(if $np > 1 then ", in \($np) projects" else "" end)." end;
    # su_day_note($d): the note to paste into Slack of one day (lane.sh standup copy --day, standup summary
    # --day --note; the panel day copy): a bold title, the summary line of that day, then the day block
    def su_day_note($d):
        . as $s
        | ([.days[] | select(.day == $d and (.done | length) > 0)]) as $ds
        | "**Standup, \($d | su_wday)**", "",
          su_day_brief($d),
          ($ds[] | "", su_day_block($s.today));
'

# standup_utc_offset: the local UTC offset in seconds (date +%z), for the local days of su_summary
standup_utc_offset() {
    local z s h m
    z="$(date +%z 2>/dev/null)"
    case "$z" in [+-][0-9][0-9][0-9][0-9]) ;; *) echo 0; return 0 ;; esac
    s="${z:0:1}" h="${z:1:2}" m="${z:3:2}"
    echo "$s$((10#$h * 3600 + 10#$m * 60))"
}

# standup_repo_name DIR: sets STANDUP_REPO_NAME to the name of the repository of DIR: the folder of its
# main checkout (the parent of the git common dir), so a worktree gives the repository's own name; empty
# when DIR is no git checkout. Kept for the last DIR asked (a lane folder's files share one repository)
STANDUP_REPO_DIR="" STANDUP_REPO_NAME=""
standup_repo_name() {
    local d="$1" c
    [ "$d" != "$STANDUP_REPO_DIR" ] || return 0
    STANDUP_REPO_DIR="$d" STANDUP_REPO_NAME=""
    [ -n "$d" ] && [ -d "$d" ] || return 0
    c="$(cd "$d" 2>/dev/null && c="$(git rev-parse --git-common-dir 2>/dev/null)" && cd "$c" 2>/dev/null && pwd)" || return 0
    case "$c" in
    */.git) c="${c%/.git}" ;;
    *.git) c="${c%.git}" ;;
    esac
    STANDUP_REPO_NAME="${c##*/}"
}

# standup_folder_project REPO BRANCH BASE: the one plugin or package folder (plugins/X, packages/X,
# apps/X, libs/X, services/X, crates/X, modules/X) the changes of BRANCH since BASE touch; nothing when
# they touch none, more than one, or git cannot tell (a branch gone after its merge)
standup_folder_project() {
    local r="$1" b="$2" base="$3" bref="" href="" x
    for x in "origin/$base" "$base"; do git -C "$r" rev-parse -q --verify "$x^{commit}" >/dev/null 2>&1 && { bref="$x"; break; }; done
    for x in "$b" "origin/$b"; do git -C "$r" rev-parse -q --verify "$x^{commit}" >/dev/null 2>&1 && { href="$x"; break; }; done
    [ -n "$bref" ] && [ -n "$href" ] || return 0
    git -C "$r" diff --name-only "$bref...$href" 2>/dev/null |
        awk -F/ 'NF > 2 && $1 ~ /^(plugins|packages|apps|libs|services|crates|modules)$/ { print $2 }' | LC_ALL=C sort -u |
        awk '{ n++; p = $0 } END { if (n == 1) print p }'
}

# standup_lane_extra: sets STANDUP_LANE_JSON to the lane JSON on stdin (one line) with what only git
# knows, for su_group: _repo (the name of its repository, standup_repo_name of .repo) and, when no PR
# title of it has a scope, _project (standup_folder_project of its branch); the lane unchanged when git
# tells nothing. Give the lane as a here-string (standup_lane_extra <<<"$j"), not through a pipe, so it
# runs in the reading shell and the repository name is kept from one lane to the next
# With STANDUP_GIT_ID set (the lane file's id, "WHERE STAMP PATH") the git facts are kept per lane file:
# a line "ID<TAB>SC<TAB>REPO NAME<TAB>PROJECT" in STANDUP_GIT_HAVE is used instead of git, and a new one
# is appended to the file STANDUP_GIT_NEW. They change only with the file (its stamp) and whether a PR
# title has a scope (SC), never with the jq program: a new STANDUP_JQ builds every part again, git-free
STANDUP_LANE_JSON="" STANDUP_GIT_ID="" STANDUP_GIT_HAVE="" STANDUP_GIT_NEW=""
standup_lane_extra() {
    local j info r b base sc p="" name="" k line
    j="$(cat)"
    info="$(printf '%s\n' "$j" | jq -r "$STANDUP_JQ"' [(.repo // ""), (.branch // ""), (.facts.pr.baseRefName // "main"),
        (if ([su_own_prs[] | .title | su_scope] + [(.facts.pr.title // null) | su_scope] | map(select(. != null)) | length) > 0 then "1" else "0" end)] | @tsv' 2>/dev/null)" ||
        { STANDUP_LANE_JSON="$(printf '%s\n' "$j" | jq -c '.' 2>/dev/null)"; return 0; }
    IFS=$'\t' read -r r b base sc <<<"$info"
    k="$STANDUP_GIT_ID"$'\t'"$sc"$'\t' line=""
    if [ -n "$STANDUP_GIT_ID" ]; then
        case $'\n'"$STANDUP_GIT_HAVE" in *$'\n'"$k"*) line="$(printf '%s\n' "$STANDUP_GIT_HAVE" | grep -F -m 1 -- "$k")" ;; esac
    fi
    if [ -n "$line" ]; then
        line="${line#"$k"}" name="${line%%$'\t'*}" p="${line#*$'\t'}"
    else
        standup_repo_name "$r"
        name="$STANDUP_REPO_NAME"
        if [ "$sc" = 0 ] && [ -n "$b" ] && [ -n "$name" ]; then p="$(standup_folder_project "$r" "$b" "$base")"; fi
        [ -z "$STANDUP_GIT_ID" ] || [ -z "$STANDUP_GIT_NEW" ] || printf '%s%s\t%s\n' "$k" "$name" "$p" >>"$STANDUP_GIT_NEW" 2>/dev/null
    fi
    STANDUP_LANE_JSON="$(printf '%s\n' "$j" | jq -c --arg r "$name" --arg p "$p" '. + (if $r != "" then {_repo: $r} else {} end) + (if $p != "" then {_project: $p} else {} end)')"
}

# standup_summary_files DIR: the lane files the standup summary reads, one per line with its folder:
# "open|closed|cleared<TAB>path". Open and CLOSED lanes, and the cleared ones changed within
# STANDUP_SUMMARY_DAYS + 1 days (lane.sh clear keeps the file; an older one has nothing to show).
# STANDUP_SUMMARY_ALL=1: every CLOSED and cleared file, whatever its age (the archive run reads them all)
standup_summary_files() {
    local d="$1" f w age=() ws="closed cleared"
    [ -n "${STANDUP_SUMMARY_ALL:-}" ] || age=(-mtime "-$((STANDUP_SUMMARY_DAYS + 1))")
    # STANDUP_NO_CLEARED=1: not the cleared ones (standup_summary_ids has their lines from its cache)
    [ -z "${STANDUP_NO_CLEARED:-}" ] || ws=closed
    for f in "$d"/*.yaml; do [ -f "$f" ] && printf 'open\t%s\n' "$f"; done
    # a CLOSED or cleared lane file not changed within the period (and a day) adds nothing: it is
    # finished and its done entries are older than the period. (A change that shares a ticket with
    # such an old lane counts its age from its own lanes only.)
    for w in $ws; do
        f="$d/closed"; [ "$w" = closed ] || f="$d/closed/cleared"
        [ ! -d "$f" ] || find "$f" -maxdepth 1 -name '*.yaml' ${age[@]+"${age[@]}"} 2>/dev/null | LC_ALL=C sort |
            while IFS= read -r f; do printf '%s\t%s\n' "$w" "$f"; done
    done
    return 0
}

# standup_stamps: "STAMP<TAB>PATH" for each NUL-separated path on stdin that still exists. STAMP is the
# mtime (to the nanosecond where stat has it), the size and the inode: lane.sh writes a new file and
# moves it over the old one, so a rewrite in the same second with the same size is a new stamp. The stat
# flavour is chosen once (GNU, else BSD); a file gone by now prints nothing and no error.
standup_stamps() {
    if stat --version >/dev/null 2>&1; then
        xargs -0 stat --printf '%.9Y.%s.%i\t%n\n' 2>/dev/null
    else
        xargs -0 stat -f '%m.%z.%i%t%N' 2>/dev/null
    fi
    return 0
}

# standup_summary_ids DIR: one line per lane file the summary reads, "WHERE STAMP PATH", in the order of
# standup_summary_files. Each stamp is joined to its own path, never by line; WHERE comes from the
# listing of that path, so a file that moved has its new place under its new path. A file that vanished
# since the listing is left out.
# STAMPS (the engine's view-standup.stamps): the cleared lines from that file while the cleared folder's
# own stamp is the one it holds, so a tick stats one folder, not each cleared file (hundreds of them, slow
# on a Windows drive under WSL). Every write of a lane file is a new file and a rename (write_yaml,
# lane.sh clear), which gives the folder a new stamp. Only with STANDUP_SUMMARY_ALL: an age filter
# changes with the clock
standup_summary_ids() {
    local list stamps out sc="${2:-}" ck="" have="" cl="" tmp
    if [ -n "$sc" ] && [ -n "${STANDUP_SUMMARY_ALL:-}" ] && [ -d "$1/closed/cleared" ]; then
        ck="$(printf '%s\0' "$1/closed/cleared" | standup_stamps)"
        if [ -n "$ck" ] && [ -f "$sc" ] && { IFS= read -r have <"$sc"; } 2>/dev/null && [ "$have" = "$ck" ]; then
            cl="$(tail -n +2 "$sc")" || ck=""
            [ -z "$ck" ] || ck=same
        fi
    fi
    if [ "$ck" = same ]; then list="$(STANDUP_NO_CLEARED=1 standup_summary_files "$1")"; else list="$(standup_summary_files "$1")"; fi
    out=""
    if [ -n "$list" ]; then
        stamps="$(printf '%s\n' "$list" | cut -f2- | tr '\n' '\0' | standup_stamps)"
        [ -z "$stamps" ] || out="$(awk -F '\t' 'NR == FNR { i = index($0, "\t"); if (i) s[substr($0, i + 1)] = substr($0, 1, i - 1); next }
            { p = substr($0, index($0, "\t") + 1) } (p in s) { print $1 " " s[p] " " p }' \
            <(printf '%s\n' "$stamps") <(printf '%s\n' "$list"))"
    fi
    [ -z "$out" ] || printf '%s\n' "$out"
    if [ "$ck" = same ]; then
        [ -z "$cl" ] || printf '%s\n' "$cl"
    elif [ -n "$ck" ] && tmp="$(mktemp "$sc.XXXXXX" 2>/dev/null)"; then
        # the folder's stamp was taken before its files were listed: a write after it gives a new stamp
        if { printf '%s\n' "$ck"; printf '%s\n' "$out" | { grep '^cleared ' || :; }; } >"$tmp"; then mv -f "$tmp" "$sc"; else rm -f "$tmp"; fi
    fi
    return 0
}

# standup_summary DIR NOW: the object of view-standup.json (su_summary) for the lane folder DIR at the
# time NOW (RFC 3339 UTC), local days by the UTC offset of now. One jq over every lane file
# With CACHE (the engine's view-standup.lanes), only the lane files whose stamp changed are read: the
# cache holds each file's part (su_sum_part) as "WHERE STAMP PATH<TAB>PART", after a first line with the
# version of the jq program; a part of another version is built again. Without CACHE every file is read
# and nothing is written (lane.sh standup summary). DAYS: the window, STANDUP_SUMMARY_DAYS by default.
# The counts of the archive (standup-archive.json, standup_archive_meta), when there is one, as .archive
# DAYS "start": since the start (su_summary_opts): every CLOSED and cleared lane file, whatever its age,
# and the archived days. The projects of standup-settings.json exclude_projects are left out always
standup_summary() {
    local d="$1" t="$2" c="${3:-}" n="${4:-$STANDUP_SUMMARY_DAYS}" arch ids ver have="" keep built id rest f j tmp start="" opt
    [ "$n" != start ] || { start=1; n=36500; }
    ids="$(STANDUP_SUMMARY_ALL="${start:-${STANDUP_SUMMARY_ALL:-}}" standup_summary_ids "$d" ${c:+"$d/view-standup.stamps"})"
    ver="v$(printf '%s' "$STANDUP_JQ" | cksum | cut -d ' ' -f1)"
    if [ -n "$c" ] && [ -f "$c" ] && [ "$(head -n 1 "$c" 2>/dev/null)" = "$ver" ]; then have="$(tail -n +2 "$c")"; fi
    # the parts of unchanged files, then the files to read
    keep="$(awk -F '\t' 'NR == FNR { if (NF > 1) c[$1] = $0; next } ($0 in c) { print c[$0] }' <(printf '%s\n' "$have") <(printf '%s\n' "$ids"))"
    # the git facts of each lane file (standup_lane_extra), kept beside the cache: <cache>.git
    local gnew=""
    if [ -n "$c" ]; then
        STANDUP_GIT_HAVE="$(cat "$c.git" 2>/dev/null)"
        gnew="$(mktemp "$c.git.XXXXXX" 2>/dev/null)" || gnew=""
    fi
    built="$(awk -F '\t' 'NR == FNR { if (NF > 1) c[$1] = 1; next } $0 != "" && !($0 in c)' <(printf '%s\n' "$have") <(printf '%s\n' "$ids") |
        while IFS= read -r id; do
            rest="${id#* }"; f="${rest#* }"
            j="$(read_json "$f" 2>/dev/null)" || continue
            # through a pipe, not an argument: a lane file can pass the size limit of one argument
            case "$j" in ("{"*) STANDUP_GIT_ID="${gnew:+$id}" STANDUP_GIT_NEW="$gnew" standup_lane_extra <<<"$j" && [ -n "$STANDUP_LANE_JSON" ] && printf '%s\t%s\n' "$id" "$STANDUP_LANE_JSON" ;; esac
        done | jq -rR "$STANDUP_JQ"' capture("^(?<id>(?<w>[a-z]+) [^\t]*)\t(?<j>.*)$") | (.j | fromjson) as $j
            | select($j | type == "object") | "\(.id)\t\($j + {_where: .w} | su_sum_part | tojson)"')"
    # the kept facts of the lane files read now, then the new ones
    if [ -n "$gnew" ]; then
        { awk -F '\t' 'NR == FNR { if ($0 != "") i[$0] = 1; next } ($1 in i)' <(printf '%s\n' "$ids") <(printf '%s\n' "$STANDUP_GIT_HAVE"); cat "$gnew"; } >"$gnew.all" 2>/dev/null &&
            mv -f "$gnew.all" "$c.git" 2>/dev/null
        rm -f "$gnew" "$gnew.all"
    fi
    STANDUP_GIT_HAVE=""
    if [ -n "$c" ]; then
        tmp="$(mktemp "$c.XXXXXX")" || tmp=""
        if [ -n "$tmp" ]; then
            if { printf '%s\n' "$ver"; [ -z "$keep" ] || printf '%s\n' "$keep"; [ -z "$built" ] || printf '%s\n' "$built"; } >"$tmp"; then mv "$tmp" "$c"; else rm -f "$tmp"; fi
        fi
    fi
    arch="$(jq -c 'select(type == "object") | {entries: (.entries // 0), days: (.days // 0), through: (.through // null)}' "$d/standup-archive.json" 2>/dev/null)"
    [ -n "$arch" ] || arch=null
    # the titles go through a file, not an argument: they can pass the size limit of one argument
    opt="$(standup_settings "$d" | jq -c --arg s "$start" --slurpfile t <(standup_main_titles "$d") --slurpfile p <(standup_main_projects "$d") \
        '{start: ($s != ""), exclude: (.exclude_projects // []), titles: ($t[0] // {}), projects: ($p[0] // [])}')"
    { [ -z "$keep" ] || printf '%s\n' "$keep"; [ -z "$built" ] || printf '%s\n' "$built"; } | cut -f2- |
        jq -cs --arg now "$t" --argjson off "$(standup_utc_offset)" --argjson days "$n" --argjson arch "$arch" --slurpfile opt <(printf '%s\n' "$opt") \
            --slurpfile ad <(if [ -n "$start" ] && [ -f "$d/standup-archive.jsonl" ]; then jq -c 'objects | select(.kind == "day")' "$d/standup-archive.jsonl" 2>/dev/null; fi) \
            "$STANDUP_JQ"' su_summary_opts($now; $off; $days; $opt[0] + {archive_days: $ad}) + (if $arch != null then {archive: $arch} else {} end)'
}

# standup_main_ref DIR: the main branch of the repository whose git common dir holds the lane folder
# DIR (origin/main, else main, else origin/master, else master); nothing when DIR is in no git dir
standup_main_ref() {
    local r
    for r in origin/main main origin/master master; do
        git --git-dir "$1/.." rev-parse -q --verify "$r^{commit}" >/dev/null 2>&1 && { echo "$r"; return 0; }
    done
    return 0
}

# standup_main_titles DIR: {"N": subject} of each commit on the main branch whose subject ends "(#N)"
# (a squash merge names its PR so), the newest 5000; {} without git. The titles of old own PRs, which
# the lane files kept without them
standup_main_titles() {
    local m
    m="$(standup_main_ref "$1")"
    [ -n "$m" ] || { echo '{}'; return 0; }
    git --git-dir "$1/.." log -n 5000 --format=%s "$m" 2>/dev/null |
        jq -cRn '[inputs | capture("^(?<t>.*) [(]#(?<n>[0-9]+)[)]$") | {key: .n, value: .t}] | reverse | from_entries' 2>/dev/null || echo '{}'
}

# standup_main_projects DIR: the plugin and package folders on the main branch (plugins/X, packages/X,
# apps/X, libs/X, services/X, crates/X, modules/X, archived/X) as a JSON list; [] without git
standup_main_projects() {
    local m
    m="$(standup_main_ref "$1")"
    [ -n "$m" ] || { echo '[]'; return 0; }
    git --git-dir "$1/.." ls-tree -d --name-only "$m" plugins/ packages/ apps/ libs/ services/ crates/ modules/ archived/ 2>/dev/null |
        jq -cRn '[inputs | split("/") | select(length == 2) | .[1]] | unique' 2>/dev/null || echo '[]'
}

# standup_settings DIR: standup-settings.json of the lane folder DIR, else {}: since ("start" for the
# whole history in the panel and lane.sh standup summary, else the window) and exclude_projects (the
# projects the standup leaves out, such as a removed plugin). lane.sh standup settings writes it
standup_settings() {
    jq -c 'if type == "object" then . else {} end' "$1/standup-settings.json" 2>/dev/null || echo '{}'
}

# standup_days DIR: the DAYS of standup_summary the settings ask for: start, else STANDUP_SUMMARY_DAYS
standup_days() {
    if [ "$(standup_settings "$1" | jq -r '.since // ""')" = start ]; then echo start; else echo "$STANDUP_SUMMARY_DAYS"; fi
}

# standup_view_write DIR: view-standup.json beside view.json (the object of su_summary), written only
# when its content changes. A cheap key first: the local day and each lane file's place, stamp and path
# (standup_summary_ids, in view-standup.key); the same key builds nothing. A build that fails keeps the
# last good view-standup.json and writes its reason (the first jq error line) to view-standup.error, which
# the panel shows; the engine prints that one line to stderr once per new reason. A good build removes it
standup_view_write() {
    local d="$1" key out tmp err why
    key="$(date +%Y-%m-%d) $(cat "$d/standup-archive.json" 2>/dev/null) $(standup_settings "$d")
$(STANDUP_SUMMARY_ALL="$([ "$(standup_days "$d")" != start ] || echo 1)" standup_summary_ids "$d" "$d/view-standup.stamps")"
    if [ -f "$d/view-standup.json" ] && [ -f "$d/view-standup.key" ] && [ "$(cat "$d/view-standup.key" 2>/dev/null)" = "$key" ]; then return 0; fi
    err="$(mktemp "$d/view-standup.err.XXXXXX")" || return 0
    if ! out="$(standup_summary "$d" "$(now)" "$d/view-standup.lanes" "$(standup_days "$d")" 2>"$err")" || [ -z "$out" ]; then
        why="$(grep -m 1 '^jq: error' "$err" || head -n 1 "$err")"
        why="${why:-the jq program printed nothing}"
        rm -f "$err"
        if [ "$(cat "$d/view-standup.error" 2>/dev/null)" != "$why" ]; then
            echo "standup summary failed: $why" >&2
            tmp="$(mktemp "$d/view-standup.error.XXXXXX")" || return 0
            if printf '%s\n' "$why" >"$tmp"; then mv "$tmp" "$d/view-standup.error"; else rm -f "$tmp"; fi
        fi
        return 0
    fi
    rm -f "$err" "$d/view-standup.error"
    if [ "$(cat "$d/view-standup.json" 2>/dev/null)" != "$out" ]; then
        tmp="$(mktemp "$d/view-standup.json.XXXXXX")" || return 0
        if printf '%s\n' "$out" >"$tmp"; then mv "$tmp" "$d/view-standup.json"; else rm -f "$tmp"; fi
    fi
    tmp="$(mktemp "$d/view-standup.key.XXXXXX")" || return 0
    if printf '%s\n' "$key" >"$tmp"; then mv "$tmp" "$d/view-standup.key"; else rm -f "$tmp"; fi
}

# standup_archive_view DIR SINCE [REPO]: the archive of the lane folder DIR as one object (su_archive_view),
# the days from SINCE on ("" for every day); an empty archive when there is no file yet. REPO: the
# repository's name for a record from before the groups (standup_repo_name)
standup_archive_view() {
    local a="$1/standup-archive.jsonl"
    [ -f "$a" ] || a=/dev/null
    jq -cs --arg s "$2" --arg r "${3:-}" "$STANDUP_JQ"' [.[] | objects] | su_archive_view($s; $r)' "$a"
}

# standup_archive_meta DIR: standup-archive.json, the counts the summary shows ({entries, days, through}),
# from the archive file; atomically
standup_archive_meta() {
    local d="$1" out tmp
    out="$(standup_archive_view "$d" "" | jq -c '{entries: .counts.entries, days: .counts.days, through}')" || return 0
    tmp="$(mktemp "$d/standup-archive.json.XXXXXX")" || return 0
    if printf '%s\n' "$out" >"$tmp"; then mv "$tmp" "$d/standup-archive.json"; else rm -f "$tmp"; fi
}
