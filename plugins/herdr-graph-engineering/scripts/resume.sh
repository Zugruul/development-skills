#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# resume.sh -- everything the orchestrator needs after a compaction or in a new session, in one block.
# Reads only (except --out and the hook's snapshot file). Any client: run it and follow it.
# Usage: resume.sh [--session NAME] [--repo DIR]... [--fetch] [--out FILE]
#        resume.sh --hook pre-compact|session-start      (Claude Code hooks; see hooks/hooks.json)
# Lanes come from every repository that may hold lanes (lane_repos in src/common.sh), the --repo
# ones and the repositories named in the session file. Per open lane: its nodes, its agents (live state from
# `herdr agent list`, or gone; drift.sh --quiet first reads finished agents' RESULT lines, so a
# node an agent finished or asked about before it was recorded shows that), the open question, pull requests (the engine's facts; --fetch first refreshes
# the facts cache, ghfacts.sh refresh, then runs a tick that acts on them: ready and land), the done checks and the extra ones, its notes, and the next action. Then the queued lanes
# (state queued, with their start condition; old session entries not migrated yet). Then the session
# file: standing answers (and the standing kind and dialog choices kept in the
# scratch folder), renames, notes and files.
# While the engine loop runs and each repository's view.json is newer than its open lane files and
# live.json (view_changes below), the view is read as it is, with no drift.sh and no tick: the same
# block in a few seconds. While the loop runs and a lane file or live.json is newer than its view, the
# view is read at once too: each lane it changed says "changed since the last tick", a lane file the
# view lacks is named, and drift.sh and a tick run in the background. Else (no loop, no view, and
# with --fetch) drift.sh and a tick run first, as above.
# Without --session, the session is the one whose pane is $HERDR_PANE_ID (session.sh find).
#   --hook pre-compact     write a fresh block to <session folder>/<session>.resume.md
#   --hook session-start   the same, and print it as Claude Code additionalContext JSON
#                          (at startup, resume and after a compaction), with the SETTINGS block as a
#                          systemMessage, so the user sees every setting and its value
#        resume.sh --settings [--session NAME]   only the SETTINGS block
#   A hook does nothing outside the orchestrator's pane and never fails the chat.
#   A hook never waits for the full block (a held tick lock, gh, many lanes): it starts the refresh
#   detached and waits at most HERDR_GRAPH_HOOK_WAIT seconds (2) for it; after that it prints the
#   last snapshot, marked STALE, and the refresh rewrites the snapshot when it ends.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
ot_begin
# shellcheck source=src/copies.sh
. "$HERE/src/copies.sh"
# started from another copy of the plugin: run the copy the loop runs (src/copies.sh)
copy_handover resume.sh "$@"
# shellcheck source=src/state.sh
. "$HERE/src/state.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/chatrules.sh
. "$HERE/src/chatrules.sh"
# shellcheck source=src/goalline.sh
. "$HERE/src/goalline.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
case " $* " in *" --hook "*) epoch_guard --hook ;; *) epoch_guard ;; esac

USAGE="resume.sh --settings [--session NAME] | [--session NAME] [--repo DIR]... [--fetch] [--out FILE] | --hook pre-compact|session-start"
session="" repos="" fetch=0 out="" hook="" settings=0
while [ $# -gt 0 ]; do
    case "$1" in
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repos="$repos
$2"; shift 2 ;;
        --fetch) fetch=1; shift ;;
        --settings) settings=1; shift ;;
        --out) need_value "$1" $#; out="$2"; shift 2 ;;
        --hook) need_value "$1" $#; hook="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
# the resume time in the operation time log (src/optime.sh); a hook or --settings run is no resume
[ -n "$hook" ] || [ "$settings" -eq 1 ] || trap 'ot_end resume' EXIT

write_file() { # path, text: temporary file, then rename
    local tmp
    mkdir -p "$(dirname "$1")" 2>/dev/null
    tmp="$(mktemp "$1.XXXXXX" 2>/dev/null)" || return 1
    printf '%s\n' "$2" >"$tmp" && mv "$tmp" "$1"
}

# fresh_or_stale SNAPFILE DEADLINE RESUME-ARGS...: for a hook. Starts resume.sh RESUME-ARGS detached
# (one refresh per snapshot at a time), which writes SNAPFILE when it ends. Waits for it until
# DEADLINE ($SECONDS) and prints the fresh block; else the last snapshot with a STALE line; else a note.
fresh_or_stale() {
    local snap="$1" deadline="$2" pid
    shift 2
    pid="$(cat "${snap%.md}.pid" 2>/dev/null)"
    if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
        rm -f "${snap%.md}.done"
        (
            # the snapshot is a file: the hook gives the chat rules itself
            t="$(HERDR_GRAPH_RESUME_SNAPSHOT=1 bash "$HERE/resume.sh" "$@" 2>/dev/null)"
            [ -z "$t" ] || write_file "$snap" "$t"
            : >"${snap%.md}.done"
            rm -f "${snap%.md}.pid"
        ) </dev/null >/dev/null 2>&1 &
        pid=$!
        printf '%s\n' "$pid" >"${snap%.md}.pid"
    fi
    while [ "$SECONDS" -lt "$deadline" ] && [ ! -e "${snap%.md}.done" ] && kill -0 "$pid" 2>/dev/null; do sleep 0.1; done
    if [ -e "${snap%.md}.done" ] && [ -s "$snap" ]; then
        cat "$snap"
    elif [ -s "$snap" ]; then
        printf 'STALE: the block below is the last snapshot (its RESUME line has its time). A refresh is running and rewrites %s; resume.sh prints the live picture (it can take minutes while ticks and gates are busy).\n' "$snap"
        cat "$snap"
    else
        printf 'RESUME: no snapshot yet. A refresh is running and writes %s. Do now: run resume.sh (it can take minutes while ticks and gates are busy), then follow "After a compaction (or a new session)" in the orchestrate skill.\n' "$snap"
    fi
}

