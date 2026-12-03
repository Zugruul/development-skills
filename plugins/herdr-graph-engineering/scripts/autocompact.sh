#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# autocompact.sh -- make the orchestrator's chat compact automatically at 40% of its context.
# Usage: autocompact.sh [print] [--pct N] [--window TOKENS] [--dir DIR] [--write]
#        autocompact.sh check [--pct N]
#        autocompact.sh on [N] [--pct N] [--dir DIR] | off [--dir DIR] | status [--pct N] [--dir DIR]
#   print (default)  how to turn it on for Claude Code, Codex and OpenCode; changes nothing
#   --write          Claude Code only: set env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE in
#                    DIR/.claude/settings.local.json (DIR: --dir, else the current folder), a
#                    backup first; never the home folder (that would be the global settings), and
#                    never a folder in or above the Herdr worktrees or above another worktree of the
#                    repository (lane agents start there), and
#                    never a settings.local.json the repository commits; when git does not
#                    ignore the written file, one line in .git/info/exclude (never a .gitignore)
#   check            in the running chat: is Claude Code set to compact at N% or earlier
#   on [N]           the same as print --write: N% (default 40) in DIR/.claude/settings.local.json
#   off              remove the variable from that file, a backup first (no file, no variable: nothing)
#                    (the same refusals of the home folder and of a committed file)
#   status           the running chat (check) and what that file holds; changes nothing, exit 0
#                    it also reports the variable in the global ~/.claude/settings.json and in the
#                    Herdr server's environment (Linux /proc), each with the fix
#   --pct N          the share of the context, 1 to 100, default 40
#   --window TOKENS  Codex's context window, to turn the share into its token limit (default 400000)
# Exit codes: 0 ok (check: on), 1 off, unknown or not written, 2 usage.
# Opt-in: nothing of the plugin runs on or --write by itself (no hook, start, resume, engine or
# install step); only the user's own command, through the auto-compact skill or the orchestrator's
# one startup question answered yes.
# A plugin cannot set this itself: Claude Code reads the variable from its environment or a
# settings file's env, and plugins ship neither. Scope it to the orchestrator: launch only that
# chat with the variable, or write the local settings of the folder only the orchestrator starts in.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="autocompact.sh [print] [--pct N] [--window TOKENS] [--dir DIR] [--write] | check [--pct N] | on [N] [--dir DIR] | off [--dir DIR] | status [--dir DIR]"
VAR=CLAUDE_AUTOCOMPACT_PCT_OVERRIDE
cmd="" pct=40 window=400000 dir="" write=0
while [ $# -gt 0 ]; do
    case "$1" in
        print | check | on | off | status) [ -z "$cmd" ] || usage "$USAGE"; cmd="$1"; shift ;;
        [0-9]*) [ "$cmd" = on ] || usage "$USAGE"; pct="$1"; shift ;;
        --pct) need_value "$1" $#; pct="$2"; shift 2 ;;
        --window) need_value "$1" $#; window="$2"; shift 2 ;;
        --dir) need_value "$1" $#; dir="$2"; shift 2 ;;
        --write) write=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
cmd="${cmd:-print}"
case "$pct" in '' | *[!0-9]*) die "--pct must be a whole number from 1 to 100" 2 ;; esac
[ "$pct" -ge 1 ] && [ "$pct" -le 100 ] || die "--pct must be a whole number from 1 to 100" 2
case "$window" in '' | *[!0-9]*) die "--window must be a number of tokens" 2 ;; esac
[ "$cmd" = print ] || [ "$write" -eq 0 ] || usage "$USAGE"
# on is print --write
if [ "$cmd" = on ]; then cmd=print write=1; fi

# check_chat: one line on the running chat; returns 0 when it compacts at $pct% or earlier
check_chat() {
    local v cur
    if [ -z "${CLAUDECODE:-}" ]; then
        echo "AUTOCOMPACT UNKNOWN: not a Claude Code chat. Codex and OpenCode: see bash $HERE/autocompact.sh print"
        return 1
    fi
    for v in DISABLE_AUTO_COMPACT DISABLE_COMPACT; do
        if [ -n "${!v:-}" ] && [ "${!v}" != 0 ] && [ "${!v}" != false ]; then
            echo "AUTOCOMPACT OFF: $v is set, so this chat never compacts by itself"
            return 1
        fi
    done
    cur="${!VAR:-}"
    case "$cur" in '' | *[!0-9.]*) cur="" ;; esac
    if [ -n "$cur" ] && awk -v c="$cur" -v p="$pct" 'BEGIN { exit !(c > 0 && c <= p) }'; then
        echo "AUTOCOMPACT ON $cur%: this chat compacts by itself at $cur% of its auto-compact window"
        return 0
    fi
    echo "AUTOCOMPACT OFF: ${cur:+$VAR is $cur, not $pct or lower; }this chat does not compact at $pct%. Start it with $VAR=$pct (bash $HERE/autocompact.sh print shows how)"
    return 1
}

