#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# session.sh -- the only writer of the orchestrator's session file.
#
# The session file holds what the orchestrator learned in its chat that is not about one lane
# and that a compaction would lose: its pane and scratch folder, the user's standing answers,
# renames, notes and scratch files worth finding again. Queued lanes are lanes (lane.sh new --queued),
# not session entries.
# Facts about one lane go in its lane file instead (lane.sh note / done-extra).
# One file per orchestrator, per user (it spans repositories):
#   ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/sessions/<session>.yaml
# Every write takes the folder's lock, writes a temporary file and renames it. A session file that
# does not parse is refused (SESSION FILE DOES NOT PARSE, exit 1) and kept: never started afresh.
# After each write, <session>.json beside it holds the same data (the JSON mirror, for a front end with
# no YAML parser; src/common.sh write_session, which decide.sh uses too); the YAML stays the source.
# Text that looks like a token, key or password is refused: never store secrets here.
#
# Usage (every command takes --session NAME, default graph):
#   session.sh set --key orchestrator|pane|scratch --value V
#   session.sh set --key feedback --value on|#                                         turns the default off
#   session.sh gates on|off|status|clear [--repo DIR [--lane L]]
#                                         gates (each ready gate node runs): ON by default; off: the engine
#                                         records a ready gate skipped by the setting ("gates off") and merge.sh
#                                         counts that skip as passed; scopes as automerge
#   session.sh setting NAME on|off|status|clear   the feedback loop for this session (off by default)
#   session.sh afk on [--until ISO-TIME]   nobody is here (references/needs-person.md): the way of work stays the same, and
#                                         what needs a person is an item that waits under NEEDS YOU. --tiers, --lanes, --no-queued and
#                                         --cleanup of an older call are taken with a note and do nothing
#   session.sh afk off | status           AFK (off by default; only the afk skill sets it)
#   session.sh automerge on|off|status [--repo DIR [--lane L]]
#                                         auto-merge (off by default; only the auto-merge skill sets it), for
#                                         the session, one repository or one lane; the narrowest wins. A plain
#                                         "off" turns every one off
#   session.sh autodone|autoclose on|off|status [--repo DIR [--lane L]]
#                                         auto-done (a finished lane's agent is disposed of without asking) and
#                                         auto-close (a DONE lane's worktree is removed without asking), both
#                                         off by default; only their skills set them; scopes as automerge
#   session.sh autoopenplans on|off|status|clear [--repo DIR [--lane L]]
#                                         auto-open-plans (off by default): a lane's finished plan opens in the
#                                         browser once per revision when its NEEDS YOU item is recorded (lane.sh
#                                         plan), never while AFK is on; scopes as automerge, the narrowest wins
#   session.sh autoopenfiles on|off|status|clear [--repo DIR [--lane L]]
#                                         auto-open-files (ON by default): the files a question is about open
#                                         before the orchestrator asks it (open-files.sh show), at most 4 by
#                                         themselves, never while AFK is on; scopes as automerge;
#                                         HERDR_GRAPH_AUTO_OPEN_FILES=off turns the default off
#   session.sh closeonmerge on|off|status|clear [--repo DIR [--lane L]]
#                                         close-on-merge (a merged lane with nothing planned after the merge
#                                         closes by itself): ON by default; scopes as
#                                         automerge; HERDR_GRAPH_CLOSE_ON_MERGE=off turns the default off
#   session.sh prune on|off|status|clear [--repo DIR [--lane L]]
#                                         prune (a running lane's superseded, finished agents are disposed of,
#                                         prune.sh): ON by default; scopes as automerge; HERDR_GRAPH_PRUNE=off
#                                         turns the default off
#   session.sh setting NAME on|off|status|clear [--repo DIR [--lane L]]
#                                         the one command for every setting: afk, auto-ask, wait-guard, auto-merge, auto-done,
#                                         auto-close, auto-open-plans, auto-open-files, close-on-merge, prune, auto-update, feedback, session-monitor, ignore-ci, ci-local, gates (the toggle
#                                         commands are its aliases). Below every session level, the committed
#                                         <checkout>/.herdr-graph/settings.yaml gives ignore-ci (and gate);
#                                         any other key there is ignored and said (repo_setting)
#   session.sh setting gate-policy hotfix|fast|strict|ci-browser|ci-only|none|custom|status|clear [--text T]
#                                         [--repo DIR [--lane L] | --pattern TYPE]   (alias: session.sh gate-policy)
#                                         what must pass locally before an agent pushes and reports done, and
#                                         on GitHub before merge.sh calls a lane landable (src/gatepolicy.sh,
#                                         references/gate-policy.md): a preset, or custom with --text. Scopes:
#                                         lane > lane type (--pattern) > repository > session > the default of
#                                         the lane type; the committed settings.yaml may hold gate-policy.
#                                         status prints one row per lane type and lane, with where it comes from;
#                                         a plain clear clears every scope. A set policy is in each brief made from
#                                         then on; a change prints one NOTE with the open lanes whose agent
#                                         works without it (nothing is sent to them)
#   session.sh setting closed-keep N|all|clear|status [--repo DIR]   (alias: session.sh closedkeep)
#                                         at most N CLOSED lanes per repository (1 to 10000; all, the default,
#                                         keeps every one): each tick clears the oldest past N (lane.sh
#                                         clear-closed --keep N). No session takes part: --repo writes
#                                         <lane folder>/closed-keep, without it the user default
#                                         ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/closed-keep (src/afk.sh
#                                         closedkeep_state). status: one row per repository of lane_repos (or
#                                         the --repo one) with its value and where it comes from
#   session.sh setting pr-abbrev ABBR|clear|status --repo DIR   (alias: session.sh prabbrev)
#                                         the short name of the repository before a pull request number in
#                                         the PRs column of the epics screen ("ds#12"): 1 to 8 letters or
#                                         digits, in <lane folder>/pr-abbrev (src/common.sh prabbrev_state);
#                                         the committed settings.yaml key pr-abbrev comes after it. Unset: the
#                                         panel makes one from the name (panel model/pr-abbrev.ts)
#   session.sh setting preferred-agents "DIRECTIVES"|status|clear [--repo DIR [--lane L]]   (alias: session.sh preferredagents)
#                                         which agent kinds run which scenario (src/prefs.sh): a default list
#                                         and overrides per role group, role, second-opinion or lane type, e.g.
#                                         "claude only", "claude except review", "claude; review: codex". Default:
#                                         every installed kind. Scopes: lane > repository > session, whole; a plain
#                                         clear clears the session scope only
#   session.sh setting artifact-proofs on|off|status|clear [--text T] [--repo DIR [--lane L] | --pattern TYPE]
#                                         (alias: session.sh artifactproofs) proof of a change (a screenshot,
#                                         a test log) attached to its pull request as GitHub pull request
#                                         artifacts (src/artifactproofs.sh): off by default. on --text T:
#                                         one line of extra instructions for the agents. Scopes as gate-policy:
#                                         lane > lane type > repository > session; a plain clear clears every scope
#   session.sh setting auto-resolve-conflicts on|off|status|clear [--method merge|rebase] [--text T] [--repo DIR [--lane L] | --pattern TYPE]
#                                         (alias: session.sh autoresolve) a lane whose open pull request
#                                         conflicts with its base: the engine sends its implementer one brief
#                                         to merge (default) or rebase origin/<base>, resolve, gate, push
#                                         (src/autoresolve.sh, engine.sh autoresolve_step): off by default.
#                                         rebase needs a push with --force-with-lease: only where set. Scopes as
#                                         artifact-proofs; a plain clear clears every scope
#   session.sh setting session-monitor on|off|status|clear
#                                         the session monitor (off by default; session scope only): one
#                                         monitor lane per session, monitor-session-<session>, that watches
#                                         every open lane and the host health (session-monitor.sh)
#   session.sh autoask on|off|status       auto-ask (ON by default; session scope only): while AFK is off,
#                                         each new NEEDS YOU item is an event that says to ask the user
#                                         at once (references/auto-ask.md); HERDR_GRAPH_AUTO_ASK=off turns
#                                         the default off
#   session.sh setting wait-guard on|off|status   (alias: session.sh waitguard)
#                                         the hook that stops a foreground wait of 5 s or more in the
#                                         orchestrator's chat (hook.sh send): ON by default, session scope
#                                         only; HERDR_GRAPH_WAIT_GUARD=off turns the default off
#   session.sh chat-rules given [--fresh] | stopped [--value CLIENT] | forget | status
#                                         the proof that the chat uses the chat rules (src/chatrules.sh), key
#                                         chatrules: given records the number of references/chat-rules.md and
#                                         when the chat got it (--fresh: a new or compacted chat, so its count
#                                         starts again); stopped counts a denied wait and prints RULES when the
#                                         rules must go to the chat with it, NEEDS when it added a NEEDS YOU
#                                         item; forget: the chat did not get them; status: one line
#   session.sh autoupdate on|off|status [--repo DIR]
#                                         auto-update (off by default; only the auto-update skill sets it), for
#                                         the session or one repository (self-update.sh); a plain "off" turns
#                                         every one off
#   session.sh add --list standing|renames|notes|files --text T [--lane L] [--repo DIR] [--ref PATH]
#                                         standing also takes --limit CLASS[,CLASS] (or all): the user reserved these
#                                         decisions in their own words; decide.sh add refuses them (src/person.sh)
#                                         (--list queued is refused: queue a lane with lane.sh new --queued)
#   session.sh migrate-queued [--pattern P] [--why REASON] [--words WORDS] [--gate CMD] [--after COND]
#                                         (--why, --words: as lane.sh new; pattern hotfix needs the user's words)
#                                         the queued entries of an older session file become queued lanes:
#                                         lane.sh new --queued --after COND (user: none starts by itself), pattern P (solo), branch
#                                         feat/<lane>, the entry's text as idea and its ref as brief. A
#                                         moved entry leaves the file; one without a lane or whose lane.sh
#                                         new fails stays (NOT MIGRATED, exit 1). Run it after the user
#                                         approved the pattern and gate
#   session.sh add --list needs --person access|money|secret|final|limit --title "<a few words>" --text "<what the user must do>" [--prompt "<exact text>"]... [--file "LABEL | PATH"]...
#                                         [--lane L --repo R] [--pane P] [--terminal N]
#                                         what only the user can do, with its reason (references/needs-person.md; none:
#                                         DECIDE IT, exit 6). The same with AFK on and off: under AFK it waits, and no
#                                         event asks the user. The same need again prints its number and adds nothing.
#                                         An item with --lane goes when that lane closes, and holds an automatic close;
#                                         --stays: what the lane leaves for the user stays after it. The graph panel shows
#                                         it under NEEDS YOU: the title (one line; without it, the first
#                                         words of the text) with [x], which removes it (del), then the
#                                         text and one line per prompt (notify.sh prompt).
#                                         A prompt is one line and does not start with -.
#                                         --file: a file or folder the user must see for it, with its open
#                                         button (references/file-refs.md), as lane.sh ask --file
#                                         --group: one entry that groups items (an investigator's action
#                                         items): the panel folds it, one line per prompt with [send]
#                                         --lane L --repo R: the item is about that lane (a merge, a review):
#                                         while the lane works it waits under the lane, not under NEEDS YOU
#                                         (src/view.sh WAITING_NEEDS_JQ)
#                                         --terminal N (terminal.sh only): the item of a prepared terminal: it
#                                         never waits under its lane, and it is never an ask-need event
#                                         --pane P: only a pane that terminal.sh add or setup.sh open made for a
#                                         step of the user: the panel shows [focus] (key f). Each other pane is
#                                         refused (exit 6): those two are the only way to open one
#   session.sh del --list LIST (--id N | --lane L)
#                                         an item of needs with a pane: the pane ends too. When its program
#                                         ended, it is closed; while one runs or waits there for the user, the
#                                         item stays (NOT REMOVED, exit 6)
#   session.sh idea add --name NAME --text T   the user's own notes (the note skill, /note): a note named
#                                         NAME gets one entry with its time; a new name starts a note.
#                                         Only the user writes them: never the engine, an agent or the
#                                         orchestrator on its own. A note is not a lane and starts nothing.
#                                         The graph panel shows them under NOTES, after CLOSED
#   session.sh idea list [--json] | show --name NAME | del --name NAME
#                                         every note with its entry count; one note's entries; delete one
#                                         (the panel's [delete], then [confirm deletion?])
#   session.sh show [--json]
#   session.sh path                       the session file's path
#   session.sh rename-lane --repo R --lane OLD --to NEW   in every session file: the lane's settings
#                                         (keyed by repository and lane) move to its new name (lane.sh rename)
#   session.sh find --pane P              the session that lives in pane P: the one bound to it
#                                         (panes/<pane>.orch), else the one whose file names it (exit 1 when none)
#   session.sh stamp                      record this plugin's version in the session file (the client
#                                         hook runs it when the recorded one differs)
# Every write records plugin_version: the version of the plugin copy that wrote the file last.
# Exit codes: 0 ok, 1 error or not found, 2 usage, 6 no session or no such item.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/panes.sh
. "$HERE/src/panes.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/chatrules.sh
. "$HERE/src/chatrules.sh"
# shellcheck source=src/prefs.sh
. "$HERE/src/prefs.sh"
# shellcheck source=src/agentcmd.sh
. "$HERE/src/agentcmd.sh"
# shellcheck source=src/files.sh
. "$HERE/src/files.sh"
# shellcheck source=src/person.sh
. "$HERE/src/person.sh"
# shellcheck source=src/userpane.sh
. "$HERE/src/userpane.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="session.sh set|add|del|idea|show|path|find|stamp|rename-lane|migrate-queued|setting|chat-rules|afk|autoask|waitguard|sessionmonitor|closedkeep|prabbrev|automerge|autodone|autoclose|autoopenplans|autoopenfiles|closeonmerge|prune|autoupdate|ignore-ci|ci-local|gates|gate-policy|preferredagents|artifactproofs|autoresolve [--session NAME] [options] (see the header of session.sh)"
LISTS="standing queued renames notes files needs"
args=() prompts=() nfiles=()
session="graph" key="" value="" list="" name="" name_given=0 text="" title="" lane="" repo="" ref="" id="" pane="" terminal="" as_json=0 afkold="" until="" group=0 fresh=0 limit="" person="" stays=0 added=""
pattern="solo" pattern_given=0 why="" words="" gate="" mafter="user" to="" method=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        --key) need_value "$1" $#; key="$2"; shift 2 ;;
        --value) need_value "$1" $#; value="$2"; shift 2 ;;
        --list) need_value "$1" $#; list="$2"; shift 2 ;;
        --text) need_value "$1" $#; text="$2"; shift 2 ;;
        --name) need_value "$1" $#; name="$2"; name_given=1; shift 2 ;;
        --title) need_value "$1" $#
            case "$2" in
                *[[:cntrl:]]*) die "--title must be one line of text" 2 ;;
            esac
            title="$2"; shift 2 ;;
        --prompt) need_value "$1" $#
            case "$2" in
                '' | -* | *[[:cntrl:]]*) die "--prompt must be one line of text that does not start with -: a newline would submit it" 2 ;;
            esac
            prompts+=("$2"); shift 2 ;;
        --file) need_value "$1" $#; nfiles+=("$2"); shift 2 ;;
        --group) group=1; shift ;;
        --stays) stays=1; shift ;;
        --fresh) fresh=1; shift ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --ref) need_value "$1" $#; ref="$2"; shift 2 ;;
        --person) need_value "$1" $#; person="$2"; shift 2 ;;
        --limit) need_value "$1" $#; limit="$2"; shift 2 ;;
        --id) need_value "$1" $#; id="$2"; shift 2 ;;
        --pane) need_value "$1" $#; pane="$2"; shift 2 ;;
        --terminal) need_value "$1" $#; terminal="$2"; shift 2 ;;
        --json) as_json=1; shift ;;
        --tiers) need_value "$1" $#; afkold="$afkold${afkold:+, }$1"; shift 2 ;;
        --cleanup | --no-queued) afkold="$afkold${afkold:+, }$1"; shift ;;
        --lanes) need_value "$1" $#; afkold="$afkold${afkold:+, }$1"; shift 2 ;;
        --until) need_value "$1" $#; until="$2"; shift 2 ;;
        --pattern) need_value "$1" $#; pattern="$2"; pattern_given=1; shift 2 ;;
        --gate) need_value "$1" $#; gate="$2"; shift 2 ;;
        --why) need_value "$1" $#; why="$2"; shift 2 ;;
        --words) need_value "$1" $#; words="$2"; shift 2 ;;
        --after) need_value "$1" $#; mafter="$2"; shift 2 ;;
        --to) need_value "$1" $#; to="$2"; shift 2 ;;
        --method) need_value "$1" $#; method="$2"; shift 2 ;;
        -*) usage "$USAGE" ;;
        *) args+=("$1"); shift ;;
    esac
