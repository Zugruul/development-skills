#!/usr/bin/env bash
# src/tickskip.sh -- sourced by engine.sh (drift.sh and status.sh take idle_due from it): a tick skips the work of a lane whose inputs did not
# change since its last full run, and prints that run's lines again. Bash 3.2. Those repeated lines reach a reader once: a pass with no --lane
# hides the ones it already showed (skip_seen) and names them in one SAME line (engine.sh tick_unchanged_line). A lane with a DO or an ASK
# line is never hidden (skip_acts): an action the engine waits for is printed on every tick. --full, HERDR_GRAPH_TICK_FULL=1, a run
# with no reader (tick_output_read) and a run with --lane show everything, as before; only a pass that hides may record what it hid, so a silent
# background run costs the next reader nothing.
#
# A lane's step (own_pr before the view, lane_tick after it) is skipped only when all of these hold:
# - no file the step may read changed since the start of the last tick of the folder (its stamp
#   <lane folder>/.tick-skip/stamp): the folder's other files and folders (claims, gates, late,
#   ...), the git common dir (refs, HEAD, index, worktrees: a commit or a push), the state
#   folder (sessions, settings; not view-cache, the view's own parse of the session files) and the
#   config folder (user patterns). The lane files themselves,
#   view.json, view-panel.json, view-repos.json, the per-lane view files (view.d, view.seq), the
#   closed-lane cache (view-closed*), the standup view (view-standup*), the counts per epic
#   (view-epics*), the state folder epics/ (no lane step reads it), gh-facts.json
#   and the logs do not count here. Nor do the files that the tick and its helpers write on every
#   tick, which would make every next tick see a change (0 skips in 3,733 real lane steps): the
#   agent reads of drift.sh (live.json, busy.json: the view holds them, so the view key sees them),
#   the monitors' data streams (streams/), the hooks' pane index (state panes/), git's reflogs
#   (logs/) and ORIG_HEAD/FETCH_HEAD (a fetch changes refs, which count), each live agent's call
#   clock (calls/) and the monitors' feeder cursors (feeders/), which a live lane's step writes (0
#   skips in 300 real full ticks), the cost caches (costs/: only the view reads them), and the
#   state folder's notes that change many times a minute: the repository map (repos.map), the
#   hook's copy note (hook.code), each waiter's scan marks (<session>.scanned, .rescan, .scan),
#   its heartbeat (<session>.beat, touched every 2 s) and its pid note (<session>.waiter)
#   (0 skips in 40 real lanes);
# - the lane's own entry of the view (its nodes and their agents: a lane step reads no other entry;
#   skip_key_lane), the GitHub facts cache, the HERDR_GRAPH_* settings in the environment and the
#   lane file's own text are what they were (a key of their checksums);
# - its last full run is at most HERDR_GRAPH_TICK_SKIP_MAX seconds old (300; 0 turns skipping off),
#   so a rule that waits for time (a stuck timer, a grace) still fires, at most that much later;
# - that run moved nothing, recorded nothing, was not stopped, did not fail, and did not change its
#   lane file.
# - the lane is settled (skip_settled): no running or starting node, no start claim, no owned
#   entry, no node output file changed. A lane with live parts runs every tick.
# Each entry is <lane folder>/.tick-skip/<lane>.<step>: the key, the time of the run, its lines. The
# reader sees those repeated lines only once: <lane>.<step>.seen holds the key of the lines a hiding pass
# printed (skip_seen, skip_shown), and engine.sh tick hides a lane whose entry still holds that key. Only
# a pass that hides records (engine.sh TICK_QUIET): a run with no reader (tick_output_read) or with --lane
# neither hides anything nor records, so it cannot hide a line from the reader that comes after it.