if [ "$cmd" = check ]; then
    check_chat
    exit $?
fi

[ -n "$dir" ] || dir="$(pwd)"
[ -d "$dir" ] || die "no such folder: $dir" 2
dir="$(cd "$dir" && pwd)"
settings="$dir/.claude/settings.local.json"

# read_settings: the local settings file as one JSON object in $cur ({} when there is none)
read_settings() {
    cur='{}'
    if [ -s "$settings" ]; then
        cur="$(jq -c . "$settings" 2>/dev/null)" && [ "$(jq -r type <<<"$cur")" = object ] ||
            die "cannot read $settings as a JSON object; fix it first, nothing was changed"
    fi
}

# backup: copy the settings file to a new $bak beside it (a second backup in the same second gets .2, .3, ...)
backup() {
    local n=1
    bak="$settings.bak.$(date +%Y%m%d%H%M%S)"
    while [ -e "$bak" ]; do n=$((n + 1)); bak="$settings.bak.$(date +%Y%m%d%H%M%S).$n"; done
    cp -p "$settings" "$bak" || die "cannot back up $settings, nothing was changed"
}

# not_home: refuse the home folder, whose .claude holds the global Claude Code settings
not_home() {
    local home
    home="$(cd "$HOME" 2>/dev/null && pwd -P)"
    [ "$(cd "$dir" && pwd -P)" != "$home" ] || die "refusing $settings: in the home folder this is the global Claude Code settings; pick the folder the orchestrator starts in (--dir), nothing was changed"
}

# not_lanes: refuse a folder whose settings lane agents would read: one in or above the Herdr
# worktrees, or one above another worktree of the repository (only the orchestrator compacts early)
not_lanes() {
    local d root w
    d="$(cd "$dir" && pwd -P)"
    root="$HOME/.herdr/worktrees"
    [ ! -d "$root" ] || root="$(cd "$root" && pwd -P)"
    case "$d/" in "$root/"*) die "refusing $settings: this folder is in the Herdr worktrees, where lane agents start; pick the folder only the orchestrator starts in (--dir), nothing was changed" ;; esac
    case "$root/" in "$d/"*) die "refusing $settings: this folder holds the Herdr worktrees, where lane agents start; pick the folder only the orchestrator starts in (--dir), nothing was changed" ;; esac
    while IFS= read -r w; do
        [ -d "$w" ] || continue
        w="$(cd "$w" && pwd -P)"
        case "$w" in "$d"/*) die "refusing $settings: this folder holds the worktree $w, where a lane agent may start; pick the folder only the orchestrator starts in (--dir), nothing was changed" ;; esac
    done < <(git -C "$d" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
}

# not_committed: refuse a settings.local.json that the repository commits: changing it would change a
# file shared with everyone who clones the repository
not_committed() {
    git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
    ! git -C "$dir" ls-files --error-unmatch -- "$settings" >/dev/null 2>&1 ||
        die "refusing $settings: the repository has it committed, so a change would reach everyone who clones it; nothing was changed"
}

# keep_out_of_git: a written settings.local.json that git does not ignore gets a line in the
# repository's own .git/info/exclude (local to this clone, never committed); a .gitignore is never changed
keep_out_of_git() {
    local ex pre
    git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
    if git -C "$dir" check-ignore -q "$settings" 2>/dev/null; then
        echo "$settings is ignored by git here: it stays out of commits."
        return 0
    fi
    ex="$(git -C "$dir" rev-parse --git-path info/exclude 2>/dev/null)" || ex=""
    case "$ex" in '') ;; /*) ;; *) ex="$dir/$ex" ;; esac
    pre="$(git -C "$dir" rev-parse --show-prefix 2>/dev/null)"
    if [ -n "$ex" ] && mkdir -p "$(dirname "$ex")" && printf '/%s.claude/settings.local.json*\n' "$pre" >>"$ex" &&
        git -C "$dir" check-ignore -q "$settings" 2>/dev/null; then
        echo "$settings is now ignored by git: one line in $ex (local to this clone, never committed)."
    else
        echo "Note: $settings is not ignored by git here; keep it out of commits."
    fi
}

# global_and_herdr: report the variable where every chat, lane agents too, would get it
global_and_herdr() {
    local g v p proc="${HERDR_GRAPH_PROC:-/proc}" found=0
    g="$HOME/.claude/settings.json"
    v="$(jq -r --arg v "$VAR" '.env[$v] // ""' "$g" 2>/dev/null)" || v=""
    if [ -n "$v" ]; then
        echo "GLOBAL SETTINGS $VAR=$v in $g: every Claude Code chat gets it. Fix: remove it from the env block there, then run bash $HERE/autocompact.sh on in the orchestrator's folder"
    else
        echo "GLOBAL SETTINGS not set in $g"
    fi
    if [ ! -d "$proc" ]; then
        echo "HERDR ENV UNKNOWN: no $proc here; check the shell profile that starts Herdr for $VAR"
        return 0
    fi
    for p in "$proc"/[0-9]*; do
        [ "$(cat "$p/comm" 2>/dev/null)" = herdr ] || continue
        tr '\0' ' ' <"$p/cmdline" 2>/dev/null | grep -q ' server' || continue
        v="$(tr '\0' '\n' <"$p/environ" 2>/dev/null | sed -n "s/^$VAR=//p" | head -1)"
        [ -n "$v" ] || continue
        found=1
        echo "HERDR ENV $VAR=$v in the Herdr server (pid ${p##*/}): its panes inherit it. Fix: remove it from the shell profile, run herdr server stop, then start herdr again (lane agents of kind claude start with it cleared)"
    done
    [ "$found" -eq 1 ] || echo "HERDR ENV not set in the Herdr server"
}

