#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# merge.sh -- merge a lane's pull request while auto-merge is on for it, after its gate and its
# reviews passed on that very commit. The only way the orchestrator ever merges.
# Usage:
#   merge.sh check --lane L [--repo DIR] [--session S]                       would it merge now?
#   merge.sh run   --lane L [--repo DIR] [--session S] [--method squash|merge|rebase]
#   merge.sh sweep [--repo DIR] [--session S] [--method squash|merge|rebase]
#       run, for every open lane of the repository with a pull request and auto-merge on (lanes
#       of another orchestrator session left out); one line per lane:
#       MERGED <lane> <pr> | WAIT <lane> <reason>; next: <action>
#       The lanes run in the order of the repository's merge queue (src/queue.sh). Its head is
#       protected: while a gate, a review or CI of it runs (or is next) on a head that includes
#       the base, a ready lane behind it is not merged ("WAIT <lane> held for queue head <head>").
#       A head that waits on its implementer, the user or a fix, or whose branch head has held
#       the queue HERDR_GRAPH_QUEUE_HOLD minutes (default 45), is skipped ("head <lane>
#       skipped: <why>" on its line). A lane of priority emergency is never held.
#   merge.sh run   --lane L --bypass-checks --text WORDS [--repo DIR] [--session S] [--method M]
#   merge.sh sweep --lane L [--lane L2]... --bypass-checks --text WORDS [--repo DIR] [--session S]
#       only on the user's explicit word ("merge now"; WORDS: their words). It skips the gate,
#       review, CI, queue, auto-merge, question and definition checks. It still needs the lane's
#       recorded pull request (open, from the lane's branch), a clean checkout whose head is pushed,
#       and no conflict with the base (git merge-tree, and GitHub's mergeable); it still bumps the
#       versions (bump-at-merge.sh in the lane's checkout, then a push, never forced) and waits
#       until GitHub has the pushed head. Then as a verified merge: a draft is marked ready, the
#       lane's method, --match-head-commit, the cache says MERGED, the lane gets the note "merged by
#       the user's word, checks bypassed: WORDS", engine.sh merged moves the lane and writes the view.
#       The sweep form runs the named lanes in queue order (priority, then .queued_at).
#   merge.sh run   --lane L --words WORDS [--repo DIR] [--session S] [--method M]
#       only on the user's explicit word to merge this lane ("yes, merge it"; WORDS: their words), also
#       for a DONE lane whose definition ended before the merge (pr: draft, pr: ready; a hotfix lane with
#       merge=off) while its pull request is open. It skips no check. It reads the pull request, records
#       the words, sets the definition to pr: merged with the base the pull request has, opens the lane
#       again (lane.sh merge-word), turns auto-merge on for this lane only, then runs as run does. A
#       refused check leaves the lane open: its implementer fixes it, and the engine merges it then.
#       REFUSED under AFK, in an engine tick and in a lane agent; a merged or closed pull request is final.
# A refusal reads "NOT MERGEABLE: <lane>: <reason>; next: <action>". The last verdict of each
# lane is kept in <lane folder>/merge/<lane>.json, which status.sh shows as "waiting to merge".
# Why a script: a merge cannot be unsent, so every condition is checked here, from the lane file,
# the checkout and the GitHub facts, and the merge is pinned to the checked commit. check and sweep
# read the facts cache (ghfacts.sh: one batched query per repository per cycle) and call no gh;
# run, once every condition holds on the cache, reads the one pull request again (src/gh.sh: the
# user's budget and backoff), checks its facts again on that answer and keeps it in the cache;
# the writes (pr ready, pr merge) follow. GitHub cost: O(repositories), plus each merge's read:
#   auto-merge is on for the lane (session.sh automerge; off by default); the pull request is
#   recorded (lane.sh set --key pr, or a pr node); not a review lane; no open question; every
#   node done with a pass, or skipped (a gate or a review only when the user skipped it: lane.sh node --status skipped --by user;
#   a gate also when the engine skipped it while the gates setting is off, said as "(gates off)"), with at least one
#   gate; each gate, and each review of the code (one that needs the last implementer node,
#   directly or not; with no implementer node, every review), passed on the pull request's head,
#   or on an older commit since which the lane's own diff is the same (src/owndiff.sh);
#   no extra done criterion "ask <n>: ..." (a brief ask found missing) is unmet; other extra
#   criteria may only be met after the merge, and do not block it; each plugins/<name> the
#   branch changes has a version above the one on the base, fetched from origin just now
#   (bump-at-merge.sh sets it; a bump another merge overtook is refused too);
#   a {human:} done check is met
#   (the lane is done); the pull request is open, from the lane's branch, at the checkout's head,
#   the checkout clean; no changes requested or review required; no conflict; every CI check
#   passed (but see billing, below, and ignore-ci and gate-policy, src/ci.sh).
# A hotfix lane (stored pattern hotfix): no gate is needed and CI that still runs is not waited for
# (its implementer reviewed its own diff once), but a CI check that failed blocks it; a node marked after_merge (its assert) is left out. Everything else
# holds: the recorded pull request, a clean pushed checkout, the version above the base, no conflict,
# no changes requested, GitHub's own rules.
# --method: squash by default; for an atomic lane (stored pattern atomic) rebase, and it checks,
# before anything changes: for rebase, (1) the repository permits it, (2) <base>..<head> holds no
# merge commit, (3) GitHub says rebaseable; with no --method, (4) no lane note accept-broken names
# a commit of <base>..<head>. One message names all that fail and what each other method does. It
# never changes the method by itself.
# A merged pull request comes before every other condition: "the pull request is MERGED; next: run
# engine.sh tick settles it", whatever the nodes say. A gate that is ready and was never recorded gets
# "start gate <node> (gate.sh --detach)" as its next action.
# run sets an unset version itself: bump-at-merge.sh in the lane's checkout, a push (never forced),
# (a checkout git cannot open: the head and versions from origin/<branch>, the bump in a temporary
# worktree of it, never in the user's checkout), then its fresh read waits (HERDR_GRAPH_MERGE_TRIES reads, HERDR_GRAPH_MERGE_POLL s apart) until
# GitHub has that head and says whether it can merge; a cached head older than the pushed branch
# head is checked on that fresh read. A hotfix lane's last implementer node must hold on the head
# like a gate (src/owndiff.sh): a commit the lane never recorded is refused.
# A draft is marked ready first, since GitHub merges no draft. Never --admin, --auto or
# --delete-branch; never approves. It pushes only in one case, and only in run: GitHub reports a
# conflict that is in the version lines only, so it runs bump-at-merge.sh in the lane's
# checkout and pushes the lane's branch (never forced); a later sweep merges. A CI job GitHub
# never started over billing (the check run's annotations say it) counts as skipped, not failed;
# the MERGE READY and MERGED lines, the merge record and the lane note tell the real state of CI. The merge is recorded for the
# user like any AFK decision (decide.sh), whether or not AFK is on.
# A merge call that fails: a network error, DNS, a timeout, a rate limit or a 5xx (gh_unreachable) is a
# wait, "GitHub could not be reached: ...", and the next sweep tries again (after a rate limit, past
# the backoff of src/gh.sh). Only GitHub's own refusal, or an error nobody knows (its text as
# printed), asks the user; that question does not stop a new attempt HERDR_GRAPH_MERGE_RETRY
# seconds later (600), and it leaves when the merge gets past it or when its cause was the network.
# Exit codes: 0 ok, 1 error (gh refused), 2 usage, 6 not mergeable.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/proc.sh
. "$HERE/src/proc.sh"
# shellcheck source=src/gh.sh
. "$HERE/src/gh.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/owndiff.sh
. "$HERE/src/owndiff.sh"
# shellcheck source=src/state.sh
. "$HERE/src/state.sh"
# shellcheck source=src/done.sh
. "$HERE/src/done.sh"
# shellcheck source=src/ci.sh
. "$HERE/src/ci.sh"
# shellcheck source=src/queue.sh
. "$HERE/src/queue.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="merge.sh check|run|sweep [--lane L] [--repo DIR] [--session S] [--method squash|merge|rebase] [--bypass-checks --text WORDS | --words WORDS]"
ot_begin
cmd="${1:-}"
case "$cmd" in check | run | sweep) shift ;; *) usage "$USAGE" ;; esac
repo="$(pwd)" lane="" lanes="" session="" method="" given="" bypass="" text="" words=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2" lanes="$lanes $2"; shift 2 ;;
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        --method) need_value "$1" $#; method="$2" given=1; shift 2 ;;
        --bypass-checks) bypass=1; shift ;;
        --text) need_value "$1" $#; text="$2"; shift 2 ;;
        --words) need_value "$1" $#; words="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -z "$words" ] || { [ "$cmd" = run ] && [ -z "$bypass" ]; } || die "--words goes only with run, without --bypass-checks" 2
