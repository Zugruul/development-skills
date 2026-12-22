#!/usr/bin/env bash
# section-strayopen.sh -- sourced by run-tests.sh; do not run standalone.
# Only the user's own action opens something on their screen: the guard of the scripts (open_guard,
# src/common.sh), the stub openers of the runner, the mark that panel-ink.sh gives the panel, and trial.sh.
# The panel's own guard is in panel/test/open-guard.test.tsx.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

Y_TMP="$(mktemp -d)"; Y_LOG="$Y_TMP/opened.log"
mkdir -p "$Y_TMP/tmp" "$Y_TMP/down"
printf '# a\n' >"$Y_TMP/a.md"; printf '# b\n' >"$Y_TMP/b.md"
printf '{"panes_gone": ["w1:p9"]}' >"$Y_TMP/state.json"
printf '#!/bin/sh\necho "no server" >&2\nexit 1\n' >"$Y_TMP/down/herdr"; chmod +x "$Y_TMP/down/herdr"
# yo [VAR=value...] SCRIPT ARGS...: a script with the guard on, a record-only opener, and a state folder
# that is outside the temporary folder, as the user's is
yo() {
    local vars=()
    while [[ "${1:-}" == *=* ]]; do vars+=("$1"); shift; done
    local s="$1"; shift
    (cd "$Y_TMP" && env HERDR_STUB_DIR="$Y_TMP" TMPDIR="$Y_TMP/tmp" XDG_STATE_HOME="$Y_TMP/state" HERDR_GRAPH_OPEN_GUARD=1 HERDR_PANE_ID=w1:p1 \
        HERDR_GRAPH_OPEN_CMD="$FIX/stub-open/record-open" HERDR_GRAPH_OPENER="$FIX/stub-open/record-open" HERDR_GRAPH_OPEN_LOG="$Y_LOG" \
        ${vars[@]+"${vars[@]}"} bash "$PLUGIN/scripts/$s.sh" "$@" </dev/null 2>&1)
}
yreset() { : >"$Y_LOG"; rm -f "${Y_TMP:?}/state/herdr-graph/opens.log"; }
yopened() { grep -c . "$Y_LOG" || true; }

echo "== stray opens: the scripts open only for the user =="
yreset
check "in a live pane a file opens" "OPENED $Y_TMP/a.md" "$(yo open-files open "$Y_TMP/a.md")"
check_eq "once" "$Y_TMP/a.md" "$(cat "$Y_LOG")"
yreset
out="$(yo HERDR_PANE_ID=w1:p9 open-files open "$Y_TMP/a.md")"; rc=$?
check_rc "a pane that the server does not know: refused" 1 "$rc"
check "and the line says why" "NOT OPENED $Y_TMP/a.md: this script does not run in Herdr" "$out"
check "no server: refused" "does not run in Herdr" "$(yo PATH="$Y_TMP/down:$PATH" open-files open "$Y_TMP/a.md")"
check "a state folder in the temporary folder (a trial): refused" "does not run in Herdr" "$(yo XDG_STATE_HOME="$Y_TMP/tmp/state" open-files open "$Y_TMP/a.md")"
check "step.sh open has the guard" "NOT OPENED: this script does not run in Herdr" "$(yo HERDR_PANE_ID=w1:p9 step open --what https://example.com/1)"
check "the viewer popup has the guard, also with BROWSER" "Not opened: this script does not run in Herdr" "$(yo HERDR_PANE_ID=w1:p9 BROWSER="$FIX/stub-open/record-open" GRAPH_URL=https://github.com/o/r/pull/3 popup viewer)"
check_eq "nothing opened" "0" "$(yopened)"
check "the engine loop, whose first pane is closed, still opens" "OPENED" "$(yo HERDR_PANE_ID=w1:p9 HERDR_GRAPH_IN_TICK=1 open-files open "$Y_TMP/a.md")"

