#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2009  # single quotes: code that another shell runs; ps: pgrep -f finds this shell too
# section-hookfast.sh -- sourced by run-tests.sh; do not run standalone.
# A hook costs the same with 1 and with 50 installed copies of the plugin (src/copies.sh):
# - the guard, tool, stop and resume hooks run the copy that the live loop recorded (copy_recorded);
# - a search (loop_newest) reads each copy one time; the chosen copy is the same as a full search;
# - with the timer's loop alive, a lane write and a close do not wait for a tick.
# The tests count the work (files read, what was waited for), never the time.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

HF_TMP="$(cd "$(mktemp -d)" && pwd -P)"
HF_CFG="$HF_TMP/cfg"
HF_BASE="$HF_CFG/herdr/plugins/github-installations/hge"
HF_ST="$HF_TMP/st/herdr-graph"
HF_DEV="$HF_TMP/dev/herdr-graph-engineering/scripts"
mkdir -p "$HF_ST/panes" "$HF_TMP/bin"
hfin() { printf '%s/%s-0/checkout/herdr-graph-engineering/scripts\n' "$HF_BASE" "$1"; }
hfcopy() { # scripts-folder version: a copy with its handover code and the entry script probe.sh
    local p="${1%/scripts}"
    mkdir -p "$1/src" "$p/.claude-plugin"
    cp "$PLUGIN"/scripts/src/*.sh "$1/src/"
    : >"$1/engine.sh"
    jq --arg v "$2" '.version = $v' "$PLUGIN/.claude-plugin/plugin.json" >"$p/.claude-plugin/plugin.json"
    # the first lines of each hook script, then the copy that runs
    printf '%s\n' 'HERE="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"' '. "$HERE/src/common.sh"' '. "$HERE/src/copies.sh"' \
        'copy_handover probe.sh "$@"' 'printf "%s\n" "$HERE"' >"$1/probe.sh"
}
# a jq that logs each plugin.json it reads
HF_JQ="$(command -v jq)"
printf '%s\n' '#!/bin/bash' 'for a in "$@"; do case "$a" in */plugin.json) printf "%s\n" "$a" >>"$HF_LOG" ;; esac; done' "exec \"$HF_JQ\" \"\$@\"" >"$HF_TMP/bin/jq"
chmod +x "$HF_TMP/bin/jq"
# in a folder of the test, never the caller's: the engine also looks for lanes in the current folder
hfrun() ( # command...: in the state of this section, with the logging jq
    cd "${HF_CWD:-$HF_TMP}" || exit 1
    : >"$HF_TMP/reads"
    env -u HERDR_GRAPH_USE_LOCAL -u HERDR_GRAPH_IN_TICK HF_LOG="$HF_TMP/reads" PATH="$HF_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$HF_TMP" XDG_CONFIG_HOME="$HF_CFG" XDG_STATE_HOME="$HF_TMP/st" "$@"
)
hfprobe() { hfrun bash "$1/probe.sh" 2>&1; }
hfsearch() { hfrun bash -c 'HERE="$1"; . "$HERE/src/common.sh"; . "$HERE/src/copies.sh"; loop_newest' _ "$1" 2>&1; }
hfreads() { wc -l <"$HF_TMP/reads" | tr -d ' '; }
# the live loop of this section: a process that only waits
sleep 600 &
HF_LOOP=$!
hfalive() { printf '%s\n' "$HF_LOOP" >"$HF_ST/loop.pid"; printf '%s\n' "$1" >"$HF_ST/loop.code"; }

echo "== hookfast: a hook reads the same number of files with 1 and with 50 copies =="
hfcopy "$HF_DEV" 0.9.0
hfcopy "$(hfin 100)" 0.2.0
printf '%s\n' "$HF_DEV" "$(hfin 100)" >"$HF_ST/copies"
hfalive "$(hfin 100)"
check_eq "1 copy: the hook runs the recorded copy" "$(hfin 100)" "$(hfprobe "$HF_DEV")"
hf1="$(hfreads)"
for hfi in $(seq 101 149); do hfcopy "$(hfin "$hfi")" "0.1.$hfi"; hfin "$hfi" >>"$HF_ST/copies"; done
check_eq "50 copies: the hook runs the recorded copy" "$(hfin 100)" "$(hfprobe "$HF_DEV")"
check_eq "and it reads as many plugin files as with 1 copy" "$hf1" "$(hfreads)"
check_eq "that is none" 0 "$(hfreads)"
for hfi in hook resume data-rules await signal notify drift; do
    check "$hfi.sh hands over with copy_handover" "copy_handover $hfi.sh" "$(grep '^copy_handover ' "$PLUGIN/scripts/$hfi.sh")"
