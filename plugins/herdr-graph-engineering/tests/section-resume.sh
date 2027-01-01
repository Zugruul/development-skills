#!/usr/bin/env bash
# section-resume.sh -- sourced by run-tests.sh; do not run standalone.
# Surviving a compaction: the session file (session.sh), lane notes and extra done criteria
# (lane.sh note / done-extra), the one-block picture (resume.sh) and the Claude Code hooks.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

R_TMP="$(mktemp -d)"
RSC="$PLUGIN/scripts"
R_REPO="$R_TMP/repo" R_REPO2="$R_TMP/other"
for r in "$R_REPO" "$R_REPO2"; do
    git init -q -b main "$r" && git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
done
R_STATE="$R_TMP/state-home"
R_SCRATCH="$R_TMP/scratch"
mkdir -p "$R_SCRATCH"
# r SCRIPT ARGS...: run a plugin script with the stub herdr, a private state home, pane w1:p1
r() { local s="$1"; shift; (cd "$R_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$R_TMP" HERDR_ENV=1 HERDR_PANE_ID="${R_PANE:-w1:p1}" \
    XDG_STATE_HOME="$R_STATE" XDG_CONFIG_HOME="$R_TMP/config" bash "$RSC/$s.sh" "$@"); }
rst() { printf '%s' "$1" >"$R_TMP/state.json"; }
rlf() { yq -r "$1" "$(git -C "$2" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/$3.yaml"; }
SESS="$R_STATE/herdr-graph/sessions/graph.yaml"
rst '{}'

