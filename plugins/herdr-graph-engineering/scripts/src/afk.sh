#!/usr/bin/env bash
# src/afk.sh -- sourced by the scripts one level up after common.sh; not run by itself.
# Reads the session's AFK and auto-merge state (session.sh writes it). Everything that cannot be
# read counts as off: AFK and auto-merge only ever come from their commands.
# shellcheck disable=SC2016

# pane_session PANE: the session that lives in a pane; 1 when none. The pane's binding decides
# (panes/<pane>.orch, src/panes.sh pane_orch_set): the file of an older session can still name the pane.
# With no binding, or one to a session with no file, the first session file that names the pane.
pane_session() {
    local f s=""
    { read -r s <"$(state_root)/panes/${1//[^A-Za-z0-9]/_}.orch"; } 2>/dev/null
    [ -z "$s" ] || [ ! -f "$(session_dir)/$s.yaml" ] || { printf '%s\n' "$s"; return 0; }
    for f in "$(session_dir)"/*.yaml; do
        [ -f "$f" ] || continue
        [ "$(yq -r '.pane // ""' "$f" 2>/dev/null)" != "$1" ] || { path_base "$f" .yaml; return 0; }
    done
    return 1
}

# The session of this chat: the one whose pane is $HERDR_PANE_ID, else "graph".
default_session() {
    [ -n "${HERDR_PANE_ID:-}" ] && pane_session "$HERDR_PANE_ID" || echo graph
}

# session_bound SESSION PANE: 0 when the binding of the pane that the session file names is this session
session_bound() {
    local s=""
    [ -n "$2" ] && { read -r s <"$(state_root)/panes/${2//[^A-Za-z0-9]/_}.orch"; } 2>/dev/null
    [ "$s" = "$1" ]
}

session_json() { # session -> its file as JSON, {} when there is none
    local f
    f="$(session_dir)/$1.yaml"
    { [ -f "$f" ] && read_json "$f" 2>/dev/null; } || echo '{}'
}

# A Herdr restart can move the orchestrator to another pane. When exactly one live agent has the
# session's orchestrator name and no other session records its pane, that pane becomes the
# session's, as start.sh records it (session.sh set --key pane, which moves the pane index too).
session_rebind() { # session, herdr agent list JSON -> the agent's JSON
    local name agent pane f
    name="$(session_json "$1" | jq -r --arg s "$1" 'if (.orchestrator // "") != "" then .orchestrator else $s end')"
    agent="$(jq -ce --arg n "$name" '[.result.agents[]? | select(.name == $n)] | if length == 1 then .[0] else empty end' <<<"$2" 2>/dev/null)" || return 1
    pane="$(jq -r '.pane_id // ""' <<<"$agent")"
    [ -n "$pane" ] || return 1
    for f in "$(session_dir)"/*.yaml; do
        [ -f "$f" ] && [ "$(path_base "$f" .yaml)" != "$1" ] && [ "$(yq -r '.pane // ""' "$f" 2>/dev/null)" = "$pane" ] && return 1
    done
    # shellcheck disable=SC2153  # HERE is right: the script that sources this file sets it; "here" is a local of another file
    bash "$HERE/session.sh" set --session "$1" --key pane --value "$pane" >/dev/null 2>&1 || return 1
    printf '%s\n' "$agent"
}

# The AFK object while AFK is on and its time limit has not passed, else {"state":"off"}.
afk_json() { # session
    session_json "$1" | jq -c --arg now "$(now)" '(.afk // {}) as $a
        | if $a.state == "on" and (($a.until // "") == "" or $now < $a.until) then $a else {state: "off"} end'
}

afk_line() { # session -> one line for people
    afk_json "$1" | jq -r 'if .state != "on" then "AFK off" else
        "AFK on, until \(if (.until // "") == "" then "you return" else .until end) (since \(.since))" end'
}

# The line every AFK context ends with: only the user's own command turns AFK off.
afk_stays() { printf '%s' 'AFK stays on: do not turn it off, and do not ask whether the user is away.'; }

# A toggle with a lane scope (automerge, autodone, autoclose, autoopenplans, autoopenfiles):
# "on (lane|repository|session)", "off (...)" or "off": the narrowest setting wins.
toggle_state() { # key, session, repo root, lane
    local entry root="$3"
    entry="$(repo_entry "$3" 2>/dev/null)" && root="${entry#*$'\t'}"
    session_json "$2" | jq -r --arg k "$1" --arg r "$root" --arg l "$4" '(.[$k] // {}) as $a
        | if $l != "" and ($a.lanes[$r + "|" + $l] // "") != "" then "\($a.lanes[$r + "|" + $l]) (lane)"
          elif ($a.repos[$r] // "") != "" then "\($a.repos[$r]) (repository)"
          elif ($a.session // "") == "on" then "on (session)"
          else "off" end'
}

# setting_state NAME SESSION REPO LANE: a session setting (toggle_state), and below every session
# level the committed repository file for the keys it may hold (repo_setting)
setting_state() {
    local v
    [ "$1" != closeonmerge ] || { closeonmerge_state "$2" "$3" "$4"; return 0; }
    [ "$1" != prune ] || { prune_state "$2" "$3" "$4"; return 0; }
    [ "$1" != autoopenfiles ] || { autoopenfiles_state "$2" "$3" "$4"; return 0; }
    [ "$1" != gates ] || { gates_state "$2" "$3" "$4"; return 0; }
    v="$(toggle_state "$1" "$2" "$3" "$4")"
    if [ "$v" = off ] && [ -n "$3" ] && ! session_json "$2" | jq -e --arg k "$1" '(.[$k].session // "") == "off"' >/dev/null 2>&1; then
        [ "$(repo_setting "$1" "$3" 2>/dev/null)" != on ] || v="on (repository file)"
    fi
    printf '%s\n' "$v"
}

# close-on-merge (on by default): "off (lane|repository|session)" only from the
# user's command, "off (user)" from HERDR_GRAPH_CLOSE_ON_MERGE=off, else "on (...)" or "on (default)".
closeonmerge_state() { # session, repo root, lane
    local v
    v="$(toggle_state closeonmerge "$1" "$2" "$3")"
    case "$v" in "on "* | "off "*) printf '%s\n' "$v"; return 0 ;; esac
    if session_json "$1" | jq -e '(.closeonmerge.session // "") == "off"' >/dev/null 2>&1; then echo "off (session)"
    elif [ "${HERDR_GRAPH_CLOSE_ON_MERGE:-}" = off ]; then echo "off (user)"
    else echo "on (default)"; fi
}

# prune (a lane's superseded, finished agents are disposed of while it runs; prune.sh): on by
# default like close-on-merge; HERDR_GRAPH_PRUNE=off turns the default off.
prune_state() { # session, repo root, lane
    local v
    v="$(toggle_state prune "$1" "$2" "$3")"
    case "$v" in "on "* | "off "*) printf '%s\n' "$v"; return 0 ;; esac
    if session_json "$1" | jq -e '(.prune.session // "") == "off"' >/dev/null 2>&1; then echo "off (session)"
    elif [ "${HERDR_GRAPH_PRUNE:-}" = off ]; then echo "off (user)"
    else echo "on (default)"; fi
}

# auto-open-files (open-files.sh show opens the files a question is about before its dialog): on by
# default like prune, because a question about a file nobody saw cannot be answered;
# HERDR_GRAPH_AUTO_OPEN_FILES=off turns the default off.
autoopenfiles_state() { # session, repo root, lane
    local v
    v="$(toggle_state autoopenfiles "$1" "$2" "$3")"
    case "$v" in "on "* | "off "*) printf '%s\n' "$v"; return 0 ;; esac
    if session_json "$1" | jq -e '(.autoopenfiles.session // "") == "off"' >/dev/null 2>&1; then echo "off (session)"
    elif [ "${HERDR_GRAPH_AUTO_OPEN_FILES:-}" = off ]; then echo "off (user)"
    else echo "on (default)"; fi
}

# gates (each ready gate node runs; off: the engine records it skipped by the setting, "gates off",
# and merge.sh counts that skip as passed): on by default; only the user's command turns it off.
gates_state() { # session, repo root, lane
    local v
    v="$(toggle_state gates "$1" "$2" "$3")"
    case "$v" in "on "* | "off "*) printf '%s\n' "$v"; return 0 ;; esac
    if session_json "$1" | jq -e '(.gates.session // "") == "off"' >/dev/null 2>&1; then echo "off (session)"
    else echo "on (default)"; fi
}

automerge_state() { # session, repo root, lane
    toggle_state automerge "$@"
}

# finish_owner SESSION ROOT LANE LANE-JSON: who moves a merged or done lane on, one line:
# "engine <why>" when the engine does it by itself (close-on-merge, auto-done, auto-close, or the work
# planned after the merge), else "user <why>"; nothing for a lane in another state. The same rule as
# the merged and done steps of engine.sh act. The settings say only who may finish it: a stop the
# lane file shows (agent entries not confirmed, review findings not forwarded, a close that stopped or
# its open question) is the user's, and so is a lane still there FINISH_GRACE seconds after it
# entered the state (a stop the lane file cannot show: a busy agent, feedback due). It reads the lane
# file JSON and the settings only: no gh call, no dispose.sh. Needs STATE_JQ and DONE_JQ (state.sh, done.sh).
# A fifth argument "settings" answers from the settings, the pause and the lane kind only, before the
# stop checks: the merged and done steps of engine.sh act on it (each stop has its own line there).
FINISH_GRACE=600
finish_owner() {
    local sess="$1" r="$2" n="$3" st paused pattern pend pr planned settled report unconf fwd stopped age running entry why="" v
    IFS=$'\x1f' read -r st paused pattern pend pr planned settled report unconf fwd stopped age running entry < <(jq -r --argjson now "$(date +%s)" "$STATE_JQ$DONE_JQ"'
        . as $l
        | [(.state // ""), (if .paused == null then "" else "paused" end), (.pattern // ""),
           ([(.graph // {}) | to_entries[] | select(.value.after_merge == true and (($l.nodes[.key].status // "waiting") | IN("done", "skipped") | not))] | length | tostring),
           (if (.facts.pr.url // "") == "" then "-" elif own_pr_open then "open" else "pr" end),
           ((try (after_merge_lines | length) catch 0) | tostring),
           (if (try settled catch false) then "settled" else "-" end),
           (if ((.done // []) | length) > 0 and all((.done // [])[]; . == "report") and ((.pr // "") + (.facts.pr.url // "")) == "" then "report" else "-" end),
           (if any((.owned // [])[]; .kind == "agent" and ((.status // "") | IN("creating", "unconfirmed"))) then "unconfirmed" else "-" end),
           (if (.forwarded // "") == "" then "-" else "forwarded" end),
           (if any((.notes // [])[]; (.text // "") | startswith("the close you said yes to"))
               or any((.questions // [])[]; .kind == "close" and (.withdrawn // false) != true and .answer == null) then "stopped" else "-" end),
           ((.state_since // "") | (try fromdateiso8601 catch null) | if . == null then "-" else ($now - .) | floor | tostring end),
           ([(.nodes // {}) | to_entries[] | select((.value.status // "") | IN("running", "starting", "blocked")) | .key | select($l.graph[.].after_merge != true)][0] // "-"),
           (if (entry_hold | length) > 0 then "entry" else "-" end)]
        | map(if . == "" then "-" else . end) | join("\u001f")' <<<"$4" 2>/dev/null)
    # no line from the read (a jq error on an odd lane file): never taken for a pause or a setting
    [ -n "$st" ] || { echo "user lane file unreadable"; return 0; }
    [ "$paused" = - ] || { echo "user paused"; return 0; }
    # a node that runs (re-opened work, references/rework.md): never closed or released under it
    case "$st" in merged | done) [ "$running" = - ] || { echo "engine node $running runs"; return 0; } ;; esac
    case "$st" in
    merged)
        # a node marked after_merge runs first (the engine starts it; its fail is decided)
        [ "$pend" = 0 ] || { echo "engine after-merge work"; return 0; }
        # an after-merge criterion not met: the engine holds the lane until it is met (lane.sh done-extra --met)
        [ "$entry" = - ] || { echo "engine after-merge entry open"; return 0; }
        v="$(closeonmerge_state "$sess" "$r" "$n")"
        if [ "${v%% *}" = on ] && [ "$planned" = 0 ] && [ "$pr" != - ]; then why="close-on-merge ${v#on }"
        else v="$(toggle_state autodone "$sess" "$r" "$n")"; [ "${v%% *}" != on ] || why="auto-done ${v#on }"; fi
        [ -n "$why" ] || { echo "user auto-done off"; return 0; } ;;
    done)
        case "$pattern" in investigate | monitor | ingest) echo "user $pattern lane"; return 0 ;; esac
        [ "$report" = - ] || { echo "user report lane"; return 0; }
        # an open pull request: the lane never closes by itself, the user merges it or keeps it
        [ "$pr" != open ] || { echo "user its pull request is open"; return 0; }
        v="$(closeonmerge_state "$sess" "$r" "$n")"
        if [ "${v%% *}" = on ] && [ "$settled" = settled ] && [ "$planned" = 0 ]; then why="close-on-merge ${v#on }"
        else v="$(toggle_state autoclose "$sess" "$r" "$n")"; [ "${v%% *}" != on ] || why="auto-close ${v#on }"; fi
        [ -n "$why" ] || { echo "user auto-close off"; return 0; }
        # an after-merge criterion not met: no setting closes the lane
        [ "$entry" = - ] || { echo "user $why, but after-merge entry open"; return 0; } ;;
    *) return 0 ;;
    esac
    [ "${5:-}" != settings ] || { echo "engine $why"; return 0; }
    # the engine stopped: it waits for the user whatever the settings say
    [ "$unconf" = - ] || { echo "user $why, but agent entries not confirmed"; return 0; }
    if [ "$st" = "done" ] && { [ "$pattern" = review ] || [ "$pattern" = review-stack ]; } && [ "$fwd" = - ]; then echo "user $why, but findings not forwarded"; return 0; fi
    [ "$stopped" = - ] || { echo "user $why, but close stopped"; return 0; }
    if [ "$age" != - ] && [ "$age" -gt "${HERDR_GRAPH_FINISH_GRACE:-$FINISH_GRACE}" ]; then
        if [ "$age" -ge 86400 ]; then v="$((age / 86400))d"; elif [ "$age" -ge 3600 ]; then v="$((age / 3600))h"; else v="$((age / 60))m"; fi
        echo "user $why, but waits since $v: the engine did not finish it"; return 0
    fi
    echo "engine $why"
}

# The session whose toggles govern a lane: the one given, else its owner's, else the default. When
# several session files have the owner's name, the one bound to its pane (session_bound), else the first.
# After lane_session_cache (a tick, once) it answers from memory, in this shell and its subshells.
lane_session() { # session or "", lane owner
    local f name rest orch pane first=""
    [ -z "$1" ] || { printf '%s\n' "$1"; return 0; }
    if [ -n "$LS_CACHE_DIR" ] && [ "$LS_CACHE_DIR" = "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/sessions" ]; then
        case "$LS_CACHE" in
            (*$'\n'"$2"$'\t'*) [ -z "$2" ] || { rest="${LS_CACHE#*$'\n'"$2"$'\t'}"; printf '%s\n' "${rest%%$'\n'*}"; return 0; } ;;
        esac
        printf '%s\n' "$LS_CACHE_DEF"
        return 0
    fi
    for f in "$(session_dir)"/*.yaml; do
        [ -n "$2" ] && [ -f "$f" ] || continue
        name="$(path_base "$f" .yaml)"
        IFS=$'\x1f' read -r orch pane < <(session_json "$name" | jq -r --arg s "$name" '[(if (.orchestrator // "") != "" then .orchestrator else $s end), .pane // ""] | join("\u001f")')
        [ "$orch" = "$2" ] || continue
        ! session_bound "$name" "$pane" || { printf '%s\n' "$name"; return 0; }
        first="${first:-$name}"
    done
    if [ -n "$first" ]; then printf '%s\n' "$first"; else default_session; fi
}

# lane_session_cache: each session's orchestrator name, read once (a tick calls lane_session for
# every lane, several times; before, each call read every session file with a jq of its own). Lines
# "orchestrator TAB session", the bound sessions first, each in file order, so the first match is lane_session's; the default too.
# A name with a tab or a newline in it leaves the cache off (lane_session then reads the files).
LS_CACHE="" LS_CACHE_DIR="" LS_CACHE_DEF=""
lane_session_cache() {
    local f name orch pane dir lines="" bound=$'\n'
    LS_CACHE_DIR=""
    dir="$(session_dir)"
    for f in "$dir"/*.yaml; do
        [ -f "$f" ] || continue
        name="${f##*/}"; name="${name%.yaml}"
        orch="$(session_json "$name" | jq -r --arg s "$name" '(if (.orchestrator // "") != "" then .orchestrator else $s end) + "\u001f" + (.pane // "")')"
        pane="${orch##*$'\x1f'}" orch="${orch%$'\x1f'*}"
        case "$name$orch" in (*$'\t'* | *$'\n'*) return 0 ;; esac
        if session_bound "$name" "$pane"; then bound="$bound$orch"$'\t'"$name"$'\n'; else lines="$lines$orch"$'\t'"$name"$'\n'; fi
    done
    LS_CACHE="$bound$lines" LS_CACHE_DEF="$(default_session)" LS_CACHE_DIR="$dir"
}

