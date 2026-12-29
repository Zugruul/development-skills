#!/usr/bin/env bash
# src/chatrules.sh -- sourced by the scripts one level up; not run by itself. Needs src/common.sh.
# The chat rules (references/chat-rules.md, first line "RULES <n>") and the proof that a chat uses them.
# Raise the number with each change of that text: then each orchestrator session gets it one time.
#
# The session file holds, under chatrules (session.sh chat-rules is the only writer):
#   number, at     the rules that the chat got, and when
#   stopped        the foreground waits that the hook denied after that
#   recent         the times of the last ones (epoch), for the 10 minutes
#   resent_at      after 3 in 10 minutes the rules went to the chat again; one time
#   asked          after 3 more in 10 minutes: the id of the one NEEDS YOU item
#   act            what the last denial must do: RULES, NEEDS or nothing
# A new or compacted chat (given --fresh) starts at 0. An open NEEDS YOU item is never doubled.

WAIT_MAX=5 # seconds in the foreground from which the hook denies

chat_rules_file() { printf '%s/references/chat-rules.md\n' "$PLUGIN_ROOT"; }
chat_rules_number() { # the number of this copy's rules; 0 when there are none
    local l=""
    { read -r l <"$PLUGIN_ROOT/references/chat-rules.md"; } 2>/dev/null
    l="${l#RULES }"
    case "$l" in '' | *[!0-9]*) l=0 ;; esac
    printf '%s\n' "$l"
}
chat_rules_text() { cat "$(chat_rules_file)" 2>/dev/null; }

chat_rules_session() { # session -> its file as JSON, {} when there is none
    { [ -f "$(session_dir)/$1.yaml" ] && read_json "$(session_dir)/$1.yaml" 2>/dev/null; } || echo '{}'
}

# chat_rules_due SESSION: 0 when the chat has an older number than this copy, or none
chat_rules_due() {
    local got
    [ -f "$(session_dir)/$1.yaml" ] || return 1
    got="$(chat_rules_session "$1" | jq -r '.chatrules.number // 0' 2>/dev/null)"
    case "$got" in '' | *[!0-9]*) got=0 ;; esac
    [ "$got" -lt "$(chat_rules_number)" ]
}

# chat_rules_line SESSION: the proof, one line
chat_rules_line() {
    local off=""
    case "$(waitguard_state "$1")" in off*) off="; the wait hook is off" ;; esac
    chat_rules_session "$1" | jq -r --argjson n "$(chat_rules_number)" --arg off "$off" '(.chatrules // {}) as $c
        | if ($c.number // 0) < $n then "chat rules \($n): not in the chat yet, its next message brings them\($off)"
          else "chat rules \($c.number): in use, \($c.stopped // 0) wait\(if $c.stopped == 1 then "" else "s" end) stopped\($off)" end'
}
chat_rules_lines() { # the line of each orchestrator session (one that has a pane)
    local f s rule_sessions=()
    for f in "$(session_dir)"/*.yaml; do
        [ -f "$f" ] || continue
        s="${f##*/}"; s="${s%.yaml}"
        [ -z "$(chat_rules_session "$s" | jq -r '.pane // ""' 2>/dev/null)" ] || rule_sessions+=("$s")
    done
    for s in ${rule_sessions[@]+"${rule_sessions[@]}"}; do
        if [ "${#rule_sessions[@]}" -eq 1 ]; then chat_rules_line "$s"; else printf '%s (session %s)\n' "$(chat_rules_line "$s")" "$s"; fi
    done
}

# wait-guard (on by default; session scope only): the hook that denies the wait. "on (session)" or
# "off (session)" from the user's command, "off (user)" from HERDR_GRAPH_WAIT_GUARD=off, else "on (default)".
waitguard_state() { # session
    case "$(chat_rules_session "$1" | jq -r '.waitguard // ""' 2>/dev/null)" in
        on) echo "on (session)" ;;
        off) echo "off (session)" ;;
        *) if [ "${HERDR_GRAPH_WAIT_GUARD:-}" = off ]; then echo "off (user)"; else echo "on (default)"; fi ;;
    esac
}
waitguard_active() { case "$(waitguard_state "$1")" in on*) return 0 ;; *) return 1 ;; esac; }

# wait_too_long SECONDS LIMIT: 0 when a wait of SECONDS (src/waits.awk: a number, or "long") is WAIT_MAX or
# more, and the client does not stop the call before that (LIMIT, 0 for none)
wait_too_long() {
    local s="${1%%.*}" l="${2%%.*}"
    [ -n "$1" ] || return 1
    case "$2" in 0 | '') ;; *) case "${l:-0}" in *[!0-9]*) ;; *) [ "${l:-0}" -ge "$WAIT_MAX" ] || return 1 ;; esac ;; esac
    case "${s:-0}" in *[!0-9]*) return 0 ;; esac
    [ "${#s}" -gt 9 ] || [ "${s:-0}" -ge "$WAIT_MAX" ]
}

# wait_denial CLIENT SECONDS WHAT: the reason for the chat, two lines
wait_denial() {
    local how="for $2 s"
    [ "$2" != long ] || how="with no known end"
    printf 'STOPPED by chat rules %s: this command waits %s in the foreground (%s), and meanwhile this chat answers nobody.\n' "$(chat_rules_number)" "$how" "$3"
    case "$1" in
        codex) echo 'End your turn: the plugin wakes this chat on the next event. Start a long command as CMD >FILE 2>&1 & and read FILE later. Do not poll.' ;;
        opencode) echo 'Run it with background: true, where your shell tool has that option (its end tells this chat). Else end your turn: the plugin wakes this chat on the next event. Do not poll.' ;;
        *) echo 'Run it with run_in_background: true (its end wakes this chat), or end your turn: the plugin wakes this chat on the next event. Do not poll.' ;;
    esac
}

# The two changes of the session file (session.sh chat-rules): $n this copy's number, $now from update
# shellcheck disable=SC2034,SC2016  # session.sh uses them
CHAT_RULES_GIVEN_JQ='(.chatrules.asked // null) as $a
    | if $fresh == 1 or (.chatrules.number // -1) != $n
      then .chatrules = {number: $n, at: $now, stopped: 0, recent: []}
        | if $a != null and any(.needs[]; .id == $a) then .chatrules.asked = $a else . end
      else . end'
# shellcheck disable=SC2034,SC2016
CHAT_RULES_STOPPED_JQ='if (.chatrules.number // 0) < $n
    then .chatrules = {number: $n, at: $now, stopped: 0, recent: [], act: "RULES"} # the denial brings them
    else .chatrules.stopped = (.chatrules.stopped // 0) + 1
      | .chatrules.recent = ([(.chatrules.recent // [])[] | select(. > $t - 600)] + [$t])
      | .chatrules.act = ""
      | if (.chatrules.recent | length) < 3 then .
        elif .chatrules.resent_at == null then .chatrules.resent_at = $now | .chatrules.recent = [] | .chatrules.act = "RULES"
        elif .chatrules.asked != null then .chatrules.recent = []
        else .next_id as $id | .next_id += 1 | .chatrules.asked = $id | .chatrules.recent = [] | .chatrules.act = "NEEDS"
          | .needs += [{id: $id, at: $now, title: "The chat still waits in the foreground",
              text: "The chat got the chat rules again, and the hook then stopped 3 more waits in 10 minutes. "
                + (if $client == "claude" then "Reload the plugins, or start a new orchestrator chat." else "Start a new orchestrator chat." end)}
              + (if $client == "claude" then {prompts: ["/reload-plugins"]} else {} end)]
        end
    end'
