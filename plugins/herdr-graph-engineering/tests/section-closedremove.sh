#!/usr/bin/env bash
# section-closedremove.sh -- sourced by run-tests.sh; do not run standalone.
# The CLOSED group's remove and keep tools: the close id (lane.sh close, restore, migrate and the
# engine's migration), the shared close time (closed_at), lane.sh clear-closed (selectors, the
# snapshot hash, the locks), the closed-keep setting and its engine run, and the view fields the
# panel reads (close_id, orchestrators, closed_keep).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

K_TMP="$(mktemp -d)"
SC="$PLUGIN/scripts"
KA="$K_TMP/repo-a" KB="$K_TMP/repo-b"
for r in "$KA" "$KB"; do
    git init -q -b main "$r" && git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
done
kg() { local s="$1"; shift; (cd "$KA" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$K_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$K_TMP/config" XDG_STATE_HOME="$K_TMP/state" bash "$SC/$s.sh" "$@"); }
kdir() { printf '%s/herdr-graph' "$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)"; }
KDA="$(kdir "$KA")"
# shellcheck disable=SC2034  # used by the clear-closed tests
KDB="$(kdir "$KB")"
KWS="{\"agents\":{\"g\":{\"name\":\"graph\",\"pane_id\":\"w1:p1\",\"agent_status\":\"idle\"},\"h\":{\"name\":\"graph-2\",\"pane_id\":\"w1:p4\",\"agent_status\":\"working\"},\"x\":{\"name\":\"claude-other\",\"pane_id\":\"w1:p5\",\"agent_status\":\"idle\"}},\"workspaces\":[{\"workspace_id\":\"w1\",\"worktree\":{\"repo_root\":\"$KA\"}},{\"workspace_id\":\"w2\",\"worktree\":{\"repo_root\":\"$KB\"}}]}"
printf '%s' "$KWS" >"$K_TMP/state.json"
# kclose REPO LANE [TIME]: a closed lane, its close line at TIME when given (the order of the tests)
kclose() {
    kg lane new --repo "$1" --lane "$2" --pattern investigate --idea "$2" >/dev/null
    lane_close_fixture kg "$1" "$2" >/dev/null
    [ -z "${3:-}" ] || yq -i "(.history[] | select(test(\" lane closed\"))) |= sub(\"^[^ ]+\"; \"$3\")" "$(kdir "$1")/closed/$2.yaml"
}
kid() { yq -r '.close_id // ""' "$(kdir "$1")/closed/$2.yaml"; }

echo "== closedremove: the close id =="
kclose "$KA" one
id1="$(kid "$KA" one)"
check "lane.sh close writes a close id" "ok" "$(printf '%s' "$id1" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z-[0-9a-f]{16}$' && echo ok || echo "got '$id1'")"
kg lane restore --repo "$KA" --lane one >/dev/null
check "restore deletes it" "none" "$(yq -r '.close_id // "none"' "$KDA/one.yaml")"
lane_close_fixture kg "$KA" one >/dev/null
id2="$(kid "$KA" one)"
check "a second close writes a new one" "new" "$([ -n "$id2" ] && [ "$id2" != "$id1" ] && echo new || echo "same '$id1' '$id2'")"
kg lane clear --repo "$KA" --lane one >/dev/null
check "clear keeps it in the cleared file" "$id2" "$(yq -r '.close_id // ""' "$KDA/closed/cleared/one.yaml")"

echo "== closedremove: lane.sh migrate gives a closed lane its id once =="
kclose "$KA" mig
yq -i 'del(.close_id)' "$KDA/closed/mig.yaml"
out="$(kg lane migrate --repo "$KA" --lane mig --closed)"
check "migrate --closed adds a missing id" "MIGRATED mig" "$out"
mid="$(kid "$KA" mig)"
check "the id is set" "ok" "$([ -n "$mid" ] && echo ok || echo none)"
check "with a history line" "migrated: close id given" "$(yq -r '.history[-1]' "$KDA/closed/mig.yaml")"
check "a second run changes nothing" "MIGRATED NOTHING mig" "$(kg lane migrate --repo "$KA" --lane mig --closed)"
check "and keeps the id" "$mid" "$(kid "$KA" mig)"
# a file with old keys: its early exit comes after the id
yq -i 'del(.close_id) | .recorded_done = true' "$KDA/closed/mig.yaml"
kg lane migrate --repo "$KA" --lane mig --closed >/dev/null
check "a file with old keys gets its id too" "ok" "$([ -n "$(kid "$KA" mig)" ] && echo ok || echo none)"
check "and loses its old keys" "false" "$(yq -r 'has("recorded_done")' "$KDA/closed/mig.yaml")"
# a file with no .state: the old branch sets the id in its own update
yq -i 'del(.close_id) | del(.state)' "$KDA/closed/mig.yaml"
kg lane migrate --repo "$KA" --lane mig --closed >/dev/null
check "a file with no state gets its id" "ok" "$([ -n "$(kid "$KA" mig)" ] && echo ok || echo none)"
check "and its state" "closed" "$(yq -r '.state' "$KDA/closed/mig.yaml")"

echo "== closedremove: the engine gives each closed lane an id =="
kclose "$KA" eng
yq -i 'del(.close_id)' "$KDA/closed/eng.yaml"
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
eid="$(kid "$KA" eng)"
check "one tick gives a current closed lane its id" "ok" "$([ -n "$eid" ] && echo ok || echo none)"
check "the view of that tick exports it" "$eid" "$(jq -r '.[] | select(.lane == "eng") | .close_id' "$KDA/view.json")"
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check "a second tick keeps it" "$eid" "$(kid "$KA" eng)"
check "one history line only" "1" "$(yq -r '[.history[] | select(test("close id given"))] | length' "$KDA/closed/eng.yaml")"
# a file of two YAML documents beside it: the per-file fallback filter judges each file
kclose "$KA" eng2
yq -i 'del(.close_id)' "$KDA/closed/eng2.yaml"
printf 'lane: two\n---\nlane: docs\n' >"$KDA/closed/two.yaml"
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check "the per-file fallback filter marks it too" "ok" "$([ -n "$(kid "$KA" eng2)" ] && echo ok || echo none)"
rm -f "$KDA/closed/two.yaml"

echo "== closedremove: one close time =="
kclose "$KA" when 2026-11-02T10:00:00Z
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check "a close line with a permission still gives the close time" "2026-11-02T10:00:00Z" "$(jq -r '.[] | select(.lane == "when") | .closed' "$KDA/view.json")"
kg lane restore --repo "$KA" --lane when >/dev/null
lane_close_fixture kg "$KA" when >/dev/null
yq -i '(.history[] | select(test(" lane closed")) | select(test("^2026-11-02") | not)) |= sub("^[^ ]+"; "2026-11-05T10:00:00Z")' "$KDA/closed/when.yaml"
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check "restored and closed again: the last close" "2026-11-05T10:00:00Z" "$(jq -r '.[] | select(.lane == "when") | .closed' "$KDA/view.json")"
yq -i '.history |= map(select(test(" lane closed") | not))' "$KDA/closed/when.yaml"
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check "no close line: an empty close time" '""' "$(jq -c '.[] | select(.lane == "when") | .closed' "$KDA/view.json")"