# Every setting of /herdr-graph-engineering:settings and its value. They live in the session file,
# so they persist across sessions and compactions.
settings_block() { # session
    local n t i=0 pids=()
    echo "SETTINGS (/herdr-graph-engineering:settings; kept in the session file across sessions and compactions)"
    # each line is its own command: they run at the same time, and print in this order
    t="$(mktemp -d)" || return 0
    for n in afk auto-ask wait-guard auto-merge auto-done auto-close auto-open-plans auto-open-files close-on-merge prune auto-update session-monitor ignore-ci ci-local gates gate-policy preferred-agents artifact-proofs auto-resolve-conflicts; do
        i=$((i + 1))
        bash "$HERE/session.sh" setting "$n" status --session "$1" </dev/null >"$t/$i" 2>/dev/null &
        pids+=("$!")
    done
    bash "$HERE/autocompact.sh" status </dev/null >"$t/$((i + 1))" 2>/dev/null &
    pids+=("$!")
    bash "$HERE/feedback.sh" state --session "$1" </dev/null >"$t/$((i + 2))" 2>/dev/null &
    pids+=("$!")
    # the display settings are in Herdr's config, not in the session file; no herdr: no line
    { ! herdr_bin || bash "$HERE/herdr-lists.sh" status; } </dev/null >"$t/$((i + 3))" 2>/dev/null &
    pids+=("$!")
    # only these: a bare wait also waits for a detached refresh or panel restore of this shell
    wait ${pids[@]+"${pids[@]}"}
    for ((n = 1; n <= i + 3; n++)); do sed 's/^/  /' "$t/$n"; done
    rm -rf "${t:?}"
}

if [ "$settings" -eq 1 ]; then
    require_tools jq yq git
    [ -z "$session" ] && [ -n "${HERDR_PANE_ID:-}" ] && session="$(bash "$HERE/session.sh" find --pane "$HERDR_PANE_ID" 2>/dev/null)"
    settings_block "${session:-graph}"
    exit 0
fi

