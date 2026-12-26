#!/usr/bin/env bash
# shellcheck disable=SC2016  # jq programs in single quotes
# src/stream.sh -- sourced by monitor.sh, lane.sh and engine.sh; not run by itself.
# The data streams of monitor lanes (the data pane): storage, caps, locks, admission, eviction,
# repair and the engine's retention pass. references/monitor.md, "Data streams", is the contract.
#
# Storage, under the lane folder D = <git common dir>/herdr-graph:
#   D/streams/.admit.lock/            the admission lock: every change to the set of open lanes
#   D/streams/.pending/<lane>         a lane being admitted or restored: it counts as open while
#                                     the admission lock holder evicts; any holder clears a stale one
#   D/streams/lanes/<lane>/           one folder per lane with data
#       .lock/                        the lane lock (mkdir, holder pid, lock_reap)
#       .closed                       the close time (epoch seconds): the lane is closed, read only
#       counts.json                   display counters per stream (no decision reads it)
#       s/<stream>/class.json         the data rules class, in a marked lane only (tmp file and
#                                     rename); written before the stream's first text
#       s/<stream>/meta.json          the stream's meta record (tmp file and rename)
#       s/<stream>/state.json         the latest state record (tmp file and rename)
#       s/<stream>/active.jsonl       appended records; rotated to old.jsonl at 1 MiB
#       s/<stream>/old.jsonl          the one rotated file
# The files are the only truth: no file holds a copy of another file or a size. Lock order: the
# admission lock before a lane lock; a process never takes the admission lock while it holds a lane
# lock (stream_admit_take refuses).

STREAM_ID_RE='^[a-z0-9][a-z0-9_-]{0,63}$'
STREAM_FILE_MAX=1048576       # active.jsonl, then rotation
STREAM_LANE_MAX=16777216      # a lane folder, every regular file
STREAM_ALL_MAX=134217728      # every lane together (streams/)
STREAM_LANES_MAX=64           # open lanes with data
STREAM_COUNT_MAX=32           # streams a lane
STREAM_LINE_MAX=4096          # one record line, meta.json, state.json
STREAM_BATCH_RECS=500         # records one push
STREAM_BATCH_BYTES=262144     # stdin one push
STREAM_RESERVE=32768          # this push's own temporary files
STREAM_IDLE=3600              # a stream idle this long may be evicted for a new one
STREAM_AGE_CHART=86400        # default age of chart and state kinds
STREAM_AGE_LOG=604800         # default age of log and trace
STREAM_CLOSED_GRACE=86400     # a closed lane's data stays this long
STREAM_EMPTY_AGE=3600         # an open lane folder with no stream this long is deleted
STREAM_ORPHAN_AGE=86400       # a folder of no lane this long is deleted
STREAM_LOCK_WAIT=10           # seconds a writer waits for a lock (a test may set HERDR_GRAPH_STREAM_LOCK_WAIT)
[ -z "${HERDR_GRAPH_TEST_RUN:-}" ] || STREAM_LOCK_WAIT="${HERDR_GRAPH_STREAM_LOCK_WAIT:-$STREAM_LOCK_WAIT}"
STREAM_KINDS="line bar spark scatter heatmap gauge log trace table kv md progress alert frame pctl"

STREAM_LANE_HELD="" STREAM_ADMIT_HELD=""

stream_root() { printf '%s/streams' "$1"; }          # lane folder D -> D/streams
stream_lane_ok() { [ -n "$1" ] && [ "$(slug "$1")" = "$1" ]; }
stream_id_ok() { [[ "$1" =~ $STREAM_ID_RE ]]; }
stream_kind_ok() { case " $STREAM_KINDS " in *" $1 "*) [ -n "$1" ] ;; *) return 1 ;; esac; }
stream_mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }
stream_size() { local s; s="$(wc -c <"$1" 2>/dev/null)" || s=0; printf '%s' "$((${s:-0} + 0))"; }

# stream_open_lanes ROOT: the open lanes with data, one name a line, sorted, each once. The one count
# of every check (admission, the writer's budget, the engine): real folders of streams/lanes/ (not
# links), named like a lane, with no .closed marker, and the lanes of streams/.pending/ (a lane being
# admitted or restored counts before its folder or its marker changes, so a writer that takes a
# lane lock after the eviction already reads the new budget). A lock, a temporary file or a stray
# name never counts.
stream_open_lanes() {
    local d n
    {
        for d in "$1"/lanes/*; do
            [ -d "$d" ] && [ ! -L "$d" ] || continue
            n="${d##*/}"
            stream_lane_ok "$n" || continue
            [ ! -e "$d/.closed" ] || continue
            printf '%s\n' "$n"
        done
        for d in "$1"/.pending/*; do
            [ -f "$d" ] && [ ! -L "$d" ] || continue
            n="${d##*/}"
            stream_lane_ok "$n" || continue
            printf '%s\n' "$n"
        done
    } | LC_ALL=C sort -u
}
stream_open_count() { stream_open_lanes "$1" | wc -l | tr -d ' '; }

# stream_list LANEFOLDER: the streams of a lane, one id a line: real folders of s/ named by the id
# rule. The one rule of every stream count.
stream_list() {
    local d n
    for d in "$1"/s/*; do
        [ -d "$d" ] && [ ! -L "$d" ] || continue
        n="${d##*/}"
        stream_id_ok "$n" || continue
        printf '%s\n' "$n"
    done
}

# stream_budget ROOT: the lane budget B = min(16 MiB, 128 MiB / L), L the open lanes with data
stream_budget() {
    local l b
    l="$(stream_open_count "$1")"
    [ "$l" -ge 1 ] 2>/dev/null || l=1
    b=$((STREAM_ALL_MAX / l))
    [ "$b" -le "$STREAM_LANE_MAX" ] || b="$STREAM_LANE_MAX"
    printf '%s' "$b"
}

# stream_measure FOLDER: the bytes of every regular file under it (one find, wc -c)
stream_measure() {
    [ -d "$1" ] || { printf 0; return 0; }
    find "$1" -type f -exec wc -c {} + 2>/dev/null | awk '$2 != "total" {s += $1} END {printf "%d", s}'
}

