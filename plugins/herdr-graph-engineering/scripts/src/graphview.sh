#!/usr/bin/env bash
# src/graphview.sh -- sourced by src/detailview.sh (and the tests); not run by itself.
# The graph of the panel's detail view, from one lane as status.sh --json gives it:
#   step 1     a list our own jq draws: one node a row, lines for the needs (gv_list). It
#              always works, and it is the fallback of the boxes.
#   steps 2, 3 boxes that termaid (optional, https://github.com/fasouto/termaid) draws from
#              Mermaid text (gv_render). Only for a graph that passes the shape check
#              (gv_safe), because for other shapes its joined lines show needs that do not
#              exist. Boxes have the needs only: conditions and retries are text (gv_under).
# The renderer is not trusted: a tested version only, a 2 s limit, size limits on both sides,
# no control characters, and a text that failed is not tried again. Needs jq; bash 3.2.
# The variables are read by the scripts that source this file.
# shellcheck disable=SC2034

# the termaid versions whose layout passed the edge test the shape check relies on
GV_TESTED="0.14.1"
GV_LIMIT=20                                      # tenths of a second for one renderer call
GV_MAX_NODES=30 GV_MAX_IN=8192 GV_MAX_OUT=262144 # nodes, bytes of Mermaid text, bytes of output
GV_ROWS="" GV_WHY="" GV_CACHE="" GV_VERSION=""

