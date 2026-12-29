#!/usr/bin/env bash
# src/gh.sh -- sourced by the scripts one level up; not run by itself.
# The one way to call gh. Every gh call of this plugin goes through gh_call.
# GRAPH_GH names the gh binary (default gh).
#
# The guard: gh_call refuses on the event, panel and hook paths, where a call costs the user's
# GitHub rate limit once per Herdr event or panel refresh. These paths are marked by
#   HERDR_GRAPH_EVENT=1  (signal.sh, notify.sh: one Herdr event or hook signal)
#   HERDR_GRAPH_PANEL=1  (panel-action.sh, hook.sh)
# A refused call does not run gh. It exits 75 (EX_TEMPFAIL), prints "gh refused ..." on stderr and
# writes one line to ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/gh-refused.log: the time, the
# path, the caller (script:line function) and the gh arguments, with values that look secret masked.
# No other variable lifts the refusal on these paths.
#
# The budget: GitHub's limits are per user, so every gh call of every lane, repository, session
# and process takes a token from ONE bucket per user, under a lock:
#   ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/gh/budget       "tokens(milli) at backoff_until fails why"
#   ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/gh/budget.lock  (mkdir; a dead holder's lock is removed)
# The bucket holds at most HERDR_GRAPH_GH_BURST tokens (5) and refills HERDR_GRAPH_GH_PER_MIN per
# minute (20; 0 turns the rate off, the backoff stays). A call with no token waits for the next one
# when it comes within HERDR_GRAPH_GH_WAIT seconds (20), else it does not run.
# The backoff: a call whose answer is a rate limit stops every gh call of the user. gh_limit_read says
# what a limit is: the status code, the GraphQL error type RATE_LIMITED, or the message of a failed
# answer; never the words of the data (a title, a branch, a check name). The stop lasts until
# Retry-After when the answer gives it, else x-ratelimit-reset when x-ratelimit-remaining is 0, else
# 60 s doubled per limited answer in a row, at most 15 min. Nothing retries: the caller gets the
# error, and the next call before that time does not run. A call that succeeds clears the count.
# The fetcher (ghfacts.sh) sets the same stop after a network error, shorter; the first word of the
# budget's "why" is its kind (ratelimit:, network:, error:), and gh_wait_why says it in words.
# The evidence: each limit answer is one line of gh/limits.log (gh_limit_log), the last 50; a success
# does not clear it.
# A call that does not run (budget or backoff) exits 76 and prints "GitHub calls wait: <why>" on stderr.
# gh's stdout and stderr pass through, both without gh's "hint:" block (gh_out_clean, gh_err_clean); callers keep stderr in their stored error
# (gh_read below), never in /dev/null.
# bash 3.2 (macOS), Linux and WSL.
# the conflict mark of a pull request (PR_CONFLICT_JQ)
# shellcheck source-path=SCRIPTDIR source=prconflict.sh
. "${BASH_SOURCE[0]%/*}/prconflict.sh"

# lock_reap and lock_pid_write for the budget lock (a script may source this file alone)
# shellcheck source-path=SCRIPTDIR source=lockid.sh
. "${BASH_SOURCE[0]%/*}/lockid.sh"
GH_REFUSED_EXIT=75
GH_DEFER_EXIT=76
GH_DEFER_WHY=""

# gh_refused: 0 (and the reason on stdout) when gh must not run here, else 1
gh_refused() {
    if [ -n "${HERDR_GRAPH_EVENT:-}" ]; then printf 'event path (HERDR_GRAPH_EVENT)'; return 0; fi
    if [ -n "${HERDR_GRAPH_PANEL:-}" ]; then printf 'panel or hook path (HERDR_GRAPH_PANEL)'; return 0; fi
    return 1
}

# gh_refuse_log WHY ARGS...: one line in gh-refused.log; never fails its caller
gh_refuse_log() {
    local why="$1" log caller a args=""
    shift
    log="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/gh-refused.log"
    # the first frame outside this file
    caller="$(basename "${BASH_SOURCE[2]:-${0:-?}}"):${BASH_LINENO[1]:-?} ${FUNCNAME[2]:-main}"
    for a in "$@"; do
        case "$a" in
            *[Tt][Oo][Kk][Ee][Nn]*=* | *[Ss][Ee][Cc][Rr][Ee][Tt]*=* | *[Pp][Aa][Ss][Ss]*=* | *[Aa]uthorization:*) a="${a%%[=:]*}=***" ;;
            gh[pousr]_* | github_pat_*) a="***" ;;
        esac
        args="$args ${a//[$'\t\r\n']/ }"
    done
    mkdir -p "$(dirname "$log")" 2>/dev/null || return 0
    printf '%s\t%s\t%s\tpid %s\tgh%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$why" "$caller" "$$" "$args" >>"$log" 2>/dev/null || true
}