if [ -n "$hook" ]; then
    # Claude Code hook: only in the orchestrator's pane, never an error.
    case "$hook" in pre-compact | session-start) ;; *) usage "$USAGE" ;; esac
    cat >/dev/null 2>&1
    [ -n "${HERDR_PANE_ID:-}" ] || exit 0
    for t in jq yq git; do command -v "$t" >/dev/null 2>&1 || exit 0; done
    # every client's session start keeps the engine's timer running (one process per user)
    [ "$hook" != session-start ] || bash "$HERE/engine.sh" loop --ensure >/dev/null 2>&1
    deadline=$((SECONDS + ${HERDR_GRAPH_HOOK_WAIT:-2}))
    # a Herdr restart moved this orchestrator to a new pane: the one session with its name gets
    # this pane (session_rebind), so its events reach it again
    rebind_here() {
        local list me s f hit=""
        herdr_bin && list="$(hx agent list 2>/dev/null)" || return 1
        me="$(jq -r --arg p "$HERDR_PANE_ID" '[.result.agents[]? | select(.pane_id == $p) | .name // ""][0] // ""' <<<"$list")"
        [[ "$me" =~ ^graph(-[0-9]+)?$ ]] || return 1
        for f in "$(session_dir)"/*.yaml; do
            [ -f "$f" ] || continue
            s="$(basename "$f" .yaml)"
            [ "$(session_json "$s" | jq -r --arg s "$s" 'if (.orchestrator // "") != "" then .orchestrator else $s end')" = "$me" ] || continue
            [ -z "$hit" ] || return 1
            hit="$s"
        done
        [ -n "$hit" ] && session_rebind "$hit" "$list" | jq -e --arg p "$HERDR_PANE_ID" '.pane_id == $p' >/dev/null 2>&1 && printf '%s\n' "$hit"
    }
    if ! name="$(bash "$HERE/session.sh" find --pane "$HERDR_PANE_ID" 2>/dev/null)" && ! name="$(rebind_here)"; then
        # an orchestrator whose session file was never written still gets the picture
        [ "$hook" = session-start ] && herdr_bin &&
            hx agent list 2>/dev/null | jq -e --arg p "$HERDR_PANE_ID" \
                'any(.result.agents[]?; .pane_id == $p and ((.name // "") | test("^graph(-[0-9]+)?$")))' >/dev/null 2>&1 || exit 0
        mkdir -p "$(session_dir)" 2>/dev/null
        text="$(chat_rules_text)
NOTE: there is no session file for this pane ($HERDR_PANE_ID), so queued lanes and standing answers are unknown here. Run start.sh first.
$(fresh_or_stale "$(session_dir)/pane-$(printf '%s' "$HERDR_PANE_ID" | tr -c 'A-Za-z0-9' '-').resume.md" "$deadline")"
        jq -n --arg c "$text" --arg m "$(settings_block graph)" '{systemMessage: $m, hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $c}}'
        exit 0
    fi
    # Herdr drops an agent's name at a restart: a resumed orchestrator with no name gets its
    # session's name back (as start.sh names it), then the panel restore runs, detached, which
    # replaces the stale panel shell the restart left (panel-action.sh restore)
    if herdr_bin && hx agent list 2>/dev/null | jq -e --arg p "$HERDR_PANE_ID" \
        'any(.result.agents[]?; .pane_id == $p and (.name // "") == "")' >/dev/null 2>&1; then
        orch="$(read_json "$(session_dir)/$name.yaml" 2>/dev/null | jq -r '.orchestrator // empty' 2>/dev/null)"
        if hx agent rename "$HERDR_PANE_ID" "${orch:-$name}" >/dev/null 2>&1; then
            (bash "$HERE/panel-action.sh" restore) </dev/null >/dev/null 2>&1 &
        fi
    fi
    # a new or compacted chat gets the chat rules, whatever number it had
    [ "$hook" != session-start ] || bash "$HERE/session.sh" chat-rules given --fresh --session "$name" >/dev/null 2>&1
    snap="$(session_dir)/$name.resume.md"
    text="$(fresh_or_stale "$snap" "$deadline" --session "${name:-graph}")"
    # the data rules of this computer: the state line, and its NEEDS YOU item while they are not set
    if [ "$hook" = session-start ]; then
        drline="$(bash "$HERE/data-rules.sh" needs --session "${name:-graph}" 2>/dev/null | head -1)"
        case "$drline" in "DATA RULES none" | "DATA RULES protected" | "") ;; *) text="$drline${text:+
$text}" ;; esac
        text="$(chat_rules_text)${text:+
$text}"
    fi
    [ "$hook" = session-start ] && [ -n "$text" ] &&
        jq -n --arg c "$text" --arg m "$(settings_block "$name")" '{systemMessage: $m, hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $c}}'
    exit 0
fi

require_tools jq yq git
[ -z "$session" ] && [ -n "${HERDR_PANE_ID:-}" ] && session="$(bash "$HERE/session.sh" find --pane "$HERDR_PANE_ID" 2>/dev/null)"
sess='{}' sfile=""
if [ -n "$session" ]; then
    sfile="$(session_dir)/$session.yaml"
    [ -f "$sfile" ] && sess="$(read_json "$sfile")"
fi
# Clients without a SessionStart hook (such as agy) run resume.sh directly: restore a dropped
# Herdr agent name on this pane when it matches the session's recorded pane and no other live agent holds it.
if [ -n "${HERDR_PANE_ID:-}" ] && [ -n "$session" ] && herdr_bin; then
    spane="$(jq -r '.pane // ""' <<<"$sess")"
    sorch="$(jq -r --arg s "$session" 'if (.orchestrator // "") != "" then .orchestrator else $s end' <<<"$sess")"
    if [ "$spane" = "$HERDR_PANE_ID" ] && [ -n "$sorch" ]; then
        slist="$(hx agent list 2>/dev/null || true)"
        if jq -e --arg p "$HERDR_PANE_ID" --arg n "$sorch" \
            'all(.result.agents[]?; .name != $n) and any(.result.agents[]?; .pane_id == $p and (.name // "") == "")' <<<"$slist" >/dev/null 2>&1; then
            hx agent rename "$HERDR_PANE_ID" "$sorch" >/dev/null 2>&1 || true
        fi
    fi
fi

# Every repository that may hold lanes.
repos="$repos
$(jq -r '[.queued, .standing, .renames, .notes, .files] | map(. // []) | add | .[] | .repo // empty' <<<"$sess")"
repos="$repos
$(lane_repos)"
rargs=() seen=""
while IFS= read -r r; do
    [ -n "$r" ] && [ -d "$r" ] || continue
    case "$seen" in *"|$r|"*) continue ;; esac
    seen="$seen|$r|"
    rargs+=(--repo "$r")
done <<EOF
$repos
EOF
[ "${#rargs[@]}" -gt 0 ] || rargs=(--repo "$(pwd)")

# view_changes: 1 (a tick must run first) unless the engine loop runs and each repository with open
# lane files has a view.json. Else it prints what is newer than a repository's view.json, one line
# "<path><TAB><what><TAB><repository>" each: a lane file, or the lane folder for its live.json (the
# agents' live state of each lane there); nothing when the view is current (drift.sh rebuilds the
# view after a read that changed it). A tick touches view.json also when its text is the same
# (src/view.sh view_put), so its time says when the view was last current; the loop ticks every
# minute and the hooks and lane writes start a tick at once. The view is read as it is: a tick of
# every repository here took most of resume's time (84 s on a host with 6 repositories).
view_changes() {
    local i r d f
    loop_pid_live || return 1
    for ((i = 1; i < ${#rargs[@]}; i += 2)); do
        r="${rargs[$i]}"
        d="$(lane_dir "$r" 2>/dev/null)" || return 1
        compgen -G "$d/*.yaml" >/dev/null || continue
        [ -f "$d/view.json" ] || return 1
        [ ! -e "$d/live.json" ] || [ "$d/view.json" -nt "$d/live.json" ] || printf '%s\t%s\t%s\n' "$d" "the agents' live state" "$r"
        for f in "$d"/*.yaml; do
            [ "$d/view.json" -nt "$f" ] || printf '%s\t%s\t%s\n' "$f" "its lane file" "$r"
        done
    done
}
# bg_tick: what the slow path ran first (drift.sh, then a tick), detached, one at a time: the next
# event or resume brings the new picture. Its pid file is written before it starts and removed
# last, by the tick's own process.
bg_tick() {
    local pf pid drift=0
    pf="$(dirname "$(session_dir)")/resume-tick.pid"
    pid="$(cat "$pf" 2>/dev/null)"
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && return 0
    mkdir -p "$(dirname "$pf")" 2>/dev/null
    printf '%s\n' "$$" >"$pf"
    herdr_bin && drift=1
    bash -c 'pf="$1" here="$2" drift="$3"; shift 3; printf "%s\n" "$$" >"$pf"
        [ "$drift" -eq 0 ] || bash "$here/drift.sh" --quiet "$@"
        bash "$here/engine.sh" tick --wait --no-gh "$@"
        rm -f "$pf"' _ "$pf" "$HERE" "$drift" ${rargs[@]+"${rargs[@]}"} </dev/null >/dev/null 2>&1 &
}
# only the open lanes (status.sh --open): the block shows no closed lane, and a repository keeps hundreds
changes=""
if [ "$fetch" -eq 0 ] && changes="$(view_changes)"; then
    view="$(bash "$HERE/status.sh" --json --open --cached ${rargs[@]+"${rargs[@]}"} 2>/dev/null)" || view="[]"
    [ -z "$changes" ] || bg_tick
else
    changes=""
    if [ "$fetch" -eq 1 ]; then
        # the tick reads only the cache: refresh it first (15 s gap per repository, never in backoff)
        bash "$HERE/ghfacts.sh" refresh ${rargs[@]+"${rargs[@]}"} >/dev/null 2>&1
        bash "$HERE/engine.sh" tick --act ${rargs[@]+"${rargs[@]}"} >/dev/null 2>&1
    fi
    # what finished agents printed as their RESULT line (drift.sh writes only its cache)
    herdr_bin && bash "$HERE/drift.sh" --quiet ${rargs[@]+"${rargs[@]}"} >/dev/null 2>&1
    view="$(bash "$HERE/status.sh" --json --open --wait ${rargs[@]+"${rargs[@]}"} 2>/dev/null)" || view="[]"
fi
[ -n "$view" ] || view="[]"

# Add each open lane's own facts that status.sh leaves out: done checks, extra ones, notes.
lanes="[]" seenfiles=""
while IFS="$(printf '\t')" read -r root lane; do
    [ -n "$lane" ] || continue
    f="$(lane_file "$root" "$lane")"
    extra='{}'
    [ -f "$f" ] && extra="$(read_json "$f" | jq -c '{cleanup: (.cleanup // ""), done: (.done // []), done_extra: (.done_extra // []), notes: (.notes // []), open_goals: [(.goals // [])[] | select(.ended == null) | {node, text}]}')"
    # what changed after the view: the lines of this lane come from the view before it
    changed="$(awk -F "\t" -v f="$f" -v d="$(dirname "$f")" '$1 == f || $1 == d {print $2}' <<<"$changes")"
    [ -f "$f" ] || changed="its lane file is gone (closed or removed)"
    extra="$(jq -c --arg c "$changed" '. + {changed: ($c | split("\n") | map(select(. != "")))}' <<<"$extra")"
    seenfiles="$seenfiles|$f|"
    # the view and one lane's notes can be larger than one argument may be: they go through files
    lanes="$(jq -c --slurpfile v <(printf '%s' "$view") --slurpfile e <(printf '%s' "$extra") --arg r "$root" --arg l "$lane" \
        '$e[0] as $e | $v[0] as $v | . + [($v[] | select(.root == $r and .lane == $l)) + $e]' <<<"$lanes")"
done < <(jq -r '.[] | select(.section != "closed") | [.root, .lane] | @tsv' <<<"$view")
# lane files the view does not hold yet: a lane made after the last tick
newlanes="$(awk -F "\t" -v seen="$seenfiles" '$1 ~ /\.yaml$/ && index(seen, "|" $1 "|") == 0 {n = $1; sub(/.*\//, "", n); sub(/\.yaml$/, "", n); print "lane " n " (repo " $3 "): new since the last tick, not in the view yet; the tick in the background adds it"}' <<<"$changes")"

# Per lane: the text block, and the next action (READY when ready.sh decides it).
LANE_JQ="$HISTORY_JQ$RETRY_TEXT_JQ$LANE_TYPE_JQ$ASK_WORDS_JQ"'
def one: gsub("[\r\n]+"; " ") | if length > 200 then .[0:200] + "..." else . end;
def openprs: [.prs[] | select(.state == "OPEN")];
def donecheck: if type == "string" then .
    elif .gate then "gate \(.gate)" elif .human then "human: \(.human)" else tostring end;
def donenext($l):
    [ $l.done[] | if . == "draft-pr" then
            (if ($l | openprs | length) > 0 then "check and record the draft PR #\(($l | openprs)[0].number)" else "have the implementer open the draft PR, then check and record it" end)
        elif . == "report" then "show the user the report"
        elif . == "posted-review" then "verify the posted reviews"
        elif type == "object" and .human then "ask the user: \(.human)"
        else empty end ]
    | (if length == 0 then "" else join(", ") + ", then " end) + "engine.sh tick (the engine records done from the definition of done)"
      + (if any(($l.done_extra // [])[]; .met != true and .superseded == null)
         then " (an unmet extra criterion keeps the lane open; one marked --after-merge holds the merged lane open until it is met; another one becomes a follow-up at the merge)"
         else "" end);
# the starts that run now (view.json starting_at), each with its time: the engine does the rest
def starts: [.nodes[] | select(.status == "starting" and (.starting_at // null) != null)
    | ([now - (.starting_at | try fromdate catch now), 0] | max | floor) as $s
    | "\(.node): its start runs for \(if $s < 120 then "\($s) s" else "\($s / 60 | floor) min" end)"];
def next:
    . as $l
    | [.nodes[] | select(.status == "running" or (.status == "blocked" and .agent != "" and .live == "blocked"))] as $run
    | [.nodes[] | select(.status == "failed" or (.status == "done" and .result == "changes"))] as $failed
    | [(.done_extra // [])[] | select(.met != true and .superseded == null) | .text] as $unmet
    | ([(.done_extra // []) | to_entries[] | select(.value.met != true and .value.superseded == null) | "--met \(.key + 1)"] | join(", then ")) as $met
    | ([.nodes[] | select(.drift.kind == "question")][0].node // "") as $asked
    | if (.start // null) != null then "queued: \(.start.text)" + (if (.start.error // "") != "" then "; its start failed: \(.start.error) (lane.sh set --lane \($l.lane) --key after --value now tries again)" else "; the engine starts it (the user starts it now: lane.sh set --lane \($l.lane) --key after --value now)" end)
      elif .question_live == true then "decide the agent'"'"'s question, record it (decide.sh add --lane \($l.lane) --node \($asked)), answer the agent: \(.question | one)"
      # a start that is late (src/state.sh start_late_text): the reason of the engine, with the command
      elif (.question | startswith("The start of this lane did not end in ")) then "\(.question | one | sub("^.* Run: "; "run: "))"
      elif .question != "" then "\(if any(($l.questions // [])[]; .answer == null and .waits == true) then "ask the user" else "decide it" end): \(.question | one) (answer with herdr:prompt when an agent asked, then lane.sh answer)"
      elif ($run | length) > 0 then
        [ $run[] | if .drift.kind == "pass" then "\(.agent) finished: pass \(.drift.ref): check it, then lane.sh node --lane \($l.lane) --node \(.node) --status done --result pass --ref \(.drift.ref)"
          elif .drift.kind == "changes" then "\(.agent) finished: changes \(.drift.ref): read the findings, then lane.sh node --lane \($l.lane) --node \(.node) --status done --result changes --ref \(.drift.ref)"
          elif .drift.kind == "fail" then "\(.agent) finished: fail \(.drift.ref): check it, then lane.sh node --lane \($l.lane) --node \(.node) --status failed --result fail --ref \(.drift.ref)"
          elif .drift.kind == "question" and (.drift | ask_words) == "" then "\(.agent) asks with no words: write the question of this agent in words (read \(.drift.ref)), then decide it, or ask the user with it"
          elif .drift.kind == "agent-failed" then "\(.agent) failed (\(.drift.ref)): read its screen, then start a fresh agent (decide.sh add)"
          elif ((.drift.kind // "") | startswith("step-")) then "\(.agent) step \(.drift.ref): check it, then lane.sh step --lane \($l.lane) --node \(.node)"
          elif .drift.kind == "refused" then "\(.agent): an action was refused: the engine tells it once to leave that out and do the rest; never try the action in another way"
          elif .terminal != null then "\(.agent) waits for terminal \(.terminal), a step of the user: do not prompt it. The end of the terminal comes as an event"
          elif .drift.kind == "stopped" then "\(.agent) stopped without a NODE \(.node) RESULT line: read its screen, prompt it to finish or record what it did"
          elif .agent == "" then "gate \(.node) is running: read its tab for the GATE line (gate.sh records it)"
          elif .live == "" then "\(.agent) is gone: check \(.node)'"'"'s checkout for its commits and its NODE RESULT, then record \(.node) or start it again"
          elif .live == "blocked" and .drift.source == "permission-hook" then "\(.agent) waits for a permission: only the user answers it, in its pane; tell the user, and never answer it"
          elif .live == "blocked" then "\(.agent) is blocked: read its screen. A permission prompt: only the user answers it, in its pane; with AFK on start a fresh agent for the rest, that action left out. A question: decide it and answer the agent"
          elif .live == "working" then "wait: the watcher wakes you when \(.agent) changes"
          else "\(.agent) has settled (\(.live)): read its screen for NODE \(.node) RESULT, check it, record it" end ] | join("; ")
      elif (starts | length) > 0 then "wait: \(starts | join("; ")); the engine sends its brief, so do not start or prompt that agent"
      elif ($failed | length) > 0 then [ $failed[] | "lane.sh retry --lane \($l.lane) --node \(.node)" ] | join("; ")
      elif (.finished | not) and ($unmet | length) > 0 and .pr_merged == null and .waiting_merge != "" then
        "wait to merge: \(.waiting_merge)"
      elif (.finished | not) and ($unmet | length) > 0 and (.pr_merged != null or (.pattern | IN("review", "review-stack")))
           and all(.nodes[]; .status == "done" or .status == "skipped") then
        "finish extra done: \($unmet | join("; ")), then lane.sh done-extra --lane \(.lane) \($met)"
      elif .finished then
        if (openprs | length) > 0 then "ask the user to merge #\(openprs[0].number)" + (if openprs[0].isDraft then " (it is a draft: ask before marking it ready)" else "" end)
        elif ($unmet | length) > 0 then "finish extra done: \($unmet | join("; "))"
        elif .disposed != true then "ask the user to dispose of the agent; on their yes: dispose.sh --lane \(.lane) --repo \(.root) --yes (auto-done on: engine.sh tick does it)"
        elif .section == "done" then "ask the user to close the lane; on their yes: engine.sh close --lane \(.lane) --repo \(.root) --yes (auto-close on: engine.sh tick does it)"
        else "engine.sh why --lane \(.lane) --repo \(.root)" end
      else "READY" end;
def block:
    "lane \(.lane)  [\(.section)]  \(.pattern)  repo \(.root)" + (if .branch != "" then "  branch \(.branch)" else "" end)
      + (if .workspace != "" then "  workspace \(.workspace)" else "" end) + (if .owner != "" then "  owner \(.owner)" else "" end),
    ((.changed // [])[] | "  changed since the last tick: \(.); the lines of this lane are from the view before it"),
    # the lane type with its reason; nothing for an older lane, whose first line has the type
    (if type_why != "" or type_words != "" then "  type: \(.pattern)" + (if type_why != "" then ": \(type_why | one)" else "" end)
        + (if type_words != "" then " (words: \"\(type_words | one)\")" else "" end) else empty end),
    "  idea: \(.idea | one)",
    "  nodes: \([.nodes[] | "\(.node) \(.status)" + (if .result != "" then " \(.result)" else "" end)
                 + (retry_text(.retries; .max) | if . != "" then " " + . else "" end)
                 + (if .ref != "" then " \(.ref)" else "" end)] | join(" → "))",
    (if any(.nodes[]; .agent != "") then "  agents: \([.nodes[] | select(.agent != "") | "\(.agent) (\(.node)) \(if .live == "" then "gone" else .live end)"] | join("; "))" else empty end),
    (starts[] | "  start: \(.)"),
    ((.open_goals // [])[] | "  goal: \(.node) (open): \(.text | one)"),
    (if .question != "" then "  question: \(.question | one)" else empty end),
    ((.attention // [])[] | "  attention: \(. | one)"),
    (.prs[] | "  pr: #\(.number) \(.state)\(if .isDraft then " draft" else "" end) \(.url)"),
    "  done: \([.done[] | donecheck] | join(", "))",
    ((.done_extra // [])[] | "  extra: [\(if .met == true then "x" else " " end)] \(.text | one)" + (if .after_merge == true then " (after the merge)" else "" end)),
    ((.notes // [])[] | select("- note: \(.text)" | repeats_advice | not) | "  note: \(.at) \(.text | one)" + (if .node then " (\(.node))" else "" end) + (if .ref then " \(.ref)" else "" end));
'
running="$(jq -r '[.[] | .nodes[] | select(.status == "running" or .status == "blocked") | select(.agent != "" and .live != "") | .agent] | unique | length' <<<"$lanes")"

# last_types: the types of the last 10 lanes of these repositories, open and closed, newest first, each with
# its reason. One grep reads the created times (a repository keeps hundreds of closed lanes); only 10 files are parsed.
last_types() {
    local i d f
    echo "LAST LANE TYPES (newest first; a record, not a recipe)"
    for ((i = 1; i < ${#rargs[@]}; i += 2)); do
        d="$(lane_dir "${rargs[$i]}" 2>/dev/null)" && [ -d "$d" ] || continue
        find "$d" "$d/closed" -maxdepth 1 -name '*.yaml' -exec grep -H '^created:' {} + 2>/dev/null
    done | sed -E "s/^(.*\.yaml):created: *[\"']?([^\"' ]*).*/\\2	\\1/" | LC_ALL=C sort -ru | head -10 | while IFS="$(printf '\t')" read -r _ f; do
        read_json "$f" 2>/dev/null
    done | jq -r "$LANE_TYPE_JQ"' "  \(.lane) \(type_text | gsub("[\r\n]+"; " ") | .[0:240])" + (if type_why == "" then " (no reason recorded)" else "" end)' 2>/dev/null
}

