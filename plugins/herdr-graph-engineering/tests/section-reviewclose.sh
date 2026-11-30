#!/usr/bin/env bash
# section-reviewclose.sh -- sourced by run-tests.sh; do not run standalone.
# A review lane is ready to close once it posted (or the user decided not to post) or its
# findings were forwarded, without waiting for the reviewed pull request to merge; engine.sh tick
# offers to forward the findings to the agent that owns the reviewed pull request.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

R_TMP="$(mktemp -d)"
RA="$R_TMP/repo-a" RB="$R_TMP/repo-b"
for r in "$RA" "$RB"; do
    git init -q -b main "$r" && git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
done
rk() { local s="$1"; shift; (cd "$RA" && env -u HERDR_PANE_ID PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$R_TMP" GH_STUB_DIR="$R_TMP" HERDR_ENV=1 XDG_CONFIG_HOME="$R_TMP/config" bash "$PLUGIN/scripts/$s.sh" "$@"); }
# repository B (the reviewed work) has a workspace open in Herdr; its implementer may be live
rst() { # live agents json
    printf '{"workspaces":[{"workspace_id":"w-b","worktree":{"repo_root":"%s"}}],"agents":%s}' "$RB" "$1" >"$R_TMP/state.json"
    : >"$R_TMP/calls.log"
}
# a review lane on its own clean worktree, still open
rlane() { # lane, pr number, lane.sh new args...
    local l="$1" n="$2"
    shift 2
    git -C "$RA" worktree add -q -b "look/pr-$n" "$R_TMP/wt-$l" main
    rk lane new --repo "$RA" --lane "$l" --idea "review $n" --branch "look/pr-$n" --workspace "w-$l" "$@" >/dev/null
}
U9="https://github.com/o/r/pull/9" U12="https://github.com/o/r/pull/12"
printf '{"%s": {"number": 9, "url": "%s", "headRefName": "feat/x", "state": "OPEN"}, "%s": {"number": 12, "url": "%s", "headRefName": "feat/other", "state": "OPEN"}}' \
    "$U9" "$U9" "$U12" "$U12" >"$R_TMP/gh.json"
rst '{}'

echo "== review close: lane.sh forwarded =="
rlane rev-9 9 --pattern review --input pr="$U9"
out="$(rk lane set --repo "$RA" --lane rev-9 --key forwarded --value maybe 2>&1)"; rc=$?
check_rc "forwarded takes only LANE/AGENT or declined" 2 "$rc"
check "and says so" "forwarded must be LANE/AGENT or declined" "$out"

echo "== review close: the skill forwards findings through review-owner.sh =="
orch="$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"
check "orchestrate: a FORWARD line is handled" "FORWARD <lane>" "$orch"
check "orchestrate: the forward question" "Send the N findings of review" "$orch"
check "orchestrate: the Prompt for AI Agents block is sent" "Prompt for AI Agents" "$orch"
check "orchestrate: the owner's node is reopened" "--status running --agent <agent>" "$orch"
check "orchestrate: the forward is recorded" "--key forwarded --value <owner lane>/<agent>" "$orch"
check "orchestrate: a no is recorded" "--key forwarded --value declined" "$orch"
check "orchestrate: the owner lookup is the script" "review-owner.sh --pr" "$orch"
check "readme: review lanes close without a merge" "review-owner.sh" "$(cat "$PLUGIN/README.md")"

for w in "$R_TMP"/wt-*; do git -C "$RA" worktree remove --force "$w" 2>/dev/null; done
git -C "$RA" worktree prune 2>/dev/null
rm -rf "$R_TMP"
unset -f rk rst rlane
