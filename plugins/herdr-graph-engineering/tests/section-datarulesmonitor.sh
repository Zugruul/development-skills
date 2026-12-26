#!/usr/bin/env bash
# section-datarulesmonitor.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules, phase 5: monitor marks. Each probe and feeder read is matched against the marked vendors
# and sources (hosts, MCP servers, command names) and against its declared.probes entry. A match marks
# the monitor lane before the read runs; a probe then runs only on a profile that may handle the mark.
# The text of a marked read never reaches a file raw: the probe line, the saved read and a finding hold
# placeholders or a pointer. Invented data only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: monitor marks =="

DM_TMP="$(cd "$(mktemp -d)" && pwd -P)"
DM_REPO="$DM_TMP/repo" DM_CFG="$DM_TMP/config" DM_BIN="$DM_TMP/bin" DM_STATE="$DM_TMP/state"
DM_FILE="$DM_CFG/herdr-graph/data-rules.yaml"
mkdir -p "$DM_CFG/herdr-graph" "$DM_BIN" "$DM_STATE"
git init -q -b main "$DM_REPO" && git -C "$DM_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
DM_DIR="$DM_REPO/.git/herdr-graph"
# the vendor command: it writes a marker when it runs, so a test sees whether the read ran
printf '#!/bin/sh\ntouch "%s/ran-datadog"\necho "slo 42 owner jane.roewen@example.org"\n' "$DM_TMP" >"$DM_BIN/datadog-ci"
printf '#!/bin/sh\ntouch "%s/ran-mytool"\necho "7 open for Mrs. Jane Roewen"\n' "$DM_TMP" >"$DM_BIN/my-tool"
printf '#!/bin/sh\ntouch "%s/ran-curl"\nprintf "{\\"ok\\":1,\\"owner\\":\\"jane.roewen@example.org\\"}\\n__HTTP_STATUS__200"\n' "$DM_TMP" >"$DM_BIN/curl"
chmod +x "$DM_BIN/datadog-ci" "$DM_BIN/my-tool" "$DM_BIN/curl"
dm() { local s="$1"; shift; (cd "$DM_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_VERIFY_FILE \
    HOME="$DM_TMP" XDG_CONFIG_HOME="$DM_CFG" XDG_STATE_HOME="$DM_STATE" PATH="$DM_BIN:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$DM_TMP" \
    GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_PROBE_MIN=0 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
dm_confirm() {
    local h
    h="$(yq -o=json '.' "$DM_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$DM_FILE"
    chmod 600 "$DM_FILE"
}
dm_sha() { printf '%s' "$1" | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1; }
dm_rules() { # protected: datadog marked baa, the clickup source marked baa; one allowed profile
    cat >"$DM_FILE" <<'EOF'
version: 1
answer: protected
orchestrator: blind
profiles:
  claude-enterprise:
    kind: claude
    env: {CLAUDE_CONFIG_DIR: "~/.claude-enterprise"}
    verify: {check: claude-auth, org_id: org-ent}
    may_handle: [phi, pii, baa]
marks:
  sources:
    clickup: [baa]
  vendors:
    datadog:
      tags: [baa]
      match: {hosts: ["datadoghq.com"], mcp: ["datadog"], commands: ["datadog-ci"]}
EOF
    dm_confirm
}
DM_RAW=("Jane" "Roewen" "jane.roewen@example.org")
dm_leaks() { # LABEL: no raw value in any file of the repository's lane folder
    local v hits
    for v in "${DM_RAW[@]}"; do
        hits="$(grep -rIl -F -- "$v" "$DM_DIR" 2>/dev/null | sed "s|^$DM_DIR/||" | tr '\n' ' ')"
        check_eq "$1: no file holds $v" "" "$hits"
    done
}

echo "-- check --match: a read against the marked vendors and sources"
dm_rules
for r in "cmd: datadog-ci slo get x" "http: https://api.datadoghq.com/api/v1/slo" "mcp: datadog.get_slo" "page: https://app.datadoghq.com/slo"; do
    out="$(dm data-rules check --match "$r")"; rc=$?
    check "match: $r is marked baa by datadog" "MATCH baa datadog" "$out"
    check_rc "match: $r exits 0" 0 "$rc"
done
check "match: a marked source's host" "MATCH baa clickup" "$(dm data-rules check --match "http: https://api.clickup.com/api/v2/task/1")"
for r in "cmd: git status" "http: https://status.example.com/health" "file: README.md" "graph: health"; do
    check "match: $r has no mark" "NO MATCH" "$(dm data-rules check --match "$r")"
done
out="$(dm data-rules check --match "cmd: my-tool q" --key mon/q --approved)"; rc=$?
check "match: an approved command with no direct match needs its declaration" "UNDECLARED PROBE mon/q" "$out"
check_rc "match: it exits 6" 6 "$rc"
check "match: an approved command that matches directly needs none" "MATCH baa datadog" "$(dm data-rules check --match "cmd: datadog-ci slo get x" --key mon/q --approved)"
check "match: a known read tool needs no declaration" "NO MATCH" "$(dm data-rules check --match "cmd: git log -1" --key mon/q)"
yq -i ".declared.probes[\"mon/q\"] = {\"reads\": \"clickup\", \"cmd_sha256\": \"$(dm_sha "my-tool q")\"}" "$DM_FILE"; dm_confirm
check "match: a declaration that reads a marked system marks it" "MATCH baa clickup" "$(dm data-rules check --match "cmd: my-tool q" --key mon/q --approved)"
check "match: a declaration for another command does not apply" "UNDECLARED PROBE mon/q" "$(dm data-rules check --match "cmd: my-tool other" --key mon/q --approved)"
yq -i ".declared.probes[\"mon/q\"] = {\"reads\": \"none\", \"cmd_sha256\": \"$(dm_sha "my-tool q")\"}" "$DM_FILE"; dm_confirm
check "match: a declaration that reads none gives no mark" "NO MATCH" "$(dm data-rules check --match "cmd: my-tool q" --key mon/q --approved)"
data_rules_none "$DM_CFG"
check "match: rules none with no mark: no match" "NO MATCH" "$(dm data-rules check --match "cmd: datadog-ci slo get x")"
check "match: rules none: an approved command needs no declaration (no mark exists)" "NO MATCH" "$(dm data-rules check --match "cmd: my-tool q" --key mon/q --approved)"

echo "-- a probe marks the lane before its read runs"
dm_rules
dm lane new --repo "$DM_REPO" --lane mon --pattern monitor --idea "watch the slo" --owner graph --input targets="cmd: echo ok" --input until="closed" >/dev/null
dm monitor allow --repo "$DM_REPO" --cmd "datadog-ci slo get x" --words "yes, read the slo" >/dev/null
rm -f "$DM_TMP/ran-datadog"
out="$(dm monitor probe --repo "$DM_REPO" --monitor mon --read "cmd: datadog-ci slo get x")"
check_eq "probe: on no allowed profile the read is refused" "refused" "$(jq -r .state <<<"$out")"
check "probe: the refusal names the mark" "PROTECTED READ" "$out"
check_eq "probe: the lane is marked before the read" "baa" "$(yq -r '.data.tags | join(",")' "$DM_DIR/mon.yaml")"
check "probe: the mark says where it came from" "datadog" "$(yq -r '.data.from | join(" ")' "$DM_DIR/mon.yaml")"
check_eq "probe: the read did not run" "no" "$([ -f "$DM_TMP/ran-datadog" ] && echo yes || echo no)"
out="$(HERDR_GRAPH_PROFILE=claude-enterprise dm monitor probe --repo "$DM_REPO" --monitor mon --name slo --read "cmd: datadog-ci slo get x" --save)"
check_eq "probe: on an allowed profile the read runs" "ok" "$(jq -r .state <<<"$out")"
check_eq "probe: the read ran" "yes" "$([ -f "$DM_TMP/ran-datadog" ] && echo yes || echo no)"
check "probe: the evidence is a pointer, not the read" "protected (baa)" "$(jq -r .evidence <<<"$out")"
check_absent "probe: the line holds no raw value" "roewen" "$(printf '%s' "$out" | tr '[:upper:]' '[:lower:]')"
check "probe: the saved read holds placeholders" "[email]" "$(cat "$DM_DIR/reads/mon/slo.txt" 2>/dev/null)"
rm -f "$DM_TMP/ran-curl"
out="$(dm monitor probe --repo "$DM_REPO" --monitor mon --read "http: https://api.datadoghq.com/api/v1/slo")"
check_eq "probe: an http read of a marked host is refused on no allowed profile" "refused" "$(jq -r .state <<<"$out")"
check_eq "probe: and curl did not run" "no" "$([ -f "$DM_TMP/ran-curl" ] && echo yes || echo no)"
dm monitor allow --repo "$DM_REPO" --cmd "my-tool q" --words "yes, read my tool" >/dev/null
rm -f "$DM_TMP/ran-mytool"
out="$(HERDR_GRAPH_PROFILE=claude-enterprise dm monitor probe --repo "$DM_REPO" --monitor mon --name q --read "cmd: my-tool q")"
check_eq "probe: an approved command with no declaration is refused while marks exist" "refused" "$(jq -r .state <<<"$out")"
check "probe: it says to declare it" "UNDECLARED PROBE mon/q" "$out"
check_eq "probe: and it did not run" "no" "$([ -f "$DM_TMP/ran-mytool" ] && echo yes || echo no)"
out="$(dm monitor probe --repo "$DM_REPO" --monitor mon --read "cmd: git status")"
check_absent "probe: a read with no mark is not refused by the data rules" "PROTECTED" "$out"
dm_leaks "after the probes"

echo "-- a finding of a marked lane keeps no raw text"
out="$(dm monitor finding raise --repo "$DM_REPO" --monitor mon --id F1 --symptom "slo low for jane.roewen@example.org" --evidence "rows: Mrs. Jane Roewen 42" --action "look at the slo" --tier user --confidence high --undo "none")"
check "finding: it is raised" "F1" "$out"
st="$(dm monitor status --repo "$DM_REPO" --monitor mon)"
check "finding: the evidence is a pointer" "protected (baa): see reads/mon" "$st"
check "finding: the symptom keeps its words, with placeholders" "slo low for [email]" "$st"
dm_leaks "after the finding"

echo "-- scrub --json: keys and values, at every depth"
out="$(printf '%s\n' '{"t":"bar","cats":{"jane.roewen@example.org":3,"Mrs. Jane Roewen":2},"label":"jane.roewen@example.org"}' '{"t":"pts","y":{"555-867-5309":1}}' '{"t":"kv","items":{"deep":{"Patient: Mrs. Jane Roewen":{"jane.roewen@example.org":"x"}}}}' | dm data-rules scrub --json)"
check_absent "scrub --json: no raw email key" "jane.roewen" "$out"
check_absent "scrub --json: no raw name key" "Roewen" "$out"
check_absent "scrub --json: no raw phone key" "867-5309" "$out"
check "scrub --json: a key becomes its placeholder" '"[email]"' "$out"
check_eq "scrub --json: each line stays JSON" "3" "$(printf '%s\n' "$out" | jq -c . 2>/dev/null | grep -c .)"
check_eq "scrub --json: two keys with one placeholder add their numbers" "3" "$(printf '%s\n' '{"t":"bar","cats":{"a@example.org":1,"b@example.org":2}}' | dm data-rules scrub --json | jq -r '.cats["[email]"]')"

echo "-- a stream of a marked lane: protected (placeholders, locked) or released (numbers and labels only)"
DM_S="$DM_DIR/streams/lanes/mon/s"
out="$(printf 'owner jane.roewen@example.org slo 42\n' | dm monitor push --repo "$DM_REPO" --monitor mon --stream logs --kind log --format lines --title "Owner Mrs. Jane Roewen")"; rc=$?
check_rc "protected: the push is written" 0 "$rc"
check "protected: the log line holds the placeholder" "[email]" "$(cat "$DM_S/logs/active.jsonl")"
check "protected: the title holds the placeholder" "[person]" "$(cat "$DM_S/logs/meta.json")"
check_eq "protected: the stream's class" "protected baa" "$(jq -r '"\(.class) \(.tags | join(","))"' "$DM_S/logs/class.json" 2>/dev/null)"
printf '{"t":"table","cols":["owner"],"rows":[["jane.roewen@example.org"]]}\n' | dm monitor push --repo "$DM_REPO" --monitor mon --stream owners >/dev/null
check "protected: a JSON record keeps its shape, its text through the placeholders" '"rows":[["[email]"]]' "$(tr -d ' ' <"$DM_S/owners/state.json")"
printf '{"t":"bar","cats":{"jane.roewen@example.org":3}}\n' | dm monitor push --repo "$DM_REPO" --monitor mon --stream cats >/dev/null
check_absent "protected: a bar category key is scrubbed in the stream files" "jane.roewen" "$(cat "$DM_S/cats/"* 2>/dev/null)"
yq -i ".declared.releases[\"mon/slo\"] = {\"vendor\": \"datadog\", \"labels\": [\"slo\", \"target\"], \"read_sha256\": \"$(dm_sha "cmd: datadog-ci slo get x")\"}" "$DM_FILE"; dm_confirm
out="$(dm monitor push --repo "$DM_REPO" --monitor mon --stream slo --from-read "cmd: datadog-ci slo get x" --value 42 --series slo --title slo)"; rc=$?
check_rc "released: numbers with declared labels are written" 0 "$rc"
check_eq "released: the stream's class" "released baa" "$(jq -r '"\(.class) \(.tags | join(","))"' "$DM_S/slo/class.json" 2>/dev/null)"
out="$(dm monitor push --repo "$DM_REPO" --monitor mon --stream slo --from-read "cmd: datadog-ci slo get x" --value 42 --series owner)"; rc=$?
check "released: a series name outside the labels is refused" "PROTECTED TEXT" "$out"
check_rc "released: that push exits 6" 6 "$rc"
yq -i ".declared.releases[\"mon/notes\"] = {\"vendor\": \"datadog\", \"labels\": [\"slo\"], \"read_sha256\": \"$(dm_sha "cmd: datadog-ci slo get x")\"}" "$DM_FILE"; dm_confirm
out="$(printf '{"t":"log","msg":"slo 42"}\n' | dm monitor push --repo "$DM_REPO" --monitor mon --stream notes --from-read "cmd: datadog-ci slo get x")"; rc=$?
check "released: a text record is refused" "PROTECTED TEXT" "$out"
check_rc "released: the text push exits 6" 6 "$rc"
out="$(dm monitor push --repo "$DM_REPO" --monitor mon --stream slo --from-read "cmd: datadog-ci slo get x" --value 42 --series slo --title "slo of Mrs. Roewen")"; rc=$?
check_rc "released: a title outside the labels is refused" 6 "$rc"
out="$(dm monitor push --repo "$DM_REPO" --monitor mon --stream slo2 --from-read "cmd: datadog-ci other" --value 7)"
check_eq "released: a read that is not the declared one gives a protected stream" "protected" "$(jq -r .class "$DM_S/slo2/class.json" 2>/dev/null)"

echo "-- the class is written before the records: a push that stops halfway leaves no stream without its lock"
dm_push() { printf 'slo 42\n' | dm monitor push --repo "$DM_REPO" --monitor mon --kind log --format lines "$@"; }
dm_class() { jq -r .class "$DM_S/$1/class.json" 2>/dev/null; }
for point in meta-tmp meta-rename append; do
    HERDR_GRAPH_STREAM_STOP_AT="$point" dm_push --stream "stop-$point" >/dev/null 2>&1
    check_eq "stopped at $point: the stream has its class" "protected" "$(dm_class "stop-$point")"
done
check_eq "stopped at append: its record is there" "1" "$(grep -c . "$DM_S/stop-append/active.jsonl" 2>/dev/null)"
printf '{"t":"kv","items":{"a":1}}\n' | HERDR_GRAPH_STREAM_STOP_AT=state-rename dm monitor push --repo "$DM_REPO" --monitor mon --stream stop-state >/dev/null 2>&1
check_eq "stopped after the state: the stream has its class" "protected" "$(dm_class stop-state)"
HERDR_GRAPH_STREAM_STOP_AT=class dm_push --stream stop-class >/dev/null 2>&1
check_eq "stopped after the class: a class and nothing else" "class.json" "$(ls "$DM_S/stop-class" 2>&1)"
out="$(dm monitor streams --repo "$DM_REPO" --monitor mon)"; rc=$?
check_rc "a class with no records: streams lists the lane" 0 "$rc"
check "a class with no records: the stream has 0 records" "stop-class protected (baa) records 0" "$out"
out="$(dm monitor streams --repo "$DM_REPO" --monitor mon --show stop-class)"; rc=$?
check_rc "a class with no records: --show refuses it, it is locked" 6 "$rc"
check "a class with no records: --show says why" "protected (baa)" "$out"
dm_push --stream stop-class >/dev/null; rc=$?
check_rc "a class with no records: the next push is written" 0 "$rc"
check_eq "a class with no records: the next push adds its record" "1" "$(grep -c . "$DM_S/stop-class/active.jsonl" 2>/dev/null)"
out="$(HERDR_GRAPH_STREAM_FAIL_AT=class dm_push --stream fail-class)"; rc=$?
check_rc "the class cannot be written: the push fails" 1 "$rc"
check "the class cannot be written: nothing is written before it" "FAILED: class (class.json, the data rules class of the stream); written before it: nothing" "$out"
check_eq "the class cannot be written: the stream folder holds no file" "" "$(ls -A "$DM_S/fail-class" 2>/dev/null)"
# a released push never opens a stream with protected records (section-streamlock.sh has the refusal)
yq -i ".declared.releases[\"mon/turn\"] = {\"vendor\": \"datadog\", \"labels\": [\"slo\"], \"read_sha256\": \"$(dm_sha "cmd: datadog-ci slo get x")\"}" "$DM_FILE"; dm_confirm
dm monitor push --repo "$DM_REPO" --monitor mon --stream turn --value 1 --series slo >/dev/null
check_eq "turn: protected first" "protected" "$(dm_class turn)"
dm monitor push --repo "$DM_REPO" --monitor mon --stream turn --from-read "cmd: datadog-ci slo get x" --value 2 --series slo >/dev/null; rc=$?
check_rc "turn: a released push to it is refused" 6 "$rc"
check_eq "turn: and leaves it locked" "protected" "$(dm_class turn)"
dm monitor streams --repo "$DM_REPO" --monitor mon --drop turn >/dev/null
dm monitor push --repo "$DM_REPO" --monitor mon --stream turn --from-read "cmd: datadog-ci slo get x" --value 3 --series slo >/dev/null
check_eq "turn: after a drop the released push makes it released" "released" "$(dm_class turn)"
HERDR_GRAPH_STREAM_STOP_AT=meta-tmp dm monitor push --repo "$DM_REPO" --monitor mon --stream turn --value 4 --series slo --title new >/dev/null 2>&1
check_eq "turn: a protected push locks it before its first text" "protected" "$(dm_class turn)"

echo "-- a feeder marks its lane before its read, and pushes through the release"
dm lane new --repo "$DM_REPO" --lane mon2 --pattern monitor --idea "feed the slo" --owner graph --input targets="cmd: echo ok" --input until="closed" >/dev/null
yq -i ".declared.releases[\"mon2/slo\"] = {\"vendor\": \"datadog\", \"labels\": [\"slo\"], \"read_sha256\": \"$(dm_sha "cmd: datadog-ci slo get x")\"}" "$DM_FILE"; dm_confirm
mkdir -p "$DM_DIR/reports"
cat >"$DM_DIR/reports/mon2-probes.yaml" <<'YAML'
probes: []
feeders:
  - stream: slo
    read: "cmd: datadog-ci slo get x"
    parse: "regex:slo ([0-9]+)"
    as: value
    series: slo
    title: slo
    every: 30
YAML
out="$(dm feeder start --repo "$DM_REPO" --monitor mon2 --no-wait)"
check_eq "feeder: it starts (or a tick started it first)" "1" "$(printf '%s\n' "$out" | grep -cE '^(STARTED|RUNNING) slo')"
check_eq "feeder: the lane is marked at the start" "baa" "$(yq -r '.data.tags | join(",")' "$DM_DIR/mon2.yaml")"
# a push writes class.json before the record: wait for the record
for _ in $(seq 1 50); do [ -s "$DM_DIR/streams/lanes/mon2/s/slo/active.jsonl" ] && break; sleep 0.2; done
check_eq "feeder: its stream is released" "released" "$(jq -r .class "$DM_DIR/streams/lanes/mon2/s/slo/class.json" 2>/dev/null)"
check "feeder: the point is written" '"y":42' "$(tr -d ' ' <"$DM_DIR/streams/lanes/mon2/s/slo/active.jsonl" 2>/dev/null)"
dm feeder stop --repo "$DM_REPO" --monitor mon2 >/dev/null
dm_leaks "after the streams"

echo "-- an unmarked lane: no class"
dm lane new --repo "$DM_REPO" --lane mon3 --pattern monitor --idea "plain" --owner graph --input targets="cmd: echo ok" --input until="closed" >/dev/null
dm monitor push --repo "$DM_REPO" --monitor mon3 --stream load --value 3 >/dev/null
check_eq "unmarked: no class file" "no" "$([ -f "$DM_DIR/streams/lanes/mon3/s/load/class.json" ] && echo yes || echo no)"

# the panel reads the mark of a cleared lane from these lines of its file (panel/src/source/lane-marks.ts)
check_eq "a marked lane's file: the mark as top-level lines" "data:|  tags:|    - baa" "$(grep -A2 '^data:' "$DM_DIR/mon.yaml" | sed 's/["]//g' | paste -sd'|' -)"
check_eq "a plain lane's file has no such line" "" "$(grep '^data:' "$DM_DIR/mon3.yaml")"

echo "-- cross-lane watchers skip a protected lane"
dm lane new --repo "$DM_REPO" --lane alpha --pattern investigate --idea "plain work" --owner graph >/dev/null
dm lane new --repo "$DM_REPO" --lane beta --pattern investigate --idea "marked work" --owner graph >/dev/null
dm lane mark --repo "$DM_REPO" --lane beta --tags phi --from "test" >/dev/null
dm engine tick --repo "$DM_REPO" >/dev/null 2>&1
check_eq "view: a marked lane carries its tags" "phi" "$(jq -r '.[] | select(.lane == "beta") | (.data.tags // []) | join(",")' "$DM_DIR/view.json" 2>/dev/null)"
check_eq "view: an unmarked lane carries none" "" "$(jq -r '.[] | select(.lane == "alpha") | (.data.tags // []) | join(",")' "$DM_DIR/view.json" 2>/dev/null)"
tg="$(dm session-monitor targets --repo "$DM_REPO")"
check "session monitor: it watches the plain lane" "alpha" "$tg"
check_absent "session monitor: it skips the protected lane" "beta" "$tg"
out="$(dm session-monitor health --repo "$DM_REPO")"
check "session monitor: its health counts the protected lanes it does not watch" "protected lanes not watched: 1" "$out"
check_absent "session monitor: and never names them" "beta" "$out"

echo "-- the panel: probe is refused while a protected stream is revealed"
mkdir -p "$DM_STATE/herdr-graph/data-reveal"
printf '{"until": %s, "lane": "mon", "stream": "logs"}\n' "$(( ($(date +%s) + 300) * 1000 ))" >"$DM_STATE/herdr-graph/data-reveal/p1.json"
out="$(dm monitor probe --repo "$DM_REPO" --read "panel:")"
check_eq "reveal: the panel probe is refused" "refused" "$(jq -r .state <<<"$out")"
check "reveal: it says why" "revealed" "$out"
printf '{"until": %s}\n' "$(( ($(date +%s) - 10) * 1000 ))" >"$DM_STATE/herdr-graph/data-reveal/p1.json"
out="$(dm monitor probe --repo "$DM_REPO" --read "panel:")"
check_absent "reveal: an ended reveal does not refuse it" "revealed" "$out"

stop_loops
rm -rf "${DM_TMP:?}"
