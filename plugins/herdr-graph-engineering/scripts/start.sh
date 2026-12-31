#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# start.sh -- the orchestrator's first command: its session file, before anything else.
# Usage: start.sh [--scratch DIR] [--session NAME]
# Why a script: the hooks find the orchestrator by its pane, and the resume block after a
# compaction needs the session file; written by prose, it was skipped and the block never came.
# Names this pane's agent graph (graph-2, ... when another agent has the name), then creates or
# rebinds the session of that name: pane, agent name, scratch folder.
# Then preflight.sh checks the tools the installed plugins need (socat for the ui-design hub).
# In agy, one AGY PERMISSIONS line (agy-permissions.sh status).
# Exit codes: 0 ok, 1 error, 2 usage, 6 not in a Herdr pane with an agent.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/chatrules.sh
. "$HERE/src/chatrules.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

scratch="" session=""
while [ $# -gt 0 ]; do
    case "$1" in
        --scratch) need_value "$1" $#; scratch="$2"; shift 2 ;;
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        *) usage "start.sh [--scratch DIR] [--session NAME]" ;;
    esac
done
require_tools jq yq git herdr
[ -n "${HERDR_PANE_ID:-}" ] || die "NOT STARTED: not inside a Herdr pane" 6
list="$(hx agent list 2>/dev/null)" || die "NOT STARTED: herdr agent list failed" 6
me="$(jq -c --arg p "$HERDR_PANE_ID" '[.result.agents[]? | select(.pane_id == $p)][0] // empty' <<<"$list")"
[ -n "$me" ] || die "NOT STARTED: Herdr shows no agent in pane $HERDR_PANE_ID" 6
name="$(jq -r '.name // ""' <<<"$me")"
if ! [[ "$name" =~ ^graph(-[0-9]+)?$ ]]; then
    name=graph n=2
    while jq -e --arg n "$name" 'any(.result.agents[]?; .name == $n)' >/dev/null <<<"$list"; do
        name="graph-$n" n=$((n + 1))
    done
    hx agent rename "$HERDR_PANE_ID" "$name" >/dev/null 2>&1 || die "NOT STARTED: could not name this agent $name" 1
fi
session="${session:-$name}"
# orchestrator: strict (data rules, phase 6): a blind chat does not start while a lane of this
# repository is marked (data-rules.sh strict-check)
out="$(bash "$HERE/data-rules.sh" strict-check --repo "$(pwd)" 2>&1)" || die "NOT STARTED: ${out:-the strict check of the data rules failed}" 6
set_key() { bash "$HERE/session.sh" set --session "$session" --key "$1" --value "$2" >/dev/null || die "could not write the session" 1; }
set_key pane "$HERDR_PANE_ID"
set_key orchestrator "$name"
[ -z "$scratch" ] || set_key scratch "$scratch"
# the chat rules: this chat gets them now
bash "$HERE/session.sh" chat-rules given --session "$session" >/dev/null 2>&1
printf 'STARTED %s (agent %s, pane %s)\n' "$session" "$name" "$HERDR_PANE_ID"
chat_rules_text
afk_line "$session"
# the data rules of this computer: before setup, no ingest lane and no outside read runs (data-rules.sh)
bash "$HERE/data-rules.sh" needs --session "$session" 2>/dev/null | head -1
bash "$HERE/session.sh" automerge status --session "$session"
# the tools the installed plugins need (socat for the ui-design hub): never stops the start
bash "$HERE/preflight.sh" --session "$session"
# an orchestrator in agy: does agy ask for each routine command (agy-permissions.sh; MISSING names the fix)
bash "$HERE/agy-permissions.sh" status 2>/dev/null | grep -v '^AGY PERMISSIONS NOT CHECKED'
# the session monitor: while its setting is on, its lane exists, once per session (session-monitor.sh)
bash "$HERE/session-monitor.sh" ensure --session "$session" 2>&1 | grep -v "^SESSION MONITOR off" | head -1
echo "Next: resume.sh --session $session for every lane."