done
[ "${#args[@]}" -ge 1 ] || usage "$USAGE"
cmd="${args[0]}" sub="${args[1]:-}"
# afk_unmerged: the repositories with an open lane where auto-merge is off, by folder name
afk_unmerged() {
    local r f
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        for f in "$(lane_dir "$r")"/*.yaml; do [ -f "$f" ] || continue 2; break; done
        case "$(automerge_state "$session" "$r" "")" in on*) ;; *) printf "%s\n" "${r##*/}" ;; esac
    done < <(lane_repos 2>/dev/null) | sort -u
}

case "$cmd" in
    idea | chat-rules | afk | autoask | waitguard | sessionmonitor | closedkeep | prabbrev | automerge | autodone | autoclose | autoopenplans | autoopenfiles | closeonmerge | prune | autoupdate | ignore-ci | ci-local | gates | gate-policy | preferredagents | artifactproofs | autoresolve) [ "${#args[@]}" -eq 2 ] || usage "$USAGE" ;;
    setting) [ "${#args[@]}" -eq 3 ] || usage "$USAGE" ;;
    *) [ "${#args[@]}" -eq 1 ] || usage "$USAGE" ;;
esac
require_tools jq yq
[ "$(slug "$session")" = "$session" ] || die "SESSION NAME: '$session' must be a lowercase slug, for example $(slug "$session")" 2
dir="$(session_dir)"
file="$dir/$session.yaml"

