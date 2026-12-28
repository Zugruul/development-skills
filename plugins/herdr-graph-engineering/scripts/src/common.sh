#!/usr/bin/env bash
# src/common.sh -- sourced by the scripts one level up; not run by itself.
# Shared helpers: errors, tool checks, the lane folder, the lock, pattern and role lookup.
# bash 3.2 (macOS), Linux and WSL. Needs jq, yq (mikefarah v4) and git.
# The variables are read by the scripts that source this file.
# shellcheck disable=SC2034

# shellcheck source-path=SCRIPTDIR source=testguard.sh
. "${BASH_SOURCE[0]%/*}/testguard.sh"
# The Herdr adapter (hx): every script that loads this file runs Herdr through it.
# shellcheck source=herdr.sh
. "${BASH_SOURCE[0]%/*}/herdr.sh"
# The storage epoch fence (epoch_guard): every script that writes or acts calls it.
# shellcheck source=epoch.sh
. "${BASH_SOURCE[0]%/*}/epoch.sh"
# The operation time log (ot_begin, ot_end, ot_add): optime.jsonl for the plugin-health monitor.
# shellcheck source=optime.sh
. "${BASH_SOURCE[0]%/*}/optime.sh"
PLUGIN_ROOT="$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)"
INTERVAL="${HERDR_GRAPH_INTERVAL:-2}"
# The settings a lane agent of kind claude starts and resumes with (claude --settings): no idle
# compaction (it drops a brief sent while the agent is idle) and no autocompact override, whatever
# the shell profile, the Herdr server or a settings file passes on. Flag settings win over the user's
# and the project's settings, and a settings env wins over the inherited env; an empty value is no
# override. Only the orchestrator compacts at its share (autocompact.sh). No space: a word split
# (engine.sh) keeps it one argument.
LANE_CLAUDE_SETTINGS='{"idleCompaction":false,"env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":""}}'

die() { # message [exit code]
    printf '%s\n' "$1" >&2
    exit "${2:-1}"
}

usage() { # usage line
    printf 'usage: %s\n' "$1" >&2
    exit 2
}

need_value() { # flag, number of arguments left
    [ "$2" -ge 2 ] || die "$1 needs a value" 2
}

require_tools() { # tool...
    local t
    for t in "$@"; do
        command -v "$t" >/dev/null 2>&1 || die "MISSING TOOL: $t is not on PATH. Install it (jq: https://jqlang.org, yq: https://github.com/mikefarah/yq)." 2
    done
}

# The watcher's message (src/events.sh writes it, hook.sh knows it by this shape): the fixed
# prefix, then "<lane>/<node> <reason code>[ #<id>][ (reminder N)]" items. Nothing else is ever in it.
EVENT_PREFIX='graph: '
EVENT_ITEM_RE='[A-Za-z0-9._-]+/[A-Za-z0-9._-]+ [a-z]+(-[a-z]+)*( #[0-9]+)?( \(reminder [0-9]+\))?'
EVENT_MESSAGE_RE="^${EVENT_PREFIX}(${EVENT_ITEM_RE})(, (${EVENT_ITEM_RE}))*\$"

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# open_guard TARGET: the one guard before anything opens on the user's screen (open_in_browser,
# open-files.sh, step.sh open, popup.sh); the panel has its own (panel/src/source/open-guard.ts).
# 0: it may open. 1: it may not, and OPEN_WHY says why. One call is one action of the user.
# 1. It runs for the user: the state folder is no temporary one (a trial works on a copy there), and
#    the Herdr server answers: for this script's own pane, or at all when it has none (a popup, the
#    engine loop, whose first pane may be closed).
# 2. The limit, over all scripts: the same target not twice in 2 s, at most 3 in 10 s. Each call adds
#    its line to opens.log, then replays the lines up to its own, so it needs no lock. Whole seconds:
#    "2 s" is a difference of 3 or more, so it is never less than 2 s.
# Under the tests it checks nothing, because each opener there is a stub or is refused;
# HERDR_GRAPH_OPEN_GUARD=1 turns it on.
OPEN_WHY=""
open_guard() {
    local dir="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph" log t me key said
    OPEN_WHY=""
    if [ -n "${HERDR_GRAPH_TEST_RUN:-}" ] && [ "${HERDR_GRAPH_OPEN_GUARD:-}" != 1 ]; then return 0; fi
    OPEN_WHY="this script does not run in Herdr"
    ! in_temp "$dir" || return 1
    if [ -n "${HERDR_PANE_ID:-}" ] && [ -z "${HERDR_GRAPH_IN_TICK:-}" ]; then hx pane get "$HERDR_PANE_ID" >/dev/null 2>&1 || return 1
    else hx pane list >/dev/null 2>&1 || return 1; fi
    log="$dir/opens.log" t="${HERDR_GRAPH_CLOCK:-$(date +%s)}" me="$$-$RANDOM$RANDOM"
    key="$(printf '%s' "$1" | cksum | tr ' ' '-')"
    OPEN_WHY="the open limit could not be checked ($log)"
    mkdir -p "$dir" 2>/dev/null && printf '%s %s %s\n' "$t" "$me" "$key" 2>/dev/null >>"$log" || return 1
    said="$(awk -v me="$me" '
        function near(a, b, s) { return a - b <= s && b - a <= s }
        { why = "ok"; n = 0
          for (i in at) if (near($1, at[i], 10)) n++
          if (($3 in last) && near($1, last[$3], 2)) why = "same"; else if (n >= 3) why = "many"
          if (why == "ok") { at[NR] = $1; last[$3] = $1 }
          if ($2 == me) { print why; exit } }' "$log" 2>/dev/null)"
    [ "$(wc -l <"$log")" -le 500 ] || { tail -n 50 "$log" >"$log.$$" && mv -f "$log.$$" "$log"; } 2>/dev/null
    case "$said" in
        ok) OPEN_WHY=""; return 0 ;;
        same) OPEN_WHY="it was opened less than 2 s ago" ;;
        many) OPEN_WHY="3 were opened in the last 10 s; wait and try again" ;;
    esac
    return 1
}

# open_in_browser TARGET [PROGRAM]: open a file or URL in the user's web browser, after open_guard.
# HERDR_GRAPH_BROWSER, when set, is the browser (src/browser.sh). Else PROGRAM, when it is on PATH; else
# HERDR_GRAPH_OPEN_CMD, when set (run in the foreground, the target its one argument). Under the tests
# (HERDR_GRAPH_TEST_RUN) the system opener is never reached: the call is refused, logged for
# run-tests.sh, and returns 3. Else the browser of src/browser.sh browser_command, detached: a local
# file goes as a file URL, so it never opens in the editor of its file type.
# 0 started, 1 no opener, 4 refused by the guard; OPEN_WHY says why nothing opened.
open_in_browser() {
    local -a open_cmd
    local out l
    open_guard "$1" || return 4
    OPEN_WHY="no browser opener"
    if [ -z "${HERDR_GRAPH_BROWSER:-}" ]; then
        if [ -n "${2:-}" ] && command -v "$2" >/dev/null 2>&1; then ("$2" "$1" </dev/null >/dev/null 2>&1 &); return 0; fi
        if [ -n "${HERDR_GRAPH_OPEN_CMD:-}" ]; then $HERDR_GRAPH_OPEN_CMD "$1" </dev/null >/dev/null 2>&1; return 0; fi
        if [ -n "${HERDR_GRAPH_TEST_RUN:-}" ]; then
            printf 'REAL OPENER refused under the tests: %s\n' "$1" >>"${HERDR_GRAPH_REAL_OPENER_LOG:-/dev/null}" 2>/dev/null
            return 3
        fi
    fi
    [ "$(type -t browser_command)" = function ] || . "${BASH_SOURCE[0]%/*}/browser.sh"
    out="$(browser_command "$1" 2>&1)" || { OPEN_WHY="${out##*$'\n'}"; return 1; }
    while IFS= read -r l; do open_cmd+=("$l"); done <<<"$out"
    (nohup ${open_cmd[@]+"${open_cmd[@]}"} </dev/null >/dev/null 2>&1 &)
    return 0
}

