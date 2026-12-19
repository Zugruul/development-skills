#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# feedback.sh -- the feedback loop: notes on how the whole flow could have been better, and
# the sanitiser that keeps every detail of a task out of every repository.
#
# Two targets, kept apart: "plugin" (this plugin's instructions, skills, roles, patterns and
# scripts; the default) and "repo" (the documentation of a repository the lanes worked in: its
# AGENTS.md, CLAUDE.md, READMEs, docs; --repo names it). Each improvement lane gets only the
# lessons of its own target. A repository lesson is checked harder (--strict): it must help other
# tasks, so it also refuses identifiers (snake_case, words with digits) and any inline code.
#
# The loop is off by default; the session file holds the toggle (session.sh set --key feedback
# --value on|off, asked by the feedback-loop skill and at the orchestrator's start).
# Raw notes (what the orchestrator and a lane's agents said) stay in the user's state folder,
# outside every repository:
#   ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/sessions/feedback/<session>.yaml
# A lesson is a general rule written from those notes. It is stored only when the sanitiser
# finds no task detail in it, and the open lessons are the only text an improvement lane gets.
# Each lesson records the notes behind it and their lanes (local only). A lesson is open, then in
# a pull request (proposed), then used once that pull request merged; closed unmerged, it reopens.
#
# Usage (every command takes --session NAME; default: the session whose pane is $HERDR_PANE_ID, else graph):
#   feedback.sh state                               FEEDBACK on|off (session)
#   feedback.sh add --text T [--target plugin|repo] [--from WHO] [--lane L] [--node N] [--repo DIR]
#                                                   a raw note (WHO default orchestrator); exit 4 while off
#   feedback.sh due --lane L                        FEEDBACK L (...) and exit 0 when the loop is on and the
#                                                   orchestrator has no note for L yet; exit 1 otherwise
#   feedback.sh lesson --text T --from-note ID[,ID]... [--target plugin|repo] [--repo DIR]... [--deny WORD]...
#                                                   a sanitised lesson; exit 3 (and nothing stored) on a leak.
#                                                   --target repo needs --repo (the repository it is about).
#                                                   --from-note (repeatable): the notes that support it;
#                                                   exit 6 on an unknown id
#   feedback.sh lessons [--target plugin|repo --repo DIR]   the open lessons of one target, one "- " line each
#   feedback.sh lessons [...] --support             for you and the user, never for a brief: ids, lanes, notes
#                                                   and earlier rejections of the open lessons
#   feedback.sh proposed (--id N[,N] | --all) --ref URL [--target plugin|repo --repo DIR]
#                                                   the lessons are in this pull request: no longer offered
#   feedback.sh used --ref URL [--id N[,N]] [--user-confirmed-merge]
#                                                   mark that pull request's lessons used, only once gh says it
#                                                   MERGED (else exit 7). --user-confirmed-merge: where gh cannot
#                                                   tell, and only after the user said it merged
#   feedback.sh reopen --ref URL [--text REASON]    it closed unmerged: its lessons are open again, with the reason
#   feedback.sh show [--json]                       notes and lessons
#   feedback.sh path                                the feedback file's path
#   feedback.sh sanitize [--file F]... [--strip] [--strict] [--repo DIR]... [--deny WORD]...
#                                                   check text (the files, else stdin). Clean: print it
#                                                   unchanged, exit 0. Else one "LEAK <kind> line N: <what>"
#                                                   line per finding and REFUSED on stderr, exit 3. With
#                                                   --strip: print only the clean lines, exit 3 if none.
# Leak kinds: url email handle secret number sha ip path file code quote name deny, and with
# --strict also ident (snake_case or a word with digits) and every inline code span.
# Denied words come from --deny, from each --repo (its folder name, its origin's owner and name,
# its branch names, its commit authors) and from the session (every lane and repository its
# feedback notes and queued lanes name). The sanitiser is conservative: it refuses a line rather
# than guess. It cannot know every name: see "What the sanitiser cannot catch" in docs/feedback-loop.md.
# Exit codes: 0 ok, 1 error or not due, 2 usage, a secret or a missing --repo, 3 a leak, 4 the loop is off, 6 no such item,
# 7 the pull request is not merged (or is, for reopen), or gh cannot tell.
# shellcheck disable=SC2016 # jq programs and the code-span pattern are single-quoted on purpose
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/gh.sh
. "$HERE/src/gh.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="feedback.sh state|add|due|lesson|lessons|proposed|used|reopen|show|path|sanitize [--session NAME] [options] (see the header of feedback.sh)"
args=() files=() repos=() denies=()
session="" text="" from="orchestrator" target="plugin" strict=0 lane="" node="" repo="" id="" all=0 ref="" strip=0 as_json=0 from_notes="" support=0 user_merged=0
while [ $# -gt 0 ]; do
    case "$1" in
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        --text) need_value "$1" $#; text="$2"; shift 2 ;;
        --from) need_value "$1" $#; from="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; repos+=("$2"); shift 2 ;;
        --deny) need_value "$1" $#; denies+=("$2"); shift 2 ;;
        --file) need_value "$1" $#; files+=("$2"); shift 2 ;;
        --id) need_value "$1" $#; id="$2"; shift 2 ;;
        --ref) need_value "$1" $#; ref="$2"; shift 2 ;;
        --all) all=1; shift ;;
        --from-note) need_value "$1" $#; from_notes="$from_notes,$2"; shift 2 ;;
        --support) support=1; shift ;;
        --user-confirmed-merge) user_merged=1; shift ;;
        --strip) strip=1; shift ;;
        --strict) strict=1; shift ;;
        --target) need_value "$1" $#; target="$2"; shift 2 ;;
        --json) as_json=1; shift ;;
        -*) usage "$USAGE" ;;
        *) args+=("$1"); shift ;;
    esac
