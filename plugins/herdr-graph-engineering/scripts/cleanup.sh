#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# cleanup.sh -- an alias for one release: the engine settles and closes lanes now.
#   cleanup.sh run --lane L [--repo DIR] [--yes]   runs engine.sh close (E.8)
#   cleanup.sh run --afk --lane L [--repo DIR]      AFK worktree removal: engine.sh close with the AFK
#                                                   permission, only when all nine conditions of the
#                                                   afk rules hold (docs/settings.md); else one line
#                                                   AFK WAIT <lane>: <n>. <condition>, exit 6, nothing removed
#   cleanup.sh check | facts                        refused: engine.sh tick settles a merged lane,
#                                                   engine.sh why --lane L says what a lane waits for
# Exit codes: as engine.sh close; 6 for check and facts.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/lost.sh
. "$HERE/src/lost.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

# afk_checks REPO LANE: 0 when all nine conditions of an AFK worktree removal hold, else the first
# that does not as one AFK WAIT line (the lane then waits for the user). engine.sh close checks the
# checkout again (clean, ignored files, pushed, another lane's record) and removes it with herdr
# worktree remove, never --force (condition 9).
afk_checks() {
    local r="$1" n="$2" f lj sess wt head br gd cd n_ahead other agents st
    wait_on() { printf 'AFK WAIT %s: %s; the lane waits for the user\n' "$n" "$1"; return 1; }
    [ -n "$n" ] || usage "cleanup.sh run --afk --lane L [--repo DIR]"
    f="$(lane_file "$r" "$n")"
    [ -f "$f" ] || die "NO LANE: $n" 6
    lj="$(read_json "$f")" || die "could not read lane $n" 1
    sess="$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")"
    # 1. AFK is on with worktree removal (cleanup), for this lane
    afk_json "$sess" | jq -e --arg l "$n" '.state == "on" and (.cleanup // false) and ((.lanes // []) | length == 0 or index($l) != null)' >/dev/null 2>&1 ||
        { wait_on "1. AFK is on with worktree removal for this lane: it is not"; return 1; }
    # never a review or report lane; never a merged-early, blocked, kept or dismissed one
    case "$(jq -r '.pattern // ""' <<<"$lj")" in investigate | plan | review | monitor | adopt | task)
        wait_on "never for a review or report lane: AFK does not remove its worktree"; return 1 ;; esac
    if jq -e '((.cleanup // "") | tostring | test("^(blocked|kept|dismissed)")) or any((.questions // [])[]; .kind == "merged-early")' >/dev/null 2>&1 <<<"$lj"; then
        wait_on "never for a merged-early, blocked, kept or dismissed lane: AFK does not remove its worktree"; return 1
    fi
    # 2. the lane is done, with every extra criterion (the engine makes it done only then)
    [ "$(jq -r '.state // ""' <<<"$lj")" = "done" ] || { wait_on "2. the lane is done: it is $(jq -r '.state // "?"' <<<"$lj")"; return 1; }
    # 3. a recorded pull request, merged from the lane's branch
    br="$(jq -r '.branch // ""' <<<"$lj")"
    jq -e --arg b "$br" '(.pr // "") != "" and (.facts.pr.state // "") == "MERGED" and $b != "" and (.facts.pr.headRefName // "") == $b' >/dev/null 2>&1 <<<"$lj" ||
        { wait_on "3. its pull request merged from the lane's branch: not so in the facts"; return 1; }
    wt="$(jq -r '[(.owned // [])[] | select(.kind == "worktree" and .status == "owned" and (.extra | not)) | .path // empty][0] // ""' <<<"$lj")"
    [ -n "$wt" ] && [ -d "$wt" ] || { wait_on "8. the folder is a linked worktree, not a main or adopted checkout: the lane owns no worktree folder"; return 1; }
    # 4. no changed or untracked file, no commit beyond the merged head
    head="$(jq -r '.facts.pr.headRefOid // ""' <<<"$lj")"
    n_ahead=1
    # no lazy fetch from a partial clone's promisor remote (one object at a time, no time limit)
    [ -z "$head" ] || ! GIT_NO_LAZY_FETCH=1 git -C "$wt" cat-file -e "$head^{commit}" 2>/dev/null || n_ahead="$(GIT_NO_LAZY_FETCH=1 git -C "$wt" rev-list --count HEAD --not "$head" 2>/dev/null || echo 1)"
    if ! st="$(GIT_NO_LAZY_FETCH=1 git -C "$wt" status --porcelain 2>/dev/null)" || [ -n "$st" ] || [ "$n_ahead" != 0 ]; then
        wait_on "4. the checkout has no changed or untracked file and no commit beyond its head: it has"; return 1
    fi
    # 5. no ignored file but build output (src/lost.sh)
    ignored_split "$wt"
    [ -z "$LOST" ] || { wait_on "5. the checkout has no ignored file but build output: $LOST"; return 1; }
    # 6. no agent works in the folder, no other lane records it
    agents="$(hx agent list 2>/dev/null | jq -r --arg w "$wt" '[(.result.agents // [])[]? | select(((.cwd // "") == $w or ((.cwd // "") | startswith($w + "/"))) and ((.agent_status // "") | IN("working", "blocked"))) | .name] | join(", ")' 2>/dev/null)"
    other="$(for x in "$(lane_dir "$r")"/*.yaml; do [ -f "$x" ] && [ "$x" != "$f" ] || continue
        P="$wt" yq -e '(.owned // [])[] | select(.path == strenv(P) and .status == "owned")' "$x" >/dev/null 2>&1 && basename "$x" .yaml; done | head -1)"
    [ -z "$agents$other" ] || { wait_on "6. no agent works in the folder and no other lane uses it: ${agents:+agent $agents}${other:+lane $other}"; return 1; }
    # 7. no other question open (a cleanup or close question is this one), the feedback collected
    if jq -e 'any((.questions // [])[]; .answer == null and (.withdrawn // null) == null and ((.kind // "") | IN("cleanup", "close") | not))' >/dev/null 2>&1 <<<"$lj" ||
        bash "$HERE/feedback.sh" due --session "$sess" --lane "$n" >/dev/null 2>&1; then
        wait_on "7. no other question is open and the feedback is collected: not so"; return 1
    fi
    # 8. a linked worktree, not a main checkout, not adopted
    gd="$(git -C "$wt" rev-parse --path-format=absolute --git-dir 2>/dev/null)" cd="$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
    if [ -z "$gd" ] || [ "$gd" = "$cd" ] || jq -e '(.adopted // false) or any((.owned // [])[]; .kind == "worktree" and (.adopted // false))' >/dev/null 2>&1 <<<"$lj"; then
        wait_on "8. the folder is a linked worktree, not a main or adopted checkout: it is not"; return 1
    fi
    return 0
}

