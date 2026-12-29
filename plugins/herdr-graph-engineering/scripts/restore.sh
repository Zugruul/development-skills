#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# restore.sh -- bring a closed lane back, with its last status, its worktree and its agent.
# Usage: restore.sh --lane L [--repo DIR]
#   1. lane.sh restore: the record, with its last status (open with an unmet extra criterion).
#   2. The worktree: opened when the kept branch still has one, else made again from the kept
#      branch (herdr worktree create, at its old path when known). It never runs git worktree
#      prune: only git's record of this lane's missing checkout is removed, and not when it holds
#      files git did not write. A lane restored as done is paused ("restored by the user"), so
#      auto-close does not close it again until engine.sh resume. One restored as open goes on as
#      any open lane.

#   3. The agent: the last node's one, started from its recorded kind and session id
#      (lane.sh agents) in a new tab of the new workspace, made with the lane-agent mark
#      (HERDR_GRAPH_LANE_AGENT=1, as every lane agent), resuming its chat. A new pane answers
#      agent_pane_busy while its shell starts: retried every second, for up to
#      HERDR_GRAPH_RESTORE_WAIT seconds (default 30).
# Each create (worktree, or the workspace of an opened one, the agent's tab and the agent) is recorded in the lane's
# `owned` entries: the intent before the call, the ids after it (lane.sh own), so a close releases it.
# A lane with no kept branch, or an adopted one, gets its record back only. Prints RESTORED,
# WORKTREE <path> <workspace>, and AGENT <name> or AGENT NOT RESTORED: <why>.
# Exit codes: 0 ok, 1 the worktree could not be made (the record is restored), 2 usage, 6 not closed.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/agy.sh
. "$HERE/src/agy.sh"
# shellcheck source=src/agentcmd.sh
. "$HERE/src/agentcmd.sh"
# shellcheck source=src/proc.sh
. "$HERE/src/proc.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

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
repo="$(repo_or_home "$repo")"
lane_sh() { bash "$HERE/lane.sh" "$@" --repo "$repo" --lane "$lane" >/dev/null; }

bash "$HERE/lane.sh" restore --repo "$repo" --lane "$lane" || exit $?
file="$(lane_file "$repo" "$lane")"
lj="$(read_json "$file")" || die "could not read $file"
br="$(jq -r '.branch // ""' <<<"$lj")"
record_only() { printf 'RECORD ONLY: %s\n' "$1"; exit 0; }
[ "$(jq -r '.adopted // false' <<<"$lj")" != true ] || record_only "an adopted lane's checkout was never the graph's"
if [ -z "$br" ] || ! git -C "$repo" rev-parse --verify -q "refs/heads/$br" >/dev/null; then record_only "no kept branch"; fi
herdr_bin || record_only "herdr is not available"

