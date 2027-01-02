#!/usr/bin/env bash
# section-worktreedispose.sh -- sourced by run-tests.sh; do not run standalone.
# engine.sh dispose-worktree: the graph panel's [dispose of worktree] on a CLOSED lane. It removes the
# checkout that the close kept, by the same keep rules as a close (tests/_owned.sh), and never by force.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_owned.sh
. "$HERE/_owned.sh"

wkept() { # lane: a CLOSED lane whose checkout wt-<lane> was kept, its entry the user's; no workspace is open
    wtl "$1"
    git -C "$W_REPO" worktree add -q "$W_TMP/wt-$1" -b "feat/$1"
    wst '{"workspaces": []}'
    ow engine close --repo "$W_REPO" --lane "$1" --yes >/dev/null 2>&1
}
wdisp() { ow engine dispose-worktree --repo "$W_REPO" --lane "$@" 2>&1; }
wthere() { [ -d "$W_TMP/wt-$1" ] && echo there || echo gone; }
wgit() { git -C "$W_TMP/wt-$1" -c user.name=t -c user.email=t@t "${@:2}"; }

echo "== worktreedispose: a clean kept checkout goes, its branch stays =="
wkept ca
check "the fixture: the close kept the checkout" "transferred there closed" "$(wl ca '.owned[] | select(.kind == "worktree") | .status') $(wthere ca) $(wl ca .state)"
out="$(wdisp ca)"; rc=$?
check_rc "without --yes nothing is removed" 6 "$rc"
check "it asks for the user's word" "only on the user's word" "$out"
check "the checkout is there" "there" "$(wthere ca)"
out="$(wdisp ca --yes)"; rc=$?
check_rc "with --yes it goes" 0 "$rc"
check "it names the folder" "WORKTREE REMOVED ca: $W_TMP/wt-ca" "$out"
check "the checkout is gone" "gone" "$(wthere ca)"
check "the branch stays" "feat/ca" "$(git -C "$W_REPO" branch --list feat/ca | tr -d ' *+')"
check "the closed lane's entry is released" "released" "$(wl ca '.owned[] | select(.kind == "worktree") | .status')"
check "the lane stays closed" "closed" "$(wl ca .state)"
out="$(wdisp ca --yes)"; rc=$?
check_rc "again: nothing to do is no error" 0 "$rc"
check "again: it says that no worktree is left" "NO WORKTREE ca" "$out"

echo "== worktreedispose: a missing folder =="
git -C "$W_REPO" worktree add -q "$W_TMP/wt-ca" feat/ca
yq -i '(.owned[] | select(.kind == "worktree") | .status) = "transferred"' "$W_DIR/closed/ca.yaml"
rm -rf "${W_TMP:?}/wt-ca"
out="$(wdisp ca --yes)"; rc=$?
check_rc "a folder removed by hand is no error" 0 "$rc"
check "it says that no worktree is left" "NO WORKTREE ca" "$out"
check "the entry is released" "released" "$(wl ca '.owned[] | select(.kind == "worktree") | .status')"

echo "== worktreedispose: work that exists nowhere else stays =="
# one lane for all of them: each case ends by undoing its own change
wkeeps() { # what, lane, words of the reason
    out="$(wdisp "$2" --yes)"; rc=$?
    check_rc "$1: refused" 6 "$rc"
    check "$1: it says why" "$3" "$(grep '^KEPT ' <<<"$out")"
    check "$1: the checkout stays" "there" "$(wthere "$2")"
}
wkept kp; echo x >"$W_TMP/wt-kp/new.txt"
wkeeps "an untracked file" kp "the checkout has uncommitted changes"
check "the file is there" "x" "$(cat "$W_TMP/wt-kp/new.txt")"
rm "$W_TMP/wt-kp/new.txt"; wgit kp commit -q --allow-empty -m local
wkeeps "a commit pushed nowhere" kp "1 commit(s) not pushed"
wgit kp reset -q --hard HEAD~1; echo "secret.env" >>"$W_REPO/.git/info/exclude"; echo k >"$W_TMP/wt-kp/secret.env"
wkeeps "an ignored file that is not build output" kp "ignored files that are not build output"
rm "$W_TMP/wt-kp/secret.env"; wgit kp checkout -q -b other/work
wkeeps "a checkout on another branch" kp "is on branch other/work"
wgit kp checkout -q feat/kp; git -C "$W_REPO" worktree lock "$W_TMP/wt-kp"
wkeeps "a locked worktree" kp "locked"
git -C "$W_REPO" worktree unlock "$W_TMP/wt-kp"

