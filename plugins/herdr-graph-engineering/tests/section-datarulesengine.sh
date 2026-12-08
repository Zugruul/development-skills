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
out="$(de lane mark --repo "$D_REPO" --lane m1 --tags pii --from "monitor read datadog" 2>&1)"; rc=$?
check_rc "mark: exit 0" 0 "$rc"
check "mark: it says what the lane's mark is now" "MARKED m1 pii" "$out"
check_eq "mark: the lane file holds the tags" "pii" "$(dl m1 '.data.tags | join(",")')"
check "mark: and where the mark came from" "monitor read datadog" "$(dl m1 '.data.from | join(";")')"
de lane mark --repo "$D_REPO" --lane m1 --tags phi --from user >/dev/null 2>&1
check_eq "mark: a second mark adds its tags (union, in tag order)" "phi,pii" "$(dl m1 '.data.tags | join(",")')"
out="$(de lane mark --repo "$D_REPO" --lane m1 --tags pci 2>&1)"; rc=$?
check_rc "mark: an unknown tag is a usage error" 2 "$rc"
out="$(de lane mark --repo "$D_REPO" --lane m1 --tags none 2>&1)"; rc=$?
check_rc "mark: no tag (none) is refused: a mark is never removed" 2 "$rc"
check_eq "mark: the mark stays" "phi,pii" "$(dl m1 '.data.tags | join(",")')"

echo "-- lane.sh own: the profile of an owned agent"
e="$(de lane own --repo "$D_REPO" --lane m1 --kind agent --intent --id claude-m1-impl | awk '/^ENTRY/ {print $2}')"
de lane own --repo "$D_REPO" --lane m1 --kind agent --entry "$e" --id claude-m1-impl --pane w-m1:p12 --profile claude-enterprise >/dev/null
check_eq "own --profile: the entry records the profile" "claude-enterprise" "$(dl m1 ".owned[] | select(.n == $e) | .profile")"
check_eq "own: not verified yet" "null" "$(dl m1 ".owned[] | select(.n == $e) | .verified_at")"
de lane own --repo "$D_REPO" --lane m1 --kind agent --entry "$e" --verified >/dev/null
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
rm -rf "${D_TMP:?}"
