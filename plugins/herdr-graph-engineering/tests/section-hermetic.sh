#!/usr/bin/env bash
# section-hermetic.sh -- sourced by run-tests.sh; do not run standalone.
# The suite never reads or changes the user's own files: run-tests.sh makes and exports a scratch
# HOME and XDG folders, keeps the stub herdr first on PATH for every section, and removes the
# scratch on exit. Proof: a copy of the runner runs with a sentinel user home (a user pattern, a
# lane registry naming a repository with a lane) and must neither use nor change any of it.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

HM_TMP="$(mktemp -d)"
HM_HOME="$HM_TMP/home" HM_USER_REPO="$HM_TMP/user-repo"
# the sentinel user: a user pattern that would replace the plugin's solo, and a registry with a lane
mkdir -p "$HM_HOME/.config/herdr-graph/patterns" "$HM_HOME/.local/state/herdr-graph"
printf 'when: "sentinel"\nnodes:\n  sentinel-node: {agent: implementer, access: write, brief: "{idea}"}\ndone: [{gate: sentinel-node}]\n' >"$HM_HOME/.config/herdr-graph/patterns/solo.yaml"
git init -q -b main "$HM_USER_REPO" && git -C "$HM_USER_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p "$HM_USER_REPO/.git/herdr-graph"
printf 'lane: user-lane\nidea: sentinel\nstatus: open\npattern: solo\ngraph: {impl: {agent: implementer}}\nnodes: {impl: {status: running}}\nhistory: []\n' >"$HM_USER_REPO/.git/herdr-graph/user-lane.yaml"
printf '%s\n' "$HM_USER_REPO" >"$HM_HOME/.local/state/herdr-graph/repos"
# a stand-in for the user's real herdr, later in PATH than the stub: it logs every call and names
# the sentinel repository as a pane's folder, as the real one would
mkdir -p "$HM_TMP/realbin"
printf '#!/bin/sh\necho "$*" >>"%s/real-herdr.log"\necho "{\\"result\\":{\\"panes\\":[{\\"cwd\\":\\"%s\\"}],\\"workspaces\\":[],\\"agents\\":[]}}"\n' "$HM_TMP" "$HM_USER_REPO" >"$HM_TMP/realbin/herdr"
chmod +x "$HM_TMP/realbin/herdr"
hm_sum() { (cd "$HM_TMP" && find home user-repo/.git/herdr-graph -type f | LC_ALL=C sort | xargs cksum); }
before="$(hm_sum)"
# a copy of the plugin whose tests folder holds the real runner and one probe section
HM_P="$HM_TMP/plugin"
mkdir -p "$HM_P/tests"
for d in scripts patterns roles skills references hooks opencode herdr-plugin.toml; do [ -e "$PLUGIN/$d" ] && ln -s "$PLUGIN/$d" "$HM_P/$d"; done
ln -s "$FIX" "$HM_P/tests/fixtures"
cp "$PLUGIN/tests/run-tests.sh" "$PLUGIN/tests/_lib.sh" "$HM_P/tests/"
cat >"$HM_P/tests/section-probe.sh" <<'PROBE'
printf '%s\n' "$HOME" >"$HM_TMP/probe-home"
check "HOME is not the user's" "scratch" "$([ "$HOME" != "$HM_HOME" ] && echo scratch || echo "user: $HOME")"
for v in XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_STATE_HOME; do
    check "$v is set inside the scratch HOME's parent" "scratch" "$(case "${!v:-}" in "$(dirname "$HOME")"/*) echo scratch ;; *) echo "not: ${!v:-unset}" ;; esac)"
