#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031  # each runner sets PATH for its own subshell only
# section-engine.sh -- sourced by run-tests.sh; do not run standalone.
# The stored lane state (src/state.sh, lane.sh transition) and the engine that writes it
# (engine.sh tick, migrate, pause): one writer, the state the node facts prove, a one-way
# migration that reads nothing outside the lane file, and view.json.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

E_TMP="$(mktemp -d)"
E_REPO="$E_TMP/repo"
git init -q -b main "$E_REPO" && git -C "$E_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
E_DIR="$E_REPO/.git/herdr-graph"
mkdir -p "$E_TMP/gh"
en() { local s="$1"; shift; (cd "$E_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$E_TMP" GH_STUB_DIR="$E_TMP/gh" NO_COLOR=1 && gh_run "$s" "$@"); }
estate() { yq -r '.state' "$E_DIR/$1.yaml"; }
# the old section (status.sh), as the new states name it: MERGING and WAITING TO MERGE are a
# landable lane when every node finished, else the lane works
eold() {
    en status --json --repo "$E_REPO" | jq -r --arg l "$1" '.[] | select(.lane == $l)
        | if .section == "merge" then "landable"
          elif .section == "merging" then (if all(.nodes[]; .status == "done" or .status == "skipped") then "landable" else "working" end)
          else .section end'
}
eshown() { jq -r --arg l "$1" '.[] | select(.lane == $l) | .section' "$E_DIR/view.json"; }
same() { # name lane: the stored state equals the old section
    check "$1: state equals the old section ($(eold "$2"))" "$(eold "$2")" "$(estate "$2")"
}
enode() { local l="$1" n="$2" s="$3"; shift 3; en lane node --repo "$E_REPO" --lane "$l" --node "$n" --status "$s" "$@" >/dev/null 2>&1; }
echo '{}' >"$E_TMP/state.json"

echo "== engine: a fresh lane has a state =="
en lane new --repo "$E_REPO" --lane pv --pattern preview --idea x --gate true >/dev/null
check "a plan lane starts planning" "planning" "$(estate pv)"
check "its history says nothing was migrated" "" "$(yq -r '.history[] | select(test("migrated"))' "$E_DIR/pv.yaml")"
en lane new --repo "$E_REPO" --lane pa --pattern pair --idea x --gate true >/dev/null
check "another lane starts working" "working" "$(estate pa)"
check "the tick wrote view.json" "working" "$(eshown pa)"
check "the state has its time" "Z" "$(yq -r '.state_since' "$E_DIR/pa.yaml")"

echo "== engine: the state follows each node transition, as the old section did =="
same "preview, new" pv
enode pv plan "done" --result pass; same "plan done" pv
enode pv review "done" --result changes; same "plan review asks changes" pv
# a ready human node: the engine asks the user, so the lane shows needs over its stored state
enode pv review "done" --result pass; check "plan review passes: the stored state, shown needs" "planning needs" "$(estate pv) $(eold pv)"
enode pv approve "done" --result pass; same "approved" pv
check "planning to working: the plan is approved" "working" "$(estate pv)"
check "the move is in the history" "state planning -> working" "$(yq -r '.history[]' "$E_DIR/pv.yaml")"
same "pair, new" pa
enode pa impl "done" --result pass; same "impl done" pa
enode pa tests "done" --result pass; same "gate done" pa
check "working to reviewing" "reviewing" "$(estate pa)"
enode pa review "done" --result changes; same "review asks changes" pa
en lane retry --repo "$E_REPO" --lane pa --node review >/dev/null
same "retried" pa
enode pa impl "done" --result pass; enode pa tests "done" --result pass; enode pa review "done" --result pass; enode pa review-post skipped
same "every node passed" pa
check "reviewing to landable" "landable" "$(estate pa)"
en lane new --repo "$E_REPO" --lane fa --pattern fast --idea x --gate true >/dev/null
enode fa impl "done" --result pass
check "a pr node still to record: working" "working" "$(estate fa)"
en lane new --repo "$E_REPO" --lane rv --pattern review --idea x --input pr=https://github.com/o/r/pull/1 >/dev/null
same "a review lane" rv
enode rv review "done" --result pass; check "a review lane at its approval: the stored state, shown needs" "reviewing needs" "$(estate rv) $(eold rv)"
en lane new --repo "$E_REPO" --lane inv --pattern investigate --idea x >/dev/null
enode inv investigate "done" --result pass --ref report.md
check "a finished report lane is done by its report check" "done" "$(estate inv)"
same "a done report lane" inv