done
[ "${#args[@]}" -eq 1 ] || usage "$USAGE"
cmd="${args[0]}"
require_tools jq yq
if [ -z "$session" ]; then
    session="graph"
    [ -z "${HERDR_PANE_ID:-}" ] || session="$(bash "$HERE/session.sh" find --pane "$HERDR_PANE_ID" 2>/dev/null)" || session="graph"
fi
[ "$(slug "$session")" = "$session" ] || die "SESSION NAME: '$session' must be a lowercase slug" 2
case "$target" in plugin | repo) ;; *) die "--target must be plugin or repo" 2 ;; esac
# A repository lesson is about one repository: --repo names it, resolved to its top folder.
need_repo_target() {
    [ "$target" = repo ] || return 0
    [ -n "$repo" ] || die "--target repo needs --repo DIR (the repository the lesson is about)" 2
    repo="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)" || die "not a git repository: $repo" 2
}
sfile="$(session_dir)/$session.yaml"
dir="$(session_dir)/feedback"
file="$dir/$session.yaml"

# The feedback file keeps the newest HERDR_GRAPH_NOTES_KEEP (200) notes and every note an open or
# proposed lesson names. Each write moves the other older notes to <session>.notes-archive.jsonl
# beside it, one JSON line each, never rewritten. Ids come from next_id, so they never repeat.
# fb_json, and so every read here (show, due, the sanitiser's names, --from-note), holds them too.
archive="$dir/$session.notes-archive.jsonl"
keep="${HERDR_GRAPH_NOTES_KEEP:-200}"
case "$keep" in '' | *[!0-9]*) keep=200 ;; esac

loop_state() {
    local v="off"
    [ -f "$sfile" ] && v="$(yq -r '.feedback // "off"' "$sfile" 2>/dev/null)"
    [ "$v" = on ] && echo on || echo off
}

fb_json() { # the archived notes first
    local cur='{}'
    [ -f "$file" ] && cur="$(read_json "$file")"
    jq -c --slurpfile ar <(cat "$archive" 2>/dev/null) '(. // {}) | .notes = $ar + (.notes // [])' <<<"$cur"
}

