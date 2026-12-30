#!/usr/bin/env bash
# src/agentcmd.sh -- sourced by the scripts one level up after common.sh; not run by itself.
# The registered agent commands of this computer: a name (claude-unsloth) that runs a command of the
# user's own with the CLI schema of a built-in kind (claude). kind.sh register, unregister and
# commands write and show them; engine.sh start, reopen.sh and restore.sh run them.
# The file is ${XDG_CONFIG_HOME:-~/.config}/herdr-graph/agent-commands.json, per user and per
# computer, never in a repository: {"version": 1, "commands": {NAME: {"schema": KIND, "command": C}}}.
# It holds names only: no arguments, no environment, no secret.

# shellcheck disable=SC2034  # read by kind.sh
AGENTCMD_SCHEMAS="claude codex opencode"
agentcmd_file() { printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph/agent-commands.json"; }

# agentcmd_json: the commands as one JSON object; 1 when the file is there and cannot be read
agentcmd_json() {
    local f; f="$(agentcmd_file)"
    [ -f "$f" ] || { printf '{}\n'; return 0; }
    jq -ce '.commands | objects' "$f" 2>/dev/null
}
agentcmd_names() { agentcmd_json | jq -r 'keys[]'; }
agentcmd_get() { agentcmd_json | jq -r --arg n "$1" --arg k "$2" '.[$n][$k] // empty'; } # NAME schema|command
# agentcmd_ok COMMAND: a plain executable name or an absolute path, never arguments or shell characters
agentcmd_ok() { [[ "$1" =~ ^(/[A-Za-z0-9_.+@/-]+|[A-Za-z0-9_][A-Za-z0-9_.+-]*)$ ]]; }

# agentcmd_run NAME: what a pane runs for a registered NAME (its full path); 1 when NAME is not
# registered or its command is no executable here
agentcmd_run() {
    local c p
    c="$(agentcmd_get "$1" command)"
    [ -n "$c" ] && agentcmd_ok "$c" && p="$(type -P -- "$c")" && [ -n "$p" ] || return 1
    # a folder with a space or another special character: the plain name, which the pane's PATH finds
    if agentcmd_ok "$p"; then printf '%s\n' "$p"; else printf '%s\n' "$c"; fi
}
# agentcmd_installed KIND: a built-in kind on PATH, or a registered name whose command is
agentcmd_installed() {
    if [ -n "$(agentcmd_get "$1" schema)" ]; then agentcmd_run "$1" >/dev/null; else command -v "$1" >/dev/null 2>&1; fi
}

# agentcmd_pane PANE NAME KIND [SECONDS]: makes the shell of PANE run the command of NAME where Herdr types
# KIND's executable. `herdr agent start --kind claude` types "claude ..." into the pane's shell:
# an alias there wins over PATH and over the user's own alias, in bash, zsh and fish. The command's own
# call of claude (a wrapper script) does not see it. It waits until the shell says that the alias
# is set, so the plain executable never starts in its place. 1 with a reason on stdout otherwise.
# PANE is the pane of a lane's agent, which the engine made for it, and the alias is part of the agent's
# start: it is no second way to a pane for a step of the user (terminal.sh add, setup.sh open).
agentcmd_pane() {
    local run schema deadline=$((SECONDS + ${4:-30})) out
    schema="$(agentcmd_get "$2" schema)"
    run="$(agentcmd_run "$2")" && [ -n "$schema" ] || { agentcmd_missing "$2"; return 1; }
    # registered again with another schema since the agent ran: the alias would name another client
    [ "$schema" = "$3" ] || { printf '%s is registered with schema %s, and this agent is %s\n' "$2" "$schema" "$3"; return 1; }
    out="$(hx pane run "$1" "alias $schema=$run && printf 'agent command %s\\n' ready" 2>&1)" || { printf 'herdr pane run: %s\n' "$(head -1 <<<"$out")"; return 1; }
    until hx pane wait-output "$1" --regex 'agent command ready' --timeout 2000 >/dev/null 2>&1; do
        [ "$SECONDS" -lt "$deadline" ] || { printf 'the shell of pane %s did not take the command %s\n' "$1" "$2"; return 1; }
        sleep 0.2
    done
}
# agentcmd_missing NAME: why NAME cannot run here
agentcmd_missing() {
    local s c
    s="$(agentcmd_get "$1" schema)" c="$(agentcmd_get "$1" command)"
    if [ -n "$s" ]; then printf 'NOT INSTALLED: %s is registered (schema %s), but its command %s is no executable on this computer (a shell alias does not count: make it a script on PATH)\n' "$1" "$s" "$c"
    else printf 'NOT INSTALLED: %s is not a registered command on this computer (kind.sh register %s --schema claude|codex|opencode)\n' "$1" "$1"; fi
}
# agentcmd_of LANE-JSON AGENT: the registered name that the lane's agent AGENT started with, or nothing
agentcmd_of() { jq -r --arg a "$2" '[(.owned // [])[] | select(.kind == "agent" and .name == $a)] | last | .command // empty' <<<"$1"; }

# agentcmd_save JQ-FILTER [jq args]: changes .commands under a lock (src/lockid.sh: a dead
# holder's lock is taken over), whole or not at all
agentcmd_save() {
    local f cur out rc=0 i=0 filter="$1"; shift
    f="$(agentcmd_file)"
    mkdir -p "$(dirname "$f")" || return 1
    while ! lock_mkdir "$f.lock"; do
        lock_reap "$f.lock" && continue
        i=$((i + 1)); [ "$i" -lt 50 ] || { echo "LOCKED: $f.lock is held by process $(cat "$f.lock/pid" 2>/dev/null || echo '?'); try again when it ends" >&2; return 1; }
        sleep 0.1
    done
    lock_pid_write "$f.lock"
    if cur="$(agentcmd_json)" && out="$(jq "$@" "{version: 1, commands: ($filter)}" <<<"$cur")"; then
        printf '%s\n' "$out" >"$f.$$" && mv "$f.$$" "$f" || rc=1
    else echo "$f is not a valid file of agent commands; it is not touched" >&2; rc=1; fi
    rm -rf "${f:?}.lock"
    return "$rc"
}
