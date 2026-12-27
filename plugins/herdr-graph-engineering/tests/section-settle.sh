#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031  # each runner sets PATH for its own subshell only
# section-settle.sh -- sourced by run-tests.sh; do not run standalone.
# Settle and close (engine.sh E.1, E.2, E.7, E.8; src/done.sh; lane.sh own; J.5): a verified merge
# of the lane's own pull request always reaches merged and done, only the lane's own pull requests
# are read, a user-skipped gate counts, and a close needs permission and releases only what the
# lane recorded at creation.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

S_TMP="$(mktemp -d)"
S_REPO="$S_TMP/repo"
git init -q -b main "$S_REPO" && git -C "$S_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
S_DIR="$S_REPO/.git/herdr-graph"
export XDG_CONFIG_HOME="$S_TMP/config"
st_() { local s="$1"; shift; (cd "$S_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$S_TMP" GH_STUB_DIR="$S_TMP" NO_COLOR=1 && gh_run "$s" "$@"); }
sl() { if [ -f "$S_DIR/$1.yaml" ]; then yq -r "$2" "$S_DIR/$1.yaml"; else yq -r "$2" "$S_DIR/closed/$1.yaml"; fi; }
spr() { # number branch state [base] [draft]
    jq -cn --argjson n "$1" --arg b "$2" --arg s "$3" --arg base "${4:-main}" --argjson d "${5:-false}" \
        '{number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: $d, isCrossRepository: false, headRefName: $b, headRefOid: "abc", baseRefName: $base, mergedAt: "", createdAt: "2999-01-01T00:00:00Z"}'; }
sgh() { printf '%s' "$1" >"$S_TMP/gh.json"; }
sagents() { printf '%s' "$1" >"$S_TMP/state.json"; }
printf '{}' >"$S_TMP/state.json"; sgh '{}'; : >"$S_TMP/gh.log"
slane() { # lane pr-number: a pair lane with its pull request recorded, its implementer live in pane p-<lane>
    st_ lane new --repo "$S_REPO" --lane "$1" --pattern pair --idea x --gate true --branch "feat/$1" >/dev/null
    sagents "$(jq -cn --arg a "claude-$1" --arg p "p-$1" '{agents: {($a): {name: $a, pane_id: $p, agent: "claude", agent_status: "idle", cwd: "/x"}}}')"
    st_ lane node --repo "$S_REPO" --lane "$1" --node impl --status running --agent "claude-$1" >/dev/null 2>&1
    st_ lane set --repo "$S_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
}

echo "== settle: a started agent is owned by its name and pane =="
slane m 5
check "the implementer is an owned entry" "agent owned claude-m p-m" "$(sl m '.owned[] | [.kind, .status, .name, .pane] | join(" ")')"

echo "== settle: a manual merge with waiting gates reaches merged, then done (M1, M7, M8) =="
st_ lane ask --person access --repo "$S_REPO" --lane m --kind human --text "which name?" >/dev/null
sgh "{\"https://github.com/o/r/pull/5\": $(spr 5 feat/m MERGED)}"
st_ engine tick --repo "$S_REPO" >/dev/null
check "own PR merged: merged, though tests and review wait" "merged" "$(sl m .state)"
check "the nodes not done are skipped by merge" "skipped merge" "$(sl m '.nodes.tests.status + " " + .nodes.tests.by')"
# a node that never ran (the post step of a pair lane) is never skipped without a word: its skip
# says why, and a follow-up names it to the user. The browser node without a url was skipped at
# once, for its own reason (Addition 9), so it is not among them.
check "a node that never ran is skipped with its reason" "skipped merge: never ran: the PR merged first" "$(sl m '.nodes["review-post"].status + " " + .nodes["review-post"].by + ": " + .nodes["review-post"].words')"
check "a follow-up names each node that never ran" "nodes that never ran, skipped by the merge: tests, review, review-post" "$(sl m '[.facts["follow-up"][].text] | join(" | ")')"
check "the browser node without a url keeps its own skip" "skipped when: input url not given" "$(sl m '.nodes.browser.status + " " + .nodes.browser.by + ": " + .nodes.browser.words')"
check_absent "a node that ran is not among them" "impl," "$(sl m '[.facts["follow-up"][].text] | join(" | ")')"
check "its open question is withdrawn" "(withdrawn: the PR merged)" "$(sl m '[.questions[].answer] | join(" ")')"
check "status shows MERGED, not NEEDS YOU" "MERGED (1)" "$(st_ status --text --repo "$S_REPO")"
: >"$S_TMP/gh.log"
st_ engine tick --repo "$S_REPO" >/dev/null
check "a merged PR is not read again" "" "$(grep 'pull/5' "$S_TMP/gh.log")"
check "its agent live: not done yet" "merged" "$(sl m .state)"
st_ dispose --repo "$S_REPO" --lane m --yes >/dev/null 2>&1
st_ engine tick --repo "$S_REPO" >/dev/null
check "its owned agent released: done" "done" "$(sl m .state)"
check "the release is recorded" "released" "$(sl m '.owned[0].status')"