# --- test hooks (only while HERDR_GRAPH_TEST_RUN is set) ---
# HERDR_GRAPH_STREAM_STOP_AT=POINT: the writer dies at POINT (kill -9, no trap), as a stopped
# writer would. HERDR_GRAPH_STREAM_PAUSE_AT=POINT with HERDR_GRAPH_STREAM_PAUSE_FILE=F: at POINT the
# writer writes F.reached and waits (at most 30 s) until F is gone.
stream_stop_at() {
    [ -n "${HERDR_GRAPH_TEST_RUN:-}" ] || return 0
    if [ "${HERDR_GRAPH_STREAM_STOP_AT:-}" = "$1" ]; then kill -9 $$; fi
    if [ "${HERDR_GRAPH_STREAM_PAUSE_AT:-}" = "$1" ] && [ -n "${HERDR_GRAPH_STREAM_PAUSE_FILE:-}" ]; then
        local n=0
        : >"$HERDR_GRAPH_STREAM_PAUSE_FILE.reached"
        while [ -e "$HERDR_GRAPH_STREAM_PAUSE_FILE" ] && [ "$n" -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
    fi
    return 0
}
# stream_io POINT CMD...: runs CMD, a storage step. HERDR_GRAPH_STREAM_FAIL_AT=POINT makes that
# step fail with nothing done, as a full disk would (only while HERDR_GRAPH_TEST_RUN is set).
stream_io() {
    if [ -n "${HERDR_GRAPH_TEST_RUN:-}" ] && [ "${HERDR_GRAPH_STREAM_FAIL_AT:-}" = "$1" ]; then return 1; fi
    shift
    "$@"
}

# --- locks ---
# stream_lock_take LOCK [WAIT]: 0 taken, 4 busy past WAIT seconds (default STREAM_LOCK_WAIT; 0 =
# one try), 5 the folder that holds the lock is gone. A lock whose holder is gone is taken over.
stream_lock_take() {
    local l="$1" wait="${2:-$STREAM_LOCK_WAIT}" end
    end=$((SECONDS + wait))
    while ! lock_mkdir "$l"; do
        [ -d "${l%/*}" ] || return 5
        lock_reap "$l" && continue
        [ "$SECONDS" -lt "$end" ] || return 4
        sleep 0.1
    done
    lock_pid_write "$l"
    return 0
}
stream_admit_take() { # root [wait]
    [ -z "$STREAM_LANE_HELD" ] || die "LOCK ORDER: the admission lock asked while the lane lock $STREAM_LANE_HELD is held" 1
    mkdir -p "$1/lanes" 2>/dev/null
    stream_lock_take "$1/.admit.lock" "${2:-}" || return $?
    STREAM_ADMIT_HELD="$1/.admit.lock"
    # only a holder of this lock writes .pending/: one found now is of a dead holder
    rm -rf "${1:?}/.pending"
}
# stream_pending_add ROOT LANE / stream_pending_rm ROOT LANE: under the admission lock, LANE counts
# as open (add, 1 when it could not be written) or no longer by .pending/ (rm)
stream_pending_add() {
    stream_io pending mkdir -p "$1/.pending" && stream_io pending touch "$1/.pending/$2" && [ -f "$1/.pending/$2" ]
}
stream_pending_rm() { rm -f "${1:?}/.pending/$2"; rmdir "$1/.pending" 2>/dev/null; return 0; }
stream_admit_drop() { [ -z "$STREAM_ADMIT_HELD" ] || rm -rf "${STREAM_ADMIT_HELD:?}"; STREAM_ADMIT_HELD=""; }
stream_lane_take() { # lane folder [wait]
    stream_lock_take "$1/.lock" "${2:-}" || return $?
    STREAM_LANE_HELD="$1/.lock"
}
stream_lane_drop() { [ -z "$STREAM_LANE_HELD" ] || rm -rf "${STREAM_LANE_HELD:?}"; STREAM_LANE_HELD=""; }
stream_drop_all() { stream_lane_drop; stream_admit_drop; }

# stream_admit ROOT LANE: the lane folder exists after it (0), or the lane limit refuses (6), or
# the admission lock or a lane lock stays busy (4), or an eviction or the mkdir fails (1). Under
# the admission lock, as one step: the count; LANE in .pending/, so every writer that takes a lane
# lock from now on reads the new budget; the eviction of every open lane to it; then the folder.
# No push sees the folder before the open lanes fit 128 MiB together: a second first push waits on
# the admission lock. A failed admission leaves no folder and no .pending entry.
stream_admit() {
    local root="$1" lane="$2" rc n
    stream_admit_take "$root" || { rc=$?; [ "$rc" -ne 5 ] || rc=4; return "$rc"; }
    stream_stop_at admit-locked
    if [ -d "$root/lanes/$lane" ]; then stream_admit_drop; return 0; fi
    n="$(stream_open_count "$root")"
    if [ "$n" -ge "$STREAM_LANES_MAX" ]; then stream_admit_drop; return 6; fi
    stream_pending_add "$root" "$lane" || { stream_pending_rm "$root" "$lane"; stream_admit_drop; return 1; }
    stream_stop_at admit-evict
    stream_evict_all "$root"; rc=$?
    if [ "$rc" -eq 0 ]; then
        mkdir "$root/lanes/$lane" 2>/dev/null
        stream_stop_at admit-mkdir
        [ -d "$root/lanes/$lane" ] || rc=1
    fi
    stream_pending_rm "$root" "$lane"
    stream_admit_drop
    return "$rc"
}

# stream_evict_all ROOT: under the admission lock, after a change that adds an open lane (in
# .pending/ already): every open lane, the pending one too, is evicted to the budget of the open
# count, each under its lane lock; a lane with no folder yet is skipped. 0 done, 4 a lane lock
# stayed busy, 1 an eviction failed.
stream_evict_all() {
    local root="$1" b l ld rc
    b="$(stream_budget "$root")"
    for l in $(stream_open_lanes "$root"); do
        ld="$root/lanes/$l"
        # every lane lock, also of a lane within the budget now: a push that holds it may have read
        # the old budget, and its write ends before this lock is taken
        stream_lane_take "$ld"; rc=$?
        [ "$rc" -ne 5 ] || continue
        [ "$rc" -eq 0 ] || return 4
        STREAM_EVICTED=""
        stream_evict "$ld" "$b"; rc=$?
        [ -z "$STREAM_EVICTED" ] || stream_counts "$ld" "" 0 0
        stream_lane_drop
        [ "$rc" -eq 0 ] || return 1
    done
    STREAM_EVICTED=""
    return 0
}

# --- repair, eviction ---
# stream_repair LANEFOLDER [STREAM]: remove temporary files of dead writers (<name>.<pid>.tmp);
# end a cut active.jsonl with a newline (the stream given, else every stream). Under the lane lock.
# 1 when a newline could not be written (a record appended then would join the cut line).
stream_repair() {
    local ld="$1" f b p s
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        b="${f##*/}"; b="${b%.tmp}"; p="${b##*.}"
        case "$p" in '' | *[!0-9]*) continue ;; esac
        [ "$p" != "$$" ] || continue
        kill -0 "$p" 2>/dev/null || rm -f "$f"
    done < <(find "$ld" -type f -name '*.tmp' 2>/dev/null)
    for s in ${2:-$(stream_list "$ld")}; do
        f="$ld/s/$s/active.jsonl"
        [ -s "$f" ] || continue
        [ "$(tail -c 1 "$f" | wc -l | tr -d ' ')" -eq 1 ] || stream_io repair printf '\n' >>"$f" || return 1
    done
    return 0
}

# stream_evict LANEFOLDER BUDGET [EXTRA]: while the folder's bytes + EXTRA pass BUDGET, delete one
# JSONL file of the stream with the most JSONL bytes (old.jsonl first, then active.jsonl). Under
# the lane lock. 1 when a file could not be deleted (the folder stays over BUDGET). Appends
# "stream<TAB>records<TAB>bytes" lines to STREAM_EVICTED.
STREAM_EVICTED=""
stream_evict() {
    local ld="$1" budget="$2" need ids=() szo=() sza=() i best bi f fb fr s
    need=$(( $(stream_measure "$ld") + ${3:-0} ))
    [ "$need" -gt "$budget" ] || return 0
    while IFS= read -r s; do
        [ -n "$s" ] || continue
        ids+=("$s")
        szo+=("$( [ -f "$ld/s/$s/old.jsonl" ] && stream_size "$ld/s/$s/old.jsonl" || echo -1)")
        sza+=("$( [ -f "$ld/s/$s/active.jsonl" ] && stream_size "$ld/s/$s/active.jsonl" || echo -1)")
    done < <(stream_list "$ld")
    while [ "$need" -gt "$budget" ]; do
        best=-1 bi=-1
        for i in "${!ids[@]}"; do
            s=$(( (szo[i] > 0 ? szo[i] : 0) + (sza[i] > 0 ? sza[i] : 0) ))
            if [ "${szo[i]}" -ge 0 ] || [ "${sza[i]}" -ge 0 ]; then
                [ "$s" -le "$best" ] || { best="$s"; bi="$i"; }
            fi
        done
        [ "$bi" -ge 0 ] || break
        if [ "${szo[bi]}" -ge 0 ]; then f="$ld/s/${ids[bi]}/old.jsonl"; szo[bi]=-1
        else f="$ld/s/${ids[bi]}/active.jsonl"; sza[bi]=-1; fi
        fb="$(stream_size "$f")"; fr="$(wc -l <"$f" 2>/dev/null | tr -d ' ')"
        if ! stream_io evict rm -f "$f" || [ -e "$f" ]; then return 1; fi
        stream_stop_at evict-delete
        need=$((need - fb))
        STREAM_EVICTED="$STREAM_EVICTED${ids[bi]}	${fr:-0}	$fb"$'\n'
    done
}