done

echo "== hookfast: a search reads each copy one time, and chooses the recorded copy =="
check_eq "the full search chooses the same copy" "$(hfin 100)" "$(hfsearch "$HF_DEV")"
check_eq "51 copies: 51 reads" 51 "$(hfreads)"
check_eq "and none twice" "" "$(sort "$HF_TMP/reads" | uniq -d)"

echo "== hookfast: no loop: the hook searches, so an update that no loop recorded counts =="
rm -f "$HF_ST/loop.pid" "$HF_ST/loop.code"
check_eq "no record: the newest copy" "$(hfin 100)" "$(hfprobe "$HF_DEV")"
hfcopy "$(hfin 90)" 0.3.0
printf '%s\n' "$(hfin 100)" >"$HF_ST/loop.code"
check_eq "the record of a loop that ended, then an update: the new copy" "$(hfin 90)" "$(hfprobe "$HF_DEV")"
check_eq "the full search gives the same" "$(hfin 90)" "$(hfsearch "$HF_DEV")"

echo "== hookfast: after an update =="
hfalive "$(hfin 100)"
hfin 90 >"$HF_ST/loop.restart"
check_eq "the loop is asked to hand over: the new copy already" "$(hfin 90)" "$(hfprobe "$HF_DEV")"
rm -f "$HF_ST/loop.restart"
hfalive "$(hfin 90)"
check_eq "the loop handed over: the new copy" "$(hfin 90)" "$(hfprobe "$HF_DEV")"
check_eq "with no search" 0 "$(hfreads)"

echo "== hookfast: the recorded copy was removed =="
rm -rf "${HF_BASE:?}/90-0"
check_eq "the newest copy that is left" "$(hfin 100)" "$(hfprobe "$HF_DEV")"
check_eq "the full search gives the same" "$(hfin 100)" "$(hfsearch "$HF_DEV")"

echo "== hookfast: a development checkout =="
hfalive "$HF_DEV"
check_eq "the loop still runs the checkout, an installed copy is known: the installed copy" "$(hfin 100)" "$(hfprobe "$HF_DEV")"
rm -rf "${HF_BASE:?}"
HF_DEV2="$HF_TMP/dev2/herdr-graph-engineering/scripts"
hfcopy "$HF_DEV2" 0.8.0
printf '%s\n' "$HF_DEV" "$HF_DEV2" >"$HF_ST/copies"
check_eq "no installed copy: the checkout runs its own code" "$HF_DEV" "$(hfprobe "$HF_DEV")"
check_eq "also the older checkout" "$HF_DEV2" "$(hfprobe "$HF_DEV2")"
check_eq "with no search" 0 "$(hfreads)"

