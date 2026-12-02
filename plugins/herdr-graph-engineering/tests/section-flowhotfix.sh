#!/usr/bin/env bash
# section-flowhotfix.sh -- sourced by run-tests.sh; do not run standalone.
# Lane state and node state agree (the flow hotfix): a lane whose pull request conflicts with its
# base leaves landable with one event; a merged lane refuses node writes and names lane.sh new; a
# gone pane of an owned agent entry is released in every open state, merged included; the advice
# withdraw writes a history line only when a question was open; a tests node with gate true is a
# finding at lane start.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

H_TMP="$(mktemp -d)"
H_REPO="$H_TMP/repo"
git init -q -b main "$H_REPO" && git -C "$H_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
H_DIR="$H_REPO/.git/herdr-graph"
hf() { local s="$1"; shift; (cd "$H_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$H_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$H_TMP" GH_STUB_DIR="$H_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
hl() { yq -r "$2" "$H_DIR/$1.yaml"; }
hpr() { # number branch state mergeable
    jq -cn --argjson n "$1" --arg b "$2" --arg s "$3" --arg m "$4" \
        '{number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, mergeable: $m, isDraft: false, isCrossRepository: false, headRefName: $b, headRefOid: "abc", baseRefName: "main", mergedAt: "", createdAt: "2999-01-01T00:00:00Z", mergedBy: {login: "leo"}}'; }
hgh() { printf '%s' "$1" >"$H_TMP/gh.json"; mkdir -p "$H_DIR"
    jq -c '{repo: "o/r", prs: (to_entries | map({key: (.value.number | tostring), value: .value}) | from_entries)}' <<<"$1" >"$H_DIR/gh-facts.json"; }
printf '{}' >"$H_TMP/state.json"; hgh '{}'
# a live agent of lane mg keeps it merged (not disposed of)
H_LIVE='{"agents": {"m": {"name": "claude-mg-impl", "pane_id": "w1:p4", "agent": "claude", "agent_status": "idle", "cwd": "/x"}}}'

echo "== flowhotfix: a landable lane whose PR conflicts with main leaves landable, with one event =="
hf lane new --repo "$H_REPO" --lane cf --pattern solo --idea x --gate true --branch feat/cf >/dev/null
hf lane set --repo "$H_REPO" --lane cf --key pr --value https://github.com/o/r/pull/31 >/dev/null
for nd in impl tests; do hf lane node --repo "$H_REPO" --lane cf --node "$nd" --status "done" --result pass >/dev/null 2>&1; done
hgh "{\"https://github.com/o/r/pull/31\": $(hpr 31 feat/cf OPEN MERGEABLE)}"
hf engine tick --repo "$H_REPO" >/dev/null 2>&1
check "mergeable: the lane is landable" "landable" "$(hl cf .state)"
hgh "{\"https://github.com/o/r/pull/31\": $(hpr 31 feat/cf OPEN CONFLICTING)}"
out="$(hf engine tick --repo "$H_REPO" 2>&1)"
check "conflicting: the lane moves back to working" "working" "$(hl cf .state)"
check "with the reason" "PR conflicts with main (PR #31)" "$(hl cf .state_reason)"
check "the tick says what to do" "DO cf merge-base: PR #31 conflicts with main; merge origin/main into the lane branch, push" "$out"
hf engine tick --repo "$H_REPO" >/dev/null 2>&1
check "it stays working on the next tick (no flap)" "working" "$(hl cf .state)"
check "the view raises the conflict" "true" "$(jq -r '.[] | select(.lane == "cf") | .conflict' "$H_DIR/view.json")"
check "and says it under attention" "PR #31 conflicts with main: merge origin/main" "$(jq -r '.[] | select(.lane == "cf") | .attention[]' "$H_DIR/view.json")"
# the event conditions notify.sh derives from view.json (src/events.sh CONDITIONS_JQ)
hconds() { (
    # shellcheck source=/dev/null
    . "$PLUGIN/scripts/src/common.sh" 2>/dev/null
    # shellcheck source=/dev/null
    . "$PLUGIN/scripts/src/events.sh" 2>/dev/null
    jq --argjson ask false "$CONDITIONS_JQ" "$H_DIR/view.json"); }
check_eq "one pr-conflicts event condition" "1" "$(hconds | jq '[.[] | select(.lane == "cf" and .reason == "pr-conflicts")] | length')"
hgh "{\"https://github.com/o/r/pull/31\": $(hpr 31 feat/cf OPEN MERGEABLE)}"
hf engine tick --repo "$H_REPO" >/dev/null 2>&1
check "merged main in: landable again" "landable" "$(hl cf .state)"
check_eq "no conflict event any more" "0" "$(hconds | jq '[.[] | select(.lane == "cf" and .reason == "pr-conflicts")] | length')"

echo "== flowhotfix: a merged lane refuses node writes that start work again, and names lane.sh new =="
hf lane new --repo "$H_REPO" --lane mg --pattern solo --idea x --gate true --branch feat/mg >/dev/null
hf lane set --repo "$H_REPO" --lane mg --key pr --value https://github.com/o/r/pull/41 >/dev/null
printf "%s" "$H_LIVE" >"$H_TMP/state.json"
hf lane node --repo "$H_REPO" --lane mg --node impl --status running --agent claude-mg-impl >/dev/null 2>&1
for nd in impl tests; do hf lane node --repo "$H_REPO" --lane mg --node "$nd" --status "done" --result pass >/dev/null 2>&1; done
hgh "{\"https://github.com/o/r/pull/41\": $(hpr 41 feat/mg MERGED UNKNOWN)}"
hf engine tick --repo "$H_REPO" >/dev/null 2>&1
check "the lane is merged" "merged" "$(hl mg .state)"
out="$(hf lane node --repo "$H_REPO" --lane mg --node impl --status running --agent claude-mg-impl 2>&1)"; rc=$?
check "running on a merged lane is refused" "LANE MERGED: lane mg is merged" "$out"
check_rc "with exit 6" 6 "$rc"
check "the refusal names a new lane for the follow-up" "lane.sh new --lane" "$out"
out="$(hf lane node --repo "$H_REPO" --lane mg --node tests --status waiting 2>&1)"
check "waiting on a merged lane is refused too" "LANE MERGED" "$out"
check "the nodes stay as they were" "done done" "$(hl mg '.nodes.impl.status + " " + .nodes.tests.status')"
check "the lane stays merged" "merged" "$(hl mg .state)"

echo "== flowhotfix: an owned agent whose pane is gone is released, merged lane included =="
hf lane own --repo "$H_REPO" --lane mg --kind agent --id claude-mg-gone --pane w1:p5 >/dev/null
hf lane own --repo "$H_REPO" --lane mg --kind agent --id claude-mg-live --pane w1:p6 >/dev/null
hf lane new --repo "$H_REPO" --lane wk --pattern solo --idea x --gate true --branch feat/wk >/dev/null
hf lane own --repo "$H_REPO" --lane wk --kind agent --id claude-wk-gone --pane w2:p7 >/dev/null
sleep 1
printf '%s' '{"agents": {"m": {"name": "claude-mg-impl", "pane_id": "w1:p4", "agent": "claude", "agent_status": "idle", "cwd": "/x"}, "a": {"name": "claude-mg-live", "pane_id": "w1:p6", "agent": "claude", "agent_status": "idle", "cwd": "/x"}}, "panes_gone": ["w1:p5", "w2:p7"]}' >"$H_TMP/state.json"
hf engine tick --repo "$H_REPO" >/dev/null 2>&1
check "merged lane: the gone pane's entry is released" "released" "$(hl mg '.owned[] | select(.name == "claude-mg-gone") | .status')"
check "with the reason in its history" "own agent entry" "$(hl mg '.history[] | select(test("pane w1:p5 gone"))')"
check "merged lane: the live agent stays owned" "owned" "$(hl mg '.owned[] | select(.name == "claude-mg-live") | .status')"
check "working lane: the gone pane's entry is released" "released" "$(hl wk '.owned[] | select(.name == "claude-wk-gone") | .status')"

echo "== flowhotfix: the advice withdraw writes history only when a question was open =="
printf "%s" "$H_LIVE" >"$H_TMP/state.json"
for _ in 1 2 3; do hf engine tick --repo "$H_REPO" >/dev/null 2>&1; done
check_eq "no open advice: no withdraw line on a landable lane" "0" "$(hl cf '[.history[] | select(test("advice question withdrawn"))] | length')"
check_eq "nor on a merged lane" "0" "$(hl mg '[.history[] | select(test("advice question withdrawn"))] | length')"
hf lane ask --repo "$H_REPO" --lane mg --kind advice --text "retried 3 times in 90 min: x" >/dev/null 2>&1
hf engine tick --repo "$H_REPO" >/dev/null 2>&1
hf engine tick --repo "$H_REPO" >/dev/null 2>&1
check_eq "an open advice: withdrawn once, one line" "1" "$(hl mg '[.history[] | select(test("advice question withdrawn"))] | length')"
check_eq "the question is withdrawn" "0" "$(hl mg '[.questions[] | select(.kind == "advice" and .answer == null)] | length')"

echo "== flowhotfix: a tests node with gate true is a finding =="
out="$(hf lane new --repo "$H_REPO" --lane ft --pattern fast --idea x --gate true --branch feat/ft 2>&1)"
check "lane start warns" "WARNING: GATE TRUE: node tests runs gate true" "$out"
check "the lane is still made" "LANE ft" "$out"
hf engine tick --repo "$H_REPO" >/dev/null 2>&1
check "the panel says it for a landable lane" "tests: gate true runs no check" "$(jq -r '.[] | select(.lane == "cf") | .attention[]' "$H_DIR/view.json")"
check_absent "not for a lane still at work" "gate true runs no check" "$(jq -r '.[] | select(.lane == "ft") | .attention[]' "$H_DIR/view.json")"
out="$(hf lane new --repo "$H_REPO" --lane fu --pattern fast --idea x --gate "git --version" --branch feat/fu 2>&1)"
check_absent "a real gate: no warning" "GATE TRUE" "$out"
