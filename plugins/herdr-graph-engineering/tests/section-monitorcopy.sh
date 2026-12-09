#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: code mcwait evaluates each round
# section-monitorcopy.sh -- sourced by run-tests.sh; do not run standalone.
# A monitor lane follows the live install after an update (old-copy-ticks, for monitors):
# - a running feeder whose herdr copy is no longer the newest runs again from the live copy at its
#   next wake, with the same pid and arguments;
# - a monitor's brief names its scripts by the lane folder's live-scripts link, never by a versioned
#   install folder; a tick moves the link to a newer copy;
# - every record of monitor.sh probe and monitor.sh check names its probe, a cached one too.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

MC_TMP="$(cd "$(mktemp -d)" && pwd -P)"
MC_REPO="$MC_TMP/repo"
git init -q -b main "$MC_REPO" && git -C "$MC_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
MC_DIR="$MC_REPO/.git/herdr-graph"
MC_BIN="$MC_TMP/bin" && mkdir -p "$MC_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$MC_BIN/$k"; chmod +x "$MC_BIN/$k"; done
mccopy() { # dir version: a copy of the plugin, with that version
    mkdir -p "$1"
    cp -R "$PLUGIN/scripts" "$PLUGIN/patterns" "$PLUGIN/roles" "$PLUGIN/references" "$PLUGIN/.claude-plugin" "$1/"
    jq --arg v "$2" '.version = $v' "$PLUGIN/.claude-plugin/plugin.json" >"$1/.claude-plugin/plugin.json"
}
# mcx SCRIPTS-DIR SCRIPT ARGS...: a script of that copy in the test repository
mcx() {
    local sc="$1" s="$2"
    shift 2
    (cd "$MC_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_NEWEST \
        PATH="$FIX/stub-herdr:$MC_BIN:$PATH" HERDR_STUB_DIR="$MC_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_ENV=1 \
        HERDR_GRAPH_FEEDER_MIN=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$sc/$s.sh" "$@" </dev/null)
}
mcwait() { # seconds 'CODE': until the code succeeds, run again each round (bounded)
    local end=$((SECONDS + $1))
    while [ "$SECONDS" -lt "$end" ]; do eval "$2" && return 0; sleep 0.2; done
    return 1
}
mcprocs() { # stream: "pid args" of each feeder process of that stream (a subshell of one is not counted)
    ps -A -o pid=,ppid=,args= 2>/dev/null | MC_M="feeder.sh run --monitor mon --stream $1 --repo $MC_REPO" \
        awk 'index($0, ENVIRON["MC_M"]) {p[$1] = $2; a[$1] = $0} END {for (k in p) if (!(p[k] in p)) print a[k]}'
}

MC_BASE="$XDG_CONFIG_HOME/herdr/plugins/github-installations/mc.graph-abc"
MC_OLD="$MC_BASE/100-0/checkout/plugins/herdr-graph-engineering"
MC_LIVE="$MC_BASE/200-0/checkout/plugins/herdr-graph-engineering"
MC_NEXT="$MC_BASE/300-0/checkout/plugins/herdr-graph-engineering"
mccopy "$MC_OLD" 0.1.0

printf '{"agents": {"graph": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working", "cwd": "/o"}}}' >"$MC_TMP/state.json"
mcx "$PLUGIN/scripts" session set --key pane --value w1:p1 >/dev/null
mcx "$PLUGIN/scripts" session set --key orchestrator --value graph >/dev/null
mcx "$PLUGIN/scripts" lane new --repo "$MC_REPO" --lane mon --pattern monitor --idea "watch" --owner graph --input targets="cmd: echo ok" --input until="closed" >/dev/null 2>&1
# the workspace the engine starts the monitor agent in
mkdir -p "$MC_TMP/co-mon"
(cd "$MC_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --lane mon --kind worktree --id x --workspace w-mon --path "$MC_TMP/co-mon" --repo "$MC_REPO" >/dev/null 2>&1)
mkdir -p "$MC_DIR/reports"
printf '7\n' >"$MC_TMP/seven"
cat >"$MC_DIR/reports/mon-probes.yaml" <<EOF
probes:
  - name: seven
    read: "file: $MC_TMP/seven"
    every: 300
feeders:
  - {stream: rss, read: "cmd: cat '$MC_TMP/seven'", every: 1, kind: line}
EOF

echo "== monitorcopy: a feeder of an old herdr copy runs again from the live copy =="
out="$(mcx "$MC_OLD/scripts" feeder start --monitor mon --repo "$MC_REPO" 2>&1)"
check "the feeder starts from the only copy" "STARTED rss pid" "$out"
mcpid="$(mcprocs rss | awk '{print $1}')"
check "it runs the old copy's code" "$MC_OLD/scripts/feeder.sh" "$(mcprocs rss)"
# the update: herdr checks out a newer copy beside the old one
mccopy "$MC_LIVE" 0.2.0
mcwait 15 'mcprocs rss | grep -qF "$MC_LIVE/scripts/feeder.sh"'
check "at its next wake it runs the live copy's code" "$MC_LIVE/scripts/feeder.sh" "$(mcprocs rss)"
check_absent "and no code of the old copy" "$MC_OLD/scripts/" "$(mcprocs rss)"
check_eq "one feeder, the same process" "$mcpid" "$(mcprocs rss | awk '{print $1}')"
mcpts="$(grep -c . "$MC_DIR/streams/lanes/mon/s/rss/active.jsonl" 2>/dev/null)"
mcwait 10 '[ "$(grep -c . "$MC_DIR/streams/lanes/mon/s/rss/active.jsonl" 2>/dev/null)" -gt "${mcpts:-0}" ]'
check "and it keeps pushing" "ok" "$([ "$(grep -c . "$MC_DIR/streams/lanes/mon/s/rss/active.jsonl" 2>/dev/null)" -gt "${mcpts:-0}" ] && echo ok)"
mcx "$MC_LIVE/scripts" feeder stop --monitor mon --repo "$MC_REPO" >/dev/null 2>&1
mcwait 10 '[ -z "$(mcprocs rss)" ]'
check_eq "the section leaves no feeder running" "" "$(mcprocs rss)"

echo "== monitorcopy: every probe record names its probe, a cached one too =="
out="$(mcx "$PLUGIN/scripts" monitor probe --repo "$MC_REPO" --monitor mon 2>&1)"
check "a fresh record names its probe" '"probe":"seven"' "$out"
out="$(mcx "$PLUGIN/scripts" monitor probe --repo "$MC_REPO" --monitor mon 2>&1)"
check "a record inside the interval is cached" '"cached":true' "$out"
check "the cached record names its probe" "true" "$(jq -s 'length > 0 and all(.[]; .probe == "seven")' <<<"$out")"
out="$(mcx "$PLUGIN/scripts" monitor check --repo "$MC_REPO" --monitor mon 2>&1 | sed -n '/^== probes ==$/,/^$/p' | grep '^{')"
check "monitor.sh check: each probe record names its probe" "true" "$(jq -s 'length > 0 and all(.[]; has("probe") and .probe == "seven")' <<<"$out")"

echo "== monitorcopy: a monitor's brief names no versioned install folder =="
mcx "$MC_OLD/scripts" engine start --repo "$MC_REPO" --lane mon --node monitor >/dev/null 2>&1
mcbrief="$(cat "$MC_DIR"/reports/mon-monitor-*.brief.md 2>/dev/null)"
check "the brief names the lane folder's live-scripts link" "$MC_DIR/live-scripts/monitor.sh check --monitor mon" "$mcbrief"
check_absent "and not the old copy" "$MC_OLD/" "$mcbrief"
check_absent "nor the live copy's versioned folder" "$MC_LIVE/" "$mcbrief"
check_eq "the link names the live copy" "$MC_LIVE/scripts" "$(readlink "$MC_DIR/live-scripts")"
mccopy "$MC_NEXT" 0.3.0
mcx "$MC_LIVE/scripts" engine tick --repo "$MC_REPO" --no-gh >/dev/null 2>&1
check_eq "after the next update a tick moves the link to the newest copy" "$MC_NEXT/scripts" "$(readlink "$MC_DIR/live-scripts")"
mcx "$MC_NEXT/scripts" feeder stop --monitor mon --repo "$MC_REPO" >/dev/null 2>&1
mcwait 10 '[ -z "$(mcprocs rss)" ]'
check_eq "and no feeder is left running" "" "$(mcprocs rss)"

echo "== monitorcopy: the panel resolves a plugin file's stable name to the copy that runs =="
mcsrc() { bash -c '. "$1"; monitor_source "$2" "$3" "$4" ""' _ "$PLUGIN/scripts/src/view.sh" "$MC_REPO" "$@"; }
check_eq "a preset's stable name: the preset of this checkout" "$(cd "$PLUGIN/../monitors-extended/presets" && pwd -P)/plugin-perf.yaml" \
    "$(mcsrc my-watch plugin:monitors-extended/presets/plugin-perf.yaml)"
check_eq "session-monitor.sh's stable name: this copy's script" "$PLUGIN/scripts/session-monitor.sh" \
    "$(mcsrc my-watch plugin:herdr-graph-engineering/scripts/session-monitor.sh)"
check "the session monitor records its stable name" '"source=plugin:herdr-graph-engineering/scripts/session-monitor.sh"' "$(cat "$PLUGIN/scripts/session-monitor.sh")"

rm -rf "${MC_TMP:?}" "${MC_BASE:?}"
