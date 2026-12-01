#!/usr/bin/env bash
# section-goals.sh -- sourced by run-tests.sh; do not run standalone.
# Phase goals: lane.sh keeps one goal for each piece of work on a node (.goals, never
# removed), status.sh summarizes the current or last one, each gate run keeps its own log,
# and large lane data never reaches jq as one argument.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

O_TMP="$(mktemp -d)"
O_REPO="$O_TMP/repo"
git init -q -b main "$O_REPO" && git -C "$O_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
export XDG_CONFIG_HOME="$O_TMP/config"
og() { local s="$1"; shift; (cd "$O_REPO" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$O_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 NO_COLOR=1 HERDR_GRAPH_INTERVAL=0.2 bash "$PLUGIN/scripts/$s.sh" "$@"); }
printf '{}' >"$O_TMP/state.json"
: >"$O_TMP/calls.log"
O_DIR="$(git -C "$O_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
onew() { og lane new --repo "$O_REPO" --lane "$1" --pattern "${2:-solo}" --idea "${3:-add a limiter}" --gate "${4:-npm test}" >/dev/null; }
olf() { yq -r "$1" "$O_DIR/$2.yaml"; }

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
og lane ask --repo "$O_REPO" --lane small --node impl --kind agent --text "which one?" >/dev/null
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
ol() { og lane "$@" --repo "$O_REPO"; }
onode() { ol node --lane "$1" --node "$2" --status "$3" "${@:4}"; }
# the goals of a node, then one jq program over them
gq() { yq -o=json '.' "$O_DIR/$1.yaml" | jq -r --arg n "$2" "[(.goals // [])[] | select(.node == \$n)] | $3"; }
ghash() { cksum <"$1" | tr -s ' ' | sed 's/^ //; s/ $//'; }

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
printf 'FAIL x\n' >"$O_TMP/log1"
onode probe tests failed --result fail --exit 1 --ref "$O_TMP/log1" >/dev/null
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

echo "== goals: how a goal closes =="
onew life pair
onode life impl running --goal "one" >/dev/null
onode life impl blocked >/dev/null
check "blocked keeps the goal open" "true" "$(gq life impl '.[0].ended == null')"
onode life impl waiting >/dev/null
check "waiting closes it as stopped" "stopped" "$(gq life impl '.[0].result')"
onode life impl "done" >/dev/null
check "done with no open goal after a stop adds one closed entry" "2 pass rerun true" "$(gq life impl '"\(length) \(.[1].result) \(.[1].why) \(.[1].started == null)"')"
onode life tests failed >/dev/null
check "failed with no result and no goal adds a fail entry" "fail default" "$(gq life tests '.[0] | "\(.result) \(.source)"')"
onode life tests failed --exit 3 >/dev/null
check "a second failed updates only what the call gives" "1 fail 3" "$(gq life tests '"\(length) \(.[0].result) \(.[0].exit)"')"
onode life tests failed --ref "$O_TMP/log1" >/dev/null
check "and fills an empty ref" "$O_TMP/log1" "$(gq life tests '.[0].ref')"
onode life review skipped >/dev/null
check "skipped adds no entry" "0" "$(gq life review length)"
onode life review running --goal "look" >/dev/null
onode life review skipped >/dev/null
check "skipped closes an open one" "true" "$(gq life review '.[0].ended != null')"

