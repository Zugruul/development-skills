#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329  # literal $GRAPH_* and note text; the helpers run through at()
# section-atomic.sh -- sourced by run-tests.sh; do not run standalone.
# The atomic lane type: its graph (order, loop, no retry edge on commits), the per-commit
# check, the one-finding-one-commit check, lane.sh set --key quick, the push remote commands
# in the router, and merge.sh's method default and four checks against a stub gh.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== atomic: the graph =="

AT_TMP="$(mktemp -d)"
AT_REPO="$AT_TMP/repo"
AT_STATE_OLD="$XDG_STATE_HOME"
export XDG_STATE_HOME="$AT_TMP/state" XDG_CONFIG_HOME="$AT_TMP/config"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q -b main "$AT_REPO"
printf 'ignored.env\n' >"$AT_REPO/.gitignore"
printf 'true\n' >"$AT_REPO/build.sh"
git -C "$AT_REPO" add . && git -C "$AT_REPO" commit -qm init
printf '{}' >"$AT_TMP/state.json"
a_() { local s="$1"; shift; (cd "$AT_REPO" && { [ "$s" != merge ] || gh_stub_cache "$AT_REPO" "$AT_TMP"; } && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$AT_TMP" GH_STUB_DIR="$AT_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
at_lf() { yq -r "$2" "$AT_REPO/.git/herdr-graph/$1.yaml"; }
at() { # name, wanted exit code, wanted text, command...
    local name="$1" want="$2" text="$3" out rc
    shift 3
    out="$("$@" 2>&1)"
    rc=$?
    check_rc "$name (exit)" "$want" "$rc"
    check "$name" "$text" "$out"
}
at_new() { # lane, extra lane new args...
    local l="$1"
    shift
    a_ lane new --repo "$AT_REPO" --lane "$l" --pattern atomic --idea "add a thing" --gate "true" "$@"
}
AT_IN=(--input "quick=bash build.sh" --input base=main --input remote=origin)

at "atomic is a shipped pattern" 0 "(plugin)" a_ check-pattern --name atomic --repo "$AT_REPO"
for missing in quick base remote; do
    args=()
    for kv in "quick=true" "base=main" "remote=origin"; do
        [ "${kv%%=*}" = "$missing" ] || args+=(--input "$kv")
    done
    at "a lane without $missing is refused" 2 "MISSING INPUT: $missing" at_new "no-$missing" "${args[@]}"
done
# a gate of "true" passes at once (engine.sh start_ready, #716): lane g runs a real gate, so the
# order shows tests ready after commits (no workspace: the engine opens no gate tab)
at_new g "${AT_IN[@]}" --gate "bash build.sh" >/dev/null 2>&1
check "the implementer brief names the base and the push remote" "add a thing. Base ref: main. Push remote: origin" "$(at_lf g '.graph.impl.brief')"
check_absent "and holds no copy of the quick command" "build.sh" "$(at_lf g '.graph.impl.brief')"
check "the quick command is a lane input" "bash build.sh" "$(at_lf g '.inputs.quick')"
check "lane list shows the bare name" "g	open	atomic" "$(a_ lane list --repo "$AT_REPO")"

at_node_done() { # lane, node, [result]: a pr node is done only with the URL of the implementer's pull request
    local ref=()
    [ "$(at_lf "$1" ".graph[\"$2\"] | has(\"pr\")")" != true ] || ref=(--ref https://github.com/o/r/pull/7)
    fixture_posted "$AT_REPO/.git/herdr-graph/$1.yaml" "$2"
    a_ lane node --repo "$AT_REPO" --lane "$1" --node "$2" --status "done" --result "${3:-pass}" ${ref[@]+"${ref[@]}"} >/dev/null
}
at_done() { at_node_done g "$1" "${2:-pass}"; }
at_ready() { a_ ready --repo "$AT_REPO" --lane g; }
check "at the start only the empty draft pull request is ready" "READY open pr draft" "$(at_ready)"
check_rc "and nothing else" 1 "$(at_ready | grep -c .)"
for step in "open|READY impl agent atomic-implementer" "impl|READY publish pr draft" "publish|READY commits gate" "commits|READY tests gate bash build.sh" "tests|READY review agent reviewer"; do
    at_done "${step%%|*}"
    check "after ${step%%|*}" "${step#*|}" "$(at_ready)"
    check_rc "after ${step%%|*}: one node" 1 "$(at_ready | grep -c .)"
done

echo "== atomic: the loop and the shared retry budget =="
at_done review changes
at "a review that asks for changes retries impl" 0 "RETRY g impl 1" a_ lane retry --repo "$AT_REPO" --lane g --node review
check "after the retry only impl is ready" "READY impl agent atomic-implementer" "$(at_ready)"
check_rc "and only impl" 1 "$(at_ready | grep -c .)"
check "open stays done" "done" "$(at_lf g '.nodes.open.status')"
at_fail() { HERDR_GRAPH_IN_TICK=1 a_ lane node --repo "$AT_REPO" --lane g --node "$1" --status failed --result fail --exit 1 >/dev/null; }
for n in impl publish commits; do at_done "$n"; done
at_fail tests
at "one review retry and one gate retry share the count" 0 "RETRY g impl 2" a_ lane retry --repo "$AT_REPO" --lane g --node tests
for i in 3 4 5 6; do
    for n in impl publish commits; do at_done "$n"; done
    at_fail tests
    at "retry $i" 0 "RETRY g impl $i" a_ lane retry --repo "$AT_REPO" --lane g --node tests
done
for n in impl publish commits; do at_done "$n"; done
at_fail tests
at "no limit (plan G.7): the 7th retry runs" 0 "RETRY g impl 7" a_ lane retry --repo "$AT_REPO" --lane g --node tests

at_new nr "${AT_IN[@]}" >/dev/null 2>&1
for n in open impl publish; do at_node_done nr "$n"; done
a_ lane node --repo "$AT_REPO" --lane nr --node commits --status failed --result fail --exit 1 >/dev/null
at "commits has no retry edge" 7 "NO RETRY: node commits" a_ lane retry --repo "$AT_REPO" --lane nr --node commits
check "and NO RETRY adds no question to the engine's one" "1" "$(at_lf nr '.questions | length')"
check "the tick routes it to the orchestrator, who asks with the four choices" "DO nr ask commits" "$(a_ engine tick --repo "$AT_REPO" --no-gh 2>&1)"
check "and records the question, so the lane waits under NEEDS YOU" "1 failed commits" "$(at_lf nr '.questions | length') $(at_lf nr '.questions[0].kind + " " + .questions[0].node')"
a_ lane ask --person access --repo "$AT_REPO" --lane nr --node commits --text "what now?" >/dev/null
check "the orchestrator's text takes its place, no second question" "1 what now?" "$(at_lf nr '.questions | length') $(at_lf nr '.questions[0].text')"
a_ lane answer --repo "$AT_REPO" --lane nr --text "run the gate again" >/dev/null
check "after ask and answer the gate is ready again" "READY commits gate" "$(a_ ready --repo "$AT_REPO" --lane nr)"

echo "== atomic: lane.sh set --key quick =="
a_ lane set --repo "$AT_REPO" --lane nr --key quick --value "make check" >/dev/null 2>&1
check "set --key quick changes the input" "make check" "$(at_lf nr '.inputs.quick')"
check "and writes no top-level key" "false" "$(at_lf nr 'has("quick")')"
at "an empty quick command is refused" 2 "quick" a_ lane set --repo "$AT_REPO" --lane nr --key quick --value ""

echo "== atomic: the per-commit check =="
AT_WT="$AT_TMP/wt"
git -C "$AT_REPO" worktree add -q -b feat/cc "$AT_WT" main
git -C "$AT_WT" commit -q --allow-empty -m "chore: open"
printf 'secret\n' >"$AT_WT/ignored.env"
printf 'false\n' >"$AT_WT/build.sh" && git -C "$AT_WT" commit -qam "feat: broken"
AT_BROKEN="$(git -C "$AT_WT" rev-parse HEAD)"
printf 'true\n' >"$AT_WT/build.sh" && git -C "$AT_WT" commit -qam "fix: repair"
at_new cc "${AT_IN[@]}" >/dev/null 2>&1
at_quick() { a_ lane set --repo "$AT_REPO" --lane cc --key quick --value "$1" >/dev/null; }
at_note() { a_ lane note --repo "$AT_REPO" --lane cc --text "$1" >/dev/null; }
at_unnote() { yq -i 'del(.notes)' "$AT_REPO/.git/herdr-graph/cc.yaml"; }
cc() { (cd "$AT_WT" && bash "$PLUGIN/scripts/commit-check.sh" --lane cc --repo "$AT_REPO" "$@"); }
at_quick "echo run >>'$AT_TMP/runs'; bash build.sh"
: >"$AT_TMP/runs"
at "one commit: a good one passes" 0 "ok " cc --commit HEAD
check_rc "one commit runs the quick command once" 1 "$(wc -l <"$AT_TMP/runs" | tr -d ' ')"
at "one commit: a broken one fails" 1 "FAIL ${AT_BROKEN:0:7}" cc --commit "$AT_BROKEN"
at "gate: a broken commit under a good head fails" 1 "FAIL ${AT_BROKEN:0:7}" cc
at "gate: the empty commit is skipped" 1 "SKIP" cc
at "gate: lane and repository come from GRAPH_*" 1 "FAIL ${AT_BROKEN:0:7}" env GRAPH_LANE=cc GRAPH_REPO="$AT_REPO" bash -c "cd '$AT_WT' && bash '$PLUGIN/scripts/commit-check.sh'"
at_note "accept-trailer $AT_BROKEN: user words"
at "accept-trailer does not skip the quick check" 1 "FAIL ${AT_BROKEN:0:7}" cc
at_unnote
at_note "accept-broken ${AT_BROKEN:0:12}: user words"
at "only accept-broken skips, and says so" 0 "ACCEPTED-BROKEN ${AT_BROKEN:0:7}" cc
at "one-commit mode ignores accept notes" 1 "FAIL" cc --commit "$AT_BROKEN"
at_unnote
at_quick "false"
at "a changed quick command is used" 1 "FAIL" cc
at_quick none
at "quick=none says that the check is off" 0 "PER-COMMIT CHECK OFF" cc
at_quick true
at "it runs with GIT_DIR and GIT_WORK_TREE set" 0 "ok " env GIT_DIR="$AT_REPO/.git/worktrees/wt" GIT_WORK_TREE="$AT_WT" bash -c "cd '$AT_WT' && bash '$PLUGIN/scripts/commit-check.sh' --lane cc --repo '$AT_REPO'"
check "and the ignored file in the lane checkout stays" "secret" "$(cat "$AT_WT/ignored.env" 2>&1)"
mkdir -p "$AT_TMP/shim"
AT_GIT="$(command -v git)"
printf '#!/bin/sh\ncase "$*" in *"worktree add"*) exit 1 ;; *"clean "*|*"checkout "*) echo "$*" >>"%s" ;; esac\nexec %s "$@"\n' "$AT_TMP/cleans" "$AT_GIT" >"$AT_TMP/shim/git"
chmod +x "$AT_TMP/shim/git"
: >"$AT_TMP/cleans"
at "a failed worktree add stops" 1 "NO TEMPORARY WORKTREE" env PATH="$AT_TMP/shim:$PATH" bash -c "cd '$AT_WT' && bash '$PLUGIN/scripts/commit-check.sh' --lane cc --repo '$AT_REPO'"
check_rc "and then nothing is checked out or cleaned" 0 "$(wc -l <"$AT_TMP/cleans" | tr -d ' ')"
check_rc "no temporary worktree stays (the repository and the lane)" 2 "$(git -C "$AT_REPO" worktree list | grep -c .)"
check_rc "the lane checkout has no change" 0 "$(git -C "$AT_WT" status --porcelain | grep -c .)"
check "and stays on its branch" "feat/cc" "$(git -C "$AT_WT" branch --show-current)"
at "a lane without the inputs is refused" 2 "NO INPUT" bash -c "cd '$AT_REPO' && yq -i 'del(.inputs.quick)' .git/herdr-graph/nr.yaml && bash '$PLUGIN/scripts/commit-check.sh' --lane nr --repo '$AT_REPO'"

echo "== atomic: one finding, one commit (before a push) =="
at_add() { # file, subject, [body]
    echo "$RANDOM$RANDOM" >"$AT_WT/$1"
    git -C "$AT_WT" add "$1"
    if [ -n "${3:-}" ]; then git -C "$AT_WT" commit -qm "$2" -m "$3"; else git -C "$AT_WT" commit -qm "$2"; fi
}
at_head() { git -C "$AT_WT" rev-parse HEAD; }
fc() { (cd "$AT_WT" && bash "$PLUGIN/scripts/findings-check.sh" "$@"); }
full() { fc --lane cc --repo "$AT_REPO" --require "$@"; }
at_review() { SHA="$1" yq -i '.nodes.review.head = strenv(SHA)' "$AT_REPO/.git/herdr-graph/cc.yaml"; }
at_add a "feat: a"
AT_SINCE="$(at_head)"
at_review "$AT_SINCE"
at_add f1 "fix: one" "Review-Finding: R1-F1"
at "the first of two fix commits passes alone" 0 "FINDINGS OK" fc --commit HEAD --open "R1-F1 R1-F2"
at "the full mode still wants the second" 6 "R1-F2 has no commit" full "R1-F1 R1-F2"
at_add f2 "fix: two" "Review-Finding: R1-F2"
at "the second fix commit passes" 0 "FINDINGS OK" fc --commit HEAD --open "R1-F2"
at "and the full mode passes" 0 "FINDINGS OK" full "R1-F1 R1-F2"
at "an id that is not open fails" 6 "not open" fc --commit HEAD --open "R1-F1"
at_add g "fix: make the gate pass"
AT_GF="$(at_head)"
at "a gate fix without the flag fails" 6 "needs --gate-fix" fc --commit HEAD --open ""
at "a gate fix with the flag passes, for the orchestrator to confirm" 0 "GATE FIX" fc --commit HEAD --open "" --gate-fix
at "full: an unconfirmed gate fix fails" 6 "not a named gate fix" full "R1-F1 R1-F2"
at "full: a confirmed gate fix passes" 0 "FINDINGS OK" full "R1-F1 R1-F2" --gate-fix "$AT_GF"
git -C "$AT_WT" reset -q --hard "$AT_SINCE"
at_add t "fix: both" "Review-Finding: R1-F1, R1-F2"
AT_TWO="$(at_head)"
at "two ids fail before the push" 6 "more than one" fc --commit HEAD --open "R1-F1 R1-F2"
at "the gate-fix flag does not hide a trailer" 6 "called a gate fix" fc --commit HEAD --open "R1-F1" --gate-fix
at "full: two ids fail" 6 "more than one" full "R1-F1 R1-F2"
at_note "accept-broken $AT_TWO: user words"
at "full: accept-broken does not excuse a trailer" 6 "more than one" full "R1-F1 R1-F2"
at_unnote
at_note "accept-trailer $AT_TWO: user words"
at "full: only accept-trailer skips, and covers its ids" 0 "FINDINGS OK" full "R1-F1 R1-F2"
at_unnote

echo "== atomic: one finding, one commit (the full mode) =="
git -C "$AT_WT" reset -q --hard "$AT_SINCE"
at_add f1 "fix: one" "Review-Finding: R1-F1"
at_add f2 "fix: two" "Review-Finding: R1-F2"
echo m >"$AT_REPO/m" && git -C "$AT_REPO" add m && git -C "$AT_REPO" commit -qm "feat: another lane"
git -C "$AT_WT" merge -q --no-ff -m "Merge main" main
at "correct after a merge of main" 0 "FINDINGS OK" full "R1-F1 R1-F2"
git -C "$AT_WT" reset -q --hard "$AT_SINCE"
at_add f1 "fix: two trailers" $'Review-Finding: R1-F1\nReview-Finding: R1-F2'
at "two trailers fail" 6 "more than one" full "R1-F1 R1-F2"
git -C "$AT_WT" reset -q --hard "$AT_SINCE"
at_add f1 "fix: one" "Review-Finding: R1-F1"
at "an unknown id fails" 6 "unknown id" full "R1-F9"
at "a required id with no commit fails" 6 "R1-F2 has no commit" full "R1-F1 R1-F2"
at_note "duplicate R1-F3=R1-F1"
at "a duplicate needs no commit of its own" 0 "FINDINGS OK" full "R1-F1 R1-F3"
at_unnote
at_note "waive R1-F2: not wanted"
at "a waived id needs no commit" 0 "FINDINGS OK" full "R1-F1 R1-F2"
at_unnote
at_add f1b "fix: again" "Review-Finding: R1-F1"
at "two commits for one id fail" 6 "more than one commit" full "R1-F1"
at_note "waive R1-F1: not wanted"
at "a commit for a waived id fails" 6 "which is waived" full "R1-F1"
at_unnote
at_note "duplicate R1-F1=R1-F2"
at "a commit for a duplicate id fails" 6 "a duplicate" full "R1-F1 R1-F2"
at_unnote
yq -i 'del(.nodes.review.head)' "$AT_REPO/.git/herdr-graph/cc.yaml"
at "with no review head the full mode refuses" 6 "NO REVIEW HEAD" full "R1-F1"
at "a mode is required" 2 "usage" fc

echo "== atomic: the push remote (the router's commands) =="
AT_PR="$AT_TMP/push-remote.sh"
awk '/^<!-- push-remote -->$/ {f = 1; next} f && /^```bash$/ {on = 1; next} on && /^```$/ {exit} on' "$PLUGIN/references/router.md" >"$AT_PR"
pr_() { (cd "$AT_TMP/fork" && bash -c '. "$1"; shift; "$@"' _ "$AT_PR" "$@") 2>&1; }
git init -q -b main "$AT_TMP/fork" && git -C "$AT_TMP/fork" commit -q --allow-empty -m i
git -C "$AT_TMP/fork" remote add upstream "$AT_TMP/u"
git -C "$AT_TMP/fork" remote add origin "$AT_TMP/o"
git -C "$AT_TMP/fork" update-ref refs/remotes/upstream/main HEAD
git -C "$AT_TMP/fork" config branch.feat/x.remote upstream
check "a fork with no push configuration asks (the tracking remote is not used)" "ASK" "$(pr_ push_remote feat/x)"
git -C "$AT_TMP/fork" config remote.pushDefault origin
check "remote.pushDefault wins over asking" "origin" "$(pr_ push_remote feat/x)"
check "the base's remote differs, so the router asks" "upstream" "$(pr_ base_remote upstream/main)"
check "a local base has no remote" "[]" "[$(pr_ base_remote main)]"
git -C "$AT_TMP/fork" config branch.feat/x.pushRemote upstream
check "the branch's pushRemote wins" "upstream" "$(pr_ push_remote feat/x)"
git -C "$AT_TMP/fork" config --unset branch.feat/x.pushRemote
git -C "$AT_TMP/fork" config --unset remote.pushDefault
git -C "$AT_TMP/fork" remote remove upstream
check "the only remote is taken" "origin" "$(pr_ push_remote feat/x)"
git -C "$AT_TMP/fork" remote set-url origin https://example.test/o/r.git
git -C "$AT_TMP/fork" remote set-url --push origin https://me:tok123@example.test/o/r.git
check "the shown URL is the push URL with no user name or token" "[https://example.test/o/r.git]" "[$(pr_ push_url origin)]"
git -C "$AT_TMP/fork" remote set-url --push origin git@example.test:o/r.git
check "an scp-style URL loses its user name too" "[example.test:o/r.git]" "[$(pr_ push_url origin)]"

echo "== atomic: merge.sh =="
AT_PRURL=https://github.com/o/r/pull/7
at_mlane() { # lane, pattern: a lane whose every node passed on its head, with auto-merge on
    local l="$1" n
    a_ lane new --repo "$AT_REPO" --lane "$l" --pattern "$2" --idea x --gate true "${AT_IN[@]}" --branch "feat/$l" >/dev/null
    git -C "$AT_REPO" worktree add -q -b "feat/$l" "$AT_TMP/wt-$l" main
    git -C "$AT_TMP/wt-$l" commit -q --allow-empty -m "chore: open"
    echo "$l" >"$AT_TMP/wt-$l/$l" && git -C "$AT_TMP/wt-$l" add "$l" && git -C "$AT_TMP/wt-$l" commit -qm "feat: $l"
    for n in $(at_lf "$l" '.graph | keys | .[]'); do at_node_done "$l" "$n"; done
    a_ lane set --repo "$AT_REPO" --lane "$l" --key pr --value "$AT_PRURL" >/dev/null
    a_ session automerge on --repo "$AT_REPO" --lane "$l" >/dev/null
}
at_gh() { # lane, allow_rebase_merge JSON, rebaseable JSON: a fresh stub answer
    jq -cn --arg u "$AT_PRURL" --arg b "feat/$1" --arg h "$(git -C "$AT_TMP/wt-$1" rev-parse HEAD)" \
        '{($u): {number: 7, url: $u, state: "OPEN", headRefName: $b, headRefOid: $h, isDraft: true, reviewDecision: "", mergeable: "MERGEABLE", statusCheckRollup: []}}' >"$AT_TMP/gh.json"
    jq -cn --argjson a "$2" --argjson r "$3" '{"repos/o/r": {allow_rebase_merge: $a}, "repos/o/r/pulls/7": {rebaseable: $r}}' >"$AT_TMP/gh-api.json"
    : >"$AT_TMP/gh.log"
}
at_run() { a_ merge "${2:-run}" --lane "$1" --repo "$AT_REPO" "${@:3}"; }
at_log() { cat "$AT_TMP/gh.log"; }
at_refused() { # name, lane, wanted text, [extra merge args]: neither check nor run goes on
    local name="$1" l="$2" text="$3" out cmd
    shift 3
    for cmd in check run; do
        : >"$AT_TMP/gh.log"
        out="$(at_run "$l" "$cmd" "$@" 2>&1)"
        check_rc "$name: $cmd is refused" 6 "$?"
        check "$name: $cmd says why" "$text" "$out"
        check_absent "$name: $cmd does not mark ready" "pr ready" "$(at_log)"
        check_absent "$name: $cmd merges nothing" "pr merge" "$(at_log)"
    done
    AT_OUT="$out"
}

at_mlane ms solo
at_gh ms false false
at "solo keeps squash" 0 "MERGED ms" at_run ms
check "solo merges with --squash" "pr merge $AT_PRURL --squash" "$(at_log)"
check_absent "solo gets none of the atomic checks" "api repos/o/r" "$(at_log)"

at_mlane ma atomic
at_gh ma true true
at "atomic: ready to merge" 0 "MERGE READY ma" at_run ma check
at "atomic merges" 0 "MERGED ma" at_run ma
check "atomic merges with --rebase" "pr merge $AT_PRURL --rebase" "$(at_log)"
at_gh ma false false
at "--method wins, and squash needs no rebase check" 0 "MERGED ma" at_run ma run --method squash
check "with --squash" "pr merge $AT_PRURL --squash" "$(at_log)"
at_gh ma false false
at "--method merge wins too" 0 "MERGED ma" at_run ma run --method merge
check "with --merge" "pr merge $AT_PRURL --merge" "$(at_log)"

at_gh ma false true
at_refused "rebase not permitted" ma "does not permit rebase"
check "it offers merge" "--method merge" "$AT_OUT"
check "and squash, with its cost" "atomic commits are lost" "$AT_OUT"
check_absent "and not rebase" "--method rebase:" "$AT_OUT"
at_gh ma true false
at_refused "GitHub says not rebaseable" ma "rebaseable is false"
at_gh ma true null
at_refused "GitHub does not know yet" ma "try later"
rm "$AT_TMP/gh-api.json"
at_refused "gh cannot answer" ma "gh could not say whether the repository permits rebase"

at_mlane mm atomic
echo n >"$AT_REPO/n" && git -C "$AT_REPO" add n && git -C "$AT_REPO" commit -qm "feat: moved main"
git -C "$AT_TMP/wt-mm" merge -q --no-ff -m "Merge main" main
for n in publish commits tests review impl open; do at_node_done mm "$n"; done
at_gh mm true true
at_refused "a merge commit on the branch" mm "merge commits"
check_absent "a merge commit: no automatic method change" "MERGED" "$AT_OUT"
at_gh mm true true
at "a merge commit with --method merge goes on" 0 "MERGED mm" at_run mm run --method merge

at_mlane mb atomic
AT_BAD="$(git -C "$AT_TMP/wt-mb" rev-parse HEAD)"
a_ lane note --repo "$AT_REPO" --lane mb --text "accept-trailer $AT_BAD: user words" >/dev/null
at_gh mb true true
at "accept-trailer does not stop a merge" 0 "MERGE READY mb" at_run mb check
a_ lane note --repo "$AT_REPO" --lane mb --text "accept-broken $AT_BAD: user words" >/dev/null
at_gh mb true true
at_refused "a broken commit with no --method" mb "${AT_BAD:0:7}"
for m in rebase squash merge; do check "a broken commit: shows --method $m" "--method $m:" "$AT_OUT"; done
at_gh mb false true
at_refused "a broken commit and no rebase" mb "does not permit rebase"
check "both facts are in one message" "${AT_BAD:0:7}" "$AT_OUT"
check_rc "the broken commit is named in both results" 2 "$(grep -E -- '--method (merge|squash):' <<<"$AT_OUT" | grep -c -- "${AT_BAD:0:7}")"
check_absent "and rebase is not offered" "--method rebase:" "$AT_OUT"
at_gh mb true false
at_refused "an explicit rebase still gets the three checks" mb "rebaseable is false" --method rebase
at_gh mb true true
at "an explicit rebase of a broken commit goes on" 0 "MERGED mb" at_run mb run --method rebase
a_ lane note --repo "$AT_REPO" --lane ma --text "accept-broken $(git -C "$AT_REPO" rev-parse main): not in the range" >/dev/null
at_gh ma true true
at "an accept-broken note outside the branch does not stop" 0 "MERGE READY ma" at_run ma check

unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL XDG_CONFIG_HOME
export XDG_STATE_HOME="$AT_STATE_OLD"
rm -rf "$AT_TMP"
