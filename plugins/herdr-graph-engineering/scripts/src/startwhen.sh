#!/usr/bin/env bash
# src/startwhen.sh -- sourced by lane.sh, engine.sh and src/view.sh; not run by itself.
# The start condition of a queued lane (lane.sh new --queued --after COND, kept as .queue.after).
# The engine starts a queued lane when its condition holds (engine.sh, start_queued).
#   now          at the next tick
#   user         only when the user says so: then lane.sh set --key after --value now
#   slot         when an agent slot is free: no cap (HERDR_GRAPH_CAP), or fewer live agents than it
#   merged:LANE  when lane LANE of the same repository merged (its own pull request MERGED, or the
#                lane MERGED, DONE after a merge, or CLOSED after a merge)
#   done:LANE    when lane LANE of the same repository is DONE or CLOSED
# shellcheck disable=SC2016

# shellcheck disable=SC2034  # used by lane.sh, which sources this file
START_CONDS="now, user, slot, merged:LANE or done:LANE"

# start_cond_valid COND: 0 when COND is a start condition
start_cond_valid() {
    case "$1" in
        now | user | slot) return 0 ;;
        merged:?* | done:?*) [ "$(slug "${1#*:}")" = "${1#*:}" ] ;;
        *) return 1 ;;
    esac
}

# START_TEXT_JQ: def start_text: a condition string as words
START_TEXT_JQ='
    def start_text: if . == "now" then "starts at the next tick"
        elif . == "user" then "starts when the user says so"
        elif . == "slot" then "starts when an agent slot is free"
        elif startswith("merged:") then "starts after lane \(.[7:]) merges"
        elif startswith("done:") then "starts after lane \(.[5:]) is done"
        else "unknown start condition \(.)" end;'

# start_cond_check REPO COND AGENTS-COUNT: prints "met <why>" or "wait <words>" for one condition.
# AGENTS-COUNT: the live agents (for slot), or "" when unknown.
start_cond_check() {
    local r="$1" c="$2" live="${3:-}" other f cap
    case "$c" in
        now) echo "met the start condition is now" ;;
        user) echo "wait starts when the user says so" ;;
        slot)
            cap="${HERDR_GRAPH_CAP:-}"
            if [ -z "$cap" ]; then echo "met no agent cap is set"
            elif [ -z "$live" ]; then echo "wait starts when an agent slot is free (cap $cap, live agents unknown)"
            elif [ "$live" -lt "$cap" ]; then echo "met an agent slot is free (cap $cap, $live running)"
            else echo "wait starts when an agent slot is free (cap $cap, $live running)"; fi ;;
        merged:* | done:*)
            other="${c#*:}"
            f="$(lane_dir "$r")/$other.yaml"
            [ -f "$f" ] || f="$(lane_dir "$r")/closed/$other.yaml"
            if [ ! -f "$f" ]; then
                printf 'wait %s (no lane %s in this repository yet)\n' "$(jq -rn --arg c "$c" "$START_TEXT_JQ"' $c | start_text')" "$other"
                return 0
            fi
            read_json "$f" 2>/dev/null | jq -r --arg c "$c" --arg o "$other" "$START_TEXT_JQ"'
                (.state // "") as $s
                | ((.facts.pr.state // "") == "MERGED" or $s == "merged" or (.settled // null) != null) as $merged
                | if ($c | startswith("merged:")) then
                      (if $merged then "met lane \($o) merged" else "wait \($c | start_text)" end)
                  elif ($s | IN("done", "closed")) then "met lane \($o) is \($s)"
                  else "wait \($c | start_text)" end' ;;
        *) printf 'wait unknown start condition %s\n' "$c" ;;
    esac
}
