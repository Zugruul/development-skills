#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# done.sh -- the definition of done at its levels (src/defn.sh holds the rules).
# Usage:
#   done.sh show [--repo DIR]                          the level in force, its file, the definition:
#       DEFINITION <repo|team|user|pattern> <path|->, then the file's YAML (PROBLEM when broken)
#   done.sh set --level repo|team|user --file F [--confirm] [--repo DIR]   validate, then write the
#       level's file (team: only with --confirm, after the user's second yes; the user commits it)
#   done.sh clear --level repo|team|user [--repo DIR]  remove that level's file
# A lane copies the definition once, at lane.sh new (--definition FILE|none for the lane level).
# Exit codes: 0 ok, 2 usage, 6 a PROBLEM (an invalid definition, or not a git repository).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/defn.sh
. "$HERE/src/defn.sh"

USAGE="done.sh show [--repo DIR] | set --level repo|team|user --file F [--confirm] [--repo DIR] | clear --level repo|team|user [--repo DIR]"
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
repo="$(pwd)" level="" file="" confirm=0
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --level) need_value "$1" $#; level="$2"; shift 2 ;;
        --file) need_value "$1" $#; file="$2"; shift 2 ;;
        --confirm) confirm=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq git
git -C "$repo" rev-parse --git-common-dir >/dev/null 2>&1 || die "PROBLEM repo $repo: not a git repository" 6

case "$cmd" in
show)
    read -r lv path <<<"$(defn_level "$repo")"
    printf 'DEFINITION %s %s\n' "$lv" "$path"
    [ "$lv" = pattern ] || { d="$(defn_read "$lv" "$path")" || { printf '%s\n' "$d"; exit 6; }; yq -P '.' "$path"; } ;;
set)
    case "$level" in repo | team | user) ;; *) usage "$USAGE" ;; esac
    [ -f "$file" ] || die "NO FILE: $file" 2
    [ "$level" != team ] || [ "$confirm" -eq 1 ] || die "the team level is committed for everyone: ask the user a second time, then pass --confirm" 2
    d="$(defn_read "$level" "$file")" || { case "$d" in *SECRET*) die "SECRET: a custom text looks like a token, key or password; it is never stored" 6 ;; esac; die "$d" 6; }
    path="$(defn_path "$level" "$repo")" || die "PROBLEM $level: no path" 6
    mkdir -p "$(dirname "$path")"
    yq -P '.' <<<"$d" >"$path.$$" && mv "$path.$$" "$path"
    printf 'SET %s %s\n' "$level" "$path" ;;
clear)
    case "$level" in repo | team | user) ;; *) usage "$USAGE" ;; esac
    path="$(defn_path "$level" "$repo")" || die "PROBLEM $level: no path" 6
    rm -f "$path"
    printf 'CLEARED %s %s\n' "$level" "$path" ;;
*) usage "$USAGE" ;;
esac
