#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal SKILL.md text
# section-sessionmonitor.sh -- sourced by run-tests.sh; do not run standalone.
# The session monitor: one monitor lane per orchestrator session (session-monitor-<session>) that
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
ms() { local s="$1"; shift; (cd "${M_CWD:-$M_REPO}" && env PATH="$M_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$M_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
mdir() { git -C "$1" rev-parse --path-format=absolute --git-common-dir; }
mlane() { printf '%s/herdr-graph/%s.yaml' "$(mdir "$1")" "$2"; }
mcount() { find "$(mdir "$M_REPO")/herdr-graph" "$(mdir "$M_REPO2")/herdr-graph" -maxdepth 1 -name 'session-monitor-*.yaml' 2>/dev/null | wc -l | tr -d ' '; }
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
check "start.sh with it on starts it" "SESSION MONITOR STARTED session-monitor-graph" "$out"
f="$(mlane "$M_REPO" session-monitor-graph)"
check "a monitor lane with the session's fixed name" "monitor" "$(yq -r .pattern "$f" 2>/dev/null)"
check "queued: the engine starts it at its next tick" "now" "$(yq -r .queue.after "$f" 2>/dev/null)"
check "on a read-only branch" "look/session-monitor-graph" "$(yq -r .branch "$f" 2>/dev/null)"
check "owned by the orchestrator" "graph" "$(yq -r .owner "$f" 2>/dev/null)"
tg="$(yq -r .inputs.targets "$f" 2>/dev/null)"
check "it watches the open lanes" "alpha" "$tg"
check "and the host's health" "session-monitor.sh\" health" "$tg"
check_absent "never itself" "session-monitor-graph," "$tg"
check "ensure again: the same one" "SESSION MONITOR RUNNING session-monitor-graph" "$(ms session-monitor ensure --session graph)"
check "resume.sh: the same one" "SESSION MONITOR RUNNING session-monitor-graph" "$(ms resume --session graph 2>&1)"
check "from another repository: the same one" "SESSION MONITOR RUNNING session-monitor-graph" "$(ms session-monitor ensure --session graph --repo "$M_REPO2")"
check_eq "never a second one" "1" "$(mcount)"
check "status names it" "SESSION MONITOR RUNNING session-monitor-graph" "$(ms session-monitor status --session graph)"
check "another session gets its own name" "session-monitor-graph-2" "$(ms session-monitor name --session graph-2)"

echo "== session monitor: the watched set follows the lanes =="
ms lane new --repo "$M_REPO" --lane beta --pattern investigate --idea y --owner graph >/dev/null
ms session-monitor sync --repo "$M_REPO" >/dev/null; rc=$?
check_rc "sync: a new lane joins (the tick that lane.sh new asks for may sync it first)" 0 "$rc"
check "beta is watched" "beta" "$(ms monitor targets --repo "$M_REPO" --monitor session-monitor-graph)"
check "sync with no change: nothing" "" "$(ms session-monitor sync --repo "$M_REPO")"
lane_close_fixture ms "$M_REPO" alpha >/dev/null 2>&1
ms session-monitor sync --repo "$M_REPO" >/dev/null
tg="$(ms monitor targets --repo "$M_REPO" --monitor session-monitor-graph)"
check_absent "a closed lane leaves" "lane alpha" "$tg"
check "the health target stays" "session-monitor.sh\" health" "$tg"
# the engine's tick keeps it current (the monitor stays queued here: no worktree in this test)
ms lane set --repo "$M_REPO" --lane session-monitor-graph --key after --value user >/dev/null
ms lane new --repo "$M_REPO" --lane gamma --pattern investigate --idea z --owner graph >/dev/null
ms engine tick --repo "$M_REPO" --no-gh >/dev/null 2>&1
check "the engine's tick adds a new lane" "gamma" "$(ms monitor targets --repo "$M_REPO" --monitor session-monitor-graph)"

echo "== session monitor: host health, read-only =="
cat >"$M_TMP/bin/ps" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' " 101  2000 bash /p/scripts/engine.sh loop" " 102  3000 bash /p/scripts/engine.sh tick --act" " 103  500 vim notes"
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
touch -d '2000-01-01 00:00:00' "$(mdir "$M_REPO")/herdr-graph/.tick"
out="$(ms session-monitor health --repo "$M_REPO")"
check "an old tick lock: a warning" "tick lock: held by 999 for" "$out"
check "past its limit" "WARN: over 600 s" "$out"
rm -rf "${M_REPO:?}/.git/herdr-graph/.tick"
out="$(M_GH_OUT='[{"status":"completed","conclusion":"failure","headSha":"0123456789","workflowName":"CI"}]' ms session-monitor health --repo "$M_REPO")"
check "main's CI failed: a warning" "main CI: failure (CI, 0123456) WARN" "$out"
rm -f "$M_TMP/bin/gh"
out="$(PATH="$M_TMP/bin:$FIX/stub-herdr:/usr/bin:/bin" ms session-monitor health --repo "$M_REPO")"
check "no gh: main's CI is unknown, never a failure" "main CI: unknown" "$out"

echo "== session monitor: off stops it =="
ms session setting session-monitor off >/dev/null
out="$(ms session-monitor stop --session graph 2>&1)"
check "stop: STOP -> DONE" "SESSION MONITOR STOPPED session-monitor-graph" "$out"
check "the lane is done" "done" "$(yq -r .state "$(mlane "$M_REPO" session-monitor-graph)" 2>/dev/null)"
check "on the user's word" "session monitor turned off" "$(yq -r .user_done "$(mlane "$M_REPO" session-monitor-graph)" 2>/dev/null)"
check "stop again: nothing to stop" "SESSION MONITOR NONE" "$(ms session-monitor stop --session graph 2>&1)"
check "ensure with it off starts nothing" "SESSION MONITOR off" "$(ms session-monitor ensure --session graph)"

rm -rf "${M_TMP:?}"
export XDG_STATE_HOME="$M_STATE_OLD"
unset -f ms mdir mlane mcount