done
check "herdr is the stub" "$FIX/stub-herdr/herdr" "$(command -v herdr)"
P_REPO="$(mktemp -d)/repo"; git init -q -b main "$P_REPO" && git -C "$P_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
(cd "$P_REPO" && bash "$PLUGIN/scripts/lane.sh" new --repo "$P_REPO" --lane p --pattern solo --idea x --gate true >/dev/null 2>&1)
check "the plugin's solo, not the user's pattern" "plugin" "$(yq -r '.pattern_from' "$P_REPO/.git/herdr-graph/p.yaml")"
out="$(cd "$P_REPO" && bash "$PLUGIN/scripts/engine.sh" tick --no-gh 2>&1; bash "$PLUGIN/scripts/status.sh" --json 2>&1)"
check_absent "a sweep of every repository does not see the user's lanes" "user-lane" "$out"
# a stub that is gone (a removed copy, a removed folder) leaves no path to the user's herdr
nostub="$(printf '%s' "$PATH" | tr ':' '\n' | grep -vxF "$FIX/stub-herdr" | paste -sd: -)"
check "without the stub, no herdr of the user's is found" "none" "$(PATH="$nostub" command -v herdr >/dev/null 2>&1 && PATH="$nostub" command -v herdr || echo none)"
# a timer the probe starts, it stops: a process left at the end of a section is a LEFTOVER (section-leftover.sh)
(cd "$P_REPO" && HERDR_GRAPH_TICK_EVERY=1 bash "$PLUGIN/scripts/engine.sh" loop --ensure >/dev/null 2>&1)
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$XDG_STATE_HOME/herdr-graph/loop.pid" ] && break; sleep 0.3; done
p_loop="$(cat "$XDG_STATE_HOME/herdr-graph/loop.pid" 2>/dev/null)"
check "the probe's timer runs" "alive" "$([ -n "$p_loop" ] && kill -0 "$p_loop" 2>/dev/null && echo alive)"
[ -z "$p_loop" ] || kill "$p_loop" 2>/dev/null
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25; do [ -n "$p_loop" ] && kill -0 "$p_loop" 2>/dev/null || break; sleep 0.2; done
PROBE
out="$(cd "$HM_TMP" && env -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u XDG_CACHE_HOME -u XDG_STATE_HOME -u GH_STUB_DIR -u HERDR_STUB_DIR \
    HOME="$HM_HOME" HM_HOME="$HM_HOME" HM_TMP="$HM_TMP" PATH="$HM_TMP/realbin:$PATH" bash "$HM_P/tests/run-tests.sh" 2>&1)"; rc=$?
sleep 3
check_rc "the suite with a sentinel user home passes" 0 "$rc"
check "every probe ran" "a sweep of every repository does not see the user's lanes" "$out"
check_absent "no probe failed" "FAIL" "$out"
check "the user's config and registry are unchanged" "$before" "$(hm_sum)"
check "the user's herdr was never called" "" "$(cat "$HM_TMP/real-herdr.log" 2>/dev/null)"
if [ -d /proc ]; then
    left="$(grep -l -F "HM_TMP=$HM_TMP" /proc/[0-9]*/environ 2>/dev/null | head -3)"
    check "no process of the suite outlives it" "" "$left"