# Removes git's record of one missing checkout, which would stop the worktree from being made
# again. Never `git worktree prune`: that also deletes record folders holding another tool's files.
drop_stale_record() { # checkout
    local common admin="" d link other
    [ -n "$1" ] && [ ! -e "$1" ] && [ ! -L "$1" ] || return 0
    common="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir)"
    for d in "$common"/worktrees/*; do
        link=""
        [ ! -f "$d/gitdir" ] || IFS= read -r link <"$d/gitdir"
        [ "$link" != "$1/.git" ] || admin="$d"
    done
    [ -n "$admin" ] || return 0
    # what git itself writes there; names are only matched and shown
    # shellcheck disable=SC2010,SC2012
    other="$(LC_ALL=C ls -A "$admin" | grep -vxE '([A-Z_]+_HEAD|HEAD|COMMIT_EDITMSG|MERGE_(MSG|MODE|RR)|AUTO_MERGE|BISECT_[A-Z_]+|commondir|gitdir|index|locked|logs|refs|reftable|config\.worktree|modules|sequencer|rebase-(merge|apply))')"
    if [ -n "$other" ]; then
        # shellcheck disable=SC2012
        printf 'LEFTOVER %s (holds: %s) nothing in it was deleted. After you check it: git -C %q worktree remove %q\n' \
            "$admin" "$(LC_ALL=C ls -Ap "$admin" | awk '{printf "%s%s", s, $0; s = ", "}')" "$repo" "$1"
        die "WORKTREE NOT RESTORED: git's record of the missing checkout $1 holds files git did not write"
    fi
    git_limit -C "$repo" worktree remove "$1" 2>/dev/null
}

# Each create is recorded around its call (plan G.6): the intent first (an entry `creating`), then
# the ids it returned (owned), or `failed` with its error. ENTRY holds the intent's entry number.
intent() { # kind [lane.sh own args]
    ENTRY="$(bash "$HERE/lane.sh" own --repo "$repo" --lane "$lane" --kind "$1" --intent "${@:2}" | awk '/^ENTRY / {print $2}')"
    [ -n "$ENTRY" ] || die "the intent of a $1 create could not be recorded; nothing was created"
}
made() { lane_sh own --kind "$1" --entry "$ENTRY" "${@:2}"; }
not_made() { lane_sh own --kind "$1" --entry "$ENTRY" --failed "$2"; }

co="$(git -C "$repo" worktree list --porcelain | awk -v b="branch refs/heads/$br" '/^worktree / {p = substr($0, 10)} $0 == b {print p; exit}')"
if [ -n "$co" ] && [ -d "$co" ]; then
    # the worktree exists already: only the workspace that open returns is the lane's
    kind=workspace
    intent workspace
    out="$(hx worktree open --cwd "$repo" --path "$co" --label "$lane" --no-focus 2>&1)" || { not_made workspace "$out"; die "WORKTREE NOT RESTORED: herdr worktree open $co failed: $out"; }
else
    old="$(jq -r '.cleanup_offer.path // ([(.agents // {})[] | .cwd // empty] | last) // ""' <<<"$lj")"
    pathargs=()
    [ -z "$old" ] || pathargs=(--path "$old")
    drop_stale_record "$co"
    drop_stale_record "$old"
    kind=worktree
    intent worktree
    out="$(hx worktree create --cwd "$repo" --branch "$br" ${pathargs[@]+"${pathargs[@]}"} --label "$lane" --no-focus 2>&1)" ||
        { not_made worktree "$out"; die "WORKTREE NOT RESTORED: herdr worktree create for branch $br failed: $out"; }
    co="$(git -C "$repo" worktree list --porcelain | awk -v b="branch refs/heads/$br" '/^worktree / {p = substr($0, 10)} $0 == b {print p; exit}')"
fi
ws="$(jq -r '.result.workspace.workspace_id // ""' <<<"$out" 2>/dev/null)"
if [ -z "$ws" ]; then not_made "$kind" "herdr gave no workspace id: $out"
elif [ "$kind" = worktree ]; then made worktree --workspace "$ws" --path "$co"
else made workspace --workspace "$ws"; fi
[ -z "$ws" ] || lane_sh set --key workspace --value "$ws" || exit 1
# a lane restored as done is paused by lane.sh restore ("restored by the user"): auto-close does not
# close it again until engine.sh resume
# restored to DONE: no agent counts as undisposed until a node runs again
if [ "$(jq -r .state <<<"$lj")" = "done" ] && [ "$(jq -r '.disposed.at // ""' <<<"$lj")" = "" ]; then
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
# the registered command it ran (src/agentcmd.sh): its chat resumes only there
acmd="$(agentcmd_of "$lj" "$name")"
[ -z "$acmd" ] || agentcmd_run "$acmd" >/dev/null || no_agent "$(agentcmd_missing "$acmd")"
case "$kind" in
    claude) args=(--resume "$sid" --settings "$LANE_CLAUDE_SETTINGS") ;; # see src/common.sh
    codex) args=(resume "$sid") ;;
    opencode) args=(--session "$sid") ;;
    agy)
        agy_signed_in || no_agent "$(agy_no_login) Then: reopen.sh --lane $lane --agent $name"
        agy_resume_args "$repo" "$lj" "$name" "$sid" "$co"; read -r -a args <<<"$AGY_ARGS" ;;
    *) no_agent "no known way to resume a $kind agent (session id $sid)" ;;
esac
extra_dirs "$lj"
case "$kind" in claude | codex) for d in ${EXTRA_DIRS[@]+"${EXTRA_DIRS[@]}"}; do args+=(--add-dir "$d"); done ;; esac
[ -n "$ws" ] || no_agent "herdr gave no workspace; start it in a tab made with the lane-agent mark (herdr tab create --env HERDR_GRAPH_LANE_AGENT=1), then run in it: herdr agent start $name --kind $kind --pane <pane> -- ${args[*]}"
# a lane agent carries the mark HERDR_GRAPH_LANE_AGENT (the data guard denies it the user's decisions):
# it resumes in a tab of its own made with the mark, never in the root pane of the workspace, which has none
intent tab --workspace "$ws"
if ! out="$(hx tab create --workspace "$ws" ${co:+--cwd "$co"} --label "$name" --no-focus --env HERDR_GRAPH_LANE_AGENT=1 2>&1)"; then
    not_made tab "$(head -1 <<<"$out")"
    no_agent "herdr tab create failed: $(head -1 <<<"$out")"
fi
pane="$(jq -r '.result.root_pane.pane_id // ""' <<<"$out" 2>/dev/null)"
tab="$(jq -r '.result.tab.tab_id // ""' <<<"$out" 2>/dev/null)"
made tab --id "$tab" --workspace "$ws"
[ -n "$pane" ] || no_agent "herdr gave no pane for tab $tab"
wait_s="${HERDR_GRAPH_RESTORE_WAIT:-30}"
case "$wait_s" in '' | *[!0-9]*) wait_s=30 ;; esac
intent agent --id "$name" ${acmd:+--agent-command "$acmd"}
if [ -n "$acmd" ] && ! out="$(agentcmd_pane "$pane" "$acmd" "$kind" "$wait_s")"; then not_made agent "$out"; no_agent "$out"; fi
deadline=$((SECONDS + wait_s))
until err="$(hx -u CLAUDE_AUTOCOMPACT_PCT_OVERRIDE agent start "$name" --kind "$kind" --pane "$pane" -- ${args[@]+"${args[@]}"} 2>&1 >/dev/null)"; do
    if [[ "$err" != *agent_pane_busy* ]] || [ "$SECONDS" -ge "$deadline" ]; then
        not_made agent "$err"
        no_agent "herdr agent start $name failed (kind $kind, session id $sid; read pane $pane): $err"
    fi
    sleep 1
done
made agent --id "$name" --pane "$pane"
printf 'AGENT %s (%s, session %s)\n' "$name" "$kind" "$sid"
[ "$kind" != agy ] || [ -z "$AGY_WARN" ] || printf '%s\n' "$AGY_WARN"