# skip_newer STAMP DIR COMMON STATE CONFIG: the first watched file newer than STAMP, if any. The places
# are walked at once, one find each (the lane folder's own files, each of its subfolders, the git
# common dir, the state and config folders): on a slow file system (a Windows drive under WSL) one
# walk of them all took 2 to 4 s, as each file is a stat; at once it takes about the time of the
# largest. Each find prints one line at most (head -1); the lines reach the pipe whole.
# Not watched either: the folder's costs/ (only the view reads it, and the view key covers it), its
# calls/ (each live agent's call clock, which the tick writes) and feeders/ (the monitors' cursors,
# which their tick writes): both change on every tick that a live lane runs, so no lane was ever
# skipped while one worked, and a live lane runs every tick anyway (skip_settled).
# claims/, gates/ and merge/ keep the files of every closed lane (hundreds): only the open lanes' are
# looked at (claims/<lane>/, gates/<lane>/ without its logs, merge/<lane>.json), and closed/cleared/ is
# not walked, nor is earlier/ (the records of earlier lanes, lane.sh earlier_aside). The open lanes are the lane files in the folder now, so a new, restored or renamed lane
# is looked at from its first tick.
skip_newer() {
    local s="$1" d="$2" common="$3" st="$4" cfg="$5" f n p pd own=()
    pd=(\( -name '.tick*' -o -name '.lane-tick*' -o -name 'view.json*' -o -name 'view-panel.json*' -o -name 'view-repos.json*' -o -name 'view-closed*' -o -name 'view-standup*' -o -name 'view-epics*' -o -name 'view.d' -o -name 'view.seq*' -o -name 'gh-facts.json' -o -name '*.log' -o -name 'events.jsonl' -o -name 'ticktime.jsonl*' -o -name '.lock' -o -name '*.reap' -o -name 'reports' -o -path "$d/live.json" -o -path "$d/busy.json" -o -path "$d/streams" -o -path "$d/costs" -o -path "$d/calls" -o -path "$d/feeders" -o -path "$d/closed/cleared" -o -path "$d/earlier" \) -prune -o -type f ! -path "$d/*.yaml" -newer "$s" -print)
    # the open lanes' own claims, gate files and merge verdicts: a closed lane's stay in these folders
    for f in "$d"/*.yaml; do
        [ -f "$f" ] || continue
        n="${f##*/}" n="${n%.yaml}"
        for p in "$d/claims/$n" "$d/gates/$n" "$d/merge/$n.json"; do [ ! -e "$p" ] || own+=("$p"); done
    done
    {
        find "$d" -mindepth 1 -maxdepth 1 ${pd[@]+"${pd[@]}"} 2>/dev/null | head -1 &
        # a pruned name stays pruned as a start point
        for f in "$d"/* "$d"/.[!.]*; do
            case "$f" in "$d/claims" | "$d/gates" | "$d/merge") continue ;; esac
            [ ! -d "$f" ] || { find "$f" ${pd[@]+"${pd[@]}"} 2>/dev/null | head -1 & }
        done
        [ ${#own[@]} -eq 0 ] || find ${own[@]+"${own[@]}"} -type f ! -name '*.log' -newer "$s" -print 2>/dev/null | head -1 &
        find "$common" -mindepth 1 \( -name objects -o -name herdr-graph -o -name lfs -o -name modules -o -name index -o -name '*.lock' -o -path "$common/logs" -o -path "$common/worktrees/*/logs" -o -path "$common/ORIG_HEAD" -o -path "$common/FETCH_HEAD" -o -path "$common/worktrees/*/ORIG_HEAD" -o -path "$common/worktrees/*/FETCH_HEAD" \) -prune -o -type f -newer "$s" -print 2>/dev/null | head -1 &
        [ ! -d "$st" ] || find "$st" -mindepth 1 \( -name '*.log' -o -name '*.jsonl' -o -name '*.events.json' -o -name 'loop.*' -o -name 'coalesce' -o -name 'gh' -o -name 'costs*' -o -name '*.stamp' -o -name 'panel-*' -o -name 'copies*' -o -name 'view-cache' -o -name 'repos.map*' -o -name 'hook.code' -o -name '*.scanned' -o -name '*.rescan' -o -name '*.scan' -o -name '*.beat' -o -name '*.waiter' -o -path "$st/epics" -o -path "$st/panes" \) -prune -o -type f -newer "$s" -print 2>/dev/null | head -1 &
        [ ! -d "$cfg" ] || find "$cfg" -type f -newer "$s" -print 2>/dev/null | head -1 &
        wait
    } | head -1
    return 0
}