echo "== settle: only the lane's own pull requests are read (M10) =="
: >"$S_TMP/gh.log"
st_ lane new --repo "$S_REPO" --lane b --pattern pair --idea "see https://github.com/o/r/pull/77 and https://github.com/o/r/pull/78" --gate true --branch feat/b >/dev/null
sgh "{\"https://github.com/o/r/pull/77\": $(spr 77 other MERGED), \"https://github.com/o/r/pull/78\": $(spr 78 other OPEN), \"https://github.com/o/r/pull/9\": $(spr 9 feat/b OPEN)}"
printf '[%s]' "$(spr 9 feat/b OPEN)" >"$S_TMP/head-feat_b.json"
st_ engine tick --repo "$S_REPO" >/dev/null
check "its branch is read by its head, in the batched query" 'headRefName: "feat/b"' "$(cat "$S_TMP/gh.log")"
check_absent "never a list without --head" "pr list --state" "$(cat "$S_TMP/gh.log")"
check "each mentioned PR is read by its number" "p77: pullRequest(number: 77)" "$(cat "$S_TMP/gh.log")"
check "a mentioned merged PR is a fact on the lane" "#77 MERGED" "$(sl b '[.facts.mentioned[] | "#\(.number) \(.state)"] | join(" ")')"
check "and never moves it" "working" "$(sl b .state)"
check "the branch's own PR is recorded" "https://github.com/o/r/pull/9" "$(sl b .pr)"
: >"$S_TMP/gh.log"
st_ engine tick --repo "$S_REPO" >/dev/null
check_absent "a final mentioned PR is not read again" "pull/77" "$(cat "$S_TMP/gh.log")"
touch "$S_TMP/gh-fail"
st_ engine tick --repo "$S_REPO" >/dev/null
check "a failed read is UNKNOWN (stale facts), never not merged" "GitHub facts stale since" "$(sl b '.facts.pr.error // "known"')"
check "and the state stays" "working" "$(sl b .state)"
rm -f "$S_TMP/gh-fail"
# the cache of repository x/y holds the recorded pull request of o/r (a tick that reads only the cache)
SF="$S_REPO/.git/herdr-graph/gh-facts.json"
jq '.repo = "x/y" | .foreign["https://github.com/o/r/pull/9"] = .prs["9"]' "$SF" >"$SF.tmp" && mv "$SF.tmp" "$SF"
(cd "$S_REPO" && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$S_TMP" GH_STUB_DIR="$S_TMP" bash "$PLUGIN/scripts/engine.sh" tick --repo "$S_REPO" >/dev/null 2>&1)
check "a PR of another repository fails the identity check" "is not of x/y" "$(sl b '.facts.pr.error')"
jq '.repo = "o/r" | del(.foreign["https://github.com/o/r/pull/9"])' "$SF" >"$SF.tmp" && mv "$SF.tmp" "$SF"

echo "== settle: a user-skipped gate counts (M8) =="
out="$(st_ lane node --repo "$S_REPO" --lane b --node tests --status skipped --by user 2>&1)"; rc=$?
check_rc "a skip by the user needs the user's words" 2 "$rc"
st_ lane node --repo "$S_REPO" --lane b --node impl --status "done" --result pass >/dev/null 2>&1
st_ lane node --repo "$S_REPO" --lane b --node tests --status skipped --by user --text "skip the gate, CI is down" >/dev/null 2>&1
check "recorded with by and the words" "user skip the gate, CI is down" "$(sl b '.nodes.tests.by + " " + .nodes.tests.words')"
st_ lane node --repo "$S_REPO" --lane b --node review --status "done" --result pass >/dev/null 2>&1
st_ lane node --repo "$S_REPO" --lane b --node review-post --status skipped >/dev/null 2>&1
st_ session automerge on --repo "$S_REPO" --lane b >/dev/null 2>&1
# the tick of the last write skips browser (input url not given, #706) after it computed the state:
# the next tick moves the lane (--no-gh: no merge in this tick)
st_ engine tick --repo "$S_REPO" --no-gh >/dev/null 2>&1
check "with the gate skipped by the user the lane is landable" "landable" "$(sl b .state)"
check "merge.sh counts the skip" "" "$(st_ merge check --repo "$S_REPO" --lane b 2>&1 | grep -o 'nodes not passed: tests')"
st_ lane node --repo "$S_REPO" --lane b --node tests --status skipped >/dev/null 2>&1
check "a skip by nobody named is refused by merge.sh" "nodes not passed: tests" "$(st_ merge check --repo "$S_REPO" --lane b 2>&1)"


echo "== settle: the user skips a review before the engine starts it (Item 2) =="
st_ lane new --repo "$S_REPO" --lane ws --pattern pair --idea x --gate true --branch feat/ws >/dev/null 2>&1
st_ lane node --repo "$S_REPO" --lane ws --node impl --status running --agent claude-ws >/dev/null 2>&1
st_ lane node --repo "$S_REPO" --lane ws --node impl --status "done" --result pass --ref https://github.com/o/r/pull/41 >/dev/null 2>&1
st_ engine tick --repo "$S_REPO" --no-gh >/dev/null 2>&1
st_ lane node --repo "$S_REPO" --lane ws --node review --status running --agent rv-ws >/dev/null 2>&1
st_ lane node --repo "$S_REPO" --lane ws --node review --status "done" --result changes --ref r.md >/dev/null 2>&1
st_ lane retry --repo "$S_REPO" --lane ws --node review >/dev/null 2>&1
st_ lane node --repo "$S_REPO" --lane ws --node impl --status running --agent claude-ws >/dev/null 2>&1
out="$(st_ lane node --repo "$S_REPO" --lane ws --node review --status skipped --by user --text "merge after this fix, no review round 2" 2>&1)"; rc=$?
check_rc "a skip by the user of a waiting review is recorded" 0 "$rc"
check "with by and the words" "skipped user merge after this fix, no review round 2" "$(sl ws '.nodes.review.status + " " + .nodes.review.by + " " + .nodes.review.words')"
st_ lane node --repo "$S_REPO" --lane ws --node impl --status "done" --result pass --ref https://github.com/o/r/pull/41 >/dev/null 2>&1
st_ engine tick --repo "$S_REPO" --no-gh >/dev/null 2>&1
st_ engine tick --repo "$S_REPO" --no-gh >/dev/null 2>&1
check "the engine never starts the skipped review" "skipped user" "$(sl ws '.nodes.review.status + " " + .nodes.review.by')"
check "its post step has no round to post: skipped by when" "skipped when its review was skipped by the user" "$(sl ws '.nodes["review-post"].status + " " + .nodes["review-post"].by + " " + .nodes["review-post"].words')"
check "the lane is landable" "landable" "$(sl ws .state)"
check_absent "merge.sh counts the skip as passed" "nodes not passed" "$(st_ merge check --repo "$S_REPO" --lane ws 2>&1)"

echo "== settle: a PR merged while the facts fetch failed settles once the facts recover =="
# the fetch failed as the PR merged: the lane holds the merged state with the error (unknown)
slane sm 61
st_ lane node --repo "$S_REPO" --lane sm --node impl --status "done" --result pass >/dev/null 2>&1
st_ lane node --repo "$S_REPO" --lane sm --node tests --status skipped --by user --text "skip the gate, CI is down" >/dev/null 2>&1
st_ lane node --repo "$S_REPO" --lane sm --node review --status "done" --result pass >/dev/null 2>&1
st_ lane node --repo "$S_REPO" --lane sm --node review-post --status skipped >/dev/null 2>&1
st_ engine tick --repo "$S_REPO" --no-gh >/dev/null 2>&1
st_ lane facts --repo "$S_REPO" --lane sm --key pr --value "$(spr 61 feat/sm MERGED | jq -c '. + {error: "GitHub facts stale since 2000-01-01T00:00:00Z: connection reset"}')" >/dev/null
check "the lane is landable with its PR facts unknown" "landable unknown" "$(sl sm '.state + " " + (if .facts.pr.error then "unknown" else "known" end)')"
# the facts recover: GitHub holds the PR merged
sgh "{\"https://github.com/o/r/pull/61\": $(spr 61 feat/sm MERGED)}"
: >"$S_TMP/gh.log"
# the tick above filled the cache with this PR wanted already: inside the 15 s gap the refresh
# skips it (SKIP fetched Ns ago), so a fast runner read nothing; no gap here, the refresh fetches
out="$(HERDR_GRAPH_GH_GAP=0 st_ engine facts --refresh --repo "$S_REPO" 2>&1)"
check_absent "the repository refresh does not skip the lane" "no open lane with a pull request or branch" "$out"
check "the refresh reads its PR" "p61: pullRequest(number: 61)" "$(cat "$S_TMP/gh.log")"
st_ engine tick --repo "$S_REPO" >/dev/null 2>&1
check "one tick settles it: merged, the facts known" "MERGED known" "$(sl sm '.facts.pr.state + " " + (if .facts.pr.error then "unknown" else "known" end)')"
check "the lane is merged" "merged" "$(sl sm .state)"
# auto-merge on: a landable lane past its limit with unknown PR facts would get the refresh DO line
st_ session automerge on --repo "$S_REPO" --lane sm >/dev/null 2>&1
out="$(HERDR_GRAPH_TEST_SKEW=7200 st_ engine tick --repo "$S_REPO" 2>&1)"
check_absent "no refresh asked again once settled" "refresh the GitHub facts: engine.sh facts --refresh --lane sm" "$out"
check "no stuck question for it" "0" "$(sl sm '[.questions[] | select((.kind // "") == "stuck" and (.answer // null) == null)] | length')"

echo "== settle: close needs permission, never while paused (M12) =="
st_ lane new --repo "$S_REPO" --lane inv --pattern investigate --idea x >/dev/null
st_ lane node --repo "$S_REPO" --lane inv --node investigate --status "done" --result pass --ref report.md >/dev/null 2>&1
check "a finished report lane is done" "done" "$(sl inv .state)"
out="$(st_ engine close --repo "$S_REPO" --lane inv 2>&1)"; rc=$?
check_rc "auto-close off: no close" 6 "$rc"
check "it says to ask" "auto-close is off" "$out"
st_ engine pause --repo "$S_REPO" --lane inv >/dev/null
check "paused: no close, also with yes" "paused" "$(st_ engine close --repo "$S_REPO" --lane inv --yes 2>&1)"
st_ engine resume --repo "$S_REPO" --lane inv >/dev/null
st_ lane own --repo "$S_REPO" --lane inv --kind tab --intent >/dev/null
check "an unconfirmed creation blocks the close" "creation not confirmed: tab" "$(st_ engine close --repo "$S_REPO" --lane inv --yes 2>&1)"
st_ lane own --repo "$S_REPO" --lane inv --kind tab --entry 1 --failed "not made" >/dev/null
st_ lane own --repo "$S_REPO" --lane inv --kind tab --id t-inv --workspace w1 >/dev/null
sagents '{"tabs": {"t-inv": {"tab_id": "t-inv", "workspace_id": "w1"}}}'
st_ lane ask --person access --repo "$S_REPO" --lane inv --kind cleanup --text "Cleanup inv: remove its worktree?" >/dev/null 2>&1
st_ lane ask --person access --repo "$S_REPO" --lane inv --kind close --text "Close inv?" >/dev/null 2>&1
out="$(st_ engine close --repo "$S_REPO" --lane inv --yes 2>&1)"; rc=$?
check_rc "the user's yes: closed" 0 "$rc"
check "its owned tab was closed" "tab close t-inv" "$(cat "$S_TMP/calls.log")"
check "the lane is closed" "closed" "$(sl inv .state)"
check "Item 3: the close withdraws every open question of the lane" "0" "$(sl inv '[.questions[] | select(.answer == null)] | length')"
check "each with its reason" "the lane closed the lane closed" "$(sl inv '[.questions[] | select(.withdrawn == true) | .withdrawn_reason] | join(" ")')"
check "and no open question line is left" "none" "$(sl inv 'if (.question // "") == "" then "none" else .question end')"
check "the permission is recorded" "close: the user said yes" "$(sl inv '.history[]')"

echo "== settle: an open pull request keeps the lane open =="
st_ lane new --repo "$S_REPO" --lane dr --pattern investigate --idea x --branch feat/dr >/dev/null
st_ lane node --repo "$S_REPO" --lane dr --node investigate --status "done" --result pass --ref report.md >/dev/null 2>&1
st_ lane set --repo "$S_REPO" --lane dr --key pr --value https://github.com/o/r/pull/12 >/dev/null
sgh "{\"https://github.com/o/r/pull/12\": $(spr 12 feat/dr OPEN)}"
# engine close fetches the facts first, at most once per 15 s and not in a backoff (the failed
# read above set one): the last fetch and the backoff long ago
sold() { jq '.fetched_at = "2000-01-01T00:00:00Z"' "$S_REPO/.git/herdr-graph/gh-facts.json" >"$S_TMP/c.tmp" && mv "$S_TMP/c.tmp" "$S_REPO/.git/herdr-graph/gh-facts.json"
    rm -f "$XDG_STATE_HOME/herdr-graph/gh/status.json" "$XDG_STATE_HOME/herdr-graph/gh/budget"; }  # the backoff lives in both (#668)
sold
check "PR open: no close, the line names it" "PR #12 is open" "$(st_ engine close --repo "$S_REPO" --lane dr --yes 2>&1)"
sgh "{\"https://github.com/o/r/pull/12\": $(spr 12 feat/dr CLOSED)}"
sold
check "the user closed the PR on GitHub: closed" "CLOSED dr" "$(st_ engine close --repo "$S_REPO" --lane dr --yes 2>&1)"
check "no branch is ever deleted" "" "$(grep -nE 'branch -[dD]|push [^|]*--delete' "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh)"
check "the orchestrator never opens a PR (M5)" "" "$(grep -n 'gh pr create' "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh)"

