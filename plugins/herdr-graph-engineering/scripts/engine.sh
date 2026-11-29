#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# engine.sh -- the one engine: it reconciles each lane's stored state with the facts, in
# priority then FIFO order, and writes view.json for the readers. It is the only code that
# decides a state move; lane.sh transition writes it (src/state.sh holds the table).
#
# Usage:
#   engine.sh tick [--lane L] [--repo DIR]... [--no-gh]
#       For each open lane (and each closed lane file not yet migrated): migrate a file without
#       .state, then apply every move the facts prove (at most 6 per lane), then print one line:
#         OK <lane> <shown>               nothing to do
#         DID <lane> <action>             the engine did it
#         WAIT <lane> <reason>            nothing it may do now
#       Last, it writes <lane folder>/view.json: one entry per lane {lane, root, state,
#       state_since, state_reason, paused, needs, shown}. A file it cannot parse is an entry
#       {lane, root, shown: "not migrated", error}.
#       Without --repo: every repository that may hold lanes (lane_repos), or the current one
#       with --lane.
#   engine.sh migrate [--repo DIR]...  map every lane file without .state, open and closed,
#       once; no gh, no herdr call (lane.sh migrate)
#   engine.sh pause|resume --lane L [--repo DIR] [--text WHY]   set or clear the user's pause
# Facts read now: the lane file (node states, status, questions). Every write goes through
# lane.sh with HERDR_GRAPH_IN_TICK=1, so the engine's own writes request no tick.
# jq programs are single-quoted on purpose: $names in them are jq variables.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/state.sh
. "$HERE/src/state.sh"

USAGE="engine.sh tick [--lane L] [--repo DIR]... [--no-gh] | migrate [--repo DIR]... | pause|resume --lane L [--repo DIR] [--text WHY]"
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
lane="" repos="" text="" no_gh=0
while [ $# -gt 0 ]; do
    case "$1" in
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repos="$repos
$2"; shift 2 ;;
        --text) need_value "$1" $#; text="$2"; shift 2 ;;
        --no-gh) no_gh=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq git
export HERDR_GRAPH_IN_TICK=1
[ "$no_gh" -eq 1 ] || true

lane_sh() { bash "$HERE/lane.sh" "$@"; }

# the repositories to read, one primary checkout per line
repo_list() {
    if [ -n "$repos" ]; then
        printf '%s\n' "$repos" | awk 'NF && !seen[$0]++' | while IFS= read -r r; do
            (cd "$r" 2>/dev/null && pwd)
        done
    elif [ -n "$lane" ]; then
        git rev-parse --show-toplevel 2>/dev/null
    else
        lane_repos
    fi
}

