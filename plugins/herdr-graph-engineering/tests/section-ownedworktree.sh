#!/usr/bin/env bash
# section-ownedworktree.sh -- sourced by run-tests.sh; do not run standalone.
# Owned resources and the close, part 3 (tests/_owned.sh): git's record folders of the lane's and of other
# worktrees, and the checkouts a close never removes (M9).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_owned.sh
. "$HERE/_owned.sh"

echo "== owned: git cannot delete its record folder because another tool left a folder there =="
wlo() { # lane mode: a done lane whose real worktree herdr removes, but git keeps .git/worktrees/<name>
    wtl "$1"
    git -C "$W_REPO" worktree add -q "$W_TMP/wt-$1" -b "feat/$1-wt"
    wst "$(jq -cn --arg w "w-$1" --arg p "$W_TMP/wt-$1" --arg r "$W_REPO" --arg m "$2" \
        '{workspaces: [{workspace_id: $w, worktree: {checkout_path: $p, repo_root: $r}}], checkouts: {($w): $p}, worktree_remove: $m}')"
}
wlo lo leftover
out="$(ow engine close --repo "$W_REPO" --lane lo --yes 2>&1)"; rc=$?
check_rc "the checkout is gone, only the record folder is left: the first close finishes" 0 "$rc"
check "it says closed" "CLOSED lo" "$out"
check "the checkout is gone" "0" "$([ -e "$W_TMP/wt-lo" ] && echo 1 || echo 0)"
check "the other tool's folder is kept" "1" "$([ -d "$W_REPO/.git/worktrees/wt-lo/reviewr/index-1" ] && echo 1 || echo 0)"
check "the workspace is closed" "workspace close w-lo" "$(cat "$W_TMP/calls.log")"
check "the entry is released" "released" "$(wl lo '.owned[] | select(.kind == "worktree") | .status')"
check "the kept record folder is noted" "git kept its record folder" "$(wl lo '.history | join("\n")')"
wlo gl gone_listed
out="$(ow engine close --repo "$W_REPO" --lane gl --yes 2>&1)"; rc=$?
check_rc "the checkout is gone and git still lists it: the first close finishes" 0 "$rc"
check "the other tool's folder is kept there too" "1" "$([ -d "$W_REPO/.git/worktrees/wt-gl/reviewr/index-1" ] && echo 1 || echo 0)"
wtl g2
git -C "$W_REPO" worktree add -q "$W_TMP/wt-g2" -b feat/g2-wt
rm -rf "${W_TMP:?}/wt-g2"
wst "$(jq -cn --arg p "$W_TMP/wt-g2" '{workspaces: [{workspace_id: "w-g2", worktree: {checkout_path: $p}}]}')"
out="$(ow engine close --repo "$W_REPO" --lane g2 --yes 2>&1)"
check "a retry after such a removal: no second removal of a checkout that is gone" "CLOSED g2" "$out"
check_absent "no worktree remove call" "worktree remove" "$(cat "$W_TMP/calls.log")"
wlo uk unlisted_kept
out="$(ow engine close --repo "$W_REPO" --lane uk --yes 2>&1)"; rc=$?
check_rc "the checkout is still there after the failure: no close" 6 "$rc"
check "it says the removal failed" "Directory not empty" "$out"
check "the lane stays done" "done" "$(wl uk .state)"