onew asks pair
out="$(ol ask --lane asks --node impl --kind agent --text "which lib?" 2>&1)"
check "an agent question opens no goal" "0" "$(gq asks impl length)"
onode asks impl running --goal "g" >/dev/null
ol ask --lane asks --node impl --kind agent --text "which lib?" >/dev/null
ol ask --lane asks --kind human --text "free question" >/dev/null
check "and keeps an open one" "true" "$(gq asks impl '(length == 1) and .[0].ended == null')"
ol answer --lane asks --id 3 --text yes >/dev/null
ol answer --lane asks --id 2 --text y >/dev/null
ol answer --lane asks --id 1 --text y >/dev/null
check "an answer that leaves the agent node waiting closes its goal as stopped" "stopped" "$(gq asks impl '.[0].result')"
printf 'when: "x"\nnodes:\n  approve: {human: "OK?"}\ndone: [report]\n' >"$O_TMP/human.yaml"
hnew() { og lane new --repo "$O_REPO" --lane "$1" --pattern-file "$O_TMP/human.yaml" --idea x >/dev/null; }
hnew hum
ol ask --lane hum --node approve --kind human --text "Approve the plan?" >/dev/null
check "a human question opens the human goal" "Approve the plan?|default|true|1" "$(gq hum approve '"\(.[0].text)|\(.[0].source)|\(.[0].started != null)|\(length)"')"
ol answer --lane hum --text yes >/dev/null
check "the answer keeps it open" "true" "$(gq hum approve '.[0].ended == null')"
ol withdraw --lane hum --kind cleanup >/dev/null
check "withdraw changes no goal" "true" "$(gq hum approve '(length == 1) and .[0].ended == null')"
onode hum approve "done" --result pass >/dev/null
check "yes: exactly one approve entry, with its start" "1 pass true" "$(gq hum approve '"\(length) \(.[0].result) \(.[0].started != null)"')"
hnew hum2
ol ask --lane hum2 --node approve --kind human --text "Approve?" >/dev/null
ol answer --lane hum2 --text no >/dev/null
onode hum2 approve failed --result fail >/dev/null
check "no: exactly one entry, result fail" "1 fail" "$(gq hum2 approve '"\(length) \(.[0].result)"')"

onew gone pair
onode gone impl running --goal "keep me" >/dev/null
start="$(gq gone impl '.[0].started')"
lane_close_fixture og "$O_REPO" gone >/dev/null
check "close closes the open goals and marks them" "closed true" "$(yq -o=json '.' "$O_DIR/closed/gone.yaml" | jq -r '.goals[0] | "\(.result) \(.closed_with_lane)"')"
ol restore --lane gone >/dev/null
check "restore opens exactly those again, with the same start" "true  $start null" "$(gq gone impl '.[0] | "\(.ended == null) \(.result) \(.started) \(.closed_with_lane)"')"

echo "== goals: why, and the options =="
onew why pair
onode why impl running --goal a --why user >/dev/null
check "--why is kept" "user" "$(gq why impl '.[0].why')"
onode why impl running --goal b --why finding --from https://example.org/review >/dev/null
check "a URL is a from with no checksum and no node" "finding https://example.org/review||" "$(gq why impl '.[1] | "\(.why) \(.from.ref)|\(.from.sum)|\(.from.node)"')"
onode why impl "done" >/dev/null
onode why impl running --goal c >/dev/null
check "run again after done: rerun" "rerun" "$(gq why impl '.[2].why')"
bad() { out="$("$@" 2>&1)"; echo "$?"; }
sum="$(cksum <"$O_DIR/why.yaml")"
check "--goal with done is refused" "2" "$(bad onode why impl "done" --goal x)"
check "--why without --goal is refused" "2" "$(bad onode why impl running --why user)"
check "--why must be a known word" "2" "$(bad onode why impl running --goal x --why retry)"
check "--brief with waiting is refused" "2" "$(bad onode why impl waiting --brief /x)"
long="$(head -c 161 /dev/zero | tr '\0' y)"
check "a goal over 160 characters is refused" "2" "$(bad onode why impl running --goal "$long")"
check "a goal of two lines is refused" "2" "$(bad onode why impl running --goal "$(printf 'a\nb')")"
check "a goal with a secret is refused" "2" "$(bad onode why impl running --goal "use token=abc")"
check "a --from over 1024 characters is refused" "2" "$(bad onode why impl running --from "$(head -c 1025 /dev/zero | tr '\0' y)")"
check "a --from with a secret is refused" "2" "$(bad onode why impl running --from "password=hunter2")"
check "a refused call changes nothing" "$sum" "$(cksum <"$O_DIR/why.yaml")"
check "a 400-character --from works" "0" "$(bad onode why impl running --from "/$(head -c 400 /dev/zero | tr '\0' p)")"
check "--output stays valid with every status" "0" "$(bad onode why impl blocked --output /tmp/o.md)"

echo "== goals: default texts never fail a call =="
cat >"$O_TMP/multi.yaml" <<'YAML'
when: "x"
nodes:
  impl: {agent: implementer, brief: "{idea}"}
  tests: {gate: "{gate}", needs: [impl], retry: {to: impl, max: 2}}
  ok: {human: "Ship it?", needs: [tests]}
  pr: {pr: draft, needs: [ok]}
