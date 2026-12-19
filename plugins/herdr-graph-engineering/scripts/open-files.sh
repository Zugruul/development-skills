#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# open-files.sh -- opens the files a question is about (references/file-refs.md): the one opener of the
# panel's [open] buttons and of the orchestrator, which shows the files before it asks.
# Usage:
#   open-files.sh open [--folder] PATH...   each path in the right program, one line each on stdout:
#       OPENED PATH, or NOT OPENED PATH: why. --folder: the folder of each file instead, each once
#   open-files.sh show (--lane L [--repo DIR] (--id N | --node N) | [--session S] --id N) [--yes]
#       the files of one NEEDS YOU item: a lane's question, an agent's live ask (--node), a session need.
#       One line per file, FILE <label or -> <path>, for the question text, then
#       OPENED ...   it opened them: auto-open-files is on (the default) and they are at most 4
#       OFFER <n> ...  it opened none: offer them to the user, and on their yes run it again with --yes
#       NOT SHOWN: AFK is on ...   nothing opens while AFK is on, also with --yes
#       NO FILES    the item names none
#       --yes: the user asked for them: all of them, or only their folders when they are more than 12
# What opens what (src/files.sh file_class): an image, a PDF, an HTML file in the default viewer; text and
# code in the text editor (linux: the default program of its type); a folder in the file manager. A script, a
# program, a shortcut, an installer or a file of unknown type never opens: its folder is offered.
#   system   viewer, file manager   text editor
#   linux    xdg-open               xdg-open
#   macos    open, Finder           open -t       (a folder that may be a package is shown in Finder)
#   wsl      explorer.exe           notepad.exe   (with the Windows path, wslpath -w)
#   windows  explorer.exe           notepad.exe   (with the Windows path, cygpath -w)
# HERDR_GRAPH_EDITOR names another text editor (one program, no arguments, with a window of its own);
# HERDR_GRAPH_OPEN_CMD is the opener of everything when it is set. Under the tests the real openers are refused.
# Nothing opens when this script does not run for the user in Herdr, or above the limit of src/common.sh
# open_guard: then each line says NOT OPENED PATH: why. One call is one action, also with several files.
# Exit codes: 0 opened (show: also offered or not shown), 1 one or more did not open, 2 usage, 6 no such item.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/files.sh
. "$HERE/src/files.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="open-files.sh open [--folder] PATH... | show (--lane L [--repo DIR] (--id N | --node N) | [--session S] --id N) [--yes]"
SYS="$(file_system)"

# native_path PATH: the path as a Windows program takes it
native_path() {
    case "$SYS" in
        wsl) wslpath -w "$1" 2>/dev/null ;;
        windows) cygpath -w "$1" 2>/dev/null ;;
        *) printf '%s\n' "$1" ;;
    esac
}

# a Windows program by name, also when WSL does not add the Windows folders to PATH
win_tool() {
    if command -v "$1" >/dev/null 2>&1; then printf '%s\n' "$1"
    elif [ "$SYS" = wsl ] && [ -x "/mnt/c/Windows/$1" ]; then printf '/mnt/c/Windows/%s\n' "$1"
    else printf '%s\n' "$1"; fi
}

# start_opener PROGRAM ARG...: run it detached. An exit other than 0 within 2 seconds is a failure (its
# reason in $why); still running after that, it has started. explorer.exe ends with 1 also when it opened.
start_opener() {
    local prog="$1" err pid rc=0 i=0 said
    why=""
    command -v "$prog" >/dev/null 2>&1 || { why="$prog not found"; return 1; }
    err="$(mktemp)" || { why="no temporary file"; return 1; }
    nohup "$@" </dev/null >/dev/null 2>"$err" &
    pid=$!
    while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 20 ]; do sleep 0.1; i=$((i + 1)); done
    if ! kill -0 "$pid" 2>/dev/null; then
        wait "$pid" 2>/dev/null; rc=$?
        case "${prog##*/}" in explorer.exe) [ "$rc" -ne 1 ] || rc=0 ;; esac
        [ "$rc" -eq 0 ] || {
            said="$(LC_ALL=C tr -d '\000-\010\013-\037' <"$err" | grep -v '^nohup: ' | tail -1 | cut -c1-200)"
            why="${prog##*/} failed (exit $rc)${said:+: $said}"
        }
    fi
    rm -f "${err:?}"
    [ "$rc" -eq 0 ]
}

