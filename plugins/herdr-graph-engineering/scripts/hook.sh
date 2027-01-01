#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# hook.sh -- the client hooks (hooks/hooks.json): what an agent's own client says, as it happens.
# Usage: hook.sh stop|prompt|ask|ask-done|permission|denied|stop-failure|tool|send     (the hook's JSON on stdin)
# These hooks load in every chat where the plugin is enabled, so a pane that is neither a lane
# agent's nor the orchestrator's leaves after one file test, with no tool run (src/panes.sh).
#
# In a lane agent's pane they only observe, but for one check: send denies a server that no servers.sh run
# starts (exit 2, server_guard below), as in the orchestrator's pane. They keep the agent's claim in
# <lane folder>/claims/<lane>/<node>.json for its current run and signal notify.sh. Else they print
# nothing, decide nothing, answer nothing and always exit 0.
#   stop          the last non-empty line of the final message, read strictly (src/result.sh);
#                 background tasks or crons with no result mean not finished
#   prompt        a new turn: the old claim goes. A message of the user's (from_user) also answers what the
#                 agent asked: lane.sh tab-answer closes its recorded question, in the background
#   ask, ask-done the question dialog's exact questions and options; gone once answered. The
#                 tool is AskUserQuestion (Claude Code), request_user_input (Codex) or question
#                 (OpenCode, through opencode/herdr-graph.js). An answer the user gave there counts
#                 as a message of the user's
#   permission    the tool an approval is asked for. Only the user answers it, in the agent's pane
#   denied        an action that the auto mode check of Claude Code refused (PermissionDenied; Codex and OpenCode
#                 have no such event). It has a file of its own beside the claim, <node>.refused.json, as the
#                 stop event writes the claim again: the last refusal in plain words, the count of this turn
#                 and a hash of each full command of this run. view.sh shows it as a NEEDS YOU item once the
#                 turn ended. A new turn ends the item; the hashes stay until the node's next run. The hook
#                 prints nothing: it never asks for a retry
#   stop-failure  the client's own error (rate limit, login, ...)
#   tool          a shell call ended: a pull request it closed (gh pr close) is attached to the lane
#   send          (also in the orchestrator's pane) before a shell call that runs herdr agent prompt or the
#                 like: the target's next message is not the user's (src/herdr.sh send_mark)
#                 In the orchestrator's pane only: a foreground wait of 5 s or more is denied (exit 2,
#                 wait_guard below). OpenCode's plugin adds --client opencode. A pane that it makes by hand
#                 for a step of the user is denied too (exit 2, pane_guard below)
#   stop and tool attach each PR URL of a RESULT line, or closed, also outside a run (link_prs)
#
# In the orchestrator's pane:
#   stop    asks the client not to end the turn while a lane it owns has an open question never put
#           to the user (lane.sh asked); once only, and never under AFK; with auto-ask on it names the
#           AskUserQuestion form (references/auto-ask.md)
#   prompt  under AFK, adds context to a message that is not the watcher's: open no question dialog
#           (never "still away?"), do what it asks, and name the afk off command. A click in the graph
#           panel ([start], an answer, a close) is the user, there for that item: one question dialog
#           with previews for it, and AFK stays on
#           A session whose chat rules are older than this copy's (references/chat-rules.md) gets them
#           with its next message, one time
#   send    a command that waits 5 s or more in the foreground (src/waits.awk) is denied: the chat could
#           answer nobody meanwhile. It only denies: it never answers allow and never changes a command.
#           The client's own background, a subagent and the setting wait-guard off let it through
HERE="${BASH_SOURCE[0]%/*}"
# the start, for the operation time log (src/optime.sh): a builtin, before the first exit
HOOK_T0="${EPOCHREALTIME:-}"
[ -n "${HERDR_PANE_ID:-}" ] || exit 0
key="${HERDR_PANE_ID//[^A-Za-z0-9]/_}"
panes="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/panes"
[ -f "$panes/$key.lane" ] || [ -f "$panes/$key.orch" ] || exit 0