# update PROG ARGS...: the change under the lock. The output's first line is the new state; each
# further line is a note moved to the archive, appended before the state is written. OUT: the state.
OUT=""
update() { # jq program, extra jq args...
    local prog="$1" rt cur='{}'
    shift
    lock_in "$dir"
    [ -f "$file" ] && cur="$(read_json "$file")"
    [ -n "$cur" ] && [ "$cur" != null ] || cur='{}'
    rt="$(mktemp "$file.rot.XXXXXX")" || die "could not create a temporary file next to $file"
    jq -c --arg now "$(now)" --arg s "$session" --argjson keep "$keep" "$@" \
        '{session: $s, next_id: 1, notes: [], lessons: []} + . | '"$prog"' | .updated = $now
        | ([.lessons[] | select(.used == null) | (.notes // [])[]]) as $held
        | ((.notes | length) - $keep) as $cut
        | if $cut <= 0 then . else
            (.notes[:$cut] | map(select(.id as $i | $held | index($i) | not))) as $mv
            | if ($mv | length) == 0 then . else
                .notes = (.notes[:$cut] | map(select(.id as $i | $held | index($i)))) + .notes[$cut:]
                | ., $mv[] end end' <<<"$cur" >"$rt" || { rm -f "$rt"; die "could not update $file"; }
    # head and tail, not bash string work: that costs seconds on a long line
    OUT="$(head -n 1 "$rt")"
    if [ "$(wc -l <"$rt")" -gt 1 ]; then
        tail -n +2 "$rt" >>"$archive" || { rm -f "$rt"; die "could not append to $archive"; }
    fi
    rm -f "$rt"
    printf '%s' "$OUT" | write_yaml "$file"
    unlock
}

# ---------------------------------------------------------------------------------------------
# The sanitiser.

DENY=""      # newline-separated lowercase words
add_deny() { # word...
    local w
    for w in "$@"; do
        w="$(printf '%s' "$w" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
        case "$w" in '' | main | master | develop | trunk | head | origin) continue ;; esac
        [ "${#w}" -ge 3 ] || continue
        DENY="$DENY
$w"
    done
}

deny_from_repo() { # dir
    local d="$1" top url b n
    top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || { add_deny "$(basename "$d")"; return 0; }
    add_deny "$(basename "$top")"
    url="$(git -C "$d" remote get-url origin 2>/dev/null)" || url=""
    if [ -n "$url" ]; then
        url="${url%.git}"
        url="${url%/}"
        add_deny "${url##*/}"
        url="${url%/*}"
        add_deny "${url##*[/:]}"
    fi
    while IFS= read -r b; do
        [ -n "$b" ] || continue
        add_deny "$b" "${b##*/}"
    done < <(git -C "$d" for-each-ref --format='%(refname:short)' refs/heads 2>/dev/null)
    while IFS= read -r n; do
        # shellcheck disable=SC2086 # split an author's name into its words
        add_deny ${n//[^A-Za-z0-9_-]/ }
    done < <(git -C "$d" log -n 200 --format='%an%n%ae' 2>/dev/null | sed 's/@.*//' | sort -u)
}

deny_from_session() {
    local r
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        add_deny "$r"
    done < <(jq -r '[.notes // [] | .[] | .lane // empty] | unique | .[]' <<<"$(fb_json)")
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        deny_from_repo "$r"
    done < <(jq -r '[.notes // [] | .[] | .repo // empty] | unique | .[]' <<<"$(fb_json)")
    [ -f "$sfile" ] || return 0
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        case "$r" in /*) deny_from_repo "$r" ;; *) add_deny "$r" ;; esac
    done < <(read_json "$sfile" | jq -r '[.queued // [], .renames // [] | .[] | (.lane // empty), (.repo // empty)] | unique | .[]')
}

# Words a lesson may use although they look like a name, a file or a path: the plugin's own.
PLUGIN_FILES="$(find "$PLUGIN_ROOT" -path "$PLUGIN_ROOT/tests" -prune -o -type f -print 2>/dev/null | sed 's#.*/##' | sort -u)
AGENTS.md
CLAUDE.md"
ALLOW_SLASH=" and/or on/off pass/fail read/write yes/no either/or input/output stdout/stderr origin/main "
ALLOW_NAMES=" Herdr Herdr's Claude Code Codex OpenCode GitHub Git Markdown Bash AskUserQuestion macOS Linux Windows I "
ALLOW_CODE=" herdr git gh jq yq bash "

is_plugin_file() { grep -qxF -- "$1" <<<"$PLUGIN_FILES"; }
is_denied() { [ -n "$DENY" ] && grep -qxF -- "$1" <<<"$DENY"; }
plugin_path() { # token -> 0 when it names something inside this plugin
    local p="$1"
    while :; do
        case "$p" in
            ../*) p="${p#../}" ;;
            ./*) p="${p#./}" ;;
            plugins/herdr-graph-engineering/*) p="${p#plugins/herdr-graph-engineering/}" ;;
            herdr-graph-engineering/*) p="${p#herdr-graph-engineering/}" ;;
            *) break ;;
        esac
    done
    case "$p" in '' | /* | *..* | tests* ) return 1 ;; esac
    [ -e "$PLUGIN_ROOT/$p" ]
}

RE_URL='[A-Za-z][A-Za-z0-9+.-]*://[^[:space:]]*|www\.[^[:space:]]+'
RE_EMAIL='[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
RE_HANDLE='(^|[^A-Za-z0-9_.])@[A-Za-z0-9_][A-Za-z0-9_-]*'
RE_REF='#[0-9]+|(^|[^A-Za-z])([Pp][Rr]|[Ii]ssue|[Tt]icket|[Pp]ull)[ -]?#?[0-9]+|[A-Z][A-Z0-9]{1,9}-[0-9]+|[0-9]{4,}'
RE_SHA='(^|[^A-Za-z0-9])[0-9a-fA-F]{7,40}([^A-Za-z0-9]|$)'
RE_IP='[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}'
RE_CODE='[{}]|=>|==|!=|&&|\|\||\$\(|\$\{|</|\(\)'
RE_FENCE='^[[:space:]]*(```|~~~)'
# shellcheck disable=SC1111 # the curly quotes are what it looks for
RE_QUOTE="\"|“|”|«|»|‘|^[[:space:]]*>|(^|[[:space:](])'[^']+'"
RE_SPAN='`([^`]+)`'
RE_LEAD="^[][(){}\"'\`*_<>]"
RE_TRAIL="[][(){}.,;:!?\"'\`*_<>]\$"
RE_SPAN_OK='^(--|<|[A-Z][A-Z_]+:?$)'
RE_FILE='^[A-Za-z0-9_-]{2,}(\.[A-Za-z0-9_-]+)*\.[A-Za-z][A-Za-z0-9]{0,5}$'
RE_IDENT='[A-Za-z][0-9]|[0-9][A-Za-z]'

FOUND=""
leak() { FOUND="$FOUND$1 line $2: $3
"; }

scan_line() { # line, number
    local line="$1" n="$2" rest tok prev="" first w part start lower words span whole
    [[ "$line" =~ $RE_URL ]] && leak url "$n" "${BASH_REMATCH[0]}"
    [[ "$line" =~ $RE_EMAIL ]] && leak email "$n" "${BASH_REMATCH[0]}"
    [[ "$line" =~ $RE_HANDLE ]] && leak handle "$n" "${BASH_REMATCH[0]}"
    looks_secret "$line" && leak secret "$n" "(a token, key or password)"
    [[ "$line" =~ $RE_REF ]] && leak number "$n" "${BASH_REMATCH[0]}"
    [[ "$line" =~ $RE_SHA ]] && leak sha "$n" "${BASH_REMATCH[0]}"
    [[ "$line" =~ $RE_IP ]] && leak ip "$n" "${BASH_REMATCH[0]}"
    [[ "$line" =~ $RE_CODE ]] && leak code "$n" "${BASH_REMATCH[0]}"
    [[ "$line" =~ $RE_QUOTE ]] && leak quote "$n" "${BASH_REMATCH[0]}"
    rest="$line"
    while [[ "$rest" =~ $RE_SPAN ]]; do
        span="${BASH_REMATCH[1]}" whole="${BASH_REMATCH[0]}"
        first="${span%% *}"
        if [ "$strict" -eq 1 ]; then leak code "$n" "\`$span\` (no inline code in a repository lesson)"; rest="${rest#*"$whole"}"; continue; fi
        case "$ALLOW_CODE" in *" $first "*) ;; *)
            if ! is_plugin_file "$first" && ! is_plugin_file "$first.sh" && [[ ! "$first" =~ $RE_SPAN_OK ]] && ! plugin_path "$first"; then
                leak code "$n" "\`$span\`"
            fi ;;
        esac
        rest="${rest#*"$whole"}"
    done
    start=1
    read -r -a words <<<"$line"
    for w in ${words[@]+"${words[@]}"}; do
        tok="$w"
        # strip surrounding punctuation and a possessive
        while [[ "$tok" =~ $RE_LEAD ]]; do tok="${tok:1}"; done
        while [[ "$tok" =~ $RE_TRAIL ]]; do tok="${tok%?}"; done
        tok="${tok%\'s}"
        tok="${tok%’s}"
        if [ -n "$tok" ]; then
            if [[ "$tok" != *://* && "$tok" != *@* ]]; then
                if [[ "$tok" == */* || "$tok" == \~* || "$tok" == *\\* ]]; then
                    case "$ALLOW_SLASH" in *" $tok "*) ;; *) plugin_path "$tok" || leak path "$n" "$tok" ;; esac
                elif [[ "$tok" =~ $RE_FILE ]] && ! is_plugin_file "$tok" && ! [[ "$tok" =~ ^[0-9.]+$ ]]; then
                    leak file "$n" "$tok"
                fi
            fi
            if [ "$strict" -eq 1 ] && ! is_plugin_file "$tok" && [[ "$tok" == *_* || "$tok" =~ $RE_IDENT ]]; then
                leak ident "$n" "$tok"
            fi
            lower="$(printf '%s' "$tok" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
            if is_denied "$lower"; then
                leak deny "$n" "$tok"
            else
                for part in ${lower//[^abcdefghijklmnopqrstuvwxyz0123456789]/ }; do
                    is_denied "$part" && { leak deny "$n" "$tok"; break; }
                done
            fi
            # A capitalised word: a name unless it is the plugin's own, all capitals, or (plain
            # Titlecase only) the first word of a sentence. CamelCase is a name anywhere.
            if [[ "$tok" =~ [A-Z] && "$tok" =~ [a-z] ]]; then
                case "$ALLOW_NAMES" in *" $tok "*) ;; *)
                    if [[ "${tok:1}" =~ [A-Z] ]] || [ "$start" -eq 0 ]; then
                        leak name "$n" "$tok"
                    fi ;;
                esac
            fi
        fi
        prev="$w"
        start=0
        case "$prev" in
            *. | *! | *\? | *: | - | \* | + | \#* | \| | \>) start=1 ;;
        esac
    done
}

