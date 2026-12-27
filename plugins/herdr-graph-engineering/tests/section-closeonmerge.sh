#!/usr/bin/env bash
# section-closeonmerge.sh -- sourced by run-tests.sh; do not run standalone.
# Close on merge (engine.sh act, the close-on-merge setting, on by default): a lane whose own pull
# request merged, read again as MERGED, with no work planned after the merge, closes by itself:
# every unmet done criterion is superseded by the merge (never met), the lane's own agents are
# disposed of, DONE, then CLOSED through the normal release. Planned work after the merge keeps
# today's behaviour; a dirty checkout keeps only its removal, with one question; unconfirmed entries
# a successful Herdr read shows gone do not block a close; lane.sh restore brings the lane back.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

M_TMP="$(mktemp -d)"
M_REPO="$M_TMP/repo"
git init -q -b main "$M_REPO" && git -C "$M_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
M_DIR="$M_REPO/.git/herdr-graph"
# the suite turns close-on-merge off for the other sections (HERDR_GRAPH_CLOSE_ON_MERGE): here it is
# the default, on
cm() { local s="$1"; shift; (cd "$M_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_CLOSE_ON_MERGE XDG_CONFIG_HOME="$M_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$M_TMP" GH_STUB_DIR="$M_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
ml() { if [ -f "$M_DIR/$1.yaml" ]; then yq -r "$2" "$M_DIR/$1.yaml"; else yq -r "$2" "$M_DIR/closed/$1.yaml"; fi; }
mpr() { # number branch state
    jq -cn --argjson n "$1" --arg b "$2" --arg s "$3" \
        '{number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: "abc", baseRefName: "main", mergedAt: "", createdAt: "2999-01-01T00:00:00Z", mergedBy: {login: "leo"}}'; }
# a lane.sh write with no tick of its own (its J.5 step would release a gone entry first)
cmq() { (cd "$M_REPO" && env -u HERDR_PANE_ID XDG_CONFIG_HOME="$M_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$M_TMP" HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" "$@"); }
# the pull requests for gh (the re-read) and for the GitHub facts cache the tick reads (ghfacts.sh)
mgh() { printf '%s' "$1" >"$M_TMP/gh.json"; mkdir -p "$M_DIR"
    jq -c '{repo: "o/r", prs: (to_entries | map({key: (.value.number | tostring), value: .value}) | from_entries)}' <<<"$1" >"$M_DIR/gh-facts.json"; }
mst() { printf '%s' "$1" >"$M_TMP/state.json"; : >"$M_TMP/calls.log"; }
printf '{}' >"$M_TMP/state.json"; mgh '{}'
mlane() { # lane pr-number: a pair lane with its pull request recorded, its implementer live in pane p-<lane>
    cm lane new --repo "$M_REPO" --lane "$1" --pattern pair --idea x --gate true --branch "feat/$1" >/dev/null
    mst "$(jq -cn --arg a "claude-$1" --arg p "p-$1" '{agents: {($a): {name: $a, pane_id: $p, agent: "claude", agent_status: "idle", cwd: "/x"}}}')"
    cm lane node --repo "$M_REPO" --lane "$1" --node impl --status running --agent "claude-$1" >/dev/null 2>&1
    cm lane set --repo "$M_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    cm lane node --repo "$M_REPO" --lane "$1" --node impl --status "done" --result pass >/dev/null 2>&1
}

echo "== closeonmerge: a merged lane with an unmet done criterion and nothing planned closes =="
mlane a 21
cm lane done-extra --repo "$M_REPO" --lane a --text "PR is opened and coderabbitai has approved it" >/dev/null
mgh "{\"https://github.com/o/r/pull/21\": $(mpr 21 feat/a MERGED)}"
cm engine tick --act --repo "$M_REPO" >/dev/null 2>&1
check "the lane is closed" "closed" "$(ml a .state)"
check "its file is in closed/" "1" "$([ -f "$M_DIR/closed/a.yaml" ] && echo 1 || echo 0)"
check "the criterion is never recorded met" "false" "$(ml a '.done_extra[0].met')"
check "it is superseded by the merge, with its text kept" "PR is opened and coderabbitai has approved it" "$(ml a '.done_extra[0] | select(.superseded != null) | .text')"
check "who and when are recorded" "merge of PR #21 by leo" "$(ml a '.done_extra[0].superseded.by')"
check "and when" "true" "$(ml a '.done_extra[0].superseded.at != null')"
check_absent "the PR state comes from the facts cache, not a gh read" "pr view" "$(cat "$M_TMP/gh.log")"
check "its own agent was disposed of" "pane close p-a" "$(cat "$M_TMP/calls.log")"
check "its agent entry is released" "released" "$(ml a '.owned[] | select(.kind == "agent") | .status')"
check "it went through DONE" "state merged -> done" "$(ml a '.history[]')"
check "the close permission is the setting's" "close-on-merge" "$(ml a '.close_permission.by')"

echo "== closeonmerge: lane.sh restore brings the closed lane back =="
out="$(cm lane restore --repo "$M_REPO" --lane a 2>&1)"
check "restored as done" "RESTORED a done" "$out"
check "its file is open again" "1" "$([ -f "$M_DIR/a.yaml" ] && echo 1 || echo 0)"
cm engine tick --act --repo "$M_REPO" >/dev/null 2>&1
check "restored by the user: the engine does not close it again" "done" "$(ml a .state)"

echo "== closeonmerge: a merged lane with work planned after the merge stays open =="
mlane b 22
cm lane done-extra --repo "$M_REPO" --lane b --text "the new version runs" --after-merge >/dev/null
mgh "{\"https://github.com/o/r/pull/22\": $(mpr 22 feat/b MERGED)}"
out="$(cm engine tick --act --repo "$M_REPO" 2>&1)"
check "planned after the merge: it stays merged" "merged" "$(ml b .state)"
check "the tick shows what is still planned" "planned after the merge: the new version runs" "$out"
check "the planned criterion is not superseded" "null" "$(ml b '.done_extra[0].superseded')"
check_absent "its agent is not disposed of" "pane close p-b" "$(cat "$M_TMP/calls.log")"

echo "== closeonmerge: the setting off keeps today's behaviour =="
mlane c 23
cm session setting close-on-merge off --repo "$M_REPO" --lane c >/dev/null
check "the status says it" "CLOSEONMERGE off (lane)" "$(cm session setting close-on-merge status --repo "$M_REPO" --lane c)"
check "on by default for another lane" "CLOSEONMERGE on (default)" "$(cm session setting close-on-merge status --repo "$M_REPO" --lane x)"
mgh "{\"https://github.com/o/r/pull/23\": $(mpr 23 feat/c MERGED)}"
cm engine tick --act --repo "$M_REPO" >/dev/null 2>&1
check "off: the lane stays merged" "merged" "$(ml c .state)"

echo "== closeonmerge: a dirty checkout blocks only the removal, with one question =="
DW="$M_TMP/wt-d"
git -C "$M_REPO" worktree add -q "$DW" -b feat/d 2>/dev/null
mlane d 24
cm lane own --repo "$M_REPO" --lane d --kind worktree --id w-d --workspace w-d --path "$DW" >/dev/null
echo dirty >"$DW/file.txt"
mst "$(jq -cn --arg p "$DW" --arg r "$M_REPO" '{agents: {a: {name: "claude-d", pane_id: "p-d", agent: "claude", agent_status: "idle", cwd: $p}},
    workspaces: [{workspace_id: "w-d", worktree: {checkout_path: $p, repo_root: $r, branch: "feat/d"}}]}')"
mgh "{\"https://github.com/o/r/pull/24\": $(mpr 24 feat/d MERGED)}"
cm engine tick --act --repo "$M_REPO" >/dev/null 2>&1
check "the lane is closed: it does not wait for the folder" "closed" "$(yq -r .state "$M_DIR/closed/d.yaml")"
check "its agent was disposed of" "released" "$(ml d '.owned[] | select(.kind == "agent") | .status')"
check "the worktree is the user's now" "transferred" "$(ml d '.owned[] | select(.kind == "worktree") | .status')"
check "the checkout is kept" "1" "$([ -f "$DW/file.txt" ] && echo 1 || echo 0)"
check_absent "never removed" "worktree remove" "$(cat "$M_TMP/calls.log")"
check "one digest line names the reason" "uncommitted changes" "$(cm decide list --json | jq -r ".[] | select(.class == \"needs-person\" and .lane == \"d\") | .what")"
check "no question" "0" "$(ml d "[.questions[]? | select(.answer == null)] | length")"

echo "== closeonmerge: unconfirmed entries whose resources are gone do not block a close =="
cm lane new --repo "$M_REPO" --lane u --pattern investigate --idea x >/dev/null
cm lane node --repo "$M_REPO" --lane u --node investigate --status "done" --result pass --ref report.md >/dev/null 2>&1
mst '{"agents": {}, "workspaces": []}'
cmq own --repo "$M_REPO" --lane u --kind agent --id claude-old --unconfirmed >/dev/null
cmq own --repo "$M_REPO" --lane u --kind workspace --id w-old --workspace w-old --unconfirmed >/dev/null
check "the entries are unconfirmed before the close" "unconfirmed unconfirmed" "$(ml u '[.owned[].status] | join(" ")')"
out="$(cm engine close --repo "$M_REPO" --lane u --yes 2>&1)"; rc=$?
check_rc "gone unconfirmed entries: the close succeeds" 0 "$rc"
check "the lane is closed" "CLOSED u" "$out"
check "each gone entry is released" "released released" "$(ml u '[.owned[].status] | join(" ")')"
cm lane new --repo "$M_REPO" --lane v --pattern investigate --idea x >/dev/null
cm lane node --repo "$M_REPO" --lane v --node investigate --status "done" --result pass --ref report.md >/dev/null 2>&1
mst '{"agents": {"a": {"name": "claude-live", "pane_id": "w9:p1", "agent": "claude", "agent_status": "idle", "cwd": "/x"}}, "workspaces": []}'
cmq own --repo "$M_REPO" --lane v --kind agent --id claude-live --unconfirmed >/dev/null
out="$(cm engine close --repo "$M_REPO" --lane v --yes 2>&1)"; rc=$?
check_rc "a live unconfirmed entry still blocks the close" 6 "$rc"
check "and says to ask the user" "ask the user" "$out"

echo "== closeonmerge: merged -> done -> closed in one pass, in any tick =="
mlane e 25
mgh "{\"https://github.com/o/r/pull/25\": $(mpr 25 feat/e MERGED)}"
out="$(cm engine tick --repo "$M_REPO" 2>&1)"
check "a tick without --act (lane.sh, status) closes it in that tick: the merge is read from the facts cache" "closed" "$(ml e .state)"
check "through merged and done" "state merged -> done" "$(ml e '.history | join("\n")')"
check_absent "no gh call for it" "pr view" "$(cat "$M_TMP/gh.log" 2>/dev/null)"
mlane g 26
mgh "{\"https://github.com/o/r/pull/26\": $(mpr 26 feat/g MERGED)}"
cm engine tick --act --repo "$M_REPO" >/dev/null 2>&1
check "a loop tick: merged, released, done and closed in the same tick" "closed" "$(ml g .state)"
check "its agent was released in that pass" "released" "$(ml g '.owned[] | select(.kind == "agent") | .status')"

rm -rf "$M_TMP"
unset -f cm cmq ml mpr mgh mst mlane