echo "== resume: the session file =="
out="$(r session show 2>&1)"; rc=$?
check_rc "show without a session file says so" 6 "$rc"
check "the missing file is named" "NO SESSION graph" "$out"
out="$(r session set --key pane --value w1:p1 2>&1)"; rc=$?
check_rc "set writes the session file" 0 "$rc"
check "the session file lives in the user's state folder" "$SESS" "$(r session path)"
r session set --key scratch --value "$R_SCRATCH" >/dev/null
r session set --key orchestrator --value graph >/dev/null
check "set records the pane" "w1:p1" "$(yq -r .pane "$SESS")"
check "set records the scratch folder" "$R_SCRATCH" "$(yq -r .scratch "$SESS")"
out="$(r session set --key nonsense --value x 2>&1)"; rc=$?
check_rc "set refuses an unknown key" 2 "$rc"
out="$(r session add --list standing --text "new worktrees approved, except a new repository or an unseen gate" 2>&1)"; rc=$?
check_rc "add appends a standing answer" 0 "$rc"
check "add prints the item's id" "ADDED standing 1" "$out"
r session add --list standing --text "opencode folder access: Allow always" >/dev/null
check "both standing answers are kept" "2" "$(yq -r '.standing | length' "$SESS")"
out="$(r session add --list queued --lane panel-shortcut --text "add the panel shortcut" 2>&1)"; rc=$?
check_rc "a queued lane is not a session entry" 2 "$rc"
check "it is queued as a lane" "lane.sh new --queued" "$out"
mkdir -p "$R_SCRATCH" && printf 'brief\n' >"$R_SCRATCH/panel-shortcut-brief.md"
r lane new --repo "$R_REPO" --lane panel-shortcut --pattern solo --idea "add the panel shortcut" --gate true --branch feat/panel-shortcut --queued --after user --brief "$R_SCRATCH/panel-shortcut-brief.md" >/dev/null
check "a queued lane keeps its brief path" "$R_SCRATCH/panel-shortcut-brief.md" "$(yq -r '.queue.brief' "$R_REPO/.git/herdr-graph/panel-shortcut.yaml")"
r session add --list renames --text "lane kinds renamed to ask-agent-kind" >/dev/null
r session add --list notes --text "the user decides merges; keep the 3-agent limit" >/dev/null
r session add --list files --ref "$R_SCRATCH/rev-1-posting.md" --text "posting file for PR 41" >/dev/null
out="$(r session add --list standing --text "use token ghp_abcdefghijklmnopqrstuvwxyz0123456789" 2>&1)"; rc=$?
check_rc "a secret is refused" 2 "$rc"
check "the refusal says why" "SECRET" "$out"
check_absent "the secret never reaches the file" "ghp_" "$(cat "$SESS")"
out="$(r session add --list bogus --text x 2>&1)"; rc=$?
check_rc "add refuses an unknown list" 2 "$rc"
r session add --list standing --text "temporary" >/dev/null
id="$(yq -r '.standing[] | select(.text == "temporary") | .id' "$SESS")"
out="$(r session del --list standing --id "$id" 2>&1)"; rc=$?
check_rc "del removes an item by id" 0 "$rc"
check_absent "the item is gone" "temporary" "$(cat "$SESS")"
out="$(r session del --list standing --id 999 2>&1)"; rc=$?
check_rc "del of an unknown id is refused" 6 "$rc"
r session add --list notes --lane gone-lane --text "x" >/dev/null
r session del --list notes --lane gone-lane >/dev/null
check_absent "del --lane removes a lane's items" "gone-lane" "$(cat "$SESS")"
check "find names the session of a pane" "graph" "$(r session find --pane w1:p1)"
# an older session file that still names the pane: panes/<pane>.orch says which session is the active one
R_OLD="$R_STATE/herdr-graph/sessions/graph-0.yaml" # its name sorts before graph.yaml in every locale
printf 'session: graph-0\norchestrator: graph\npane: "w1:p1"\n' >"$R_OLD"
check_eq "find prefers the session bound to the pane over a stale pane field" "graph" "$(r session find --pane w1:p1)"
r session setting ignore-ci on >/dev/null
# rsess FUNCTION ARGS...: a function of src/afk.sh, in the orchestrator's pane
rsess() (
    export XDG_STATE_HOME="$R_STATE" HERDR_PANE_ID=w1:p1
    # shellcheck source=plugins/herdr-graph-engineering/scripts/src/common.sh
    . "$PLUGIN/scripts/src/common.sh" || exit
    # shellcheck source=plugins/herdr-graph-engineering/scripts/src/afk.sh
    . "$PLUGIN/scripts/src/afk.sh" || exit
    "$@"
)
# shellcheck disable=SC2329  # rsess calls it
rcached() { lane_session_cache; lane_session "" "$1"; }
check_eq "the default session of a script (merge.sh) is the bound one too" "graph" "$(rsess default_session)"
check_eq "the session of a lane's owner is the bound one" "graph" "$(rsess lane_session "" graph)"
check_eq "the same from the tick's cache" "graph" "$(rsess rcached graph)"
check_eq "so ignore-ci is read from the active session" "on (session)" "$(rsess setting_state ignore-ci "$(rsess default_session)" "" "")"
r session setting ignore-ci clear >/dev/null
mv "$R_STATE/herdr-graph/panes/w1_p1.orch" "$R_STATE/orch.bak"
check_eq "no binding: the pane field decides, as before" "graph-0" "$(r session find --pane w1:p1)"
echo gone >"$R_STATE/herdr-graph/panes/w1_p1.orch"
check_eq "a binding to a session with no file: the pane field decides" "graph-0" "$(r session find --pane w1:p1)"
mv "$R_STATE/orch.bak" "$R_STATE/herdr-graph/panes/w1_p1.orch"
rm -f "${R_OLD:?}"
unset -f rsess rcached
out="$(r session find --pane w9:p9 2>&1)"; rc=$?
check_rc "find of an unknown pane fails" 1 "$rc"
out="$(r session --session "Not A Slug" show 2>&1)"; rc=$?
check_rc "a session name must be a slug" 2 "$rc"
check "show prints the file" "standing:" "$(r session show)"
check_absent "no temporary file or lock is left behind" "XXXX" "$(ls -a "$R_STATE/herdr-graph/sessions")"
check_absent "the lock is released" ".lock" "$(ls -a "$R_STATE/herdr-graph/sessions")"