# stream_counts LANEFOLDER STREAM DROPPED AGED: one update of counts.json (tmp file and rename):
# add DROPPED to STREAM's dropped, AGED to its deleted_by_age, STREAM_EVICTED to evicted and
# evicted_bytes; keep only the lane's current streams. Display counters only. 1 when not written.
stream_counts() {
    local ld="$1" cf="$1/counts.json" cur new ids
    cur="$(head -c 16384 "$cf" 2>/dev/null)"
    ids="$(stream_list "$ld" | jq -Rsc 'split("\n") | map(select(length > 0))')"
    new="$(jq -nc --arg cur "$cur" --arg s "$2" --argjson d "${3:-0}" --argjson a "${4:-0}" --arg ev "$STREAM_EVICTED" --argjson ids "$ids" '
        ((try ($cur | fromjson) catch {}) | if type == "object" then . else {} end) as $c
        | reduce ($ev | split("\n")[] | select(length > 0) | split("\t")) as $e ($c;
              .[$e[0]].evicted = ((.[$e[0]].evicted // 0) + ($e[1] | tonumber))
              | .[$e[0]].evicted_bytes = ((.[$e[0]].evicted_bytes // 0) + ($e[2] | tonumber)))
        | if $s != "" then .[$s].dropped = ((.[$s].dropped // 0) + $d) | .[$s].deleted_by_age = ((.[$s].deleted_by_age // 0) + $a) else . end
        | with_entries(select(.key as $k | $ids | index($k)))
        | map_values({dropped: (.dropped // 0), evicted: (.evicted // 0), evicted_bytes: (.evicted_bytes // 0), deleted_by_age: (.deleted_by_age // 0)})')" || return 1
    stream_stop_at counts-tmp
    # shellcheck disable=SC2015  # on purpose: the || part runs when either step fails
    stream_io counts printf '%s\n' "$new" >"$cf.$$.tmp" && stream_io counts mv -f "$cf.$$.tmp" "$cf" || { rm -f "$cf.$$.tmp"; return 1; }
}

# --- the lane's life ---
# stream_lane_check DIR LANE: the lane file is open under this name and not closed. Prints the why
# of a refusal: "lane closed", or "lane renamed to NEW".
stream_lane_check() {
    local d="$1" lane="$2" st to
    if [ -f "$d/$lane.yaml" ]; then
        st="$(yq -r '.state // ""' "$d/$lane.yaml" 2>/dev/null)"
        [ "$st" != closed ] || { printf 'lane closed'; return 1; }
        return 0
    fi
    to="$(grep -ho "renamed from $lane to [a-z0-9-]*" "$d"/*.yaml "$d"/closed/*.yaml 2>/dev/null | tail -1)"
    to="${to##* }"
    if [ -n "$to" ] && [ ! -f "$d/closed/$lane.yaml" ]; then printf 'lane renamed to %s' "$to"; return 1; fi
    printf 'lane closed'
    return 1
}

# stream_mark_closed DIR LANE [WAIT]: at the lane's close, its streams become read only (.closed,
# the close time), so they leave the open count. Under the admission lock, then the lane lock: the
# marker is written only with both held. A lock busy past WAIT (default STREAM_LOCK_WAIT) leaves the
# streams open and prints one line; the lane file is closed already, so every push is refused, and
# the engine's retention pass marks them at a later tick (0 marked or nothing to mark, 4 busy).
stream_mark_closed() {
    local root ld rc
    root="$(stream_root "$1")" ld="$root/lanes/$2"
    [ -d "$ld" ] && [ ! -L "$ld" ] || return 0
    [ ! -e "$ld/.closed" ] || return 0
    if ! stream_admit_take "$root" "${3:-}"; then
        printf 'STREAMS OPEN: the admission lock of %s is busy; the engine marks the streams of %s read only at a later tick\n' "$root" "$2" >&2
        return 4
    fi
    stream_lane_take "$ld" "${3:-}"; rc=$?
    if [ "$rc" -eq 4 ]; then
        stream_admit_drop
        printf 'STREAMS OPEN: the lane lock of %s is busy; the engine marks its streams read only at a later tick\n' "$2" >&2
        return 4
    fi
    if [ "$rc" -eq 0 ] && [ -d "$ld" ]; then
        printf '%s\n' "$(date +%s)" >"$ld/.closed.$$.tmp" && mv -f "$ld/.closed.$$.tmp" "$ld/.closed"
    fi
    [ "$rc" -ne 0 ] || stream_lane_drop
    stream_admit_drop
}

# stream_reopen DIR LANE [WAIT] [QUIET]: a restored lane's streams are open again, while fewer than
# 64 lanes are open, after every open lane and this one are evicted to the budget of the new count.
# The lane is in .pending/ from before the eviction until its marker is gone, so a writer of an
# open lane that resumes after its eviction already reads the new budget. The marker goes only with
# the admission lock and the lane lock held. Prints one line when they stay read only (not with
# QUIET); the engine's retention pass tries again at a later tick. A failed reopen leaves the marker
# and no .pending entry.
stream_reopen() {
    local root ld rc q="${4:-}"
    root="$(stream_root "$1")" ld="$root/lanes/$2"
    [ -e "$ld/.closed" ] || return 0
    stream_admit_take "$root" "${3:-}" || { [ -n "$q" ] || printf 'STREAMS READ ONLY: the admission lock of %s is busy; the streams of %s stay closed; the engine opens them at a later tick\n' "$root" "$2"; return 4; }
    if [ "$(stream_open_count "$root")" -ge "$STREAM_LANES_MAX" ]; then
        stream_admit_drop
        [ -n "$q" ] || printf 'STREAMS READ ONLY: %s lanes hold data already; the streams of %s stay closed until fewer do, or go at the end of their grace\n' "$STREAM_LANES_MAX" "$2"
        return 6
    fi
    if ! stream_pending_add "$root" "$2"; then
        stream_pending_rm "$root" "$2"; stream_admit_drop
        [ -n "$q" ] || printf 'STREAMS READ ONLY: %s/.pending could not be written; the streams of %s stay closed; the engine opens them at a later tick\n' "$root" "$2"
        return 1
    fi
    stream_stop_at reopen-pending
    # every open lane, this one too (it is pending), evicted to the new budget; then its own lock
    if [ -n "${3:-}" ]; then STREAM_LOCK_WAIT="$3" stream_evict_all "$root"; else stream_evict_all "$root"; fi
    rc=$?
    if [ "$rc" -eq 0 ]; then
        stream_lane_take "$ld" "${3:-}"; rc=$?
        # the folder went meanwhile: nothing to open
        [ "$rc" -ne 5 ] || { stream_pending_rm "$root" "$2"; stream_admit_drop; return 0; }
    fi
    if [ "$rc" -ne 0 ]; then
        stream_pending_rm "$root" "$2"
        stream_admit_drop
        [ -n "$q" ] || printf 'STREAMS READ ONLY: the lane lock of %s or of another open lane is busy; the streams of %s stay closed; the engine opens them at a later tick\n' "$2" "$2"
        return 4
    fi
    rm -f "$ld/.closed"
    stream_lane_drop
    stream_pending_rm "$root" "$2"
    stream_admit_drop
}

# The rename moves the streams folder with the lane, under the admission lock and then the old
# lane's lock, held across the move of the lane file, so no push writes or admits in between:
#   stream_rename_ok DIR NEW       0 when streams/lanes/NEW does not exist
#   stream_rename_lock DIR OLD     takes both locks (0; nothing to do without a folder), 4 busy
#   stream_rename_move DIR OLD NEW moves the folder, drops both locks
stream_rename_ok() { [ ! -e "$(stream_root "$1")/lanes/$2" ]; }
stream_rename_lock() {
    local root ld rc
    root="$(stream_root "$1")" ld="$root/lanes/$2"
    [ -d "$ld" ] && [ ! -L "$ld" ] || return 0
    stream_admit_take "$root" || return 4
    stream_lane_take "$ld"; rc=$?
    [ "$rc" -eq 0 ] || [ "$rc" -eq 5 ] || { stream_admit_drop; return 4; }
}
stream_rename_move() {
    local root
    root="$(stream_root "$1")"
    [ -n "$STREAM_ADMIT_HELD" ] || return 0
    if [ -d "$root/lanes/$2" ] && mv "$root/lanes/$2" "$root/lanes/$3" 2>/dev/null; then
        [ -z "$STREAM_LANE_HELD" ] || rm -rf "${root:?}/lanes/$3/.lock"
        STREAM_LANE_HELD=""
    fi
    stream_lane_drop
    stream_admit_drop
}

# stream_delete_lane ROOT LANE: delete a lane folder, under the admission lock, then its lane lock
stream_delete_lane() {
    local root="$1" ld="$1/lanes/$2" rc
    stream_admit_take "$root" 0 || return 1
    stream_lane_take "$ld" 0; rc=$?
    if [ "$rc" -eq 0 ] || [ "$rc" -eq 5 ]; then
        rm -rf "${ld:?}"
        STREAM_LANE_HELD=""
    fi
    stream_admit_drop
    [ "$rc" -eq 0 ] || [ "$rc" -eq 5 ]
}

# stream_age_of STREAMFOLDER: the stream's age in seconds: meta retention.age (Nh or Nd, read as
# decimal: 08h is 8 hours), else 7 d for log and trace, else 24 h. meta.json is the writer's own
# compact JSON: kind is its first key.
stream_age_of() {
    local m a k
    m="$(head -c 4096 "$1/meta.json" 2>/dev/null)"
    a="$(printf '%s' "$m" | grep -o '"age":"[0-9]*[hd]"' | head -1 | tr -dc '0-9hd')"
    case "$a" in
        [0-9]*h) printf '%s' "$(( 10#${a%h} * 3600 ))"; return 0 ;;
        [0-9]*d) printf '%s' "$(( 10#${a%d} * 86400 ))"; return 0 ;;
    esac
    k="$(printf '%s' "$m" | grep -o '"kind":"[a-z]*"' | head -1)"
    case "$k" in *'"log"' | *'"trace"') printf '%s' "$STREAM_AGE_LOG" ;; *) printf '%s' "$STREAM_AGE_CHART" ;; esac
}

# stream_newest STREAMFOLDER: the newest mtime of its files (epoch seconds), 0 with none
stream_newest() {
    local f t m=0
    for f in "$1"/*; do
        [ -f "$f" ] || continue
        t="$(stream_mtime "$f")"
        [ "${t:-0}" -le "$m" ] || m="$t"
    done
    printf '%s' "$m"
}

# stream_retention DIR: the engine's pass, once a tick. For each lane folder: a closed lane gets its
# marker and goes 24 h after its close; an open lane is repaired, its old data deleted by age and it
# is evicted to the lane budget (under its lock; a busy lane waits for the next tick); an open lane
# folder empty for 1 h and a folder of no lane after 24 h are deleted. Then, past 128 MiB for
# streams/, closed lanes go, oldest close first. Stops when over_budget (the engine's) says so.
stream_retention() {
    local d="$1" root ld lane nowt t b s sd age aged total cl
    root="$(stream_root "$d")"
    [ -d "$root/lanes" ] || return 0
    nowt="$(date +%s)"
    # a .pending entry of a dead admitter lowers every budget: the admission lock clears it
    if [ -d "$root/.pending" ] && stream_admit_take "$root" 0 2>/dev/null; then stream_admit_drop; fi
    for ld in "$root"/lanes/*; do
        [ -d "$ld" ] && [ ! -L "$ld" ] || continue
        if declare -F over_budget >/dev/null && over_budget; then return 0; fi
        lane="${ld##*/}"
        stream_lane_ok "$lane" || continue
        if [ ! -f "$d/$lane.yaml" ] && [ ! -f "$d/closed/$lane.yaml" ] && [ ! -f "$d/closed/cleared/$lane.yaml" ]; then
            t="$(stream_mtime "$ld")"
            [ $((nowt - ${t:-$nowt})) -lt "$STREAM_ORPHAN_AGE" ] || stream_delete_lane "$root" "$lane"
            continue
        fi
        if [ ! -f "$d/$lane.yaml" ]; then
            [ -e "$ld/.closed" ] || stream_mark_closed "$d" "$lane" 0 2>/dev/null
            t="$(head -c 32 "$ld/.closed" 2>/dev/null | tr -dc '0-9')"
            [ $((nowt - ${t:-$nowt})) -lt "$STREAM_CLOSED_GRACE" ] || stream_delete_lane "$root" "$lane"
            continue
        fi
        # an open lane with .closed: a restore that could not open its streams; try again
        if [ -e "$ld/.closed" ] && stream_lane_check "$d" "$lane" >/dev/null; then stream_reopen "$d" "$lane" 0 quiet; fi
        if [ -e "$ld/.closed" ]; then
            t="$(head -c 32 "$ld/.closed" 2>/dev/null | tr -dc '0-9')"
            [ $((nowt - ${t:-$nowt})) -lt "$STREAM_CLOSED_GRACE" ] || stream_delete_lane "$root" "$lane"
            continue
        fi
        if [ -z "$(stream_list "$ld")" ]; then
            t="$(stream_mtime "$ld")"
            [ $((nowt - ${t:-$nowt})) -lt "$STREAM_EMPTY_AGE" ] || stream_delete_lane "$root" "$lane"
            continue
        fi
        stream_lane_take "$ld" 0 || continue
        stream_repair "$ld"
        aged=0
        for s in $(stream_list "$ld"); do
            sd="$ld/s/$s"
            age="$(stream_age_of "$sd")"
            t="$(stream_newest "$sd")"
            if [ "$t" -gt 0 ] && [ $((nowt - t)) -ge "$age" ]; then rm -rf "${sd:?}"; continue; fi
            if [ -f "$sd/old.jsonl" ]; then
                t="$(stream_mtime "$sd/old.jsonl")"
                if [ $((nowt - ${t:-$nowt})) -ge "$age" ]; then
                    aged="$(wc -l <"$sd/old.jsonl" | tr -d ' ')"
                    rm -f "$sd/old.jsonl"
                    STREAM_EVICTED=""
                    stream_counts "$ld" "$s" 0 "$aged"
                fi
            fi
        done
        b="$(stream_budget "$root")"
        STREAM_EVICTED=""
        stream_evict "$ld" "$b"
        [ -z "$STREAM_EVICTED" ] || stream_counts "$ld" "" 0 0
        stream_lane_drop
    done
    total="$(stream_measure "$root")"
    [ "$total" -gt "$STREAM_ALL_MAX" ] || return 0
    # closed lanes, oldest close first, until streams/ is within the cap
    # shellcheck disable=SC2030  # the ld of the listing stays in its subshell
    while IFS= read -r cl; do
        [ -n "$cl" ] || continue
        stream_delete_lane "$root" "${cl#* }" || continue
        total="$(stream_measure "$root")"
        [ "$total" -gt "$STREAM_ALL_MAX" ] || break
    done < <(for ld in "$root"/lanes/*; do
                 [ -f "$ld/.closed" ] || continue
                 printf '%s %s\n' "$(head -c 32 "$ld/.closed" | tr -dc '0-9')" "${ld##*/}"
             done | sort -n)
}

# --- the push: one jq reads the batch, checks, cleans and masks each record ---
# Output lines: "a<TAB>json" appended, "s<TAB>json" the last state, "m<TAB>json" the meta to write,
# "d<TAB>why" one dropped record, "e<TAB>text" a usage error.
STREAM_PUSH_JQ='
($ENV | to_entries | map(select((.key | test("TOKEN|SECRET|PASSW|API_?KEY|ACCESS_?KEY|PRIVATE|CREDENTIAL|AUTH"; "i")) and (.value | length) >= 6) | .value)) as $vals
| def mask: MASK_JQ;
def tones: ["cyan","amber","red","green","grey"];
def whys: ["size","type","kind","time","number","series","labels","log","span","table","kv","md","alert","frame","pctl","cell","level","parse","format","y","retention","thresholds","style"];
def fin: type == "number" and ((isinfinite or isnan) | not);
def need(c; w): if c then . else error(w) end;
def str($n): type == "string" and length <= $n;
def strip_seq:
    gsub("(\u001b\\[|\u009b)[0-?]*[ -/]*([@-~]|$)"; "")
    | gsub("(\u001b\\]|\u009d)[\\s\\S]*?(\u0007|\u001b\\\\|\u009c|$)"; "")
    | gsub("(\u001b[PX^_]|[\u0090\u0098\u009e\u009f])[\\s\\S]*?(\u001b\\\\|\u009c|$)"; "")
    | gsub("\u001b[\\s\\S]?"; "");
def ctl($nl): explode | map(
      if . == 9 then (32, 32, 32, 32)
      elif . == 10 and $nl then 10
      elif . < 32 or (. >= 127 and . <= 159) then empty
      elif (. >= 8234 and . <= 8238) or (. >= 8294 and . <= 8297) or (. >= 8203 and . <= 8207) or . == 8288 or . == 65279 then empty
      else . end) | implode;
def clean($nl): strip_seq | ctl($nl) | mask;
def clean_frame:
    [splits("\u001b\\[[0-9;]{0,32}m")] as $parts | [scan("\u001b\\[[0-9;]{0,32}m")] as $sgr
    | reduce range(0; $parts | length) as $i (""; . + ($parts[$i] | clean(true)) + ($sgr[$i] // ""));
def deep: if type == "string" then clean(false)
    elif type == "object" then with_entries(.key |= clean(false) | .value |= deep)
    elif type == "array" then map(deep) else . end;
def tsms: (if . == null then $now
    elif type == "number" then (if fin then floor else error("time") end)
    elif type == "string" then
        ((capture("^(?<b>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(?<f>\\.[0-9]+)?Z$") // error("time"))
         | ((.b + "Z") | fromdateiso8601) * 1000 + (("0" + (.f // ".0")) | tonumber * 1000 | floor))
    else error("time") end)
    | if . > $now + 86400000 then error("time") else . end;
def labels($n): if . == null then null
    else need(type == "object" and length <= $n and all(to_entries[]; (.key | length) <= 128 and (.value | str(128))); "labels") end;
def series_obj: need(type == "object" and length >= 1 and length <= 32 and all(.[]; fin) and all(keys[]; length <= 64); "series");
def opt($k; f): if has($k) and .[$k] != null then .[$k] |= f else del(.[$k]) end;
def only($ks): with_entries(select(.key as $k | $ks | index($k)));
def class: if IN("pt","pts","cell","log","span","alert","pctl") then "a"
    elif IN("table","kv","bar","gauge","progress","md","frame") then "s"
    elif . == "meta" then "m" else null end;
def allowed($k): {line: ["pt","pts"], spark: ["pt","pts"], scatter: ["pt","pts"], heatmap: ["cell"],
    bar: ["bar"], gauge: ["gauge"], log: ["log"], trace: ["span"], table: ["table"], kv: ["kv"],
    md: ["md"], progress: ["progress"], alert: [], frame: ["frame"], pctl: ["pctl"]}[$k] + ["alert"];
def infer: {pt: "line", pts: "line", cell: "heatmap", bar: "bar", gauge: "gauge", log: "log", span: "trace",
    table: "table", kv: "kv", md: "md", progress: "progress", alert: "alert", frame: "frame", pctl: "pctl"}[.];
def style: need(type == "object"; "style")
    | only(["height","padding","format","line","colors","box","title_pos","unit_pos","spark","bar","gauge","heatmap","decimals"])
    | map_values(if fin then . elif type == "string" then .[0:16] elif type == "array" then map(select(type == "string") | .[0:16])[0:8]
                 elif type == "boolean" then . else empty end);
def meta_rec: only(["t","v","kind","title","unit","series","y","retention","thresholds","style"]) | deep
    | opt("kind"; need(type == "string" and (. as $v | any($kinds[]; . == $v)); "kind"))
    | opt("title"; need(str(128); "size")) | opt("unit"; need(str(16); "size"))
    | opt("series"; need(type == "array" and length <= 32; "series")
          | map(need(type == "object" and (.id | str(64)); "series") | only(["id","label","color"])
                | opt("label"; need(str(128); "series")) | opt("color"; need(. as $v | any(tones[]; . == $v); "series"))))
    | opt("y"; need(type == "object"; "y") | only(["min","max"]) | map_values(need(fin; "y")))
    | opt("retention"; need(type == "object"; "retention") | only(["age"]) | opt("age"; need(type == "string" and test("^[0-9]{1,4}[hd]$"); "retention")))
    | opt("thresholds"; need(type == "array" and length <= 8; "thresholds")
          | map(need(type == "object"; "thresholds") | only(["gte","lte","tone"]) | opt("gte"; need(fin; "thresholds")) | opt("lte"; need(fin; "thresholds"))
                | opt("tone"; need(. as $v | any(tones[]; . == $v); "thresholds"))))
    | opt("style"; style);
def rec:
    .t as $t
    | if $t == "pt" then only(["t","ts","s","y"]) | .ts |= tsms | need(.y | fin; "number") | opt("s"; deep | need(str(64); "series"))
    elif $t == "pts" then only(["t","ts","y"]) | .ts |= tsms | .y |= (with_entries(.key |= clean(false)) | series_obj)
    elif $t == "cell" then only(["t","ts","x","yk","v"]) | .ts |= tsms | need(.v | fin; "number") | .x |= (deep | need(str(128); "cell")) | .yk |= (deep | need(str(128); "cell"))
    elif $t == "bar" then only(["t","ts","cats"]) | .ts |= tsms | .cats |= (with_entries(.key |= clean(false)) | series_obj)
    elif $t == "gauge" then only(["t","ts","v","max","label"]) | .ts |= tsms | need(.v | fin; "number") | opt("max"; need(fin; "number")) | opt("label"; deep | need(str(128); "size"))
    elif $t == "log" then only(["t","ts","level","src","msg","labels"]) | .ts |= tsms
        | .level = (.level // $level) | need(.level | IN("trace","debug","info","warn","error","fatal"); "level")
        | .msg |= (if type == "string" then clean(false) else error("log") end)
        | opt("src"; deep | need(str(128); "size")) | opt("labels"; deep | labels(16))
    elif $t == "span" then only(["t","ts","trace","span","parent","name","start","end","status","attrs"])
        | .trace |= (deep | need(str(128); "span")) | .span |= (deep | need(str(128); "span"))
        | opt("parent"; deep | need(str(128); "span")) | .name |= (if type == "string" then clean(false) else error("span") end)
        | .start |= tsms | opt("end"; tsms) | .ts = .start | opt("status"; deep | need(str(32); "span")) | opt("attrs"; deep | labels(16))
    elif $t == "table" then only(["t","ts","cols","rows"]) | .ts |= tsms
        | .cols |= (need(type == "array" and length <= 32; "table") | deep | map(need(str(128); "table")))
        | .rows |= (need(type == "array"; "table") | map(need(type == "array" and length <= 32; "table") | map(need(type == "string" or fin; "table")) | deep))
    elif $t == "kv" then only(["t","ts","items"]) | .ts |= tsms | .items |= (need(type == "object" and length <= 32; "kv") | deep | map_values(need(type == "string" or fin; "kv")))
    elif $t == "md" then only(["t","ts","text"]) | .ts |= tsms | .text |= (if type == "string" then clean(true) else error("md") end)
    elif $t == "progress" then only(["t","ts","done","total","label"]) | .ts |= tsms | need((.done | fin) and (.total | fin); "number") | opt("label"; deep | need(str(128); "size"))
    elif $t == "alert" then only(["t","ts","tone","text"]) | .ts |= tsms | .tone = (.tone // "amber") | need(.tone | IN(tones[]); "alert")
        | .text |= (if type == "string" then clean(false) else error("alert") end)
    elif $t == "frame" then only(["t","ts","text"]) | .ts |= tsms | .text |= (if type == "string" then clean_frame else error("frame") end)
    # command time percentiles: wins {1h|all: {kind: {p50, p75, p95, p99, n}}}, values in ms (finite, at least 0)
    elif $t == "pctl" then only(["t","ts","wins"]) | .ts |= tsms
        | .wins |= (need(type == "object" and length >= 1; "pctl") | only(["1h","all"])
            | map_values(need(type == "object" and length <= 32 and all(keys[]; test("^[A-Za-z0-9:._-]{1,64}$")); "pctl")
                | map_values(need(type == "object"; "pctl") | only(["p50","p75","p95","p99","n"])
                    | need(length == 5 and all(.[]; fin and . >= 0); "pctl"))))
    else error("type") end;
def fromline($k):
    if $fmt == "json" then (try fromjson catch null) | if type == "object" then . else error("parse") end
    elif ($k == "" or $k == "log") then {t: "log", msg: ., level: $level}
    elif ($k | IN("line","spark","scatter")) then
        if test("^\\s*-?[0-9.]+([eE][-+]?[0-9]+)?\\s*$") then {t: "pt", y: (try tonumber catch error("number"))} + (if $series != "" then {s: $series} else {} end)
        elif test("^\\s*([A-Za-z0-9_.-]+=\\S+\\s*)+$") then {t: "pts", y: ([scan("([A-Za-z0-9_.-]+)=(\\S+)") | {key: .[0], value: (try (.[1] | tonumber) catch error("number"))}] | from_entries)}
        else error("format") end
    else error("format") end;
((try ($oldmeta | fromjson) catch {}) | if type == "object" then . else {} end) as $old
| ($old.kind // "") as $ok0
# a kind outside the list (an old file) is no kind: the batch sets it again
| (if any($kinds[]; . == $ok0) then $ok0 else "" end) as $okind
| if ($ctitle | length) > 128 then "e\t--title is at most 128 characters"
  elif ($cunit | length) > 16 then "e\t--unit is at most 16 characters"
  elif $okind != "" and $ckind != "" and $okind != $ckind then "e\tthe kind of stream \($stream) is \($okind), not \($ckind)"
  else
  reduce inputs as $l ({k: (if $okind != "" then $okind else $ckind end), n: 0, out: [], st: null, m: null, d: []};
      if ($l | test("^\\s*$")) then .
      elif .n >= $maxrecs then .d += ["batch"]
      else .n += 1
      | . as $acc
      | (try (
            if ($l | utf8bytelength) > $maxline then error("size") else . end
            | ($l | fromline($acc.k)) as $r0
            | ($r0.t | if type == "string" then . else error("type") end) as $t
            | ($t | class // error("type")) as $c
            | if $c == "m" then
                  ($r0 | meta_rec) as $m
                  | if ($m.kind // "") != "" and $acc.k != "" and $m.kind != $acc.k then error("kind") else . end
                  | {c: "m", r: $m}
              else
                  (if $acc.k == "" then ($t | infer) else $acc.k end) as $k
                  | if (allowed($k) | index($t)) == null then error("kind") else . end
                  | ($r0 | rec) as $r
                  | if ($r | tojson | utf8bytelength) > $maxline then error("size") else . end
                  | {c: $c, r: $r, k: $k}
              end)
          catch {c: "d", why: (if type == "string" and IN(whys[]) then . else "invalid" end)}) as $x
      | if $x.c == "d" then .d += [$x.why]
        elif $x.c == "m" then .m = ((.m // {}) + ($x.r | del(.t))) | (if (.k == "") and (($x.r.kind // "") != "") then .k = $x.r.kind else . end)
        elif $x.c == "s" then .st = $x.r | .k = $x.k
        else .out += [$x.r] | .k = $x.k end
      end)
  | . as $acc
  # the meta first: a new stream whose meta is too large gets no record (no stream without a kind)
  | (if $acc.k == "" then {w: null}
     else
       ($old + ($acc.m // {})
        + {v: 1, stream: $stream, kind: $acc.k}
        + (if $ctitle != "" then {title: $ctitle} else {} end)
        + (if $cunit != "" then {unit: $cunit} else {} end)
        + (if $cage != "" then {retention: ((($old + ($acc.m // {})).retention // {}) + {age: $cage})} else {} end)
        + {created: ($old.created // $nowiso)}) as $m0
       | ({kind: $m0.kind} + ($m0 | del(.kind) | deep)) as $m
       | if ($m | tojson | utf8bytelength) > $maxline then {w: "big"}
         elif ($old | tojson) == ($m | tojson) then {w: null}
         elif ($acc.out | length) == 0 and $acc.st == null and $acc.m == null and $ctitle == "" and $cunit == "" and $cage == "" and $okind != "" then {w: null}
         else {w: $m} end
     end) as $md
  | if $md.w == "big" and $okind == "" then
      (($acc.out[], ($acc.st // empty)) | "d\tsize"), ($acc.d[] | "d\t" + .), "d\tsize"
    else
      ($acc.out[] | "a\t" + tojson),
      (if $acc.st != null then "s\t" + ($acc.st | tojson) else empty end),
      ($acc.d[] | "d\t" + .),
      (if $md.w == "big" then "d\tsize" elif $md.w != null then "m\t" + ($md.w | tojson) else empty end)
    end
  end'

# stream_extract CLASS FILE [last]: the CLASS lines of $out, without "CLASS<TAB>", to FILE (with
# last: only the last one). One awk reads them and counts the bytes FILE must hold; 1 when the copy
# fails or FILE holds another size (a cut copy). HERDR_GRAPH_STREAM_FAIL_AT=extract-CLASS leaves a
# part and fails; extract-CLASS-quiet leaves a part with no failure (only while HERDR_GRAPH_TEST_RUN
# is set).
stream_extract() {
    local want hook=""
    [ -z "${HERDR_GRAPH_TEST_RUN:-}" ] || hook="${HERDR_GRAPH_STREAM_FAIL_AT:-}"
    if [ "$hook" = "extract-$1" ]; then printf '{' >"$2"; return 1; fi
    : >"$2" || return 1
    want="$(LC_ALL=C awk -v c="$1	" -v last="${3:-}" -v f="$2" '
        index($0, c) == 1 {
            r = substr($0, length(c) + 1)
            if (last == "") { print r > f; n += length(r) + 1 } else { k = r; seen = 1 }
        }
        END {
            if (seen) { print k > f; n = length(k) + 1 }
            if (close(f) < 0 && n > 0) exit 1
            printf "%d", n
        }' "$out")" || return 1
    [ "$hook" != "extract-$1-quiet" ] || printf '{' >"$2"
    [ "$(stream_size "$2")" -eq "${want:-0}" ]
}

# stream_push_eval OLDMETA: the one jq over the batch ($in) with that meta. Fills $af (appended),
# $sf (the last state), $mf (the meta to write), n_app, n_drop and reasons. A usage error exits 2.
# shellcheck disable=SC2154
stream_push_eval() {
    jq -nRr --arg oldmeta "$1" --arg ckind "$skind" --arg ctitle "$stitle" --arg cunit "$sunit" --arg cage "$sage" \
        --arg fmt "$sfmt" --arg level "$slevel" --arg series "$sseries" --arg stream "$sid" \
        --argjson now "$(( $(date +%s) * 1000 ))" --arg nowiso "$(now)" --argjson maxline "$STREAM_LINE_MAX" \
        --argjson maxrecs "$STREAM_BATCH_RECS" --argjson kinds "[\"${STREAM_KINDS// /\",\"}\"]" \
        "$prog" <"$in" >"$out" || die "the batch could not be read (jq); nothing written" 1
    if grep -q '^e	' "$out"; then usage "monitor.sh push: $(grep -m1 '^e	' "$out" | cut -f2-)"; fi
    # a temporary file that could not be written whole (a full disk) loses records or cuts the state
    # or the meta: nothing is written
    # shellcheck disable=SC2015  # on purpose: the || part runs when any step fails
    stream_extract a "$af" && stream_extract s "$sf" last && stream_extract m "$mf" last ||
        die "FAILED: the batch's temporary files could not be written; written before it: nothing; push again" 1
    n_app="$(wc -l <"$af" | tr -d ' ')"
    drops="$drops0$(grep '^d	' "$out" | cut -f2-)"
    n_drop="$(printf '%s' "$drops" | grep -c . || true)"
    reasons="$(printf '%s\n' "$drops" | grep . | sort | uniq -c | awk '{printf "%s%s: %s", (NR > 1 ? ", " : ""), $2, $1}')"
}

# stream_push_nothing: the answer when the batch writes nothing; exits 3 with drops, else 0
stream_push_nothing() {
    stream_lane_drop
    printf 'PUSHED 0 DROPPED %s EVICTED 0%s stream %s, nothing written\n' "$n_drop" "${reasons:+ ($reasons)}" "$sid"
    [ "$n_drop" -eq 0 ] || exit 3
    exit 0
}

# stream_push_fail STEP: a storage step failed under the lane lock. Removes this push's temporary
# files, frees the lock and exits 1, naming the step and what was written before it.
stream_push_fail() {
    # shellcheck disable=SC2031  # ld is the lane folder of the push, not the loop's
    rm -f "$sd/.class.json.$$.tmp" "$sd/meta.json.$$.tmp" "$sd/state.json.$$.tmp" "$ld/counts.json.$$.tmp"
    stream_lane_drop
    die "FAILED: $1; written before it: ${wrote:-nothing}; push again" 1
}

# stream_push_input FILE: stdin, at most one byte past the batch cap, to FILE; 1 when the copy
# fails. HERDR_GRAPH_STREAM_FAIL_AT=input copies a part and then fails, as a cut copy would (only
# while HERDR_GRAPH_TEST_RUN is set).
stream_push_input() {
    if [ -n "${HERDR_GRAPH_TEST_RUN:-}" ] && [ "${HERDR_GRAPH_STREAM_FAIL_AT:-}" = input ]; then head -c 64 >"$1"; return 1; fi
    head -c $((STREAM_BATCH_BYTES + 1)) >"$1"
}
# stream_push_in_fail STEP: a copy of the batch failed before any lock: exits 1, nothing written
stream_push_in_fail() { die "FAILED: $1; written before it: nothing; push again" 1; }

# ---- the lock of a stream (references/data-rules.md, "The data pane") ----
# The rule: text shows only when it is certain that it is free. The panel holds the same rule
# (panel/src/model/stream-history.ts); one table of cases runs against both (tests/fixtures/stream-lock.json).

# stream_name_lanes DIR LANE: every lane file of that name, one JSON array of {rank, created, tags}:
# rank 2 the open one, 1 the one in closed/, 0 a cleared one; tags null for no mark. A file that cannot
# be read counts as marked: created null, tags [].
stream_name_lanes() {
    local f r j
    for f in "$1/$2.yaml" "$1/closed/$2.yaml" "$1/closed/cleared/$2.yaml" "$1/closed/cleared/$2".[0-9]*.yaml; do
        [ -e "$f" ] || [ -L "$f" ] || continue
        case "$f" in "$1/closed/cleared/"*) r=0 ;; "$1/closed/"*) r=1 ;; *) r=2 ;; esac
        j="$(yq -o=json -I=0 '.' "$f" 2>/dev/null | jq -c --argjson r "$r" 'select(type == "object" and (.lane | type) == "string")
            | {rank: $r, created: (.created // null),
               tags: (if (.data // {}) == {} then null else [(.data.tags? // [])[]? | strings | select(IN("phi", "pii", "baa"))] end)}' 2>/dev/null)"
        case "$j" in *$'\n'* | '') j="{\"rank\":$r,\"created\":null,\"tags\":[]}" ;; esac
        printf '%s\n' "$j"
    done | jq -cs '.'
}

# STREAM_LOCK_JQ: $lanes (stream_name_lanes), $meta and $class (the texts of meta.json and class.json,
# $class "" for no file) in; {locked, tags} out.
#   - a released class holds only for the lane that it names, while that lane is the last one of its name
#   - else the stream's own class locks it, also a class that cannot be read
#   - else a mark locks it: of the open lane, or of the lane the stream was made in (the last one of the
#     name made before it). When that lane is not known, every mark of the name counts
STREAM_LOCK_JQ='
def ms: if type == "number" then . elif type == "string" then (try (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 * 1000) catch null) else null end;
def obj: (try fromjson catch null) | if type == "object" then . else {} end;
def tagsof: if type == "array" then map(strings) else [] end;
($lanes | map(. + {at: (.created | ms)})) as $l
| ($meta | obj | .created | ms) as $t
| ([$l[] | .rank] | max) as $top
| [$l[] | select(.rank == $top)] as $last
| (if ($last | length) > 0 and all($last[]; .at != null) then ($last | max_by(.at) | .created) else null end) as $holder
| (if $t == null then null else ([$l[] | select(.at != null and .at <= $t)] | max_by([.at, .rank])) end) as $from
| (if ($l | length) == 0 then [[]]
   else [$l[] | select(.tags != null) | select(.rank == 2 or $from == null or .at == $from.at or (.at == null and .rank >= $from.rank)) | .tags] end) as $marks
| (if $class == "" then null else ($class | obj) end) as $c
| ($c.tags? | tagsof) as $own
| if $c != null and $c.class == "released" and ($c.lane | type) == "string" and $c.lane == $holder then {locked: false, tags: $own}
  elif ($own | length) > 0 then {locked: true, tags: $own}
  elif ($marks | length) > 0 then {locked: true, tags: ($marks | add | unique)}
  elif $c != null then {locked: true, tags: []}
  else {locked: false, tags: []} end'
# the start of the lock line of a {locked, tags}, as the panel writes it
STREAM_LOCK_WORDS_JQ='("protected" + (if (.tags | length) > 0 then " (\(.tags | join(", ")))" else "" end))'

# stream_lock_of SD LANES: {locked, tags} of the stream folder SD, LANES from stream_name_lanes. Read the
# stream's text first, then call this: a push writes the class before its text.
stream_lock_of() {
    local c="" m
    m="$(head -c "$STREAM_LINE_MAX" "$1/meta.json" 2>/dev/null)"
    # a class.json that is there and gives no text is a class that cannot be read
    if [ -e "$1/class.json" ] || [ -L "$1/class.json" ]; then c="$(head -c 8192 "$1/class.json" 2>/dev/null)"; [ -n "$c" ] || c="-"; fi
    jq -cn --argjson lanes "$2" --arg meta "$m" --arg class "$c" "$STREAM_LOCK_JQ" 2>/dev/null || printf '{"locked":true,"tags":[]}\n'
}

# ---- data rules, phase 5: the class of a stream of a marked lane (references/data-rules.md, "Monitor marks") ----
# stream_class_pre IN: before the batch is read. A lane with no data mark: STREAM_CLASS "". A marked lane
# whose push names the read of a declared.releases entry for <lane>/<stream> (--from-read): released,
# STREAM_LABELS its labels. Any other push of a marked lane: protected, and IN, the title, the unit and
# the series go through the placeholders (data-rules.sh scrub) before anything is written. STREAM_MADE is
# the lane's creation time: a class names its lane by it, since a later lane can take the name.
# shellcheck disable=SC2154
stream_class_pre() {
    local in="$1" out ds
    STREAM_CLASS="" STREAM_LABELS="[]" STREAM_TAGS="" STREAM_MADE=""
    # a lane file that cannot be read may hold a mark: nothing is pushed without knowing it
    out="$(yq -r '((.data.tags // []) | join(",")) + " " + (.created // "")' "$dir/$mon.yaml" 2>/dev/null)" && [ -n "$out" ] ||
        die "REFUSED: the lane file of $mon cannot be read, so its data mark is not known; nothing written" 6
    STREAM_TAGS="${out%% *}" STREAM_MADE="${out#* }"
    [ -n "$STREAM_TAGS" ] || return 0
    ds="${BASH_SOURCE[0]%/*}/.."
    if [ -n "$sfrom" ] && out="$(bash "$ds/data-rules.sh" check --declared releases --key "$mon/$sid" --read "$sfrom" 2>/dev/null)"; then
        STREAM_CLASS=released
        STREAM_LABELS="$(printf '%s' "${out##* labels }" | jq -Rc 'split(",") | map(select(length > 0))')"
        return 0
    fi
    STREAM_CLASS=protected
    if [ -s "$in" ]; then
        if [ "$sfmt" = json ]; then bash "$ds/data-rules.sh" scrub --json <"$in" >"$in.scrub"; else bash "$ds/data-rules.sh" scrub <"$in" >"$in.scrub"; fi ||
            { rm -f "$in.scrub"; die "FAILED: the scrub of a protected push; written before it: nothing; push again" 1; }
        mv -f "$in.scrub" "$in" || die "FAILED: the scrub of a protected push; written before it: nothing; push again" 1
    fi
    [ -z "$stitle" ] || stitle="$(printf '%s' "$stitle" | bash "$ds/data-rules.sh" scrub)"
    [ -z "$sunit" ] || sunit="$(printf '%s' "$sunit" | bash "$ds/data-rules.sh" scrub)"
    [ -z "$sseries" ] || sseries="$(printf '%s' "$sseries" | bash "$ds/data-rules.sh" scrub)"
}

# stream_class_check: a released push holds only numbers under its labels: pt and pts records whose
# series are labels, a gauge or bar whose label and categories are labels, and a meta whose title,
# unit and series are labels. Anything else: PROTECTED TEXT (exit 6), nothing written.
stream_class_check() {
    local bad
    [ "$STREAM_CLASS" = released ] || return 0
    bad="$(stream_class_bad "$af" "$sf" "$mf")"
    [ -z "$bad" ] || { stream_lane_drop; die "PROTECTED TEXT: stream $sid of marked lane $mon is released for numbers and the labels $(jq -r 'join(", ")' <<<"$STREAM_LABELS") only; this push holds $bad. Nothing is written" 6; }
}
# stream_class_bad FILE...: the first thing in the files (records, a state, a meta; a missing file holds
# nothing) that the release does not name; empty for none
stream_class_bad() {
    local bad f
    bad="$(for f in "$@"; do [ ! -e "$f" ] || cat "$f" 2>/dev/null || printf '{'; done | jq -rs --argjson l "$STREAM_LABELS" '
        def ok($x): $x == null or $x == "" or ($l | index([$x]) != null);
        # the meta file holds the meta object with no t
        [.[] | (.t // "meta") as $tt
               | if $tt == "pt" then (select(ok(.s) | not) | "series \(.s)")
                 elif $tt == "pts" then (.y | keys[] | select(ok(.) | not) | "series \(.)")
                 elif $tt == "gauge" then (select(ok(.label) | not) | "label \(.label)")
                 elif $tt == "bar" then (.cats | keys[] | select(ok(.) | not) | "category \(.)")
                 elif $tt == "meta" then ((select(ok(.title) | not) | "title \(.title)"), (select(ok(.unit) | not) | "unit \(.unit)"),
                      ((.series // [])[] | (.id, .label) | select(ok(.) | not) | "series \(.)"))
                 else "a \($tt) record (text)" end] | .[0] // ""' 2>/dev/null)" || bad="a record that is not JSON"
    printf '%s' "$bad"
}

# stream_class_write SD CLASS TAGS: the stream's class.json ({class, tags, lane}; lane: the creation time
# of the lane that writes it), a temporary file and a rename
stream_class_write() {
    stream_io class jq -cn --arg c "$2" --arg t "$3" --arg l "$STREAM_MADE" '{class: $c, tags: ($t | split(","))} + (if $l != "" then {lane: $l} else {} end)' >"$1/.class.json.$$.tmp" &&
        stream_io class mv -f "$1/.class.json.$$.tmp" "$1/class.json"
}

# stream_release_ok SD: under the lane lock, 0 when a released push may write to the stream: it holds no
# data, or only data of releases of this lane. A released class that names no lane is from before the class
# named one, when a release could open older records too: it holds only when the stream is no older than
# the lane and all its data passes the check of this release (stream_class_bad).
stream_release_ok() {
    local c f any=0 at
    for f in meta.json state.json active.jsonl old.jsonl; do [ ! -e "$1/$f" ] || any=1; done
    [ "$any" -eq 1 ] || return 0
    [ -n "$STREAM_MADE" ] || return 1
    c="$(head -c 8192 "$1/class.json" 2>/dev/null | jq -r 'if .class == "released" then (if has("lane") then "=\(.lane)" else "old" end) else "" end' 2>/dev/null)"
    [ "$c" != "=$STREAM_MADE" ] || return 0
    [ "$c" = old ] || return 1
    # both are the writer's own UTC times (now), which sort as text
    at="$(jq -r '.created // "" | strings' "$1/meta.json" 2>/dev/null)"
    [ -n "$at" ] && ! [[ "$at" < "$STREAM_MADE" ]] || return 1
    [ -z "$(stream_class_bad "$1/old.jsonl" "$1/active.jsonl" "$1/state.json" "$1/meta.json")" ]
}

# stream_push: monitor.sh push. Globals from monitor.sh: dir mon sid skind stitle sunit sfmt slevel
# pvalue sseries sage (set by monitor.sh, hence SC2154). Prints the answer; exits 0 all written,
# 3 some dropped, 2 usage, 4 busy, 6 refused, 1 a storage step failed (FAILED names it).
# shellcheck disable=SC2154
stream_push() {
    local root ld sd in out af sf mf why prog n_app n_drop rc tries=0 b meas abytes grow
    local oldm oldm2 olds sz drops drops0 reasons evn wrote="" was=""
    stream_id_ok "$sid" || die "REFUSED: stream id '$sid' must match $STREAM_ID_RE (no dot, no slash)" 6
    [ -z "$skind" ] || stream_kind_ok "$skind" || usage "monitor.sh push: --kind is one of: $STREAM_KINDS"
    case "$sfmt" in json | lines) ;; *) usage "monitor.sh push: --format json|lines" ;; esac
    [ -z "$sage" ] || [[ "$sage" =~ ^[0-9]{1,4}[hd]$ ]] || usage "monitor.sh push: --retention-age is Nh or Nd, for example 24h or 7d"
    case "$slevel" in trace | debug | info | warn | error | fatal) ;; *) usage "monitor.sh push: --level is trace, debug, info, warn, error or fatal" ;; esac
    why="$(stream_lane_check "$dir" "$mon")" || die "REFUSED: $why ($mon)" 6
    root="$(stream_root "$dir")" ld="$root/lanes/$mon" sd="$root/lanes/$mon/s/$sid"
    in="$(mktemp "${TMPDIR:-/tmp}/stream-in.XXXXXX")" || die "no temporary file" 1
    out="$in.out" af="$in.a" sf="$in.s" mf="$in.m"
    trap 'stream_drop_all; rm -f "$in" "$out" "$af" "$sf" "$mf"' EXIT
    drops0=""
    # every copy of the batch is checked before the batch is read: a cut copy (a read error, a full
    # temporary folder) must not pass as a whole batch
    if [ -n "$pvalue" ]; then
        case "${skind:-line}" in
            gauge) sfmt=json; stream_io value jq -nc --arg v "$pvalue" '{t: "gauge", v: ($v | tonumber? // null)}' >"$in" || stream_push_in_fail "value (the --value record)" ;;
            line | spark | scatter) sfmt=lines; stream_io value printf '%s\n' "$pvalue" >"$in" || stream_push_in_fail "value (the --value record)"; [ -n "$skind" ] || skind=line ;;
            *) usage "monitor.sh push: --value is for a line, spark, scatter or gauge stream" ;;
        esac
    else
        stream_push_input "$in" || stream_push_in_fail "input (stdin could not be read whole)"
        if [ "$(stream_size "$in")" -gt "$STREAM_BATCH_BYTES" ]; then
            { stream_io truncate head -c "$STREAM_BATCH_BYTES" "$in" >"$out" && stream_io truncate mv -f "$out" "$in"; } ||
                stream_push_in_fail "truncate (the batch cut to $STREAM_BATCH_BYTES bytes)"
            if [ "$(tail -c 1 "$in" | wc -l | tr -d ' ')" -ne 1 ]; then
                { stream_io truncate sed '$d' "$in" >"$out" && stream_io truncate mv -f "$out" "$in"; } ||
                    stream_push_in_fail "truncate (the batch cut at its last whole line)"
            fi
            drops0="batch"$'\n'
        fi
    fi
    # the data rules, phase 5: a marked lane's push is protected (placeholders) or released (numbers)
    stream_class_pre "$in"
    # the mask of src/probe.sh, joined by prefix and suffix (a ${x/p/r} would read & in it)
    prog="${STREAM_PUSH_JQ%%MASK_JQ*}$PROBE_MASK_JQ${STREAM_PUSH_JQ#*MASK_JQ}"
    # a first read without a lock: a batch that writes nothing admits no lane
    oldm="$(head -c "$STREAM_LINE_MAX" "$sd/meta.json" 2>/dev/null)"
    stream_push_eval "$oldm"
    stream_class_check
    [ "$n_app" -gt 0 ] || [ -s "$sf" ] || [ -s "$mf" ] || stream_push_nothing
    # point 0, admission; point 1, the lane lock and the re-check
    while :; do
        if [ ! -d "$ld" ]; then
            # the lane first: a lane renamed or closed since the start never gets a new folder
            why="$(stream_lane_check "$dir" "$mon")" || die "REFUSED: $why ($mon)" 6
            stream_admit "$root" "$mon"; rc=$?
            case "$rc" in
                0) ;;
                6) die "REFUSED: lane limit: $STREAM_LANES_MAX lanes hold data (monitor.sh streams --drop S on another lane, or wait for a closed lane's grace)" 6 ;;
                1) die "FAILED: admission (an open lane could not be made to fit the new budget, or the lane folder could not be made); written before it: nothing; push again" 1 ;;
                *) die "BUSY: the admission lock or a lane lock stays busy; nothing written, push again" 4 ;;
            esac
        fi
        stream_stop_at pre-lane
        stream_lane_take "$ld"; rc=$?
        if [ "$rc" -eq 4 ]; then die "BUSY: the lane lock of $mon stays busy past ${STREAM_LOCK_WAIT}s; nothing written, push again" 4; fi
        if [ "$rc" -eq 5 ] || [ ! -d "$ld" ] || [ -L "$ld" ]; then
            stream_lane_drop
            tries=$((tries + 1))
            [ "$tries" -lt 2 ] || die "BUSY: the streams folder of $mon changed twice during the push; nothing written, push again" 4
            continue
        fi
        why="$(stream_lane_check "$dir" "$mon")" || { stream_lane_drop; die "REFUSED: $why ($mon)" 6; }
        [ ! -e "$ld/.closed" ] || { stream_lane_drop; die "REFUSED: lane closed ($mon): its streams are read only" 6; }
        break
    done
    # the meta again, under the lock: another push may have made the stream or changed its meta
    # since the first read; the batch is checked again against what is on disk now
    oldm2="$(head -c "$STREAM_LINE_MAX" "$sd/meta.json" 2>/dev/null)"
    if [ "$oldm2" != "$oldm" ]; then
        oldm="$oldm2"
        stream_push_eval "$oldm"
        stream_class_check
        [ "$n_app" -gt 0 ] || [ -s "$sf" ] || [ -s "$mf" ] || stream_push_nothing
    fi
    if [ "$STREAM_CLASS" = released ] && ! stream_release_ok "$sd"; then
        stream_lane_drop
        die "REFUSED: released push: stream $sid of lane $mon holds protected records, and a release opens only the records that it names; nothing written. Delete the stream (monitor.sh streams --monitor $mon --drop $sid) and push again, or release another stream" 6
    fi
    b="$(stream_budget "$root")"
    stream_repair "$ld" "$sid" || stream_push_fail "repair (the cut last line of active.jsonl could not be ended)"
    STREAM_EVICTED=""
    # the stream cap: a new stream evicts the stream idle longest, when idle for 1 h
    if [ ! -d "$sd" ] && [ "$(stream_list "$ld" | wc -l | tr -d ' ')" -ge "$STREAM_COUNT_MAX" ]; then
        local s t idle="" it=""
        for s in $(stream_list "$ld"); do
            t="$(stream_newest "$ld/s/$s")"
            if [ -z "$it" ] || [ "$t" -lt "$it" ]; then it="$t" idle="$s"; fi
        done
        if [ -n "$idle" ] && [ $(( $(date +%s) - it )) -ge "$STREAM_IDLE" ]; then
            sz="$(stream_measure "$ld/s/$idle")"
            STREAM_EVICTED="$idle	$(cat "$ld/s/$idle"/*.jsonl 2>/dev/null | wc -l | tr -d ' ')	$sz"$'\n'
            stream_io evict rm -rf "${ld:?}/s/$idle" && [ ! -e "$ld/s/$idle" ] || stream_push_fail "evict (stream $idle)"
        else
            stream_lane_drop
            die "REFUSED: stream cap: lane $mon has $STREAM_COUNT_MAX streams, none idle for 1 h; drop one: monitor.sh streams --monitor $mon --drop S" 6
        fi
    fi
    abytes="$(stream_size "$af")"
    olds="$( [ -f "$sd/state.json" ] && stream_size "$sd/state.json" || echo 0)"
    grow=0
    if [ -s "$sf" ]; then sz="$(stream_size "$sf")"; [ "$sz" -le "$olds" ] || grow=$((grow + sz - olds)); fi
    if [ -s "$mf" ]; then sz="$(stream_size "$mf")"; [ "$sz" -le "${#oldm}" ] || grow=$((grow + sz - ${#oldm})); fi
    stream_evict "$ld" "$b" $((abytes + grow + STREAM_RESERVE)) || stream_push_fail "evict (the lane folder stays over its budget of $b bytes)"
    # rotation
    if [ -f "$sd/active.jsonl" ] && [ $(( $(stream_size "$sd/active.jsonl") + abytes )) -gt "$STREAM_FILE_MAX" ]; then
        # shellcheck disable=SC2015  # on purpose: the || part runs when either step fails
        stream_io rotate rm -f "$sd/old.jsonl" && stream_io rotate mv -f "$sd/active.jsonl" "$sd/old.jsonl" ||
            stream_push_fail "rotate (active.jsonl to old.jsonl)"
        stream_stop_at rotate
    fi
    stream_io mkdir mkdir -p "$sd" || stream_push_fail "mkdir (the folder of stream $sid)"
    # the class before the meta and the records: a reader never finds text without its lock
    # a plain push to a released stream: the release is of an earlier lane of this name, or of a push that
    # ran since this one read the lane. It does not name these records, so the stream locks
    if [ -z "$STREAM_CLASS" ] && [ -e "$sd/class.json" ]; then
        was="$(head -c 8192 "$sd/class.json" 2>/dev/null | jq -r 'select(.class == "released") | "=" + ((.tags // []) | map(strings) | join(","))' 2>/dev/null)"
    fi
    if [ -n "$STREAM_CLASS$was" ]; then
        stream_class_write "$sd" "${STREAM_CLASS:-protected}" "${STREAM_TAGS:-${was#=}}" || stream_push_fail "class (class.json, the data rules class of the stream)"
        wrote="class.json"
        stream_stop_at class
    fi
    if [ -s "$mf" ]; then
        if [ "${HERDR_GRAPH_STREAM_STOP_AT:-}" = meta-tmp-mid ]; then head -c 10 "$mf" >"$sd/meta.json.$$.tmp"; stream_stop_at meta-tmp-mid; fi
        stream_io meta-tmp cp "$mf" "$sd/meta.json.$$.tmp" || stream_push_fail "meta-tmp (meta.json)"
        stream_stop_at meta-tmp
        stream_io meta-rename mv -f "$sd/meta.json.$$.tmp" "$sd/meta.json" || stream_push_fail "meta-rename (meta.json)"
        wrote="${wrote:+$wrote, }meta.json"
        stream_stop_at meta-rename
    fi
    if [ "$abytes" -gt 0 ]; then
        if [ "${HERDR_GRAPH_STREAM_STOP_AT:-}" = append-mid ]; then head -c $((abytes / 2 + 1)) "$af" >>"$sd/active.jsonl"; stream_stop_at append-mid; fi
        # a failed append may leave a cut line: the next push or the engine's pass ends it
        stream_io append cat "$af" >>"$sd/active.jsonl" || stream_push_fail "append (active.jsonl; the records may be cut)"
        wrote="${wrote:+$wrote, }$n_app records"
        stream_stop_at append
    fi
    if [ -s "$sf" ]; then
        if [ "${HERDR_GRAPH_STREAM_STOP_AT:-}" = state-tmp-mid ]; then head -c 10 "$sf" >"$sd/state.json.$$.tmp"; stream_stop_at state-tmp-mid; fi
        stream_io state-tmp cp "$sf" "$sd/state.json.$$.tmp" || stream_push_fail "state-tmp (state.json)"
        stream_stop_at state-tmp
        stream_io state-rename mv -f "$sd/state.json.$$.tmp" "$sd/state.json" || stream_push_fail "state-rename (state.json)"
        wrote="${wrote:+$wrote, }state.json"
        stream_stop_at state-rename
    fi
    if [ "${HERDR_GRAPH_STREAM_STOP_AT:-}" = counts-tmp-mid ]; then printf '{"x' >"$ld/counts.json.$$.tmp"; stream_stop_at counts-tmp-mid; fi
    stream_counts "$ld" "$sid" "$n_drop" 0 || stream_push_fail "counts (counts.json, the display counters)"
    evn="$(printf '%s' "$STREAM_EVICTED" | awk -F '\t' '{s += $2} END {printf "%d", s}')"
    meas="$(stream_measure "$ld")"
    stream_lane_drop
    printf 'PUSHED %s DROPPED %s EVICTED %s%s stream %s, lane %s of %s bytes\n' "$((n_app + $( [ -s "$sf" ] && echo 1 || echo 0)))" "$n_drop" "$evn" "${reasons:+ ($reasons)}" "$sid" "$meas" "$b"
    [ "$n_drop" -eq 0 ] || exit 3
    exit 0
}

# stream_show_list: monitor.sh streams --monitor M [--json]: one line a stream, from the files. A locked
# stream has its lock in place of its kind and title: they come from its meta, which is text
stream_show_list() { # lane folder, json 0|1, stream_name_lanes
    local ld="$1" s sd recs bytes upd cnt m lk
    cnt="$(head -c 16384 "$ld/counts.json" 2>/dev/null)"
    for s in $(stream_list "$ld"); do
        sd="$ld/s/$s"
        m="$(head -c "$STREAM_LINE_MAX" "$sd/meta.json" 2>/dev/null)"
        recs="$(cat "$sd/old.jsonl" "$sd/active.jsonl" 2>/dev/null | wc -l | tr -d ' ')"
        [ ! -f "$sd/state.json" ] || recs=$((recs + 1))
        bytes="$(stream_measure "$sd")"
        upd="$(stream_newest "$sd")"
        lk="$(stream_lock_of "$sd" "$3")"
        jq -nc --arg id "$s" --arg m "$m" --arg cnt "$cnt" --argjson r "$recs" --argjson b "$bytes" --argjson u "$upd" --argjson lk "$lk" '
            ((try ($m | fromjson) catch {}) // {}) as $m | ((try ($cnt | fromjson) catch {}) // {}) as $c
            | {id: $id, kind: (if $lk.locked then "" else $m.kind // "?" end), title: (if $lk.locked then "" else $m.title // "" end),
               locked: $lk.locked, tags: $lk.tags, records: $r, bytes: $b,
               updated: (if $u > 0 then ($u | todate) else "" end), dropped: ($c[$id].dropped // 0), evicted: ($c[$id].evicted // 0)}'
    done | if [ "$2" -eq 1 ]; then jq -sc '.'; else jq -r '"\(.id) \(if .locked then '"$STREAM_LOCK_WORDS_JQ"' else "\(.kind) \(.title | @json)" end) records \(.records) bytes \(.bytes) updated \(.updated) dropped \(.dropped) evicted \(.evicted)"'; fi
}
