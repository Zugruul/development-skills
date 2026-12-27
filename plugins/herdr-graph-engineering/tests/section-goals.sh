#!/usr/bin/env bash
# section-goals.sh -- sourced by run-tests.sh; do not run standalone.
# Phase goals, part 1 (tests/_goals.sh; parts 2 and 3 are section-goalslife.sh and
# section-goalsstatus.sh): lane.sh keeps one goal for each piece of work on a node (.goals,
# never removed), each gate run keeps its own log, and large lane data never reaches jq as one
# argument.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_goals.sh
. "$HERE/_goals.sh"

echo "== goals: a lane larger than one jq argument =="
onew big
onew small
head -c 140000 /dev/zero | tr '\0' x >"$O_TMP/huge.txt"
HUGE="$O_TMP/huge.txt" yq -i '.idea = load_str(strenv(HUGE)) | .notes = [{"at": "2026-01-01T00:00:00Z", "text": load_str(strenv(HUGE))}]' "$O_DIR/big.yaml"
out="$(og status --json --repo "$O_REPO" 2>&1)"
check "status.sh reads a lane file above 128 KiB" "big small" "$(jq -r '[.[].lane] | sort | join(" ")' <<<"$out" 2>&1)"
out="$(og measure --repo "$O_REPO" 2>&1)"
check "measure.sh reads it" "big" "$out"
check_absent "with no argument error" "Argument list too long" "$out"
out="$(og resume --repo "$O_REPO" 2>&1)"
check "resume.sh keeps the large lane in its block" "lane big " "$out"
check "and the lane beside it" "lane small " "$out"
check_absent "with no argument error there" "Argument list too long" "$out"
og session set --key pane --value w1:p1 >/dev/null 2>&1; og session set --key orchestrator --value graph >/dev/null 2>&1
for l in big small; do og lane set --repo "$O_REPO" --lane "$l" --key owner --value graph >/dev/null; done
og lane ask --person access --repo "$O_REPO" --lane small --node impl --kind agent --text "which one?" >/dev/null
out="$(HERDR_GRAPH_NO_SIGNAL=1 og notify reconcile --session graph --full 2>&1)"; rc=$?
check_rc "the notify.sh event pass takes a large view" 0 "$rc"
check_absent "with no argument error in it" "Argument list too long" "$out"
check "and records the event of the other lane" "small" "$(og notify list --session graph 2>&1)"

echo "== goals: each gate run keeps its own log =="
FAKE="$O_TMP/fake.sh"
# shellcheck disable=SC2016  # the text is the fake script's own
printf '#!/usr/bin/env bash\ncase "$(cat "%s")" in pass) echo "ok   one"; exit 0 ;; *) echo "FAIL two"; exit 1 ;; esac\n' "$O_TMP/mode" >"$FAKE"
printf '{"pane_exec":true}' >"$O_TMP/state.json"
hbq() { jq -r "$1" "$O_DIR/gates/$2/tests.json"; }
gatelane() { onew "$1" solo x "bash $FAKE"; og lane node --repo "$O_REPO" --lane "$1" --node impl --status "done" --result pass >/dev/null; }
gaterun() { printf '%s' "$2" >"$O_TMP/mode"; og gate --repo "$O_REPO" --lane "$1" --node tests --pane "w1:$1" --timeout 20; }
gatelane runs
out1="$(gaterun runs fail)"
log1="$(hbq .log runs)" ref1="$(olf .nodes.tests.ref runs)"
check "the recorded ref is the run's own log" "$log1" "$ref1"
check "the log is named after the run" "gates/runs/tests.$(hbq .run runs).log" "$log1"
check "gate.sh prints it" "log: $log1" "$out1"
og lane retry --repo "$O_REPO" --lane runs --node tests >/dev/null
og lane node --repo "$O_REPO" --lane runs --node impl --status "done" --result pass >/dev/null
sleep 1
gaterun runs pass >/dev/null
log2="$(hbq .log runs)"
check "a second run makes a second log" "2" "$(find "$O_DIR/gates/runs" -name 'tests.*.log' | wc -l | tr -d ' ')"
check "the first run's log keeps its failure" "FAIL two" "$(cat "$log1")"
check "the second run's ref is its log" "$log2" "$(olf .nodes.tests.ref runs)"
# a third run that still runs: the view's reference is its own log, not the second run's (item 8)
og lane retry --repo "$O_REPO" --lane runs --node tests >/dev/null
og lane node --repo "$O_REPO" --lane runs --node tests --status running --note "run 9" >/dev/null
printf 'ok   one\n' >"$O_DIR/gates/runs/tests.9.log"
jq -cn --arg log "$O_DIR/gates/runs/tests.9.log" --arg dir "$O_REPO" --argjson pid "$$" \
    '{lane: "runs", node: "tests", run: "9", pane: "w1:runs", pid: $pid, dir: $dir, log: $log, started: 1, finished: false}' >"$O_DIR/gates/runs/tests.json"