echo "== stray opens: the limit =="
yreset
for i in 1 2 3 4 5 6 7 8 9 10; do yo HERDR_GRAPH_CLOCK=1000 step open --what "https://example.com/$i" >"$Y_TMP/last"; done
wait_for_file() { local n=0; while [ "$(yopened)" -lt "$1" ] && [ "$n" -lt 50 ]; do sleep 0.1; n=$((n + 1)); done; }
wait_for_file 3
check_eq "ten fast calls open 3" "3" "$(yopened)"
check "the tenth says why" "NOT OPENED: 3 were opened in the last 10 s" "$(cat "$Y_TMP/last")"
check "the limit is over all scripts" "3 were opened in the last 10 s" "$(yo HERDR_GRAPH_CLOCK=1010 open-files open "$Y_TMP/a.md")"
check "after 10 s it opens again" "OPENED" "$(yo HERDR_GRAPH_CLOCK=1011 open-files open "$Y_TMP/a.md")"
check "the same one not twice in 2 s" "it was opened less than 2 s ago" "$(yo HERDR_GRAPH_CLOCK=1013 open-files open "$Y_TMP/a.md")"
check "then again" "OPENED" "$(yo HERDR_GRAPH_CLOCK=1014 open-files open "$Y_TMP/a.md")"
yreset
check "several files of one call are one action" "OPENED $Y_TMP/b.md" "$(yo open-files open "$Y_TMP/a.md" "$Y_TMP/b.md" "$Y_TMP/state.json" "$Y_TMP")"
check_eq "each of them opened" "4" "$(yopened)"
yreset
for i in 1 2 3 4 5 6 7 8; do yo HERDR_GRAPH_CLOCK=1000 open-files open "$Y_TMP/a.md" >/dev/null & done
wait
check_eq "eight calls at once for one file open it once" "1" "$(yopened)"

echo "== stray opens: the runner's stubs, the launcher's mark, trial.sh =="
for o in xdg-open wslview open explorer.exe cmd.exe rundll32.exe notepad.exe sensible-browser; do
    check_eq "the runner puts a stub $o first in PATH" "$FIX/stub-open/$o" "$(command -v "$o")"
done
HERDR_GRAPH_REAL_OPENER_LOG="$Y_TMP/real.log" explorer.exe https://example.com
check "a section that reaches it fails with that text" "REAL OPENER explorer.exe https://example.com" "$(cat "$Y_TMP/real.log")"
mkdir -p "$Y_TMP/p/scripts" "$Y_TMP/p/panel/dist" "$Y_TMP/node"
cp "$PLUGIN/scripts/panel-ink.sh" "$Y_TMP/p/scripts/"; : >"$Y_TMP/p/panel/dist/panel.mjs"
# shellcheck disable=SC2016  # the stub's own variables
printf '#!/bin/sh\n[ "$1" != --version ] || { echo v20.0.0; exit 0; }\n[ "$HERDR_GRAPH_PANEL_PID" = "$$" ] && echo "same pid"\n' >"$Y_TMP/node/node"; chmod +x "$Y_TMP/node/node"
check "panel-ink.sh gives the panel its own pid" "same pid" "$(PATH="$Y_TMP/node:$PATH" HERDR_GRAPH_PANEL_PID=1 bash "$Y_TMP/p/scripts/panel-ink.sh" 2>&1)"
T="$Y_TMP/trial"
# shellcheck disable=SC2016  # the trial's own variables
out="$(HERDR_PANE_ID=w1:p1 HERDR_SOCKET_PATH=/real.sock HERDR_GRAPH_PANEL_PID=1 bash "$PLUGIN/scripts/trial.sh" "$T" bash -c 'xdg-open https://example.com/x; "$BROWSER" y; echo "${HERDR_PANE_ID:-none} ${HERDR_GRAPH_PANEL_PID:-none} $HERDR_SOCKET_PATH"; exit 7')"; rc=$?
check_rc "trial.sh: the command's exit code" 7 "$rc"
check_eq "trial.sh: no pane and no socket of the user's Herdr" "none none $T/no-herdr.sock" "$out"
check_eq "trial.sh: the stubs record each call" "xdg-open https://example.com/x
xdg-open y" "$(cat "$T/opened")"
# shellcheck disable=SC2016  # the trial's own variables
for o in clip.exe pbcopy wl-copy xclip; do
    check_eq "trial.sh: a stub clipboard $o" "$T/bin/$o" "$(bash "$PLUGIN/scripts/trial.sh" "$T" bash -c 'command -v "$1"' x "$o")"