# skip_init DIR: once per tick of a lane folder, before anything reads it: SKIP_SAME is 1 when no
# watched file changed since the last tick's start; the stamp is then moved to now
skip_init() {
    local d="$1" s common st cfg n v envs=""
    SKIP_SAME=0 SKIP_DIR="$d/.tick-skip" SKIP_G="" SKIP_GH=""
    SKIP_MAX="${HERDR_GRAPH_TICK_SKIP_MAX:-300}"
    case "$SKIP_MAX" in '' | *[!0-9]*) SKIP_MAX=300 ;; esac
    [ "$SKIP_MAX" -gt 0 ] || return 0
    mkdir -p "$SKIP_DIR" 2>/dev/null || { SKIP_MAX=0; return 0; }
    SKIP_NOW="$(date +%s)"
    s="$SKIP_DIR/stamp"
    common="${d%/*}"
    st="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph"
    cfg="${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph"
    if [ -f "$s" ]; then
        # the first file newer than the stamp, if any: nothing found means nothing changed
        if [ -z "$(skip_newer "$s" "$d" "$common" "$st" "$cfg")" ]; then
            SKIP_SAME=1
        fi
    fi
    # the last tick's stamp stays as stamp.prev, for the node output files (skip_settled)
    if [ -f "$s" ]; then mv -f "$s" "$s.prev" 2>/dev/null || SKIP_SAME=0; fi
    : >"$s" 2>/dev/null || SKIP_MAX=0
    # the HERDR_GRAPH_* settings in the environment (a test's clock too), builtins only
    for n in ${!HERDR_GRAPH_@}; do
        case "$n" in HERDR_GRAPH_IN_TICK | HERDR_GRAPH_EVENT | HERDR_GRAPH_NEWEST | HERDR_GRAPH_SCRIPTS | HERDR_GRAPH_AGENT_LIST_MEMO | HERDR_GRAPH_TICK_LIMITED) continue ;; esac
        eval "v=\"\${$n}\""
        envs="$envs$n=$v"$'\n'
    done
    SKIP_ENV="$envs"
    return 0
}

# skip_keys: after GH_CACHE is loaded (SKIP_GH) and again after the view is built (SKIP_G)
skip_key_gh() {
    [ "$SKIP_MAX" -gt 0 ] || return 0
    SKIP_GH="$(printf '%s\n%s' "$SKIP_ENV" "${GH_CACHE:-}" | cksum_dot)"
}
# shellcheck disable=SC2034  # SKIP_G is read by engine.sh (lane_skip, lane_tick, epics_view_write)
skip_key_view() {
    [ "$SKIP_MAX" -gt 0 ] || return 0
    SKIP_G="$SKIP_GH.$(printf '%s' "$VIEW" | cksum_dot)"
}
# skip_key_lane NAME: SKIP_L is the key of the lane NAME's tick step. A lane step reads only its own
# entry of the view (view_entry of its lane), so the key holds that entry, not the whole view: a live
# lane (a running gate's progress, a monitor's clock) changed the view on every tick, so no settled
# lane was ever skipped (0 skips in about 400 real lane steps). A view the index does not hold keeps
# the whole view's checksum (SKIP_G).
# shellcheck disable=SC2034  # SKIP_L is read by engine.sh (lane_skip, lane_tick)
skip_key_lane() {
    SKIP_L="$SKIP_G"
    [ "$SKIP_MAX" -gt 0 ] && [ -n "$SKIP_G" ] && [ "${VIEW_IDX_OK:-0}" -eq 1 ] && [ "${VIEW_IDX_SRC:-}" = "$VIEW" ] || return 0
    view_entry "$1" null
    SKIP_L="$SKIP_GH.lane.$(printf '%s' "$VE" | cksum_dot)"
}

# skip_sum FILE: the checksum of a lane file's text
skip_sum() { cksum_dot <"$1" 2>/dev/null; }

# skip_text FILE: SKIP_TEXT is the file's whole text, read by the shell (no process): a step compares
# it before and after, where it once compared two skip_sum (empty when the file cannot be read)
# shellcheck disable=SC2034  # SKIP_TEXT is read by engine.sh (own_pr_step, lane_tick)
skip_text() { SKIP_TEXT=""; { IFS= read -r -d '' SKIP_TEXT <"$1"; } 2>/dev/null || :; }

# skip_hit NAME KEY: 0 when the entry NAME holds KEY, is fresh and nothing watched changed; it prints
# the entry's lines (builtins)
skip_hit() {
    local e="$SKIP_DIR/$1" k="" t="" l
    [ "$SKIP_MAX" -gt 0 ] && [ "$SKIP_SAME" -eq 1 ] && [ -f "$e" ] || return 1
    {
        read -r k && read -r t || return 1
        [ "$k" = "$2" ] || return 1
        case "$t" in '' | *[!0-9]*) return 1 ;; esac
        [ $((SKIP_NOW - t)) -lt "$SKIP_MAX" ] || return 1
        while IFS= read -r l || [ -n "$l" ]; do printf '%s\n' "$l"; done
    } <"$e"
}

