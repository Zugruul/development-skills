#!/usr/bin/env bash
# section-extraworktree.sh -- sourced by run-tests.sh; do not run standalone.
# The worktree option "Same lane, new Git worktree" (references/worktree-options.md): every brief and
# reference that offers worktree choices names it; a lane's agent records the pure Git worktree it
# makes with lane.sh own --kind worktree --extra; it never becomes the lane's own checkout; engine.sh
# close lists and releases it with git worktree remove, and keeps one with uncommitted changes.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

echo "== extraworktree: every place that offers worktree choices names the new option =="
X_OPT="Same lane, new Git worktree"
for f in references/worktree-options.md skills/orchestrate/SKILL.md references/concurrency.md \
    roles/implementer.md roles/fast-implementer.md roles/hotfix-implementer.md roles/atomic-implementer.md; do
    check "$f names the option" "$X_OPT" "$(cat "$PLUGIN/$f")"
done
for f in references/router.md references/running.md; do check "$f points to the options" "worktree-options.md" "$(cat "$PLUGIN/$f")"; done
check "the herdr:worktree skill names it" "$X_OPT" "$(cat "$PLUGIN/../herdr/skills/worktree/SKILL.md")"
X_REF="$(cat "$PLUGIN/references/worktree-options.md")"
for o in "Herdr worktree" "Pure Git worktree" "Skip" "lane.sh own" "--extra"; do
    check "the reference keeps: $o" "$o" "$X_REF"
done

X_TMP="$(mktemp -d)"
X_REPO="$X_TMP/repo"
X_OTHER="$X_TMP/other"
for d in "$X_REPO" "$X_OTHER"; do git init -q -b main "$d" && git -C "$d" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init; done
X_DIR="$X_REPO/.git/herdr-graph"
xe() { local s="$1"; shift; (cd "$X_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$X_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$X_TMP" GH_STUB_DIR="$X_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
xl() { if [ -f "$X_DIR/$1.yaml" ]; then yq -r "$2" "$X_DIR/$1.yaml"; else yq -r "$2" "$X_DIR/closed/$1.yaml"; fi; }
printf '{"agents": {}, "workspaces": []}' >"$X_TMP/state.json"; : >"$X_TMP/calls.log"
xlane() { # lane: an investigate lane whose only node is done
    xe lane new --repo "$X_REPO" --lane "$1" --pattern investigate --idea x >/dev/null
    xe lane node --repo "$X_REPO" --lane "$1" --node investigate --status "done" --result pass --ref report.md >/dev/null 2>&1
}

echo "== extraworktree: lane.sh own --extra records the worktree, intent first =="
xlane a
out="$(xe lane own --repo "$X_REPO" --lane a --kind worktree --extra --workspace w1 --path "$X_TMP/x" 2>&1)"; rc=$?
check_rc "--extra with a workspace is refused" 2 "$rc"
out="$(xe lane own --repo "$X_REPO" --lane a --kind worktree --extra --intent 2>&1)"; rc=$?
check_rc "--extra without --path is refused" 2 "$rc"
XW="$X_TMP/wt-a"
ent="$(xe lane own --repo "$X_REPO" --lane a --kind worktree --extra --intent --path "$XW" | awk '/^ENTRY/ {print $2}')"
check "the intent is creating" "creating" "$(xl a ".owned[] | select(.n == $ent) | .status")"
git -C "$X_OTHER" worktree add -q -b feat/a "$XW" main 2>/dev/null
xe lane own --repo "$X_REPO" --lane a --kind worktree --entry "$ent" --path "$XW" >/dev/null
check "then owned" "owned" "$(xl a ".owned[] | select(.n == $ent) | .status")"
check "marked extra, with its path" "true $XW" "$(xl a ".owned[] | select(.n == $ent) | \"\(.extra) \(.path)\"")"
check "it is never the lane's own checkout" "" "$(xl a '[(.owned // [])[] | select(.status == "owned" and .kind == "worktree" and (.extra | not))][-1].path // ""')"

echo "== extraworktree: close releases it with git worktree remove =="
out="$(xe engine close --repo "$X_REPO" --lane a --yes 2>&1)"; rc=$?
check_rc "the close succeeds" 0 "$rc"
check "the lane is closed" "CLOSED a" "$out"
check "the entry is released" "released" "$(xl a ".owned[] | select(.n == $ent) | .status")"
check "how" "extra worktree removed" "$(xl a ".owned[] | select(.n == $ent) | .how")"
check "the checkout is gone" "0" "$([ -e "$XW" ] && echo 1 || echo 0)"
check_absent "git no longer lists it" "$XW" "$(git -C "$X_OTHER" worktree list --porcelain)"
check "the other repository's main checkout stays" "1" "$([ -d "$X_OTHER/.git" ] && echo 1 || echo 0)"

echo "== extraworktree: uncommitted changes keep it and block the close =="
xlane b
XB="$X_TMP/wt-b"
git -C "$X_OTHER" worktree add -q -b feat/b "$XB" main 2>/dev/null
xe lane own --repo "$X_REPO" --lane b --kind worktree --extra --path "$XB" >/dev/null
echo dirty >"$XB/file.txt"
out="$(xe engine close --repo "$X_REPO" --lane b --yes 2>&1)"; rc=$?
check "the close is refused" "1" "$([ "$rc" -ne 0 ] && echo 1 || echo 0)"
check "it names the reason" "uncommitted changes" "$out"
check "the checkout is kept" "1" "$([ -f "$XB/file.txt" ] && echo 1 || echo 0)"
check "the entry stays owned" "owned" "$(xl b '.owned[] | select(.extra) | .status')"

echo "== extraworktree: a stale intent is resolved by its path, never by the lane's branch =="
xlane c
XC="$X_TMP/wt-c"
xe lane own --repo "$X_REPO" --lane c --kind worktree --extra --intent --path "$XC" >/dev/null
git -C "$X_OTHER" worktree add -q -b feat/c "$XC" main 2>/dev/null
out="$(HERDR_GRAPH_CREATING_STALE=0 xe engine close --repo "$X_REPO" --lane c --yes 2>&1)"; rc=$?
check_rc "the close succeeds" 0 "$rc"
check "the found worktree was owned, then released" "released" "$(xl c '.owned[] | select(.extra) | .status')"
check "the checkout is gone" "0" "$([ -e "$XC" ] && echo 1 || echo 0)"
xlane d
xe lane own --repo "$X_REPO" --lane d --kind worktree --extra --intent --path "$X_TMP/never" >/dev/null
HERDR_GRAPH_CREATING_STALE=0 xe engine close --repo "$X_REPO" --lane d --yes >/dev/null 2>&1
check "a worktree never made is failed" "failed" "$(xl d '.owned[] | select(.extra) | .status')"

rm -rf "${X_TMP:?}"