# guard_call PATH...: the guard of the openers (src/common.sh open_guard), once for this call: a button that
# opens several files is one action. Its refusal goes in $refused, which each path's line then says
refused=""
guard_call() { open_guard "files: $*" || refused="$OPEN_WHY"; }

# open_path PATH: one path, resolved, in the program of its class; its line on stdout
open_path() {
    local p="$1" class real native why="" package=""
    [[ "$p" == /* || "$p" =~ ^[A-Za-z]:[/\\] ]] || { printf 'NOT OPENED %s: not a path\n' "$(printf '%s' "$p" | tr -d '[:cntrl:]')"; return 1; }
    class="$(file_class "$p")"
    case "$class" in
        none*) printf 'NOT OPENED %s: %s\n' "$p" "${class#none }"; return 1 ;;
        blocked*) printf 'NOT OPENED %s: %s; open its folder instead\n' "$p" "${class#blocked }"; return 1 ;;
    esac
    # the file itself, never a link to it: what was checked is what opens
    real="$(file_real "$p")"
    [ -z "$refused" ] || { printf 'NOT OPENED %s: %s\n' "$p" "$refused"; return 1; }
    if [ -n "${HERDR_GRAPH_OPEN_CMD:-}" ]; then
        # shellcheck disable=SC2086  # a program with its arguments, as open_in_browser takes it
        if $HERDR_GRAPH_OPEN_CMD "$real" </dev/null >/dev/null 2>&1; then printf 'OPENED %s\n' "$p"; return 0; fi
        printf 'NOT OPENED %s: HERDR_GRAPH_OPEN_CMD failed\n' "$p"; return 1
    fi
    if [ -n "${HERDR_GRAPH_TEST_RUN:-}" ]; then
        printf 'REAL OPENER refused under the tests: %s\n' "$p" >>"${HERDR_GRAPH_REAL_OPENER_LOG:-/dev/null}" 2>/dev/null
        printf 'NOT OPENED %s: no real opener under the tests (set HERDR_GRAPH_OPEN_CMD)\n' "$p"; return 1
    fi
    native="$(native_path "$real")"
    [ -n "$native" ] || { printf 'NOT OPENED %s: no Windows path for it\n' "$p"; return 1; }
    if [ "$class" = text ] && [ -n "${HERDR_GRAPH_EDITOR:-}" ]; then
        # a Windows editor takes the Windows path; any other one the path of this system
        case "$HERDR_GRAPH_EDITOR" in *.exe) ;; *) native="$real" ;; esac
        start_opener "$HERDR_GRAPH_EDITOR" "$native"
    else
        case "$SYS:$class" in
            macos:text) start_opener open -t "$native" ;;
            macos:folder)
                # a package is a folder that its application opens: Finder shows it instead
                case "${native##*/}" in *.*) package=1 ;; *) [ ! -e "$native/Contents" ] || package=1 ;; esac
                if [ -n "$package" ]; then start_opener open -R "$native"; else start_opener open -a Finder "$native"; fi ;;
            macos:*) start_opener open "$native" ;;
            linux:*) start_opener xdg-open "$native" ;;
            *:text) start_opener "$(win_tool notepad.exe)" "$native" ;;
            *) start_opener "$(win_tool explorer.exe)" "$native" ;;
        esac
    fi || { printf 'NOT OPENED %s: %s\n' "$p" "$why"; return 1; }
    printf 'OPENED %s\n' "$p"
}

# folder_of PATH: the path when it is a folder that opens, else the folder it is in
folder_of() {
    if [ "$(file_class "$1")" = folder ]; then printf '%s\n' "$1"; else dirname "$1"; fi
}

# open_list: each path of stdin once; 1 when one did not open
open_list() {
    local p rc=0
    while IFS= read -r p; do
        [ -n "$p" ] || continue
        open_path "$p" </dev/null || rc=1
    done < <(awk '!seen[$0]++')
    return "$rc"
}

