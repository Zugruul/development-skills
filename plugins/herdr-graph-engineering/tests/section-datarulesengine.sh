#!/usr/bin/env bash
# section-datarulesengine.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules, phase 3, in the lane and the engine: a lane's mark (lane.sh mark, add only), the
# profile of each owned agent (lane.sh own --profile, --verified), the stop of an agent the data
# rules no longer allow (dispose.sh --data-rules), and engine.sh start with a profile: --env on herdr
# tab create, the wait for the agent's own verify file, NEEDS YOU on no allowed profile or a failed
# verify, the profile check on reuse and adopt, and a mark added to a running lane.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: profiles in the lane and the engine =="

D_TMP="$(cd "$(mktemp -d)" && pwd -P)"
D_REPO="$D_TMP/repo" D_HOME="$D_TMP/home" D_CFG="$D_TMP/home/.config" D_BIN="$D_TMP/bin"
git init -q -b main "$D_REPO" && git -C "$D_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
D_DIR="$D_REPO/.git/herdr-graph"
mkdir -p "$D_BIN" "$D_HOME/.claude-enterprise" "$D_CFG/herdr-graph"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$D_BIN/$k"; chmod +x "$D_BIN/$k"; done
D_FILE="$D_CFG/herdr-graph/data-rules.yaml"
de() { local s="$1"; shift; (cd "$D_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK \
    -u CLAUDE_CONFIG_DIR -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE HOME="$D_HOME" XDG_CONFIG_HOME="$D_CFG" \
    PATH="$FIX/stub-herdr:$D_BIN:$PATH" HERDR_STUB_DIR="$D_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 \
    HERDR_GRAPH_RESTORE_WAIT=1 HERDR_GRAPH_SESSION=dr-test bash "$PLUGIN/scripts/$s.sh" "$@"); }
dl() { yq -r "$2" "$D_DIR/$1.yaml"; }
# dq: lane.sh as the engine's own write (HERDR_GRAPH_IN_TICK): no tick starts a node before the test does
dq() { (cd "$D_REPO" && env HOME="$D_HOME" XDG_CONFIG_HOME="$D_CFG" PATH="$FIX/stub-herdr:$D_BIN:$PATH" HERDR_STUB_DIR="$D_TMP" HERDR_GRAPH_IN_TICK=1 HERDR_GRAPH_SESSION=dr-test bash "$PLUGIN/scripts/lane.sh" "$@"); }
dst() { printf '%s' "$1" >"$D_TMP/state.json"; : >"$D_TMP/calls.log"; }
dst '{}'
d_confirm() {
    local h
    h="$(yq -o=json '.' "$D_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$D_FILE"
    chmod 600 "$D_FILE"
}
d_rules() { # claude-enterprise may handle every tag; claude-default nothing
    cat >"$D_FILE" <<'EOF'
version: 1
answer: protected
orchestrator: blind
profiles:
  claude-default:
    kind: claude
    env: {}
    verify: {check: claude-auth, org_id: org-team}
    may_handle: []
  claude-enterprise:
    kind: claude
    env: {CLAUDE_CONFIG_DIR: "~/.claude-enterprise"}
    verify: {check: claude-auth, org_id: org-ent}
    may_handle: [phi, pii, baa]
EOF
    d_confirm
}
d_rules
dlane() { # lane [lane.sh new args]: a lane whose checkout the engine owns (workspace w-<lane>)
    de lane new --repo "$D_REPO" --lane "$1" --pattern solo --idea "build the $1 thing" --gate true --branch "feat/$1" "${@:2}" >/dev/null
    (cd "$D_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$D_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$D_REPO" >/dev/null)
}

echo "-- lane.sh mark: a lane's mark, add only"
dlane m1
out="$(dq mark --repo "$D_REPO" --lane m1 --tags pii --from "monitor read datadog" 2>&1)"; rc=$?
check_rc "mark: exit 0" 0 "$rc"
check "mark: it says what the lane's mark is now" "MARKED m1 pii" "$out"
check_eq "mark: the lane file holds the tags" "pii" "$(dl m1 '.data.tags | join(",")')"
check "mark: and where the mark came from" "monitor read datadog" "$(dl m1 '.data.from | join(";")')"
dq mark --repo "$D_REPO" --lane m1 --tags phi --from user >/dev/null 2>&1
check_eq "mark: a second mark adds its tags (union, in tag order)" "phi,pii" "$(dl m1 '.data.tags | join(",")')"
out="$(dq mark --repo "$D_REPO" --lane m1 --tags pci 2>&1)"; rc=$?
check_rc "mark: an unknown tag is a usage error" 2 "$rc"
out="$(dq mark --repo "$D_REPO" --lane m1 --tags none 2>&1)"; rc=$?
check_rc "mark: no tag (none) is refused: a mark is never removed" 2 "$rc"
check_eq "mark: the mark stays" "phi,pii" "$(dl m1 '.data.tags | join(",")')"

