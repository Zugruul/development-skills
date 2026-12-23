#!/usr/bin/env bash
# section-tickidle.sh -- sourced by run-tests.sh; do not run standalone.
# A repository with no open and no queued lane is idle (src/tickskip.sh idle_due): a pass over all
# repositories (engine.sh tick with no --repo, the loop's) ticks it when something in it changed since
# its last full tick, else when that tick is HERDR_GRAPH_IDLE_TICK seconds old. A new, a queued, a
# restored or an adopted lane there is ticked by the next pass. section-tickidledue.sh has each
# change, and the event path.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TI_TMP="$(cd "$(mktemp -d)" && pwd -P)"
# one repository for each kind of lane, all idle: every pass below ticks only the ones that got a lane
TI_REPOS="keep fresh queue back hand"
tis() { local s="$1"; shift; (cd "$TI_TMP" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$TI_TMP" GH_STUB_DIR="$TI_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 \
    HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
tipass() { tis engine tick --no-gh >/dev/null 2>&1; }
tidir() { printf '%s/%s/.git/herdr-graph' "$TI_TMP" "$1"; }
# tiran: the repositories that ran a full tick since the last tiran, in order
tiran() {
    local r f
    for r in $TI_REPOS; do
        f="$(tidir "$r")/ticktime.jsonl"
        [ ! -s "$f" ] || ! jq -e -s 'any(.[]; .scope == "full")' "$f" >/dev/null || printf '%s\n' "$r"
        rm -f "$f"
    done | tr '\n' ' ' | sed 's/ $//'
}
jq -cn --arg d "$TI_TMP/wt-hand" '{agents: {o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "idle", state_change_seq: 1, screen: ""},
    h: {name: "claude-hand", pane_id: "w2:p1", tab_id: "w2:t3", workspace_id: "w2", agent: "claude", agent_status: "working", state_change_seq: 1, cwd: $d, foreground_cwd: $d, screen: ""}}}' >"$TI_TMP/state.json"
tis session set --key pane --value w1:p1 >/dev/null
tis session set --key orchestrator --value graph >/dev/null
mkdir -p "$XDG_STATE_HOME/herdr-graph"
for r in $TI_REPOS; do
    git init -q -b main "$TI_TMP/$r" && git -C "$TI_TMP/$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
    mkdir -p "$(tidir "$r")/closed"
    printf '%s\n' "$TI_TMP/$r" >>"$XDG_STATE_HOME/herdr-graph/repos"
done
git -C "$TI_TMP/hand" worktree add -q -b feat/hand "$TI_TMP/wt-hand" main
HERDR_GRAPH_IN_TICK=1 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$TI_TMP" bash "$PLUGIN/scripts/lane.sh" new --repo "$TI_TMP/back" --lane was --pattern investigate --idea x --owner graph >/dev/null 2>&1
lane_closed_file "$TI_TMP/back" was

echo "== tickidle: a pass over repositories with no open lane =="
tipass
check_eq "never ticked: every repository ticks" "$TI_REPOS" "$(tiran)"
# what the first tick itself wrote (a closed lane's record) may bring one more
tipass; tiran >/dev/null
tipass
check_eq "nothing changed: none ticks" "" "$(tiran)"
check_eq "a pass that names the repository ticks it all the same" "keep" "$(tis engine tick --no-gh --repo "$TI_TMP/keep" >/dev/null 2>&1; tiran)"

echo "== tickidle: a new, a queued, a restored and an adopted lane are ticked by the next pass =="
# HERDR_GRAPH_IN_TICK=1: the write starts no tick of its own, so the pass is what is tested
tiw() { (cd "$TI_TMP" && env -u HERDR_GRAPH_EVENT PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$TI_TMP" GH_STUB_DIR="$TI_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 \
    HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/$1.sh" "${@:2}" 2>&1); }
out="$(tiw lane new --repo "$TI_TMP/fresh" --lane n1 --pattern investigate --idea x --owner graph)"
check "a new lane" "n1" "$out"
git -C "$TI_TMP/queue" branch feat/q1 main
printf 'Do it.\n' >"$TI_TMP/brief.md"
tiw lane new --repo "$TI_TMP/queue" --lane q1 --pattern solo --idea x --gate true --branch feat/q1 --queued --after user --brief "$TI_TMP/brief.md" --path "$TI_TMP/wt-q1" >/dev/null
check_eq "a queued lane" "queued" "$(yq -r .state "$(tidir queue)/q1.yaml")"
out="$(tiw lane restore --repo "$TI_TMP/back" --lane was)"
check "a restored lane" "RESTORED was" "$out"
out="$(tiw adopt --repo "$TI_TMP/hand" --agent claude-hand --idea x --access read --lane look)"
check "an adopted lane" "ADOPTED look" "$out"
tiran >/dev/null
tipass
check_eq "the next pass ticks these four, and not the idle one" "fresh queue back hand" "$(tiran)"
check_eq "their lanes are in the view" "n1 q1 was look" \
    "$(for r in fresh queue back hand; do jq -r '.[] | select(.section != "closed") | .lane' "$(tidir "$r")/view.json"; done | tr '\n' ' ' | sed 's/ $//')"
tipass
check_eq "they tick on every pass while a lane is open" "fresh queue back hand" "$(tiran)"

rm -rf "${TI_TMP:?}"
unset -f tis tipass tidir tiran tiw
