#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# agy-permissions.sh -- the allow rules of an orchestrator that runs in agy (Antigravity CLI), so agy does not ask for each routine command.
# Usage: agy-permissions.sh status | check | on | off | print
#   status  one line: AGY PERMISSIONS OK | MISSING (with the fix command) | NOT CHECKED (not an agy chat).
#           Exit 0 always. start.sh and resume.sh print it in an agy chat.
#   check   the same for each client, with exit 1 on MISSING
#   print   the rules that on would write, one per line
#   on      add the missing rules to permissions.allow and permissions.deny in agy's own settings,
#           ~/.gemini/antigravity-cli/settings.json, a backup first; every other setting stays. Rules that
#           an earlier on added and that are not wanted now (the plugin moved) go away. Run it again after
#           a plugin update, or for a new repository. Opt-in: only on the user's yes, never a lane agent
#   off     remove the rules that on added, and only those, a backup first
# status, check and print write nothing. Exit codes: 0 ok, 1 not written, or MISSING (check), 2 usage.
# What on added is recorded in <state folder>/agy/permissions-added.json. A lane agent never gets these
# rules: agy_args (src/agy.sh) takes the recorded ones out of the session settings of each lane agent, and
# the rules of --settings replace the saved ones. An agy that a person starts by hand has them too.
# The rules (docs/agy.md, "The orchestrator in agy"): a script or a command is here only when the
# orchestrator runs it as routine. Not here, so agy still asks: a script that runs any command from its
# arguments (trial, hx, step, baseline, events, servers.sh run), servers.sh cleanup
# (with servers.sh add --pid, it stops any process of the user), one that only the user decides (merge,
# data-rules, self-update, this one), herdr pane run and send-keys, git push, gh.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/agy.sh
. "$HERE/src/agy.sh"

USAGE="agy-permissions.sh status | check | on | off | print"
[ $# -eq 1 ] || usage "$USAGE"
case "$1" in status | check | on | off | print) cmd="$1" ;; *) usage "$USAGE" ;; esac
require_tools jq
settings="$(agy_app)/settings.json"
record="$(agy_perm_record)"
state="$(state_root)"

# whole scripts, then "script subcommand"
SCRIPTS="start resume check preflight status session lane engine decide epic kind brief await notify ready drift
gate check-pattern lane-types done dispose close-done prune adopt reopen restore measure costs feedback
findings-check review-table review-owner make-review-stack pr-ci pr-threads post-check ghfacts plan-view open-files
ui-asks session-monitor panel-sources design-system docs-only wait await-env artifact-proofs terminal bump-at-merge"
SUBCOMMANDS="servers add
servers del
servers end
servers link
servers port
servers item add
servers item set
servers list
servers check
monitor check
monitor sweep
autocompact check
install-keys --check"