done: [{gate: tests}]
YAML
mnew() { og lane new --repo "$O_REPO" --lane "$1" --pattern-file "$O_TMP/multi.yaml" --idea "$2" --gate "$3" "${@:4}" >/dev/null; }
mnew dflt "$(printf 'first line\nsecond %s' "$(head -c 500 /dev/zero | tr '\0' z)")" "$(printf 'echo one\necho %s' "$(head -c 500 /dev/zero | tr '\0' q)")"
out="$(onode dflt impl running 2>&1)"
check "a long multi-line brief becomes one line of 160 characters" "160 false" "$(gq dflt impl '.[0].text | "\(length) \(test("\n"))"')"
check "it warns for a pattern default" "NO GOAL impl: pass --goal" "$out"
onode dflt tests running >/dev/null
check "a long gate command is cut too" "160 true" "$(gq dflt tests '.[0].text | "\(length) \(startswith("Gate passes: echo one echo"))"')"
onode dflt pr "done" --result pass --ref https://github.com/o/r/pull/1 >/dev/null
check "a pr node says what the pull request holds" "The draft pull request holds this branch" "$(gq dflt pr '.[0].text')"
mnew secret "the token: abc123 idea" "deploy token=abc123" --gate-unchecked  # the secret in the gate text is the point, not the command
out="$(onode secret impl running 2>&1)"; rc=$?
check_rc "a secret in the source never fails the call" 0 "$rc"
onode secret tests running >/dev/null
check "and is not shown" "Gate passes: (command not shown)|Do the impl node" "$(gq secret tests '.[0].text')|$(gq secret impl '.[0].text')"
check_absent "nor stored in a goal" "abc123" "$(yq -o=json '.goals' "$O_DIR/secret.yaml")"

echo "== goals: adopt keeps working =="
st_adopt() { jq -cn --arg d "$O_REPO" '{agents: {a: {name: "claude-x", pane_id: "w1:p9", agent: "claude", agent_status: "working", state_change_seq: 1, cwd: $d, foreground_cwd: $d, screen: ""}}}' >"$O_TMP/state.json"; }
st_adopt
for n in 1 2; do
    idea="$(printf 'line one\nline two')"; [ "$n" = 1 ] || idea="use token: abc to deploy"
    out="$(og adopt --repo "$O_REPO" --lane "adopted-$n" --idea "$idea" --agent claude-x --access read 2>&1)"; rc=$?
    check_rc "adopt.sh with a hard idea $n exits 0" 0 "$rc"
    check "and work is running with one goal" "running 1" "$(olf .nodes.work.status "adopted-$n") $(gq "adopted-$n" work length)"
    lane_close_fixture og "$O_REPO" "adopted-$n" >/dev/null
done
printf '{}' >"$O_TMP/state.json"

echo "== goals: retry =="
onew rt pair
onode rt impl "done" --ref a1 >/dev/null
onode rt tests failed --ref "$O_TMP/log1" >/dev/null
ol retry --lane rt --node tests >/dev/null
onode rt impl "done" >/dev/null
onode rt tests failed >/dev/null
ol retry --lane rt --node tests >/dev/null
check "a failure with no ref does not reuse an older ref" "[]" "[$(olf '.nodes.impl.retry_from.ref' rt)]"
onode rt impl running --from /path/summary.md >/dev/null
check "--from without --goal keeps the default and the failed node" "Fix what tests reported|tests||/path/summary.md" "$(gq rt impl '.[-1] | "\(.text)|\(.after)|\(.from.node)|\(.from.ref)"')"
printf 'the report\n' >"$O_TMP/report.md"
onew rt2 pair
onode rt2 impl "done" >/dev/null
onode rt2 tests "done" >/dev/null
onode rt2 review running --goal "review" --output "$O_TMP/report.md" >/dev/null
onode rt2 review "done" --result changes >/dev/null
ol retry --lane rt2 --node review >/dev/null
check "with no ref, retry uses the report" "$O_TMP/report.md $(ghash "$O_TMP/report.md")" "$(olf '.nodes.impl.retry_from | .ref + " " + .sum' rt2)"
onode rt2 impl running --goal "fix" --from "$O_TMP/report.md" >/dev/null
check "--from equal to retry_from keeps its node" "review" "$(gq rt2 impl '.[-1].from.node')"
onew rt3 pair
onode rt3 impl "done" >/dev/null
onode rt3 tests failed >/dev/null
onode rt3 review running --goal r >/dev/null
ol retry --lane rt3 --node tests >/dev/null
check "a running node that needs the target is reset" "reset" "$(gq rt3 review '.[0].result')"
check "and the failed goal keeps its result" "fail" "$(gq rt3 tests '.[0].result')"
onode rt3 impl "done" >/dev/null
check "recording the target drops a pending retry_from, and keeps after in the added entry" "null tests" "$(olf .nodes.impl.retry_from rt3) $(gq rt3 impl '.[-1].after')"
onew rt4 pair
yq -i '.graph.tests.retry.max = 3' "$O_DIR/rt4.yaml"  # the lane sets a limit; no pattern does (G.7)
for i in 1 2 3; do onode rt4 impl "done" >/dev/null; onode rt4 tests failed >/dev/null; ol retry --lane rt4 --node tests >/dev/null; done
onode rt4 impl "done" >/dev/null; onode rt4 tests failed >/dev/null
before="$(yq -o=json '.goals' "$O_DIR/rt4.yaml")"
ol retry --lane rt4 --node tests >/dev/null 2>&1; rc=$?
check_rc "the limit refuses the retry" 7 "$rc"
check "and changes no goal and sets no retry_from" "same null" "$([ "$before" = "$(yq -o=json '.goals' "$O_DIR/rt4.yaml")" ] && echo same) $(olf .nodes.impl.retry_from rt4)"