fi
check "the user's lane file was not migrated" "null" "$(yq -r '.state' "$HM_USER_REPO/.git/herdr-graph/user-lane.yaml")"
probe_home="$(cat "$HM_TMP/probe-home" 2>/dev/null)"
check "the scratch is removed on exit" "gone" "$([ -n "$probe_home" ] && [ ! -e "$probe_home" ] && echo gone || echo "left: $probe_home")"
echo "== hermetic: without /proc (macOS), the runner still stops what a section leaves =="
# the runner finds a section's processes by its process group, not by a mark in their command lines:
# a copy of it runs with HERDR_GRAPH_TEST_PROC at a missing folder (no /proc), and three probes leave
# a detached child whose arguments do not name the mark: one exits, one hangs past its time limit,
# one leaves an "engine.sh loop" that ignores TERM
HM_C="$HM_TMP/plugin2"
mkdir -p "$HM_C/tests" "$HM_TMP/fake"
ln -s "$FIX" "$HM_C/tests/fixtures"
cp "$PLUGIN/tests/run-tests.sh" "$PLUGIN/tests/_lib.sh" "$HM_C/tests/"
printf 'trap "" TERM\nwhile :; do sleep 1; done\n' >"$HM_TMP/fake/engine.sh"
cat >"$HM_C/tests/section-detach.sh" <<'PROBE'
(sleep 3017 </dev/null >/dev/null 2>&1 & echo $! >"$HM_TMP/detach.pid")
check "the detached child is in the section's process group" "$$" "$(ps -o pgid= -p "$(cat "$HM_TMP/detach.pid")" | tr -d ' ')"
PROBE
cat >"$HM_C/tests/section-hang.sh" <<'PROBE'
(sleep 3018 </dev/null >/dev/null 2>&1 & echo $! >"$HM_TMP/hang.pid")
sleep 60
PROBE
cat >"$HM_C/tests/section-loop.sh" <<'PROBE'
(bash "$HM_TMP/fake/engine.sh" loop </dev/null >/dev/null 2>&1 & echo $! >"$HM_TMP/loop.pid")
check "the loop runs" "yes" "$(sleep 0.3; kill -0 "$(cat "$HM_TMP/loop.pid")" 2>/dev/null && echo yes)"
PROBE
# a child that starts a process group of its own (as hook-run.sh does with set -m), and its own
# child in that group, while the section hangs past its time limit
cat >"$HM_C/tests/section-newgroup.sh" <<'PROBE'
bash -c 'set -m; bash -c "sleep 3020 </dev/null >/dev/null 2>&1 & echo \$! >\"\$HM_TMP/newgroup-kid.pid\"; wait" </dev/null >/dev/null 2>&1 & echo $! >"$HM_TMP/newgroup.pid"; set +m; wait' </dev/null >/dev/null 2>&1 &
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$HM_TMP/newgroup-kid.pid" ] && break; sleep 0.2; done
check "the child is in a process group of its own" "other" "$([ "$(ps -o pgid= -p "$(cat "$HM_TMP/newgroup.pid")" | tr -d ' ')" != "$$" ] && echo other)"
sleep 60
PROBE
out="$(export HM_TMP; HERDR_GRAPH_TEST_PROC="$HM_TMP/no-proc" bash "$HM_C/tests/run-tests.sh" --timeout 5 --jobs 4 2>&1)"
sleep 0.5
hm_alive() { local p; p="$(cat "$HM_TMP/$1.pid" 2>/dev/null)"; [ -n "$p" ] && kill -0 "$p" 2>/dev/null && echo "alive: $p" || echo gone; }
check "no /proc: the section that exits passes" "SECTION detach" "$(grep '^SECTION detach' <<<"$out" | grep ' ok$')"
check "no /proc: its detached child is stopped when it ends" "gone" "$(hm_alive detach)"
check "no /proc: the hanging section times out" "FAIL hang: timed out after 5 s" "$out"
check "no /proc: its detached child is stopped with it" "gone" "$(hm_alive hang)"
check "no /proc: a child in a process group of its own times out with its section" "FAIL newgroup: timed out after 5 s" "$out"
check "no /proc: that child is stopped" "gone" "$(hm_alive newgroup)"
check "no /proc: and its own child in that group" "gone" "$(hm_alive newgroup-kid)"
check "no /proc: the loop left running is a FAIL of the suite" "FAIL suite: an engine.sh loop of a test still runs after its section: $(cat "$HM_TMP/loop.pid" 2>/dev/null) " "$out"
check "no /proc: and it is stopped" "gone" "$(hm_alive loop)"
for f in detach hang loop newgroup newgroup-kid; do p="$(cat "$HM_TMP/$f.pid" 2>/dev/null)"; [ -z "$p" ] || kill -9 "$p" 2>/dev/null; done

rm -rf "$HM_TMP"
unset -f hm_sum hm_alive