echo "== engine: needs and paused are shown, not stored =="
en lane ask --person access --repo "$E_REPO" --lane pa --text "which name?" >/dev/null
check "an open question: shown needs" "needs" "$(eshown pa)"
check "the state stays" "landable" "$(estate pa)"
check "needs: shown equals the old section" "$(eold pa)" "$(eshown pa)"
en lane answer --repo "$E_REPO" --lane pa --text "b" >/dev/null
check "answered: shown landable" "landable" "$(eshown pa)"
check "a cleanup question is no need" "landable" "$(en lane ask --person access --repo "$E_REPO" --lane pa --kind cleanup --text "Cleanup?" >/dev/null; eshown pa)"
en engine pause --repo "$E_REPO" --lane pa --text "hold it" >/dev/null
check "paused: shown paused" "paused" "$(eshown pa)"
check "the pause is the user's order" "hold it" "$(yq -r '.paused.text' "$E_DIR/pa.yaml")"
en engine resume --repo "$E_REPO" --lane pa >/dev/null
check "resumed" "landable" "$(eshown pa)"

echo "== engine: closed and restored lanes =="
lane_close_fixture en "$E_REPO" inv >/dev/null
check "a closed lane file: closed" "closed" "$(yq -r '.state' "$E_DIR/closed/inv.yaml")"
check "view.json keeps the closed lane" "closed" "$(eshown inv)"
en lane restore --repo "$E_REPO" --lane inv >/dev/null
check "restored: back to done" "done" "$(estate inv)"

echo "== engine: lane.sh transition refuses a move the table has not =="
out="$(en lane transition --repo "$E_REPO" --lane inv --to planning --reason test 2>&1)"; rc=$?
check_rc "lane.sh transition refuses a move outside the engine" 6 "$rc"
out="$(en lane transition --repo "$E_REPO" --lane pa --to closed --reason test 2>&1)"; rc=$?
check_rc "landable to closed is refused" 6 "$rc"
check "with the reason" "BAD MOVE" "$out"
out="$(en lane transition --repo "$E_REPO" --lane pa --to sleeping --reason test 2>&1)"; rc=$?
check_rc "an unknown state is refused" 2 "$rc"

echo "== engine: view.json has node times and its version (the Ink panel) =="
en lane new --repo "$E_REPO" --lane tm --pattern pair --idea x --gate true >/dev/null
enode tm impl running
enode tm impl "done" --result pass
enode tm tests running
en engine tick --repo "$E_REPO" >/dev/null 2>&1
tmnode() { jq -r --arg n "$1" '.[] | select(.lane == "tm") | .nodes[] | select(.node == $n) | "\(.started_at) \(.ended_at)"' "$E_DIR/view.json"; }
impl_start="$(yq -r '[.history[] | select(test(" impl running( |$)"))][-1] | split(" ")[0]' "$E_DIR/tm.yaml")"
impl_end="$(yq -r '[.history[] | select(test(" impl done( |$)"))][-1] | split(" ")[0]' "$E_DIR/tm.yaml")"
check "a done node has the start and end times of its history" "$impl_start $impl_end" "$(tmnode impl)"
check_absent "a done node's times are not null" "null" "$(tmnode impl)"
check "a running node has its start time and no end time" "Z null" "$(tmnode tests)"
check "a node that never ran has no times" "null null" "$(tmnode review)"
check "every entry has view_version 1" "1" "$(jq -r '[.[] | .view_version] | unique | map(tostring) | join(",")' "$E_DIR/view.json")"

echo "== engine: the tick orders lanes by priority, then FIFO =="
en lane set --repo "$E_REPO" --lane fa --key priority --value emergency >/dev/null
check "the emergency lane comes first" "fa" "$(en engine tick --repo "$E_REPO" | head -1 | awk '{print $2}')"
check "a repeated tick moves nothing" "" "$(en engine tick --repo "$E_REPO" | grep '^DID')"

