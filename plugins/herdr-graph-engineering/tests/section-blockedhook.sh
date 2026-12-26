#!/usr/bin/env bash
# section-blockedhook.sh -- sourced by run-tests.sh; do not run standalone.
# The PermissionDenied hook (hook.sh denied) records a refused action in a file of its own. It prints
# nothing, so it never allows, answers or asks for a retry. Also the texts: a permission prompt is only
# the user's to answer, and the view contract names the items.
# shellcheck disable=SC2016  # single quotes: jq programs and literal instruction text
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_blockeditem.sh
. "$HERE/_blockeditem.sh"

echo "== blockedhook: the hook records a refused action and decides nothing =="
blane r1
B_F="$B_DIR/claims/r1/impl.refused.json"
B_HOUT="$(bhook denied "$B_DENY")"; rc=$?
check_rc "the hook exits 0" 0 "$rc"
check_eq "it prints nothing: no retry, no answer" "" "$B_HOUT"
check_eq "the refusal has a file of its own, of this run" "$(bl r1 .nodes.impl.run)" "$(jq -r .run "$B_F" 2>/dev/null)"
check_eq "the action in plain words" "Run a command: git push origin HEAD" "$(jq -r .action "$B_F" 2>/dev/null)"
check_eq "the reason of the check" "[Destructive or Unwanted Actions] it pushes" "$(jq -r .reason "$B_F" 2>/dev/null)"
check_eq "the hash is of the full command" "$(printf 'git push origin HEAD' | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)" "$(jq -r '.sums[-1]' "$B_F" 2>/dev/null)"
check "hooks.json calls it for every tool" 'scripts/hook.sh\" denied' "$(jq -c '.hooks.PermissionDenied' "$PLUGIN/hooks/hooks.json")"

echo "== blockedhook: no verdict, long and secret text, an unknown tool =="
blane r3
bhook denied '{"tool_name":"Bash","tool_input":{"command":"ls"},"reason":"Auto mode could not evaluate this action and is blocking it for safety"}' >/dev/null
bhook stop "$B_STOP" >/dev/null
bagent "$B_AG" idle
check_eq "nobody judged the action" "false" "$(jq -r .judged "$B_DIR/claims/r3/impl.refused.json" 2>/dev/null)"
bhook denied '{"tool_name":"Bash","tool_input":{"command":"ls"},"reason":"Classifier unavailable"}' >/dev/null
B_F="$B_DIR/claims/r3/impl.refused.json"
check_eq "the other form of no verdict" "false" "$(jq -r .judged "$B_F")"
B_SEC="ghp_$(printf 'a%.0s' {1..30})"
bhook denied "$(jq -cn --arg c "curl -H 'Authorization: Bearer $B_SEC' https://x.test/$(printf 'y%.0s' {1..400})" '{tool_name: "Bash", tool_input: {command: $c}, reason: "[X]"}')" >/dev/null
check_absent "a secret is replaced" "$B_SEC" "$(cat "$B_F")"
bhook denied "$(jq -cn --arg c "echo $(printf 'y%.0s' {1..400})" '{tool_name: "Bash", tool_input: {command: $c}, reason: "[X]"}')" >/dev/null
check_eq "the action is cut at 200 characters" "200" "$(jq '.action | length' "$B_F" 2>/dev/null)"
bhook denied '{"tool_name":"mcp__docs__write","tool_input":{"a":1},"reason":"[X]"}' >/dev/null
check_eq "an unknown tool keeps its name" "Use the tool mcp__docs__write" "$(jq -r .action "$B_F")"
bhook denied '{"tool_name":"Edit","tool_input":{"file_path":"/a/b.txt"},"reason":"[X]"}' >/dev/null
check_eq "a file tool names the file" "Change a file: /a/b.txt" "$(jq -r .action "$B_F")"
bhook denied 'not json' >/dev/null; rc=$?
check_rc "bad input never fails the agent" 0 "$rc"

