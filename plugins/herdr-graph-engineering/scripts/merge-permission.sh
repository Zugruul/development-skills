#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# merge-permission.sh -- while auto-merge is on, the client's permission check must not stop merge.sh.
# Usage: merge-permission.sh print | on [--dir DIR] | status [--session NAME] [--dir DIR]
#   print   the rule for Claude Code, and what Codex and OpenCode need; changes nothing
#   on      Claude Code: add the allow rules for this plugin's merge.sh (its full path, plain and
#           quoted, never a wildcard path or a wildcard bash rule) to permissions.allow in
#           DIR/.claude/settings.local.json (DIR: --dir, else $CLAUDE_PROJECT_DIR, else the current
#           folder), a backup first; never the home folder (that would be the global settings), never
#           a folder in or above the Herdr worktrees or above another worktree (lane agents start
#           there and never merge), never a settings.local.json the repository commits, never a file
#           that is not a JSON object. When git does not ignore the file, one line in .git/info/exclude.
#   status  one line: AUTOMERGE PERMISSION OK | MISSING (with the fix command) | NOT NEEDED (auto-merge
#           off everywhere in the session) | NOT CHECKED (not a Claude Code chat). It looks for the rule
#           in DIR/.claude/settings.local.json, DIR/.claude/settings.json and ~/.claude/settings.json.
#           Exit 0 always.
# Exit codes: 0 ok, 1 not written, 2 usage.
# Why: auto mode's classifier judges a merge on the chat alone, and the chat may hold no approval for a
# given pull request; auto-merge is the user's standing approval, and merge.sh runs every merge check.
# The rule allows only this file; nothing else of the merge checks changes. The engine loop's own tick
# (engine.sh loop, tick --act) also lands these lanes outside the chat, so the chat never has to.
# Opt-in: only the user's yes (the settings skill offers it once when auto-merge turns on) runs on.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"

USAGE="merge-permission.sh print | on [--dir DIR] | status [--session NAME] [--dir DIR]"
cmd="" dir="" session=""
while [ $# -gt 0 ]; do
    case "$1" in
        print | on | status) [ -z "$cmd" ] || usage "$USAGE"; cmd="$1"; shift ;;
        --dir) need_value "$1" $#; dir="$2"; shift 2 ;;
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
cmd="${cmd:-print}"
require_tools jq
[ -n "$dir" ] || dir="${CLAUDE_PROJECT_DIR:-$(pwd)}"
[ -d "$dir" ] || die "no such folder: $dir" 2
dir="$(cd "$dir" && pwd)"
settings="$dir/.claude/settings.local.json"
RULES="$(jq -cn --arg m "$HERE/merge.sh" '["Bash(bash \($m) *)", "Bash(bash \"\($m)\" *)"]')"

# has_rule FILE: the file allows this merge.sh (either form)
has_rule() {
    [ -s "$1" ] && jq -e --argjson r "$RULES" 'any((.permissions.allow // [])[]; . as $a | $r | index($a) != null)' "$1" >/dev/null 2>&1
}

if [ "$cmd" = print ]; then
    cat <<EOF
While auto-merge is on, merge.sh must run without a permission stop: auto-merge is your standing approval,
and merge.sh still runs every merge check. The engine loop's tick also lands these lanes by itself.

