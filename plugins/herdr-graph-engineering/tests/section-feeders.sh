#!/usr/bin/env bash
# section-feeders.sh -- sourced by run-tests.sh; do not run standalone.
# Stream feeders (scripts/feeder.sh, references/monitor.md "Feeders"): a background process that
# runs one guarded read on an interval and pushes its points to one data stream of a monitor lane.
# The declaration in the probes file, the guard (refused and unapproved reads never start), one
# feeder per stream (also from a second copy of the plugin), the push modes (value, an object of
# series, lines, json, changes only), the check (ok, silent, dead, stopped) and its restart, the
# lane's end (DONE or closed: the feeder ends itself), stop, and the engine's ensure step.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

FD_TMP="$(mktemp -d "${TEST_STATE:-${TMPDIR:-/tmp}}/feeders.XXXXXX")"
FD_REPO="$FD_TMP/repo"
git init -q -b main "$FD_REPO" && git -C "$FD_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
FD_DIR="$FD_REPO/.git/herdr-graph"
FD_BIN="$FD_TMP/bin" && mkdir -p "$FD_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$FD_BIN/$k"; chmod +x "$FD_BIN/$k"; done
FD_SCRIPTS="$PLUGIN/scripts"
fdx() { # script args...: a script of the plugin (or of FD_SCRIPTS) in the test repository
    local s="$1"; shift
    (cd "$FD_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$FD_TMP/config" \
        PATH="$FIX/stub-herdr:$FD_BIN:$PATH" HERDR_STUB_DIR="$FD_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_ENV=1 HERDR_GRAPH_FEEDER_MIN=1 \
        bash "$FD_SCRIPTS/$s.sh" "$@")
}
fd() { fdx feeder "$@" --repo "$FD_REPO"; }
# written whole by a rename: a running feeder that reads it in the middle of a write sees no
# truncated file (no declaration), which would end it
fd_probes() { cat >"$FD_DIR/reports/$1-probes.yaml.tmp" && mv -f "$FD_DIR/reports/$1-probes.yaml.tmp" "$FD_DIR/reports/$1-probes.yaml"; }
fd_wait() { # seconds command...: until the command succeeds, at most that many seconds
    local end=$((SECONDS + $1)); shift
    while [ "$SECONDS" -lt "$end" ]; do "$@" && return 0; sleep 0.2; done
    "$@"
}
fd_lines() { cat "$FD_DIR/streams/lanes/$1/s/$2/active.jsonl" 2>/dev/null | grep -c . ; }
fd_has() { [ "$(fd_lines "$1" "$2")" -ge "${3:-1}" ]; }
fd_procs() { # monitor stream: how many feeder processes run for it (a subshell of one is not counted)
    ps -A -o pid=,ppid=,args= 2>/dev/null | FD_M="feeder.sh run --monitor $1 --stream $2 --repo $FD_REPO" \
        awk 'index($0, ENVIRON["FD_M"]) {p[$1] = $2} END {n = 0; for (k in p) if (!(p[k] in p)) n++; print n}'
}
fd_gone() { [ "$(fd_procs "$1" "$2")" -eq 0 ]; }

fdx lane new --repo "$FD_REPO" --lane mon --pattern monitor --idea "watch" --owner graph --input targets="cmd: echo ok" --input until="closed" >/dev/null 2>&1
mkdir -p "$FD_DIR/reports"
# the reads: cat on files (echo and printf are no known read tools: the guard asks for approval)
printf '7\n' >"$FD_TMP/seven"; printf '9\n' >"$FD_TMP/nine"; printf 'a\nb\n' >"$FD_TMP/ab"; printf '5\n' >"$FD_TMP/five"

echo "== feeders: the declaration =="
out="$(fd check --monitor mon 2>&1)"; rc=$?
check_rc "a monitor with no probes file has no feeders (exit 0)" 0 "$rc"
check "it says so" "NO FEEDERS" "$out"
fd_probes mon <<'EOF'
probes:
  - name: ok
    read: "cmd: echo ok"
feeders:
  - stream: rss
    read: "cmd: echo 7"
    every: 0
    kind: line
    unit: MB
  - stream: rss
    read: "cmd: echo 8"
  - stream: Bad.Id
    read: "cmd: echo 1"
  - stream: web
    read: "http: https://example.org/"
  - stream: noread
EOF
out="$(fd list --monitor mon 2>&1)"; rc=$?
check_rc "a bad declaration exits 6" 6 "$rc"
check "every under the floor is raised to it" '"every":1' "$out"
check "the first feeder of a stream is kept" '"read":"cmd: echo 7"' "$out"
check "a second feeder of one stream is refused" "BAD FEEDER rss: one feeder per stream" "$out"
check "a bad stream id is refused" "BAD FEEDER Bad.Id: a stream id" "$out"
check "an http read is refused" "BAD FEEDER web: read is cmd:, file: or graph: health" "$out"
check "a feeder with no read is refused" "BAD FEEDER noread: read is cmd:, file: or graph: health" "$out"

echo "== feeders: the guard =="
fd_probes mon <<'EOF'
feeders:
  - {stream: bad, read: "cmd: rm -rf /tmp/x", every: 1}
  - {stream: ask, read: "cmd: some-unknown-tool --stats", every: 1}
EOF
out="$(fd start --monitor mon 2>&1)"; rc=$?
check_rc "a refused or unapproved read exits 6" 6 "$rc"
check "a write verb is refused" "REFUSED bad:" "$out"
check "an unknown command needs approval" "NEEDS APPROVAL ask:" "$out"
sleep 1
check_eq "no feeder runs for a refused read" "0" "$(fd_procs mon bad)"
check_eq "no feeder runs for an unapproved read" "0" "$(fd_procs mon ask)"

echo "== feeders: start, one per stream, the push modes =="
fd_probes mon <<EOF
feeders:
  - {stream: rss, read: "cmd: cat '$FD_TMP/seven'", every: 1, kind: line, unit: MB, series: engine}
  - {stream: two, read: "graph: health", parse: "jq:{load1: (.load1 // 0), procs: (.engine_procs // 0)}", every: 1, kind: line}
  - {stream: log, read: "file: $FD_TMP/ab", as: lines, every: 1, kind: log}
  - {stream: tab, read: "cmd: cat '$FD_TMP/seven'", parse: 'jq:{"t":"table","cols":["a"],"rows":[["1"]]}', as: json, every: 1}
  - {stream: same, read: "cmd: cat '$FD_TMP/five'", every: 1, changes: true}
EOF
out="$(fd start --monitor mon 2>&1)"; rc=$?
check_rc "start exits 0" 0 "$rc"
check "it starts each feeder" "STARTED rss pid" "$out"
check "the json feeder starts" "STARTED tab pid" "$out"
out="$(fd start --monitor mon 2>&1)"
check "a second start finds it running" "RUNNING rss pid" "$out"
check_eq "one process for the stream" "1" "$(fd_procs mon rss)"
# a second copy of the plugin (an installed copy and a checkout) finds the same feeder
mkdir -p "$FD_TMP/copy" && cp -R "$PLUGIN/scripts" "$FD_TMP/copy/scripts"
out="$(FD_SCRIPTS="$FD_TMP/copy/scripts" fd start --monitor mon 2>&1)"
check "another copy of the plugin finds it running" "RUNNING rss pid" "$out"
check_eq "still one process for the stream" "1" "$(fd_procs mon rss)"
fd_wait 8 fd_has mon rss 2
check "a value is pushed as a point of its series" '"y":7,"s":"engine"' "$(cat "$FD_DIR/streams/lanes/mon/s/rss/active.jsonl" 2>/dev/null)"
check "the stream gets its kind and unit" '"unit":"MB"' "$(cat "$FD_DIR/streams/lanes/mon/s/rss/meta.json" 2>/dev/null)"
fd_wait 8 fd_has mon two
check "an object of numbers is one pts record" '"t":"pts"' "$(cat "$FD_DIR/streams/lanes/mon/s/two/active.jsonl" 2>/dev/null)"
fd_wait 8 fd_has mon log 2
check "lines are log records" '"msg":"b"' "$(cat "$FD_DIR/streams/lanes/mon/s/log/active.jsonl" 2>/dev/null)"
fd_wait 8 test -s "$FD_DIR/streams/lanes/mon/s/tab/state.json"
check "json records are pushed as they are" '"cols":["a"]' "$(cat "$FD_DIR/streams/lanes/mon/s/tab/state.json" 2>/dev/null)"
sleep 3
check_eq "changes: true pushes an unchanged value once" "1" "$(fd_lines mon same)"

echo "== feeders: the check =="
out="$(fd check --monitor mon 2>&1)"; rc=$?
check_rc "fresh feeders: exit 0" 0 "$rc"
check "the check names each feeder ok" "FEEDER rss ok pid" "$out"
check "a changes-only feeder is ok while it runs" "FEEDER same ok" "$out"
pid="$(cut -d' ' -f1 "$FD_DIR/feeders/mon/rss.pid")"
kill "$pid" 2>/dev/null
fd_wait 5 fd_gone mon rss
out="$(fd check --monitor mon 2>&1)"; rc=$?
check_rc "a dead feeder: exit 1" 1 "$rc"
check "the check names it dead" "FEEDER rss dead" "$out"
out="$(fd check --monitor mon --restart 2>&1)"
check "check --restart starts it again" "RESTARTED rss pid" "$out"
check_eq "one process after the restart" "1" "$(fd_procs mon rss)"
fd_probes mon <<'EOF'
feeders:
  - {stream: quiet, read: "cmd: cat /nonexistent-feeder-file", every: 1, stale: 2}
EOF
out="$(fd start --monitor mon 2>&1)"
check "a feeder whose read fails starts" "STARTED quiet pid" "$out"
sleep 4
out="$(fd check --monitor mon 2>&1)"; rc=$?
check_rc "a silent feeder: exit 1" 1 "$rc"
check "the check names it silent" "FEEDER quiet silent" "$out"
check "with its last error" "exit 1 from cat" "$out"
check "a feeder no longer declared is stopped by the check" "STOPPED rss pid" "$out"
fd_wait 5 fd_gone mon rss
check_eq "the undeclared feeder's process is gone" "0" "$(fd_procs mon rss)"

echo "== feeders: stop, a changed declaration, the lane's end =="
out="$(fd stop --monitor mon 2>&1)"; rc=$?
check_rc "stop exits 0" 0 "$rc"
check "stop names each feeder" "STOPPED quiet pid" "$out"
fd_wait 5 fd_gone mon quiet
check_eq "its process is gone" "0" "$(fd_procs mon quiet)"
check_absent "its pid file is gone" "quiet.pid" "$(ls -A "$FD_DIR/feeders/mon" 2>/dev/null)"
fd_probes mon <<EOF
feeders:
  - {stream: rss, read: "cmd: cat '$FD_TMP/seven'", every: 1}
EOF
fd start --monitor mon >/dev/null 2>&1
pid1="$(cut -d' ' -f1 "$FD_DIR/feeders/mon/rss.pid")"
fd_probes mon <<EOF
feeders:
  - {stream: rss, read: "cmd: cat '$FD_TMP/nine'", every: 1}
EOF
out="$(fd ensure --monitor mon 2>&1)"
check "ensure restarts a feeder whose declaration changed" "RESTARTED rss pid" "$out"
pid2="$(cut -d' ' -f1 "$FD_DIR/feeders/mon/rss.pid")"
rc=0; [ "$pid1" != "$pid2" ] || rc=1; check_rc "a new process" 0 "$rc"
out="$(fd ensure --monitor mon 2>&1)"
check_eq "ensure is quiet when every feeder runs" "" "$out"
# a tick started from a terminal pane carries COLUMNS: ps then cuts each command line to that width,
# the feeder's marker is lost, and each tick started a second feeder (a restart loop with overlap)
out="$(COLUMNS=40 fd ensure --monitor mon 2>&1)"
check_eq "ensure with a narrow COLUMNS still finds the running feeder" "" "$out"
check_eq "it keeps the same process" "$pid2" "$(cut -d' ' -f1 "$FD_DIR/feeders/mon/rss.pid")"
check_eq "one feeder runs" "1" "$(fd_procs mon rss)"
lane_done "$FD_DIR/mon.yaml"
fd_wait 8 fd_gone mon rss
check_eq "a DONE lane's feeder ends itself" "0" "$(fd_procs mon rss)"
out="$(fd start --monitor mon 2>&1)"; rc=$?
check_rc "no feeder starts on a lane that is not monitoring" 6 "$rc"
check "it says why" "NOT MONITORING" "$out"

echo "== feeders: the engine starts them =="
yq -i '.state = "monitoring"' "$FD_DIR/mon.yaml"
fdx engine tick --repo "$FD_REPO" --lane mon --no-gh >/dev/null 2>&1
fd_wait 8 test "$(fd_procs mon rss)" -eq 1
check_eq "a tick of a monitoring lane starts its feeders" "1" "$(fd_procs mon rss)"
lane_done "$FD_DIR/mon.yaml"
fdx engine tick --repo "$FD_REPO" --lane mon --no-gh >/dev/null 2>&1
fd_wait 8 fd_gone mon rss
check_eq "a tick of a done lane stops them" "0" "$(fd_procs mon rss)"

echo "== feeders: a changes-only feeder after one failed read =="
yq -i '.state = "monitoring"' "$FD_DIR/mon.yaml"
fd stop --monitor mon >/dev/null 2>&1
fd_probes mon <<EOF
feeders:
  - {stream: once, read: "cmd: cat '$FD_TMP/five'", every: 1, changes: true}
EOF
fd start --monitor mon >/dev/null 2>&1
fd_wait 8 fd_has mon once
mv "$FD_TMP/five" "$FD_TMP/five.away"
fd_wait 8 test -f "$FD_DIR/feeders/mon/once.err"
check "a failed read writes the feeder's error" "exit 1 from cat" "$(cat "$FD_DIR/feeders/mon/once.err" 2>/dev/null)"
mv "$FD_TMP/five.away" "$FD_TMP/five"
fd_wait 8 test ! -f "$FD_DIR/feeders/mon/once.err"
out="$(fd check --monitor mon 2>&1)"; rc=$?
check_rc "the same value read again: the check exits 0" 0 "$rc"
check "the changes-only feeder is ok again" "FEEDER once ok" "$out"
check_eq "the unchanged value is not pushed again" "1" "$(fd_lines mon once)"

echo "== feeders: a paused lane =="
yq -i '.paused = {"text": "test pause", "at": "2026-12-07T00:00:00Z"}' "$FD_DIR/mon.yaml"
fd_wait 8 fd_gone mon once
check_eq "a paused lane's feeder ends itself" "0" "$(fd_procs mon once)"
out="$(fd check --monitor mon 2>&1)"; rc=$?
check_rc "the check of a paused lane exits 0" 0 "$rc"
check "it names the feeder stopped" "FEEDER once stopped (lane mon is paused)" "$out"
out="$(fd start --monitor mon 2>&1)"; rc=$?
check_rc "no feeder starts on a paused lane" 6 "$rc"
yq -i 'del(.paused)' "$FD_DIR/mon.yaml"

echo "== feeders: two starters at once =="
fd stop --monitor mon >/dev/null 2>&1
rm -f "$FD_DIR/feeders/mon/once.pid"
for _ in 1 2 3; do
    (cd "$FD_REPO" && exec env HERDR_GRAPH_FEEDER_MIN=1 setsid bash "$FD_SCRIPTS/feeder.sh" run --monitor mon --stream once --repo "$FD_REPO") </dev/null >/dev/null 2>&1 &
done
sleep 3
check_eq "three feeders started at once leave exactly one" "1" "$(fd_procs mon once)"
out="$(fd check --monitor mon 2>&1)"
check "and it runs with its pid file" "FEEDER once ok pid" "$out"


echo "== feeders: after, only new records (a cursor that survives a restart) =="
fd stop --monitor mon >/dev/null 2>&1
fd_probes mon <<EOF
feeders:
  - {stream: badafter, read: "cmd: cat '$FD_TMP/five'", after: .ts}
  - {stream: badpath, read: "cmd: cat '$FD_TMP/five'", as: json, after: "ts; halt"}
EOF
out="$(fd list --monitor mon 2>&1)"; rc=$?
check_rc "a bad after exits 6" 6 "$rc"
check "after needs as: json" "BAD FEEDER badafter: after needs as: json" "$out"
check "after is a jq path" "BAD FEEDER badpath: after is a jq path" "$out"
printf '%s\n' '{"ts":1000,"total_ms":2000}' '{"ts":1010,"total_ms":3000}' >"$FD_TMP/tt.jsonl"
fd_probes mon <<EOF
feeders:
  - {stream: tt, read: "cmd: tail -n 50 '$FD_TMP/tt.jsonl'", parse: 'jq:{t: "pts", ts: (.ts * 1000), y: {total: (.total_ms / 1000)}}', as: json, after: .ts, every: 1, kind: line}
EOF
out="$(fd list --monitor mon 2>&1)"
check "list shows the after path" '"after":".ts"' "$out"
fd start --monitor mon >/dev/null 2>&1
fd_wait 8 fd_has mon tt 2
sleep 3
check_eq "each record is pushed once" "2" "$(fd_lines mon tt)"
check "a record keeps its own time" '"ts":1010000' "$(cat "$FD_DIR/streams/lanes/mon/s/tt/active.jsonl" 2>/dev/null)"
check_eq "the cursor holds the last pushed key" "1010000" "$(cat "$FD_DIR/feeders/mon/tt.cursor" 2>/dev/null)"
out="$(fd check --monitor mon 2>&1)"; rc=$?
check_rc "an after feeder with no new record is ok" 0 "$rc"
check "the check names it ok" "FEEDER tt ok" "$out"
printf '%s\n' '{"ts":1020,"total_ms":4000}' >>"$FD_TMP/tt.jsonl"
fd_wait 8 fd_has mon tt 3
check_eq "a new record is pushed alone" "3" "$(fd_lines mon tt)"
fd stop --monitor mon >/dev/null 2>&1
fd start --monitor mon >/dev/null 2>&1
sleep 3
check_eq "a restart pushes no record again" "3" "$(fd_lines mon tt)"
fd stop --monitor mon >/dev/null 2>&1
rm -f "$FD_DIR/feeders/mon/tt.cursor"
fd start --monitor mon >/dev/null 2>&1
sleep 3
check_eq "with no cursor file the stream's last record is the cursor" "3" "$(fd_lines mon tt)"
printf '%s\n' '{"ts":1030,"total_ms":5000}' >>"$FD_TMP/tt.jsonl"
fd_wait 8 fd_has mon tt 4
check_eq "and the next record is pushed" "4" "$(fd_lines mon tt)"

fd stop --monitor mon >/dev/null 2>&1
