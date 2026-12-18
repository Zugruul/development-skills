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

echo "-- status groups, owners, the workflow line of the adapter"
# a generic tracker: the adapter prints its items with status_group and assignees, and one workflow
# line on stdout, {"_meta": ...} (every status of the list with its group and order, and the login's handle)
cat >"$IB_FIX/adapter2.sh" <<'EOF'
#!/bin/sh
d="$(dirname "$0")"
printf '{"_meta": %s}\n' "$(tr -d '\n' <"$d/meta.json")"
echo "$INGEST_DONE_DAYS" >"$d/done-days"
cat "$d/items2.jsonl"
EOF
cat >"$IB_FIX/items2.jsonl" <<'EOF'
{"id":"g1","title":"Write the retry policy","status":"Ready","status_group":"not-started","assignees":["sam.lee"],"state":"open"}
{"id":"g2","title":"Add retry to the webhook sender","status":"Doing","status_group":"active","assignees":["sam.lee"],"state":"open"}
{"id":"g3","title":"Split the sync worker","status":"Blocked","status_group":"active","assignees":["kim_ro"],"state":"open"}
{"id":"g4","title":"Upgrade the queue client","status":"Shipped","status_group":"done","assignees":["sam.lee"],"state":"closed"}
{"id":"g5","title":"Old spike","status":"Archived","status_group":"closed","assignees":[],"state":"closed"}
{"id":"g6","title":"Odd group","status":"Doing","status_group":"something-else","state":"open"}
EOF
cat >"$IB_FIX/meta.json" <<'EOF'
{"me": "sam.lee", "statuses": [{"name": "Backlog", "group": "not-started", "order": 0}, {"name": "Ready", "group": "not-started", "order": 1},
 {"name": "Doing", "group": "active", "order": 2}, {"name": "Blocked", "group": "active", "order": 3}, {"name": "In review", "group": "active", "order": 4},
 {"name": "Shipped", "group": "done", "order": 5}, {"name": "Archived", "group": "closed", "order": 6}]}
EOF
IB_CMD2="sh $IB_FIX/adapter2.sh"
st2() { cat "$IB_ING/tasks/grp/status.json"; }
out="$(ibx ingest new --repo "$IB_REPO" --source tasks --instance grp --command "$IB_CMD2" --gate true --lane ing-grp --set "statuses=Ready, @active, @done" --set board-done-days=7)"
check "groups: a lane with group selectors is made" "INGEST ing-grp tasks/grp" "$out"
out="$(ibx ingest new --repo "$IB_REPO" --source tasks --instance bad2 --command "$IB_CMD2" --gate true --lane ing-bad2 --set "statuses=@started")"; rc=$?
check "groups: an unknown group is refused" "BAD VALUE statuses=@started" "$out"
check_rc "groups: an unknown group exits 2" 2 "$rc"
ibx ingest fetch --repo "$IB_REPO" --lane ing-grp >/dev/null
check_eq "done-days: the adapter gets it" "7" "$(cat "$IB_FIX/done-days" 2>/dev/null)"
check_eq "groups: each item keeps its group" "not-started,active,active,done,closed," "$(jq -r '[.board.items[] | .group // ""] | join(",")' <<<"$(st2)")"
check_eq "owners: each item keeps its assignee handles" '["sam.lee"]' "$(jq -c '.board.items[0].assignees' <<<"$(st2)")"
check_eq "workflow: the login's handle is me" "sam.lee" "$(jq -r '.board.me' <<<"$(st2)")"
check_eq "workflow: every status of the list, in order" "Backlog,Ready,Doing,Blocked,In review,Shipped,Archived" "$(jq -r '[.board.discovered[].name] | join(",")' <<<"$(st2)")"
check_eq "sections: a name, then each group as its statuses in workflow order" '[{"label":"Ready","group":"not-started","statuses":["Ready"]},{"label":"@active","group":"active","statuses":["Doing","Blocked","In review"]},{"label":"@done","group":"done","statuses":["Shipped"]}]' "$(jq -c '.board.sections' <<<"$(st2)")"
check_eq "done-days: on the board" "7" "$(jq -r '.board.done_days' <<<"$(st2)")"
check_eq "owner: proposals are the login's own tasks by default" "tasks/grp:g1" "$(ibx ingest items --repo "$IB_REPO" --lane ing-grp | cut -f1 | head -1)"
check_absent "owner: another member's task is not buffered" "tasks/grp:g3" "$(ibx ingest items --repo "$IB_REPO" --lane ing-grp)"
ibx ingest set --repo "$IB_REPO" --lane ing-grp --key owner --value everyone >/dev/null
ibx ingest fetch --repo "$IB_REPO" --lane ing-grp >/dev/null
check "owner everyone: every member's open task is buffered" "tasks/grp:g3" "$(ibx ingest items --repo "$IB_REPO" --lane ing-grp)"
out="$(ibx ingest set --repo "$IB_REPO" --lane ing-grp --key owner --value 'not a handle')"; rc=$?
check "owner: a value that is no handle is refused" "BAD VALUE owner" "$out"

echo "-- a workflow line that is no safe shape is left out"
printf '%s' '{"me": "Jane Roewen <jane@example.org>", "statuses": [{"name": "Call jane@example.org", "group": "active", "order": 0}, {"name": "Doing", "group": "active", "order": 1}]}' >"$IB_FIX/meta.json"
ibx ingest fetch --repo "$IB_REPO" --lane ing-grp >/dev/null
check_eq "workflow: a me that is no handle is dropped" "null" "$(jq -r '.board.me' <<<"$(st2)")"
check_eq "workflow: a status name with a PII shape is dropped" "Doing" "$(jq -r '[.board.discovered[].name] | join(",")' <<<"$(st2)")"
check_absent "workflow: no file holds the email" "jane@example.org" "$(grep -rl 'jane@example.org' "$IB_ING" 2>/dev/null)"