echo "-- lane.sh own: the profile of an owned agent"
e="$(dq own --repo "$D_REPO" --lane m1 --kind agent --intent --id claude-m1-impl | awk '/^ENTRY/ {print $2}')"
dq own --repo "$D_REPO" --lane m1 --kind agent --entry "$e" --id claude-m1-impl --pane w-m1:p12 --profile claude-enterprise >/dev/null
check_eq "own --profile: the entry records the profile" "claude-enterprise" "$(dl m1 ".owned[] | select(.n == $e) | .profile")"
check_eq "own: not verified yet" "null" "$(dl m1 ".owned[] | select(.n == $e) | .verified_at")"
dq own --repo "$D_REPO" --lane m1 --kind agent --entry "$e" --verified >/dev/null
check "own --verified: the entry records when its profile was verified" "T" "$(dl m1 ".owned[] | select(.n == $e) | .verified_at")"

echo "-- dispose.sh --data-rules: an agent the data rules no longer allow, also a working one"
dst '{"agents": {"claude-m1-impl": {"name": "claude-m1-impl", "pane_id": "w-m1:p12", "agent": "claude", "agent_status": "working"}}}'
out="$(de dispose --repo "$D_REPO" --lane m1 --superseded --entry "$e" 2>&1)"; rc=$?
check_rc "dispose --superseded leaves a working agent" 6 "$rc"
out="$(de dispose --repo "$D_REPO" --lane m1 --data-rules --entry "$e" 2>&1)"; rc=$?
check_rc "dispose --data-rules: exit 0" 0 "$rc"
check "dispose --data-rules: the working agent is stopped" "DISPOSED m1 entry $e (claude-m1-impl)" "$out"
check "dispose --data-rules: its pane is closed" "pane close w-m1:p12" "$(cat "$D_TMP/calls.log")"
out="$(de dispose --repo "$D_REPO" --lane m1 --data-rules 2>&1)"; rc=$?
check_rc "dispose --data-rules needs --entry" 2 "$rc"

echo "-- engine.sh start with a profile: --env, the agent's own verify, then the brief"
# a real stub claude for the verify check: org-ent for ~/.claude-enterprise, org-team for the normal login
cat >"$D_BIN/claude" <<'STUB'
#!/usr/bin/env bash
[ "$1 $2" = "auth status" ] || exit 0
case "${CLAUDE_CONFIG_DIR:-}" in
    */.claude-enterprise) printf '{"loggedIn":true,"apiProvider":"firstParty","orgId":"org-ent"}\n' ;;
    '') printf '{"loggedIn":true,"apiProvider":"firstParty","orgId":"org-team"}\n' ;;
    *) printf '{"loggedIn":true,"apiProvider":"firstParty","orgId":"org-other"}\n' ;;
