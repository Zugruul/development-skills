#!/usr/bin/env bash
# section-doneopenprs.sh -- sourced by run-tests.sh; do not run standalone.
# A lane with several pull requests (its pr: and its attached ones, lane.sh pr) is done by
# close-on-merge or auto-done only when its pr: merged and no attached PR is still open (a draft
# counts as open; a closed one does not). A lane the engine made done while one is open moves back to
# the state its facts give, with a reason naming the open PRs; a lane the user made done stays done.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

O_TMP="$(mktemp -d)"
O_REPO="$O_TMP/repo"
git init -q -b main "$O_REPO" && git -C "$O_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
O_DIR="$O_REPO/.git/herdr-graph"
# close-on-merge on (its default), as in section-closeonmerge.sh
oc() { local s="$1"; shift; (cd "$O_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_CLOSE_ON_MERGE XDG_CONFIG_HOME="$O_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$O_TMP" GH_STUB_DIR="$O_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
ol() { if [ -f "$O_DIR/$1.yaml" ]; then yq -r "$2" "$O_DIR/$1.yaml"; else yq -r "$2" "$O_DIR/closed/$1.yaml"; fi; }
opr() { # number state [draft] [head branch]
    jq -cn --argjson n "$1" --arg s "$2" --argjson d "${3:-false}" --arg b "${4:-feat/other}" \
        '{number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: $d, isCrossRepository: false, headRefName: $b, headRefOid: "abc", baseRefName: "main", mergeable: "MERGEABLE", mergedAt: "", createdAt: "2000-01-01T00:00:00Z", mergedBy: {login: "someone"}}'; }
# the GitHub facts cache the tick reads (no network): each argument one opr line
ogh() { mkdir -p "$O_DIR"; printf '%s\n' "$@" | jq -cs '{repo: "o/r", prs: (map({key: (.number | tostring), value: .}) | from_entries)}' >"$O_DIR/gh-facts.json"
    printf '%s\n' "$@" | jq -cs 'map({key: .url, value: .}) | from_entries' >"$O_TMP/gh.json"; }
printf '{}' >"$O_TMP/state.json"
olane() { # lane pr-number attached-number...: a pair lane, every node passed, its pr: and attached PRs
    local l="$1" p="$2" k; shift 2
    oc lane new --repo "$O_REPO" --lane "$l" --pattern pair --idea x --gate true --branch "feat/$l" >/dev/null
    for k in $(yq -r '.graph | keys | .[]' "$O_DIR/$l.yaml"); do
        oc lane node --repo "$O_REPO" --lane "$l" --node "$k" --status "done" --result pass >/dev/null 2>&1
    done
    for k in "$@"; do oc lane pr --repo "$O_REPO" --lane "$l" --add "https://github.com/o/r/pull/$k" >/dev/null; done
    oc lane set --repo "$O_REPO" --lane "$l" --key pr --value "https://github.com/o/r/pull/$p" >/dev/null
}

echo "== doneopenprs: a lane the engine made done while attached PRs are open moves back =="
# the case: pr: is an open draft, the first attached PRs merged, two more still open (one a draft);
# close-on-merge made the lane done on the first merge
olane x 36 31 32 33 36
ogh "$(opr 31 MERGED)" "$(opr 32 MERGED)" "$(opr 33 OPEN true)" "$(opr 36 OPEN true feat/x)"
yq -i '.state = "done" | .state_since = "2000-01-02T00:00:00Z" | .state_reason = "PR #31 merged and nothing is planned after it (close-on-merge)"' "$O_DIR/x.yaml"
out="$(oc engine tick --act --repo "$O_REPO" 2>&1)"
check "the engine moves it back to landable" "landable" "$(ol x .state)"
check "the reason names the open PRs" "#33, #36" "$(ol x .state_reason)"
check "it is not closed" "0" "$([ -f "$O_DIR/closed/x.yaml" ] && echo 1 || echo 0)"
oc engine tick --act --repo "$O_REPO" >/dev/null 2>&1
check "a second tick keeps it landable" "landable" "$(ol x .state)"

echo "== doneopenprs: pr: merged while another attached PR is open: not done =="
olane y 41 42
ogh "$(opr 41 MERGED false feat/y)" "$(opr 42 OPEN true)"
out="$(oc engine tick --act --repo "$O_REPO" 2>&1)"
check "it stays merged" "merged" "$(ol y .state)"
check "the tick names the open PR" "#42" "$(grep '^WAIT y' <<<"$out")"
check "its own agents are not disposed of: no close-on-merge" "null" "$(ol y '.close_permission')"
ogh "$(opr 41 MERGED false feat/y)" "$(opr 42 MERGED)"
oc engine tick --act --repo "$O_REPO" >/dev/null 2>&1
oc engine tick --act --repo "$O_REPO" >/dev/null 2>&1
check "once the other PR merges, close-on-merge closes it" "closed" "$(ol y .state)"

echo "== doneopenprs: every attached PR merged or closed: done as before =="
olane z 51 52 53
ogh "$(opr 51 MERGED false feat/z)" "$(opr 52 MERGED)" "$(opr 53 CLOSED)"
oc engine tick --act --repo "$O_REPO" >/dev/null 2>&1
check "close-on-merge closes it" "closed" "$(ol z .state)"
check "it went through DONE" "state merged -> done" "$(ol z '.history[]')"

echo "== doneopenprs: a lane the user made done stays done =="
olane w 61 62
ogh "$(opr 61 OPEN false feat/w)" "$(opr 62 OPEN)"
oc engine "done" --repo "$O_REPO" --lane w --yes --text "not needed" >/dev/null 2>&1
oc engine tick --act --repo "$O_REPO" >/dev/null 2>&1
check "the user's done stands" "done" "$(ol w .state)"
rm -rf "${O_TMP:?}"