# tick_output_read: 0 when this run's lines go where someone may read them: a terminal, or a pipe (the
# orchestrator's own call, one that captures them). It is not a proof — a pipe can also carry the lines to
# a jq that drops most of them — so only a pass that hides repeats itself may record what was seen
# (engine.sh TICK_QUIET around skip_shown), and a lane-scoped or --full run never records anything.
# A script that starts a tick as background work throws its lines away, to /dev/null (drift.sh, merge.sh,
# report.sh, resume.sh, status.sh) or to the log its loop detaches to: such a run shows every lane as it
# always did and records nothing, so its silent pass hides no line from the reader that comes after it.
tick_output_read() {
    [ -t 1 ] && return 0              # a terminal, in front of a person
    # a pipe: whoever called this captures the lines or forwards them. /dev/fd/1 and /dev/stdout are this
    # run's own first descriptor, so the test needs no readlink: a readlink in a command substitution
    # reports the pipe of that substitution, not where this run's lines go, and would call every run a
    # reader -- also the ones that throw their lines away. A file, /dev/null and a socket are no reader.
    [ -p /dev/fd/1 ] && return 0
    [ -p /dev/stdout ] && return 0
    return 1
}

# skip_seen NAME KEY: 0 when a pass that reached a reader showed it exactly these lines of NAME under
# KEY (<lane folder>/.tick-skip/<NAME>.seen). It is what makes a repeat worth hiding: lines no earlier
# pass printed for a reader are printed again, also when an earlier silent pass had already computed them
skip_seen() {
    local v=""
    [ "$SKIP_MAX" -gt 0 ] || return 1
    { read -r v <"$SKIP_DIR/$1.seen"; } 2>/dev/null || return 1
    [ "$v" = "$2" ]
}

# skip_acts NAME: 0 when the entry NAME holds a DO or an ASK line: something waits for the reader, so
# engine.sh lane_skip prints the lane again on every pass (builtins)
skip_acts() {
    local l
    while IFS= read -r l || [ -n "$l" ]; do
        case "$l" in "DO "* | "ASK "*) return 0 ;; esac
    done 2>/dev/null <"$SKIP_DIR/$1"
    return 1
}

# skip_shown NAME KEY: this pass printed these lines of NAME, so the next one compares with KEY. Only a
# hiding pass calls it (engine.sh TICK_QUIET): what no reader was offered is never recorded as seen
skip_shown() {
    [ "$SKIP_MAX" -gt 0 ] || return 0
    printf '%s\n' "$2" >"$SKIP_DIR/$1.seen" 2>/dev/null || :
}

# skip_store NAME KEY [LINES-FILE]: keep this run's lines for NAME under KEY (no file: no lines)
skip_store() {
    [ "$SKIP_MAX" -gt 0 ] || return 0
    { printf '%s\n%s\n' "$2" "$SKIP_NOW"; [ -z "${3:-}" ] || cat "$3"; } >"$SKIP_DIR/$1.$$" 2>/dev/null &&
        mv "$SKIP_DIR/$1.$$" "$SKIP_DIR/$1" 2>/dev/null
    rm -f "$SKIP_DIR/$1.$$"
}