# manifest_version SCRIPTS-FOLDER: MV, the version of that copy of the plugin; builtins only
manifest_version() {
    local l=""
    MV=""
    while IFS= read -r l; do
        [[ ! "$l" =~ \"version\"[[:space:]]*:[[:space:]]*\"([^\"]+)\" ]] || { MV="${BASH_REMATCH[1]}"; return 0; }
    done <"$1/../.claude-plugin/plugin.json"
} 2>/dev/null
# names_word FILE: 0 when the call has a word of that list (src/<FILE>)
names_word() {
    local w=""
    while IFS= read -r w; do
        [ -n "$w" ] || continue
        case "$input" in *"$w"*) return 0 ;; esac
    done <"$HERE/src/$1"
    return 1
} 2>/dev/null
# send_look: 0 when the call needs a look: it names herdr, a word of a server (src/server-words) or, in the
# orchestrator's pane, a word of a wait (src/wait-words). The client can still run the hook files of the version before an update, and only the
# new copy knows its own words: while the engine loop runs another version, each call goes on to it
# (copy_handover). Builtins only, as it runs before every shell call
send_look() {
    local code="" mine=""
    case "$input" in *herdr*) return 0 ;; esac
    ! names_word server-words || return 0
    [ -f "$panes/$key.orch" ] || return 1
    ! names_word wait-words || return 0
    IFS= read -r code <"$panes/../loop.code"
    [ -n "$code" ] && [ "$code" != "$HERE" ] || return 1
    manifest_version "$HERE"; mine="$MV"
    manifest_version "$code"
    [ -n "$MV" ] && [ "$MV" != "$mine" ]
} 2>/dev/null
# before every shell call of a graph pane: one that needs no look leaves with no tool run
if [ "${1:-}" = send ]; then
    IFS= read -r -d '' input || :
    send_look || exit 0
    exec <<<"$input" # read again below, or by the copy this hands over to
fi
HERE="$(cd "$HERE" 2>/dev/null && pwd)" || exit 0
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/copies.sh
. "$HERE/src/copies.sh"
# started from another copy of the plugin: run the copy the loop runs (src/copies.sh)
copy_handover hook.sh "$@"
# one line a hook run of a graph pane in the operation time log (src/optime.sh), from its start:
# agent-hook:<event>
ot_begin
[ -z "$OT_T0" ] || [ -z "$HOOK_T0" ] || OT_T0="${HOOK_T0/[.,]/}"
trap 'ot_end "agent-hook:${1:-}"' EXIT
# a hook runs on every agent turn: it never calls gh (src/gh.sh refuses it on this path)
export HERDR_GRAPH_PANEL=1
# shellcheck source=src/result.sh
. "$HERE/src/result.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/chatrules.sh
. "$HERE/src/chatrules.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard --hook
event="${1:-}"
input="$(cat 2>/dev/null)"
for t in jq yq git; do command -v "$t" >/dev/null 2>&1 || exit 0; done

field() { jq -r "$1" <<<"$input" 2>/dev/null; }
# the first words of the messages a click in the graph panel sends the orchestrator (panel/src/source/effects.ts)
PANEL_CLICK_RE='^(Start NEEDS YOU item|Answer for lane |Clean up lane )'
# a close or a done the user already confirmed in the graph panel ([confirm?] or its confirm popup): run it, ask nothing
PANEL_CONFIRMED_RE='^(Close lane |Mark lane )'
# [turn off] on the graph panel's AFK card (panel/src/model/afk.ts): the user is back, as /herdr-graph-engineering:afk off
PANEL_AFK_OFF_RE='^AFK off request v1'
question_tool() { case "$(field '.tool_name // ""')" in AskUserQuestion | request_user_input | question) return 0 ;; *) return 1 ;; esac; }

signal() { # repo, lane: look again, once herdr has caught up with the agent's state
    [ -z "${HERDR_GRAPH_NO_SIGNAL:-}" ] || return 0
    # an event, not the panel: notify.sh rebuilds view.json from the agents' screens (drift.sh)
    (nohup env -u HERDR_GRAPH_PANEL bash "$HERE/notify.sh" signal --delay 5 >/dev/null 2>&1 </dev/null &)
}