cmd="${1:-}"
[ $# -eq 0 ] || shift
repo="$(pwd)" lane="" node="" id="" session="" yes=0 folder=0 paths=()
while [ $# -gt 0 ]; do
    case "$cmd:$1" in
        open:--folder) folder=1; shift ;;
        open:--) shift; paths+=(${1+"$@"}); break ;;
        open:-*) usage "$USAGE" ;;
        open:*) paths+=("$1"); shift ;;
        show:--repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        show:--lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        show:--node) need_value "$1" $#; node="$2"; shift 2 ;;
        show:--id) need_value "$1" $#; id="$2"; shift 2 ;;
        show:--session) need_value "$1" $#; session="$2"; shift 2 ;;
        show:--yes) yes=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq

case "$cmd" in
open)
    [ "${#paths[@]}" -gt 0 ] || usage "$USAGE"
    rc=0
    guard_call "$folder" ${paths[@]+"${paths[@]}"}
    if [ "$folder" -eq 1 ]; then
        for p in ${paths[@]+"${paths[@]}"}; do folder_of "$p"; done | open_list || rc=1
    else
        for p in ${paths[@]+"${paths[@]}"}; do open_path "$p" || rc=1; done
    fi
    exit "$rc" ;;
show)
    require_tools yq git
    if [ -n "$lane" ]; then
        repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2
        f="$(lane_file "$repo" "$lane")"
        [ -f "$f" ] || die "NO LANE: $lane" 6
        l="$(read_json "$f")"
        session="$(lane_session "$session" "$(jq -r '.owner // ""' <<<"$l")")"
        if [ -n "$id" ]; then item="$(jq -c --arg i "$id" '[(.questions // [])[] | select((.id | tostring) == $i and .answer == null)][0] // empty' <<<"$l")"
        elif [ -n "$node" ]; then item="$(jq -c --arg l "$lane" --arg n "$node" '[.[]? | select(.lane == $l) | (.asks // [])[] | select(.node == $n)][0] // empty' "$(lane_dir "$repo")/view.json" 2>/dev/null)"
        else usage "$USAGE"; fi
    else
        [ -n "$id" ] || usage "$USAGE"
        session="${session:-graph}" repo=""
        item="$(session_json "$session" | jq -c --arg i "$id" '[(.needs // [])[] | select((.id | tostring) == $i)][0] // empty')"
    fi
    [ -n "$item" ] || die "NO ITEM: nothing waits there with that id or node" 6
    n="$(jq '(.files // []) | length' <<<"$item")"
    [ "$n" -gt 0 ] || { echo "NO FILES"; exit 0; }
    jq -r '.files[] | "FILE \(.label // "-") \(.path)"' <<<"$item"
    word=files; [ "$n" -ne 1 ] || word='file'
    if [ "$(afk_json "$session" | jq -r .state)" = on ]; then echo "NOT SHOWN: AFK is on; the item waits under NEEDS YOU with its open buttons"; exit 0; fi
    if [ "$yes" -eq 0 ]; then
        st="$(autoopenfiles_state "$session" "$repo" "$lane")"
        case "$st" in
            on*) [ "$n" -le "$FILES_SHOW" ] || { echo "OFFER $n $word: more than $FILES_SHOW open only on the user's yes; then run this again with --yes"; exit 0; } ;;
            *) echo "OFFER $n $word: auto-open-files is $st; on the user's yes run this again with --yes"; exit 0 ;;
        esac
    fi
    rc=0
    guard_call "$(jq -r '.files[].path' <<<"$item")"
    if [ "$n" -gt "$FILES_ALL" ]; then
        while IFS= read -r p; do folder_of "$p"; done < <(jq -r '.files[].path' <<<"$item") | open_list || rc=1
    else
        # a file that never opens: its folder, so the user sees where it is
        while IFS= read -r p; do case "$(file_class "$p")" in blocked*) folder_of "$p" ;; *) printf '%s\n' "$p" ;; esac; done < <(jq -r '.files[].path' <<<"$item") | open_list || rc=1
    fi
    exit "$rc" ;;
*) usage "$USAGE" ;;
esac
