#!/usr/bin/env bash
# section-streams.sh -- sourced by run-tests.sh; do not run standalone.
# The monitors' data streams (src/stream.sh, monitor.sh push and streams; slice S1 of the data
# pane): the schema and record classes, caps, stream names, the lane budget with eviction, the
# stream cap, stopped writers at every point, the latest state, sanitizing and masking, the engine's
# retention pass, the all-lanes cap, lane admission at the 64-lane boundary, the one open-lane
# count, and the lane's life (close, delete, rename, restore) between admission and write.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# the scratch folder is under the runner's TEST_STATE: its EXIT trap removes it, also on a signal or
# a timeout. No file of this section may pass 16 MiB (ulimit -f, 1 KiB blocks in bash): a fixture
# that writes without a bound stops there instead of filling the disk.
ST_TMP="$(mktemp -d "${TEST_STATE:-${TMPDIR:-/tmp}}/streams.XXXXXX")"
ulimit -f 16384 2>/dev/null || true
ST_REPO="$ST_TMP/repo"
git init -q -b main "$ST_REPO" && git -C "$ST_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
ST_DIR="$ST_REPO/.git/herdr-graph"
ST_ROOT="$ST_DIR/streams"
ST_BIN="$ST_TMP/bin" && mkdir -p "$ST_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$ST_BIN/$k"; chmod +x "$ST_BIN/$k"; done
st() { local s="$1"; shift; (cd "$ST_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$ST_TMP/config" PATH="$FIX/stub-herdr:$ST_BIN:$PATH" HERDR_STUB_DIR="$ST_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_ENV=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
push() { st monitor push --repo "$ST_REPO" "$@"; }
# the library itself, for the engine's pass and the lock rules
stlib() { (cd "$ST_REPO" && bash -c '. "$1/scripts/src/common.sh"; . "$1/scripts/src/stream.sh"; shift; "$@"' _ "$PLUGIN" "$@"); }
st_lanefile() { # name [state]: a monitor lane file, copied from the first one (fast)
    sed -e "s/^lane: .*/lane: $1/" "$ST_DIR/mon.yaml" >"$ST_DIR/$1.yaml"
    [ -z "${2:-}" ] || yq -i ".state = \"$2\"" "$ST_DIR/$1.yaml"
}
st_ls() { find "$1" -mindepth 1 -maxdepth 1 ${2:+-name "$2"} -exec basename {} \; | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//'; }
st_sum() { find "$1" -type f -exec wc -c {} + | awk '$2 != "total" {s += $1} END {printf "%d", s}'; }
st_ago() { # seconds file...: set the files' mtime that many seconds back
    local t s="$1"; shift
    t=$(( $(date +%s) - s ))
    touch -t "$(date -d "@$t" +%Y%m%d%H%M.%S 2>/dev/null || date -r "$t" +%Y%m%d%H%M.%S)" "$@"
}
# a 1 MiB block of valid log lines (1048576 bytes exactly: 4096 lines of 256 bytes)
ST_LINE="$(jq -nc '{t: "log", ts: 1796400000000, level: "info", msg: ("x" * 200)}')"
ST_PADLEN=$((256 - ${#ST_LINE} - 1))
ST_LINE="$(jq -nc --argjson n "$((200 + ST_PADLEN))" '{t: "log", ts: 1796400000000, level: "info", msg: ("x" * $n)}')"
awk -v l="$ST_LINE" 'BEGIN {for (i = 0; i < 4096; i++) print l}' >"$ST_TMP/mib"
st_fill() { # lane folder stream [MiB] [old MiB]: a log stream with that many MiB of active (and old)
    local sd="$1/s/$2" i
    mkdir -p "$sd"
    printf '{"kind":"log","v":1,"stream":"%s","created":"2026-12-04T00:00:00Z"}\n' "$2" >"$sd/meta.json"
    : >"$sd/active.jsonl"
    for ((i = 0; i < ${3:-1}; i++)); do cat "$ST_TMP/mib" >>"$sd/active.jsonl"; done
    if [ "${4:-0}" -gt 0 ]; then : >"$sd/old.jsonl"; for ((i = 0; i < $4; i++)); do cat "$ST_TMP/mib" >>"$sd/old.jsonl"; done; fi
}
# st_fast_ms BASE: the limit in ms of a timed check: BASE times the host's load per CPU times 2, at
# least BASE (runner_load of run-tests.sh); twice that on GitHub's shared runners. A full suite run
# at load 34 on 24 CPUs took the 32-stream pass from 0.9 s to 1.3 s, and more load to 4 s and more:
# the time grows with the load, not with the code.
st_fast_ms() {
    local base="$1" l c
    [ "${GITHUB_ACTIONS:-}" != true ] || base=$((base * 2))
    l="$(runner_load)"
    c="$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)"
    awk -v b="$base" -v l="${l:-0}" -v c="$c" 'BEGIN { f = 2 * l / (c > 0 ? c : 1); if (f < 1) f = 1; printf "%d", b * f }'
}
st_pad() { # lane folder bytes: one more stream file so the folder sums to exactly that many bytes
    local ld="$1" want="$2" have n
    mkdir -p "$ld/s/pad"
    have="$(st_sum "$ld")"
    n=$((want - have - 1))
    # never a negative size: head -c -N /dev/zero never ends
    [ "$n" -ge 0 ] || return 0
    head -c "$n" /dev/zero | tr '\0' 'p' >>"$ld/s/pad/active.jsonl"
    printf '\n' >>"$ld/s/pad/active.jsonl"
}

st lane new --repo "$ST_REPO" --lane mon --pattern monitor --idea "watch" --owner graph --input targets="cmd: echo ok" --input until="closed" >/dev/null 2>&1
st lane new --repo "$ST_REPO" --lane work --pattern solo --idea "a thing" --gate true --branch feat/work --owner graph >/dev/null 2>&1
ST_L="$ST_ROOT/lanes/mon"

echo "== streams: the push, the record classes, the schema =="
out="$(printf '%s\n' '{"t":"log","msg":"started","level":"info"}' | push --monitor work --stream api 2>&1)"; rc=$?
check_rc "a lane that is no monitor lane is refused (exit 6)" 6 "$rc"
check "it says why" "NOT A MONITOR" "$out"
ST_SUM0="$(cksum <"$ST_DIR/mon.yaml")"
ST_LS0="$(ls -A "$ST_DIR")"
out="$(printf '%s\n' '{"t":"meta","kind":"log","title":"API log"}' '{"t":"log","msg":"started","level":"info"}' '{"t":"log","msg":"slow","level":"warn","labels":{"pod":"api-1"}}' | push --monitor mon --stream api 2>&1)"; rc=$?
check_rc "a monitor lane pushes (exit 0)" 0 "$rc"
check "the answer counts the records and the lane bytes" "PUSHED 2 DROPPED 0 EVICTED 0 stream api, lane " "$out"
check "the budget is 16 MiB with one open lane" "of 16777216 bytes" "$out"
check_eq "appended records go to active.jsonl" "2" "$(wc -l <"$ST_L/s/api/active.jsonl" | tr -d ' ')"
check_eq "the meta record goes to meta.json, kind first" '{"kind":"log","title":"API log","v":1,"stream":"api"' "$(cut -c1-52 "$ST_L/s/api/meta.json")"
check_absent "no meta record in the JSONL" '"meta"' "$(cat "$ST_L/s/api/active.jsonl")"
check "the writer stamps a missing ts" '"ts":1' "$(head -1 "$ST_L/s/api/active.jsonl")"
check_eq "push writes no lane file" "$ST_SUM0" "$(cksum <"$ST_DIR/mon.yaml")"
check_eq "push takes no tick lock and runs no tick: only streams/ is new" "streams" "$(comm -13 <(printf '%s\n' "$ST_LS0") <(ls -A "$ST_DIR"))"
printf '%s\n' '{"t":"table","cols":["pod","cpu"],"rows":[["api-1","120m"]]}' '{"t":"table","cols":["pod","cpu"],"rows":[["api-1","130m"]]}' | push --monitor mon --stream pods >/dev/null 2>&1
check "a state record goes to state.json, the last wins" '"130m"' "$(cat "$ST_L/s/pods/state.json")"
check_eq "no state record in the JSONL" "no" "$([ -e "$ST_L/s/pods/active.jsonl" ] && echo yes || echo no)"
check "the kind comes from the first record type" '"kind":"table"' "$(cat "$ST_L/s/pods/meta.json")"
out="$(push --monitor mon --stream lat --value 12.5 --unit ms --title "p95 latency" 2>&1)"
check "--value pushes one point" '"t":"pt","y":12.5' "$(cat "$ST_L/s/lat/active.jsonl")"
check "--value makes a line stream" '"kind":"line","v":1,"stream":"lat"' "$(cat "$ST_L/s/lat/meta.json")"
check "with its unit" '"unit":"ms"' "$(cat "$ST_L/s/lat/meta.json")"
check "and its title" '"title":"p95 latency"' "$(cat "$ST_L/s/lat/meta.json")"
printf '3\np95=4 p50=1\nnot a number\n' | push --monitor mon --stream lat --format lines >/dev/null 2>&1; rc=$?
check_rc "lines on a chart stream: a value or series=value pairs; another line is dropped (exit 3)" 3 "$rc"
check "the pairs make a pts record" '"t":"pts","y":{"p95":4,"p50":1}' "$(cat "$ST_L/s/lat/active.jsonl")"
printf 'plain one\nplain two\n' | push --monitor mon --stream build --format lines --level warn >/dev/null 2>&1
check "lines on a new stream make log records with --level" '"t":"log","msg":"plain two","level":"warn"' "$(cat "$ST_L/s/build/active.jsonl")"
out="$(printf '%s\n' '{"t":"table","cols":["a"],"rows":[]}' | push --monitor mon --stream api 2>&1)"; rc=$?
check_rc "a record type that does not fit the kind is dropped (exit 3)" 3 "$rc"
check "the why is kind" "(kind: 1)" "$out"
out="$(push --monitor mon --stream api --kind line --value 1 2>&1)"; rc=$?
check_rc "--kind against the stream's kind is a usage error" 2 "$rc"
out="$(printf '%s\n' '{"t":"log","msg":"x","ts":"2099-01-01T00:00:00Z"}' '{"t":"log","msg":"x","ts":"2026-12-01T10:00:00.250Z"}' '{"t":"log","msg":"x","ts":"yesterday"}' '{"t":"drop","n":3}' 'not json' '{"t":"log","msg":"x","level":"loud"}' | push --monitor mon --stream api 2>&1)"
check "a time more than 1 day ahead, a bad time, a drop record from a producer, bad JSON, a bad level: dropped" "DROPPED 5" "$out"
check "the whys are counted" "level: 1, parse: 1, time: 2, type: 1" "$out"
check "RFC 3339 UTC with milliseconds is read" '"ts":1796119200250' "$(tail -1 "$ST_L/s/api/active.jsonl")"

echo "== streams: caps =="
big="$(jq -nc '{t: "log", msg: ("y" * 4200)}')"
out="$(printf '%s\n' "$big" | push --monitor mon --stream api 2>&1)"; rc=$?
check_rc "a record line over 4 KiB is dropped (exit 3)" 3 "$rc"
check "the why is size" "(size: 1)" "$out"
out="$(awk 'BEGIN {for (i = 0; i < 501; i++) print "{\"t\":\"log\",\"msg\":\"n" i "\"}"}' | push --monitor mon --stream batch 2>&1)"
check "a push holds 500 records; the rest is dropped (batch)" "PUSHED 500 DROPPED 1 EVICTED 0 (batch: 1)" "$out"
out="$(awk 'BEGIN {for (i = 0; i < 1100; i++) printf "{\"t\":\"log\",\"msg\":\"%0250d\"}\n", i}' | push --monitor mon --stream batch2 2>&1)"
check "stdin past 256 KiB is cut at a whole line (batch)" "(batch: " "$out"
check_eq "nothing past 256 KiB is written" "1" "$(( $(wc -c <"$ST_L/s/batch2/active.jsonl") <= 262144 ? 1 : 0 ))"
lab="$(jq -nc '{t: "log", msg: "x", labels: ([range(17)] | map({key: "k\(.)", value: "v"}) | from_entries)}')"
ser="$(jq -nc '{t: "pts", y: ([range(33)] | map({key: "s\(.)", value: 1}) | from_entries)}')"
out="$(printf '%s\n' "$lab" | push --monitor mon --stream api 2>&1)"
check "17 labels are dropped" "(labels: 1)" "$out"
out="$(printf '%s\n' "$ser" | push --monitor mon --stream lat 2>&1)"
check "33 series are dropped" "(series: 1)" "$out"
bigstate="$(jq -nc '{t: "table", cols: ["a"], rows: [range(400) | ["row \(.)"]]}')"
out="$(printf '%s\n' "$bigstate" | push --monitor mon --stream pods 2>&1)"
check "a state record over 4 KiB is dropped" "(size: 1)" "$out"
check "the old state stays" '"130m"' "$(cat "$ST_L/s/pods/state.json")"
bigmeta="$(jq -nc '{t: "meta", series: [range(32) | {id: ("s" * 60 + "\(.)"), label: ("l" * 100)}]}')"
out="$(printf '%s\n' "$bigmeta" | push --monitor mon --stream lat 2>&1)"
check "a meta.json over 4 KiB is dropped" "size" "$out"

echo "== streams: names =="
for s in api-1 api_1; do push --monitor mon --stream "$s" --value 1 >/dev/null 2>&1; done
check_eq "api, api-1 and api_1 are three folders" "api api-1 api_1" "$(st_ls "$ST_L/s" 'api*')"
for s in api.1 .x .. ../x /x a/b A ""; do
    push --monitor mon --stream "$s" --value 1 >/dev/null 2>&1; rc=$?
    check_rc "stream id '$s' is refused" "$( [ -z "$s" ] && echo 2 || echo 6)" "$rc"
done
check_eq "no folder outside s/ was made" "lanes | mon | counts.json s" "$(st_ls "$ST_ROOT") | $(st_ls "$ST_ROOT/lanes") | $(st_ls "$ST_L")"
cp "$ST_L/s/api-1/active.jsonl" "$ST_TMP/api1.before"
for _ in 1 2 3 4 5 6 7 8 9 10; do
    cat "$ST_TMP/mib" >"$ST_L/s/api/active.jsonl"
    push --monitor mon --stream api --format lines <<<"rotate me" >/dev/null 2>&1
done
check "ten rotations keep one old.jsonl" "4096" "$(wc -l <"$ST_L/s/api/old.jsonl")"
check_eq "ten rotations of api leave api-1 unchanged" "$(cksum <"$ST_TMP/api1.before")" "$(cksum <"$ST_L/s/api-1/active.jsonl")"
out="$(st monitor streams --repo "$ST_REPO" --monitor mon --drop api 2>&1)"
check "--drop deletes one stream" "DROPPED stream api of lane mon" "$out"
check_eq "--drop api leaves api-1 and api_1" "api-1 api_1" "$(st_ls "$ST_L/s" 'api*')"
out="$(st monitor streams --repo "$ST_REPO" --monitor mon 2>&1)"
check "streams lists each stream from the files" 'lat line "p95 latency" records ' "$out"
check "streams lists the counters" "dropped " "$out"
check "streams --json is JSON" '"id":"pods"' "$(st monitor streams --repo "$ST_REPO" --monitor mon --json 2>&1)"
out="$(st monitor streams --repo "$ST_REPO" --monitor mon --show pods 2>&1)"
check "--show gives the state" '"130m"' "$out"
check "--show gives the last records" "== records (last 2 of 2) ==" "$(st monitor streams --repo "$ST_REPO" --monitor mon --show build --tail 5 2>&1)"
st_lanefile mon9
mkdir -p "$ST_ROOT/lanes/mon10"
out="$(st lane rename --repo "$ST_REPO" --lane mon9 --to mon10 2>&1)"; rc=$?
check_rc "a rename onto an existing streams folder is refused" 6 "$rc"
check "it names the folder" "a streams folder for mon10 exists" "$out"
rmdir "$ST_ROOT/lanes/mon10"; rm -f "$ST_DIR/mon9.yaml"

echo "== streams: the lane budget (the whole folder) =="
st_lanefile cap
LC="$ST_ROOT/lanes/cap"
st_reset() { rm -rf "${LC:?}"; mkdir -p "$LC/s"; }
# exactly 16 MiB: 15 streams of 1 MiB, the largest of 2 MiB (1 + 1 old), and a pad
st_reset
for i in $(seq 1 13); do st_fill "$LC" "s$i" 1; done
st_fill "$LC" big 1 1
st_pad "$LC" 16777216
check_eq "fixture: the lane folder holds exactly 16 MiB" "16777216" "$(st_sum "$LC")"
out="$(push --monitor cap --stream new --value 1 2>&1)"; rc=$?
check_rc "a push at exactly 16 MiB succeeds" 0 "$rc"
check "it evicts" "EVICTED 4096" "$out"
check_eq "the largest stream pays first: its old.jsonl goes" "no" "$([ -e "$LC/s/big/old.jsonl" ] && echo yes || echo no)"
check_eq "the folder stays within 16 MiB" "1" "$(( $(st_sum "$LC") <= 16777216 ? 1 : 0 ))"
# 16 MiB - 1 KiB and a 200 KiB batch
st_reset
for i in $(seq 1 15); do st_fill "$LC" "s$i" 1; done
st_pad "$LC" $((16777216 - 1024))
out="$(awk -v l="$ST_LINE" 'BEGIN {for (i = 0; i < 400; i++) print l}' | push --monitor cap --stream s1 2>&1)"; rc=$?
check_rc "at 16 MiB - 1 KiB a 200 KiB batch succeeds" 0 "$rc"
check_eq "the folder stays within 16 MiB" "1" "$(( $(st_sum "$LC") <= 16777216 ? 1 : 0 ))"
# only active files: 32 streams of 512 KiB, no old.jsonl
st_reset
head -c 524288 "$ST_TMP/mib" >"$ST_TMP/half"
for i in $(seq 1 32); do st_fill "$LC" "a$i" 0; cat "$ST_TMP/half" >"$LC/s/a$i/active.jsonl"; done
out="$(awk -v l="$ST_LINE" 'BEGIN {for (i = 0; i < 400; i++) print l}' | push --monitor cap --stream a1 2>&1)"; rc=$?
check_rc "with only active files (32 streams) a push succeeds" 0 "$rc"
check "it evicts an active.jsonl" "EVICTED 2048" "$out"
check_eq "the folder stays within 16 MiB" "1" "$(( $(st_sum "$LC") <= 16777216 ? 1 : 0 ))"
# 32 streams with meta.json and state.json of the largest size
st_reset
for i in $(seq 1 32); do
    st_fill "$LC" "m$i" 0; cat "$ST_TMP/half" >"$LC/s/m$i/active.jsonl"
    head -c 4095 /dev/zero | tr '\0' 'm' >"$LC/s/m$i/state.json"
    { printf '{"kind":"log","title":"'; head -c 4000 /dev/zero | tr '\0' 't'; printf '"}'; } >"$LC/s/m$i/meta.json"
done
out="$(awk -v l="$ST_LINE" 'BEGIN {for (i = 0; i < 400; i++) print l}' | push --monitor cap --stream m2 2>&1)"; rc=$?
check_rc "32 streams with 4 KiB meta.json and state.json: a push succeeds" 0 "$rc"
check_eq "the folder stays within 16 MiB" "1" "$(( $(st_sum "$LC") <= 16777216 ? 1 : 0 ))"
# the stream cap: 32 streams, none idle for 1 h
out="$(push --monitor cap --stream m33 --value 1 2>&1)"; rc=$?
check_rc "a 33rd stream with none idle is refused (exit 6)" 6 "$rc"
check "it names the way out" "monitor.sh streams --monitor cap --drop S" "$out"
st_ago 7200 "$LC"/s/m7/*
out="$(push --monitor cap --stream m33 --value 1 2>&1)"; rc=$?
check_rc "a 33rd stream evicts the stream idle longest, idle for 1 h" 0 "$rc"
check_eq "m7 went, m33 came" "no yes" "$([ -d "$LC/s/m7" ] && echo yes || echo no) $([ -d "$LC/s/m33" ] && echo yes || echo no)"
# two writers at once
st_reset
for i in $(seq 1 15); do st_fill "$LC" "s$i" 1; done
(awk -v l="$ST_LINE" 'BEGIN {for (i = 0; i < 300; i++) print l}' | push --monitor cap --stream w1 >"$ST_TMP/w1.out" 2>&1) &
p1=$!
(awk -v l="$ST_LINE" 'BEGIN {for (i = 0; i < 300; i++) print l}' | push --monitor cap --stream w2 >"$ST_TMP/w2.out" 2>&1) &
p2=$!
wait "$p1" "$p2"
check "two writers at once: both write" "PUSHED 300" "$(cat "$ST_TMP/w1.out")"
check "two writers at once: both write (2)" "PUSHED 300" "$(cat "$ST_TMP/w2.out")"
check_eq "two writers at once keep the folder within 16 MiB" "1" "$(( $(st_sum "$LC") <= 16777216 ? 1 : 0 ))"
check_eq "every line of both is whole" "600" "$(cat "$LC/s/w1/active.jsonl" "$LC/s/w2/active.jsonl" | jq -c . 2>/dev/null | wc -l | tr -d ' ')"
# a stale lock is taken over
mkdir "$LC/.lock"; (exit 0) & dead=$!; wait "$dead"; printf '%s\n' "$dead" >"$LC/.lock/pid"
out="$(push --monitor cap --stream w1 --value 1 --kind line 2>&1)"; rc=$?
out="$(push --monitor cap --stream stale --value 1 2>&1)"; rc=$?
check_rc "a stale lane lock (its pid gone) is taken over" 0 "$rc"
# a lane lock held past 10 s: exit 4, nothing written
mkdir -p "$LC/.lock" 2>/dev/null; sleep 30 & holder=$!; rm -rf "${LC:?}/.lock"; mkdir "$LC/.lock"; printf '%s\n' "$holder" >"$LC/.lock/pid"
out="$(push --monitor cap --stream busy --value 1 2>&1)"; rc=$?
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null; rm -rf "${LC:?}/.lock"
check_rc "a lane lock busy past 10 s gives exit 4" 4 "$rc"
check "it says busy and nothing written" "nothing written" "$out"
check_eq "nothing was written" "no" "$([ -d "$LC/s/busy" ] && echo yes || echo no)"

echo "== streams: stopped writers at every point =="
for point in append-mid append state-tmp-mid state-tmp meta-tmp-mid meta-tmp evict-delete rotate counts-tmp-mid; do
    st_reset
    for i in $(seq 1 15); do st_fill "$LC" "s$i" 1; done
    st_fill "$LC" tgt 0
    head -n 3900 "$ST_TMP/mib" >"$LC/s/tgt/active.jsonl"
    st_pad "$LC" $((16777216 - 4096))
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        { awk -v l="$ST_LINE" 'BEGIN {for (i = 0; i < 200; i++) print l}'; printf '{"t":"alert","text":"go"}\n'; } |
            HERDR_GRAPH_STREAM_STOP_AT="$point" push --monitor cap --stream tgt --title "t $point" >/dev/null 2>&1
        case "$point" in state-*) printf '{"t":"kv","items":{"a":1}}\n' | HERDR_GRAPH_STREAM_STOP_AT="$point" push --monitor cap --stream kvs >/dev/null 2>&1 ;; esac
    done
    out="$(awk -v l="$ST_LINE" 'BEGIN {for (i = 0; i < 100; i++) print l}' | push --monitor cap --stream tgt 2>&1)"; rc=$?
    check_rc "$point: after 10 stopped writers a normal push succeeds" 0 "$rc"
    check_eq "$point: the folder sums to 16 MiB or less" "1" "$(( $(st_sum "$LC") <= 16777216 ? 1 : 0 ))"
    check_eq "$point: no temporary file of a dead writer is left" "" "$(find "$LC" -name '*.tmp')"
    check_eq "$point: the last line of active.jsonl is whole" "ok" "$(tail -1 "$LC/s/tgt/active.jsonl" | jq -e . >/dev/null 2>&1 && echo ok)"
    bad="$(jq -cR 'fromjson? // "BAD"' "$LC/s/tgt/active.jsonl" "$LC/s/tgt/old.jsonl" 2>/dev/null | grep -c '^"BAD"$')"
    case "$point" in
        append-mid) check "$point: a cut line stays one bad line each (the reader skips it)" "ok" "$([ "$bad" -ge 1 ] && [ "$bad" -le 10 ] && echo ok)" ;;
        *) check_eq "$point: every line parses" "0" "$bad" ;;
    esac
    [ ! -f "$LC/s/tgt/meta.json" ] || check "$point: meta.json is whole JSON" "ok" "$(jq -e . "$LC/s/tgt/meta.json" >/dev/null 2>&1 && echo ok)"
done

echo "== streams: the latest state =="
st_reset
printf '{"t":"table","cols":["v"],"rows":[["A"]]}\n' | push --monitor cap --stream tab >/dev/null 2>&1
for point in state-tmp-mid state-tmp state-rename; do
    printf '{"t":"table","cols":["v"],"rows":[["B-%s"]]}\n' "$point" | HERDR_GRAPH_STREAM_STOP_AT="$point" push --monitor cap --stream tab >/dev/null 2>&1
    case "$point" in
        state-rename) check "$point: B was committed, B stays" "B-state-rename" "$(cat "$LC/s/tab/state.json")" ;;
        *) check "$point: B not committed, A stays" '["A"]' "$(cat "$LC/s/tab/state.json")" ;;
    esac
done
printf '{"t":"alert","text":"x"}\n' | push --monitor cap --stream tab >/dev/null 2>&1
cat "$ST_TMP/mib" >>"$LC/s/tab/active.jsonl"
printf '{"t":"alert","text":"y"}\n' | push --monitor cap --stream tab >/dev/null 2>&1
rm -f "$LC/s/tab/old.jsonl"
check "after a rotation and an eviction of old.jsonl, the committed state stays" "B-state-rename" "$(cat "$LC/s/tab/state.json")"

echo "== streams: sanitizing at write =="
st_reset
E=$'\e'
san_in="$(jq -nc --arg e "$E" '
    {t: "log", msg: ("a\($e)[31mred\($e)[0m b \($e)]52;c;c2VjcmV0\u0007 c \($e)]8;;http://x\($e)\\link\($e)]8;;\($e)\\ d \($e)[2J e \u009b31m f \($e)Pq#0\($e)\\ g \u0085​‮zw h \($e)[" + ("1;" * 20) + "m i \($e)[12")},
    {t: "frame", text: ("\($e)[31mred\($e)[0m ok \($e)]52;c;eA\u0007 \($e)[" + ("1;" * 20) + "mlong\($e)[2J end\nline2")},
    {t: "md", text: "## head\nbody\twith tab"}')"
printf '%s\n' "$san_in" | head -1 | push --monitor cap --stream san >/dev/null 2>&1
printf '%s\n' "$san_in" | sed -n 2p | push --monitor cap --stream fr >/dev/null 2>&1
printf '%s\n' "$san_in" | sed -n 3p | push --monitor cap --stream doc >/dev/null 2>&1
msg="$(jq -r .msg "$LC/s/san/active.jsonl")"
check_eq "every whole sequence and control is removed elsewhere than a frame" "ared b  c link d  e  f  g zw h  i " "$msg"
check_absent "no OSC 52 fragment is left" "52;c" "$(cat "$LC/s/san/active.jsonl")"
check_absent "no ESC byte is on disk" '\u001b' "$(cat "$LC/s/san/active.jsonl")"
ftext="$(jq -r .text "$LC/s/fr/state.json")"
check_eq "a frame keeps SGR only, and its newline" "${E}[31mred${E}[0m ok  long end"$'\n'"line2" "$ftext"
check_eq "md keeps its newline; a tab becomes spaces" "## head"$'\n'"body    with tab" "$(jq -r .text "$LC/s/doc/state.json")"
out="$(printf '%s\n' '{"t":"log","msg":"password=hunter2222 and ghp_abcdefghijklmnopqrstuvwx and XKEYVAL"}' | MY_API_TOKEN=XKEYVAL push --monitor cap --stream san 2>&1)"
last="$(tail -1 "$LC/s/san/active.jsonl")"
check "secrets are masked after cleaning" 'password=*** and *** and ***' "$last"
check_absent "no secret is on disk" "hunter2222" "$(cat "$LC/s/san/active.jsonl")"
check "the cleaned record still parses" "ok" "$(jq -e . <<<"$last" >/dev/null && echo ok)"
check "labels and keys are cleaned too" '"pod":"ab"' "$(printf '%s\n' "$(jq -nc --arg e "$E" '{t: "log", msg: "m", labels: {"po\($e)[1md": "a‮b"}}')" | push --monitor cap --stream san >/dev/null 2>&1; tail -1 "$LC/s/san/active.jsonl")"

echo "== streams: the engine's retention pass =="
st_reset
for i in 1 2; do st_fill "$LC" "r$i" 0; printf '{"t":"log","msg":"a"}\n{"t":"log","msg":"cut' >"$LC/s/r$i/active.jsonl"; done
(exit 0) & dead=$!; wait "$dead"
printf 'x' >"$LC/s/r1/state.json.$dead.tmp"
stlib stream_retention "$ST_DIR"
check_eq "the pass ends a cut line with a newline" "2" "$(wc -l <"$LC/s/r2/active.jsonl" | tr -d ' ')"
check_eq "the pass removes a dead writer's temporary file" "" "$(find "$LC" -name '*.tmp')"
st_fill "$LC" chart 0; printf '{"kind":"line","v":1}\n' >"$LC/s/chart/meta.json"
printf '{"t":"pt","y":1}\n' >"$LC/s/chart/active.jsonl"; printf '{"t":"pt","y":0}\n' >"$LC/s/chart/old.jsonl"
st_ago $((2 * 86400)) "$LC/s/chart/old.jsonl"
st_fill "$LC" logs 0; printf '{"t":"log","msg":"new"}\n' >"$LC/s/logs/active.jsonl"; printf '{"t":"log","msg":"old"}\n' >"$LC/s/logs/old.jsonl"
st_ago $((2 * 86400)) "$LC/s/logs/old.jsonl"
st_fill "$LC" gone 0; printf '{"kind":"line","v":1}\n' >"$LC/s/gone/meta.json"; printf '{"t":"pt","y":1}\n' >"$LC/s/gone/active.jsonl"
st_ago $((2 * 86400)) "$LC/s/gone/meta.json" "$LC/s/gone/active.jsonl"
st_fill "$LC" short 0; printf '{"kind":"log","v":1,"retention":{"age":"1h"}}\n' >"$LC/s/short/meta.json"; printf '{"t":"log","msg":"x"}\n' >"$LC/s/short/active.jsonl"
st_ago 7200 "$LC/s/short/meta.json" "$LC/s/short/active.jsonl"
stlib stream_retention "$ST_DIR"
check_eq "a chart stream's old.jsonl older than 24 h is deleted" "no" "$([ -e "$LC/s/chart/old.jsonl" ] && echo yes || echo no)"
check "the deletion by age is counted" '"deleted_by_age":1' "$(cat "$LC/counts.json")"
check_eq "a log stream's old.jsonl of 2 days stays (7 d)" "yes" "$([ -e "$LC/s/logs/old.jsonl" ] && echo yes || echo no)"
check_eq "a stream whose newest file is older than its age is deleted" "no" "$([ -d "$LC/s/gone" ] && echo yes || echo no)"
check_eq "meta retention.age decides the age" "no" "$([ -d "$LC/s/short" ] && echo yes || echo no)"
# a busy lane lock: skipped this tick
st_fill "$LC" busy 0; printf '{"t":"log","msg":"cut' >"$LC/s/busy/active.jsonl"
sleep 30 & holder=$!; mkdir "$LC/.lock"; printf '%s\n' "$holder" >"$LC/.lock/pid"
stlib stream_retention "$ST_DIR"
check_eq "a busy lane is skipped (no repair this tick)" "0" "$(wc -l <"$LC/s/busy/active.jsonl" | tr -d ' ')"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null; rm -rf "${LC:?}/.lock"
# DONE keeps the streams
yq -i '.state = "done"' "$ST_DIR/cap.yaml"
stlib stream_retention "$ST_DIR"
check_eq "a DONE lane keeps its streams" "yes" "$([ -d "$LC/s/logs" ] && echo yes || echo no)"
yq -i '.state = "monitoring"' "$ST_DIR/cap.yaml"
# the limit of a timed check scales with the host's load per CPU (a loaded host is no slow pass)
st_cpus="$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)"
st_gh=1; [ "${GITHUB_ACTIONS:-}" != true ] || st_gh=2
echo "0.00 0.00 0.00 1/100 1" >"$ST_TMP/loadavg"
check_eq "an idle host keeps the base limit" "$((1000 * st_gh))" "$(HERDR_GRAPH_TEST_LOADAVG="$ST_TMP/loadavg" st_fast_ms 1000)"
echo "$((4 * st_cpus)).00 0.00 0.00 1/100 1" >"$ST_TMP/loadavg"
check_eq "a load of 4 per CPU gives 8 times the limit" "$((8000 * st_gh))" "$(HERDR_GRAPH_TEST_LOADAVG="$ST_TMP/loadavg" st_fast_ms 1000)"
# 32 streams in under 1 s
st_reset
for i in $(seq 1 32); do st_fill "$LC" "p$i" 0; printf '{"t":"log","msg":"a"}\n' >"$LC/s/p$i/active.jsonl"; printf '{"t":"log","msg":"b"}\n' >"$LC/s/p$i/old.jsonl"; done
st_pass_ms() { local t0 t1; t0="$(ms)"; stlib stream_retention "$ST_DIR"; t1="$(ms)"; echo $((t1 - t0)); }
ST_FAST="$(st_fast_ms 1000)"
# a slow first pass is measured once more (a load spike): the pass changes none of these fresh files
st_d="$(st_pass_ms)"; [ "$st_d" -lt "$ST_FAST" ] || st_d="$(st_pass_ms)"
check "the pass over 32 streams takes under 1 s (scaled by load)" "fast" "$( [ "$st_d" -lt "$ST_FAST" ] && echo fast || echo "slow $st_d ms, limit $ST_FAST ms")"
# the engine runs it in its tick
st_ago $((8 * 86400)) "$LC/s/p1/old.jsonl"
st engine tick --repo "$ST_REPO" >/dev/null 2>&1
check_eq "the engine's tick runs the pass" "no" "$([ -e "$LC/s/p1/old.jsonl" ] && echo yes || echo no)"

echo "== streams: close, the grace, rename, restore =="
st_lanefile cl
push --monitor cl --stream x --value 1 >/dev/null 2>&1
lane_close_fixture st "$ST_REPO" cl >/dev/null 2>&1
check "the close writes .closed with its time" "1" "$(head -c 1 "$ST_ROOT/lanes/cl/.closed" 2>/dev/null)"
check_absent "a closed lane leaves the open count" "cl" "$(stlib stream_open_lanes "$ST_ROOT")"
out="$(push --monitor cl --stream x --value 2 2>&1)"; rc=$?
check_rc "a push to a closed lane is refused" 6 "$rc"
check "it says lane closed" "lane closed" "$out"
check_eq "a push to a closed lane never deletes the marker" "yes" "$([ -e "$ST_ROOT/lanes/cl/.closed" ] && echo yes || echo no)"
stlib stream_retention "$ST_DIR"
check_eq "a closed lane's data stays within its 24 h grace" "yes" "$([ -d "$ST_ROOT/lanes/cl" ] && echo yes || echo no)"
st lane restore --repo "$ST_REPO" --lane cl >/dev/null 2>&1
check_eq "a restore deletes .closed" "no" "$([ -e "$ST_ROOT/lanes/cl/.closed" ] && echo yes || echo no)"
check "the restored lane counts again" "cl" "$(stlib stream_open_lanes "$ST_ROOT")"
lane_close_fixture st "$ST_REPO" cl >/dev/null 2>&1
printf '%s\n' $(( $(date +%s) - 25 * 3600 )) >"$ST_ROOT/lanes/cl/.closed"
stlib stream_retention "$ST_DIR"
check_eq "a closed lane's folder goes 24 h after the close" "no" "$([ -d "$ST_ROOT/lanes/cl" ] && echo yes || echo no)"
st_lanefile rn
push --monitor rn --stream x --value 1 >/dev/null 2>&1
st lane rename --repo "$ST_REPO" --lane rn --to rn2 >/dev/null 2>&1
check_eq "a rename moves the streams folder" "no yes" "$([ -d "$ST_ROOT/lanes/rn" ] && echo yes || echo no) $([ -d "$ST_ROOT/lanes/rn2/s/x" ] && echo yes || echo no)"
check_eq "and leaves no lock in it" "no" "$([ -e "$ST_ROOT/lanes/rn2/.lock" ] && echo yes || echo no)"
mkdir -p "$ST_ROOT/lanes/nolane/s"; st_ago $((25 * 3600)) "$ST_ROOT/lanes/nolane"
stlib stream_retention "$ST_DIR"
check_eq "a folder of no lane goes after 24 h" "no" "$([ -d "$ST_ROOT/lanes/nolane" ] && echo yes || echo no)"

echo "== streams: the one open-lane count =="
ST_C="$ST_TMP/countroot"; mkdir -p "$ST_C/lanes"
check_eq "an empty streams folder counts 0" "0" "$(stlib stream_open_count "$ST_C")"
mkdir "$ST_C/lanes/a" "$ST_C/lanes/.x" "$ST_C/lanes/b" "$ST_C/lanes/Bad_Name" "$ST_TMP/elsewhere"
: >"$ST_C/lanes/stray"; ln -s "$ST_TMP/elsewhere" "$ST_C/lanes/link"; : >"$ST_C/lanes/b/.closed"; mkdir "$ST_C/.admit.lock"
check_eq "a stray file, a link, a .x folder, a bad name and a closed lane do not count" "a" "$(stlib stream_open_lanes "$ST_C")"
out="$(cd "$ST_REPO" && bash -c '. "$1/scripts/src/common.sh"; . "$1/scripts/src/stream.sh"; stream_lane_take "$2/lanes/a"; stream_admit_take "$2"' _ "$PLUGIN" "$ST_C" 2>&1)"
check "the admission lock is never taken while a lane lock is held" "LOCK ORDER" "$out"

echo "== streams: lane admission at 64 lanes =="
rm -rf "${ST_ROOT:?}"
mkdir -p "$ST_ROOT/lanes"
for i in $(seq 1 63); do mkdir "$ST_ROOT/lanes/f$i"; done
for i in 1 2 3 4 5 6 7; do st_lanefile "ad$i"; done
(push --monitor ad1 --stream x --value 1 >"$ST_TMP/ad1.out" 2>&1; echo $? >>"$ST_TMP/ad1.out") &
pa=$!
(push --monitor ad2 --stream x --value 1 >"$ST_TMP/ad2.out" 2>&1; echo $? >>"$ST_TMP/ad2.out") &
pb=$!
wait "$pa" "$pb"
check_eq "two first pushes at 63 lanes: exactly one is admitted" "1" "$(grep -l '^PUSHED' "$ST_TMP"/ad[12].out | wc -l | tr -d ' ')"
check "the other is refused with lane limit" "lane limit" "$(cat "$ST_TMP"/ad[12].out)"
check_eq "the open count is 64" "64" "$(stlib stream_open_count "$ST_ROOT")"
rm -rf "${ST_ROOT:?}/lanes/ad1" "${ST_ROOT:?}/lanes/ad2"
pids=""
for i in 3 4 5 6 7; do (push --monitor "ad$i" --stream x --value 1 >"$ST_TMP/ad$i.out" 2>&1) & pids="$pids $!"; done
# shellcheck disable=SC2086
wait $pids
check_eq "five first pushes at 63 lanes: exactly one is admitted" "1" "$(grep -l '^PUSHED' "$ST_TMP"/ad[34567].out | wc -l | tr -d ' ')"
check_eq "the open count is 64 at the end" "64" "$(stlib stream_open_count "$ST_ROOT")"
for i in 3 4 5 6 7; do rm -rf "${ST_ROOT:?}/lanes/ad$i"; done
# the admission lock held by another process: the waiting first push is the 64th
sleep 30 & holder=$!; mkdir "$ST_ROOT/.admit.lock"; printf '%s\n' "$holder" >"$ST_ROOT/.admit.lock/pid"
(push --monitor ad3 --stream x --value 1 >"$ST_TMP/ad3.out" 2>&1) & pw=$!
sleep 1
check_eq "a first push waits for a held admission lock" "no" "$([ -d "$ST_ROOT/lanes/ad3" ] && echo yes || echo no)"
rm -rf "${ST_ROOT:?}/.admit.lock"; kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
wait "$pw"
check "then it is admitted as the 64th" "PUSHED 1" "$(cat "$ST_TMP/ad3.out")"
out="$(push --monitor ad4 --stream x --value 1 2>&1)"; rc=$?
check_rc "the 65th lane is refused (exit 6)" 6 "$rc"
check "with lane limit" "lane limit" "$out"
rm -rf "${ST_ROOT:?}/lanes/ad3"
# a writer stopped right after the admission lock: the next push takes the lock over
HERDR_GRAPH_STREAM_STOP_AT=admit-locked push --monitor ad5 --stream x --value 1 >/dev/null 2>&1
check_eq "fixture: a stale admission lock is left" "yes" "$([ -d "$ST_ROOT/.admit.lock" ] && echo yes || echo no)"
out="$(push --monitor ad5 --stream x --value 1 2>&1)"; rc=$?
check_rc "the next push takes a stale admission lock over" 0 "$rc"
rm -rf "${ST_ROOT:?}/lanes/ad5"
# a writer stopped right after mkdir: the empty folder counts; the engine deletes it after 1 h
HERDR_GRAPH_STREAM_STOP_AT=admit-mkdir push --monitor ad6 --stream x --value 1 >/dev/null 2>&1
check_eq "a writer stopped after mkdir leaves an empty folder that counts" "64" "$(stlib stream_open_count "$ST_ROOT")"
st_ago 7200 "$ST_ROOT/lanes/ad6"
stlib stream_retention "$ST_DIR"
check_eq "the engine deletes an open lane folder empty for 1 h" "no" "$([ -d "$ST_ROOT/lanes/ad6" ] && echo yes || echo no)"
# restore at 64 open lanes keeps .closed and says so
st_lanefile rs; push --monitor rs --stream x --value 1 >/dev/null 2>&1
lane_close_fixture st "$ST_REPO" rs >/dev/null 2>&1
mkdir "$ST_ROOT/lanes/f64"
out="$(st lane restore --repo "$ST_REPO" --lane rs 2>&1)"
check "a restore at 64 open lanes says the streams stay read only" "STREAMS READ ONLY" "$out"
check_eq "and keeps .closed" "yes" "$([ -e "$ST_ROOT/lanes/rs/.closed" ] && echo yes || echo no)"

echo "== streams: the all-lanes cap =="
rm -rf "${ST_ROOT:?}"
for i in $(seq 1 9); do
    st_lanefile "big$i"
    mkdir -p "$ST_ROOT/lanes/big$i/s"
    for j in $(seq 1 15); do st_fill "$ST_ROOT/lanes/big$i" "s$j" 1; done
done
stlib stream_retention "$ST_DIR"
check_eq "nine lanes of 15 MiB: after one pass streams/ is within 128 MiB" "1" "$(( $(st_sum "$ST_ROOT") <= 134217728 ? 1 : 0 ))"
over=0; for i in $(seq 1 9); do [ "$(st_sum "$ST_ROOT/lanes/big$i")" -le $((134217728 / 9)) ] || over=$((over + 1)); done
check_eq "and each lane within 128 MiB / 9" "0" "$over"
# closed lanes go before their grace only past 128 MiB, oldest close first
rm -rf "${ST_ROOT:?}"
for i in 1 2 3; do
    mkdir -p "$ST_ROOT/lanes/old$i/s"; st_lanefile "old$i"; mkdir -p "$ST_DIR/closed"; mv "$ST_DIR/old$i.yaml" "$ST_DIR/closed/old$i.yaml"
    for j in $(seq 1 16); do st_fill "$ST_ROOT/lanes/old$i" "s$j" 1; done
    printf '%s\n' $(( $(date +%s) - 3600 * (4 - i) )) >"$ST_ROOT/lanes/old$i/.closed"
done
stlib stream_retention "$ST_DIR"
check_eq "closed lanes under 128 MiB stay in their grace" "3" "$(st_ls "$ST_ROOT/lanes" | wc -w | tr -d ' ')"
for i in $(seq 1 7); do
    st_lanefile "op$i"; mkdir -p "$ST_ROOT/lanes/op$i/s"
    for j in $(seq 1 12); do st_fill "$ST_ROOT/lanes/op$i" "s$j" 1; done
done
stlib stream_retention "$ST_DIR"
check_eq "past 128 MiB closed lanes go, oldest close first" "no yes" "$([ -d "$ST_ROOT/lanes/old1" ] && echo yes || echo no) $([ -d "$ST_ROOT/lanes/old3" ] && echo yes || echo no)"
check_eq "streams/ is within 128 MiB" "1" "$(( $(st_sum "$ST_ROOT") <= 134217728 ? 1 : 0 ))"

echo "== streams: the lane's life between admission and write =="
rm -rf "${ST_ROOT:?}"
st_lanefile lf
st_pause() { # point lane stream [push args]: a push paused at point, in the background (pid in ST_PW)
    rm -f "$ST_TMP/pause" "$ST_TMP/pause.reached"; : >"$ST_TMP/pause"
    (HERDR_GRAPH_STREAM_PAUSE_AT="$1" HERDR_GRAPH_STREAM_PAUSE_FILE="$ST_TMP/pause" push --monitor "$2" --stream "$3" --value 1 "${@:4}" >"$ST_TMP/pause.out" 2>&1; echo "rc=$?" >>"$ST_TMP/pause.out") &
    ST_PW=$!
    local n=0; while [ ! -e "$ST_TMP/pause.reached" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
}
push --monitor lf --stream x --value 1 >/dev/null 2>&1
st_pause pre-lane lf x
lane_close_fixture st "$ST_REPO" lf >/dev/null 2>&1
rm -f "$ST_TMP/pause"; wait "$ST_PW"
check "the engine closes the lane between admission and write: the writer refuses" "lane closed" "$(cat "$ST_TMP/pause.out")"
check_eq "nothing written after .closed" "1" "$(wc -l <"$ST_ROOT/lanes/lf/s/x/active.jsonl" | tr -d ' ')"
st_lanefile le
st_pause pre-lane le x
rm -rf "${ST_ROOT:?}/lanes/le"
rm -f "$ST_TMP/pause"; wait "$ST_PW"
check "the folder deleted between admission and write: admission again once, then it writes" "rc=0" "$(cat "$ST_TMP/pause.out")"
check_eq "and the record is there" "1" "$(wc -l <"$ST_ROOT/lanes/le/s/x/active.jsonl" 2>/dev/null | tr -d ' ')"
st_lanefile lr
push --monitor lr --stream x --value 1 >/dev/null 2>&1
st_pause pre-lane lr x
st lane rename --repo "$ST_REPO" --lane lr --to lr2 >/dev/null 2>&1
rm -f "$ST_TMP/pause"; wait "$ST_PW"
check "a rename between admission and write: the writer refuses and names the new lane" "lane renamed to lr2" "$(cat "$ST_TMP/pause.out")"
check_eq "nothing was written in either folder" "1 no" "$(wc -l <"$ST_ROOT/lanes/lr2/s/x/active.jsonl" | tr -d ' ') $([ -d "$ST_ROOT/lanes/lr" ] && echo yes || echo no)"
# a rename waits for a push that holds the lane lock
st_lanefile lw
push --monitor lw --stream x --value 1 >/dev/null 2>&1
rm -f "$ST_TMP/pause" "$ST_TMP/pause.reached"; : >"$ST_TMP/pause"
(HERDR_GRAPH_STREAM_PAUSE_AT=append HERDR_GRAPH_STREAM_PAUSE_FILE="$ST_TMP/pause" push --monitor lw --stream x --value 2 >/dev/null 2>&1) & pw=$!
n=0; while [ ! -e "$ST_TMP/pause.reached" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
(st lane rename --repo "$ST_REPO" --lane lw --to lw2 >"$ST_TMP/rn.out" 2>&1) & pr=$!
sleep 1
check_eq "the rename waits for the push" "yes" "$([ -d "$ST_ROOT/lanes/lw" ] && echo yes || echo no)"
rm -f "$ST_TMP/pause"; wait "$pw" "$pr"
check_eq "then the push's records move with the lane" "2" "$(wc -l <"$ST_ROOT/lanes/lw2/s/x/active.jsonl" | tr -d ' ')"
# --drop and the eviction pass skip a folder that went away
check_rc "--drop of a gone stream is refused, nothing else touched" 6 "$(st monitor streams --repo "$ST_REPO" --monitor lw2 --drop nope >/dev/null 2>&1; echo $?)"
check_eq "the eviction pass skips a gone folder" "0 no" "$(stlib stream_evict "$ST_ROOT/lanes/none" 1 0; echo "$? $([ -e "$ST_ROOT/lanes/none" ] && echo yes || echo no)")"

st_hold() { # lock folder: a live holder (pid in ST_HOLD) keeps the lock
    sleep 60 & ST_HOLD=$!
    rm -rf "${1:?}"; mkdir "$1"; printf '%s\n' "$ST_HOLD" >"$1/pid"
}
st_release() { kill "$ST_HOLD" 2>/dev/null; wait "$ST_HOLD" 2>/dev/null; rm -rf "${1:?}"; }
st_yes() { [ -e "$1" ] && echo yes || echo no; }

echo "== streams: the meta is read under the lane lock =="
rm -rf "${ST_ROOT:?}"
st_lanefile mm
MM="$ST_ROOT/lanes/mm/s"
push --monitor mm --stream seed --value 1 >/dev/null 2>&1
# a first push read no meta, then another push made the stream with another kind
st_pause pre-lane mm k
printf '%s\n' '{"t":"log","msg":"first"}' | push --monitor mm --stream k >/dev/null 2>&1
rm -f "$ST_TMP/pause"; wait "$ST_PW"
check "the push that lost the race reads the kind again under the lock (usage, exit 2)" "rc=2" "$(cat "$ST_TMP/pause.out")"
check "the kind stays the winner's" '"kind":"log"' "$(cat "$MM/k/meta.json")"
check_absent "no point of the loser is in the log stream" '"t":"pt"' "$(cat "$MM/k/active.jsonl")"
# a meta update of another push is kept
push --monitor mm --stream u --value 1 >/dev/null 2>&1
st_pause pre-lane mm u --title "from A"
push --monitor mm --stream u --value 2 --unit ms >/dev/null 2>&1
rm -f "$ST_TMP/pause"; wait "$ST_PW"
check "a push paused before the lock keeps the other push's meta update" '"unit":"ms"' "$(cat "$MM/u/meta.json")"
check "and writes its own" '"title":"from A"' "$(cat "$MM/u/meta.json")"
# first pushes of two kinds at once: the records always fit the stream's kind
pids=""
for i in 1 2 3; do
    (push --monitor mm --stream par --value "$i" >/dev/null 2>&1) & pids="$pids $!"
    (printf '{"t":"log","msg":"m%s"}\n' "$i" | push --monitor mm --stream par >/dev/null 2>&1) & pids="$pids $!"
done
# shellcheck disable=SC2086
wait $pids
pk="$(jq -r .kind "$MM/par/meta.json")"
case "$pk" in
    line) check_absent "first pushes of two kinds at once: no log record in the line stream" '"t":"log"' "$(cat "$MM/par/active.jsonl")" ;;
    log) check_absent "first pushes of two kinds at once: no point in the log stream" '"t":"pt"' "$(cat "$MM/par/active.jsonl")" ;;
    *) check_eq "first pushes of two kinds at once: the stream has a kind" "line or log" "$pk" ;;
esac

echo "== streams: close and restore with a busy lane lock =="
st_lanefile cb
CB="$ST_ROOT/lanes/cb"
push --monitor cb --stream x --value 1 >/dev/null 2>&1
st_hold "$CB/.lock"
# shellcheck disable=SC2030  # only for this subshell
out="$(export HERDR_GRAPH_STREAM_LOCK_WAIT=1; lane_close_fixture st "$ST_REPO" cb 2>&1)"
check_eq "a close with the lane lock busy past the wait writes no .closed" "no" "$(st_yes "$CB/.closed")"
check "it says the engine marks the streams read only" "STREAMS OPEN" "$out"
check "the lane still closes" "CLOSED cb" "$out"
out="$(push --monitor cb --stream x --value 2 2>&1)"; rc=$?
check_rc "a push to the closed lane is still refused" 6 "$rc"
st_release "$CB/.lock"
stlib stream_retention "$ST_DIR"
check_eq "the engine's next pass writes .closed" "yes" "$(st_yes "$CB/.closed")"
st_hold "$CB/.lock"
# shellcheck disable=SC2031  # set again in this subshell
out="$(export HERDR_GRAPH_STREAM_LOCK_WAIT=1; st lane restore --repo "$ST_REPO" --lane cb 2>&1)"
check "a restore with the lane lock busy says the streams stay read only" "STREAMS READ ONLY" "$out"
check_eq "and keeps .closed" "yes" "$(st_yes "$CB/.closed")"
stlib stream_retention "$ST_DIR"
check_eq "the engine's pass does not open them while the lock is busy" "yes" "$(st_yes "$CB/.closed")"
st_release "$CB/.lock"
stlib stream_retention "$ST_DIR"
check_eq "the engine's next pass opens them again" "no" "$(st_yes "$CB/.closed")"
check_rc "then a push writes" 0 "$(push --monitor cb --stream x --value 3 >/dev/null 2>&1; echo $?)"

echo "== streams: failed writes =="
st_lanefile fw
FW="$ST_ROOT/lanes/fw"
printf '{"t":"kv","items":{"a":1}}\n' | push --monitor fw --stream x >/dev/null 2>&1
fw_push() { # fail point: a push of meta, a record and a state that fails at that point
    printf '{"t":"alert","text":"go"}\n{"t":"kv","items":{"a":2}}\n' |
        HERDR_GRAPH_STREAM_FAIL_AT="$1" push --monitor fw --stream x --title "t $1" 2>&1
}
for spec in "meta-tmp|nothing" "meta-rename|nothing" "append|meta.json" "state-tmp|meta.json, 1 records" "state-rename|meta.json, 1 records" "counts|meta.json, 1 records, state.json"; do
    point="${spec%%|*}" wrote="${spec#*|}"
    out="$(fw_push "$point")"; rc=$?
    check_rc "$point fails: exit 1" 1 "$rc"
    check "$point fails: the answer says FAILED and what was written before it" "FAILED: $point" "$out"
    check "$point fails: what was written" "written before it: $wrote;" "$out"
    check_absent "$point fails: no PUSHED" "PUSHED" "$out"
    check_eq "$point fails: no temporary file is left" "" "$(find "$FW" -name '*.tmp')"
    check_eq "$point fails: the lane lock is free" "no" "$(st_yes "$FW/.lock")"
    [ "$point" != state-rename ] || check "a failed state rename keeps the old state" '"a":1' "$(cat "$FW/s/x/state.json")"
done
cat "$ST_TMP/mib" >"$FW/s/x/active.jsonl"
out="$(fw_push rotate)"; rc=$?
check_rc "a failed rotation: exit 1" 1 "$rc"
check "a failed rotation: nothing written" "FAILED: rotate (active.jsonl to old.jsonl); written before it: nothing;" "$out"
out="$(printf '{"t":"log","msg":"x"}\n' | HERDR_GRAPH_STREAM_FAIL_AT='mkdir' push --monitor fw --stream newone 2>&1)"; rc=$?
check_rc "a failed mkdir of a new stream: exit 1" 1 "$rc"
check "it says so" "FAILED: mkdir" "$out"
st_fill "$FW" fat 2 1
st_pad "$FW" 16777216
out="$(printf '{"t":"log","msg":"x"}\n' | HERDR_GRAPH_STREAM_FAIL_AT=evict push --monitor fw --stream fat 2>&1)"; rc=$?
check_rc "a failed eviction: exit 1" 1 "$rc"
check "it says the folder stays over its budget, nothing written" "FAILED: evict" "$out"
rm -rf "${FW:?}/s/fat" "${FW:?}/s/pad"
if [ "$(id -u)" -ne 0 ]; then
    printf '{"t":"alert","text":"a"}\n' >"$FW/s/x/active.jsonl"
    chmod 444 "$FW/s/x/active.jsonl"
    out="$(printf '{"t":"alert","text":"ro"}\n' | push --monitor fw --stream x 2>&1)"; rc=$?
    chmod 644 "$FW/s/x/active.jsonl"
    check_rc "a real failed append (a read-only file): exit 1" 1 "$rc"
    check "it says FAILED: append" "FAILED: append" "$out"
fi

echo "== streams: meta enums =="
st_lanefile en
EN="$ST_ROOT/lanes/en/s"
i=0
for bad in '{"t":"meta","kind":"bogus"}' '{"t":"meta","kind":"line","series":[{"id":"a","color":"pink"}]}' '{"t":"meta","kind":"line","thresholds":[{"gte":1,"tone":"pink"}]}'; do
    i=$((i + 1))
    out="$(printf '%s\n{"t":"alert","text":"a"}\n' "$bad" | push --monitor en --stream "b$i" 2>&1)"; rc=$?
    check_rc "a meta with an unknown value is dropped ($bad)" 3 "$rc"
    check_absent "the unknown value is not stored ($bad)" "pink" "$(cat "$EN/b$i/meta.json" 2>/dev/null)"
    check_absent "no unknown kind is stored ($bad)" "bogus" "$(cat "$EN/b$i/meta.json" 2>/dev/null)"
done
out="$(printf '%s\n' '{"t":"meta","kind":"gauge","series":[{"id":"a","color":"amber"}],"thresholds":[{"gte":1,"tone":"red"}]}' '{"t":"gauge","v":1}' | push --monitor en --stream good 2>&1)"; rc=$?
check_rc "a meta with known values is kept" 0 "$rc"
check "its kind, colour and tone are stored" '"kind":"gauge"' "$(cat "$EN/good/meta.json")"
check "its colour" '"color":"amber"' "$(cat "$EN/good/meta.json")"
check "its tone" '"tone":"red"' "$(cat "$EN/good/meta.json")"

echo "== streams: ages with a leading zero =="
st_lanefile ag
AG="$ST_ROOT/lanes/ag"
mkdir -p "$AG/s"
st_fill "$AG" a8 0; printf '{"kind":"log","v":1,"retention":{"age":"08h"}}\n' >"$AG/s/a8/meta.json"; printf '{"t":"log","msg":"x"}\n' >"$AG/s/a8/active.jsonl"
st_ago $((9 * 3600)) "$AG/s/a8/meta.json" "$AG/s/a8/active.jsonl"
st_fill "$AG" a9 0; printf '{"kind":"log","v":1,"retention":{"age":"09d"}}\n' >"$AG/s/a9/meta.json"; printf '{"t":"log","msg":"x"}\n' >"$AG/s/a9/active.jsonl"
st_ago $((10 * 86400)) "$AG/s/a9/meta.json" "$AG/s/a9/active.jsonl"
st_fill "$AG" z 0; printf '{"kind":"line","v":1}\n' >"$AG/s/z/meta.json"; printf '{"t":"pt","y":1}\n' >"$AG/s/z/active.jsonl"; printf '{"t":"pt","y":0}\n' >"$AG/s/z/old.jsonl"
st_ago $((2 * 86400)) "$AG/s/z/old.jsonl"
stlib stream_retention "$ST_DIR" 2>"$ST_TMP/ag.err"
check_eq "an age of 08h applies" "no" "$(st_yes "$AG/s/a8")"
check_eq "an age of 09d applies" "no" "$(st_yes "$AG/s/a9")"
check_eq "the streams after them are processed" "no" "$(st_yes "$AG/s/z/old.jsonl")"
check_absent "no arithmetic error" "value too great" "$(cat "$ST_TMP/ag.err")"

echo "== streams: a new lane within the all-lanes cap =="
rm -rf "${ST_ROOT:?}"
for i in $(seq 1 8); do
    st_lanefile "g$i"; mkdir -p "$ST_ROOT/lanes/g$i/s"
    for j in $(seq 1 15); do st_fill "$ST_ROOT/lanes/g$i" "s$j" 1; done
    st_pad "$ST_ROOT/lanes/g$i" $((16777216 - 4096))
done
st_lanefile g9
out="$(awk -v l="$ST_LINE" 'BEGIN {for (i = 0; i < 400; i++) print l}' | push --monitor g9 --stream s 2>&1)"; rc=$?
check_rc "eight full lanes: a ninth lane's first push succeeds" 0 "$rc"
check_eq "before a tick, streams/ is within 128 MiB" "1" "$(( $(st_sum "$ST_ROOT") <= 134217728 ? 1 : 0 ))"
over=0; for i in $(seq 1 9); do [ "$(st_sum "$ST_ROOT/lanes/g$i")" -le $((134217728 / 9)) ] || over=$((over + 1)); done
check_eq "and each lane within 128 MiB / 9" "0" "$over"
# a restore that makes a ninth open lane
rm -rf "${ST_ROOT:?}/lanes/g9"; rm -f "$ST_DIR/g9.yaml"
st_lanefile gr; push --monitor gr --stream x --value 1 >/dev/null 2>&1
lane_close_fixture st "$ST_REPO" gr >/dev/null 2>&1
for i in $(seq 1 8); do st_pad "$ST_ROOT/lanes/g$i" $((16777216 - 4096)); done
check_eq "fixture: eight open lanes near 16 MiB" "1" "$(( $(st_sum "$ST_ROOT/lanes/g1") > 16777216 - 8192 ))"
for j in $(seq 1 15); do st_fill "$ST_ROOT/lanes/gr" "s$j" 1; done
# the reopen alone, as lane.sh restore calls it: no engine tick runs a retention pass in between
stlib stream_reopen "$ST_DIR" gr >/dev/null 2>&1
check_eq "fixture: the restored lane is open" "no" "$(st_yes "$ST_ROOT/lanes/gr/.closed")"
check_eq "a restore to nine open lanes: streams/ is within 128 MiB before a tick" "1" "$(( $(st_sum "$ST_ROOT") <= 134217728 ? 1 : 0 ))"

echo "== streams: a restore and a push at once =="
# the restore waits on the lane lock of g8 (held) after it evicted g1..g7; a push to g1 meanwhile
# reads the budget of nine open lanes, not of eight
for i in $(seq 1 8); do st_pad "$ST_ROOT/lanes/g$i" $((16777216 - 4096)); done
lane_close_fixture st "$ST_REPO" gr >/dev/null 2>&1
check_eq "fixture: gr is closed again" "yes" "$(st_yes "$ST_ROOT/lanes/gr/.closed")"
st_hold "$ST_ROOT/lanes/g8/.lock"
(stlib stream_reopen "$ST_DIR" gr 120 >"$ST_TMP/ro.out" 2>&1; echo "rc=$?" >>"$ST_TMP/ro.out") & pro=$!
n=0; while [ "$(st_sum "$ST_ROOT/lanes/g7")" -gt 14913080 ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
check_eq "fixture: the restore evicted g7 and waits on g8" "1 yes" "$(( $(st_sum "$ST_ROOT/lanes/g7") <= 14913080 )) $(st_yes "$ST_ROOT/lanes/gr/.closed")"
for _ in $(seq 1 12); do awk -v l="$ST_LINE" 'BEGIN {for (i = 0; i < 500; i++) print l}' | push --monitor g1 --stream s1 >/dev/null 2>&1; done
check_eq "a push during the restore keeps its lane within 128 MiB / 9" "1" "$(( $(st_sum "$ST_ROOT/lanes/g1") <= 134217728 / 9 ))"
st_release "$ST_ROOT/lanes/g8/.lock"
wait "$pro"
check "the restore ends" "rc=0" "$(cat "$ST_TMP/ro.out")"
check_eq "the restored lane is open" "no" "$(st_yes "$ST_ROOT/lanes/gr/.closed")"
check_eq "a restore and a push at once: streams/ is within 128 MiB before a tick" "1" "$(( $(st_sum "$ST_ROOT") <= 134217728 ))"
check_eq "and no admission is left pending" "" "$(st_ls "$ST_ROOT/.pending" 2>/dev/null)"

echo "== streams: no push enters an unfinished admission =="
rm -rf "${ST_ROOT:?}"
st_lanefile nb; st_lanefile na
push --monitor nb --stream x --value 1 >/dev/null 2>&1
st_hold "$ST_ROOT/lanes/nb/.lock"
rm -f "$ST_TMP/pause" "$ST_TMP/pause.reached"; : >"$ST_TMP/pause"
(HERDR_GRAPH_STREAM_LOCK_WAIT=1 HERDR_GRAPH_STREAM_PAUSE_AT=admit-evict HERDR_GRAPH_STREAM_PAUSE_FILE="$ST_TMP/pause" push --monitor na --stream x --value 1 >"$ST_TMP/na1.out" 2>&1; echo "rc=$?" >>"$ST_TMP/na1.out") & pa=$!
n=0; while [ ! -e "$ST_TMP/pause.reached" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
check_eq "fixture: the first push is paused in its admission" "yes" "$(st_yes "$ST_TMP/pause.reached")"
out="$(HERDR_GRAPH_STREAM_LOCK_WAIT=1 push --monitor na --stream x --value 2 2>&1)"; rc=$?
check_rc "a second push during the admission waits and stays busy (exit 4)" 4 "$rc"
check_absent "it writes nothing" "PUSHED" "$out"
rm -f "$ST_TMP/pause"; wait "$pa"
check "the first push's eviction finds a busy lane: busy, nothing written" "rc=4" "$(cat "$ST_TMP/na1.out")"
check_eq "a failed admission leaves no lane folder" "no" "$(st_yes "$ST_ROOT/lanes/na")"
check_eq "and no admission pending" "" "$(st_ls "$ST_ROOT/.pending" 2>/dev/null)"
check_eq "the open count is 1" "1" "$(stlib stream_open_count "$ST_ROOT")"
st_release "$ST_ROOT/lanes/nb/.lock"
check_rc "with the lane lock free a push to the new lane writes" 0 "$(push --monitor na --stream x --value 3 >/dev/null 2>&1; echo $?)"
# a stopped admitter leaves a pending admission: it lowers budgets only until the next holder of the
# admission lock, here the engine's pass, clears it
st_lanefile nc
HERDR_GRAPH_STREAM_STOP_AT=admit-evict push --monitor nc --stream x --value 1 >/dev/null 2>&1
check_eq "fixture: a stopped admitter leaves its pending admission" "nc" "$(st_ls "$ST_ROOT/.pending")"
check_eq "it counts while pending" "3" "$(stlib stream_open_count "$ST_ROOT")"
stlib stream_retention "$ST_DIR"
check_eq "the engine's pass clears a pending admission of a dead admitter" "" "$(st_ls "$ST_ROOT/.pending")"
check_eq "the open count is 2 again" "2" "$(stlib stream_open_count "$ST_ROOT")"

echo "== streams: a failed input copy writes nothing =="
st_lanefile ic
IC="$ST_ROOT/lanes/ic"
push --monitor ic --stream x --value 1 >/dev/null 2>&1
out="$(printf '%s\n' '{"t":"pt","y":2}' '{"t":"pt","y":3}' '{"t":"pt","y":4}' '{"t":"pt","y":5}' | HERDR_GRAPH_STREAM_FAIL_AT=input push --monitor ic --stream x 2>&1)"; rc=$?
check_rc "stdin copied in part, then the copy fails: exit 1" 1 "$rc"
check "it says FAILED: input and that nothing was written" "FAILED: input" "$out"
check "nothing written" "nothing" "$out"
check_absent "no PUSHED for a cut batch" "PUSHED" "$out"
check_eq "no record of the cut batch is written" "1" "$(wc -l <"$IC/s/x/active.jsonl" | tr -d ' ')"
out="$(HERDR_GRAPH_STREAM_FAIL_AT=value push --monitor ic --stream x --value 9 2>&1)"; rc=$?
check_rc "a failed --value write: exit 1" 1 "$rc"
check "it says FAILED: value" "FAILED: value" "$out"
out="$(HERDR_GRAPH_STREAM_FAIL_AT=value push --monitor ic --stream g --kind gauge --value 9 2>&1)"; rc=$?
check_rc "a failed --value write of a gauge: exit 1" 1 "$rc"
check_eq "no gauge stream is made" "no" "$(st_yes "$IC/s/g")"
out="$(awk 'BEGIN {for (i = 0; i < 1100; i++) printf "{\"t\":\"log\",\"msg\":\"%0250d\"}\n", i}' | HERDR_GRAPH_STREAM_FAIL_AT=truncate push --monitor ic --stream tr 2>&1)"; rc=$?
check_rc "a failed truncation write: exit 1" 1 "$rc"
check "it says FAILED: truncate" "FAILED: truncate" "$out"
check_eq "no stream is made from a failed truncation" "no" "$(st_yes "$IC/s/tr")"
check_eq "the lane lock is free after a failed copy" "no" "$(st_yes "$IC/.lock")"
printf '{"t":"pt","y":7' >>"$IC/s/x/active.jsonl"
out="$(HERDR_GRAPH_STREAM_FAIL_AT=repair push --monitor ic --stream x --value 8 2>&1)"; rc=$?
check_rc "a cut line whose ending newline cannot be written: exit 1" 1 "$rc"
check "it says FAILED: repair" "FAILED: repair" "$out"
check_absent "no record is joined to the cut line" '"y":8' "$(cat "$IC/s/x/active.jsonl")"
check_eq "the lane lock is free after a failed repair" "no" "$(st_yes "$IC/.lock")"

echo "== streams: a cut extraction of the batch writes nothing =="
st_lanefile ex
EX="$ST_ROOT/lanes/ex/s/x"
printf '{"t":"kv","items":{"a":0}}\n{"t":"alert","text":"a0"}\n' | push --monitor ex --stream x --title "t0" >/dev/null 2>&1
ex_before="$(cat "$EX/meta.json" "$EX/state.json" "$EX/active.jsonl" | cksum)"
# a: the appended records, s: the state, m: the meta; failing: a part, then exit 1; quiet: a part, exit 0
for c in a s m; do
    for how in "" -quiet; do
        out="$(printf '{"t":"kv","items":{"a":1}}\n{"t":"alert","text":"a1"}\n' | HERDR_GRAPH_STREAM_FAIL_AT="extract-$c$how" push --monitor ex --stream x --title "t1" 2>&1)"; rc=$?
        check_rc "a cut extraction of the $c lines$how: exit 1" 1 "$rc"
        check "it says FAILED and nothing written ($c$how)" "FAILED: the batch's temporary files could not be written; written before it: nothing" "$out"
        check_eq "the stream files are unchanged ($c$how)" "$ex_before" "$(cat "$EX/meta.json" "$EX/state.json" "$EX/active.jsonl" | cksum)"
    done
done
check_rc "without a failure the same push writes" 0 "$(printf '{"t":"kv","items":{"a":1}}\n{"t":"alert","text":"a1"}\n' | push --monitor ex --stream x --title "t1" >/dev/null 2>&1; echo $?)"

echo "== streams: meta size before the records =="
rm -rf "${ST_ROOT:?}"
st_lanefile ms
MS="$ST_ROOT/lanes/ms/s"
out="$(push --monitor ms --stream t1 --value 1 --title "$(printf 'T%.0s' $(seq 1 200))" 2>&1)"; rc=$?
check_rc "a --title over 128 characters on a new stream is a usage error" 2 "$rc"
check_eq "no stream is made" "no" "$(st_yes "$MS/t1")"
out="$(push --monitor ms --stream t2 --value 1 --unit "uuuuuuuuuuuuuuuuuuuu" 2>&1)"; rc=$?
check_rc "a --unit over 16 characters is a usage error" 2 "$rc"
check_eq "no stream is made (2)" "no" "$(st_yes "$MS/t2")"
push --monitor ms --stream ex --value 1 --title "old" >/dev/null 2>&1
out="$(push --monitor ms --stream ex --value 2 --title "$(printf 'T%.0s' $(seq 1 200))" 2>&1)"; rc=$?
check_rc "a --title over 128 characters on an existing stream is a usage error" 2 "$rc"
check "the old meta stays" '"title":"old"' "$(cat "$MS/ex/meta.json")"
check_eq "and no record is written" "1" "$(wc -l <"$MS/ex/active.jsonl" | tr -d ' ')"
m1="$(jq -nc '{t: "meta", kind: "line", series: [range(20) | {id: ("s\(.)" + ("i" * 50)), label: ("l" * 120)}]}')"
m2="$(jq -nc '{t: "meta", title: ("T" * 128), unit: ("u" * 16), thresholds: [range(8) | {gte: 123456789, lte: 987654321, tone: "amber"}]}')"
check_eq "fixture: each meta record is under 4 KiB, both over it" "1 1 1" "$(( ${#m1} < 4096 )) $(( ${#m2} < 4096 )) $(( ${#m1} + ${#m2} > 4200 ))"
out="$(printf '%s\n%s\n{"t":"pt","y":1}\n' "$m1" "$m2" | push --monitor ms --stream nm 2>&1)"; rc=$?
check_rc "merged meta over 4 KiB on a new stream: dropped (exit 3)" 3 "$rc"
check "the why is size" "size" "$out"
check_eq "no stream without meta is made" "no" "$(st_yes "$MS/nm")"
out="$(printf '%s\n%s\n{"t":"pt","y":5}\n' "$m1" "$m2" | push --monitor ms --stream ex 2>&1)"; rc=$?
check_rc "merged meta over 4 KiB on an existing stream: the meta is dropped (exit 3)" 3 "$rc"
check "the old meta stays" '"title":"old"' "$(cat "$MS/ex/meta.json")"
check "with its kind" '"kind":"line"' "$(cat "$MS/ex/meta.json")"
check "the record that fits the kind is written" '"y":5' "$(tail -1 "$MS/ex/active.jsonl")"

echo "== streams: repeated pushes stay within the lane cap =="
rm -rf "${ST_ROOT:?}"
st_lanefile rp
RP="$ST_ROOT/lanes/rp"
mkdir -p "$RP/s"
for j in $(seq 1 15); do st_fill "$RP" "s$j" 1; done
st_pad "$RP" $((16777216 - 4096))
for _ in $(seq 1 20); do awk -v l="$ST_LINE" 'BEGIN {for (i = 0; i < 800; i++) print l}' | push --monitor rp --stream s1 >/dev/null 2>&1; done
check_eq "20 pushes of 200 KiB into a full lane keep it within 16 MiB" "1" "$(( $(st_sum "$RP") <= 16777216 ))"
check_eq "each file of the section is bounded at 16 MiB" "16384" "$(ulimit -f)"
check_eq "the section's scratch folder stays within 256 MiB" "1" "$(( $(du -sk "$ST_TMP" | cut -f1) <= 262144 ))"

echo "== streams: the pctl record (command time percentiles) =="
st_reset
PC="$ST_ROOT/lanes/mon/s/op"
printf '%s\n' '{"t":"pctl","wins":{"1h":{"full-tick":{"p50":2100,"p75":2900,"p95":6100,"p99":7000,"n":60,"x":1}},"all":{"lane-tick":{"p50":800,"p75":900,"p95":1500,"p99":2300,"n":7}},"5m":{}},"junk":1}' | push --monitor mon --stream op >/dev/null 2>&1
check_eq "a pctl stream takes the kind pctl from its first record" "pctl" "$(jq -r .kind "$PC/meta.json" 2>/dev/null)"
check_eq "a pctl record is appended, with only its known fields and windows" '{"1h":{"full-tick":{"p50":2100,"p75":2900,"p95":6100,"p99":7000,"n":60}},"all":{"lane-tick":{"p50":800,"p75":900,"p95":1500,"p99":2300,"n":7}}}' "$(jq -c .wins "$PC/active.jsonl" 2>/dev/null)"
printf '%s\n' '{"t":"pctl","wins":{"1h":{"full-tick":{"p50":-1,"p75":1,"p95":1,"p99":1,"n":1}}}}' '{"t":"pctl","wins":{"1h":{"a b":{"p50":1,"p75":1,"p95":1,"p99":1,"n":1}}}}' '{"t":"pctl","wins":{"1h":{"k":{"p50":1,"p75":1,"p95":1,"n":1}}}}' '{"t":"pt","y":1}' | push --monitor mon --stream op >/dev/null 2>&1
check_eq "a negative value, a kind with a space, a missing percentile and a point are dropped from a pctl stream" "1" "$(wc -l <"$PC/active.jsonl" | tr -d ' ')"
out="$(push --monitor mon --stream op2 --kind pctl --title "Command times" --unit ms </dev/null 2>&1)"; rc=$?
check_rc "--kind pctl is a known kind" 0 "$rc"

echo "== streams: one push's cost =="
rm -rf "${ST_ROOT:?}"
mkdir -p "$ST_TMP/jqw"
printf '#!/bin/sh\necho x >>"%s/jq.calls"\nexec "%s" "$@"\n' "$ST_TMP" "$(command -v jq)" >"$ST_TMP/jqw/jq"; chmod +x "$ST_TMP/jqw/jq"
rm -f "$ST_TMP/jq.calls"
t0="$(ms)"
awk 'BEGIN {for (i = 0; i < 500; i++) print "{\"t\":\"log\",\"msg\":\"n" i "\"}"}' | (cd "$ST_REPO" && PATH="$ST_TMP/jqw:$FIX/stub-herdr:$ST_BIN:$PATH" XDG_CONFIG_HOME="$ST_TMP/config" bash "$PLUGIN/scripts/monitor.sh" push --monitor mon --stream cost >/dev/null 2>&1)
t1="$(ms)"
ST_FAST="$(st_fast_ms 1000)"
check "one push of 500 records takes under 1 s (scaled by load)" "fast" "$( [ $((t1 - t0)) -lt "$ST_FAST" ] && echo fast || echo "slow $((t1 - t0)) ms, limit $ST_FAST ms")"
check "one push runs at most 4 jq processes" "few" "$( [ "$(wc -l <"$ST_TMP/jq.calls")" -le 4 ] && echo few || echo "$(wc -l <"$ST_TMP/jq.calls") jq calls")"

echo "== streams: the stream count in view.json (data pane S2) =="
mkdir -p "$ST_ROOT/lanes/mon/s/Bad.x" "$ST_ROOT/lanes/mon/s/.hidden"
: >"$ST_ROOT/lanes/mon/s/stray-file"
st engine tick --repo "$ST_REPO" --no-gh >/dev/null 2>&1
ST_VIEW="$(git -C "$ST_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/view.json"
check_eq "a monitor row counts its streams by the stream id rule (stray entries do not count)" "1" "$(jq -r '.[] | select(.lane == "mon") | .monitor.streams' "$ST_VIEW")"
check_eq "a lane that is no monitor has no stream count" "null" "$(jq -r '.[] | select(.lane == "work") | .monitor.streams // null' "$ST_VIEW")"

echo "== streams: the docs =="
ST_REF="$(cat "$PLUGIN"/references/monitor/*.md)"
check "the reference has the data streams section" "## Data streams (the data pane)" "$ST_REF"
check "the reference names push and the record classes" "monitor.sh push --monitor M --stream S" "$ST_REF"
check "the reference states the lane budget" "min(16 MiB, 128 MiB" "$ST_REF"
check "the role may push its numbers" "monitor.sh push" "$(cat "$PLUGIN/roles/monitor.md")"
check "the README names the streams for all three clients" "monitor.sh push" "$(cat "$PLUGIN/README.md")"

rm -rf "${ST_TMP:?}"