# An idle repository: no open and no queued lane (no lane file in the lane folder itself). A pass over
# all repositories (engine.sh tick and facts --refresh with no --repo, status.sh, drift.sh's event
# tick) ticks it when something in it changed since its last full tick, else when that tick is
# HERDR_GRAPH_IDLE_TICK seconds old (540, so a pass 60 s later is still inside 10 min; 0, or
# HERDR_GRAPH_EVENT_TICK_ALL=1: every pass).
# Late work there (the cleanup of a closed lane, a stream past its grace) waits that long at most. A
# command that names the repository (--repo, a lane write, engine.sh close) ticks it at once, as before.
# The stamp <lane folder>/.tick-idle holds the start (epoch s) of the last full tick that ended; its
# file time is that start too, so what changed while the tick ran makes one more due.
# idle_due DIR: 0 when the repository of the lane folder DIR is not idle, or its tick is due
idle_due() {
    local d="$1" f t="" now max="${HERDR_GRAPH_IDLE_TICK:-540}" s="$1/.tick-idle"
    for f in "$d"/*.yaml; do [ ! -f "$f" ] || return 0; done
    case "$max" in '' | *[!0-9]*) max=540 ;; esac
    [ "$max" -gt 0 ] && [ "${HERDR_GRAPH_EVENT_TICK_ALL:-0}" != 1 ] && [ -f "$d/view.json" ] && [ ! -e "$d/.tick-again" ] && [ ! -e "$d/.tick-again-all" ] || return 0
    { read -r t <"$s"; } 2>/dev/null
    case "$t" in '' | *[!0-9]*) return 0 ;; esac
    now="$(date +%s)"
    [ "$now" -ge "$t" ] && [ $((now - t)) -lt "$max" ] || return 0
    # a closed lane written, closed, cleared or restored (skip_newer reads no lane file)
    [ -z "$(find "$d/closed" -maxdepth 1 \( -type d -o -name '*.yaml' \) -newer "$s" -print 2>/dev/null | head -1)" ] || return 0
    # the lane folder's other files and the git folder; the state and config folders are the user's, not
    # this repository's, and a session file there is written many times a minute
    [ -n "$(skip_newer "$s" "$d" "${d%/*}" "" "")" ]
}
# idle_begin DIR, idle_end DIR: the start and the end of a full tick
idle_begin() { date +%s >"$1/.tick-idle.new" 2>/dev/null || :; }
idle_end() { [ ! -f "$1/.tick-idle.new" ] || mv -f "$1/.tick-idle.new" "$1/.tick-idle" 2>/dev/null || :; }

# skip_forget DIR: the entries of the lanes that are not open any more go (.tick-skip/<lane>.<step>): one
# list of the open lanes and one rm, no stat of a file
skip_forget() {
    local f n open="/" gone=()
    for f in "$1"/*.yaml; do n="${f##*/}"; open="$open${n%.yaml}/"; done
    for f in "$1"/.tick-skip/*.tick "$1"/.tick-skip/*.pr "$1"/.tick-skip/*.prune "$1"/.tick-skip/*.seen; do
        # <lane>.<step>, and the <lane>.<step>.seen marker of what a reader last saw (skip_seen)
        n="${f##*/}" n="${n%.seen}" n="${n%.*}"
        case "$n" in '*') continue ;; esac
        case "$open" in *"/$n/"*) ;; *) gone+=("$f") ;; esac
    done
    [ ${#gone[@]} -eq 0 ] || printf '%s\0' ${gone[@]+"${gone[@]}"} | xargs -0 rm -f 2>/dev/null
    return 0
}

# skip_drop NAME: no entry for NAME (its run moved, recorded, failed or wrote its lane file)
skip_drop() { [ "$SKIP_MAX" -gt 0 ] && rm -f "$SKIP_DIR/$1"; return 0; }

# skip_settled FILE: 0 when nothing live is part of the lane, so its tick reads only its file, the
# view and the watched files: no node is running or starting, no node holds a start claim (a pid),
# no entry is owned (an agent, a pane, a worktree: their tick reads Herdr and the checkout, and
# compares times to the second), and no node's output file or its .result.json changed since the
# last tick's start. grep and find only, no jq.
skip_settled() {
    local p outs=""
    grep -qE '^[[:space:]-]*(status:[[:space:]]*["'\'']?(running|starting|owned)["'\'']?[[:space:]]*$|claim:)' "$1" 2>/dev/null && return 1
    [ -f "$SKIP_DIR/stamp.prev" ] || return 1
    while IFS= read -r p; do
        p="${p#\"}" p="${p%\"}" p="${p#\'}" p="${p%\'}"
        [ -n "$p" ] || continue
        outs="$outs$p"$'\n'"$p.result.json"$'\n'
    done < <(sed -n 's/^[[:space:]-]*output:[[:space:]]*//p' "$1" 2>/dev/null)
    [ -n "$outs" ] || return 0
    # a new, written or touched file is newer than the last tick's start
    [ -z "$(printf '%s' "$outs" | while IFS= read -r p; do [ -e "$p" ] && find "$p" -newer "$SKIP_DIR/stamp.prev" -print 2>/dev/null; done | head -1)" ]
}