echo "== worktreedispose: a checkout in use stays =="
owq lane new --repo "$W_REPO" --lane op2 --pattern investigate --idea x --branch feat/op2 >/dev/null
owq lane own --repo "$W_REPO" --lane op2 --kind worktree --id x --workspace w-op2 --path "$W_TMP/wt-kp" >/dev/null
wkeeps "an open lane records it" kp "lane op2 records the same checkout"
yq -i '.owned[0].status = "not-ours"' "$W_DIR/op2.yaml"
wst "$(jq -cn --arg p "$W_TMP/wt-kp" '{workspaces: [], agents: [{name: "mine", pane_id: "w9:p1", workspace_id: "w9", cwd: ($p + "/src")}]}')"
wkeeps "an agent works in the folder" kp "agent mine works in it"
wst "$(jq -cn --arg p "$W_TMP/wt-kp" --arg r "$W_REPO" '{workspaces: [{workspace_id: "w-new", worktree: {checkout_path: $p, repo_root: $r}}], agents: [{name: "mine", pane_id: "w-new:p1", workspace_id: "w-new", cwd: "/"}], panes: []}')"
wkeeps "its workspace has an agent" kp "agent mine works in it"
wst "$(jq -cn --arg p "$W_TMP/wt-kp" --arg r "$W_REPO" '{workspaces: [{workspace_id: "w-new", worktree: {checkout_path: $p, repo_root: $r}}], agents: [], panes: []}')"
out="$(wdisp kp --yes)"
check "an idle open workspace of it: Herdr removes both" "WORKTREE REMOVED kp" "$out"
check "by herdr worktree remove, never --force" "worktree remove --workspace w-new" "$(cat "$W_TMP/calls.log")"
check_absent "no --force" "--force" "$(cat "$W_TMP/calls.log")"
check "the checkout is gone" "gone" "$(wthere kp)"

echo "== worktreedispose: only a closed lane, never the main checkout =="
wtl on
check "an open lane is refused" "only a CLOSED lane" "$(wdisp on --yes)"
check "an unknown lane is refused" "NO LANE: nope" "$(wdisp nope --yes)"
yq -i "(.owned[] | select(.kind == \"worktree\") | .path) = \"$W_REPO\" | (.owned[] | select(.kind == \"worktree\") | .status) = \"transferred\"" "$W_DIR/closed/kp.yaml"
out="$(wdisp kp --yes)"
check "a recorded main checkout is kept" "not a linked git worktree" "$out"
check "the repository is there" "main" "$(git -C "$W_REPO" branch --show-current)"

echo "== worktreedispose: the view says which closed lanes have a kept checkout (the panel's [dispose all worktrees]) =="
wview() { jq -r --arg l "$1" '[.[] | select(.lane == $l) | .kept_worktrees] | map(tostring) | join(",")' "$W_DIR/${2:-view.json}" 2>&1; }
wkept va; wkept vb; echo x >"$W_TMP/wt-vb/new.txt"
mkdir -p "$W_DIR/reports"; echo "the report" >"$W_DIR/reports/va.md"
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
check_eq "view.json counts the kept checkout of a closed lane" "1 1" "$(wview va) $(wview vb)"
check_eq "view-panel.json has the same count" "1 1" "$(wview va view-panel.json) $(wview vb view-panel.json)"
check_eq "a closed lane whose checkout went has none" "0" "$(wview ca)"
check_eq "an open lane has none" "0" "$(wview on)"
check_eq "the entries match the contract" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def view -f "$PLUGIN/tests/view-schema.jq" "$W_DIR/view.json" 2>&1)"
# the panel's batch: the same command once per lane; one that refuses does not stop the next
closed_before="$(cd "$W_DIR/closed" && ls ./*.yaml)"
for x in vb va; do wdisp "$x" --yes >/dev/null; done
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
check_eq "the clean checkout is gone, the one with an untracked file stays" "gone there" "$(wthere va) $(wthere vb)"
check_eq "the view follows" "0 1" "$(wview va view-panel.json) $(wview vb view-panel.json)"
check_eq "every closed lane file is still there" "$closed_before" "$(cd "$W_DIR/closed" && ls ./*.yaml)"
check_eq "both lanes are still CLOSED in the view" "closed closed" "$(jq -r '[.[] | select(.lane == "va" or .lane == "vb") | .section] | join(" ")' "$W_DIR/view-panel.json")"
check_eq "the report stays" "the report" "$(cat "$W_DIR/reports/va.md")"
yq -i '.adopted = true' "$W_DIR/closed/vb.yaml"
ow engine tick --repo "$W_REPO" >/dev/null 2>&1
check_eq "an adopted lane's checkout is never the graph's: not counted" "0" "$(wview vb)"

ow_end
unset -f wview wkept wdisp wthere wgit wkeeps