# findings_open_count FINDINGS-FILE [LANE-JSON]: the one open-findings count of a monitor lane (the
# panel's find column, status.sh, view.json monitor.findings_open and open_findings, monitor.sh
# findings --count). A finding is open from its last RAISED line until a CLEARED line, a ROUTED ...
# to dismiss line, or the answer or withdrawal of its finding question (kind finding, source ID or
# ID-rN, of the lane JSON) at or after that RAISED line: older monitors ended findings that way
findings_open_count() {
    local def='{}'
    [ -f "$1" ] || { printf '0\n'; return 0; }
    jq -r '(.questions // [])[] | select(.kind == "finding" and .answer != null and (.source // "") != "")
        | "\(.source | sub("-r[0-9]+$"; "")) \(.answered_at // "")"' <<<"${2:-$def}" 2>/dev/null |
    awk 'part == 1 { if ($2 > ended[$1]) ended[$1] = $2; next }
         $1 != "-" { next }
         $3 == "RAISED" || $3 == "CLEARED" { k = $4; sub(/:$/, "", k); last[k] = $3; at[k] = $2; next }
         $3 == "ROUTED" && $7 == "to" && ($8 == "dismiss:" || $8 == "dismiss") { k = $4; sub(/:$/, "", k); last[k] = "CLEARED" }
         END { n = 0; for (k in last) if (last[k] == "RAISED" && !((k in ended) && ended[k] >= at[k])) n++; print n }' part=1 - part=2 "$1"
}

slug() { # text -> lowercase kebab slug, at most 24 characters
    printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sed -e 's/[^a-z0-9][^a-z0-9]*/-/g' -e 's/^-*//' -e 's/-*$//' | cut -c1-24 | LC_ALL=C sed -e 's/-*$//'
}

# agent_name KIND LANE NODE -> the name of a node's agent, at most 32 characters (Herdr's limit), that
# ends with the whole node (unless KIND and NODE alone pass 32): KIND-LANE-NODE when it fits, else the lane part is shortened and a short
# hash of the whole lane name keeps two lanes with the same prefix apart (KIND-LANEPART-HASH-NODE)
agent_name() {
    local full="$1-$2-$3" h room lp
    [ "${#full}" -gt 32 ] || { printf '%s\n' "$full"; return; }
    h="$(printf '%s' "$2" | cksum | awk '{printf "%04x", $1 % 65536}')"
    room=$((32 - ${#1} - ${#3} - 3 - ${#h}))
    lp=""
    [ "$room" -le 0 ] || lp="$(printf '%s' "$2" | cut -c1-"$room" | LC_ALL=C sed -e 's/-*$//')"
    printf '%s\n' "$(printf '%s-%s%s-%s' "$1" "${lp:+$lp-}" "$h" "$3" | cut -c1-32)"
}

# plugin_version: the version of this copy of the plugin (.claude-plugin/plugin.json), empty when unreadable.
# The session file records it (session.sh), so a later release can tell which code last wrote it.
plugin_version() {
    jq -r '.version // ""' "$PLUGIN_ROOT/.claude-plugin/plugin.json" 2>/dev/null
}

# version_gt A B: A is a newer dotted version than B (each part compared as a number; a missing part
# counts as 0). No version sort flag: the sort of an old macOS lacks it.
version_gt() {
    local a="$1." b="$2." p q
    # plain numbers with builtins: a search through the copies compares every one
    case "$1$2" in *[!0-9.]*) ;; *)
        while [ -n "$a$b" ]; do
            p="${a%%.*}" q="${b%%.*}" a="${a#*.}" b="${b#*.}"
            [ "$((10#${p:-0}))" -eq "$((10#${q:-0}))" ] || { [ "$((10#${p:-0}))" -gt "$((10#${q:-0}))" ]; return; }
        done
        return 1 ;;
    esac
    awk -v a="$1" -v b="$2" 'BEGIN {
        na = split(a, x, "."); nb = split(b, y, "."); n = (na > nb) ? na : nb
        for (i = 1; i <= n; i++) { p = x[i] + 0; q = y[i] + 0; if (p > q) exit 0; if (p < q) exit 1 }
        exit 1 }'
}

# copy_time SCRIPTS-DIR: the commit time (seconds) of the git checkout that holds that copy, 0 when
# none. Herdr installs each update as a git checkout, so the later commit is the newer code; a
# folder's mtime is not used: a copy, a touch or a restore changes it.
copy_time() {
    local t=""
    [ -n "$1" ] && t="$(git -C "$1" log -1 --format=%ct 2>/dev/null)"
    case "$t" in '' | *[!0-9]*) t=0 ;; esac
    printf '%s\n' "$t"
}

# copy_newer A-SCRIPTS A-VERSION B-SCRIPTS B-VERSION: copy A is newer than copy B: a higher version,
# else, at an equal version, a later commit time (copy_time). An update that keeps the version (a
# hotfix merged before its bump) must still win, so the loop, the hooks and live-scripts agree.
copy_newer() {
    version_gt "$2" "$4" && return 0
    version_gt "$4" "$2" && return 1
    [ "$(copy_time "$1")" -gt "$(copy_time "$3")" ]
}

# A plain folder (no git) has no repository of its own: its lanes belong to the plain-folder home,
# a git repository the engine makes in the user's state folder, and their lane files, briefs and
# reports live in the state folder itself (lane_dir): ${XDG_STATE_HOME:-~/.local/state}/herdr-graph.
state_root() { printf '%s/herdr-graph\n' "${XDG_STATE_HOME:-$HOME/.local/state}"; }
home_repo() { printf '%s/home\n' "$(state_root)"; }
# The home, made once: git init and one empty commit, so worktrees can branch from it. The commit
# ignores the user's global signing and hooks (the engine cannot answer a pinentry or a hook), and a
# home with .git but no commit (a run that failed halfway) is finished on the next call.
ensure_home_repo() {
    local h
    h="$(home_repo)"
    if ! { [ -d "$h/.git" ] && git --git-dir="$h/.git" rev-parse -q --verify HEAD >/dev/null 2>&1; }; then
        if ! { mkdir -p "$h" 2>/dev/null && { [ -d "$h/.git" ] || git init -q -b main "$h"; } &&
            git -C "$h" -c commit.gpgsign=false -c core.hooksPath=/dev/null -c user.name=herdr-graph -c user.email=herdr-graph@localhost \
                commit -q --allow-empty --no-verify -m "plain-folder lanes"; }; then
            die "could not make the plain-folder home $h"
        fi
    fi
    printf '%s\n' "$h"
}
# The repository a --repo folder names: the folder, or the home when it is a plain folder (no git).
repo_or_home() { # dir
    if [ -d "$1" ] && ! git -C "$1" rev-parse --git-dir >/dev/null 2>&1; then home_repo; else printf '%s\n' "$1"; fi
}

# The folder that holds a repository's lane files: <git common dir>/herdr-graph.
# Shared by every worktree of the repository, never committed.
# The plain-folder home's lane files are in the state folder (state_root).
lane_dir() { # repo dir
    local common
    common="$(git_common_dir "$1")" || die "$1 is not in a git repository"
    if [ "$common" -ef "$(home_repo)/.git" ]; then state_root; else printf '%s/herdr-graph\n' "$common"; fi
}