echo "== owned: the close deletes reviewr/ in the lane's own record before the removal, nothing else =="
# reviewr (the Herdr plugin persiyanov.reviewr) writes .git/worktrees/<name>/reviewr/; git then fails
# with "Directory not empty" (stub mode reviewr_busy)
git -C "$W_REPO" worktree add -q "$W_TMP/wt-rvo" -b feat/rvo-wt
RVO="$(git -C "$W_TMP/wt-rvo" rev-parse --path-format=absolute --git-dir)"
mkdir -p "$RVO/reviewr/index-1"
wtl rv
git -C "$W_REPO" worktree add -q "$W_TMP/wt-rv" -b feat/rv-wt
RVR="$(git -C "$W_TMP/wt-rv" rev-parse --path-format=absolute --git-dir)"
mkdir -p "$RVR/reviewr/index-1"
wst "$(jq -cn --arg p "$W_TMP/wt-rv" --arg r "$W_REPO" '{workspaces: [{workspace_id: "w-rv", worktree: {checkout_path: $p, repo_root: $r}}], worktree_remove: "reviewr_busy"}')"
out="$(ow engine close --repo "$W_REPO" --lane rv --yes 2>&1)"
check "a close whose own record holds reviewr/ finishes" "CLOSED rv" "$out"
check "the checkout and its record are gone" "0" "$([ -e "$W_TMP/wt-rv" ] || [ -d "$RVR" ] && echo 1 || echo 0)"
check "another worktree's reviewr/ stays" "1" "$([ -d "$RVO/reviewr/index-1" ] && echo 1 || echo 0)"
check "and that worktree keeps git's files" "ok" "$(git -C "$W_TMP/wt-rvo" status --porcelain >/dev/null 2>&1 && echo ok)"