need_list() {
    case " $LISTS " in *" $list "*) ;; *) die "--list must be one of: $LISTS" 2 ;; esac
}
no_secret() { # text...
    local t
    for t in "$@"; do
        ! looks_secret "$t" || die "SECRET: that looks like a token, key or password; it is never stored. Keep only where it lives (an env var name, a file path)." 2
    done
}

# pair_end ITEM: before ITEM leaves the list, its pane ends too. A program that runs in it, or waits there for the user,
# is never stopped: then the item stays (exit 6)
pair_end() {
    local p t st out title
    t="$(jq -r '.terminal // ""' <<<"$1")" p="$(jq -r '.pane // ""' <<<"$1")" title="$(jq -r '.title // .text | .[0:80]' <<<"$1")"
    if [ -n "$t" ]; then
        out="$(jq -c --argjson t "$t" '.terminals[]? | select(.id == $t)' "$(state_root)/terminals.json" 2>/dev/null)"
        [ -n "$out" ] || return 0
        st="$(jq -r .state <<<"$out")"
        [ "$st" != waiting ] || [ "$(jq -r .opened_at <<<"$out")" != "" ] || st=held
        case "$st" in
            waiting) die "NOT REMOVED: \"$title\" waits for the user in its pane, and the item and the pane end together. The user declines it there with q. To take it back: terminal.sh close --id $t" 6 ;;
            running) die "NOT REMOVED: \"$title\" runs in its pane, and the item and the pane end together. Wait for its end. On the user's word: terminal.sh close --id $t --yes" 6 ;;
        esac
        out="$(bash "$HERE/terminal.sh" close --id "$t" --panel </dev/null 2>&1)" || die "NOT REMOVED: \"$title\": $(head -1 <<<"$out")" 6
    elif [ -n "$p" ]; then
        case "$(pane_state "$p")" in
            gone | agent) ;;
            shell) hx pane close "$p" >/dev/null 2>&1 || die "NOT REMOVED: \"$title\": Herdr did not close its pane $p" 6 ;;
            busy) die "NOT REMOVED: \"$title\": a program still runs in its pane $p, and the user can be typing there. The item and the pane end together, when that program ended" 6 ;;
            *) die "NOT REMOVED: \"$title\": Herdr does not say what runs in its pane $p. Close the pane, or try again" 6 ;;
        esac
    fi
}
only_terminal() { [ "${HERDR_GRAPH_TERMINAL_ITEM:-}" = 1 ] || die "--terminal: only terminal.sh makes and removes the item of a prepared terminal: terminal.sh add, terminal.sh close --id N" 2; }

# Apply a jq program to the session under the lock, stamp it, write it back.
update() { # jq program, extra jq args...
    local prog="$1" out cur='{}'
    shift
    lock_in "$dir"
    # a session file that does not parse is never replaced by a fresh one: refuse, keep it as is
    if [ -f "$file" ] && ! cur="$(read_json "$file")"; then
        unlock
        die "SESSION FILE DOES NOT PARSE: $file (the parse error is above); it is kept as is and nothing was written. Repair it, then run the command again" 1
    fi
    [ -n "$cur" ] && [ "$cur" != null ] || cur='{}'
    out="$(jq -c --arg now "$(now)" --arg s "$session" --arg pv "$(plugin_version)" "$@" \
        '{session: $s, orchestrator: "", pane: "", scratch: "", feedback: "off", next_id: 1, needs: [], standing: [], queued: [], renames: [], notes: [], files: [], ideas: []} + .
         | '"$prog"' | .updated = $now | .plugin_version = $pv' <<<"$cur")" || die "could not update $file"
    # add says in .added_id which item it wrote or found; the file never holds it
    case "$out" in *'"added_id":'*) added="$(jq -r '.added_id' <<<"$out")"; out="$(jq -c 'del(.added_id)' <<<"$out")" ;; esac
    write_session "$file" "$out"
    unlock
}

# ignoreci_offs ROOT: one WARNING line for each narrower "off" that wins over an ignore-ci that is on: for
# the session ("") each repository and open lane, for a repository its open lanes, and the repository
# itself while the session is on. CI still holds those lanes.
ignoreci_offs() {
    local r l
    session_json "$session" | jq -r --arg r "$1" '(.["ignore-ci"] // {}) as $a | ($a.session == "on") as $s
        | (($a.repos // {}) | to_entries[] | select(.value == "off" and $s and ($r == "" or .key == $r)) | "\(.key)\t"),
          (($a.lanes // {}) | to_entries[] | (.key | split("|")) as $k | select(.value == "off")
            | select(if $r == "" then $s else $k[0] == $r and ($a.repos[$r] // $a.session) == "on" end) | "\($k[0])\t\($k[1])")' |
        while IFS=$'\t' read -r r l; do
            [ -z "$l" ] || [ -f "$(lane_file "$r" "$l" 2>/dev/null)" ] || continue
            printf 'WARNING: ignore-ci stays off for %s %s: CI still holds it. To remove that off: session.sh setting ignore-ci clear --repo %q%s --session %s\n' \
                "$([ -n "$l" ] && echo "lane $l of" || echo repository)" "$r" "$r" "${l:+ --lane $l}" "$session"
        done
}

case "$cmd" in
set)
    case "$key" in orchestrator | pane | scratch) ;; feedback) case "$value" in on | off) ;; *) die "--key feedback takes on or off" 2 ;; esac ;; *) die "--key must be orchestrator, pane, scratch or feedback" 2 ;; esac
    [ -n "$value" ] || usage "session.sh set --key K --value V"
    no_secret "$value"
    update '.[$k] = $v' --arg k "$key" --arg v "$value"
    [ "$key" != pane ] || pane_orch_set "$value" "$session"
    printf 'SET %s %s = %s\n' "$session" "$key" "$value" ;;