echo "== settle: a failed release keeps the lane done =="
st_ lane new --repo "$S_REPO" --lane tf --pattern investigate --idea x >/dev/null
st_ lane node --repo "$S_REPO" --lane tf --node investigate --status "done" --result pass --ref report.md >/dev/null 2>&1
st_ lane own --repo "$S_REPO" --lane tf --kind tab --id t-tf --workspace w1 >/dev/null
sagents '{"tabs": {"t-tf": {"tab_id": "t-tf", "workspace_id": "w2"}}}'
st_ engine close --repo "$S_REPO" --lane tf --yes >/dev/null 2>&1
check "a tab now in another workspace is not the lane's: left alone, the lane closes" "not-ours" "$(sl tf '.owned[0].status')"
check_absent "and never closed" "tab close t-tf" "$(cat "$S_TMP/calls.log")"

echo "== settle: test_old_resources_one_question (J.5) =="
O_REPO="$S_TMP/orepo"
git init -q -b main "$O_REPO" && git -C "$O_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p "$O_REPO/.git/herdr-graph/closed"
oldf() { jq -cn --arg l "$1" --arg s "$2" '{lane: $l, idea: "x", status: $s, pattern: "solo", workspace: "w-\($l)",
    graph: {impl: {agent: "implementer"}}, nodes: {impl: {status: "done", result: "pass", agent: "claude-\($l)", tab: "t-\($l)"}}, history: []}' | yq -p=json -o=yaml -P '.'; }
