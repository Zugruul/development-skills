#!/usr/bin/env bash
# section-tickdiff.sh -- sourced by run-tests.sh; do not run standalone.
# What a tick prints to the one who ran it (engine.sh tick, src/tickskip.sh skip_seen/skip_shown): a
# pass over all repositories that a reader runs shows each lane's lines once and names the lanes whose
# lines it already showed in one SAME line. A lane with a DO or an ASK line is never in that line: it
# prints on every pass, and its DO lines reach notify.sh.
# --full (HERDR_GRAPH_TICK_FULL=1) prints every lane again; --lane prints its lane whole and records
# nothing; a run whose lines go to /dev/null shows every lane and records nothing, so it hides no line
# from the reader that comes after it. status.sh --text --tokens gives the picture and the sidebar in
# one call.

declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TD_TMP="$(cd "$(mktemp -d)" && pwd -P)"
TD_REPO="$TD_TMP/repo"
git init -q -b main "$TD_REPO" && git -C "$TD_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
jq -cn '{agents: {o: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "idle", state_change_seq: 3, screen: "x"}}}' >"$TD_TMP/state.json"
# an entry stays fresh for the whole section, however slow the machine is: past HERDR_GRAPH_TICK_SKIP_MAX
# (300 s) the lane runs again, and its new lines replace the ones a check put in the entry
tdc() { local s="$1"; shift; (cd "$TD_TMP" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" \
    HERDR_STUB_DIR="$TD_TMP" GH_STUB_DIR="$TD_TMP" \
    HERDR_GRAPH_TICK_SKIP_MAX=86400 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_PUSH_GRACE=0 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
# td_tick: a tick of this repository, with --act (a background tick of the lane new calls must not take it)
td_tick() { tdc engine tick --repo "$TD_REPO" --no-gh --act "$@"; }
# td_shown NAME OUT: yes when OUT prints a line of that lane (the SAME footer names lanes; it is not one)
td_shown() { grep -v '^SAME ' <<<"$2" | grep -qF -- "$1" && echo yes || echo no; }
# td_seen LANE: the key of the lines the last pass that hid something showed for that lane (NONE: none)
td_seen() { local v; v="$(cat "$TD_SEEN/$1.tick.seen" 2>/dev/null)"; [ -n "$v" ] || v="NONE"; printf '%s' "$v"; }
tdc session set --key pane --value w1:p1 >/dev/null 2>&1
tdc session set --key orchestrator --value graph >/dev/null 2>&1
tdc lane new --repo "$TD_REPO" --lane tda --pattern solo --idea x --owner graph --gate true >/dev/null 2>&1
tdc lane new --repo "$TD_REPO" --lane tdb --pattern solo --idea y --owner graph --gate true >/dev/null 2>&1
tdc lane new --repo "$TD_REPO" --lane tdo --pattern solo --idea z --owner graph --gate true >/dev/null 2>&1
# tda and tdb have nothing to do (paused); tdo has a DO line on every tick (it owns no workspace)
for l in tda tdb; do tdc lane pause --repo "$TD_REPO" --lane "$l" --value pause --text quiet >/dev/null 2>&1; done
sleep 2                                    # let the detached ticks of lane new end
TD_DIR="$TD_REPO/.git/herdr-graph"
TD_SEEN="$TD_DIR/.tick-skip"

echo "== tickdiff: a reader's first pass shows every lane =="
out="$(td_tick)"
check_eq "the line of the first lane" "yes" "$(td_shown tda "$out")"
check_eq "the line of the second lane" "yes" "$(td_shown tdb "$out")"
td_do="$(grep '^DO tdo ' <<<"$out")"
check "the DO line of the third lane" "DO tdo start impl" "$td_do"
check_absent "nothing was shown to this reader before, so nothing is hidden" "SAME " "$out"

echo "== tickdiff: the next identical pass hides what its reader saw =="
out="$(td_tick)"
check_eq "one SAME line names both quiet lanes, and only them" "SAME 2 lanes unchanged since their last tick: tda tdb (--full prints their lines)" "$(grep '^SAME ' <<<"$out")"
check_eq "and no line of theirs prints" "no no" "$(td_shown tda "$out") $(td_shown tdb "$out")"

echo "== tickdiff: a lane with a DO or an ASK line is never folded =="
check_eq "its DO line prints on the second identical pass" "$td_do" "$(grep '^DO tdo ' <<<"$out")"
out="$(td_tick)"
check_eq "and on the third" "$td_do" "$(grep '^DO tdo ' <<<"$out")"
check "its pending action stays with notify.sh" "tdo/impl do-start" "$(tdc notify list --session graph 2>&1)"
# the lines of the lane's last run, with a line that asks: the next pass repeats them, read or not
cp "$TD_SEEN/tda.tick" "$TD_TMP/tda.tick"
echo 'ASK tda impl: which colour?' >>"$TD_SEEN/tda.tick"
out="$(td_tick)"
check "an ASK line prints, also when its reader saw it" "ASK tda impl: which colour?" "$out"
check "the lane beside it stays folded" "SAME 1 lane unchanged since their last tick: tdb (--full prints their lines)" "$out"
cp "$TD_TMP/tda.tick" "$TD_SEEN/tda.tick"

echo "== tickdiff: --full prints every lane again =="
out="$(td_tick --full)"
check_eq "the first lane again" "yes" "$(td_shown tda "$out")"
check_eq "the second lane again" "yes" "$(td_shown tdb "$out")"
check_absent "and says no SAME line" "SAME " "$out"
out="$(HERDR_GRAPH_TICK_FULL=1 td_tick)"
check_eq "HERDR_GRAPH_TICK_FULL=1 does the same (a loop, a whole checkout)" "yes" "$(td_shown tda "$out")"
check_absent "with no SAME line either" "SAME " "$out"

echo "== tickdiff: --lane prints its lane whole, and records nothing =="
seen0="$(cat "$TD_SEEN/tda.tick.seen" 2>/dev/null)"
[ -n "$seen0" ] || seen0="NONE"
out="$(tdc engine tick --repo "$TD_REPO" --lane tda --no-gh --act)"
check_eq "its lane's line" "yes" "$(td_shown tda "$out")"
check_absent "one lane has nothing to summarise" "SAME " "$out"
seen1="$(cat "$TD_SEEN/tda.tick.seen" 2>/dev/null)"
[ -n "$seen1" ] || seen1="NONE"
check_eq "it keeps no seen record: a question about one lane may not hide a line from the next reader" "$seen0" "$seen1"

echo "== tickdiff: the lane that changed prints alone =="
tdc lane pause --repo "$TD_REPO" --lane tdb --value resume --text probe >/dev/null 2>&1
sleep 1
out="$(td_tick)"
check_eq "its own line, with what changed" "yes" "$(td_shown tdb "$out")"
check_eq "the unchanged lane prints no line" "no" "$(td_shown tda "$out")"
check "and is named in the SAME line" "SAME 1 lane unchanged since their last tick: tda (--full prints their lines)" "$out"

echo "== tickdiff: a run no one reads hides nothing =="
# the loop's own run, and every script that calls a tick with >/dev/null: it shows every lane as before
# and records nothing, so the reader after it still gets the line that run computed
tdc lane pause --repo "$TD_REPO" --lane tdb --value pause --text probe >/dev/null 2>&1
sleep 1
seen_before="$(td_seen tdb)"
td_tick >/dev/null 2>&1
check_eq "the silent run records nothing: what its reader was shown is still what a reader last saw" \
    "$seen_before" "$(td_seen tdb)"
out="$(td_tick)"
check_eq "the lane whose lines no reader had seen comes back" "yes" "$(td_shown tdb "$out")"
check_eq "and the lane that stayed is named, not printed again" "no" "$(td_shown tda "$out")"
check "with the SAME line naming it" "SAME 1 lane unchanged since their last tick: tda (--full prints their lines)" "$out"

echo "== tickdiff: no temporary file of the pass is left =="
check_eq "no replay file and no output buffer in the lane folder" "" \
    "$(find "$TD_DIR" -maxdepth 1 \( -name '.tick-replay.*' -o -name '.tick-out.*' \) 2>/dev/null)"

echo "== tickdiff: status.sh --text --tokens is one call for the picture and the sidebar =="
# a lane with a live node agent, so the sidebar write has something to write: the node records its agent
# (as the engine does when it starts one) and the stub Herdr knows that agent, in a pane of its own
td_agent="claude-tda-impl"
with_live "$TD_TMP" "$td_agent" tdc lane node --repo "$TD_REPO" --lane tda --node impl --status running --agent "$td_agent" >/dev/null 2>&1
sleep 2                       # the detached tick that write started ends before the agent list is replaced
jq -cn --arg n "$td_agent" '{agents: {o: {name: $n, pane_id: "w4:p1", agent: "claude", agent_status: "working", state_change_seq: 3, screen: "x"}}}' >"$TD_TMP/state.json"
: >"$TD_TMP/calls.log"
out="$(tdc status --text --tokens --repo "$TD_REPO")"
check "the picture of every lane prints" "tda" "$out"
check "the same call wrote the lane into the sidebar" "--token lane=tda" \
    "$(jq -r '[.tokens[]? | .args] | map(select(test("lane=tda"))) | .[0] // "NONE"' "$TD_TMP/state.json")"
check "and the node it belongs to" "--token node=impl" \
    "$(jq -r '[.tokens[]? | .args] | map(select(test("lane=tda"))) | .[0] // "NONE"' "$TD_TMP/state.json")"
: >"$TD_TMP/calls.log"
out="$(tdc status --tokens --repo "$TD_REPO")"
check_eq "alone, --tokens still writes the sidebar and prints nothing" "" "$out"
check "and it wrote it" "true" \
    "$(jq -r '[.tokens[]? | .args] | any(test("lane=tda"))' "$TD_TMP/state.json")"

rm -rf "${TD_TMP:?}"