echo "== goals: one report for each goal =="
onew rep pair
printf 'one\n' >"$O_TMP/o1.md"
onode rep impl running --goal first --output "$O_TMP/o1.md" >/dev/null
onode rep impl running --goal second >/dev/null
check "a new goal does not take an older goal's report" "$O_TMP/o1.md|" "$(gq rep impl '"\(.[0].output)|\(.[1].output)"')"
check "a replaced goal keeps its own report and checksum" "replaced $(ghash "$O_TMP/o1.md")" "$(gq rep impl '"\(.[0].result) \(.[0].output_sum)"')"
onode rep impl running --output "$O_TMP/o2.md" >/dev/null
printf 'two\n' >"$O_TMP/o2.md"
onode rep impl failed >/dev/null
check "--output on a kept goal updates it; a failure keeps its report" "$O_TMP/o2.md $(ghash "$O_TMP/o2.md")" "$(gq rep impl '"\(.[1].output) \(.[1].output_sum)"')"

echo "== goals: status.sh gives one small summary, never the history =="
sj() { og status --json --repo "$O_REPO" 2>/dev/null; }
sg() { sj | jq -c --arg l "$1" '.[] | select(.lane == $l) | .goal'; }
line() { sg "$1" | jq -r 'if . == null then "none" else "\(.state) \(.node) \(.text) \(.result)" end'; }
onew v pair
check "a lane made before goals has none" "null" "$(sg v)"
onode v impl running --goal "Make it work" >/dev/null
check "the current goal is the running node's" "current impl Make it work " "$(line v)"
check "with its start, retry count, no limit and no more" "true 0 0 0 false" "$(sg v | jq -r '"\(.started != null) \(.retry) \(.max) \(.more) \(.answered)"')"
check "the view carries no goal history" "false" "$(sj | jq 'any(.[]; has("goals"))')"
check "nor a goal for each node" "false" "$(sj | jq 'any(.[].nodes[]; has("goal"))')"
onode v impl "done" >/dev/null
check "between two good steps there is no line" "none" "$(line v)"
onode v tests running >/dev/null
onode v tests failed --ref "$O_TMP/log1" >/dev/null
check "a failed node shows its last goal and result" "last tests Gate passes: npm test fail" "$(line v)"
ol retry --lane v --node tests >/dev/null
check "after retry, before the target runs, the failure stays visible" "last tests Gate passes: npm test fail" "$(line v)"
onode v impl running --goal "Fix it" >/dev/null
check "an open goal comes first, with the retry count" "current impl Fix it  1" "$(line v) $(sg v | jq .retry)"
onode v impl "done" >/dev/null; onode v tests "done" >/dev/null
onode v review running --goal "Check it" >/dev/null
onode v review "done" --result changes >/dev/null
check "a reviewer asking for changes shows that goal" "last review Check it changes" "$(line v)"

onew stop pair
onode stop impl running --goal "go on" >/dev/null
onode stop impl waiting >/dev/null
check "a stopped goal shows as stopped" "last impl go on stopped" "$(line stop)"