done
printf 'a link' | bash "$PLUGIN/scripts/trial.sh" "$T" clip.exe
check_eq "trial.sh: the copied text goes to DIR/clipboard, not to the user's" "a link" "$(cat "$T/clipboard" 2>&1)"
check_rc "trial.sh without a command: usage" 2 "$(bash "$PLUGIN/scripts/trial.sh" "$T" >/dev/null 2>&1; echo $?)"

echo "== trial: a trial started in a real checkout never ticks its lanes =="
# the real repository: outside the temp folder of the trial (TMPDIR), with a running agent that the
# trial's Herdr does not know
Y_REAL="$Y_TMP/real" Y_D="$Y_TMP/real/.git/herdr-graph"
mkdir -p "$Y_TMP/ttmp" "$Y_TMP/herdr" "$Y_TMP/home"
git init -q -b main "$Y_REAL" && git -C "$Y_REAL" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
echo '{"agents": {"a": {"name": "claude-a", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working", "state_change_seq": 1}}}' >"$Y_TMP/herdr/state.json"
yreal() { local s="$1"; shift; (cd "$Y_REAL" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$Y_TMP/herdr" HERDR_GRAPH_NO_SIGNAL=1 XDG_STATE_HOME="$Y_TMP/rstate" bash "$PLUGIN/scripts/$s.sh" "$@"); }
yreal lane new --repo "$Y_REAL" --lane a --pattern investigate --idea x --goal g >/dev/null 2>&1
yreal lane node --repo "$Y_REAL" --lane a --node investigate --status running --agent claude-a >/dev/null 2>&1
yreal engine tick --repo "$Y_REAL" --no-gh >/dev/null 2>&1
ydrift() { jq -r '.[] | select(.lane == "a") | .nodes[] | select(.node == "investigate") | .drift.kind // "none"' "$Y_D/view.json" 2>&1; }
check_eq "before: the agent is live" "none" "$(ydrift)"
ysum() { (cd "$Y_D" && find . -type f -exec cksum {} + | sort); }
before="$(ysum)"
# the trial: its own state, an empty stub Herdr, and the real checkout as its current folder
ytrial() { (cd "$Y_REAL" && TMPDIR="$Y_TMP/ttmp" bash "$PLUGIN/scripts/trial.sh" "$Y_TMP/trial2" env HOME="$Y_TMP/home" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$Y_TMP/trial2" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/$1.sh" "${@:2}" 2>&1 </dev/null); }
ytrial engine tick --no-gh >/dev/null
check_eq "engine.sh tick: the agent is not taken as gone" "none" "$(ydrift)"
check "engine.sh tick --repo: it says why it does nothing" "TRIAL: not touched" "$(ytrial engine tick --no-gh --repo "$Y_REAL")"
ytrial drift --quiet >/dev/null
ytrial status --json >/dev/null
ytrial notify sweep >/dev/null
check_eq "after a tick, drift.sh, status.sh and a sweep: no file of the real lanes changed" "$before" "$(ysum)"
mkdir -p "$Y_TMP/ttmp" && git init -q -b main "$Y_TMP/ttmp/own" && git -C "$Y_TMP/ttmp/own" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
ytrial lane new --repo "$Y_TMP/ttmp/own" --lane b --pattern investigate --idea x --goal g >/dev/null
ytrial engine tick --no-gh --repo "$Y_TMP/ttmp/own" >/dev/null
check_eq "the trial's own repository is ticked" "b" "$(jq -r '.[].lane' "$Y_TMP/ttmp/own/.git/herdr-graph/view.json" 2>&1)"
# the real Herdr gives a list with no agent, or fails: no evidence that the agent is gone
echo '{"agents": {}}' >"$Y_TMP/herdr/state.json"
yreal engine tick --repo "$Y_REAL" --no-gh >/dev/null 2>&1
check_eq "an empty agent list: not gone" "none" "$(ydrift)"
echo '{"agents": {"o": {"name": "graph", "pane_id": "w9:p1", "agent": "claude", "agent_status": "idle", "state_change_seq": 1}}}' >"$Y_TMP/herdr/state.json"
yreal engine tick --repo "$Y_REAL" --no-gh >/dev/null 2>&1
check_eq "a list with other agents and not this one: gone" "gone" "$(ydrift)"
unset -f yreal ydrift ysum ytrial
rm -rf "${Y_TMP:?}"