Claude Code (permissions.allow in the orchestrator folder's .claude/settings.local.json, never the global one):
  $(jq -r '.[0]' <<<"$RULES")
  $(jq -r '.[1]' <<<"$RULES")
  To write them (a backup first): bash $HERE/merge-permission.sh on --dir $dir
  The rule names this plugin's merge.sh by its full path: after a plugin update moves it, status says MISSING; run on again.

Codex: start the orchestrator with an approval policy that runs commands without asking (for example
  --ask-for-approval never, or on-request with the merge approved for the session); merge.sh needs network for gh.

OpenCode (opencode.json of the orchestrator's folder):
  { "permission": { "bash": { "bash $HERE/merge.sh *": "allow" } } }
EOF
    exit 0
fi

if [ "$cmd" = status ]; then
    session="${session:-$(default_session)}"
    if ! session_json "$session" | jq -e '(.automerge // {}) as $a | ($a.session // "") == "on"
            or any(($a.repos // {})[]; . == "on") or any(($a.lanes // {})[]; . == "on")' >/dev/null 2>&1; then
        echo "AUTOMERGE PERMISSION NOT NEEDED: auto-merge is off in session $session"
        exit 0
    fi
    if [ -z "${CLAUDECODE:-}" ]; then
        echo "AUTOMERGE PERMISSION NOT CHECKED: not a Claude Code chat; Codex and OpenCode: bash $HERE/merge-permission.sh print"
        exit 0
    fi
    for f in "$settings" "$dir/.claude/settings.json" "$HOME/.claude/settings.json"; do
        if has_rule "$f"; then echo "AUTOMERGE PERMISSION OK: $f allows merge.sh"; exit 0; fi
    done
    echo "AUTOMERGE PERMISSION MISSING: auto-merge is on, but no Claude Code allow rule for merge.sh, so auto mode may stop a merge. Fix, with the user's yes: bash $HERE/merge-permission.sh on --dir $dir (then restart the orchestrator)"
    exit 0
fi

# on: the same refusals as autocompact.sh --write
epoch_guard
home="$(cd "$HOME" 2>/dev/null && pwd -P)"
real="$(cd "$dir" && pwd -P)"
[ "$real" != "$home" ] || die "refusing $settings: in the home folder this is the global Claude Code settings; pick the folder the orchestrator starts in (--dir), nothing was changed"
root="$HOME/.herdr/worktrees"
[ ! -d "$root" ] || root="$(cd "$root" && pwd -P)"
case "$real/" in "$root/"*) die "refusing $settings: this folder is in the Herdr worktrees, where lane agents start; pick the folder only the orchestrator starts in (--dir), nothing was changed" ;; esac
case "$root/" in "$real/"*) die "refusing $settings: this folder holds the Herdr worktrees, where lane agents start; pick the folder only the orchestrator starts in (--dir), nothing was changed" ;; esac
while IFS= read -r w; do
    [ -d "$w" ] || continue
    w="$(cd "$w" && pwd -P)"
    case "$w" in "$real"/*) die "refusing $settings: this folder holds the worktree $w, where a lane agent may start; pick the folder only the orchestrator starts in (--dir), nothing was changed" ;; esac
done < <(git -C "$real" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 && git -C "$dir" ls-files --error-unmatch -- "$settings" >/dev/null 2>&1; then
    die "refusing $settings: the repository has it committed, so a change would reach everyone who clones it; nothing was changed"
fi
cur='{}'
if [ -s "$settings" ]; then
    cur="$(jq -c . "$settings" 2>/dev/null)" && [ "$(jq -r type <<<"$cur")" = object ] ||
        die "cannot read $settings as a JSON object; fix it first, nothing was changed"
fi
if [ "$(jq --argjson r "$RULES" '[(.permissions.allow // [])[] | select(. as $a | $r | index($a) != null)] | length' <<<"$cur")" -eq 2 ]; then
    echo "ALREADY SET: $settings allows merge.sh"
    exit 0
fi
mkdir -p "$dir/.claude" || die "cannot create $dir/.claude"
bak=""
if [ -e "$settings" ]; then
    n=1 bak="$settings.bak.$(date +%Y%m%d%H%M%S)"
    while [ -e "$bak" ]; do n=$((n + 1)); bak="$settings.bak.$(date +%Y%m%d%H%M%S).$n"; done
    cp -p "$settings" "$bak" || die "cannot back up $settings, nothing was changed"
fi
tmp="$(mktemp "$settings.XXXXXX")" || die "cannot write in $dir/.claude"
if ! { jq --argjson r "$RULES" '(.permissions.allow // []) as $o | .permissions.allow = $o + [$r[] | select(. as $x | $o | index($x) | not)]' <<<"$cur" >"$tmp" && mv "$tmp" "$settings"; }; then
    rm -f -- "$tmp"
    die "cannot write $settings"
fi
echo "PERMISSION WRITTEN: $settings allows merge.sh${bak:+ (backup: $bak)}"
echo "It applies to Claude Code chats started in $dir from the next start (restart the orchestrator there)."
if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 && ! git -C "$dir" check-ignore -q "$settings" 2>/dev/null; then
    ex="$(git -C "$dir" rev-parse --git-path info/exclude 2>/dev/null)" || ex=""
    case "$ex" in '' | /*) ;; *) ex="$dir/$ex" ;; esac
    pre="$(git -C "$dir" rev-parse --show-prefix 2>/dev/null)"
    if [ -n "$ex" ] && mkdir -p "$(dirname "$ex")" && printf '/%s.claude/settings.local.json*\n' "$pre" >>"$ex"; then
        echo "$settings is now ignored by git: one line in $ex (local to this clone, never committed)."
    fi
fi
exit 0