# scan_text FILE: fills FOUND; prints the clean lines to stdout when strip is on; returns the
# number of clean lines in CLEAN_LINES.
CLEAN_LINES=0
scan_text() { # file
    local line n=0 fence=0 before
    while IFS= read -r line || [ -n "$line" ]; do
        n=$((n + 1))
        before="$FOUND"
        if [[ "$line" =~ $RE_FENCE ]]; then
            leak code "$n" "a fenced code block"
            fence=$((1 - fence))
        elif [ "$fence" -eq 1 ]; then
            leak code "$n" "inside a fenced code block"
        else
            scan_line "$line" "$n"
        fi
        if [ "$FOUND" = "$before" ]; then
            CLEAN_LINES=$((CLEAN_LINES + 1))
            [ "$strip" -eq 0 ] || printf '%s\n' "$line"
        fi
    done <"$1"
}

# sanitize FILE: 0 clean (text printed), 3 a leak (LEAK lines on stderr)
sanitize() { # file
    local f="$1" r
    DENY="" FOUND="" CLEAN_LINES=0
    deny_from_session
    for r in ${repos[@]+"${repos[@]}"}; do deny_from_repo "$r"; done
    add_deny ${denies[@]+"${denies[@]}"}
    if [ "$strip" -eq 1 ]; then
        scan_text "$f"
        if [ -n "$FOUND" ]; then
            printf '%s' "$FOUND" | awk 'NF' | sed 's/^/STRIPPED /' >&2
        fi
        [ "$CLEAN_LINES" -gt 0 ] || { echo "REFUSED: no line is free of task details" >&2; return 3; }
        return 0
    fi
    scan_text "$f"
    if [ -n "$FOUND" ]; then
        printf '%s' "$FOUND" | awk 'NF' | sed 's/^/LEAK /' >&2
        echo "REFUSED: $(printf '%s' "$FOUND" | awk 'NF' | wc -l | tr -d ' ') leak(s). Write the general lesson only: no names, paths, branches, numbers, links, code or quoted words; or use --strip to drop those lines." >&2
        return 3
    fi
    cat "$f"
}