# send_hook: marks each agent or pane a shell call types into with the herdr CLI; a target the shell
# still has to fill in ($A) marks any agent
send_hook() {
    local t
    while IFS= read -r t; do
        t="${t##*[[:space:]]}" t="${t//[\"\']/}"
        case "$t" in '' | -*) ;; *[\$\`]*) send_mark _any ;; *) send_mark "$t" ;; esac
    done < <(field '.tool_input.command // .tool_input.cmd // "" | if type == "array" then join(" ") else tostring end' |
        grep -oE '(agent[[:space:]]+(prompt|send|send-keys)|pane[[:space:]]+(run|send-text|send-keys))[[:space:]]+[^[:space:]]+')
}

# wait_guard SESSION [--client opencode]: exits 2, with the reason for the chat on stderr, when this shell
# call of the orchestrator's chat waits 5 s or more in the foreground. Else, also after an error, it says
# nothing: the client and the other hooks (the data rules guard) decide as if this check were not there.
wait_guard() {
    local meta look limit client secs="" what="" act
    # line 1: look or free, the limit that the client puts on the call (s, 0 none), the client; then the command
    meta="$(jq -r '(.tool_input | objects) as $i | ($i.command // $i.cmd // "") as $c
        | ([(if (.agent_id // "") != "" or $i.run_in_background == true or $i.background == true then "free" else "look" end),
            (($i.timeout // $i.timeout_ms) | if type == "number" and . > 0 then . / 1000 else 0 end | tostring),
            (if (.turn_id // "") != "" or ($c | type) == "array" then "codex" else "claude" end)] | join(" ")),
          (if ($c | type) != "array" then $c | tostring
           elif ($c[1] // "" | tostring | test("^-[a-z]*c$")) then $c[2] // "" | tostring
           else [$c[] | tostring] | @sh end)' <<<"$input" 2>/dev/null)" || return 0
    IFS=' ' read -r look limit client <<<"${meta%%$'\n'*}"
    [ "$look" = look ] || return 0
    [ "${3:-}" != opencode ] || client=opencode
    IFS=$'\t' read -r secs what < <(LC_ALL=C awk -f "$HERE/src/waits.awk" <<<"${meta#*$'\n'}" 2>/dev/null)
    wait_too_long "$secs" "$limit" || return 0
    waitguard_active "$1" || return 0
    # counted before the answer; a session that is locked is denied all the same
    act="$(HERDR_GRAPH_LOCK_WAIT=5 bash "$HERE/session.sh" chat-rules stopped --session "$1" --value "$client" 2>/dev/null)"
    wait_denial "$client" "$secs" "$what" >&2
    [ "$act" != RULES ] || chat_rules_text >&2
    exit 2
}

# shell_text: the command of this shell call; of the list form with a shell (bash -c TEXT), its TEXT
shell_text() {
    field '(.tool_input | objects) as $i | ($i.command // $i.cmd // "")
        | if type != "array" then tostring elif (.[1] // "" | tostring | test("^-[a-z]*c$")) then .[2] // "" | tostring else [.[] | tostring] | @sh end'
}

# server_guard: exits 2, with the right command on stderr, when this shell call starts a server on this computer
# (src/waits.awk, servers=1) that is not in the graph panel: neither through servers.sh run, nor with a servers.sh
# add --pid in the same call. In the pane of a lane agent and of the orchestrator, also for a subagent and in the
# background. HERDR_GRAPH_SERVER_GUARD=off turns it off. A server that a script starts is not seen.
server_guard() {
    local port="" cmd="" who="--id <name>" ref repo lane
    [ "${HERDR_GRAPH_SERVER_GUARD:-}" != off ] || return 0
    names_word server-words || return 0
    IFS=$'\t' read -r port cmd < <(shell_text | LC_ALL=C awk -v servers=1 -f "$HERE/src/waits.awk" 2>/dev/null)
    [ -n "$cmd" ] || return 0
    if [ ! -f "$panes/$key.orch" ]; then
        ref="$(cat "$panes/$key.lane" 2>/dev/null)"
        repo="$(jq -r '.repo // ""' <<<"$ref" 2>/dev/null)" lane="$(jq -r '.lane // ""' <<<"$ref" 2>/dev/null)"
        [ -z "$repo" ] || [ -z "$lane" ] || who="--id $lane --repo $(printf '%q' "$repo") --lane $lane"
    fi
    printf 'STOPPED: this command starts a server that the graph panel does not show. Run this in the background, in its place: bash %q run %s --link app=http://localhost:%s -- %s\n' "$HERE/servers.sh" "$who" "$port" "$cmd" >&2
    printf 'It registers the server, and takes it off the list when the program ends. A second server needs another --id. No web page: --port <port>/udp or /tcp in place of --link.\n' >&2
    exit 2
}

# pane_guard: exits 2, with the right command on stderr, when this shell call of the orchestrator's chat makes a pane by
# hand for a step of the user: a pane below its own chat; a pane beside it with a command typed there in the same call; or
# a command typed in a shell beside the chat. Every other use of a pane goes on: the tabs of the lanes, the pane of an
# agent, the graph panel, a side pane. A script that the call only names is not opened: session.sh then refuses the item
pane_guard() {
    local text line w i verb dir at own="" down="" typed=() t tab
    case "$input" in *pane*) ;; *) return 0 ;; esac
    text="$(shell_text)" || return 0
    while IFS= read -r line; do
        IFS=$'\037' read -r -a w <<<"$line"
        i=0
        while [ "$i" -lt "${#w[@]}" ]; do
            case "${w[i]}" in --session | --machine | --remote | --remote-keybindings) i=$((i + 2)) ;; -*) i=$((i + 1)) ;; *) break ;; esac
        done
        [ "${w[i]:-}" = pane ] || continue
        verb="${w[i + 1]:-}" dir="" at="" i=$((i + 2))
        while [ "$i" -lt "${#w[@]}" ]; do
            case "${w[i]}" in
                --direction) dir="${w[i + 1]:-}"; i=$((i + 1)) ;;
                --direction=*) dir="${w[i]#*=}" ;;
                --pane) at="${w[i + 1]:-}"; i=$((i + 1)) ;;
                --pane=*) at="${w[i]#*=}" ;;
                --ratio | --cwd | --env | --right-click) i=$((i + 1)) ;;
                -*) ;;
                *) [ -n "$at" ] || at="${w[i]}" ;;
            esac
            i=$((i + 1))
        done
        case "$verb" in
            split)
                # with no pane it is the own one
                case "$at" in '' | "$HERDR_PANE_ID" | \$HERDR_PANE_ID | \$\{HERDR_PANE_ID*) own=1; [ "$dir" != down ] || down=1 ;; esac ;;
            run | send-text) typed+=("$at") ;;
        esac
    done < <(LC_ALL=C awk -v calls=1 -f "$HERE/src/waits.awk" <<<"$text" 2>/dev/null)
    if [ -z "$down" ]; then
        [ "${#typed[@]}" -gt 0 ] || return 0
        if [ -z "$own" ]; then
            # shellcheck source=src/userpane.sh
            . "$HERE/src/userpane.sh"
            tab="$(hx pane get "$HERDR_PANE_ID" 2>/dev/null | jq -r '.result.pane.tab_id // ""' 2>/dev/null)"
            [ -n "$tab" ] || return 0
            for t in ${typed[@]+"${typed[@]}"}; do
                case "$t" in '' | "$HERDR_PANE_ID" | *[!A-Za-z0-9:_-]*) continue ;; esac
                [ "$(hx pane get "$t" 2>/dev/null | jq -r '.result.pane.tab_id // ""' 2>/dev/null)" = "$tab" ] && [ "$(pane_state "$t")" = shell ] && own=1
            done
            [ -n "$own" ] || return 0
        fi
    fi
    # shellcheck source=src/userpane.sh
    . "$HERE/src/userpane.sh"
    printf 'STOPPED: %s. Now: bash %s add --title T --why W --does TEXT --cwd DIR --cmd C. A program that a person only watches: terminal.sh side. Another agent: a pane at the right, or a tab of its own\n' "$ONE_WAY" "$HERE/terminal.sh" >&2
    exit 2
}

# from_user AGENT [MESSAGE]: 0 when the user typed this message, or (no MESSAGE) answered the dialog. Not the
# user's: a notification of the client, the watcher's message, and what a mark of send_mark covers: the same
# text, or anything within 120 s of keys or an unknown text. A mark covers one message.
NOTICE_RE='^[[:space:]]*<(task-notification|system-reminder|agent-message|teammate-message|cross-session-message)'
from_user() {
    local f at sum
    if [ $# -gt 1 ]; then
        [ -n "${2//[[:space:]]/}" ] || return 1
        [[ ! "$2" =~ $NOTICE_RE ]] && [[ ! "$2" =~ $EVENT_MESSAGE_RE ]] || return 1
    fi
    for f in "$(sent_file "$1")" "$(sent_file "$HERDR_PANE_ID")" "$(sent_file _any)"; do
        [ -f "$f" ] || continue
        IFS=$'\t' read -r at sum < <(jq -r '[.at, .sum] | @tsv' "$f" 2>/dev/null)
        if [ $# -gt 1 ] && [ -n "$sum" ]; then [ "$sum" = "$(text_sum "$2")" ] || continue
        else [ $(($(date +%s) - ${at:-0})) -lt 120 ] || continue; fi
        rm -f "${f:?}"
        return 1
    done
    return 0
}

# tab_answer REPO LANE NODE TEXT LIVE: the user answered in this tab (lane.sh tab-answer). In the background: its
# lock and its tick must not hold the agent's turn; the time keeps a question asked after it open
tab_answer() {
    set -- env -u HERDR_GRAPH_PANEL bash "$HERE/lane.sh" tab-answer --repo "$1" --lane "$2" --node "$3" --until "$(now)" --text "$4" ${5:+--live}
    if [ -n "${HERDR_GRAPH_NO_SIGNAL:-}" ]; then "$@" >/dev/null 2>&1; else (nohup "$@" >/dev/null 2>&1 </dev/null &); fi
}

PR_URL_RE='https?://github\.com/[^/[:space:]]+/[^/[:space:]]+/pull/[0-9]+'
# closed_prs: the pull requests a shell call closed (gh pr close URL|N [-R|--repo OWNER/REPO]), as URLs;
# a bare number is of the -R repository, else of the call's folder's origin remote
closed_prs() {
    local cmd seg num nwo
    cmd="$(field '.tool_input.command // .tool_input.cmd // "" | if type == "array" then join(" ") else tostring end')"
    case "$cmd" in *"gh pr close"*) ;; *) return 0 ;; esac
    while IFS= read -r seg; do
        case "$seg" in *"gh pr close"*) ;; *) continue ;; esac
        seg="${seg#*gh pr close}"
        if grep -qE "$PR_URL_RE" <<<"$seg"; then grep -oE "$PR_URL_RE" <<<"$seg"; continue; fi
        num="$(grep -oE '(^|[[:space:]])#?[0-9]+([[:space:]]|$)' <<<"$seg" | head -1 | tr -dc '0-9')"
        [ -n "$num" ] || continue
        nwo="$(grep -oE '(-R|--repo)[= ]+[^[:space:]]+' <<<"$seg" | head -1 | sed -E 's/^(-R|--repo)[= ]+//')"
        [ -n "$nwo" ] || nwo="$(git -C "$(field '.cwd // "."')" remote get-url origin 2>/dev/null | sed -nE 's#^.*github\.com[:/]([^/]+/[^/]+)$#\1#p' | sed -E 's/\.git$//')"
        nwo="${nwo#https://github.com/}"
        case "$nwo" in */*) printf 'https://github.com/%s/pull/%s\n' "$nwo" "$num" ;; esac
    done < <(tr ';&|' '\n' <<<"$cmd")
}

# link_prs REPO LANE: each pull request an agent of the lane names on a RESULT line of its final message
# (any word: pass, pending, a follow-up round's) or closes in a shell call is attached to the lane at once
# (lane.sh pr --add, no facts needed; engine.sh own_pr makes one of its own branch its own PR, and the
# fetcher fills in the facts later). Also while the node is not running (a follow-up round)
link_prs() {
    local u urls=""
    case "$event" in
        stop) urls="$(field '.last_assistant_message // ""' | grep -E 'RESULT:' | grep -oE "$PR_URL_RE")" ;;
        tool) urls="$(closed_prs)" ;;
    esac
    for u in $urls; do
        HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" pr --repo "$1" --lane "$2" --add "$u" >/dev/null 2>&1 || true
    done
}

# masked: stdin with its secrets replaced (src/probe.sh), then cut: an argument of a program has a size limit
# (Linux: 128 KB), and a tool input can be larger. The cut leaves more than the 200 characters that are kept.
masked() { local s; s="$(probe_mask)"; printf '%s' "${s:0:2000}"; }

# action_text: the command, file or address of a tool call, in full
action_text() {
    field '.tool_input | if type == "object" then (.command // .cmd // .file_path // .notebook_path // .path // .url // .query // "") | if type == "array" then map(tostring) | join(" ") else tostring end else "" end'
}

# action_json PROTECTED: the action of a tool call: {action, ref}. action: plain words, then the command, file
# or address; ref: the tool and the same. A protected lane keeps only what kind of action it is. A text
# that cannot be read leaves the name of the tool, so that a refusal is never lost.
action_json() {
    jq -cn --arg t "$(field '.tool_name // "" | tostring | .[0:200]')" --arg d "$(action_text | masked)" --arg p "$1" '
        def cut: gsub("[\r\n\t]+"; " ") | .[0:200];
        ({bash: "Run a command", shell: "Run a command", exec_command: "Run a command", local_shell: "Run a command", unified_exec: "Run a command",
          edit: "Change a file", multiedit: "Change a file", notebookedit: "Change a file", apply_patch: "Change a file", write: "Write a file",
          read: "Read a file", grep: "Search in files", glob: "Search for files", webfetch: "Open a web page", websearch: "Search the web", web_search: "Search the web",
          external_directory: "Use a folder outside the checkout", task: "Start a subagent", agent: "Start a subagent"}[$t | ascii_downcase]
         // (if $t == "" then "Use a tool" else "Use the tool \($t)" end)) as $label
        | {action: ((if $p == "" and $d != "" then "\($label): \($d)" else $label end) | cut),
           ref: ("\(if $t == "" then "a tool" else $t end): \(if $p == "" then $d else "(protected)" end)" | cut)}' || printf '{"action":"Use a tool","ref":"a tool"}'
}

# denied_note OUT RUN PROTECTED: one more refused action into OUT. Two refusals can come at once: a lock of its own
denied_note() {
    local l="${1%.json}.lock" i=0 act sum full old
    act="$(action_json "$3")"
    # the hash is of the full text, not masked and not cut
    full="$(action_text)"; [ -n "$full" ] || full="$(field '.tool_input | tojson')"
    sum="$(printf '%s' "$full" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d" " -f1)"
    mkdir -p "${1%/*}" || return 0
    until lock_mkdir "$l"; do
        # a lock whose hook was stopped (20 s is its time limit) is taken over
        [ -z "$(find "$l" -maxdepth 0 -mmin +1 2>/dev/null)" ] || rm -rf "${l:?}"
        i=$((i + 1)); [ "$i" -lt 100 ] || return 0
        sleep 0.1
    done
    old="$(jq -c --arg r "$2" 'objects | select(.run == $r)' "$1" 2>/dev/null)" || old=""
    jq -c --arg run "$2" --arg at "$(now)" --arg sum "$sum" --arg p "$3" --arg reason "$(field '.reason // "" | tostring' | masked)" \
        --argjson old "${old:-null}" '
        ($old // {}) as $o
        # no verdict of the check: nobody judged the action
        | ($reason | test("^(Auto mode could not evaluate this action|Classifier unavailable)") | not) as $judged
        | {kind: "refused", source: "denied-hook", run: $run, at: $at, open: true, action, judged: $judged,
           # a protected lane keeps only the name of the rule, which holds no text of the lane
           reason: ($reason | gsub("[\r\n\t]+"; " ") | if $p == "" or ($judged | not) then .[0:200] else (capture("^(?<r>\\[[^\\]]{1,80}\\])").r // "") end),
           count: ((if $o.open == true then $o.count else 0 end) + 1), total: (($o.total // 0) + 1),
           sums: ((($o.sums // []) - [$sum]) + [$sum] | .[-100:])}' <<<"$act" >"$1.$$" && mv "$1.$$" "$1"
    rm -f "$1.$$"
    lock_rmdir "$l"
}

lane_hook() {
    local ref repo lane node agent file run dir out claim bg said ask act protected refused live=""
    ref="$(cat "$panes/$key.lane" 2>/dev/null)"
    repo="$(jq -r .repo <<<"$ref")" lane="$(jq -r .lane <<<"$ref")" node="$(jq -r .node <<<"$ref")" agent="$(jq -r .agent <<<"$ref")"
    file="$(lane_file "$repo" "$lane")"
    [ -f "$file" ] || return 0
    case "$event" in stop | tool) link_prs "$repo" "$lane" ;; esac
    [ "$event" != tool ] || return 0
    # only while the node still runs with this agent; the claim belongs to its current run
    run="$(read_json "$file" | jq -r --arg n "$node" --arg a "$agent" '.nodes[$n] | select((.status == "running" or .status == "blocked") and .agent == $a) | .run // ""')"
    [ -n "$run" ] || return 0
    dir="$(lane_dir "$repo")"
    out="$(claim_file "$dir" "$lane" "$node")"
    jq -e . >/dev/null 2>&1 <<<"$input" || return 0
    refused="${out%.json}.refused.json"
    protected=""
    case "$event" in permission | denied)
        # the mask of secrets (probe_mask)
        # shellcheck source=src/probe.sh
        . "$HERE/src/probe.sh"
        protected="$(read_json "$file" | jq -r '(.data.tags // []) | join(",")')" ;; esac
    case "$event" in
        denied)
            denied_note "$refused" "$run" "$protected"
            signal
            return 0 ;;
        stop)
            claim="$(message_claim "$node" "$(field '.last_assistant_message // ""')")" || return 0
            bg="$(field '((.background_tasks // []) | length) + ((.session_crons // []) | length)')"
            claim="$(jq -c --argjson bg "${bg:-0}" '.background = $bg | if .kind == "none" and $bg > 0 then .kind = "busy" else . end | .source = "stop-hook"' <<<"$claim")"
            # a question without files: what report.sh kept for this run still counts. The message repeats that
            # ask: its files. A RESULT question line with no ask (the agent wrote it before its last command):
            # its ask and files, else those on the screen. Another ask takes nothing.
            if jq -e '.result == "question" and (.files // []) == []' >/dev/null 2>&1 <<<"$claim"; then
                ask="$(jq -r '.ask // ""' <<<"$claim")"
                said="$(jq -c --arg r "$run" 'select(.run == $r and .result == "question" and (.ask // "") != "") | {ask} + (if .files then {files} else {} end)' "$out" 2>/dev/null)"
                if [ -z "$ask" ]; then
                    [ -n "$said" ] || said="$(screen_ask "$(screen_of "$agent")")"
                elif [ -n "$said" ] && same_ask "$ask" "$(jq -r .ask <<<"$said")"; then
                    # the longer one: report.sh gave it with its options and numbers
                    said="$(jq -c --arg a "$ask" 'if (.ask | length) > ($a | length) then . else del(.ask) end' <<<"$said")"
                else said=""; fi
                [ -z "$said" ] || claim="$(jq -c --argjson s "$said" '. + $s' <<<"$claim")"
            fi
            claim="$(claim_words "$claim" "$(read_json "$file")")" ;;
        prompt)
            ! jq -e '.kind == "question" or .result == "question"' "$out" >/dev/null 2>&1 || live=1
            rm -f "$out"
            # the refusals of the turn before are over; their hashes stay
            if [ -f "$refused" ]; then
                jq -c --arg at "$(now)" '.open = false | .over_at = $at' "$refused" >"$refused.$$" && mv "$refused.$$" "$refused"
                rm -f "$refused.$$"
            fi
            ask="$(field '.prompt // ""')"
            ! from_user "$agent" "$ask" || tab_answer "$repo" "$lane" "$node" "${ask:0:1000}" "$live"
            signal
            return 0 ;;
        ask)
            question_tool || return 0
            claim="$(field "$ASK_WORDS_JQ"'{kind: "question", source: "ask-hook", ref: ([.tool_input.questions[]? | .question + " [" + ([.options[]?.label] | join(" | ")) + "]"] | number_asks | gsub("[\r\n\t]+"; " "))} | tojson')" ;;
        ask-done)
            [ "$(jq -r '.source // ""' "$out" 2>/dev/null)" != ask-hook ] || { rm -f "$out"; live=1; }
            # the answers of the dialog, as words; a dialog that ended with none (dismissed, timed out) is no answer
            ask="$(field '(.tool_response // .tool_output // null) | (if type == "string" then (fromjson? // .) else . end)
                | if type == "object" and has("answers") then [.answers | .. | strings | select(test("\\S"))] | join("; ") else "" end')"
            [ -z "$ask" ] || ! from_user "$agent" || tab_answer "$repo" "$lane" "$node" "${ask:0:1000}" "$live"
            signal
            return 0 ;;
        permission)
            # the question dialog asks permission too: its question claim says more
            ! question_tool || return 0
            act="$(action_json "$protected")"
            claim="$(jq -c '{kind: "permission", source: "permission-hook", ref, action}' <<<"$act")" ;;
        stop-failure)
            claim="$(field '{kind: "failure", source: "stop-failure-hook", ref: ((.error // .error_type // .reason // "unknown error") | if type == "string" then . else tojson end | gsub("[\r\n\t]+"; " ") | .[0:200])} | tojson')" ;;
        *) return 0 ;;
    esac
    [ -n "$claim" ] || return 0
    mkdir -p "$(dirname "$out")" || return 0
    jq -c --arg run "$run" --arg at "$(now)" --arg sid "$(field '.session_id // ""')" '. + {run: $run, at: $at, session_id: $sid}' <<<"$claim" >"$out.$$" &&
        mv "$out.$$" "$out"
    signal
}

# The open questions of this session's lanes that were never put to the user.
unasked() { # session
    local name root lane id d f list="" asks=()
    # the lane files first: only a repository with such a question needs its view, which holds every
    # closed lane too
    while IFS= read -r root; do
        d="$(lane_dir "$root" 2>/dev/null)" || continue
        for f in "$d"/*.yaml; do
            [ -f "$f" ] || continue
            read_json "$f" 2>/dev/null | jq -e 'any(.questions[]?; .asked_at == null and .answer == null)' >/dev/null 2>&1 || continue
            asks+=(--repo "$root")
            break
        done
    done < <(lane_repos)
    [ ${#asks[@]} -gt 0 ] || return 0
    name="$(session_json "$1" | jq -r --arg s "$1" 'if (.orchestrator // "") != "" then .orchestrator else $s end')"
    # the view may still lag a lane.sh asked that just ran (its tick waits behind another tick's
    # lock): each question it gives is checked in the lane file, which lane.sh writes at once
    while IFS=$'\t' read -r root lane id; do
        [ -n "$id" ] || continue
        d="$(lane_dir "$root" 2>/dev/null)" || continue
        yq -e "(has(\"questions\") | not) or (.questions | any_c(.id == $id and .asked_at == null and .answer == null))" "$d/$lane.yaml" >/dev/null 2>&1 || continue
        list="${list:+$list, }$lane #$id"
    done < <(bash "$HERE/status.sh" --json --no-gh --cached ${asks[@]+"${asks[@]}"} 2>/dev/null |
        jq -r --arg o "$name" '.[] | select(.owner == $o and .section != "closed") | .root as $r | .lane as $l | (.questions // [])[] | select(.asked_at == null) | [$r, $l, (.id | tostring)] | @tsv')
    printf '%s\n' "$list"
}

# afk_context SESSION: while AFK is on, the text for a message that is not the watcher's
afk_context() {
    local session="$1"
    [[ ! "$(field '.prompt // ""')" =~ $EVENT_MESSAGE_RE ]] || return 0
    [ "$(afk_json "$session" | jq -r .state)" = on ] || return 0
    # [turn off] on the AFK card: the user's own click, the same as the afk off command
    if [[ "$(field '.prompt // ""')" =~ $PANEL_AFK_OFF_RE ]]; then
        printf '%s\n' 'herdr-graph: this message is the user pressing [turn off] on the AFK card of the graph panel: the user is back. Do what /herdr-graph-engineering:afk off does now: session.sh afk off, show decide.sh digest, run decide.sh seen, then ask each open NEEDS YOU item once (the settings skill, afk, When the user is back).'
        return 0
    fi
    # a close or a done confirmed in the graph panel: the confirm was the user's yes
    if [[ "$(field '.prompt // ""')" =~ $PANEL_CONFIRMED_RE ]]; then
        printf '%s\n' 'herdr-graph: AFK is on, and this message is a close (or a done) the user confirmed in the graph panel: the panel confirm is the yes. Run it now (engine.sh close --yes, or dispose.sh --yes), open no question dialog. '"$(afk_stays)"
        return 0
    fi
    # a click in the graph panel ([start], an answer, an older panel's close): the user is here for that one item
    if [[ "$(field '.prompt // ""')" =~ $PANEL_CLICK_RE ]]; then
        printf '%s\n' 'herdr-graph: AFK is on, and this message is a click in the graph panel: the user is here for this one item. Open ONE question dialog for it (AskUserQuestion, or the question tool of your client; without one, a numbered block), with a preview for each option, recommended first. An answer typed in the panel is already the answer: record it, and open the dialog only when it does not settle the item. Record the answer at once. '"$(afk_stays)"' Open no other dialog.'
        return 0
    fi
    printf '%s\n' 'herdr-graph: AFK is on: nobody is here. Do what the message asks. Decide each question now: take the recommended option, record it (decide.sh add), go on. Open no dialog, and never make a decision an item. Only what the user must do (access, money, secret, final or limit: references/needs-person.md) goes under NEEDS YOU, with --person REASON (lane.sh ask, session.sh add --list needs): it waits there for the user, and you work around it. Only /herdr-graph-engineering:afk off turns AFK off.'
}

orchestrator_hook() {
    local session list how
    session="$(cat "$panes/$key.orch" 2>/dev/null)"
    [ -n "$session" ] || return 0
    # the session records the version of the plugin whose hooks run in this chat (session.sh stamp)
    [ "$(session_json "$session" | jq -r '.plugin_version // ""')" = "$(plugin_version)" ] ||
        bash "$HERE/session.sh" stamp --session "$session" >/dev/null 2>&1
    case "$event" in
        stop)
            [ "$(field '.stop_hook_active // false')" != true ] || return 0
            [ "$(afk_json "$session" | jq -r .state)" != on ] || return 0
            list="$(unasked "$session")"
            [ -n "$list" ] || return 0
            # The reason goes back into the chat at every stop an item waits, so it names the form
            # once and points at the rules that hold it: references/auto-ask.md.
            how="one question dialog; without a question tool, a numbered block that ends your turn"
            ! autoask_active "$session" || how="one question dialog (AskUserQuestion, or the client's question tool); the rules: references/auto-ask.md"
            jq -cn --arg r "herdr-graph: only the user can settle these, and nobody put them to the user yet: $list. Put each to the user now ($how), after recording it with lane.sh asked --lane L --id N." \
                '{decision: "block", reason: $r}' ;;
        prompt)
            list="$(afk_context "$session")"
            if chat_rules_due "$session"; then
                bash "$HERE/session.sh" chat-rules given --session "$session" >/dev/null 2>&1
                list="$(chat_rules_text)${list:+$'\n\n'$list}"
            fi
            [ -z "$list" ] ||
                jq -cn --arg c "$list" '{hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: $c}}' ;;
    esac
}

if [ "$event" = send ]; then
    # the wait check first: a denied call sends nothing
    if [ -f "$panes/$key.orch" ]; then
        wait_guard "$(cat "$panes/$key.orch")" "${2:-}" "${3:-}"
        pane_guard
    fi
    server_guard
    case "$input" in *herdr*) send_hook >/dev/null 2>&1 ;; esac
elif [ -f "$panes/$key.orch" ]; then
    orchestrator_hook 2>/dev/null
elif [ -f "$panes/$key.lane" ]; then
    lane_hook >/dev/null 2>&1
fi
exit 0