# migrate_dir DIR REPO: every lane file without .state in DIR (open) and DIR/closed
migrate_dir() {
    local d="$1" r="$2" f n
    for f in "$d"/*.yaml "$d"/closed/*.yaml; do
        [ -f "$f" ] || continue
        n="$(basename "$f" .yaml)"
        [ -z "$lane" ] || [ "$n" = "$lane" ] || continue
        [ -z "$(yq -r '.state // ""' "$f" 2>/dev/null)" ] || continue
        yq -e '.' "$f" >/dev/null 2>&1 || continue
        if [ "${f%/*}" = "$d" ]; then lane_sh migrate --repo "$r" --lane "$n"
        else lane_sh migrate --repo "$r" --lane "$n" --closed; fi
    done
}

# target LANE-JSON CLOSED: the state the facts prove now, or "" for no move
target() {
    jq -r --argjson closed "$2" "$STATE_JQ"'
        (.state // "") as $s
        | if $closed == 1 then "closed"
          elif .status == "done" then "done"
          elif $s == "merged" or $s == "done" then ""
          else node_state | if . == "done" then "" else . end end' <<<"$1"
}

# reconcile REPO DIR FILE CLOSED: the moves for one lane, then its line
reconcile() {
    local r="$1" d="$2" f="$3" c="$4" n lj to from moves=0 did=""
    n="$(basename "$f" .yaml)"
    while [ "$moves" -lt 6 ]; do
        lj="$(read_json "$f" 2>/dev/null)" || return 0
        from="$(jq -r '.state // ""' <<<"$lj")"
        to="$(target "$lj" "$c")"
        [ -n "$to" ] && [ "$to" != "$from" ] || break
        if [ "$c" -eq 1 ]; then
            lane_sh transition --repo "$r" --lane "$n" --closed --to "$to" --reason "the lane file is closed" >/dev/null || break
        else
            lane_sh transition --repo "$r" --lane "$n" --to "$to" --reason "$(reason_for "$lj" "$to")" >/dev/null || break
        fi
        did="$did${did:+, }$from -> $to"
        moves=$((moves + 1))
    done
    if [ -n "$did" ]; then printf 'DID %s state %s\n' "$n" "$did"
    elif [ "$c" -eq 0 ]; then printf 'OK %s %s\n' "$n" "$(read_json "$f" | jq -r "$STATE_JQ"' shown')"; fi
}

# reason_for LANE-JSON STATE: one line, the fact that proves the move
reason_for() {
    jq -r --arg to "$2" "$STATE_JQ"'
        if .status == "done" and $to == "done" then "recorded done"
        else (current // "") as $c
            | if $c == "" then "every node finished" else "current node \($c)" end end' <<<"$1"
}

# write_view DIR REPO: view.json for every lane file of the folder, written last
write_view() {
    local d="$1" r="$2" f entries="" e tmp
    for f in "$d"/*.yaml "$d"/closed/*.yaml; do
        [ -f "$f" ] || continue
        if e="$(read_json "$f" 2>/dev/null | jq -c --arg root "$r" "$STATE_JQ"'
                {lane, root: $root, state: (.state // ""), state_since: (.state_since // ""),
                 state_reason: (.state_reason // ""), paused: (.paused // null), needs: needs, shown: shown}' 2>/dev/null)" && [ -n "$e" ]; then
            :
        else
            e="$(jq -cn --arg l "$(basename "$f" .yaml)" --arg root "$r" --arg err "$(yq -e '.' "$f" 2>&1 >/dev/null | head -1)" \
                '{lane: $l, root: $root, shown: "not migrated", error: "not migrated: \($err)"}')"
        fi
        entries="$entries$e"$'\n'
    done
    tmp="$(mktemp "$d/view.json.XXXXXX")" || return 0
    if printf '%s' "$entries" | jq -cs '.' >"$tmp"; then mv "$tmp" "$d/view.json"; else rm -f "$tmp"; fi
}

# the open lanes of a folder in queue order: priority, then queued_at (else created), then name
ordered() {
    local d="$1" f
    for f in "$d"/*.yaml; do
        [ -f "$f" ] || continue
        [ -z "$lane" ] || [ "$(basename "$f" .yaml)" = "$lane" ] || continue
        yq -o=json '{"p": (.priority // ""), "q": (.queued_at // .created // ""), "n": .lane}' "$f" 2>/dev/null |
            jq -c --arg f "$f" '. + {f: $f}'
    done | jq -rs 'sort_by([({emergency: 0, high: 1, low: 3}[.p] // 2), .q, .n]) | .[].f'
}

tick() {
    local r d f
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        [ -d "$d" ] || continue
        migrate_dir "$d" "$r" >/dev/null
        while IFS= read -r f; do
            [ -n "$f" ] && [ -f "$f" ] || continue
            yq -e '.state' "$f" >/dev/null 2>&1 || continue
            reconcile "$r" "$d" "$f" 0
        done < <(ordered "$d")
        for f in "$d"/closed/*.yaml; do
            [ -f "$f" ] || continue
            [ -z "$lane" ] || [ "$(basename "$f" .yaml)" = "$lane" ] || continue
            [ "$(yq -r '.state // ""' "$f" 2>/dev/null)" != closed ] || continue
            reconcile "$r" "$d" "$f" 1
        done
        write_view "$d" "$r"
    done < <(repo_list)
}

case "$cmd" in
tick) tick ;;
migrate)
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        [ -d "$d" ] || continue
        migrate_dir "$d" "$r"
    done < <(if [ -n "$repos" ]; then repo_list; else git rev-parse --show-toplevel 2>/dev/null; fi) ;;
pause | resume)
    [ -n "$lane" ] || usage "engine.sh $cmd --lane L [--repo DIR] [--text WHY]"
    r="$(repo_list | head -1)"
    [ -n "$r" ] || die "no repository" 2
    lane_sh pause --repo "$r" --lane "$lane" --value "$cmd" ${text:+--text "$text"} || exit $?
    repos="$r"
    tick ;;
*) usage "$USAGE" ;;
esac