echo "== blockedhook: a large input never loses the refusal or the prompt =="
B_BIG="$B_TMP/big.txt"; head -c 200000 /dev/zero | tr '\0' 'y' >"$B_BIG"
blarge() { # lane input-json-file action-prefix
    blane "$1"
    bhook denied "$(jq -c '. + {reason: ("[X] " + $t[0:150000])}' --rawfile t "$B_BIG" "$2")" >/dev/null
    B_F="$B_DIR/claims/$1/impl.refused.json"
    check "$1: the refusal is kept, with its action" "$3" "$(jq -r .action "$B_F" 2>/dev/null)"
    check_eq "$1: cut at 200 characters" "true" "$(jq '(.action | length) <= 200 and (.reason | length) == 200' "$B_F" 2>/dev/null)"
    bhook permission "$(cat "$2")" >/dev/null
    check "$1: the permission prompt too" "permission $3" "$(jq -r '"\(.kind) \(.action)"' "$B_DIR/claims/$1/impl.json" 2>/dev/null)"
    bhook stop "$B_STOP" >/dev/null
    bagent "$B_AG" idle
    : >"$B_TMP/calls.log"
    btick "$1"
    check_eq "$1: the engine does not prompt it" "0" "$(bprompts)"
    check_eq "$1: it needs the user" "refused" "$(bv "$1" '.blocks[0].kind')"
}
jq -cn --rawfile t "$B_BIG" '{tool_name: "Bash", tool_input: {command: ("echo " + $t)}}' >"$B_TMP/big1.json"
blarge big1 "$B_TMP/big1.json" "Run a command: echo yyy"
check_eq "the hash is of the full command" "$({ printf 'echo '; cat "$B_BIG"; } | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)" "$(jq -r '.sums[-1]' "$B_F" 2>/dev/null)"
jq -cn --rawfile t "$B_BIG" '{tool_name: "mcp__docs__publish", tool_input: {content: $t}}' >"$B_TMP/big2.json"
blarge big2 "$B_TMP/big2.json" "Use the tool mcp__docs__publish"
# a text that cannot be masked: the refusal is kept with the name of the tool only
blane nomask
B_JQ="$(command -v jq)"
printf '#!/bin/sh\ncase "$1" in -Rjs) exit 5 ;; esac\nexec "%s" "$@"\n' "$B_JQ" >"$B_BIN/jq"; chmod +x "$B_BIN/jq"
bhook denied "$B_DENY" >/dev/null
rm -f "${B_BIN:?}/jq"
check_eq "a mask that fails: the tool only" "Run a command" "$(jq -r .action "$B_DIR/claims/nomask/impl.refused.json" 2>/dev/null)"

echo "== blockedhook: a protected lane shows no text of the action =="
blane r4
B_LF="$B_DIR/r4.yaml" yq -i '.data = {"tags": ["phi"]}' "$B_DIR/r4.yaml"
bhook denied '{"tool_name":"Bash","tool_input":{"command":"cat patients.csv"},"reason":"[X] reads patients.csv"}' >/dev/null
bhook permission '{"tool_name":"Bash","tool_input":{"command":"cat patients.csv"}}' >/dev/null
check_eq "only what kind of action" "Run a command" "$(jq -r .action "$B_DIR/claims/r4/impl.refused.json")"
check_absent "no text in the files" "patients.csv" "$(cat "$B_DIR"/claims/r4/*.json)"

echo "== blockedhook: after the merge a refusal holds the lane, with the right words =="
blane mg
yq -i '.state = "merged" | .graph.impl.after_merge = true' "$B_DIR/mg.yaml"
bhook denied "$B_DENY" >/dev/null
bhook stop "$B_STOP" >/dev/null
bagent "$B_AG" idle
btick mg
check "the tick holds the lane for the user" "waits for you: an action was refused" "$B_OUT"
check_absent "it does not say to start it again" "start it again" "$B_OUT"

echo "== blockedhook: no text tells the orchestrator to answer a permission prompt =="
B_RU="$(cat "$PLUGIN/references/running.md")"
check "running.md: the rule" "**A permission prompt is only the user's.**" "$B_RU"
check "running.md: a row for refused" '| `refused` |' "$B_RU"
check_absent "running.md: a blocked agent's approval is not relayed" "is blocked** on a question or approval" "$B_RU"
check_absent "running.md: no standing answer for a folder outside the checkout" "let opencode read ~/.claude" "$B_RU"
check_absent "start-item.md: no answer to a blocked agent" "answer the blocked agent" "$(cat "$PLUGIN/references/start-item.md")"
B_ST="$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "settings: no prompt after a refused action" "never after a refused action" "$(grep 'prompt-finish' <<<"$B_ST")"
check_absent "settings: no standing answer to a tool permission" "tool permission prompt with no matching standing answer" "$B_ST"
check_absent "orchestrate: Allow always is no standing answer" 'opencode "Allow always"' "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check_absent "agents.md: the same" "let opencode read" "$(cat "$PLUGIN/docs/agents.md")"
bdone