if [ -n "$bypass" ]; then
    [ "$cmd" != check ] || die "--bypass-checks merges: use run or sweep" 2
    [ -n "$text" ] || die "--bypass-checks needs --text: the user's own words that ask for the merge" 2
    [ -n "$lane" ] || usage "$USAGE"
    [ "$cmd" = sweep ] || [ "$lane" = "${lanes# }" ] || usage "$USAGE"
elif [ -n "$text" ]; then
    usage "$USAGE"
elif [ "$cmd" = sweep ]; then [ -z "$lane" ] || usage "$USAGE"; else [ -n "$lane" ] || usage "$USAGE"; fi
case "${given:+x}$method" in '' | xsquash | xmerge | xrebase) ;; *) die "--method must be squash, merge or rebase" 2 ;; esac
require_tools jq yq git
repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2

# the time of a run from start to end in the operation time log (src/optime.sh), every way it ends:
# merge-run (merged), else merge-run:refused. One EXIT trap for the script: it also removes the bump's
# temporary worktree (tmp_wt_remove)
tmp_wt=""
run_end() {
    local rc=$? op=merge-run
    [ -z "$tmp_wt" ] || tmp_wt_remove
    [ "$cmd" = run ] || return 0
    [ "$rc" -eq 0 ] || op=merge-run:refused
    ot_end "$op" "$(lane_dir "$repo" 2>/dev/null)"
}
trap run_end EXIT