# gh_installed: 0 when the gh binary is on PATH
gh_installed() { command -v "${GRAPH_GH:-gh}" >/dev/null 2>&1; }
# gh_local ARGS...: a gh call that never reaches GitHub (gh extension list, a --help): no guard and no
# budget, so a local read works on every path. A call that reaches GitHub goes through gh_call.
gh_local() { "${GRAPH_GH:-gh}" "$@"; }

gh_state_dir() { printf '%s/herdr-graph/gh' "${XDG_STATE_HOME:-$HOME/.local/state}"; }
gh_num() { case "${1:-}" in '' | *[!0-9-]* | -) printf '%s' "${2:-0}" ;; *) printf '%s' "$1" ;; esac; }
gh_iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || printf '%s' "$1"; }

# gh_budget_lock / gh_budget_unlock: the per-user lock around the budget file (5 s at most)
gh_budget_lock() {
    local dir l tries=0
    dir="$(gh_state_dir)"
    l="$dir/budget.lock"
    mkdir -p "$dir" 2>/dev/null || return 1
    until lock_mkdir "$l"; do
        # a dead owner, or a live pid of another process (src/lockid.sh): one remover
        lock_reap "$l" && continue
        tries=$((tries + 1))
        [ "$tries" -lt 50 ] || return 1
        sleep 0.1
    done
    lock_pid_write "$l"
}
gh_budget_unlock() { rm -rf "$(gh_state_dir)/budget.lock"; }

# gh_budget_read: sets B_TOK B_AT B_UNTIL B_FAILS B_WHY from the budget file (a full bucket when none)
gh_budget_read() {
    local line burst
    burst="$(gh_num "${HERDR_GRAPH_GH_BURST:-}" 5)"
    [ "$burst" -ge 1 ] || burst=1
    line="$(head -1 "$(gh_state_dir)/budget" 2>/dev/null)"
    read -r B_TOK B_AT B_UNTIL B_FAILS B_WHY <<<"$line"
    B_TOK="$(gh_num "${B_TOK:-}" $((burst * 1000)))" B_AT="$(gh_num "${B_AT:-}" "$(date +%s)")"
    B_UNTIL="$(gh_num "${B_UNTIL:-}" 0)" B_FAILS="$(gh_num "${B_FAILS:-}" 0)" B_WHY="${B_WHY:-}"
}
gh_budget_write() {
    local f
    f="$(gh_state_dir)/budget"
    printf '%s %s %s %s %s\n' "$B_TOK" "$B_AT" "$B_UNTIL" "$B_FAILS" "$B_WHY" >"$f.$$" 2>/dev/null && mv "$f.$$" "$f" 2>/dev/null
}