# The lessons of the selected target (and repository).
MINE='def mine: (.target // "plugin") == $tg and ($tg == "plugin" or .repo == $rp); '
# Open: neither used nor waiting in a pull request.
OPEN='def isopen: .used == null and .pr == null; '
# What supports a lesson, and the pull requests that were closed with it.
SUPPORT='def support: "\((.lanes // []) | length) lane(s)" + (if (.lanes // []) | length > 0 then ": " + (.lanes | join(", ")) else "" end)
    + "; " + (if (.notes // []) | length > 0 then "notes " + (.notes | map(tostring) | join(", ")) else "no notes recorded" end)
    + ((.rejected // []) | map("; rejected in \(.ref)" + (if .reason != "" then ": \(.reason)" else "" end)) | join("")); '

# ids "1,2,..." -> a JSON array of unique numbers in the order given; dies on anything else
ids_json() { # list, flag name
    local out
    out="$(jq -cn --arg l "$1" '$l | split(",") | map(select(. != "")) | if all(.[]; test("^[0-9]+$")) then map(tonumber) | reduce .[] as $n ([]; if index($n) then . else . + [$n] end) else error("bad") end' 2>/dev/null)" || die "$2 takes note or lesson numbers, comma separated" 2
    printf '%s\n' "$out"
}

# pr_state URL -> OPEN, CLOSED or MERGED; 1 when gh cannot tell (gh's message on stderr). A MERGED
# in the facts cache of a repository with lanes is final; anything else is read with gh.
pr_state() {
    local s="" r
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        s="$(gh_cache_pr "$r" "$1" | jq -r 'select(.state == "MERGED") | .state' 2>/dev/null)"
        [ -z "$s" ] || { printf '%s\n' "$s"; return 0; }
    done < <(lane_repos)
    gh_installed || return 1
    gh_read "$(pwd)" pr view "$1" --json state || { printf '%s\n' "$GH_ERR" >&2; return 1; }
    s="$(jq -r '.state // empty' <<<"$GH_OUT" 2>/dev/null)"
    [ -n "$s" ] || return 1
    printf '%s\n' "$s"
}

TMP=""
cleanup_tmp() { [ -z "$TMP" ] || rm -f "$TMP"; unlock; }
trap cleanup_tmp EXIT

# lane_marked: 0 when --lane names a lane with a data mark (references/data-rules.md, "Leak guards")
lane_marked() {
    local f
    [ -n "$lane" ] || return 1
    f="$( (lane_file "${repo:-$(pwd)}" "$lane") 2>/dev/null)" || return 1
    [ -f "$f" ] && [ -n "$(yq -r '(.data.tags // []) | join(",")' "$f" 2>/dev/null)" ]
}

case "$cmd" in
state) printf 'FEEDBACK %s (%s)\n' "$(loop_state)" "$session" ;;
add)
    [ -n "$text" ] || usage "feedback.sh add --text T [--target plugin|repo] [--from WHO] [--lane L] [--node N] [--repo DIR]"
    ! lane_marked || die "PROTECTED LANE: lane $lane has a data mark (data rules); the feedback loop takes no note of it" 4
    [ "$(loop_state)" = on ] || die "FEEDBACK OFF: the feedback loop is off for session $session; turn it on with the feedback-loop skill (session.sh set --key feedback --value on)" 4
    ! looks_secret "$text" || die "SECRET: that looks like a token, key or password; it is never stored." 2
    need_repo_target
    if [ -n "$repo" ]; then repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2; fi
    update '.next_id as $id | .next_id += 1
            | .notes += [{id: $id, target: $tg, from: $from, text: $t, at: $now}
                         + (if $lane != "" then {lane: $lane} else {} end)
                         + (if $node != "" then {node: $node} else {} end)
                         + (if $repo != "" then {repo: $repo} else {} end)]' \
        --arg tg "$target" --arg from "$from" --arg t "$text" --arg lane "$lane" --arg node "$node" --arg repo "$repo"
    printf 'ADDED note %s\n' "$(jq -r '.notes[-1].id' <<<"$OUT")" ;;
due)
    [ -n "$lane" ] || usage "feedback.sh due --lane L"
    [ "$(loop_state)" = on ] || exit 1
    ! lane_marked || exit 1
    # the orchestrator's note counts also when it names itself by its session or orchestrator name
    orch="$(yq -r '.orchestrator // ""' "$sfile" 2>/dev/null)"
    has="$(jq -r --arg l "$lane" --arg s "$session" --arg o "${orch:-$session}" '[.notes // [] | .[] | select(.lane == $l and (.from | IN("orchestrator", $s, $o)))] | length' <<<"$(fb_json)")"
    [ "${has:-0}" -eq 0 ] || exit 1
    printf 'FEEDBACK %s (the feedback loop is on: before cleanup, ask the lane'"'"'s live agents how the whole flow and the repository'"'"'s documentation could have been better, then write your own note: feedback.sh add --from orchestrator --lane %s [--target repo --repo R] --text ...)\n' "$lane" "$lane" ;;
lesson)
    [ -n "$text" ] || usage "feedback.sh lesson --text T --from-note ID[,ID]... [--target plugin|repo] [--repo DIR]... [--deny WORD]..."
    [ "$(loop_state)" = on ] || die "FEEDBACK OFF: the feedback loop is off for session $session" 4
    notes="$(ids_json "$from_notes" --from-note)" || exit 2
    [ "$notes" != "[]" ] || die "a lesson names the notes that support it: --from-note ID[,ID]... (feedback.sh show lists them; add the note first when there is none)" 2
    unknown="$(jq -r --argjson ids "$notes" '$ids - [.notes // [] | .[].id] | map(tostring) | join(", ")' <<<"$(fb_json)")"
    [ -z "$unknown" ] || die "NO NOTE with id $unknown (feedback.sh show lists the notes)" 6
    need_repo_target
    [ "$target" = plugin ] || strict=1
    TMP="$(mktemp)"
    printf '%s\n' "$text" >"$TMP"
    strip=0
    sanitize "$TMP" >/dev/null || exit 3
    rm -f "$TMP"; TMP=""
    update '.next_id as $id | .next_id += 1
            | ([$an[] | select(.id as $n | $ids | index($n)) | .lane // empty] | reduce .[] as $l ([]; if index($l) then . else . + [$l] end)) as $lanes
            | .lessons += [{id: $id, target: $tg, text: $t, at: $now, notes: $ids, lanes: $lanes} + (if $tg == "repo" then {repo: $rp} else {} end)]' \
        --arg t "$text" --arg tg "$target" --arg rp "$repo" --argjson ids "$notes" --slurpfile an <(fb_json | jq -c '.notes[]')
    printf 'ADDED lesson %s (%s; support: %s lane(s), %s note(s))\n' "$(yq -r '.lessons[-1].id' "$file")" "$target" \
        "$(yq -r '.lessons[-1].lanes | length' "$file")" "$(yq -r '.lessons[-1].notes | length' "$file")" ;;
lessons)
    need_repo_target
    jq -r --arg tg "$target" --arg rp "$repo" --argjson support "$support" "$MINE$OPEN$SUPPORT"'
        [.lessons // [] | .[] | select(isopen) | select(mine)]
        | if length == 0 then "(no open lessons)" else .[]
            | if $support == 1 then "- #\(.id) " + (.text | gsub("\n"; " ")) + " [support: " + support + "]"
              else "- " + (.text | gsub("\n"; " ")) end end' <<<"$(fb_json)" ;;
proposed)
    if [ -z "$ref" ] || { [ -z "$id" ] && [ "$all" -eq 0 ]; }; then usage "feedback.sh proposed (--id N[,N] | --all) --ref URL [--target plugin|repo --repo DIR]"; fi
    [ -f "$file" ] || die "NO FEEDBACK for session $session" 6
    ! looks_secret "$ref" || die "SECRET: that looks like a token, key or password; it is never stored." 2
    [ "$all" -eq 0 ] || need_repo_target
    ids="$(ids_json "$id" --id)" || exit 2
    sel="$MINE$OPEN"'def picked: isopen and (if $all == 1 then mine else (.id as $n | $ids | index($n)) != null end); '
    hit="$(jq -r --argjson ids "$ids" --argjson all "$all" --arg tg "$target" --arg rp "$repo" "$sel"'[.lessons // [] | .[] | select(picked)] | length' <<<"$(fb_json)")"
    [ "${hit:-0}" -gt 0 ] || die "NO OPEN LESSON${id:+ with id $id}" 6
    [ "$all" -eq 1 ] || [ "$hit" -eq "$(jq length <<<"$ids")" ] || die "NO OPEN LESSON for some of $id; nothing was marked" 6
    update "$sel"'.lessons |= map(if picked then .pr = $ref | .pr_at = $now else . end)' \
        --argjson ids "$ids" --argjson all "$all" --arg ref "$ref" --arg tg "$target" --arg rp "$repo"
    printf 'PROPOSED %s lesson(s) in %s (feedback.sh used --ref %s once it merged)\n' "$hit" "$ref" "$ref" ;;
used | reopen)
    [ -n "$ref" ] || usage "feedback.sh $cmd --ref URL"
    [ -f "$file" ] || die "NO FEEDBACK for session $session" 6
    ! looks_secret "$ref$text" || die "SECRET: that looks like a token, key or password; it is never stored." 2
    ids="$(ids_json "$id" --id)" || exit 2
    sel='def picked: .used == null and .pr == $ref and (($ids | length) == 0 or ((.id as $n | $ids | index($n)) != null)); '
    hit="$(jq -r --argjson ids "$ids" --arg ref "$ref" "$sel"'[.lessons // [] | .[] | select(picked)] | length' <<<"$(fb_json)")"
    [ "${hit:-0}" -gt 0 ] || die "NO LESSON waiting in $ref (feedback.sh proposed --ref marks the lessons of a pull request first)" 6
    if [ "$cmd" = used ]; then
        if [ "$user_merged" -eq 0 ]; then
            state="$(pr_state "$ref")" || die "CANNOT VERIFY: gh cannot say whether $ref merged; the lessons stay in the pull request. Only when the user said it merged: --user-confirmed-merge" 7
            [ "$state" = MERGED ] || die "NOT MERGED: $ref is $state; a lesson is used only after its pull request merged (closed unmerged: feedback.sh reopen --ref)" 7
        fi
        update "$sel"'.lessons |= map(if picked then .used = $ref | .used_at = $now else . end)' --argjson ids "$ids" --arg ref "$ref"
        printf 'USED %s lesson(s)\n' "$hit"
    else
        [ "$(pr_state "$ref")" != MERGED ] || die "MERGED: $ref merged; its lessons are used, not reopened (feedback.sh used --ref)" 7
        update "$sel"'.lessons |= map(if picked then .rejected += [{ref: $ref, reason: $reason, at: $now}] | del(.pr, .pr_at) else . end)' \
            --argjson ids "$ids" --arg ref "$ref" --arg reason "$text"
        printf 'REOPENED %s lesson(s)\n' "$hit"
    fi ;;