check "a running gate's reference is its own run's log" "$O_DIR/gates/runs/tests.9.log" "$(og status --json --repo "$O_REPO" | jq -r '.[] | select(.lane == "runs") | .nodes[] | select(.node == "tests") | .ref')"
rg() { yq -o=json '.goals' "$O_DIR/runs.yaml" | jq -r "$1"; }
check "each tests goal points to its own run's log" "$log1 $log2" "$(rg '[.[] | select(.node == "tests") | .ref] | join(" ")')"

# a finished run nobody recorded: --wait and --collect take the log from the heartbeat
unrecorded() { # lane, run id
    gatelane "$1"
    og lane node --repo "$O_REPO" --lane "$1" --node tests --status running --note "run $2" >/dev/null
    mkdir -p "$O_DIR/gates/$1"
    printf 'ok   one\n' >"$O_DIR/gates/$1/tests.$2.log"
    jq -cn --arg l "$1" --arg r "$2" --arg log "$O_DIR/gates/$1/tests.$2.log" --arg dir "$O_REPO" \
        '{lane: $l, node: "tests", run: $r, pane: "w1:p7", pid: 999999, dir: $dir, log: $log, started: 1, ended: 5,
          finished: true, exit: 0, ok: 1, fail: 0, failed: [], last: "ok   one", changed: [], recorded: false}' >"$O_DIR/gates/$1/tests.json"
}
for m in wait collect; do
    unrecorded "late-$m" 4242
    og gate --repo "$O_REPO" --lane "late-$m" --node tests "--$m" --timeout 5 >/dev/null
    check "--$m records the heartbeat's log" "gates/late-$m/tests.4242.log" "$(olf .nodes.tests.ref "late-$m")"
    check "and that file exists" "yes" "$([ -f "$(olf .nodes.tests.ref "late-$m")" ] && echo yes || echo no)"
done

# the pane's EXIT line, with no usable heartbeat
gatelane pane1
og lane node --repo "$O_REPO" --lane pane1 --node tests --status running --note "run 7" >/dev/null
mkdir -p "$O_DIR/gates/pane1"; printf 'FAIL x\n' >"$O_DIR/gates/pane1/tests.7.log"
printf '{"panes":{"w1:p8":{"lines":["GATE tests 7 EXIT=2"]}}}' >"$O_TMP/state.json"
og gate --repo "$O_REPO" --lane pane1 --node tests --collect --pane w1:p8 >/dev/null
check "a pane read with a known run and its log records that log" "gates/pane1/tests.7.log" "$(olf .nodes.tests.ref pane1)"
gatelane pane2
og lane node --repo "$O_REPO" --lane pane2 --node tests --status running --note "run 8" >/dev/null
printf '{"panes":{"w1:p8":{"lines":["GATE tests 8 EXIT=0"]}}}' >"$O_TMP/state.json"
og gate --repo "$O_REPO" --lane pane2 --node tests --collect --pane w1:p8 >/dev/null
check "without a log the ref stays empty" "[]" "[$(olf '.nodes.tests.ref // ""' pane2)]"
printf '{"pane_exec":true}' >"$O_TMP/state.json"

# only the newest 20 logs of a node are kept
gatelane many
mkdir -p "$O_DIR/gates/many"
for i in $(seq 101 120); do printf 'old\n' >"$O_DIR/gates/many/tests.$i.log"; touch -t "2020010100$(printf %02d $((i - 100)))" "$O_DIR/gates/many/tests.$i.log"; done
gaterun many pass >/dev/null
check "21 runs leave 20 logs" "20" "$(find "$O_DIR/gates/many" -name 'tests.*.log' | wc -l | tr -d ' ')"
check "the oldest one is gone" "no" "$([ -f "$O_DIR/gates/many/tests.101.log" ] && echo yes || echo no)"
check "the newer one stays" "yes" "$([ -f "$O_DIR/gates/many/tests.102.log" ] && echo yes || echo no)"