esac
STUB
chmod +x "$D_BIN/claude"
export HERDR_STUB_ON_START="bash '$PLUGIN/scripts/data-rules.sh' verify --self"
needs() { de session show --session graph --json 2>/dev/null | jq -r --arg t "$1" '[(.needs // [])[] | select(.title | startswith($t))] | length'; }
dlane p1
dq mark --repo "$D_REPO" --lane p1 --tags pii >/dev/null
dst '{}'
out="$(de engine start --repo "$D_REPO" --lane p1 --node impl 2>&1)"; rc=$?
check_rc "marked lane: the node starts" 0 "$rc"
check "marked lane: STARTED" "STARTED p1 impl claude-p1-impl" "$out"
calls="$(cat "$D_TMP/calls.log")"
check "the tab gets the profile's env, ~ expanded" "--env CLAUDE_CONFIG_DIR=$D_HOME/.claude-enterprise" "$(grep 'tab create' <<<"$calls")"
check "the tab names the profile" "--env HERDR_GRAPH_PROFILE=claude-enterprise" "$(grep 'tab create' <<<"$calls")"
check "the tab names the verify file under protected/verify" "--env HERDR_GRAPH_VERIFY_FILE=$D_DIR/protected/verify/claude-p1-impl.json" "$(grep 'tab create' <<<"$calls")"
check "the tab gets the engine's XDG_CONFIG_HOME (the agent's guard reads the same rule file)" "--env XDG_CONFIG_HOME=$D_CFG" "$(grep 'tab create' <<<"$calls")"
check_eq "the owned agent records its profile" "claude-enterprise" "$(dl p1 '.owned[] | select(.kind == "agent") | .profile')"
check "and when it was verified" "T" "$(dl p1 '.owned[] | select(.kind == "agent") | .verified_at')"
check "the brief is sent after VERIFIED" "build the p1 thing" "$(jq -r '.agents["claude-p1-impl"].last_prompt // ""' "$D_TMP/state.json")"

echo "-- a shell start file changes the profile's env: MISMATCH, the agent goes, the node waits"
dlane p2
dq mark --repo "$D_REPO" --lane p2 --tags pii >/dev/null
dst "$(jq -cn --arg d "$D_HOME/.claude-other" '{shell_env: {CLAUDE_CONFIG_DIR: $d}}')"
out="$(HERDR_GRAPH_VERIFY_WAIT=5 de engine start --repo "$D_REPO" --lane p2 --node impl 2>&1)"; rc=$?
check_rc "mismatch: the start fails" 1 "$rc"
check "mismatch: a DO line says why" "MISMATCH" "$out"
check "mismatch: the agent is disposed of" "pane close" "$(cat "$D_TMP/calls.log")"
check_eq "mismatch: no brief reached the agent" "" "$(jq -r '.agents["claude-p2-impl"].last_prompt // ""' "$D_TMP/state.json")"
check_eq "mismatch: the node waits" "waiting" "$(dl p2 .nodes.impl.status)"
check_eq "mismatch: one NEEDS YOU item" "1" "$(needs "Profile not verified: p2")"
: >"$D_TMP/calls.log"
de engine tick --repo "$D_REPO" >/dev/null 2>&1
check_absent "mismatch: the tick does not start it again" "agent start claude-p2" "$(cat "$D_TMP/calls.log")"
dst '{}'
out="$(de engine start --repo "$D_REPO" --lane p2 --node impl 2>&1)"
check "mismatch fixed: the next start runs the node" "STARTED p2 impl claude-p2-impl" "$out"
check_eq "mismatch fixed: the NEEDS YOU item is withdrawn" "0" "$(needs "Profile not verified: p2")"

echo "-- no verify file in time: the node waits"
dlane p3
dq mark --repo "$D_REPO" --lane p3 --tags pii >/dev/null
dst '{}'
out="$(HERDR_STUB_ON_START="" HERDR_GRAPH_VERIFY_WAIT=1 de engine start --repo "$D_REPO" --lane p3 --node impl 2>&1)"; rc=$?
check_rc "no verify file: the start fails" 1 "$rc"
check "no verify file: it says so" "no verify file" "$out"
check "no verify file: the agent is disposed of" "pane close" "$(cat "$D_TMP/calls.log")"

echo "-- the plugin is disabled or not installed in the profile: no agent, NEEDS YOU with the command that fixes it"
cp "$D_BIN/claude" "$D_TMP/claude.verify"
cat >"$D_BIN/claude" <<STUB
#!/usr/bin/env bash
[ "\$1 \$2" = "plugin list" ] || exec bash "$D_TMP/claude.verify" "\$@"
case "\${CLAUDE_CONFIG_DIR:-}" in
    */.claude-enterprise) cat "$D_TMP/plugins.json" ;;
    *) printf '[{"id":"herdr-graph-engineering@development-skills","enabled":true}]\n' ;;