# A folder's git common dir, and repo_entry's answer, kept per process once memo_repo DIR asked for
# them (in the caller's own shell: a command substitution keeps nothing). A tick asks for them many
# times per lane; git answers the same while the common dir is there, so a kept answer is used only
# while that folder exists.
GIT_COMMON_MEMO="" REPO_ENTRY_MEMO=""
git_common_dir() { # dir
    local m
    case "$GIT_COMMON_MEMO" in *$'\n'"$1"$'\t'*)
        m="${GIT_COMMON_MEMO#*$'\n'"$1"$'\t'}"; m="${m%%$'\n'*}"
        [ ! -d "$m" ] || { printf '%s\n' "$m"; return 0; } ;;
    esac
    git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null
}
memo_repo() { # dir: keep its git common dir and its repo_entry in this shell
    local c e
    case "$GIT_COMMON_MEMO" in *$'\n'"$1"$'\t'*) return 0 ;; esac
    c="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
    GIT_COMMON_MEMO="$GIT_COMMON_MEMO"$'\n'"$1"$'\t'"$c"$'\n'
    e="$(repo_entry "$1")" || return 0
    REPO_ENTRY_MEMO="$REPO_ENTRY_MEMO"$'\n'"$1"$'\t'"$e"$'\n'
}

lane_file() { # repo dir, lane
    printf '%s/%s.yaml\n' "$(lane_dir "$1")" "$2"
}

# The lock folders' owner rules (pid, identity, the stale rule): src/lockid.sh
# shellcheck source-path=SCRIPTDIR source=lockid.sh
. "${BASH_SOURCE[0]%/*}/lockid.sh"

lock() { # repo dir
    lock_in "$(lane_dir "$1")"
}

lock_in() { # folder: take the lock folder inside it
    # each holder gets 100 x 0.1 s; the whole wait, across holder changes, HERDR_GRAPH_LOCK_WAIT s (30)
    local dir="$1" tries=0 total=0 limit="${HERDR_GRAPH_LOCK_WAIT:-30}" start="$SECONDS" pid seen="" hint=""
    case "$limit" in "" | *[!0-9]*) limit=30 ;; esac
    mkdir -p "$dir"
    LOCK_DIR="$dir/.lock"
    while ! lock_mkdir "$LOCK_DIR"; do
        pid="$(cat "$LOCK_DIR/pid" 2>/dev/null)"
        lock_reap "$LOCK_DIR" && continue
        if [ -n "$pid" ] && [ "$pid" != "$seen" ]; then seen="$pid" tries=0; fi
        tries=$((tries + 1)) total=$((total + 1))
        if [ "$tries" -ge 100 ] || [ "$total" -ge $((limit * 10)) ] || [ $((SECONDS - start)) -ge "$limit" ]; then
            [ ! -d "$LOCK_DIR.reap" ] || hint="; if no script is running, remove the folder $LOCK_DIR.reap"
            # not ours: clear LOCK_DIR first, so an EXIT trap's unlock never removes the holder's lock
            hint="LOCKED: $LOCK_DIR is held by process ${pid:-?} (waited $((SECONDS - start)) s, $total tries)$hint"
            LOCK_DIR=""
            die "$hint"
        fi
        sleep 0.1
    done
    lock_pid_write "$LOCK_DIR"
    lock_trace acquired
    trap 'unlock; exit_hook' EXIT
}

# What a script runs when it exits after it took a lock (lane.sh: a tick request). A no-op here.
exit_hook() { :; }

unlock() {
    local owner=""
    if [ -n "$LOCK_DIR" ] && [ -n "${HERDR_GRAPH_LOCK_TRACE:-}" ]; then
        # the pid the folder names now: another one means this release removes a lock not ours
        { read -r owner <"$LOCK_DIR/pid"; } 2>/dev/null
        lock_trace releasing "owner=${owner:-none}"
    fi
    [ -n "$LOCK_DIR" ] && rm -rf "$LOCK_DIR"
    LOCK_DIR=""
}

# lock_all DIR...: the lock of each lane folder, taken in bytewise order of the paths, for one change
# that spans repositories (lane.sh clear-closed). Each wait ends after HERDR_GRAPH_CLEAR_LOCK_WAIT
# seconds (10): then every lock taken is given back in reverse order, LOCK_BUSY names the folder, and
# it returns 1. A holder of one lock waits on no other, so two lock_all runs never deadlock. It keeps
# its own list (LOCKS_HELD), never the one LOCK_DIR of lock; unlock_all gives them all back.
LOCKS_HELD="" LOCK_BUSY=""
lock_all() {
    local wait="${HERDR_GRAPH_CLEAR_LOCK_WAIT:-10}" d l end
    case "$wait" in '' | *[!0-9]*) wait=10 ;; esac
    LOCK_BUSY=""
    while IFS= read -r d; do
        [ -n "$d" ] || continue
        mkdir -p "$d"
        l="$d/.lock" end=$(($(date +%s) + wait))
        while ! lock_mkdir "$l"; do
            lock_reap "$l" && continue
            if [ "$(date +%s)" -ge "$end" ]; then
                LOCK_BUSY="$d"
                unlock_all
                return 1
            fi
            sleep 0.1
        done
        lock_pid_write "$l"
        LOCKS_HELD="$l"$'\n'"$LOCKS_HELD"
    done < <(printf '%s\n' "$@" | LC_ALL=C sort -u)
    return 0
}
unlock_all() { # newest first: the reverse of the order lock_all took them in
    local l
    while IFS= read -r l; do
        [ -n "$l" ] && rm -rf "$l"
    done <<<"$LOCKS_HELD"
    LOCKS_HELD=""
}

# snapshot_hash: the CLOSED snapshot identity of the lines "<root>\t<lane>\t<close_id>" on stdin
# (references/closing.md, "Closed lanes request"): the lines sorted bytewise, then the SHA-256 of
# them, each with its newline, as lower-case hex. The empty set has the hash of the empty string.
# The panel builds the same hash (panel/src/model/closed-message.ts); tests/fixtures/closed-snapshot
# holds lines and their hash for both.
snapshot_hash() {
    local h
    if command -v sha256sum >/dev/null 2>&1; then h="$(LC_ALL=C sort | sha256sum)"
    else h="$(LC_ALL=C sort | shasum -a 256)"; fi
    printf '%s\n' "${h%% *}"
}

# Write JSON on stdin to a YAML file atomically: temporary file, then rename.
write_yaml() { # path
    local tmp
    tmp="$(mktemp "$1.XXXXXX")" || die "could not create a temporary file next to $1"
    if yq -p=json -o=yaml -P '.' >"$tmp"; then
        mv "$tmp" "$1"
    else
        rm -f "$tmp"
        die "could not write $1"
    fi
}

# write_session PATH JSON: a session file (sessions/<s>.yaml, write_yaml) and then its JSON mirror
# <s>.json beside it with the same data, through a temporary file and a rename: a front end with no
# YAML parser (a Herdr app mod) reads the mirror. Every writer of a session file calls it, under the
# lock of the session folder (session.sh, decide.sh). A mirror that cannot be written is left as it
# was; the YAML stays the source.
write_session() { # path, json
    printf '%s' "$2" | write_yaml "$1"
    write_mirror "$1" "$2"
}

# decisions_archive SESSION-YAML-PATH: the archive of that session's older seen decisions
# (decide.sh moves them there), <s>.decisions-archive.jsonl beside it, one JSON line each
decisions_archive() { printf '%s\n' "${1%.yaml}.decisions-archive.jsonl"; }

# write_mirror PATH JSON: only the mirror of write_session, for the YAML file PATH
write_mirror() { # path, json
    local m="${1%.yaml}.json" t
    t="$(mktemp "$m.XXXXXX")" || return 0
    if printf '%s\n' "$2" >"$t" && mv -f "$t" "$m"; then return 0; fi
    rm -f "$t"
}