cmd="${1:-}"
[ $# -eq 0 ] || shift
case "$cmd" in
run)
    args=() afk=0 lane="" repo="$(pwd)"
    while [ $# -gt 0 ]; do
        case "$1" in
            --lane | --repo | --question)
                [ "$1" != --lane ] || lane="${2:-}"
                [ "$1" != --repo ] || repo="${2:-}"
                args+=("$1" "${2:-}"); shift 2 ;;
            --yes) args+=(--yes); shift ;;
            --afk) afk=1; shift ;;
            *) shift ;;
        esac
    done
    [ "$afk" -eq 0 ] || afk_checks "$repo" "$lane" || exit 6
    if [ "$afk" -eq 1 ]; then CLOSE_PERM="afk cleanup" exec bash "$HERE/engine.sh" close ${args[@]+"${args[@]}"}; fi
    exec bash "$HERE/engine.sh" close ${args[@]+"${args[@]}"} ;;
check | facts)
    echo "MOVED: cleanup.sh $cmd is gone; engine.sh tick settles a merged lane, engine.sh why --lane L says what it waits for" >&2
    exit 6 ;;
*)
    echo "usage: cleanup.sh run --lane L [--repo DIR] [--yes]  (an alias of engine.sh close)" >&2
    exit 2 ;;
esac