echo "== hookfast: a lane write and a close do not wait for a tick while the loop lives =="
# the tick of this copy waits for the file `go`; a command that ends before the file is there did not wait for it
HF_SC="$HF_TMP/full/scripts" HF_REPO="$HF_TMP/repo"
mkdir -p "$HF_TMP/full"
cp -R "$PLUGIN/scripts" "$PLUGIN/patterns" "$PLUGIN/roles" "$PLUGIN/references" "$PLUGIN/.claude-plugin" "$HF_TMP/full/"
awk '{ print } $0 == "tick() {" { print "    : >\"$HF_TICK.began\"; for _ in $(seq 1 600); do [ ! -e \"$HF_TICK.go\" ] || break; sleep 0.1; done" }' "$PLUGIN/scripts/engine.sh" >"$HF_SC/engine.sh"
# a request folded into a live tick (src/tickgate.sh) runs as its next round, not as a new tick():
# each round (tick_run) marks that a tick began too
awk '{ print } $0 == "tick_run() {" { print "    [ -z \"${HF_TICK:-}\" ] || : >\"$HF_TICK.began\"" }' "$PLUGIN/scripts/src/ticklock.sh" >"$HF_SC/src/ticklock.sh"
git init -q -b main "$HF_REPO" && git -C "$HF_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
rm -f "$HF_ST/copies" "$HF_ST/loop.code"
hfsc() { local s="$1"; shift; hfrun env HF_TICK="$HF_TMP/tick" HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$HF_SC/$s.sh" "$@" </dev/null 2>&1; }
hfbegan() { local i=0; while [ "$i" -lt 200 ] && [ ! -e "$HF_TMP/tick.began" ]; do sleep 0.1; i=$((i + 1)); done; [ -e "$HF_TMP/tick.began" ] && echo began; }
hfwent() { [ -e "$HF_TMP/tick.go" ] && echo waited || echo "did not wait"; }
# a command that waits for its tick gets it after 20 s, and fails its check
hflater() { (for _ in $(seq 1 100); do sleep 0.2; done; : >"$HF_TMP/tick.go") & HF_GO=$!; }
hfstop() { kill "$HF_GO" 2>/dev/null; wait "$HF_GO" 2>/dev/null; : >"$HF_TMP/tick.go"; }
HF_D="$HF_REPO/.git/herdr-graph"
: >"$HF_TMP/tick.go"
hfsc lane new --repo "$HF_REPO" --lane hf1 --pattern solo --idea x --gate true >/dev/null
rm -f "$HF_TMP/tick.go" "$HF_TMP/tick.began"
hflater
hfsc lane note --repo "$HF_REPO" --lane hf1 --text "a note" >/dev/null
check_eq "a lane write ends before its tick" "did not wait" "$(hfwent)"
check "the note is written" "a note" "$(cat "$HF_D/hf1.yaml")"
check_eq "and its tick runs" "began" "$(hfbegan)"
hfstop
bash "$PLUGIN/scripts/wait.sh" --timeout 60 --gone "$HF_D/.tick" >/dev/null
lane_done "$HF_D/hf1.yaml"
rm -f "$HF_TMP/tick.go" "$HF_TMP/tick.began"
hflater
out="$(hfsc engine close --repo "$HF_REPO" --lane hf1)"; rc=$?
check_rc "a close without permission is still refused" 6 "$rc"
out="$(hfsc engine close --repo "$HF_REPO" --lane hf1 --yes)"
check "the close says so" "CLOSED hf1" "$out"
check_eq "the close ends before its tick" "did not wait" "$(hfwent)"
check_eq "the lane file is in closed/" "yes" "$([ -f "$HF_D/closed/hf1.yaml" ] && [ ! -e "$HF_D/hf1.yaml" ] && echo yes)"
check_eq "and its tick runs" "began" "$(hfbegan)"
hfstop
# the detached ticks of this section end before its folder goes
hfend=$((SECONDS + 60))
while [ "$SECONDS" -lt "$hfend" ] && ps -A -o args= 2>/dev/null | grep -F "$HF_SC/engine.sh" | grep -qv grep; do sleep 0.2; done
check_eq "the tick after the close settles the lane" "closed" "$(yq -r .state "$HF_D/closed/hf1.yaml")"

echo "== hookfast: the stop hook reads the view only for a question not yet put to the user =="
printf '%s\n' ': >"$HF_TICK.view"' "printf '[]'" >"$HF_SC/status.sh"
printf 'graph\n' >"$HF_ST/panes/w1_p1.orch"
hfstophook() { rm -f "$HF_TMP/tick.view"; (HF_CWD="$HF_REPO"; hfrun env HF_TICK="$HF_TMP/tick" HERDR_PANE_ID=w1:p1 bash "$HF_SC/hook.sh" stop <<<'{"stop_hook_active": false}' >/dev/null 2>&1); [ -e "$HF_TMP/tick.view" ] && echo read || echo "not read"; }
hfrun env HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" new --repo "$HF_REPO" --lane hf2 --pattern solo --idea x --gate true >/dev/null 2>&1
check_eq "no open question: the view is not read" "not read" "$(hfstophook)"
yq -i '.questions = [{"id": 1, "text": "which one?", "asked_at": null, "answer": null}]' "$HF_D/hf2.yaml"
check_eq "a question not yet put to the user: the view is read" "read" "$(hfstophook)"
yq -i '.questions[0].asked_at = "2026-01-01T00:00:00Z"' "$HF_D/hf2.yaml"
check_eq "a question that was put to the user: not read" "not read" "$(hfstophook)"

kill "$HF_LOOP" 2>/dev/null
wait "$HF_LOOP" 2>/dev/null
stop_loops
rm -rf "${HF_TMP:?}"
unset -f hfin hfcopy hfrun hfprobe hfsearch hfreads hfalive hfsc hfbegan hfwent hflater hfstop hfstophook
