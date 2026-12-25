#!/usr/bin/env bash
# section-streamlock.sh -- sourced by run-tests.sh; do not run standalone.
# The lock of protected streams in the scripts (references/data-rules.md, "Feeders and streams" and "The
# data pane"): a release opens only the records it names, a released class ends with its lane, monitor.sh
# streams prints no text of a locked stream, a close keeps the closed file of an earlier lane.
# The table of cases is section-streamlocktable.sh. Invented data only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== the lock of protected streams =="

SL_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SL_REPO="$SL_TMP/repo" SL_CFG="$SL_TMP/config" SL_CASES="$FIX/stream-lock.json"
SL_FILE="$SL_CFG/herdr-graph/data-rules.yaml" SL_READ="cmd: datadog-ci slo get x"
mkdir -p "$SL_CFG/herdr-graph" "$SL_TMP/state"
git init -q -b main "$SL_REPO" && git -C "$SL_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
SL_DIR="$SL_REPO/.git/herdr-graph" SL_S="$SL_REPO/.git/herdr-graph/streams/lanes/mon/s"
sl() { local s="$1"; shift; (cd "$SL_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK \
    HOME="$SL_TMP" XDG_CONFIG_HOME="$SL_CFG" XDG_STATE_HOME="$SL_TMP/state" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SL_TMP" \
    GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
sl_sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | cut -d' ' -f1; }
cat >"$SL_FILE" <<'YAML'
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
  sources: {}
  vendors:
    datadog:
      tags: [baa]
      match: {hosts: ["datadoghq.com"], mcp: ["datadog"], commands: ["datadog-ci"]}
YAML
for s in fresh turn old oldtext oldlane next halfway; do
    yq -i ".declared.releases[\"mon/$s\"] = {\"vendor\": \"datadog\", \"labels\": [\"slo\"], \"read_sha256\": \"$(printf '%s' "$SL_READ" | sl_sha)\"}" "$SL_FILE"
done
H="sha256:$(yq -o=json '.' "$SL_FILE" | jq -S -c 'del(.confirmed)' | sl_sha)" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$SL_FILE"
chmod 600 "$SL_FILE"
sl_new() { sl lane new --repo "$SL_REPO" --lane mon --pattern monitor --idea "watch the slo" --owner graph --input targets="cmd: echo ok" --input until="closed" >/dev/null; }
sl_text() { printf 'hidden-text %s\n' "${2:-1}" | sl monitor push --repo "$SL_REPO" --monitor mon --stream "$1" --kind log --format lines --title hidden-title; }
sl_num() { local s="$1" v="$2"; shift 2; sl monitor push --repo "$SL_REPO" --monitor mon --stream "$s" --value "$v" --series slo "$@"; }
sl_rel() { sl monitor push --repo "$SL_REPO" --monitor mon --stream "$1" --from-read "$SL_READ" --value "$2" --series slo; }
sl_show() { sl monitor streams --repo "$SL_REPO" --monitor mon --show "$1"; }
sl_class() { jq -r '.class // ""' "$SL_S/$1/class.json" 2>/dev/null; }
sl_recs() { cat "$SL_S/$1/"*.jsonl 2>/dev/null | grep -c .; }
sl_new
sl lane mark --repo "$SL_REPO" --lane mon --tags baa --from test >/dev/null
# the lane was made an hour ago: a lane that takes its name later has another time
yq -i '.created = "2026-12-01T10:00:00Z"' "$SL_DIR/mon.yaml"

echo "-- a release opens only the records that it names"
sl_rel fresh 1 >/dev/null; out="$(sl_rel fresh 2)"; rc=$?
check_rc "release: a stream with only released records takes the next one" 0 "$rc"
check_eq "release: its class names its lane" "released 2026-12-01T10:00:00Z" "$(jq -r '"\(.class) \(.lane)"' "$SL_S/fresh/class.json")"
check "release: --show prints it" '"y":2' "$(sl_show fresh)"
sl_num turn 1 >/dev/null
out="$(sl_rel turn 2)"; rc=$?
check_rc "release: a stream with older protected records refuses the released push" 6 "$rc"
check "release: the line says why" "REFUSED: released push: stream turn of lane mon holds protected records, and a release opens only the records that it names" "$out"
check "release: the line says what to do" "monitor.sh streams --monitor mon --drop turn" "$out"
check_eq "release: it is one line" "1" "$(printf '%s\n' "$out" | grep -c .)"
check_eq "release: the stream stays protected, with nothing added" "protected 1" "$(sl_class turn) $(sl_recs turn)"
sl monitor streams --repo "$SL_REPO" --monitor mon --drop turn >/dev/null
sl_rel turn 3 >/dev/null; rc=$?
check_rc "release: after the drop the released push is written" 0 "$rc"
sl_num turn 4 >/dev/null
check_eq "release: a protected push locks a released stream" "protected" "$(sl_class turn)"
sl_rel turn 5 >/dev/null; rc=$?
check_rc "release: and no later release opens it" 6 "$rc"
HERDR_GRAPH_STREAM_STOP_AT=class sl_num halfway 1 >/dev/null 2>&1
sl_rel halfway 2 >/dev/null; rc=$?
check_rc "release: a protected class with no records holds nothing: the released push is written" 0 "$rc"

echo "-- a released class from before the update names no lane"
sl_old() { jq -c 'del(.lane) | .class = "released"' "$SL_S/$1/class.json" >"$SL_TMP/c" && cp "$SL_TMP/c" "$SL_S/$1/class.json"; }
sl_rel old 1 >/dev/null; sl_old old
check "old class: locked until the next released push" "protected (baa)" "$(sl_show old)"
sl_rel old 2 >/dev/null; rc=$?
check_rc "old class: the next released push is written, with no step of the user" 0 "$rc"
check "old class: and the stream is open again, with its older numbers" '"y":1' "$(sl_show old)"
sl_num oldtext 1 --title hidden-title >/dev/null; sl_old oldtext
out="$(sl_rel oldtext 2)"; rc=$?
check_rc "old class: a stream that a release opened with its older text is refused" 6 "$rc"
check "old class: and stays locked" "protected (baa)" "$(sl_show oldtext)"
sl_rel oldlane 1 >/dev/null; sl_old oldlane
jq -c '.created = "2026-11-01T10:00:00Z"' "$SL_S/oldlane/meta.json" >"$SL_TMP/m" && cp "$SL_TMP/m" "$SL_S/oldlane/meta.json"
sl_rel oldlane 2 >/dev/null; rc=$?
check_rc "old class: a stream older than the lane is refused" 6 "$rc"

echo "-- monitor.sh streams prints no text of a locked stream"
sl_text notes >/dev/null
out="$(sl_show notes)"; rc=$?
check_rc "--show: a locked stream is refused" 6 "$rc"
check "--show: the words of the panel" "$(jq -r .words.tags "$SL_CASES")" "$out"
check_absent "--show: no text" "hidden" "$out"
out="$(sl monitor streams --repo "$SL_REPO" --monitor mon)"
check "the list: a locked stream has its lock in place of kind and title" "notes protected (baa) records 1" "$out"
check_absent "the list: no title" "hidden" "$out"
out="$(sl monitor streams --repo "$SL_REPO" --monitor mon --json)"
check_eq "--json: a locked stream has no kind and no title" '{"kind":"","title":"","locked":true,"tags":["baa"],"records":1}' "$(jq -c '.[] | select(.id == "notes") | {kind, title, locked, tags, records}' <<<"$out")"
check_eq "--json: a released stream is as before" '{"kind":"line","locked":false}' "$(jq -c '.[] | select(.id == "fresh") | {kind, locked}' <<<"$out")"
check_absent "--json: no title of a locked stream" "hidden" "$out"

echo "-- a close keeps the closed file of an earlier lane, and a class ends with its lane"
sl_rel next 1 >/dev/null
lane_close_fixture sl "$SL_REPO" mon >/dev/null
check_eq "closed: the marked lane's file" "baa" "$(yq -r '.data.tags | join(",")' "$SL_DIR/closed/mon.yaml")"
check "closed: its released stream still shows" '"y":1' "$(sl_show next)"
sl_new
check "a new lane of the name: the released class of the closed one is over" "protected (baa)" "$(sl_show next)"
# the engine opens the streams folder again for the open lane of the name (stream_retention)
rm -f "$SL_DIR/streams/lanes/mon/.closed"
sl_num next 2 --title hidden-title >/dev/null; rc=$?
check_rc "a plain push to a released stream of the earlier lane is written" 0 "$rc"
check_eq "and the stream is protected before its text" "protected" "$(sl_class next)"
sl_text own >/dev/null
check "a plain lane's own stream shows" "hidden-text" "$(sl_show own)"
check_eq "and has no class" "" "$(sl_class own)"
out="$(lane_close_fixture sl "$SL_REPO" mon)"; rc=$?
check_rc "the plain lane of the same name closes" 0 "$rc"
check "the close names where the earlier file went" "$SL_DIR/closed/cleared/mon.yaml" "$out"
check_eq "the closed file is the plain lane's" "null" "$(yq -r '.data' "$SL_DIR/closed/mon.yaml")"
check_eq "the earlier lane keeps its file and its mark" "baa 2026-12-01T10:00:00Z" "$(yq -r '(.data.tags | join(",")) + " " + .created' "$SL_DIR/closed/cleared/mon.yaml" 2>/dev/null)"
check "the plain lane's own stream has no false lock after the close" "hidden-text" "$(sl_show own)"

echo "-- a lane file that is no map is in the view as not readable"
rm -f "${SL_DIR:?}"/closed/mon.yaml "${SL_DIR:?}"/closed/cleared/mon*.yaml
printf 'some words\n' >"$SL_DIR/mon.yaml"
sl engine tick --repo "$SL_REPO" >/dev/null 2>&1
check_eq "the view names it, not migrated" "not migrated" "$(jq -r '.[] | select(.lane == "mon") | .section' "$SL_DIR/view.json" 2>/dev/null)"

stop_loops
rm -rf "${SL_TMP:?}"