# read_json YAML-PATH: the file as JSON on stdout (yq -o=json '.'), from a cache when the file's text
# is the text the cache holds. A tick reads the same lane and session files many times; yq is the
# costly process, and a cache hit starts none (the text is read with the read builtin). Up to 64
# KiB the text decides, never a time stamp: a write in the same second, or of the same size, is a miss. The cache
# is one file per folder and file name, "<text> NL RS <key> NL <json>" (the whole text is compared, so
# a text with that separator in it is no problem), under HERDR_GRAPH_JSON_CACHE, else
# ${TMPDIR:-/tmp}/herdr-graph-json-<uid>. The folder is used only when it is private: this user
# owns it, it is no symbolic link and its mode is 700 (json_cache_private). Else every read goes to
# yq and nothing is written. An entry is written with mode 600 (umask 077), only after yq succeeded
# and the file still held the same text, through a new file (noclobber) and a rename.
# The key (json_cache_key) is a random text in the folder's file .key, mode 600, made once: only
# this user can read it, so only this user's processes can write an entry that holds it. An entry
# without the key, or a file this user does not own, is a miss: a folder whose mode changes after
# its check, or that is removed and made again, gives no forged entry (the key is in the memory of
# the process, and an entry written by anyone else does not hold it). A file
# larger than 64 KiB (a session file of many decisions) is kept by its stat instead: size, inode,
# change and modification times (json_stat), as "<key> <stat> NL <json>" in <entry>.big, written only
# when the stat did not change while yq read it. Its text is never compared: bash's string work on it
# costs more than yq does. An unchanged one is parsed once.
# A file that cannot be read, or that yq refuses, is yq's answer as before (its message, its exit).
JSON_CACHE_RS=$'\n\036'
JSON_CACHE_KEY="" JSON_CACHE_KEY_DIR=""
# json_cache_private FOLDER: 0 when the folder is private to this user; a missing one is made with
# mode 700. The mode costs one ls, so a checked folder is kept in HERDR_GRAPH_JSON_CACHE_OK, which
# common.sh sets once when it is sourced (exported: the scripts a tick starts check no more). The
# check keeps other users from reading the entries; the key, not this check, keeps their entries out.
# Owner and link are checked on every call (builtins).
json_cache_private() { # folder
    local m
    [ ! -L "$1" ] || return 1
    if [ ! -d "$1" ]; then
        mkdir -m 700 "$1" 2>/dev/null || return 1
        [ ! -L "$1" ] && [ -O "$1" ] || return 1
        HERDR_GRAPH_JSON_CACHE_OK="$1"
        return 0
    fi
    [ -O "$1" ] || return 1
    [ "${HERDR_GRAPH_JSON_CACHE_OK:-}" != "$1" ] || return 0
    m="$(ls -ld "$1" 2>/dev/null)" || return 1
    case "${m%% *}" in
        drwx------ | drwx------. | drwx------@) HERDR_GRAPH_JSON_CACHE_OK="$1"; return 0 ;;
    esac
    return 1
}
# json_cache_key FOLDER: sets JSON_CACHE_KEY to the folder's key (32 hex digits), made once with
# noclobber (a file that is there already, also a symbolic link, is never written through). The key
# is read only from a regular file this user owns, checked on the open file (/dev/fd/0), so a file
# swapped in after a check is not read. 1, with no key, when there is none to trust.
json_cache_key() { # folder
    local f="$1/.key" key="" new
    JSON_CACHE_KEY="" JSON_CACHE_KEY_DIR="$1"
    if [ ! -e "$f" ] && [ ! -L "$f" ]; then
        new="$(od -An -tx1 -N16 /dev/urandom 2>/dev/null)" && new="${new//[!0123456789abcdef]/}"
        [ "${#new}" -ne 32 ] || (umask 077 && set -C && printf '%s' "$new" >"$f") 2>/dev/null
    fi
    [ -f "$f" ] && [ ! -L "$f" ] || return 1
    { [ -f /dev/fd/0 ] && [ -O /dev/fd/0 ] && IFS= read -r key; } <"$f" 2>/dev/null
    case "$key" in *[!0123456789abcdef]*) return 1 ;; esac
    [ "${#key}" -eq 32 ] || return 1
    JSON_CACHE_KEY="$key"
}
# json_stat FILE: its size, inode, change and modification times (sub-second where the file system
# has them), one line from one stat: the key of a file past 64 KiB in read_json. GNU stat, else BSD
# stat (macOS), chosen by the shell's OSTYPE (no process)
json_stat() {
    case "${OSTYPE:-}" in
        darwin* | *bsd* | dragonfly*) stat -f '%z %i %Fc %Fm' "$1" 2>/dev/null ;;
        *) stat -c '%s %i %z %y' "$1" 2>/dev/null ;;
    esac
}
read_json() { # yaml path -> JSON on stdout
    local c k rs text="" again="" entry="" out rc big=0 sk="" hd="" line LC_ALL=C
    c="${HERDR_GRAPH_JSON_CACHE:-${TMPDIR:-/tmp}/herdr-graph-json-${UID:-0}}"
    k="${1%/*}"; [ "$k" != "$1" ] || k=.
    k="${k##*/}_${1##*/}"; k="${k//[^A-Za-z0-9._-]/_}"
    if [ -f "$1" ] && [ -r "$1" ] && json_cache_private "$c" &&
        { [ "$JSON_CACHE_KEY_DIR" = "$c" ] || json_cache_key "$c"; } && [ -n "$JSON_CACHE_KEY" ]; then
        rs="$JSON_CACHE_RS$JSON_CACHE_KEY"$'\n'
        # read stops at a NUL byte with status 0: such a file is never cached by its text (it would be
        # cut). It stops after 64 KiB + 1 byte with status 0 too: a text past 64 KiB is kept by its
        # stat (json_stat) in <entry>.big, "<key> <stat> NL <json>": bash's string work on its text
        # costs more than yq
        if IFS= read -r -d '' -n 65537 text <"$1"; then
            [ "${#text}" -le 65536 ] || big=1
            text=""
        fi
        if [ "$big" -eq 1 ]; then
            sk="$(json_stat "$1")" || sk=""
            hd="$JSON_CACHE_KEY $sk"
            if [ -n "$sk" ] && [ -f "$c/$k.big" ] && [ ! -L "$c/$k.big" ] && [ -O "$c/$k.big" ] &&
                { IFS= read -r line && [ "$line" = "$hd" ] && cat; } <"$c/$k.big" 2>/dev/null; then
                return 0
            fi
        fi
        # substrings only: a pattern removal (%% or #*) is quadratic on a large lane file
        if [ -n "$text" ] && [ -f "$c/$k" ] && [ ! -L "$c/$k" ] && [ -O "$c/$k" ]; then
            IFS= read -r -d '' entry <"$c/$k"
            if [ "${entry:0:${#text}}" = "$text" ] && [ "${entry:${#text}:${#rs}}" = "$rs" ]; then
                printf '%s\n' "${entry:$((${#text} + ${#rs}))}"
                return 0
            fi
        fi
    fi
    out="$(yq -o=json '.' "$1")"; rc=$?
    [ "$rc" -eq 0 ] || { [ -z "$out" ] || printf '%s\n' "$out"; return "$rc"; }
    printf '%s\n' "$out"
    if [ -n "$sk" ]; then
        # kept only when the file did not change while yq read it
        [ "$(json_stat "$1")" = "$sk" ] || return 0
        { (umask 077 && set -C && printf '%s\n%s\n' "$hd" "$out" >"$c/$k.big.$$") && mv -f "$c/$k.big.$$" "$c/$k.big"; } 2>/dev/null || rm -f "$c/$k.big.$$" 2>/dev/null
        return 0
    fi
    [ -n "$text" ] || return 0
    ! IFS= read -r -d '' again <"$1" 2>/dev/null || return 0
    [ "$again" = "$text" ] || return 0
    { (umask 077 && set -C && printf '%s%s%s' "$text" "$rs" "$out" >"$c/$k.$$") && mv -f "$c/$k.$$" "$c/$k"; } 2>/dev/null || rm -f "$c/$k.$$" 2>/dev/null
    return 0
}
# Check the cache folder once per process tree (see json_cache_private), before any $(read_json),
# and read its key into this process (a $(read_json) subshell would read it each time).
json_cache_dir_="${HERDR_GRAPH_JSON_CACHE:-${TMPDIR:-/tmp}/herdr-graph-json-${UID:-0}}"
! json_cache_private "$json_cache_dir_" || { export HERDR_GRAPH_JSON_CACHE_OK; json_cache_key "$json_cache_dir_" || :; }
unset json_cache_dir_