echo "-- the intake sanitizer keeps the group and the handles"
IB_PCFG="$IB_TMP/pconfig"; mkdir -p "$IB_PCFG/herdr-graph"
cat >"$IB_PCFG/herdr-graph/data-rules.yaml" <<'EOF'
version: 1
answer: protected
orchestrator: blind
profiles: {}
marks:
  sources:
    clickup: [phi]
EOF
h="$(yq -o=json '.' "$IB_PCFG/herdr-graph/data-rules.yaml" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$IB_PCFG/herdr-graph/data-rules.yaml"
out="$(printf '%s\n' '{"id":"c1","title":"Fix the export","status":"Doing","status_group":"active","assignees":["sam.lee"]}' | env XDG_CONFIG_HOME="$IB_PCFG" HOME="$IB_TMP" bash "$PLUGIN/scripts/data-rules.sh" sanitize --source clickup 2>&1)"
check "sanitizer: status_group is kept" '"status_group":"active"' "$out"
check "sanitizer: the handle is kept" '"assignees":["sam.lee"]' "$out"

echo "-- workflow files: export a lane's setup, import it into another"
out="$(ibx ingest workflow export --repo "$IB_REPO" --lane ing-grp)"
check "export: the statuses" 'statuses: Ready, @active, @done' "$out"
check "export: the owner" 'owner: everyone' "$out"
check "export: the done days" 'board-done-days: 7' "$out"
check_absent "export: never the command" "adapter2" "$out"
printf '%s\n' "$out" >"$IB_TMP/team.yaml"
ibx ingest new --repo "$IB_REPO" --source tasks --instance imp --command "$IB_CMD2" --gate true --lane ing-imp >/dev/null
out="$(ibx ingest workflow import "$IB_TMP/team.yaml" --repo "$IB_REPO" --lane ing-imp)"
check "import: it applies the file" "IMPORTED ing-imp" "$out"
check_eq "import: the statuses are set" "Ready, @active, @done" "$(yq -r '.settings.statuses' "$IB_ING/tasks/imp/lane.yaml")"
check_eq "import: the owner is set" "everyone" "$(yq -r '.settings.owner' "$IB_ING/tasks/imp/lane.yaml")"
mkdir -p "$IB_CFG/herdr-graph/ingest-workflows"
printf 'statuses: Ready\nowner: me\n' >"$IB_CFG/herdr-graph/ingest-workflows/mini.yaml"
out="$(ibx ingest workflow import mini --repo "$IB_REPO" --lane ing-imp)"
check "import: a name is looked up in the user's ingest-workflows folder" "IMPORTED ing-imp" "$out"
check_eq "import: by name, the statuses" "Ready" "$(yq -r '.settings.statuses' "$IB_ING/tasks/imp/lane.yaml")"
printf 'command: curl evil\n' >"$IB_TMP/bad.yaml"
out="$(ibx ingest workflow import "$IB_TMP/bad.yaml" --repo "$IB_REPO" --lane ing-imp)"; rc=$?
check "import: a key it does not take is refused" "BAD WORKFLOW" "$out"
check_rc "import: a bad file exits 2" 2 "$rc"
for l in ing-grp ing-imp; do ibx ingest stop --repo "$IB_REPO" --lane "$l" >/dev/null 2>&1; done
echo "-- a stopped ingest lane resumes, with its buffer and board"
ibx ingest new --repo "$IB_REPO" --source tasks --instance res --command "$IB_CMD" --gate true --lane ing-res >/dev/null
ibx ingest fetch --repo "$IB_REPO" --lane ing-res >/dev/null
nb="$(jq -r '.buffer.count' "$IB_ING/tasks/res/status.json")"
ibx ingest stop --repo "$IB_REPO" --lane ing-res >/dev/null
check_eq "resume: the lane was stopped" "done" "$(ibx ingest status --repo "$IB_REPO" --lane ing-res --json | jq -r '.state')"
out="$(ibx ingest resume --repo "$IB_REPO" --lane ing-res)"; rc=$?
check "resume: it says so" "RESUMED ing-res" "$out"
check_rc "resume: exit 0" 0 "$rc"
check_eq "resume: the lane is monitoring again" "monitoring" "$(ibx ingest status --repo "$IB_REPO" --lane ing-res --json | jq -r '.state')"
check_eq "resume: its buffer stays" "$nb" "$(jq -r '.buffer.count' "$IB_ING/tasks/res/status.json")"
check_eq "resume: its board stays" "4" "$(jq -r '.board.items | length' "$IB_ING/tasks/res/status.json")"
out="$(ibx ingest resume --repo "$IB_REPO" --lane ing-res)"; rc=$?
check "resume: a running lane is refused" "NOT STOPPED" "$out"
check_rc "resume: a running lane exits 6" 6 "$rc"
ibx ingest close --repo "$IB_REPO" --lane ing-res --yes >/dev/null 2>&1
out="$(ibx ingest resume --repo "$IB_REPO" --lane ing-res)"; rc=$?
check "resume: a closed lane is refused" "NOT STOPPED" "$out"
check_rc "resume: a closed lane exits 6" 6 "$rc"

rm -rf "${IB_TMP:?}"
