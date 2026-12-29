#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# brief.sh -- sends a brief or follow-up to an agent as its raw text. The file is the record;
# the agent gets the file's bytes as its prompt, submitted once, never a path to read.
# Usage: brief.sh send --agent A [--pane P] --file F [--steer]
#   --pane P  the pane the agent must be in; nothing is sent when it is elsewhere
#   --steer   send although the agent is working (the user wants to steer it now)
# Measured with Herdr 0.9.5 on Linux, in an isolated server:
#   - `agent prompt` delivers its argument byte for byte (newlines, quotes, a leading "-"),
#     as a bracketed paste when the program asked for one, then one Enter;
#   - 131071 bytes arrive whole; a longer argument never starts (Linux limits one argument);
#   - `pane send-text` is literal and adds no paste markers; 400000 bytes sent in chunks between
#     our own markers, then one Enter, arrived byte for byte.
# So: up to HERDR_GRAPH_PROMPT_MAX bytes (100000) one `agent prompt`; above it, chunks as one
# bracketed paste (every agent TUI asks for bracketed paste). Herdr passes ESC through, which
# could end a paste early, so text with control characters (but tab, LF, CR) is refused.
# "Arrived" means Herdr saw the agent start on it: no screen shows a long prompt whole.
# A steer to a working agent whose screen then shows the text as queued prints QUEUED, not SENT, and
# records it in <state>/herdr-graph/steers/<agent>.json for the engine (engine.sh agent_watch).
# agy: Herdr says idle while agy waits for its own subagent, so its screen decides: a subagent, a task
# or a queued text there counts as working. The same text is never sent again while one waits in its
# queue (QUEUED, nothing sent), and a text Herdr saw no start for is QUEUED when the queue shows it.
# Herdr says idle before agy has drawn its input box, and a text sent then goes to the shell: the send
# waits for the box for HERDR_GRAPH_AGY_READY seconds (20), then ends NOT SENT.
# Every send that is SENT or QUEUED records the round in <state>/herdr-graph/followups/<agent>.json:
# for a node that is not running, its end is one orchestrator event (engine.sh followup_results).
# A set gate policy reaches a follow-up too (src/gatepolicy.sh): a text to a lane's agent that can run
# tests gets the section "## Tests here and on GitHub" at its end when it has none. The file stays as it
# is, and with no set policy the agent gets the file byte for byte. The section that an agent got last
# is <state>/herdr-graph/gatepolicy/<agent>.md (session.sh setting gate-policy reads it).
# Exit codes: 0 sent (or queued), 1 not sent (error), 2 usage, 3 blocked, 4 working (both: nothing sent),
# 5 unconfirmed or partial (never send it again before reading the screen), 6 not in that pane.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/herdr.sh
. "$HERE/src/herdr.sh"
# shellcheck source=src/result.sh
. "$HERE/src/result.sh"
# shellcheck source=src/epoch.sh
. "$HERE/src/epoch.sh"
# shellcheck source=src/optime.sh
. "$HERE/src/optime.sh"
ot_begin
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="brief.sh send --agent A [--pane P] --file F [--steer]"
MAX="${HERDR_GRAPH_PROMPT_MAX:-100000}"
CHUNK=30000 # characters: at most 120000 bytes of UTF-8, under the argument limit
WAIT="${HERDR_GRAPH_BRIEF_WAIT:-30}" # seconds to see the agent start

[ "${1:-}" = send ] || usage "$USAGE"
shift
agent="" want_pane="" file="" steer=0
while [ $# -gt 0 ]; do
    case "$1" in
        --agent) need_value "$1" $#; agent="$2"; shift 2 ;;
        --pane) need_value "$1" $#; want_pane="$2"; shift 2 ;;
        --file) need_value "$1" $#; file="$2"; shift 2 ;;
        --steer) steer=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$agent" ] && [ -n "$file" ] || usage "$USAGE"
# the send time in the operation time log (src/optime.sh), every way it ends
trap 'ot_end brief-send' EXIT
command -v jq >/dev/null 2>&1 || die "MISSING TOOL: jq is not on PATH" 2
herdr_bin || die "$HERDR_BIN_ERROR" 2
[ -f "$file" ] && [ -r "$file" ] || die "NOT SENT: no readable file at $file" 1
LC_ALL=C grep -q '[^[:space:]]' "$file" || die "NOT SENT: $file is empty" 1
bytes="$(($(wc -c <"$file")))"
[ "$(($(LC_ALL=C tr -d '\011\012\015' <"$file" | LC_ALL=C tr -dc '\000-\037\177' | wc -c)))" -eq 0 ] ||
    die "NOT SENT: $file holds control characters (such as ESC, from colored output); remove them" 1
# the x keeps the trailing newlines that $( ) would drop
text="$(cat "$file"; printf x)"
text="${text%x}"
printf '%s' "$text" | cmp -s - "$file" || die "NOT SENT: $file could not be read byte for byte" 1