# Path pieces and JSON strings without a process (a tick does these for many files).
path_base() { # path [suffix] -> its last part, without the suffix (basename)
    local b="${1%/}"
    b="${b##*/}"
    [ -z "${2:-}" ] || [ "$b" = "$2" ] || b="${b%"$2"}"
    printf '%s\n' "$b"
}
# cksum_dot: cksum of stdin, its fields joined by dots ("cksum | tr ' ' ."), without the tr
cksum_dot() {
    local s
    s="$(cksum)"
    printf '%s\n' "${s// /.}"
}
path_dir_name() { # path -> the last part of its folder (basename of dirname)
    local p="${1%/}"
    case "$p" in */*) p="${p%/*}" ;; *) p=. ;; esac
    path_base "${p:-/}"
}
json_text() { # text -> a JSON string; jq for a text with a control character in it
    local t="$1"
    case "$t" in *[[:cntrl:]]*) jq -cn --arg t "$t" '$t'; return 0 ;; esac
    t="${t//\\/\\\\}"; t="${t//\"/\\\"}"
    printf '"%s"\n' "$t"
}

# A lane's shown type, from its lane file: only a pattern the plugin ships shows its bare
# name; any other graph is "custom" or "custom: <name>". The stored .pattern stays for rules.
# shellcheck disable=SC2034,SC2016  # used by the scripts that source this file; jq text
LANE_TYPE_JQ='def lane_type: if (.pattern_from // "plugin") == "plugin" then .pattern
    elif (.pattern // "") | . == "" or . == "custom" then "custom" else "custom: \(.pattern)" end;
    # the reason of the type and the words of the user that name it (lane.sh new --why, --words); "" in an older lane file
    def type_why: .type_why | if type == "string" then . else "" end;
    def type_words: .type_words | if type == "string" then . else "" end;
    # the type as every text shows it: solo: a change in one area (words: "the words of the user")
    def type_text: lane_type + (if type_why != "" then ": \(type_why)" else "" end)
        + (if type_words != "" then " (words: \"\(type_words)\")" else "" end);'

# Find a pattern or role: the repository's .herdr-graph/, then the user's
# ~/.config/herdr-graph/, then this plugin. First found wins.
#   resolve patterns|roles NAME REPO -> prints "<path>\t<repo|user|plugin>"
resolve() {
    local kind="$1" name="$2" repo="${3:-}" ext="yaml" p
    [ "$kind" = roles ] && ext="md"
    case "$name" in '' | *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) return 1 ;; esac
    for p in "${repo:+$repo/.herdr-graph/$kind/$name.$ext}|repo" \
        "${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph/$kind/$name.$ext|user" \
        "$PLUGIN_ROOT/$kind/$name.$ext|plugin"; do
        [ -f "${p%|*}" ] && { printf '%s\t%s\n' "${p%|*}" "${p##*|}"; return 0; }
    done
    return 1
}

# The folder of the orchestrator's session files, per user (they span repositories):
# ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/sessions. Never inside a repository.
session_dir() {
    printf '%s/herdr-graph/sessions\n' "${XDG_STATE_HOME:-$HOME/.local/state}"
}

# The event log of every session, one JSON line per change of an event (src/events.sh writes it,
# events.sh reads it): ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/events.jsonl. The older
# lines are in events.jsonl.1.
event_log_file() {
    printf '%s/herdr-graph/events.jsonl\n' "${XDG_STATE_HOME:-$HOME/.local/state}"
}
# The registered event hooks, one <name>.json each (events.sh hook), and the log of their failures.
event_hooks_dir() {
    printf '%s/herdr-graph/hooks\n' "${XDG_STATE_HOME:-$HOME/.local/state}"
}
# The one filter of an event line, for events.sh watch and log and for the hooks: $f holds
# session, repo, lane, node, reason, kind, each "" (any) or a comma list (any of them); node "-"
# is a lane's own event.
# shellcheck disable=SC2016
EVENT_MATCH_JQ='
    def any_of($list; $v): ($list // "") == "" or ($list | split(",") | index($v) != null);
    def event_match($f): any_of($f.session; .session) and any_of($f.repo; .repo) and any_of($f.lane; .lane)
        and any_of($f.node; if (.node // "") == "" then "-" else .node end)
        and any_of($f.reason; .reason) and any_of($f.kind; .kind);'

# The registry of repositories lane.sh made or restored a lane in, one primary checkout per
# line, per user: ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/repos. Never inside a repository.
repo_registry() {
    printf '%s/herdr-graph/repos\n' "${XDG_STATE_HOME:-$HOME/.local/state}"
}

# A folder's repository, as "<git common dir><TAB><primary checkout>". The primary checkout
# outlives the repository's linked worktrees. Fails when the folder is in no repository.
repo_entry() { # dir
    local out common top="" root m
    [ -d "$1" ] || return 1
    case "$REPO_ENTRY_MEMO" in *$'\n'"$1"$'\t'*)
        m="${REPO_ENTRY_MEMO#*$'\n'"$1"$'\t'}"; m="${m%%$'\n'*}"
        [ ! -d "${m%%$'\t'*}" ] || { printf '%s\n' "$m"; return 0; } ;;
    esac
    # inside a .git folder --show-toplevel fails, after the common dir was printed
    out="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir --show-toplevel 2>/dev/null)"
    common="${out%%$'\n'*}"
    [ "$common" = "$out" ] || top="${out#*$'\n'}"
    case "$common" in
        /*/.git) root="${common%/.git}" ;;
        /*) root="${top:-$common}" ;;
        *) return 1 ;;
    esac
    printf '%s\t%s\n' "$common" "$root"
}

# A path in the temp folder (${TMPDIR:-/tmp}), where mktemp puts test fixtures; as written or
# resolved (git names a macOS /var/folders repository by its /private/var/folders path).
in_temp() { # path
    local t="${TMPDIR:-/tmp}" r
    t="${t%/}" r="$(cd "$t" 2>/dev/null && pwd -P)"
    case "$1" in "$t"/*) return 0 ;; esac
    [ -n "$r" ] && case "$1" in "$r"/*) return 0 ;; esac
    return 1
}

# trial_repos: the repositories on stdin (one per line) that this process may act on. A test run or a trial
# (HERDR_GRAPH_TEST_RUN, HERDR_STUB_DIR: a stub Herdr, or none) sees none of the user's agents, tabs and
# workspaces, so a tick of it on a real repository takes each of them as gone and closes lanes: it
# keeps only a repository in the temp folder or in the trial's folder, and names each other one. The
# current folder is a source of lane_repos, so a trial started in a checkout reached that repository
trial_repos() {
    local r
    [ -n "${HERDR_GRAPH_TEST_RUN:-}${HERDR_STUB_DIR:-}" ] || { cat; return 0; }
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        case "$r/" in "${HERDR_GRAPH_TEST_RUN:-/dev/null}"/* | "${HERDR_STUB_DIR:-/dev/null}"/*) printf '%s\n' "$r"; continue ;; esac
        if in_temp "$r"; then printf '%s\n' "$r"
        else printf 'TRIAL: not touched, a test run acts only on a repository in the temp folder: %s\n' "$r" >&2; fi
    done
}

# Add a repository to the registry, once. A registry that cannot be written never fails the
# caller: the lane is already recorded. A test fixture never reaches the user's registry: a
# repository in the temp folder goes only into a registry in the temp folder, and a test run
# (HERDR_GRAPH_TEST_RUN, set by run-tests.sh) writes only a registry in the temp folder.
register_repo() { # repo dir
    local entry root file
    entry="$(repo_entry "$1")" || return 0
    root="${entry#*$'\t'}" file="$(repo_registry)"
    if ! in_temp "$file"; then
        if in_temp "$root"; then
            printf 'NOT REGISTERED: %s is in the temp folder and %s is not; a test fixture never goes into the user'"'"'s registry\n' "$root" "$file" >&2
            return 0
        fi
        if [ -n "${HERDR_GRAPH_TEST_RUN:-}" ]; then
            printf 'NOT REGISTERED: a test run (HERDR_GRAPH_TEST_RUN) writes no registry outside the temp folder: %s\n' "$file" >&2
            return 0
        fi
    fi
    (
        mkdir -p "$(dirname "$file")" 2>/dev/null || exit 1
        lock_in "$(dirname "$file")"
        grep -qxF -- "$root" "$file" 2>/dev/null || printf '%s\n' "$root" >>"$file"
    ) || printf 'NOT REGISTERED: could not write %s; %s shows in the panel only while a Herdr pane is open in it\n' "$file" "$root" >&2
    return 0
}

# Every repository that may hold lanes, one primary checkout per line, each once. Every script
# that sweeps all lanes uses this. Sources, in this order:
#   1. the repository root Herdr records for a worktree workspace;
#   2. the folder of every pane: a plain workspace ("herdr workspace create --cwd") has no
#      .worktree, and its workspace record has no folder of its own;
#   3. the registry: a repository stays known after its workspaces close (a temp-folder line
#      in a registry outside the temp folder is a leaked test fixture, and is skipped);
#   4. the current folder.
# In a test run or a trial only the ones trial_repos keeps.
# A path that is gone or is no repository is skipped; the registry keeps it, since a drive may
# only be away for a while.
# Each folder's answer from git (its repository, or none) is kept across processes in the map
# <registry>.map (a tick, status.sh and drift.sh each list the repositories, many times a minute):
# a folder asked within HERDR_GRAPH_REPO_MAP_MAX seconds (300) of the map's start asks git nothing,
# a new folder asks git once. A kept repository whose git common dir is gone is asked again.
lane_repos() {
    local dirs dir entry common seen="" reg mf map="" t=0 now max new=0 keep="" line root
    dirs="$(
        if herdr_bin; then
            hx workspace list 2>/dev/null | jq -r '.result.workspaces[]?.worktree.repo_root // empty' 2>/dev/null
            hx pane list 2>/dev/null | jq -r '.result.panes[]? | .cwd, .foreground_cwd | strings' 2>/dev/null
        fi
        # a temp-folder line in a registry outside the temp folder is a leaked test fixture
        reg="$(repo_registry)"
        if in_temp "$reg"; then cat "$reg" 2>/dev/null
        else while IFS= read -r dir; do in_temp "$dir" || printf '%s\n' "$dir"; done <"$reg" 2>/dev/null; fi
        pwd
    )"
    mf="$(repo_registry).map" max="${HERDR_GRAPH_REPO_MAP_MAX:-300}" now="$(date +%s)"
    case "$max" in '' | *[!0-9]*) max=300 ;; esac
    if [ -s "$mf" ]; then
        { IFS= read -r t; map="$(cat)"; } <"$mf" 2>/dev/null
        case "$t" in '' | *[!0-9]*) t=0 ;; esac
        [ $((now - t)) -lt "$max" ] || { t=0 map=""; }
    fi
    map=$'\n'"$map"$'\n'
    # each folder once before asking git: many panes share one
    while IFS= read -r dir; do
        [ -d "$dir" ] || continue
        line=""
        case "$map" in *$'\n'"$dir"$'\t'*) line="${map#*$'\n'"$dir"$'\t'}"; line="${line%%$'\n'*}" ;; esac
        # "-" for a folder in no repository; a kept common dir that is gone is asked again
        case "$line" in "" | /*) [ -z "$line" ] || [ -d "${line%%$'\t'*}" ] || line="" ;; esac
        if [ -z "$line" ]; then
            new=1
            if entry="$(repo_entry "$dir")"; then line="$entry"; else line="-"$'\t'"-"; fi
        fi
        keep="$keep$dir"$'\t'"$line"$'\n'
        common="${line%%$'\t'*}" root="${line#*$'\t'}"
        [ "$common" != - ] || continue
        case "$seen" in *"|$common|"*) continue ;; esac
        seen="$seen|$common|"
        trial_repos <<<"$root"
    done < <(printf '%s\n' "$dirs" | awk 'NF && !seen[$0]++')
    # the map holds the folders read now; it keeps its start, so each answer is asked again in time.
    # A test run (HERDR_GRAPH_TEST_RUN) writes no map outside the temp folder
    [ "$new" -eq 1 ] || return 0
    in_temp "$mf" || [ -z "${HERDR_GRAPH_TEST_RUN:-}" ] || return 0
    [ "$t" -gt 0 ] || t="$now"
    # a cache: it never makes the state folder
    [ -d "${mf%/*}" ] && printf '%s\n%s' "$t" "$keep" >"$mf.$$" 2>/dev/null && mv -f "$mf.$$" "$mf" 2>/dev/null
    rm -f "$mf.$$" 2>/dev/null
    return 0
}

# Text that looks like a credential is never written to a session or lane file.
# The committed repository settings file (<checkout>/.herdr-graph/settings.yaml) may hold only keys
# that start no action on the user's behalf. Every other key is ignored, and said.
REPO_SETTING_KEYS="ignore-ci gate gate-policy browser-forbid monitor_allow plan-format pr-abbrev build_output"
repo_setting() { # name repo -> the value from the committed file, or nothing
    local top f k
    top="$(git -C "$2" rev-parse --show-toplevel 2>/dev/null)" || return 0
    f="$top/.herdr-graph/settings.yaml"
    [ -f "$f" ] || return 0
    for k in $(yq -r 'keys | .[]' "$f" 2>/dev/null); do
        case " $REPO_SETTING_KEYS " in *" $k "*) ;; *) printf 'ignored repository setting %s: set it with session.sh setting\n' "$k" >&2 ;; esac
    done
    case " $REPO_SETTING_KEYS " in *" $1 "*) ;; *) return 0 ;; esac
    K="$1" yq -r '.[strenv(K)] // "" | tostring' "$f" 2>/dev/null | sed 's/^true$/on/; s/^false$/off/'
}
repo_setting_list() { # name repo -> the list from the committed file, one item per line (one string: one item)
    local top f
    case " $REPO_SETTING_KEYS " in *" $1 "*) ;; *) return 0 ;; esac
    top="$(git -C "$2" rev-parse --show-toplevel 2>/dev/null)" || return 0
    f="$top/.herdr-graph/settings.yaml"
    [ -f "$f" ] || return 0
    K="$1" yq -r '.[strenv(K)] // [] | select(tag == "!!seq") // [.] | .[]' "$f" 2>/dev/null
}

# pr-abbrev: the short name of a repository before a pull request number in the PRs column of the epics
# screen ("ds#12"; panel model/pr-abbrev.ts). session.sh setting pr-abbrev ABBR --repo DIR writes
# <lane folder>/pr-abbrev; the committed settings.yaml key pr-abbrev comes after it. None: the panel makes one.
prabbrev_valid() { [[ "$1" =~ ^[A-Za-z0-9]{1,8}$ ]]; }
prabbrev_state() { # repo root -> "<abbr>\t<from>": from is repository or repository file; nothing when unset
    local d v=""
    d="$(lane_dir "$1" 2>/dev/null)" && { read -r v <"$d/pr-abbrev"; } 2>/dev/null && prabbrev_valid "$v" &&
        { printf '%s\trepository\n' "$v"; return 0; }
    v="$(repo_setting pr-abbrev "$1" 2>/dev/null)"
    ! prabbrev_valid "$v" || printf '%s\trepository file\n' "$v"
}
# The repository's name as its pull request URLs have it: from the origin remote, else its folder name.
prabbrev_name() { # repo root
    local u
    u="$(git -C "$1" remote get-url origin 2>/dev/null)" || u=""
    u="${u%.git}"; u="${u%/}"
    if [ -n "$u" ]; then printf '%s\n' "${u##*[/:]}"; else printf '%s\n' "${1##*/}"; fi
}