add)
    need_list
    [ -n "$text" ] || usage "session.sh add --list $list --text T [--lane L] [--repo DIR] [--ref PATH]"
    [ "$list" != queued ] || die "QUEUED LANES ARE LANES: queue it with lane.sh new --queued --after COND --lane L --pattern P --idea TEXT --branch B [--brief FILE] (the engine starts it when COND holds)" 2
    [ "$list" = needs ] || [ "${#prompts[@]}" -eq 0 ] || die "--prompt is only for --list needs" 2
    [ "$list" = needs ] || [ "${#nfiles[@]}" -eq 0 ] || die "--file is only for --list needs" 2
    [ "$list" = needs ] || [ -z "$title" ] || die "--title is only for --list needs" 2
    [ "$list" = needs ] || [ "$group" -eq 0 ] || die "--group is only for --list needs" 2
    [ "$list" = standing ] || [ -z "$limit" ] || die "--limit is only for --list standing" 2
    case "$limit" in *[![:lower:],-]*) die "--limit takes decision classes, for example plan-approval,deploy (or all)" 2 ;; esac
    [ "$list" = needs ] || [ -z "$pane" ] || die "--pane is only for --list needs" 2
    case "$pane" in -* | *[[:cntrl:]]* | *[[:space:]]*) die "--pane must be one pane id, as herdr names it (w1:p2)" 2 ;; esac
    [ "$list" = needs ] || [ -z "$terminal" ] || die "--terminal is only for --list needs" 2
    case "$terminal" in *[!0-9]*) die "--terminal must be the number of a prepared terminal (terminal.sh list)" 2 ;; esac
    [ -z "$terminal" ] || only_terminal
    [ -z "$pane" ] || step_pane "$session" "$pane" || die "NOT ADDED: pane $pane was not opened for a step of the user: $ONE_WAY. For an agent that waits in its own pane, the panel shows [focus] by itself: leave out --pane, and give --lane L --repo R" 6
    no_secret "$text" "$title" "$ref" ${prompts[@]+"${prompts[@]}"} ${nfiles[@]+"${nfiles[@]}"}
    # the files the need is about (src/files.sh), as a lane's question keeps them
    fj='[]'
    [ "${#nfiles[@]}" -le "$FILES_MAX" ] || die "--file: at most $FILES_MAX files; give their folder" 2
    for f in ${nfiles[@]+"${nfiles[@]}"}; do
        one="$(file_ref "$f" 2>&1)" || die "--file: $(head -1 <<<"$one")" 2
        fj="$(jq -c --argjson f "$one" '. + [$f]' <<<"$fj")"
    done
    pj='[]'
    [ "${#prompts[@]}" -eq 0 ] || pj="$(jq -cn '$ARGS.positional' --args -- ${prompts[@]+"${prompts[@]}"})"
    # an item for the user needs a reason of the list, with AFK on and off (src/person.sh)
    [ "$list" = needs ] || [ -z "$person" ] || die "--person is only for --list needs" 2
    [ "$list" = needs ] || [ "$stays" -eq 0 ] || die "--stays is only for --list needs" 2
    [ "$list" != needs ] || person_gate "$person"
    # a need names its repository by the root, as each lane does: also from a subfolder or a linked worktree
    [ "$list" != needs ] || [ -z "$repo" ] || ! entry="$(repo_entry "$repo")" || repo="${entry#*$'\t'}"
    # the item of a prepared terminal keeps its number and its place when its text changes; the same need twice is one item
    update '({text: $t}
                        + (if $lane != "" then {lane: $lane} else {} end)
                        + (if $repo != "" then {repo: $repo} else {} end)
                        + (if $ref != "" then {ref: $ref} else {} end)
                        + (if ($ps | length) > 0 then {prompts: $ps} else {} end)
                        + (if ($fj | length) > 0 then {files: $fj} else {} end)
                        + (if $ti != "" then {title: $ti} else {} end)
                        + (if $g == 1 then {group: true} else {} end)
                        + (if $pn != "" then {pane: $pn} else {} end)
                        + (if $per != "" then {person: $per} else {} end)
                        + (if $lim != "" then {limit: ($lim | split(",") | map(select(. != "")))} else {} end)
                        + (if $sy == 1 then {stays: true} else {} end)
                        + (if $tm != "" then {terminal: ($tm | tonumber)} else {} end)) as $new
            | ([.[$l][] | select(if $tm != "" then (.terminal | tostring) == $tm else $l == "needs" and del(.id, .at) == $new end)][0]) as $o
            | if $o != null and $tm == "" then .added_id = $o.id
              elif $o != null then .added_id = $o.id | .[$l] |= map(if .id == $o.id then {id: $o.id, at: $now} + $new else . end)
              else .added_id = .next_id | .[$l] += [{id: .next_id, at: $now} + $new] | .next_id += 1 end' \
        --argjson ps "$pj" --argjson fj "$fj" --argjson g "$group" --argjson sy "$stays" \
        --arg per "$person" --arg lim "$limit" --arg ti "$title" --arg pn "$pane" --arg tm "$terminal" --arg l "$list" --arg t "$text" --arg lane "$lane" --arg repo "$repo" --arg ref "$ref"
    # the digest line that an older release wrote in place of this need
    [ "$list" != needs ] || person_line_over "$person" "$session" "$lane" "$repo" "$(if [ "$group" -eq 1 ] || [ -z "$title" ]; then printf '%s' "${text%%$'\n'*}"; else printf '%s' "$title"; fi)"
    printf 'ADDED %s %s\n' "$list" "$added" ;;
del)
    need_list
    [ -n "$id" ] || [ -n "$lane" ] || [ -n "$terminal" ] || usage "session.sh del --list LIST (--id N | --lane L | --terminal N)"
    [ -z "$terminal" ] || only_terminal
    [ -f "$file" ] || die "NO SESSION $session ($file)" 6
    case "$id" in '' | *[!0-9]*) [ -z "$id" ] || die "--id must be a number" 2 ;; esac
    hit="$(jq -r --arg l "$list" --arg id "$id" --arg lane "$lane" --arg tm "$terminal" \
        '[.[$l] // [] | .[] | select(($id != "" and (.id | tostring) == $id) or ($lane != "" and .lane == $lane) or ($tm != "" and (.terminal | tostring) == $tm))] | length' <<<"$(read_json "$file")")"
    [ "${hit:-0}" -gt 0 ] || die "NO ITEM in $list${id:+ with id $id}${lane:+ for lane $lane}${terminal:+ for terminal $terminal}" 6
    if [ "$list" = needs ] && [ "${HERDR_GRAPH_TERMINAL_ITEM:-}" != 1 ]; then
        pairs="$(read_json "$file" | jq -c --arg id "$id" --arg lane "$lane" \
            '(.needs // [])[] | select(($id != "" and (.id | tostring) == $id) or ($lane != "" and .lane == $lane)) | select(.pane != null or .terminal != null)')"
        while IFS= read -r one; do [ -z "$one" ] || pair_end "$one"; done <<<"$pairs"
    fi
    update '.[$l] |= map(select(($id != "" and (.id | tostring) == $id) or ($lane != "" and .lane == $lane) or ($tm != "" and (.terminal | tostring) == $tm) | not))' \
        --arg l "$list" --arg id "$id" --arg lane "$lane" --arg tm "$terminal"
    printf 'DELETED %s %s\n' "$list" "$hit" ;;
