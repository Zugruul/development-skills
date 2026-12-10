#!/usr/bin/env bash
# section-ownprs.sh -- sourced by run-tests.sh; do not run standalone.
# facts.own_prs: the lane's own pull requests, oldest first, written only by engine.sh own_pr at its
# successful facts write, by URL (an earlier entry is never removed). A later own PR after a merge
# reaches facts.pr and the record: own_pr returns early on MERGED only while the stored URL is the
# lane's current PR URL. A PR the lane only mentions never enters the record.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

OP_TMP="$(mktemp -d)"
OP_STATE="$OP_TMP/state"
OP_GH="$OP_TMP/gh"
mkdir -p "$OP_GH"
printf '{"agents":{}}' >"$OP_TMP/state.json"
op() { local s="$1"; shift; (cd "$OP_TMP" && env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL -u HERDR_PANE_ID \
    XDG_STATE_HOME="$OP_STATE" PATH="$FIX/stub-herdr:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$OP_TMP" GH_STUB_DIR="$OP_GH" \
    HERDR_GRAPH_NO_SIGNAL=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
OP_REPO="$OP_TMP/a"
OP_DIR="$OP_REPO/.git/herdr-graph"
git init -q -b main "$OP_REPO" && git -C "$OP_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$OP_REPO" remote add origin https://github.com/o/a.git
opl() { yq -o=json '.' "$OP_DIR/$1.yaml" | jq -c "$2"; }
oppr() { # NUMBER STATE BRANCH [CROSS]: the pull request in gh.json
    local j='{}'
    [ -f "$OP_GH/gh.json" ] && j="$(cat "$OP_GH/gh.json")"
    jq -c --arg u "https://github.com/o/a/pull/$1" --argjson n "$1" --arg s "$2" --arg b "$3" --argjson x "${4:-false}" \
        '.[$u] = {number: $n, url: $u, state: $s, isDraft: false, isCrossRepository: $x, headRefName: $b, headRefOid: "abc", baseRefName: "main",
                  createdAt: "2026-12-0\($n % 9)T10:00:00Z", title: "feat: change \($n)"} + (if $s == "MERGED" then {mergedAt: "2026-12-08T10:00:00Z"} else {} end)' <<<"$j" >"$OP_GH/gh.json"
}
optick() { op ghfacts fetch --repo "$OP_REPO" --force >/dev/null 2>&1 || op ghfacts fetch --repo "$OP_REPO" >/dev/null 2>&1
    jq '.fetched_at = "2000-01-01T00:00:00Z"' "$OP_DIR/gh-facts.json" >"$OP_TMP/c.tmp" 2>/dev/null && mv "$OP_TMP/c.tmp" "$OP_DIR/gh-facts.json"
    op engine tick --repo "$OP_REPO" >/dev/null 2>&1; }

echo "== own_prs: the first own PR =="
op lane new --repo "$OP_REPO" --lane w --pattern solo --idea "like https://github.com/o/a/pull/7 did" --gate true --branch feat/w >/dev/null 2>&1
op lane set --repo "$OP_REPO" --lane w --key pr --value "https://github.com/o/a/pull/1" >/dev/null 2>&1
oppr 1 OPEN feat/w; oppr 7 MERGED feat/other
optick
check_eq "the first own PR is recorded, with its createdAt and title" '[[1,"OPEN","2026-12-01T10:00:00Z","feat: change 1"]]' \
    "$(opl w '[.facts.own_prs[]? | [.number, .state, .createdAt, .title]]')"
check_eq "a mentioned PR never enters it" '[]' "$(opl w '[.facts.own_prs[]? | select(.number == 7)]')"

echo "== own_prs: a second own PR after the first merged (lane.sh set --key pr) =="
oppr 1 MERGED feat/w
optick
check_eq "the merge is read" '"MERGED"' "$(opl w '.facts.pr.state')"
check_eq "the record follows the merge" '[[1,"MERGED"]]' "$(opl w '[.facts.own_prs[] | [.number, .state]]')"
cp "$OP_DIR/w.yaml" "$OP_TMP/w.merged"
optick
check_eq "same URL and MERGED: own_pr returns early, the record unchanged" '[[1,"MERGED"]]' "$(opl w '[.facts.own_prs[] | [.number, .state]]')"
op lane set --repo "$OP_REPO" --lane w --key pr --value "https://github.com/o/a/pull/2" >/dev/null 2>&1
oppr 2 OPEN feat/w
optick
check_eq "facts.pr is the new PR" '"https://github.com/o/a/pull/2"' "$(opl w '.facts.pr.url')"
check_eq "both own PRs, oldest first, #1 keeps MERGED" '[[1,"MERGED"],[2,"OPEN"]]' "$(opl w '[.facts.own_prs[] | [.number, .state]]')"

echo "== own_prs: a PR of another branch or a fork never enters =="
op lane set --repo "$OP_REPO" --lane w --key pr --value "https://github.com/o/a/pull/3" >/dev/null 2>&1
oppr 3 OPEN feat/other
optick
check_eq "a PR of another branch: not recorded" '[1,2]' "$(opl w '[.facts.own_prs[].number]')"
check "and facts.pr says why" "is not of branch feat/w" "$(opl w '.facts.pr.error // ""')"
op lane set --repo "$OP_REPO" --lane w --key pr --value "https://github.com/o/a/pull/4" >/dev/null 2>&1
oppr 4 OPEN feat/w true
optick
check_eq "a PR from a fork: not recorded" '[1,2]' "$(opl w '[.facts.own_prs[].number]')"

echo "== own_prs: the schema =="
check_eq "facts.own_prs is in the lane schema" "true" "$(jq -c '[.. | objects | select(has("own_prs"))] | length > 0' "$PLUGIN/references/view.schema.json")"
echo "== own_prs: a first PR closed unmerged, a later one merged (review round 1) =="
# sujq PROGRAM LANE_JSON: the standup jq of the plugin on one lane record
# shellcheck source=/dev/null
sujq() { (. "$PLUGIN/scripts/src/standup.sh" && jq -c "$STANDUP_JQ $1" <<<"$2"); }
OP_U="https://github.com/o/r/pull"
OP_P1='{"number":1,"url":"'"$OP_U"'/1","state":"CLOSED","createdAt":"2026-12-01T11:00:00Z","title":"feat: first try"}'
OP_P2O='{"number":2,"url":"'"$OP_U"'/2","state":"OPEN","createdAt":"2026-12-02T10:00:00Z","title":"feat: second try"}'
OP_P2M='{"number":2,"url":"'"$OP_U"'/2","state":"MERGED","createdAt":"2026-12-02T10:00:00Z","mergedAt":"2026-12-03T10:00:00Z","title":"feat: second try"}'
oplane() { # STATE PR OWN_PRS KEYS: a lane record
    printf '{"lane":"x","pattern":"solo","state":"%s","idea":"make it","history":["2026-12-01T10:00:00Z state queued -> working","2026-12-03T10:00:05Z state landable -> merged"],"nodes":{"impl":{"status":"done"}},"facts":{"pr":%s,"own_prs":%s},"standup":{"entries":[],"auto":{"keys":%s}}}' "$1" "$2" "$3" "$4"
}
out="$(sujq 'su_backfill({}) | [.add[] | select(.type == "done") | [.key, .text, .ref, .at]]' "$(oplane merged "$OP_P2M" "[$OP_P1,$OP_P2M]" '[]')")"
check_eq "backfill: one done entry, the merged PR #2 at its merge time (the closed #1 never merged)" \
    '[["done","PR #2 merged","'"$OP_U"'/2","2026-12-03T10:00:05Z"]]' "$out"
out="$(sujq 'su_backfill({}) | [.add[] | select(.type == "started") | [.key, .ref]]' "$(oplane merged "$OP_P2M" "[$OP_P1,$OP_P2M]" '[]')")"
check_eq "backfill: the lane starts with the first own PR, #2 has its own start" \
    '[["started","'"$OP_U"'/1"],["started:'"$OP_U"'/2","'"$OP_U"'/2"]]' "$out"
# the engine: tick 1 sees the lane merged before the facts read #2 MERGED; tick 2 sees the merge
k1="$(sujq 'su_due("") | [.add[].key]' "$(oplane merged "$OP_P2O" "[$OP_P1,$OP_P2O]" '["started"]')")"
check "engine tick 1: the merge is written once, under the PR's key" "done:$OP_U/2" "$k1"
seen="$(jq -c '. + ["started"]' <<<"$k1")"
out="$(sujq 'su_due("") | [.add[] | select(.type == "done") | .text]' "$(oplane merged "$OP_P2M" "[$OP_P1,$OP_P2M]" "$seen")")"
check_eq "engine tick 2: the facts now read MERGED, no second done entry" '[]' "$out"
out="$(sujq 'su_due("") | [.add[] | select(.type == "done") | .text]' "$(oplane merged "$OP_P2M" "[$OP_P1,$OP_P2M]" '["started","done"]')")"
check_eq "engine: an old done key covers the first merged own PR, also when it is not the first own PR" '[]' "$out"
out="$(sujq 'su_due("") | [.add[] | select(.type == "done") | [.key, .text]]' "$(oplane merged "$OP_P2M" "[$OP_P1,$OP_P2M]" '["started"]')")"
check_eq "engine: the merged #2 gets its done entry" '[["done:'"$OP_U"'/2","PR #2 merged"]]' "$out"
# standup copy: a closed unmerged own PR is not the change's PR
check_eq "copy: a closed unmerged own PR is left out beside the open one" '[2]' \
    "$(sujq 'su_copy | [.prs[].n]' "$(oplane working "$OP_P2O" "[$OP_P1,$OP_P2O]" '[]')")"
check_eq "copy: a lane whose only PR closed still names it" '[1]' \
    "$(sujq 'su_copy | [.prs[].n]' "$(oplane working "$OP_P1" "[$OP_P1]" '[]')")"


op engine stop-loop --repo "$OP_REPO" >/dev/null 2>&1 || true
stop_loops 2>/dev/null || true
rm -rf "${OP_TMP:?}"