# The browser check never opens a production site: browser-forbid, a repository setting, is a
# list of host globs ("*.example.com", "app.example.org"), or one string of them separated by
# spaces or commas. A restriction only: it starts nothing.
url_host() { # url -> its host, lowercase, without user, port or path
    printf '%s' "$1" | sed -E 's#^[A-Za-z][A-Za-z0-9+.-]*://##; s#[/?\#].*$##; s#^.*@##; s#:[0-9]*$##' | tr '[:upper:]' '[:lower:]'
}
url_forbidden() { # url repo -> 0 (and the glob that matched on stdout) when its host is forbidden
    local host g
    host="$(url_host "$1")"
    [ -n "$host" ] || return 1
    while IFS= read -r g; do
        [ -n "$g" ] || continue
        g="$(printf '%s' "$g" | tr '[:upper:]' '[:lower:]')"
        # shellcheck disable=SC2254  # the glob is meant
        case "$host" in $g) printf 'host %s matches browser-forbid %s' "$host" "$g"; return 0 ;; esac
    done < <(repo_setting browser-forbid "$2" 2>/dev/null | sed -E 's/^[[:space:]]*-[[:space:]]+//' | tr ', ' '\n' | tr -d '"'"'")
    return 1
}

looks_secret() { # text -> 0 when it looks like a token, key or password
    printf '%s' "$1" | grep -qiE 'gh[pousr]_[A-Za-z0-9]{16,}|github_pat_|(^|[^a-z])sk-[A-Za-z0-9_-]{16,}|xox[abprs]-|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY|bearer [A-Za-z0-9._~+/=-]{16,}|(password|passwd|secret|token|api[_-]?key)[[:space:]]*[=:][[:space:]]*[^[:space:]]+'
}

