#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR disable=SC2016  # jq programs in single quotes
# costs.sh -- the estimated cost and token spend of a lane, per node run, from the agents' own
# transcripts. Read only: it never writes to a transcript, never sends one anywhere, and makes no
# model call. The panel's observability tab shows the result (sub-tab costs).
#
# Usage:
#   costs.sh collect --repo DIR [--lane L]   every open lane of the repository (or lane L, open or
#       closed): read what is new in each agent's transcript and write <lane dir>/costs/<lane>.json.
#       Prints COSTS <lane> <total cost> (or "unknown") per lane.
#   costs.sh fetch                            the timer (engine.sh loop): collect for every
#       repository of lane_repos, at most every HERDR_GRAPH_COSTS_EVERY seconds (300, at least 60).
#       One collector at a time (a lock); a running one makes this print BUSY.
#   costs.sh show --repo DIR --lane L         print the lane's cache file.
#
# Sources (read only):
#   Claude Code  ${CLAUDE_CONFIG_DIR:-~/.claude}/projects/*/<session id>.jsonl and its subagents'
#       files <session id>/subagents/*.jsonl: message.usage of each assistant message (input,
#       output, cache read, cache write by lifetime), its model and time. Lines of one message id
#       repeat the same usage: each id counts once.
#   Codex        ${CODEX_HOME:-~/.codex}/sessions/**/rollout-*-<session id>.jsonl: the token_count
#       events (last_token_usage; input less cached input is input, cached input is cache read)
#       and the model of the latest turn_context. A repeated event (the same running total) counts once.
#   agy          ~/.gemini/antigravity-cli/brain/<conversation id>/.system_generated/logs/
#       transcript.jsonl and the same file of each of its subagents: the tokens and the model of
#       each model answer. It records no cost, and references/prices.json holds no Gemini price:
#       the tokens show, the cost shows as not known.
#   OpenCode     not read: its storage is a SQLite database. Such a run shows as unknown.
# The agents of a lane and their session ids: the lane file's .agents (lane.sh record_agents) and
# its "agents recorded:" history lines (an earlier session of the same agent name).
# The orchestrator: the session files' pane, matched with `herdr agent list` (its session id); each
# id seen is kept in <lane dir>/costs/usage/orchestrators.json, so an earlier session stays counted.
#
# Attribution (see the panel README, "Costs"):
#   - A node run starts at its "<node> running" history line (as view.sh counts runs); its agent
#     kind is the "<node> runs as <kind>" line after it. Each usage line of a node's agent goes to
#     the latest run of that node that started at or before the line's time (the first run when
#     none did). Usage after the lane entered DONE is left out (after_done counts it).
#   - Rest: the usage after the last agent run ended, up to DONE (merge, bump, ...), is not in a
#     run; rest counts it, and the total includes it.
#   - Loops: each retry edge that fired (the "<from> failed, retry <to>" and "<from> asked for
#     changes, retry <to>" history lines), with fired (its count) and nodes (the graph path from
#     <to> to <from>). The panel shows a loop line for each.
#   - Cost = tokens x the price of the model (references/prices.json, HERDR_GRAPH_PRICES): an
#     estimate. A model without a price adds its tokens, no cost (unpriced lists it).
#   - A run of an agent whose transcript cannot be read is unknown, never $0.
#   - Orchestrator: each of its assistant messages within the lane's time (created up to DONE, or
#     now) goes to the lanes its tool calls name (--lane L), split evenly between them; a message
#     that names no lane is shared, shown as the orchestrator's shared spend in that time, not split.
#
# Files: <lane dir>/costs/<lane>.json (schema 1), <lane dir>/costs/usage/<key>.{jsonl,off,model}
# (the compact usage rows of each transcript read so far, and the byte offset reached),
# <lane dir>/costs/usage/orchestrators.json; ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/costs.stamp.
# bash 3.2 (macOS), Linux and WSL. Needs jq, yq and git.
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"

PRICES="${HERDR_GRAPH_PRICES:-$PLUGIN_ROOT/references/prices.json}"

