#!/usr/bin/env bash
# section-finishowner.sh -- sourced by run-tests.sh; do not run standalone.
# Who finishes a merged or done lane (src/afk.sh finish_owner, the view's finish field): "engine <why>"
# when the engine moves it on by itself (close-on-merge, auto-done, auto-close, after-merge work), else
# "user <why>". A lane the settings give to the engine but where the engine stopped (agent entries not
# confirmed, review findings not forwarded, a close that stopped, waiting past the grace time) is the
# user's. The panel's next move card hides only the engine's lanes.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

FO_TMP="$(cd "$(mktemp -d)" && pwd -P)"
mkdir -p "$FO_TMP/state/herdr-graph/sessions"
FO_NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
FO_OLD="$(date -u -d "@$(($(date +%s) - 7200))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$(($(date +%s) - 7200))" +%Y-%m-%dT%H:%M:%SZ)"
# fo SETTINGS-JSON LANE-JSON [ENV...]: finish_owner for lane "a" of repository /r in session s
fo() {
    printf '%s\n' "$1" >"$FO_TMP/state/herdr-graph/sessions/s.yaml"
    # shellcheck disable=SC2016  # the inner script expands its own arguments
    env -u HERDR_GRAPH_CLOSE_ON_MERGE XDG_STATE_HOME="$FO_TMP/state" XDG_CONFIG_HOME="$FO_TMP/config" "${@:3}" bash -c '
        HERE="$1/scripts"; . "$HERE/src/common.sh"; . "$HERE/src/state.sh"; . "$HERE/src/afk.sh"; . "$HERE/src/done.sh"
        finish_owner s /r a "$2" ${FO_MODE:-}' _ "$PLUGIN" "$2" 2>&1
}
# a lane of state $1 with its own merged pull request, made now; $2 adds to it
fl() { local add='{}'; [ -n "${2:-}" ] && add=$2; jq -cn --arg s "$1" --arg now "$FO_NOW" --argjson x "$add" '{lane: "a", state: $s, pattern: "pair", paused: null, state_since: $now,
    pr: "https://github.com/o/r/pull/7", facts: {pr: {number: 7, url: "https://github.com/o/r/pull/7", state: "MERGED"}},
    graph: {impl: {agent: "implementer"}}, nodes: {impl: {status: "done"}}, done: ["pr-merged"], owned: [], notes: [], questions: []} + $x'; }
OFF=(HERDR_GRAPH_CLOSE_ON_MERGE=off)

echo "== finishowner: merged lanes =="
check_eq "merged, close-on-merge on by default: the engine" "engine close-on-merge (default)" "$(fo '{}' "$(fl merged)")"
check_eq "close-on-merge off, auto-done off: the user" "user auto-done off" "$(fo '{}' "$(fl merged)" "${OFF[@]}")"
check_eq "auto-done on for the lane: the engine" "engine auto-done (lane)" "$(fo '{"autodone":{"lanes":{"/r|a":"on"}}}' "$(fl merged)" "${OFF[@]}")"
check_eq "auto-done on, an agent entry unconfirmed: the user (dispose refuses)" "user auto-done (lane), but agent entries not confirmed" \
    "$(fo '{"autodone":{"lanes":{"/r|a":"on"}}}' "$(fl merged '{"owned":[{"n":1,"kind":"agent","status":"unconfirmed","name":"claude-a"}]}')" "${OFF[@]}")"
check_eq "work planned after the merge: the engine runs it" "engine after-merge work" \
    "$(fo '{}' "$(fl merged '{"graph":{"impl":{"agent":"implementer"},"assert":{"agent":"implementer","after_merge":true}},"nodes":{"impl":{"status":"done"}}}')")"
check_eq "a paused merged lane: the user" "user paused" "$(fo '{}' "$(fl merged '{"paused":{"by":"user"}}')")"
check_eq "auto-done on, waiting past the grace time: the user" "user auto-done (lane), but waits since 2h: the engine did not finish it" \
    "$(fo '{"autodone":{"lanes":{"/r|a":"on"}}}' "$(fl merged "{\"state_since\":\"$FO_OLD\"}")" "${OFF[@]}")"
check_eq "the grace time can be set" "engine auto-done (lane)" \
    "$(fo '{"autodone":{"lanes":{"/r|a":"on"}}}' "$(fl merged "{\"state_since\":\"$FO_OLD\"}")" "${OFF[@]}" HERDR_GRAPH_FINISH_GRACE=99999)"

FO_ENTRY='{"done_extra":[{"text":"part two","met":false,"after_merge":true}]}'
check_eq "an open after-merge entry: the engine holds it, whatever auto-done says" "engine after-merge entry open" "$(fo '{"autodone":{"lanes":{"/r|a":"on"}}}' "$(fl merged "$FO_ENTRY")" "${OFF[@]}")"
check_eq "a met one holds nothing" "engine close-on-merge (default)" "$(fo '{}' "$(fl merged '{"done_extra":[{"text":"part two","met":true,"after_merge":true}]}')")"
check_eq "paused first: the user" "user paused" "$(fo '{}' "$(fl merged "$(jq -c '. + {paused: {by: "user"}}' <<<"$FO_ENTRY")")")"

