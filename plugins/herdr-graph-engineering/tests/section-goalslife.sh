#!/usr/bin/env bash
# section-goalslife.sh -- sourced by run-tests.sh; do not run standalone.
# Phase goals, part 2 (tests/_goals.sh): how a goal closes, --why and the options, default texts,
# adopt, retry, and one report for each goal.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_goals.sh
. "$HERE/_goals.sh"
printf '{"pane_exec":true}' >"$O_TMP/state.json"

echo "== goals: how a goal closes =="
onew life pair
onode life impl running --goal "one" >/dev/null
onode life impl blocked >/dev/null
check "blocked keeps the goal open" "true" "$(gq life impl '.[0].ended == null')"
onode life impl waiting >/dev/null
check "waiting closes it as stopped" "stopped" "$(gq life impl '.[0].result')"
onode life impl "done" >/dev/null
check "done with no open goal after a stop adds one closed entry" "2 pass rerun true" "$(gq life impl '"\(length) \(.[1].result) \(.[1].why) \(.[1].started == null)"')"
ofail life tests >/dev/null
check "failed with no result and no goal adds a fail entry" "fail default" "$(gq life tests '.[0] | "\(.result) \(.source)"')"
ofail life tests --exit 3 >/dev/null
check "a second failed updates only what the call gives" "1 fail 3" "$(gq life tests '"\(length) \(.[0].result) \(.[0].exit)"')"
ofail life tests --ref "$O_TMP/log1" >/dev/null
check "and fills an empty ref" "$O_TMP/log1" "$(gq life tests '.[0].ref')"
onode life review skipped >/dev/null
check "skipped adds no entry" "0" "$(gq life review length)"
onode life review running --goal "look" >/dev/null
onode life review skipped >/dev/null
check "skipped closes an open one" "true" "$(gq life review '.[0].ended != null')"

onew asks pair
out="$(ol ask --person access --lane asks --node impl --kind agent --text "which lib?" 2>&1)"
check "an agent question opens no goal" "0" "$(gq asks impl length)"
onode asks impl running --goal "g" >/dev/null
ol ask --person access --lane asks --node impl --kind agent --text "which lib?" >/dev/null
ol ask --person access --lane asks --kind human --text "free question" >/dev/null
check "and keeps an open one" "true" "$(gq asks impl '(length == 1) and .[0].ended == null')"
ol answer --lane asks --id 3 --text yes >/dev/null
ol answer --lane asks --id 2 --text y >/dev/null
ol answer --lane asks --id 1 --text y >/dev/null
check "an answer that leaves the agent node waiting closes its goal as stopped" "stopped" "$(gq asks impl '.[0].result')"
hnew hum
ol ask --person access --lane hum --node approve --kind human --text "Approve the plan?" >/dev/null
check "a human question opens the human goal" "Approve the plan?|default|true|1" "$(gq hum approve '"\(.[0].text)|\(.[0].source)|\(.[0].started != null)|\(length)"')"
ol answer --lane hum --text yes >/dev/null
check "the answer keeps it open" "true" "$(gq hum approve '.[0].ended == null')"
ol withdraw --lane hum --kind cleanup >/dev/null
check "withdraw changes no goal" "true" "$(gq hum approve '(length == 1) and .[0].ended == null')"
onode hum approve "done" --result pass >/dev/null
check "yes: exactly one approve entry, with its start" "1 pass true" "$(gq hum approve '"\(length) \(.[0].result) \(.[0].started != null)"')"
hnew hum2
ol ask --person access --lane hum2 --node approve --kind human --text "Approve?" >/dev/null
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
ofail rt tests --ref "$O_TMP/log1" >/dev/null
ol retry --lane rt --node tests >/dev/null
onode rt impl "done" >/dev/null
ofail rt tests >/dev/null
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
ofail rt3 tests >/dev/null
onode rt3 review running --goal r >/dev/null
ol retry --lane rt3 --node tests >/dev/null
check "a running node that needs the target is reset" "reset" "$(gq rt3 review '.[0].result')"
check "and the failed goal keeps its result" "fail" "$(gq rt3 tests '.[0].result')"
onode rt3 impl "done" >/dev/null
check "recording the target drops a pending retry_from, and keeps after in the added entry" "null tests" "$(olf .nodes.impl.retry_from rt3) $(gq rt3 impl '.[-1].after')"
onew rt4 pair
yq -i '.graph.tests.retry.max = 3' "$O_DIR/rt4.yaml"  # the lane sets a limit; no pattern does (G.7)
for _ in 1 2 3; do onode rt4 impl "done" >/dev/null; ofail rt4 tests >/dev/null; ol retry --lane rt4 --node tests >/dev/null; done
onode rt4 impl "done" >/dev/null; ofail rt4 tests >/dev/null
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

goals_end
