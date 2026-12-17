#!/usr/bin/env bash
# section-ingestboard.sh -- sourced by run-tests.sh; do not run standalone.
# An ingest lane's board: every task its fetch returns (not only the buffer), each with its upstream
# status (the adapter's status field), and the lanes that work on it: the lane it fed, and any lane
# linked to it by hand (ingest.sh link / unlink). The setting statuses names the statuses the panel
# shows, in order. status.json carries the board; the view copies it to the lane's ingest facts.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== ingest: the board of tasks by status, linked to lanes =="

IB_TMP="$(cd "$(mktemp -d)" && pwd -P)"
IB_REPO="$IB_TMP/repo" IB_FIX="$IB_TMP/fix" IB_BIN="$IB_TMP/bin" IB_CFG="$IB_TMP/config" IB_STATE="$IB_TMP/state"
mkdir -p "$IB_FIX" "$IB_BIN" "$IB_CFG" "$IB_STATE"
git init -q -b main "$IB_REPO" && git -C "$IB_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
IB_ING="$IB_REPO/.git/herdr-graph/ingest"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$IB_BIN/$k"; chmod +x "$IB_BIN/$k"; done
printf '{"agents": {}}' >"$IB_TMP/state.json"
data_rules_none "$IB_CFG"
printf '#!/bin/sh\ncat "%s/items.jsonl"\n' "$IB_FIX" >"$IB_FIX/adapter.sh"
IB_CMD="sh $IB_FIX/adapter.sh"
ibx() { local s="$1"; shift; (cd "$IB_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE \
    HOME="$IB_TMP" XDG_CONFIG_HOME="$IB_CFG" XDG_STATE_HOME="$IB_STATE" PATH="$FIX/stub-herdr:$IB_BIN:$PATH" HERDR_STUB_DIR="$IB_TMP" HERDR_STUB_KINDS="claude, codex" \
    GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_ENV=1 HERDR_GRAPH_INGEST_MIN_REFILL=0 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
cat >"$IB_FIX/items.jsonl" <<'EOF'
{"id":"t1","title":"Add retry to the webhook sender","url":"https://tasks.example/t1","status":"TODO","priority":2,"state":"open"}
{"id":"t2","title":"Rename the billing export column","url":"https://tasks.example/t2","status":"TODO","state":"open"}
{"id":"t3","title":"Export fails on the reports page","url":"https://tasks.example/t3","status":"IN PROGRESS","state":"open"}
{"id":"t4","title":"Upgrade the queue client","url":"https://tasks.example/t4","status":"DONE","state":"closed"}
EOF
st() { cat "$IB_ING/tasks/team/status.json"; }

echo "-- the setting statuses"
out="$(ibx ingest new --repo "$IB_REPO" --source tasks --instance team --command "$IB_CMD" --gate true --lane ing-team --set buffer-size=1 --set "statuses=TODO, IN PROGRESS, DONE")"
check "statuses: the lane is made with the setting" "INGEST ing-team tasks/team" "$out"
check_eq "statuses: kept as written" "TODO, IN PROGRESS, DONE" "$(yq -r '.settings.statuses' "$IB_ING/tasks/team/lane.yaml")"
out="$(ibx ingest new --repo "$IB_REPO" --source tasks --instance bad --command "$IB_CMD" --gate true --lane ing-bad --set "statuses=TODO,,DONE")"; rc=$?
check "statuses: an empty name is refused" "BAD VALUE statuses" "$out"
check_rc "statuses: a bad list exits 2" 2 "$rc"

echo "-- the board holds every task of the fetch, with its status"
ibx ingest fetch --repo "$IB_REPO" --lane ing-team >/dev/null
check_eq "board: the buffer still holds buffer-size items" "1" "$(jq -r '.buffer.count' <<<"$(st)")"
check_eq "board: every task the fetch returned, closed ones too" "t1,t2,t3,t4" "$(jq -r '[.board.items[].id | sub("^tasks/team:"; "")] | join(",")' <<<"$(st)")"
check_eq "board: each with its upstream status" "TODO,TODO,IN PROGRESS,DONE" "$(jq -r '[.board.items[].status] | join(",")' <<<"$(st)")"
check_eq "board: each with its title and link" "Export fails on the reports page https://tasks.example/t3" "$(jq -r '.board.items[2] | "\(.title) \(.url)"' <<<"$(st)")"
check_eq "board: the statuses to show, in order" '["TODO","IN PROGRESS","DONE"]' "$(jq -c '.board.statuses' <<<"$(st)")"
check_eq "board: no lane works on a task yet" "[]" "$(jq -c '[.board.items[].lanes[]]' <<<"$(st)")"
check_absent "board: no body text on the board" '"body"' "$(jq -c '.board' <<<"$(st)")"

echo "-- the lanes that work on a task"
ibx lane new --repo "$IB_REPO" --lane fix-export --pattern investigate --idea "fix the export" --owner graph >/dev/null
ibx lane new --repo "$IB_REPO" --lane export-tests --pattern investigate --idea "test the export" --owner graph >/dev/null
out="$(ibx ingest link --repo "$IB_REPO" --lane ing-team --item tasks/team:t3 --to fix-export)"
check "link: a lane is linked to a task" "LINKED tasks/team:t3 fix-export" "$out"
ibx ingest link --repo "$IB_REPO" --lane ing-team --item tasks/team:t3 --to export-tests >/dev/null
check_eq "link: a task holds every lane linked to it" '["export-tests","fix-export"]' "$(jq -c '.board.items[] | select(.id == "tasks/team:t3") | .lanes' <<<"$(st)")"
out="$(ibx ingest link --repo "$IB_REPO" --lane ing-team --item tasks/team:t9 --to fix-export)"; rc=$?
check "link: an unknown task is refused" "NO ITEM tasks/team:t9" "$out"
check_rc "link: an unknown task exits 6" 6 "$rc"
out="$(ibx ingest link --repo "$IB_REPO" --lane ing-team --item tasks/team:t3 --to no-such-lane)"; rc=$?
check "link: an unknown lane is refused" "NO LANE no-such-lane" "$out"
check_rc "link: an unknown lane exits 6" 6 "$rc"
out="$(ibx ingest unlink --repo "$IB_REPO" --lane ing-team --item tasks/team:t3 --to export-tests)"
check "unlink: a link goes" "UNLINKED tasks/team:t3 export-tests" "$out"
check_eq "unlink: the other link stays" '["fix-export"]' "$(jq -c '.board.items[] | select(.id == "tasks/team:t3") | .lanes' <<<"$(st)")"
ibx ingest fetch --repo "$IB_REPO" --lane ing-team >/dev/null
check_eq "link: it stays after a fetch" '["fix-export"]' "$(jq -c '.board.items[] | select(.id == "tasks/team:t3") | .lanes' <<<"$(st)")"

echo "-- the lane a task fed is linked by itself"
out="$(ibx ingest start --repo "$IB_REPO" --lane ing-team)"
fed="$(printf '%s' "$out" | sed -n 's/^STARTED ing-team \([^ ]*\) for.*/\1/p')"
check "fed: the buffered task starts a lane" "STARTED ing-team" "$out"
check_eq "fed: that lane is on its task" "[\"$fed\"]" "$(jq -c --arg l "$fed" '[.board.items[] | select(.lanes | index($l)) | .lanes[]]' <<<"$(st)")"

echo "-- a status that changes upstream moves the task"
sed -i.bak -e 's/"id":"t1","title":"Add retry to the webhook sender","url":"https:\/\/tasks.example\/t1","status":"TODO"/"id":"t1","title":"Add retry to the webhook sender","url":"https:\/\/tasks.example\/t1","status":"IN PROGRESS"/' "$IB_FIX/items.jsonl"
ibx ingest fetch --repo "$IB_REPO" --lane ing-team >/dev/null
check_eq "move: the new status shows on the board" "IN PROGRESS" "$(jq -r '.board.items[] | select(.id == "tasks/team:t1") | .status' <<<"$(st)")"

ibx ingest stop --repo "$IB_REPO" --lane ing-team >/dev/null 2>&1
rm -rf "${IB_TMP:?}"