echo "== resume: lane notes and extra done criteria =="
r lane new --repo "$R_REPO" --lane task-a --pattern solo --idea "fix the limiter" --gate "npm test" --branch feat/task-a --workspace w2 --owner graph >/dev/null
out="$(r lane note --repo "$R_REPO" --lane task-a --node impl --ref "$R_SCRATCH/task-a-followup.md" --text "follow-up sent: also update the docs" 2>&1)"; rc=$?
check_rc "note records a lane fact" 0 "$rc"
check "the note keeps its text" "also update the docs" "$(rlf '.notes[0].text' "$R_REPO" task-a)"
check "the note keeps its node and reference" "impl $R_SCRATCH/task-a-followup.md" "$(rlf '.notes[0] | .node + " " + .ref' "$R_REPO" task-a)"
check "the note is in the history" "note: follow-up sent" "$(rlf '.history | join("\n")' "$R_REPO" task-a)"
out="$(r lane note --repo "$R_REPO" --lane task-a --text "password=hunter22" 2>&1)"; rc=$?
check_rc "a secret note is refused" 2 "$rc"
out="$(r lane done-extra --repo "$R_REPO" --lane task-a --text "merged to main and this window runs the new plugin version" 2>&1)"; rc=$?
check_rc "done-extra adds a criterion" 0 "$rc"
check "the criterion starts unmet" "false" "$(rlf '.done_extra[0].met' "$R_REPO" task-a)"
out="$(r lane done-extra --repo "$R_REPO" --lane task-a --met 1 2>&1)"; rc=$?
check_rc "done-extra --met marks it" 0 "$rc"
check "the criterion is met" "true" "$(rlf '.done_extra[0].met' "$R_REPO" task-a)"
out="$(r lane done-extra --repo "$R_REPO" --lane task-a --met 7 2>&1)"; rc=$?
check_rc "an unknown criterion is refused" 6 "$rc"
r lane done-extra --repo "$R_REPO" --lane task-a --text "panel restarted" >/dev/null

echo "== resume: the picture after a compaction =="
# task-a: impl running, agent working. task-b: impl running, agent blocked. task-c: agent gone.
# task-d: not started. task-e (other repo): all nodes done, no PR yet. task-f: done with an open PR.
# task-g: done, PR merged, extra criterion unmet. task-h: done, merged, nothing left. task-i: failed gate.
r lane node --repo "$R_REPO" --lane task-a --node impl --status running --agent claude-task-a-impl >/dev/null
for l in task-b task-c task-d task-f task-g task-h task-i; do
    r lane new --repo "$R_REPO" --lane "$l" --pattern solo --idea "idea $l" --gate "npm test" --branch "feat/$l" --owner graph >/dev/null
done
r lane new --repo "$R_REPO2" --lane task-e --pattern solo --idea "idea e" --gate "make check" --branch feat/task-e --owner graph >/dev/null
r lane node --repo "$R_REPO" --lane task-b --node impl --status running --agent codex-task-b-impl >/dev/null
r lane ask --person access --repo "$R_REPO" --lane task-b --node impl --text "Which environment, staging or production?" >/dev/null
r lane node --repo "$R_REPO" --lane task-c --node impl --status running --agent opencode-task-c-impl >/dev/null
for l in task-f task-g task-h task-i; do
    r lane node --repo "$R_REPO" --lane "$l" --node impl --status "done" --result pass --ref abc123 >/dev/null
done
for l in task-f task-g task-h; do
    r lane node --repo "$R_REPO" --lane "$l" --node tests --status "done" --result pass --exit 0 >/dev/null
    lane_done "$R_REPO/.git/herdr-graph/$l.yaml"
done
HERDR_GRAPH_IN_TICK=1 r lane node --repo "$R_REPO" --lane task-i --node tests --status failed --result fail --exit 1 >/dev/null
r lane node --repo "$R_REPO2" --lane task-e --node impl --status "done" --result pass >/dev/null
r lane node --repo "$R_REPO2" --lane task-e --node tests --status "done" --result pass >/dev/null
r lane done-extra --repo "$R_REPO" --lane task-g --text "plugin reinstalled and panel restarted" >/dev/null
r lane new --repo "$R_REPO" --lane old-one --pattern solo --idea old --gate true >/dev/null
lane_close_fixture r "$R_REPO" old-one >/dev/null
D1="$(git -C "$R_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
cat >"$D1/prs.json" <<'EOF'
{"fetched": 1, "lanes": {
 "task-f": [{"number": 12, "url": "https://github.com/o/r/pull/12", "state": "OPEN", "isDraft": true, "reviewDecision": ""}],
 "task-g": [{"number": 13, "headRefName": "feat/task-g", "url": "https://github.com/o/r/pull/13", "state": "MERGED", "isDraft": false, "reviewDecision": ""}],
 "task-h": [{"number": 14, "url": "https://github.com/o/r/pull/14", "state": "MERGED", "isDraft": false, "reviewDecision": ""}]}}
EOF
# standing kind choices in kind.sh's own format, written by kind.sh itself (main's ask-agent-kind)
R_BIN="$R_TMP/bin"; mkdir -p "$R_BIN"; printf '#!/bin/sh\n' >"$R_BIN/codex"; chmod +x "$R_BIN/codex"
for role in reviewer pr-reviewer; do
    PATH="$R_BIN:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$R_TMP" XDG_CONFIG_HOME="$R_TMP/config" \
        bash "$RSC/kind.sh" --role "$role" --session "$R_SCRATCH/graph-kinds" --remember codex >/dev/null
