#!/usr/bin/env bash
# section-dispose.sh -- sourced by run-tests.sh; do not run standalone.
# MERGING to DONE (the agent disposed of: the user's yes, or auto-done) and DONE to CLOSED
# (the worktree removed: the user's yes, or auto-close). Both toggles are off by default.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

X_TMP="$(mktemp -d)"
X_REPO="$X_TMP/repo"
git init -q -b main "$X_REPO" && git -C "$X_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
export XDG_CONFIG_HOME="$X_TMP/config"
x() { local s="$1"; shift; (cd "$X_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$X_TMP" GH_STUB_DIR="$X_TMP" HERDR_ENV=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
X_DIR="$X_REPO/.git/herdr-graph"
xl() { local f="$X_DIR/$1.yaml"; [ -f "$f" ] || f="$X_DIR/closed/$1.yaml"; yq -r "$2" "$f"; }
xsec() { x status --json --repo "$X_REPO" | jq -r --arg l "$1" '.[] | select(.lane == $l) | .section'; }
xagent() { # lane state: its agent as herdr lists it
    jq -cn --arg l "$1" --arg s "$2" --arg c "$X_TMP/wt-$1" '{agents: {a: {name: "claude-\($l)", pane_id: "w-\($l):p2", workspace_id: "w-\($l)", agent: "claude", agent_status: $s, cwd: $c, agent_session: {kind: "id", value: "sess-\($l)"}}}}' >"$X_TMP/state.json"; : >"$X_TMP/calls.log"; }
# a finished solo lane with its merged pull request, on its own worktree, its agent idle
xlane() { # lane pr-number
    git -C "$X_REPO" worktree add -q -b "feat/$1" "$X_TMP/wt-$1" main
    git -C "$X_TMP/wt-$1" -c user.name=t -c user.email=t@t commit -q --allow-empty -m work
    x lane new --repo "$X_REPO" --lane "$1" --pattern solo --idea x --gate true --branch "feat/$1" --workspace "w-$1" --owner graph >/dev/null
    xagent "$1" idle
    x lane node --repo "$X_REPO" --lane "$1" --node impl --status running --agent "claude-$1" >/dev/null
    x lane node --repo "$X_REPO" --lane "$1" --node impl --status "done" --result pass >/dev/null
    x lane node --repo "$X_REPO" --lane "$1" --node tests --status "done" --result pass >/dev/null
    x lane set --repo "$X_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    jq -cn --arg u "https://github.com/o/r/pull/$2" --arg b "feat/$1" --arg h "$(git -C "$X_TMP/wt-$1" rev-parse HEAD)" --argjson n "$2" \
        '{($u): {number: $n, url: $u, state: "MERGED", isDraft: false, headRefName: $b, headRefOid: $h, createdAt: "2999-01-01T00:00:00Z"}}' >"$X_TMP/gh.json"
}

echo "== dispose: the agent's kind and session id are recorded when it starts =="
xlane a 1
check "kind and session id" "claude sess-a" "$(xl a '.agents["claude-a"] | .kind + " " + .session')"
x cleanup check --repo "$X_REPO" --lane a >/dev/null 2>&1
check "toggles are off by default: the lane waits, landable" "landable" "$(xsec a)"
check "AUTODONE off" "AUTODONE off" "$(x session autodone status)"
check "AUTOCLOSE off" "AUTOCLOSE off" "$(x session autoclose status)"
out="$(x dispose --repo "$X_REPO" --lane a 2>&1)"; rc=$?
check_rc "without a yes it is refused" 6 "$rc"
check "and says why" "auto-done is off" "$out"
xagent a working
check "a working agent is never disposed of" "claude-a is working" "$(x dispose --repo "$X_REPO" --lane a --yes 2>&1)"

echo "== dispose: MERGING to DONE on the user's yes =="
xagent a idle
check "disposed" "DISPOSED a (claude-a; user)" "$(x dispose --repo "$X_REPO" --lane a --yes 2>&1)"
check "its pane is closed" "pane close w-a:p2" "$(cat "$X_TMP/calls.log")"
check "DONE" "done" "$(xsec a)"
check "the worktree stays" "wt-a" "$(git -C "$X_REPO" worktree list)"

echo "== dispose: auto-done =="
xlane b 2
x session autodone on --repo "$X_REPO" --lane b >/dev/null
check "the check disposes of the agent" "DISPOSED b (claude-b; auto)" "$(x cleanup check --repo "$X_REPO" --lane b 2>&1)"
check "DONE, not CLOSED: auto-close is off" "done" "$(xsec b)"
check "logged for the user" "agent-dispose b" "$(x decide list --session graph)"
x lane node --repo "$X_REPO" --lane b --node impl --status running >/dev/null
check "work again takes the disposal back" "null" "$(xl b .disposed)"

echo "== dispose: auto-done waits for the feedback loop =="
xlane d 4
x session set --key feedback --value on >/dev/null
x session autodone on --repo "$X_REPO" --lane d >/dev/null
: >"$X_TMP/calls.log"
out="$(x cleanup check --repo "$X_REPO" --lane d 2>&1)"
check "the check asks for the feedback" "FEEDBACK d (" "$out"
check "and says why the agent stays" "NOT DISPOSED: feedback due: FEEDBACK d" "$out"
check_absent "nothing is disposed of" "DISPOSED d (" "$out"
check_absent "no pane is closed" "pane close" "$(cat "$X_TMP/calls.log")"
out="$(x dispose --repo "$X_REPO" --lane d 2>&1)"; rc=$?
check_rc "dispose.sh alone refuses too" 6 "$rc"
x feedback add --from orchestrator --lane d --text x >/dev/null
check "after the note the check disposes of the agent" "DISPOSED d (claude-d; auto)" "$(x cleanup check --repo "$X_REPO" --lane d 2>&1)"
xlane e 5
x cleanup check --repo "$X_REPO" --lane e >/dev/null 2>&1
out="$(x dispose --repo "$X_REPO" --lane e --yes 2>&1)"
check "the user's yes still disposes" "DISPOSED e (claude-e; user)" "$out"
check "with a warning that feedback is due" "WARNING: feedback due: FEEDBACK e" "$out"
x session set --key feedback --value off >/dev/null

echo "== dispose: DONE to CLOSED with auto-close =="
xlane c 3
x session autoclose on >/dev/null
out="$(x cleanup check --repo "$X_REPO" --lane c 2>&1)"
check "a live agent: auto-close waits" "AUTOCLOSE WAIT c: the lane is not DONE" "$out"
check_absent "nothing removed" "worktree remove" "$(cat "$X_TMP/calls.log")"
x session autodone on >/dev/null
out="$(x cleanup check --repo "$X_REPO" --lane c 2>&1)"
check "with both on it goes to CLOSED" "CLEANED c under auto-close" "$out"
check_absent "never forced" "--force" "$(cat "$X_TMP/calls.log")"
check "CLOSED" "closed" "$(xsec c)"
check "logged" "cleanup-remove c" "$(x decide list --session graph)"
undo="$(x decide list --session graph --json | jq -r '[.[] | select(.class == "cleanup-remove" and .lane == "c")][0].undo')"
check "the undo is restore.sh" "restore.sh --lane c --repo $X_REPO" "$undo"
check_absent "not the record-only restore" "lane.sh restore" "$undo"
echo "== restore: CLOSED to DONE, with the worktree and the agent =="
git -C "$X_REPO" worktree remove "$X_TMP/wt-c"
printf '{}' >"$X_TMP/state.json"; : >"$X_TMP/calls.log"
out="$(x restore --repo "$X_REPO" --lane c 2>&1)"
check "the worktree is made again from the kept branch" "worktree create --cwd $X_REPO --branch feat/c --path $X_TMP/wt-c" "$(cat "$X_TMP/calls.log")"
check "it is on that branch" "feat/c" "$(git -C "$X_TMP/wt-c" branch --show-current)"
check "the agent resumes its recorded session" "agent start claude-c --kind claude --pane w-new1:p1 -- --resume sess-c" "$(cat "$X_TMP/calls.log")"
check "and says so" "AGENT claude-c (claude, session sess-c)" "$out"
check "DONE" "done" "$(xsec c)"
x cleanup check --repo "$X_REPO" --lane c >/dev/null 2>&1
check "auto-close does not take it again" "done" "$(xsec c)"

skill="$(cat "$PLUGIN/skills/auto-close/SKILL.md")"
check "skill auto-close: restore.sh brings a lane back" 'restore.sh" --lane L --repo R' "$skill"
check_absent "skill auto-close: not lane.sh restore" "lane.sh restore\` brings" "$skill"

echo "== auto-close: what a removal leaves behind is in its record =="
xlane f 6
admin="$(git -C "$X_TMP/wt-f" rev-parse --path-format=absolute --git-dir)"
printf '%s' "$(jq -c --arg c "$X_TMP/wt-f" '. + {worktree_remove: "leftover", workspace_close: "fail", checkouts: {"w-f": $c}}' "$X_TMP/state.json")" >"$X_TMP/state.json"
out="$(x cleanup check --repo "$X_REPO" --lane f 2>&1)"
check "the removal reports the leftover" "LEFTOVER $admin" "$out"
check "and the open workspace" "WORKSPACE NOT CLOSED w-f:" "$out"
what="$(x decide list --session graph --json | jq -r '[.[] | select(.class == "cleanup-remove" and .lane == "f")][0].what')"
check "the record names the leftover folder" "LEFTOVER $admin" "$what"
check "the record names the open workspace" "WORKSPACE NOT CLOSED w-f" "$what"

x session autoclose off >/dev/null
check "off for everything" "AUTOCLOSE off" "$(x session autoclose status)"
for s in auto-done auto-close; do check "skill $s" "name: $s" "$(cat "$PLUGIN/skills/$s/SKILL.md")"; done

git -C "$X_REPO" worktree prune 2>/dev/null
rm -rf "$X_TMP"
unset XDG_CONFIG_HOME
unset -f x xl xsec xagent xlane
