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
# a timer the suite starts does not outlive it
(cd "$P_REPO" && HERDR_GRAPH_TICK_EVERY=1 bash "$PLUGIN/scripts/engine.sh" loop --ensure >/dev/null 2>&1)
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
rm -rf "$HM_TMP"
unset -f hm_sum