done
printf 'folder trust for lane worktrees of this repository: yes\n' >"$R_SCRATCH/graph-dialogs"
rst "$(jq -cn --arg r2 "$R_REPO2" '{agents: {
    a: {name: "claude-task-a-impl", agent_status: "working", pane_id: "w2:p2"},
    b: {name: "codex-task-b-impl", agent_status: "blocked", pane_id: "w3:p2"},
    g: {name: "graph", agent_status: "working", pane_id: "w1:p1"}},
  workspaces: [{worktree: {repo_root: $r2}}]}')"

out="$(r resume --repo "$R_REPO" 2>&1)"; rc=$?
check_rc "resume runs" 0 "$rc"
check "the header names the session and pane" "RESUME graph (pane w1:p1)" "$out"
check "the scratch folder is named" "scratch: $R_SCRATCH" "$out"
check "it tells the orchestrator the watcher wakes it" "do not poll or start listeners" "$out"
check "lanes from every repository with a Herdr workspace" "task-e" "$out"
check "lanes from the given repository" "task-a" "$out"
check_absent "closed lanes have no block" "lane old-one " "$out"
check "a closed lane is only in the list of the last types" "  old-one solo (no reason recorded)" "$out"
lane_block() { awk -v l="lane $1 " 'index($0, l) == 1 {f=1; print; next} f && /^lane / {exit} f && /^[A-Z]/ {exit} f' <<<"$out"; }
check "a working agent: the watcher wakes it" "next: wait: the watcher wakes you when claude-task-a-impl changes" "$(lane_block task-a)"
check "a node's agent and its live state" "claude-task-a-impl (impl) working" "$(lane_block task-a)"
check "lane notes are shown" "follow-up sent: also update the docs" "$(lane_block task-a)"
check "extra done criteria are shown with their state" "[x] merged to main and this window runs the new plugin version" "$(lane_block task-a)"
check "an unmet extra criterion is open" "[ ] panel restarted" "$(lane_block task-a)"
check "the open question is shown" "Which environment, staging or production?" "$(lane_block task-b)"
check "a blocked lane: ask the user" "next: ask the user" "$(lane_block task-b)"
check "a gone agent is called gone" "opencode-task-c-impl (impl) gone" "$(lane_block task-c)"
check "a gone agent: check its work" "next: opencode-task-c-impl is gone" "$(lane_block task-c)"
check "a lane not started: start its ready node" "next: start impl (agent implementer)" "$(lane_block task-d)"
check "all nodes done without a pull request: open the draft" "next: have the implementer open the draft PR, then check and record it" "$(lane_block task-e)"
# resume.sh runs a tick first: the engine has retried the failed gate itself (#834)
check "a failed gate: the tick of resume retried it" "nodes: impl waiting retry 1" "$(lane_block task-i)"
check "the auto toggles are in the picture" "AUTOCLOSE session off" "$out"
for t in automerge:AUTOMERGE autodone:AUTODONE autoclose:AUTOCLOSE; do
    check "session.sh ${t%:*} status names the toggle" "${t#*:} " "$(r session "${t%:*}" status 2>&1)"
    check "session.sh ${t%:*} off names the toggle" "${t#*:} off for this session" "$(r session "${t%:*}" off 2>&1)"
done
check "running agents are counted, with no limit" "2 agents running" "$out"
check "queued lanes with their brief" "panel-shortcut" "$(sed -n '/^QUEUED/,/^[A-Z]/p' <<<"$out")"
check "the queued brief path" "$R_SCRATCH/panel-shortcut-brief.md" "$out"
check "standing answers" "opencode folder access: Allow always" "$(sed -n '/^STANDING ANSWERS/,/^[A-Z]/p' <<<"$out")"
check "standing kind choices from the scratch folder" "reviewer codex" "$(sed -n '/^STANDING KINDS/,/^[A-Z]/p' <<<"$out")"
check "standing kind choices name every remembered role" "pr-reviewer codex" "$(sed -n '/^STANDING KINDS/,/^[A-Z]/p' <<<"$out")"
check "standing dialog answers from the scratch folder" "folder trust for lane worktrees" "$out"
check "renames" "lane kinds renamed to ask-agent-kind" "$(sed -n '/^RENAMES/,/^[A-Z]/p' <<<"$out")"
check "notes" "keep the 3-agent limit" "$(sed -n '/^NOTES/,/^[A-Z]/p' <<<"$out")"
check "files" "$R_SCRATCH/rev-1-posting.md" "$(sed -n '/^FILES/,/^[A-Z]/p' <<<"$out")"
check "the per-lane next action ends the block" "END RESUME" "$(tail -1 <<<"$out")"

