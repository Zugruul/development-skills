#!/usr/bin/env bash
# section-sessionjson.sh -- sourced by run-tests.sh; do not run standalone.
# The JSON mirror of the session files (session.sh): after each write of
# <state>/herdr-graph/sessions/<s>.yaml, session.sh writes <s>.json beside it, with the same data
# (yq -o=json of the YAML), through a temporary file and a rename. A front end with no YAML parser
# (a Herdr app mod) reads the mirror. A write that is refused writes no mirror.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SJ_TMP="$(cd "$(mktemp -d)" && pwd -P)"
sj() { (cd "$SJ_TMP" && env -u HERDR_PANE_ID XDG_STATE_HOME="$SJ_TMP/state" XDG_CONFIG_HOME="$SJ_TMP/config" \
    PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SJ_TMP" HERDR_GRAPH_NO_SIGNAL=1 bash "$PLUGIN/scripts/session.sh" "$@" --session "${SJ_S:-sj-one}"); }
SJD="$SJ_TMP/state/herdr-graph/sessions"
# sj_same S: "same" when sessions/S.json holds the data of sessions/S.yaml
sj_same() {
    local a b
    a="$(yq -o=json '.' "$SJD/$1.yaml" 2>&1 | jq -cS . 2>&1)" b="$(jq -cS . "$SJD/$1.json" 2>&1)"
    [ -n "$a" ] && [ "$a" = "$b" ] && echo same || printf 'yaml %s\njson %s\n' "$a" "$b"
}
printf '{"agents":{},"workspaces":[]}' >"$SJ_TMP/state.json"

echo "== sessionjson: each write of the session file writes its JSON mirror =="
sj set --key orchestrator --value graph >/dev/null 2>&1
check_eq "the mirror is there after the first write" "yes" "$([ -f "$SJD/sj-one.json" ] && echo yes || echo no)"
check_eq "it holds the data of the YAML" "same" "$(sj_same sj-one)"
sj add --list needs --person access --text "answer me" --title "a question" --prompt "yes" --prompt "no" >/dev/null 2>&1
check_eq "after a NEEDS YOU entry" "same" "$(sj_same sj-one)"
check_eq "the mirror has the entry" "answer me" "$(jq -r '.needs[0].text' "$SJD/sj-one.json" 2>&1)"
sj idea add --name "faster ci" --text "cache the bundle" >/dev/null 2>&1
check_eq "after a note" "same" "$(sj_same sj-one)"
sj del --list needs --id 1 >/dev/null 2>&1
check_eq "after a removed entry" "same" "$(sj_same sj-one)"
check_eq "the removed entry is gone from the mirror" "0" "$(jq -r '.needs | length' "$SJD/sj-one.json" 2>&1)"

echo "== sessionjson: each session has its own mirror =="
SJ_S=sj-two sj set --key orchestrator --value other >/dev/null 2>&1
check_eq "the second session's mirror" "same" "$(sj_same sj-two)"
check_eq "the first one is not changed" "graph" "$(jq -r .orchestrator "$SJD/sj-one.json" 2>&1)"

echo "== sessionjson: decide.sh, the other writer of the session file, writes the mirror too =="
sjd() { (cd "$SJ_TMP" && env -u HERDR_PANE_ID XDG_STATE_HOME="$SJ_TMP/state" XDG_CONFIG_HOME="$SJ_TMP/config" \
    PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SJ_TMP" HERDR_GRAPH_NO_SIGNAL=1 bash "$PLUGIN/scripts/decide.sh" "$@" --session sj-two); }
SJ_S=sj-two sj afk on >/dev/null 2>&1
check_eq "after afk on" "same" "$(sj_same sj-two)"
sjd add --tier 1 --class start-node --lane sj-lane --what "start the impl node" --why "the plan was approved" --reversible yes --undo "stop the agent" >/dev/null 2>&1
check_eq "decide.sh add recorded a decision in the YAML" "1" "$(yq -r '.decisions | length' "$SJD/sj-two.yaml" 2>&1)"
check_eq "after decide.sh add" "same" "$(sj_same sj-two)"
sjd seen >/dev/null 2>&1
check_eq "after decide.sh seen" "same" "$(sj_same sj-two)"

echo "== sessionjson: a refused write writes no mirror =="
before="$(cat "$SJD/sj-one.json")"
printf 'needs: [unclosed\n' >"$SJD/sj-one.yaml"
sj set --key orchestrator --value changed >/dev/null 2>&1
check_eq "a session file that does not parse: the mirror is kept" "$before" "$(cat "$SJD/sj-one.json")"

echo "== sessionjson: no temporary file is left =="
check_eq "nothing but the YAML, the mirror and session.sh's own files" "" "$(find "$SJD" -maxdepth 1 -name '*.json.*' 2>&1)"

rm -rf "${SJ_TMP:?}"