esac
STUB
ntext() { de session show --session graph --json 2>/dev/null | jq -r --arg t "$1" '(.needs // [])[] | select(.title == $t) | .text'; }
D_ENT="CLAUDE_CONFIG_DIR=$D_HOME/.claude-enterprise"
dlane g1
dq mark --repo "$D_REPO" --lane g1 --tags pii >/dev/null
dst '{}'
printf '[{"id":"herdr-graph-engineering@development-skills","enabled":false}]\n' >"$D_TMP/plugins.json"
out="$(de engine start --repo "$D_REPO" --lane g1 --node impl 2>&1)"; rc=$?
check_rc "plugin disabled: the start fails" 1 "$rc"
check "plugin disabled: the DO line says so" "herdr-graph-engineering is disabled" "$out"
check_absent "plugin disabled: no tab, no agent" "tab create" "$(cat "$D_TMP/calls.log")"
check_eq "plugin disabled: the node waits" "waiting" "$(dl g1 .nodes.impl.status)"
check "plugin disabled: the item names the profile" "profile claude-enterprise" "$(ntext "Plugin not enabled: g1 impl")"
check "plugin disabled: and the exact command" "$D_ENT claude plugin enable herdr-graph-engineering@development-skills" "$(ntext "Plugin not enabled: g1 impl")"
de engine start --repo "$D_REPO" --lane g1 --node impl >/dev/null 2>&1
check_eq "plugin disabled: a second start adds no second item" "1" "$(needs "Plugin not enabled: g1")"
printf '[{"id":"herdr-graph-engineering@development-skills","enabled":true}]\n' >"$D_TMP/plugins.json"
out="$(de engine start --repo "$D_REPO" --lane g1 --node impl 2>&1)"
check "plugin enabled again: the next start runs the node" "STARTED g1 impl claude-g1-impl" "$out"
check_eq "plugin enabled again: the item is withdrawn" "0" "$(needs "Plugin not enabled: g1")"
dlane g2
dq mark --repo "$D_REPO" --lane g2 --tags pii >/dev/null
dst '{}'
printf '[]\n' >"$D_TMP/plugins.json"
de engine start --repo "$D_REPO" --lane g2 --node impl >/dev/null 2>&1
check_absent "plugin not installed: no tab, no agent" "tab create" "$(cat "$D_TMP/calls.log")"
check "plugin not installed: the item gives the install command" "$D_ENT claude plugin install herdr-graph-engineering@development-skills" "$(ntext "Plugin not enabled: g2 impl")"
dst '{}'
printf '[{"id":"herdr-graph-engineering@development-skills","enabled":true}]\n' >"$D_TMP/plugins.json"
out="$(HERDR_STUB_ON_START="" HERDR_GRAPH_VERIFY_WAIT=1 de engine start --repo "$D_REPO" --lane g2 --node impl 2>&1)"
check "plugin enabled: the verify check still decides" "no verify file" "$out"