commands() { # the commands that are no script of the plugin
    cat <<'EOF'
command(jq)
command(yq)
command(herdr status)
command(herdr agent list)
command(herdr agent get)
command(herdr agent read)
command(herdr agent wait)
command(herdr agent explain)
command(herdr agent focus)
command(herdr agent rename)
command(herdr agent prompt)
command(herdr pane list)
command(herdr pane current)
command(herdr pane get)
command(herdr pane layout)
command(herdr pane read)
command(herdr pane wait-output)
command(herdr tab list)
command(herdr tab get)
command(herdr tab create)
command(herdr tab focus)
command(herdr tab rename)
command(herdr workspace list)
command(herdr workspace get)
command(herdr workspace focus)
command(herdr workspace rename)
command(herdr worktree list)
command(herdr worktree create)
command(herdr worktree open)
command(herdr notification show)
command(herdr plugin list)
command(git status)
command(git log)
command(git diff)
command(git show)
command(git rev-parse)
command(git rev-list)
command(git merge-base)
command(git ls-files)
command(git for-each-ref)
command(git describe)
command(git branch --show-current)
command(git branch --list)
command(git worktree list)
command(git remote -v)
command(git remote get-url)
command(git ls-remote)
command(git fetch)
EOF
    # git -C <folder>: a prefix rule cannot leave a word open. A regex must match the whole line, and agy
    # does not look at the options of git then, so the pattern itself holds every sign of the shell, and
    # fetch takes no option that starts a program (--upload-pack) and no URL (ext::)
    cat <<'EOF'
command(regex:git -C [^\s;&|<>$`()"'\\]+ (status|log|diff|show|rev-parse|rev-list|merge-base|ls-files|for-each-ref|describe|branch --show-current|branch --list|worktree list|remote -v|remote get-url)( [^;&|<>$`()\\\n]*)?( 2>(&1|/dev/null))?( \| (head|tail|wc)( -[A-Za-z]*[0-9]*| [0-9]+)*)?)
command(regex:git -C [^\s;&|<>$`()"'\\]+ fetch( (--prune|-p|--all|--tags|--no-tags|--quiet|-q))*( [A-Za-z0-9_][A-Za-z0-9_./-]*( [+A-Za-z0-9_][A-Za-z0-9_./:*-]*)*)?( 2>(&1|/dev/null))?)
EOF
}

roots() { # the plugin folders whose scripts an orchestrator runs: this copy (as named, and its real path), and Herdr's
    local id
    { (cd "$HERE/.." && pwd && pwd -P)
        if [ "$1" = all ] && herdr_bin; then
            id="$(sed -n 's/^id *= *"\(.*\)"/\1/p' "$HERE/../herdr-plugin.toml" 2>/dev/null | head -1)"
            hx plugin list --json 2>/dev/null | jq -r --arg i "$id" '.result.plugins[]? | select(.plugin_id == $i) | .plugin_root // empty' 2>/dev/null
        fi; } | awk 'NF && !seen[$0]++'
}

allow_rules() { # base (what status needs: this copy, no repository) | all
    local root s
    while IFS= read -r root; do
        agy_rule_path "$root" || { echo "WARNING no rule for $root: its path holds a space or a pattern sign" >&2; continue; }
        for s in $SCRIPTS; do [ ! -f "$root/scripts/$s.sh" ] || printf 'command(bash %s/scripts/%s.sh)\n' "$root" "$s"; done
        while IFS= read -r s; do [ ! -f "$root/scripts/${s%% *}.sh" ] || printf 'command(bash %s/scripts/%s.sh %s)\n' "$root" "${s%% *}" "${s#* }"; done <<<"$SUBCOMMANDS"
        printf 'read_file(%s)\n' "$root"
    done < <(roots "$1")
    commands
    ! agy_rule_path "$state" || printf 'read_file(%s)\nwrite_file(%s)\n' "$state" "$state"
    [ "$1" = base ] || while IFS= read -r s; do printf 'read_file(%s)\nwrite_file(%s/reports)\n' "$s" "$s"; done <<<"$LANE_DIRS"
}
deny_rules() { # a deny rule wins over each allow rule
    # the values of the guided set-ups; the event hooks (each is a command); the rules and the record of the lane agents
    ! agy_rule_path "$state" || printf 'read_file(%s/setups)\nwrite_file(%s/hooks)\nwrite_file(%s/agy)\n' "$state" "$state" "$state"
    [ "$1" = base ] || while IFS= read -r s; do printf 'read_file(%s/protected)\n' "$s"; done <<<"$LANE_DIRS"
}
as_json() { jq -Rnc '[inputs | select(test("^[a-z_]+\\(.+\\)$"))] | reduce .[] as $r ([]; if index($r) then . else . + [$r] end)'; }

# the lane folder of each known repository; a path that cannot stand in a rule is left out
LANE_DIRS=""
lane_dirs() {
    local r d
    while IFS= read -r r; do
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        [ "$d" != "$state" ] && agy_rule_path "$d" && printf '%s\n' "$d"
    done < <(lane_repos) | awk '!seen[$0]++'
}

in_agy() { # this chat runs in agy: agy marks its commands, else Herdr knows the agent of the pane
    [ -z "${ANTIGRAVITY_AGENT:-}" ] || return 0
    [ -z "${CLAUDECODE:-}" ] && [ -n "${HERDR_PANE_ID:-}" ] && herdr_bin || return 1
    hx agent list 2>/dev/null | jq -e --arg p "$HERDR_PANE_ID" 'any(.result.agents[]?; .pane_id == $p and .agent == "agy")' >/dev/null 2>&1
}

if [ "$cmd" = print ]; then
    LANE_DIRS="$(lane_dirs)"
    echo "permissions.allow"; allow_rules all | sed 's/^/  /'
    echo "permissions.deny"; deny_rules all | sed 's/^/  /'
    echo "To write them to $settings (a backup first): bash $HERE/agy-permissions.sh on"
    exit 0
fi

if [ "$cmd" = status ] || [ "$cmd" = check ]; then
    if [ "$cmd" = status ] && ! in_agy; then echo "AGY PERMISSIONS NOT CHECKED: not an agy chat"; exit 0; fi
    fix="Fix, with the user's yes: bash $HERE/agy-permissions.sh on (then restart agy)"
    if [ -s "$settings" ] && ! jq -e 'type == "object"' "$settings" >/dev/null 2>&1; then
        echo "AGY PERMISSIONS MISSING: $settings is not a JSON object; the user repairs it first. $fix"
    else
        n="$({ cat "$settings" 2>/dev/null || echo '{}'; } | jq -s --argjson a "$(allow_rules base 2>/dev/null | as_json)" --argjson d "$(deny_rules base | as_json)" \
            '(.[0] // {}) as $s | (($a - ($s.permissions.allow? // [])) + ($d - ($s.permissions.deny? // []))) | length' 2>/dev/null)" || n=all
        if [ "$n" = 0 ]; then echo "AGY PERMISSIONS OK: $settings allows the routine commands of the orchestrator"; exit 0; fi
        echo "AGY PERMISSIONS MISSING: ${n:-all} rules are not in $settings, so agy asks for routine commands. $fix"
    fi
    [ "$cmd" = status ] || exit 1
    exit 0
fi

# on, off
epoch_guard
[ -z "${HERDR_GRAPH_LANE_AGENT:-}" ] || die "refusing $settings: this is a lane agent, and only the user changes the permissions of agy; nothing was changed"
# a linked settings file stays a link: the file it names is written
n=0
while [ -L "$settings" ]; do
    n=$((n + 1)); [ "$n" -le 20 ] || die "cannot follow the link $settings; nothing was changed"
    t="$(readlink "$settings")"
    case "$t" in /*) settings="$t" ;; *) settings="${settings%/*}/$t" ;; esac
done
cur='{}'
if [ -s "$settings" ]; then
    cur="$(jq -ce 'select(type == "object" and ((.permissions // {}) | type == "object" and ((.allow // []) | type == "array") and ((.deny // []) | type == "array")))' "$settings" 2>/dev/null)" ||
        die "cannot read $settings as a JSON object with lists of rules; fix it first, nothing was changed"
fi
rec='{}'
if [ -s "$record" ]; then
    rec="$(jq -ce 'select(type == "object" and (.allow | type == "array") and (.deny | type == "array"))' "$record" 2>/dev/null)" ||
        die "cannot read $record, the record of the rules that on added; nothing was changed"
fi
want='{"allow":[],"deny":[]}'
if [ "$cmd" = on ]; then
    agy_rule_path "$(cd "$HERE/.." && pwd)" || die "the path of this plugin holds a space or a pattern sign, so no rule can name it; nothing was changed"
    LANE_DIRS="$(lane_dirs)"
    want="$(jq -nc --argjson a "$(allow_rules all | as_json)" --argjson d "$(deny_rules all | as_json)" '{allow: $a, deny: $d}')" && [ -n "$want" ] || die "cannot make the rules; nothing was changed"
elif [ "$rec" = '{}' ]; then
    echo "NOT SET: no rule of agy-permissions.sh is recorded, so there is nothing to remove"
    exit 0
fi
# had: the keys that were there before the first on; off removes an empty one that was not
both="$(jq -nc --argjson c "$cur" --argjson r "$rec" --argjson w "$want" '
    ($r.had // {permissions: ($c | has("permissions")), allow: (($c.permissions // {}) | has("allow")), deny: (($c.permissions // {}) | has("deny"))}) as $had
    | def next($k): ($c.permissions[$k] // []) as $o | ($o - (($r[$k] // []) - $w[$k])) as $keep | {list: ($keep + ($w[$k] - $keep)), mine: ($w[$k] - ($o - ($r[$k] // [])))};
    next("allow") as $a | next("deny") as $d
    | {settings: ($c | .permissions = ((.permissions // {}) + {allow: $a.list, deny: $d.list})
            | if $a.list == [] and ($had.allow | not) then del(.permissions.allow) else . end
            | if $d.list == [] and ($had.deny | not) then del(.permissions.deny) else . end
            | if .permissions == {} and ($had.permissions | not) then del(.permissions) else . end),
       record: {allow: $a.mine, deny: $d.mine, had: $had},
       added: (($a.list - ($c.permissions.allow // [])) + ($d.list - ($c.permissions.deny // [])) | length),
       removed: (($c.permissions.allow // []) - $a.list + (($c.permissions.deny // []) - $d.list) | length)}')" && [ -n "$both" ] || die "cannot make the new settings; nothing was changed"
added="$(jq .added <<<"$both")" removed="$(jq .removed <<<"$both")"
if [ "$cmd" = on ] && [ "$added" = 0 ] && [ "$removed" = 0 ]; then
    echo "ALREADY SET: $settings has every rule"
    exit 0
fi
# write FILE TEXT: through a temporary file beside it, readable only by the user, as agy writes it
write() {
    local t
    mkdir -p "${1%/*}" && t="$(mktemp "$1.XXXXXX")" || return 1
    if printf '%s\n' "$2" >"$t" && mv -f "$t" "$1"; then return 0; fi
    rm -f -- "$t"; return 1
}
bak=""
if [ -e "$settings" ] && [ "$added$removed" != 00 ]; then
    n=1 bak="$settings.bak.$(date +%Y%m%d%H%M%S)"; t="$bak"
    while [ -e "$bak" ]; do n=$((n + 1)); bak="$t.$n"; done
    cp -p "$settings" "$bak" || die "cannot back up $settings, nothing was changed"
fi
# the record first: a lane agent that starts in between must not get a rule that is not recorded
[ "$cmd" = off ] || write "$record" "$(jq .record <<<"$both")" || die "cannot write $record, nothing was changed"
if [ "$added$removed" != 00 ] && ! write "$settings" "$(jq .settings <<<"$both")"; then
    if [ "$cmd" = on ]; then if [ "$rec" = '{}' ]; then rm -f -- "$record"; else write "$record" "$rec"; fi; fi
    die "cannot write $settings"
fi
if [ "$cmd" = on ]; then
    echo "PERMISSIONS WRITTEN: $added rules added, $removed old ones removed in $settings${bak:+ (backup: $bak)}"
    echo "Restart agy, so that the chat uses them. Lane agents do not get them. To remove them: bash $HERE/agy-permissions.sh off"
else
    rm -f -- "$record"
    echo "PERMISSIONS REMOVED: $removed rules in $settings${bak:+ (backup: $bak)}. Restart agy."
fi
exit 0