# the user's word for several lanes: each merged by run --bypass-checks, in queue order
if [ "$cmd" = sweep ] && [ -n "$bypass" ]; then
    d="$(lane_dir "$repo")" all="[]"
    for lane in $lanes; do
        if l="$(read_json "$d/$lane.yaml" 2>/dev/null)"; then
            all="$(jq -c --slurpfile lf <(printf '%s' "$l") --arg n "$lane" '$lf[0] as $l | . + [$l + {lane: $n}]' <<<"$all")"
        else
            printf 'WAIT %s no such lane; next: tell the user\n' "$lane"
        fi
    done
    for lane in $(jq -r 'unique_by(.lane) | sort_by([({emergency: 0, high: 1, low: 3}[.priority // ""] // 2), (.queued_at // .created // ""), .lane]) | .[].lane' <<<"$all"); do
        out="$(bash "$HERE/merge.sh" run --repo "$repo" --lane "$lane" ${session:+--session "$session"} ${given:+--method "$method"} --bypass-checks --text "$text" 2>&1)"
        rc=$?
        merged="$(grep -m1 "^MERGED $lane " <<<"$out")"
        if [ -n "$merged" ]; then
            printf '%s\n' "$merged"
            grep -vxF -- "$merged" <<<"$out" >&2
        elif [ "$rc" -eq 6 ] && [[ "$out" == *"NOT MERGEABLE: $lane: "* ]]; then
            printf 'WAIT %s %s\n' "$lane" "$(tr '\n' ' ' <<<"${out#*"NOT MERGEABLE: $lane: "}" | sed 's/ *$//')"
        else
            printf 'WAIT %s %s; next: tell the user, and try nothing else\n' "$lane" "$(tr '\n' ' ' <<<"$out" | sed 's/ *$//')"
        fi
    done
    exit 0
fi

if [ "$cmd" = sweep ]; then
    session="${session:-$(default_session)}"
    me="$(session_json "$session" | jq -r --arg s "$session" 'if (.orchestrator // "") != "" then .orchestrator else $s end')"
    d="$(lane_dir "$repo")"
    files=() all="[]"
    for f in "$d"/*.yaml; do
        [ -f "$f" ] || continue
        files+=("$(basename "$f" .yaml)")
        l="$(read_json "$f")" || continue
        mc="$(jq -ce objects "$d/merge/${files[${#files[@]} - 1]}.json" 2>/dev/null)" || mc=null
        prs="$(jq -c --arg n "${files[${#files[@]} - 1]}" ".lanes[\$n] // []" "$d/prs.json" 2>/dev/null)" || prs="[]"
        all="$(jq -c --slurpfile lf <(printf '%s' "$l") --argjson m "$mc" --argjson p "${prs:-[]}" --arg r "$repo" --arg n "${files[${#files[@]} - 1]}" \
            "\$lf[0] as \$l | . + [\$l + {lane: \$n, root: \$r, mergecheck: \$m, prs: \$p}]" <<<"$all")"
    done
    queue=" $(queue_json "$session" "$me" <<<"$all" | jq -r "map(.lane) | join(\" \")") "
    # the queue in its order, then every other lane (a merged one still gets its next step)
    order="$queue"
    for lane in ${files[@]+"${files[@]}"}; do
        case "$queue" in *" $lane "*) ;; *) order="$order$lane " ;; esac
    done
    limit="${HERDR_GRAPH_QUEUE_HOLD:-45}"
    case "$limit" in "" | *[!0-9]*) limit=45 ;; esac
    holds="$d/merge/.hold.json" holder="" left="${queue# }"
    for lane in $order; do
        f="$d/$lane.yaml"
        queued=0
        case "$queue" in *" $lane "*) queued=1 left="${left#"$lane "}" ;; esac
        l="$(read_json "$f")" || { printf 'WAIT %s the lane file could not be read; next: tell the user\n' "$lane"; continue; }
        jq -e '.state != "closed" and .pattern != "review" and ((.branch // "") | startswith("look/pr-") | not)' >/dev/null <<<"$l" || continue
        [ -n "$(jq -r "$PR_JQ" <<<"$l")" ] || continue
        # a queued lane was judged by its own orchestrator's toggles already
        [ "$queued" = 1 ] || case "$(automerge_state "$session" "$repo" "$lane")" in "on "*) ;; *) continue ;; esac
        # another orchestrator's lane is its own to merge
        owner="$(jq -r '.owner // ""' <<<"$l")"
        mine=1 as="$session"
        if [ -n "$owner" ] && [ "$owner" != "$me" ] && [ "$(lane_session "" "$owner")" != "$session" ]; then
            # not merged here, but its place in the queue counts
            [ "$queued" = 1 ] && [ -z "$holder" ] || continue
            mine=0 as="$(lane_session "" "$owner")"
        fi
        held=""
        [ -z "$holder" ] || [ "$(jq -r ".priority // \"\"" <<<"$l")" = emergency ] || held="$holder"
        do=run
        [ "$mine" = 1 ] && [ -z "$held" ] || do=check
        out="$(bash "$HERE/merge.sh" "$do" --repo "$repo" --lane "$lane" --session "$as" ${given:+--method "$method"} 2>&1)"
        rc=$?
        cache="$d/merge/$lane.json"
        skipped=""
        # the first queued lane whose round can still land is the protected head
        if [ "$queued" = 1 ] && [ -z "$holder" ] && ! grep -q "^MERGED $lane " <<<"$out"; then
            bh="$(git -C "$repo" rev-parse --verify -q "refs/heads/$(jq -r ".branch // \"\"" <<<"$l")")"
            if jq -e ".hold == true" "$cache" >/dev/null 2>&1; then
                # the clock runs per branch head: a new commit starts a new round
                since="$(jq -r --arg n "$lane" --arg h "$bh" "select(.[\$n].head == \$h) | .[\$n].since" "$holds" 2>/dev/null)"
                [ -n "$since" ] || since="$(date +%s)"
                mkdir -p "$d/merge"
                { jq -c objects "$holds" 2>/dev/null || echo "{}"; } | jq -c --arg n "$lane" --arg h "$bh" --argjson s "$since" ".[\$n] = {head: \$h, since: \$s}" >"$holds.$$" && mv "$holds.$$" "$holds"
                if [ $(($(date +%s) - since)) -lt $((limit * 60)) ]; then holder="$lane"; else skipped="held the queue over $limit min"; fi
            else
                skipped="$(jq -r ".skip // \"\"" "$cache" 2>/dev/null)"
                [ ! -f "$holds" ] || { jq -c --arg n "$lane" "del(.[\$n])" "$holds" >"$holds.$$" && mv "$holds.$$" "$holds"; }
            fi
            # a merged lane has left the queue; with nothing behind, nobody is let past
            { [ -n "$left" ] && [[ "$out" != *"the pull request is MERGED"* ]]; } || skipped=""
        fi
        [ "$mine" = 1 ] || continue
        if [ -n "$held" ] && [ "$rc" -eq 0 ]; then
            jq -c --arg r "held for queue head $held" ".ready = false | .reason = \$r | .next = \"merge.sh sweep\"" "$cache" >"$cache.$$" && mv "$cache.$$" "$cache"
            printf "WAIT %s held for queue head %s; next: sweep again once %s merges or is skipped\n" "$lane" "$held" "$held"
            continue
        fi
        merged="$(grep -m1 "^MERGED $lane " <<<"$out")"
        if [ -n "$merged" ]; then
            printf '%s\n' "$merged"
            # what else the merge said (not recorded, the self-update's lines)
            grep -vxF -- "$merged" <<<"$out" >&2
        elif [ "$rc" -eq 6 ] && [[ "$out" == *"NOT MERGEABLE: $lane: "* ]]; then
            line="$(tr '\n' ' ' <<<"${out#*"NOT MERGEABLE: $lane: "}" | sed 's/ *$//')"
            [ -z "$skipped" ] || line="${line%; next: *}; head $lane skipped: $skipped; next: ${line##*; next: }"
            printf 'WAIT %s %s\n' "$lane" "$line"
        else
            printf 'WAIT %s %s; next: tell the user, and try nothing else\n' "$lane" "$(tr '\n' ' ' <<<"$out" | sed 's/ *$//')"
        fi
    done
    exit 0
fi

file="$(lane_file "$repo" "$lane")"
[ -f "$file" ] || die "NO LANE: $lane" 6
given_session="$session"
session="${session:-$(default_session)}"
cache="$(lane_dir "$repo")/merge/$lane.json"
branch=""
# for status.sh: the lane's merged pull request, and the gates that are ready to start
merged_url="" start="[]"
# for the sweep's queue: whether this lane's round can still land, else why not
hold=false skip=""
# when a merge call last failed with a question (epoch), kept over the verdicts
tried="$(jq -r '.tried // 0 | numbers' "$cache" 2>/dev/null)"
tried="${tried:-0}"

verdict() { # ready true|false, reason, next action: kept for status.sh
    local h=""
    [ -z "$branch" ] || h="$(git -C "$repo" rev-parse --verify -q "refs/heads/$branch")"
    mkdir -p "${cache%/*}" 2>/dev/null &&
        jq -cn --argjson ok "$1" --arg r "$2" --arg n "$3" --arg h "$h" --arg at "$(now)" \
            --arg m "$merged_url" --argjson s "$start" \
            --argjson ho "$hold" --arg sk "$skip" --argjson t "$tried" \
        '{ready: $ok, reason: $r, next: $n, head: $h, at: $at, merged: $m, start: $s, hold: $ho, skip: $sk, tried: $t}' >"$cache.$$" && mv "$cache.$$" "$cache"
}
# a round can still land only on a head that includes the base as it is now
can_land() {
    local b h def='{}'
    b="$(jq -r 'if (.baseRefName // "") != "" then .baseRefName else "main" end' <<<"${pj:-$def}" 2>/dev/null)"
    b="${b:-main}"
    h="$(git -C "$repo" rev-parse --verify -q "refs/heads/$branch")"
    if git -C "$repo" remote get-url origin >/dev/null 2>&1; then
        git_limit -C "$repo" fetch -q origin "+refs/heads/$b:refs/remotes/origin/$b" 2>/dev/null || true
    fi
    ! git -C "$repo" rev-parse --verify -q "refs/remotes/origin/$b" >/dev/null || b="origin/$b"
    if git -C "$repo" merge-base --is-ancestor "$b" "$h" 2>/dev/null; then hold=true skip=""; else skip="its head ${h:0:7} does not include $b"; fi
}
no() { # reason, next action [land: the lane's round can still land]
    if [ "${3:-}" = land ]; then can_land; else skip="${skip:-$1}"; fi
    verdict false "$1" "$2"
    die "NOT MERGEABLE: $lane: $1; next: $2" 6
}
# settled_stop CHECKOUT HEAD: a fresh read right before a version bump and right before its push.
# A pull request GitHub merged or closed meanwhile (auto-merge) gets no bump and no push: a bump
# commit made here is taken back (the checkout was clean, HEAD the branch head before the bump).
settled_stop() {
    local s
    s="$(gh_pr_settled "$repo" "$url")" || return 0
    [ "$(git -C "$1" rev-parse HEAD)" = "$2" ] || git -C "$1" reset -q --hard "$2"
    [ "$s" != MERGED ] || { merged_url="$url"; no "the pull request is MERGED" "engine.sh tick settles it"; }
    no "the pull request is $s" "tell the user"
}

# A lane checkout that git cannot open (".git: gitfile does not point to a valid repository"; git then
# lists it detached, so no checkout holds the branch): the head and the versions come from
# origin/<branch>, and a bump runs in a temporary worktree of that head, never in the user's
# checkout. lane_checkout sets $wt_broken and $head; bump_checkout sets $bwt, the checkout a bump
# runs in; the temporary one is removed on exit. Without origin, with no such branch there, or with
# local commits that origin does not have, nothing changes.
wt_broken="" bwt="" tmp_wt="" tmp_br=""
lane_checkout() {
    local h
    wt_broken=""
    [ -n "$wt" ] && [ -z "$(git -C "$wt" rev-parse --git-dir 2>&1 >/dev/null)" ] && return 0
    git -C "$repo" remote get-url origin >/dev/null 2>&1 || return 0
    git_limit -C "$repo" fetch -q origin "+refs/heads/$branch:refs/remotes/origin/$branch" 2>/dev/null || return 0
    h="$(git -C "$repo" rev-parse --verify -q "refs/remotes/origin/$branch")" || return 0
    # a local branch with commits origin does not have keeps its own head (the push check refuses it)
    [ -z "$head" ] || git -C "$repo" merge-base --is-ancestor "$head" "$h" 2>/dev/null || return 0
    wt="" wt_broken=1 head="$h"
}
tmp_wt_remove() {
    [ -n "$tmp_wt" ] || return 0
    git_limit -C "$repo" worktree remove --force "$tmp_wt" >/dev/null 2>&1 || true
    rm -rf "${tmp_wt:?}"
    [ -z "$tmp_br" ] || git -C "$repo" branch -q -D "$tmp_br" >/dev/null 2>&1 || true
}
bump_checkout() {
    bwt="$wt"
    [ -n "$wt_broken" ] || return 0
    if [ -z "$tmp_wt" ]; then
        { mkdir -p "${TMPDIR:-/tmp}/herdr-graph" && tmp_wt="$(mktemp -d "${TMPDIR:-/tmp}/herdr-graph/merge-bump.XXXXXX")"; } ||
            no "the lane's checkout of $branch is broken and no temporary folder could be made for the bump" "tell the user"
        # bump-at-merge.sh needs a branch: a temporary one, deleted with the worktree
        tmp_br="herdr-graph-merge-bump/${tmp_wt##*.}"
        git_limit -C "$repo" worktree add -q -b "$tmp_br" "$tmp_wt" "$head" >/dev/null 2>&1 ||
            no "the lane's checkout of $branch is broken and a temporary worktree of it could not be made" "tell the user"
    fi
    bwt="$tmp_wt"
}

# away: after a gh_read that failed: GitHub could not be reached, so the lane waits; else returns 1
away() {
    [ "$GH_RC" -ne 0 ] || return 1
    gh_unreachable "$GH_RC" "$GH_ERR" || return 1
    no "GitHub could not be reached: $GH_ERR" "sweep again later" land
}
# merge_pr: the merge call; 0: the pull request is merged. 1: it is not; $failed says why, $todo what
# comes next and $question what to ask. Only an error GitHub gave as a refusal is called one; a
# network error is a wait (no). Any error but a refusal may have hidden a merge: read it first.
failed="" question=""
merge_pr() {
    local out rc said
    out="$(cd "$repo" && gh_call pr merge "$url" "--$method" --match-head-commit "$head" 2>&1)" && return 0
    rc=$?
    said="$(grep -m1 '[^[:space:]]' <<<"$out")"
    said="${said:-gh exited $rc}"
    if gh_refusal "$out"; then
        failed="GitHub refused: $said" todo="the user changes the repository rule or lets the check run"
        question="GitHub refused to merge $url: $said. Change the repository rule, or let the check run?"
        return 1
    fi
    case "$(gh_pr_settled "$repo" "$url")" in
        MERGED) return 0 ;;
        CLOSED) no "the pull request is CLOSED" "tell the user" ;;
    esac
    ! gh_unreachable "$rc" "$out" || no "GitHub could not be reached: $said" "sweep again later" land
    failed="the merge failed: $said" todo="tell the user"
    question="The merge of $url failed: $said. Try the merge again?"
    return 1
}
# cache_pj: a fresh read of the pull request ($pj) into the facts cache
cache_pj() {
    gh_cache_patch "$repo" "$url" "$(jq -c --arg now "$(now)" '{state, headRefOid, headRefName, baseRefName, isDraft, reviewDecision: (.reviewDecision // ""),
        mergeable: (.mergeable // ""), checks: (.statusCheckRollup // []), checksTotal: ((.statusCheckRollup // []) | length), fresh_at: $now}' <<<"$pj")"
}
# merge_questions: the open questions a failed merge asked, "id<TAB>text" (an older release's too)
merge_questions() {
    jq -r '(.questions // [])[] | select(.answer == null and ((.text // "") | test("^(GitHub refused to merge [^ ]+|The merge of [^ ]+ failed): ")))
        | "\(.id)\t\(.text | gsub("[\t\n]"; " "))"' <<<"$l"
}
drop_question() { # id, why
    bash "$HERE/lane.sh" withdraw --repo "$repo" --lane "$lane" --id "$1" --reason "$2" >/dev/null 2>&1 || true
}

[ "$cmd" != run ] || gh_installed || no "gh is not installed" "tell the user"
l="$(read_json "$file")" || die "could not read $file"
branch="$(jq -r '.branch // ""' <<<"$l")"
url="$(jq -r "$PR_JQ" <<<"$l")"
pj="" pj_why="no GitHub facts yet for $url; the timer's fetcher reads them (engine.sh facts --refresh)"
PR_JSON="state,url,number,headRefOid,headRefName,baseRefName,isDraft,reviewDecision,mergeable,statusCheckRollup"
if [ -n "$url" ] && [ "$(jq -r '.pattern' <<<"$l")" != review ] && [[ "$branch" != look/pr-* ]] && [ "$(jq -r '.state' <<<"$l")" != closed ]; then
    # the facts cache (ghfacts.sh: one batched query per repository per cycle), in gh pr view's
    # shape; no gh call here: run reads the one pull request again right before the merge
    pj="$(gh_cache_pr "$repo" "$url" | jq -c 'objects | {state, url, number, headRefOid, headRefName, baseRefName, isDraft,
        reviewDecision, mergeable: (.mergeable // ""), statusCheckRollup: .checks, checksTotal}' 2>/dev/null)" || pj=""
    # merged is final: no node, setting or check changes what comes next
    if jq -e --arg b "$branch" '.state == "MERGED" and ($b == "" or .headRefName == $b)' >/dev/null 2>&1 <<<"$pj"; then
        merged_url="$url"
        no "the pull request is MERGED" "engine.sh tick settles it"
    fi
fi

# The user's explicit word: only what keeps the merge itself sound is checked (see the header).
if [ -n "$bypass" ]; then
    [ -n "$url" ] || no "no pull request is recorded" "record it: lane.sh set --key pr"
    [ -n "$branch" ] || no "no branch is recorded" "record it: lane.sh set --key branch"
    case "$branch" in look/pr-*) no "a review lane never merges" "nothing to merge" ;; esac
    [ "$(jq -r '.pattern' <<<"$l")" != review ] || no "a review lane never merges" "nothing to merge"
    [ "$(jq -r '.state' <<<"$l")" != closed ] || no "the lane is closed" "nothing to merge"
    pattern="$(jq -r '.pattern' <<<"$l")"
    if [ -z "$method" ]; then
        method=squash
        [ "$pattern" != atomic ] || method=rebase
    fi
    wt="$(git -C "$repo" worktree list --porcelain | awk -v b="branch refs/heads/$branch" '/^worktree / {p = substr($0, 10)} $0 == b {print p; exit}')"
    head="$(git -C "$repo" rev-parse --verify -q "refs/heads/$branch")" || no "branch $branch is not in $repo" "tell the user"
    lane_checkout
    [ -n "$wt" ] || [ -n "$wt_broken" ] || no "branch $branch has no checkout: the version bump needs one" "tell the user"
    [ -z "$(git -C "$wt" status --porcelain 2>/dev/null)" ] || no "the checkout has uncommitted changes ($wt)" "commit them or restore them, then push"
    gh_read "$repo" pr view "$url" --json "$PR_JSON" || away || no "gh could not read $url: $GH_ERR" "try again later"
    pj="$GH_OUT"
    case "$(jq -r '.state // ""' <<<"$pj")" in
        OPEN) ;;
        MERGED) merged_url="$url"; no "the pull request is MERGED" "engine.sh tick settles it" ;;
        *) no "the pull request is $(jq -r '.state // "unreadable"' <<<"$pj")" "tell the user" ;;
    esac
    [ "$(jq -r .headRefName <<<"$pj")" = "$branch" ] || no "the pull request's head branch is not the lane's branch $branch" "record the lane's own pull request: lane.sh set --key pr"
    base="$(jq -r 'if (.baseRefName // "") != "" then .baseRefName else "main" end' <<<"$pj")"
    if git -C "$repo" remote get-url origin >/dev/null 2>&1; then
        git_limit -C "$repo" fetch -q origin "+refs/heads/$base:refs/remotes/origin/$base" 2>/dev/null || no "could not fetch $base from origin" "try again later"
        git_limit -C "$repo" fetch -q origin "+refs/heads/$branch:refs/remotes/origin/$branch" 2>/dev/null || no "could not fetch $branch from origin" "push the branch"
        [ "$(git -C "$repo" rev-parse --verify -q "refs/remotes/origin/$branch")" = "$head" ] || no "the checkout's head ${head:0:7} is not pushed" "push the branch (never forced)"
        base="origin/$base"
    fi
    # a conflict outside the version lines refuses before anything is pushed (bump-at-merge.sh
    # resolves one in the version lines only)
    clash="$(git -C "$repo" merge-tree --write-tree --name-only "$base" "$head" 2>/dev/null | sed -n '2,/^$/p' |
        grep -vE '^$|^\.claude-plugin/marketplace\.json$|^plugins/[^/]+/(\.claude-plugin/plugin\.json|\.codex-plugin/plugin\.json|herdr-plugin\.toml)$' | tr '\n' ' ')"
    [ -z "$clash" ] || no "the pull request has a conflict with $base (${clash% })" "merge $base into the branch, resolve, push"
    # the version rule holds without the checks: bump-at-merge.sh, then a push (never forced)
    plugins="$(changed_plugins "$repo" "$base" "$head")" || no "the branch could not be compared with $base" "tell the user"
    for name in $plugins; do
        version_above "$(version_in "$repo" "$head" "$name")" "$(version_in "$repo" "$base" "$name")" && continue
        bump_checkout
        settled_stop "$bwt" "$head"
        out="$(bash "$HERE/bump-at-merge.sh" --repo "$bwt" --base "$base" 2>&1)" ||
            no "the version bump refused: $(tail -1 <<<"$out")" "merge $base into the branch, resolve, push"
        new="$(git -C "$bwt" rev-parse HEAD)"
        if [ "$new" != "$head" ]; then
            settled_stop "$bwt" "$head"
            git -C "$bwt" push -q origin "HEAD:refs/heads/$branch" >/dev/null 2>&1 ||
                no "bumped at ${new:0:7}, but the push failed" "push the branch (never forced), then run this again"
            head="$new"
        fi
        break
    done
    # no conflict with the base (git 2.38 or later says it locally; GitHub's mergeable too)
    git -C "$repo" merge-tree --write-tree "$base" "$head" >/dev/null 2>&1
    [ $? -ne 1 ] || no "the pull request has a conflict with $base" "merge $base into the branch, resolve, push"
    # GitHub reads a pushed head with a short delay
    tries="${HERDR_GRAPH_BYPASS_TRIES:-10}"
    while [ "$(jq -r .headRefOid <<<"$pj")" != "$head" ]; do
        tries=$((tries - 1))
        [ "$tries" -gt 0 ] || no "GitHub does not have the head ${head:0:7} yet" "run this again in a minute"
        sleep 3
        gh_read "$repo" pr view "$url" --json "$PR_JSON" || away || no "gh could not read $url: $GH_ERR" "try again later"
        pj="$GH_OUT"
    done
    [ "$(jq -r '.mergeable // ""' <<<"$pj")" != CONFLICTING ] || no "the pull request has a conflict" "merge $base into the branch, resolve, push"
    if [ "$(jq -r .isDraft <<<"$pj")" = true ]; then
        gh_read "$repo" pr ready "$url" || away || die "MERGE FAILED $lane: gh pr ready $url failed: $GH_ERR; tell the user"
    fi
    # GitHub's own rules still hold: never --admin, --auto or --delete-branch
    if ! merge_pr; then
        verdict false "$failed" "tell the user"
        die "MERGE FAILED $lane: $failed; next: tell the user (nothing else was tried; never --admin)" 6
    fi
    merged_url="$url" hold=false
    gh_cache_patch "$repo" "$url" "$(jq -cn --arg now "$(now)" --arg h "$head" '{state: "MERGED", mergedAt: $now, headRefOid: $h, isDraft: false}')"
    verdict false "the pull request is MERGED" "engine.sh tick settles it"
    bash "$HERE/decide.sh" add --by merge --session "$session" --class merge --lane "$lane" --repo "$repo" \
        --what "merged $url ($method) at ${head:0:7}, checks bypassed" --why "the user's explicit word" \
        --source "the user: $text" --reversible partly --undo "revert the merge with a new pull request" >/dev/null ||
        echo "NOT RECORDED: tell the user $url was merged" >&2
    bash "$HERE/lane.sh" note --repo "$repo" --lane "$lane" --text "merged by the user's word, checks bypassed: $text" >/dev/null 2>&1 || true
    # the same settle step as a verified merge: the lane is merged at once, and the view is written
    bash "$HERE/engine.sh" merged --repo "$repo" --lane "$lane" >/dev/null 2>&1 || true
    [ -n "${HERDR_GRAPH_IN_TICK:-}" ] || bash "$HERE/engine.sh" tick --repo "$repo" --lane "$lane" >/dev/null 2>&1 || true
    printf 'MERGED %s %s (checks bypassed by the user)\n' "$lane" "$url"
    bash "$HERE/self-update.sh" merged --shown --repo "$repo" --session "$session" --pr "$url" ||
        echo "SELF-UPDATE FAILED: tell the user; self-update.sh run --repo $repo tries again" >&2
    exit 0
fi

# The user's word to merge this lane, every check kept (see the header).
if [ -n "$words" ]; then
    session="$(lane_session "$given_session" "$(jq -r '.owner // ""' <<<"$l")")"
    [ -z "${HERDR_GRAPH_IN_TICK:-}" ] || die "REFUSED: --words is the user's word, never the engine's" 6
    [ "${HERDR_GRAPH_LANE_AGENT:-}" != 1 ] && [ -z "${HERDR_GRAPH_VERIFY_FILE:-}" ] || die "REFUSED: --words is the user's word, never a lane agent's" 6
    for s in "$session" "$(default_session)"; do
        [ "$(afk_json "$s" | jq -r .state)" != on ] || die "REFUSED: never under AFK; the user turns AFK off, then says to merge" 6
    done
    ! looks_secret "$words" || die "SECRET: that looks like a token, key or password; it is never stored" 2
    [ -n "$url" ] || no "no pull request is recorded" "record it: lane.sh set --key pr"
    [ -n "$branch" ] || no "no branch is recorded" "record it: lane.sh set --key branch"
    case "$branch" in look/pr-*) no "a review lane never merges" "nothing to merge" ;; esac
    [ "$(jq -r '.pattern' <<<"$l")" != review ] || no "a review lane never merges" "nothing to merge"
    [ "$(jq -r '.state' <<<"$l")" != closed ] || no "the lane is closed" "nothing to merge"
    # GitHub computes whether an idle pull request can merge only when it is asked: wait for it
    tries="${HERDR_GRAPH_MERGE_TRIES:-10}"
    while :; do
        gh_read "$repo" pr view "$url" --json "$PR_JSON" || away || no "gh could not read $url: $GH_ERR" "try again later"
        jq -e 'objects' >/dev/null 2>&1 <<<"$GH_OUT" || no "gh gave no pull request for $url: $GH_ERR" "try again later"
        pj="$GH_OUT"
        [ "$(jq -r .state <<<"$pj")" = OPEN ] || break
        case "$(jq -r '.mergeable // ""' <<<"$pj")" in MERGEABLE | CONFLICTING) break ;; esac
        tries=$((tries - 1))
        [ "$tries" -gt 0 ] || break
        sleep "${HERDR_GRAPH_MERGE_POLL:-3}"
    done
    cache_pj
    case "$(jq -r '.state // ""' <<<"$pj")" in
        OPEN) ;;
        MERGED) merged_url="$url"; no "the pull request is MERGED" "engine.sh tick settles it" ;;
        *) no "the pull request is $(jq -r '.state // "unreadable"' <<<"$pj"): that is final" "a new lane for new work" ;;
    esac
    [ "$(jq -r .headRefName <<<"$pj")" = "$branch" ] || no "the pull request's head branch is not the lane's branch $branch" "record the lane's own pull request: lane.sh set --key pr"
    out="$(HERDR_GRAPH_MERGE_WORD=1 bash "$HERE/lane.sh" merge-word --repo "$repo" --lane "$lane" --text "$words" \
        --base "$(jq -r 'if (.baseRefName // "") != "" then .baseRefName else "main" end' <<<"$pj")" \
        --value "$(jq -r 'if .mergeable == "CONFLICTING" then "conflict" else "clean" end' <<<"$pj")" 2>&1)" || die "${out:-lane.sh merge-word failed}" 6
    bash "$HERE/session.sh" automerge on --session "$session" --repo "$repo" --lane "$lane" >/dev/null ||
        die "the user's word is recorded, but auto-merge could not be turned on for lane $lane" 1
    printf '%s; auto-merge is on for this lane: when a check holds it now, the engine merges it once the check passes\n' "$out"
    l="$(read_json "$file")" || die "could not read $file"
fi

# a definition that ends before the merge: only the user's word changes that, whatever auto-merge says
case "$(jq -r "$STATE_JQ$DONE_JQ"' def_end' <<<"$l")" in
    draft | ready) no "the definition ends before the merge (pr: $(jq -r "$STATE_JQ$DONE_JQ"' def_end' <<<"$l"))" "on the user's word, merge.sh run --lane $lane --words \"<the user's words>\"" ;;
esac
state="$(automerge_state "$session" "$repo" "$lane")"
case "$state" in "on "*) ;; *) no "auto-merge is off for this lane ($state): the merge waits for the user" "the user merges, or turns auto-merge on" ;; esac
[ -n "$url" ] || no "no pull request is recorded" "record it: lane.sh set --key pr"
[ -n "$branch" ] || no "no branch is recorded" "record it: lane.sh set --key branch"
case "$branch" in look/pr-*) no "a review lane never merges" "nothing to merge" ;; esac
[ "$(jq -r '.pattern' <<<"$l")" != review ] || no "a review lane never merges" "nothing to merge"
[ "$(jq -r '.state' <<<"$l")" != closed ] || no "the lane is closed" "nothing to merge"
# an open question holds the merge, but not one that a failed merge opened: with a network cause it
# is withdrawn, any other is tried again every HERDR_GRAPH_MERGE_RETRY seconds (600)
if ! jq -e '(.question // "") == ""' >/dev/null <<<"$l"; then
    passed_qs="[]"
    while IFS=$'\t' read -r id q; do
        [ -n "$id" ] || continue
        q="${q#*: }"
        if gh_unreachable 0 "${q%. Change the repository rule*}"; then
            [ "$cmd" != run ] || drop_question "$id" "its cause was a network error: the merge is tried again"
        elif [ $(($(date +%s) - tried)) -lt "${HERDR_GRAPH_MERGE_RETRY:-600}" ]; then continue
        fi
        passed_qs="$(jq -c --argjson i "$id" '. + [$i]' <<<"$passed_qs")"
    done <<<"$(merge_questions)"
    jq -e --argjson p "$passed_qs" 'has("questions") and all(.questions[]; .answer != null or ((.kind // "") | IN("close", "advice")) or (.id | IN($p[])))' >/dev/null <<<"$l" ||
        no "the lane has an open question" "ask the user"
fi
pattern="$(jq -r '.pattern' <<<"$l")"
if [ -z "$method" ]; then
    method=squash
    [ "$pattern" != atomic ] || method=rebase
fi
# the definition of done decides what a merge needs (src/done.sh, the one evaluator)
bad="$(jq -r "$STATE_JQ$DONE_JQ"'. as $l | [.graph | keys_unsorted[] | select($l.graph[.].after_merge != true) | select(. as $n | $l | node_ok($n) | not)] | join(", ")' <<<"$l")"
if [ -n "$bad" ]; then
    # a ready gate waits for nobody but the orchestrator (ready.sh says which are ready)
    start="$(bash "$HERE/ready.sh" --repo "$repo" --lane "$lane" 2>/dev/null | awk '$1 == "READY" && $3 == "gate" {print $2}' | jq -Rcn '[inputs]')"
    todo="$(jq -r 'map("start gate \(.) (gate.sh --detach)") | join(", ")' <<<"$start")"
    skip="$(jq -r '. as $l | def over($n): ($l.nodes[$n].status // "waiting") | IN("done", "skipped");
        [.nodes | to_entries[] | .key as $n | .value as $s | $l.graph[$n] as $g
            | {n: $n, s: $s.status, r: ($s.result // "pass"), human: ($g.human != null),
               writer: ($g.access == "write" or (($g.agent // "") | test("implementer"))),
               ready: all(($g.needs // [])[]; over(.))}] as $ns
        | [$ns[] | select(.s == "failed" or .s == "blocked" or (.s == "done" and .r != "pass"))] as $broken
        | [$ns[] | select(.writer and (.s | IN("done", "skipped") | not))] as $writers
        | if ($broken | length) > 0 then $broken[0] | "node \(.n) \(if .s == "blocked" then "is blocked" elif .s == "done" then "asks for \(.r)" else "failed" end)"
          elif ($writers | length) > 0 then $writers[0] | "\(if .s == "running" then "its implementer is running" else "it waits for its implementer" end) (\(.n))"
          elif (.question // "") != "" then "it has an open question"
          elif any($ns[]; (.human | not) and (.s == "running" or (.s == "waiting" and .ready))) then ""
          else "no gate or review of it runs or is next" end' <<<"$l")"
    land=""
    [ -n "$skip" ] || land=land
    no "nodes not passed: $bad" "${todo:-finish or retry them}" "$land"
fi
# a gate the engine skipped while the gates setting was off counts as passed: said as "(gates off)"
gatesoff=""
! jq -e 'any(.nodes | to_entries[]; .value.status == "skipped" and (.value.by // "") == "setting" and (.value.words // "gates off") == "gates off")' >/dev/null <<<"$l" || gatesoff=" (gates off)"
# a hotfix lane has no gate: its implementer's one self-review is its check (patterns/hotfix.yaml)
[ "$pattern" = hotfix ] || jq -e 'any(.graph[]; .gate)' >/dev/null <<<"$l" || no "the lane's graph has no gate: nothing was verified" "the user merges"
# "ask <n>: ..." is the form of a missing brief ask (orchestrate, "Check the brief before done")
# the definition's bots (engine.sh reads their reviews into .facts.bots; UNKNOWN never passes)
bots="$(jq -r "$STATE_JQ$DONE_JQ"' bot_lines | join("; ")' <<<"$l")"
[ -z "$bots" ] || no "a bot has not approved: $bots" "wait for the bot's review on the head"
# and the definition's before-merge criteria
asks="$(jq -r "$STATE_JQ$DONE_JQ"' unmet_custom(true) | join("; ")' <<<"$l")" || die "could not read $file"
[ -z "$asks" ] || no "an ask is not met: $asks" "send it to the implementer; once it is checked: lane.sh done-extra --met N"
if jq -e '.state != "done" and any((.done // [])[]; type == "object" and .human)' >/dev/null <<<"$l"; then
    no "a done check that asks the user is not met" "ask the user"
fi

wt="$(git -C "$repo" worktree list --porcelain | awk -v b="branch refs/heads/$branch" '/^worktree / {p = substr($0, 10)} $0 == b {print p; exit}')"
head="$(git -C "$repo" rev-parse --verify -q "refs/heads/$branch")" || no "branch $branch is not in $repo" "tell the user"
lane_checkout
[ -z "$wt" ] || [ -z "$(git -C "$wt" status --porcelain 2>/dev/null)" ] || no "the checkout has uncommitted changes ($wt)" "commit them or restore them, then push"
[ -n "$pj" ] || no "$pj_why" "sweep again later" land
# the checks of the pull request's own facts: once on the cached facts, and in run once more on
# the fresh read right before the merge
pj_identity() {
    [ "$(jq -r .state <<<"$pj")" = OPEN ] || case "$(jq -r .state <<<"$pj")" in
        MERGED) merged_url="$url"; no "the pull request is MERGED" "engine.sh tick settles it" ;;
        *) no "the pull request is $(jq -r .state <<<"$pj")" "tell the user" ;;
    esac
    want="$(jq -r "$STATE_JQ$DONE_JQ"' def_base' <<<"$l")"
    [ -z "$want" ] || [ "$(jq -r '.baseRefName // ""' <<<"$pj")" = "$want" ] || no "the pull request goes into $(jq -r '.baseRefName // "?"' <<<"$pj"), not $want (the definition's base)" "tell the user"
    [ "$(jq -r .headRefName <<<"$pj")" = "$branch" ] || no "the pull request's head branch is not the lane's branch $branch" "record the lane's own pull request: lane.sh set --key pr"
    if [ "$(jq -r .headRefOid <<<"$pj")" != "$head" ]; then
        # in run, a cached head older than a pushed branch head (a bump pushed just now) is no
        # refusal yet: the fresh read below checks the head GitHub has
        [ "$cmd" = run ] && [ -z "${fresh:-}" ] && [ "$(git -C "$repo" rev-parse -q --verify "refs/remotes/origin/$branch")" = "$head" ] ||
            no "the pull request's head $(jq -r '.headRefOid[0:7]' <<<"$pj") is not the checked branch head ${head:0:7}" "push the branch (or bring the checkout up to the pull request)" land
    fi
}
pj_review() {
    case "$(jq -r '.reviewDecision // ""' <<<"$pj")" in CHANGES_REQUESTED | REVIEW_REQUIRED) no "the pull request's review is $(jq -r .reviewDecision <<<"$pj")" "get the review the pull request asks for" ;; esac
}
pj_identity
# a pass on an older commit holds while the lane's own diff is the same (src/owndiff.sh)
base="$(jq -r 'if (.baseRefName // "") != "" then .baseRefName else "main" end' <<<"$pj")"
if git -C "$repo" remote get-url origin >/dev/null 2>&1; then
    # the versions and the lane's own diff are compared with the base as it is now
    git_limit -C "$repo" fetch -q origin "+refs/heads/$base:refs/remotes/origin/$base" 2>/dev/null ||
        no "could not fetch $base from origin" "sweep again later" land
fi
! git -C "$repo" rev-parse --verify -q "refs/remotes/origin/$base" >/dev/null || base="origin/$base"
stale="" todo=""
while IFS=$'\t' read -r n kind; do
    [ -n "$n" ] || continue
    stale="${stale:+$stale, }$n"
    todo="${todo:+$todo, }rerun $kind $n on ${head:0:7}"
done <<<"$(stale_passes "$repo" "$l" "$head" "$base")"
[ -z "$stale" ] || no "$stale passed on an older commit than the branch head ${head:0:7} and the lane's own diff against $base changed" "$todo" land
pj_review
# a merge without a new version is never installed (self-update.sh compares versions)
plugins="$(changed_plugins "$repo" "$base" "$head")" || no "the branch could not be compared with $base" "tell the user"
for name in $plugins; do
    theirs="$(version_in "$repo" "$base" "$name")"
    ours="$(version_in "$repo" "$head" "$name")"
    version_above "$ours" "$theirs" && continue
    # run sets the versions itself: bump-at-merge.sh in the lane's checkout, a push (never forced),
    # then the fresh read below waits until GitHub has that head and says whether it can merge
    if [ "$cmd" = run ] && { [ -n "$wt" ] || [ -n "$wt_broken" ]; } && git -C "$repo" remote get-url origin >/dev/null 2>&1; then
        bump_checkout
        settled_stop "$bwt" "$head"
        out="$(bash "$HERE/bump-at-merge.sh" --repo "$bwt" --base "$base" 2>&1)" ||
            no "plugin $name is at $ours on the branch, not above $theirs on $base, and the version bump refused: $(tail -1 <<<"$out")" "merge $base into the branch, resolve, push"
        new="$(git -C "$bwt" rev-parse HEAD)"
        if [ "$new" != "$head" ]; then
            settled_stop "$bwt" "$head"
            git -C "$bwt" push -q origin "HEAD:refs/heads/$branch" >/dev/null 2>&1 ||
                no "bumped at ${new:0:7}, but the push failed" "push the branch (never forced), then run this again" land
            head="$new" pushed=1
        fi
        break
    fi
    no "plugin $name is at $ours on the branch, not above $theirs on $base: the version is not set" \
        "run bash \"$HERE/bump-at-merge.sh\" --repo \"${wt:-<a checkout of $branch>}\" --base $base, then push (merge.sh run does it itself)" land
done
# A conflict in the version lines only needs no agent: bump-at-merge.sh resolves it, and refuses
# any other conflict, leaving the branch as it was (then this returns). It can arise only where
# the base moved a version. The new head is not merged here: CI has not run on it.
rebump() {
    local name fork moved="" out new
    { [ -n "$wt" ] || [ -n "$wt_broken" ]; } && git -C "$repo" remote get-url origin >/dev/null 2>&1 || return 0
    fork="$(git -C "$repo" merge-base "$base" "$head")" || return 0
    for name in $plugins; do [ "$(version_in "$repo" "$base" "$name")" = "$(version_in "$repo" "$fork" "$name")" ] || moved=1; done
    [ -n "$moved" ] || return 0
    [ "$cmd" = run ] || no "the pull request has a conflict, and $base moved a version" "merge.sh sweep (it re-bumps by itself when only the version lines conflict)"
    bump_checkout
    settled_stop "$bwt" "$head"
    out="$(bash "$HERE/bump-at-merge.sh" --repo "$bwt" --base "$base" 2>&1)" || return 0
    [[ "$out" == *"BUMPED "* ]] || return 0
    new="$(git -C "$bwt" rev-parse --short=7 HEAD)"
    settled_stop "$bwt" "$head"
    git -C "$bwt" push -q origin "HEAD:refs/heads/$branch" >/dev/null 2>&1 ||
        no "only the version lines conflicted: re-bumped at $new, but the push failed" "push the branch, then sweep again" land
    no "only the version lines conflicted: re-bumped and pushed $new" "sweep again once CI passes" land
}
pj_merge() {
    local land=""
    [ "$(jq -r '.mergeable // ""' <<<"$pj")" != CONFLICTING ] || rebump
    case "$(jq -r '.mergeable // ""' <<<"$pj")" in MERGEABLE) ;; CONFLICTING) no "the pull request has a conflict" "merge $base into the branch, resolve, push" ;; *) no "GitHub has not said yet whether it can merge" "sweep again later" land ;; esac
    # whether each GitHub check counts: billing and ignore-ci (src/ci.sh, the one place)
    ci_verdict "$pj" "$session" "$repo" "$lane" "$head"
    # a hotfix lane does not wait for CI that still runs (it has no gate); a check that failed blocks
    # it like any lane (a shellcheck finding is a failed CI job); GitHub's required checks still hold.
    # With the gate policy ci-browser it waits too: CI must have passed
    hotci=""
    if [ "$pattern" = hotfix ] && [ -z "$CI_REQUIRED" ] && [ -n "$CI_FAILED" ] && [ "$CI_RUNNING" -eq 1 ]; then
        hotci="$CI_FAILED" CI_FAILED="" CI_RUNNING=0
    fi
    [ "$CI_RUNNING" -eq 0 ] || land=land
    # checks that only still run can land; a failed one waits for a fix
    [ -z "$CI_FAILED" ] || no "CI checks not passed: $CI_FAILED" "wait for CI, or fix the failing check and push" "$land"
    # what the MERGE READY and MERGED lines, the record and the lane note say about CI
    ci_text="$CI_TEXT" ci_note=""
    [ -z "$hotci" ] || ci_text="$ci_text, not waited for: hotfix lane"
    [ "$ci_text" = "every CI check passed" ] || ci_note=" ($ci_text)"
}
pj_merge

# An atomic lane: a squash loses its commits, and a rebase can put a broken one on main unasked.
atomic_checks() {
    local range slug number answer shas broken="" a c why="" also="" names
    range="$(jq -r '.inputs.base // ""' <<<"$l")"
    [ -n "$range" ] || no "the lane has no base input: its commits cannot be checked" "tell the user"
    shas="$(git -C "$repo" rev-list "$range..$head" 2>/dev/null)" || no "git cannot list $range..${head:0:7}: fetch the base" "fetch the base, then sweep again" land
    for a in $(jq -r '.notes[]?.text | capture("^accept-broken (?<s>[0-9a-f]{7,40}):") | .s' <<<"$l"); do
        for c in $shas; do
            case "$c" in "$a"*) case " $broken " in *" ${c:0:7} "*) ;; *) broken="${broken:+$broken }${c:0:7}" ;; esac ;; esac
        done
    done
    if [ "$method" = rebase ]; then
        slug="$(jq -r '.url // ""' <<<"$pj" | sed -nE 's#^https?://[^/]+/([^/]+/[^/]+)/pull/[0-9]+.*#\1#p')"
        number="$(jq -r '.number // ""' <<<"$pj")"
        [ -n "$slug" ] && [ -n "$number" ] || no "gh gave no pull request URL and number" "sweep again later" land
        # the repository's setting from the facts cache (the batched query reads it); else one
        # read, kept in the cache
        answer="$(jq -r '.settings.rebaseMergeAllowed | if . == null then empty else tostring end' "$(gh_cache_file "$repo")" 2>/dev/null)"
        if [ -z "$answer" ] && gh_read "$repo" api "repos/$slug" --jq .allow_rebase_merge; then
            answer="$GH_OUT"
            case "$answer" in true | false) gh_cache_update "$repo" --argjson a "$answer" '.settings.rebaseMergeAllowed = $a' ;; esac
        elif [ -z "$answer" ]; then away || true
        fi
        case "$answer" in
            true) ;;
            false) why="the repository does not permit rebase" ;;
            *) why="gh could not say whether the repository permits rebase: $GH_ERR" ;;
        esac
        c="$(git -C "$repo" rev-list --merges "$range..$head")" || no "git cannot list the merge commits of $range..${head:0:7}" "tell the user"
        [ -z "$c" ] || why="${why:+$why; }the branch has merge commits"
        # GitHub's rebaseable, once per head (kept in the cached pull request with the head it is of)
        answer="$(gh_cache_pr "$repo" "$url" | jq -r --arg h "$head" 'select(.rebaseableHead == $h) | .rebaseable | tostring' 2>/dev/null)"
        if [ -z "$answer" ]; then
            if gh_read "$repo" api "repos/$slug/pulls/$number" --jq .rebaseable; then
                answer="$GH_OUT"
                case "$answer" in true | false) gh_cache_patch "$repo" "$url" "$(jq -cn --argjson r "$answer" --arg h "$head" '{rebaseable: $r, rebaseableHead: $h}')" ;; esac
            else
                away || answer="error"
            fi
        fi
        case "$answer" in
            true) ;;
            false) why="${why:+$why; }GitHub says rebaseable is false" ;;
            error) why="${why:+$why; }gh could not say whether the pull request is rebaseable: $GH_ERR" ;;
            *) why="${why:+$why; }GitHub has not said yet whether it is rebaseable: try later" ;;
        esac
    fi
    names="${broken// /, }"
    if [ -n "$why" ]; then
        [ -z "$broken" ] || also="; commit $names fails alone"
        no "rebase is not possible: $why$also. Ask the user, then pass --method:
  --method merge: each commit and a merge commit go on main, also the empty commit and the branch's merge commits${broken:+; the broken commit $names too}
  --method squash: one commit goes on main; the atomic commits are lost${broken:+; the broken commit $names is not a separate commit on main}" "ask the user"
    fi
    if [ -z "$given" ] && [ -n "$broken" ]; then
        no "commit $names fails alone (accept-broken). Ask the user, then pass --method:
  --method rebase: Each commit. The broken one is a separate commit that fails alone.
  --method squash: One commit. The broken commit is not a separate commit on main. The atomic commits are lost.
  --method merge: Each commit, the broken one too, and a merge commit." "ask the user"
    fi
}
[ "$pattern" != atomic ] || atomic_checks

if [ "$cmd" = run ]; then
    # the one fresh read of this one pull request right before the merge (src/gh.sh: the user's
    # budget and backoff); it goes into the cache, so a check that fails on it is not read again
    # before the next fetch
    # GitHub reads a pushed head, and computes whether it can merge, with a delay: wait for both,
    # at most HERDR_GRAPH_MERGE_TRIES reads (10), HERDR_GRAPH_MERGE_POLL seconds apart (3)
    tries="${HERDR_GRAPH_MERGE_TRIES:-10}"
    while :; do
        gh_read "$repo" pr view "$url" --json "$PR_JSON" || away || no "gh could not read $url: $GH_ERR" "sweep again later" land
        jq -e 'objects' >/dev/null 2>&1 <<<"$GH_OUT" || no "gh gave no pull request for $url: $GH_ERR" "sweep again later" land
        pj="$GH_OUT"
        [ "$(jq -r .state <<<"$pj")" = OPEN ] || break
        # another head is final unless this run pushed it just now; the same head waits only for mergeable
        if [ "$(jq -r .headRefOid <<<"$pj")" != "$head" ]; then [ -n "${pushed:-}" ] || break
        else case "$(jq -r '.mergeable // ""' <<<"$pj")" in MERGEABLE | CONFLICTING) break ;; esac; fi
        tries=$((tries - 1))
        [ "$tries" -gt 0 ] || break
        sleep "${HERDR_GRAPH_MERGE_POLL:-3}"
    done
    fresh=1
    cache_pj
    pj_identity
    pj_review
    pj_merge
fi
can_land
verdict true "ready to merge$ci_note$gatesoff" "merge.sh sweep"
if [ "$cmd" = check ]; then
    printf 'MERGE READY %s %s %s%s%s\n' "$lane" "$url" "$head" "$ci_note" "$gatesoff"
    exit 0
fi
if [ "$(jq -r .isDraft <<<"$pj")" = true ]; then
    gh_read "$repo" pr ready "$url" || away || die "MERGE FAILED $lane: gh pr ready $url failed: $GH_ERR; tell the user"
    gh_cache_patch "$repo" "$url" '{"isDraft": false}'
fi
if ! merge_pr; then
    # GitHub's own rules (a required check, a ruleset) are never bypassed: no --admin, a question
    hold=false skip="$failed" tried="$(date +%s)"
    verdict false "$failed" "$todo"
    # asked once: the same question stays open, one with another text takes the place of an old one
    if ! merge_questions | cut -f2- | grep -qxF -- "$question"; then
        while IFS=$'\t' read -r id _; do
            [ -z "$id" ] || drop_question "$id" "a later merge attempt failed in another way"
        done <<<"$(merge_questions)"
        bash "$HERE/lane.sh" ask --repo "$repo" --lane "$lane" --kind human --text "$question" >/dev/null 2>&1 || true
    fi
    die "MERGE FAILED $lane: $failed; next: $todo (nothing else was tried; never --admin)" 6
fi
merged_url="$url" hold=false
# the cache says MERGED at once: no sweep before the next fetch tries this one again
gh_cache_patch "$repo" "$url" "$(jq -cn --arg now "$(now)" '{state: "MERGED", mergedAt: $now}')"
verdict false "the pull request is MERGED" "engine.sh tick settles it"
bash "$HERE/decide.sh" add --by merge --session "$session" --class merge --lane "$lane" --repo "$repo" \
    --what "merged $url ($method) at ${head:0:7}$gatesoff" --why "$(if [ "$pattern" = hotfix ]; then echo "it is a hotfix lane (no gate; its implementer reviewed its own diff)"; elif [ -n "$gatesoff" ]; then echo "its reviews hold for that commit and its gates were skipped while the gates setting is off"; else echo "its gate and reviews hold for that commit"; fi); $ci_text" \
    --source "$(jq -r --arg s "auto-merge $state" 'if .merge_word then "the user: \(.merge_word.text)" else $s end' <<<"$l")" --reversible partly --undo "revert the merge with a new pull request" >/dev/null ||
    echo "NOT RECORDED: tell the user $url was merged" >&2
bash "$HERE/lane.sh" note --repo "$repo" --lane "$lane" --text "auto-merged $url at ${head:0:7}; $ci_text" >/dev/null 2>&1 || true
# the lane moves to merged at once (engine.sh merged: no wait for a busy tick or the fetcher), and
# the view is written; the tick then does the post-merge work (E.1, E.2)
bash "$HERE/engine.sh" merged --repo "$repo" --lane "$lane" >/dev/null 2>&1 || true
[ -n "${HERDR_GRAPH_IN_TICK:-}" ] || bash "$HERE/engine.sh" tick --repo "$repo" --lane "$lane" >/dev/null 2>&1 || true
printf 'MERGED %s %s%s%s\n' "$lane" "$url" "$ci_note" "$gatesoff"
# the merge stands whatever the update does
bash "$HERE/self-update.sh" merged --shown --repo "$repo" --session "$session" --pr "$url" ||
    echo "SELF-UPDATE FAILED: tell the user; self-update.sh run --repo $repo tries again" >&2