idea)
    # the user's own notes: ideas not yet a lane, each a name with its entries (the note skill)
    case "$sub" in
        add | show | del)
            [ "$name_given" -eq 1 ] || usage "session.sh idea add --name NAME --text T | show --name NAME | del --name NAME"
            case "$name" in
                '' | *[[:cntrl:]]*) die "--name must be one line of text, not empty" 2 ;;
            esac
            [ "${#name}" -le 80 ] || die "--name is at most 80 characters" 2 ;;
        list) ;;
        *) usage "session.sh idea add|list|show|del [--name NAME] [--text T]" ;;
    esac
    case "$sub" in
        add)
            [ -n "$text" ] || usage "session.sh idea add --name NAME --text T"
            no_secret "$name" "$text"
            update 'if any(.ideas[]; .name == $n) then .ideas |= map(if .name == $n then .entries += [{text: $t, at: $now}] else . end)
                    else .ideas += [{name: $n, at: $now, entries: [{text: $t, at: $now}]}] end' --arg n "$name" --arg t "$text"
            count="$(read_json "$file" | jq -r --arg n "$name" '[.ideas[] | select(.name == $n)][0].entries | length')"
            if [ "$count" -le 1 ]; then printf 'NOTE ADDED %s\n' "$name"; else printf 'NOTE APPENDED %s (%s)\n' "$name" "$count"; fi ;;
        list)
            ideas='[]'
            [ ! -f "$file" ] || ideas="$(read_json "$file" | jq -c '.ideas // []')" || die "could not read $file"
            if [ "$as_json" -eq 1 ]; then printf '%s\n' "$ideas"
            elif [ "$(jq 'length' <<<"$ideas")" -eq 0 ]; then echo "NO NOTES"
            else jq -r '.[] | "\(.name) (\(.entries | length))"' <<<"$ideas"; fi ;;
        show | del)
            [ -f "$file" ] || die "NO NOTE $name (no session $session)" 6
            one="$(read_json "$file" | jq -c --arg n "$name" '[(.ideas // [])[] | select(.name == $n)][0] // empty')"
            [ -n "$one" ] || die "NO NOTE $name" 6
            if [ "$sub" = show ]; then
                printf '%s\n' "$name"
                jq -r '.entries[] | "  \(.at) \(.text)"' <<<"$one"
            else
                update '.ideas |= map(select(.name != $n))' --arg n "$name"
                printf 'NOTE DELETED %s\n' "$name"
            fi ;;
    esac ;;
show)
    [ -f "$file" ] || die "NO SESSION $session ($file)" 6
    if [ "$as_json" -eq 1 ]; then read_json "$file"; else cat "$file"; fi ;;
migrate-queued)
    # the queued entries of an older session file become queued lanes (lane.sh new --queued
    # --after user by default: none starts before the user says so), each on branch feat/<lane>; a moved entry leaves
    # the session file, one that cannot move stays and says why
    [ -f "$file" ] || die "NO SESSION $session ($file)" 6
    moved=0 left=0
    while IFS=$'\037' read -r qid qlane qrepo qref qtext; do
        [ -n "$qid" ] || continue
        if [ -z "$qlane" ]; then
            printf 'NOT MIGRATED #%s: no lane name; queue it with lane.sh new --queued, then session.sh del --list queued --id %s\n' "$qid" "$qid"
            left=$((left + 1)); continue
        fi
        largs=(new --repo "${qrepo:-$(pwd)}" --lane "$qlane" --pattern "$pattern" --idea "$qtext" --branch "feat/$qlane" --queued --after "$mafter" --input epic=none
            --why "${why:-moved from the queued entries of the session file}")
        [ -z "$words" ] || largs+=(--words "$words")
        [ -z "$gate" ] || largs+=(--gate "$gate")
        [ -z "$qref" ] || [ ! -f "$qref" ] || largs+=(--brief "$qref")
        if out="$(bash "$HERE/lane.sh" ${largs[@]+"${largs[@]}"} 2>&1)"; then
            update '.queued |= map(select((.id | tostring) != $id))' --arg id "$qid"
            printf 'MIGRATED #%s %s%s\n' "$qid" "$qlane" "$([ -z "$qref" ] || [ -f "$qref" ] || printf ' (its brief %s is gone)' "$qref")"
            moved=$((moved + 1))
        else
            printf 'NOT MIGRATED #%s %s: %s\n' "$qid" "$qlane" "$(head -1 <<<"$out")"
            left=$((left + 1))
        fi
    done < <(read_json "$file" | jq -r '(.queued // [])[] | [(.id | tostring), (.lane // ""), (.repo // ""), (.ref // ""), (.text // "" | gsub("[\n\t\u001f]"; " "))] | join("\u001f")')
    printf 'MIGRATED %s\n' "$moved"
    [ "$left" -eq 0 ] || exit 1 ;;
