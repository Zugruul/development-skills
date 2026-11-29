#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# restore.sh -- bring a closed lane back to DONE with its worktree and its agent.
# Usage: restore.sh --lane L [--repo DIR]
#   1. lane.sh restore: the record, with its last status.
#   2. The worktree: opened when the kept branch still has one, else made again from the kept
#      branch (herdr worktree create, at its old path when known). The restored lane is kept
#      (cleanup=declined), so neither a sweep nor auto-close removes it again (cleanup.sh reopen).
#   3. The agent: the last node's one, started from its recorded kind and session id
#      (lane.sh agents) in the new workspace, resuming its chat.
# A lane with no kept branch, or an adopted one, gets its record back only. Prints RESTORED,
# WORKTREE <path> <workspace>, and AGENT <name> or AGENT NOT RESTORED: <why>.
# Exit codes: 0 ok, 1 the worktree could not be made (the record is restored), 2 usage, 6 not closed.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"

USAGE="restore.sh --lane L [--repo DIR]"
repo="$(pwd)" lane=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$lane" ] || usage "$USAGE"
require_tools jq yq git
repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2
lane_sh() { bash "$HERE/lane.sh" "$@" --repo "$repo" --lane "$lane" >/dev/null; }

bash "$HERE/lane.sh" restore --repo "$repo" --lane "$lane" || exit $?
file="$(lane_file "$repo" "$lane")"
lj="$(read_json "$file")" || die "could not read $file"
br="$(jq -r '.branch // ""' <<<"$lj")"
record_only() { printf 'RECORD ONLY: %s\n' "$1"; exit 0; }
[ "$(jq -r '.adopted // false' <<<"$lj")" != true ] || record_only "an adopted lane's checkout was never the graph's"
if [ -z "$br" ] || ! git -C "$repo" rev-parse --verify -q "refs/heads/$br" >/dev/null; then record_only "no kept branch"; fi
command -v herdr >/dev/null 2>&1 || record_only "herdr is not available"

co="$(git -C "$repo" worktree list --porcelain | awk -v b="branch refs/heads/$br" '/^worktree / {p = substr($0, 10)} $0 == b {print p; exit}')"
if [ -n "$co" ] && [ -d "$co" ]; then
    out="$(herdr worktree open --cwd "$repo" --path "$co" --label "$lane" --no-focus 2>&1)" || die "WORKTREE NOT RESTORED: herdr worktree open $co failed: $out"
else
    old="$(jq -r '.cleanup_offer.path // ([(.agents // {})[] | .cwd // empty] | last) // ""' <<<"$lj")"
    pathargs=()
    [ -z "$old" ] || pathargs=(--path "$old")
    git -C "$repo" worktree prune 2>/dev/null
    out="$(herdr worktree create --cwd "$repo" --branch "$br" ${pathargs[@]+"${pathargs[@]}"} --label "$lane" --no-focus 2>&1)" ||
        die "WORKTREE NOT RESTORED: herdr worktree create for branch $br failed: $out"
    co="$(git -C "$repo" worktree list --porcelain | awk -v b="branch refs/heads/$br" '/^worktree / {p = substr($0, 10)} $0 == b {print p; exit}')"
fi
ws="$(jq -r '.result.workspace.workspace_id // ""' <<<"$out" 2>/dev/null)"
pane="$(jq -r '.result.root_pane.pane_id // ""' <<<"$out" 2>/dev/null)"
[ -z "$ws" ] || lane_sh set --key workspace --value "$ws" || exit 1
lane_sh set --key cleanup --value declined || exit 1
# restored to DONE: no agent counts as undisposed until a node runs again
if [ "$(jq -r .status <<<"$lj")" = "done" ] && [ "$(jq -r '.disposed.at // ""' <<<"$lj")" = "" ]; then
    lane_sh disposed --value user || exit 1
fi
printf 'WORKTREE %s %s\n' "$co" "${ws:-?}"

no_agent() { printf 'AGENT NOT RESTORED: %s\n' "$1"; exit 0; }
# the agent of the last node in graph order that has a recorded one
rec="$(jq -r '(.agents // {}) as $a | [(.graph | keys_unsorted[]) as $n | .nodes[$n].agent // empty | select($a[.] != null)] | last // empty
    | . as $name | [$name, ($a[$name].kind // ""), ($a[$name].session // "")] | @tsv' <<<"$lj")"
[ -n "$rec" ] || no_agent "no agent was recorded"
IFS=$'\t' read -r name kind sid <<<"$rec"
[ -n "$kind" ] && [ -n "$sid" ] || no_agent "no kind and session id recorded for $name"
case "$kind" in
    claude) args=(--resume "$sid") ;;
    codex) args=(resume "$sid") ;;
    opencode) args=(--session "$sid") ;;
    *) no_agent "no known way to resume a $kind agent (session id $sid)" ;;
esac
[ -n "$pane" ] || no_agent "herdr gave no pane; start it: herdr agent start $name --kind $kind --pane <pane> -- ${args[*]}"
herdr agent start "$name" --kind "$kind" --pane "$pane" -- "${args[@]}" >/dev/null 2>&1 ||
    no_agent "herdr agent start $name failed (kind $kind, session id $sid; read pane $pane)"
printf 'AGENT %s (%s, session %s)\n' "$name" "$kind" "$sid"