# gh_take: 0 when the call may run (after a short wait for the next token); 1 with GH_DEFER_WHY set
gh_take() {
    local now rate burst max cap wait
    GH_DEFER_WHY=""
    rate="$(gh_num "${HERDR_GRAPH_GH_PER_MIN:-}" 20)" burst="$(gh_num "${HERDR_GRAPH_GH_BURST:-}" 5)"
    max="$(gh_num "${HERDR_GRAPH_GH_WAIT:-}" 20)"
    [ "$burst" -ge 1 ] || burst=1
    cap=$((burst * 1000))
    # a state folder that cannot be written does not stop the user's command
    gh_budget_lock || { mkdir -p "$(gh_state_dir)" 2>/dev/null && { GH_DEFER_WHY="the gh budget lock is busy"; return 1; }; return 0; }
    gh_budget_read
    now="$(date +%s)"
    if [ "$B_UNTIL" -gt "$now" ]; then
        gh_budget_unlock
        GH_DEFER_WHY="$(gh_wait_why "$B_WHY"); next try at $(gh_iso "$B_UNTIL")${B_WHY:+ ($B_WHY)}"
        return 1
    fi
    if [ "$rate" -le 0 ]; then gh_budget_unlock; return 0; fi
    [ "$now" -le "$B_AT" ] || B_TOK=$((B_TOK + (now - B_AT) * rate * 1000 / 60))
    [ "$B_TOK" -le "$cap" ] || B_TOK="$cap"
    B_AT="$now"
    if [ "$B_TOK" -ge 1000 ]; then
        B_TOK=$((B_TOK - 1000))
        gh_budget_write; gh_budget_unlock
        return 0
    fi
    # the time until this call's token, ceiling; a token taken ahead (B_TOK below 0) queues the next
    wait=$(((1000 - B_TOK) * 60 / (rate * 1000) + 1))
    if [ "$wait" -gt "$max" ]; then
        gh_budget_write; gh_budget_unlock
        GH_DEFER_WHY="the gh budget is spent ($rate a minute, $burst at once); the next call in ${wait}s"
        return 1
    fi
    B_TOK=$((B_TOK - 1000))
    gh_budget_write; gh_budget_unlock
    sleep "$wait"
    return 0
}

# gh_untitled TEXT: gh's error text without the pull request title it quotes ("Pull request o/r#1
# (TITLE) is not mergeable"): a title may hold any words
gh_untitled() { printf '%s\n' "$1" | sed -E 's/(#[0-9]+) \(.*\) (is|was|has|cannot|can) /\1 \2 /'; }

# gh_limited TEXT: 0 when TEXT, the error text or the message of a failed call, says that GitHub limited
# it (primary or secondary): GitHub's own phrases only. Never call it on an answer's data.
gh_limited() {
    gh_untitled "$1" |
        grep -qE '[Rr]ate limit (already )?exceeded|exceeded a secondary rate limit|abuse detection mechanism|submitted too quickly|HTTP 429([^0-9]|$)|^RATE_LIMITED$'
}

# gh_limit_read RC STDOUT STDERR: 0 when this answer is a rate limit. Sets GH_L_CODE (the HTTP status,
# or empty), GH_L_HDR (the header lines of gh api -i) and GH_L_MSG (the message of a failed answer).
# A limit is, and nothing else is: HTTP 429; the GraphQL error type RATE_LIMITED (also with HTTP 200);
# HTTP 403 with retry-after, with x-ratelimit-remaining 0 or with no message; gh_limited of the message.
GH_L_CODE="" GH_L_HDR="" GH_L_MSG=""
gh_limit_read() {
    local rc="$1" out="$2" err="$3" body types="" own=""
    GH_L_CODE="" GH_L_HDR="" GH_L_MSG=""
    # a success: only the error type can still say it (the words may be data: jq decides)
    if [ "$rc" -eq 0 ]; then case "$out" in *RATE_LIMITED*) ;; *) return 1 ;; esac; fi
    body="$out"
    case "$out" in HTTP/*)
        GH_L_HDR="$(awk '{sub(/\r$/, "")} /^$/ {exit} {print}' <<<"$out")"
        body="$(awk 'f {print} /^\r?$/ {f = 1}' <<<"$out")"
        GH_L_CODE="$(awk '{print $2; exit}' <<<"$GH_L_HDR")" ;;
    esac
    [ -n "$GH_L_CODE" ] || GH_L_CODE="$(gh_untitled "$err" | sed -nE 's/(^|.*[( ])HTTP ([0-9]{3})([^0-9].*)?$/\2/p' | head -1)"
    types="$(jq -r 'objects | (.errors // [])[]? | objects | .type // empty' <<<"$body" 2>/dev/null)"
    GH_L_MSG="$(jq -r 'objects | [((.errors // [])[]? | objects | .message), .message] | map(strings | select(. != "")) | .[0] // empty' <<<"$body" 2>/dev/null)"
    if [ -z "$GH_L_MSG" ]; then
        GH_L_MSG="$(grep -m1 '[^[:space:]]' <<<"$err")"
        # gh's own text for an answer with no message: kept for the log, but GitHub said nothing
        ! grep -qE '^(gh: )?HTTP 403( \(https?://[^ ]*\))?[[:space:]]*$' <<<"$GH_L_MSG" || own=1
    fi
    case $'\n'"$types"$'\n' in *$'\n'RATE_LIMITED$'\n'*) return 0 ;; esac
    [ "$rc" -ne 0 ] || return 1
    case "$GH_L_CODE" in
        429) return 0 ;;
        403) [ -n "$GH_L_MSG" ] && [ -z "$own" ] && [ -z "$(gh_header retry-after "$GH_L_HDR")" ] && [ "$(gh_header x-ratelimit-remaining "$GH_L_HDR")" != 0 ] || return 0 ;;
    esac
    gh_limited "$GH_L_MSG" || gh_limited "$err"
}

# gh_header NAME HEADERS: the value of the first header NAME (lower case), or nothing
gh_header() { awk -F': *' -v n="$1" 'tolower($1) == n {sub(/\r$/, "", $2); print $2; exit}' <<<"$2"; }

# gh_limit_log CALLER: the limit answer gh_limit_read just read, one line of gh/limits.log, tab-separated:
# the time, the status code, the limit headers, the message, the caller. Never the arguments or the
# query; a token in the message is masked. Keeps the last 50 lines. Never fails its caller.
gh_limit_log() {
    local f hdr msg
    f="$(gh_state_dir)/limits.log"
    mkdir -p "${f%/*}" 2>/dev/null || return 0
    hdr="$(awk -F': *' 'tolower($1) ~ /^(retry-after|x-ratelimit-[a-z]+)$/ {sub(/\r$/, "", $2); printf "%s%s: %s", (n++ ? "; " : ""), tolower($1), $2}' <<<"$GH_L_HDR")"
    msg="$(printf '%s' "$GH_L_MSG" | tr '\r\n\t' '   ' | sed -E 's/(gh[pousr]_|github_pat_)[A-Za-z0-9_]+/***/g' | cut -c1-200)"
    gh_budget_lock || return 0
    printf '%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${GH_L_CODE:--}" "${hdr:--}" "${msg:--}" "$1" >>"$f" 2>/dev/null
    if [ "$(grep -c . "$f" 2>/dev/null)" -gt 50 ] 2>/dev/null; then tail -n 50 "$f" >"$f.$$" 2>/dev/null && mv "$f.$$" "$f" 2>/dev/null; fi
    gh_budget_unlock
}