if [ "$cmd" = status ]; then
    require_tools jq
    check_chat
    read_settings
    set_to="$(jq -r --arg v "$VAR" '.env[$v] // ""' <<<"$cur")"
    if [ -n "$set_to" ]; then
        echo "LOCAL SETTINGS $VAR=$set_to in $settings (Claude Code chats started in $dir, from their next start)"
    else
        echo "LOCAL SETTINGS not set in $settings"
    fi
    global_and_herdr
    exit 0
fi

if [ "$cmd" = off ]; then
    require_tools jq
    not_home
    not_committed
    read_settings
    if [ "$(jq -r --arg v "$VAR" '.env | has($v)? // false' <<<"$cur")" != true ]; then
        echo "ALREADY OFF: no $VAR in $settings"
        exit 0
    fi
    backup
    tmp="$(mktemp "$settings.XXXXXX")" || die "cannot write in $dir/.claude"
    if ! { jq --arg v "$VAR" 'del(.env[$v]) | if .env == {} then del(.env) else . end' <<<"$cur" >"$tmp" && mv "$tmp" "$settings"; }; then
        [ -n "$tmp" ] && rm -f -- "$tmp"
        die "cannot write $settings"
    fi
    echo "SETTINGS REMOVED $VAR from $settings (backup: $bak)"
    echo "Claude Code chats started in $dir use the default from their next start (restart the orchestrator there)."
    exit 0
fi

if [ "$write" -eq 1 ]; then
    require_tools jq
    not_home
    not_lanes
    not_committed
    read_settings
    if [ "$(jq -r --arg v "$VAR" '.env[$v] // ""' <<<"$cur")" = "$pct" ]; then
        echo "ALREADY SET $VAR=$pct in $settings"
        exit 0
    fi
    mkdir -p "$dir/.claude" || die "cannot create $dir/.claude"
    bak=""
    if [ -e "$settings" ]; then
        backup
    fi
    tmp="$(mktemp "$settings.XXXXXX")" || die "cannot write in $dir/.claude"
    if ! { jq --arg v "$VAR" --arg p "$pct" '.env = ((.env // {}) + {($v): $p})' <<<"$cur" >"$tmp" && mv "$tmp" "$settings"; }; then
        [ -n "$tmp" ] && rm -f -- "$tmp"
        die "cannot write $settings"
    fi
    echo "SETTINGS WRITTEN $VAR=$pct in $settings${bak:+ (backup: $bak)}"
    echo "It applies to Claude Code chats started in $dir from the next start on (restart the orchestrator there); lane agents start in their own worktrees and keep the default."
    keep_out_of_git
    exit 0
fi

limit=$((window * pct / 100))
reserve=$((window - limit))
cat <<EOF
Compact the orchestrator's chat by itself at $pct% of its context. Only the orchestrator: lane agents keep the default.

Claude Code (documented: $VAR, "the percentage (1-100) of the auto-compact window at which auto-compaction triggers"; it can only lower the threshold)
  Start the orchestrator with it:
    $VAR=$pct claude
  or put it in the local settings of the folder only the orchestrator starts in, $settings:
    { "env": { "$VAR": "$pct" } }
  To write that file (a backup first; never the global ~/.claude settings):
    bash $HERE/autocompact.sh print --pct $pct --dir $dir --write
  Then check in the chat: bash $HERE/autocompact.sh check --pct $pct
  The plugin's PreCompact and SessionStart(compact) hooks run on an automatic compaction too: the resume block comes back by itself.

Codex (config.toml takes a token count, not a share: $pct% of a $window-token window)
    codex -c model_auto_compact_token_limit=$limit
  Use --window with your model's context window.
  The plugin's PreCompact and SessionStart(compact) hooks bring the resume block back by themselves, once the hooks are trusted (/hooks).

OpenCode (1.19.4 has no share setting: "reserved" is the number of tokens kept free; here $((100 - pct))% of a $window-token window)
    { "compaction": { "auto": true, "reserved": $reserve } }
  Put it in the opencode.json of the folder the orchestrator starts in. Use --window with your model's input limit.
  OpenCode uses "reserved" only for a model that declares an input limit; any other model compacts when its window is nearly full.
  opencode/herdr-graph.js (install-skills.sh opencode) brings the resume block back by itself; without it, run resume.sh.
EOF
