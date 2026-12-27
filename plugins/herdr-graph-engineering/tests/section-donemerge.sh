#!/usr/bin/env bash
# section-donemerge.sh -- sourced by run-tests.sh; do not run standalone.
# A lane whose definition ends before the merge (pr: draft or pr: ready) reaches DONE with its PR
# open. When that PR merges later, the engine settles the lane exactly once (E.1, E.2): it stays
# DONE, the open questions are withdrawn (the merge question too: the close question is asked now), and the merge is recorded.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

DM_TMP="$(mktemp -d)"
DM_REPO="$DM_TMP/repo"
git init -q -b main "$DM_REPO" && git -C "$DM_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
DM_DIR="$DM_REPO/.git/herdr-graph"
dm() { local s="$1"; shift; (cd "$DM_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK && export XDG_CONFIG_HOME="$DM_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$DM_TMP" GH_STUB_DIR="$DM_TMP" NO_COLOR=1 && gh_run "$s" "$@"); }
dml() { yq -r "$2" "$DM_DIR/$1.yaml"; }
printf '{}' >"$DM_TMP/state.json"
dmdef() { printf '%s\n' "$2" >"$DM_TMP/$1.yaml"; echo "$DM_TMP/$1.yaml"; }
dmgh() { # lane number state draft
    jq -cn --arg b "feat/$1" --argjson n "$2" --arg s "$3" --argjson d "$4" \
        '{("https://github.com/o/r/pull/\($n)"): {number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: $d, isCrossRepository: false, headRefName: $b, headRefOid: "abc", baseRefName: "main", mergedAt: "", createdAt: "2999-01-01T00:00:00Z"}}' >"$DM_TMP/gh.json"; }
dmlane() { # lane number definition
    dm lane new --repo "$DM_REPO" --lane "$1" --pattern solo --idea x --gate true --branch "feat/$1" --definition "$3" >/dev/null
    dm lane set --repo "$DM_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    for nd in impl tests; do dm lane node --repo "$DM_REPO" --lane "$1" --node "$nd" --status "done" --result pass >/dev/null 2>&1; done
}
settles() { dml "$1" '[.history[] | select(test("settled: the PR merged"))] | length'; }

for kind in draft ready; do
    echo "== donemerge: a pr: $kind lane, done, then its PR merges =="
    l="dm-$kind" num=51; [ "$kind" = draft ] || num=52
    dmlane "$l" "$num" "$(dmdef "$kind" "- pr: $kind")"
    if [ "$kind" = draft ]; then dmgh "$l" "$num" OPEN true; else dmgh "$l" "$num" OPEN false; fi
    dm engine tick --repo "$DM_REPO" >/dev/null 2>&1
    check "pr: $kind, complete: done with its PR open" "done" "$(dml "$l" .state)"
check "its PR is open: no question, the next step is the merge" "0 merge" "$(dml "$l" '[.questions[]? | select(.answer == null)] | length') $(dm status --json --repo "$DM_REPO" --no-gh | jq -r --arg l "$l" '.[] | select(.lane == $l) | .next_step.station')"
    dm lane ask --person access --repo "$DM_REPO" --lane "$l" --kind human --text "which name?" >/dev/null
    dmgh "$l" "$num" MERGED false
    dm engine tick --repo "$DM_REPO" >/dev/null 2>&1
    check "pr: $kind, the PR merged: the merge is read" "MERGED" "$(dml "$l" .facts.pr.state)"
    check "pr: $kind: the lane is settled" "1" "$(settles "$l")"
    check "pr: $kind: it stays done" "done" "$(dml "$l" .state)"
    check "pr: $kind: the open question is withdrawn" "(withdrawn: the PR merged)" "$(dml "$l" '[.questions[] | select(.kind == "human") | .answer] | join(" ")')"
check "pr: $kind: no close question" "0" "$(dml "$l" '[.questions[] | select(.answer == null)] | length')"
    dm engine tick --repo "$DM_REPO" >/dev/null 2>&1
    dm engine tick --repo "$DM_REPO" >/dev/null 2>&1
    check "pr: $kind: more ticks settle it no more" "1" "$(settles "$l")"
done

rm -rf "$DM_TMP"
unset -f dm dml dmdef dmgh dmlane settles