# gh_caller: "script:line function" of the first frame outside this file
gh_caller() {
    local i=1
    while [ "$i" -lt "${#BASH_SOURCE[@]}" ] && [ "${BASH_SOURCE[$i]##*/}" = gh.sh ]; do i=$((i + 1)); done
    printf '%s:%s %s' "$(basename "${BASH_SOURCE[$i]:-${0:-?}}")" "${BASH_LINENO[$((i - 1))]:-?}" "${FUNCNAME[$i]:-main}"
}

# gh_refusal TEXT: 0 when GitHub itself refused a merge (branch protection, a ruleset, a required
# review or check, not mergeable), so its text names the cause
gh_refusal() {
    printf '%s' "$1" | grep -qiE 'not mergeable|base branch policy|protected branch|rule violations|required status check|approving review|review is required|merge conflict|(commits|merges|merging) (is|are) not allowed'
}

# gh_network TEXT: 0 when TEXT, a failed call's error, is the network, DNS, a timeout or a 5xx.
# GitHub's "Could not resolve to a Repository ..." is its answer for a missing one, not the network.
gh_network() {
    printf '%s' "$1" | grep -qiE 'error connecting to|could not resolve (host|proxy)|no such host|name resolution|dial tcp|network is unreachable|no route to host|connection (refused|reset|timed out)|broken pipe|(i/o|handshake|client|request|gateway) ?time-?out|Client\.Timeout|timeout (exceeded|awaiting)|(operation|request) timed out|deadline exceeded|unexpected EOF|: EOF|HTTP 5[0-9][0-9]|status code:? 5[0-9][0-9]|bad gateway|service unavailable|something went wrong while executing your query'
}

# gh_unreachable RC TEXT: 0 when the call failed on the way and not on its content: it did not run
# (budget, backoff, refused path), a rate limit or gh_network. Try later.
gh_unreachable() {
    case "$1" in "$GH_REFUSED_EXIT" | "$GH_DEFER_EXIT") return 0 ;; esac
    ! gh_refusal "$2" || return 1
    gh_limited "$2" || gh_network "$2"
}

