#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: literal brief text
# section-brief.sh -- sourced by run-tests.sh; do not run standalone.
# brief.sh: the agent gets the brief file's raw text, byte for byte, submitted once.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== brief: the raw text reaches the agent, once =="

B_TMP="$(mktemp -d)"
br() { PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$B_TMP" HERDR_GRAPH_INTERVAL=0 HERDR_CTL_INTERVAL=0 HERDR_GRAPH_BRIEF_WAIT=1 bash "$PLUGIN/scripts/brief.sh" send "$@" 2>&1; }
b_agent() { # extra agent fields as JSON
    : >"$B_TMP/calls.log"
    jq -cn --argjson x "${1:-"{}"}" '{agents: {a: ({name: "a", pane_id: "w1:p2", agent_status: "idle", state_change_seq: 1} + $x)}}' >"$B_TMP/state.json"
}
b_calls() { grep -c "^$1 " "$B_TMP/calls.log"; }

BF="$B_TMP/brief.md"
{
    printf -- '- starts with a dash\n\n'
    i=0
    while [ "$i" -lt 150 ]; do
        printf 'line %s: "double" '\''single'\'' `ticks` $HOME $(id) ${x} \\n 100%% — é\n\n\tindented\n' "$i"
        i=$((i + 1))
    done
    printf 'last line, then blank lines\n\n\n'
} >"$BF"
check "the test brief is over 8 KB" yes "$([ "$(wc -c <"$BF")" -gt 8192 ] && echo yes)"

b_agent
out="$(br --agent a --pane w1:p2 --file "$BF")"; rc=$?
check_rc "a long brief is sent" 0 "$rc"
check "it says what was sent" "SENT $(($(wc -c <"$BF"))) bytes" "$out"
check "the agent got the file byte for byte" same "$(jq -j '.agents.a.last_prompt' "$B_TMP/state.json" | cmp - "$BF" && echo same)"
check "one prompt" 1 "$(b_calls 'agent prompt')"
check "no second submit by keys or text" "0 0 0" "$(b_calls 'pane send-keys') $(b_calls 'agent send-keys') $(b_calls 'pane send-text')"

# above the argument limit: chunks as one bracketed paste, one Enter
BL="$B_TMP/long.md"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do cat "$BF"; done >"$BL"
check "the long brief is over the argument limit" yes "$([ "$(wc -c <"$BL")" -gt 131072 ] && echo yes)"
b_agent '{"script": ["idle", "working"]}'
out="$(br --agent a --file "$BL")"; rc=$?
check_rc "a brief over the argument limit is sent" 0 "$rc"
{ printf '\033[200~'; cat "$BL"; printf '\033[201~'; } >"$B_TMP/want"
check "its chunks join to one paste of the file, byte for byte" same "$(jq -j '.sent[] | .text // empty' "$B_TMP/state.json" | cmp - "$B_TMP/want" && echo same)"
check "one Enter, after the last chunk" '["enter",true]' "$(jq -c '[(.sent[-1].keys), ([.sent[] | select(.keys)] | length == 1)]' "$B_TMP/state.json")"
check "and no agent prompt beside it" 0 "$(b_calls 'agent prompt')"

b_agent '{"script": ["idle"]}'
out="$(br --agent a --file "$BL")"; rc=$?
check_rc "chunks the agent never starts on are unconfirmed" 5 "$rc"
check "without a second Enter" 1 "$(b_calls 'pane send-keys')"

b_agent
jq -c '.prompt = "stalled"' "$B_TMP/state.json" >"$B_TMP/s" && mv "$B_TMP/s" "$B_TMP/state.json"
out="$(br --agent a --file "$BF")"; rc=$?
check_rc "a stalled prompt is unconfirmed" 5 "$rc"
check "it says not to send again" "Do not send it again before reading the screen" "$out"
check "and it did not send again" "1 0" "$(b_calls 'agent prompt') $(b_calls 'agent send-keys')"

b_nothing() { # name, expected rc, brief.sh arguments
    local n="$1" want="$2" rc
    shift 2
    br "$@" >/dev/null; rc=$?
    check_rc "$n" "$want" "$rc"
    check "$n: nothing is sent" "0 0" "$(b_calls 'agent prompt') $(b_calls 'pane send-text')"
}
b_agent '{"agent_status": "blocked"}'
b_nothing "a blocked agent" 3 --agent a --file "$BF"
b_agent '{"agent_status": "working"}'
b_nothing "a working agent" 4 --agent a --file "$BF"
br --agent a --file "$BF" --steer >/dev/null
check "--steer sends to a working agent, once" 1 "$(b_calls 'agent prompt')"
# item 20: a steer the client shows as queued is QUEUED, not SENT
b_agent '{"agent_status": "working", "screen": "Running the tests...\n  Press up to edit queued messages"}'
out="$(br --agent a --file "$BF" --steer)"; rc=$?
check_rc "a queued steer is in: exit 0" 0 "$rc"
check "a steer the client shows queued says QUEUED" "QUEUED $(($(wc -c <"$BF"))) bytes" "$out"
check_absent "and never SENT" "SENT" "$out"
check "the queued steer is recorded for the engine (item 20)" "a" "$(jq -r '.agent' "$XDG_STATE_HOME/herdr-graph/steers/a.json" 2>/dev/null)"
# Addition 13: a later send that is SENT means the agent took the queued steer too
b_agent '{"agent_status": "idle"}'
br --agent a --file "$BF" >/dev/null
check "a later SENT send drops the steer record (Addition 13)" "gone" "$([ -f "$XDG_STATE_HOME/herdr-graph/steers/a.json" ] && echo kept || echo gone)"
b_agent
b_nothing "an agent in another pane" 6 --agent a --pane w1:p9 --file "$BF"
printf 'red \033[201~ text\n' >"$B_TMP/esc.md"
b_nothing "text that would end the paste early" 1 --agent a --file "$B_TMP/esc.md"

check "the brief format states the rule" "The file is the record; the agent gets the text." "$(cat "$PLUGIN/references/brief-format.md")"
check "orchestrate sends briefs with the helper" 'sent with `brief.sh`' "$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"
# shellcheck disable=SC2016  # the rule as the files write it
for rf in "$PLUGIN"/roles/*.md; do
    check "role ${rf##*/}: every rm path is guarded (\${X:?} or a full path)" 'rm -rf "${DIR:?}/' "$(cat "$rf")"
done
# shellcheck disable=SC2016
check "the brief format tells agents to guard every rm path" 'rm -rf "${DIR:?}/' "$(cat "$PLUGIN/references/brief-format.md")"
for rf in "$PLUGIN"/roles/*.md; do
    check "role ${rf##*/}: scratch files and test output go to a temporary folder, never into the worktree" "Write scratch files, test output and captures to a temporary folder" "$(cat "$rf")"
done
# shellcheck disable=SC2016  # the rule as the files write it
for rf in "$PLUGIN"/roles/*.md; do
    check "role ${rf##*/}: a trial that can open a browser runs with stub openers" 'bash {scripts}/trial.sh "$T" <command>' "$(cat "$rf")"
done
# shellcheck disable=SC2016
check "the brief format gives the two lines of a trial" 'bash <scripts>/trial.sh "$T" <command>' "$(cat "$PLUGIN/references/brief-format.md")"
check "the brief format tells agents to keep temporary files out of the worktree" "never into the worktree" "$(cat "$PLUGIN/references/brief-format.md")"
rm -rf "$B_TMP"
