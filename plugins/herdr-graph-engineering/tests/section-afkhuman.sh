#!/usr/bin/env bash
# section-afkhuman.sh -- sourced by run-tests.sh; do not run standalone.
# A human node with AFK on and off: the tab of a reviewer closes when its draft is a file, a posting node on another
# person's pull request is not posted with AFK on, and a declined stack finishes.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

H_TMP="$(mktemp -d)"
H_REPO="$H_TMP/repo"
git init -q -b main "$H_REPO" && git -C "$H_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
H_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$H_TMP/state" XDG_CONFIG_HOME="$H_TMP/config"
h() { local s="$1"; shift; (cd "$H_REPO" && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$H_TMP" GH_STUB_DIR="$H_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
hnode() { h lane node --repo "$H_REPO" "$@" >/dev/null; }
hready() { h ready --repo "$H_REPO" --lane "$1"; }
hst() { h status --json --repo "$H_REPO" | jq -r --arg l "$1" ".[] | select(.lane == \$l) | $2"; }
hclose() { h close-done --repo "$H_REPO" --lane "$1" --dry-run; }
printf '{}' >"$H_TMP/gh.json"
printf '%s' '{"tabs":{"w2:t2":{"tab_id":"w2:t2","workspace_id":"w2","number":2,"agent_status":"idle"}}}' >"$H_TMP/state.json"
h session set --key pane --value w1:p1 >/dev/null
echo draft >"$H_TMP/draft.md"

# a review lane whose human node posts, and a preview lane whose human node does not
h lane new --repo "$H_REPO" --lane hrev --pattern review --idea x --input pr=https://github.com/o/r/pull/7 --workspace w2 >/dev/null
hnode --lane hrev --node review --status "done" --result pass --ref "$H_TMP/draft.md" --tab w2:t2
h lane new --repo "$H_REPO" --lane hpre --pattern preview --idea x --gate true --workspace w2 >/dev/null
hnode --lane hpre --node plan --status "done" --result pass --ref "$H_TMP/draft.md"
hnode --lane hpre --node review --status "done" --result pass --ref "$H_TMP/draft.md"

for afk in off on; do
    h session afk "$afk" >/dev/null
    echo "== human node, AFK $afk =="
    check "a node that does not post is decided now" "DECIDE approve" "$(hready hpre)"
    check "a post on another person's pull request is for the user" "PERSON approve final" "$(hready hrev)"
    check "the reviewer tab closes when its draft is a file" "CLOSE review w2:t2" "$(hclose hrev)"
    hnode --lane hrev --node review --status "done" --result pass --ref abc123
    check "without a draft file it stays" "KEEP review" "$(hclose hrev)"
    hnode --lane hrev --node review --status "done" --result pass --ref "$H_TMP/draft.md"
done

echo "== afk human: a declined stack finishes =="
h make-review-stack --pr https://github.com/o/r/pull/1 --pr https://github.com/o/r/pull/2 --out "$H_TMP/stack.yaml" >/dev/null
h lane new --repo "$H_REPO" --lane hstack --pattern-file "$H_TMP/stack.yaml" --idea x --workspace w2 >/dev/null
for n in review-1 review-2 cross; do hnode --lane hstack --node "$n" --status "done" --result pass --ref "$H_TMP/draft.md"; done
check "the stack's approve posts: only the user can say yes" "PERSON approve final" "$(hready hstack)"
hnode --lane hstack --node approve --status "done" --result fail
check "its posts are skipped" "SKIP post-1" "$(hready hstack)"
hnode --lane hstack --node post-1 --status skipped; hnode --lane hstack --node post-2 --status skipped
check "and the stack is done" "lane is done" "$(hready hstack)"

rm -rf "$H_TMP"
export XDG_STATE_HOME="$H_STATE_OLD"
unset XDG_CONFIG_HOME
unset -f h hnode hready hst hclose