# gh_wait_why WHY: in words, why the calls wait, from the budget's reason ("kind: message")
gh_wait_why() {
    case "$1" in
        "network: "*) printf 'GitHub could not be reached (network error)' ;;
        "error: "*) printf 'the last GitHub read failed' ;;
        *) printf 'GitHub limited the calls' ;;
    esac
}

# gh_backoff_set UNTIL WHY [same]: no gh call of the user before UNTIL (epoch); a later time already
# set stays, with its reason; "same" does not count one more limited answer (the caller saw the one gh_call counted)
gh_backoff_set() {
    gh_budget_lock || return 0
    gh_budget_read
    [ "${3:-}" = same ] || B_FAILS=$((B_FAILS + 1))
    if [ "$1" -gt "$B_UNTIL" ]; then
        B_UNTIL="$1"
        B_WHY="$(printf '%s' "$2" | tr '\r\n\t' '   ' | cut -c1-200)"
    fi
    gh_budget_write; gh_budget_unlock
}

# gh_backoff_until: the epoch before which no gh call runs, or 0; GH_BACKOFF_WHY its reason
gh_backoff_until() {
    gh_budget_read
    # shellcheck disable=SC2034  # read by the caller after the call
    GH_BACKOFF_WHY="$B_WHY"
    if [ "$B_UNTIL" -gt "$(date +%s)" ]; then printf '%s' "$B_UNTIL"; else printf 0; fi
}

# gh_after RC OUT-FILE ERR-FILE: the backoff after a limited answer; a success clears the count
gh_after() {
    local rc="$1" ra rem reset now delay c
    # a success (most calls) reads no answer again: only the GraphQL error type can still name a limit
    if [ "$rc" -eq 0 ] && ! grep -q RATE_LIMITED "$2" 2>/dev/null; then c=1
    else gh_limit_read "$rc" "$(cat "$2" 2>/dev/null)" "$(cat "$3" 2>/dev/null)"; c=$?; fi
    if [ "$c" -ne 0 ]; then
        [ "$rc" -eq 0 ] || return 0
        gh_budget_read
        [ "$B_FAILS" -eq 0 ] || { gh_budget_lock && { gh_budget_read; B_FAILS=0 B_WHY=""; gh_budget_write; gh_budget_unlock; }; }
        return 0
    fi
    gh_limit_log "$(gh_caller)"
    ra="$(gh_header retry-after "$GH_L_HDR")" rem="$(gh_header x-ratelimit-remaining "$GH_L_HDR")" reset="$(gh_header x-ratelimit-reset "$GH_L_HDR")"
    now="$(date +%s)"
    gh_budget_read
    if [ -n "$ra" ] && [ -z "${ra//[0-9]/}" ]; then delay="$ra"
    elif [ "$rem" = 0 ] && [ -n "$reset" ] && [ -z "${reset//[0-9]/}" ] && [ "$reset" -gt "$now" ]; then delay=$((reset - now))
    else
        delay=60 c=0
        while [ "$c" -lt "$B_FAILS" ] && [ "$delay" -lt 900 ]; do delay=$((delay * 2)) c=$((c + 1)); done
        [ "$delay" -le 900 ] || delay=900
    fi
    gh_backoff_set $((now + delay)) "ratelimit: ${GH_L_MSG:-rate limited}"
}

# gh_call_log ARGS...: with HERDR_GRAPH_GH_LOG=on (off by default), one line per gh call that runs
# in ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/gh/calls.log: the time, the caller (the first
# frame outside this file: script:line function) and the first two gh arguments, tab-separated.
# It counts the real calls; never fails its caller.
gh_call_log() {
    [ "${HERDR_GRAPH_GH_LOG:-off}" = on ] || return 0
    local caller a args="gh"
    caller="$(gh_caller)"
    for a in "${1:-}" "${2:-}"; do
        case "$a" in
            *[Tt][Oo][Kk][Ee][Nn]*=* | *[Ss][Ee][Cc][Rr][Ee][Tt]*=* | *[Pp][Aa][Ss][Ss]*=* | *[Aa]uthorization:*) a="${a%%[=:]*}=***" ;;
            gh[pousr]_* | github_pat_*) a="***" ;;
        esac
        [ -z "$a" ] || args="$args ${a//[$'\t\r\n']/ }"
    done
    mkdir -p "$(gh_state_dir)" 2>/dev/null || return 0
    printf '%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$caller" "$args" >>"$(gh_state_dir)/calls.log" 2>/dev/null || true
}