echo "== finishowner: done lanes =="
check_eq "auto-close on, an open after-merge entry: never the engine" "user auto-close (session), but after-merge entry open" "$(fo '{"autoclose":{"session":"on"}}' "$(fl "done" "$FO_ENTRY")" "${OFF[@]}" FO_MODE=settings)"
check_eq "done on the user's word: the entry holds nothing" "engine auto-close (session)" "$(fo '{"autoclose":{"session":"on"}}' "$(fl "done" "$(jq -c '. + {user_done: "yes"}' <<<"$FO_ENTRY")")" "${OFF[@]}")"
check_eq "done and settled, close-on-merge on: the engine" "engine close-on-merge (default)" "$(fo '{}' "$(fl "done")")"
check_eq "close-on-merge off, auto-close off: the user" "user auto-close off" "$(fo '{}' "$(fl "done")" "${OFF[@]}")"
check_eq "auto-close on for the session: the engine" "engine auto-close (session)" "$(fo '{"autoclose":{"session":"on"}}' "$(fl "done")" "${OFF[@]}")"
check_eq "a done review lane whose findings were not forwarded: the user" "user auto-close (session), but findings not forwarded" \
    "$(fo '{"autoclose":{"session":"on"}}' "$(fl "done" '{"pattern":"review"}')" "${OFF[@]}")"
check_eq "forwarded: the engine" "engine auto-close (session)" "$(fo '{"autoclose":{"session":"on"}}' "$(fl "done" '{"pattern":"review","forwarded":"declined"}')" "${OFF[@]}")"
check_eq "a close that stopped: the user" "user auto-close (session), but close stopped" \
    "$(fo '{"autoclose":{"session":"on"}}' "$(fl "done" '{"notes":[{"text":"the close you said yes to (question 3) stopped: dirty worktree"}]}')" "${OFF[@]}")"
check_eq "an open close question: the user" "user auto-close (session), but close stopped" \
    "$(fo '{"autoclose":{"session":"on"}}' "$(fl "done" '{"questions":[{"id":3,"kind":"close","answer":null}]}')" "${OFF[@]}")"
check_eq "its own pull request is open: the user, also with auto-close on" "user its pull request is open" \
    "$(fo '{"autoclose":{"session":"on"}}' "$(fl "done" '{"facts":{"pr":{"number":7,"url":"https://github.com/o/r/pull/7","state":"OPEN"}}}')" "${OFF[@]}")"
check_eq "a report lane without a pull request never closes by itself" "user report lane" \
    "$(fo '{"autoclose":{"session":"on"}}' "$(fl "done" '{"done":["report"],"pr":"","facts":{}}')" "${OFF[@]}")"
check_eq "a monitor lane neither" "user monitor lane" "$(fo '{"autoclose":{"session":"on"}}' "$(fl "done" '{"pattern":"monitor"}')" "${OFF[@]}")"
check_eq "a working lane: no answer" "" "$(fo '{}' "$(fl working)")"
check_eq "a lane JSON the read fails on (a note that is a string): unreadable, never paused" "user lane file unreadable" "$(fo '{}' '{"state":"merged","paused":null,"notes":["plain string"]}')"
check_eq "a lane JSON the read fails on (done as a string): unreadable, never paused" "user lane file unreadable" "$(fo '{}' '{"state":"merged","paused":null,"done":"merged"}' FO_MODE=settings)"
check_eq "settings only (the engine): a paused lane is the user's" "user paused" "$(fo '{"autodone":{"lanes":{"/r|a":"on"}}}' "$(fl merged '{"paused":{"by":"user"}}')" "${OFF[@]}" FO_MODE=settings)"
check_eq "settings only: no stop check (dispose.sh names the unconfirmed entry)" "engine auto-done (lane)" \
    "$(fo '{"autodone":{"lanes":{"/r|a":"on"}}}' "$(fl merged '{"owned":[{"n":1,"kind":"agent","status":"unconfirmed","name":"claude-a"}]}')" "${OFF[@]}" FO_MODE=settings)"
check_eq "settings only: no grace time" "engine auto-close (session)" \
    "$(fo '{"autoclose":{"session":"on"}}' "$(fl "done" "{\"state_since\":\"$FO_OLD\"}")" "${OFF[@]}" FO_MODE=settings)"

echo "== finishowner: the view's finish field =="
check "the contract names the field" '"finish"' "$(cat "$PLUGIN/references/view.schema.json")"
check_eq "a finish value matches the contract" "" \
    "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def finish -f "$PLUGIN/tests/view-schema.jq" <<<'{"by":"engine","why":"close-on-merge (default)"}' 2>&1)"
check "view.sh puts it on each merged or done lane" "finish: (\$fmap[" "$(cat "$PLUGIN/scripts/src/view.sh")"
check "the contract says the grace time" "FINISH_GRACE" "$(cat "$PLUGIN"/references/view-contract/*.md)"
rm -rf "${FO_TMP:?}"
