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
# A refusal reads "NOT MERGEABLE: <lane>: <reason>; next: <action>". The last verdict of each
# lane is kept in <lane folder>/merge/<lane>.json, which status.sh shows as "waiting to merge".
# Why a script: a merge cannot be unsent, so every condition is checked here, from the lane file,
# the checkout and a fresh gh answer, and the merge is pinned to the checked commit:
#   auto-merge is on for the lane (session.sh automerge; off by default); the pull request is
#   recorded (lane.sh set --key pr, or a pr node); not a review lane; no open question; every
#   node done with a pass, or skipped (a gate or a review is never skipped), with at least one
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
#   passed.
# --method: squash by default; for an atomic lane (stored pattern atomic) rebase, and it checks,
# before anything changes: for rebase, (1) the repository permits it, (2) <base>..<head> holds no
# merge commit, (3) GitHub says rebaseable; with no --method, (4) no lane note accept-broken names
# a commit of <base>..<head>. One message names all that fail and what each other method does. It
# never changes the method by itself.
# A merged pull request comes before every other condition: "the pull request is MERGED; next: run
# cleanup.sh check", whatever the nodes say. A gate that is ready and was never recorded gets
# "start gate <node> (gate.sh --detach)" as its next action.
# A draft is marked ready first, since GitHub merges no draft. Never --admin, --auto or
# --delete-branch; never approves. It pushes only in one case, and only in run: GitHub reports a
# conflict that is in the version lines only, so it runs bump-at-merge.sh in the lane's
# checkout and pushes the lane's branch (never forced); a later sweep merges. A CI job GitHub never started over billing is
# reported in GitHub's words (from the check run's annotations). The merge is recorded for the user like any AFK
# decision (decide.sh), whether or not AFK is on.
# Exit codes: 0 ok, 1 error (gh refused), 2 usage, 6 not mergeable.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/owndiff.sh
. "$HERE/src/owndiff.sh"

USAGE="merge.sh check|run|sweep [--lane L] [--repo DIR] [--session S] [--method squash|merge|rebase]"
cmd="${1:-}"
case "$cmd" in check | run | sweep) shift ;; *) usage "$USAGE" ;; esac
repo="$(pwd)" lane="" session="" method="" given=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        --method) need_value "$1" $#; method="$2" given=1; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
if [ "$cmd" = sweep ]; then [ -z "$lane" ] || usage "$USAGE"; else [ -n "$lane" ] || usage "$USAGE"; fi
case "${given:+x}$method" in '' | xsquash | xmerge | xrebase) ;; *) die "--method must be squash, merge or rebase" 2 ;; esac
require_tools jq yq git
GH="${GRAPH_GH:-gh}"
repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2

# the lane's recorded pull request: .pr, else a URL a node points to
PR_JQ='. as $l | if (.pr // "") != "" then .pr else ([.graph | to_entries[] | select(.value.pr) | .key as $k | $l.nodes[$k].ref // "" | select(test("^https?://"))] | .[0] // "") end'

