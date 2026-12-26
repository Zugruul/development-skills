#!/usr/bin/env bash
# section-streamlocktable.sh -- sourced by run-tests.sh; do not run standalone.
# The lock of protected streams: monitor.sh streams locks by the same table of cases as the panel
# (fixtures/stream-lock.json; the panel's side is panel/test/stream-lock.test.tsx). Invented data only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== the lock of protected streams: the table of cases =="

SL_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SL_REPO="$SL_TMP/repo" SL_CASES="$FIX/stream-lock.json"
mkdir -p "$SL_TMP/config" "$SL_TMP/state"
git init -q -b main "$SL_REPO" && git -C "$SL_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
SL_DIR="$SL_REPO/.git/herdr-graph" SL_S="$SL_REPO/.git/herdr-graph/streams/lanes/mon/s"
sl() { local s="$1"; shift; (cd "$SL_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK \
    HOME="$SL_TMP" XDG_CONFIG_HOME="$SL_TMP/config" XDG_STATE_HOME="$SL_TMP/state" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SL_TMP" \
    GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
sl_show() { sl monitor streams --repo "$SL_REPO" --monitor mon --show "$1"; }
sl lane new --repo "$SL_REPO" --lane mon --pattern monitor --idea "watch the slo" --owner graph --input targets="cmd: echo ok" --input until="closed" >/dev/null
cp "$SL_DIR/mon.yaml" "$SL_TMP/plain.yaml"
sl_case() { # the lane files and the stream of case $1, a JSON text
    local at created tags broken f n=1
    rm -rf "${SL_DIR:?}/closed" "${SL_DIR:?}/mon.yaml" "${SL_DIR:?}/streams/lanes/mon"
    mkdir -p "$SL_DIR/closed/cleared" "$SL_S/st"
    while IFS=$'\t' read -r at created broken tags; do
        [ -n "$at" ] || continue
        case "$at" in open) f="$SL_DIR/mon.yaml" ;; closed) f="$SL_DIR/closed/mon.yaml" ;;
            *) f="$SL_DIR/closed/cleared/mon.yaml"; [ "$n" -eq 1 ] || f="$SL_DIR/closed/cleared/mon.$n.yaml"; n=$((n + 1)) ;; esac
        # a text of the fixture as it is: true is the first broken one
        if [ "$broken" != false ]; then
            jq -j --arg k "$broken" 'if $k == "true" then [.broken_files[]][0] else (.broken_files + .whole_files)[$k] end' "$SL_CASES" >"$f"
            continue
        fi
        C="$created" T="$tags" yq '.created = strenv(C) | .data = (strenv(T) | from_json) | del(.data | select(. == null))' "$SL_TMP/plain.yaml" >"$f"
    done < <(jq -r '.lanes[] | [.at, (.created // "-"), (.broken // false), (if .tags then {tags, from: ["test"]} else null end | tojson)] | join("\t")' <<<"$1")
    jq -c '{kind: "log", v: 1, title: "hidden-title"} + (if .stream then {created: .stream} else {} end)' <<<"$1" >"$SL_S/st/meta.json"
    printf '{"t":"log","ts":1796400000000,"level":"info","msg":"hidden-text"}\n' >"$SL_S/st/active.jsonl"
    [ "$(jq -r '.class == null' <<<"$1")" = true ] || jq -r '.class | if type == "string" then . else tojson end' <<<"$1" >"$SL_S/st/class.json"
}
while IFS= read -r c; do
    n="$(jq -r .name <<<"$c")"
    sl_case "$c"
    out="$(sl_show st)"; rc=$?
    if [ "$(jq -r .locked <<<"$c")" = true ]; then
        check_rc "case, $n: refused" 6 "$rc"
        check "case, $n: the words" "$(jq -r --argjson c "$c" 'if $c.tags then .words.tags else .words.no_tags end' "$SL_CASES")" "$out"
        check_absent "case, $n: no text" "hidden" "$out$(sl monitor streams --repo "$SL_REPO" --monitor mon --json)"
    else
        check_rc "case, $n: shown" 0 "$rc"
        check "case, $n: its text" "hidden-text" "$out"
    fi
done < <(jq -c '(.cases[] | select(.panel_only | not)),
    (.whole_files as $w | (.broken_files + $w | keys_unsorted[]) as $k
        | {name: "an older stream after a cleared file, \($k)", stream: "2026-12-02T15:00:00Z", class: null, locked: ($w | has($k) | not), tags: false,
           lanes: [{at: "cleared", broken: $k}, {at: "closed", created: "2026-12-04T10:00:00Z", tags: null}]})' "$SL_CASES")

stop_loops
rm -rf "${SL_TMP:?}"