agent_get "$agent" || die "NOT SENT: no agent $agent" 1
status="$(af agent_status)" pane="$(af pane_id)" seq="$(af state_change_seq)"
[ -z "$want_pane" ] || [ "$want_pane" = "$pane" ] || die "NOT SENT: agent $agent is in pane $pane, not $want_pane" 6
[ "$status" != blocked ] || die "NOT SENT: $agent is blocked on a dialog; answer it first" 3
sum="$(cksum <"$file" | awk '{print $1 "-" $2}')"
kind="$(af agent)"
if [ "$kind" = agy ]; then
    end=$((SECONDS + ${HERDR_GRAPH_AGY_READY:-20}))
    while screen "$agent" visible 40; ! agy_box "$SCREEN_TEXT"; do
        [ "$SECONDS" -lt "$end" ] || die "NOT SENT: agy shows no input box in the pane of $agent yet; read its screen, then send it again" 1
        sleep 1
    done
    if agy_queue "$SCREEN_TEXT" &&
        [ "$(jq -r '.sum // ""' "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/followups/$agent.json" 2>/dev/null)" = "$sum" ]; then
        printf 'QUEUED %s: the same text already waits in the queue of %s; not sent again\n' "$file" "$agent"
        exit 0
    fi
    ! agy_busy "$SCREEN_TEXT" || status=working
fi
[ "$status" != working ] || [ "$steer" -eq 1 ] || die "NOT SENT: $agent is working; wait for it, or add --steer if the user wants to steer it now" 4