echo "== engine: test_migrate_no_reads =="
M_REPO="$E_TMP/mrepo"
git init -q -b main "$M_REPO" && git -C "$M_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
M_DIR="$M_REPO/.git/herdr-graph"
mkdir -p "$M_DIR/closed" "$E_TMP/mstub"
# old shapes (fc0de3d1): no state; status open|done|closed; cleanup; merged_early
old() { # name status cleanup nodes-json [extra-json]
    jq -cn --arg l "$1" --arg s "$2" --arg c "$3" --argjson n "$4" --argjson x "${5:-"{}"}" '
        {lane: $l, repo: "/x", idea: "x", status: $s, pattern: "pair", pattern_from: "plugin", gate: "true", branch: "b-\($l)",
         created: "2026-01-01T00:00:00Z", graph: {impl: {agent: "implementer"}, tests: {gate: "true", needs: ["impl"]}, review: {agent: "reviewer", needs: ["tests"]}},
         nodes: $n, question: "", questions: [], history: ["2026-01-01T00:00:00Z lane created"],
         agents: {"claude-\($l)": {node: "impl", kind: "claude", session: "s1", cwd: "/x"}}}
        + (if $c != "" then {cleanup: $c} else {} end) + $x' | yq -p=json -o=yaml -P '.'
}
W='{"status":"waiting"}' D='{"status":"done","result":"pass"}'
old o-work open "" "{\"impl\":{\"status\":\"running\",\"agent\":\"claude-o-work\"},\"tests\":$W,\"review\":$W}" >"$M_DIR/o-work.yaml"
old o-rev open "" "{\"impl\":$D,\"tests\":$D,\"review\":{\"status\":\"running\"}}" '{"merged_early":"https://github.com/o/r/pull/9"}' >"$M_DIR/o-rev.yaml"
old o-land open "" "{\"impl\":$D,\"tests\":$D,\"review\":$D}" >"$M_DIR/o-land.yaml"
old o-done "done" confirmed "{\"impl\":$D,\"tests\":$D,\"review\":$D}" >"$M_DIR/o-done.yaml"
old o-kept "done" declined "{\"impl\":$D,\"tests\":$D,\"review\":$D}" >"$M_DIR/o-kept.yaml"
old o-closed closed confirmed "{\"impl\":$D,\"tests\":$D,\"review\":$D}" >"$M_DIR/closed/o-closed.yaml"
printf 'lane: bad\n  nodes: [\n' >"$M_DIR/o-bad.yaml"
# every gh and herdr call fails, and is logged
mkdir -p "$E_TMP/failbin"
# shellcheck disable=SC2016  # the stub expands them
printf '#!/bin/sh\necho "$0 $*" >>"%s/calls.log"\nexit 1\n' "$E_TMP/mstub" >"$E_TMP/failbin/gh"
cp "$E_TMP/failbin/gh" "$E_TMP/failbin/herdr"
chmod +x "$E_TMP/failbin/gh" "$E_TMP/failbin/herdr"
mig() { (cd "$M_REPO" && env -u HERDR_GRAPH_IN_TICK PATH="$E_TMP/failbin:$PATH" bash "$PLUGIN/scripts/engine.sh" "$@"); }
mig migrate --repo "$M_REPO" >"$E_TMP/mig.out" 2>&1
check "migrate: zero gh and herdr calls" "0" "$(cat "$E_TMP/mstub/calls.log" 2>/dev/null | wc -l | tr -d ' ')"
mst() { yq -r '.state' "$M_DIR/$1.yaml"; }
check "a running implementer: working" "working" "$(mst o-work)"
check "a running review: reviewing" "reviewing" "$(mst o-rev)"
check "every node passed: landable" "landable" "$(mst o-land)"
check "status done: done" "done" "$(mst o-done)"
check "cleanup confirmed: the close permission is recorded" "migrated" "$(yq -r '.close_permission.by' "$M_DIR/o-done.yaml")"
check "cleanup declined: paused, kept by the user" "kept by the user" "$(yq -r '.paused.text' "$M_DIR/o-kept.yaml")"
check "merged_early is dropped" "null" "$(yq -r '.merged_early' "$M_DIR/o-rev.yaml")"
check "a closed old file: closed" "closed" "$(yq -r '.state' "$M_DIR/closed/o-closed.yaml")"
check "the history says what was migrated" "state migrated: open -> working" "$(yq -r '.history[]' "$M_DIR/o-work.yaml")"
before="$(cat "$M_DIR"/*.yaml | cksum)"
mig migrate --repo "$M_REPO" >/dev/null 2>&1
check "a second migrate changes nothing" "$before" "$(cat "$M_DIR"/*.yaml | cksum)"
mig tick --repo "$M_REPO" >/dev/null 2>&1
check "a bad file is shown as not migrated" "not migrated:" "$(jq -r '.[] | select(.lane == "o-bad") | .error' "$M_DIR/view.json")"
check "status.sh shows it" "NOT MIGRATED" "$(cd "$M_REPO" && PATH="$E_TMP/failbin:$PATH" bash "$PLUGIN/scripts/status.sh" --text --cached --repo "$M_REPO")"
check "migrate removed the old status key" "null" "$(yq -r '.status' "$M_DIR/o-work.yaml")"
check "grep: no script writes the old status key" "" "$(grep -nE '\.status = \"(open|done|closed)\"' "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh)"
check "the kept lane stays done and paused after ticks" "done paused" "$(mig tick --repo "$M_REPO" >/dev/null 2>&1; mst o-kept) $(jq -r '.[] | select(.lane == "o-kept") | if .paused != null then "paused" else "not paused" end' "$M_DIR/view.json")"
check "grep: engine.sh migrate and lane.sh migrate call no gh or herdr" "" "$(sed -n '/^migrate)/,/;;$/p' "$PLUGIN/scripts/engine.sh" "$PLUGIN/scripts/lane.sh" | grep -E '\b(gh|herdr) ')"