# The compact rows of a Claude Code transcript: one per assistant message line with usage.
CLAUDE_ROWS='fromjson? | select(.type == "assistant" and ((.message.usage // null) | type) == "object" and (.message.model // "") != "<synthetic>")
    | .message as $m | $m.usage as $u
    | {id: ($m.id // .uuid // ""), t: (.timestamp // ""), m: ($m.model // ""),
       i: ($u.input_tokens // 0), o: ($u.output_tokens // 0), r: ($u.cache_read_input_tokens // 0),
       w5: (if ($u.cache_creation | type) == "object" then ($u.cache_creation.ephemeral_5m_input_tokens // 0) else ($u.cache_creation_input_tokens // 0) end),
       w1: (if ($u.cache_creation | type) == "object" then ($u.cache_creation.ephemeral_1h_input_tokens // 0) else 0 end),
       l: ([$m.content[]? | select(.type == "tool_use") | .input | .. | strings | scan("--lane[ =]+[\"'"'"']?([A-Za-z0-9._-]+)") | .[0]] | unique)}'

# The rows of a Codex rollout: one per token_count event; the model of the latest turn_context
# (an earlier chunk's model comes in as $m0). Prints {m, rows}.
CODEX_ROWS='reduce (inputs | fromjson?) as $e ({m: $m0, rows: []};
    if $e.type == "turn_context" then .m = ($e.payload.model // .m)
    elif $e.type == "event_msg" and ($e.payload.type // "") == "token_count" and (($e.payload.info.last_token_usage // null) | type) == "object" then
        $e.payload.info.last_token_usage as $u
        | .rows += [{id: "c\($e.payload.info.total_token_usage.total_tokens // $e.timestamp)", t: ($e.timestamp // ""), m: .m,
            i: ((($u.input_tokens // 0) - ($u.cached_input_tokens // 0)) | if . < 0 then 0 else . end), o: ($u.output_tokens // 0),
            r: ($u.cached_input_tokens // 0), w5: ($u.cache_write_input_tokens // 0), w1: 0, l: []}]
    else . end)'

# The rows of an agy transcript: one per model answer; input_tokens leaves out the cached ones. A step
# number counts within one conversation, so the id carries the key of the file ($k).
# shellcheck disable=SC2016  # $k is a jq variable
AGY_ROWS='fromjson? | select(type == "object" and (.input_tokens != null or .output_tokens != null))
    | {id: "g\($k)-\(.step_index)-\(.created_at)", t: (.created_at // ""), m: (.model // ""), i: (.input_tokens // 0), o: (.output_tokens // 0),
       r: (.cache_read_tokens // 0), w5: 0, w1: 0, l: []}'

# The transcript files of an agent session, one per line.
session_files() { # kind session-id
    local f cfg
    case "$1" in
        claude)
            cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
            for f in "$cfg"/projects/*/"$2".jsonl "$cfg"/projects/*/"$2"/subagents/*.jsonl; do
                [ -f "$f" ] && printf '%s\n' "$f"
            done ;;
        codex)
            [ -d "${CODEX_HOME:-$HOME/.codex}/sessions" ] &&
                find "${CODEX_HOME:-$HOME/.codex}/sessions" -type f -name "rollout-*-$2.jsonl" 2>/dev/null ;;
        agy)
            # the conversation, then its subagents: conversations of their own, named in its folder
            local brain="$HOME/.gemini/antigravity-cli/brain" todo=("$2") seen=" " id at=0
            while [ "$at" -lt "${#todo[@]}" ]; do
                id="${todo[$at]}"; at=$((at + 1))
                case "$id" in '' | *[!A-Za-z0-9-]*) continue ;; esac
                case "$seen" in *" $id "*) continue ;; esac
                seen="$seen$id "
                f="$brain/$id/.system_generated/logs/transcript.jsonl"
                [ ! -f "$f" ] || printf '%s\n' "$f"
                for f in "$brain/$id"/.system_generated/subagents/*.json; do
                    if [ -f "$f" ]; then f="${f##*/}"; todo+=("${f%.json}"); fi
                done
            done ;;
    esac
    return 0
}

# usage_update KIND FILE: append the rows of what is new in FILE (whole lines only) to its rows
# file; prints the rows file. A file shorter than the offset reached was replaced: read anew.
usage_update() {
    local kind="$1" f="$2" key base off size tmp n part m0 out
    key="$(printf '%s' "$f" | cksum | awk '{print $1}')"
    base="$UDIR/$kind-$key"
    off="$(cat "$base.off" 2>/dev/null)"
    case "$off" in '' | *[!0-9]*) off=0 ;; esac
    size="$(wc -c <"$f" 2>/dev/null | tr -d ' ')"
    case "$size" in '' | *[!0-9]*) printf '%s\n' "$base.jsonl"; return 0 ;; esac
    if [ "$size" -lt "$off" ]; then off=0; : >"$base.jsonl"; rm -f "$base.model"; fi
    if [ "$size" -gt "$off" ]; then
        tmp="$UDIR/.chunk.$$"
        tail -c +"$((off + 1))" "$f" >"$tmp" 2>/dev/null
        n="$(wc -c <"$tmp" | tr -d ' ')"
        # a last line still being written waits for the next collect
        if [ -n "$(tail -c 1 "$tmp")" ]; then
            part="$(tail -n 1 "$tmp" | wc -c | tr -d ' ')"
            n=$((n - part))
            head -c "$n" "$tmp" >"$tmp.k" && mv "$tmp.k" "$tmp"
        fi
        if [ "$n" -gt 0 ]; then
            case "$kind" in
                claude) jq -cR "$CLAUDE_ROWS" "$tmp" >>"$base.jsonl" 2>/dev/null ;;
                agy) jq -cR --arg k "$key" "$AGY_ROWS" "$tmp" >>"$base.jsonl" 2>/dev/null ;;
                codex)
                    m0="$(cat "$base.model" 2>/dev/null)"
                    if out="$(jq -cnR --arg m0 "$m0" "$CODEX_ROWS" "$tmp" 2>/dev/null)"; then
                        jq -c '.rows[]' <<<"$out" >>"$base.jsonl"
                        jq -r '.m // ""' <<<"$out" >"$base.model"
                    fi ;;
            esac
            printf '%s\n' "$((off + n))" >"$base.off"
        fi
        rm -f "$tmp"
    fi
    [ -f "$base.jsonl" ] || : >"$base.jsonl"
    printf '%s\n' "$base.jsonl"
}

# The rows of one agent session as a JSON array (every transcript file of it), or null: none found.
session_rows() { # kind session-id
    local files f rows=()
    files="$(session_files "$1" "$2")"
    [ -n "$files" ] || { echo null; return 0; }
    while IFS= read -r f; do
        rows+=("$(usage_update "$1" "$f")")
    done <<<"$files"
    # an agy transcript with no token counts is not known, never 0
    cat ${rows[@]+"${rows[@]}"} | jq -cs --arg k "$1" 'if $k == "agy" and length == 0 then null else . end'
}

# The orchestrator session ids: the panes of the session files, matched in `herdr agent list`; each
# one seen is kept. Prints the kept list as lines "<kind> <session id>".
orchestrator_sessions() {
    local panes list kept="$UDIR/orchestrators.json" now_ids
    panes="$(for f in "$(session_dir)"/*.yaml; do [ -f "$f" ] && read_json "$f" | jq -r '.pane // empty' 2>/dev/null; done | sort -u)"
    now_ids='[]'
    if [ -n "$panes" ] && herdr_bin && list="$(hx agent list 2>/dev/null)"; then
        now_ids="$(jq -c --arg p "$panes" '($p | split("\n")) as $ps
            | [.result.agents[]? | select((.pane_id // .pane // "") as $x | $ps | index($x))
               | {kind: (.agent // ""), session: (.agent_session.value // "")} | select(.session != "")]' <<<"$list" 2>/dev/null)" || now_ids='[]'
    fi
    jq -c --argjson n "${now_ids:-[]}" '(. + $n) | unique_by(.session)' "$kept" 2>/dev/null >"$kept.new" ||
        jq -c --argjson n "${now_ids:-[]}" -n '$n | unique_by(.session)' >"$kept.new"
    mv "$kept.new" "$kept"
    jq -r '.[] | "\(.kind) \(.session)"' "$kept"
}

# The agents of a lane: name, node, kind, session (the lane's .agents and its "agents recorded:"
# history lines), one per session.
AGENTS_JQ='. as $l | ($l.graph // {} | keys) as $g
    | def nodeof($name): ([($l.nodes // {}) | to_entries[] | select((.value.agent // "") == $name) | .key][0])
        // ([$g[] | select(. as $k | $name | endswith("-" + $k))] | max_by(length));
    ([($l.agents // {}) | to_entries[] | {name: .key, node: (.value.node // ""), kind: (.value.kind // ""), session: (.value.session // "")}]
     + [($l.history // [])[] | strings | capture("^\\S+ agents recorded: (?<a>.*)$")? | .a | split(", ")[] | split(" ")
        | if length == 3 then {name: .[0], node: "", kind: .[1], session: .[2]}
          elif .[2:] == ["no", "session", "id"] then {name: .[0], node: "", kind: .[1], session: ""} else empty end])
    | map(.node = (if .node != "" then .node else (nodeof(.name) // "") end))
    # one entry per session; a name without a session id only when no session of it is known
    | ([.[] | select(.session != "")] | unique_by(.session)) as $with
    | $with + ([.[] | select(.session == "" and (.name as $n | $with | any(.name == $n) | not))] | unique_by(.name))'

# The Codex rollouts started in one of the lane folders (session_meta.cwd) on or after DAY
# (YYYY-MM-DD, a day before the lane was created: the file name holds a local day), for a Codex agent Herdr gave no session id: lines "<session id> <start time>".
codex_by_folder() { # day folder...
    local day="$1" f d m
    shift
    [ -d "${CODEX_HOME:-$HOME/.codex}/sessions" ] || return 0
    find "${CODEX_HOME:-$HOME/.codex}/sessions" -type f -name 'rollout-*.jsonl' 2>/dev/null | while IFS= read -r f; do
        d="${f##*/rollout-}"; d="${d:0:10}"
        # the file name carries its local start day (DAY is a day before the lane was created)
        [[ "$d" < "$day" ]] && continue
        m="$(head -1 "$f" | jq -r --args 'select(.type == "session_meta") | .payload | select(.cwd as $c | $ARGS.positional | index($c)) | "\(.id) \(.timestamp)"' "$@" 2>/dev/null)"
        [ -z "$m" ] || printf '%s\n' "$m"
    done
}

# The attribution (see the header): $l the lane, $a the agents with their rows (null: no
# transcript), $o the orchestrator rows, $P the prices, $now.
ATTR_JQ='
def ep: if type == "string" then (sub("\\.[0-9]+"; "") | fromdateiso8601? // null) else null end;
def pr($r): ($P.models[($r.m // "") | sub("\\[.*\\]$"; "")] // null) as $p
    | if $p == null then null
      else (($r.i * $p.input) + ($r.o * $p.output) + ($r.r * $p.cache_read) + ($r.w5 * ($p.cache_write_5m // 0)) + ($r.w1 * ($p.cache_write_1h // 0))) / 1000000 end;
def dedup: group_by(.id) | map(.[-1] + {l: (map(.l // []) | add | unique)});
# the sum of weighted rows [{r, w}]
def sumw: {tokens: {input: (map(.r.i * .w) | add // 0 | round), output: (map(.r.o * .w) | add // 0 | round),
                    cache_read: (map(.r.r * .w) | add // 0 | round), cache_write: (map((.r.w5 + .r.w1) * .w) | add // 0 | round)},
           cost: (map((pr(.r) // 0) * .w) | add // 0), unpriced: (map(select(pr(.r) == null) | .r.m) | unique), messages: length};
def sum: map({r: ., w: 1}) | sumw;
($l.graph // {}) as $g
| ([($l.history // [])[] | strings | capture("^(?<t>\\S+) state \\S+ -> done")? | .t] | first) as $done
| (($done // $now) | ep) as $until
| (($l.created // "") | ep) as $from
# the node runs, as view.sh counts them, with the agent kind of each
| (reduce ([($l.history // [])[] | strings
        | capture("^(?<t>\\S+) (?<n>\\S+) (?<v>running|done|failed|skipped|waiting|blocked|starting|runs as)(?<x>( .*)?)$")?
        | select($g[.n] != null)][]) as $h ({last: {}, runs: []};
      if $h.v == "runs as" then
          ([.runs | to_entries[] | select(.value.node == $h.n) | .key] | last) as $k
          | if $k == null then . else .runs[$k].kind = ($h.x | ltrimstr(" ") | split(" ")[0]) end
      else (if $h.v == "running" and .last[$h.n] != "running"
            then .runs += [{node: $h.n, n: ([.runs[] | select(.node == $h.n)] | length + 1), start: $h.t, s: ($h.t | ep), kind: ""}] else . end)
          # a run ends at its next other status line (for rest: the usage after the last agent run ended)
          | (if $h.v != "running" and .last[$h.n] == "running"
             then ([.runs | to_entries[] | select(.value.node == $h.n) | .key] | last) as $k | .runs[$k].e = ($h.t | ep) else . end)
          | .last[$h.n] = $h.v end)
  | .runs) as $runs
# a Codex agent with no session id gives way to the rollouts found by folder; each of those takes
# the node of the latest Codex run that started before it (60 s of slack: the agent starts first)
| ($a | any(.[]; .via == "folder")) as $byf
| [$a[] | select(($byf and .kind == "codex" and .session == "") | not)
    | if .node == "" and .start != null then (.start | ep) as $st
        | .node = (([$runs[] | select(.kind == "codex" and .s != null and $st != null and .s <= $st + 60)] | last | .node) // ([$runs[] | select(.kind == "codex")] | first | .node) // "")
      else . end] as $a
# each usage line of a node agent: its run
| [$a[] | . as $ag | select(.rows != null) | (.rows | dedup)[] | (.t | ep) as $t
    | select($t != null)
    | {r: ., t: $t, node: $ag.node,
       run: (([$runs[] | select(.node == $ag.node and .s != null and .s <= $t)] | last) // ([$runs[] | select(.node == $ag.node)] | first) // {node: $ag.node, n: 0})}] as $lines
# rest: the usage lines after the last agent run ended, up to DONE (merge, bump, ...); not in a run
| ([$runs[] | select(.kind != "")] | last | .e // null) as $restFrom
| [$lines[] | select($until == null or .t <= $until) | .rest = ($restFrom != null and .t > $restFrom)] as $kept
| [$a[] | select(.rows == null) | {name, node, kind, session,
     why: (if .kind == "opencode" then "OpenCode storage is not read" elif .session == "" and .kind == "codex" then "Codex gave no session id and no rollout started in the lane folder" elif .session == "" then "no session id recorded" elif (.kind | IN("claude", "codex")) then "transcript not found"
                elif .kind == "agy" then "transcript not found, or no token counts in it" else "no reader for kind \(.kind)" end)}] as $missing
| ([$runs[] | select(.kind != "")] + [$kept[] | .run | select(.n == 0)] | unique_by([.node, .n]) | sort_by(.s // 0)) as $shown
| [$shown[] | . as $run
    | [$kept[] | select((.rest | not) and .run.node == $run.node and .run.n == $run.n) | .r] as $rs
    | ([$a[] | select(.node == $run.node)]) as $mine
    | {node, n, start: (.start // null), kind}
      + ($rs | sum)
      + {unknown: (($rs | length) == 0 and (($mine | length) == 0 or any($mine[]; .rows == null))),
         partial: (($rs | length) > 0 and any($mine[]; .rows == null))}
    | if .unknown then .cost = null else . end] as $out
| ([$o[] | dedup[] | (.t | ep) as $t | select($t != null and ($from == null or $t >= $from) and ($until == null or $t <= $until))]) as $orows
| ([$orows[] | select(.l | index($l.lane)) | {r: ., w: (1 / (.l | length))}] | sumw) as $olane
| ([$orows[] | select((.l | length) == 0)] | sum) as $oshared
| ([$kept[] | select(.rest) | .r] | sum) as $rest
# the graph loops that ran more than once: each retry edge that fired (its "<from> failed, retry
# <to> k/max" or "<from> asked for changes, retry <to> k/max" history lines), with the nodes on
# the graph path from <to> to <from>
| def up($n): ([$n] + [(($g[$n].needs // []) | if type == "array" then .[] else . end) | up(.)[]]) | unique;
  ([($l.history // [])[] | strings | capture("^\\S+ (?<from>\\S+) (failed|asked for changes), retry (?<to>\\S+) ")?]
   | group_by([.from, .to])
   | map(.[0] as $e | (up($e.from)) as $u
       | {from: $e.from, to: $e.to, fired: length,
          nodes: [$g | keys[] | . as $k | select(($u | index([$k])) != null and (up($k) | index([$e.to])) != null)]})) as $loops
| ([$out[] | select(.unknown | not)] | map({tokens, cost}) + [$rest | {tokens, cost}]) as $known
| def add_t($xs): {input: ($xs | map(.input) | add // 0), output: ($xs | map(.output) | add // 0),
                   cache_read: ($xs | map(.cache_read) | add // 0), cache_write: ($xs | map(.cache_write) | add // 0)};
{schema: 1, lane: $l.lane, at: $now, until: $done, estimate: true,
 prices: {date: ($P.date // ""), source: ($P.source // "")},
 runs: $out, rest: $rest, loops: $loops, missing: $missing,
 after_done: ([$lines[] | select($until != null and .t > $until) | .r] | sum | {tokens, cost}),
 orchestrator: {sessions: $osessions, lane: $olane, shared: $oshared,
   rule: "each orchestrator message goes to the lanes its tool calls name (--lane), split evenly; a message that names no lane is shared and not split"},
 total: {tokens: add_t($known | map(.tokens)), cost: ($known | map(.cost) | add // 0), unknown: any($out[]; .unknown),
   unpriced: ([$out[].unpriced[]] | unique),
   with_orchestrator: {tokens: add_t(($known | map(.tokens)) + [$olane.tokens]), cost: (($known | map(.cost) | add // 0) + $olane.cost)}}}'

# collect_lane FILE: the lane's cache file, written atomically.
collect_lane() {
    local f="$1" lj lane agents a kind sid rows list="" out day at
    lj="$(read_json "$f")" || return 0
    lane="$(jq -r '.lane // empty' <<<"$lj")"
    [ -n "$lane" ] || return 0
    agents="$(jq -c "$AGENTS_JQ" <<<"$lj")" || agents='[]'
    list="$UDIR/.agents.$$"
    : >"$list"
    while IFS=$'\t' read -r a kind sid; do
        rows=null
        [ -z "$sid" ] || rows="$(session_rows "$kind" "$sid")"
        jq -c --argjson rows "${rows:-null}" '. + {rows: $rows}' <<<"$a" >>"$list"
    done < <(jq -r '.[] | [tojson, .kind, .session] | @tsv' <<<"$agents")
    # a Codex agent with no session id (Herdr does not give one): the rollouts started in the
    # lane's folders since the day before it was created; the node comes from the run times
    if jq -e 'any(.[]; .kind == "codex" and .session == "")' <<<"$agents" >/dev/null; then
        day="$(jq -r '(.created // "") | (sub("\\.[0-9]+"; "") | fromdateiso8601? // now) - 86400 | strftime("%Y-%m-%d")' <<<"$lj")"
        while read -r sid at; do
            [ -n "$sid" ] || continue
            if jq -e --arg s "$sid" 'any(.[]; .session == $s)' <<<"$agents" >/dev/null; then continue; fi
            rows="$(session_rows codex "$sid")"
            jq -cn --arg s "$sid" --arg at "$at" --argjson rows "${rows:-null}" \
                '{name: "codex (found by folder)", node: "", kind: "codex", session: $s, start: $at, via: "folder", rows: $rows}' >>"$list"
        done < <(jq -r '[(.owned // [])[] | select(.kind == "worktree") | .path // empty] + [(.agents // {})[] | .cwd // empty] | unique | .[]' <<<"$lj" |
            { mapfile_dirs=(); while IFS= read -r d; do mapfile_dirs+=("$d"); done; [ ${#mapfile_dirs[@]} -eq 0 ] || codex_by_folder "$day" ${mapfile_dirs[@]+"${mapfile_dirs[@]}"}; })
    fi
    if out="$(jq -n --slurpfile lf <(printf '%s' "$lj") --slurpfile a "$list" --slurpfile o "$ORCH" --argjson P "$PRICE_JSON" \
        --arg now "$(now)" --argjson osessions "$ORCH_N" '$lf[0] as $l | $a as $a | $o as $o | '"$ATTR_JQ" 2>&1)"; then
        printf '%s\n' "$out" >"$CDIR/$lane.json.new" && mv "$CDIR/$lane.json.new" "$CDIR/$lane.json"
        printf 'COSTS %s %s\n' "$lane" "$(jq -r 'if .total.unknown then "at least " else "" end + "$\(.total.cost * 100 | round / 100)"' <<<"$out")"
    else
        printf 'FAILED %s %s\n' "$lane" "$(head -1 <<<"$out")"
    fi
    rm -f "$list"
}

collect_repo() { # repo [lane]
    local dir f k s
    dir="$(lane_dir "$1")"
    [ -d "$dir" ] || return 0
    CDIR="$dir/costs" UDIR="$dir/costs/usage"
    mkdir -p "$UDIR"
    PRICE_JSON="$(jq -c '.' "$PRICES" 2>/dev/null)" || PRICE_JSON='{"models": {}}'
    # the orchestrator rows (every session kept), one array per line
    ORCH="$UDIR/.orch.$$"
    : >"$ORCH"
    ORCH_N=0
    while read -r k s; do
        [ -n "$s" ] || continue
        ORCH_N=$((ORCH_N + 1))
        session_rows "$k" "$s" | jq -c '. // []' >>"$ORCH"
    done < <(orchestrator_sessions)
    jq -cs 'add // []' "$ORCH" >"$ORCH.all" && mv "$ORCH.all" "$ORCH"
    if [ -n "${2:-}" ]; then
        f="$dir/$2.yaml"
        [ -f "$f" ] || f="$dir/closed/$2.yaml"
        [ -f "$f" ] || { rm -f "$ORCH"; die "NO LANE: $2" 6; }
        collect_lane "$f"
    else
        for f in "$dir"/*.yaml; do [ -f "$f" ] && collect_lane "$f"; done
    fi
    rm -f "$ORCH"
}

cmd="${1:-}"
[ $# -gt 0 ] && shift
repo="" lane=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        *) usage "costs.sh collect|fetch|show [--repo DIR] [--lane L]" ;;
    esac
done
require_tools jq yq git

# Under the test suite (HERDR_GRAPH_TEST_RUN) the transcripts come only from the temp folder: a test
# that lost its scratch CLAUDE_CONFIG_DIR, CODEX_HOME or HOME never reads the user's real ones.
if [ -n "${HERDR_GRAPH_TEST_RUN:-}" ]; then
    for d in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" "${CODEX_HOME:-$HOME/.codex}" "$HOME/.gemini"; do
        in_temp "$d" || { printf 'TEST GUARD: costs.sh under the test suite would read %s; point CLAUDE_CONFIG_DIR, CODEX_HOME or HOME at a scratch folder\n' "$d" >&2; exit 97; }
    done
fi

# collect and fetch write the cost caches: the epoch fence first (show only reads)
case "$cmd" in collect | fetch) epoch_guard ;; esac

case "$cmd" in
    collect)
        [ -n "$repo" ] || repo="$(pwd)"
        repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2
        lock_in "$(lane_dir "$repo")/costs"
        collect_repo "$repo" "$lane" ;;
    fetch)
        every="${HERDR_GRAPH_COSTS_EVERY:-300}"
        case "$every" in '' | *[!0-9]*) every=300 ;; esac
        [ "$every" -ge 60 ] || every=60
        stamp="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/costs.stamp"
        mkdir -p "$(dirname "$stamp")"
        last="$(cat "$stamp" 2>/dev/null)"
        case "$last" in '' | *[!0-9]*) last=0 ;; esac
        [ "$(($(date +%s) - last))" -ge "$every" ] || { echo "SKIP not due"; exit 0; }
        busy="$(dirname "$stamp")/costs.lock"
        lock_mkdir "$busy" || { lock_reap "$busy" && lock_mkdir "$busy"; } || { echo BUSY; exit 5; }
        lock_pid_write "$busy"
        trap 'rm -rf "${busy:?}"' EXIT
        date +%s >"$stamp"
        while IFS= read -r r; do
            [ -n "$r" ] || continue
            (collect_repo "$r") || true
        done < <(lane_repos) ;;
    show)
        [ -n "$repo" ] && [ -n "$lane" ] || usage "costs.sh show --repo DIR --lane L"
        repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2
        f="$(lane_dir "$repo")/costs/$lane.json"
        [ -f "$f" ] || die "NO COSTS: $lane (run costs.sh collect --repo $repo --lane $lane)" 6
        cat "$f" ;;
    *) usage "costs.sh collect|fetch|show [--repo DIR] [--lane L]" ;;
esac