echo "== owned: a close never harms another worktree's git record, and says when one was harmed =="
# another live worktree whose record also holds another tool's folder (as reviewr leaves)
git -C "$W_REPO" worktree add -q "$W_TMP/wt-by" -b feat/by-wt
BYR="$(git -C "$W_TMP/wt-by" rev-parse --path-format=absolute --git-dir)"
mkdir -p "$BYR/reviewr/index-1"
wtl ot
git -C "$W_REPO" worktree add -q "$W_TMP/wt-ot" -b "feat/ot-wt"
wst "$(jq -cn --arg p "$W_TMP/wt-ot" --arg r "$W_REPO" '{workspaces: [{workspace_id: "w-ot", worktree: {checkout_path: $p, repo_root: $r}}]}')"
out="$(ow engine close --repo "$W_REPO" --lane ot --yes 2>&1)"
check "a plain close finishes" "CLOSED ot" "$out"
# shellcheck disable=SC2012  # ls of two fixed names
check "the other worktree's record keeps git's files" "HEAD gitdir" "$(cd "$BYR" && ls HEAD gitdir | tr '\n' ' ')"
check "and git still knows that worktree" "ok" "$(git -C "$W_TMP/wt-by" status --porcelain >/dev/null 2>&1 && echo ok)"
check_absent "nothing is said about it" "DAMAGED" "$out"
# something else (another tool, during the removal) empties the other record: the close says so
wtl od
git -C "$W_REPO" worktree add -q "$W_TMP/wt-od" -b "feat/od-wt"
wst "$(jq -cn --arg p "$W_TMP/wt-od" --arg r "$W_REPO" --arg b "$BYR" '{workspaces: [{workspace_id: "w-od", worktree: {checkout_path: $p, repo_root: $r}}], remove_harms: $b}')"
out="$(ow engine close --repo "$W_REPO" --lane od --yes 2>&1)"
check "the close still finishes for its own worktree" "CLOSED od" "$out"
check "it names the harmed record" "OTHER WORKTREE RECORD DAMAGED: wt-by" "$out"
check "and says not to prune" "never run git worktree prune" "$out"
check "the lane notes it" "OTHER WORKTREE RECORD DAMAGED: wt-by" "$(wl od '.history | join("\n")')"
check "the other tool's folder there is kept" "1" "$([ -d "$BYR/reviewr/index-1" ] && echo 1 || echo 0)"
# something else removes another worktree normally (record and checkout) during the close: no damage
git -C "$W_REPO" worktree add -q "$W_TMP/wt-nr" -b feat/nr-wt
wtl nc
git -C "$W_REPO" worktree add -q "$W_TMP/wt-nc" -b "feat/nc-wt"
wst "$(jq -cn --arg p "$W_TMP/wt-nc" --arg r "$W_REPO" --arg o "$W_TMP/wt-nr" '{workspaces: [{workspace_id: "w-nc", worktree: {checkout_path: $p, repo_root: $r}}], remove_also: $o}')"
out="$(ow engine close --repo "$W_REPO" --lane nc --yes 2>&1)"
check "a close during another normal removal finishes" "CLOSED nc" "$out"
check "the other worktree was removed normally" "0" "$([ -e "$W_TMP/wt-nr" ] || [ -d "$W_REPO/.git/worktrees/wt-nr" ] && echo 1 || echo 0)"
check_absent "a record removed with its checkout is no damage" "DAMAGED" "$out"
check_absent "and the lane notes no damage" "DAMAGED" "$(wl nc '.history | join("\n")')"
# the same, but git keeps that record folder with another tool's files (reviewr/): still no damage
git -C "$W_REPO" worktree add -q "$W_TMP/wt-nk" -b feat/nk-wt
wtl nq
git -C "$W_REPO" worktree add -q "$W_TMP/wt-nq" -b "feat/nq-wt"
wst "$(jq -cn --arg p "$W_TMP/wt-nq" --arg r "$W_REPO" --arg o "$W_TMP/wt-nk" '{workspaces: [{workspace_id: "w-nq", worktree: {checkout_path: $p, repo_root: $r}}], remove_also: $o, remove_also_keeps: true}')"
out="$(ow engine close --repo "$W_REPO" --lane nq --yes 2>&1)"
check "a close during another removal that keeps its record folder finishes" "CLOSED nq" "$out"
check "the other checkout is gone, its record folder kept with the other tool's files" "1" "$([ ! -e "$W_TMP/wt-nk" ] && [ -d "$W_REPO/.git/worktrees/wt-nk/reviewr/index-1" ] && echo 1 || echo 0)"
check_absent "a record whose checkout is gone is no damage, also with its folder kept" "DAMAGED" "$out"
check_absent "and the lane notes no damage there" "DAMAGED" "$(wl nq '.history | join("\n")')"
# the stub never acts on a checkout outside its own state folder (an empty one is the current folder)
git -C "$W_REPO" worktree add -q "$W_TMP/wt-cw" -b feat/cw-wt
CWR="$(git -C "$W_TMP/wt-cw" rev-parse --path-format=absolute --git-dir)"
printf '{"worktree_remove": "leftover", "checkouts": {"w-none": ""}}' >"$W_TMP/state.json"
# shellcheck disable=SC2031  # PATH is set for this subshell only
(cd "$W_TMP/wt-cw" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$W_TMP" herdr worktree remove --workspace w-none >/dev/null 2>&1)
# shellcheck disable=SC2012  # ls of two fixed names
check "stub herdr: a leftover removal without a checkout leaves the current worktree's record" "HEAD gitdir" "$(cd "$CWR" && ls HEAD gitdir 2>/dev/null | tr '\n' ' ')"

echo "== owned: worktree safety (M9) =="
wsafe() { # lane, then a command that makes the checkout unsafe
    wtl "$1"
    git -C "$W_REPO" worktree add -q "$W_TMP/wt-$1" -b "feat/$1"
    wst "$(jq -cn --arg w "w-$1" --arg p "$W_TMP/wt-$1" '{workspaces: [{workspace_id: $w, worktree: {checkout_path: $p}}]}')"
}
wsafe sd; echo x >"$W_TMP/wt-sd/new.txt"; git -C "$W_TMP/wt-sd" add new.txt
check "an uncommitted change: worktree kept" "worktree kept: the checkout has uncommitted changes" "$(ow engine close --repo "$W_REPO" --lane sd --yes 2>&1)"
check "the lane stays done" "done" "$(wl sd .state)"
wsafe si; printf 'secret.env\n' >"$W_TMP/wt-si/.gitignore"; git -C "$W_TMP/wt-si" add .gitignore; git -C "$W_TMP/wt-si" -c user.name=t -c user.email=t@t commit -qm ignore; echo k >"$W_TMP/wt-si/secret.env"
check "an ignored file that is not build output: kept" "ignored files that are not build output" "$(ow engine close --repo "$W_REPO" --lane si --yes 2>&1)"
wsafe sg; printf 'panel/dist-test/\ncoverage/\ntest-results/\n' >"$W_TMP/wt-sg/.gitignore"; mkdir -p "$W_TMP/wt-sg/panel"; echo {} >"$W_TMP/wt-sg/panel/package.json"; git -C "$W_TMP/wt-sg" add .gitignore panel/package.json; git -C "$W_TMP/wt-sg" -c user.name=t -c user.email=t@t commit -qm ignore
git -C "$W_REPO" update-ref refs/remotes/origin/feat/sg "$(git -C "$W_TMP/wt-sg" rev-parse HEAD)"
mkdir -p "$W_TMP/wt-sg/panel/dist-test" "$W_TMP/wt-sg/coverage" "$W_TMP/wt-sg/test-results"
echo t >"$W_TMP/wt-sg/panel/dist-test/a.test.js"; echo c >"$W_TMP/wt-sg/coverage/lcov.info"; echo r >"$W_TMP/wt-sg/test-results/r.xml"
out="$(ow engine close --repo "$W_REPO" --lane sg --yes 2>&1)"
check "generated test output (panel/dist-test, coverage, test-results) is build output: the close goes on" "CLOSED sg" "$out"
check_absent "it is not named as a lost file" "not build output" "$out"
wsafe su; git -C "$W_TMP/wt-su" -c user.name=t -c user.email=t@t commit -q --allow-empty -m local
check "a commit pushed nowhere: kept" "not pushed" "$(ow engine close --repo "$W_REPO" --lane su --yes 2>&1)"
n="$(wl su '.owned[] | select(.kind == "worktree") | .n')"
owq lane own --repo "$W_REPO" --lane su --kind worktree --entry "$n" --transferred 7 >/dev/null
check "the user's keep it: transferred, the lane closes" "CLOSED su" "$(ow engine close --repo "$W_REPO" --lane su --yes 2>&1)"
check "nothing removed" "1" "$([ -d "$W_TMP/wt-su" ] && echo 1 || echo 0)"
check "the branch is kept" "feat/su" "$(git -C "$W_REPO" branch --list feat/su | tr -d ' *+')"
# a squash merge leaves the branch's commits off main: pushed means on origin/<branch>, or in the
# recorded PR head once the remote branch is deleted; the recorded head may be older than the branch
wsafe sq; git -C "$W_TMP/wt-sq" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
yq -i ".facts.pr.headRefOid = \"$(git -C "$W_TMP/wt-sq" rev-parse HEAD)\"" "$W_DIR/sq.yaml"
for m in b c d; do git -C "$W_TMP/wt-sq" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$m"; done
git -C "$W_REPO" update-ref refs/remotes/origin/feat/sq "$(git -C "$W_TMP/wt-sq" rev-parse HEAD)"
out="$(ow engine close --repo "$W_REPO" --lane sq --yes 2>&1)"
check "squash-merged, the branch equal to origin/<branch> beyond the PR head: the close goes on" "CLOSED sq" "$out"
check_absent "no commit counted as not pushed" "not pushed" "$out"
wsafe sx; git -C "$W_TMP/wt-sx" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
yq -i ".facts.pr.headRefOid = \"$(git -C "$W_TMP/wt-sx" rev-parse HEAD)\"" "$W_DIR/sx.yaml"
out="$(ow engine close --repo "$W_REPO" --lane sx --yes 2>&1)"
check "the remote branch deleted after the merge, the commits in the PR head: the close goes on" "CLOSED sx" "$out"
wsafe sy; git -C "$W_TMP/wt-sy" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
git -C "$W_REPO" update-ref refs/remotes/origin/feat/sy "$(git -C "$W_TMP/wt-sy" rev-parse HEAD)"
yq -i ".facts.pr.headRefOid = \"$(git -C "$W_TMP/wt-sy" rev-parse HEAD)\"" "$W_DIR/sy.yaml"
git -C "$W_TMP/wt-sy" -c user.name=t -c user.email=t@t commit -q --allow-empty -m local
check "a commit beyond origin/<branch> and the PR head: kept" "worktree kept: 1 commit(s) not pushed" "$(ow engine close --repo "$W_REPO" --lane sy --yes 2>&1)"

ow_end
unset -f wlo wsafe
