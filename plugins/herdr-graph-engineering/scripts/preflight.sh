#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# preflight.sh -- the tools the installed plugins need, checked when the orchestrator starts (start.sh).
# Usage: preflight.sh [--session NAME]
# ui-design (its decision hub) needs socat to accept TCP. ui-design counts as installed when it sits
# beside this plugin (the repository, a linked install, a client's plugin cache) or a client lists it.
# A missing tool is installed only where nothing can prompt: brew install without sudo, apt-get as
# root, or sudo -n apt-get install -y (a password-free sudo). Never a password prompt, never an
# interactive sudo. Else one NEEDS YOU item (session.sh add --list needs) with the exact command,
# once per session.
# Then one AUTOMERGE PERMISSION line (merge-permission.sh status): MISSING names the fix command.
# Prints one line per tool: PREFLIGHT OK <tool> (<plugin>) | PREFLIGHT INSTALLED <tool> (<plugin>): <command>
#   | PREFLIGHT NEEDS YOU <tool> (<plugin>): <command>
# Exit codes: 0 (a missing tool never stops the start), 2 usage.
# $GRAPH_SOCAT, $GRAPH_BREW, $GRAPH_APT_GET and $GRAPH_SUDO name other binaries.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"

session=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        *) usage "preflight.sh [--session NAME]" ;;
    esac
done
session="${session:-$(default_session)}"
SOCAT="${GRAPH_SOCAT:-socat}" BREW="${GRAPH_BREW:-brew}" APT_GET="${GRAPH_APT_GET:-apt-get}" SUDO="${GRAPH_SUDO:-sudo}"

plugin_installed() { # name
    local d f
    # beside this plugin: plugins/<name> in the repository, <marketplace>/<name>/<version> in a cache
    for d in "$HERE/../../$1" "$HERE/../../../$1"; do
        [ -f "$d/.claude-plugin/plugin.json" ] && return 0
        for f in "$d"/*/.claude-plugin/plugin.json; do [ -f "$f" ] && return 0; done
    done
    jq -e --arg p "$1@" 'any(.plugins // {} | keys[]; startswith($p))' \
        "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json" >/dev/null 2>&1 && return 0
    for d in "${CODEX_HOME:-$HOME/.codex}"/plugins/cache/*/"$1"; do [ -d "$d" ] && return 0; done
    return 1
}

needs_you() { # tool plugin command
    local title="Install $1 for the $2 hub" how=""
    # the orchestrator prepares it: the user never copies a command (references/prepared-terminals.md)
    case "$3" in *sudo*) how=" Only you can type the password for it. The orchestrator prepares it in a pane below the chat (terminal.sh add), then removes this item." ;; esac
    echo "PREFLIGHT NEEDS YOU $1 ($2): $3"
    bash "$HERE/session.sh" show --json --session "$session" 2>/dev/null \
        | jq -e --arg t "$title" 'any(.needs[]?; .title == $t)' >/dev/null 2>&1 && return 0
    bash "$HERE/session.sh" add --list needs --person access --session "$session" --title "$title" \
        --text "The $2 decision hub needs $1 to accept TCP (until then it falls back to node or python3, when one is installed). It could not be installed without a prompt. Run: $3.$how" >/dev/null 2>&1 \
        || echo "PREFLIGHT could not add the NEEDS YOU item to session $session"
}

ensure_tool() { # tool plugin
    local tool="$1" plugin="$2" bin="$SOCAT" shown=""
    if command -v "$bin" >/dev/null 2>&1; then echo "PREFLIGHT OK $tool ($plugin)"; return; fi
    if command -v "$BREW" >/dev/null 2>&1; then
        shown="brew install $tool"
        NONINTERACTIVE=1 HOMEBREW_NO_AUTO_UPDATE=1 "$BREW" install "$tool" </dev/null >/dev/null 2>&1
    elif command -v "$APT_GET" >/dev/null 2>&1; then
        if [ "$(id -u)" -eq 0 ]; then
            shown="apt-get install -y $tool"
            DEBIAN_FRONTEND=noninteractive "$APT_GET" install -y "$tool" </dev/null >/dev/null 2>&1
        elif command -v "$SUDO" >/dev/null 2>&1 && "$SUDO" -n true </dev/null >/dev/null 2>&1; then
            shown="sudo -n apt-get install -y $tool"
            "$SUDO" -n env DEBIAN_FRONTEND=noninteractive "$APT_GET" install -y "$tool" </dev/null >/dev/null 2>&1
        else
            needs_you "$tool" "$plugin" "sudo apt-get install -y $tool"
            return
        fi
    else
        needs_you "$tool" "$plugin" "brew install $tool (macOS) or sudo apt-get install -y $tool (Debian, Ubuntu, WSL)"
        return
    fi
    if command -v "$bin" >/dev/null 2>&1; then
        echo "PREFLIGHT INSTALLED $tool ($plugin): $shown"
    else
        needs_you "$tool" "$plugin" "${shown/sudo -n /sudo }"
    fi
}

checked=0
if plugin_installed ui-design; then ensure_tool socat ui-design; checked=1; fi
[ "$checked" -eq 1 ] || echo "PREFLIGHT OK (no installed plugin needs an extra tool)"
# while auto-merge is on: may the client run merge.sh without a permission stop (merge-permission.sh)
bash "$HERE/merge-permission.sh" status --session "$session" 2>/dev/null
exit 0