# a node's mark (as the panel's) and its state, the class of its box
# shellcheck disable=SC2016
GV_STATE_JQ='
    def mark: if .status == "done" and .result == "changes" then "✗" elif .status == "done" then "✓"
              elif .status == "running" then "⟳" elif .status == "failed" then "✗"
              elif .status == "blocked" then "?" elif .status == "skipped" then "–" else "·" end;
    def state: if .status == "done" and .result == "changes" then "changes"
               elif (.status | IN("waiting", "running", "done", "failed", "blocked", "skipped")) then .status
               else "other" end;
    def used: if (.retries // 0) > 0 then " ↺\(.retries)" else "" end;
    def plain_text: tostring | gsub("[\u0000-\u001f\u007f-\u009f\"\\[\\]<>]"; "");'

# Step 1: one node a row in the order of the needs. A node is its mark in the left columns
# (two per line); a line starts at a mark and runs down to every node that needs it, joining
# it with ├ ╰ ┼ ┴ ┤ ╯ (the first three of each side go on, ╰ ┴ ╯ end there); │ and ─ only
# pass. Skipped shows ○: – would read as a line.
# shellcheck disable=SC2016
GV_LIST_JQ='
    def lmark: if .status == "skipped" then "○" else mark end;
    def topo: . as $all | {left: $all, out: []}
      | until(.left | length == 0; (.out | map(.node)) as $d
          | ([.left[] | select((.needs // []) - $d == [])][0] // .left[0]) as $x
          | .out += [$x] | .left |= map(select(.node != $x.node))) | .out;
    .nodes | topo as $ns
    | ($ns | to_entries | map({(.value.node): .key}) | add // {}) as $pos
    | ($ns | map(.node as $n | {($n): ([$ns[] | select((.needs // []) | index($n)) | $pos[.node]] | max // -1)}) | add // {}) as $last
    | reduce range(0; $ns | length) as $i ({rail: [], rows: []};
        $ns[$i] as $n
        | ([.rail | to_entries[] | select(.value != null and (.value as $s | ($n.needs // []) | index($s))) | .key]) as $in
        | . as $st
        | ([range(0; ($st.rail | length) + 1) | . as $k | select($st.rail[$k] == null)]) as $free
        | ([$free[] | select(. > ($in | max // -1))][0] // $free[0]) as $me
        | ([$in[], $me] | min) as $lo | ([$in[], $me] | max) as $hi
        | ([range(0; [($st.rail | length), $me + 1] | max) as $k
            | $st.rail[$k] as $s
            | (if $s != null and $last[$s] > $i then true else false end) as $on
            | (if $k == $me then $n | lmark
               elif ($in | index($k)) != null then
                  (if $k < $me then (if $k == $lo then (if $on then "├" else "╰" end) else (if $on then "┼" else "┴" end) end)
                   else (if $k == $hi then (if $on then "┤" else "╯" end) else (if $on then "┼" else "┴" end) end) end)
               elif $s != null then "│"
               elif $k > $lo and $k < $hi then "─" else " " end) as $cell
            | $cell + (if $k >= $lo and $k < $hi then "─" else " " end)] | join("")) as $g
        | .rail |= (reduce $in[] as $k (.; if $last[.[$k]] <= $i then .[$k] = null else . end))
        | (if $last[$n.node] > $i then .rail[$me] = $n.node else . end)
        | .rows += [{g: $g, at: ($me * 2), n: $n}])
    | .rows as $rows
    | ([$rows[] | .g | sub(" +$"; "") | length] | max // 0) as $gw
    | $rows[] | ((.g + (" " * $gw))[0:$gw]) as $g
    | [[$g[0:.at], "edge"], [$g[.at:.at + 1], (.n | state)], [$g[.at + 1:], "edge"],
       [" \(.n.node | plain_text)\(.n | used)", "plain"]]
    | map(select(.[0] != ""))'

# The shape check: for any two nodes, the sets of nodes that need them are equal or have
# nothing in common. Only then do the joined lines of the boxes show no false need.
# shellcheck disable=SC2016
GV_SAFE_JQ='
    [.nodes[].node as $x | [.nodes[] | select((.needs // []) | index($x)) | .node]] as $c
    | all($c[]; . as $a | all($c[]; . == $a or (. - $a) == .))'

# shellcheck disable=SC2016
GV_MERMAID_JQ='
    .nodes as $ns | ($ns | to_entries | map({(.value.node): "n\(.key)"}) | add // {}) as $id
    | "flowchart LR",
      ($ns[] | "  \($id[.node])[\"\(mark) \(.node | plain_text)\(used)"
         + (if $step == "3" then "<br/>\(state)\(if (.when // "") != "" then " · if \(.when | plain_text)" else "" end)" else "" end)
         + "\"]:::\(state)"),
      ($ns[] | .node as $to | .needs[]? | select($id[.] != null) | "  \($id[.]) --> \($id[$to])"),
      (["waiting", "running", "done", "failed", "blocked", "skipped", "changes", "other"][] | "  classDef \(.) stroke:#888")'

# shellcheck disable=SC2016
GV_UNDER_JQ='
    (reduce (.nodes[] | select((.when // "") != "")) as $n ([];
        if any(.[]; .[0] == $n.when) then map(if .[0] == $n.when then .[1] += [$n.node] else . end)
        else . + [[$n.when, [$n.node]]] end)
     | .[] | "if \(.[0]): \(.[1] | join(", "))"),
    (.nodes[] | select((.summary // "") != "") | "\(.node): \(.summary)"),
    (.nodes[] | select(.retry != null) | "↺ \(.node)→\(.retry.to)\(if .retry.on then " \(.retry.on)" else "" end)\(if .retry.max then ", max \(.retry.max)" else "" end)"),
    (.goal | select(. != null) | if .state == "last" then "last goal: \(.text) · \(.result)" else "goal: \(.text)" end)
    | gsub("[\u0000-\u001f\u007f-\u009f]"; "")'

gv_list() { jq -c "$GV_STATE_JQ$GV_LIST_JQ"; }                    # lane JSON -> a JSON row a line: [[text, style]]
gv_safe() { [ "$(jq -r "$GV_SAFE_JQ")" = true ]; }                # lane JSON -> may boxes draw it?
gv_mermaid() { jq -r --arg step "$1" "$GV_STATE_JQ$GV_MERMAID_JQ"; } # step 2|3, lane JSON -> Mermaid text
gv_under() { jq -r "$GV_UNDER_JQ"; }                              # lane JSON -> the rows under the graph

# run_limited TENTHS IN OUT CMD...: 0 = done, 124 = stopped at the limit, else CMD's status.
# bash 3.2 and macOS have no timeout and no wait -n. A wrapper that starts a child without
# exec can leave that child behind.
run_limited() {
    local max="$1" in="$2" out="$3" i=0 pid
    shift 3
    "$@" <"$in" >"$out" 2>/dev/null &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        if [ "$i" -ge "$max" ]; then
            kill -9 "$pid" 2>/dev/null
            wait "$pid" 2>/dev/null
            return 124
        fi
        sleep 0.1
        i=$((i + 1))
    done
    wait "$pid"
}

gv_bin() { # -> the renderer, or fails
    local b="${GRAPH_MERMAID_BIN:-}"
    [ -n "$b" ] || b="$(command -v termaid 2>/dev/null)"
    [ -n "$b" ] && [ -x "$b" ] && printf '%s\n' "$b"
}

gv_reset() { GV_ROWS="" GV_WHY="" GV_VERSION=""; }
gv_cleanup() {
    [ -z "$GV_CACHE" ] || rm -rf "$GV_CACHE"
    GV_CACHE=""
}

gv_cache() { [ -n "$GV_CACHE" ] || GV_CACHE="$(mktemp -d "${TMPDIR:-/tmp}/herdr-graph-view.XXXXXX")"; }

gv_key() { # step, text -> the cache key of a render
    local sum
    sum="$(printf '%s' "$2" | cksum)"
    printf '%s-%s-%s\n' "${sum%% *}" "${sum##* }" "$1"
}

# Why boxes cannot be drawn at all, as far as it is known without a render: sets GV_WHY
# (shape, missing, timeout, error) and fails.
gv_static() { # lane JSON
    local key mmd
    GV_WHY=""
    if [ "$(jq '.nodes | length' <<<"$1")" -gt "$GV_MAX_NODES" ]; then GV_WHY=error; return 1; fi
    gv_safe <<<"$1" || { GV_WHY=shape; return 1; }
    gv_bin >/dev/null || { GV_WHY=missing; return 1; }
    case "$GV_VERSION" in "" | ok) ;; *) GV_WHY="$GV_VERSION"; return 1 ;; esac
    [ -n "$GV_CACHE" ] || return 0
    mmd="$(gv_mermaid 2 <<<"$1")"
    key="$(gv_key 2 "$mmd")"
    [ ! -f "$GV_CACHE/$key.why" ] || { GV_WHY="$(cat "$GV_CACHE/$key.why")"; return 1; }
}

gv_version() { # bin: once a panel run, is it a version the edge test passed with?
    local out v rc
    [ -z "$GV_VERSION" ] || return 0
    out="$GV_CACHE/version"
    run_limited "$GV_LIMIT" /dev/null "$out" "$1" --version
    rc=$?
    v="$(head -c 200 "$out" 2>/dev/null)"
    v="${v%%$'\n'*}"
    GV_VERSION=error
    [ "$rc" -ne 124 ] || GV_VERSION=timeout
    [ "$rc" -ne 0 ] || case " $GV_TESTED " in *" ${v##* } "*) GV_VERSION=ok ;; esac
}

# Draw the lane's boxes at step 2 or 3: GV_ROWS, a JSON array of rows of [text, style]
# (termaid's style keys). On failure GV_WHY says why. Call it in this shell, not in $(...):
# it keeps the version and the cache.
gv_render() { # lane JSON, step
    local bin mmd key out rc pad=1
    GV_ROWS=""
    gv_static "$1" || return 1
    bin="$(gv_bin)"
    gv_cache
    gv_version "$bin"
    [ "$GV_VERSION" = ok ] || { GV_WHY="$GV_VERSION"; return 1; }
    mmd="$(gv_mermaid "$2" <<<"$1")"
    key="$(gv_key "$2" "$mmd")"
    if [ -f "$GV_CACHE/$key.json" ]; then GV_ROWS="$(cat "$GV_CACHE/$key.json")"; return 0; fi
    if [ -f "$GV_CACHE/$key.why" ]; then GV_WHY="$(cat "$GV_CACHE/$key.why")"; return 1; fi
    printf '%s\n' "$mmd" >"$GV_CACHE/in.mmd"
    out="$GV_CACHE/out"
    GV_WHY=error
    if [ "$(wc -c <"$GV_CACHE/in.mmd")" -le "$GV_MAX_IN" ]; then
        [ "$2" != 3 ] || pad=2
        run_limited "$GV_LIMIT" "$GV_CACHE/in.mmd" "$out" "$bin" --format styled-json --no-auto-fit --gap 4 --padding-x "$pad" --padding-y 0
        rc=$?
        [ "$rc" -ne 124 ] || GV_WHY=timeout
        if [ "$rc" -eq 0 ] && [ "$(wc -c <"$out")" -le "$GV_MAX_OUT" ] &&
            GV_ROWS="$(jq -ce 'select(.version == 1)
                | [.lines[] | [.[] | [(.text | strings | gsub("[\u0000-\u001f\u007f-\u009f]"; "")), (.style | strings)]]]
                | select(length > 0)' "$out" 2>/dev/null)" && [ -n "$GV_ROWS" ]; then
            GV_WHY=""
            printf '%s\n' "$GV_ROWS" >"$GV_CACHE/$key.json"
            return 0
        fi
    fi
    GV_ROWS=""
    printf '%s\n' "$GV_WHY" >"$GV_CACHE/$key.why"
    return 1
}