# auto-update, the same shape without lanes: "on (repository|session)", "off (repository)" or "off".
autoupdate_state() { # session, repo root or ""
    local entry root="$2"
    [ -z "$2" ] || ! entry="$(repo_entry "$2" 2>/dev/null)" || root="${entry#*$'\t'}"
    session_json "$1" | jq -r --arg r "$root" '(.autoupdate // {}) as $a
        | if ($a.repos[$r] // "") != "" then "\($a.repos[$r]) (repository)"
          elif ($a.session // "") == "on" then "on (session)"
          else "off" end'
}

# posting: a poster node needs this node, directly or through others, so its yes would post on a pull request
# that the lane does not own: a person's yes (final), or "do not post".
# shellcheck disable=SC2016,SC2034
# A post step (a poster that needs a reviewer directly, src/state.sh post_of) posts a lane's own
# review rounds and needs no human node: it makes no human node a posting one.
HUMAN_JQ='
    def post_step($g; $n): ($g[$n].agent // "") == "poster" and any(($g[$n].needs // [])[]; ($g[.].agent // "") == "reviewer");
    def posting($g; $n):
        def up($m): ($g[$m].needs // [])[] | ., up(.);
        any($g | to_entries[] | select(.value.agent == "poster") | select(post_step($g; .key) | not) | up(.key); . == $n);
'

# auto-ask (on by default; session scope only): while AFK is off, each new NEEDS YOU item reaches the
# orchestrator as an event that says to put it to the user at once (references/auto-ask.md).
# "on (session)" or "off (session)" from the user's command, "off (user)" from HERDR_GRAPH_AUTO_ASK=off,
# else "on (default)".
autoask_state() { # session
    case "$(session_json "$1" | jq -r '.autoask // ""')" in
        on) echo "on (session)" ;;
        off) echo "off (session)" ;;
        *) if [ "${HERDR_GRAPH_AUTO_ASK:-}" = off ]; then echo "off (user)"; else echo "on (default)"; fi ;;
    esac
}

# Whether auto-ask acts now: it is on and AFK is off (with AFK on, the AFK rules decide).
autoask_active() { # session
    case "$(autoask_state "$1")" in on*) ;; *) return 1 ;; esac
    [ "$(afk_json "$1" | jq -r .state)" != on ]
}