echo "== resume: live drift (an agent that finished or asked before it was recorded) =="
for l in task-j task-k; do
    r lane new --repo "$R_REPO" --lane "$l" --pattern solo --idea "idea $l" --gate "npm test" --owner graph >/dev/null
    with_live "$R_TMP" "claude-$l-impl" r lane node --repo "$R_REPO" --lane "$l" --node impl --status running --agent "claude-$l-impl" >/dev/null
done
saved_state="$(cat "$R_TMP/state.json")"
rst "$(jq -c '.agents += {
    j: {name: "claude-task-j-impl", agent_status: "idle", state_change_seq: 4, pane_id: "w5:p2", screen: "NODE impl RESULT: pass f00d123"},
    k: {name: "claude-task-k-impl", agent_status: "idle", state_change_seq: 2, pane_id: "w6:p2", screen: "⏺ NEED DECISION: keep or drop the old flag?\n\nNODE impl RESULT: question /tmp/k-questions.md"}}' <<<"$saved_state")"
out="$(r resume --repo "$R_REPO" 2>&1)"
check "resume reads the finished agents first" "agent read claude-task-j-impl" "$(cat "$R_TMP/calls.log")"
check "a finished agent is shown as such" "attention: impl finished: pass f00d123 (claude-task-j-impl); check and record" "$(lane_block task-j)"
check "a finished agent: check, then record" "next: claude-task-j-impl finished: pass f00d123: check it, then lane.sh node --lane task-j --node impl --status done --result pass --ref f00d123" "$(lane_block task-j)"
check "an agent's question: decide it now" "next: decide the agent's question, record it (decide.sh add --lane task-k --node impl), answer the agent: impl (claude-task-k-impl) asks: NEED DECISION: keep or drop the old flag?" "$(lane_block task-k)"
rst "$saved_state"
for l in task-j task-k; do lane_close_fixture r "$R_REPO" "$l" >/dev/null; done

echo "== resume: an unmet extra criterion before the merge =="
# wait-merge: pull request recorded and open. wait-pr: all nodes passed, no pull request yet.
# wait-review: a finished review lane, which has no merge to wait for.
for l in wait-merge wait-pr; do
    r lane new --repo "$R_REPO" --lane "$l" --pattern solo --idea "idea $l" --gate true --branch "feat/$l" --owner graph >/dev/null
    r lane node --repo "$R_REPO" --lane "$l" --node impl --status "done" --result pass >/dev/null
    r lane node --repo "$R_REPO" --lane "$l" --node tests --status "done" --result pass --exit 0 >/dev/null
    r lane done-extra --repo "$R_REPO" --lane "$l" --text "this window runs the new plugin version" >/dev/null
done
r lane set --repo "$R_REPO" --lane wait-merge --key pr --value "https://github.com/o/r/pull/21" >/dev/null
r lane new --repo "$R_REPO" --lane wait-review --pattern review --input pr=1 --idea "review a pr" --owner graph >/dev/null
for n in $(rlf '.graph | keys | .[]' "$R_REPO" wait-review); do
    r lane node --repo "$R_REPO" --lane wait-review --node "$n" --status "done" --result pass >/dev/null
