#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# done.sh -- the definition of done at its levels (src/defn.sh holds the rules).
# Usage:
#   done.sh show [--repo DIR]                          the level in force, its file, the definition:
#       DEFINITION <repo|team|user|pattern> <path|->, then the file's YAML (PROBLEM when broken)
#   done.sh set --level session|repo|team|user --file F [--confirm] [--repo DIR]   validate, then write the
#       level's file (team: only with --confirm, after the user's second yes; the user commits it)
#   done.sh reapply --lane L --words WORDS [--file F]    an open lane takes the definition in force (or F), only on the
#       user's word, with AFK on and off. WORDS: only words from a message of the user, exactly, never words that the
#       orchestrator wrote or changed; a lane note keeps them with the time. Refused in a tick and in a lane agent
#   done.sh clear --level session|repo|team|user [--repo DIR]  remove that level's file
# A lane copies the definition once, at lane.sh new (--definition FILE|none for the lane level).
# Exit codes: 0 ok, 2 usage, 6 a PROBLEM (an invalid definition, or not a git repository).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/gh.sh
. "$HERE/src/gh.sh"
# shellcheck source=src/defn.sh
. "$HERE/src/defn.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="done.sh show [--repo DIR] | reapply --lane L --words WORDS [--file F] | ready --lane L | set --level session|repo|team|user --file F [--confirm] [--repo DIR] | clear --level session|repo|team|user [--repo DIR]"
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
repo="$(pwd)" level="" file="" confirm=0 lane="" words=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --level) need_value "$1" $#; level="$2"; shift 2 ;;
        --file) need_value "$1" $#; file="$2"; shift 2 ;;
        --words) need_value "$1" $#; words="$2"; shift 2 ;;
        --confirm) confirm=1; shift ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq git
git -C "$repo" rev-parse --git-common-dir >/dev/null 2>&1 || die "PROBLEM repo $repo: not a git repository" 6
repo="$(cd "$repo" && pwd)"

case "$cmd" in
show)
    read -r lv path <<<"$(defn_level "$repo")"
    printf 'DEFINITION %s %s\n' "$lv" "$path"
    [ "$lv" = pattern ] || { d="$(defn_read "$lv" "$path")" || { printf '%s\n' "$d"; exit 6; }; yq -P '.' "$path"; } ;;
set)
    case "$level" in session | repo | team | user) ;; *) usage "$USAGE" ;; esac
    [ -f "$file" ] || die "NO FILE: $file" 2
    [ "$level" != team ] || [ "$confirm" -eq 1 ] || die "the team level is committed for everyone: ask the user a second time, then pass --confirm" 2
    d="$(defn_read "$level" "$file")" || { case "$d" in *SECRET*) die "SECRET: a custom text looks like a token, key or password; it is never stored" 6 ;; esac; die "$d" 6; }
    path="$(defn_path "$level" "$repo")" || die "PROBLEM $level: no path" 6
    mkdir -p "$(dirname "$path")"
    yq -P '.' <<<"$d" >"$path.$$" && mv "$path.$$" "$path"
    printf 'SET %s %s\n' "$level" "$path" ;;
clear)
    case "$level" in session | repo | team | user) ;; *) usage "$USAGE" ;; esac
    path="$(defn_path "$level" "$repo")" || die "PROBLEM $level: no path" 6
    rm -f "$path"
    printf 'CLEARED %s %s\n' "$level" "$path" ;;
reapply)
    [ -n "$lane" ] || usage "$USAGE"
    [ -z "${HERDR_GRAPH_IN_TICK:-}" ] || die "REFUSED: a definition is reapplied only by the user, never by the engine" 6
    [ "${HERDR_GRAPH_LANE_AGENT:-}" != 1 ] || die "REFUSED: --words is the user's word, never a lane agent's" 6
    [ -n "$words" ] || die "NO WORDS: a definition is reapplied only on the user's word: --words \"<their words, from their message>\"" 6
    ! looks_secret "$words" || die "SECRET: that looks like a token, key or password; it is never stored" 2
    f="$(lane_file "$repo" "$lane")"
    [ -f "$f" ] || die "NO LANE: $lane" 6
    st="$(yq -r '.state // ""' "$f")"
    if [ "$st" = "done" ] && yq -e '.facts.pr.state == "OPEN"' "$f" >/dev/null 2>&1; then
        die "REFUSED: lane $lane is done; to merge its open pull request on the user's word: merge.sh run --lane $lane --words \"<the user's words>\"" 6
    fi
    case "$st" in merged | done | closed) die "REFUSED: lane $lane is $st: settled is final" 6 ;; esac
    pj="$(yq -o=json '.' "$f" | jq -c '{nodes: .graph, done: .done}')"
    d="$(defn_resolve "$repo" "$file" "$pj")" || die "$d" 6
    bash "$HERE/lane.sh" reapply --repo "$repo" --lane "$lane" --value "$d" >/dev/null || exit $?
    bash "$HERE/lane.sh" note --repo "$repo" --lane "$lane" --text "definition reapplied on the user's word: $words" >/dev/null || true
    printf 'REAPPLIED %s %s -> %s\n' "$lane" "$(yq -r '.definition_from // "pattern"' "$f")" "$(jq -r .from <<<"$d")" ;;
ready)
    [ -n "$lane" ] || usage "$USAGE"
    f="$(lane_file "$repo" "$lane")"
    [ -f "$f" ] || die "NO LANE: $lane" 6
    url="$(yq -r '.facts.pr.url // ""' "$f")"
    [ -n "$url" ] && [ "$(yq -r '.facts.pr.error // ""' "$f")" = "" ] && [ "$(yq -r '.facts.pr.state // ""' "$f")" = OPEN ] ||
        die "NOT READY: the lane's own pull request is not verified open" 6
    [ "$(yq -r '.facts.pr.isDraft // false' "$f")" = true ] || { echo "READY ALREADY $url"; exit 0; }
    sess="$(lane_session "" "$(yq -r '.owner // ""' "$f")")"
    if [ "$(yq -r '.definition_from // ""' "$f")" = team ]; then
        case "$(automerge_state "$sess" "$repo" "$lane")" in on*) ;; *) die "WAIT mark ready: waits for the user (a team definition acts only while auto-merge is on)" 6 ;; esac
    fi
    gh_read "$repo" pr ready "$url" || die "NOT READY: gh pr ready $url failed: $GH_ERR" 1
    # the cache knows at once: the next tick does not mark it ready again before the next fetch
    gh_cache_patch "$repo" "$url" '{"isDraft": false}'
    bash "$HERE/decide.sh" add --by engine --session "$sess" --class pr-ready --lane "$lane" --repo "$repo" \
        --what "marked $url ready" --why "the definition asks for pr: $(yq -r .definition.pr "$f"); its gates and reviews passed" \
        --source "definition ($(yq -r .definition_from "$f"))" --reversible yes --undo "gh pr ready --undo $url" >/dev/null 2>&1 || true
    echo "MARKED READY $url" ;;
*) usage "$USAGE" ;;
esac