echo "== goals: one open goal for each node, closed with its result =="

onew probe
printf 'report one\n' >"$O_TMP/r1.md"
onode probe impl running --goal "Add the limiter" --output "$O_TMP/r1.md" --brief "$O_TMP/b1.md" >/dev/null
check "running opens a goal with its text, source and why" "1 impl given start open" "$(gq probe impl '.[0] | "\(.id) \(.node) \(.source) \(.why) \(if .ended == null then "open" else "closed" end)"')"
check "with its output and brief and a start time" "$O_TMP/r1.md $O_TMP/b1.md true" "$(gq probe impl '.[0] | "\(.output) \(.brief) \(.started != null)"')"
check "and the run that works on it" "$(olf .nodes.impl.run probe)" "$(gq probe impl '.[0].run')"
onode probe impl running >/dev/null
check "running again without --goal keeps the open goal" "1 $(olf .nodes.impl.run probe)" "$(gq probe impl '"\(length) \(.[-1].run)"')"
onode probe impl running --goal "Add the limiter" >/dev/null
check "the same text makes no new entry" "1" "$(gq probe impl length)"
onode probe impl running --brief "$O_TMP/b2.md" >/dev/null
check "--brief alone updates the open goal" "$O_TMP/b2.md" "$(gq probe impl '.[0].brief')"
ol step --lane probe --node impl --name red --result pass >/dev/null
onode probe impl "done" --result pass --ref aaa111 >/dev/null
check "done closes it with the call's result and ref" "pass aaa111 true" "$(gq probe impl '.[0] | "\(.result) \(.ref) \(.ended != null)"')"
check "with the steps of the run" "red" "$(gq probe impl '.[0].steps[0].name')"
check "and the checksum of its report" "$(ghash "$O_TMP/r1.md")" "$(gq probe impl '.[0].output_sum')"
onode probe impl "done" --result pass --ref bbb222 >/dev/null
check "a second done adds no entry and keeps the first ref" "1 aaa111" "$(gq probe impl '"\(length) \(.[0].ref)"')"
onode probe tests running >/dev/null
ofail probe tests --result fail --exit 1 --ref "$O_TMP/log1" >/dev/null
check "a gate gets the default goal" "Gate passes: npm test|default" "$(gq probe tests '.[0] | "\(.text)|\(.source)"')"
check "closed with the log, its checksum and the exit code" "fail $O_TMP/log1 1" "$(gq probe tests '.[0] | "\(.result) \(.ref) \(.exit)"')"
check "the checksum of the ref is kept" "$(ghash "$O_TMP/log1")" "$(gq probe tests '.[0].ref_sum')"
ol retry --lane probe --node tests >/dev/null
check "retry keeps the failed node and its evidence for the target" "tests $O_TMP/log1" "$(olf '.nodes.impl.retry_from | .node + " " + .ref' probe)"
out="$(onode probe impl running 2>&1)"
check "after a retry the target warns that no goal was given" "NO GOAL impl: pass --goal" "$out"
check "the old goal keeps its result and ref" "pass aaa111" "$(gq probe impl '.[0] | "\(.result) \(.ref)"')"
check "the new one says what to fix and why" "Fix what tests reported|retry-default|retry|tests|1" "$(gq probe impl '.[1] | "\(.text)|\(.source)|\(.why)|\(.after)|\(.retry)"')"
check "its from is the failed goal's evidence" "tests $O_TMP/log1 $(ghash "$O_TMP/log1")" "$(gq probe impl '.[1].from | "\(.node) \(.ref) \(.sum)"')"
check "with an empty ref" "[]" "[$(gq probe impl '.[1].ref')]"
check "retry_from is gone" "null" "$(olf .nodes.impl.retry_from probe)"
onode probe impl running --goal "Fix the 2 failing tests" >/dev/null
check "a new goal text replaces the open one" "replaced follow-up" "$(gq probe impl '"\(.[1].result) \(.[2].why)"')"
check "no goal text is ever in the history" "0" "$(olf '[.history[] | select(test("limiter|failing tests|Fix what"))] | length' probe)"

goals_end