oldf o1 open >"$O_REPO/.git/herdr-graph/o1.yaml"
oldf o2 closed >"$O_REPO/.git/herdr-graph/closed/o2.yaml"
ot() { (cd "$O_REPO" && env -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$S_TMP/o" GRAPH_GH=/nonexistent bash "$PLUGIN/scripts/$1.sh" "${@:2}"); }
mkdir -p "$S_TMP/o"
printf '%s' "{\"agents\": {\"a\": {\"name\": \"claude-o1\", \"pane_id\": \"w-o1:p1\", \"agent\": \"claude\", \"agent_status\": \"idle\", \"cwd\": \"/x\"}, \"b\": {\"name\": \"claude-o2\", \"pane_id\": \"w-o2:p1\", \"agent\": \"claude\", \"agent_status\": \"idle\", \"cwd\": \"/y\"}},
  \"workspaces\": [{\"workspace_id\": \"w-o2\", \"worktree\": {\"checkout_path\": \"/y\", \"branch\": \"feat/o2\"}}]}" >"$S_TMP/o/state.json"
ot engine migrate --repo "$O_REPO" >/dev/null
check "migrate: the old ids are unconfirmed entries" "agent tab workspace" "$(yq -r '[.owned[].kind] | sort | unique | join(" ")' "$O_REPO/.git/herdr-graph/o1.yaml")"
ot engine tick --repo "$O_REPO" >/dev/null 2>&1
q="$(yq -r '[.questions[] | select(.source == "old-resources") | .text] | join("")' "$O_REPO/.git/herdr-graph/o1.yaml")"
check "one question lists the live agent of the open lane" "o1 (open)" "$q"
check "and the closed lane's agent and workspace, with path and branch" "branch feat/o2" "$q"
check "a tab no longer live is dropped" "released" "$(yq -r '.owned[] | select(.kind == "tab") | .status' "$O_REPO/.git/herdr-graph/o1.yaml")"
check "nothing is released before the answer" "unconfirmed" "$(yq -r '.owned[] | select(.kind == "agent") | .status' "$O_REPO/.git/herdr-graph/o1.yaml")"
ot engine tick --repo "$O_REPO" >/dev/null 2>&1
check "a second tick asks nothing" "1" "$(yq -r '[.questions[] | select(.source == "old-resources")] | length' "$O_REPO/.git/herdr-graph/o1.yaml")"
lane_done "$O_REPO/.git/herdr-graph/o1.yaml"
check "an unconfirmed entry blocks the close" "unconfirmed" "$(HERDR_GRAPH_ENGINE_CLOSE=1 ot lane close --repo "$O_REPO" --lane o1 --permission "the user said yes" 2>&1)"

rm -rf "$S_TMP"
unset XDG_CONFIG_HOME
