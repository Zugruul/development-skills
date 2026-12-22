#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# model-switch.sh -- types the client's own model command into a running agent (called by lane.sh set
# --key model[.<node>]; it checks that the lane owns the agent).
# Usage: model-switch.sh --agent A --pane P --model M
# Prints one phrase (and after a switch a NOTE line about the saved default): "running agent switched" (the screen confirms it), "running agent not switched: WHY"
# (nothing typed) or "not confirmed: WHY" (typed, read the screen). No live agent: prints nothing.
# Commands, checked per client:
#   claude  /model <id>, also while it works. It saves the model as the default for new sessions; only the
#           picker (key s) changes the session alone. It may ask "Switch model?": Yes is pressed.
#   codex   /model <id>, also while it works (codex-rs/tui/src/slash_command.rs, 0.179.0)
#   agy     /model <name> (changelog 1.1.22), saved as its default; typed only between turns
#   others  no command that takes a model (opencode: /models only opens a picker)
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/herdr.sh
. "$HERE/src/herdr.sh"
# shellcheck source=src/result.sh
. "$HERE/src/result.sh"
# shellcheck source=src/events.sh
. "$HERE/src/events.sh" # box_empty, orchestrator_screen (an agent's screen with its styles)
# shellcheck source=src/epoch.sh
. "$HERE/src/epoch.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="model-switch.sh --agent A --pane P --model M"
agent="" want_pane="" model=""
while [ $# -gt 0 ]; do
    case "$1" in
        --agent) need_value "$1" $#; agent="$2"; shift 2 ;;
        --pane) need_value "$1" $#; want_pane="$2"; shift 2 ;;
        --model) need_value "$1" $#; model="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$agent" ] && [ -n "$model" ] || usage "$USAGE"
# one word of the characters of model ids: no space, newline or control character reaches the pane
LC_ALL=C
case "$model" in -* | *[!]A-Za-z0-9._:/@[-]*) die "BAD MODEL: $model cannot be typed into a pane" 2 ;; esac
unset LC_ALL

no() { printf 'running agent not switched: %s\n' "$1"; exit 0; }
unsure() { printf 'not confirmed: %s; read its screen (herdr agent read %s --source visible --lines 40)\n' "$1" "$agent"; exit 0; }

herdr_bin || no "herdr is not on PATH"
agent_get "$agent" || exit 0
kind="$(af agent)" pane="$(af pane_id)"
[ -z "$want_pane" ] || [ "$pane" = "$want_pane" ] || no "agent $agent is in pane $pane, not in the lane's pane $want_pane"
case "$kind" in
    claude | codex | agy) ;;
    opencode) no "opencode has no command that takes a model (/models only opens a picker); it keeps its model" ;;
    *) no "no model command is known for ${kind:-this client}; it keeps its model" ;;
esac
ready() {
    case "$(af agent_status)" in
        blocked) no "it is blocked on a question or a permission prompt" ;;
        idle | done) ;;
        working) [ "$kind" != agy ] || no "agy is working; run this again when its turn ends" ;;
        *) no "Herdr says it is $(af agent_status)" ;;
    esac
}
ready
plain() { screen "$agent" visible 40; }
if [ "$kind" = agy ]; then
    plain
    ! agy_busy "$SCREEN_TEXT" || no "agy is working; run this again when its turn ends"
    box_empty "$(agy_prompts "$SCREEN_TEXT")" agy || no "its input box holds unsent text or cannot be read"
else
    box_empty "$(orchestrator_screen "$agent")" "$kind" || no "its input box holds unsent text or cannot be read"
fi

# the lines of a screen that say the client has this model now; claude shows a name, not the id, so its
# line counts only after the echo of this command
confirms() {
    case "$kind" in
        claude) awk -v c="/model $model" 'index($0, c) { on = 1; n = 0; next } on && /Set model to / { n++ } END { print n + 0 }' <<<"$SCREEN_TEXT" ;;
        codex) grep -cF -- "Model changed to $model " <<<"$SCREEN_TEXT" ;;
        agy) grep -cE 'Model (set to|already set to) ' <<<"$SCREEN_TEXT" ;;
    esac
}
plain
before="$(confirms)"
# checked again right before the keys: a turn or a prompt may have started
agent_get "$agent" || no "the agent left Herdr"
ready
send_mark "$agent" "/model $model"
hx pane send-text "$pane" "/model $model" >/dev/null 2>&1 || no "herdr could not type into its pane"
hx pane send-keys "$pane" enter >/dev/null 2>&1 || unsure "the Enter failed, so the command may sit in its input box"
wait_s="${HERDR_GRAPH_MODEL_WAIT:-15}" answered=0
end=$((SECONDS + wait_s))
while :; do
    plain
    [ "$(confirms)" -le "$before" ] || break
    # claude asks before it re-reads a cached conversation: the answer to our own command, pressed once
    # and only while "Yes" is the highlighted line
    if [ "$kind" = claude ] && [ "$answered" -eq 0 ] && grep -qF 'Switch model?' <<<"$SCREEN_TEXT" &&
        grep -qE '❯.*Yes, switch to' <<<"$SCREEN_TEXT"; then
        hx pane send-keys "$pane" enter >/dev/null 2>&1 || unsure "it asks \"Switch model?\" and the Enter failed"
        answered=1
    fi
    bad="$({ grep -F -- "$model" <<<"$SCREEN_TEXT" | grep -E 'not found|is unavailable'; grep -F 'Kept model as' <<<"$SCREEN_TEXT"; } | tail -1)"
    [ -z "$bad" ] || unsure "its screen says: ${bad#"${bad%%[[:alpha:]]*}"}"
    [ "$SECONDS" -lt "$end" ] || unsure "no confirmation on its screen within ${wait_s}s"
    sleep "$INTERVAL"
done
case "$kind" in
    claude | agy) printf 'running agent switched\nNOTE: %s also saved it as the default for new sessions on this computer\n' "$kind" ;;
    codex) printf 'running agent switched\nNOTE: codex may also save it as its default\n' ;;
esac