done
r lane done-extra --repo "$R_REPO" --lane wait-review --text "the author replied" >/dev/null
saved_prs="$(cat "$D1/prs.json")"
jq -c '.lanes["wait-merge"] = [{number: 21, url: "https://github.com/o/r/pull/21", state: "OPEN", isDraft: false, reviewDecision: ""}]' <<<"$saved_prs" >"$D1/prs.json"
out="$(r resume --repo "$R_REPO" 2>&1)"
check "an open pull request: the lane gets its merge step" "next: wait to merge: not checked yet (merge.sh check)" "$(lane_block wait-merge)"
check_absent "a post-merge criterion is not asked for before the merge" "finish extra done" "$(lane_block wait-merge)"
check "no pull request yet: open it" "next: have the implementer open the draft PR, then check and record it, then engine.sh tick (the engine records done from the definition of done)" "$(lane_block wait-pr)"
check "the done step says what an unmet criterion means" "an unmet extra criterion keeps the lane open" "$(lane_block wait-pr)"
check_absent "a done step without an unmet criterion has no such text" "unmet extra criterion" "$(lane_block task-e)"
check "a finished review lane: finish its extra criterion" "next: finish extra done: the author replied" "$(lane_block wait-review)"
printf '%s\n' "$saved_prs" >"$D1/prs.json"
for l in wait-merge wait-pr wait-review; do lane_close_fixture r "$R_REPO" "$l" >/dev/null; done
# shellcheck disable=SC2016  # literal backticks
check "orchestrate: the draft-pr check sends a missing PR back" 'send the implementer back' "$(grep -F -- '- `draft-pr`:' "$PLUGIN/skills/orchestrate/SKILL.md" "${REF_MD[@]}" "${REF_MD[@]}")"

# the cleanup state that cleanup.sh and the user record (lane.sh set --key cleanup)
for l in task-j task-k task-l; do
    r lane new --repo "$R_REPO" --lane "$l" --pattern solo --idea "idea $l" --gate true --branch "feat/$l" --owner graph >/dev/null
    r lane node --repo "$R_REPO" --lane "$l" --node impl --status "done" --result pass >/dev/null
    r lane node --repo "$R_REPO" --lane "$l" --node tests --status "done" --result pass >/dev/null
    lane_done "$R_REPO/.git/herdr-graph/$l.yaml"
    r lane set --repo "$R_REPO" --lane "$l" --key pr --value "https://github.com/o/r/pull/14" >/dev/null
done
r lane set --repo "$R_REPO" --lane task-j --key cleanup --value ready >/dev/null
r lane set --repo "$R_REPO" --lane task-j --key cleanup --value confirmed >/dev/null
r lane set --repo "$R_REPO" --lane task-k --key cleanup --value declined >/dev/null
r lane set --repo "$R_REPO" --lane task-l --key cleanup --value ready >/dev/null
out="$(r resume --repo "$R_REPO" 2>&1)"
out="$(r resume --repo "$R_REPO" --out "$R_TMP/snap.md" 2>&1)"; rc=$?
check_rc "resume --out runs" 0 "$rc"
check "--out writes the block to the file" "RESUME graph" "$(cat "$R_TMP/snap.md")"

r session --session nosc set --key pane --value w6:p6 >/dev/null
out="$(R_PANE=w6:p6 r resume --repo "$R_REPO" 2>&1)"
check "without a recorded scratch folder it says the kind and dialog choices cannot be read" "scratch folder not recorded" "$out"
rm -f "$R_STATE/herdr-graph/sessions/nosc.yaml"
out="$(R_PANE=w5:p5 r resume --repo "$R_REPO" 2>&1)"; rc=$?
check_rc "resume works without a session for this pane" 0 "$rc"
check "without a session it says so" "no session file" "$out"
check "without a session it still lists the lanes" "task-a" "$out"

