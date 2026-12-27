#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: code for a child bash
# section-epoch.sh -- sourced by run-tests.sh; do not run standalone.
# The epoch fence (multi-server plan, phase P1): every script that writes or acts calls
# epoch_guard. No epoch file (or "1") is epoch 1, today; any other value makes the script act on
# nothing (PLUGIN TOO OLD, exit 9), and a hook exit 0 quietly. And plugin_version: the session
# file records the version of the plugin that last wrote it (start.sh through session.sh, and the
# orchestrator's hooks).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== epoch: the fence for a later storage epoch, and plugin_version in the session =="

P_TMP="$(mktemp -d)"
P_STATE="$P_TMP/state"
P_EPOCH="$P_STATE/herdr-graph/epoch"
mkdir -p "$P_STATE/herdr-graph"
P_REPO="$P_TMP/repo"
git init -q -b main "$P_REPO" && git -C "$P_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
P_VER="$(jq -r .version "$PLUGIN/.claude-plugin/plugin.json")"
pg() { # code -> runs CODE after loading src/common.sh, with the scratch state
    env -u HERDR_PANE_ID XDG_STATE_HOME="$P_STATE" bash -c '. "$1/scripts/src/common.sh"; eval "$2"' pg "$PLUGIN" "$1" 2>&1
}
ps_() { # script args...: one plugin script with the stub herdr and the scratch state
    local s="$1"; shift
    (cd "$P_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK XDG_STATE_HOME="$P_STATE" XDG_CONFIG_HOME="$P_TMP/config" \
        PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" GRAPH_GH=/nonexistent HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/$s.sh" "$@") 2>&1
}

rm -f "$P_EPOCH"
out="$(pg 'epoch_guard; echo PASSED')"
check_eq "epoch_guard: no epoch file is epoch 1 (today)" "PASSED" "$out"
printf '1\n' >"$P_EPOCH"
check_eq "epoch_guard: epoch 1 passes" "PASSED" "$(pg 'epoch_guard; echo PASSED')"
for e in 2 cutover-in-progress rollback-in-progress ""; do
    printf '%s\n' "$e" >"$P_EPOCH"
    out="$(pg 'epoch_guard; echo PASSED')"; rc=$?
    check_rc "epoch_guard: epoch '$e' stops the script" 9 "$rc"
    check "epoch_guard: epoch '$e' says the plugin is too old" "PLUGIN TOO OLD" "$out"
    check_absent "epoch_guard: epoch '$e' runs nothing after the guard" "PASSED" "$out"
    out="$(pg 'epoch_guard --hook; echo PASSED')"; rc=$?
    check_rc "epoch_guard --hook: epoch '$e' exits 0" 0 "$rc"
    check_eq "epoch_guard --hook: epoch '$e' is quiet" "" "$out"
done

# Every script that writes or acts calls the guard. These only read, wait or check, and are left
# out on purpose: a later epoch does not make them act on lanes or on Herdr. panel-ink only starts the
# panel: each panel action runs hx.sh or a script below, and those check the epoch at that moment.
# trial only starts the command of a trial, with DIR/state as its state folder and no Herdr of the user:
# the epoch of the user's state says nothing about it, and each script in the trial checks the trial's
# own epoch (both are checked below). browser-cmd only prints the command that opens a page; it opens
# nothing and acts on no lane.
P_READONLY=" await-env baseline browser-cmd bump-at-merge check-pattern check commit-check data-rules design-system docs-only findings-check guard lane-types make-review-stack measure panel-ink panel-sources preflight ready review-owner review-table trial ui-report-check video-preflight wait "
for f in "$PLUGIN"/scripts/*.sh; do
    s="$(basename "$f" .sh)"
    case "$P_READONLY" in *" $s "*) continue ;; esac
    if awk '!/^[[:space:]]*#/ && /(^|[[:space:];&|])epoch_guard( --hook)?([[:space:];]|$)/ { f = 1 } END { exit !f }' "$f"; then n=1; else n=0; fi
    check_rc "epoch: $s.sh calls epoch_guard" 1 "$n"
    # a script that calls the guard must load it (a source line, not a comment): else the call
    # prints "command not found" and the fence never runs
    if [ "$n" = 1 ]; then
        if grep -Eq '^[[:space:]]*(\.|source)[[:space:]]+".*/src/(common|epoch)\.sh"' "$f"; then n=1; else n=0; fi
        check_rc "epoch: $s.sh sources src/common.sh or src/epoch.sh" 1 "$n"
    fi
done

# The guard in action: with a later epoch, nothing is written and Herdr gets no call.
printf '2\n' >"$P_EPOCH"
: >"$P_TMP/calls.log"
out="$(ps_ lane new --repo "$P_REPO" --lane fenced --pattern solo --idea "x" --branch feat/fenced)"; rc=$?
check_rc "epoch 2: lane.sh new refuses" 9 "$rc"
check "epoch 2: lane.sh new says why" "PLUGIN TOO OLD" "$out"
check_rc "epoch 2: no lane file is written" 1 "$([ -f "$P_REPO/.git/herdr-graph/fenced.yaml" ] && echo 0 || echo 1)"
out="$(ps_ engine tick --act --repo "$P_REPO")"; rc=$?
check_rc "epoch 2: engine.sh tick refuses" 9 "$rc"
out="$(ps_ session set --session fence --key scratch --value /tmp/x)"; rc=$?
check_rc "epoch 2: session.sh set refuses" 9 "$rc"
out="$(ps_ costs fetch)"; rc=$?
check_rc "epoch 2: costs.sh fetch (the engine loop's timer) refuses" 9 "$rc"
check_rc "epoch 2: costs.sh writes no stamp" 1 "$([ -f "$P_STATE/herdr-graph/costs.stamp" ] && echo 0 || echo 1)"
check_rc "epoch 2: no session file is written" 1 "$([ -f "$P_STATE/herdr-graph/sessions/fence.yaml" ] && echo 0 || echo 1)"
mkdir -p "$P_STATE/herdr-graph/panes"
printf 'fence\n' >"$P_STATE/herdr-graph/panes/w9_p9.orch"
out="$(cd "$P_REPO" && printf '{"prompt":"hi"}' | env XDG_STATE_HOME="$P_STATE" HERDR_PANE_ID=w9:p9 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" bash "$PLUGIN/scripts/hook.sh" prompt 2>&1)"; rc=$?
check_rc "epoch 2: a client hook exits 0" 0 "$rc"
check_eq "epoch 2: a client hook is quiet" "" "$out"
out="$(env XDG_STATE_HOME="$P_STATE" HERDR_PLUGIN_EVENT_JSON='{"event":"pane_agent_status_changed","data":{"pane_id":"w9:p9"}}' bash "$PLUGIN/scripts/signal.sh" herdr 2>&1)"; rc=$?
check_rc "epoch 2: the Herdr event hook exits 0" 0 "$rc"
check_eq "epoch 2: the Herdr event hook is quiet" "" "$out"
check_eq "epoch 2: Herdr got no call" "" "$(cat "$P_TMP/calls.log")"
# trial.sh, the exception: it runs outside the user's state, and the fence holds inside the trial.
before="$(cd "$P_STATE" && find . -type f -exec cksum {} + | LC_ALL=C sort)"
out="$(ps_ trial "$P_TMP/trial" bash "$PLUGIN/scripts/session.sh" set --session tr --key scratch --value /tmp/x)"; rc=$?
check_rc "epoch 2: trial.sh runs its command, which sees the trial's own epoch" 0 "$rc"
check_rc "epoch 2: the command of a trial writes in the trial's state" 0 "$([ -f "$P_TMP/trial/state/herdr-graph/sessions/tr.yaml" ] && echo 0 || echo 1)"
check_eq "epoch 2: a trial changes nothing in the user's state" "$before" "$(cd "$P_STATE" && find . -type f -exec cksum {} + | LC_ALL=C sort)"
printf '2\n' >"$P_TMP/trial/state/herdr-graph/epoch"
out="$(ps_ trial "$P_TMP/trial" bash "$PLUGIN/scripts/session.sh" set --session tr2 --key scratch --value /tmp/x)"; rc=$?
check_rc "epoch 2 in a trial: a script of the trial refuses" 9 "$rc"
check "engine.sh loop: each round checks the epoch, so a running loop ends" "epoch_ok || { LOOP_WHY=" "$(sed -n '/^loop() {/,/^}/p' "$PLUGIN/scripts/engine.sh")"
rm -f "$P_EPOCH"

