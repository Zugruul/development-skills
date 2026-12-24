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
# A closed lane that was cleared (closed/cleared/) counts as closed. A condition that can never hold (LANE
# ended without a merge, or does not exist) is "never": the row says why and the engine asks once (start_never).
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

# START_OVER_JQ: def start_over($why): (after QJQ) the question of a condition that can never hold is over
START_OVER_JQ='
    def start_over($why): del(.queue.never) | if any((.questions // [])[]; .answer == null and .kind == "start") then
        migrate | (.questions[] | select(.answer == null and .kind == "start")) |= (.answer = "(withdrawn)" | .withdrawn = true | .withdrawn_reason = $why | .answered_at = $now) | sync
        else . end;'

# start_claimed LANE-JSON: 0 while a live process starts the queued lane (.queue.claim: its state moved, its
# workspace is not there yet); START_CLAIM is that process, or the gone one with 1, or empty with no claim
start_claimed() {
    local id=""
    START_CLAIM=""
    case "$1" in *'"claim"'*) ;; *) return 1 ;; esac
    IFS=$'\x1f' read -r START_CLAIM id < <(jq -r '.queue.claim // empty | [(.pid // 0 | tostring), (.ident // "")] | join("\u001f")' <<<"$1")
    [ -n "$START_CLAIM" ] && pid_is "$START_CLAIM" "$id"
}

# start_cond_check REPO COND AGENTS-COUNT [SINCE]: prints "met <why>", "wait <words>" or "never <why>" for
# one condition. AGENTS-COUNT: the live agents (for slot), or "" when unknown. SINCE: when the lane was queued:
# a LANE that does not exist can still be made in the first 10 minutes.
start_cond_check() {
    local r="$1" c="$2" live="${3:-}" other f cap g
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
            # cleared from the closed lanes (closed-keep, lane.sh clear): the newest file of that name
            if [ ! -f "$f" ]; then
                f=""
                for g in "$(lane_dir "$r")/closed/cleared/$other.yaml" "$(lane_dir "$r")/closed/cleared/$other".[0-9]*.yaml; do
                    [ -f "$g" ] && { [ -z "$f" ] || [ "$g" -nt "$f" ]; } && f="$g"
                done
            fi
            if [ -z "$f" ]; then
                if jq -en --arg s "${4:-}" --argjson t "$(date +%s)" '($s | fromdateiso8601) < $t - 600' >/dev/null 2>&1; then
                    printf 'never no lane %s in this repository\n' "$other"; return 0
                fi
                printf 'wait %s (no lane %s in this repository yet)\n' "$(jq -rn --arg c "$c" "$START_TEXT_JQ"' $c | start_text')" "$other"
                return 0
            fi
            read_json "$f" 2>/dev/null | jq -r --arg c "$c" --arg o "$other" "$START_TEXT_JQ"'
                (.state // "") as $s
                | ($s | IN("done", "closed")) as $over
                | ((.facts.pr.state // "") == "MERGED" or $s == "merged" or (.settled // null) != null
                   or ($over and any((.history // [])[] | strings; test("^\\S+ state [a-z]+ -> merged(:|$)")))) as $merged
                | if ($c | startswith("merged:")) then
                      (if $merged then "met lane \($o) merged"
                       elif $s == "closed" then "never lane \($o) closed without a merge"
                       elif $s == "done" and ((.facts.pr.state // "") == "CLOSED" or ((.pr // "") == "" and (.facts.pr // null) == null)) then "never lane \($o) is done without a merge"
                       else "wait \($c | start_text)" end)
                  elif $over then "met lane \($o) is \($s)"
                  else "wait \($c | start_text)" end' ;;
        *) printf 'wait unknown start condition %s\n' "$c" ;;
    esac
}