echo "== resume: Claude Code hooks =="
# these checks need the fresh block: the hook may wait for it here (the default is 2 s)
export HERDR_GRAPH_HOOK_WAIT=120
SNAP="$R_STATE/herdr-graph/sessions/graph.resume.md"
rm -f "$SNAP"
out="$(printf '{"hook_event_name":"PreCompact","trigger":"auto"}' | r resume --hook pre-compact 2>&1)"; rc=$?
check_rc "the pre-compact hook succeeds" 0 "$rc"
check "the pre-compact hook writes a fresh snapshot" "RESUME graph" "$(cat "$SNAP" 2>/dev/null)"
rm -f "$SNAP"
out="$(printf '{}' | R_PANE=w5:p5 r resume --hook pre-compact 2>&1)"; rc=$?
check_rc "the hook in a chat that is not the orchestrator succeeds" 0 "$rc"
check_rc "and prints nothing" 0 "${#out}"
check_absent "and writes no snapshot" "resume.md" "$(ls "$R_STATE/herdr-graph/sessions")"
out="$(printf '{"hook_event_name":"SessionStart","source":"compact"}' | r resume --hook session-start 2>&1)"; rc=$?
check_rc "the session-start hook succeeds" 0 "$rc"
check "it injects the picture as context" "SessionStart" "$(jq -r '.hookSpecificOutput.hookEventName' <<<"$out" 2>&1)"
check "the context is the resume block" "RESUME graph" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out" 2>&1)"
check "the context points at the skill's resume section" "After a compaction" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out" 2>&1)"
check "it shows the user every setting and its value" "SETTINGS" "$(jq -r '.systemMessage' <<<"$out" 2>&1)"
check "the settings message names auto-merge" "AUTOMERGE off" "$(jq -r '.systemMessage' <<<"$out" 2>&1)"
check "the settings message names the feedback loop" "FEEDBACK off" "$(jq -r '.systemMessage' <<<"$out" 2>&1)"
check "the settings message names prune" "PRUNE " "$(jq -r '.systemMessage' <<<"$out" 2>&1)"
check "the settings message names auto-compact" "AUTOCOMPACT " "$(jq -r '.systemMessage' <<<"$out" 2>&1)"
check "the context holds the settings too" "SETTINGS (/herdr-graph-engineering:settings" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out" 2>&1)"
r session setting auto-merge on >/dev/null 2>&1
out="$(printf '{"hook_event_name":"SessionStart","source":"startup"}' | r resume --hook session-start 2>&1)"
check "a setting persists into the next session start" "AUTOMERGE on (session)" "$(jq -r '.systemMessage' <<<"$out" 2>&1)"
check "resume.sh --settings prints only the settings" "AUTOMERGE on (session)" "$(r resume --settings 2>&1)"
r session setting auto-merge off >/dev/null 2>&1
unset HERDR_GRAPH_HOOK_WAIT
# a held tick lock (a busy engine loop, gates) used to hold the session-start hook for minutes:
# the hook waits at most 2 s, then prints the last snapshot marked STALE
sleep 40 & holder=$!
mkdir -p "$R_REPO/.git/herdr-graph/.tick"; echo "$holder" >"$R_REPO/.git/herdr-graph/.tick/pid"
t0=$SECONDS
out="$(printf '{"hook_event_name":"SessionStart","source":"startup"}' | r resume --hook session-start 2>&1)"; rc=$?
took=$((SECONDS - t0))
check_rc "session-start with the tick lock held succeeds" 0 "$rc"
check "and does not wait for the held tick" "yes" "$([ "$took" -lt 10 ] && echo yes || echo "no: ${took}s")"
check "it gives the last snapshot, marked stale" "STALE: the block below is the last snapshot" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out" 2>&1)"
check "with its resume block" "RESUME graph" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out" 2>&1)"
check "and the settings" "AUTOMERGE off" "$(jq -r '.systemMessage' <<<"$out" 2>&1)"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
i=0; while [ "$i" -lt 600 ] && [ ! -e "${SNAP%.md}.done" ]; do sleep 0.1; i=$((i + 1)); done
check "the detached refresh rewrites the snapshot when the lock is free" "done" "$([ -e "${SNAP%.md}.done" ] && echo "done")"
out="$(printf '{}' | R_PANE=w5:p5 r resume --hook session-start 2>&1)"; rc=$?
check_rc "session-start in another chat succeeds" 0 "$rc"
check_rc "and injects nothing" 0 "${#out}"
out="$(printf '{}' | PATH="/usr/bin:/bin" HERDR_PANE_ID=w1:p1 XDG_STATE_HOME="$R_STATE" bash "$RSC/resume.sh" --hook session-start 2>&1)"; rc=$?
check_rc "a hook never fails the chat, even without its tools" 0 "$rc"

# a Herdr restart moved the orchestrator to another pane: the hook finds its session by name
rst '{"agents":{"g":{"name":"graph","pane_id":"w7:p1","agent":"claude","agent_status":"idle"}}}'
out="$(printf '{}' | R_PANE=w7:p1 r resume --hook session-start 2>&1)"; rc=$?
check_rc "session-start in the moved pane succeeds" 0 "$rc"
check "the session records the moved pane" "w7:p1" "$(yq -r .pane "$SESS")"
check_absent "and the hook gives its picture, not the no-session note" "no session file" "$out"
rst '{"agents":{"g":{"name":"graph","pane_id":"w7:p1","agent":"claude","agent_status":"idle"},"h":{"name":"graph","pane_id":"w7:p2","agent":"claude","agent_status":"idle"}}}'
r session set --key pane --value w1:p1 >/dev/null
out="$(printf '{}' | R_PANE=w7:p1 r resume --hook session-start 2>&1)"
check "two agents with the name: the session keeps its pane" "w1:p1" "$(yq -r .pane "$SESS")"
rst '{}'

