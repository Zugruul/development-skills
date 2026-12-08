#!/usr/bin/env bash
# section-monitorrow.sh -- sourced by run-tests.sh; do not run standalone.
# The monitor row facts of view.json (src/view.sh MONITOR_ROW_JQ): the program compiles and gives
# findings_open and last_check with every jq on PATH. jq 1.7 rejects `key: {...} + (...)` in an
# object, where jq 1.8 takes it: a program only one of them takes leaves every MONITORING row at 0 and "-".
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== monitorrow: the monitor row facts with every jq on PATH =="

# shellcheck disable=SC1091  # sourced at run time from the plugin folder
MR_PROG="$(. "$PLUGIN/scripts/src/common.sh" && . "$PLUGIN/scripts/src/view.sh" && printf '%s' "${MONITOR_ROW_JQ:-}")"
check_rc "MONITOR_ROW_JQ is defined" 0 "$([ -n "$MR_PROG" ]; echo $?)"
MR_IN='{"r":"/r/app","l":"mon","out":"","run":"1796670381-24222","steps":[],"targets":"t1","until":"time 2026-12-14T19:01:01Z","stopped":false,"fo":3,"sn":0,"now":1796670400,"src":"/p/preset.yaml","pf":""}'
MR_SEEN=""
while IFS= read -r MR_JQ; do
    [ -n "$MR_JQ" ] || continue
    MR_REAL="$(cd "$(dirname "$MR_JQ")" && pwd -P)/$(basename "$MR_JQ")"
    case $'\n'"$MR_SEEN"$'\n' in *$'\n'"$MR_REAL"$'\n'*) continue ;; esac
    MR_SEEN="$MR_SEEN"$'\n'"$MR_REAL"
    MR_V="$("$MR_JQ" --version 2>/dev/null)"
    MR_OUT="$("$MR_JQ" -c --argjson mt 0 --arg src /p/preset.yaml --arg srcw "" "$MR_PROG" <<<"$MR_IN" 2>&1)"
    check "$MR_V: the row facts compile and carry the open findings" '"findings_open":3' "$MR_OUT"
    check "$MR_V: the last check is the run's start" '"last_check":"2026-12-07T19:06:21Z"' "$MR_OUT"
    check "$MR_V: the source is added" '"source":"/p/preset.yaml"' "$MR_OUT"
    check_absent "$MR_V: no source_win without one" "source_win" "$MR_OUT"
done < <(type -ap jq)