# plugin_version: start.sh writes the session through session.sh, which stamps it.
out="$(ps_ session set --session pv --key scratch --value /tmp/x)"; rc=$?
check_rc "epoch 1: session.sh set works" 0 "$rc"
check_eq "session.sh: the session records the plugin version that wrote it" "$P_VER" "$(yq -r '.plugin_version // ""' "$P_STATE/herdr-graph/sessions/pv.yaml")"
ps_ session chat-rules given --session pv >/dev/null 2>&1 # else the message brings the chat rules (section-chatrules.sh)
yq -i '.plugin_version = "0.0.1"' "$P_STATE/herdr-graph/sessions/pv.yaml"
printf 'pv\n' >"$P_STATE/herdr-graph/panes/w8_p8.orch"
out="$(cd "$P_REPO" && printf '{"prompt":"hi"}' | env XDG_STATE_HOME="$P_STATE" HERDR_PANE_ID=w8:p8 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" bash "$PLUGIN/scripts/hook.sh" prompt 2>&1)"; rc=$?
check_rc "an orchestrator hook still exits 0" 0 "$rc"
check_eq "an orchestrator hook still prints nothing here" "" "$out"
check_eq "an orchestrator hook records its plugin version in the session" "$P_VER" "$(yq -r '.plugin_version // ""' "$P_STATE/herdr-graph/sessions/pv.yaml")"
before="$(cat "$P_STATE/herdr-graph/sessions/pv.yaml")"
(cd "$P_REPO" && printf '{"prompt":"hi"}' | env XDG_STATE_HOME="$P_STATE" HERDR_PANE_ID=w8:p8 PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" bash "$PLUGIN/scripts/hook.sh" prompt >/dev/null 2>&1)
check_eq "an orchestrator hook writes nothing when the version is already recorded" "$before" "$(cat "$P_STATE/herdr-graph/sessions/pv.yaml")"

# decide.sh writes the same session file (its decisions list): it records the version too.
ps_ session afk on --session pv >/dev/null
yq -i '.plugin_version = "0.0.1"' "$P_STATE/herdr-graph/sessions/pv.yaml"
out="$(ps_ decide add --session pv --class retry --lane x --what "retry" --why "gate failed" --reversible yes --undo "stop the run")"; rc=$?
check_rc "decide.sh add works" 0 "$rc"
check "decide.sh add keeps the decision" "gate failed" "$(cat "$P_STATE/herdr-graph/sessions/pv.yaml")"
check_eq "decide.sh: a decision records the plugin version that wrote it" "$P_VER" "$(yq -r '.plugin_version // ""' "$P_STATE/herdr-graph/sessions/pv.yaml")"

# every loop this section started, by its path, until none is left (run-tests.sh: LEFTOVER)
stop_loops
rm -rf "${P_TMP:?}"