# Herdr 0.9.5 drops the orchestrator's name at a restart: the hook names it back and restores the panel
R_ROOT="$(cd "$PLUGIN" && pwd)"
rst "{\"agents\":{\"g\":{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\",\"workspace_id\":\"w1\",\"agent\":\"claude\",\"agent_status\":\"idle\"}},\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"},{\"pane_id\":\"w1:p2\",\"tab_id\":\"w1:t1\",\"label\":\"Graph\",\"cwd\":\"$R_ROOT\"}]}"
printf '{"hook_event_name":"SessionStart","source":"resume"}' | r resume --hook session-start >/dev/null 2>&1
check "a resumed orchestrator with no name gets its session's name back" "graph" "$(jq -r '.agents.g.name // "none"' "$R_TMP/state.json")"
i=0; while [ "$i" -lt 100 ] && [ "$(jq -c '.panes_closed // null' "$R_TMP/state.json")" = null ]; do sleep 0.1; i=$((i + 1)); done
i=0; while [ "$i" -lt 100 ] && [ -d "$R_STATE/herdr-graph-engineering/toggle.lock" ]; do sleep 0.1; i=$((i + 1)); done
check "then the panel restore replaces the stale panel shell" '["w1:p2"]' "$(jq -c .panes_closed "$R_TMP/state.json")"
check "and opens one panel, in its place" '["w1:p2"]' "$(jq -c '[.opened[]?.target]' "$R_TMP/state.json")"
rst '{}'

HJ="$PLUGIN/hooks/hooks.json"
check "the plugin ships Claude Code hooks" "PreCompact" "$(jq -r '.hooks | keys | join(" ")' "$HJ" 2>&1)"
check "the session-start hook fires at startup, resume and after a compaction" "startup|resume|compact" "$(jq -r '.hooks.SessionStart[0].matcher' "$HJ" 2>&1)"
check "the pre-compact hook runs resume.sh" 'resume.sh" --hook pre-compact' "$(jq -r '.hooks.PreCompact[0].hooks[0].command' "$HJ" 2>&1)"
check "the session-start hook runs resume.sh" 'resume.sh" --hook session-start' "$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$HJ" 2>&1)"
# shellcheck disable=SC2016  # the literal variable name
check "the hooks use the plugin root" '${CLAUDE_PLUGIN_ROOT}' "$(cat "$HJ" 2>&1)"

echo "== resume: the skill and the docs =="
orch="$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "${REF_MD[@]}")"
check "orchestrate: a section for after a compaction" "After a compaction (or a new session)" "$orch"
check "orchestrate: runs resume first" 'bash "../../scripts/resume.sh"' "$orch"
check "orchestrate: is woken instead of listening to every agent" "the plugin wakes you" "$orch"
check "orchestrate: records its pane in the session" 'start.sh" --scratch' "$orch"
check "orchestrate: keeps standing answers in the session file" "session.sh\" add --list standing" "$orch"
check "orchestrate: queued lanes are lanes" "--queued --after" "$orch"
check "orchestrate: extra done criteria go in the lane file" "lane.sh done-extra" "$orch"
check "orchestrate: follow-ups go in the lane file" "lane.sh note" "$orch"
check "orchestrate: never stores secrets" "Never store a token" "$orch"
check "orchestrate: standing kind choices stay with kind.sh" "standing kind choice stays with \`kind.sh --remember\`" "$orch"
check "orchestrate: standing dialog answers stay in graph-dialogs" "<scratch>/graph-dialogs" "$(sed -n '/^## Keep state outside the chat/,/^## Measuring/p' <<<"$orch")"
rd="$(plugin_docs)"
check "README: the /compact focus text" "/compact" "$rd"
check "README: the plain resume command for other clients" "resume.sh" "$rd"
check "README: the hooks are Claude Code only" "PreCompact" "$rd"

# the hooks' detached snapshot refreshes end before the section does (run-tests.sh: LEFTOVER)
for f in "$R_STATE"/herdr-graph/sessions/*.resume.pid; do
    p="$(cat "$f" 2>/dev/null)"
    [ -n "$p" ] || continue
    i=0
    while kill -0 "$p" 2>/dev/null && [ "$i" -lt 100 ]; do sleep 0.2; i=$((i + 1)); done
    kill9_tree "$p"
done
stop_loops
rm -rf "$R_TMP"
