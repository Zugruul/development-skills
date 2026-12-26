#!/usr/bin/env bash
# src/setupguard.sh -- sourced by data-rules.sh; not run by itself.
# The pane of a guided set-up (setup.sh) belongs to the user, from its start to its end: they type secrets there. No
# agent types in it, reads it, closes or moves it, starts its program, or reads the file of its values. This is no
# data rule, but the hook of the data rules is the one that sees each tool call in every client.
# It reads the words of a call as they are written: a call that hides them on purpose is not caught.
# shellcheck disable=SC2016

# setup_guard TOOL-INPUT-JSON: prints why the call may not run; nothing when it may
setup_guard() {
    local d text open hit
    case "$1" in *herdr* | *hx.sh* | *setup.sh* | *values.json*) ;; *) return 0 ;; esac
    d="$(state_root)/setups"
    [ -d "$d" ] || return 0
    # the file of the values, by any tool that names it
    if [[ "$1" == *herdr-graph/setups/*values.json* ]]; then
        text="$(jq -r '.tool_input | if type == "object" then del(.content, .new_string, .old_string, .edits, .description) else . end | [.. | strings] | join("\n")' <<<"$1" 2>/dev/null)"
        text="$(dr_strip_heredocs "$text")"
        case "$text" in *herdr-graph/setups/*values.json*) echo "that file holds the values that the user gave in a guided set-up, and no agent reads it. The state of the steps: setup.sh result --id ID. A program that needs a value reads the file itself."; return 0 ;; esac
    fi
    text="$(jq -r '.tool_input | if type == "object" then (.command // .cmd // "") else "" end | if type == "array" then map(tostring) | join(" ") else tostring end' <<<"$1" 2>/dev/null)" || return 0
    [ -n "$text" ] || return 0
    text="$(dr_strip_heredocs "$text")"
    open="$(for f in "$d"/*/run.json; do [ ! -f "$f" ] || jq -r 'select(.state | IN("opening", "running")) | .pane, .terminal_id | select(. != "" and . != null)' "$f" 2>/dev/null; done)"
    # one part of the call a line (split at |, ;, & and brackets), with no quotes and backslashes
    hit="$(printf '%s\n' "$text" | tr -d "\"'\\\\" | tr '|;&()`{}' '[\n*]' | awk -v open="$open" '
        BEGIN { n = split(open, o, "\n"); for (i = 1; i <= n; i++) if (o[i] != "") { mine[o[i]] = 1; any = 1 } }
        {
            for (i = 1; i < NF; i++) if ($i ~ /(^|\/)setup\.sh$/ && (i == 1 || $(i - 1) ~ /^(bash|sh|exec|env|command)$/ || $(i - 1) ~ /=/) && $(i + 1) ~ /^(run|open-url)$/) { print "program"; exit }
            if (!any) next
            for (i = 1; i < NF; i++) if ($i ~ /^(pane|agent|terminal)$/) {
                if ($(i + 1) !~ /^(read|wait-output|wait|send|send-keys|send-text|run|close|move|swap|input|rename|release-agent|prompt|start|attach|session)$/) continue
                first = 0
                for (j = i + 2; j <= NF; j++) {
                    w = $j
                    if (w ~ /^--(pane|target|to)=/) sub(/^[^=]*=/, "", w)
                    else if (w ~ /^-/) continue
                    else if ($(j - 1) !~ /^--(pane|target|to)$/) { if (first) continue; first = 1 }
                    if (w in mine) { print "pane"; exit }
                    if (w ~ /^\$/) { print "variable"; exit }
                }
            }
        }')"
    case "$hit" in
        program) echo "setup.sh run and open-url are for the pane of the user, never for an agent. To try a definition: setup.sh trial --file DEFINITION." ;;
        pane) echo "the user is in a guided set-up in that pane, and types secrets there. No agent types in it or reads it. Its end comes as an event; then setup.sh result --id ID. To close it, on the user's word: setup.sh close --id ID --yes." ;;
        variable) echo "a guided set-up of the user is open (setup.sh list), and the target of this Herdr call is a variable. Write the name of the pane or the agent in the call." ;;
    esac
}