if [ "$cmd" = sweep ]; then
    session="${session:-$(default_session)}"
    me="$(session_json "$session" | jq -r --arg s "$session" 'if (.orchestrator // "") != "" then .orchestrator else $s end')"
    for f in "$(lane_dir "$repo")"/*.yaml; do
        [ -f "$f" ] || continue
        lane="$(basename "$f" .yaml)"
        l="$(read_json "$f")" || { printf 'WAIT %s the lane file could not be read; next: tell the user\n' "$lane"; continue; }
        jq -e '.status != "closed" and .pattern != "review" and ((.branch // "") | startswith("look/pr-") | not)' >/dev/null <<<"$l" || continue
        [ -n "$(jq -r "$PR_JQ" <<<"$l")" ] || continue
        case "$(automerge_state "$session" "$repo" "$lane")" in "on "*) ;; *) continue ;; esac
        # another orchestrator's lane is its own to merge
        owner="$(jq -r '.owner // ""' <<<"$l")"
        if [ -n "$owner" ] && [ "$owner" != "$me" ] && [ "$(lane_session "" "$owner")" != "$session" ]; then continue; fi
        out="$(bash "$HERE/merge.sh" run --repo "$repo" --lane "$lane" --session "$session" ${given:+--method "$method"} 2>&1)"
        rc=$?
        merged="$(grep -m1 "^MERGED $lane " <<<"$out")"
        if [ -n "$merged" ]; then
            printf '%s\n' "$merged"
            # what else the merge said (not recorded, the self-update's lines)
            grep -vxF -- "$merged" <<<"$out" >&2
        elif [ "$rc" -eq 6 ] && [[ "$out" == *"NOT MERGEABLE: $lane: "* ]]; then
            printf 'WAIT %s %s\n' "$lane" "$(tr '\n' ' ' <<<"${out#*"NOT MERGEABLE: $lane: "}" | sed 's/ *$//')"
        else
            printf 'WAIT %s %s; next: tell the user, and try nothing else\n' "$lane" "$(tr '\n' ' ' <<<"$out" | sed 's/ *$//')"
        fi
    done
    exit 0
fi

file="$(lane_file "$repo" "$lane")"
[ -f "$file" ] || die "NO LANE: $lane" 6
session="${session:-$(default_session)}"
cache="$(lane_dir "$repo")/merge/$lane.json"
branch=""
# for status.sh: the lane's merged pull request, and the gates that are ready to start
merged_url="" start="[]"

verdict() { # ready true|false, reason, next action: kept for status.sh
    local h=""
    [ -z "$branch" ] || h="$(git -C "$repo" rev-parse --verify -q "refs/heads/$branch")"
    mkdir -p "${cache%/*}" 2>/dev/null &&
        jq -cn --argjson ok "$1" --arg r "$2" --arg n "$3" --arg h "$h" --arg at "$(now)" \
            --arg m "$merged_url" --argjson s "$start" \
            '{ready: $ok, reason: $r, next: $n, head: $h, at: $at, merged: $m, start: $s}' >"$cache.$$" && mv "$cache.$$" "$cache"
}
no() { # reason, next action
    verdict false "$1" "$2"
    die "NOT MERGEABLE: $lane: $1; next: $2" 6
}

command -v "$GH" >/dev/null 2>&1 || no "gh is not installed" "tell the user"
l="$(read_json "$file")" || die "could not read $file"
branch="$(jq -r '.branch // ""' <<<"$l")"
url="$(jq -r "$PR_JQ" <<<"$l")"
pj=""
if [ -n "$url" ] && [ "$(jq -r '.pattern' <<<"$l")" != review ] && [[ "$branch" != look/pr-* ]] && [ "$(jq -r '.status' <<<"$l")" != closed ]; then
    pj="$(cd "$repo" && "$GH" pr view "$url" --json state,url,number,headRefOid,headRefName,baseRefName,isDraft,reviewDecision,mergeable,statusCheckRollup 2>/dev/null)" || pj=""
    # merged is final: no node, setting or check changes what comes next
    if jq -e --arg b "$branch" '.state == "MERGED" and ($b == "" or .headRefName == $b)' >/dev/null 2>&1 <<<"$pj"; then
        merged_url="$url"
        no "the pull request is MERGED" "run cleanup.sh check"
    fi
fi

state="$(automerge_state "$session" "$repo" "$lane")"
case "$state" in "on "*) ;; *) no "auto-merge is off for this lane ($state): the merge waits for the user" "the user merges, or turns auto-merge on" ;; esac
[ -n "$url" ] || no "no pull request is recorded" "record it: lane.sh set --key pr"
[ -n "$branch" ] || no "no branch is recorded" "record it: lane.sh set --key branch"
case "$branch" in look/pr-*) no "a review lane never merges" "nothing to merge" ;; esac
[ "$(jq -r '.pattern' <<<"$l")" != review ] || no "a review lane never merges" "nothing to merge"
[ "$(jq -r '.status' <<<"$l")" != closed ] || no "the lane is closed" "nothing to merge"
jq -e '(.question // "") == ""' >/dev/null <<<"$l" || no "the lane has an open question" "ask the user"
pattern="$(jq -r '.pattern' <<<"$l")"
if [ -z "$method" ]; then
    method=squash
    [ "$pattern" != atomic ] || method=rebase
fi
bad="$(jq -r '. as $l | [.nodes | to_entries[] | .key as $n | .value as $s | $l.graph[$n] as $g
    | select((($s.status == "done" and (($s.result // "pass") == "pass"))
              or ($s.status == "skipped" and ($g.gate // "") == "" and (($g.agent // "") | test("review") | not))) | not) | $n] | join(", ")' <<<"$l")"
if [ -n "$bad" ]; then
    # a ready gate waits for nobody but the orchestrator (ready.sh says which are ready)
    start="$(bash "$HERE/ready.sh" --repo "$repo" --lane "$lane" 2>/dev/null | awk '$1 == "READY" && $3 == "gate" {print $2}' | jq -Rcn '[inputs]')"
    todo="$(jq -r 'map("start gate \(.) (gate.sh --detach)") | join(", ")' <<<"$start")"
    no "nodes not passed: $bad" "${todo:-finish or retry them}"
fi
jq -e 'any(.graph[]; .gate)' >/dev/null <<<"$l" || no "the lane's graph has no gate: nothing was verified" "the user merges"
# "ask <n>: ..." is the form of a missing brief ask (orchestrate, "Check the brief before done")
asks="$(jq -r '[(.done_extra // [])[] | select(.met != true) | .text | select(test("^\\s*ask\\s*#?[0-9]"; "i"))] | join("; ")' <<<"$l")" || die "could not read $file"
[ -z "$asks" ] || no "an ask is not met: $asks" "send it to the implementer; once it is checked: lane.sh done-extra --met N"
if jq -e '.status != "done" and any((.done // [])[]; type == "object" and .human)' >/dev/null <<<"$l"; then
    no "a done check that asks the user is not met" "ask the user"
fi

wt="$(git -C "$repo" worktree list --porcelain | awk -v b="branch refs/heads/$branch" '/^worktree / {p = substr($0, 10)} $0 == b {print p; exit}')"
head="$(git -C "$repo" rev-parse --verify -q "refs/heads/$branch")" || no "branch $branch is not in $repo" "tell the user"
[ -z "$wt" ] || [ -z "$(git -C "$wt" status --porcelain 2>/dev/null)" ] || no "the checkout has uncommitted changes ($wt)" "commit them or restore them, then push"
[ -n "$pj" ] || no "gh could not read $url" "sweep again later"
[ "$(jq -r .state <<<"$pj")" = OPEN ] || case "$(jq -r .state <<<"$pj")" in
    MERGED) no "the pull request is MERGED" "run cleanup.sh check" ;;
    *) no "the pull request is $(jq -r .state <<<"$pj")" "tell the user" ;;
esac
[ "$(jq -r .headRefName <<<"$pj")" = "$branch" ] || no "the pull request's head branch is not the lane's branch $branch" "record the lane's own pull request: lane.sh set --key pr"
[ "$(jq -r .headRefOid <<<"$pj")" = "$head" ] || no "the pull request's head $(jq -r '.headRefOid[0:7]' <<<"$pj") is not the checked branch head ${head:0:7}" "push the branch (or bring the checkout up to the pull request)"
# a pass on an older commit holds while the lane's own diff is the same (src/owndiff.sh)
base="$(jq -r 'if (.baseRefName // "") != "" then .baseRefName else "main" end' <<<"$pj")"
if git -C "$repo" remote get-url origin >/dev/null 2>&1; then
    # the versions and the lane's own diff are compared with the base as it is now
    git -C "$repo" fetch -q origin "+refs/heads/$base:refs/remotes/origin/$base" 2>/dev/null ||
        no "could not fetch $base from origin" "sweep again later"
fi
! git -C "$repo" rev-parse --verify -q "refs/remotes/origin/$base" >/dev/null || base="origin/$base"
stale="" todo=""
while IFS=$'\t' read -r n kind passed; do
    [ -n "$n" ] || continue
    ! pass_holds "$repo" "${passed#-}" "$head" "$base" || continue
    stale="${stale:+$stale, }$n"
    todo="${todo:+$todo, }rerun $kind $n on ${head:0:7}"
# A review that does not need the last implementer node reviewed something else (a plan): its pass
# does not hang on the head. A skipped implementer node changed nothing.
done <<<"$(jq -r '. as $l
    | def before($n): ($l.graph[$n].needs // [])[] | ., before(.);
      [$l.graph | to_entries[] | select((.value.access == "write" or ((.value.agent // "") | test("implementer")))
          and $l.nodes[.key].status != "skipped") | .key] as $impls
    | ($impls - [$impls[] | before(.)]) as $last
    | .nodes | to_entries[] | .key as $n | .value as $s | $l.graph[$n] as $g
    | select($s.status == "done" and (($g.gate // "") != "" or (($g.agent // "") | test("review"))
          and (($last | length) == 0 or any(before($n); IN($last[])))))
    | [$n, (if ($g.gate // "") != "" then "gate" else "review" end), ($s.head // "-")] | @tsv' <<<"$l")"
[ -z "$stale" ] || no "$stale passed on an older commit than the branch head ${head:0:7} and the lane's own diff against $base changed" "$todo"
case "$(jq -r '.reviewDecision // ""' <<<"$pj")" in CHANGES_REQUESTED | REVIEW_REQUIRED) no "the pull request's review is $(jq -r .reviewDecision <<<"$pj")" "get the review the pull request asks for" ;; esac
# a merge without a new version is never installed (self-update.sh compares versions)
plugins="$(changed_plugins "$repo" "$base" "$head")" || no "the branch could not be compared with $base" "tell the user"
for name in $plugins; do
    theirs="$(version_in "$repo" "$base" "$name")"
    ours="$(version_in "$repo" "$head" "$name")"
    version_above "$ours" "$theirs" || no "plugin $name is at $ours on the branch, not above $theirs on $base: the version is not set" \
        "run bash \"$HERE/bump-at-merge.sh\" --repo \"${wt:-<a checkout of $branch>}\" --base $base, then push"
done
# A conflict in the version lines only needs no agent: bump-at-merge.sh resolves it, and refuses
# any other conflict, leaving the branch as it was (then this returns). It can arise only where
# the base moved a version. The new head is not merged here: CI has not run on it.
rebump() {
    local name fork moved="" out new
    [ -n "$wt" ] && git -C "$repo" remote get-url origin >/dev/null 2>&1 || return 0
    fork="$(git -C "$repo" merge-base "$base" "$head")" || return 0
    for name in $plugins; do [ "$(version_in "$repo" "$base" "$name")" = "$(version_in "$repo" "$fork" "$name")" ] || moved=1; done
    [ -n "$moved" ] || return 0
    [ "$cmd" = run ] || no "the pull request has a conflict, and $base moved a version" "merge.sh sweep (it re-bumps by itself when only the version lines conflict)"
    out="$(bash "$HERE/bump-at-merge.sh" --repo "$wt" --base "$base" 2>&1)" || return 0
    [[ "$out" == *"BUMPED "* ]] || return 0
    new="$(git -C "$wt" rev-parse --short=7 HEAD)"
    git -C "$wt" push -q origin "HEAD:refs/heads/$branch" >/dev/null 2>&1 ||
        no "only the version lines conflicted: re-bumped at $new, but the push failed" "push the branch, then sweep again"
    no "only the version lines conflicted: re-bumped and pushed $new" "sweep again once CI passes"
}
[ "$(jq -r '.mergeable // ""' <<<"$pj")" != CONFLICTING ] || rebump
case "$(jq -r '.mergeable // ""' <<<"$pj")" in MERGEABLE) ;; CONFLICTING) no "the pull request has a conflict" "merge $base into the branch, resolve, push" ;; *) no "GitHub has not said yet whether it can merge" "sweep again later" ;; esac
checks="$(jq -r '[(.statusCheckRollup // [])[] | select(if has("conclusion") or has("status")
        then (.status != "COMPLETED" or ((.conclusion // "") | IN("SUCCESS", "NEUTRAL", "SKIPPED") | not))
        else (.state != "SUCCESS") end) | .name // .context // "check"] | join(", ")' <<<"$pj")"
if [ -n "$checks" ]; then
    # a job GitHub never started over billing is no failure of the branch's; an Actions job's id
    # is its check run's id
    billing="The job was not started because recent account payments have failed or your spending limit needs to be increased"
    slug="$(jq -r '.url // "" | capture("^https?://[^/]+/(?<r>[^/]+/[^/]+)/pull/").r' <<<"$pj" 2>/dev/null)"
    for id in $(jq -r '(.statusCheckRollup // [])[] | select(.conclusion == "FAILURE" or .conclusion == "STARTUP_FAILURE")
            | .detailsUrl // "" | capture("/(job|runs)/(?<id>[0-9]+)/?$").id' <<<"$pj"); do
        [ -n "$slug" ] || break
        notes="$(cd "$repo" && "$GH" api "repos/$slug/check-runs/$id/annotations" 2>/dev/null)" || continue
        ! jq -e --arg m "$billing" 'any(.[]?; (.message // "") | contains($m))' >/dev/null 2>&1 <<<"$notes" ||
            no "$billing" "the user must fix GitHub billing"
    done
    no "CI checks not passed: $checks" "wait for CI, or fix the failing check and push"
fi

# An atomic lane: a squash loses its commits, and a rebase can put a broken one on main unasked.
atomic_checks() {
    local range slug number answer shas broken="" a c why="" also="" names
    range="$(jq -r '.inputs.base // ""' <<<"$l")"
    [ -n "$range" ] || no "the lane has no base input: its commits cannot be checked" "tell the user"
    shas="$(git -C "$repo" rev-list "$range..$head" 2>/dev/null)" || no "git cannot list $range..${head:0:7}: fetch the base" "fetch the base, then sweep again"
    for a in $(jq -r '.notes[]?.text | capture("^accept-broken (?<s>[0-9a-f]{7,40}):") | .s' <<<"$l"); do
        for c in $shas; do
            case "$c" in "$a"*) case " $broken " in *" ${c:0:7} "*) ;; *) broken="${broken:+$broken }${c:0:7}" ;; esac ;; esac
        done
    done
    if [ "$method" = rebase ]; then
        slug="$(jq -r '.url // ""' <<<"$pj" | sed -nE 's#^https?://[^/]+/([^/]+/[^/]+)/pull/[0-9]+.*#\1#p')"
        number="$(jq -r '.number // ""' <<<"$pj")"
        [ -n "$slug" ] && [ -n "$number" ] || no "gh gave no pull request URL and number" "sweep again later"
        if answer="$(cd "$repo" && "$GH" api "repos/$slug" --jq .allow_rebase_merge 2>/dev/null)"; then
            [ "$answer" = true ] || why="the repository does not permit rebase"
        else
            why="gh could not say whether the repository permits rebase"
        fi
        c="$(git -C "$repo" rev-list --merges "$range..$head")" || no "git cannot list the merge commits of $range..${head:0:7}" "tell the user"
        [ -z "$c" ] || why="${why:+$why; }the branch has merge commits"
        if answer="$(cd "$repo" && "$GH" api "repos/$slug/pulls/$number" --jq .rebaseable 2>/dev/null)"; then
            case "$answer" in
                true) ;;
                false) why="${why:+$why; }GitHub says rebaseable is false" ;;
                *) why="${why:+$why; }GitHub has not said yet whether it is rebaseable: try later" ;;
            esac
        else
            why="${why:+$why; }gh could not say whether the pull request is rebaseable"
        fi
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

verdict true "ready to merge" "merge.sh sweep"
if [ "$cmd" = check ]; then
    printf 'MERGE READY %s %s %s\n' "$lane" "$url" "$head"
    exit 0
fi
if [ "$(jq -r .isDraft <<<"$pj")" = true ]; then
    (cd "$repo" && "$GH" pr ready "$url") >/dev/null 2>&1 || die "MERGE FAILED $lane: gh pr ready $url failed; tell the user"
fi
out="$(cd "$repo" && "$GH" pr merge "$url" "--$method" --match-head-commit "$head" 2>&1)" ||
    { verdict false "gh pr merge failed" "tell the user"; die "MERGE FAILED $lane: gh pr merge $url failed: $out
Nothing else was tried; tell the user."; }
merged_url="$url"
verdict false "the pull request is MERGED" "run cleanup.sh check"
bash "$HERE/decide.sh" add --by merge --session "$session" --class merge --lane "$lane" --repo "$repo" \
    --what "merged $url ($method) at ${head:0:7}" --why "its gate and reviews hold for that commit, and every CI check passed" \
    --source "auto-merge $state" --reversible partly --undo "revert the merge with a new pull request" >/dev/null ||
    echo "NOT RECORDED: tell the user $url was merged" >&2
bash "$HERE/lane.sh" note --repo "$repo" --lane "$lane" --text "auto-merged $url at ${head:0:7}" >/dev/null 2>&1 || true
printf 'MERGED %s %s\n' "$lane" "$url"
# the merge stands whatever the update does
bash "$HERE/self-update.sh" merged --shown --repo "$repo" --session "$session" --pr "$url" ||
    echo "SELF-UPDATE FAILED: tell the user; self-update.sh run --repo $repo tries again" >&2