# gp_in FUNCTION ARGS...: a function of src/gatepolicy.sh, in a subshell: the globals of common.sh stay there
gp_in() {
    # shellcheck source=/dev/null
    ( . "$HERE/src/common.sh" && . "$HERE/src/afk.sh" && "$@" ) 2>/dev/null
}
# body: what is sent, the file, or the file and the section. A text that starts with / is a client's command
body="$file" policy=""
case "$text" in
    /*) ;;
    *) grep -qx '## Tests here and on GitHub' "$file" || policy="$(gp_in gp_agent_brief "$agent")" ;;
esac
if [ -n "$policy" ]; then
    body="$(mktemp)" || die "NOT SENT: no temporary file for the text" 1
    trap 'ot_end brief-send; rm -f "${body:?}"' EXIT
    text="${text%$'\n'}"$'\n'"$policy"$'\n'
    printf '%s' "$text" >"$body"
    bytes="$(($(wc -c <"$body")))"
fi

unconfirmed() { # why
    # agy took it into its queue: Herdr shows no state change for that
    if [ "$kind" = agy ]; then screen "$agent" visible 40; ! agy_queue "$SCREEN_TEXT" || queued_or_sent "agent prompt"; fi
    printf 'UNCONFIRMED: %s. Do not send it again before reading the screen: text unsent in the input box takes "herdr agent send-keys %s enter"; an agent working on it has it.\n' "$1" "$agent"
    screen "$agent" visible 40
    printf '%s\n' "$SCREEN_TEXT"
    exit 5
}
# every send is a round the orchestrator hears the end of: <state>/herdr-graph/followups/<agent>.json
# {agent, at, file, sum: the text's checksum, seq: the agent's state_change_seq before the send}. For a node that is not running
# (a follow-up to a finished agent), the engine says one DO followup-result line once the agent
# settles after it (engine.sh followup_results); notify.sh ack or a late RESULT (report.sh) clears it.
followup_record() {
    local fd="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/followups"
    mkdir -p "$fd" 2>/dev/null && jq -cn --arg a "$agent" --arg f "$file" --arg q "$seq" --arg s "$sum" --argjson t "$(date +%s)" \
        '{agent: $a, at: $t, file: $f, seq: $q, sum: $s}' >"$fd/$agent.json" 2>/dev/null
    gp_in gp_known_write "$agent" <"$body"
}
# a session need linked to the lane of this agent (session.sh add --list needs --lane L --repo R)
# now waits for that lane: it leaves NEEDS YOU while the lane works (src/view.sh WAITING_NEEDS_JQ).
# One NOTE line per such need, so the orchestrator knows the item is held
held_note() {
    # shellcheck source=/dev/null  # common.sh is loaded only in this subshell; its globals stay there
    ( . "$HERE/src/common.sh" >/dev/null 2>&1 || exit 0
      for sf in "$(session_dir)"/*.yaml; do
          [ -f "$sf" ] || continue
          read_json "$sf" 2>/dev/null | jq -r '(.needs // [])[] | select((.lane // "") != "" and (.repo // "") != "" and .terminal == null)
              | [(.id | tostring), .lane, .repo, (if (.title // "") != "" then .title else (.text // "" | split("\n") | .[0]) end)] | join("\u001f")' 2>/dev/null
      done | while IFS=$'\037' read -r nid nlane nrepo ntitle; do
          lf="$(lane_file "$nrepo" "$nlane" 2>/dev/null)" && [ -f "$lf" ] || continue
          read_json "$lf" 2>/dev/null | jq -e --arg a "$agent" 'any((.nodes // {})[]; .agent == $a)' >/dev/null 2>&1 || continue
          printf 'NOTE: needs #%s "%s" now waits for this lane\n' "$nid" "$ntitle"
      done ) 2>/dev/null || true
}
sent() { # how, what Herdr showed
    followup_record
    printf 'SENT %s bytes of %s to %s (%s, 1 submit); %s\n' "$bytes" "$file" "$agent" "$1" "$2"
    held_note
    # the agent took this later text, so it took an earlier queued steer too (Addition 13)
    rm -f "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/steers/${agent:?}.json" 2>/dev/null
    exit 0
}
# a steer to a working agent: when its client shows the text as queued (it reads it only after its
# current call), say QUEUED, never SENT; exit 0 all the same: it is in, and must not be sent again
queued_or_sent() { # how
    screen "$agent" visible 30
    if grep -qiE 'queued' <<<"$SCREEN_TEXT"; then
        followup_record
        printf 'QUEUED %s bytes of %s to %s (%s, 1 submit); its client shows it queued: the agent reads it after its current call. Do not send it again.\n' "$bytes" "$file" "$agent" "$1"
        held_note
        # the engine watches it: unread for HERDR_GRAPH_STEER_UNREAD seconds is a DO line (engine.sh agent_watch)
        sdir="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/steers"
        mkdir -p "$sdir" 2>/dev/null && jq -cn --arg a "$agent" --arg f "$file" --argjson t "$(date +%s)" '{agent: $a, at: $t, file: $f}' >"$sdir/$agent.json" 2>/dev/null
        exit 0
    fi
    sent "$1" "it was already working, so its start on this text is not confirmed"
}

if [ "$(printf '%s' "$text" | wc -c)" -le "$MAX" ]; then
    if [ "$status" = working ]; then
        herdr_call agent prompt "$agent" "$text"
    else
        # returns at the first state after Herdr saw the agent start, not at the end of the turn
        herdr_call agent prompt "$agent" "$text" --wait --until working --until idle --until "done" --until blocked --timeout "$((WAIT * 1000))"
    fi
    if [ "$HC_RC" -ne 0 ]; then
        case "$(err_code)" in
            agent_blocked) die "NOT SENT: $agent is blocked on a dialog; answer it first" 3 ;;
            agent_not_found | agent_not_ready) die "NOT SENT: $(err_text)" 1 ;;
            *) unconfirmed "$(err_text)" ;;
        esac
    fi
    [ "$status" != working ] || queued_or_sent "agent prompt"
    sent "agent prompt" "it started on it"
fi

# jq cuts on characters; bytes it would change (not UTF-8) must be found before anything is sent
jq -Rsj . "$body" | cmp -s - "$body" || die "NOT SENT: $file is not valid UTF-8" 1
length="$(jq -Rs length "$body")"
partial() {
    hx pane send-text "$pane" $'\033[201~' >/dev/null 2>&1
    die "PARTIAL: herdr failed while sending: $(err_text). Nothing was submitted, but the input box of $agent may hold part of the text: read the screen and clear it before sending again." 5
}
send_mark "$agent" "$text"
herdr_call pane send-text "$pane" $'\033[200~'
[ "$HC_RC" -eq 0 ] || partial
at=0 chunks=0
while [ "$at" -lt "$length" ]; do
    part="$(jq -Rsj --argjson a "$at" --argjson n "$CHUNK" '.[$a:$a + $n]' "$body"; printf x)"
    herdr_call pane send-text "$pane" "${part%x}"
    [ "$HC_RC" -eq 0 ] || partial
    at=$((at + CHUNK)) chunks=$((chunks + 1))
done
herdr_call pane send-text "$pane" $'\033[201~'
[ "$HC_RC" -eq 0 ] || partial
herdr_call pane send-keys "$pane" enter
[ "$HC_RC" -eq 0 ] || unconfirmed "the Enter failed: $(err_text)"
[ "$status" != working ] || queued_or_sent "$chunks chunks in one paste"
end=$((SECONDS + WAIT))
while :; do
    agent_get "$agent" || unconfirmed "the agent left Herdr"
    case "$(af agent_status)" in working | blocked) break ;; esac
    [ "$(af state_change_seq)" = "$seq" ] || break
    [ "$SECONDS" -lt "$end" ] || unconfirmed "no activity within ${WAIT}s of the Enter"
    sleep "$INTERVAL"
done
sent "$chunks chunks in one paste" "it started on it"