show)
    if [ "$as_json" -eq 1 ]; then fb_json; else
        printf 'FEEDBACK %s (%s): %s\n' "$(loop_state)" "$session" "$file"
        jq -r "$SUPPORT"'def where: if (.target // "plugin") == "repo" then "repo \(.repo // "?")" else "plugin" end;
               "NOTES (raw: never leave this folder)",
               (.notes // [] | if length == 0 then "  (none)" else .[] | "  #\(.id) [\(where)] \(.from)" + (if .lane then " lane \(.lane)" else "" end) + (if .node then "/\(.node)" else "" end) + ": \(.text | gsub("\n"; " "))" end),
               (.lessons // [] | group_by(where)[] | "LESSONS for " + (.[0] | if (.target // "plugin") == "repo" then "repository \(.repo)" else "the plugin" end) + " (sanitised)",
                 (.[] | "  #\(.id) " + (if .used then "[used: \(.used)] " elif .pr then "[in pull request: \(.pr)] " else "" end) + (.text | gsub("\n"; " ")) + " [support: " + support + "]"))' <<<"$(fb_json)"
    fi ;;
path) printf '%s\n' "$file" ;;
sanitize)
    TMP="$(mktemp)"
    if [ "${#files[@]}" -gt 0 ]; then
        for f in ${files[@]+"${files[@]}"}; do
            [ -f "$f" ] || die "no such file: $f" 2
            cat "$f" >>"$TMP"
            [ -z "$(tail -c1 "$f")" ] || printf '\n' >>"$TMP"
        done
    else
        cat >"$TMP"
    fi
    sanitize "$TMP" ;;
*) usage "$USAGE" ;;
esac
