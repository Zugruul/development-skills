#!/usr/bin/env bash
# section-queued.sh -- sourced by run-tests.sh; do not run standalone.
# Queued work is part of the graph: a queued lane is a lane file in state QUEUED with its brief and
# a start condition (lane.sh new --queued --after COND). The engine starts it when the condition
# holds: it makes the lane's worktree, moves the lane to its first state and starts the first node
# with the prepared brief. The view and resume.sh show it; session.sh migrates the
# old queued entries of a session file into queued lanes.
# test_queued_new, test_queued_waits, test_queued_starts_after_merge, test_queued_user_slot,
# test_queued_view_panel, test_queued_migrate.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

Q_TMP="$(mktemp -d)"
Q_REPO="$Q_TMP/repo"
git init -q -b main "$Q_REPO" && git -C "$Q_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
Q_DIR="$Q_REPO/.git/herdr-graph"
Q_BIN="$Q_TMP/bin" && mkdir -p "$Q_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$Q_BIN/$k"; chmod +x "$Q_BIN/$k"; done
qs() { local s="$1"; shift; (cd "$Q_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$Q_TMP/config" PATH="$FIX/stub-herdr:$Q_BIN:$PATH" HERDR_STUB_DIR="$Q_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
ql() { yq -r "$2" "$Q_DIR/$1.yaml"; }
qst() { printf '%s' "$1" >"$Q_TMP/state.json"; : >"$Q_TMP/calls.log"; }
qst '{}'
printf 'Prepared brief for the queued lane: add the export button.\n' >"$Q_TMP/brief.md"
# a lane whose checkout the engine owns, the one the queued lanes wait for
qs lane new --repo "$Q_REPO" --lane a1 --pattern solo --idea "first" --gate true --branch feat/a1 >/dev/null
(cd "$Q_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$Q_REPO" --lane a1 --kind worktree --id x --workspace w-a1 --path "$Q_REPO" >/dev/null)
qbranch() { git -C "$Q_REPO" branch "$1" main; }

echo "== queued: test_queued_new =="
qbranch feat/q1
out="$(qs lane new --repo "$Q_REPO" --lane q1 --pattern solo --idea "export button" --gate true --branch feat/q1 \
    --queued --after merged:a1 --brief "$Q_TMP/brief.md" --path "$Q_TMP/wt-q1" 2>&1)"; rc=$?
check_rc "lane.sh new --queued makes a lane" 0 "$rc"
check "its state is queued" "queued" "$(ql q1 .state)"
check "it holds its start condition" "merged:a1" "$(ql q1 .queue.after)"
check "and its prepared brief" "$Q_TMP/brief.md" "$(ql q1 .queue.brief)"
check "every node waits" "waiting" "$(ql q1 '[.nodes[].status] | unique | join(",")')"
out="$(qs lane new --repo "$Q_REPO" --lane q2 --pattern solo --idea x --gate true --branch feat/q2 --queued --after soon 2>&1)"; rc=$?
check_rc "an unknown start condition is refused" 2 "$rc"
check "with the conditions it knows" "--after must be" "$out"
out="$(qs lane new --repo "$Q_REPO" --lane q2 --pattern solo --idea x --gate true --queued --after now 2>&1)"; rc=$?
check_rc "a queued lane needs its branch" 2 "$rc"
out="$(qs lane new --repo "$Q_REPO" --lane q2 --pattern solo --idea x --gate true --branch feat/q2 --after now 2>&1)"; rc=$?
check_rc "--after without --queued is refused" 2 "$rc"
out="$(qs lane new --repo "$Q_REPO" --lane q2 --pattern solo --idea x --gate true --branch feat/q2 --queued --after now --brief "$Q_TMP/none.md" 2>&1)"; rc=$?
check_rc "a brief file that does not exist is refused" 2 "$rc"
check_absent "nothing was written for a refused lane" "q2" "$(ls "$Q_DIR")"

echo "== queued: test_queued_waits =="
qst '{}'
out="$(qs engine tick --repo "$Q_REPO" 2>&1)"
check "the tick says what the queued lane waits for" "WAIT q1 queued: starts after lane a1 merges" "$out"
check_absent "no worktree is made before the condition holds" "worktree create" "$(cat "$Q_TMP/calls.log")"
check "it stays queued" "queued" "$(ql q1 .state)"
check "why says it too" "starts after lane a1 merges" "$(qs engine why --repo "$Q_REPO" --lane q1 2>&1)"
out="$(qs lane transition --repo "$Q_REPO" --lane q1 --to working --reason test 2>&1)"; rc=$?
check_rc "only the engine moves a queued lane" 6 "$rc"

echo "== queued: test_queued_starts_after_merge =="
# lane a1 merged, as the engine records it, just after a tick that waited (a fresh tick skip entry of q1)
qs engine tick --repo "$Q_REPO" >/dev/null 2>&1
yq -i '.state = "merged" | .facts.pr = {"number": 7, "url": "https://github.com/o/r/pull/7", "state": "MERGED"}' "$Q_DIR/a1.yaml"
qst '{}'
out="$(qs engine tick --repo "$Q_REPO" 2>&1)"
check "the tick starts the queued lane" "DID q1 queued lane started: lane a1 merged" "$out"
check "its worktree is made on its branch and path" "worktree create --cwd $Q_REPO --branch feat/q1 --path $Q_TMP/wt-q1 --label q1 --no-focus" "$(cat "$Q_TMP/calls.log")"
check "the worktree is owned by the lane" "worktree owned $Q_TMP/wt-q1" "$(ql q1 '.owned[] | select(.kind == "worktree") | "\(.kind) \(.status) \(.path)"')"
check "the lane records its workspace" "w-new1" "$(ql q1 .workspace)"
check "the lane left queued" "working" "$(ql q1 .state)"
check "the history says why" "queued -> working: start condition holds: lane a1 merged" "$(ql q1 '.history | join("\n")')"
check "its first node runs in the new workspace" "running claude-q1-impl" "$(ql q1 '.nodes.impl | "\(.status) \(.agent)"')"
check "the tab is in the lane's workspace" "tab create --workspace w-new1 --cwd $Q_TMP/wt-q1" "$(cat "$Q_TMP/calls.log")"
brief="$(jq -r '.agents["claude-q1-impl"].last_prompt' "$Q_TMP/state.json")"
check "the agent gets the prepared brief" "Prepared brief for the queued lane: add the export button." "$brief"
: >"$Q_TMP/calls.log"
qs engine tick --repo "$Q_REPO" >/dev/null 2>&1
check_absent "a second tick makes no second worktree" "worktree create" "$(cat "$Q_TMP/calls.log")"

echo "== queued: a start condition changed while the tick starts the lane =="
# the tick read qr (after merged:a1, which holds); the user's lane.sh set --key after lands before
# the lane moves (here: during the worktree create): the lane must not start on the old condition
qbranch feat/qr
qs lane new --repo "$Q_REPO" --lane qr --pattern solo --idea x --gate true --branch feat/qr --queued --after merged:a8 --path "$Q_TMP/wt-qr" >/dev/null 2>&1
# the condition that holds, written without a tick: the next tick is the one that reads it
(cd "$Q_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" set --repo "$Q_REPO" --lane qr --key after --value merged:a1 >/dev/null 2>&1)
mkdir -p "$Q_TMP/racebin"
cat >"$Q_TMP/racebin/herdr" <<RACE
#!/usr/bin/env bash
if [ "\$1 \$2" = "worktree create" ] && [ ! -e "$Q_TMP/raced" ]; then
    : >"$Q_TMP/raced"
    (cd "$Q_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" set --repo "$Q_REPO" --lane qr --key after --value merged:a9 >/dev/null 2>&1)
fi
exec "$FIX/stub-herdr/herdr" "\$@"
RACE
chmod +x "$Q_TMP/racebin/herdr"
qst '{}'
out="$(cd "$Q_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$Q_TMP/config" PATH="$Q_TMP/racebin:$FIX/stub-herdr:$Q_BIN:$PATH" HERDR_STUB_DIR="$Q_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/engine.sh" tick --repo "$Q_REPO" 2>&1)"
check "the new condition was written during the start" "merged:a9" "$(ql qr .queue.after)"
check "the lane is not started on the old condition" "queued" "$(ql qr .state)"
check_absent "no start line" "DID qr queued lane started" "$out"
check_absent "the history has no start on the old condition" "start condition holds" "$(ql qr '.history | join("\n")')"
check "the tick says the condition changed" "WAIT qr queued: the start condition changed to merged:a9 while it started" "$out"
check_absent "no agent starts in the lane" "agent start claude-qr" "$(cat "$Q_TMP/calls.log")"
out="$(qs engine tick --repo "$Q_REPO" 2>&1)"
check "the next tick waits on the new condition" "WAIT qr queued: starts after lane a9 merges" "$out"
check "it stays queued" "queued" "$(ql qr .state)"
qs lane set --repo "$Q_REPO" --lane qr --key after --value now >/dev/null 2>&1
check "a later start uses the worktree made then" "working" "$(ql qr .state)"

echo "== queued: a failed worktree create =="
qbranch feat/q3
qst '{"worktree_create": "fail"}'
qs lane new --repo "$Q_REPO" --lane q3 --pattern solo --idea x --gate true --branch feat/q3 --queued --after now --path "$Q_TMP/wt-q3" >/dev/null 2>&1
out="$(qs engine tick --repo "$Q_REPO" 2>&1)"
check "a failed create is a DO line for the chat" "DO q3 start-queued; why: herdr worktree create" "$out"
check "the lane stays queued" "queued" "$(ql q3 .state)"
check "the error is kept" "refused" "$(ql q3 '.queue.error // ""')"
: >"$Q_TMP/calls.log"
qs engine tick --repo "$Q_REPO" >/dev/null 2>&1
check_absent "the tick does not try again while the error is kept" "worktree create" "$(cat "$Q_TMP/calls.log")"
qst '{}'
qs lane set --repo "$Q_REPO" --lane q3 --key after --value now >/dev/null 2>&1
check "a new start condition clears the error, and the lane starts" "working" "$(ql q3 .state)"

echo "== queued: test_queued_user_slot =="
qbranch feat/q4
qs lane new --repo "$Q_REPO" --lane q4 --pattern solo --idea x --gate true --branch feat/q4 --queued --after user --path "$Q_TMP/wt-q4" >/dev/null 2>&1
qst '{}'
out="$(qs engine tick --repo "$Q_REPO" 2>&1)"
check "a user lane waits for the user" "WAIT q4 queued: starts when the user says so" "$out"
check "it stays queued" "queued" "$(ql q4 .state)"
qs lane set --repo "$Q_REPO" --lane q4 --key after --value now >/dev/null 2>&1
check "the user's start: after now, the lane starts" "working" "$(ql q4 .state)"
qbranch feat/q5
qst "$(jq -cn '{agents: {x: {name: "busy", pane_id: "w9:p1", agent: "claude", agent_status: "working", cwd: "/elsewhere"}}}')"
HERDR_GRAPH_CAP=1 qs lane new --repo "$Q_REPO" --lane q5 --pattern solo --idea x --gate true --branch feat/q5 --queued --after slot --path "$Q_TMP/wt-q5" >/dev/null 2>&1
out="$(HERDR_GRAPH_CAP=1 qs engine tick --repo "$Q_REPO" 2>&1)"
check "a slot lane waits while the agent cap is reached" "WAIT q5 queued: starts when an agent slot is free (cap 1, 1 running)" "$out"
check "it stays queued" "queued" "$(ql q5 .state)"
qst '{}'
out="$(HERDR_GRAPH_CAP=1 qs engine tick --repo "$Q_REPO" 2>&1)"
check_absent "the tick does not print the last tick's wait again (no skip of a slot lane)" "WAIT q5 queued" "$out"
check "a free slot starts it" "working" "$(ql q5 .state)"
qbranch feat/q6
qs lane new --repo "$Q_REPO" --lane q6 --pattern solo --idea x --gate true --branch feat/q6 --queued --after done:a1 --path "$Q_TMP/wt-q6" >/dev/null 2>&1
qs engine pause --repo "$Q_REPO" --lane q6 --text "not yet" >/dev/null 2>&1
lane_done "$Q_DIR/a1.yaml"
qst '{}'
qs engine tick --repo "$Q_REPO" >/dev/null 2>&1
check "a paused queued lane is never started" "queued" "$(ql q6 .state)"
qs engine resume --repo "$Q_REPO" --lane q6 >/dev/null 2>&1
qs engine tick --repo "$Q_REPO" >/dev/null 2>&1
check "resumed, its condition holds (lane a1 done): it starts" "working" "$(ql q6 .state)"

echo "== queued: test_queued_view_panel =="
qs lane new --repo "$Q_REPO" --lane q7 --pattern solo --idea "later thing" --gate true --branch feat/q7 --queued --after merged:q1 --brief "$Q_TMP/brief.md" >/dev/null 2>&1
qs engine tick --repo "$Q_REPO" >/dev/null 2>&1
v="$(jq -c '.[] | select(.lane == "q7")' "$Q_DIR/view.json")"
check "the view shows the queued lane in section queued" '"section":"queued"' "$v"
check "with its start condition" '"after":"merged:q1"' "$v"
check "as words" '"text":"starts after lane q1 merges"' "$v"
check "and its brief" "\"brief\":\"$Q_TMP/brief.md\"" "$v"
out="$(qs resume --session graph 2>&1)"
check "resume.sh lists the queued lane with its condition" "q7: starts after lane q1 merges" "$out"

echo "== queued: test_queued_migrate =="
qs session add --list queued --lane m1 --repo "$Q_REPO" --ref "$Q_TMP/brief.md" --text "migrated idea" >/dev/null 2>&1; rc=$?
check_rc "session.sh add --list queued is refused: a queued lane is a lane" 2 "$rc"
check "and says what to run" "lane.sh new --queued" "$(qs session add --list queued --lane m1 --text x 2>&1)"
# an old session file, written before queued lanes were lanes
sf="$(qs session path)"
mkdir -p "$(dirname "$sf")"
qbranch feat/m1
cat >"$sf" <<YAML
session: graph
next_id: 4
queued:
  - {id: 1, lane: m1, repo: "$Q_REPO", ref: "$Q_TMP/brief.md", text: "migrated idea", at: "2026-11-30T10:00:00Z"}
  - {id: 2, text: "an idea with no lane", at: "2026-11-30T10:00:00Z"}
  - {id: 3, lane: m3, repo: "$Q_TMP/not-a-repo", text: "a lane in no repository", at: "2026-11-30T10:00:00Z"}
YAML
out="$(qs resume --session graph 2>&1)"
check "resume.sh names the entries still to migrate" "session.sh migrate-queued" "$out"
out="$(qs session migrate-queued --pattern solo --gate true 2>&1)"; rc=$?
check_rc "migrate-queued exits 1 while an entry could not move" 1 "$rc"
check "the entry with a lane and a repository becomes a queued lane" "MIGRATED #1 m1" "$out"
check "its state is queued" "queued" "$(ql m1 .state)"
check "with its idea, its brief and the user condition (none starts by itself)" "migrated idea|$Q_TMP/brief.md|user" "$(ql m1 '[.idea, .queue.brief, .queue.after] | join("|")')"
check "on the branch feat/<lane>" "feat/m1" "$(ql m1 .branch)"
check "an entry without a lane stays, with why" "NOT MIGRATED #2: no lane name" "$out"
check "an entry in no repository stays, with why" "NOT MIGRATED #3 m3:" "$out"
check "the migrated entry left the session file" "ids:2,3." "$(yq -r '"ids:" + ([.queued[].id] | join(",")) + "."' "$sf")"
out="$(qs session migrate-queued --pattern solo --gate true 2>&1)"
check "a second run moves nothing new" "MIGRATED 0" "$out"

echo "== queued: test_queued_fresh_base =="
# merge.sh merges on GitHub and never moves the local main: a new lane must start at origin/main,
# not at the stale local main of the primary checkout
git init -q --bare -b main "$Q_TMP/origin.git"
git -C "$Q_REPO" remote add origin "$Q_TMP/origin.git"
git -C "$Q_REPO" push -q origin main
git clone -q -b main "$Q_TMP/origin.git" "$Q_TMP/other"
git -C "$Q_TMP/other" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "merged on the remote"
git -C "$Q_TMP/other" push -q origin main
stale="$(git -C "$Q_REPO" rev-parse main)" fresh="$(git -C "$Q_TMP/other" rev-parse main)"
check "the local main is behind origin/main" "behind" "$([ "$stale" != "$fresh" ] && echo behind)"
qst '{}'
qs lane new --repo "$Q_REPO" --lane f1 --pattern solo --idea x --gate true --branch feat/f1 --queued --after now --base main --path "$Q_TMP/wt-f1" >/dev/null 2>&1
qs engine tick --repo "$Q_REPO" >/dev/null 2>&1
check "a new lane branch is made from the fetched origin/main" "worktree create --cwd $Q_REPO --branch feat/f1 --base origin/main --path $Q_TMP/wt-f1" "$(cat "$Q_TMP/calls.log")"
check "the lane records origin/main's commit as its base, not the stale local main" "$fresh" "$(ql f1 '.base_commit // ""')"
check "the local main is not touched" "$stale" "$(git -C "$Q_REPO" rev-parse main)"
qst '{}'
qs lane new --repo "$Q_REPO" --lane f2 --pattern solo --idea x --gate true --branch feat/f2 --queued --after now --path "$Q_TMP/wt-f2" >/dev/null 2>&1
qs engine tick --repo "$Q_REPO" >/dev/null 2>&1
check "without --base, the primary checkout's branch on the remote" "worktree create --cwd $Q_REPO --branch feat/f2 --base origin/main --path $Q_TMP/wt-f2" "$(cat "$Q_TMP/calls.log")"
qbranch feat/f3
qst '{}'
qs lane new --repo "$Q_REPO" --lane f3 --pattern solo --idea x --gate true --branch feat/f3 --queued --after now --base main --path "$Q_TMP/wt-f3" >/dev/null 2>&1
qs engine tick --repo "$Q_REPO" >/dev/null 2>&1
check "a branch that exists already keeps its own commits" "worktree create --cwd $Q_REPO --branch feat/f3 --base main --path $Q_TMP/wt-f3" "$(cat "$Q_TMP/calls.log")"

rm -rf "$Q_TMP"
unset -f qs ql qst qbranch