onew lim pair
for i in 1 2 3; do onode lim impl "done" >/dev/null; onode lim tests failed >/dev/null; ol retry --lane lim --node tests >/dev/null; done
onode lim impl "done" >/dev/null; onode lim tests failed >/dev/null; ol retry --lane lim --node tests >/dev/null 2>&1
check "at the retry limit the failed goal shows" "last tests Gate passes: npm test fail" "$(line lim)"
printf 'when: "x"\nnodes:\n  a: {agent: implementer, brief: "{idea}"}\n  t: {gate: "{gate}", needs: [a], retry: {to: a, max: 1}}\n  b: {agent: implementer, brief: "{idea}"}\ndone: [report]\n' >"$O_TMP/par.yaml"
og lane new --repo "$O_REPO" --lane par --pattern-file "$O_TMP/par.yaml" --idea x --gate true >/dev/null
onode par a "done" >/dev/null; onode par t failed >/dev/null; ol retry --lane par --node t >/dev/null
onode par a "done" >/dev/null; onode par t failed >/dev/null; ol retry --lane par --node t >/dev/null 2>&1
onode par b running --goal "other branch" >/dev/null
check "an open goal on another branch comes first" "current b other branch " "$(line par)"
sleep 1
onode par b "done" >/dev/null
check "a later pass on another branch does not hide the retry limit's failure" "last t Gate passes: true fail" "$(line par)"

printf 'when: "x"\nnodes:\n  a: {agent: implementer, brief: "{idea}"}\n  t: {gate: "{gate}", needs: [a], retry: {to: a, max: 3}}\n  c: {agent: reviewer, needs: [a], brief: "{idea}"}\n  d: {agent: implementer, brief: "{idea}"}\ndone: [report]\n' >"$O_TMP/par2.yaml"
og lane new --repo "$O_REPO" --lane par2 --pattern-file "$O_TMP/par2.yaml" --idea x --gate true >/dev/null
onode par2 a "done" >/dev/null
onode par2 c running --goal "beside" >/dev/null
onode par2 d running --goal "outside" >/dev/null
check "two open goals: the first in graph order, plus one more" "current c beside  1" "$(line par2) $(sg par2 | jq .more)"
onode par2 t failed >/dev/null
ol retry --lane par2 --node t >/dev/null
check "a node outside the reset set keeps its goal" "current d outside " "$(line par2)"
onode par2 d waiting >/dev/null
onode par2 d "done" >/dev/null
check "a reset goal does not hide the failure" "last t Gate passes: true fail" "$(line par2)"

hnew hq
ol ask --lane hq --node approve --kind human --text "OK to go?" >/dev/null
check "a human node whose goal is the open question has no line" "null" "$(sg hq)"
ol answer --lane hq --text yes >/dev/null
check "answered, not yet recorded" "current approve true" "$(sg hq | jq -r '"\(.state) \(.node) \(.answered)"')"
onode hq approve "done" >/dev/null
lane_done "$O_DIR/hq.yaml"
check "a done lane has no goal" "null" "$(sg hq)"
lane_close_fixture og "$O_REPO" hq >/dev/null
check "a closed one neither" "null" "$(sg hq)"

out="$(og status --text --repo "$O_REPO")"
check "status --text shows the current goal" "goal: d: outside" "$(onode par2 d running --goal outside >/dev/null; og status --text --repo "$O_REPO")"
check "and the last one with its result" "last goal tests: Gate passes: npm test · fail" "$out"
out="$(og resume --repo "$O_REPO" 2>/dev/null)"
check "resume.sh shows each open goal from the lane file" "  goal: d (open): outside" "$out"

