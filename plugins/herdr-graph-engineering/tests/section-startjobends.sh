#!/usr/bin/env bash
# section-startjobends.sh -- sourced by run-tests.sh; do not run standalone.
# A lane that ends (engine.sh close, done) while more than one of its starts runs, or while a tick runs beside
# it: every start stops before its brief, and no new one begins (src/startjob.sh start_hold).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_startresume.sh
. "$HERE/_startresume.sh"
# shellcheck source=plugins/herdr-graph-engineering/tests/_startjob.sh
. "$HERE/_startjob.sh"

echo "== startjobends: a lane with two starts ends while both run =="
cat >"$L_TMP/two.yaml" <<'YAML'
when: "x"
nodes:
  one: {agent: investigator, access: read, brief: "{idea}"}
  two: {agent: investigator, access: read, brief: "{idea} again"}
done: [report]
YAML
# jtwo LANE: a lane of two nodes with no needs, each in a workspace that its close releases
jtwo() {
    lw new --lane "$1" --pattern-file "$L_TMP/two.yaml" --idea "look at it" --branch "feat/$1"
    lw own --lane "$1" --kind workspace --id x --workspace "w-$1"
}
jagents() { local i=0; while [ "$(lcount "agent start claude-$1-")" -lt "$2" ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i + 1)); done; }
for x in "ta --abandon" "tf --force"; do
    l="${x%% *}"
    jtwo "$l"; jst '{"start_delay": "hold", "workspaces": []}'
    ltick "$l" >/dev/null; jagents "$l" 2; jgo_ends "$l" 2
    out="$(ls_ engine close --repo "$L_REPO" --lane "$l" "${x#* }" --yes --text "stop it" 2>&1)"
    wait "$J_GO"
    check "close ${x#* }: it goes through" "CLOSED $l" "$out"
    jidle
    check_eq "close ${x#* }: neither agent got a brief, and none is left" "2 0 0" "$(lcount "agent start claude-$l-") $(lcount "agent prompt") $(jq '.agents // {} | length' "$L_TMP/state.json")"
done
jtwo td; jst '{"start_delay": "hold"}'
ltick td >/dev/null; jagents td 2; jgo_ends td 2
check "done: it goes through" "DONE td" "$(ls_ engine "done" --repo "$L_REPO" --lane td --yes --text "enough" 2>&1)"
wait "$J_GO"
jidle
check_eq "done: neither agent got a brief, and no node runs or starts" "done waiting waiting 0" "$(ll td '[.state, .nodes.one.status, .nodes.two.status] | join(" ")') $(lcount "agent prompt")"
# one slot: the end of the first start wakes the second node of the same lane, while the lane ends
jtwo tw; jst '{"start_delay": "hold"}'
HERDR_GRAPH_START_JOBS=1 ltick tw >/dev/null; jagents tw 1
# (a close that takes its time after the start is over, as one that reads GitHub does)
lw claim --lane tw --node one --take-from "$(ll tw .nodes.one.claim.pid)" --pid "$$"
jgo; jidle
check_eq "a lane that ends gets no new start" "1 0" "$(lcount "agent start claude-tw-") $(lcount "agent prompt")"
check "and a start of it by hand is refused" "the lane ends" "$(ls_ engine start --repo "$L_REPO" --lane tw --node two 2>&1)"
rm -f "${L_DIR:?}/tw.yaml" "${L_DIR:?}/td.yaml"

echo "== startjobends: a tick while engine.sh done writes =="
jlane d1; jst '{"start_delay": "hold"}'
ltick d1 >/dev/null; jmade d1; jgo_ends d1 1
mv "$L_PLUG/scripts/lane.sh" "$L_TMP/lane.keep"
# lane.sh with one tick of the lane right after user_done is written
cat >"$L_PLUG/scripts/lane.sh" <<'SH'
#!/usr/bin/env bash
bash "${BASH_SOURCE[0]%/*}/lane-real.sh" "$@"; rc=$?
case "$*" in *"--key user_done"*)
    env -u HERDR_GRAPH_IN_TICK bash "${BASH_SOURCE[0]%/*}/engine.sh" tick --repo "$PWD" --lane d1 --no-gh --wait >"$HERDR_STUB_DIR/between.out" 2>&1 ;;
esac
exit "$rc"
SH
check "done: it goes through" "DONE d1" "$(ls_ engine "done" --repo "$L_REPO" --lane d1 --yes --text "enough" 2>&1)"
wait "$J_GO"
jidle
mv "$L_TMP/lane.keep" "$L_PLUG/scripts/lane.sh"
check_eq "the tick in between ran" "yes" "$([ -e "$L_TMP/between.out" ] && echo yes || echo no)"
check_eq "it started nothing" "done waiting 0" "$(ll d1 '[.state, .nodes.impl.status] | join(" ")') $(lcount "agent prompt")"
rm -f "${L_DIR:?}/d1.yaml"

unset -f jtwo jagents
jend
stop_loops
rm -rf "${L_TMP:?}"