echo "-- the verify hook is passed inline (claude --settings): it runs with no plugin hook in the profile"
# the started agent of this stub runs only the SessionStart hooks of its last --settings, as Claude Code
# does without the plugin (of two --settings, the last one wins)
cat >"$D_TMP/inline.sh" <<'STUB'
s=""
while [ $# -gt 0 ]; do [ "$1" != --settings ] || s="${2:-}"; shift; done
printf '%s\n' "$s" >"$HERDR_STUB_DIR/settings.json"
jq -r '.hooks.SessionStart[]?.hooks[]?.command' <<<"$s" | while IFS= read -r c; do bash -c "$c"; done
STUB
D_INLINE="bash '$D_TMP/inline.sh' \"\$@\""
dset() { jq -r "$1" "$D_TMP/settings.json" 2>/dev/null; }
istart() { HERDR_STUB_ON_START="$D_INLINE" HERDR_GRAPH_VERIFY_WAIT=2 de engine start --repo "$D_REPO" --lane "$1" --node impl 2>&1; }
dlane i1
dq mark --repo "$D_REPO" --lane i1 --tags pii >/dev/null
dst '{}'
out="$(istart i1)"
check "inline hook: the agent verifies with no plugin hook" "STARTED i1 impl claude-i1-impl" "$out"
check "inline hook: the entry says when" "T" "$(dl i1 '.owned[] | select(.kind == "agent") | .verified_at')"
check_eq "inline hook: the lane settings stay" "false" "$(dset .idleCompaction)"
check_eq "inline hook: the matcher and the limit of hooks.json" "startup|resume 60" "$(dset '.hooks.SessionStart[] | "\(.matcher) \(.hooks[0].timeout)"')"
check_eq "plugin enabled: its own tool guard runs, so none is passed" "null" "$(dset .hooks.PreToolUse)"
dlane i2
dq mark --repo "$D_REPO" --lane i2 --tags pii >/dev/null
dst "$(jq -cn --arg d "$D_HOME/.claude-other" '{shell_env: {CLAUDE_CONFIG_DIR: $d}}')"
out="$(istart i2)"; rc=$?
check_rc "inline hook: a wrong account still fails the start" 1 "$rc"
check "inline hook: and says MISMATCH" "MISMATCH" "$out"
# the plugin list cannot be read: the agent may run without the plugin, so the tool guard is passed too
printf 'no json\n' >"$D_TMP/plugins.json"
dst '{}'
out="$(istart i2)"
check "plugin list unreadable: the agent verifies and starts" "STARTED i2 impl claude-i2-impl" "$out"
check "plugin list unreadable: the tool guard is passed inline" "data-rules.sh guard" "$(dset '.hooks.PreToolUse[].hooks[].command')"
check_eq "plugin list unreadable: with the matcher of hooks.json" "$(jq -r '.hooks.PreToolUse[0].matcher' "$PLUGIN/hooks/hooks.json")" "$(dset '.hooks.PreToolUse[].matcher')"
# a profile with a settings file of its own: it wins over the lane's settings, so without the plugin's
# hook nothing verifies and the start fails (never a start with no check)
yq -i '.profiles.claude-enterprise.args = ["--settings", "/no/such/settings.json"]' "$D_FILE"; d_confirm
dlane i3
dq mark --repo "$D_REPO" --lane i3 --tags pii >/dev/null
dst '{}'
out="$(istart i3)"; rc=$?
check_rc "settings file of the profile, no plugin hook: the start fails" 1 "$rc"
check "settings file of the profile, no plugin hook: it says so" "no verify file" "$out"
d_rules
cp "$D_TMP/claude.verify" "$D_BIN/claude"

echo "-- no allowed profile: NEEDS YOU, no agent"
dlane p4
dq mark --repo "$D_REPO" --lane p4 --tags pii >/dev/null
yq -i '.answer = "none"' "$D_FILE"; d_confirm
dst '{}'
out="$(de engine start --repo "$D_REPO" --lane p4 --node impl 2>&1)"; rc=$?
check_rc "no allowed profile: the start fails" 1 "$rc"
check "no allowed profile: the DO line says so" "NO ALLOWED PROFILE" "$out"
check_absent "no allowed profile: no tab, no agent" "tab create" "$(cat "$D_TMP/calls.log")"
check_eq "no allowed profile: one NEEDS YOU item" "1" "$(needs "No allowed profile: p4")"
de engine tick --repo "$D_REPO" >/dev/null 2>&1
check_eq "no allowed profile: the tick adds no second item" "1" "$(needs "No allowed profile: p4")"
d_rules
dst '{}'
out="$(de engine start --repo "$D_REPO" --lane p4 --node impl 2>&1)"
check "allowed profile again: the next start runs the node" "STARTED p4 impl claude-p4-impl" "$out"
check_eq "allowed profile again: the NEEDS YOU item is withdrawn" "0" "$(needs "No allowed profile: p4")"

echo "-- work with no mark: the default profile, no wait"
dlane u1
dst '{}'
out="$(HERDR_STUB_ON_START="" de engine start --repo "$D_REPO" --lane u1 --node impl 2>&1)"; rc=$?
check_rc "no mark: the node starts with no verify file" 0 "$rc"
check "no mark: the session names the kind's default profile" "--env HERDR_GRAPH_PROFILE=claude-default" "$(grep 'tab create' "$D_TMP/calls.log")"
check_eq "no mark: the owned agent records it" "claude-default" "$(dl u1 '.owned[] | select(.kind == "agent") | .profile')"

echo "-- a mark added to a running lane: an agent whose profile does not cover it is stopped"
jq -c '.agents["claude-u1-impl"].agent_status = "working"' "$D_TMP/state.json" >"$D_TMP/s2" && mv "$D_TMP/s2" "$D_TMP/state.json"
: >"$D_TMP/calls.log"
dq mark --repo "$D_REPO" --lane u1 --tags phi --from "test" >/dev/null
out="$(de engine tick --repo "$D_REPO" 2>&1)"
check "mark on a running lane: the working agent is stopped" "pane close w-u1:" "$(cat "$D_TMP/calls.log")"
check "mark on a running lane: the tick says why" "data rules" "$(grep '^DID u1' <<<"$out")"
check_eq "mark on a running lane: the agent entry is released" "released" "$(dl u1 '[.owned[] | select(.kind == "agent")][0].status')"

echo "-- reuse: a node that runs again keeps its agent only on a covering, verified profile"
dlane r1
dst '{}'
HERDR_STUB_ON_START="" de engine start --repo "$D_REPO" --lane r1 --node impl >/dev/null 2>&1
dq node --repo "$D_REPO" --lane r1 --node impl --status waiting >/dev/null 2>&1
dq mark --repo "$D_REPO" --lane r1 --tags pii >/dev/null
: >"$D_TMP/calls.log"
out="$(de engine start --repo "$D_REPO" --lane r1 --node impl 2>&1)"; rc=$?
check "reuse: the old agent (profile claude-default) is disposed of" "pane close" "$(cat "$D_TMP/calls.log")"
check "reuse: a fresh agent starts" "agent start claude-r1-impl" "$(cat "$D_TMP/calls.log")"
check "reuse: on the allowed profile" "--env HERDR_GRAPH_PROFILE=claude-enterprise" "$(grep 'tab create' "$D_TMP/calls.log")"
check "reuse: it says why" "data rules" "$out"


echo "-- reuse past the folder trust dialog: the reuse path verifies, records it, and the tick keeps the agent"
dlane t1
dq mark --repo "$D_REPO" --lane t1 --tags pii >/dev/null
dst '{"start": "not_ready"}'
out="$(de engine start --repo "$D_REPO" --lane t1 --node impl 2>&1)"
check "trust: the agent waits on its folder trust dialog" "WAIT t1 claude-t1-impl waits on the folder trust dialog" "$out"
# the agent passes the dialog: its session start runs its own check in the pane's env, then it is idle
(penv="$(jq -r '[(.pane_list // [])[] | select(.env.HERDR_GRAPH_PROFILE != null)][-1].env | to_entries[] | "\(.key)=\(.value)"' "$D_TMP/state.json")"
    while IFS= read -r kv; do [ -z "$kv" ] || export "${kv?}"; done <<<"$penv"
    PATH="$D_BIN:$PATH" bash "$PLUGIN/scripts/data-rules.sh" verify --self) >/dev/null 2>&1
jq -c '.start = "ok" | .agents["claude-t1-impl"].agent_status = "idle" | .agents["claude-t1-impl"].screen = ""' "$D_TMP/state.json" >"$D_TMP/s2" && mv "$D_TMP/s2" "$D_TMP/state.json"
: >"$D_TMP/calls.log"
out="$(de engine start --repo "$D_REPO" --lane t1 --node impl 2>&1)"
check "trust: the next start sends the brief" "STARTED t1 impl claude-t1-impl" "$out"
check "trust: the reuse path records the verification" "T" "$(dl t1 '.owned[] | select(.kind == "agent") | .verified_at')"
de engine tick --repo "$D_REPO" >/dev/null 2>&1
check_absent "trust: the tick does not stop the verified agent" "pane close" "$(cat "$D_TMP/calls.log")"
check_eq "trust: the node still runs" "running" "$(dl t1 .nodes.impl.status)"
check_eq "trust: one goal" "1" "$(dl t1 '[(.goals // [])[] | select(.node == "impl")] | length')"

echo "-- adopt: an agent with the node's name that the lane does not own has no profile: a fresh one starts"
dlane a1
dq mark --repo "$D_REPO" --lane a1 --tags pii >/dev/null
dst "$(jq -cn --arg d "$D_REPO" '{agents: {"claude-a1-impl": {name: "claude-a1-impl", pane_id: "w-a1:p5", agent: "claude", agent_status: "idle", cwd: $d}}}')"
out="$(de engine start --repo "$D_REPO" --lane a1 --node impl 2>&1)"
check "adopt: the agent with no profile is disposed of" "pane close w-a1:p5" "$(cat "$D_TMP/calls.log")"
check "adopt: a fresh one starts on the allowed profile" "--env HERDR_GRAPH_PROFILE=claude-enterprise" "$(grep 'tab create' "$D_TMP/calls.log")"
unset HERDR_STUB_ON_START
rm -rf "${D_TMP:?}"