echo "== goals: the panel's goal line =="
P_REPO="$O_TMP/prepo"
git init -q -b main "$P_REPO" && git -C "$P_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
PD="$(git -C "$P_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
pp() { local s="$1"; shift; (cd "$P_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID XDG_STATE_HOME="$O_TMP/pstate" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$O_TMP" HERDR_ENV=1 NO_COLOR="${PP_COLOR-1}" bash "$PLUGIN/scripts/$s.sh" "$@"); }
pn() { pp lane node --repo "$P_REPO" --lane "$1" --node "$2" --status "$3" "${@:4}" >/dev/null 2>&1; }
pframe() { pp panel --frame --width "$@"; }
pp lane new --repo "$P_REPO" --lane checkout-retry --pattern pair --idea x --gate "npm test" >/dev/null
pn checkout-retry impl running --goal "Fix the 2 failing panel tests of the checkout flow, keep the old ones green and document the new flag"
# started 12 minutes ago
ago="$(date -u -d '12 minutes ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-12M +%Y-%m-%dT%H:%M:%SZ)"
A="$ago" yq -i '.goals[0].started = strenv(A)' "$PD/checkout-retry.yaml"
# the panel reads view.json as it is: the loop's tick (here status.sh) brings in a change made by hand
pp status --json --repo "$P_REPO" >/dev/null
out="$(pframe 60)"
check "the goal line shows the node and the goal" "◎ impl: Fix the 2 failing panel tests" "$out"
check "and its age at the end" "· 12m" "$out"
# the goal line's rows, and the same as one line without the tree characters
gl() { awk '/◎/ {on=1} on && /impl ⟳/ {exit} on' <<<"$1"; }
# shellcheck disable=SC2001  # a class of multibyte characters
flat() { sed -e 's/[├└│›]/ /g' <<<"$1" | awk '{$1 = $1; printf "%s ", $0}'; }
for w in 28 40 60; do
    out="$(pframe "$w")"
    check "at $w columns the line takes two rows at most" "ok" "$([ "$(gl "$out" | grep -c .)" -le 2 ] && echo ok)"
    check "at $w columns the cut text ends with an ellipsis and keeps its end" "… · 12m" "$(flat "$(gl "$out")")"
    check "at $w columns no row of the goal is wider than the pane" "ok" "$(gl "$out" | jq -Rn --argjson w "$w" 'if ([inputs | length] | max) <= $w then "ok" else "wide" end' -r)"
done
pn checkout-retry impl "done"; pn checkout-retry tests running
pn checkout-retry tests failed --ref /tmp/x.log
out="$(pframe 60)"
check "after a failure, the last goal and its result" "◎ last tests: Gate passes: npm test · fail" "$out"
pp lane retry --repo "$P_REPO" --lane checkout-retry --node tests >/dev/null
pn checkout-retry impl running --goal "Fix it"
check "with the retry count" "(retry 1)" "$(pframe 60)"
pn checkout-retry impl "done"; pn checkout-retry tests "done"
check_absent "no line between two good steps" "◎" "$(pframe 60)"
pp lane new --repo "$P_REPO" --lane old-lane --pattern investigate --idea y >/dev/null
check_absent "a lane made before goals has no line" "◎" "$(pframe 60)"
pp lane new --repo "$P_REPO" --lane two --pattern-file "$O_TMP/par2.yaml" --idea y --gate true >/dev/null
pn two a "done"; pn two c running --goal "first"; pn two d running --goal "second"
check "two open goals add +1 more" "+1 more" "$(pframe 60)"
check "also when the pane is narrow" "+1 more" "$(flat "$(pframe 28)")"
check_absent "without colour there is no escape code" $'\033' "$(pframe 60)"
check "with colour: a yellow mark, a grey node, the text in the normal colour" "$(printf '\033[38;2;210;153;34m\342\227\216\033[39m\033[38;2;139;148;158m c: \033[39mfirst')" "$(PP_COLOR='' pframe 60)"

click() { printf '\033[<0;%s;%sM\033[<0;%s;%sm' "$1" "$2" "$1" "$2"; }
rowof() { grep -n -- "$2" <<<"$1" | head -1 | cut -d: -f1; }
out="$(pframe 60)"
folded="$( { click 2 "$(rowof "$out" '▾ two')"; } | pframe 60 --feed)"
check "folding the selected lane keeps its goal on one row (D3)" "◎ c: first" "$folded"
check_absent "with only that row" "second" "$folded"
other="$(rowof "$folded" 'old-lane')"
check_absent "selecting another lane takes it away" "◎ c: first" "$( { click 2 "$(rowof "$out" '▾ two')"; click 8 "$other"; } | pframe 60 --feed)"

out="$(pframe 60)"
row="$(rowof "$out" '◎ c: first')"
lrow="$(rowof "$out" '▾ two')"
gview="$( { click 8 "$row"; } | pframe 60 --feed)"
check "a click on the goal line opens the goals tab" "‹goals›" "$gview"
check "of its lane" "two · custom" "$gview"
# the pause makes the lone Esc an Esc: no byte follows it
back="$( { click 8 "$row"; printf '\033'; sleep 2; } | pframe 60 --feed)"
check "closing it leaves the goal line selected" "›" "$(grep '◎ c: first' <<<"$back")"
folded="$( { click 2 "$lrow"; } | pframe 60 --feed)"
check "the goal line of a folded lane opens it too" "‹goals›" "$( { click 2 "$lrow"; click 8 "$(rowof "$folded" '◎ c: first')"; } | pframe 60 --feed)"

