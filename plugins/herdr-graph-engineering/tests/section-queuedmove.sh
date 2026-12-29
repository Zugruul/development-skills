#!/usr/bin/env bash
# section-queuedmove.sh -- sourced by run-tests.sh; do not run standalone.
# A queued lane that starts moves: its row leaves QUEUED before its worktree is made, not at the end
# of the tick, and its start is one step under one claim, so a second caller records nothing. A lane
# whose start can never come: section-queuednever.sh.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

M_TMP="$(mktemp -d)"
M_REPO="$M_TMP/repo"
git init -q -b main "$M_REPO" && git -C "$M_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
M_DIR="$M_REPO/.git/herdr-graph"
M_BIN="$M_TMP/bin" && mkdir -p "$M_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$M_BIN/$k"; chmod +x "$M_BIN/$k"; done
# the stub herdr; while it makes a worktree it runs $M_TMP/during (once): what another process sees and does then
cat >"$M_BIN/herdr" <<HERDR
#!/usr/bin/env bash
if [ "\$1 \$2" = "worktree create" ] && [ -f "$M_TMP/during" ]; then
    mv "$M_TMP/during" "$M_TMP/during.ran"
    (unset HERDR_GRAPH_IN_TICK; bash "$M_TMP/during.ran") >"$M_TMP/during.out" 2>&1