# What still keeps a lane from done, one text each: every unmet extra done criterion and every
# open question of the user's (the cleanup and merged-early questions are not conditions).
# shellcheck disable=SC2016,SC2034
HELD_JQ='
    def unmet_extra: [(.done_extra // [])[] | select(.met != true and .superseded == null) | "unmet extra done: \(.text)"];
    def open_conditions: unmet_extra + [(.questions // [])[] | select(.answer == null and .kind != "cleanup" and .kind != "merged-early" and .kind != "close" and .kind != "advice"
        and (.kind != null or (.text | startswith("Cleanup ") | not))) | "open question \(.id): \(.text)"];'

# view_read: the view.json of each repository on stdin (one primary checkout per line), as one
# JSON array; engine.sh tick writes the files (src/view.sh). A folder without one adds nothing.
view_read() {
    local r d seen=""
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        case "$seen" in *"|$d|"*) continue ;; esac
        seen="$seen|$d|"
        cat "$d/view.json" 2>/dev/null || true
    done | jq -cs 'map(arrays) | add // []' 2>/dev/null
}

# view_read_open: view_read without the closed lanes, for the event pass (status.sh --open): it reads the
# small index of the per-lane view files (view.d/index.json, src/view.sh view_d_write) and then only the
# files of the open lanes, so its cost does not grow with the closed ones. A lane that closed since the
# index was written is left out by its own entry. A folder without the index, or with the per-lane files
# turned off (HERDR_GRAPH_VIEW_D=0), gives its view.json, filtered.
view_read_open() {
    local r d f seen="" names open_files
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        case "$seen" in *"|$d|"*) continue ;; esac
        seen="$seen|$d|"
        if [ "${HERDR_GRAPH_VIEW_D:-1}" != 0 ] && [ -s "$d/view.d/index.json" ] &&
            names="$(jq -r '.lanes | arrays | (.[] | select(.section != "closed") | .file), "."' "$d/view.d/index.json" 2>/dev/null)" && [ -n "$names" ]; then
            open_files=()
            while IFS= read -r f; do [ "$f" = . ] || open_files+=("$d/view.d/$f"); done <<<"$names"
            [ ${#open_files[@]} -eq 0 ] || cat ${open_files[@]+"${open_files[@]}"} 2>/dev/null || true
        else
            cat "$d/view.json" 2>/dev/null || true
        fi
    done | jq -cs 'map(if type == "array" then .[] else . end | objects | select(.section != "closed"))' 2>/dev/null
}

# A lane's open, done or closed, from the engine's stored state (src/state.sh). A file not yet
# migrated has no state: it reads as open.
# shellcheck disable=SC2016,SC2034
# A lane file with an agent node stored done with result fail, the form of PR #651 (yq -e; engine.sh
# migrate_dir and lane.sh migrate turn each such node into a failed one, once).
# shellcheck disable=SC2016
OLD_FAIL_YQ='.graph as $g | [(.nodes // {}) | to_entries[] | select(.value.status == "done" and .value.result == "fail" and ($g[.key].agent // null) != null)] | length > 0'
# A lane file with the old status writer's keys (yq -e; read only by the migration: engine.sh
# migrate_dir and lane.sh migrate drop them, once).
OLD_KEYS_YQ='has("recorded_done") or has("reopen")'  # migration selector only
# MIGRATE_JQ: the verdicts the tick's migrate step and closed-lane step give a lane file, in one home.
# needs_migrate($open): no state yet, the old status writer's keys (OLD_KEYS_YQ), an agent node stored
# done with result fail in an open lane ($open == 1, PR #651), or a closed lane with no close id
# ($open == 0; lane.sh migrate --closed gives it one). settled: its state is closed. engine.sh
# migrate_dir and closed_unsettled apply them, and src/view.sh caches a closed lane only when both
# hold (_mig): the closed-lane cache's checksum (view_cache_code) covers this file, so a change to a
# rule here builds every cached lane again.
# shellcheck disable=SC2016
MIGRATE_JQ='def needs_migrate($open): type != "object" or (.state // "") == "" or ('"$OLD_KEYS_YQ"') or ($open == 1 and ('"$OLD_FAIL_YQ"')) or ($open == 0 and ((.close_id // "") == ""));
def settled: ((try (.state // "") catch "") | tostring) == "closed";'
# closed_at: when a closed lane closed, the first field of the last history line "<time> lane closed"
# (also with its " (close permission: ...)" note), else "". view.sh (the panel's CLOSED order) and
# lane.sh clear-closed (oldest first) read this one rule.
CLOSED_AT_JQ='def closed_at: ([(.history // [])[] | strings | select(test("^\\S+ lane closed( \\(.*\\))?$"))][-1] // "" | split(" ")[0] // "");'
# new_close_id: the identity of one close, written once by lane.sh close (and by lane.sh migrate for an
# older closed lane): "<UTC time>-<16 hex digits>". Two closes never share one, also in one second.
new_close_id() {
    printf '%s-%s\n' "$(now)" "$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"
}
LSTATUS_JQ='def lstatus: if .state == "closed" then "closed" elif .state == "done" then "done" else "open" end;'
# The short title of a NEEDS YOU entry (an orchestrator entry, a lane question): its own title,
# else the first 5 words of its text's first line, with … when words were left out. The Ink panel
# has the same rule (panel/src/model/derive.ts shortTitle).
# shellcheck disable=SC2016
TITLE_JQ='def short_title($title; $text):
    if ($title // "") != "" then $title
    else ((($text // "") | split("\n")[0]) // "" | [splits("\\s+") | select(. != "")]) as $w
        | ($w[:5] | join(" ")) + (if ($w | length) > 5 then "…" else "" end) end;
# ask_gen: the generation of a live ask, a short hash (djb2, 32 bits) of its text, the agent'"'"'s run and
# its Herdr state seq: stable across reads, new for the agent'"'"'s next ask (the panel keys a live ask by it)
def ask_gen($text; $run; $seq):
    "a" + ("\($text)\u001f\($run // "")\u001f\($seq // "")" | explode | reduce .[] as $c (5381; (. * 33 + $c) % 4294967296) | tostring);'
# shellcheck source-path=SCRIPTDIR source=askwords.sh
. "${BASH_SOURCE[0]%/*}/askwords.sh"
lane_status() { # lane file -> open, done or closed
    case "$(yq -r '.state // ""' "$1" 2>/dev/null)" in
        closed) echo closed ;; done) echo "done" ;; *) echo open ;;
    esac
}

# copies_beside SCRIPTS-DIR: COPIES_BESIDE is the scripts folders of the copies beside that one, from
# file names only (no file is read): a client's plugin cache keeps one folder per version, and herdr
# checks out each GitHub update into a new <base>/<n>-0 folder and can keep the old ones, so a copy in
# <root>/<base>/<copy>/<rest> also has the same <rest> in every other copy of <base> (old-copy-ticks).
# A folder in COPIES_DONE is not listed again: a caller with many copies clears it one time, before the first.
copies_beside() {
    local c="$1" d s root="${XDG_CONFIG_HOME:-$HOME/.config}/herdr/plugins/github-installations" rel rest
    COPIES_BESIDE=()
    case "$COPIES_DONE" in *$'\n'"${c%/*/*}"$'\n'*) ;; *)
        # a copy with no readable name lists its folder for itself only
        [ ! -f "$c/../.claude-plugin/plugin.json" ] || COPIES_DONE="$COPIES_DONE${c%/*/*}"$'\n'
        for d in "$c"/../../*/; do
            d="${d%/}"
            [ -f "$d/scripts/engine.sh" ] || continue
            s="${c%/*/*}/${d##*/}/scripts"
            # reached through a link: the real folder
            [ "$s" -ef "$d/scripts" ] || s="$(cd "$d/scripts" && pwd)"
            [ "$s" = "$c" ] || COPIES_BESIDE+=("$s")
        done ;;
    esac
    case "$c" in "$root"/*/*/*) ;; *) return 0 ;; esac
    rel="${c#"$root"/}" rest="${rel#*/*/}"
    case "$COPIES_DONE" in *$'\n'"${rel%%/*}:$rest"$'\n'*) return 0 ;; esac
    COPIES_DONE="$COPIES_DONE${rel%%/*}:$rest"$'\n'
    for d in "$root/${rel%%/*}"/*/"$rest"; do
        [ "$d" = "$c" ] || [ ! -f "$d/engine.sh" ] || COPIES_BESIDE+=("$d")
    done
}

# copies_read SCRIPTS-DIR...: a line SCRIPTS-DIR, NAME, VERSION for each copy, in that order, with the
# separator \037 (no white space: read would join two of them around an empty field).
# One jq for them all, and each plugin.json is read one time; only when jq stops at a file it cannot
# parse is each one read by itself
copies_read() {
    local s copy_files=() out
    for s in "$@"; do [ ! -f "$s/../.claude-plugin/plugin.json" ] || copy_files+=("$s/../.claude-plugin/plugin.json"); done
    [ ${#copy_files[@]} -gt 0 ] || return 0
    set -- '"\(input_filename | rtrimstr("/../.claude-plugin/plugin.json"))\u001f\(.name // "")\u001f\(.version // "")"'
    out="$(jq -r "$1" ${copy_files[@]+"${copy_files[@]}"} 2>/dev/null)" || out="$(for s in ${copy_files[@]+"${copy_files[@]}"}; do jq -r "$1" "$s" 2>/dev/null; done)"
    [ -z "$out" ] || printf '%s\n' "$out"
}

# newest_scripts: the scripts folder of the newest installed copy of this plugin beside this one
# (copies_beside), else this one (a checkout updated in place)
newest_scripts() {
    local name="" best="$HERE" bestv="" s n v
    COPIES_DONE=$'\n'
    copies_beside "$HERE"
    if [ ${#COPIES_BESIDE[@]} -gt 0 ]; then
        while IFS=$'\037' read -r s n v; do
            if [ "$s" = "$HERE" ]; then name="$n" bestv="$v"; continue; fi
            [ -n "$name" ] && [ "$n" = "$name" ] && [ -n "$v" ] || continue
            if copy_newer "$s" "$v" "$best" "$bestv"; then best="$s" bestv="$v"; fi
        done < <(copies_read "$HERE" ${COPIES_BESIDE[@]+"${COPIES_BESIDE[@]}"})
    fi
    printf '%s\n' "$best"
}

# loop_pid_live: 0 when the engine loop's pid file names a live process (builtins only)
loop_pid_live() {
    local p=""
    { read -r p <"${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/loop.pid"; } 2>/dev/null
    [ -n "$p" ] && kill -0 "$p" 2>/dev/null
}

# copy_old: 0 when this copy sits in herdr's GitHub install folder and a newer copy of it is there
# (newest_scripts): a process of this copy runs old code. Any other copy: 1, with no fork.
copy_old() {
    case "$HERE" in "${XDG_CONFIG_HOME:-$HOME/.config}/herdr/plugins/github-installations/"*) ;; *) return 1 ;; esac
    [ "$(newest_scripts)" != "$HERE" ]
}

# live_scripts LANE-FOLDER [SCRIPTS]: the link <lane folder>/live-scripts to the newest copy's scripts
# folder (SCRIPTS, else newest_scripts). It is made, or moved, when it names no copy or an older one
# than SCRIPTS; one that names a newer copy stays. Prints the link, else (no link could be made) the
# folder. A long-running agent's brief names it (a monitor: engine.sh start), and each tick moves it,
# so its calls run the live copy after an update, never a versioned folder of the old one.
live_scripts() {
    local d="$1" s="${2:-}" l t
    [ -n "$s" ] || s="$(newest_scripts)"
    l="$d/live-scripts"
    t="$(readlink "$l" 2>/dev/null)"
    if [ "$t" != "$s" ] && { [ ! -f "$t/engine.sh" ] ||
        copy_newer "$s" "$(jq -r '.version // ""' "$s/../.claude-plugin/plugin.json" 2>/dev/null)" "$t" "$(jq -r '.version // ""' "$t/../.claude-plugin/plugin.json" 2>/dev/null)"; }; then
        if ! { mkdir -p "$d" 2>/dev/null && ln -sfn "$s" "$l" 2>/dev/null; }; then printf '%s\n' "$s"; return 0; fi
    fi
    printf '%s\n' "$l"
}

# lane_fields LANE-JSON: the scalar fields a tick step reads again and again (.lane, .state // "",
# .owner // "", .pattern // ""), in one jq, kept in LF_LANE, LF_STATE, LF_OWNER and LF_PATTERN while
# the text is the same (call it in the shell that reads them: a command substitution keeps nothing).
# The values are what `jq -r` gives for each field alone. LF_PAUSED: "null" for a lane not paused,
# else "set".
LF_TEXT="" LF_LANE="" LF_STATE="" LF_OWNER="" LF_PATTERN="" LF_PAUSED=""
lane_fields() {
    [ "$1" != "$LF_TEXT" ] || [ -z "$1" ] || return 0
    IFS=$'\x1f' read -r LF_LANE LF_STATE LF_OWNER LF_PATTERN LF_PAUSED < <(jq -r '[(.lane | if type == "string" then . else tojson end), (.state // "" | if type == "string" then . else tojson end), (.owner // "" | if type == "string" then . else tojson end),
        (.pattern // "" | if type == "string" then . else tojson end), (if .paused == null then "null" else "set" end)] | map(gsub("[\u001f\n]"; " ")) | join("\u001f")' <<<"$1" 2>/dev/null)
    LF_TEXT="$1"
}

# log_trim FILE [LINES]: keep only the last LINES lines (1000) of a log file, so it never grows
# without a limit (a lane folder's loop.log, the timer's loop.log)
log_trim() {
    local f="$1" max="${2:-1000}" n
    [ -f "$f" ] || return 0
    n="$(wc -l <"$f" 2>/dev/null | tr -d ' ')"
    case "$n" in '' | *[!0-9]*) return 0 ;; esac
    [ "$n" -gt "$max" ] || return 0
    tail -n "$max" "$f" >"$f.$$" 2>/dev/null && mv -f "$f.$$" "$f" 2>/dev/null
    rm -f "$f.$$"
    return 0
}
