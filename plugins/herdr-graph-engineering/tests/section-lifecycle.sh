#!/usr/bin/env bash
# section-lifecycle.sh -- sourced by run-tests.sh; do not run standalone.
# Lifecycles (references/lifecycle.md): a person's own stages of a task, from its start to production,
# in ${XDG_CONFIG_HOME:-~/.config}/herdr-graph/lifecycles/NAME.yaml, used by one repository or a group.
# Each stage names what moves a lane into it (a lane event, a read-only check, or the user's mark), the
# tracker status it sets on the lane's task, and what happens to the lane (done: its agents go, it
# stays open; closed: the end). Status writes go through the protected write path; the user allows a
# lifecycle's writes once, in a terminal, and that allow holds only while the file's writes are the
# same. Invented names and data only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== lifecycle: a person's stages from start to production =="

LC_TMP="$(cd "$(mktemp -d)" && pwd -P)"
LC_REPO="$LC_TMP/repo" LC_CFG="$LC_TMP/config" LC_BIN="$LC_TMP/bin" LC_STATE="$LC_TMP/state"
mkdir -p "$LC_BIN" "$LC_CFG/herdr-graph/lifecycles" "$LC_CFG/herdr-graph/action-templates" "$LC_STATE" "$LC_TMP/.claude-enterprise"
git init -q -b main "$LC_REPO" && git -C "$LC_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
LC_DIR="$LC_REPO/.git/herdr-graph"
LC_LIFE="$LC_CFG/herdr-graph/lifecycles"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$LC_BIN/$k"; chmod +x "$LC_BIN/$k"; done
# gh stub: logs each call; the PR's files come from a fixture file
cat >"$LC_BIN/gh" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >>"$LC_TMP/gh.log"
case "\$*" in *"--json files"*) cat "$LC_TMP/pr-files.json" ;; esac
exit 0
EOF
chmod +x "$LC_BIN/gh"
printf '{"files":[{"path":"app/main.js"}]}' >"$LC_TMP/pr-files.json"
printf '{"agents": {}}' >"$LC_TMP/state.json"
data_rules_none "$LC_CFG"
lcx() { local s="$1"; shift; (cd "$LC_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_PROFILE \
    -u HERDR_GRAPH_VERIFY_FILE -u HERDR_GRAPH_LANE_AGENT -u CLAUDE_CONFIG_DIR \
    HOME="$LC_TMP" XDG_CONFIG_HOME="$LC_CFG" XDG_STATE_HOME="$LC_STATE" PATH="$FIX/stub-herdr:$LC_BIN:$PATH" HERDR_STUB_DIR="$LC_TMP" HERDR_STUB_KINDS="claude, codex" \
    GRAPH_GH="$LC_BIN/gh" NO_COLOR=1 HERDR_ENV=1 HERDR_GRAPH_SESSION=lc-test bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1 </dev/null); }
lst() { lcx lifecycle stage --repo "$LC_REPO" --lane "$1" --json | jq -r "$2"; }

cat >"$LC_LIFE/flow.yaml" <<'EOF'
name: flow
tracker: tasks
stages:
  - id: started
    on: lane-started
    status: Doing
    by: plugin
    problem: Blocked
  - id: review
    on: review-started
    status: Review
    by: plugin
  - id: pr-open
    on: pr-opened
    status: Ready for QA
    by: plugin
    pr-labels:
      always: [build preview]
      ask:
        - label: build everything
          paths: [libs/core/**]
  - id: preview
    on: check
    check: CHECK_SCRIPT
    ask: "Point the preview at this pull request, then answer done."
    status: In QA
    by: plugin
    problem: QA blocked
  - id: qa-ok
    on: validated
    status: Ready to merge
    by: me
  - id: merged
    on: pr-merged
    manual: true
    status: Staged
    by: plugin
    lane: done
  - id: shipped
    on: deployed
    manual: true
    status: Shipped
    by: me
  - id: live-ok
    on: validated
    status: Finished
    by: me
    lane: closed
deploy-window: 21:00 UTC
settings:
  auto-merge: off
  close-on-merge: off
  auto-close: off
EOF
printf '#!/bin/sh\n[ -f "%s/preview-ready" ] || { echo "preview not ready"; exit 1; }\necho "preview ready"\n' "$LC_TMP" >"$LC_TMP/check.sh"
chmod +x "$LC_TMP/check.sh"
sed -i.bak "s|CHECK_SCRIPT|$LC_TMP/check.sh|" "$LC_LIFE/flow.yaml" && rm -f "$LC_LIFE/flow.yaml.bak"

echo "-- list, show, check"
out="$(lcx lifecycle list)"
check "list: names the lifecycle" "flow" "$out"
check "list: its stage count" "8 stages" "$out"
out="$(lcx lifecycle show flow)"
check "show: each stage with its status" "pr-open" "$out"
check "show: who acts" "Ready to merge" "$out"
out="$(lcx lifecycle check flow)"; rc=$?
check "check: a good file" "LIFECYCLE OK flow" "$out"
check_rc "check: exit 0" 0 "$rc"
cp "$LC_LIFE/flow.yaml" "$LC_TMP/bad.yaml"
yq -i '.stages[1].id = "started" | .stages[2].lane = "gone"' "$LC_TMP/bad.yaml"
out="$(lcx lifecycle check "$LC_TMP/bad.yaml")"; rc=$?
check "check: a stage id twice" "BAD LIFECYCLE" "$out"
check "check: names the duplicate" "started" "$out"
check "check: a lane value that is not done or closed" "gone" "$out"
check_rc "check: a bad file exits 2" 2 "$rc"
mkdir -p "$LC_DIR/ingest/tasks/team"
printf '{"discovered":[{"name":"doing"},{"name":"review"},{"name":"ready for qa"},{"name":"in qa"},{"name":"ready to merge"},{"name":"staged"},{"name":"shipped"},{"name":"blocked"},{"name":"qa blocked"}]}' >"$LC_DIR/ingest/tasks/team/board.json"
out="$(lcx lifecycle check flow --repo "$LC_REPO")"; rc=$?
check "check --repo: a status the tracker's board does not have" "UNKNOWN STATUS Finished" "$out"
check_absent "check --repo: names match without case" "UNKNOWN STATUS Doing" "$out"
check_rc "check --repo: an unknown status exits 1" 1 "$rc"
jq '.discovered += [{"name":"finished"}]' "$LC_DIR/ingest/tasks/team/board.json" >"$LC_TMP/b.json" && mv "$LC_TMP/b.json" "$LC_DIR/ingest/tasks/team/board.json"
out="$(lcx lifecycle check flow --repo "$LC_REPO")"
check "check --repo: every status on the board" "LIFECYCLE OK flow" "$out"

echo "-- new, export, import"
out="$(lcx lifecycle new mine)"
check "new: writes a starting file" "LIFECYCLE NEW mine" "$out"
check "new: the starting file checks" "LIFECYCLE OK mine" "$(lcx lifecycle check mine)"
out="$(lcx lifecycle new mine)"; rc=$?
check "new: never over an existing one" "EXISTS" "$out"
check_rc "new: exit 6" 6 "$rc"
lcx lifecycle export flow --out "$LC_TMP/shared.yaml" >/dev/null
check_eq "export: no repositories in the shared file" "null" "$(yq -r '.repos' "$LC_TMP/shared.yaml")"
out="$(lcx lifecycle import "$LC_TMP/shared.yaml" --name team-flow)"
check "import: under a new name" "LIFECYCLE IMPORTED team-flow" "$out"
check_eq "import: the name inside follows" "team-flow" "$(yq -r '.name' "$LC_LIFE/team-flow.yaml")"
out="$(lcx lifecycle import "$LC_TMP/shared.yaml" --name team-flow)"; rc=$?
check_rc "import: never over an existing one without --force" 6 "$rc"

echo "-- use: one lifecycle per repository, its settings set"
out="$(lcx lifecycle use flow --repo "$LC_REPO")"
check "use: bound" "USING flow $LC_REPO" "$out"
check "use: sets the repository's settings" "close-on-merge off" "$out"
check_eq "for: the repository's lifecycle" "flow" "$(lcx lifecycle for --repo "$LC_REPO")"
check "use: the setting is off for the repository" "off" "$(lcx session setting close-on-merge status --repo "$LC_REPO")"
lcx lifecycle use team-flow --repo "$LC_REPO" >/dev/null
check_eq "use: another lifecycle takes the repository over" "team-flow" "$(lcx lifecycle for --repo "$LC_REPO")"
check_eq "use: the first no longer lists it" "0" "$(yq -r '(.repos // []) | length' "$LC_LIFE/flow.yaml")"
lcx lifecycle use flow --repo "$LC_REPO" >/dev/null
out="$(lcx lifecycle for --repo "$LC_TMP")"; rc=$?
check_rc "for: a repository with none exits 1" 1 "$rc"

echo "-- writes: what a lifecycle may write"
out="$(lcx lifecycle writes flow)"
check_eq "writes: one status write per status, in order" "Doing,Blocked,Review,Ready for QA,In QA,QA blocked,Ready to merge,Staged,Shipped,Finished" "$(jq -r '[.[] | select(.kind == "status") | .value] | join(",")' <<<"$out")"

echo "-- step: a lane moves through the stages"
# the item the lane works on is there first; a tick that lane new starts may take the first step
mkdir -p "$LC_DIR/ingest/tasks/team/consumed"
printf '{"lane":"fix-export","id":"t1","title":"x"}' >"$LC_DIR/ingest/tasks/team/consumed/t1.json"
lcx lane new --repo "$LC_REPO" --lane fix-export --pattern solo --idea "fix the export" --gate true --owner graph >/dev/null
yq -i '.state = "working"' "$LC_DIR/fix-export.yaml"
lcx lifecycle step --repo "$LC_REPO" --lane fix-export >/dev/null
check_eq "step: lane started" "started" "$(lst fix-export '.history[0].stage')"
check_eq "step: the task's status, written directly under rules none" "t1 Doing direct" "$(lst fix-export '.writes[0] | "\(.item) \(.value) \(.result)"')"
check_eq "step: the stage is kept" "started" "$(lst fix-export .stage)"
out="$(lcx lifecycle step --repo "$LC_REPO" --lane fix-export)"
check_absent "step: no stage twice" "STAGE fix-export started" "$out"
yq -i '.state = "reviewing"' "$LC_DIR/fix-export.yaml"
out="$(lcx lifecycle step --repo "$LC_REPO" --lane fix-export)"
check "step: review started" "STAGE fix-export review" "$out"
printf '{"files":[{"path":"libs/core/util.js"}]}' >"$LC_TMP/pr-files.json"
yq -i '.facts.pr = {"url": "https://example.test/o/r/pull/7", "number": 7, "state": "OPEN"}' "$LC_DIR/fix-export.yaml"
out="$(lcx lifecycle step --repo "$LC_REPO" --lane fix-export)"
check "step: pr opened" "STAGE fix-export pr-open" "$out"
check "step: the always label is added" "pr edit https://example.test/o/r/pull/7 --add-label build preview" "$(cat "$LC_TMP/gh.log")"
check "step: a label for matching paths is asked" "build everything" "$(yq -r '[.questions[] | select(.kind == "lifecycle")][0].text' "$LC_DIR/fix-export.yaml")"
check_absent "step: the asked label is not added before the answer" "--add-label build everything" "$(cat "$LC_TMP/gh.log")"
out="$(lcx lifecycle step --repo "$LC_REPO" --lane fix-export)"
check "step: the check stage asks first" "WAIT fix-export preview" "$out"
check_eq "step: one ask per stage" "2" "$(yq -r '[.questions[] | select(.kind == "lifecycle")] | length' "$LC_DIR/fix-export.yaml")"
for id in $(yq -r '.questions[] | select(.kind == "lifecycle") | .id' "$LC_DIR/fix-export.yaml"); do lcx lane answer --repo "$LC_REPO" --lane fix-export --id "$id" --text "yes, done" >/dev/null; done
out="$(lcx lifecycle step --repo "$LC_REPO" --lane fix-export)"
check "step: a yes adds the asked label" "--add-label build everything" "$(cat "$LC_TMP/gh.log")"
check "step: the check runs after the answer, and waits" "preview not ready" "$out"
check_eq "step: still at pr-open" "pr-open" "$(lst fix-export .stage)"
touch "$LC_TMP/preview-ready"
out="$(lcx lifecycle step --repo "$LC_REPO" --lane fix-export)"
check "step: the check passes" "STAGE fix-export preview" "$out"
check_eq "stage: the next waits for the user" "validated me" "$(lst fix-export '"\(.next.on) \(.next.by)"')"

echo "-- mark: the user's step"
out="$(lcx lifecycle mark --repo "$LC_REPO" --lane fix-export --event deployed)"; rc=$?
check "mark: an event the next stage does not wait for" "NOT EXPECTED" "$out"
check_rc "mark: exit 6" 6 "$rc"
out="$(lcx lifecycle mark --repo "$LC_REPO" --lane fix-export --event problem)"
check "mark: a problem writes the stage's problem status" "WRITE fix-export t1 QA blocked direct" "$out"
check_eq "mark: the problem is kept" "preview" "$(lst fix-export .problem.stage)"
out="$(lcx lifecycle mark --repo "$LC_REPO" --lane fix-export --event validated)"
check "mark: validated moves on" "STAGE fix-export qa-ok" "$out"
check_eq "mark: the problem is over" "null" "$(lst fix-export .problem)"
yq -i '.state = "merged" | .facts.pr.state = "MERGED"' "$LC_DIR/fix-export.yaml"
out="$(lcx lifecycle step --repo "$LC_REPO" --lane fix-export)"
check "step: merged" "STAGE fix-export merged" "$out"
check_eq "stage: the lane goes done here" "done" "$(lst fix-export .lane)"
check "stage: the deploy window shows" "21:00 UTC" "$(lcx lifecycle stage --repo "$LC_REPO" --lane fix-export)"
lcx lifecycle mark --repo "$LC_REPO" --lane fix-export --event deployed >/dev/null
out="$(lcx lifecycle mark --repo "$LC_REPO" --lane fix-export --event validated)"
check "mark: the last stage" "STAGE fix-export live-ok" "$out"
check_eq "stage: the lane closes" "closed" "$(lst fix-export .lane)"
check_eq "stage: nothing next" "null" "$(lst fix-export .next)"
check_eq "history: every stage, in order" "started,review,pr-open,preview,qa-ok,merged,shipped,live-ok" "$(lst fix-export '[.history[].stage] | join(",")')"

echo "-- the engine: a done lane under a lifecycle waits for its last stage"
lcx lane new --repo "$LC_REPO" --lane ship-it --pattern solo --idea "ship it" --gate true --owner graph >/dev/null
yq -i '.state = "done"' "$LC_DIR/ship-it.yaml"
mkdir -p "$LC_DIR/lifecycle"
printf '{"name":"flow","stage":"merged","history":[{"stage":"merged","at":"2026-12-18T10:00:00Z","by":"plugin"}]}' >"$LC_DIR/lifecycle/ship-it.json"
out="$(lcx engine tick --repo "$LC_REPO" --lane ship-it --no-gh --wait)"
check "engine: says what the lane waits for" "lifecycle flow: merged" "$out"
check_eq "engine: no close question" "0" "$(yq -r '[(.questions // [])[] | select(.kind == "close")] | length' "$LC_DIR/ship-it.yaml")"
check_eq "engine: the lane stays done" "done" "$(yq -r '.state' "$LC_DIR/ship-it.yaml")"
lcx engine tick --repo "$LC_REPO" --lane ship-it --no-gh --wait >/dev/null  # the view of this tick holds what the last one saved
check_eq "view: the lane's lifecycle stage and next step" "merged deployed me" "$(jq -r '.[] | select(.lane == "ship-it") | .lifecycle | "\(.stage) \(.next.on) \(.next.by)"' "$LC_DIR/view.json")"

echo "-- writeback: an ingest lane's tasks get their statuses from the repository's lifecycle, or none"
yq -i '.tracker = "tasks"' "$LC_LIFE/flow.yaml"
lcx ingest new --repo "$LC_REPO" --source tasks --instance board --command "sh -c true" --gate true --lane ing-board >/dev/null
check "writeback: the default is the lifecycle" "writes: lifecycle flow" "$(lcx ingest status --repo "$LC_REPO" --lane ing-board)"
check_eq "writeback: in the status file" "lifecycle flow" "$(jq -r '.writes | "\(.mode) \(.lifecycle)"' "$LC_DIR/ingest/tasks/board/status.json")"
yq -i '.settings.writeback = "off"' "$LC_DIR/ingest/tasks/board/lane.yaml"
check "writeback: an old lane's off (never a choice: it was not built) reads as lifecycle" "writes: lifecycle flow" "$(lcx ingest status --repo "$LC_REPO" --lane ing-board)"
mkdir -p "$LC_DIR/ingest/tasks/board/consumed"
printf '{"lane":"fix-export","id":"t9"}' >"$LC_DIR/ingest/tasks/board/consumed/t9.json"
check "writeback lifecycle: its fed task is one the lane works on" "t9" "$(lcx lifecycle items --repo "$LC_REPO" --lane fix-export)"
lcx ingest set --repo "$LC_REPO" --lane ing-board --key writeback --value none >/dev/null
check "writeback none: read only" "writes: none (writeback none)" "$(lcx ingest status --repo "$LC_REPO" --lane ing-board)"
check_absent "writeback none: the lifecycle never writes its tasks" "t9" "$(lcx lifecycle items --repo "$LC_REPO" --lane fix-export)"
lcx lifecycle unuse --repo "$LC_REPO" >/dev/null
lcx ingest set --repo "$LC_REPO" --lane ing-board --key writeback --value lifecycle >/dev/null
check "writeback with no lifecycle: read only, and how to set one" "writes: none (no lifecycle uses this repository: lifecycle.sh use NAME --repo" "$(lcx ingest status --repo "$LC_REPO" --lane ing-board)"