rename-lane)
    [ -n "$repo" ] && [ -n "$lane" ] && [ -n "$to" ] || usage "session.sh rename-lane --repo R --lane OLD --to NEW"
    entry="$(repo_entry "$repo")" || die "$repo is not in a git repository" 2
    repo="${entry#*$'\t'}" own="$session"
    for file in "$dir"/*.yaml; do
        [ -f "$file" ] || continue
        session="$(basename "$file" .yaml)"
        # a need that names no repository is of the lane only in the lane's own session (--session)
        bare=0; [ "$session" != "$own" ] || bare=1
        read_json "$file" 2>/dev/null | jq -e --argjson b "$bare" --arg o "$repo|$lane" --arg r "$repo" --arg l "$lane" '([.[]? | objects | (.lanes // {}) | objects | has($o)] | any) or any((.needs // [])[]; .lane == $l and (.repo == $r or ($b == 1 and (.repo // "") == "")))' >/dev/null 2>&1 || continue
        # its settings, and its open needs
        update 'map_values(if type == "object" and ((.lanes // null) | type) == "object" then .lanes |= with_entries(if .key == $o then .key = $n else . end) else . end)
            | .needs |= map(if .lane == $l and (.repo == $r or ($b == 1 and (.repo // "") == "")) then .lane = $t else . end)' \
            --arg o "$repo|$lane" --arg n "$repo|$to" --argjson b "$bare" --arg r "$repo" --arg l "$lane" --arg t "$to"
        printf 'RENAMED %s %s in session %s\n' "$lane" "$to" "$session"
    done ;;
path) printf '%s\n' "$file" ;;
afk)
    case "$sub" in
        on)
            case "$until" in '' | [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) ;; *) die "--until must be a UTC time like 2026-11-27T22:00:00Z" 2 ;; esac
            update '.afk = {state: "on", since: $now, until: $u}' --arg u "$until"
            afk_line "$session"
            [ -z "$afkold" ] || printf 'NOTE: %s: gone, and ignored: AFK is one way of work for every lane (references/needs-person.md)\n' "$afkold"
            printf 'Lanes work to their end without you.'
            afk_unmerged | paste -s -d ',' - | sed 's/,/, /g; s/\(..*\)/ auto-merge is off for: \1: their finished lanes stop at "ready to merge"./'
            echo "AFK cannot answer this chat's own permission prompt: one of those stops everything until you answer it. Permission settings are not changed for AFK." ;;
        off)
            update '.afk = {state: "off", ended: $now}'
            echo "AFK off"
            # a prepared terminal of an older release that waits with no item gets it now
            [ ! -e "$(state_root)/terminals.json" ] || bash "$HERE/terminal.sh" back --session "$session" >/dev/null 2>&1 || true
            echo "Show the digest (decide.sh digest), then run decide.sh seen. What only you can do waits under NEEDS YOU: ask each open item once (session.sh show, engine.sh status; with auto-ask on, an event names each one)." ;;
        status) afk_line "$session" ;;
        *) usage "session.sh afk on|off|status" ;;
    esac ;;
setting)
    # one command for every setting (plan G.1); the toggle commands stay as its aliases
    name="${args[1]:-}" value="${args[2]:-}"
    rest=(--session "$session")
    [ -z "$repo" ] || rest+=(--repo "$repo")
    [ -z "$lane" ] || rest+=(--lane "$lane")
    [ "$pattern_given" -eq 0 ] || rest+=(--pattern "$pattern")
    [ -z "$text" ] || rest+=(--text "$text")
    [ -z "$method" ] || rest+=(--method "$method")
    case "$name" in
        auto-merge | auto-done | auto-close | auto-open-plans | auto-open-files | close-on-merge | auto-update) exec bash "$0" "$(printf '%s' "$name" | tr -d -)" "$value" ${rest[@]+"${rest[@]}"} ;;
        afk) exec bash "$0" afk "$value" ${rest[@]+"${rest[@]}"} ;;
        auto-ask) exec bash "$0" autoask "$value" ${rest[@]+"${rest[@]}"} ;;
        wait-guard) exec bash "$0" waitguard "$value" ${rest[@]+"${rest[@]}"} ;;
        session-monitor) exec bash "$0" sessionmonitor "$value" ${rest[@]+"${rest[@]}"} ;;
        closed-keep) exec bash "$0" closedkeep "$value" ${rest[@]+"${rest[@]}"} ;;
        pr-abbrev) exec bash "$0" prabbrev "$value" ${rest[@]+"${rest[@]}"} ;;
        feedback) case "$value" in on | off) exec bash "$0" set --key feedback --value "$value" ${rest[@]+"${rest[@]}"} ;; *) usage "session.sh setting feedback on|off" ;; esac ;;
        prune | ignore-ci | ci-local | gates | gate-policy) exec bash "$0" "$name" "$value" ${rest[@]+"${rest[@]}"} ;;
        preferred-agents) exec bash "$0" preferredagents "$value" ${rest[@]+"${rest[@]}"} ;;
        artifact-proofs) exec bash "$0" artifactproofs "$value" ${rest[@]+"${rest[@]}"} ;;
        auto-resolve-conflicts) exec bash "$0" autoresolve "$value" ${rest[@]+"${rest[@]}"} ;;
        *) usage "session.sh setting afk|auto-ask|wait-guard|auto-merge|auto-done|auto-close|auto-open-plans|auto-open-files|close-on-merge|prune|auto-update|feedback|session-monitor|ignore-ci|ci-local|gates|gate-policy|preferred-agents|artifact-proofs|auto-resolve-conflicts on|off|status [--repo DIR [--lane L]] (preferred-agents: directives, status or clear; gate-policy: a preset, custom --text T, status or clear; --pattern TYPE; closed-keep: N, all, clear or status [--repo DIR]; pr-abbrev: ABBR, clear or status --repo DIR)" ;;
    esac ;;
closedkeep)
    # closed-keep (src/afk.sh closedkeep_state): a repository value or the user default, never a session's
    [ -z "$lane" ] || die "closed-keep has no lane scope: --repo DIR or the user default" 2
    kroot="" kfile="$(closedkeep_user_file)"
    if [ -n "$repo" ]; then
        entry="$(repo_entry "$repo")" || die "$repo is not in a git repository" 2
        kroot="${entry#*$'\t'}" kfile="${entry%%$'\t'*}/herdr-graph/closed-keep"
    fi
    case "$sub" in
        status)
            if [ -n "$kroot" ]; then roots="$kroot"; else roots="$(lane_repos)"; fi
            while IFS= read -r r; do
                [ -n "$r" ] || continue
                kv="$(closedkeep_state "$r")"
                printf 'CLOSED-KEEP %s %s (%s)\n' "$r" "${kv%%$'\t'*}" "${kv#*$'\t'}"
            done <<<"$roots"
            if [ -z "$kroot" ]; then
                kv=""; { read -r kv <"$kfile"; } 2>/dev/null
                closedkeep_valid "$kv" || kv="none"
                printf 'CLOSED-KEEP user default %s\n' "$kv"
            fi ;;
        clear)
            lock_in "${kfile%/*}"
            rm -f "$kfile"
            unlock
            if [ -n "$kroot" ]; then printf 'CLOSED-KEEP cleared for %s: %s\n' "$kroot" "$(closedkeep_state "$kroot" | tr '\t' ' ')"
            else echo "CLOSED-KEEP user default cleared"; fi ;;
        *)
            closedkeep_valid "$sub" || die "closed-keep takes all or a whole number from 1 to 10000 (or clear, status)" 2
            # a temporary file and a rename, under the folder's lock
            lock_in "${kfile%/*}"
            tmp="$(mktemp "$kfile.XXXXXX")" || { unlock; die "could not write $kfile"; }
            if ! { printf '%s\n' "$sub" >"$tmp" && mv -f "$tmp" "$kfile"; }; then rm -f "$tmp"; unlock; die "could not write $kfile"; fi
            unlock
            if [ -n "$kroot" ]; then printf 'CLOSED-KEEP %s for %s\n' "$sub" "$kroot"
            else printf 'CLOSED-KEEP %s as the user default\n' "$sub"; fi ;;
    esac ;;
prabbrev)
    # pr-abbrev (src/common.sh prabbrev_state): a repository value only, no session or lane scope
    [ -n "$repo" ] && [ -z "$lane" ] || die "pr-abbrev needs --repo DIR and has no lane scope" 2
    entry="$(repo_entry "$repo")" || die "$repo is not in a git repository" 2
    kroot="${entry#*$'\t'}"; kfile="$(lane_dir "$kroot")/pr-abbrev"
    case "$sub" in
        status)
            kv="$(prabbrev_state "$kroot")"
            if [ -n "$kv" ]; then printf 'PR-ABBREV %s %s (%s)\n' "$kroot" "${kv%%$'\t'*}" "${kv#*$'\t'}"
            else printf 'PR-ABBREV %s none (the panel makes one from the name %s)\n' "$kroot" "$(prabbrev_name "$kroot")"; fi ;;
        clear)
            lock_in "${kfile%/*}"
            rm -f "$kfile"
            unlock
            printf 'PR-ABBREV cleared for %s\n' "$kroot" ;;
        *)
            prabbrev_valid "$sub" || die "pr-abbrev takes 1 to 8 letters or digits (or clear, status)" 2
            mkdir -p "${kfile%/*}"
            lock_in "${kfile%/*}"
            tmp="$(mktemp "$kfile.XXXXXX")" || { unlock; die "could not write $kfile"; }
            if ! { printf '%s\n' "$sub" >"$tmp" && mv -f "$tmp" "$kfile"; }; then rm -f "$tmp"; unlock; die "could not write $kfile"; fi
            unlock
            printf 'PR-ABBREV %s for %s\n' "$sub" "$kroot" ;;
    esac ;;
sessionmonitor)
    # the session monitor (off by default; session scope only): one monitor lane per session that
    # watches every open lane and the host health (session-monitor.sh, the session-monitor skill)
    [ -z "$repo$lane" ] || die "session-monitor has the session scope only: no --repo or --lane" 2
    case "$sub" in
        on | off) update '.sessionmonitor = $v' --arg v "$sub"; printf 'SESSION-MONITOR %s for this session\n' "$sub" ;;
        clear) update 'del(.sessionmonitor)'; echo "SESSION-MONITOR cleared for this session: off (default)" ;;
        status) printf 'SESSION-MONITOR %s\n' "$(sessionmonitor_state "$session")" ;;
        *) usage "session.sh setting session-monitor on|off|status|clear" ;;
    esac ;;
autoask)
    [ -z "$repo$lane" ] || die "auto-ask has the session scope only: no --repo or --lane" 2
    case "$sub" in
        on | off) update '.autoask = $v' --arg v "$sub"; printf 'AUTO-ASK %s for this session\n' "$sub" ;;
        status) printf 'AUTO-ASK %s\n' "$(autoask_state "$session")" ;;
        *) usage "session.sh autoask on|off|status" ;;
    esac ;;
waitguard)
    [ -z "$repo$lane" ] || die "wait-guard has the session scope only: no --repo or --lane" 2
    case "$sub" in
        on | off) update '.waitguard = $v' --arg v "$sub"; printf 'WAIT-GUARD %s for this session\n' "$sub" ;;
        status) printf 'WAIT-GUARD %s\n' "$(waitguard_state "$session")" ;;
        *) usage "session.sh setting wait-guard on|off|status" ;;
    esac ;;
chat-rules)
    [ "$sub" = status ] || [ -f "$file" ] || die "NO SESSION $session ($file)" 6
    case "$sub" in
        given) update "$CHAT_RULES_GIVEN_JQ" --argjson n "$(chat_rules_number)" --argjson fresh "$fresh" ;;
        forget) update 'del(.chatrules)' ;;
        stopped)
            update "$CHAT_RULES_STOPPED_JQ" --argjson n "$(chat_rules_number)" --argjson t "$(date +%s)" --arg client "$value"
            jq -r '.chatrules.act // empty' "${file%.yaml}.json" ;;
        status) chat_rules_line "$session" ;;
        *) usage "session.sh chat-rules given [--fresh] | stopped [--value CLIENT] | forget | status" ;;
    esac ;;
automerge | autodone | autoclose | autoopenplans | autoopenfiles | closeonmerge | prune | ignore-ci | ci-local | gates)
    root=""
    if [ -n "$repo" ] || [ -n "$lane" ]; then
        entry="$(repo_entry "${repo:-$(pwd)}")" || die "${repo:-$(pwd)} is not in a git repository" 2
        root="${entry#*$'\t'}"
    fi
    case "$sub" in
        clear)
            if [ -z "$root" ]; then update 'del(.[$k])' --arg k "$cmd"
            elif [ -n "$lane" ]; then update 'del(.[$k].lanes[$r + "|" + $l])' --arg k "$cmd" --arg r "$root" --arg l "$lane"
            else update 'del(.[$k].repos[$r])' --arg k "$cmd" --arg r "$root"; fi
            printf '%s cleared for %s\n' "$(printf '%s' "$cmd" | tr '[:lower:]' '[:upper:]')" "${lane:+lane $lane of }${root:-this session}"
            [ "$cmd" != ignore-ci ] || gp_unaware "$session" "$root" "" "$lane" ignore-ci ;;
        on | off)
            if [ -n "$lane" ]; then
                update '.[$k].lanes[$r + "|" + $l] = $v' --arg k "$cmd" --arg r "$root" --arg l "$lane" --arg v "$sub"
            elif [ -n "$root" ]; then
                update '.[$k].repos[$r] = $v' --arg k "$cmd" --arg r "$root" --arg v "$sub"
            elif [ "$sub" = off ]; then
                update '.[$k] = {session: "off", repos: {}, lanes: {}}' --arg k "$cmd"
            else
                update '.[$k].session = "on"' --arg k "$cmd"
            fi
            printf '%s %s for %s\n' "$(printf '%s' "$cmd" | tr '[:lower:]' '[:upper:]')" "$sub" "${lane:+lane $lane of }${root:-this session}"
            if [ "$cmd" = ignore-ci ]; then
                [ "$sub" = off ] || [ -n "$lane" ] || ignoreci_offs "$root"
                # the agents at work whose brief says another thing about CI
                gp_unaware "$session" "$root" "" "$lane" ignore-ci
            fi ;;
        status)
            [ -z "$root" ] || repo_setting "$cmd" "$root" >/dev/null
            printf '%s %s\n' "$(printf '%s' "$cmd" | tr '[:lower:]' '[:upper:]')" "$(setting_state "$cmd" "$session" "${root:-}" "$lane")"
            if [ -z "$root" ]; then
                session_json "$session" | jq -r --arg k "$cmd" '(.[$k] // {}) as $a | (($a.repos // {}) | to_entries[] | "  repository \(.key): \(.value)"),
                    (($a.lanes // {}) | to_entries[] | "  lane \(.key | split("|") | "\(.[1]) of \(.[0])"): \(.value)")'
            fi
            [ "$cmd" != ignore-ci ] || [ -n "$lane" ] || ignoreci_offs "$root" ;;
        *) usage "session.sh $cmd on|off|status [--repo DIR [--lane L]]" ;;
    esac ;;
preferredagents)
    # which agent kinds run which scenario (src/prefs.sh): a default list and per-scenario
    # overrides, for the session, one repository or one lane; the narrowest scope wins whole
    root=""
    if [ -n "$repo" ] || [ -n "$lane" ]; then
        entry="$(repo_entry "${repo:-$(pwd)}")" || die "${repo:-$(pwd)} is not in a git repository" 2
        root="${entry#*$'\t'}"
    fi
    if [ -n "$lane" ]; then ppath='.preferredagents.lanes[$r + "|" + $l]' where="lane $lane of $root"
    elif [ -n "$root" ]; then ppath='.preferredagents.repos[$r]' where="$root"
    else ppath='.preferredagents.session' where="this session"; fi
    case "$sub" in
        status)
            st="$(prefs_state "$session" "$root" "$lane")"
            jq -r 'if .scope == "default" then "PREFERRED-AGENTS any (default)" else "PREFERRED-AGENTS \(.text) (\(.scope))" end' <<<"$st"
            [ -n "$root" ] || session_json "$session" | jq -r '(.preferredagents // {}) as $p | (($p.repos // {}) | to_entries[] | "  repository \(.key): \(.value.text)"),
                (($p.lanes // {}) | to_entries[] | "  lane \(.key | split("|") | "\(.[1]) of \(.[0])"): \(.value.text)")' ;;
        clear)
            # only the named scope: a session clear keeps the repository and lane entries
            update "del($ppath)" --arg r "$root" --arg l "$lane"
            printf 'PREFERRED-AGENTS cleared for %s\n' "$where" ;;
        *)
            no_secret "$sub"
            spec="$(prefs_parse "$sub")" || exit 2
            ptext="$(prefs_text "$spec")"
            update "$ppath = {text: \$t, spec: \$sp}" --arg r "$root" --arg l "$lane" --arg t "$ptext" --argjson sp "$spec"
            printf 'PREFERRED-AGENTS %s for %s\n' "$ptext" "$where"
            for k in $(jq -r '[.default, (.scenarios // {})[]] | map(select(type == "array")) | add // [] | unique | .[]' <<<"$spec"); do
                agentcmd_installed "$k" || printf 'NOTE %s is not installed here: kind.sh ignores it, with a warning, until it is\n' "$k"
            done ;;
    esac ;;
gate-policy)
    root=""
    [ "$pattern_given" -eq 0 ] || [ -z "$lane" ] || die "gate-policy: --pattern or --lane, not both" 2
    [ "$pattern_given" -eq 0 ] || [ "$(slug "$pattern")" = "$pattern" ] || die "--pattern must be a lane type's name, for example $(slug "$pattern")" 2
    if [ -n "$repo" ] || [ -n "$lane" ]; then
        entry="$(repo_entry "${repo:-$(pwd)}")" || die "${repo:-$(pwd)} is not in a git repository" 2
        root="${entry#*$'\t'}"
    fi
    # the scope as a jq path, and its words
    if [ -n "$lane" ]; then gpath='.gatepolicy.lanes[$r + "|" + $l]' where="lane $lane of $root"
    elif [ "$pattern_given" -eq 1 ]; then gpath='.gatepolicy.patterns[$p]' where="lane type $pattern"
    elif [ -n "$root" ]; then gpath='.gatepolicy.repos[$r]' where="$root"
    else gpath='.gatepolicy.session' where="this session"; fi
    # the scope for gp_unaware: a lane type is one of every repository
    gtype="" groot="$root"
    [ "$pattern_given" -eq 0 ] || { gtype="$pattern" groot=""; }
    case "$sub" in
        status)
            [ -n "$root" ] || root="$(gp_root "$(pwd)")"
            gp_status "$session" "$root" ;;
        clear)
            if [ "$where" = "this session" ]; then update 'del(.gatepolicy)'; else update "del($gpath)" --arg r "$root" --arg l "$lane" --arg p "$pattern"; fi
            printf 'GATE-POLICY cleared for %s\n' "$where"
            gp_unaware "$session" "$groot" "$gtype" "$lane" ;;
        *)
            gp_check_value "$sub" "$text"
            no_secret "$text"
            [ "$sub" = custom ] || text=""
            update "$gpath = {preset: \$v, text: \$t}" --arg r "$root" --arg l "$lane" --arg p "$pattern" --arg v "$sub" --arg t "$text"
            printf 'GATE-POLICY %s for %s\n' "$sub" "$where"
            gp_unaware "$session" "$groot" "$gtype" "$lane" ;;
    esac ;;
artifactproofs)
    # artifact-proofs (src/artifactproofs.sh): off by default; scopes as gate-policy
    root=""
    [ "$pattern_given" -eq 0 ] || [ -z "$lane" ] || die "artifact-proofs: --pattern or --lane, not both" 2
    [ "$pattern_given" -eq 0 ] || [ "$(slug "$pattern")" = "$pattern" ] || die "--pattern must be a lane type's name, for example $(slug "$pattern")" 2
    if [ -n "$repo" ] || [ -n "$lane" ]; then
        entry="$(repo_entry "${repo:-$(pwd)}")" || die "${repo:-$(pwd)} is not in a git repository" 2
        root="${entry#*$'\t'}"
    fi
    if [ -n "$lane" ]; then apath='.artifactproofs.lanes[$r + "|" + $l]' where="lane $lane of $root"
    elif [ "$pattern_given" -eq 1 ]; then apath='.artifactproofs.patterns[$p]' where="lane type $pattern"
    elif [ -n "$root" ]; then apath='.artifactproofs.repos[$r]' where="$root"
    else apath='.artifactproofs.session' where="this session"; fi
    case "$sub" in
        status) ap_status "$session" "$root" ;;
        clear)
            if [ "$where" = "this session" ]; then update 'del(.artifactproofs)'; else update "del($apath)" --arg r "$root" --arg l "$lane" --arg p "$pattern"; fi
            printf 'ARTIFACT-PROOFS cleared for %s\n' "$where" ;;
        on | off)
            [ "$sub" = on ] || [ -z "$text" ] || die "artifact-proofs: --text goes with on" 2
            no_secret "$text"
            text="$(printf '%s' "$text" | tr '\t\n\r' '   ')"
            update "$apath = {state: \$v, text: \$t}" --arg r "$root" --arg l "$lane" --arg p "$pattern" --arg v "$sub" --arg t "$text"
            printf 'ARTIFACT-PROOFS %s for %s%s\n' "$sub" "$where" "${text:+ (extra: $text)}"
            if [ "$sub" = on ]; then ap_setup_line; echo "  preview: $(ap_preview)"; fi ;;
        *) usage "session.sh setting artifact-proofs on|off|status|clear [--text T] [--repo DIR [--lane L] | --pattern TYPE]" ;;
    esac ;;
autoresolve)
    # auto-resolve-conflicts (src/autoresolve.sh): off by default; scopes as artifact-proofs
    root=""
    [ "$pattern_given" -eq 0 ] || [ -z "$lane" ] || die "auto-resolve-conflicts: --pattern or --lane, not both" 2
    [ "$pattern_given" -eq 0 ] || [ "$(slug "$pattern")" = "$pattern" ] || die "--pattern must be a lane type's name, for example $(slug "$pattern")" 2
    case "$method" in "" | merge | rebase) ;; *) die "auto-resolve-conflicts: --method is merge or rebase" 2 ;; esac
    if [ -n "$repo" ] || [ -n "$lane" ]; then
        entry="$(repo_entry "${repo:-$(pwd)}")" || die "${repo:-$(pwd)} is not in a git repository" 2
        root="${entry#*$'\t'}"
    fi
    if [ -n "$lane" ]; then rpath='.autoresolve.lanes[$r + "|" + $l]' where="lane $lane of $root"
    elif [ "$pattern_given" -eq 1 ]; then rpath='.autoresolve.patterns[$p]' where="lane type $pattern"
    elif [ -n "$root" ]; then rpath='.autoresolve.repos[$r]' where="$root"
    else rpath='.autoresolve.session' where="this session"; fi
    case "$sub" in
        status) ar_status "$session" "$root" ;;
        clear)
            if [ "$where" = "this session" ]; then update 'del(.autoresolve)'; else update "del($rpath)" --arg r "$root" --arg l "$lane" --arg p "$pattern"; fi
            printf 'AUTO-RESOLVE-CONFLICTS cleared for %s\n' "$where" ;;
        on | off)
            [ "$sub" = on ] || { [ -z "$text" ] && [ -z "$method" ]; } || die "auto-resolve-conflicts: --method and --text go with on" 2
            no_secret "$text"
            text="$(printf '%s' "$text" | tr '\t\n\r' '   ')"
            update "$rpath = {state: \$v, method: \$m, text: \$t}" --arg r "$root" --arg l "$lane" --arg p "$pattern" --arg v "$sub" --arg m "${method:-merge}" --arg t "$text"
            if [ "$sub" = on ]; then
                printf 'AUTO-RESOLVE-CONFLICTS on for %s, method %s%s\n' "$where" "${method:-merge}" "${text:+ (extra: $text)}"
                [ "${method:-merge}" = merge ] || echo "  rebase rewrites the lane branch: the implementer pushes with --force-with-lease"
            else printf 'AUTO-RESOLVE-CONFLICTS off for %s\n' "$where"; fi ;;
        *) usage "session.sh setting auto-resolve-conflicts on|off|status|clear [--method merge|rebase] [--text T] [--repo DIR [--lane L] | --pattern TYPE]" ;;
    esac ;;
autoupdate)
    root=""
    if [ -n "$repo" ]; then
        entry="$(repo_entry "$repo")" || die "$repo is not in a git repository" 2
        root="${entry#*$'\t'}"
    fi
    case "$sub" in
        on | off)
            if [ -n "$root" ]; then
                update '.autoupdate.repos[$r] = $v' --arg r "$root" --arg v "$sub"
            elif [ "$sub" = off ]; then
                update '.autoupdate = {session: "off", repos: {}}'
            else
                update '.autoupdate.session = "on"'
            fi
            printf 'AUTOUPDATE %s for %s\n' "$sub" "${root:-this session}" ;;
        status)
            printf 'AUTOUPDATE %s\n' "$(autoupdate_state "$session" "$root")"
            [ -n "$root" ] || session_json "$session" | jq -r '((.autoupdate.repos // {}) | to_entries[] | "  repository \(.key): \(.value)")' ;;
        *) usage "session.sh autoupdate on|off|status [--repo DIR]" ;;
    esac ;;
stamp)
    [ -f "$file" ] || die "NO SESSION: $session" 6
    update '.'
    printf 'STAMPED %s plugin_version = %s\n' "$session" "$(plugin_version)" ;;
find)
    [ -n "$pane" ] || usage "session.sh find --pane P"
    pane_session "$pane" || exit 1 ;;
*) usage "$USAGE" ;;
esac
