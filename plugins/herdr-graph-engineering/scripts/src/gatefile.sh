#!/usr/bin/env bash
# src/gatefile.sh -- sourced after src/common.sh; not run by itself.
# A gate run's heartbeat: <lane folder>/gates/<lane>/<node>.json, next to the output logs
# <node>.<run>.log, one per run (its .log field names the run's). gate.sh writes it when it starts a run; `gate.sh --exec`, the process that runs
# the command in the gate's tab, adds its pid and, at the end, the exit code, the ok/FAIL counts,
# the failing test names and what the gate changed in the checkout. One file per node: a new run
# replaces the last one. Fields:
#   lane node run pane pid dir log started ended finished exit ok fail failed last changed recorded
# gate_facts adds what only a reader can see now: alive (the pid runs; null before it started),
# elapsed and quiet (seconds since the start and since the log last grew), and for a running
# gate the counts and the last output line read from the log.

GATE_OK_RE='^ok([[:space:]]|$)'
GATE_FAIL_RE='^(FAIL|not ok)([[:space:]]|$)'

gate_dir() { # repo dir, lane
    printf '%s/gates/%s\n' "$(lane_dir "$1")" "$2"
}

mtime_of() { # file -> modification time, epoch seconds (GNU stat, else BSD stat)
    stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null
}

# newest_since DIR NAME-PATTERN SINCE: the last file by name in DIR that was written at or after SINCE (a
# lane's .created): an earlier lane of the same name left its reports, logs and thread files in DIR
newest_since() {
    local f at out=""
    at="$(jq -rn --arg t "$3" '$t | fromdateiso8601? // 0')"
    while IFS= read -r f; do
        [ -n "$f" ] && [ "$(mtime_of "$f")" -ge "${at:-0}" ] || continue
        out="$f"
        break
    done < <(find "$1" -maxdepth 1 -type f -name "$2" ! -name '*.brief.md' 2>/dev/null | LC_ALL=C sort -r)
    printf '%s' "$out"
}

# A log read as plain lines: no colour codes, a carriage return starts a new line.
gate_plain() { # log file
    local esc
    esc="$(printf '\033')"
    tr '\r' '\n' <"$1" 2>/dev/null | sed "s/${esc}\[[0-9;?]*[A-Za-z]//g"
}

# Counts, failing names and the last line of a log, as JSON.
gate_log_facts() { # log file
    local plain ok fail last failed
    plain="$(gate_plain "$1")"
    ok="$(grep -cE "$GATE_OK_RE" <<<"$plain")"
    fail="$(grep -cE "$GATE_FAIL_RE" <<<"$plain")"
    last="$(grep -v '^[[:space:]]*$' <<<"$plain" | tail -1 | cut -c1-160)"
    failed="$(grep -E "$GATE_FAIL_RE" <<<"$plain" | sed -E 's/^(FAIL|not ok)[[:space:]]*//' | head -200 | jq -Rcs 'split("\n") | map(select(. != ""))')"
    jq -cn --argjson o "${ok:-0}" --argjson f "${fail:-0}" --arg l "$last" --argjson n "${failed:-[]}" \
        '{ok: $o, fail: $f, last: $l, failed: $n}'
}

gate_facts() { # heartbeat file -> its JSON with the live facts
    local hb fin now pid alive log mt logj
    hb="$(cat "$1" 2>/dev/null)" || return 1
    # a finished run (most heartbeats) in one jq: nothing live is left to read
    fin="$(jq -c 'if type != "object" then error("not an object")
        elif ((.finished // false) | tostring) == "true" then . + {alive: false, quiet: 0, elapsed: (((.ended // .started // 0) - (.started // 0)) | if . < 0 then 0 else . end)}
        else empty end' <<<"$hb" 2>/dev/null)" || return 1
    [ -z "$fin" ] || { printf '%s\n' "$fin"; return 0; }
    now="$(date +%s)"
    pid="$(jq -r '.pid // empty' <<<"$hb")" alive=null
    if [ -n "$pid" ]; then
        if kill -0 "$pid" 2>/dev/null; then alive=true; else alive=false; fi
    fi
    log="$(jq -r '.log // empty' <<<"$hb")" logj='{}'
    mt="$(jq -r '.started // 0' <<<"$hb")"
    if [ -n "$log" ] && [ -s "$log" ]; then
        mt="$(mtime_of "$log")" || mt="$(jq -r '.started // 0' <<<"$hb")"
        logj="$(gate_log_facts "$log")"
    fi
    jq -c --argjson now "$now" --argjson a "$alive" --argjson mt "${mt:-0}" --argjson f "$logj" \
        '. + {ok: 0, fail: 0, last: ""} + ($f | del(.failed))
         + {alive: $a, elapsed: ($now - (.started // $now)), quiet: ([$now - $mt, 0] | max)}' <<<"$hb"
}

# The CPU time, in hundredths of a second, of a process and everything under it. From /proc,
# where each process also keeps the time of its ended children (so many short compiler runs
# count); without /proc (macOS) from ps, which sees the live processes only.
gate_tree_cpu() { # pid
    if [ -r /proc/self/stat ]; then
        cat /proc/[0-9]*/stat 2>/dev/null | awk -v root="$1" -v hz="$(getconf CLK_TCK 2>/dev/null || echo 100)" '
            { pid = $1; rest = $0; sub(/^.*\) /, "", rest); split(rest, f, " "); par[pid] = f[2]; t[pid] = (f[12] + f[13] + f[14] + f[15]) * 100 / hz }
            END { for (p in par) { q = p; for (n = 0; n < 64 && q != root && (q in par); n++) q = par[q]; if (q == root) s += t[p] } printf "%d\n", s }'
    else
        ps -A -o pid=,ppid=,time= 2>/dev/null | awk -v root="$1" '
            { par[$1] = $2; d = 0; s = $3; if (split(s, x, "-") == 2) { d = x[1]; s = x[2] }
              n = split(s, c, ":"); v = 0; for (i = 1; i <= n; i++) v = v * 60 + c[i]; t[$1] = (d * 86400 + v) * 100 }
            END { for (p in par) { q = p; for (n = 0; n < 64 && q != root && (q in par); n++) q = par[q]; if (q == root) s += t[p] } printf "%d\n", s }'
    fi
}

# Whether the tree works now: over HERDR_GRAPH_CPU_SAMPLE seconds (1) it used at least a
# tenth of one core. An idle shell, tee or sleep stays far under that.
gate_busy() { # pid
    local before after sample="${HERDR_GRAPH_CPU_SAMPLE:-1}"
    case "$sample" in '' | 0 | *[!0-9]*) sample=1 ;; esac
    before="$(gate_tree_cpu "$1")"
    sleep "$sample"
    after="$(gate_tree_cpu "$1")"
    [ $((${after:-0} - ${before:-0})) -ge $((sample * 10)) ]
}

# A duration for people: 45s, 12m 04s, 1h 05m.
gate_dur() { # seconds
    local s="${1:-0}"
    if [ "$s" -lt 60 ]; then printf '%ss' "$s"
    elif [ "$s" -lt 3600 ]; then printf '%sm %02ds' $((s / 60)) $((s % 60))
    else printf '%sh %02dm' $((s / 3600)) $((s % 3600 / 60)); fi
}
