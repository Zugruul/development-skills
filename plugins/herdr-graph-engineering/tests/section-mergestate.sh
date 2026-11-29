#!/usr/bin/env bash
# section-mergestate.sh -- sourced by run-tests.sh; do not run standalone.
# merge.sh's verdict names the right next action, and status.sh and the panel show it: a merged
# pull request whatever the nodes say, a plan review never stale, a ready gate to be started.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

M_TMP="$(mktemp -d)"
M_REPO="$M_TMP/repo"
git init -q -b main "$M_REPO" && git -C "$M_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '.env\n' >>"$M_REPO/.git/info/exclude"
M_CONFIG_OLD="${XDG_CONFIG_HOME:-}"; export XDG_CONFIG_HOME="$M_TMP/config"
ms() { local s="$1"; shift; (cd "$M_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$M_TMP" GH_STUB_DIR="$M_TMP" HERDR_ENV=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
printf '{}' >"$M_TMP/state.json"
mg() { git -C "$M_TMP/wt-$1" -c user.name=t -c user.email=t@t "${@:2}"; }
mlane() { # lane pattern pr-number
    git -C "$M_REPO" worktree add -q -b "feat/$1" "$M_TMP/wt-$1" main
    mg "$1" commit -q --allow-empty -m work
    ms lane new --repo "$M_REPO" --lane "$1" --pattern "$2" --idea x --gate true --branch "feat/$1" --workspace "w-$1" --owner graph >/dev/null
    ms lane set --repo "$M_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$3" >/dev/null
    ms session automerge on --repo "$M_REPO" --lane "$1" --session graph >/dev/null
}
mnode() { local l="$1" st="$2" n; shift 2; for n in "$@"; do ms lane node --repo "$M_REPO" --lane "$l" --node "$n" --status "$st" --result pass --ref "https://github.com/o/r/pull/node-$n" >/dev/null; done; }
mpr() { # lane number state
    jq -cn --arg b "feat/$1" --arg u "https://github.com/o/r/pull/$2" --arg s "$3" --arg h "$(mg "$1" rev-parse HEAD)" --argjson n "$2" \
        '{($u): {number: $n, url: $u, state: $s, headRefName: $b, headRefOid: $h, isDraft: false, reviewDecision: "", mergeable: "MERGEABLE", createdAt: "2999-01-01T00:00:00Z", statusCheckRollup: []}}' >"$M_TMP/gh.json"
}
mcheck() { ms merge check --repo "$M_REPO" --lane "$1" --session graph 2>&1; }
mrow() { ms status --json --repo "$M_REPO" | jq -r --arg l "$1" ".[] | select(.lane == \$l) | $2"; }

echo "== merge state: a merged pull request, whatever the nodes say =="
mlane md fast 1
mnode md "done" impl pr
ms lane node --repo "$M_REPO" --lane md --node impl --status "done" --result pass --agent claude-md >/dev/null
printf '%s' '{"claude-md": {"name": "claude-md", "pane_id": "w-md:p1", "workspace_id": "w-md", "agent": "claude", "agent_status": "idle"}}' | jq -c '{agents: .}' >"$M_TMP/state.json"
ms lane node --repo "$M_REPO" --lane md --node tests --status skipped >/dev/null
mpr md 1 MERGED
check "the sweep: merged, then cleanup check" "WAIT md the pull request is MERGED; next: run cleanup.sh check" "$(ms merge sweep --repo "$M_REPO" --session graph 2>&1)"
check "status shows it MERGED, before prs.sh has read it" "merged" "$(mrow md .section)"
check_absent "not as waiting to merge" "waiting to merge" "$(ms status --text --repo "$M_REPO")"
check "the text has the section" "MERGED (1)" "$(ms status --text --repo "$M_REPO")"
check "the panel has it" "MERGED (1)" "$(ms panel --frame --width 120 --interval 5 2>&1)"
cp "$M_TMP/state.json" "$M_TMP/live.json"
printf '{}' >"$M_TMP/state.json"
check "its agent gone: DONE" "done" "$(mrow md .section)"
cp "$M_TMP/live.json" "$M_TMP/state.json"
mnode md waiting tests
check "with a node unfinished it is still MERGED" "the pull request is MERGED; next: run cleanup.sh check" "$(mcheck md)"
check "in status too" "merged" "$(mrow md .section)"
ms session automerge off --repo "$M_REPO" --lane md --session graph >/dev/null
check "with auto-merge off too" "the pull request is MERGED" "$(mcheck md)"
printf '{}' >"$M_TMP/state.json"

echo "== merge state: a ready gate that never ran is to be started =="
mlane gt fast 2
mnode gt "done" impl pr
mpr gt 2 OPEN
check "the next action starts it" "nodes not passed: tests; next: start gate tests (gate.sh --detach)" "$(mcheck gt)"
check "status shows the action" "next: start gate tests (gate.sh --detach)" "$(ms status --text --repo "$M_REPO")"
check "so does the panel" "next: start gate tests" "$(ms panel --frame --width 120 --interval 5 2>&1)"
ms lane node --repo "$M_REPO" --lane gt --node tests --status running >/dev/null
check "a running gate is not started again" "next: finish or retry them" "$(mcheck gt)"
check "and status drops the action" "" "$(mrow gt .next)"
check "auto-merge skill: start the ready gate" "start gate N (gate.sh --detach)" "$(cat "$PLUGIN/skills/auto-merge/SKILL.md")"
# shellcheck disable=SC2016
check "orchestrate skill: under AFK tier 1" 'tier 1 (`start-node`)' "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"

echo "== merge state: a plan review does not hang on the head =="
mlane pv preview 3
mnode pv "done" plan review approve
echo code >"$M_TMP/wt-pv/code.txt"; mg pv add -A; mg pv commit -q -m code
mnode pv "done" impl tests
mpr pv 3 OPEN
check "ready after impl committed" "MERGE READY pv" "$(mcheck pv)"
mlane cr pair 4
echo code >"$M_TMP/wt-cr/code.txt"; mg cr add -A; mg cr commit -q -m code
mnode cr "done" impl tests review
echo more >>"$M_TMP/wt-cr/code.txt"; mg cr commit -q -am more
mnode cr "done" tests
mpr cr 4 OPEN
check "a code review still goes stale" "next: rerun review review on $(mg cr rev-parse --short=7 HEAD)" "$(mcheck cr)"

git -C "$M_REPO" worktree prune 2>/dev/null
rm -rf "$M_TMP"
if [ -n "$M_CONFIG_OLD" ]; then export XDG_CONFIG_HOME="$M_CONFIG_OLD"; else unset XDG_CONFIG_HOME; fi
unset -f ms mg mlane mnode mpr mcheck mrow