out="$(printf 'G' | pframe 60 --feed)"
check "Shift+G before any click only says to click a lane" "click a lane first" "$out"
check_absent "and opens no view" "‹goals›" "$out"
gview="$( { click 8 "$lrow"; printf 'G'; } | pframe 60 --feed)"
check "after a click on a lane, Shift+G opens its goals tab" "‹goals›" "$gview"
check "of that lane" "two · custom" "$gview"
check "also with a line of the lane selected" "‹goals›" "$( { click 8 "$lrow"; printf '\033[BG'; } | pframe 60 --feed)"
out="$( { click 8 "$lrow"; printf 'gxqF\n'; } | pframe 60 --feed)"
check_absent "every other key in the list still does nothing" "‹" "$out"
check "and the list stays" "WORKING (" "$out"

# the goal line has a fixed id: it can go and come without moving the others
pp lane new --repo "$P_REPO" --lane three --pattern-file "$O_TMP/par2.yaml" --idea y --gate true >/dev/null
pn three a "done"; pn three c running --goal "third goal"
out="$(pframe 60)"
row="$(rowof "$out" '◎ c: third goal')"
chain="$((row + 1))"
sel="$( { click 8 "$chain"; sleep 1; pn three c "done"; printf '\033[99~'; } | pframe 60 --feed)"
check_absent "the goal line goes after a refresh" "third goal" "$sel"
check "a selected chain line keeps its selection" "1" "$(grep -cE '› *[├└] a ' <<<"$sel")"
pn three d running --goal "fourth goal"
out="$(pframe 60)"
row="$(rowof "$out" '◎ d: fourth goal')"
# the click opens the view and Esc closes it, the goal line selected; then the goal goes
after="$( { click 8 "$row"; printf '\033'; sleep 2; pn three d "done"; printf '\033[99~'; printf '\033[B'; } | pframe 60 --feed)"
check_absent "the selected goal line is gone" "fourth goal" "$after"
check "the selection moved to the lane's first line: Down reaches the line under it" "1" "$(grep -cE '› *[├└] a ' <<<"$after")"

echo "== goals: the graph tab's goal line =="
check "the current goal under the graph" "goal: first" "$(pframe 60 --view two)"
pp lane new --repo "$P_REPO" --lane failing --pattern pair --idea x --gate "npm test" >/dev/null
pn failing impl "done"; pn failing tests running; pn failing tests failed
check "after a failure, the last goal and its result" "last goal: Gate passes: npm test · fail" "$(pframe 60 --view failing)"
check_absent "no goal, no line" "goal:" "$(pframe 60 --view old-lane)"

echo "== goals: the skill and the docs record them =="
sk="$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"
check "a node start records its goal and its own output file" '--status running --agent <agent name> --tab <its tab id> --goal "<goal>" --output <output_path>' "$sk"
check "with one output file for each goal" '<lane>-<node>-<UTC time, YYYYMMDDTHHMMSS>.md' "$sk"
check "the goal says what is true when the work ends" "one sentence that says what is true when the work ends" "$sk"
check "a retry opens a new goal" '--goal "<what to fix, naming what failed>" --output <new output_path>' "$sk"
check "a forwarded finding says why and where it came from" '--why finding --from <summary path or URL>' "$sk"
check "scope the user adds says so" '--why user' "$sk"
check "a failed agent keeps its report as the ref" '--status failed --result fail --ref <report>' "$sk"
check "a nudge changes no goal" "A nudge" "$sk"
check "the brief uses the same sentence" "the sentence passed as" "$(cat "$PLUGIN/references/brief-format.md")"
check "the report format names the goal line" "goal:" "$(cat "$PLUGIN/references/report.md")"
check "the README explains phase goals" "## Phase goals" "$(cat "$PLUGIN/README.md")"

rm -rf "$O_TMP"
unset XDG_CONFIG_HOME
unset -f og onew olf hbq gatelane gaterun unrecorded rg ol onode gq ghash bad mnew hnew st_adopt sj sg line pp pn pframe gl flat click rowof