render() {
    local name="${session:-}" n l nx r ready
    if [ -n "$name" ] && [ -f "$sfile" ]; then
        printf 'RESUME %s (pane %s) at %s\n' "$name" "$(jq -r '.pane // "?"' <<<"$sess")" "$(now)"
        printf 'orchestrator: %s  scratch: %s  session file: %s\n' "$(jq -r '.orchestrator // ""' <<<"$sess")" "$(jq -r '.scratch // ""' <<<"$sess")" "$sfile"
    else
        printf 'RESUME at %s: no session file%s; record one with session.sh set --key pane --value "$HERDR_PANE_ID"\n' "$(now)" "${HERDR_PANE_ID:+ for pane $HERDR_PANE_ID}"
    fi
    echo 'Do now: follow "After a compaction (or a new session)" in the orchestrate skill. The watcher wakes you on changes (do not poll or start listeners); take each lane'"'"'s next action. Briefs and follow-ups in the notes were already sent: do not send them again.'
    echo 'DECIDE: a question is a decision you make now. Take the recommended option, record it (decide.sh add), go on. Ask only for access, money, secret, final or limit; with AFK on that is a NEEDS YOU item too, and you work around it. LANE TYPE: the router table decides; hotfix only on the user'"'"'s words. Never copy a type from a summary; write <type> there.'
    [ -n "${HERDR_GRAPH_RESUME_SNAPSHOT:-}" ] || chat_rules_text
    chat_rules_line "${name:-graph}"
    [ -z "$changes" ] || printf 'VIEW: %s change(s) since the last tick, marked "changed since the last tick" below; a tick runs in the background, and the next event or resume.sh brings the new picture.\n' "$(grep -c . <<<"$changes")"
    last_types
    echo
    settings_block "${name:-graph}"
    echo
    printf 'LANES (%s open; %s agents running)\n' "$(jq 'length' <<<"$lanes")" "$running"
    n="$(jq 'length' <<<"$lanes")"
    for ((i = 0; i < n; i++)); do
        l="$(jq -c ".[$i]" <<<"$lanes")"
        jq -r "$LANE_JQ block" <<<"$l"
        nx="$(jq -r "$LANE_JQ next" <<<"$l")"
        if [ "$nx" = READY ]; then
            r="$(jq -r .root <<<"$l")"
            ready="$(bash "$HERE/ready.sh" --lane "$(jq -r .lane <<<"$l")" --repo "$r" 2>&1)"
            case "$ready" in
                "ALL NODES DONE"*) nx="$(jq -r "$LANE_JQ donenext(.)" <<<"$l")" ;;
                # a ready gate with no gate pane: the view's attention line says what to do
                *) nx="$(printf '%s\n' "$ready" | awk -v lane="$(jq -r .lane <<<"$l")" -v gw="$(jq -r '[(.attention // [])[] | select(test("^gate [^ ]+ ready but not started"))] | join("; ")' <<<"$l")" '
                        BEGIN {if (gw != "") {out = gw; sep = "; "}}
                        /^READY / && $3 == "gate" && gw != "" {next}
                        /^READY / {n = $2; t = $3; $1 = $2 = $3 = ""; sub(/^ +/, ""); out = out sep "start " n " (" t " " $0 ")"; sep = "; "; next}
                        /^SKIP / {out = out sep "lane.sh node --lane " lane " --node " $2 " --status skipped"; sep = "; "; next}
                        {out = out sep tolower(substr($0, 1, 1)) substr($0, 2); sep = "; "}
                        END {print out}')" ;;
            esac
        fi
        printf '  next: %s\n' "$nx"
    done
    [ "$n" -gt 0 ] || echo "  (no open lanes)"
    [ -z "$newlanes" ] || printf '%s\n' "$newlanes" | sed 's/^/  /'
    echo
    echo "QUEUED LANES (state queued: the engine starts each when its start condition holds)"
    jq -r '[.[] | select((.start // null) != null)] | if length == 0 then "  (none)" else .[] | "  \(.lane): \(.start.text)" + (if .start.brief != "" then " brief \(.start.brief)" else "" end) + (if .start.error != "" then "; its start failed: \(.start.error)" else "" end) end' <<<"$lanes"
    # entries of an older session file, from before queued lanes were lanes
    jq -r '(.queued // []) | if length == 0 then empty else "  NOT MIGRATED: \(length) queued entr\(if length == 1 then "y" else "ies" end) in the session file; after the user approved their pattern and gate: session.sh migrate-queued --pattern P --gate CMD", (.[] | "    #\(.id) \(.lane // "(no lane)")" + (if .repo then " (repo \(.repo))" else "" end) + (if .ref then " brief \(.ref)" else "" end) + ": \(.text)") end' <<<"$sess"
    if [ -n "$name" ]; then
        afk_line "$name"
        for t in automerge autodone autoclose autoopenplans; do
            printf '%s %s\n' "$(printf '%s' "$t" | tr '[:lower:]' '[:upper:]')" "$(jq -r --arg k "$t" '(.[$k] // {}) as $a | "session \($a.session // "" | if . == "" then "off" else . end)" + ([($a.repos // {}) | to_entries[] | ", repository \(.key) \(.value)"] + [($a.lanes // {}) | to_entries[] | ", lane \(.key) \(.value)"] | join(""))' <<<"$sess")"
        done
        # while auto-merge is on: MISSING names the fix for a Claude Code permission stop of merge.sh
        bash "$HERE/merge-permission.sh" status --session "$name" 2>/dev/null | grep -v '^AUTOMERGE PERMISSION NOT NEEDED'
        # an orchestrator in agy: MISSING names the fix for agy's questions about routine commands
        bash "$HERE/agy-permissions.sh" status 2>/dev/null | grep -v '^AGY PERMISSIONS NOT CHECKED'
        n="$(jq '[(.decisions // [])[] | select(.seen != true)] | length' <<<"$sess")"
        [ "$n" -eq 0 ] || echo "DECIDED AND NOT SHOWN: $n (decide.sh digest, then decide.sh seen)"
    fi
    if [ -n "$name" ] && [ -f "$(session_dir)/$name.events.json" ]; then
        echo "OPEN EVENTS (notify.sh; each stays until its lane's facts change)"
        bash "$HERE/notify.sh" list --session "$name" 2>/dev/null | sed 's/^/  /'
    fi
    echo "STANDING ANSWERS"
    jq -r '(.standing // []) | if length == 0 then "  (none)" else .[] | "  #\(.id) \(.text)" end' <<<"$sess"
    fbline="$(bash "$HERE/feedback.sh" state --session "${name:-graph}" 2>/dev/null | awk '{print $2}')"
    if [ "$fbline" = on ]; then
        printf 'FEEDBACK LOOP: on (%s; feedback.sh show). Before each cleanup, collect feedback (feedback.sh due prints FEEDBACK lines).\n' "$(bash "$HERE/feedback.sh" show --json --session "${name:-graph}" 2>/dev/null | jq -r '[.lessons // [] | .[] | select(.used == null)] as $l | ([$l[] | select(.pr != null)] | length) as $w
            | "\(.notes // [] | length) notes, \(($l | length) - $w) open lessons" + (if $w > 0 then ", \($w) in a pull request not yet merged: feedback.sh used --ref once it merged, reopen --ref if it closed" else "" end)')"
    else
        echo "FEEDBACK LOOP: off (herdr-graph-engineering:feedback-loop turns it on)"
    fi
    # Standing kind and dialog choices stay where kind.sh (--remember) and section 4 keep them.
    scratch="$(jq -r '.scratch // ""' <<<"$sess")"
    [ -n "$scratch" ] || echo "  (scratch folder not recorded: standing kind and dialog choices in <scratch>/graph-kinds and <scratch>/graph-dialogs cannot be read; session.sh set --key scratch)"
    if [ -n "$scratch" ] && [ -s "$scratch/graph-kinds" ]; then
        echo "STANDING KINDS (role kind, from $scratch/graph-kinds)"
        sed 's/^/  /' "$scratch/graph-kinds"
    fi
    if [ -n "$scratch" ] && [ -s "$scratch/graph-dialogs" ]; then
        echo "STANDING DIALOGS (from $scratch/graph-dialogs)"
        sed 's/^/  /' "$scratch/graph-dialogs"
    fi
    if [ "$(afk_json "$name" | jq -r .state)" = on ]; then
        echo "WAITING FOR THE USER (AFK is on: ask nobody, work around each one, references/needs-person.md; session.sh del --list needs --id N once done)"
    else
        echo "WAITING FOR THE USER (in the panel's NEEDS YOU; session.sh del --list needs --id N once done)"
    fi
    jq -r '(.needs // []) | if length == 0 then "  (none)" else .[] | "  #\(.id) \(.text)" + ([.prompts // [] | .[] | "\n    prompt: \(.)"] | join("")) end' <<<"$sess"
    # the notes of the digest for the user: a kept folder, a suggested split, a line of an older release
    jq -r '[(.decisions // [])[] | select(.seen != true and .class == "needs-person")] | if length == 0 then empty else "IN THE DIGEST FOR THE USER (decide.sh digest)", (.[] | "  #\(.id) (\(.person)) \(.lane): \(.what)") end' <<<"$sess"
    [ ! -e "$(state_root)/terminals.json" ] || bash "$HERE/terminal.sh" list 2>/dev/null
    for s in renames:RENAMES notes:NOTES files:FILES; do
        echo "${s#*:}"
        jq -r --arg k "${s%%:*}" '(.[$k] // []) | if length == 0 then "  (none)" else .[] | "  #\(.id) " + (if .lane then "\(.lane): " else "" end) + .text + (if .ref then " \(.ref)" else "" end) end' <<<"$sess"
    done
    echo "END RESUME"
}

# the session monitor: while its setting is on, its lane exists, once per session (session-monitor.sh)
smline="$(bash "$HERE/session-monitor.sh" ensure --session "${session:-graph}" 2>&1 | grep -v "^SESSION MONITOR off" | head -1)"
# this chat gets the chat rules with the block: only in the pane of the session
if [ -z "${HERDR_GRAPH_RESUME_SNAPSHOT:-}" ] && [ -f "$sfile" ] && [ -n "${HERDR_PANE_ID:-}" ] &&
    [ "$(jq -r '.pane // ""' <<<"$sess")" = "$HERDR_PANE_ID" ] && chat_rules_due "$session"; then
    bash "$HERE/session.sh" chat-rules given --session "$session" >/dev/null 2>&1
fi
text="$(render)"
[ -z "$smline" ] || text="$(printf '%s\n%s\n' "$text" "$smline")"
if [ -n "$out" ]; then
    write_file "$out" "$text" || die "could not write $out"
fi
printf '%s\n' "$text"
