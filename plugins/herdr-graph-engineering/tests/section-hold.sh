#!/usr/bin/env bash
# section-hold.sh -- sourced by run-tests.sh; do not run standalone.
# A user hold (required item 6): the PAUSED state with its reason and what releases it; never
# WORKING, never NEEDS YOU until the release condition holds; AFK and auto-merge never decide,
# answer or release it; when the named lane merges the engine asks the user once.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

H_TMP="$(mktemp -d)"
H_REPO="$H_TMP/repo"
git init -q -b main "$H_REPO" && git -C "$H_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
hd() { local s="$1"; shift; (cd "$H_REPO" && unset HERDR_PANE_ID HERDR_GRAPH_IN_TICK && { [ -z "${H_PANE:-}" ] || export HERDR_PANE_ID="$H_PANE"; } && export XDG_CONFIG_HOME="$H_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" GRAPH_GH="$FIX/stub-gh/gh" HERDR_STUB_DIR="$H_TMP" GH_STUB_DIR="$H_TMP" NO_COLOR=1 && gh_run "$s" "$@"); }
hl() { if [ -f "$H_REPO/.git/herdr-graph/$1.yaml" ]; then yq -r "$2" "$H_REPO/.git/herdr-graph/$1.yaml"; else yq -r "$2" "$H_REPO/.git/herdr-graph/closed/$1.yaml"; fi; }
printf '{}' >"$H_TMP/state.json"; printf '{}' >"$H_TMP/gh.json"
cat >"$H_TMP/hp.yaml" <<'YAML'
when: "x"
nodes:
  ok: {human: "Build it now?"}
  impl: {agent: implementer, access: write, needs: [ok], when: pass, brief: "{idea}"}
  tests: {gate: "{gate}", needs: [impl]}
done: [draft-pr, {gate: tests}]
YAML

echo "== hold: a held lane under AFK and auto-merge is PAUSED =="
hd lane new --repo "$H_REPO" --lane x --pattern solo --idea x --gate true --branch feat/x >/dev/null
hd lane new --repo "$H_REPO" --lane h --pattern-file "$H_TMP/hp.yaml" --idea y --gate true >/dev/null
hd session afk on >/dev/null 2>&1; hd session automerge on --repo "$H_REPO" --lane h >/dev/null 2>&1
out="$(hd engine pause --repo "$H_REPO" --lane h --text "wait for lane x to merge" --until x 2>&1)"
check "the hold names what releases it" "x" "$(hl h '.paused.until.lane')"
j="$(hd status --json --repo "$H_REPO" --no-gh | jq -c '.[] | select(.lane == "h")')"
check "shown PAUSED" "paused" "$(jq -r .section <<<"$j")"
txt="$(hd status --text --repo "$H_REPO" --no-gh)"
check "listed under PAUSED with its reason" "wait for lane x to merge" "$(sed -n '/PAUSED/,/^$/p' <<<"$txt")"
# the standup sync after the pause writes its own history line; last: still shows the pause
hd lane standup auto --repo "$H_REPO" --lane h >/dev/null 2>&1
check "a standup line is the newest history line" "standup: " "$(hl h '.history[-1]')"
check "last: skips the standup line and shows the pause" "wait for lane x to merge" "$(hd status --json --repo "$H_REPO" --no-gh | jq -r '.[] | select(.lane == "h") | .last')"
check_absent "never WORKING" "h  " "$(sed -n '/^WORKING/,/^$/p' <<<"$txt")"
check_absent "AFK does not decide its human node" "AFK decides" "$txt"
check "ready.sh starts nothing" "NOTHING READY (paused" "$(hd ready --repo "$H_REPO" --lane h)"
out="$(hd engine tick --repo "$H_REPO" 2>&1)"
check_absent "no second opinion and no start" "DO h" "$out"
check "no question while x is open" "0" "$(hl h '[.questions[] | select(.answer == null)] | length')"

echo "== hold: the named lane merges: one question =="
hd lane set --repo "$H_REPO" --lane x --key pr --value https://github.com/o/r/pull/3 >/dev/null
printf '{"https://github.com/o/r/pull/3": {"number": 3, "url": "https://github.com/o/r/pull/3", "state": "MERGED", "isDraft": false, "isCrossRepository": false, "headRefName": "feat/x", "headRefOid": "abc", "baseRefName": "main", "createdAt": "2999-01-01T00:00:00Z"}}' >"$H_TMP/gh.json"
hd engine tick --repo "$H_REPO" >/dev/null 2>&1
hd engine tick --repo "$H_REPO" >/dev/null 2>&1
check "x is merged" "MERGED" "$(hl x .facts.pr.state)"
check "one question to lift the hold" "1" "$(hl h '[.questions[] | select(.kind == "hold-release" and .answer == null)] | length')"
check "it names the hold" "wait for lane x to merge" "$(hl h '[.questions[] | select(.kind == "hold-release") | .text] | join("")')"
check "now the user must act: NEEDS YOU" "needs" "$(hd status --json --repo "$H_REPO" --no-gh | jq -r '.[] | select(.lane == "h") | .section')"
check "AFK does not lift it" "wait for lane x to merge" "$(hl h '.paused.text')"
hd session afk off >/dev/null 2>&1

echo "== pause: who paused it, only when it is known =="
check "a pause from no known pane names nobody" "null" "$(hl h '.paused.by')"
hd lane new --repo "$H_REPO" --lane p --pattern solo --idea p --gate true --branch feat/p >/dev/null
hd session set --key pane --value w7:p1 >/dev/null 2>&1
hp() { local H_PANE="$1"; shift; hd engine pause --repo "$H_REPO" --lane p "$@" >/dev/null 2>&1; }
hp w7:p1 --text "wait for rain"
check "a pause from the pane of an orchestrator" "orchestrator wait for rain" "$(hl p '.paused.by + " " + .paused.text')"
check "view.json carries who and why" "orchestrator wait for rain" "$(hd status --json --repo "$H_REPO" --no-gh | jq -r '.[] | select(.lane == "p") | .paused | .by + " " + .text')"
hp w7:p2
check "a pause from another pane, without a reason" "nobody no reason given" "$(hl p '(.paused.by // "nobody") + " " + .paused.text')"

rm -rf "$H_TMP"
unset -f hd hl hp