# gate-policy: what must pass locally and on GitHub (src/gatepolicy.sh)
# shellcheck source-path=SCRIPTDIR source=gatepolicy.sh
. "${BASH_SOURCE[0]%/*}/gatepolicy.sh"
# artifact-proofs: proof attached to pull requests (src/artifactproofs.sh)
# shellcheck source-path=SCRIPTDIR source=artifactproofs.sh
. "${BASH_SOURCE[0]%/*}/artifactproofs.sh"
# auto-resolve-conflicts: a conflicting pull request goes back to its implementer (src/autoresolve.sh)
# shellcheck source-path=SCRIPTDIR source=autoresolve.sh
. "${BASH_SOURCE[0]%/*}/autoresolve.sh"

# the session monitor (off by default; session scope only): one monitor lane per orchestrator
# session that watches every open lane and the host health (session-monitor.sh). "on (session)" or
# "off (session)" from the user's command, else "off (default)".
sessionmonitor_state() { # session
    case "$(session_json "$1" | jq -r '.sessionmonitor // ""')" in
        on) echo "on (session)" ;;
        off) echo "off (session)" ;;
        *) echo "off (default)" ;;
    esac
}

# closed-keep: at most N CLOSED lanes per repository; the engine clears the oldest (lane.sh
# clear-closed --keep N). Two stable files, no session and no lane owner, so every tick, view and
# status reads the same value: the repository's (<lane folder>/closed-keep), else the user default
# (${XDG_STATE_HOME:-~/.local/state}/herdr-graph/closed-keep), else all (the default: nothing cleared).
# A value is all or a whole number from 1 to 10000; anything else in a file is not read.
closedkeep_user_file() { printf '%s/herdr-graph/closed-keep\n' "${XDG_STATE_HOME:-$HOME/.local/state}"; }
closedkeep_valid() { # value: 0 for all or 1..10000
    case "$1" in
        all) return 0 ;;
        '' | *[!0-9]* | 0*) return 1 ;;
    esac
    [ "${#1}" -le 5 ] && [ "$1" -ge 1 ] && [ "$1" -le 10000 ]
}
closedkeep_state() { # repo root -> "<value>\t<from>": from is repository, user default or default
    local d v
    d="$(lane_dir "$1" 2>/dev/null)" && { read -r v <"$d/closed-keep"; } 2>/dev/null && closedkeep_valid "$v" &&
        { printf '%s\trepository\n' "$v"; return 0; }
    { read -r v <"$(closedkeep_user_file)"; } 2>/dev/null && closedkeep_valid "$v" &&
        { printf '%s\tuser default\n' "$v"; return 0; }
    printf 'all\tdefault\n'
}