# gh_out_clean FILE: gh's stdout without the text block gh adds after the answer ("hint: ... gh
# event listen ...": no setting turns it off), so a caller's JSON (or --jq value) parses. The block
# goes from its "hint:" line to the end, with the blank lines before it. Then stdout that starts as
# JSON but still does not parse whole keeps only the JSON values before the text after them.
gh_out_clean() {
    local c j
    if grep -q 'gh event listen' "$1" 2>/dev/null; then
        awk '{ l[NR] = $0 }
            END {
                cut = NR + 1
                for (i = 1; i <= NR && cut > NR; i++) if (l[i] ~ /^[ \t]*[Hh]int:/)
                    for (k = i; k <= NR; k++) if (index(l[k], "gh event listen")) { cut = i; break }
                e = cut - 1
                if (cut <= NR) while (e > 0 && l[e] ~ /^[ \t\r]*$/) e--
                for (i = 1; i <= e; i++) print l[i]
            }' "$1" >"$1.c" 2>/dev/null && mv "$1.c" "$1"
    fi
    c="$(tr -d ' \t\r\n' <"$1" 2>/dev/null | head -c 1)"
    case "$c" in '{' | '[') ;; *) return 0 ;; esac
    command -v jq >/dev/null 2>&1 || return 0
    ! jq empty "$1" >/dev/null 2>&1 || return 0
    j="$(jq -c . "$1" 2>/dev/null)"
    [ -z "$j" ] || printf '%s\n' "$j" >"$1"
}

# gh_err_clean FILE: gh's stderr without the same block, which gh 2.106.1 prints there, also when the
# call succeeds and before or after an error. The block is a "hint:" line, the indented lines right
# after it, one of them with "gh event listen", and the blank lines around it: every other line is
# gh's own text and stays. An empty stderr (most calls) starts no process.
gh_err_clean() {
    [ -s "$1" ] && grep -q 'gh event listen' "$1" 2>/dev/null || return 0
    awk '{ l[NR] = $0 }
        END {
            for (i = 1; i <= NR; i++) {
                if (l[i] ~ /^[Hh]int:/) {
                    hit = 0
                    for (k = i + 1; k <= NR && l[k] ~ /^[ \t]+[^ \t\r]/; k++) if (index(l[k], "gh event listen")) hit = 1
                    if (hit) { blank = ""; if (!n) top = 1; i = k - 1; continue }
                }
                if (l[i] ~ /^[ \t\r]*$/) { blank = blank l[i] "\n"; continue }
                if (top && !n) blank = ""
                printf "%s%s\n", blank, l[i]; n++
                blank = ""
            }
        }' "$1" >"$1.c" 2>/dev/null && mv "$1.c" "$1"
}

# gh_call ARGS...: gh ARGS through the guard, the budget and the backoff (see above)
gh_call() {
    local why of ef rc
    if why="$(gh_refused)"; then
        gh_refuse_log "$why" "$@"
        printf 'gh refused on the %s: gh %s\n' "$why" "${1:-}${2:+ $2}" >&2
        return "$GH_REFUSED_EXIT"
    fi
    if ! gh_take; then
        gh_refuse_log "waits: $GH_DEFER_WHY" "$@"
        printf 'GitHub calls wait: %s (gh %s)\n' "$GH_DEFER_WHY" "${1:-}${2:+ $2}" >&2
        return "$GH_DEFER_EXIT"
    fi
    gh_call_log "$@"
    of="$(mktemp "${TMPDIR:-/tmp}/herdr-gh-out.XXXXXX" 2>/dev/null)" || of=""
    ef="$(mktemp "${TMPDIR:-/tmp}/herdr-gh-err.XXXXXX" 2>/dev/null)" || ef=""
    if [ -z "$of" ] || [ -z "$ef" ]; then
        [ -z "$of" ] || rm -f "$of"
        [ -z "$ef" ] || rm -f "$ef"
        "${GRAPH_GH:-gh}" "$@"
        return
    fi
    "${GRAPH_GH:-gh}" "$@" >"$of" 2>"$ef"
    rc=$?
    gh_out_clean "$of"
    gh_err_clean "$ef"
    cat "$of"
    cat "$ef" >&2
    gh_after "$rc" "$of" "$ef"
    rm -f "$of" "$ef"
    return "$rc"
}