fi
exec "$FIX/stub-herdr/herdr" "\$@"
HERDR
chmod +x "$M_BIN/herdr"
mv_() { local s="$1"; shift; (cd "$M_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$M_TMP/config" PATH="$M_BIN:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$M_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
ml() { yq -r "$2" "$M_DIR/$1.yaml"; }
mst() { printf '%s' "$1" >"$M_TMP/state.json"; : >"$M_TMP/calls.log"; }
# mnew LANE COND: a queued lane, written with no tick
mnew() {
    git -C "$M_REPO" branch "feat/$1" main
    HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" new --repo "$M_REPO" --lane "$1" --pattern solo --idea "work $1" --gate true --branch "feat/$1" \
        --queued --after "$2" --path "$M_TMP/wt-$1" >/dev/null 2>&1
}
mafter() { HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" set --repo "$M_REPO" --lane "$1" --key after --value "$2" >/dev/null 2>&1; }
# mrow FILE LANE: the lane's rows in a view file, as "section section ..."
mrow() { jq -r --arg l "$2" '[.[] | select(.lane == $l) | .section] | join(" ") | if . == "" then "none" else . end' "$M_DIR/$1"; }
mst '{}'

echo "== queuedmove: the row moves before the worktree is made =="
mnew other user
mnew m1 user
mv_ engine tick --repo "$M_REPO" >/dev/null 2>&1
check "before the start it is one row under queued" "=queued=" "=$(mrow view.json m1)="
mafter m1 now
cat >"$M_TMP/during" <<EOS
jq -r '"row " + ([.[] | select(.lane == "m1") | .section] | join(" "))' "$M_DIR/view.json"
jq -r '"slim " + ([.[] | select(.lane == "m1") | .section] | join(" "))' "$M_DIR/view-panel.json"
jq -r '"index " + ([.lanes[] | select(.lane == "m1") | .section] | join(" "))' "$M_DIR/view.d/index.json"
jq -r '"entry \(.section) \(.base_section) \(.state) \(.start) \(.why | test("queued"))"' "$M_DIR/view.d/m1.json"
jq -r '"others " + ([.[] | select(.lane == "other") | .section] | join(" "))' "$M_DIR/view.json"
jq -r '"epics \([.epics[].lanes[] | select(.lane == "m1") | .section] | join(" "))"' "$M_DIR/view-epics.json"
EOS
mv_ engine tick --repo "$M_REPO" >/dev/null 2>&1
out="$(cat "$M_TMP/during.out")"
check "while its worktree is made, view.json has it once, in its new group" "row working"$'\n' "$out"$'\n'
check "and the panel's view" "slim working"$'\n' "$out"$'\n'
check "and the per-lane index" "index working"$'\n' "$out"$'\n'
check "its own entry has the new state and no start condition" "entry working working working null false" "$out"
check "and the counts per epic" "epics working" "$out"
check "another queued lane stays" "others queued"$'\n' "$out"$'\n'
check "after the tick it is one row in the same group" "=working=" "=$(mrow view.json m1)="
check "with its agent running" "running claude-m1-impl" "$(ml m1 '.nodes.impl | "\(.status) \(.agent)"')"

echo "== queuedmove: a lane made and started in one tick =="
# view.json has no row of it yet: it comes at the start, in the new group
mnew m2 now
cat >"$M_TMP/during" <<EOS
jq -r '"row " + ([.[] | select(.lane == "m2") | .section] | join(" "))' "$M_DIR/view.json"
EOS
mv_ engine tick --repo "$M_REPO" >/dev/null 2>&1
check "its first row is in its new group" "row working"$'\n' "$(cat "$M_TMP/during.out")"$'\n'
check "one row after the tick" "=working=" "=$(mrow view.json m2)="

echo "== queuedmove: a second caller while the engine starts the lane =="
mnew m3 now
cat >"$M_TMP/during" <<EOS
cd "$M_REPO"
echo "state \$(yq -r .state "$M_DIR/m3.yaml")"
L="$PLUGIN/scripts/lane.sh"
bash "\$L" own --repo "$M_REPO" --lane m3 --kind worktree --entry 1 --workspace w-second --path "$M_TMP/wt-m3"; echo "own rc \$?"
bash "\$L" own --repo "$M_REPO" --lane m3 --kind workspace --intent; echo "intent rc \$?"
bash "\$L" set --repo "$M_REPO" --lane m3 --key workspace --value w-second; echo "set rc \$?"
bash "$PLUGIN/scripts/engine.sh" start --repo "$M_REPO" --lane m3 --node impl; echo "start rc \$?"
bash "\$L" claim --repo "$M_REPO" --lane m3 --node impl --pid $$; echo "claim rc \$?"
EOS
mv_ engine tick --repo "$M_REPO" >/dev/null 2>&1
out="$(cat "$M_TMP/during.out")"
check "the lane has left queued before its worktree is made" "state working" "$out"
check "the second caller is told that it starts already" "STARTS ALREADY" "$out"
check "its own is refused" "own rc 6" "$out"
check "its new entry too" "intent rc 6" "$out"
check "its workspace too" "set rc 6" "$out"
check "its start too" "start rc 6" "$out"
check "its claim too" "claim rc 6" "$out"
check "one worktree entry, the engine's" "=worktree owned w-new1=" "=$(ml m3 '[.owned[] | select(.kind == "worktree" or .kind == "workspace") | "\(.kind) \(.status) \(.workspace)"] | join("|")' | sed 's/w-new[0-9]*/w-new1/')="
check_absent "nothing of the second caller is recorded" "w-second" "$(cat "$M_DIR/m3.yaml")"
check "one worktree create" "=1=" "=$(grep -c 'worktree create.*feat/m3' "$M_TMP/calls.log")="
check "one agent" "=1=" "=$(grep -c 'agent start claude-m3-impl' "$M_TMP/calls.log")="
check "the claim is over" "=null=" "=$(ml m3 '.queue.claim')="
check "the state comes before the agent in the history" "ok" "$(yq -o=json -I0 .history "$M_DIR/m3.yaml" | jq -r '(map(test("state queued -> working")) | index(true)) as $q | (map(test("impl starting")) | index(true)) as $i | if $q != null and $i != null and $q < $i then "ok" else "no: \($q) \($i)" end')"
mnew m4 user
out="$(mv_ engine start --repo "$M_REPO" --lane m4 --node impl 2>&1)"; rc=$?
check_rc "no node of a queued lane starts by hand" 6 "$rc"
check "it says how to start the lane" "--key after --value now" "$out"
check "nothing is recorded" "waiting" "$(ml m4 .nodes.impl.status)"

echo "== queuedmove: a start that stopped, and one that failed =="
# the process of the start is gone after the state moved: the next tick goes on
mnew m5 now
yq -i '.state = "working" | .queue.claim = {"pid": 999999999, "at": "2026-01-01T00:00:00Z"}' "$M_DIR/m5.yaml"
mst '{}'
mv_ engine tick --repo "$M_REPO" >/dev/null 2>&1
check "the next tick makes the worktree" "worktree create --cwd $M_REPO --branch feat/m5" "$(cat "$M_TMP/calls.log")"
check "and starts the node" "running" "$(ml m5 .nodes.impl.status)"
check "the claim is over" "=null=" "=$(ml m5 '.queue.claim')="
mnew m6 now
mst '{"worktree_create": "fail"}'
mv_ engine tick --repo "$M_REPO" >/dev/null 2>&1
check "a failed worktree puts the lane back in queued, with no claim" "queued true true" "$(yq -o=json -I0 . "$M_DIR/m6.yaml" | jq -r '"\(.state) \(.queue.error | test("refused")) \(.queue.claim == null)"')"
check "its one row is back under queued" "=queued=" "=$(mrow view.json m6)="
check "and says why" "refused" "$(jq -r '.[] | select(.lane == "m6") | .start.error' "$M_DIR/view.json")"
mst '{}'

rm -rf "${M_TMP:?}"
unset -f mv_ ml mst mnew mafter mrow
