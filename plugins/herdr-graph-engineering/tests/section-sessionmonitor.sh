#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal SKILL.md text
# section-sessionmonitor.sh -- sourced by run-tests.sh; do not run standalone.
# The session monitor: one monitor lane per orchestrator session (monitor-session-<session>; one
# with the old name session-monitor-<session> is still found) that
# watches every open lane and the host's health. The setting session-monitor (off by default,
# session scope), its skill, the startup offer, the auto-start of start.sh and resume.sh while it is
# on, one per session, a watched set that follows the lanes, read-only health probes.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

M_TMP="$(mktemp -d)"
M_REPO="$M_TMP/repo" M_REPO2="$M_TMP/repo2"
for r in "$M_REPO" "$M_REPO2"; do
    git init -q -b main "$r" && git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
done
mkdir -p "$M_TMP/bin"
M_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$M_TMP/state"
ms() { local s="$1"; shift; (cd "${M_CWD:-$M_REPO}" && env HERDR_GRAPH_SESSION=graph GRAPH_GH="$M_TMP/bin/gh" HERDR_GRAPH_GH_PER_MIN=0 PATH="$M_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$M_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 HERDR_GRAPH_SM_PROC_STAT="$M_TMP/no-proc-stat" bash "$PLUGIN/scripts/$s.sh" "$@"); }
mdir() { git -C "$1" rev-parse --path-format=absolute --git-common-dir; }
mlane() { printf '%s/herdr-graph/%s.yaml' "$(mdir "$1")" "$2"; }
mcount() { find "$(mdir "$M_REPO")/herdr-graph" "$(mdir "$M_REPO2")/herdr-graph" -maxdepth 1 \( -name 'monitor-session-*.yaml' -o -name 'session-monitor-*.yaml' \) 2>/dev/null | wc -l | tr -d ' '; }
printf '%s' '{"agents": {"o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "idle"}}}' >"$M_TMP/state.json"
ms session set --key pane --value w1:p1 >/dev/null
ms session set --key orchestrator --value graph >/dev/null

echo "== session monitor: the setting =="
check "off by default" "SESSION-MONITOR off (default)" "$(ms session setting session-monitor status)"
check "on for the session" "SESSION-MONITOR on for this session" "$(ms session setting session-monitor on)"
check "kept in the session file" "SESSION-MONITOR on (session)" "$(ms session setting session-monitor status)"
check "off for the session" "SESSION-MONITOR off for this session" "$(ms session setting session-monitor off)"
check "off is kept" "SESSION-MONITOR off (session)" "$(ms session setting session-monitor status)"
check "clear: the default again" "SESSION-MONITOR cleared" "$(ms session setting session-monitor clear)"
check "after clear: off (default)" "SESSION-MONITOR off (default)" "$(ms session setting session-monitor status)"
ms session setting session-monitor on --repo "$M_REPO" >/dev/null 2>&1; rc=$?
check_rc "the session scope only" 2 "$rc"
ms session setting session-monitor maybe >/dev/null 2>&1; rc=$?
check_rc "only on, off, status or clear" 2 "$rc"
check "the startup settings block shows it" "SESSION-MONITOR off (default)" "$(ms resume --settings --session graph)"
check "the settings table holds it" '| `session-monitor` |' "$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "the settings skill names it" "session-monitor" "$(sed -n 3p "$PLUGIN/skills/settings/SKILL.md")"

echo "== session monitor: the skill =="
M_SKILL="$(cat "$PLUGIN/skills/session-monitor/SKILL.md" 2>/dev/null)"
check "the skill exists, with its name" "name: session-monitor" "$M_SKILL"
check "it sets the setting" "session.sh\" setting session-monitor" "$M_SKILL"
check "on starts it at once" "session-monitor.sh\" ensure" "$M_SKILL"
check "off stops it" "session-monitor.sh\" stop" "$M_SKILL"
check "status shows it" "session-monitor.sh\" status" "$M_SKILL"
check "its triggers" "/herdr-graph-engineering:session-monitor on" "$M_SKILL"
check_absent "no angle brackets in the description (Codex)" "<" "$(sed -n 3p "$PLUGIN/skills/session-monitor/SKILL.md" 2>/dev/null)"

echo "== session monitor: the startup offer =="
M_ORCH="$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "orchestrate offers it once per session" "Start the session monitor?" "$M_ORCH"
check "with Off first" 'Start the session monitor?", **Off** first' "$M_ORCH"
check "never after a compaction" "session monitor" "$(grep -F 'Start the session monitor?' <<<"$M_ORCH" | grep -F 'compaction')"

echo "== session monitor: nothing while it is off =="
ms lane new --repo "$M_REPO" --lane alpha --pattern investigate --idea x --owner graph >/dev/null
check "ensure with the setting off starts nothing" "SESSION MONITOR off" "$(ms session-monitor ensure --session graph)"
check_eq "no monitor lane" "0" "$(mcount)"
out="$(HERDR_PANE_ID=w1:p1 ms start --session graph 2>&1)"
check_absent "start.sh with it off: no monitor" "SESSION MONITOR STARTED" "$out"
ms resume --session graph >/dev/null 2>&1
check_eq "resume.sh with it off: no monitor lane" "0" "$(mcount)"

echo "== session monitor: on starts one, one per session =="
ms session setting session-monitor on >/dev/null
out="$(HERDR_PANE_ID=w1:p1 ms start --session graph 2>&1)"
check "start.sh with it on starts it" "SESSION MONITOR STARTED monitor-session-graph" "$out"
f="$(mlane "$M_REPO" monitor-session-graph)"
check "a monitor lane with the session's fixed name" "monitor" "$(yq -r .pattern "$f" 2>/dev/null)"
check "queued: the engine starts it at its next tick" "now" "$(yq -r .queue.after "$f" 2>/dev/null)"
check "on a read-only branch" "look/monitor-session-graph" "$(yq -r .branch "$f" 2>/dev/null)"
check "owned by the orchestrator" "graph" "$(yq -r .owner "$f" 2>/dev/null)"
tg="$(yq -r .inputs.targets "$f" 2>/dev/null)"
check "it watches the open lanes" "alpha" "$tg"
check "and the host's health" "session-monitor.sh\" health" "$tg"
check_absent "never itself" "monitor-session-graph," "$tg"
check "it records the file it is based on (the panel's from:)" "/scripts/session-monitor.sh" "$(yq -r .inputs.source "$f" 2>/dev/null)"
check "ensure again: the same one" "SESSION MONITOR RUNNING monitor-session-graph" "$(ms session-monitor ensure --session graph)"
check "resume.sh: the same one" "SESSION MONITOR RUNNING monitor-session-graph" "$(ms resume --session graph 2>&1)"
check "from another repository: the same one" "SESSION MONITOR RUNNING monitor-session-graph" "$(ms session-monitor ensure --session graph --repo "$M_REPO2")"
check_eq "never a second one" "1" "$(mcount)"
check "status names it" "SESSION MONITOR RUNNING monitor-session-graph" "$(ms session-monitor status --session graph)"
check "another session gets its own name" "monitor-session-graph-2" "$(ms session-monitor name --session graph-2)"

echo "== session monitor: the watched set follows the lanes =="
ms lane new --repo "$M_REPO" --lane beta --pattern investigate --idea y --owner graph >/dev/null
ms session-monitor sync --repo "$M_REPO" >/dev/null; rc=$?
check_rc "sync: a new lane joins (the tick that lane.sh new asks for may sync it first)" 0 "$rc"
check "beta is watched" "beta" "$(ms monitor targets --repo "$M_REPO" --monitor monitor-session-graph)"
check "sync with no change: nothing" "" "$(ms session-monitor sync --repo "$M_REPO")"
lane_close_fixture ms "$M_REPO" alpha >/dev/null 2>&1
ms session-monitor sync --repo "$M_REPO" >/dev/null
tg="$(ms monitor targets --repo "$M_REPO" --monitor monitor-session-graph)"
check_absent "a closed lane leaves" "lane alpha" "$tg"
check "the health target stays" "session-monitor.sh\" health" "$tg"
# the engine's tick keeps it current (the monitor stays queued here: no worktree in this test)
ms lane set --repo "$M_REPO" --lane monitor-session-graph --key after --value user >/dev/null
ms lane new --repo "$M_REPO" --lane gamma --pattern investigate --idea z --owner graph >/dev/null
ms engine tick --repo "$M_REPO" --no-gh >/dev/null 2>&1
check "the engine's tick adds a new lane" "gamma" "$(ms monitor targets --repo "$M_REPO" --monitor monitor-session-graph)"
# one stable command path: a second copy of the plugin (the installed one beside a checkout) syncs
# the same target, so the health command never flips between the two folders
mkdir -p "$M_TMP/copy2" && cp -R "$PLUGIN/scripts" "$PLUGIN/.claude-plugin" "$M_TMP/copy2/"
ms2() { local s="$1"; shift; (cd "$M_REPO" && env HERDR_GRAPH_SESSION=graph PATH="$M_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$M_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$M_TMP/copy2/scripts/$s.sh" "$@"); }
f="$(mlane "$M_REPO" monitor-session-graph)"
before="$(cksum <"$f")"
check_eq "sync from another copy: nothing to change" "" "$(ms2 session-monitor sync --repo "$M_REPO" 2>&1)"
check_eq "sync from another copy: the lane file stays the same (no history line)" "$before" "$(cksum <"$f")"
ms lane new --repo "$M_REPO" --lane delta2 --pattern investigate --idea w --owner graph >/dev/null
ms2 session-monitor sync --repo "$M_REPO" >/dev/null
tg="$(yq -r .inputs.targets "$f" 2>/dev/null)"
check "a lane change from another copy: the lane joins" "delta2" "$tg"
check "a lane change from another copy: the health command keeps its first path" "bash \"$PLUGIN/scripts/session-monitor.sh\" health" "$tg"
check_absent "a lane change from another copy: never the other copy's path" "copy2" "$tg"
ms session-monitor sync --repo "$M_REPO" >/dev/null
check_eq "sync again from the first copy: the lane file stays the same" "$(cksum <"$f")" "$(ms session-monitor sync --repo "$M_REPO" >/dev/null; cksum <"$f")"
lane_close_fixture ms "$M_REPO" delta2 >/dev/null 2>&1
ms session-monitor sync --repo "$M_REPO" >/dev/null
# the current installed copy wins: herdr keeps the old copy after an update, and the probe guard
# trusts only the copy herdr serves now, so the health target moves to it once, and stays
mkdir -p "$M_TMP/inst/1-0" "$M_TMP/inst/2-0" "$M_TMP/bin3"
cp -R "$PLUGIN/scripts" "$PLUGIN/.claude-plugin" "$PLUGIN/herdr-plugin.toml" "$M_TMP/inst/1-0/"
cp -R "$PLUGIN/scripts" "$PLUGIN/.claude-plugin" "$PLUGIN/herdr-plugin.toml" "$M_TMP/inst/2-0/"
cat >"$M_TMP/bin3/herdr" <<EOF
#!/usr/bin/env bash
if [ "\$*" = "plugin list --json" ]; then
    printf '{"result":{"plugins":[{"plugin_id":"herdr-graph-engineering.graph","plugin_root":"%s"}]}}\n' "\$(cat "$M_TMP/inst.current")"
    exit 0
fi
exec "$FIX/stub-herdr/herdr" "\$@"
EOF
chmod +x "$M_TMP/bin3/herdr"
ms3() { local s="$1" c="$2"; shift 2; (cd "$M_REPO" && env HERDR_GRAPH_SESSION=graph PATH="$M_TMP/bin3:$M_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$M_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$c/scripts/$s.sh" "$@"); }
printf '%s' "$M_TMP/inst/1-0" >"$M_TMP/inst.current"
ms3 session-monitor "$PLUGIN" sync --repo "$M_REPO" >/dev/null
check "installed copy: the health target moves from the checkout to it" "bash \"$M_TMP/inst/1-0/scripts/session-monitor.sh\" health" "$(yq -r .inputs.targets "$f" 2>/dev/null)"
printf '%s' "$M_TMP/inst/2-0" >"$M_TMP/inst.current"
ms3 session-monitor "$M_TMP/inst/1-0" sync --repo "$M_REPO" >/dev/null
tg="$(yq -r .inputs.targets "$f" 2>/dev/null)"
check "an update: the target moves to the current copy, also from the old copy" "bash \"$M_TMP/inst/2-0/scripts/session-monitor.sh\" health" "$tg"
check_absent "an update: never the old copy that still exists" "inst/1-0" "$tg"
before="$(cksum <"$f")"
check_eq "an update, sync again (any copy): nothing to change" "" "$(ms3 session-monitor "$PLUGIN" sync --repo "$M_REPO" 2>&1; ms3 session-monitor "$M_TMP/inst/2-0" sync --repo "$M_REPO" 2>&1)"
check_eq "an update, sync again: the lane file stays the same (no churn)" "$before" "$(cksum <"$f")"
# back to the checkout's own path for the tests below (no installed copy found: the target stays)
# shellcheck disable=SC2001  # sed replaces a path that holds slashes
ms lane set --repo "$M_REPO" --lane monitor-session-graph --key targets --value "$(sed "s#$M_TMP/inst/2-0#$PLUGIN#" <<<"$tg")" >/dev/null

echo "== session monitor: host health, read-only =="
cat >"$M_TMP/bin/ps" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' " 101  2000 bash /p/scripts/engine.sh loop" " 102  3000 bash /p/scripts/engine.sh tick --act" " 103  500 vim notes" " 105  2200000 shellcheck -x /p/scripts/engine.sh /p/scripts/lane.sh" " 106  900 grep engine.sh x"
[ -z "${M_TWO_LOOPS:-}" ] || printf '%s\n' " 104  2500 bash /q/scripts/engine.sh loop"
EOF
cat >"$M_TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
ok='[{"status":"completed","conclusion":"success","headSha":"abcdef1234567","workflowName":"CI"}]'
printf '%s\n' "${M_GH_OUT:-$ok}"
EOF
chmod +x "$M_TMP/bin/ps" "$M_TMP/bin/gh"
before="$(find "$(mdir "$M_REPO")/herdr-graph" -type f -exec cksum {} + 2>/dev/null | sort)"
out="$(ms session-monitor health --repo "$M_REPO")"
check "one engine loop is ok" "engine loops: 1 (ok)" "$out"
check "the engine processes' memory" "engine memory: 5000 KB in 2 processes" "$out"
check "no tick lock" "tick lock: free" "$out"
check "the load" "load:" "$out"
check "main's CI" "main CI: success (CI, abcdef1)" "$out"
check "all ok" "HEALTH ok" "$out"
check_eq "health writes nothing" "$before" "$(find "$(mdir "$M_REPO")/herdr-graph" -type f -exec cksum {} + 2>/dev/null | sort)"
out="$(M_TWO_LOOPS=1 ms session-monitor health --repo "$M_REPO")"
check "two engine loops: a warning" "engine loops: 2 (WARN: exactly 1 expected)" "$out"
check "a warning in the first line" "HEALTH WARN" "$(head -1 <<<"$out")"
mkdir -p "$(mdir "$M_REPO")/herdr-graph/.tick" && echo 999 >"$(mdir "$M_REPO")/herdr-graph/.tick/pid"
touch -t 200001010000.00 "$(mdir "$M_REPO")/herdr-graph/.tick"
out="$(ms session-monitor health --repo "$M_REPO")"
check "an old tick lock: a warning" "tick lock: held by 999 for" "$out"
check "past its limit" "WARN: over 600 s" "$out"
rm -rf "${M_REPO:?}/.git/herdr-graph/.tick"
out="$(M_GH_OUT='[{"status":"completed","conclusion":"failure","headSha":"0123456789","workflowName":"CI"}]' ms session-monitor health --repo "$M_REPO")"
check "main's CI failed: a warning" "main CI: failure (CI, 0123456) WARN" "$out"
out="$(M_GH_OUT='[{"status":"completed","conclusion":"success","headSha":"1111111aaaa","workflowName":"changelog"},{"status":"completed","conclusion":"failure","headSha":"2222222bbbb","workflowName":"ci"},{"status":"completed","conclusion":"success","headSha":"3333333cccc","workflowName":"ci"}]' ms session-monitor health --repo "$M_REPO")"
check "the newest run is a changelog success, the newest ci run failed: a warning" "main CI: failure (ci, 2222222) WARN" "$out"
rm -f "$M_TMP/bin/gh"
rm -rf "${XDG_STATE_HOME:?}/herdr-graph/gh/main-ci"
out="$(PATH="$M_TMP/bin:$FIX/stub-herdr:/usr/bin:/bin" ms session-monitor health --repo "$M_REPO")"
check "no gh: main's CI is unknown, never a failure" "main CI: unknown" "$out"
# two plugin copies: the loop runs one (loop.code), the hooks another (hook.code, copy_handover)
M_LS="$XDG_STATE_HOME/herdr-graph"
mkdir -p "$M_LS"
printf '%s\n' /inst/scripts >"$M_LS/loop.code"
printf '%s\n' /inst/scripts >"$M_LS/hook.code"
out="$(ms session-monitor health --repo "$M_REPO")"
check "the loop and the hooks run one copy: ok" "plugin copy: loop and hooks run /inst/scripts (ok)" "$out"
printf '%s\n' /checkout/scripts >"$M_LS/hook.code"
out="$(ms session-monitor health --repo "$M_REPO")"
check "the hooks run another copy than the loop: a warning" "plugin copy: the loop runs /inst/scripts, the hooks run /checkout/scripts (WARN: two copies run)" "$out"
check "a warning in the first line" "HEALTH WARN" "$(head -1 <<<"$out")"
rm -f "$M_LS/loop.code" "$M_LS/hook.code"

echo "== session monitor: a lane with the old name is still the session's monitor =="
ms monitor finding raise --repo "$M_REPO" --monitor monitor-session-graph --id F1 --symptom "gamma waits" --evidence "history line 2" --action none --tier safe --confidence high --undo none >/dev/null 2>&1
ms monitor tell --repo "$M_REPO" --monitor monitor-session-graph --text "also watch delta" >/dev/null 2>&1
M_GD="$(mdir "$M_REPO")/herdr-graph"
printf 'probes:\n  - name: up\n    read: "cmd: true"\n' >"$M_GD/reports/monitor-session-graph-probes.yaml"
check "rename to the old name" "RENAMED monitor-session-graph session-monitor-graph" "$(ms lane rename --repo "$M_REPO" --lane monitor-session-graph --to session-monitor-graph 2>&1)"
check "ensure finds the old name: no second one" "SESSION MONITOR RUNNING session-monitor-graph" "$(ms session-monitor ensure --session graph)"
check "resume.sh finds the old name" "SESSION MONITOR RUNNING session-monitor-graph" "$(ms resume --session graph 2>&1)"
check "status finds the old name" "SESSION MONITOR RUNNING session-monitor-graph" "$(ms session-monitor status --session graph)"
check_eq "never a second one beside the old name" "1" "$(mcount)"
ms lane new --repo "$M_REPO" --lane delta --pattern investigate --idea d --owner graph >/dev/null
ms session-monitor sync --repo "$M_REPO" >/dev/null
check "sync keeps the old name's watched set current" "delta" "$(ms monitor targets --repo "$M_REPO" --monitor session-monitor-graph)"

echo "== lane.sh rename: a monitor keeps its findings, inbox and probes =="
check_absent "the status file left the new name" "x" "$([ -e "$M_GD/monitor-session-graph-status.json" ] && echo x)"
check "the status file has the old name" "session-monitor-graph" "$(jq -r .monitor "$M_GD/session-monitor-graph-status.json" 2>/dev/null)"
check "its finding moved" "gamma waits" "$(ms monitor status --repo "$M_REPO" --monitor session-monitor-graph 2>&1)"
check "its findings file moved" "gamma waits" "$(cat "$M_GD/reports/session-monitor-graph-findings.md" 2>/dev/null)"
check "its probes file moved" "name: up" "$(cat "$M_GD/reports/session-monitor-graph-probes.yaml" 2>/dev/null)"
check "its inbox moved" "also watch delta" "$(ms monitor inbox --repo "$M_REPO" --monitor session-monitor-graph 2>&1)"
check "its targets moved" "delta" "$(ms monitor targets --repo "$M_REPO" --monitor session-monitor-graph)"
check "and back to the new name" "RENAMED session-monitor-graph monitor-session-graph" "$(ms lane rename --repo "$M_REPO" --lane session-monitor-graph --to monitor-session-graph 2>&1)"
check "the finding follows again" "gamma waits" "$(ms monitor status --repo "$M_REPO" --monitor monitor-session-graph 2>&1)"
check "the probes file follows again" "name: up" "$(cat "$M_GD/reports/monitor-session-graph-probes.yaml" 2>/dev/null)"
check_absent "nothing stays under the old name" "session-monitor-graph" "$(ls "$M_GD" "$M_GD/reports")"
ms monitor finding clear --repo "$M_REPO" --monitor monitor-session-graph --id F1 --reason "test end" >/dev/null 2>&1

echo "== session monitor: off stops it =="
ms session setting session-monitor off >/dev/null
out="$(ms session-monitor stop --session graph 2>&1)"
check "stop: STOP -> DONE" "SESSION MONITOR STOPPED monitor-session-graph" "$out"
check "the lane is done" "done" "$(yq -r .state "$(mlane "$M_REPO" monitor-session-graph)" 2>/dev/null)"
check "on the user's word" "session monitor turned off" "$(yq -r .user_done "$(mlane "$M_REPO" monitor-session-graph)" 2>/dev/null)"
check "stop again: nothing to stop" "SESSION MONITOR NONE" "$(ms session-monitor stop --session graph 2>&1)"
check "ensure with it off starts nothing" "SESSION MONITOR off" "$(ms session-monitor ensure --session graph)"

echo "== lane.sh new: a monitor lane is named monitor-<slug> =="
out="$(ms lane new --repo "$M_REPO2" --lane ci-monitor --pattern monitor --idea w --input targets=alpha 2>&1)"
check "another name: a warning that names the form" "WARNING: LANE NAME: a monitor lane is named monitor-<slug>, for example monitor-ci" "$out"
check "the lane is made all the same" "monitor" "$(yq -r .pattern "$(mlane "$M_REPO2" ci-monitor)" 2>/dev/null)"
check_absent "monitor-<slug>: no warning" "WARNING: LANE NAME" "$(ms lane new --repo "$M_REPO2" --lane monitor-ci --pattern monitor --idea w --input targets=alpha 2>&1)"
check_absent "another pattern: no warning" "WARNING: LANE NAME" "$(ms lane new --repo "$M_REPO2" --lane ci-look --pattern investigate --idea w 2>&1)"

# every loop this section started, by its path, until none is left (run-tests.sh: LEFTOVER)
stop_loops
rm -rf "${M_TMP:?}"
export XDG_STATE_HOME="$M_STATE_OLD"
unset -f ms mdir mlane mcount
