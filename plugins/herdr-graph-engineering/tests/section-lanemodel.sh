#!/usr/bin/env bash
# section-lanemodel.sh -- sourced by run-tests.sh; do not run standalone.
# The model override per lane and per node: lane.sh new --input model=M (every agent node) and
# --input model.<node>=M (one node), lane.sh set --key model[.<node>] (also on a queued lane; ""
# clears it), kind.sh --model M (over the role's model:, claude --model, codex -m), and the engine
# passing it at a start: the node entry wins over the lane entry, the lane entry over the role.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

M_TMP="$(mktemp -d)"
M_REPO="$M_TMP/repo"
git init -q -b main "$M_REPO" && git -C "$M_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
M_DIR="$M_REPO/.git/herdr-graph"
# the repository's own implementer role: model sonnet for the whole repository
mkdir -p "$M_REPO/.herdr-graph/roles"
awk '/^---$/ && ++n == 2 {print "model: sonnet"} {print}' "$PLUGIN/roles/implementer.md" >"$M_REPO/.herdr-graph/roles/implementer.md"
M_BIN="$M_TMP/bin" && mkdir -p "$M_BIN"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$M_BIN/$k"; chmod +x "$M_BIN/$k"; done
ms() { local s="$1"; shift; (cd "$M_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$M_TMP/config" PATH="$FIX/stub-herdr:$M_BIN:$PATH" HERDR_STUB_DIR="$M_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_RESTORE_WAIT=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
ml() { yq -o=json '.' "$M_DIR/$1.yaml" | jq -c "$2"; }
printf '{}' >"$M_TMP/state.json"
mlane() { # lane [lane.sh new args]: a solo lane whose checkout the engine owns (workspace w-<lane>)
    ms lane new --repo "$M_REPO" --lane "$1" --pattern solo --idea "build the $1 thing" --gate true --branch "feat/$1" "${@:2}" >/dev/null
    (cd "$M_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$M_REPO" --lane "$1" --kind worktree --id x --workspace "w-$1" --path "$M_REPO" >/dev/null)
}
mstart() { # lane -> the agent start line of the impl node
    : >"$M_TMP/calls.log"
    ms engine start --repo "$M_REPO" --lane "$1" --node impl >/dev/null
    grep "agent start claude-$1-impl" "$M_TMP/calls.log"
}
check "the test role sets model sonnet" "model: sonnet" "$(head -7 "$M_REPO/.herdr-graph/roles/implementer.md")"

echo "== lane model: kind.sh --model, for claude and codex =="
out="$(ms kind --role implementer --repo "$M_REPO" --kind claude)"
check "no --model: the role's model reaches claude" "--model sonnet" "$(grep '^ARGS' <<<"$out")"
out="$(ms kind --role implementer --repo "$M_REPO" --kind claude --model opus)"
check "--model wins over the role's model (claude --model)" "--model opus" "$(grep '^ARGS' <<<"$out")"
check_absent "--model: the role's model is gone (claude)" "sonnet" "$(grep '^ARGS' <<<"$out")"
out="$(ms kind --role implementer --repo "$M_REPO" --kind codex --model gpt-5.5)"
check_eq "--model for codex is -m" "ARGS -m gpt-5.5" "$(grep '^ARGS' <<<"$out")"
out="$(ms kind --role implementer --repo "$M_REPO" --kind claude --model "a b")"; rc=$?
check_rc "--model with a space is refused" 2 "$rc"

echo "== lane model: the order of precedence at a start (node, then lane, then role) =="
mlane m1
check "no override: the role's model" "--model sonnet" "$(mstart m1)"
mlane m2 --input model=haiku
check "the lane entry wins over the role" "--model haiku" "$(mstart m2)"
mlane m3 --input model=haiku --input model.impl=opus
line="$(mstart m3)"
check "the node entry wins over the lane entry" "--model opus" "$line"
check_absent "the node entry: no lane model" "haiku" "$line"

echo "== lane model: new refuses a bad entry =="
out="$(ms lane new --repo "$M_REPO" --lane bad1 --pattern solo --idea x --gate true --input model.nope=opus)"; rc=$?
check_rc "a node the pattern does not have: refused (2)" 2 "$rc"
check "it names the node" "NO NODE: --input model.nope" "$out"
out="$(ms lane new --repo "$M_REPO" --lane bad2 --pattern solo --idea x --gate true --input "model=a b")"; rc=$?
check_rc "a model with a space: refused (2)" 2 "$rc"
check_eq "a refused lane is not made" "no" "$([ -f "$M_DIR/bad1.yaml" ] || [ -f "$M_DIR/bad2.yaml" ] && echo yes || echo no)"

echo "== lane model: set on a queued lane, then a cleared value =="
ms lane new --repo "$M_REPO" --lane q1 --pattern solo --idea "later" --gate true --queued --after user --branch feat/q1 >/dev/null
check_eq "the lane is queued" '"queued"' "$(ml q1 '.state')"
out="$(ms lane set --repo "$M_REPO" --lane q1 --key model.impl --value opus)"; rc=$?
check_rc "set model.impl on a queued lane" 0 "$rc"
check "it says so" "MODEL q1 model.impl opus" "$out"
check_eq "it writes .inputs[\"model.impl\"]" '"opus"' "$(ml q1 '.inputs["model.impl"]')"
check "one history line" "model.impl = opus" "$(ml q1 '.history[-1]')"
ms lane set --repo "$M_REPO" --lane q1 --key model --value haiku >/dev/null
check "show names the override" "# model override: lane haiku · impl opus" "$(ms lane show --repo "$M_REPO" --lane q1)"
out="$(ms lane set --repo "$M_REPO" --lane q1 --key model.tests --value "a b")"; rc=$?
check_rc "a model with a space: refused (2)" 2 "$rc"
out="$(ms lane set --repo "$M_REPO" --lane q1 --key model.nope --value opus)"; rc=$?
check_rc "a node the lane does not have: refused (6)" 6 "$rc"
out="$(ms lane set --repo "$M_REPO" --lane q1 --key model.impl --value "")"; rc=$?
check_rc "clear model.impl" 0 "$rc"
check "it says so" "MODEL q1 model.impl cleared" "$out"
check_eq "the node entry is gone" "false" "$(ml q1 '.inputs | has("model.impl")')"
check_eq "the lane entry stays" '"haiku"' "$(ml q1 '.inputs.model')"

echo "== lane model: a cleared lane entry, the next start takes the role's model =="
mlane m4 --input model=haiku
# an engine write (no tick starts the node before the test does)
(cd "$M_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" set --repo "$M_REPO" --lane m4 --key model --value "" >/dev/null)
check_eq "the lane entry is gone" "false" "$(ml m4 '.inputs | has("model")')"
check_absent "show: no override line" "model override" "$(ms lane show --repo "$M_REPO" --lane m4)"
check "the next start: the role's model" "--model sonnet" "$(mstart m4)"

echo "== lane model: status.sh --text shows the override =="
out="$(ms status --text --repo "$M_REPO")"
check "status names the lane and node models" "model: lane haiku · impl opus" "$out"

stop_loops
rm -rf "${M_TMP:?}"