rm -rf "$E_TMP"

echo "== engine: readers read view.json; panel speed =="
P_REPO="$E_TMP/prepo"
git init -q -b main "$P_REPO" && git -C "$P_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
P_DIR="$P_REPO/.git/herdr-graph"
mkdir -p "$P_DIR"
# 50 lanes written directly (as an old plugin left them), then one tick migrates and views them
for i in $(seq 1 50); do
    old "l$i" open "" "{\"impl\":$D,\"tests\":$W,\"review\":$W}" >"$P_DIR/l$i.yaml"
done
pv() { (cd "$P_REPO" && env -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$E_TMP/failbin:$PATH" HERDR_STUB_DIR="$E_TMP" bash "$PLUGIN/scripts/$1.sh" "${@:2}"); }
pv engine tick --repo "$P_REPO" >/dev/null 2>&1
check "view.json holds the 50 lanes" "50" "$(jq length "$P_DIR/view.json")"
: >"$E_TMP/mstub/calls.log"
start="$(date +%s%N)"
out="$(pv status --text --cached --repo "$P_REPO")"
ms=$((($(date +%s%N) - start) / 1000000))
check "a cached read shows every lane" "WORKING (50)" "$out"
check "a cached read makes no gh call" "" "$(grep -c '/gh ' "$E_TMP/mstub/calls.log" | grep -v '^0$')"
check "a cached read of 50 lanes takes under 300 ms (took $ms ms)" "yes" "$([ "$ms" -lt 300 ] && echo yes)"
check "status.sh derives nothing: no stage, merged or section code" "" "$(grep -nE 'STAGE_JQ|MERGED_JQ|def stage|own_merged' "$PLUGIN/scripts/status.sh")"
check "src/stage.sh and src/merged.sh are gone" "00" "$([ -e "$PLUGIN/scripts/src/stage.sh" ] && echo 1 || echo 0)$([ -e "$PLUGIN/scripts/src/merged.sh" ] && echo 1 || echo 0)"
# the 50-lane tick hands work to detached jobs (a tick past its budget or round, the standup archive
# run of the day): stop them before the section ends (run-tests.sh: LEFTOVER)
stop_loops "$P_REPO"
check_eq "no detached tick or standup archive run of the 50 lanes is left" "" "$(loop_pids "$P_REPO")"