# gh_read DIR ARGS...: gh ARGS in DIR; sets GH_OUT (stdout), GH_ERR (stderr, one line, for the stored
# error) and GH_RC, and returns GH_RC. Not in a subshell: the caller reads the three.
GH_OUT="" GH_ERR="" GH_RC=0
gh_read() {
    local dir="$1" ef
    shift
    ef="$(mktemp "${TMPDIR:-/tmp}/herdr-gh-read.XXXXXX" 2>/dev/null)" || ef=/dev/null
    # shellcheck disable=SC2034  # GH_OUT is read by the scripts that source this file
    GH_OUT="$(cd "$dir" 2>/dev/null && gh_call "$@" 2>"$ef")"
    GH_RC=$?
    GH_ERR=""
    [ "$ef" = /dev/null ] || { GH_ERR="$(grep -v '^[[:space:]]*$' "$ef" | tr '\r\n\t' '   ' | sed 's/  */ /g; s/ *$//' | cut -c1-300)"; rm -f "$ef"; }
    [ -n "$GH_ERR" ] || [ "$GH_RC" -eq 0 ] || GH_ERR="gh exited $GH_RC"
    return "$GH_RC"
}

# gh_pr_settled DIR URL: a fresh read of the pull request's state, right before a version bump and
# right before its push (merge.sh, engine.sh land): GitHub may merge it meanwhile (auto-merge).
# Prints MERGED or CLOSED and returns 0 when it is settled; returns 1 when it is open or gh cannot
# tell (the merge itself still checks the head with --match-head-commit).
gh_pr_settled() {
    local s
    [ -n "${2:-}" ] || return 1
    gh_read "$1" pr view "$2" --json state || return 1
    s="$(jq -r '.state // ""' <<<"$GH_OUT" 2>/dev/null)"
    case "$s" in MERGED | CLOSED) printf '%s\n' "$s" ;; *) return 1 ;; esac
}

# The facts cache of a repository (<lane folder>/gh-facts.json, written by ghfacts.sh). Needs
# lane_dir (src/common.sh). A pull request of the repository is under .prs["<number>"], one of
# another repository under .foreign["<url>"].
gh_cache_file() { printf '%s/gh-facts.json' "$(lane_dir "$1")"; }
# gh_cache_pr REPO URL: the cached pull request, or nothing
gh_cache_pr() {
    jq -c --arg u "$2" '($u | capture("github\\.com/(?<o>[^/]+/[^/]+)/pull/(?<k>[0-9]+)")) as $m
        | (if ($m.o | ascii_downcase) == ((.repo // "") | ascii_downcase) then (.prs // {})[$m.k] else (.foreign // {})[$u] end) // empty' \
        "$(gh_cache_file "$1")" 2>/dev/null
}
# gh_cache_update REPO JQ-ARGS...: change the cache file (a temporary file, then mv); none: nothing
gh_cache_update() {
    local f tmp
    f="$(gh_cache_file "$1")"
    shift
    [ -f "$f" ] || return 0
    tmp="$(mktemp "$f.XXXXXX" 2>/dev/null)" || return 0
    if jq -c "$@" "$f" >"$tmp" 2>/dev/null; then mv "$tmp" "$f"; else rm -f "$tmp"; fi
}
# gh_cache_patch REPO URL JSON: merge JSON into the cached pull request (a fresh read, a merge, a
# ready), so the next check reads it from the cache and does not call gh again
gh_cache_patch() {
    # shellcheck disable=SC2016  # a jq program: $u and $m are jq variables
    gh_cache_update "$1" --arg u "$2" --argjson p "$3" "$PR_CONFLICT_JQ"'def patched: . as $o | (. + $p) | .conflict = conflict_next($o) | .merge_status = status_next($o);
        ($u | capture("github\\.com/(?<o>[^/]+/[^/]+)/pull/(?<k>[0-9]+)")) as $m
        | if ($m.o | ascii_downcase) == ((.repo // "") | ascii_downcase) then .prs[$m.k] = ((.prs // {})[$m.k] // {} | patched)
          else .foreign[$u] = ((.foreign // {})[$u] // {} | patched) end'
}
