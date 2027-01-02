#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# engine.sh -- the one engine: it reconciles each lane's stored state with the facts, in
# priority then FIFO order, and writes view.json for the readers. It is the only code that
# decides a state move; lane.sh transition writes it (src/state.sh holds the table).
#
# Usage:
#   engine.sh tick [--lane L] [--repo DIR]... [--no-gh] [--wait] [--act] [--full]
#       For each open lane (and each closed lane file not yet migrated): migrate a file without
#       .state, then apply every move the facts prove (at most 6 per lane), then print one line:
#         OK <lane> <shown>               nothing to do
#         DID <lane> <action>             the engine did it
#         WAIT <lane> <reason>            nothing it may do now
#       A pass that a reader runs with no --lane prints each lane's lines once: the lines of a lane whose
#       step was skipped (below) come back only when they differ from what the last printed pass showed,
#       and one line names the lanes that stayed:
#         SAME <n> lanes unchanged since their last tick: <names> (--full prints their lines)
#       A lane with a DO or an ASK line is never one of them: its lines print on every pass.
#       --full (or HERDR_GRAPH_TICK_FULL=1) prints every lane's lines again, as before. A lane-scoped
#       tick always prints its lane whole: it answers a question about that one lane. A run whose lines go
#       where no one reads them — a script calling it with >/dev/null, the loop's own run into its log —
#       shows every lane too. Only a pass that hides records what it showed (src/tickskip.sh skip_shown),
#       so a silent run costs the reader that comes after it nothing.
#       Last, it writes <lane folder>/view.json (src/view.sh view_build): one entry per lane, open
#       or closed, with its stored state and its shown section; the only file the readers read.
#       Only the open lanes and the closed lanes not in the closed-lane cache are built; the cache
#       (<lane folder>/view-closed.json, view-closed-slim.json, view-closed.idx: src/view.sh) gives the
#       others, and changes only when a closed lane file changes, a lane closes, the engine code changes
#       or the stats window moves past a lane with history in it.
#       A file it cannot parse is an entry {lane, root, section: "not migrated", error}.
#       Without --repo: every repository that may hold lanes (lane_repos), or the current one
#       with --lane. While another tick holds a folder's lock, the request leaves the again flag
#       for it and returns; with --wait (a reader that needs the current view) it waits up to
#       HERDR_GRAPH_TICK_WAIT seconds (120) for the lock and runs the tick itself, once (a request
#       made during its run goes to a detached tick that does not wait); the holder
#       hands the lock to it at its end instead of running again. With HERDR_GRAPH_EVENT set (an
#       event or the panel: signal.sh, notify.sh) --wait is ignored: an event never waits.
#       A request that does not wait, with each repository named by --repo, first leaves its flags
#       and looks for a tick that takes them: a live holder of the lock, or another request that is
#       starting (the start slot .tick-start). Then it prints COALESCED and exits at once, before the
#       engine loads (src/tickgate.sh), so a burst keeps one tick running and at most one starting.
#       A --wait reader that finds another reader waiting runs no tick: it waits for a run that
#       started after its request and served its scope to end, and prints COALESCED.
#       One process runs at most one extra round for the requests made during its run
#       (HERDR_GRAPH_TICK_ROUNDS, 2 rounds in all); the requests left go to one detached tick.
#       A request has a scope: one without --lane (the timer, status.sh) also leaves the full
#       flag (.tick-again-all). A lane-scoped holder that sees it runs its next round without
#       its lane; a reader runs its own lane once and hands the full request to a detached tick
#       without the lane. The flag names the lanes that asked, so a holder without a lane hands
#       the request of one lane on as a tick of that lane. A widened run runs the lanes left (.tick-next) and its own lane.
#       Only a full run reads and deletes .tick-next. So lane writes never
#       starve the timer's full tick, and a queued lane starts within one loop interval.
#       A tick run acts on lanes for at most HERDR_GRAPH_TICK_BUDGET seconds (60) from its start, so the
#       lock stays short: a lane step never runs past it (at least 5 s), the lanes left get WAIT <lane>
#       tick budget of Ns spent, the again flag is set and the next run takes only them (<lane
#       folder>/.tick-next); view.json is written either way. One process runs again for the requests
#       made during its runs for at most that budget in all: past it the lock is released and the
#       again flag goes to a waiting reader, else to a detached tick (status.sh and the timer alike).
#       The lane steps keep time for the steps after them (closed lanes, view.json, land, the
#       events): they stop when the time used plus the least time those steps took in the last 3
#       full runs (ticktime.jsonl), at most half the budget, reaches the budget, so the lock ends within it.
#       The budget covers the whole run across its repositories (a wait for a lock spends none):
#       past it no repository step starts, and the repositories left go to one detached tick.
#       A lane whose inputs did not change since its last full run (its lane file, the view, the
#       GitHub facts cache, the HERDR_GRAPH_* settings, and no watched file newer than the last
#       tick: the lane folder's other files, the git refs, the state and config folders) is skipped
#       and its last lines are printed again, for at most HERDR_GRAPH_TICK_SKIP_MAX seconds (300;
#       0 turns it off): a rule that waits for time fires at most that much later (src/tickskip.sh).
#       --full (HERDR_GRAPH_TICK_FULL=1) prints those repeated lines again; without it a pass that reaches
#       a reader drops the ones it showed that reader already (tick_repo's TICK_QUIET, src/tickskip.sh
#       skip_seen) and says SAME <n> lanes unchanged since their last tick: <names> for them. A run with no
#       reader (tick_output_read), or one with --lane, shows every lane as before; only a hiding pass keeps
#       the record of what it showed, so a silent run hides no line from the pass after it.
#       With no --repo and no --lane, a repository with no open and no queued lane is ticked only when
#       something in it changed since its last full tick, else when that tick is HERDR_GRAPH_IDLE_TICK
#       seconds old (540; 0: every pass; src/tickskip.sh idle_due).
#       The pull request facts come from the cache <lane folder>/gh-facts.json (ghfacts.sh); the
#       tick reads no pull request with gh. While the cache is stale (the fetcher backs off) the
#       facts are marked unknown, so nothing moves on them. view-repos.json carries .gh: the
#       cache's {ok_at, fetched_at, stale_since, backoff_until, error}. --no-gh (and the event and
#       panel paths, where src/gh.sh refuses gh) also skips the two gh actions: ready and land.
#       Ready and land run only in the loop's own tick (engine.sh loop passes --act) or from a
#       command that asks for them: --act (the orchestrator's tick, resume.sh --fetch) and
#       engine.sh facts --refresh. Any other tick (lane.sh, status.sh, the events) skips them.
#       Land (the merge sweep, its merges, bumps and pushes) runs as a detached job outside the tick
#       lock: the tick starts it, waits for it up to HERDR_GRAPH_LAND_WAIT seconds (1) and else prints
#       its lines at the next tick (E.6 land).
#       An agent start runs as a detached job outside the tick lock too (src/startjob.sh): the tick claims
#       the node for the job, says DID <lane> start <node>, and a later tick prints the job's lines.
#       At most HERDR_GRAPH_START_JOBS (3) starts run at one time for the user (WAIT <lane> <node>: 3 agent
#       starts run now), and one that runs past HERDR_GRAPH_START_LIMIT seconds (300) is stopped (DO <lane>
#       look) and goes on from its last finished step. HERDR_GRAPH_START_JOB_WAIT (0): seconds the tick waits.
#       The worktree of a queued lane that starts is made by such a job too (src/lanestart.sh): it uses the same
#       slots, is stopped past HERDR_GRAPH_LANE_START_LIMIT seconds (600), and the next one takes what it made. A start
#       that did not end in HERDR_GRAPH_LANE_START_LATE seconds (180) is DO <lane> start-late <node, or ->: <why>; run: <command>,
#       and the lane shows under NEEDS YOU until a node runs.
#       Each tick run appends its timings to <lane folder>/ticktime.jsonl (src/ticktime.sh):
#       its total, its phases and each lane step; HERDR_GRAPH_TICKTIME=calls also times each
#       external call (one more fork per call), 0 turns it off.
#   engine.sh ticktime [--repo DIR]... [--last N] [--json]   where the last N tick runs (100) spent
#       their time: per phase, per tool, per (phase or lane, tool) and per lane. Reads only.
#   engine.sh merged --lane L [--repo DIR]   merge.sh, right after a merge it made: the lane moves
#       to merged at once (facts from the cache merge.sh patched, then the settle of E.2) and the
#       view is written, without the tick lock, so a busy tick or one past its budget never leaves
#       it landable; the next tick does the post-merge work. A lane whose facts do not show the
#       merge is left to the tick (NOT MERGED, exit 6). A merge by the user on GitHub keeps the
#       fetcher-then-tick path.
#   engine.sh view [--repo DIR]...  view.json again, with no lane step (drift.sh, after its screen
#       reads changed the live cache or a busy verdict): under the tick lock; while another tick
#       holds it, a full request (the again flag) for that holder instead. No gh.
#   engine.sh migrate [--repo DIR]...  map every lane file without .state, open and closed,
#       once; no gh, no herdr call (lane.sh migrate)
#   engine.sh pause|resume --lane L [--repo DIR] [--text WHY] [--until LANE|PR-URL]   set or clear the user's hold
#       (PAUSED with its reason; --until: what releases it, then one question to the user; AFK and
#       auto-merge never decide, answer or lift a hold)
#   engine.sh loop [--ensure|--stop|--start]   the timer (E.9): a tick every HERDR_GRAPH_TICK_EVERY s (60);
#       before each tick `ghfacts.sh fetch` (one batched GraphQL query per repository, at most every
#       HERDR_GRAPH_GH_EVERY s, 60; backoff on failure); a refresh request is honoured within 5 s
#       (the fetch at once; its tick at least HERDR_GRAPH_EXTRA_TICK_GAP s, 15, after the last tick, so
#       requests close together give one tick). Each loop tick writes its end time to loop.tick-at; a
#       loop that starts again (a hand-over, a self-update) whose last tick ended less than
#       HERDR_GRAPH_TICK_EVERY s ago waits the rest of that interval before its first tick.
#       Every tick starts it (loop --ensure) when its pid is dead and an open lane has a pull
#       request or a branch: the loop is the only fetcher, and it ends by itself (30 min with no open lane in view.json or a lane file, 3 failed
#       `herdr agent list`). HERDR_GRAPH_NO_LOOP_ENSURE=1 turns this off (the test suite).
#       One loop per user: the lock folder loop.lock in the state folder. The newest copy of the
#       plugin runs it: every tick records its scripts folder in the state folder's `copies`, and a
#       loop whose copy was removed, or that a newer copy's tick or --ensure asks to (loop.restart,
#       naming that copy), hands over to the newest copy known, or ends and frees the lock when none
#       is left. A copy in a linked git worktree (a lane's checkout) is never recorded or chosen, and a
#       loop that runs from one hands over at the next --ensure, tick or owner check. loop.log says which copy started and who asked, and why each loop ended (its reason and parent pid). Each child runs under a watchdog
#       (no timeout(1) on macOS): herdr agent list HERDR_GRAPH_LOOP_HERDR_LIMIT s (10), ghfacts.sh
#       HERDR_GRAPH_LOOP_GH_LIMIT s (60), a tick its budget plus the lane budget plus 30 s
#       (HERDR_GRAPH_LOOP_TICK_LIMIT); past it the child and its processes are stopped, one line in
#       loop.log. A child that cannot start (exit 126, or 127: its script is missing) makes it back
#       off (5 s doubled up to 300 s; one line in loop.log). --stop writes
#       loop.stop (no fork): every loop ends at its next step and --ensure starts none; --start removes
#       it and starts the loop.
#   engine.sh facts [--refresh] [--repo DIR] [--lane L]   the GitHub facts cache: its status, or with
#       --refresh a fetch now (ghfacts.sh refresh: 15 s gap per repository; during backoff it prints
#       BACKOFF until T and exits 4) and then a tick. Call it after a RESULT, a push or a new pull
#       request, and before asking the user to merge.
#   engine.sh why --lane L [--repo DIR]   one line: shown, since, reason, what holds it
#   engine.sh start --lane L [--repo DIR]   the start of a lane that hangs: what runs of it is stopped, and it goes on
#       from what is there (its worktree, else its first ready agent step). The command that a start-late line names.
#   engine.sh start --lane L --node N [--kind K] [--repo DIR] [--force]   start one agent node (E.5), the same code
#       the tick's start job runs for a ready node of a lane that owns its workspace: the claim (lane.sh claim),
#       no start while an agent the engine did not start works in the checkout, the kind
#       (kind.sh), the cap (HERDR_GRAPH_CAP), a tab and the agent each recorded around its create,
#       the brief as raw text, and only then the node running. Each finished step is recorded (.nodes[N].start),
#       so a start stopped at any point goes on with the same agent and one send; a brief without the lane's
#       own text is refused before an agent is made; text in the agent's input box or a send that was not
#       confirmed holds the brief, and after HERDR_GRAPH_BRIEF_LATE seconds (120) the tick prints DO <lane>
#       brief-late <node> with one NEEDS YOU item (brief_late). HERDR_GRAPH_BRIEF_SETTLE (30): seconds a
#       stopped send settles before the agent's state is read. The agent name always ends with the node (agent_name, at
#       most 32 characters). A retry whose node's previous agent (the name .nodes[N].agent) is still live and
#       finished gives it the new brief in its pane; a working or blocked one is a WAIT. Each tick also prunes an open lane's finished, superseded agents
#       (prune.sh, setting prune, on by default).
#       STARTED <lane> <node> <agent> | WAIT | DO (exit 1;
#       the tick does not start that node again until a start from the chat clears it)
#       A node whose needs have not all passed (done) is refused, naming each open need and its state
#       (NOT STARTED: <lane> <node> needs plan (waiting), ...; exit 6), unless --force.
#       An agent of the node's name that the lane does not own is first recorded as the lane's, then
#       disposed of, never adopted: its pane has no lane-agent mark (references/data-rules.md).
#       dispose.sh --superseded never disposes of a working or blocked one (that is a WAIT); then
#       a fresh one starts. A node that runs again after a retry gets a "## Findings" section
#       naming the file of the node that asked for changes.
#       Each tick also, for an open lane that is not paused: while the gates setting is off
#       for the lane (session.sh setting gates), a ready gate is recorded skipped by the setting, never
#       started (DID <lane> gate <node> skipped (gates off)); else a ready gate of "true" (or empty) passes
#       at once with no tab (DID <lane> gate <node> passed at once) and what it makes ready starts in
#       the same tick; any other ready gate runs with gate.sh --detach in the lane's gate pane
#       (lane.sh set --key gate_pane), which the engine opens itself when the lane has none (herdr tab
#       create in the lane's workspace, recorded with lane.sh own); DO <lane> gate only when it cannot;
#       a ready human node is DO <lane> decide <node>, with AFK on and off; only one with a reason of
#       src/person.sh is DO <lane> ask <node>: <question>, which the engine has recorded in the lane (NEEDS
#       YOU) once for each run of the node (ask_user), and says until lane.sh asked; with AFK on it is DO <lane> around
#       <node> in place of it: the question waits, and nobody is asked; DO <lane> ask-answered
#       <node> when its answer is not recorded on the node. A running node whose agent finished with a RESULT line
#       (pass, changes, fail) is recorded by the tick when it is an investigator's, planner's,
#       task-checker's, task-reporter's or step-agent's pass and its report file exists (DID <lane> recorded <node>
#       pass <report>; the report check then moves the lane to DONE). An implementer's pass
#       "<commit> <pull request url>" is recorded too when its evidence holds: the commit is the checkout's HEAD and origin/<branch>, the checkout
#       is clean, and the URL is the lane's pull request (or, with none yet, a cached one of the lane
#       branch); then the pr node that needs it, when its role opens the pull request, is recorded
#       done with that URL (DID <lane> recorded pr pass <url>). Every other agent node (review,
#       impl-review, plan review, assert, also in a MERGED lane, and an implementer's fail) is recorded
#       with its result (pass, changes, fail) when its report file exists or the agent reported it
#       with report.sh: pass leads on in the same tick; changes runs lane.sh retry at once
#       (DID <lane> retry <to>), so the kept worker gets the findings in its new brief and the same
#       reviewer reviews again; fail is routed by fail_route. Every one of these writes its history
#       line and a decision (decide.sh, class auto-record), and wakes the orchestrator with one event
#       (notify.sh recorded, reason recorded-<result>) after the tick. Any other finished RESULT, or a
#       pass whose evidence fails, is DO <lane> record <node> <result> <ref> (an implementer's pass
#       adds "; why: ..."). Every DO line of a tick wakes the orchestrator too: one event per lane and
#       action (notify.sh do, reason do-<action>), kept while the tick says it again, dropped once it
#       does not. The engine never stops for a lane: each open lane's step runs in a subshell (an
#       error ends only that step) for at most HERDR_GRAPH_LANE_BUDGET seconds (45, and never past the tick budget); past it the step
#       and what it started are stopped, DO <lane> look says why, and the next lanes go on. On DONE, the lines of
#       the investigator (or task-reporter) report's "## Action items" section are handled once (lane.sh set --key
#       actions): the items become ONE lane that starts at once (never one lane per item), those marked
#       [user:<reason>] one grouped session need per lane (--group, --lane, --ref the report); a
#       "## Split suggestion" is recorded as "one lane, not split" (only the user splits); view.json counts the open ones (action_items) and a DONE
#       lane's attention says "N action items open".
#       A monitor lane (patterns/monitor.yaml) is watching while it works: no stuck timer, no ping, no
#       stuck question. Once every target met its until (monitor.sh until), its agent gets one prompt for
#       its final report (monitor.sh report-now --final); its pass is recorded and the lane is DONE, never
#       closed by itself.
#       A node that runs only with an input the lane lacks (ready.sh SKIP <node> (input X not given))
#       is recorded skipped by when; a ready node with an input, in a lane with an env input, is
#       DO <lane> await-env <node> until await-env.sh records its env step (the brief then names the
#       environment's url).
#   engine.sh release --lane L [--repo DIR]   release every owned entry (the release step of close,
#       in any state; lane.sh close runs it): refused while an entry is creating or unconfirmed (an
#       unconfirmed one that a successful Herdr read shows gone is released first)
#   engine.sh close --lane L [--repo DIR] [--yes] [--question ID]   DONE -> CLOSED (E.8), the only way:
#       a start that runs is stopped first and its agent goes with the lane (src/startjob.sh start_hold).
#       Permission: --yes (the user said yes; --question names the question it answered), auto-close
#       on for the lane, or close-on-merge (below); never while paused. Preconditions: no owned entry
#       `creating` or `unconfirmed` (an unconfirmed one a successful Herdr read shows gone is released;
#       a `creating` one older than HERDR_GRAPH_CREATING_STALE seconds is settled first, resolve_creating);
#       the lane's own pull request MERGED, CLOSED by the user, or none, read again now. Then it
#       releases only the owned entries, each by its exact id: agents (dispose.sh --entry), tabs
#       (herdr tab close while the tab is in its workspace), workspace and worktree as one step (the
#       absence rule, the identity check, then today's worktree checks; herdr worktree remove, never
#       --force). Already absent counts only when a successful read proves it. A worktree whose
#       workspace is gone is kept (KEPT <path>: why), never removed, and the close goes on. A failed
#       step keeps the lane DONE and says why; the tick says DO <lane> decide close, and with auto-close on it
#       closes a lane without a folder that holds unsaved work. The tick asks no close question; an old one
#       answered yes while the lane is done is acted on.
#       The branch and the pull request are never touched. A done review lane prints
#       FORWARD <lane> <pr url> <owner repo> <owner lane> <agent|-> <node|->
#       (review-owner.sh), and no close runs, until its findings were
#       forwarded or declined (lane.sh set --key forwarded).
#   engine.sh close --lane L --abandon --yes [--text WHY] [--question ID]   an unfinished lane (any open
#       state, also paused) -> CLOSED, only on the user's word (--yes), recorded as its close permission
#       ("abandoned on the user's word while STATE: WHY"). The same release of owned entries as above (a
#       checkout with changes, ignored files that are not build output or unpushed commits is never
#       removed: the lane stays open and it says why); no PR read, no forward check; the branch and
#       the pull request stay as they are.
#   engine.sh done --lane L --yes --text WHY [--question ID]   an open lane (any state but done and
#       closed, also paused) -> DONE, only on the user's word (--yes), for a lane whose definition of
#       done can never be met (a plan-only lane whose pattern wants a draft pull request). Recorded on
#       the lane (user_done, "done on the user's word while STATE: WHY"); the close is the usual one.
#   engine.sh close --lane L --force --yes [--text WORDS] [--question ID]   force close: any open lane
#       (queued, planning, working, reviewing, landable, merged, done, paused, with open questions or
#       running agents) -> CLOSED, only on the user's explicit word (--yes), recorded as its close
#       permission ("force-closed on the user's word while STATE: WORDS"). As --abandon, and also: its
#       agents are disposed of even while working or blocked (dispose.sh --force); its open questions are
#       withdrawn; an entry `creating` or `unconfirmed` is left as it is and transferred to the user; a
#       checkout with changes, ignored files that are not build output or unpushed commits is kept, its
#       entry transferred to the user, and the close goes on: it prints KEPT <path>: <why>. The branch
#       and the pull request stay as they are: never a force-push, never a branch deletion.
#   engine.sh dispose-worktree --lane L --yes [--repo DIR]   a CLOSED lane whose checkout stayed on disk
#       (KEPT): removes that checkout, only on the user's word (the graph panel's [dispose of worktree]).
#       Only a recorded linked worktree on the lane's own branch, by the worktree checks of a close
#       (uncommitted changes, ignored files that are not build output, unpushed commits, another open
#       lane), with no agent in it; herdr worktree remove when its workspace is open, else git worktree
#       remove, never --force. The branch stays. Prints WORKTREE REMOVED <lane>: <path>, KEPT <path>:
#       <why> (exit 6) or NO WORKTREE <lane>: ... when none is left.
#   Close on merge (the close-on-merge setting, on by default): a MERGED lane, not paused, whose own
#       pull request a new read shows MERGED and with no work planned after the merge (a node marked
#       after_merge not done, an after-merge criterion, a follow-up lane: src/done.sh after_merge_lines)
#       has every unmet criterion superseded by the merge (lane.sh supersede, never met), its own agents
#       disposed of (dispose.sh --close-on-merge), DONE, then the close above. A failed close keeps the
#       lane DONE with one question (a dirty checkout: only its removal waits). An after-merge
#       criterion not met, or a node that runs again, holds the lane on every path but the user's word
#       (src/done.sh finish_hold): one WAIT line per tick. A follow-up lane holds close-on-merge only. The merge is read from the GitHub facts cache (no gh call), so
#       every tick does it, with or without --act: merged -> done -> closed in one pass when nothing blocks it.
# Every command runs as the newest installed copy of the plugin beside this one (src/common.sh
# newest_scripts): an older copy's engine.sh hands over at once, and a brief names the newest scripts
# folder. A review asks for changes at most HERDR_GRAPH_REVIEW_ROUNDS rounds (3), then its findings go
# to a follow-up need and the change lands (retry_changes). An agent that settled with no RESULT line
# and no work of its own left is nudged once per run (nudge_stopped).
# Facts read: the lane files, `herdr agent list` (src/view.sh), and the GitHub facts cache
# (ghfacts.sh) for the lane's own pull request and the ones it mentions (E.1). Every write goes through
# lane.sh with HERDR_GRAPH_IN_TICK=1, so the engine's own writes request no tick.
# jq programs are single-quoted on purpose: $names in them are jq variables.
# shellcheck disable=SC2016
set -uo pipefail
# engine.sh loop --stop: builtins only, before anything that forks, so it works when the user is
# out of processes. Every loop ends at its next step; --ensure starts none until loop --start.
# The storage epoch fence too (src/epoch.sh, sourced: no fork while no epoch file exists).
if [ "${1:-}" = loop ] && [ "${2:-}" = --stop ]; then
    case "${BASH_SOURCE[0]}" in */*) LOOP_STATE="${BASH_SOURCE[0]%/*}" ;; *) LOOP_STATE=. ;; esac
    # shellcheck source=src/epoch.sh
    . "$LOOP_STATE/src/epoch.sh"
    epoch_guard
    LOOP_STATE="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph"
    if [ -d "$LOOP_STATE" ] && : >"$LOOP_STATE/loop.stop"; then echo "LOOP STOP requested: every loop ends at its next step"; exit 0; fi
    echo "LOOP STOP failed: cannot write $LOOP_STATE/loop.stop" >&2
    exit 1
fi
# the engine is never a lane agent: the mark limits a lane agent's own tool calls, and the data guard
# checks those in the agent's session. An engine process that a lane agent's session starts (report.sh,
# the SessionStart hook's loop --ensure) drops it, so its loop, ticks and fetch steps run.
unset HERDR_GRAPH_LANE_AGENT HERDR_GRAPH_VERIFY_FILE HERDR_GRAPH_PROFILE
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# every tick runs under a time limit (run_limit, src/proc.sh), the loop's own (loop_run) and the event
# ticks alike (hooks, status.sh, drift.sh, lane.sh): a git that hangs on a slow drive never holds the
# tick lock. Past the limit the tick and its processes stop (exit 124) and its EXIT trap frees the
# lock (tick_tmp_clean). The limit: HERDR_GRAPH_LOOP_TICK_LIMIT, else the tick budget + the lane
# budget + 30 s, as the loop's. Before anything else runs: the start of a tick reads git too. engine.sh
# view (drift.sh's view rebuild) takes the tick lock and reads git as well: the same limit
case "${1:-}" in tick | view) tl_verb="$1" ;; *) tl_verb="" ;; esac
if [ -n "$tl_verb" ] && [ -z "${HERDR_GRAPH_TICK_LIMITED:-}" ]; then
    # shellcheck source=src/proc.sh
    . "$HERE/src/proc.sh"
    # a request that a running or starting tick takes ends here, before the engine loads (src/tickgate.sh)
    # shellcheck source=src/lockid.sh
    . "$HERE/src/lockid.sh"
    # shellcheck source=src/tickgate.sh
    . "$HERE/src/tickgate.sh"
    ! tick_gate "$@" || exit 0
    tl_b="${HERDR_GRAPH_TICK_BUDGET:-}" tl_l="${HERDR_GRAPH_LANE_BUDGET:-}" tl="${HERDR_GRAPH_LOOP_TICK_LIMIT:-}"
    case "$tl_b" in '' | *[!0-9]* | 0) tl_b=60 ;; esac
    case "$tl_l" in '' | *[!0-9]* | 0) tl_l=45 ;; esac
    case "$tl" in '' | *[!0-9]* | 0) tl=$((tl_b + tl_l + 30)) ;; esac
    # a signal to this wrapper stops the tick under it and waits for its EXIT trap (its temporary
    # files and its lock go), then the watchdog
    # shellcheck disable=SC2329  # called by the TERM, HUP and INT traps below
    tl_stop() {
        # shellcheck disable=SC2086  # the kids list splits into its pids
        set -- "$1" ${RUN_LIMIT_KIDS:-}
        [ -z "${2:-}" ] || { kill_tree "$2"; wait "$2" 2>/dev/null; }
        [ -z "${3:-}" ] || kill "$3" 2>/dev/null
        exit "$1"
    }
    trap 'tl_stop 143' TERM
    trap 'tl_stop 129' HUP
    trap 'tl_stop 130' INT
    HERDR_GRAPH_TICK_LIMITED=1 run_limit "$tl" bash "$HERE/engine.sh" "$@"
    rc=$?
    tick_gate_end
    if [ "$rc" -eq 124 ]; then
        printf '%s engine.sh %s ran past %s s and was stopped\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$tl_verb" "$tl" >>"${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/loop.log" 2>/dev/null
    fi
    exit "$rc"
fi
# the mark is for this one process: a tick it starts (a detached one too) runs under its own limit.
# A hand-over to another copy below (exec: the same process) keeps it: that copy runs under this
# limit and with the start slot its gate took, so it runs no gate of its own, which would find that
# slot held by this request and fold the request into a tick that never runs
TICK_LIMITED="${HERDR_GRAPH_TICK_LIMITED:-}"
unset HERDR_GRAPH_TICK_LIMITED tl_verb
HERDR_GRAPH_SCRIPTS="$HERE"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/gh.sh
. "$HERE/src/gh.sh"
# shellcheck source=src/state.sh
. "$HERE/src/state.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/person.sh
. "$HERE/src/person.sh"
# shellcheck source=src/gatefile.sh
. "$HERE/src/gatefile.sh"
# shellcheck source=src/goals.sh
. "$HERE/src/goals.sh"
# shellcheck source=src/queue.sh
. "$HERE/src/queue.sh"
# shellcheck source=src/uiasks.sh
. "$HERE/src/uiasks.sh"
# shellcheck source=src/view.sh
. "$HERE/src/view.sh"
# shellcheck source=src/done.sh
. "$HERE/src/done.sh"
# shellcheck source=src/ci.sh
. "$HERE/src/ci.sh"
# shellcheck source=src/lost.sh
. "$HERE/src/lost.sh"
# shellcheck source=src/owndiff.sh
. "$HERE/src/owndiff.sh"
# shellcheck source=src/stream.sh
. "$HERE/src/stream.sh"
# shellcheck source=src/ticklock.sh
. "$HERE/src/ticklock.sh"
# shellcheck source=src/tickgate.sh
. "$HERE/src/tickgate.sh"
# shellcheck source=src/startwhen.sh
. "$HERE/src/startwhen.sh"
# shellcheck source=src/viewmove.sh
. "$HERE/src/viewmove.sh"
# shellcheck source=src/proc.sh
. "$HERE/src/proc.sh"
# shellcheck source=src/startjob.sh
. "$HERE/src/startjob.sh"
# shellcheck source=src/lanestart.sh
. "$HERE/src/lanestart.sh"
# shellcheck source=src/tickskip.sh
. "$HERE/src/tickskip.sh"
# shellcheck source=src/ticktime.sh
. "$HERE/src/ticktime.sh"
# shellcheck source=src/standup.sh
. "$HERE/src/standup.sh"
# shellcheck source=src/agentcmd.sh
. "$HERE/src/agentcmd.sh"
# shellcheck source=src/epics.sh
. "$HERE/src/epics.sh"
# shellcheck source=src/lists.sh
. "$HERE/src/lists.sh"
# shellcheck source=src/result.sh
. "$HERE/src/result.sh"
# the copies of the plugin and the one the loop runs (copy_linked, copy_installed, loop_newest)
# shellcheck source=src/copies.sh
. "$HERE/src/copies.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="engine.sh ticktime [--repo DIR]... [--last N] [--json] | facts [--refresh] [--repo DIR] [--lane L] | start --lane L [--node N [--kind K] [--force]] [--repo DIR] | release --lane L [--repo DIR] | merged --lane L [--repo DIR] | tick [--lane L] [--repo DIR]... [--no-gh] [--wait] [--act] [--full] | view [--repo DIR]... | migrate [--repo DIR]... | pause|resume --lane L [--repo DIR] [--text WHY] | done --lane L --yes --text WHY [--repo DIR] [--question ID] | close --lane L [--repo DIR] [--yes] [--question ID] [--abandon [--text WHY]] [--force --yes [--text WORDS]] | dispose-worktree --lane L --yes [--repo DIR]"
# always the newest installed copy of the plugin: a fix that merged and was installed (self-update.sh)
# applies to every running lane at once, also when the caller holds the path of an older copy
if [ -z "${HERDR_GRAPH_NEWEST:-}" ]; then
    newest="$(newest_scripts)"
    [ "$newest" = "$HERE" ] || HERDR_GRAPH_NEWEST=1 HERDR_GRAPH_TICK_LIMITED="$TICK_LIMITED" exec bash "$newest/engine.sh" "$@"
fi
# the mark is only for that one exec: what this run starts checks again
unset HERDR_GRAPH_NEWEST
# the arguments as given, for the handover of a lane checkout's copy below (copy_linked)
ENGINE_ARGS=("$@")
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
last=100 as_json=0 TICK_ALL=0 lane="" huntil="" repos="" text="" no_gh=0 act=0 refresh=0 yes=0 abandon=0 force=0 fopt="" kept="" qid="" wait=0 node="" kindopt="" tick_full=0
while [ $# -gt 0 ]; do
    case "$1" in
        # task is the word of the user for a lane
        --lane | --task) need_value "$1" $#; lane="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repos="$repos
$(repo_or_home "$2")"; shift 2 ;;
        --text) need_value "$1" $#; text="$2"; shift 2 ;;
        --until) need_value "$1" $#; huntil="$2"; shift 2 ;;
        --last) need_value "$1" $#; last="$2"; shift 2 ;;
        --json) as_json=1; shift ;;
        --no-gh) no_gh=1; shift ;;
        --act) act=1; shift ;;
        # tick: the lines of every lane again, also those of the lanes whose step was skipped
        --full) tick_full=1; shift ;;
        --refresh) refresh=1; shift ;;
        --wait) wait=1; shift ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --kind) need_value "$1" $#; kindopt="$2"; shift 2 ;;
        --ensure) text=ensure; shift ;;
        --start) text=start; shift ;;
        --yes) yes=1; shift ;;
        --abandon) abandon=1; shift ;;
        --force) force=1 abandon=1 fopt=--force; shift ;;
        --question) need_value "$1" $#; qid="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq git
export HERDR_GRAPH_IN_TICK=1
# what a tick prints: only the lines its reader has not seen yet, or every lane's lines again (--full,
# or HERDR_GRAPH_TICK_FULL=1 for a loop, a timer, a whole checkout). A lane-scoped run always prints its
# lane whole (tick_repo's TICK_QUIET).
TICK_LINES=changed
if [ "$tick_full" -eq 1 ] || [ "${HERDR_GRAPH_TICK_FULL:-0}" = 1 ]; then TICK_LINES=full; fi
# and whether anyone could read this run at all: a terminal, or a pipe the caller captures. A script that
# starts a tick as background work throws its lines away (drift.sh, merge.sh, report.sh, resume.sh,
# status.sh: each >/dev/null), and the loop's own run writes to its log; such a run prints every lane as it
# always did. It hides nothing either, because only a hiding pass keeps the seen record (TICK_QUIET around
# skip_shown) — a pipe can also carry lines to a consumer that drops them (report.sh pipes a lane tick).
TICK_READ=1
tick_output_read || TICK_READ=0

lane_sh() { bash "$HERE/lane.sh" "$@"; }

# the repositories to read, one primary checkout per line; in a test run or a trial only its own
# (trial_repos, src/common.sh), also one that --repo or the current folder names
repo_list() { repo_names | trial_repos; }
repo_names() {
    if [ -n "$repos" ]; then
        printf '%s\n' "$repos" | awk 'NF && !seen[$0]++' | while IFS= read -r r; do
            (cd "$r" 2>/dev/null && pwd)
        done
    elif [ -n "$lane" ]; then
        git rev-parse --show-toplevel 2>/dev/null
    else
        lane_repos
    fi
}

# migrate_dir DIR REPO: every lane file without .state in DIR (open) and DIR/closed. Each file is
# read through read_json's cache, and one jq judges them all (a folder holds many closed lanes).
migrate_dir() {
    local d="$1" r="$2" f n j o fs=() verdicts v k=0 same=""
    # a closed lane the closed-lane cache holds unchanged needs no migration (src/view.sh view_cache_same)
    [ -n "$lane" ] || same="$(tick_same "$d")"$'\n'
    for f in "$d"/*.yaml "$d"/closed/*.yaml; do
        [ -f "$f" ] || continue
        n="${f##*/}"; n="${n%.yaml}"
        [ -z "$lane" ] || [ "$n" = "$lane" ] || continue
        case "$same" in *$'\n'"$f"$'\n'*) continue ;; esac
        fs+=("$f")
    done
    [ ${#fs[@]} -gt 0 ] || return 0
    # needs_migrate (MIGRATE_JQ, src/common.sh): migrated once. One line per file: m (migrate) or -.
    # The records go straight to jq (a string that grew by each lane was quadratic)
    verdicts="$(for f in ${fs[@]+"${fs[@]}"}; do
            o=0; [ "${f%/*}" != "$d" ] || o=1
            # a file that cannot be read goes on to the check below
            if j="$(read_json "$f" 2>/dev/null)" && [ -n "$j" ]; then printf '{"o":%s,"j":%s}\n' "$o" "$j"
            else printf '{"bad":true}\n'; fi
        done | jq -r "$MIGRATE_JQ"'try (if .bad then "m" else .o as $open | .j
        | if needs_migrate($open) then "m" else "-" end end) catch "-"' 2>/dev/null)"
    # a stream jq could not read to its end (a file of two YAML documents): one jq per file
    if [ "$(printf '%s\n' "$verdicts" | grep -c .)" -ne ${#fs[@]} ]; then
        verdicts="$(for f in ${fs[@]+"${fs[@]}"}; do
            o=0; [ "${f%/*}" != "$d" ] || o=1
            v="$(read_json "$f" 2>/dev/null | jq -r --argjson open "$o" "$MIGRATE_JQ"'if needs_migrate($open) then "m" else "-" end' 2>/dev/null | head -1)"
            echo "${v:-m}"
        done)"
    fi
    while IFS= read -r v; do
        f="${fs[$k]:-}"; k=$((k + 1))
        [ -n "$f" ] && [ "$v" = m ] || continue
        n="${f##*/}"; n="${n%.yaml}"
        yq -e '.' "$f" >/dev/null 2>&1 || continue
        if [ "${f%/*}" = "$d" ]; then lane_sh migrate --repo "$r" --lane "$n"
        else lane_sh migrate --repo "$r" --lane "$n" --closed; fi
    done <<<"$verdicts"
}

# E.1 The lane's own pull request, read for that lane only from the facts cache: the recorded one
# by number, else its branch's (the fetcher's pullRequests(headRefName:) read), never a repository-wide list. Identity:
# the URL's owner/name is the checkout's, not cross-repository, the head is the lane branch, and
# (branch reads) made at or after the lane. A failed read is UNKNOWN: {error}, no move from it.
# MERGED is final (not read again); CLOSED is read again, with the --head read for a newer own
# pull request. The pull requests the lane only mentions are read one by one, facts only.
# The facts come from the cache <lane folder>/gh-facts.json that ghfacts.sh writes (one batched
# GraphQL query per repository per cycle, from the timer); the tick itself never calls gh.
# gh_cache_load REPO sets GH_CACHE; cache_pr URL prints the cached pull request (this repository's
# by number, another's by URL) or nothing; cache_stale prints why the facts are stale, or nothing.
GH_CACHE="{}" GH_NWO=""
gh_cache_load() { # repo
    GH_CACHE="$(jq -c 'objects' "$(lane_dir "$1")/gh-facts.json" 2>/dev/null)" || GH_CACHE="{}"
    [ -n "$GH_CACHE" ] || GH_CACHE="{}"
    GH_NWO="$(jq -r '.repo // ""' <<<"$GH_CACHE")"
}
cache_pr() { # url
    jq -c --arg u "$1" '($u | capture("github\\.com/(?<o>[^/]+/[^/]+)/pull/(?<k>[0-9]+)")) as $m
        | (if ($m.o | ascii_downcase) == ((.repo // "") | ascii_downcase) then (.prs // {})[$m.k] else (.foreign // {})[$u] end) // empty' <<<"$GH_CACHE" 2>/dev/null
}
cache_stale() {
    jq -r 'if (.stale_since // null) != null then "GitHub facts stale since \(.stale_since)\(if .error then ": \(.error)" else "" end)" else empty end' <<<"$GH_CACHE" 2>/dev/null
}
NO_FACTS="no GitHub facts yet: the fetcher has not read this repository (engine.sh facts --refresh)"
# bot_facts REPO FILE PR-JSON: the reviews of the lane's own pull request (F.5), one verdict per bot
# of the definition into .facts.bots: only reviews of user.type Bot and login <bot>[bot]; the latest
# APPROVED, CHANGES_REQUESTED or DISMISSED one decides; an approval counts on the head, or on an
# older commit when the lane's own diff is the same (src/owndiff.sh). A failed read is UNKNOWN.
bot_facts() {
    local r="$1" f="$2" pr="$3" bots out v head c base
    bots="$(yq -o=json '.definition.bots // []' "$f" 2>/dev/null)"
    [ "$(jq 'length' <<<"$bots")" -gt 0 ] || return 0
    head="$(jq -r '.headRefOid // ""' <<<"$pr")"
    base="origin/$(jq -r '.baseRefName // "main"' <<<"$pr")"
    git -C "$r" rev-parse --verify -q "$base" >/dev/null || base="${base#origin/}"
    # the cached reviews, in the REST shape the rules below read
    if ! out="$(jq -ce '.reviews | arrays | map({user: {login, type}, state, commit_id: .commit, submitted_at: .submittedAt})' <<<"$pr" 2>/dev/null)"; then
        v="$(jq -c '[.[] | {(.): {verdict: "UNKNOWN", reason: "the reviews could not be read"}}] | add' <<<"$bots")"
    else
        v="{}"
        for b in $(jq -r '.[]' <<<"$bots"); do
            last="$(jq -c --arg l "${b}[bot]" '[.[] | select(.user.type == "Bot" and .user.login == $l and (.state | IN("APPROVED", "CHANGES_REQUESTED", "DISMISSED")))]
                | sort_by(.submitted_at // "") | last // empty' <<<"$out")"
            if [ -z "$last" ]; then res='{"verdict": "WAIT", "reason": "no deciding review yet"}'
            else
                case "$(jq -r .state <<<"$last")" in
                    CHANGES_REQUESTED) res='{"verdict": "NO", "reason": "changes requested"}' ;;
                    DISMISSED) res='{"verdict": "WAIT", "reason": "its latest approval was dismissed"}' ;;
                    APPROVED)
                        c="$(jq -r '.commit_id // ""' <<<"$last")"
                        if [ "$c" = "$head" ] || { [ -n "$c" ] && pass_holds "$r" "$c" "$head" "$base" 2>/dev/null; }; then res='{"verdict": "MET", "reason": "approved"}'
                        else res='{"verdict": "WAIT", "reason": "approved an older commit; the change moved since"}'; fi ;;
                esac
            fi
            v="$(jq -c --arg b "$b" --argjson x "$res" '.[$b] = $x' <<<"$v")"
        done
    fi
    facts_write "$r" "$(path_base "$f" .yaml)" bots "$v" "$f"
}

# facts_write REPO LANE KEY VALUE FILE: lane.sh facts, only when the lane file does not hold these
# facts already (lane.sh would write nothing then): a tick writes the same facts again for most lanes
facts_write() {
    read_json "$5" 2>/dev/null | jq -e --arg k "$3" --argjson v "$4" '(.facts // {})[$k] == $v' >/dev/null 2>&1 && return 0
    lane_sh facts --repo "$1" --lane "$2" --key "$3" --value "$4" >/dev/null
}

# pr_url_key URL: a pull request URL to compare: lower case, http read as https
pr_url_key() { local u; u="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"; printf '%s' "${u/#http:/https:}"; }

# own_pr_pick REPO FILE: a pull request linked to the lane (attached or mentioned: a RESULT line, report.sh,
# lane.sh pr) becomes its own PR once the fetcher read it (references/rework.md): this repository, not a
# fork, OPEN, its head the lane's branch or the branch the lane's worktree has checked out, the newest
# one; only while the lane has no own PR or its own PR is MERGED or CLOSED. A new head branch is recorded too.
own_pr_pick() {
    local r="$1" f="$2" lj n url pst wt wtb branch u p pick=""
    [ -n "$GH_NWO" ] || return 0
    lj="$(read_json "$f")" || return 0
    case "$lj" in (*/pull/*) ;; (*) return 0 ;; esac
    IFS=$'\x1f' read -r n url pst branch wt < <(jq -r "[.lane, ($PR_JQ), (if .facts.pr.error then \"?\" else .facts.pr.state // \"\" end), (.branch // \"\"),
        ([(.owned // [])[] | select(.kind == \"worktree\" and (.status // \"owned\") != \"released\") | .path // empty][0] // \"\")]
        | map(tostring | gsub(\"[\\u001f\\n]\"; \" \")) | join(\"\\u001f\")" <<<"$lj" 2>/dev/null)
    [ -z "$url" ] || [ "$pst" = MERGED ] || [ "$pst" = CLOSED ] || return 0
    wtb=""; [ -z "$wt" ] || wtb="$(git -C "$wt" symbolic-ref --short -q HEAD 2>/dev/null)"
    [ -n "$branch$wtb" ] || return 0
    while IFS= read -r u; do
        [ -n "$u" ] && [ "$(pr_url_key "$u")" != "$(pr_url_key "$url")" ] || continue
        p="$(cache_pr "$u")" || continue
        p="$(jq -c --arg nwo "$GH_NWO" --arg b "$branch" --arg w "$wtb" 'objects | select(.state == "OPEN" and ((.isCrossRepository // false) | not)
            and ((.url | capture("github.com/(?<o>[^/]+/[^/]+)/pull/") | .o | ascii_downcase) == ($nwo | ascii_downcase))
            and ((.headRefName // "") as $h | $h != "" and ($h == $b or $h == $w)))' <<<"$p" 2>/dev/null)"
        [ -n "$p" ] || continue
        if [ -z "$pick" ] || [ "$(jq -r '.createdAt // ""' <<<"$p")" \> "$(jq -r '.createdAt // ""' <<<"$pick")" ]; then pick="$p"; fi
    done < <(jq -r '[(.attached_prs // [])[], ((.facts.mentioned // [])[] | .url // empty)] | unique_by(ascii_downcase) | .[]' <<<"$lj" 2>/dev/null)
    [ -n "$pick" ] || return 0
    u="$(jq -r '.headRefName' <<<"$pick")"
    [ "$u" = "$branch" ] || lane_sh set --repo "$r" --lane "$n" --key branch --value "$u" >/dev/null
    lane_sh set --repo "$r" --lane "$n" --key pr --value "$(jq -r .url <<<"$pick")" >/dev/null
}

own_pr() { # repo file: writes .facts.pr and .facts.own_prs (and the recorded PR when a newer own one is found)
    local r="$1" f="$2" lj n st pst purl url branch created out nwo found err="" stale
    own_pr_pick "$r" "$f"
    lj="$(read_json "$f")" || return 0
    # the fields in one jq (a unit separator: read would merge the tabs around an empty field)
    # a MERGED state recorded with an error (the fetch failed as the PR merged) is unknown, not final
    IFS=$'\x1f' read -r n st pst purl url branch created < <(jq -r "[.lane, (.state // \"\"), (if .facts.pr.error then \"\" else .facts.pr.state // \"\" end), (.facts.pr.url // \"\"), ($PR_JQ), (.branch // \"\"), (.created // \"\")]
        | map(tostring | gsub(\"[\\u001f\\n]\"; \" \")) | join(\"\\u001f\")" <<<"$lj" 2>/dev/null)
    [ "$st" != closed ] || return 0
    # a merged PR is final, while it is still the lane's PR: a newer own PR (the pr node, the
    # implementer's pass, lane.sh set --key pr) is read like any other (URLs compared in lower case, http
    # read as https); the PRs it mentions are still read (a follow-up PR in another repository)
    [ "$pst" != MERGED ] || [ "$(pr_url_key "$purl")" != "$(pr_url_key "$url")" ] || { mentioned "$r" "$f"; return 0; }
    nwo="$GH_NWO"
    [ -n "$nwo" ] || err="$NO_FACTS"
    found=""
    if [ -z "$err" ] && [ -n "$url" ]; then
        found="$(cache_pr "$url")"
        [ -n "$found" ] || err="no GitHub facts yet for $url (engine.sh facts --refresh)"
    fi
    if [ -z "$err" ] && [ -n "$branch" ] && { [ -z "$found" ] || [ "$(jq -r .state <<<"$found")" = CLOSED ]; }; then
        # the branch's own pull requests: same repository, made at or after the lane; the newest
        if out="$(jq -ce --arg b "$branch" '. as $c | (.branches // {})[$b] | arrays | map(tostring) as $ks | [$ks[] as $k | ($c.prs // {})[$k] | objects]' <<<"$GH_CACHE" 2>/dev/null)"; then
            newer="$(jq -c --arg c "$created" --arg b "$branch" '[.[] | select((.isCrossRepository // false) | not) | select(.headRefName == $b)
                | select((.createdAt // "") == "" or $c == "" or .createdAt >= $c)] | sort_by(.createdAt // "", .number) | last // empty' <<<"$out")"
            if [ -n "$newer" ] && { [ -z "$found" ] || [ "$(jq -r .url <<<"$newer")" != "$(jq -r .url <<<"$found")" ]; } &&
                { [ -z "$found" ] || [ "$(jq -r .state <<<"$newer")" != CLOSED ]; }; then
                found="$newer"
                lane_sh set --repo "$r" --lane "$n" --key pr --value "$(jq -r .url <<<"$found")" >/dev/null
            fi
        else
            [ -n "$found" ] || err="no GitHub facts yet for branch $branch (engine.sh facts --refresh)"
        fi
    fi
    if [ -z "$err" ] && [ -n "$found" ]; then
        # identity: this repository, not a fork, the lane's branch
        if [ "$(jq -r '.url | capture("github.com/(?<o>[^/]+/[^/]+)/pull/") | .o' <<<"$found" 2>/dev/null)" != "$nwo" ]; then
            err="pull request $(jq -r .url <<<"$found") is not of $nwo"
        elif [ "$(jq -r '.isCrossRepository // false' <<<"$found")" = true ]; then
            err="pull request $(jq -r .url <<<"$found") is from a fork"
        elif [ -n "$branch" ] && [ "$(jq -r '.headRefName // ""' <<<"$found")" != "$branch" ]; then
            err="pull request $(jq -r .url <<<"$found") is not of branch $branch"
        fi
    fi
    # stale facts (the fetcher backs off): shown, marked unknown, so nothing moves on them. Their
    # error is the reason a pull request or branch has no facts yet, so it comes first
    stale="$(cache_stale)"
    case "$err" in "" | "no GitHub facts yet for "*) [ -z "$stale" ] || err="$stale" ;; esac
    if [ -n "$err" ]; then
        # the last known facts stay visible, marked unknown: nothing moves on them
        facts_write "$r" "$n" pr "$(jq -c --arg e "$err" --argjson c "${found:-null}" '($c // .facts.pr // {}) | del(.createdAt, .reviews, .reviewsTotal, .threads, .updatedAt) + {error: $e}' <<<"$lj")" "$f"
    elif [ -n "$found" ]; then
        facts_write "$r" "$n" pr "$(jq -c 'del(.createdAt, .reviews, .reviewsTotal, .threads, .updatedAt)' <<<"$found")" "$f"
        # facts.own_prs: the checked PR upserted by URL (state, title and mergedAt updated, createdAt kept
        # from the cache); an earlier own PR is never removed. A lane from before the record starts it
        # with its recorded facts.pr when that is another PR
        facts_write "$r" "$n" own_prs "$(jq -c --argjson p "$found" '
            def k: ascii_downcase | sub("^http:"; "https:");
            ($p | {number, url, title: (.title // ""), state, createdAt: (.createdAt // null), mergedAt: (.mergedAt // null)}) as $e
            | (.facts.own_prs // (if (.facts.pr.url // "") != "" and ((.facts.pr.url | k) != ($e.url | k))
                  then [.facts.pr | {number, url, title: (.title // ""), state, createdAt: (.createdAt // null), mergedAt: (.mergedAt // null)}] else [] end))
            | if any(.[]; (.url | k) == ($e.url | k)) then map(if (.url | k) == ($e.url | k) then . + ($e | del(.createdAt)) + {createdAt: (.createdAt // $e.createdAt)} else . end)
              else . + [$e] end' <<<"$lj")" "$f"
        [ "$(jq -r .state <<<"$found")" = MERGED ] || bot_facts "$r" "$f" "$found"
    elif [ -n "$(jq -r '.facts.pr.error // ""' <<<"$lj")" ]; then
        # the facts are read and the lane has no pull request of its own (a review lane, whose
        # reviewed PR is a mentioned one; a branch not pushed yet): an old error no longer holds
        facts_write "$r" "$n" pr '{}' "$f"
    fi
    mentioned "$r" "$f"
}
mentioned() { # repo file: each pull request URL the lane holds that is not its own, read by itself
    local r="$1" f="$2" lj n own urls u out facts="[]" old
    lj="$(read_json "$f")" || return 0
    # a lane whose JSON holds no "/pull/" text holds no pull request URL: no jq
    case "$lj" in (*/pull/*) ;; (*) return 0 ;; esac
    lane_fields "$lj"; n="$LF_LANE"
    own="$(jq -r '.facts.pr.url // ""' <<<"$lj")"
    [ -n "$own" ] || own="$(jq -r "$PR_JQ" <<<"$lj")"
    # a recorded PR of another repository (a review lane's target) is no own PR: it is read here
    case "$(pr_url_key "$own")" in "" | "https://github.com/$(printf '%s' "$GH_NWO" | tr '[:upper:]' '[:lower:]')/pull/"*) ;; *) [ -z "$GH_NWO" ] || own="" ;; esac
    # the lane's own words, results, attached PRs (lane.sh pr) and own PRs, never its last mentioned
    # facts: a URL that only they hold (lane.sh pr --remove) is no longer listed
    urls="$(jq -r --arg own "$own" '[(del(.facts) | .. | strings), (.facts.pr.url // empty), ((.facts.own_prs // [])[] | .url // empty) | strings | scan("https?://github\\.com/[^/ ]+/[^/ ]+/pull/[0-9]+")] | unique_by(ascii_downcase) | map(select(ascii_downcase != ($own | ascii_downcase))) | .[]' <<<"$lj" 2>/dev/null)"
    old="$(jq -c '.facts.mentioned // []' <<<"$lj")"
    if [ -z "$urls" ]; then [ "$old" = "[]" ] || facts_write "$r" "$n" mentioned '[]' "$f"; return 0; fi
    while IFS= read -r u; do
        [ -n "$u" ] || continue
        # a final one is not read again
        out="$(jq -c --arg u "$u" '[.[] | select(.url == $u and (.state == "MERGED" or .state == "CLOSED"))][0] // empty' <<<"$old")"
        if [ -z "$out" ]; then
            out="$(cache_pr "$u")" && out="$(jq -ce "$PR_CONFLICT_JQ"'objects | {number, url, state, isDraft, reviewDecision, mergedAt} + (if pr_conflict then {conflict: true} else {} end) + {merge_status: pr_status}' <<<"$out" 2>/dev/null)" ||
                out="$(jq -c --arg u "$u" '([.[] | select(.url == $u)][0] // {number: ($u | capture("/pull/(?<k>[0-9]+)") | .k | tonumber), url: $u, state: "UNKNOWN"}) + {error: "no GitHub facts yet"}' <<<"$old")"
        fi
        facts="$(jq -c --argjson o "$out" '. + [$o]' <<<"$facts")"
    done <<<"$urls"
    facts_write "$r" "$n" mentioned "$facts" "$f"
}

# J.5 Old resources: the first tick that can read Herdr drops each unconfirmed entry a successful
# read does not show, then names every live old resource of every lane in ONE DO line: the orchestrator decides
# to own, release or leave each alone. The engine touches none.
old_resources() { # repo dir
    local r="$1" d="$2" c e out al wl f n lj live lines="" ent kind
    { compgen -G "$d/*.yaml" || compgen -G "$d/closed/*.yaml"; } >/dev/null || return 0
    grep -l 'status: unconfirmed' "$d"/*.yaml "$d"/closed/*.yaml >/dev/null 2>&1 || return 0
    herdr_bin || return 0
    al="$(hx agent list 2>/dev/null)" && jq -e '.result.agents | arrays' >/dev/null 2>&1 <<<"$al" || return 0
    wl="$(hx workspace list 2>/dev/null)" && jq -e '.result.workspaces | arrays' >/dev/null 2>&1 <<<"$wl" || return 0
    for f in "$d"/*.yaml "$d"/closed/*.yaml; do
        [ -f "$f" ] || continue
        lj="$(read_json "$f" 2>/dev/null)" || continue
        lane_fields "$lj"; n="$LF_LANE"
        c=""; [ "${f%/*}" = "$d" ] || c=--closed
        while IFS=$'\t' read -r ent kind; do
            [ -n "$ent" ] || continue
            e="$(jq -c --argjson n "$ent" '.owned[] | select(.n == $n)' <<<"$lj")"
            case "$kind" in
            agent) live="$(jq -r --arg a "$(jq -r .name <<<"$e")" '[.result.agents[] | select(.name == $a) | "pane \(.pane_id // "?"), \(.agent // "?"), cwd \(.cwd // "?")"][0] // ""' <<<"$al")" ;;
            workspace) live="$(jq -r --arg w "$(jq -r .workspace <<<"$e")" '[.result.workspaces[] | select(.workspace_id == $w) | "checkout \(.worktree.checkout_path // "?"), branch \(.worktree.branch // "?")"][0] // ""' <<<"$wl")" ;;
            tab) live=""; out="$(hx tab get "$(jq -r .tab <<<"$e")" 2>&1)" && live="workspace $(jq -r '.result.tab.workspace_id // "?"' <<<"$out" 2>/dev/null)"
                 [ -n "$live" ] || grep -q tab_not_found <<<"$out" || continue ;;
            esac
            if [ -z "$live" ]; then
                lane_sh own --repo "$r" --lane "$n" $c --kind "$kind" --entry "$ent" --released "not live after the migration" >/dev/null
            else
                lines="$lines- $n ($( [ -z "$c" ] && echo open || echo closed)) entry $ent: $kind $(jq -r '.name // .workspace // .tab' <<<"$e"): $live"$'\n'
            fi
        done < <(jq -r '(.owned // [])[] | select(.status == "unconfirmed") | [.n, .kind] | @tsv' <<<"$lj")
    done
    [ -n "$lines" ] || return 0
    # said at each tick until the decision (or an older question) is there
    for f in "$d"/*.yaml; do
        [ -f "$f" ] || continue
        ! yq -e '(.questions // [])[] | select(.source == "old-resources")' "$f" >/dev/null 2>&1 || return 0
    done
    f="$(find "$d" -maxdepth 1 -name '*.yaml' | sort | head -1)"
    [ -n "$f" ] || return 0
    n="$(path_base "$f" .yaml)"
    ! decided_about "$(lane_session "" "$(yq -r '.owner // ""' "$f")")" "$r" "$n" old-resources || return 0
    printf 'DO %s decide old-resources: old lanes left live resources (%s); recommended: leave them alone; record it (decide.sh add --class old-resources)\n' "$n" "$(paste -s -d ';' - <<<"${lines%$'\n'}" | sed 's/^- //; s/;- /; /g')"
}

# decided_about SESSION REPO LANE CLASS: 0 when the orchestrator recorded a decision of that class for the lane
decided_about() {
    session_json "$1" | jq -e --arg r "$2" --arg l "$3" --arg c "$4" 'any((.decisions // [])[]; .class == $c and .lane == $l and .repo == $r)' >/dev/null 2>&1
}

# E.2 On merged: the nodes not done become skipped by merge (a skip by the user keeps its words),
# the open questions are withdrawn ("the PR merged"), and an unmet after-merge criterion or a merge
# into another base becomes a follow-up note: evidence, never a block.
settle_merged() { # repo file: settle, then auto-update for a merge done here or elsewhere
    local r="$1" f="$2" n url sn
    n="$(path_base "$f" .yaml)"
    lane_sh settle --repo "$r" --lane "$n" >/dev/null
    # self-update.sh does nothing while auto-update is off, and handles each pull request once
    url="$(yq -r '.facts.pr.url // ""' "$f" 2>/dev/null)"
    [ -n "$url" ] || return 0
    sn="$(lane_session "" "$(yq -r '.owner // ""' "$f")")"
    bash "$HERE/self-update.sh" merged --repo "$r" ${sn:+--session "$sn"} --pr "$url" || true
}

# target LANE-JSON CLOSED VIEW-ENTRY: the state the facts prove now, or "" for no move
#   the lane's own pull request merged (any open state)            -> merged
#   merged, and the lane's agents released (no node state counts but an after_merge node not over), nothing
#   holds it (finish_hold, src/done.sh) -> done
#   a report lane whose report check is met (finished, nothing of the user's open) -> done
#   done with an open pull request, a node that runs again or a new unmet done item -> the state of the
#     node facts, working while such an item is not met; else no move (a later merge is settled in reconcile)
#   closed in the open folder (restored)                           -> done when restored done, else the facts
#   every node finished but the lane's own pull request conflicts with its base -> working
#   else the state of the node facts
#   a monitor lane (src/state.sh monitor_lane) is never merged and never planning to landable:
#     monitoring: its final report passed (monitor_done: a stop, or every until met); an open
#                 finding stays open and shows it under NEEDS YOU   -> done
#     done, queued: no move (only lane.sh restart and engine.sh close leave done)
#     closed in the open folder (restored)                          -> monitoring
#     an old lane in planning to merged (made before monitoring)    -> monitoring
target() {
    jq -r --argjson closed "$2" --argjson v "${3:-null}" "$STATE_JQ$DONE_JQ"'
        . as $l | (.state // "") as $s | def_end as $end
        | (if $closed == 1 then "closed"
          elif monitor_lane then
              (if $s == "monitoring" then (if monitor_done then "done" else "" end)
               elif $s == "closed" then (if (.restored // null) != null then "monitoring" else "" end)
               elif $s | IN("planning", "working", "reviewing", "landable", "merged") then "monitoring"
               else "" end)
          # done while a pull request of the lane is still open, a node runs again, or a done item was
          # added since: back to the state its nodes give, working while such an item is not met
          elif $s == "done" then (if reopen_done or reopen_run or reopen_items then (node_state
              | if IN("done", "landable") then (if ($l | reopen_items) then "working" else "landable" end) else . end) else "" end)
          elif $s == "queued" then ""
          elif $s == "closed" then (if .restored == "done" then "done" else node_state | if . == "done" then "landable" else . end end)
          elif settled and $s != "merged" then "merged"
          # re-opened work (references/rework.md): the new work sets the state until a new own PR exists
          elif rework_open then rework_state($v.followup)
          elif $s == "merged" and (reworked | not) then (if ($v.disposed // false) and finish_hold == "" and (open_prs | length) == 0 and all(.graph | keys_unsorted[]; . as $n | ($l.graph[$n].after_merge // false) != true or ($l | over($n))) then "done" else "" end)
          elif report_done then "done"
          elif ($s | IN("working", "reviewing", "landable")) and complete then "done"
          else node_state | if IN("done", "landable") and ($l | new_items | length) > 0 then "working" elif . == "done" then "" elif . == "landable" and $end != "merged" then "" elif . == "landable" and ($l | conflicting) then "working" elif . == "landable" and ($v.ci_hold // "") != "" then "working" else . end end)
        # a move the table has not goes through working when it can (landable -> working, then on),
        # else it waits
        | . as $t | if $t == "" or $t == $s or $closed == 1 or ($l | allowed($s; $t)) then $t
          elif ($l | allowed($s; "working")) then "working" else "" end' <<<"$1"
}

# reason_for LANE-JSON STATE VIEW-ENTRY: one line, the fact that proves the move
reason_for() {
    jq -r --arg to "$2" --argjson v "${3:-null}" "$STATE_JQ$DONE_JQ"'
        if monitor_lane and $to == "monitoring" then
            (if .restored != null then "restored by the user" else "a monitor lane watches its targets (MONITORING)" end)
        elif monitor_lane and $to == "done" and (.stop // null) != null then "stopped by the user; its final report is recorded"
        elif monitor_lane and $to == "done" then "every target met its until; its final report is recorded"
        elif reopen_done then "not done: PR \(open_prs | join(", ")) still open"
        elif reopen_run then "open again: \(.run_after_done.node) runs again\(if own_pr_open then " while PR #\(.facts.pr.number) is open" else "" end)"
        elif $to == "working" and current == null and (new_items | length) > 0 then "not met: \(new_items | join(", "))"
        elif $to == "merged" then "PR #\(.facts.pr.number) merged"
        elif $to == "done" and complete then "the definition ends before the merge (pr: \(def_end)) and it is complete"
        elif rework_open and ($to | IN("planning", "working", "reviewing")) then
            "re-opened work after PR #\(.facts.pr.number // "?") \((.facts.pr.state // "") | ascii_downcase): \(if current != null then "current node \(current)" else "node \(.facts.rework.node // "?"); next: its new PR" end)"
        elif .restored != null then "restored by the user"
        elif $to == "working" and conflicting then "PR conflicts with \(.facts.pr.baseRefName // "main") (PR #\(.facts.pr.number))"
        elif $to == "working" and ($v.ci_hold // "") != "" and (. as $l | all(.graph | keys_unsorted[]; . as $n | ($l.graph[$n].after_merge // false) or ($l | over($n)))) then $v.ci_hold
        elif $to == "done" and report_lane then "the report check is met (the definition of done)"
        elif $to == "done" then "the lane is finished and its agents are released"
        else (current // "") as $c
            | if $c != "" then "current node \($c)"
              elif report_missing != "" then "every node finished, but \(report_missing) has no report file (lane.sh node --ref)"
              else "every node finished" end end' <<<"$1"
}

# E.7, E.8 What the engine does itself for a merged or done lane, as finish_owner (src/afk.sh) says: a
# merged lane's agents are released while auto-done is on and it is not paused (dispose.sh, which keeps
# its busy and feedback checks); a done lane is closed while auto-close is on and it is not paused, else
# the user is asked once. A paused merged lane holds: no close-on-merge, no auto-done.
# forwards LANE-JSON: one FORWARD line per reviewed pull request that an open lane owns, for a
# done review lane whose findings were neither forwarded nor declined (review-owner.sh)
forwards() {
    local lj="$1" r p line
    lane_fields "$lj"
    [ "$LF_PATTERN" = review ] || [ "$LF_PATTERN" = review-stack ] || return 0
    [ -z "$(jq -r '.forwarded // ""' <<<"$lj")" ] || return 0
    r="$(jq -r '.root // ""' <<<"$lj")"
    [ -n "$r" ] || r="$(repo_list | head -1)"
    jq -r '[(.inputs.pr // empty), (.graph[] | select(.agent == "poster") | .brief // "" | scan("https?://[^ ,]*[0-9]"))] | unique[]' <<<"$lj" |
        while IFS= read -r p; do
            [ -n "$p" ] || continue
            (cd "$r" 2>/dev/null && bash "$HERE/review-owner.sh" --pr "$p" 2>/dev/null) | while IFS= read -r line; do
                case "$line" in "OWNER "*) printf 'FORWARD %s %s %s\n' "$(lane_fields "$lj"; printf '%s' "$LF_LANE")" "$p" "${line#OWNER }" ;; esac
            done
        done
}

# dispose_held REPO LANE OUT NEXT: a refused release of a merged lane (dispose.sh). The feedback loop
# holding it raises one event (notify.sh feedback), so the orchestrator writes the note; any other
# reason waits for the user
dispose_held() {
    case "$3" in
    "NOT DISPOSED: feedback due"*)
        printf 'DO %s feedback due: ask the live agents, then write the note; then %s (%s)\n' "$2" "$4" "$(head -1 <<<"$3")"
        bash "$HERE/notify.sh" feedback --repo "$1" --lane "$2" --note "$(head -1 <<<"${3#NOT DISPOSED: feedback due: }")" >/dev/null 2>&1 || true ;;
    "NOT DISPOSED: agent entries not confirmed"*)
        # an entry a stopped start left creating (or an old unconfirmed one) never settles by itself:
        # a DO line (an event) per entry with how to settle it, never a silent WAIT
        local e
        while IFS=$'\t' read -r e; do
            [ -n "$e" ] || continue
            printf 'DO %s confirm-agents %s; why: %s; then %s\n' "$2" "$e" "$(head -1 <<<"$3")" "$4"
        done < <(read_json "$(lane_file "$1" "$2")" 2>/dev/null | jq -r --arg l "$2" '(.owned // [])[]
            | select(.kind == "agent" and (.status | IN("creating", "unconfirmed")))
            | "\(.name // "?"): agent entry \(.n) is \(.status) (a start that stopped, or an old record): when herdr agent list shows it, lane.sh own --lane \($l) --kind agent --entry \(.n) --id \(.name // "NAME") --pane PANE; when it is gone, lane.sh own --lane \($l) --kind agent --entry \(.n) --failed \"half-finished start\""') ;;
    *) printf 'WAIT %s %s; next: the user\n' "$2" "$(head -1 <<<"$3")" ;;
    esac
}

# lifecycle_bound REPO LANE: 0 when the lane has joined a lifecycle, or its repository uses one
# (lifecycle.sh for, read once per repository per tick)
lifecycle_bound() {
    [ ! -f "$(lane_dir "$1")/lifecycle/$2.json" ] || return 0
    case "${LC_REPOS:-}" in *"|$1=1|"*) return 0 ;; *"|$1=0|"*) return 1 ;; esac
    if bash "$HERE/lifecycle.sh" for --repo "$1" >/dev/null 2>&1; then LC_REPOS="${LC_REPOS:-}|$1=1|"; return 0; fi
    LC_REPOS="${LC_REPOS:-}|$1=0|"; return 1
}
# lifecycle_wait STAGE-JSON: what a lifecycle lane waits for, one line
lifecycle_wait() {
    jq -r '"lifecycle \(.name): \(.stage // "no stage yet")\(if .status then " (\(.status))" else "" end)\(if .problem then ", PROBLEM at \(.problem.stage)" else "" end); next: \(if .next then "\(.next.id), on \(.next.on)\(if .next.by == "me" then " (the user: [\(.next.on)] in the panel, or lifecycle.sh mark --event \(.next.on))" else "" end)" else "the close" end)\(if .deploy_window then "; deploy window \(.deploy_window)" else "" end)"' <<<"$1"
}

# close_on_merge REPO FILE SESSION: a MERGED lane under close-on-merge (on by default) with nothing
# planned after the merge: the pull request MERGED in the facts cache (no gh call); every unmet criterion superseded by
# the merge; the lane's own agents disposed of; DONE, then the done step closes it. Returns 1 when the
# setting is off, work is planned (the tick says what) or gh is not read (--no-gh): today's path runs.
close_on_merge() {
    local r="$1" f="$2" sess="$3" lj n planned url out by num
    lj="$(read_json "$f" 2>/dev/null)" || return 1
    lane_fields "$lj"; n="$LF_LANE"
    case "$(closeonmerge_state "$sess" "$r" "$n")" in "on "*) ;; *) return 1 ;; esac
    planned="$(jq -r "$STATE_JQ$DONE_JQ"' after_merge_lines | join("; ")' <<<"$lj")"
    if [ -n "$planned" ]; then printf 'WAIT %s planned after the merge: %s\n' "$n" "$planned"; return 1; fi
    # re-opened work (references/rework.md): a node that runs, or a new own PR not merged, holds the close
    # and auto-done alike (return 0: nothing else acts on this tick)
    out="$(jq -r "$STATE_JQ$DONE_JQ"' . as $l | if reworked then "re-opened work" else
        ([.graph | keys_unsorted[] | select(($l.nodes[.].status // "") | IN("running", "starting", "blocked"))
          | select(($l.graph[.].after_merge // false) != true)][0] // "" | if . != "" then "node \(.) runs" else "" end) end' <<<"$lj")"
    if [ -n "$out" ]; then printf 'WAIT %s close-on-merge: %s; next: that work ends\n' "$n" "$out"; return 0; fi
    # the lane's pr: first (PR_JQ), else the PR the facts read
    url="$(jq -r "($PR_JQ) as \$p | if \$p != \"\" then \$p else .facts.pr.url // \"\" end" <<<"$lj")"
    [ -n "$url" ] || return 1
    num="${url##*/pull/}"
    # the merge, as the facts cache has it now (the batched query reads mergedBy; no gh call)
    gh_cache_load "$r"
    out="$(cache_pr "$url")"
    if [ "$(jq -r '.state // ""' <<<"$out" 2>/dev/null)" != MERGED ]; then
        printf 'WAIT %s close-on-merge: PR #%s is not MERGED in the GitHub facts yet; next: the next tick\n' "$n" "$num"
        return 0
    fi
    by="$(jq -r '.mergedBy // "" | if type == "object" then .login // "" else . end' <<<"$out")"
    lane_sh supersede --repo "$r" --lane "$n" --text "merge of PR #$num${by:+ by $by}" >/dev/null
    if ! out="$(bash "$HERE/dispose.sh" --repo "$r" --lane "$n" --session "$sess" --close-on-merge 2>&1)"; then
        dispose_held "$r" "$n" "$out" "close-on-merge goes on"
        return 0
    fi
    printf 'DID %s %s\n' "$n" "$out"; MOVED=1
    lane_sh transition --repo "$r" --lane "$n" --to "done" --reason "PR #$num merged and nothing is planned after it (close-on-merge)" >/dev/null && act "$r" "$f"
    return 0
}

# fresh_base REPO BASE: the ref a new lane branch starts from. The base remote (origin) is fetched
# first and the branch starts from origin/<base>, never from the local branch of the same name, which
# merge.sh never moves (a stale local main made new lanes start old). BASE empty: the primary
# checkout's branch. A ref already on a remote, no origin or no such remote branch: BASE unchanged.
fresh_base() {
    local r="$1" b="$2"
    git -C "$r" remote get-url origin >/dev/null 2>&1 || { printf '%s' "$b"; return 0; }
    case "$b" in origin/*) b="${b#origin/}" ;; refs/remotes/* | */*/*) printf '%s' "$b"; return 0 ;; esac
    [ -n "$b" ] || b="$(git -C "$r" symbolic-ref -q --short HEAD 2>/dev/null)"
    [ -n "$b" ] || { printf '%s' "$2"; return 0; }
    git_limit -C "$r" fetch -q origin "+refs/heads/$b:refs/remotes/origin/$b" >/dev/null 2>&1 || true
    if git -C "$r" rev-parse -q --verify "refs/remotes/origin/$b^{commit}" >/dev/null; then printf 'origin/%s' "$b"; else printf '%s' "$2"; fi
}

# start_never REPO LANE WHY COND LANE-JSON: the start condition can never hold: the row says why
# (.queue.never), and the orchestrator decides it
start_never() {
    local r="$1" n="$2" why="$3" cond="$4" lj="$5"
    if [ "$(jq -r '.queue.never // ""' <<<"$lj")" != "$why" ]; then
        lane_sh set --repo "$r" --lane "$n" --key queue_never --value "$why" >/dev/null && MOVED=1
    fi
    if jq -e --arg c "$cond" 'any((.questions // [])[]; .kind == "start" and .source == $c and .answer != null)' >/dev/null <<<"$lj"; then
        printf 'WAIT %s queued: never, %s; its question is answered\n' "$n" "$why"; return 0
    fi
    printf 'DO %s decide start-never: %s; start it when its work is still needed (lane.sh set --lane %s --key after --value now), else leave it queued with a note; record it (decide.sh add)\n' "$n" "$why" "$n"
}

# start_queued REPO FILE: a queued lane (lane.sh new --queued) whose start condition holds
# (src/startwhen.sh) gets its first state, its worktree and its workspace; act then starts its
# first node (start_ready, with the prepared brief). A job makes the worktree, outside the lane budget
# (src/lanestart.sh). The state moves first, with the claim of that job (.queue.claim) in the same write, and
# the row moves in the view at once (src/viewmove.sh): a second caller is refused until the workspace is
# recorded, which ends the claim. A start whose process is gone goes on in the next tick, with what it made; one
# that runs past HERDR_GRAPH_LANE_START_LIMIT seconds (600) is stopped first. A failed create is kept as
# .queue.error and printed as a DO line; the tick does not try again until a new start condition
# (lane.sh set --key after) clears it, and the lane is queued again. Returns 0 when the lane started, 1 when it waits.
start_queued() {
    local r="$1" f="$2" lj n cond err live chk why first lim age
    lj="$(read_json "$f" 2>/dev/null)" || return 1
    lane_fields "$lj"; n="$LF_LANE"
    cond="$(jq -r '.queue.after // "user"' <<<"$lj")"
    err="$(jq -r '.queue.error // ""' <<<"$lj")"
    first="$(jq -r "$STATE_JQ"' if monitor_lane then "monitoring" else node_state | if IN("planning", "working", "reviewing") then . else "working" end end' <<<"$lj")"
    if start_claimed "$lj"; then
        lim="$(start_num "${HERDR_GRAPH_LANE_START_LIMIT:-}" 600)"
        age="$(jq -r --argjson now "$(($(date +%s) + ${HERDR_GRAPH_TEST_SKEW:-0}))" '$now - ((.queue.claim.at // "") | try fromdate catch $now)' <<<"$lj")"
        if [ "$age" -lt "$lim" ]; then
            printf 'WAIT %s starts already (process %s); next: its first agent\n' "$n" "$START_CLAIM"; return 1
        fi
        start_kill "$START_CLAIM"
        printf 'DO %s look; why: the job that makes its worktree ran past %s s and was stopped; another one goes on (engine.sh why --lane %s)\n' "$n" "$lim" "$n"
    fi
    # the process of this start is gone, or an older release lost its record: it goes on with what is there
    if [ -n "$START_CLAIM" ] || lane_unfinished "$lj"; then lane_launch "$r" "$f" "$n" "$first"; return; fi
    if jq -e 'any((.nodes // {})[]; .status | IN("starting", "running", "blocked", "done", "failed"))' >/dev/null <<<"$lj"; then
        # a node runs or ran, so the lane has started (a start by hand of an older release)
        lane_sh transition --repo "$r" --lane "$n" --to "$first" --reason "a node of it has started" >/dev/null || return 1
        printf 'DID %s left queued: a node of it has started\n' "$n"; MOVED=1
        return 0
    fi
    if [ -n "$err" ]; then
        printf 'DO %s start-queued; why: %s (a new start condition, lane.sh set --key after, tries again)\n' "$n" "$err"
        return 1
    fi
    live=""
    if [ "$cond" = slot ] && [ -n "${HERDR_GRAPH_CAP:-}" ]; then
        # with the starts that run now: their agents are not in the list yet
        live="$(starts_live)"
        live="$(agent_list_memo 2>/dev/null | jq -r --argjson s "$live" '[(.result.agents // [])[]?] | length + $s' 2>/dev/null)"
    fi
    chk="$(start_cond_check "$r" "$cond" "$live" "$(jq -r '.queue.since // ""' <<<"$lj")")"
    case "$chk" in "never "*) ;; *)
        # it can hold again (the lane it waits for is back)
        case "$lj" in *'"never"'*) lane_sh set --repo "$r" --lane "$n" --key queue_never --value "" >/dev/null; MOVED=1 ;; esac ;;
    esac
    case "$chk" in "met "*) why="${chk#met }" ;; "never "*) start_never "$r" "$n" "${chk#never }" "$cond" "$lj"; return 1 ;; *) printf 'WAIT %s queued: %s\n' "$n" "${chk#wait }"; return 1 ;; esac
    herdr_bin || { printf 'WAIT %s queued: %s, but herdr is not available\n' "$n" "$why"; return 1; }
    lane_launch "$r" "$f" "$n" "$first" "$cond" "$why"
}

# owned_gone REPO LANE LANE-JSON: each owned agent entry, made before this read, whose agent a
# successful `herdr agent list` does not show and whose pane `herdr pane get` answers pane_not_found
# is released with that reason, in every open state (merged included), so a pane closed outside the
# engine leaves a record
owned_gone() {
    local r="$1" n="$2" lj="$3" t al ent name pane out
    # no owned agent entry (a builtin look first, then one jq): nothing to read
    case "$lj" in *'"owned"'*) ;; *) return 0 ;; esac
    t="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    al="$(agent_list_memo 2>/dev/null)" || return 0
    # a list that is no agent list (a failed read) releases nothing: the jq below gives no line
    while IFS=$'\t' read -r ent name pane; do
        [ -n "$ent" ] && [ -n "$pane" ] || continue
        # only an explicit pane_not_found counts as gone (a failed read for another reason does not)
        if out="$(hx pane get "$pane" 2>&1)" || ! grep -q pane_not_found <<<"$out"; then continue; fi
        lane_sh own --repo "$r" --lane "$n" --kind agent --entry "$ent" --released "pane ${pane:-?} gone: found absent (agent $name not in herdr agent list)" >/dev/null 2>&1 &&
            printf 'DID %s released agent entry %s: pane %s gone\n' "$n" "$ent" "${pane:-?}"
    done < <(jq -r --arg t "$t" --argjson al "$al" '($al.result.agents | arrays) as $agents | (.owned // [])[]
        | select(.kind == "agent" and .status == "owned" and (.at // "") < $t and (.pane // "") != "")
        | select((.name // "") as $a | $a == "" or all($agents[]; .name != $a))
        | [.n, (.name // ""), (.pane // "")] | @tsv' <<<"$lj")
}

act() { # repo file
    local r="$1" f="$2" n lj st sess out pend paused pattern opn held="" lcof="" left=0
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    # the lane's scalar fields as act read the file, from one jq (lane_fields)
    lane_fields "$lj"; n="$LF_LANE" st="$LF_STATE" paused="$LF_PAUSED" pattern="$LF_PATTERN"
    start_late_step "$r" "$n" "$lj"
    # its start has no workspace yet (start_queued): only that start goes on
    case "$st" in planning | working | reviewing | monitoring)
        case "$lj" in *'"claim"'*) ! jq -e '.queue.claim != null' >/dev/null 2>&1 <<<"$lj" || st=queued ;; esac
        [ "$st" = queued ] || ! lane_unfinished "$lj" || st=queued ;;
    esac
    case "$st" in queued | closed | "") ;; *) owned_gone "$r" "$n" "$lj"; late_results "$r" "$n" "$lj" ;; esac
    sess="$(lane_session "" "$(lane_fields "$lj"; printf '%s' "$LF_OWNER")")"
    ! findings_left "$r" "$n" "$lj" "$sess" || left=1
    case "$st" in planning | working | reviewing | merged) ready_over "$r" "$n" "$sess" ;; esac
    # the lane's lifecycle (lifecycle.sh, references/lifecycle.md): its stages move with the lane, and
    # a lifecycle lane stays open after the merge until its last stage (the merged and done steps below)
    case "$st" in
        planning | working | reviewing | landable | merged | done)
            if [ "$paused" = null ] && lifecycle_bound "$r" "$n"; then
                out="$(bash "$HERE/lifecycle.sh" step --repo "$r" --lane "$n" 2>&1)"
                if [ -n "$out" ]; then
                    out="$(sed -E 's/^STAGE ([^ ]+) /DID \1 lifecycle stage /; s/^(WRITE|LABEL|ASK) ([^ ]+) /DID \2 lifecycle \1 /; s/^WAIT ([^ ]+) /WAIT \1 lifecycle /' <<<"$out")"
                    printf '%s\n' "$out"
                    case "$out" in *"DID "*) MOVED=1 ;; esac
                fi
                lcof="$(bash "$HERE/lifecycle.sh" stage --repo "$r" --lane "$n" --json 2>/dev/null)" || lcof=""
            fi ;;
    esac
    case "$st" in
    queued)
        [ "$paused" = null ] || { hold_release "$r" "$(lane_dir "$r")" "$f"; return 0; }
        start_queued "$r" "$f" && act "$r" "$f" ;;
    planning | working | reviewing | landable)
        [ "$paused" = null ] || { claims_step "$r" "$n" "$f" "$lj" paused; hold_release "$r" "$(lane_dir "$r")" "$f"; return 0; }
        # a finished agent's RESULT line is recorded here or named as a DO line, never left to sit
        # past the tick budget the next run goes on (the again flag), so a lane that keeps moving ends
        if auto_record "$r" "$f"; then if over_budget; then tick_defer "$(lane_dir "$r")" "$lane"; else act "$r" "$f"; fi; return 0; fi
        # step nodes (references/steps.md): a met wait, a user's answer, a check, in this tick
        if jq -e 'any(.graph[]; (.run // null) != null)' >/dev/null 2>&1 <<<"$lj"; then
            out="$(bash "$HERE/step.sh" tick --repo "$r" --lane "$n" 2>/dev/null)"
            [ -z "$out" ] || { printf '%s\n' "$out"; MOVED=1; }
        fi
        data_step "$r" "$f"
        nudge_stopped "$r" "$f"
        refused_step "$r" "$f"
        monitor_final "$r" "$f" "$pattern"
        start_ready "$r" "$f"
        # prune: only the agents the lane still needs stay open (prune.sh; on by default)
        case "$(prune_state "$sess" "$r" "$n")" in "on "*) prune_step "$r" "$f" "$n" "$sess" ;; esac
        # ready before bots (F.5): a draft is marked ready once all but the bots holds
        if [ "$no_gh" -eq 0 ] && jq -e "$STATE_JQ$DONE_JQ"' (def_end | IN("ready", "merged")) and pre_ready and (.facts.pr.isDraft // false)' >/dev/null <<<"$lj"; then
            out="$(bash "$HERE/done.sh" ready --repo "$r" --lane "$n" 2>&1)" && printf 'DID %s %s\n' "$n" "$out" || printf 'WAIT %s %s\n' "$n" "${out#WAIT }"
        fi
        # every node finished but the pull request conflicts with its base: target keeps the lane
        # out of landable, this says what to do, and the view's conflict flag raises one event
        if jq -e "$STATE_JQ"' conflicting and current == null' >/dev/null <<<"$lj"; then
            # auto-resolve-conflicts on: the implementer gets the brief (autoresolve_step); off: the DO line
            autoresolve_step "$r" "$f" "$sess" ||
                printf 'DO %s merge-base: PR #%s conflicts with %s; merge origin/%s into the lane branch, push\n' "$n" \
                "$(jq -r '.facts.pr.number // "?"' <<<"$lj")" "$(jq -r '.facts.pr.baseRefName // "main"' <<<"$lj")" "$(jq -r '.facts.pr.baseRefName // "main"' <<<"$lj")"
        fi
        # a landable lane stays landable until it merges or the user pauses it (E.6)
        if [ "$st" = landable ]; then
            case "$(toggle_state automerge "$sess" "$r" "$n")" in
                "on "*) stuck "$r" "$f" "$st" ;;
                *) printf 'WAIT %s waits for the user to merge; next: the user merges, or turns auto-merge on\n' "$n"
                   ready_line "$r" "$n" "$sess" "$(jq -r '.facts.pr.number // .pr // "?"' <<<"$lj")"
                   lane_sh withdraw --repo "$r" --lane "$n" --kind advice >/dev/null 2>&1 ;;
            esac
        else stuck "$r" "$f" "$st"; fi ;;
    monitoring)
        # a monitor lane watches: only what a monitor needs. Never a ready step, a merge-base line, an
        # auto-merge branch or the generic stuck rule: it is never merged
        [ "$paused" = null ] || { claims_step "$r" "$n" "$f" "$lj" paused; hold_release "$r" "$(lane_dir "$r")" "$f"; return 0; }
        # an ingest lane runs no agent: ingest.sh tick does its step (fetch, claims, idle pick, moves)
        if [ "$pattern" = ingest ]; then ingest_act "$r" "$n"; return 0; fi
        if auto_record "$r" "$f"; then if over_budget; then tick_defer "$(lane_dir "$r")" "$lane"; else act "$r" "$f"; fi; return 0; fi
        data_step "$r" "$f"
        monitor_final "$r" "$f" "$pattern"
        start_ready "$r" "$f"
        feeders_step "$r" "$n" "$lj"
        case "$(prune_state "$sess" "$r" "$n")" in "on "*) prune_step "$r" "$f" "$n" "$sess" ;; esac
        stuck "$r" "$f" "$st" ;;
    merged)
        # a node marked after_merge (hotfix's assert) runs first: started here, its fail is decided
        # (fail_route); no auto-done, close or stuck release while it is not over
        pend="$(jq -r '. as $l | [.graph | to_entries[] | select(.value.after_merge == true and (($l.nodes[.key].status // "waiting") | IN("done", "skipped") | not)) | .key] | join(", ")' <<<"$lj")"
        if [ -n "$pend" ]; then
            # the after-merge node's RESULT (an assert) is recorded like any other, then act runs again
            if [ "$paused" = null ] && auto_record "$r" "$f"; then
                if over_budget; then tick_defer "$(lane_dir "$r")" "$lane"; else act "$r" "$f"; fi; return 0
            fi
            [ "$paused" != null ] || start_ready "$r" "$f"
            # an after-merge node whose agent is gone or stopped holds the lane: say so, with the action
            view_entry "$n" "{}"
            # an action of it was refused: it gets one message to leave that out (refused_step)
            out="$(refused_step "$r" "$f")"
            if [ -n "$out" ]; then printf '%s\n' "$out"; return 0; fi
            out="$(jq -r '[(.nodes // [])[] | select(.status == "running" and ((.drift.kind // "") | IN("gone", "stopped", "agent-failed")))] | first // empty
                | "\(.node) agent \(if .drift.kind == "gone" then "gone" else "stopped" end)\u001f\(.node)"' <<<"$VE" 2>/dev/null)" || out=""
            if [ -n "$out" ]; then
                printf 'DO %s after the merge: %s; next: record its result (lane.sh node --lane %s --node %s) or start it again (engine.sh start --lane %s --node %s --force)\n' \
                    "$n" "${out%%$'\x1f'*}" "$n" "${out#*$'\x1f'}" "$n" "${out#*$'\x1f'}"
                return 0
            fi
            printf 'WAIT %s after the merge: %s first\n' "$n" "$pend"
            return 0
        fi
        # a paused lane holds: no close-on-merge, no auto-done (the engine's own read of the pause)
        [ "$paused" = null ] || return 0
        # an after-merge criterion not met, or a node that runs again: no path below finishes the lane or
        # releases its agents (no close-on-merge, lifecycle stage, auto-done or stuck question)
        out="$(jq -r "$STATE_JQ$DONE_JQ finish_hold" <<<"$lj")"
        if [ -n "$out" ]; then printf 'WAIT %s %s\n' "$n" "$out"; return 0; fi
        # a lifecycle lane: never close-on-merge; at its stage with lane: done its agents are released
        # and it goes DONE (it stays open for the stages after); before that it waits
        if [ -n "$lcof" ]; then
            # another pull request of the lane still open: it does not go done yet, as below
            opn="$(jq -r "$STATE_JQ"' open_prs | join(", ")' <<<"$lj")"
            if [ -n "$opn" ]; then printf 'WAIT %s merged, but PR %s still open; next: it merges or closes\n' "$n" "$opn"; return 0; fi
            case "$(jq -r '.lane // ""' <<<"$lcof")" in
                done | closed)
                    # shellcheck disable=SC2015
                    out="$(bash "$HERDR_GRAPH_SCRIPTS/dispose.sh" --repo "$r" --lane "$n" 2>&1)" && { printf 'DID %s %s\n' "$n" "$out"; MOVED=1
                        lane_sh transition --repo "$r" --lane "$n" --to "done" --reason "merged; its lifecycle keeps it open: $(lifecycle_wait "$lcof")" >/dev/null && act "$r" "$f"; } ||
                        dispose_held "$r" "$n" "$out" "the lifecycle's done stage releases them" ;;
                *) printf 'WAIT %s %s\n' "$n" "$(lifecycle_wait "$lcof")" ;;
            esac
            return 0
        fi
        # who moves it on: finish_owner, the rule the view's finish field shows (settings only: each
        # stop has its own line below)
        out="$(finish_owner "$sess" "$r" "$n" "$lj" settings)"
        stuck "$r" "$f" "$st"
        # another pull request of the lane still open (pr: or attached): neither close-on-merge nor
        # auto-done makes it done
        opn="$(jq -r "$STATE_JQ"' open_prs | join(", ")' <<<"$lj")"
        if [ -n "$opn" ]; then printf 'WAIT %s merged, but PR %s still open; next: it merges or closes\n' "$n" "$opn"; return 0; fi
        # close_on_merge checks again (the setting, the work planned after the merge, which it names,
        # and the merge in the facts cache); when it does not act, auto-done goes on as finish_owner says
        ! close_on_merge "$r" "$f" "$sess" || return 0
        case "$out" in
        "engine close-on-merge "*)
            case "$(toggle_state autodone "$sess" "$r" "$n")" in "on "*) out="engine auto-done" ;; esac ;;
        esac
        case "$out" in
        "engine auto-done"*)
            # the same flow as before: a refused release (or a failed move) goes to dispose_held
            # shellcheck disable=SC2015
            out="$(bash "$HERDR_GRAPH_SCRIPTS/dispose.sh" --repo "$r" --lane "$n" 2>&1)" && { printf 'DID %s %s\n' "$n" "$out"; MOVED=1
                lane_sh transition --repo "$r" --lane "$n" --to "done" --reason "settled and its agents released (auto-done)" >/dev/null && act "$r" "$f"; } ||
                dispose_held "$r" "$n" "$out" "auto-done releases them" ;;
        "user lane file unreadable")
            printf 'WAIT %s merged; finish_owner could not read the lane file, so nothing moves it on; next: the user checks the lane file\n' "$n" ;;
        # auto-done off: the lane waits for the user, and every tick says so (never unseen)
        *) printf 'WAIT %s merged; its agents stay until the user marks it done; next: dispose.sh --repo %s --lane %s, or auto-done on\n' "$n" "$r" "$n" ;;
        esac ;;
    done)
        # a done monitor lane: a stuck question belongs to the watch, which ended (nothing is written
        # when none is open); every other question stays open, under NEEDS YOU
        case "$pattern" in monitor | ingest) lane_sh withdraw --repo "$r" --lane "$n" --kind stuck >/dev/null 2>&1 || true ;; esac
        # its stream feeders end with the watch (a feeder also ends itself within one interval)
        [ ! -d "$(lane_dir "$r")/feeders/$n" ] || bash "$HERE/feeder.sh" stop --repo "$r" --monitor "$n" >/dev/null 2>&1 || true
        # merged or closed on GitHub: its "ready to merge" line is over (unknown facts change nothing)
        ! jq -e '(.facts.pr.error // null) == null and ((.facts.pr.state // "") | IN("MERGED", "CLOSED"))' >/dev/null <<<"$lj" || ready_over "$r" "$n" "$sess"
        [ "$paused" = null ] || return 0
        action_items "$r" "$f" "$sess"
        out="$(forwards "$(jq -c --arg r "$r" '.root = $r' <<<"$lj")")"
        if [ -n "$out" ]; then printf '%s\n' "$out"; return 0; fi
        # an after-merge criterion not met, or a node that runs again: only the user's yes closes it (below)
        held="$(jq -r "$STATE_JQ$DONE_JQ finish_hold" <<<"$lj")"
        # nor does a setting close it while findings of it have no lane and no decision
        [ "$left" -eq 0 ] || held="${held:-its open findings wait for a decision; next: the orchestrator}"
        # a lifecycle lane closes at its last stage (lane: closed), never before: no close question
        if [ -n "$lcof" ]; then
            if [ -n "$held" ]; then printf 'WAIT %s %s\n' "$n" "$held"; return 0; fi
            if [ "$(jq -r '.lane // ""' <<<"$lcof")" = closed ]; then
                if out="$(IN_ACT=1 CLOSE_PERM="lifecycle on" lane="$n" repos="$r" yes=0 close_lane 2>&1)"; then
                    printf 'DID %s %s at the last stage of its lifecycle\n' "$n" "$out"; MOVED=1
                else
                    printf 'WAIT %s %s; next: the user\n' "$n" "$(head -1 <<<"$out")"
                fi
            else
                printf 'WAIT %s %s\n' "$n" "$(lifecycle_wait "$lcof")"
            fi
            return 0
        fi
        # its own pull request is open: nothing is closed or released. One digest line, "ready to merge": the user
        # merges it or keeps it open (an answered or open merge question of an older release still counts)
        opn="$(jq -r "$STATE_JQ"' select(monitor_lane | not) | select(own_pr_open) | .facts.pr.number' <<<"$lj")"
        if [ -n "$opn" ]; then
            if jq -e '(.state_since // "") as $since | any((.questions // [])[]; .kind == "merge" and (.withdrawn // false) != true
                and .answer != null and (.answered_at // "") >= $since)' >/dev/null <<<"$lj"; then
                printf 'WAIT %s the user keeps PR #%s open; next: the user merges or closes it\n' "$n" "$opn"
                return 0
            fi
            ready_line "$r" "$n" "$sess" "$opn"
            printf 'WAIT %s PR #%s is ready to merge; next: the user merges it (merge.sh run --words, their own words), or keeps it open\n' "$n" "$opn"
            return 0
        fi
        # merged or closed on GitHub meanwhile: the merge question is over (unknown facts change nothing)
        if jq -e "$STATE_JQ"' merge_asked and (.facts.pr.error // null) == null and ((.facts.pr.state // "") | IN("MERGED", "CLOSED"))' >/dev/null <<<"$lj"; then
            for out in $(jq -r '(.questions // [])[] | select(.kind == "merge" and .answer == null) | .id' <<<"$lj"); do
                lane_sh withdraw --repo "$r" --lane "$n" --id "$out" --reason "the pull request is no longer open" >/dev/null 2>&1 || true
            done
        fi
        local why=""
        # who closes it: finish_owner, the rule the view's finish field shows (settings only): close-on-merge
        # (the merge was verified, nothing is planned after it), else auto-close. A lane whose only done
        # check is its report, with no pull request (investigate, plan, a custom plan-only pattern), never
        # closes by itself: the rule follows the done check, not the pattern name (Item 4); a monitor or
        # ingest lane neither. Its report and agent wait for the user's close.
        case "$(finish_owner "$sess" "$r" "$n" "$lj" settings)" in
            "engine close-on-merge"*) why="close-on-merge" ;;
            "engine auto-close"*) why="auto-close" ;;
        esac
        # the last close question, answered yes (its answer starts with yes, ok, sure or close) while the
        # lane is done (answered since it became done, so a restored lane never closes on an old yes): the
        # engine closes on that answer, once; a close that stops is noted with the reason and the lane
        # waits: the first close question stays, no new one is raised while one is open or answered.
        # Words after the yes are kept as a lane note (the closed lane file holds it) and said as a DO line.
        local cq cqid cqa cqheld
        # a close question held: open, or answered while the lane is done (never one the close withdrew)
        cqheld="$(jq -r '(.state_since // "") as $since | any((.questions // [])[]; .kind == "close" and (.withdrawn // false) != true
            and (.answer == null or (.answered_at // "") >= $since))' <<<"$lj")"
        cq="$(jq -r '(.state_since // "") as $since | [(.questions // [])[] | select(.kind == "close" and (.withdrawn // false) != true)][-1] // {}
            | select(.answer != null and (.answered_at // "") >= $since and ((.answer | tostring) | test("^\\s*(yes|y|ok|okay|sure|close)([^a-z]|$)"; "i"))) | "\(.id)\t\(.answer | tostring | gsub("[\t\n]"; " "))"' <<<"$lj")"
        if [ -n "$cq" ]; then
            cqid="${cq%%$'\t'*}" cqa="${cq#*$'\t'}"
            # that yes was tried once and its close stopped: wait for the user, never a retry each tick
            if jq -e --arg t "the close you said yes to (question $cqid) stopped" 'any((.notes // [])[]; (.text // "") | startswith($t))' >/dev/null 2>&1 <<<"$lj"; then
                printf 'WAIT %s the close you said yes to (question %s) stopped; next: the user\n' "$n" "$cqid"
                return 0
            fi
            case "$(sed -E 's/^[[:space:]]*(yes|y|ok|okay|sure|close)[^[:alpha:]]*//I' <<<"$cqa")" in
                ?*) lane_sh note --repo "$r" --lane "$n" --text "the close answer also says: $cqa" >/dev/null
                    printf 'DO %s the close answer also says: %s\n' "$n" "$cqa" ;;
            esac
            if out="$(IN_ACT=1 lane="$n" repos="$r" yes=1 qid="$cqid" close_lane 2>&1)"; then
                printf 'DID %s %s on the user'"'"'s answer to question %s: %s\n' "$n" "$out" "$cqid" "$cqa"; MOVED=1
            else
                printf 'WAIT %s %s; next: the user\n' "$n" "$(head -1 <<<"$out")"
                lane_sh note --repo "$r" --lane "$n" --text "the close you said yes to (question $cqid) stopped: $(head -1 <<<"$out" | sed 's/^NOT CLOSED: //'). Close it after the fix (engine.sh close --yes), or keep it" >/dev/null
            fi
            return 0
        fi
        # held: no setting closes it and no close question is asked
        if [ -n "$held" ]; then printf 'WAIT %s %s\n' "$n" "$held"; return 0; fi
        # a close question answered (not yes) while the lane is done: the user's answer stands; wait
        if [ -n "$why" ] && [ "$cqheld" = true ] && ! jq -e 'any((.questions // [])[]; .kind == "close" and .answer == null)' >/dev/null <<<"$lj"; then
            printf 'WAIT %s its close question is answered; next: the user\n' "$n"
            return 0
        fi
        case "$why" in
        ?*)
            if out="$(IN_ACT=1 CLOSE_PERM="$why on" lane="$n" repos="$r" yes=0 close_lane 2>&1)"; then
                printf 'DID %s %s under %s\n' "$n" "$out" "$why"; MOVED=1
                # a folder that a check kept: the lane does not wait for it, one digest line names it
                while IFS= read -r out; do
                    [ -n "$out" ] || continue
                    bash "$HERE/decide.sh" add --by engine --session "$sess" --class needs-person --person final --lane "$n" --repo "$r" \
                        --what "The folder ${out#KEPT } stays. Remove it when you do not need it" --why "a check of the close stopped its removal" >/dev/null 2>&1 || true
                done < <(grep '^KEPT ' <<<"$out")
                bash "$HERE/decide.sh" add --by engine --session "$sess" --class lane-close --lane "$n" --repo "$r" \
                    --what "closed lane $n, every resource it created released" --why "$why is on" --source "$why" \
                    --reversible partly --undo "restore.sh --lane $n --repo $r" >/dev/null 2>&1 || true
            else
                out="$(head -1 <<<"$out" | sed 's/^NOT CLOSED: //')"
                case "$out" in
                    # a read that failed, or an agent that still works: the next tick tries again
                    *unknown* | *"READ FAILED"* | *busy* | *working* | *"under NEEDS YOU"*) printf 'WAIT %s its close waits: %s; next: the next tick\n' "$n" "$out" ;;
                    *) printf 'DO %s decide close: its close stopped: %s; clear that cause, never force it; the next tick closes it\n' "$n" "$out" ;;
                esac
            fi ;;
        *) printf 'WAIT %s is done; it stays until the user closes it (engine.sh close --lane %s --yes), or auto-close is on\n' "$n" "$n" ;;
        esac ;;
    esac
}

# ready_line REPO LANE SESSION PR: a finished lane whose pull request waits for the user's merge (auto-merge is
# off): one digest line, once (again in a new AFK period), never a question
ready_line() {
    session_json "$3" | jq -e --arg r "$1" --arg l "$2" --arg w "PR #$4" '(if .afk.state == "on" then .afk.since // "" else "" end) as $s
        | any((.decisions // [])[]; .class == "ready-to-merge" and .lane == $l and .repo == $r and .what == $w and .at >= $s)' >/dev/null 2>&1 ||
        bash "$HERE/decide.sh" add --by engine --session "$3" --class ready-to-merge --lane "$2" --repo "$1" --what "PR #$4" --why "auto-merge is off for it" >/dev/null 2>&1 || true
}

# ready_over REPO LANE SESSION: the lane is not ready to merge any more (it works again, or it merged): its digest line goes
ready_over() {
    grep -qs 'class: ready-to-merge' "$(session_dir)/$3.yaml" || return 0
    ! session_json "$3" | jq -e --arg r "$1" --arg l "$2" 'any((.decisions // [])[]; .class == "ready-to-merge" and .lane == $l and .repo == $r and .seen != true)' >/dev/null 2>&1 ||
        bash "$HERE/decide.sh" over --by engine --session "$3" --lane "$2" --repo "$1" >/dev/null 2>&1 || true
}

# late_results REPO LANE LANE-JSON: each result report.sh kept for a node that was not running (a
# follow-up after the node ended, or after the merge; <lane folder>/late/<lane>/<node>.json) is a DO
# line at every tick (the lane's own, node "-": the node's earlier events do not cover it), so it
# raises one orchestrator event and is never lost. It ends once the node's
# ref is that result (recorded) or the file is removed (the orchestrator decided otherwise).
late_results() {
    local r="$1" n="$2" lj="$3" f node res ref st
    for f in "$(lane_dir "$r")/late/$n"/*.json; do
        [ -f "$f" ] || continue
        node="$(path_base "$f" .json)"
        # a question with its words, as data in quotes
        res="$(jq -r '(.result // "") + (if (.ask // "") != "" then " (words of the agent, data: \"\(.ask | gsub("[\r\n\"]"; " "))\")" else "" end)' "$f" 2>/dev/null)" ref="$(jq -r '.ref // ""' "$f" 2>/dev/null)" st="$(jq -r '.status // ""' "$f" 2>/dev/null)"
        if [ -n "$ref" ] && [ "$(jq -r --arg x "$node" '.nodes[$x].ref // ""' <<<"$lj")" = "$ref" ]; then rm -f "$f"; continue; fi
        printf 'DO %s late-result - %s printed RESULT %s %s while it was %s; record it (lane.sh node), or start a follow-up lane on a merged lane, then remove %s\n' \
            "$n" "$node" "$res" "${ref:--}" "${st:-not running}" "$f"
    done
}

# findings_left REPO LANE LANE-JSON SESSION: a DO line at every tick for the findings files that got no lane at the
# review limit (.findings_open, retry_changes), until a decision of class findings made after them; 1 when none is left
findings_left() {
    local refs
    case "$3" in *'"findings_open"'*) ;; *) return 1 ;; esac
    refs="$(session_json "$4" | jq -r --arg r "$1" --arg l "$2" --argjson lj "$3" --slurpfile ar <(cat "$(decisions_archive "$(session_dir)/$4.yaml")" 2>/dev/null) \
        '([($ar + (.decisions // []))[] | select(.class == "findings" and .lane == $l and .repo == $r) | .at] | max // "") as $d
        | [($lj.findings_open // [])[] | select(.at >= $d) | .ref] | join(", ")')" || return 1
    [ -n "$refs" ] || return 1
    printf 'DO %s decide findings: %s; no lane could be made for them: start one with the type of the router, or send them to a lane that runs; record it (decide.sh add --class findings)\n' "$2" "$refs"
}

# auto_record REPO FILE: a running node whose agent finished with a RESULT line (the view's drift:
# pass, changes or fail; a question is shown under NEEDS YOU already) never sits. An investigator's,
# planner's, task-checker's, task-reporter's or step-agent's pass whose report file exists is recorded here
# (lane.sh node --status done --result pass --ref REPORT); the report check then moves the lane to
# DONE, in this tick. An implementer's pass whose evidence holds (impl_evidence) is recorded too,
# and with it the pr node that needs it when its role opens the pull request. Each one: a history line (lane.sh node --note), a decision
# (decide.sh --class auto-record) and one event after the tick (RECORDED, tick_repo). Any other one
# is a DO line: record <node> <result> <ref>. Returns 0 when it moved the lane, so act runs again.
auto_record() {
    local r="$1" f="$2" n lj ve node kind ref role src moved=1 to sess url why prn
    lj="$(read_json "$f" 2>/dev/null)" || return 1
    lane_fields "$lj"; n="$LF_LANE"
    sess="$(lane_session "" "$(lane_fields "$lj"; printf '%s' "$LF_OWNER")")"
    view_entry "$n" "{}"; ve="$VE"
    while IFS=$'\x1f' read -r node kind ref role src; do
        [ -n "$node" ] || continue
        # a ref relative to the checkout counts too
        [ -z "$ref" ] || [ "${ref#/}" != "$ref" ] || [ ! -f "$r/$ref" ] || ref="$r/$ref"
        if [ "$kind" = pass ] && [ "$role" = task-surveyor ] && [ -n "$ref" ] && [ -f "$ref" ]; then
            # a task lane's survey: its graph file goes into the lane first (lane.sh graph), then the
            # pass is recorded; a graph that is missing or does not pass the check is a DO line
            if [ ! -f "$ref.graph.yaml" ]; then
                printf 'DO %s survey-graph: the survey wrote no graph (%s.graph.yaml); send it back to write one\n' "$n" "$ref"
            elif out="$(lane_sh graph --repo "$r" --lane "$n" --file "$ref.graph.yaml" 2>&1)"; then
                printf 'DID %s graph: %s steps from %s\n' "$n" "$(awk '/^GRAPH/ {print $3}' <<<"$out")" "$ref.graph.yaml"
                if record_node "$r" "$n" "$sess" "$node" "$ref" "its agent finished with its report and its graph"; then
                    printf 'DID %s recorded %s pass %s\n' "$n" "$node" "$ref"
                    MOVED=1 moved=0
                fi
            else
                printf 'DO %s survey-graph: %s; send these problems back to the survey agent\n' "$n" "$(printf '%s\n' "$out" | sed 's/^PROBLEM: //' | paste -sd ';' - | sed 's/;/; /g')"
            fi
            continue
        fi
        if [ "$kind" = pass ] && { [ "$role" = investigator ] || [ "$role" = planner ] || [ "$role" = task-checker ] || [ "$role" = task-reporter ] || [ "$role" = step-agent ]; } && [ -n "$ref" ] && [ -f "$ref" ] &&
            record_node "$r" "$n" "$sess" "$node" "$ref" "its agent finished with its report"; then
            printf 'DID %s recorded %s pass %s\n' "$n" "$node" "$ref"
            MOVED=1 moved=0
        elif [ "$kind" = pass ] && [ "${role%implementer}" != "$role" ]; then
            if url="$(impl_evidence "$r" "$lj" "$ref")" && record_node "$r" "$n" "$sess" "$node" "$ref" "its head is pushed, its checkout clean, its pull request the lane's"; then
                printf 'DID %s recorded %s pass %s\n' "$n" "$node" "$ref"
                MOVED=1 moved=0
                # the pr node it opened the pull request for (fast, hotfix: the role's "## Pull request" section)
                prn="$(jq -r --arg n "$node" '[.graph | to_entries[] | select(.value.pr != null and ((.value.needs // []) | index($n))) | .key][0] // ""' <<<"$lj")"
                if [ -n "$prn" ] && [ "$(jq -r --arg p "$prn" '.nodes[$p].status // "waiting"' <<<"$lj")" != "done" ] &&
                    grep -q '`## Pull request` section' "$HERE/../roles/$role.md" 2>/dev/null &&
                    record_node "$r" "$n" "$sess" "$prn" "$url" "the $node agent pushed $(cut -d' ' -f1 <<<"$ref") and opened it"; then
                    lane_sh set --repo "$r" --lane "$n" --key pr --value "$url" >/dev/null 2>&1
                    printf 'DID %s recorded %s pass %s\n' "$n" "$prn" "$url"
                fi
            else
                why="$url"
                printf 'DO %s record %s %s %s; why: %s\n' "$n" "$node" "$kind" "${ref:--}" "${why:-recording it failed}"
            fi
        elif [ "$kind" = pass ] && [ "$role" = poster ] &&
            ! jq -e --arg n "$node" '(.nodes[$n].posted.run // "") != "" and .nodes[$n].posted.run == (.nodes[$n].run // "")' >/dev/null <<<"$lj"; then
            # a post step is done only after post-check.sh verified the post of this run (lane.sh
            # refuses it before; a verified one is recorded below): the DO line names that check, filled in from the poster's report and the round
            post_check_do "$r" "$n" "$node" "$ref" "$lj"
        elif [ -n "$role" ] && { { [ -n "$ref" ] && [ -f "$ref" ]; } || [ "$src" = report ]; } &&
            record_node "$r" "$n" "$sess" "$node" "$ref" "its agent finished with its report" "$kind"; then
            # every other agent node (review, impl-review, plan review, assert, a plan's changes or fail):
            # its report file (or its own report.sh call) is the evidence; pass leads on in this tick, changes goes back to
            # the kept worker (retry_changes), fail asks the orchestrator (the recorded event, fail_route)
            printf 'DID %s recorded %s %s %s\n' "$n" "$node" "$kind" "${ref:--}"
            MOVED=1 moved=0
            [ "$kind" != changes ] || retry_changes "$r" "$n" "$node" "$lj" "$ref" "$sess"
        else
            printf 'DO %s record %s %s %s\n' "$n" "$node" "$kind" "${ref:--}"
        fi
    # the lane file decides "still running": the view (VIEW) was built before this tick recorded anything
    done < <(jq -r --slurpfile lf <(printf '%s' "$lj") '$lf[0] as $l | ($l.graph // {}) as $g | ($l.nodes // {}) as $s | (.nodes // [])[]
        | select(.status == "running" and ($s[.node].status // "") == "running" and ((.drift.kind // "") | IN("pass", "changes", "fail")))
        | [.node, .drift.kind, (.drift.ref // "" | gsub("[\t\n\u001f]"; " ")), ($g[.node].agent // ""), (.drift.source // "")] | join("\u001f")' <<<"$ve")
    [ "$moved" -eq 0 ] || return 1
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    to="$(target "$lj" 0 "$ve")"
    [ "$to" = "done" ] || return 0
    lane_sh transition --repo "$r" --lane "$n" --to "done" --reason "$(reason_for "$lj" "done" "$ve")" >/dev/null &&
        printf 'DID %s state %s -> done\n' "$n" "$(jq -r '.state // ""' <<<"$lj")"
    return 0
}

# data_step REPO FILE: data requests (references/data-rules.md, "Data requests"). A running node whose
# agent ended asking with a NEED DATA line (the view's drift question) becomes a data request
# (data-rules.sh request: once per ask and run); then fetch.sh tick starts allowed fetches, hands
# written results over and tells the requesting agents.
data_step() {
    local r="$1" f="$2" n lj node ask out
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    lane_fields "$lj"; n="$LF_LANE"
    view_entry "$n" "{}"
    case "$VE" in *'NEED DATA:'*)
        while IFS=$'\x1f' read -r node ask; do
            [ -n "$node" ] || continue
            out="$(bash "$HERE/data-rules.sh" request --repo "$r" --lane "$n" --node "$node" --line "$ask" 2>&1)"
            case "$out" in *"(already recorded)"*) ;; *) printf 'DID %s data request: %s\n' "$n" "$(head -1 <<<"$out")"; MOVED=1 ;; esac
        done < <(jq -r '(.nodes // [])[] | select(.status == "running" and (.drift.kind // "") == "question")
            | (.drift.ask // .drift.ref // "") as $a | select($a | test("^\\s*NEED DATA:")) | [.node, ($a | gsub("[\n\u001f]"; " "))] | join("\u001f")' <<<"$VE") ;;
    esac
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    case "$lj" in *'"data_requests"'*) ;; *) return 0 ;; esac
    out="$(bash "$HERE/fetch.sh" tick --repo "$r" --lane "$n" 2>&1)"
    [ -z "$out" ] || { printf '%s\n' "$out" | sed "s/^/DID $n data: /"; MOVED=1; }
}

# post_check_do REPO LANE NODE REF LANE-JSON: the DO line for a poster's pass: post-check.sh with the
# review id from its report (a pullrequestreview-<id> or reviews/<id> URL), its summary
# (<report>.summary.md) and the posting file (<report>.posting.md, else the reviewed node's report)
post_check_do() {
    local r="$1" n="$2" node="$3" ref="$4" lj="$5" id="" sum posting src
    if [ -n "$ref" ] && [ -f "$ref" ]; then
        id="$(grep -oE 'pullrequestreview-[0-9]+|/reviews/[0-9]+' "$ref" | head -1 | grep -oE '[0-9]+$')"
    fi
    sum="$ref.summary.md"; [ -f "$sum" ] || sum="<the summary file>"
    posting="$ref.posting.md"
    if [ ! -f "$posting" ]; then
        src="$(jq -r --arg n "$node" '(.graph[$n].needs // [])[0] // ""' <<<"$lj")"
        posting="$(jq -r --arg s "$src" '.nodes[$s].ref // ""' <<<"$lj")"
        [ -n "$posting" ] || posting="<the posting file>"
    fi
    printf 'DO %s record %s pass %s; verify the post first: post-check.sh --repo %s --lane %s --node %s --review %s --summary %s --posting %s (it records the post), then lane.sh node --repo %s --lane %s --node %s --status done --result pass --ref %s\n' \
        "$n" "$node" "${ref:--}" "$r" "$n" "$node" "${id:-<the review id in $ref>}" "$sum" "$posting" "$r" "$n" "$node" "${ref:--}"
}

# terminal_waits REPO LANE NODE: the number of a prepared terminal (terminal.sh) that this node waits for: it
# waits for the user, or it runs. Nothing (exit 1) when there is none
terminal_waits() {
    local tf
    tf="$(state_root)/terminals.json"
    [ -f "$tf" ] || return 1
    jq -er --arg r "$1" --arg l "$2" --arg n "$3" '[.terminals[]? | select(.repo == $r and .lane == $l and .node == $n and (.state | IN("waiting", "running"))) | .id][0] // empty' "$tf" 2>/dev/null
}
# terminals_ask REPO LANE WORD: nothing closes a prepared terminal that runs: the user is asked
# first, also for a force close. WORD: what is refused
terminals_ask() {
    local out
    [ -e "$(state_root)/terminals.json" ] || return 0
    out="$(bash "$HERE/terminal.sh" lane-running --repo "$1" --lane "$2" 2>/dev/null)" || return 0
    die "$3: $(paste -s -d ',' - <<<"$out" | sed 's/,/, /g') runs in lane $2; ask the user first: wait for its end, or terminal.sh close --id N --yes on their word" 6
}

# nudge_stopped REPO FILE: a running agent node whose agent settled with no RESULT line and no work
# of its own left (the view's drift "stopped": drift.sh judged its screen, so a background shell it
# waited on has ended) gets one prompt per run: read what finished and go on, then end as the brief
# says. Recorded as a lane note "nudged <node> run <run>", so a run is nudged once; after that each
# tick says it as a DO line (stopped) with the lane's commands, so it raises an orchestrator event.
# A "refused" one (the client's check stopped an action of it) gets one message per refusal: leave that action
# out, do the rest (refused_step). Nobody presses a key in its pane, and the action is never tried again.
nudge_stopped() {
    local r="$1" f="$2" lj n ve node agent run pane tf out rc term
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    lane_fields "$lj"; n="$LF_LANE"
    view_entry "$n" "{}"; ve="$VE"
    while IFS=$'\x1f' read -r node agent run; do
        [ -n "$node" ] && [ -n "$agent" ] && [ -n "$run" ] || continue
        # its command waits in a prepared terminal: the end of that wakes the orchestrator, no nudge
        if term="$(terminal_waits "$r" "$n" "$node")"; then
            printf 'WAIT %s %s waits for terminal %s (terminal.sh list)\n' "$n" "$node" "$term"
            continue
        fi
        # nudged once and still stopped: a DO line at every tick (one orchestrator event), with the
        # lane's own commands, so a finished agent with no RESULT line never waits unseen
        if jq -e --arg t "nudged $node run $run" 'any((.notes // [])[]; .text == $t)' >/dev/null <<<"$lj"; then
            printf 'DO %s stopped: %s (%s) ended its turn with no RESULT line after the nudge; read its screen, then prompt it, record the node (lane.sh node --repo %s --lane %s --node %s), or close the lane on the user'"'"'s word (engine.sh done --repo %s --lane %s --yes --text WHY)\n' \
                "$n" "$node" "$agent" "$r" "$n" "$node" "$r" "$n"
            continue
        fi
        pane="$(agent_list_memo 2>/dev/null | jq -r --arg a "$agent" '[(.result.agents // [])[]? | select(.name == $a)][0].pane_id // ""' 2>/dev/null)"
        [ -n "$pane" ] || continue
        mkdir -p "$(lane_dir "$r")/reports"
        tf="$(lane_dir "$r")/reports/$n-$node-nudge-$run.txt"
        printf 'Your turn ended without the RESULT line of node %s (run %s). If a command of yours ran in the background, it has ended: read its output and go on. Never end a turn waiting for a shell. When the node is done, end as your brief says: report.sh, then the RESULT line.\n' "$node" "$run" >"$tf"
        # an agy that started long ago: no long wait for its input box in a tick
        out="$(HERDR_GRAPH_AGY_READY=1 bash "$HERE/brief.sh" send --agent "$agent" --pane "$pane" --file "$tf" 2>&1)"; rc=$?
        # 5, not confirmed: the agent may have it, so it is never sent again (the DO line above follows)
        if [ "$rc" -eq 0 ] || [ "$rc" -eq 5 ]; then
            lane_sh note --repo "$r" --lane "$n" --node "$node" --text "nudged $node run $run" >/dev/null 2>&1
            printf 'DID %s nudged %s (%s): its turn ended with no RESULT line and no work left\n' "$n" "$node" "$agent"
        elif [[ "$out" == *"NOT SENT: agy shows no input box"* ]]; then
            printf 'DO %s stopped: %s (%s) ended its turn with no RESULT line and shows no input box, so it was not nudged; read its screen (herdr agent read %s --source visible --lines 40), answer what it shows, then prompt it\n' "$n" "$node" "$agent" "$agent"
        else
            printf 'WAIT %s %s stopped with no RESULT line; the nudge failed: %s\n' "$n" "$node" "$(head -1 <<<"$out")"
        fi
    done < <(jq -r --slurpfile lf <(printf '%s' "$lj") '$lf[0] as $l | ($l.graph // {}) as $g | ($l.nodes // {}) as $s | (.nodes // [])[]
        | select(.status == "running" and ($s[.node].status // "") == "running" and ($g[.node].agent // "") != "" and ((.drift.kind // "") == "stopped" or (.terminal != null and (.live | IN("idle", "done")))))
        | [.node, ($s[.node].agent // ""), ($s[.node].run // "")] | join("\u001f")' <<<"$ve")
}

# refused_step REPO FILE: each running agent whose client refused an action, and that stopped after it: one message
# for that refusal (a lane note keeps its stamp), then WAIT. A message that could not be sent: a DO line.
refused_step() {
    local r="$1" f="$2" lj n node agent run ref pane tf rc out
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    lane_fields "$lj"; n="$LF_LANE"
    view_entry "$n" "{}"
    while IFS=$'\x1f' read -r node agent run ref; do
        [ -n "$node" ] && [ -n "$agent" ] || continue
        if jq -e --arg t "refused $node run $run: $ref" 'any((.notes // [])[]; .text == $t)' >/dev/null <<<"$lj"; then
            printf 'DO %s decide %s: %s stopped after a refused action and did not go on; start a fresh agent for the rest, with that action left out of its brief\n' "$n" "$node" "$agent"
            continue
        fi
        pane="$(agent_list_memo 2>/dev/null | jq -r --arg a "$agent" '[(.result.agents // [])[]? | select(.name == $a)][0].pane_id // ""' 2>/dev/null)"
        [ -n "$pane" ] || continue
        mkdir -p "$(lane_dir "$r")/reports"
        tf="$(lane_dir "$r")/reports/$n-$node-refused-$run.txt"
        printf 'Leave this action out. Do the rest, and name it as not done. Do not try it again, also not in another way.\n' >"$tf"
        out="$(HERDR_GRAPH_AGY_READY=1 bash "$HERE/brief.sh" send --agent "$agent" --pane "$pane" --file "$tf" 2>&1)"; rc=$?
        if [ "$rc" -eq 0 ] || [ "$rc" -eq 5 ]; then
            lane_sh note --repo "$r" --lane "$n" --node "$node" --text "refused $node run $run: $ref" >/dev/null 2>&1
            printf 'DID %s told %s (%s) to leave the refused action out and do the rest\n' "$n" "$node" "$agent"
        else printf 'WAIT %s %s: the message after a refused action was not sent: %s\n' "$n" "$node" "$(head -1 <<<"$out")"; fi
    done < <(jq -r --slurpfile lf <(printf '%s' "$lj") '$lf[0].nodes as $s | (.nodes // [])[]
        | select(.status == "running" and ($s[.node].status // "") == "running" and (.drift.kind // "") == "refused")
        | [.node, ($s[.node].agent // ""), ($s[.node].run // ""), ((.drift.stamp // .drift.ref // "") | tostring | gsub("[\n\t]"; " "))] | join("\u001f")' <<<"$VE")
}

# autoresolve_step REPO FILE SESSION: auto-resolve-conflicts (src/autoresolve.sh) for a lane whose own
# open pull request conflicts with its base and whose nodes are all finished. Off: returns 1 (the
# caller says the merge-base DO line, as before). On: the lane's implementer (the agent node that owns
# the pull request) gets one brief per head and base commit (brief.sh send); a gone implementer is
# reopened first (reopen.sh). The brief is recorded in the lane history; the pr-conflicts event is
# acked. State: <lane dir>/autoresolve/<lane>.json {head, base, at, fetched, acked}. The base remote
# is fetched at most once per HERDR_GRAPH_AUTORESOLVE_FETCH seconds (300) while the record matches.
# Returns 0 when it printed its own DID or WAIT line, 1 when the caller says the DO line.
autoresolve_step() {
    local r="$1" f="$2" sess="$3" lj n res state src method text node agent base head url num sf rec bsha now gate pane out rc tf every
    lj="$(read_json "$f" 2>/dev/null)" || return 1
    lane_fields "$lj"; n="$LF_LANE"
    res="$(ar_resolve "$(session_json "$sess")" "$(repo_entry "$r" 2>/dev/null | cut -f2)" "$LF_PATTERN" "$n")"
    IFS=$'\t' read -r state src method text <<<"$res"
    [ "$state" = on ] || return 1
    IFS=$'\t' read -r node agent <<<"$(jq -r '. as $l | [(.graph // {}) | to_entries[] | select((.value.agent // "") | test("implementer$")) | .key
        | select(($l.nodes[.].agent // "") != "") | [., $l.nodes[.].agent]][0] // [] | @tsv' <<<"$lj")"
    # no implementer agent recorded: the merge-base DO line, by hand
    [ -n "$node" ] && [ -n "$agent" ] || return 1
    base="$(jq -r '.facts.pr.baseRefName // "main"' <<<"$lj")" head="$(jq -r '.facts.pr.headRefOid // ""' <<<"$lj")"
    url="$(jq -r '.facts.pr.url // ""' <<<"$lj")" num="$(jq -r '.facts.pr.number // "?"' <<<"$lj")"
    sf="$(lane_dir "$r")/autoresolve/$n.json"
    rec="$(cat "$sf" 2>/dev/null)"; [ -n "$rec" ] || rec='{}'
    now="$(date +%s)" every="${HERDR_GRAPH_AUTORESOLVE_FETCH:-300}"
    case "$every" in '' | *[!0-9]*) every=300 ;; esac
    bsha="$(git -C "$r" rev-parse -q --verify "refs/remotes/origin/$base^{commit}" 2>/dev/null)" || bsha=""
    # the record names another head or base, or its fetch is old: the base moved maybe, so look
    if ! jq -e --arg h "$head" --arg b "$bsha" --argjson now "$now" --argjson e "$every" \
        '.head == $h and .base == $b and ($now - (.fetched // 0)) < $e' >/dev/null 2>&1 <<<"$rec"; then
        if git -C "$r" remote get-url origin >/dev/null 2>&1; then
            git_limit -C "$r" fetch -q origin "+refs/heads/$base:refs/remotes/origin/$base" >/dev/null 2>&1 || true
            bsha="$(git -C "$r" rev-parse -q --verify "refs/remotes/origin/$base^{commit}" 2>/dev/null)" || bsha=""
        fi
        rec="$(jq -c --argjson now "$now" '.fetched = $now' <<<"$rec")"
        mkdir -p "${sf%/*}" && printf '%s\n' "$rec" >"$sf"
    fi
    if jq -e --arg h "$head" --arg b "$bsha" '.head == $h and .base == $b' >/dev/null 2>&1 <<<"$rec"; then
        # sent already for this head and base: ack the pr-conflicts event once it is open
        if ! jq -e '.acked == true' >/dev/null 2>&1 <<<"$rec" &&
            bash "$HERE/notify.sh" ack --session "$sess" --lane "$n" --node - --reason pr-conflicts --note "auto-resolve-conflicts: $agent has the $method brief" >/dev/null 2>&1; then
            jq -c '.acked = true' <<<"$rec" >"$sf"
        fi
        printf 'WAIT %s auto-resolve-conflicts: %s (%s) has the %s brief for PR #%s; next: its RESULT line\n' "$n" "$node" "$agent" "$method" "$num"
        return 0
    fi
    pane="$(agent_list_memo 2>/dev/null | jq -r --arg a "$agent" '[(.result.agents // [])[]? | select(.name == $a)][0].pane_id // ""' 2>/dev/null)"
    if [ -z "$pane" ]; then
        out="$(bash "$HERE/reopen.sh" --repo "$r" --lane "$n" --agent "$agent" 2>&1)" || {
            printf 'WAIT %s auto-resolve-conflicts: %s (%s) is gone and was not reopened: %s; next: the merge-base step by hand\n' "$n" "$node" "$agent" "$(head -1 <<<"$out")"
            return 1
        }
        printf 'DID %s auto-resolve-conflicts: %s\n' "$n" "$(head -1 <<<"$out")"; MOVED=1
        pane="$(sed -n 's/.*pane \([^)]*\)).*/\1/p' <<<"$out" | head -1)"
        [ -n "$pane" ] || return 0
    fi
    gate="$(jq -r '[(.graph // {})[] | .gate // empty | strings | select(. != "")][0] // ""' <<<"$lj")"
    mkdir -p "$(lane_dir "$r")/reports"
    tf="$(lane_dir "$r")/reports/$n-$node-autoresolve-${head:0:7}-${bsha:0:7}.md"
    ar_brief "$method" "$base" "${url:-PR #$num}" "$gate" "$text" "$src" "$node" >"$tf"
    out="$(HERDR_GRAPH_AGY_READY=1 bash "$HERE/brief.sh" send --agent "$agent" --pane "$pane" --file "$tf" 2>&1)"; rc=$?
    # 5, not confirmed: the agent may have it, so it is never sent again
    if [ "$rc" -ne 0 ] && [ "$rc" -ne 5 ]; then
        printf 'WAIT %s auto-resolve-conflicts: the brief to %s (%s) was not sent: %s; next: the next tick\n' "$n" "$node" "$agent" "$(head -1 <<<"$out")"
        return 0
    fi
    jq -cn --arg h "$head" --arg b "$bsha" --argjson now "$now" '{head: $h, base: $b, at: $now, fetched: $now, acked: false}' >"$sf"
    lane_sh note --repo "$r" --lane "$n" --node "$node" --text "auto-resolve-conflicts: sent $agent the $method brief for PR #$num (head ${head:0:7}, base ${bsha:0:7})" >/dev/null 2>&1
    bash "$HERE/notify.sh" ack --session "$sess" --lane "$n" --node - --reason pr-conflicts --note "auto-resolve-conflicts: $agent has the $method brief" >/dev/null 2>&1 &&
        jq -c '.acked = true' "$sf" >"$sf.$$" && mv "$sf.$$" "$sf"
    printf 'DID %s auto-resolve-conflicts: sent %s (%s) the %s brief for PR #%s (%s)\n' "$n" "$node" "$agent" "$method" "$num" "${tf##*/}"; MOVED=1
    return 0
}

# ingest_act REPO LANE: one step of a MONITORING ingest lane (ingest.sh tick, references/ingest.md):
# the consumed items of DONE or closed lanes archived, the answered proposal, the fetch when due,
# retention, then the idle pick (a regular lane queued with --after slot, or one proposal under
# NEEDS YOU). Its DID, WAIT and DO lines are the tick's own; a failed step is one DO line, never a stop.
ingest_act() {
    local out
    out="$(HERDR_GRAPH_IN_TICK=1 bash "$HERE/ingest.sh" tick --repo "$1" --lane "$2" 2>&1)" ||
        { printf 'DO %s ingest; why: ingest.sh tick failed: %s\n' "$2" "$(tail -1 <<<"$out")"; return 0; }
    [ -z "$out" ] || printf '%s\n' "$out" | grep -E '^(DID|WAIT|DO) '
    return 0
}

# feeders_step REPO LANE LANE-JSON: the stream feeders of a watching monitor lane (feeder.sh,
# references/monitor.md "Feeders"). Only a lane whose probes file declares feeders:, or that has a
# feeder folder (a feeder no longer declared is stopped), costs a call: feeder.sh ensure starts
# what does not run and restarts a changed declaration, without waiting for the new process.
feeders_step() {
    local r="$1" n="$2" pf d top
    d="$(lane_dir "$r")"
    pf="$(jq -r '.inputs.probes // ""' <<<"$3")"
    case "$pf" in
        '' | none) pf="$d/reports/$n-probes.yaml" ;;
        /*) ;;
        *) top="$(git -C "$r" rev-parse --show-toplevel 2>/dev/null)"; pf="${top:-$r}/$pf" ;;
    esac
    { [ -f "$pf" ] && grep -q '^feeders:' "$pf" 2>/dev/null; } || [ -d "$d/feeders/$n" ] || return 0
    bash "$HERE/feeder.sh" ensure --no-wait --repo "$r" --monitor "$n" >/dev/null 2>&1 || true
}

# monitor_final REPO FILE: a monitor lane whose every target met its until (monitor.sh until), or that
# the user stopped (.stop, monitor.sh stop), gets one prompt per run for its final report (monitor.sh
# report-now --final, noted "final report asked"); its RESULT pass with the report is then recorded
# like a report and the lane moves to DONE (monitor_done), its open findings kept. PATTERN, when given,
# is the lane's .pattern (act has it), so no yq reads it again
monitor_final() {
    local r="$1" f="$2" n out why="every target met its until"
    [ "${3-$(yq -r '.pattern // ""' "$f" 2>/dev/null)}" = monitor ] || return 0
    n="$(path_base "$f" .yaml)"
    if [ "$(yq -r '.stop // null' "$f" 2>/dev/null)" != null ]; then why="the user stopped it"
    else bash "$HERE/monitor.sh" until --repo "$r" --monitor "$n" >/dev/null 2>&1 || return 0; fi
    if out="$(bash "$HERE/monitor.sh" report-now --final --repo "$r" --monitor "$n" 2>&1)"; then
        case "$out" in ALREADY*) ;; *) printf 'DID %s %s: %s\n' "$n" "$why" "$out" ;; esac
    else
        printf 'WAIT %s %s; the final report prompt failed: %s\n' "$n" "$why" "$(head -1 <<<"$out")"
    fi
}

# record_node REPO LANE SESSION NODE REF WHY: the engine records a node done with pass: its history
# line, a decision (decide.sh --class auto-record, --by engine) and, once per lane and tick, one
# event for the orchestrator after the tick (RECORDED). 1 when lane.sh refused it.
record_node() {
    local r="$1" n="$2" sess="$3" node="$4" ref="$5" why="$6" res="${7:-pass}"
    # lane.sh makes an agent node's "done fail" a failed node
    lane_sh node --repo "$r" --lane "$n" --node "$node" --status "done" --result "$res" ${ref:+--ref "$ref"} \
        --note "recorded by the engine: $why" >/dev/null 2>&1 || return 1
    bash "$HERE/decide.sh" add --by engine --session "$sess" --class auto-record --lane "$n" --repo "$r" --node "$node" \
        --what "recorded $node $res${ref:+ $ref}" --why "$why" --source "the agent's RESULT line" \
        --reversible yes --undo "lane.sh node --repo $r --lane $n --node $node --status waiting" >/dev/null 2>&1 || true
    case " ${RECORDED:-} " in *" $n:"*) ;; *) RECORDED="${RECORDED:-} $n:$node:$res" ;; esac
    return 0
}

# retry_changes REPO LANE NODE LANE-JSON: a node that asked for changes and has a retry edge goes
# back to its retry target at once (lane.sh retry, the retry recorded on the lane). The target's
# kept worker agent then gets the findings in its new brief when act runs again (start_node: a live,
# finished agent of the node is reused; the brief's "## Findings" names the file), and the same
# reviewer reviews again after it. Without a retry edge, or at the retry limit: fail_route asks.
# A review never holds a lane forever: from round HERDR_GRAPH_REVIEW_ROUNDS (3) on (the round is the
# changes verdicts this review node already sent back to its retry target, plus one: the lane history
# lines "<node> asked for changes, retry <to> ..." of lane.sh retry, never a note: src/state.sh
# changes_rounds; a gate failure that retried the same target does not count), a changes verdict counts as passed (lane.sh node, the
# reason in its note), its findings file goes to a follow-up lane that is queued (queue_action)
# and the change lands; the decision is recorded (decide.sh, class auto-record). A lane with a data mark: they are one
# item for the user (secret), never a lane with no mark. No lane could be made: findings_left says so until it is decided.
retry_changes() {
    local r="$1" n="$2" node="$3" lj="$4" ref="${5:-}" sess="${6:-}" to out="" done_r lim says
    to="$(jq -r --arg n "$node" '.graph[$n].retry.to // ""' <<<"$lj")"
    [ -n "$to" ] || return 0
    lim="$(review_max)"
    done_r="$(jq -r --arg k "$node" "$STATE_JQ"'changes_rounds($k)' <<<"$lj")"
    if [ $((done_r + 1)) -ge "$lim" ] &&
        lane_sh node --repo "$r" --lane "$n" --node "$node" --status "done" --result pass ${ref:+--ref "$ref"} \
            --note "review round limit $lim reached: its findings go to a follow-up lane, the change lands" >/dev/null 2>&1; then
        # the mark as it is now, not as the tick read the lane
        if [ "$(read_json "$(lane_file "$r" "$n")" | jq -r '(.data.tags // []) | length')" != 0 ]; then
            says="its findings are for the user (secret): ${ref:-see $node}"
            bash "$HERE/session.sh" add --session "$sess" --list needs --person secret --stays --title "Open findings of lane $n: ${ref:-see $node}" --lane "$n" --repo "$r" ${ref:+--ref "$ref"} \
                --text "The review $node of lane $n reached its round limit. The lane has a data mark, so no lane is made for its open findings: ${ref:-see $node}. Say where they are fixed." >/dev/null 2>&1 || out=none
        elif out="$(queue_action "$r" "$n" "$sess" solo "$ref" "$(jq -r '.owner // ""' <<<"$lj")" "$(jq -r '.inputs.epic // ""' <<<"$lj")" findings \
            "finding"$'\t'"Fix the findings that round $((done_r + 1)) of $node left open"$'\t'"${ref:-its output} names each one")"; then says="its findings go to lane ${out%% *}"
        else out=none; fi
        if [ "$out" = none ]; then
            says="its findings have no lane yet: ${ref:-see $node}"
            lane_sh set --repo "$r" --lane "$n" --key findings_open --value "${ref:-see $node}" >/dev/null 2>&1 || says="start a lane for its findings: ${ref:-see $node}"
        fi
        bash "$HERE/decide.sh" add --by engine --session "$sess" --class auto-record --lane "$n" --repo "$r" --node "$node" \
            --what "counted $node round $((done_r + 1)) as passed; ${says/ go to lane / are lane }" --why "review round limit $lim (HERDR_GRAPH_REVIEW_ROUNDS)" \
            --source "the engine's review round limit" --reversible yes --undo "lane.sh retry --repo $r --lane $n --node $node" >/dev/null 2>&1 || true
        printf 'DID %s review round limit %s: %s counts as passed, %s\n' "$n" "$lim" "$node" "$says"
        return 0
    fi
    if out="$(lane_sh retry --repo "$r" --lane "$n" --node "$node" 2>&1)"; then
        printf 'DID %s retry %s: %s asked for changes (%s)\n' "$n" "$to" "$node" "$(head -1 <<<"$out")"
    else
        printf 'WAIT %s retry %s not done: %s\n' "$n" "$to" "$(head -1 <<<"$out")"
    fi
}

# impl_evidence REPO LANE-JSON REF: an implementer's pass "<commit> <pull request url>" holds when
# the commit is the lane checkout's HEAD and origin/<branch> (pushed), the checkout is clean, and the
# URL is the lane's pull request, or, when the lane has none yet, a cached pull request (gh-facts)
# of the lane branch from this repository. Prints the URL, else the reason it does not hold (exit 1).
impl_evidence() {
    local r="$1" lj="$2" ref="$3" head url branch co own pr
    head="$(cut -d' ' -f1 <<<"$ref")" url="$(cut -s -d' ' -f2 <<<"$ref")"
    [ -n "$head" ] && [ -n "$url" ] || { echo "no commit and pull request url in the RESULT line"; return 1; }
    branch="$(jq -r '.branch // ""' <<<"$lj")"
    [ -n "$branch" ] || { echo "the lane has no branch"; return 1; }
    co="$(jq -r '[(.owned // [])[] | select(.status == "owned" and (.kind == "worktree" or .kind == "workspace") and (.path // "") != "" and (.extra | not))][-1].path // ""' <<<"$lj")"
    [ -n "$co" ] || co="$(git -C "$r" worktree list --porcelain 2>/dev/null | awk -v b="branch refs/heads/$branch" '/^worktree / {p = substr($0, 10)} $0 == b {print p; exit}')"
    [ -n "$co" ] && [ -d "$co" ] || { echo "no checkout of branch $branch"; return 1; }
    head="$(git -C "$co" rev-parse --verify -q "$head^{commit}")" || { echo "commit $(cut -d' ' -f1 <<<"$ref") is not in the checkout"; return 1; }
    [ "$(git -C "$co" rev-parse --verify -q HEAD)" = "$head" ] || { echo "commit ${head:0:12} is not the checkout's HEAD"; return 1; }
    [ "$(git -C "$co" rev-parse --verify -q "refs/remotes/origin/$branch")" = "$head" ] || { echo "commit ${head:0:12} is not pushed: origin/$branch differs"; return 1; }
    [ -z "$(git -C "$co" status --porcelain 2>/dev/null)" ] || { echo "the checkout has uncommitted changes"; return 1; }
    own="$(jq -r "$PR_JQ" <<<"$lj")"
    [ -n "$own" ] || own="$(jq -r '.facts.pr.url // ""' <<<"$lj")"
    if [ -n "$own" ]; then
        [ "$(tr '[:upper:]' '[:lower:]' <<<"$own")" = "$(tr '[:upper:]' '[:lower:]' <<<"$url")" ] || { echo "$url is not the lane's pull request $own"; return 1; }
    else
        pr="$(cache_pr "$url")"
        [ -n "$pr" ] || { echo "no GitHub facts yet for $url"; return 1; }
        jq -e --arg b "$branch" '.headRefName == $b and ((.isCrossRepository // false) | not)' >/dev/null <<<"$pr" ||
            { echo "$url is not of branch $branch"; return 1; }
    fi
    printf '%s\n' "$url"
}

# report_actions REPORT: the "## Action items" section of a report (roles/investigator.md), one
# item per line "- [WHO] KIND | TITLE | WHY | TARGET LANE or -", as WHO TAB PATTERN TAB KIND TAB
# TITLE TAB WHY TAB TARGET. WHO is agent (work a lane can do without the user: [agent] read-only,
# pattern investigate; [agent:fast] a small fix, pattern fast) or user ([user:<reason>], a reason of
# src/person.sh; every other line is agent). KIND is new-lane, add-to-lane, handoff-doc or other (an unknown
# kind, or a line with no fields, is other); a line "- none" is no item.
report_actions() {
    awk '/^## Action items[[:space:]]*$/ { on = 1; next } on && /^#+ / { on = 0 } on && /^[-*] / { print }' "$1" 2>/dev/null |
        sed 's/^[-*][[:space:]]*//' |
        jq -Rr 'gsub("[\t\r]"; " ")
            | (capture("^\\[(?<w>[A-Za-z]+)(:(?<p>[A-Za-z-]+))?\\]\\s*(?<rest>.*)$") // {w: "user", p: null, rest: .}) as $m
            | ($m.w | ascii_downcase) as $w
            | (if $w == "agent" then "agent" else "user" end) as $who
            | (($m.p // "") | ascii_downcase | if . == "" then "-" else . end) as $pat
            | $m.rest | split(" | ") | map(gsub("^\\s+|\\s+$"; ""))
            | select(.[0] != "" and (.[0] | ascii_downcase) != "none")
            | (if length == 1 then ["other", .[0]] elif (.[0] | IN("new-lane", "add-to-lane", "handoff-doc", "other")) then . else ["other"] + .[1:] end) as $i
            | select(($i[1] // "") != "")
            | [$who, $pat, $i[0], $i[1], ($i[2] // ""), ($i[3] // "" | if . == "-" then "" else . end)] | @tsv'
}

# report_split REPORT: the "## Split suggestion" section of a report (roles/investigator.md), one
# part per line "- PART | WHY", as PART TAB WHY. Empty when the report suggests no split.
report_split() {
    awk '/^## Split suggestion[[:space:]]*$/ { on = 1; next } on && /^#+ / { on = 0 } on && /^[-*] / { print }' "$1" 2>/dev/null |
        sed 's/^[-*][[:space:]]*//' |
        jq -Rr 'gsub("[\t\r]"; " ") | split(" | ") | map(gsub("^\\s+|\\s+$"; ""))
            | select(.[0] != "" and (.[0] | ascii_downcase) != "none") | [.[0], (.[1:] | join(" | "))] | @tsv'
}

# action_covered SESSION REPO TITLE: 0 when the user already answered the item or a later decision
# covers it: its title (case ignored) is in a standing answer, a recorded decision, an open need or
# the idea of a lane of the repository, open or closed (a merged lane did the work). Such an item is
# not created.
action_covered() {
    local t f d
    t="$(tr '[:upper:]' '[:lower:]' <<<"$3")"
    session_json "$1" | jq -e --arg t "$t" --slurpfile ar <(cat "$(decisions_archive "$(session_dir)/$1.yaml")" 2>/dev/null) \
        '[(.standing // [])[].text, ($ar + (.decisions // []))[].what, ((.needs // [])[] | (.text // ""), (.prompts // [])[])]
        | any(strings | ascii_downcase | contains($t))' >/dev/null 2>&1 && return 0
    d="$(lane_dir "$2")"
    for f in "$d"/*.yaml "$d"/closed/*.yaml; do
        [ -f "$f" ] || continue
        [ "$(yq -r '.idea // ""' "$f" 2>/dev/null | tr '[:upper:]' '[:lower:]')" != "$t" ] || return 0
    done
    return 1
}

# queue_action REPO LANE SESSION PATTERN REPORT OWNER EPIC SUFFIX ITEM...: work that a lane leaves (the action items
# of a report, the findings at the review limit) becomes ONE queued lane "<lane>-<SUFFIX>", never one lane per
# item. ITEM is "KIND TAB TITLE TAB WHY". Its brief (<lane dir>/briefs/<new lane>-items.md) names the report and
# lists the items in order. It starts at once; findings start after the lane merges when auto-merge is on for it,
# else from its branch. The start is a recorded decision (class start-queued); when the user reserved it (a limit
# on LANE or on the new lane), the lane waits for them (after user) and is one item (limit). New findings join
# the findings lane of LANE while it did not start; a name or a brief that is taken is never written: the next lane is
# "<lane>-<SUFFIX>-2". EPIC: the epic of LANE ("" for none). Prints "<new lane> <start condition>"; 1 when no lane
# could be queued (stderr says why).
queue_action() {
    local r="$1" n="$2" sess="$3" pat="$4" rep="$5" own="$6" epic="$7" suf="$8" nl br bf it k j=0 title why twhy after=now base="" gate="" out d head ns i=1 words
    shift 8
    k=$#
    d="$(lane_dir "$r")"
    head="# The $([ "$suf" = findings ] && echo "open findings" || echo "action items") of lane $n"
    while :; do
        ns="$suf"; [ "$i" -eq 1 ] || ns="$suf-$i"
        nl="$(slug "$n")"; nl="${nl:0:$((23 - ${#ns}))}"; nl="${nl%-}-$ns"
        bf="$d/briefs/$nl-items.md"
        if grep -qsxF -- "$head" "$bf"; then
            # its action items have their lane already
            if [ "$suf" = work ] && grep -qxF -- "Report: $rep" "$bf"; then printf '%s queued\n' "$nl"; return 0; fi
            if [ "$suf" = findings ] && out="$(read_json "$d/$nl.yaml" 2>/dev/null | jq -er 'select(.state == "queued" and .queue.claim == null) | .queue.after // "user"')"; then
                j="$(grep -c '^[0-9][0-9]*\. ' "$bf")"
                queue_items "$j" "$@" >>"$bf" || return 1
                printf '%s %s\n' "$nl" "$out"
                return 0
            fi
        fi
        [ -e "$d/$nl.yaml" ] || [ -e "$d/closed/$nl.yaml" ] || [ -e "$bf" ] || break
        i=$((i + 1))
        [ "$i" -le 99 ] || { echo "no free lane name after $nl" >&2; return 1; }
    done
    br="chore/$nl"; [ "$pat" != fast ] && [ "$suf" != findings ] || br="fix/$nl"
    mkdir -p "${bf%/*}" || return 1
    {
        printf '%s\n\n' "$head"
        printf 'One lane does all these items, in order, and finishes the task. One branch with one pull request is the default; when the work is too big for one pull request, open several in sequence, one by one. Do not split the work into other lanes. An item that is a choice: take the option you recommend and write it under "Decisions" in your output.\n\n'
        printf 'Report: %s\n\nItems, in order:\n' "$rep"
        queue_items 0 "$@"
    } >"$bf" || return 1
    twhy="its action items change something"
    case "$pat" in fast) twhy="its report marks each action item [agent:fast]" ;; investigate) twhy="its action items ask to find something out" ;; esac
    if [ "$suf" = findings ]; then
        twhy="it fixes the findings of a review"
        gate="$(yq -r '.gate // ""' "$(lane_file "$r" "$n")")"
        case "$(toggle_state automerge "$sess" "$r" "$n")" in
            "on "*) after="merged:$n" ;;
            *) base="$(yq -r '.branch // ""' "$(lane_file "$r" "$n")")"
               [ -z "$base" ] || git -C "$r" rev-parse --verify -q "refs/heads/$base" >/dev/null || base="" ;;
        esac
    fi
    words="$(person_limit "$(session_json "$sess")" "$r" "$n" start-queued)"
    [ -n "$words" ] || words="$(person_limit "$(session_json "$sess")" "$r" "$nl" start-queued)"
    [ -z "$words" ] || after=user
    out="$(lane_sh new --repo "$r" --lane "$nl" --pattern "$pat" --idea "action items of lane $n" --branch "$br" --queued --after "$after" \
        --why "$twhy" --brief "$bf" ${own:+--owner "$own"} ${gate:+--gate "$gate"} ${base:+--base "$base"} --input "epic=${epic:-none}" 2>&1)" ||
        { rm -f "$bf"; grep -v '^NOT REGISTERED' <<<"$out" | head -1 >&2; return 1; }
    if [ -z "$words" ]; then
        out="$(bash "$HERE/decide.sh" add --session "$sess" --class start-queued --lane "$nl" --repo "$r" \
            --what "start lane $nl ($pat) for the $k item(s) that lane $n left" --why "work that a lane does with no decision of the user (report $rep)" \
            --reversible yes --undo "engine.sh close --lane $nl --abandon --yes" 2>&1)" || {
            # refused (a limit made since): the lane does not start by itself
            [ $? -ne 6 ] || { words="$out"; after=user; lane_sh set --repo "$r" --lane "$nl" --key after --value user >/dev/null 2>&1; }
            printf 'the start of %s is not recorded: %s\n' "$nl" "$(head -1 <<<"$out")" >&2
        }
    fi
    [ -z "$words" ] || bash "$HERE/session.sh" add --session "$sess" --list needs --person limit --title "Start lane $nl ($k item(s) that lane $n left)" --lane "$nl" --repo "$r" --ref "$bf" \
        --text "You reserved this start: \"$words\". Lane $nl ($pat) is queued with the $k item(s) that lane $n left. On your word: lane.sh set --lane $nl --key after --value now" >/dev/null 2>&1 ||
        printf 'the item for the start of %s could not be written\n' "$nl" >&2
    printf '%s %s\n' "$nl" "$after"
}

# queue_items START ITEM...: the numbered lines of a brief of queue_action, after number START
queue_items() {
    local j="$1" it title why
    shift
    for it in "$@"; do
        j=$((j + 1))
        IFS=$'\t' read -r _ title why <<<"$it"
        printf '%s. %s%s\n' "$j" "$title" "${why:+: $why}"
    done
}

# action_items REPO FILE SESSION: once, on DONE, the action items of the lane's investigator (or task-reporter) report
# (report_actions). An item the user already answered, or that a decision or a lane covers, is skipped
# (action_covered). An item marked [user:access|money|secret|final|limit] needs a person (references/needs-person.md):
# one item with that reason. All others, a choice too, are ONE queued lane that starts (queue_action): fast when
# each one is [agent:fast], investigate when each one is research (kind other), else solo. No lane could be
# queued (no approved gate): a DO line at each tick, until a decision of class action-items. A "## Split
# suggestion" is recorded as "one lane, not split", with AFK on also as one digest line: only the user splits. A lane with a data mark: its items are
# one item for the user (secret). lane.sh set --key actions records how many were handled.
action_items() {
    local r="$1" f="$2" sess="$3" lj n rep own epic k=0 who pat kind title why tl out p c=0 parts="" type="" one items=() persons=()
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    [ "$(jq -r '.actions // ""' <<<"$lj")" = "" ] || return 0
    lane_fields "$lj"; n="$LF_LANE"
    own="$(lane_fields "$lj"; printf '%s' "$LF_OWNER")"
    epic="$(jq -r '.inputs.epic // ""' <<<"$lj")"
    rep="$(jq -r '. as $l | [.graph | to_entries[] | select(.value.agent == "investigator" or .value.agent == "task-reporter") | ($l.nodes[.key].ref // "") | select(. != "")] | last // ""' <<<"$lj")"
    [ -n "$rep" ] && [ -f "$rep" ] || return 0
    # a marked lane (data rules, phase 6): each item's text goes through the placeholders first
    local mtags
    mtags="$(jq -r '(.data.tags // []) | join(",")' <<<"$lj")"
    while IFS=$'\t' read -r who pat kind title why tl; do
        [ -n "$title" ] || continue
        if [ -n "$mtags" ]; then
            title="$(printf '%s' "$title" | bash "$HERE/data-rules.sh" scrub)" why="$(printf '%s' "$why" | bash "$HERE/data-rules.sh" scrub)"
            [ -n "$title" ] || continue
        fi
        if action_covered "$sess" "$r" "$title"; then
            printf 'DID %s action item skipped: already answered or decided: %s\n' "$n" "$title"; continue
        fi
        if [ -n "$mtags" ]; then persons+=("secret"$'\t'"$kind: $title (action item of lane $n${tl:+, target lane $tl})"); continue; fi
        if [ "$who" = user ] && person_ok "$pat"; then persons+=("$pat"$'\t'"$kind: $title (action item of lane $n${tl:+, target lane $tl})"); continue; fi
        items+=("$kind"$'\t'"$title${tl:+ (in lane $tl: look at its branch first)}"$'\t'"$why")
        one=solo; if [ "$pat" = fast ]; then one=fast; elif [ "$kind" = other ]; then one=investigate; fi
        [ "${type:-$one}" = "$one" ] && type="$one" || type=solo
    done < <(report_actions "$rep")
    # what only the user can do: one entry for each reason
    for p in access money secret final limit; do
        local pargs=()
        for out in ${persons[@]+"${persons[@]}"}; do [ "${out%%$'\t'*}" != "$p" ] || pargs+=(--prompt "${out#*$'\t'}"); done
        c=$((${#pargs[@]} / 2))
        [ "$c" -gt 0 ] || continue
        bash "$HERE/session.sh" add --session "$sess" --list needs --person "$p" --group --stays \
            --title "$c action item$([ "$c" -eq 1 ] || echo s) from lane $n" \
            --text "Action items of lane $n that only you can do: $(for out in ${pargs[@]+"${pargs[@]}"}; do [ "$out" = --prompt ] || printf '%s; ' "$out"; done)Report: $rep" \
            --lane "$n" --repo "$r" --ref "$rep" ${pargs[@]+"${pargs[@]}"} >/dev/null 2>&1 || continue
        k=$((k + c))
        printf 'DID %s %s action item(s) only for the user (%s)\n' "$n" "$c" "$p"
    done
    if [ "${#items[@]}" -gt 0 ]; then
        if ! out="$(queue_action "$r" "$n" "$sess" "$type" "$rep" "$own" "$epic" work ${items[@]+"${items[@]}"} 2>&1)"; then
            decided_about "$sess" "$r" "$n" action-items || {
                printf 'DO %s decide action-items: %s item(s) of its report have no lane yet (%s); start one lane with the type of the router, record it (decide.sh add --class action-items). Report: %s\n' "$n" "${#items[@]}" "$(tail -1 <<<"$out")" "$rep"
                return 0
            }
        else
            out="$(tail -1 <<<"$out")"
            printf 'DID %s %s action item%s queued as lane %s (%s, after %s)\n' "$n" "${#items[@]}" "$([ "${#items[@]}" -eq 1 ] || echo s)" "${out% *}" "$type" "${out##* }"
        fi
    fi
    c=0
    while IFS=$'\t' read -r title why; do
        [ -n "$title" ] || continue
        [ -z "$mtags" ] || title="$(printf '%s' "$title" | bash "$HERE/data-rules.sh" scrub)"
        c=$((c + 1)); parts="${parts:+$parts; }$title"
    done < <(report_split "$rep")
    if [ "$c" -ge 2 ]; then
        bash "$HERE/decide.sh" add --by engine --session "$sess" --class split --lane "$n" --repo "$r" \
            --what "one lane, not split into the $c that the report suggests: $parts" --why "one idea is one lane; only the user splits it" --reversible yes --undo "on the user's word: one lane for each part (report $rep)" >/dev/null 2>&1 || true
        [ "$(afk_json "$sess" | jq -r .state)" != on ] || bash "$HERE/decide.sh" add --by engine --session "$sess" --class needs-person --person limit --lane "$n" --repo "$r" \
            --what "Split its work into $c lanes? The report suggests: $parts. It goes on in one lane" --why "only the user splits a lane" >/dev/null 2>&1 || true
    fi
    lane_sh set --repo "$r" --lane "$n" --key actions --value "$((k + ${#items[@]}))" >/dev/null 2>&1
}

# ci_hold REPO LANE-JSON: why the lane's own open pull request is not landable for CI, or nothing
# (items 7, 17, 31). The checks of its head in the facts cache, counted by ci_verdict (src/ci.sh: billing,
# ignore-ci, gate-policy, a fresh head with workflows and no CI run yet). A failed check holds every
# lane, a gate-`true` one too: CI is then its only check; one that still runs holds every lane but
# a hotfix lane (it waits for no running CI, as merge.sh). Only a finished lane is read.
ci_hold() {
    local r="$1" lj="$2" pj sess repo="$1" tag
    jq -e "$STATE_JQ"' (. as $l | all(.graph | keys_unsorted[]; . as $n | ($l.graph[$n].after_merge // false) or ($l | over($n)))) and (.facts.pr.state // "") == "OPEN" and (.facts.pr.error // "") == ""' >/dev/null 2>&1 <<<"$lj" || return 0
    pj="$(jq -c '.facts.pr + {statusCheckRollup: ((.facts.pr.checks // []) as $c | if ($c | length) > 0 then $c else (.facts.pr.statusCheckRollup // []) end)}' <<<"$lj")"
    sess="$(lane_session "" "$(lane_fields "$lj"; printf '%s' "$LF_OWNER")")"
    CI_NO_GH=""; [ "$no_gh" -eq 0 ] || CI_NO_GH=1
    ci_verdict "$pj" "$sess" "$repo" "$(lane_fields "$lj"; printf '%s' "$LF_LANE")" 2>/dev/null || return 0
    [ -n "$CI_FAILED" ] || return 0
    [ "$CI_RUNNING" -eq 0 ] || [ -n "$CI_REQUIRED" ] || [ "$(jq -r '.pattern // ""' <<<"$lj")" != hotfix ] || return 0
    tag="(PR #$(jq -r '.facts.pr.number // "?"' <<<"$lj"), head $(jq -r '.facts.pr.headRefOid // "?" | .[0:7]' <<<"$lj"))"
    case "$CI_FAILED" in "no CI "*) printf '%s\n' "$CI_FAILED" ;;
        *) if [ "$CI_RUNNING" -eq 1 ]; then printf 'CI runs: %s %s\n' "$CI_FAILED" "$tag"; else printf 'CI check failed: %s %s\n' "$CI_FAILED" "$tag"; fi ;;
    esac
}

# gate_stale REPO LANE-JSON: a running gate whose run started on an older head than the lane's open
# pull request (the head moved on after the gate started: a descendant of the gate's head) is
# stale (item 3): one DO line per tick, and its heartbeat's "stale" names the newer head for the view
gate_stale() {
    local r="$1" lj="$2" n prh node hbf gh
    lane_fields "$lj"; n="$LF_LANE"
    prh="$(jq -r 'if (.facts.pr.state // "") == "OPEN" then .facts.pr.headRefOid // "" else "" end' <<<"$lj")"
    for node in $(jq -r '. as $l | (.graph // {}) | to_entries[] | select((.value.gate // "") != "" and ($l.nodes[.key].status // "") == "running") | .key' <<<"$lj"); do
        hbf="$(gate_dir "$r" "$n")/$node.json"
        [ -f "$hbf" ] || continue
        gh="$(jq -r 'select(.finished != true) | .head // ""' "$hbf" 2>/dev/null)"
        [ -n "$gh" ] || continue
        if [ -n "$prh" ] && [ "$prh" != "$gh" ] && git -C "$r" merge-base --is-ancestor "$gh" "$prh" 2>/dev/null; then
            [ "$(jq -r '.stale // ""' "$hbf")" = "$prh" ] || { jq -c --arg s "$prh" '.stale = $s' "$hbf" >"$hbf.$$" && mv "$hbf.$$" "$hbf"; }
            printf 'DO %s gate-stale: %s runs on %s, the pull request head is %s; when it ends run it again on the new head (gate.sh --repo %s --lane %s --node %s)\n' \
                "$n" "$node" "${gh:0:7}" "${prh:0:7}" "$r" "$n" "$node"
        elif [ -n "$(jq -r '.stale // ""' "$hbf" 2>/dev/null)" ]; then
            jq -c 'del(.stale)' "$hbf" >"$hbf.$$" && mv "$hbf.$$" "$hbf"
        fi
    done
}

# agent_watch REPO DIR LANE VIEW-ENTRY: a working agent that does not take what it was sent (item 20).
#   - a steer its client showed queued (brief.sh records it in <state>/herdr-graph/steers/<agent>.json)
#     and still unread after HERDR_GRAPH_STEER_UNREAD seconds (600) while the agent works: a DO
#     steer-unread line each tick. An agent no longer working has read it: the record goes. So does
#     the record of an agent whose screen no longer shows "queued" (it took the text and works on),
#     and brief.sh drops it when a later send to the same agent is SENT (Addition 13).
#   - one tool call on its screen for HERDR_GRAPH_LONG_CALL seconds (1200): a DO long-call line each
#     tick. A busy agent's screen is not read on every tick: only once it has worked for
#     HERDR_GRAPH_CALL_WATCH seconds (300) with no state change (herdr's state_change_seq). The call
#     is the last bullet line of the visible screen with tool output (⎿, └) under it; its clock
#     starts when the engine first sees it, so the line never comes early. Another call, or a state
#     change, starts the clock again. <lane folder>/calls/<agent>.json keeps {seq, since, call, call_at}.
# Each DO line is an event (notify.sh do).
steer_queued() { # AGENT: its client still shows a queued text (as brief.sh queued_or_sent reads it)
    local scr
    scr="$(hx agent read "$1" --source visible --lines 30 2>/dev/null)" || return 0
    if jq -e 'type == "object"' >/dev/null 2>&1 <<<"$scr"; then
        scr="$(jq -r '((.result | objects) // {}) as $r | [$r.text, $r.content, $r.output] | map(strings) | .[0] // ""' <<<"$scr")"
    fi
    grep -qi 'queued' <<<"$scr"
}
agent_watch() {
    local r="$1" d="$2" n="$3" ve="$4" now node agent live seq sf at cf w call scr
    now=$(($(date +%s) + ${HERDR_GRAPH_TEST_SKEW:-0}))
    while IFS=$'\t' read -r node agent live seq; do
        [ -n "$agent" ] || continue
        sf="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/steers/$agent.json"
        cf="$d/calls/$agent.json"
        if [ "$live" != working ]; then
            rm -f "${sf:?}" "${cf:?}" 2>/dev/null
            continue
        fi
        if [ -f "$sf" ]; then
            at="$(jq -r '.at // 0' "$sf" 2>/dev/null)"
            if [ $((now - ${at:-0})) -lt "${HERDR_GRAPH_STEER_UNREAD:-600}" ]; then
                :
            elif ! steer_queued "$agent"; then
                # its screen no longer shows the text queued: the agent took it (Addition 13)
                rm -f "${sf:?}" 2>/dev/null
            else
                printf 'DO %s steer-unread: %s (%s) has not read the steer queued %s min ago; its current call runs on: wait for it, or stop the call (herdr agent read %s --source visible --lines 40)\n' \
                    "$n" "$agent" "$node" "$(((now - at) / 60))" "$agent"
            fi
        fi
        w="$(jq -c --arg q "$seq" 'select((.seq | tostring) == $q)' "$cf" 2>/dev/null)"
        if [ -z "$w" ]; then
            mkdir -p "$d/calls" && jq -cn --arg q "$seq" --argjson t "$now" '{seq: $q, since: $t, call: "", call_at: null}' >"$cf"
            continue
        fi
        [ $((now - $(jq -r .since <<<"$w"))) -ge "${HERDR_GRAPH_CALL_WATCH:-300}" ] || continue
        # plain text, or the text field of a JSON answer (as drift.sh screen_of reads it)
        scr="$(hx agent read "$agent" --source visible --lines 60 2>/dev/null)" || scr=""
        if jq -e 'type == "object"' >/dev/null 2>&1 <<<"$scr"; then
            scr="$(jq -r '((.result | objects) // {}) as $r | [$r.text, $r.content, $r.output] | map(strings) | .[0] // ""' <<<"$scr")"
        fi
        call="$(printf '%s\n' "$scr" | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' | awk '
            /^[[:space:]]*(⎿|└)/ { if (pend) call = cand; pend = 0; next }
            /^[[:space:]]*(⏺|●|•)/ { cand = $0; sub(/^[[:space:]]*(⏺|●|•)[[:space:]]*/, "", cand); pend = 1; call = ""; next }
            /[^[:space:]]/ { pend = 0 }
            END { print call }')"
        # written only on a change: a file of the lane folder written each tick would make every lane
        # run in full at the next tick (src/tickskip.sh)
        if [ -z "$call" ] || [ "$call" != "$(jq -r .call <<<"$w")" ]; then
            if [ -n "$call" ] || ! jq -e '.call == "" and .call_at == null' >/dev/null 2>&1 <<<"$w"; then
                jq -c --arg c "$call" --argjson t "$now" '.call = $c | .call_at = (if $c == "" then null else $t end)' <<<"$w" >"$cf"
            fi
            continue
        fi
        at="$(jq -r .call_at <<<"$w")"
        [ $((now - at)) -lt "${HERDR_GRAPH_LONG_CALL:-1200}" ] ||
            printf 'DO %s long-call: %s (%s) runs one tool call for %s min: %s; read its screen, and stop the call when it hangs (herdr agent read %s --source visible --lines 40)\n' \
                "$n" "$agent" "$node" "$(((now - at) / 60))" "${call:0:120}" "$agent"
    done < <(jq -r '(.nodes // [])[] | select(.status == "running" and (.agent // "") != "") | [.node, .agent, (.live // "" | if . == "" then "-" else . end), (.seq // "-" | tostring), (.ended_at // "" | fromdateiso8601? // 0)] | @tsv' <<<"$ve" 2>/dev/null)
}

# tab_answers REPO LANE FILE VIEW-ENTRY: the user answered, in its own tab, an agent whose client has no
# hooks: it works again (another state_change_seq than when its question was recorded, agent_seq) and
# nothing was sent to it since (src/herdr.sh send_mark). The text is not known; lane.sh tab-answer.
tab_answers() {
    local node agent at sent
    grep -q 'agent_seq:' "$3" 2>/dev/null || return 0
    while IFS=$'\t' read -r node agent at; do
        sent="$(cat "$(sent_file "$agent")" "$(sent_file _any)" 2>/dev/null | jq -s 'map(.at) | max // 0' 2>/dev/null)"
        [ "${sent:-0}" -lt "$at" ] || continue
        lane_sh tab-answer --repo "$1" --lane "$2" --node "$node" >/dev/null && MOVED=1 && printf 'DID %s question of %s answered in its tab\n' "$2" "$node"
    done < <(read_json "$3" 2>/dev/null | jq -r --slurpfile ve <(printf '%s' "$4") '[(.questions // [])[] | select(.answer == null and .agent_seq != null) | . as $q
        | ($ve[0].nodes // [])[] | select(.node == $q.node and .live == "working" and (.seq | tostring) != ($q.agent_seq | tostring))
        | [.node, .agent, ($q.at | fromdateiso8601)]] | unique_by(.[0])[] | @tsv' 2>/dev/null)
}

# followup_results REPO LANE FILE VIEW-ENTRY: a round sent to the agent of a node that is not running
# (brief.sh send records it in <state>/herdr-graph/followups/<agent>.json) is a DO followup-result
# line at every tick once that agent settled after the send (idle, done, blocked or gone; its
# state_change_seq moved on): with a RESULT line, without one, or with the same one as recorded, so
# the orchestrator always hears the end of the round. Node "-", as late-result: the node's earlier
# events do not cover it. The sent time is in the line, so each new round is a new event. A late
# RESULT of the round (report.sh) is its event instead: report.sh drops the record. notify.sh ack of
# the event drops it too; a node that runs again drops it (its own drift and record events cover it).
# Only a round sent after the node ended counts: a record of an earlier send (the start brief, a
# nudge, when the run ended between two ticks) is dropped.
followup_results() {
    local r="$1" n="$2" f="$3" ve="$4" fd lj node agent live seq ended st rf at
    fd="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/followups"
    [ -d "$fd" ] || return 0
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    while IFS=$'\t' read -r node agent live seq ended; do
        rf="$fd/$agent.json"
        [ -f "$rf" ] || continue
        [ "$live" != - ] || live=""
        st="$(jq -r --arg x "$node" '.nodes[$x].status // ""' <<<"$lj")"
        # (the record of a start's own send is its proof until the node runs: brief_evidence)
        case "$st" in running) rm -f "${rf:?}" 2>/dev/null; continue ;; starting) continue ;; esac
        # only a round sent after the node ended is a follow-up: a start brief or a nudge of the run is not
        at="$(jq -r '.at // 0' "$rf" 2>/dev/null)"
        if [ "$ended" -eq 0 ] || [ "${at:-0}" -le "$ended" ]; then
            [ "$ended" -eq 0 ] || rm -f "${rf:?}" 2>/dev/null
            continue
        fi
        [ "$live" != working ] || continue
        # agy waits for its own subagent: Herdr says idle, the round goes on
        [ -z "$live" ] || [ "$(agent_turn "$agent" "$live" "$(agent_list_memo 2>/dev/null)")" != working ] || continue
        [ -z "$live" ] || [ "$seq" != "$(jq -r '.seq // "" | tostring' "$rf" 2>/dev/null)" ] || continue
        [ ! -f "$(lane_dir "$r")/late/$n/$node.json" ] || continue
        at="$(jq -r '.at // 0 | todate' "$rf" 2>/dev/null)"
        # the lane it was said for, once: notify.sh ack finds the record by it
        jq -e '.said == true' "$rf" >/dev/null 2>&1 ||
            { jq -c --arg l "$n" --arg x "$node" '. + {lane: $l, node: $x, said: true}' "$rf" >"$rf.$$" && mv "$rf.$$" "$rf"; }
        printf 'DO %s followup-result - %s (%s) ended the follow-up round sent %s; why: it is %s; read its screen (herdr agent read %s --source visible --lines 60) and act on it, then notify.sh ack --lane %s --reason do-followup-result\n' \
            "$n" "$node" "$agent" "$at" "${live:-gone}" "$agent" "$n"
    # "-" for an empty field: read with a tab IFS would join two tabs and shift the fields
    done < <(jq -r '(.nodes // [])[] | select((.agent // "") != "")
        | [.node, .agent, (.live // "" | if . == "" then "-" else . end), (.seq // "-" | tostring), (.ended_at // "" | fromdateiso8601? // 0)] | @tsv' <<<"$ve" 2>/dev/null)
}

# followup_nodes VIEW-ENTRY: a JSON array of the nodes whose agent works on a follow-up round (brief.sh
# send recorded it after the node ended, and the round is not acked yet): new work for rework_mark
followup_nodes() {
    local fd node agent ended at out="[]"
    fd="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/followups"
    [ -d "$fd" ] || { printf '[]'; return 0; }
    while IFS=$'\t' read -r node agent ended; do
        [ -f "$fd/$agent.json" ] && [ "$ended" -gt 0 ] || continue
        at="$(jq -r '.at // 0' "$fd/$agent.json" 2>/dev/null)"
        [ "${at:-0}" -gt "$ended" ] || continue
        out="$(jq -c --arg n "$node" '. + [$n]' <<<"$out")"
    done < <(jq -r '(.nodes // [])[] | select((.agent // "") != "" and ((.status // "") | IN("running", "starting") | not))
        | [.node, .agent, (.ended_at // "" | fromdateiso8601? // 0)] | @tsv' <<<"$1" 2>/dev/null)
    printf '%s' "$out"
}

# rework_mark REPO FILE FOLLOWUP-JSON: new work after the lane's own pull request merged (and the lane
# settled it) or closed: a node runs again, or a follow-up round goes on. Records .facts.rework
# {pr, at, node, via, reset, runs} once per old PR (references/rework.md): the old PR then drives no state.
# A node the pattern places after the merge (after_merge, the hotfix assert) is never new work, nor is a
# round sent to its agent. A mark made by a follow-up round alone (via followup) is withdrawn once that
# round is over with nothing new: no node ran or runs, no new own PR, the branch holds no commit beyond
# the merged head. The nodes it put back to waiting are skipped by merge again.
# A done lane counts too: its rerun node (run_after_done), or a done item added since (new_items, via item).
# An item alone puts no node back; it is withdrawn like a follow-up round once every such item is met,
# and a node that runs meanwhile makes it a mark of that node (via node).
rework_mark() {
    local r="$1" f="$2" lj v n b mh k ref_b
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    n="$(path_base "$f" .yaml)"
    v="$(jq -c --argjson fu "${3:-[]}" "$STATE_JQ"'
        . as $l | ($fu | map(select(($l.graph[.].after_merge // false) != true))) as $fu
        | select(rework_open and ((.facts.rework.via // "") | IN("followup", "item")) and ($fu | length) == 0 and (new_items | length) == 0)
        | select(all(.graph | keys_unsorted[]; ($l.graph[.].after_merge // false) == true
            or (($l.nodes[.].status // "") | IN("running", "starting", "blocked", "failed") | not)))
        | select(([.graph | keys_unsorted[] | select(($l.graph[.].after_merge // false) != true and (IN(($l.facts.rework.reset // [])[]) | not))
            | $l.nodes[.].runs // 0] | add // 0) == (.facts.rework.runs // 0))
        | [.facts.rework.reset // [] | .[] | select(($l.nodes[.].status // "") == "waiting")]' <<<"$lj" 2>/dev/null)"
    if [ -n "$v" ]; then
        b="$(jq -r '.branch // ""' <<<"$lj")" mh="$(jq -r '.facts.pr.headRefOid // ""' <<<"$lj")"
        if [ -n "$b" ] && [ -n "$mh" ] && git -C "$r" cat-file -e "$mh^{commit}" 2>/dev/null; then
            for ref_b in "refs/heads/$b" "refs/remotes/origin/$b"; do
                git -C "$r" rev-parse --verify -q "$ref_b^{commit}" >/dev/null || continue
                k="$(git -C "$r" rev-list --count "$ref_b" "^$mh" 2>/dev/null)"
                [ "${k:-0}" -eq 0 ] || return 0
            done
        fi
        facts_write "$r" "$n" rework "$(jq -c --arg now "$(now)" '{withdrawn: .facts.rework.pr, at: $now, node: .facts.rework.node}' <<<"$lj")" "$f"
        jq -r '.[]' <<<"$v" | while IFS= read -r k; do
            [ -z "$k" ] || lane_sh node --repo "$r" --lane "$n" --node "$k" --status skipped --by merge --text "the follow-up round after the merge brought no new work" >/dev/null 2>&1 || true
        done
        return 0
    fi
    v="$(jq -c --argjson fu "${3:-[]}" --arg now "$(now)" "$STATE_JQ"'
        . as $l | (.facts.pr // {}) as $p
        | ($fu | map(select(($l.graph[.].after_merge // false) != true))) as $fu
        | select((monitor_lane | not) and ((.state // "") | IN("planning", "working", "reviewing", "landable", "merged", "done"))
            and ($p.error // null) == null and ($p.url // "") != ""
            # a done lane is past its merge, also with no settle record: else the merge would skip the run
            and (($p.state == "MERGED" and ((.settled.pr // null) == $p.number or .state == "done")) or $p.state == "CLOSED"))
        | [.graph | keys_unsorted[] | select(($l.nodes[.].status // "") | IN("running", "starting", "blocked"))
            | select(($l.graph[.].after_merge // false) != true)] as $run
        # a done lane: only what opens it again (a retried node waits, it does not run yet)
        | (if .state == "done" then (if reopen_run then [.run_after_done.node] else [] end) else $run end) as $run
        | (if .state == "done" then [] else $fu end) as $fu
        | (if new_items | length > 0 then ["item"] else [] end) as $item
        | select((rework_open | not) or ((.facts.rework.via // "") == "item" and ($run | length) > 0))
        | ($run + $fu + $item)[0] // empty
        | [$l.nodes // {} | to_entries[] | select(.value.status == "skipped" and (.value.by // "") == "merge") | .key] as $reset
        | (if ($run | length) > 0 then "node" elif ($fu | length) > 0 then "followup" else "item" end) as $via
        | (if $via == "item" then [] else $reset end) as $reset
        | {pr: $p.url, at: $now, node: (if $via == "item" then "" else . end), via: $via, reset: $reset,
           runs: ([$l.graph | keys_unsorted[] | select(($l.graph[.].after_merge // false) != true and (IN($reset[]) | not))
               | $l.nodes[.].runs // 0] | add // 0)}' <<<"$lj" 2>/dev/null)"
    [ -n "$v" ] || return 0
    facts_write "$r" "$n" rework "$v" "$f"
    # the nodes the merge skipped run again for the new work (its checks and reviews)
    jq -r '.reset[]' <<<"$v" |
        while IFS= read -r k; do
            [ -z "$k" ] || lane_sh node --repo "$r" --lane "$n" --node "$k" --status waiting >/dev/null 2>&1 || true
        done
}

# landable_stale REPO FILE LANE LANE-JSON: each gate or review whose pass does not hold on the
# branch head (src/owndiff.sh stale_passes, the rule of merge.sh) goes back to waiting, with a DID
# line, so the lane is not landable and shows no approve-merge item while merge.sh would refuse it
landable_stale() {
    local r="$1" f="$2" n="$3" lj="$4" b head node kind
    b="$(jq -r '.branch // ""' <<<"$lj")"
    [ -n "$b" ] && head="$(git -C "$r" rev-parse --verify -q "refs/heads/$b")" || return 0
    while IFS=$'\t' read -r node kind; do
        [ -n "$node" ] && [ "$kind" != implementer ] || continue
        if lane_sh node --repo "$r" --lane "$n" --node "$node" --status waiting \
            --note "rerun by the engine: its pass is on an older commit than the head ${head:0:7}, and the lane's own diff changed" >/dev/null 2>&1; then
            printf 'DID %s rerun %s %s: passed on an older commit than the head %s\n' "$n" "$kind" "$node" "${head:0:7}"; MOVED=1
        else printf 'DO %s rerun %s %s on %s; why: setting it back to waiting failed\n' "$n" "$kind" "$node" "${head:0:7}"; fi
    done <<<"$(stale_passes "$r" "$lj" "$head" "$(lane_base "$r" "$lj")")"
}

# reconcile REPO DIR FILE CLOSED: the moves for one lane, then its line. $VIEW holds the facts.
reconcile() {
    local r="$1" d="$2" f="$3" c="$4" n lj to from moves=0 did="" ve hold="" ves fu lj0="" to0=""
    n="$(path_base "$f" .yaml)"
    view_entry "$n" null; ve="$VE" ves="$VE_SECTION"
    if [ "$c" -eq 0 ] && lj="$(read_json "$f" 2>/dev/null)"; then
        hold="$(ci_hold "$r" "$lj")"
        [ -z "$hold" ] || ve="$(jq -c --arg h "$hold" '(. // {}) + {ci_hold: $h}' <<<"$ve")"
        # re-opened work: the follow-up rounds count as new work, recorded before the target
        fu="$(followup_nodes "$ve")"
        ve="$(jq -c --argjson fu "$fu" '(. // {}) + {followup: $fu}' <<<"$ve")"
        rework_mark "$r" "$f" "$fu"
        # never landable on a pass of an older head (the rule of merge.sh): such passes rerun first.
        # lane_fields keeps its answer for the same text, and the first move below reuses this target
        # while the lane file is the same: the check starts no jq of its own
        if lj="$(read_json "$f" 2>/dev/null)"; then
            lane_fields "$lj"
            if [ "$LF_STATE" = landable ] || { lj0="$lj" to0="$(target "$lj" 0 "$ve")"; [ "$to0" = landable ]; }; then
                landable_stale "$r" "$f" "$n" "$lj"
            fi
        fi
    fi
    while [ "$moves" -lt 6 ]; do
        lj="$(read_json "$f" 2>/dev/null)" || return 0
        lane_fields "$lj"; from="$LF_STATE"
        if [ -n "$lj0" ] && [ "$lj" = "$lj0" ]; then to="$to0"; else to="$(target "$lj" "$c" "$ve")"; fi
        lj0=""
        [ -n "$to" ] && [ "$to" != "$from" ] || break
        if [ "$c" -eq 1 ]; then
            lane_sh transition --repo "$r" --lane "$n" --closed --to "$to" --reason "the lane file is closed" >/dev/null || break
        else
            lane_sh transition --repo "$r" --lane "$n" --to "$to" --reason "$(reason_for "$lj" "$to" "$ve")" >/dev/null || break
        fi
        [ "$to" != merged ] || settle_merged "$r" "$f"
        did="$did${did:+, }$from -> $to"
        moves=$((moves + 1))
        MOVED=1
    done
    # the same state, another current node (impl done, the tests run): the reason follows (desync)
    if [ "$c" -eq 0 ] && lj="$(read_json "$f" 2>/dev/null)"; then
        lane_fields "$lj"
        case "$LF_STATE" in planning | working | reviewing)
            to="$(reason_for "$lj" "$LF_STATE" "$ve")"
            case "$to" in "current node "* | "every node finished"* | "not met: "*)
                [ "$to" = "$(jq -r '.state_reason // ""' <<<"$lj")" ] ||
                    lane_sh transition --repo "$r" --lane "$n" --to "$LF_STATE" --reason "$to" >/dev/null ;;
            esac ;;
        esac
    fi
    # a pr: draft or pr: ready lane is DONE before its PR merges: a later merge settles it once (E.1, E.2)
    if [ "$c" -eq 0 ] && read_json "$f" 2>/dev/null | jq -e "$STATE_JQ$DONE_JQ"' .state == "done" and settled and (.settled // null) == null
            and ([(.history // [])[] | select(test("^\\S+ settled: the PR merged"))] | length) == 0' >/dev/null; then
        settle_merged "$r" "$f"
        did="$did${did:+, }settled: PR merged"
        MOVED=1
    fi
    [ "$c" -eq 1 ] || standup_step "$r" "$f" "$n" "$hold"
    [ "$c" -eq 1 ] || act "$r" "$f"
    [ "$c" -eq 1 ] || { lj="$(read_json "$f" 2>/dev/null)" && gate_stale "$r" "$lj"; }
    [ "$c" -eq 1 ] || agent_watch "$r" "$d" "$n" "$ve"
    [ "$c" -eq 1 ] || followup_results "$r" "$n" "$f" "$ve"
    [ "$c" -eq 1 ] || tab_answers "$r" "$n" "$f" "$ve"
    # a finished lane held by CI: what it waits for, or what to do
    if [ -n "$hold" ] && [ "$(yq -r '.state // ""' "$f" 2>/dev/null)" = working ]; then
        case "$hold" in
            "CI check failed"*) printf 'DO %s ci-failed: %s; fix it in the lane (read the failed job, prompt the implementer with it, push), then CI runs again\n' "$n" "$hold" ;;
            *) printf 'WAIT %s %s; next: CI ends on that head\n' "$n" "$hold" ;;
        esac
    fi
    if [ -n "$did" ]; then printf 'DID %s state %s\n' "$n" "$did"
    elif [ "$c" -eq 0 ]; then printf 'OK %s %s\n' "$n" "${ves:-$(jq -r '.section // "?"' <<<"$ve")}"; fi
}

# standup_step REPO FILE LANE HOLD: the engine's standup entries (src/standup.sh su_due): started, in_review,
# done and the blocker trigger, each once per event. One jq reads whether anything is due; only then
# lane.sh standup auto writes, under the lane lock, where it is computed again. HOLD: the CI hold text
standup_step() {
    local lj
    lj="$(read_json "$2" 2>/dev/null)" || return 0
    jq -e --arg h "$4" "$STANDUP_JQ"' su_due($h) | (.add | length) > 0 or .review != null' >/dev/null 2>&1 <<<"$lj" || return 0
    lane_sh standup auto --repo "$1" --lane "$3" --text "$4" >/dev/null 2>&1 || true
}

# standup_archive_step REPO DIR: the standup archive (lane.sh standup archive --run), at the first tick of each
# local day: entries older than the summary window or already shared, and the summary days before the
# window, move to standup-archive.jsonl. DIR/standup-archive.day holds the day it last ran. It runs as a
# detached job, outside the tick lock (a run on a large repository takes minutes): the lock folder
# DIR/.standup-archive keeps a second job from starting while one runs; the run takes the repo lock itself
standup_archive_step() {
    local day g="$2/.standup-archive"
    day="$(date +%Y-%m-%d)"
    [ "$(cat "$2/standup-archive.day" 2>/dev/null)" != "$day" ] || return 0
    lock_mkdir "$g" || { lock_reap "$g" && lock_mkdir "$g"; } || return 0
    ( (
        exec </dev/null >/dev/null 2>&1
        self_pid
        lock_pid_write "$g" "$SELF_PID"
        if lane_sh standup archive --run --repo "$1"; then printf '%s\n' "$day" >"$2/standup-archive.day"; fi
        rm -f "$g/pid" "$g/ident"
        lock_rmdir "$g"
    ) & )
}

# view_empty_refused DIR NEW: true (0) when NEW is the empty view "[]", DIR/view.json is not empty, and
# the folder still holds a lane file (open or closed). Then it logs this writer's pid, copy (the scripts
# folder it runs from) and cwd to DIR/view-guard.log, so the caller keeps the view it has.
view_empty_refused() {
    local d="$1" new="$2" f
    [ "$(wc -c <"$new" 2>/dev/null | tr -d ' ')" -le 4 ] && [ "$(tr -d ' \n' <"$new")" = "[]" ] || return 1
    [ -s "$d/view.json" ] && [ "$(tr -d ' \n' <"$d/view.json" | head -c3)" != "[]" ] || return 1
    for f in "$d"/*.yaml "$d"/closed/*.yaml; do
        [ -f "$f" ] || continue
        printf '%s refused an empty view over a non-empty one (lane files remain): pid %s copy %s cwd %s; build errors: %s\n' \
            "$(now 2>/dev/null)" "$$" "$HERE" "$PWD" "${VIEW_ERR:-none}" >>"$d/view-guard.log" 2>/dev/null
        log_trim "$d/view-guard.log"
        return 0
    done
    return 1
}

# write_view DIR REPO: $VIEW with the folder's cached closed entries to its view.json, atomically
# (src/view.sh view_cache_assemble). A lane file that cannot be read is an entry {lane, root, section:
# "not migrated", error}. Then the panel's slim view of the same to view-panel.json (VIEW_SLIM_JQ, and
# the cached slim entries), also atomically. Before them, $VIEW_REPOS (build) to view-repos.json: each
# repository's closed-keep and the live orchestrators, also with no lane, and .gh, the state of the GitHub
# facts cache: its times change with each read, so they are in this one small file and in no lane entry.
# After view.json, the per-lane view files view.d/ and view.seq (src/view.sh view_d_write).
# A file whose text did not change is only touched (src/view.sh view_put).
write_view() {
    local d="$1" r="$2" f e bad="" w g lines="" cached=$'\n'
    # a cached closed lane was read when it was cached and has not changed since (view_cache_plan)
    [ ! -f "$d/view-closed.idx" ] || cached="$cached$(cut -f1 "$d/view-closed.idx")"$'\n'
    for f in "$d"/*.yaml "$d"/closed/*.yaml; do
        [ -f "$f" ] || continue
        case "$cached" in *$'\n'"$f"$'\n'*) continue ;; esac
        # a map (read_json's cache) is readable; anything else is asked of yq, as before
        case "$(read_json "$f" 2>/dev/null | head -c1)" in "{") continue ;; esac
        # text that is no map is no lane either: with no entry, no reader would know of the file
        yq -e 'tag == "!!map"' "$f" >/dev/null 2>&1 && continue
        w="$(yq '.' "$f" 2>&1 >/dev/null | head -1)"
        e="$(jq -cn --arg l "$(path_base "$f" .yaml)" --arg root "$r" --arg err "${w:-the file holds no lane}" \
            '{view_version: 1, lane: $l, root: $root, section: "not migrated", error: "not migrated: \($err)", nodes: [], attention: [], prs: []}')"
        bad="$bad$e"$'\n'
    done
    # the repository facts first (view-repos.json; the panel reads it when view.json changes)
    g="$(jq -c '{ok_at, fetched_at, stale_since, backoff_until, error}' <<<"$GH_CACHE" 2>/dev/null)" && [ -n "$g" ] || g=null
    # the new texts are made in the temporary folder: the lane folder can be on a slow disk
    w="$(mktemp -d)" && [ -n "$w" ] || return 0
    # a tick that is stopped in here removes them (tick_tmp_clean)
    tick_tmp "$w/lines"; tick_tmp "$w/view"; tick_tmp "$w/slim"
    ! printf '%s\n' "${VIEW_REPOS:-}" | jq -ce --argjson g "$g" 'objects | . + {gh: $g}' >"$w/repos" 2>/dev/null || view_put "$w/repos" "$d/view-repos.json"
    if view_d_on; then
        # one jq gives the entries one per line with their view.d file names: view.json is made of them
        # and view_d_write reads them, so the per-lane files cost no second parse of the view
        lines="$w/lines"
        if ! { printf '%s\n' "$VIEW"; printf '%s' "$bad"; } | view_cache_assemble "$d" lines >"$lines" || ! view_d_json "$lines" >"$w/view"; then
            rm -rf "${w:?}"; return 0
        fi
    elif ! { printf '%s\n' "$VIEW"; printf '%s' "$bad"; } | view_cache_assemble "$d" full >"$w/view"; then rm -rf "${w:?}"; return 0; fi
    # an empty view never replaces a non-empty one while lane files are there: a failed build (build
    # sets "[]" when view_build fails) is not "no lanes". Kept, and the writer logged to view-guard.log
    if view_empty_refused "$d" "$w/view"; then rm -rf "${w:?}"; return 0; fi
    view_put "$w/view" "$d/view.json"
    # the per-lane view files and view.seq, from the lines of the new view.json (src/view.sh view_d_write)
    [ -z "$lines" ] || view_d_write "$d" "$lines"
    # the panel's slim view of the same entries; the scripts read view.json
    ! { printf '%s\n' "$VIEW"; printf '%s' "$bad"; } | view_cache_assemble "$d" slim >"$w/slim" || view_put "$w/slim" "$d/view-panel.json"
    rm -rf "${w:?}"
    # the standup summary of every lane (src/standup.sh), only when it changes
    standup_view_write "$d"
    # the counts per epic (src/epics.sh), only when the view changed. SKIP_G is the checksum of the view of
    # this tick; a view built again after it (MOVED) has none
    epics_view_write "$d" "$r" "$([ "${MOVED:-1}" != 0 ] || printf '%s' "${SKIP_G:-}")"
    # Herdr's agents list (a task that needs the user), only when the view changed and the user has its text
    [ "$EPICS_VIEW_SAME" = 1 ] || ! lists_on || bash "$HERE/herdr-lists.sh" write </dev/null >/dev/null 2>&1
    return 0
}

# the open lanes of a folder in queue order: priority, then queued_at (else created), then name
ordered() {
    local d="$1" f n j out
    compgen -G "$d/*.yaml" >/dev/null || return 0
    # read_json's cache: one jq for the folder, not one yq and one jq per lane
    if out="$(for f in "$d"/*.yaml; do
            [ -f "$f" ] || continue
            n="${f##*/}"
            [ -z "$lane" ] || [ "${n%.yaml}" = "$lane" ] || continue
            j="$(read_json "$f" 2>/dev/null)" && [ -n "$j" ] || continue
            printf '{"f":%s,"j":%s}\n' "$(json_text "$f")" "$j"
        done | jq -rs 'map(.j as $l | select($l | type == "object") | {p: ($l.priority // ""), q: ($l.queued_at // $l.created // ""), n: $l.lane, f})
        | sort_by([({emergency: 0, high: 1, low: 3}[.p] // 2), .q, .n]) | .[].f' 2>/dev/null)"; then
        [ -z "$out" ] || printf '%s\n' "$out"
        return 0
    fi
    # a stream jq could not read (a file of two YAML documents): each file by itself, as before
    for f in "$d"/*.yaml; do
        [ -f "$f" ] || continue
        [ -z "$lane" ] || [ "$(path_base "$f" .yaml)" = "$lane" ] || continue
        yq -o=json '{"p": (.priority // ""), "q": (.queued_at // .created // ""), "n": .lane}' "$f" 2>/dev/null |
            jq -c --arg f "$f" '. + {f: $f}'
    done | jq -rs 'sort_by([({emergency: 0, high: 1, low: 3}[.p] // 2), .q, .n]) | .[].f'
}

# tick_same DIR [spaces]: src/view.sh view_cache_same for the folder (with spaces: its spaces form), from
# TICK_SAME when tick_repo read it for DIR at its start (one stat of the closed lanes for the run's
# migrate, closed-lane and workspace steps), else read now. Without spaces each file follows a newline
# (the caller adds the last one: a command substitution drops it), for a case match
tick_same() {
    local s
    if [ "${TICK_SAME_D:-}" = "$1" ]; then s="$TICK_SAME"; else s="$(view_cache_same "$1" spaces)"; fi
    if [ "${2:-}" = spaces ]; then printf '%s\n' "$s"; else printf '\n%s\n' "$(printf '%s\n' "$s" | cut -f1)"; fi
}

# closed_unsettled DIR: each lane file in DIR/closed whose state is not closed yet (one that cannot be
# read too), in name order. A folder holds many closed lanes: read_json's cache and one jq for them all.
# A lane the closed-lane cache holds unchanged is closed (src/view.sh view_cache_same).
closed_unsettled() {
    local d="$1" f n j out same=""
    compgen -G "$d/closed/*.yaml" >/dev/null || return 0
    [ -n "$lane" ] || same="$(tick_same "$d")"$'\n'
    out="$(for f in "$d"/closed/*.yaml; do
            [ -f "$f" ] || continue
            n="${f##*/}"
            [ -z "$lane" ] || [ "${n%.yaml}" = "$lane" ] || continue
            case "$same" in (*$'\n'"$f"$'\n'*) continue ;; esac
            if j="$(read_json "$f" 2>/dev/null)" && [ -n "$j" ]; then printf '{"f":%s,"j":%s}\n' "$(json_text "$f")" "$j"
            else printf '{"f":%s,"bad":true}\n' "$(json_text "$f")"; fi
        done | jq -r "$MIGRATE_JQ"'select(.bad or (.j | settled | not)) | .f' 2>/dev/null)" ||
        out="$(for f in "$d"/closed/*.yaml; do
            [ -f "$f" ] || continue
            [ -z "$lane" ] || [ "$(path_base "$f" .yaml)" = "$lane" ] || continue
            [ "$(yq -r '.state // ""' "$f" 2>/dev/null)" != closed ] || continue
            printf '%s\n' "$f"
        done)"
    [ -z "$out" ] || printf '%s\n' "$out"
}

build() { # repo: $VIEW for it (view_build's line 1: the open lanes and the closed lanes the closed-lane
    # cache does not hold), $VIEW_REPOS, its repository facts (line 2), and $VIEW_WIN, the stats window (line 3)
    local out e
    # its errors are kept for the log of a refused empty view (view_empty_refused): one line, the last 3
    e="$(mktemp "${TMPDIR:-/tmp}/herdr-graph-view-err.XXXXXX" 2>/dev/null)" || e=/dev/null
    out="$(repos="$1" view_build 2>"$e")" || out=""
    VIEW_ERR=""
    [ "$e" = /dev/null ] || { [ ! -s "$e" ] || VIEW_ERR="$(grep -v "^$" "$e" 2>/dev/null | tail -3 | tr "\n" " ")"; rm -f "$e"; }
    # the three lines with the read builtin (a here-string is a file: no process, no pass per line)
    VIEW="" VIEW_REPOS="" VIEW_WIN=""
    { IFS= read -r VIEW; IFS= read -r VIEW_REPOS; IFS= read -r VIEW_WIN; } <<<"$out" || :
    [ -n "$VIEW_WIN" ] || VIEW_WIN=null
    [ -n "$VIEW" ] || VIEW="[]"
    [ -n "$VIEW_REPOS" ] || VIEW_REPOS='{"view_version":1,"orchestrators":[],"repos":[]}'
    view_index
}

# view_index: each lane's entry of $VIEW, read by one jq when the view is built, for view_entry
VIEW_IDX_OK=0 VIEW_IDX_SRC="" VIEW_IDX_N=() VIEW_IDX_J=() VIEW_IDX_S=()
view_index() {
    local name js ok sec
    VIEW_IDX_OK=0 VIEW_IDX_N=() VIEW_IDX_J=() VIEW_IDX_S=()
    while IFS=$'\t' read -r ok name sec js; do
        [ "$ok" = E ] || { VIEW_IDX_N+=("$name"); VIEW_IDX_S+=("$sec"); VIEW_IDX_J+=("$js"); continue; }
        # the last line: jq read the whole view
        VIEW_IDX_OK=1 VIEW_IDX_SRC="$VIEW"
    done < <(jq -r '[.[] | select(type == "object" and (.lane | type) == "string")] as $e
        | if any($e[]; .lane | test("^$|[\t\n]")) then empty
          else ($e[] | "L\t\(.lane)\t\(.section // "?" | tostring | gsub("[\t\n]"; " "))\t\(tojson)"), "E" end' <<<"$VIEW" 2>/dev/null)
    return 0
}

# view_entry LANE DEFAULT: VE is the lane's entry of $VIEW as compact JSON, what
# jq -c '[.[] | select(.lane == $l)][0] // DEFAULT' gives (DEFAULT null: the entry, else null), from
# view_index (no jq per lane); a view the index does not hold is read by that jq
# VE_SECTION: what jq -r '.section // "?"' gives for VE, when the index holds the lane; else empty
view_entry() {
    local i=0
    VE_SECTION=""
    if [ "$VIEW_IDX_OK" -eq 1 ] && [ "$VIEW_IDX_SRC" = "$VIEW" ]; then
        while [ "$i" -lt "${#VIEW_IDX_N[@]}" ]; do
            [ "${VIEW_IDX_N[$i]}" != "$1" ] || { VE="${VIEW_IDX_J[$i]}" VE_SECTION="${VIEW_IDX_S[$i]}"; return 0; }
            i=$((i + 1))
        done
        VE="$2"
        return 0
    fi
    VE="$(jq -c --arg l "$1" '[.[] | select(.lane == $l)][0] // '"$2" <<<"$VIEW")"
}


tick_hand() { # repo...: a detached tick that does not wait (an event) takes the again flag left, or
    # the repositories a tick past its budget did not start
    local hand=(tick) x
    for x in "$@"; do hand+=(--repo "$x"); done
    [ -z "$lane" ] || hand+=(--lane "$lane")
    [ "$no_gh" -eq 0 ] || hand+=(--no-gh)
    (env -u HERDR_GRAPH_EPIC_UNDO HERDR_GRAPH_EVENT=1 nohup bash "$HERE/engine.sh" ${hand[@]+"${hand[@]}"} >/dev/null 2>&1 &)
}

# tick_hand_left REPO DIR: a holder that freed the lock hands on the requests left: its own lane's, or, for a
# holder with no lane (a full tick, the view), what was asked. One lane asked: a tick of that lane. A full
# tick for it would start again each start that the agent cap refused
tick_hand_left() {
    local lane="$lane"
    [ -n "$lane" ] || lane="$(tick_asked "$2")" || return 0
    tick_hand "$1"
}

tick() {
    # the lane filter is this run's own copy (bash scope): a lane-scoped holder that sees a full
    # request (.tick-again-all) drops it for this folder only, and every callee sees that
    local r d w tw rounds rest=() scope="$lane" lane="$lane" widened="" old=""
    # the budget covers the whole run, across its repositories and its runs again (TICK_T0)
    TICK_T0=$SECONDS
    # where each run spends its time: <lane folder>/ticktime.jsonl (src/ticktime.sh)
    tt_init
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        lane="$scope"
        # a pass over all repositories leaves out an idle one with no change (src/tickskip.sh idle_due)
        if [ "${TICK_ALL:-0}" -eq 1 ] && d="$(lane_dir "$r" 2>/dev/null)" && [ -d "$d" ] && ! idle_due "$d"; then continue; fi
        # past the budget, or in an old herdr copy (copy_old), no repository step starts: the ones
        # left go to one detached tick
        if [ ${#rest[@]} -gt 0 ] || [ -n "$old" ] || over_budget; then rest+=("$r"); continue; fi
        memo_repo "$r"
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        [ -d "$d" ] || continue
        # a monitor brief names the live-scripts link (live_scripts): this copy runs as the newest one
        # (newest_scripts), so it moves the link after an update; a readlink when nothing changed
        [ ! -L "$d/live-scripts" ] || [ "$(readlink "$d/live-scripts")" = "$HERE" ] || live_scripts "$d" "$HERE" >/dev/null
        # one tick at a time per lane folder; a busy one runs once more for this request (E.9)
        # a request whose start slot (src/tickgate.sh) held off the others frees it once it has the
        # lock, or, refused, frees it and takes a lock the holder freed meanwhile: a request folded
        # into this one after the holder's last look is then still run
        if tick_request "$d" "$lane"; then
            tick_start_free "$d" "$TICK_START_PID"
        elif ! { tick_start_free "$d" "$TICK_START_PID" && tick_take "$d"; }; then
            w=$SECONDS
            tw=1
            if [ "$wait" -eq 1 ] && [ -z "${HERDR_GRAPH_EVENT:-}" ]; then tick_wait "$d" "${HERDR_GRAPH_TICK_WAIT:-120}" "$lane" "$TICK_REQ_GEN"; tw=$?; fi
            # another reader waits already: a run that started after this request has ended, so
            # the view is fresh without a run of its own (src/ticklock.sh tick_wait)
            [ "$tw" -ne 2 ] || printf 'COALESCED a tick that started after this request has run\n'
            [ "$tw" -eq 0 ] || continue
            # the wait held no lock: it spends none of the budget
            TICK_T0=$((TICK_T0 + SECONDS - w))
            TT_WAIT=$(((SECONDS - w) * 1000))
        fi
        TICK_HELD="${TICK_HELD:-}$d"$'\n'
        rounds=0
        while :; do
            # a full request waits (the loop's tick found the lock busy): a holder that is not a
            # reader runs this round without its lane, so lane writes never starve the full tick
            if [ -n "$lane" ] && [ -e "$d/.tick-again-all" ] && { [ "$wait" -eq 0 ] || [ -n "${HERDR_GRAPH_EVENT:-}" ]; }; then widened="$lane" lane=""; fi
            tick_run "$d" "$lane"
            tick_repo "$r" "$d"
            tick_ran "$d"
            rounds=$((rounds + 1))
            widened=""
            # a reader runs once: a request made during its run goes to a detached tick that does
            # not wait (an event), so a steady stream of requests never holds the reader. Any other
            # holder runs again for the requests made during its run, while the run's tick budget
            # lasts: past it the lock is released and the again flag goes to a waiting reader, else
            # to a detached tick, so no process holds the lock run after run (status.sh, the timer)
            # An update installed a newer herdr copy during this run (copy_old): this process runs
            # old code, so it runs no next round and the flag goes to a detached tick, which runs
            # from the newest copy (engine.sh starts as newest_scripts)
            # One process runs at most one extra round (HERDR_GRAPH_TICK_ROUNDS, 2 in all): the
            # requests made during it go to a waiting reader or to one detached tick
            if { [ "$wait" -eq 1 ] && [ -z "${HERDR_GRAPH_EVENT:-}" ]; } || [ "$rounds" -ge "$(tick_rounds)" ] || over_budget_tail || { copy_old && old=1; }; then
                # a full request left goes to a detached tick without the lane
                [ ! -e "$d/.tick-again-all" ] || lane=""
                ! tick_release "$d" || tick_waiter "$d" || tick_hand_left "$r" "$d"
                break
            fi
            tick_finish "$d" || break
        done
    done < <(repo_list)
    lane="$scope"
    [ ${#rest[@]} -eq 0 ] || tick_hand ${rest[@]+"${rest[@]}"}
}

# ticktime_report: engine.sh ticktime [--repo DIR]... [--last N] [--json]: where the last N tick runs
# (100) of each repository spent their time, from <lane folder>/ticktime.jsonl (src/ticktime.sh).
# Reads only. Lines: RUNS (count, scopes, total p50/p90/max), PHASE (avg, p50, max ms, slowest first),
# TOOL (calls and ms per run, max), WHERE (the heaviest phase or lane and tool, ms per run), LANE (avg
# and max ms, skipped runs). --json: one object {runs, total, phases, tools, where, lanes}.
ticktime_report() {
    local r d f files=() n
    case "$last" in '' | *[!0-9]* | 0) usage "engine.sh ticktime [--repo DIR]... [--last N] [--json]" ;; esac
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        f="$d/ticktime.jsonl"
        [ -s "$f" ] && files+=("$f")
    done < <(repo_list)
    if [ ${#files[@]} -eq 0 ]; then echo "NO TICKTIME: no tick run wrote <lane folder>/ticktime.jsonl yet"; return 0; fi
    n="$(for f in ${files[@]+"${files[@]}"}; do tail -n "$last" "$f"; done | jq -cs --argjson j "$as_json" '
        map(objects) as $runs
        | def pct($p): sort | if length == 0 then null else .[((length - 1) * $p | floor)] end;
          def stat: {n: length, avg: (if length == 0 then 0 else (add / length | floor) end), p50: pct(0.5), p90: pct(0.9), max: (max // 0)};
        ($runs | length) as $nr
        | {runs: $nr, full: ([$runs[] | select(.scope == "full")] | length), lane: ([$runs[] | select(.scope == "lane")] | length),
           total: ([$runs[].total_ms] | stat), wait: ([$runs[].wait_ms // 0] | stat),
           phases: ([$runs[] | .phases // {} | to_entries[]] | group_by(.key) | map({phase: .[0].key} + ([.[].value] | stat)) | sort_by(-.avg)),
           tools: ([$runs[] | .calls // {} | to_entries[]] | group_by(.key)
                   | map({tool: .[0].key, calls_per_run: (([.[].value.n] | add) / $nr | . * 10 | floor / 10),
                          ms_per_run: (([.[].value.ms] | add) / $nr | floor), max: ([.[].value.ms] | max)}) | sort_by(-.ms_per_run)),
           where: ([$runs[] | .top // [] | .[]] | group_by([.where, .tool])
                   | map({where: .[0].where, tool: .[0].tool, ms_per_run: (([.[].ms] | add) / $nr | floor)}) | sort_by(-.ms_per_run) | .[:15]),
           lanes: ([$runs[] | .lanes // [] | .[]] | group_by(.lane)
                   | map({lane: .[0].lane, avg: (([.[].ms] | add) / length | floor), max: ([.[].ms] | max),
                          skipped: ([.[] | select(.skip)] | length), runs: length}) | sort_by(-.avg))}
        | if $j == 1 then . else
          "RUNS \(.runs) (full \(.full), lane \(.lane)) total p50 \(.total.p50) ms p90 \(.total.p90) ms max \(.total.max) ms; lock wait max \(.wait.max) ms",
          (.phases[] | "PHASE \(.phase) avg \(.avg) ms p50 \(.p50) ms max \(.max) ms"),
          (.tools[] | "TOOL \(.tool) \(.calls_per_run) calls/run \(.ms_per_run) ms/run max \(.max) ms"),
          (.where[] | "WHERE \(.where) \(.tool) \(.ms_per_run) ms/run"),
          (.lanes[] | "LANE \(.lane) avg \(.avg) ms max \(.max) ms skipped \(.skipped)/\(.runs)")
          end' 2>&1)" || { printf 'TICKTIME UNREADABLE: %s\n' "$n" >&2; return 1; }
    if [ "$as_json" -eq 1 ]; then printf '%s\n' "$n"; else printf '%s\n' "$n" | jq -r '.'; fi
}

# over_budget [T0]: 0 once HERDR_GRAPH_TICK_BUDGET seconds (60, at least 1) passed since T0 (default:
# the start of this tick run, TICK_T0)
over_budget() { [ $((SECONDS - ${1:-${TICK_T0:-$SECONDS}})) -ge "$(tick_budget)" ]; }
# tick_tail DIR: TICK_TAIL_MS, the least time the steps after the lanes (closed lanes, spaces, streams,
# land, the second build, view.json, the events) took in the last 3 full runs of the folder
# (ticktime.jsonl), else 0, and at most half the tick budget. The lane steps stop early by that much,
# so the lock ends within the budget
tick_tail() {
    TICK_TAIL_MS=0
    [ -s "$1/ticktime.jsonl" ] || return 0
    TICK_TAIL_MS="$(tail -n 50 "$1/ticktime.jsonl" 2>/dev/null | command jq -s '[.[] | objects | select(.scope == "full") | (.phases // {})
        | [.closed, .closed_keep, .spaces, .streams, .land, .rebuild, .view, .recorded, .notify] | map(numbers) | add // 0] | .[-3:]
        | if length == 0 then 0 else min | floor end' 2>/dev/null)"
    case "$TICK_TAIL_MS" in '' | *[!0-9]*) TICK_TAIL_MS=0 ;; esac
    # at most half the budget: a few slow tails never cut the first lane step to 5 s or hold every
    # other lane back run after run
    [ "$TICK_TAIL_MS" -le $(($(tick_budget) * 500)) ] || TICK_TAIL_MS=$(($(tick_budget) * 500))
}
# over_budget_tail: over_budget, with the time the steps after the lanes need (tick_tail) kept
over_budget_tail() { [ $((SECONDS - ${TICK_T0:-$SECONDS} + (${TICK_TAIL_MS:-0} + 999) / 1000)) -ge "$(tick_budget)" ]; }
# tick_rounds: the most rounds one tick process runs in a lane folder (HERDR_GRAPH_TICK_ROUNDS, 2: its
# own and one extra for the requests made during it)
tick_rounds() { case "${HERDR_GRAPH_TICK_ROUNDS:-2}" in '' | *[!0-9]* | 0) echo 2 ;; *) echo "${HERDR_GRAPH_TICK_ROUNDS:-2}" ;; esac; }
tick_budget() { echo "$(( ${HERDR_GRAPH_TICK_BUDGET:-60} > 0 ? ${HERDR_GRAPH_TICK_BUDGET:-60} : 1 ))"; }

# A tick's temporary files (.tick-out.*, .lane-tick.*) go when the tick ends, also on a signal: an
# EXIT trap (only when the process has none of its own) removes the ones it made and stops a lane
# step still running. A tick killed with SIGKILL runs no trap: every tick removes such files older
# than 1 h (tick_sweep).
TICK_TMPS="" TICK_STEP=""
tick_tmp() { TICK_TMPS="$TICK_TMPS$1"$'\n'; }
tick_tmp_clean() {
    local f p
    for p in $TICK_STEP; do kill_tree "$p"; done
    while IFS= read -r f; do [ -z "$f" ] || rm -f "$f" "$f.late" "$f.lines"; done <<<"$TICK_TMPS"
    # a tick stopped while it holds a lock (its time limit, a signal) frees it: the next tick need not
    # wait for the stale rule
    while IFS= read -r f; do
        [ -n "$f" ] && [ "$(cat "$f/.tick/pid" 2>/dev/null)" = "$$" ] || continue
        rm -f "$f/.tick/ident" "$f/.tick/pid"
        lock_rmdir "$f/.tick"
    done <<<"${TICK_HELD:-}"
    return 0
}
tick_trap() {
    [ -z "${TICK_TRAPPED:-}" ] || return 0
    TICK_TRAPPED=1
    [ -z "$(trap -p EXIT)" ] || return 0
    trap 'tick_tmp_clean' EXIT
    [ -n "$(trap -p TERM)" ] || trap 'exit 143' TERM
    [ -n "$(trap -p HUP)" ] || trap 'exit 129' HUP
    [ -n "$(trap -p INT)" ] || trap 'exit 130' INT
}
tick_sweep() { # dir
    find "$1" -maxdepth 1 -type f \( -name '.tick-out.*' -o -name '.tick-replay.*' -o -name '.lane-tick.*' -o -name '.tick-calls.*' -o -name '.start-out.*' \) -mmin +60 -exec rm -f {} + 2>/dev/null
    [ ! -d "$1/.tick-skip" ] || { skip_forget "$1"; find "$1/.tick-skip" -type f \( -name '*.tick.*' -o -name '*.pr.*' -o -name '*.prune.*' \) -mmin +60 -exec rm -f {} + 2>/dev/null; }
    return 0
}

tick_repo() { # repo dir
    local r="$1" d="$2" f x all lanes left="" acted=0 out ticked="" lt ln lj
    tick_trap
    tt_start "$d"
    [ -n "$lane" ] || idle_begin "$d"
    tick_sweep "$d"
    out="$(mktemp "$d/.tick-out.XXXXXX" 2>/dev/null)" || out=/dev/stdout
    [ "$out" = /dev/stdout ] || tick_tmp "$out"
    # one herdr agent list for the run: the view, the lane steps and the processes they start read it
    # (agent_list_memo, src/herdr.sh); a herdr call that may change the agents empties it
    # (a start job empties it too, by its name: start_memos_drop)
    if HERDR_GRAPH_AGENT_LIST_MEMO="$(mktemp "$d/.tick-out.agents.XXXXXX" 2>/dev/null)"; then
        export HERDR_GRAPH_AGENT_LIST_MEMO
        tick_tmp "$HERDR_GRAPH_AGENT_LIST_MEMO"
    else
        unset HERDR_GRAPH_AGENT_LIST_MEMO
    fi
    # what the last tick saw: a lane whose inputs did not change is skipped (src/tickskip.sh)
    skip_init "$d"
    # what this pass shows: only the lines the reader has not seen yet. A repeated lane goes to the run's
    # replay file, and the run names those lanes in one SAME line at its end (tick_unchanged_line); --full
    # or HERDR_GRAPH_TICK_FULL=1 prints them again. A lane-scoped run prints its lane whole: it answers a
    # question about that one lane. The replayed lines still reach notify.sh (its DO lines are kept while
    # the tick says them), so they go to the replay file rather than to /dev/null.
    TICK_QUIET=0 TICK_UNCHANGED="" TICK_REPLAY="" TICK_REPLAY_TO=/dev/null
    if [ "${TICK_LINES:-changed}" = changed ] && [ -z "$lane" ] && [ "${TICK_READ:-1}" -eq 1 ]; then
        TICK_QUIET=1
        TICK_REPLAY="$(mktemp "$d/.tick-replay.XXXXXX" 2>/dev/null)" || TICK_REPLAY=""
        [ -z "$TICK_REPLAY" ] || { tick_tmp "$TICK_REPLAY"; TICK_REPLAY_TO="$TICK_REPLAY"; }
    fi
    # each session's orchestrator, read once for every lane_session of this run (src/afk.sh)
    lane_session_cache
    stuck_lim
    # the budget counts from the run's start (tick): the steps before and after the lanes, and the
    # repositories and runs before this one, take their share
    : "${TICK_T0:=$SECONDS}"
    {
        # the closed lanes the closed-lane cache holds unchanged, read once for the run's later steps (tick_same)
        TICK_SAME_D="" TICK_SAME=""
        if [ -z "$lane" ]; then TICK_SAME="$(view_cache_same "$d" spaces)"; TICK_SAME_D="$d"; fi
        tt_mark sweep migrate
        migrate_dir "$d" "$r" >/dev/null
        tt_mark migrate resources
        old_resources "$r" "$d"
        tt_mark resources monitors
        # a session monitor's watched set follows the lanes as they open and close (session-monitor.sh)
        if compgen -G "$d/monitor-session-*.yaml" >/dev/null || compgen -G "$d/session-monitor-*.yaml" >/dev/null; then bash "$HERE/session-monitor.sh" sync --repo "$r" >/dev/null 2>&1 || true; fi
        MOVED=0 RECORDED=""
        # the lines of the start jobs that ended since the last tick (src/startjob.sh)
        start_take "$d"
        tt_mark monitors gh_cache
        # the pull request facts from the cache (ghfacts.sh): no gh call, so every tick reads them
        gh_cache_load "$r"
        skip_key_gh
        # the queue order once: a pull request fact changes no priority, queued_at or created
        all="$(ordered "$d")"
        tt_mark gh_cache own_pr
        while IFS= read -r f; do
            [ -n "$f" ] && [ -f "$f" ] && own_pr_step "$r" "$f"
        done <<<"$all"
        tt_mark own_pr build
        build "$r"
        skip_key_view
        tt_mark build lanes
        # a time budget per run: the next run, which the again flag starts, takes only the lanes it left
        # (only a full run reads and takes .tick-next: a lane-scoped run never deletes it). A run
        # that widened for a full request (tick: $widened, its own lane, on that round only) also
        # takes its own lane, whose request its tick_run consumed; .tick-next still shrinks run
        # by run, so a chain of runs past the budget ends
        lanes="$all"
        if [ -z "$lane" ]; then
            if [ -s "$d/.tick-next" ]; then
                lanes="$(grep -Fx -f "$d/.tick-next" ${widened:+-e "$d/$widened.yaml"} <<<"$lanes")" || lanes="$all"
            fi
            rm -f "$d/.tick-next"
        fi
        # at least one lane each run, so the runs always end
        acted=0
        tick_tail "$d"
        while IFS= read -r f; do
            [ -n "$f" ] && [ -f "$f" ] || continue
            # a lane whose inputs did not change: its last run's lines again, no budget spent
            tt_ms; lt=$TT_MS
            ln="${f##*/}"; ln="${ln%.yaml}"
            SKIP_LAST_KEY=""
            if lane_skip "$f"; then ticked="$ticked$ln"$'\n'; tt_ms; tt_lane "$ln" $((TT_MS - lt)) 1; continue; fi
            # the lane has a state (jq -e .state): lane_fields reads it, and lane_tick reads the same text again
            lj="$(read_json "$f" 2>/dev/null)" || lj=""
            lane_fields "$lj"
            [ -n "$LF_STATE" ] || jq -e '.state' >/dev/null 2>&1 <<<"$lj" || continue
            if [ "$acted" -gt 0 ] && over_budget_tail; then left="$left$f"$'\n'; continue; fi
            acted=1
            ticked="$ticked$ln"$'\n'
            TT_WHERE="$ln"
            lane_tick "$r" "$d" "$f"
            # a hiding pass printed this lane's lines to its output, so the next one may hide their repeat.
            # Only it records: with --lane, --full or an unread run every lane shows again, and what nobody
            # read is never called seen. Nor when the budget left this lane for the next run: no one saw it
            if [ "${TICK_QUIET:-0}" -eq 1 ] && [ -n "${SKIP_LAST_KEY:-}" ]; then skip_shown "$ln.tick" "$SKIP_LAST_KEY"; fi
            tt_ms; tt_lane "$TT_WHERE" $((TT_MS - lt)) 0
            TT_WHERE=lanes
        done <<<"$lanes"
        if [ -n "$left" ]; then
            printf '%s' "$left" >"$d/.tick-next"
            # the lanes left are a full request: a lane-scoped holder or reader that takes the lock
            # next runs them, or hands them off, without its lane
            tick_defer "$d" "$lane"
            while IFS= read -r f; do [ -z "$f" ] || printf 'WAIT %s tick budget of %ss spent; next: the next run\n' "$(path_base "$f" .yaml)" "${HERDR_GRAPH_TICK_BUDGET:-60}"; done <<<"$left"
        fi
        tt_mark lanes closed
        while IFS= read -r f; do
            [ -n "$f" ] && [ -f "$f" ] || continue
            reconcile "$r" "$d" "$f" 1
        done < <(closed_unsettled "$d")
        tt_mark closed closed_keep
        closed_keep_step "$r" "$d"
        tt_mark closed_keep standup_archive
        standup_archive_step "$r" "$d"
        tt_mark standup_archive spaces
        sweep_spaces "$d"
        tt_mark spaces streams
        # the monitors' data streams: repair, age, eviction to the lane budget, closed lanes after
        # their grace; inside the tick budget, a busy lane at the next tick (src/stream.sh)
        stream_retention "$d" 2>/dev/null || true
        tt_mark streams land
        [ "$no_gh" -eq 1 ] || land "$r" "$d"
        tt_mark land rebuild
        [ "$MOVED" -eq 0 ] || build "$r"
        tt_mark rebuild view
        write_view "$d" "$r"
        tt_mark view recorded
        # one event for each lane the engine recorded a node of (auto_record), now that the lane files
        # and view.json are written: the event holds until the lane is written again
        for x in $RECORDED; do
            bash "$HERE/notify.sh" recorded --repo "$r" --lane "${x%%:*}" --node "$(cut -d: -f2 <<<"$x")" --reason "$(cut -s -d: -f3 <<<"$x")" >/dev/null 2>&1 || true
        done
        tt_mark recorded notify
        tick_unchanged_line
    } >"$out"
    [ -z "${HERDR_GRAPH_AGENT_LIST_MEMO:-}" ] || rm -f "$HERDR_GRAPH_AGENT_LIST_MEMO"
    unset HERDR_GRAPH_AGENT_LIST_MEMO
    [ -n "$lane" ] || idle_end "$d"
    if [ "$out" = /dev/stdout ]; then tt_write "$d"; return 0; fi
    cat "$out"
    # every DO line wakes the orchestrator: one event per lane and action (notify.sh do), kept while the
    # tick says it again and dropped once it does not; a lane this run ticked with no DO line clears its
    # own. In a pass that prints only what changed, the skipped lanes' DO lines come from the run's
    # replay file, so an action the engine still waits for is said on every tick, printed or not
    { tick_do_lines "$out" ${TICK_REPLAY:+"$TICK_REPLAY"}
      printf '%s' "$ticked" | awk 'NF { print $0 "\t" }'; } |
        bash "$HERE/notify.sh" "do" --repo "$r" >/dev/null 2>&1 || true
    rm -f "$out" ${TICK_REPLAY:+"$TICK_REPLAY"}
    tt_mark notify
    tt_write "$d"
}

# closed_keep_step REPO DIR: with closed-keep a number N for the repository (src/afk.sh closedkeep_state,
# the same two files for every session), its closed lanes past the N newest are cleared (lane.sh
# clear-closed --keep N, after this tick's closes). A failure warns and the tick goes on.
closed_keep_step() {
    local r="$1" d="$2" kv v from n out
    kv="$(closedkeep_state "$r")"
    v="${kv%%$'\t'*}" from="${kv#*$'\t'}"
    [ "$v" != all ] || return 0
    n="$(find "$d/closed" -maxdepth 1 -name '*.yaml' 2>/dev/null | wc -l | tr -d ' ')"
    [ "${n:-0}" -gt "$v" ] || return 0
    local rc=0 cl
    out="$(lane_sh clear-closed --repo "$r" --keep "$v" --reason "cleared by closed-keep $v (from $from)" 2>&1)" || rc=$?
    # "CLEARED <root> <lane> <file>": the lane is the word after the root, which may hold spaces; the
    # root reaches awk through the environment (awk -v would read its backslashes as escapes). A run
    # that cleared some lanes and failed on others reports both
    cl="$(printf '%s\n' "$out" | P="CLEARED $r " awk -v v="$v" -v f="$from" 'index($0, ENVIRON["P"]) == 1 { rest = substr($0, length(ENVIRON["P"]) + 1); sub(/ .*/, "", rest); print "CLEARED " rest " (closed-keep " v ", from " f ")" }')"
    if [ -n "$cl" ]; then printf '%s\n' "$cl"; MOVED=1; fi
    [ "$rc" -eq 0 ] || printf 'WARN closed-keep: %s\n' "$(printf '%s\n' "$out" | grep -v '^REPO \|^TOTAL ' | tail -1)"
}

# tick_do_lines FILE...: each DO line of these files as notify.sh "do" wants it: LANE TAB ACTION. The
# run's own lines, and, in a pass that prints only what changed, the replayed lines of the skipped lanes
# (TICK_REPLAY), which the reader does not see again but notify.sh must still hear
tick_do_lines() {
    local f
    for f in "$@"; do
        [ -n "$f" ] && [ -s "$f" ] || continue
        awk '/^DO [^ ]+ / { a = $0; sub(/^DO [^ ]+ /, "", a); sub(/; why: .*$/, "", a); print $2 "\t" a }' "$f"
    done
}

# tick_unchanged_line: the footer of a pass that prints only what changed (tick_repo's TICK_QUIET): the
# lanes whose skipped step had lines that went with the skip, so the reader learns they were looked at
# and stayed. At most 12 names: a checkout with hundreds of settled lanes prints one short line. --full
# or HERDR_GRAPH_TICK_FULL=1 shows each of them again. Builtins only: it runs on every full tick.
tick_unchanged_line() {
    local n=0 i=0 x list="" plural=s
    [ "${TICK_QUIET:-0}" -eq 1 ] && [ -n "$TICK_UNCHANGED" ] || return 0
    while IFS= read -r x; do
        [ -n "$x" ] || continue
        n=$((n + 1))
        [ "$i" -lt 12 ] || continue
        i=$((i + 1))
        list="$list${list:+ }$x"
    done <<<"$TICK_UNCHANGED"
    [ "$n" -le "$i" ] || list="$list (+$((n - i)) more)"
    [ "$n" -eq 1 ] && plural=""
    printf 'SAME %s lane%s unchanged since their last tick: %s (--full prints their lines)\n' \
        "$n" "$plural" "$list"
}

# lane_skip FILE: 0 when the lane's tick step may be skipped (src/tickskip.sh): its last run's lines
# are printed again. In a pass that shows only what changed (tick_repo's TICK_QUIET) lines the reader has
# already seen do not come back: they go to the run's replay file, for notify.sh, and the lane is named
# in the run's SAME line (tick_unchanged_line). Lines no earlier pass showed a reader are shown (skip_seen),
# and a lane with a DO or an ASK line is always shown (skip_acts)
lane_skip() {
    local n="${1##*/}" k=""
    n="${n%.yaml}"
    [ "${SKIP_MAX:-0}" -gt 0 ] && [ "${SKIP_SAME:-0}" -eq 1 ] && [ -n "$SKIP_G" ] || return 1
    skip_settled "$1" || return 1
    skip_key_lane "$n"
    # a queued lane whose start condition reads outside its own view entry (start_queued: slot, the
    # count of every live agent; merged:LANE and done:LANE, another lane's file) is never skipped;
    # user changes only by its own lane file, which the key holds
    case "$SKIP_L" in "$SKIP_GH.lane."*) case "$VE" in *'"start":{"after":"user"'*) ;; *'"start":{"after":'*) return 1 ;; esac ;; esac
    k="$SKIP_L.$(skip_sum "$1")"
    # the key of this step: when the step itself runs and prints, tick_repo marks those lines shown with it
    SKIP_LAST_KEY="$k"
    if [ "${TICK_QUIET:-0}" -eq 1 ]; then
        # these exact lines reached a reader already: they go to the run's replay file, and the lane is
        # named in the SAME line at the end of the pass. Not a lane with a DO or an ASK line (skip_acts):
        # the reader may not have done it yet, so it prints again
        if skip_seen "$n.tick" "$k" && ! skip_acts "$n.tick" && skip_hit "$n.tick" "$k" >>"${TICK_REPLAY_TO:-/dev/null}"; then
            TICK_UNCHANGED="$TICK_UNCHANGED$n"$'\n'
            return 0
        fi
        # these lines still skip the work: the entry holds them, and they go to the reader now
        if skip_hit "$n.tick" "$k"; then skip_shown "$n.tick" "$k"; return 0; fi
        return 1
    fi
    # a pass that prints every lane (with --lane, --full, or one whose lines go unread) shows these lines
    # now and records nothing: only a hiding pass may say what a reader has seen
    skip_hit "$n.tick" "$k" && return 0
    return 1
}

# own_pr_step REPO FILE: own_pr, skipped while the lane file, the GitHub facts cache and every watched
# file are what they were at its last run that wrote nothing (src/tickskip.sh)
own_pr_step() {
    local f="$2" n k pre o text
    n="${f##*/}" n="${n%.yaml}"
    if [ "${SKIP_MAX:-0}" -le 0 ] || [ -z "$SKIP_GH" ]; then own_pr "$@"; return 0; fi
    pre="$(skip_sum "$f")"
    k="$SKIP_GH.$pre"
    skip_text "$f"; text="$SKIP_TEXT"
    # a pass that shows only what changed hides the lines a reader has seen (own_pr prints none today; a
    # helper's line would else come back on every tick): they go to the run's replay file, unseen by it
    if [ "${TICK_QUIET:-0}" -eq 1 ]; then
        if skip_seen "$n.pr" "$k" && skip_hit "$n.pr" "$k" >>"${TICK_REPLAY_TO:-/dev/null}"; then return 0; fi
        if skip_hit "$n.pr" "$k"; then skip_shown "$n.pr" "$k"; return 0; fi
    elif skip_hit "$n.pr" "$k"; then
        return 0
    fi
    o="$(mktemp "${2%/*}/.lane-tick.XXXXXX" 2>/dev/null)" || { own_pr "$@"; return 0; }
    tick_tmp "$o"
    own_pr "$@" >"$o"
    # its lines (cat, with the shell's read): a hiding pass printed them, so the next one may hide their
    # repeat; a pass that shows every lane records nothing
    skip_text "$o"; printf '%s' "$SKIP_TEXT"
    [ "${TICK_QUIET:-0}" -eq 1 ] && skip_shown "$n.pr" "$k"
    skip_text "$f"
    if [ "$SKIP_TEXT" = "$text" ]; then skip_store "$n.pr" "$k" "$o"; else skip_drop "$n.pr"; fi
    rm -f "$o"
}

# prune_step REPO FILE LANE SESSION: prune.sh for the lane, only when it can dispose of an agent:
# - the lane owns a live agent (in its recorded pane) that is idle or done, the only kind it disposes of;
# - and its inputs changed since its last run that printed nothing: the lane file, its owned agents'
#   live states, the session file and this pane (<lane folder>/.tick-skip/<lane>.prune keeps that
#   run's key and time; at most HERDR_GRAPH_TICK_SKIP_MAX seconds old, 300; 0 turns it off).
# Else prune.sh would print nothing, and no process starts. A read that fails runs prune.sh as before.
prune_step() {
    local r="$1" f="$2" n="$3" sess="$4" lj list live="" key="" e k t out
    if lj="$(read_json "$f" 2>/dev/null)" && list="$(agent_list_memo 2>/dev/null)" &&
        live="$(printf '%s' "$list" | jq -c --slurpfile f <(printf '%s' "$lj") '(.result.agents // []) as $a
            | [($f[0].owned // [])[] | select(.kind == "agent" and .status == "owned") | . as $o
               | ($a | map(select(.name == $o.name and (.pane_id // "") == ($o.pane // ""))) | .[0]) as $x
               | select($x != null) | [$o.n, $o.name, ($x.agent_status // "unknown")]]' 2>/dev/null)" && [ -n "$live" ]; then
        jq -e 'any(.[]; .[2] | IN("idle", "done"))' >/dev/null 2>&1 <<<"$live" || return 0
        if [ "${SKIP_MAX:-0}" -gt 0 ] && [ -n "${SKIP_DIR:-}" ]; then
            key="$( { printf '%s\n%s\n%s\n' "$lj" "$live" "${HERDR_PANE_ID:-}"; cat "$(session_dir)/$sess.yaml" 2>/dev/null; } | cksum_dot)"
            e="$SKIP_DIR/$n.prune" k="" t=""
            { read -r k && read -r t; } 2>/dev/null <"$e"
            case "$t" in '' | *[!0-9]*) t=0 ;; esac
            [ "$k" != "$key" ] || [ $((SKIP_NOW - t)) -ge "$SKIP_MAX" ] || return 0
        fi
    fi
    out="$(bash "$HERE/prune.sh" --repo "$r" --lane "$n" --session "$sess" 2>/dev/null)"
    if [ -n "$out" ]; then
        printf '%s\n' "$out" | sed -n 's/^PRUNED \([^ ]*\) /DID \1 pruned /p; s/^NOT PRUNED \([^ ]*\) /WAIT \1 not pruned: /p'
        [ -z "$key" ] || rm -f "$SKIP_DIR/$n.prune"
    elif [ -n "$key" ]; then
        printf '%s\n%s\n' "$key" "$SKIP_NOW" >"$SKIP_DIR/$n.prune.$$" 2>/dev/null && mv -f "$SKIP_DIR/$n.prune.$$" "$SKIP_DIR/$n.prune" 2>/dev/null
        rm -f "$SKIP_DIR/$n.prune.$$"
    fi
    return 0
}

# lane_tick REPO DIR FILE: one open lane's reconcile, so that the engine never stops for a lane: it
# runs in a subshell (an error in it ends that lane's step, never the tick) for at most
# HERDR_GRAPH_LANE_BUDGET seconds (45); past it the step and what it started are stopped, and a DO
# line (an event, notify.sh do) says why. The next lanes go on in the same tick either way.
lane_tick() {
    local r="$1" d="$2" f="$3" n o rc pid dog lim pre line lines moved marked still rec recs text
    n="$(path_base "$f" .yaml)"
    lim="${HERDR_GRAPH_LANE_BUDGET:-45}"
    case "$lim" in '' | *[!0-9]* | 0) lim=45 ;; esac
    # and never past the run's tick budget, less the time kept for the steps after the lanes (at least
    # 5 s, so the run's first lane makes progress)
    pre=$(($(tick_budget) - (SECONDS - ${TICK_T0:-$SECONDS}) - (${TICK_TAIL_MS:-0} + 999) / 1000))
    [ "$pre" -ge 5 ] || pre=5
    [ "$lim" -le "$pre" ] || lim=$pre
    o="$(mktemp "$d/.lane-tick.XXXXXX" 2>/dev/null)" || { reconcile "$r" "$d" "$f" 0; return 0; }
    tick_tmp "$o"
    [ ! -e "$o.late" ] || rm -f "$o.late"
    pre="$(skip_sum "$f")"
    skip_text "$f"; text="$SKIP_TEXT"
    # the key of the lane's own view entry, before the step (src/tickskip.sh)
    skip_key_lane "$n"
    # the step's own MOVED and RECORDED come back through its output: a subshell keeps none of them
    # shellcheck disable=SC2030
    ( MOVED=0 RECORDED=""
      reconcile "$r" "$d" "$f" 0
      printf '\037MOVED %s\n\037RECORDED %s\n' "$MOVED" "$RECORDED" ) >"$o" &
    pid=$!
    # late only when the sleep ran out: kill_tree stops the sleep before the watchdog itself, and a
    # loaded machine can run the watchdog's next command between the two. Its stderr goes nowhere:
    # there bash reports the stopped sleep ("Terminated"), which would land in the tick's output
    # It is stopped with TERM, whose trap stops its sleep: no pgrep (kill_tree) for a step that ends in
    # time; a TERM before the sleep has a pid leaves a sleep that ends by itself
    ( s=""; trap 'kill "$s" 2>/dev/null; exit 0' TERM; sleep "$lim" & s=$!; wait "$s" && { : >"$o.late"; kill_tree "$pid"; } ) 2>/dev/null &
    dog=$!
    TICK_STEP="$pid $dog"
    wait "$pid"; rc=$?
    kill "$dog" 2>/dev/null
    wait "$dog" 2>/dev/null
    TICK_STEP=""
    # the step's output in one pass of builtins (before: grep, cat, cut and tr, a dozen processes a
    # lane): its lines, whether it moved, what it recorded
    lines="" moved=0 marked=0 still=0 rec="" recs=""
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            ($'\037'*)
                case "$line" in
                    ($'\037MOVED 1'*) moved=1 marked=1 ;;
                    ($'\037MOVED 0'*) still=1 marked=1 ;;
                    ($'\037MOVED'*) marked=1 ;;
                    ($'\037RECORDED '*) rec="$rec${recs:+$'\n'}${line#$'\037RECORDED '}" recs=1 ;;
                esac ;;
            (*) lines="$lines$line"$'\n' ;;
        esac
    done <"$o"
    printf '%s' "$lines"
    [ "$moved" -eq 0 ] || MOVED=1
    # the text of $(grep | cut): its last newlines dropped
    while [ "${rec%$'\n'}" != "$rec" ]; do rec="${rec%$'\n'}"; done
    # shellcheck disable=SC2031
    RECORDED="$RECORDED $rec"
    if [ -f "$o.late" ]; then
        printf 'DO %s look; why: its tick step ran past the lane budget of %ss and was stopped; the other lanes went on (engine.sh why --lane %s)\n' "$n" "$lim" "$n"
        MOVED=1
    elif [ "$marked" -eq 0 ]; then
        printf 'DO %s look; why: its tick step failed (exit %s); the other lanes went on (engine.sh why --lane %s)\n' "$n" "$rc" "$n"
    fi
    # a step that moved nothing, recorded nothing, ended in time and left its lane file as it was:
    # the next tick may print its lines again while nothing it reads changes (src/tickskip.sh)
    if [ ! -f "$o.late" ] && [ "$still" -eq 1 ] && [ -z "${rec//[ $'\n']/}" ] &&
        { skip_text "$f"; [ "$SKIP_TEXT" = "$text" ]; }; then
        printf '%s' "$lines" >"$o.lines"
        skip_store "$n.tick" "$SKIP_L.$pre" "$o.lines"
    else
        skip_drop "$n.tick"
    fi
    rm -f "$o" "$o.late" "$o.lines"
}

# E.9 The timer, one process per user: a tick every HERDR_GRAPH_TICK_EVERY seconds (60). It ends
# when `herdr agent list` fails 3 times in a row, after 30 min with no open lane, or on loop.stop
# (engine.sh loop --stop). One loop per user by the lock folder loop.lock (mkdir, its pid inside; the
# stale rule of lock_reap), never by a read of the pid file: under fork pressure a failed read
# looked like "not running" and started one more loop each time. --ensure starts one only when the
# lock is free or stale; when it cannot tell (any error), it starts none.

# loop_unlock STATE: release loop.lock when this process holds it
loop_unlock() {
    local p=""
    { read -r p <"$1/loop.lock/pid"; } 2>/dev/null
    [ "$p" != "$$" ] || { rm -f "$1/loop.lock/ident" "$1/loop.lock/pid"; lock_rmdir "$1/loop.lock"; }
}

# loop_lock STATE: 0 when this process now holds loop.lock (taken, or taken over from a dead owner)
loop_lock() {
    local l="$1/loop.lock"
    if ! lock_mkdir "$l"; then
        lock_reap "$l" && lock_mkdir "$l" || return 1
    fi
    if ! lock_pid_write "$l"; then rm -rf "${l:?}"; return 1; fi
}

# The copies of the plugin (src/copies.sh): every tick and loop records its own folder (copies_note).
# copies_note: record this copy's scripts folder in the state folder's `copies`, once (never a
# linked worktree's)
copies_note() {
    local f="$LOOP_STATE_DIR/copies" l
    ! copy_linked "$HERE" || return 0
    [ -d "$LOOP_STATE_DIR" ] || mkdir -p "$LOOP_STATE_DIR" 2>/dev/null || return 0
    if [ -f "$f" ]; then
        while IFS= read -r l; do [ "$l" != "$HERE" ] || return 0; done <"$f"
    fi
    printf '%s\n' "$HERE" >>"$f" 2>/dev/null
    return 0
}

# loop_log TEXT: one time-stamped line in the timer's log
loop_log() {
    printf '%s loop: %s\n' "$(now 2>/dev/null)" "$1" >>"$LOOP_STATE_DIR/loop.log" 2>/dev/null
    log_trim "$LOOP_STATE_DIR/loop.log"
}

# loop_start SCRIPTS-DIR WHO: start a loop of that copy in the background; WHO goes to its start line
loop_start() {
    (env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EPIC_UNDO HERDR_GRAPH_LOOP_STARTER="$2" bash "$1/engine.sh" loop </dev/null >/dev/null 2>&1 &)
}

# loop_exit_log RC: the EXIT trap's line in loop.log: why the loop ends (LOOP_WHY, set where it
# breaks, hands over or takes a signal; else its exit status) and its parent, so no loop ends silently
loop_exit_log() {
    loop_log "loop pid $$ ends: ${LOOP_WHY:-exit status $1}; parent pid $PPID ($(ps -o args= -p "$PPID" 2>/dev/null | cut -c1-200))"
}

# loop_lanes_open: 0 when a repository has an open lane: its view.json lists a lane not closed, or
# its lane folder holds a lane file (a closed lane's file moves to closed/). The files count too:
# a view.json written as [] made the loop count every tick idle and end after 30 min (F25).
loop_lanes_open() {
    local r d f
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        for f in "$d"/*.yaml; do [ ! -f "$f" ] || return 0; done
        [ -z "$(printf '%s\n' "$r" | view_read | jq -r '.[] | select(.section != "closed") | .lane' 2>/dev/null)" ] || return 0
    done < <(lane_repos)
    return 1
}

# loop_end PIDFILE: this loop ends: its pid file and test mark go (the EXIT trap frees loop.lock)
loop_end() {
    [ "$(cat "$1" 2>/dev/null)" != "$$" ] || rm -f "$1"
    [ -z "${LOOP_MARK:-}" ] || rm -f "$LOOP_MARK"
}

# loop_restart PIDFILE [SCRIPTS-DIR]: the loop hands over to the newest copy known (loop_newest; the
# copy named in loop.restart, or given, wins a tie) and ends, so a loop never keeps running old code.
# self-update.sh and a newer copy's --ensure ask for it (loop.restart, with the asking copy's scripts
# folder in it). With no copy left (its own was removed), the loop ends and frees loop.lock: the next
# loop --ensure starts one.
loop_restart() {
    local pidf="$1" want="${2:-}" s
    if [ -z "$want" ] && [ -f "$LOOP_STATE_DIR/loop.restart" ]; then { read -r want <"$LOOP_STATE_DIR/loop.restart"; } 2>/dev/null; fi
    rm -f "$LOOP_STATE_DIR/loop.restart"
    s="$(loop_newest ${want:+"$want"})"
    # no other copy to run, but its own is still there (a linked worktree's loop): it starts again
    [ -n "$s" ] || [ ! -f "$HERE/engine.sh" ] || s="$HERE"
    loop_end "$pidf"
    LOOP_WHY="hand over to ${s:-no copy}"
    loop_unlock "$LOOP_STATE_DIR"
    if [ -z "$s" ]; then
        loop_log "its copy is gone ($HERE) and no other copy is known; the loop ends (the next loop --ensure starts one)"
        return 0
    fi
    [ -f "$HERE/engine.sh" ] || loop_log "its copy is gone ($HERE); hand over to $s"
    loop_start "$s" "loop restart from $HERE"
}

# loop_owner_ok: 0 while this loop's copy is still the one to run: its engine.sh is there and, at most
# every HERDR_GRAPH_LOOP_OWNER_EVERY seconds (300), no known copy is newer. Else LOOP_HANDOVER names
# the copy to hand over to (empty: none; the loop ends).
loop_owner_ok() {
    local t
    LOOP_HANDOVER=""
    [ -f "$HERE/engine.sh" ] || return 1
    [ "$SECONDS" -ge "${LOOP_OWNER_NEXT:-0}" ] || return 0
    LOOP_OWNER_NEXT=$((SECONDS + LOOP_OWNER_EVERY))
    t="$(loop_newest)"
    if [ -n "$t" ] && [ "$t" != "$HERE" ] && copy_linked "$HERE"; then
        loop_log "it runs from a linked worktree ($HERE); hand over to $t"
        LOOP_HANDOVER="$t"
        return 1
    fi
    if [ -n "$t" ] && [ "$t" != "$HERE" ] && copy_installed "$t" && ! copy_installed "$HERE"; then
        loop_log "it runs from a copy Herdr did not install ($HERE); hand over to $t"
        LOOP_HANDOVER="$t"
        return 1
    fi
    if [ -n "$t" ] && [ "$t" != "$HERE" ] && copy_newer "$t" "$(copy_version "$t")" "$HERE" "$LOOP_V"; then
        loop_log "a newer copy is known ($t, version $(copy_version "$t")); hand over"
        LOOP_HANDOVER="$t"
        return 1
    fi
    return 0
}

# loop_handover_ask: a tick of a newer copy than the running loop's (loop.version) asks the loop to
# hand over (loop.restart with this copy's scripts folder): builtins and one jq
loop_handover_ask() {
    local lv="" mine code=""
    ! copy_linked "$HERE" || return 0
    # a loop that runs from a linked worktree hands over to any allowed copy
    { read -r code <"$LOOP_STATE_DIR/loop.code"; } 2>/dev/null
    if [ -n "$code" ] && [ "$code" != "$HERE" ] && [ ! -e "$LOOP_STATE_DIR/loop.restart" ] && copy_linked "$code"; then
        printf "%s\n" "$HERE" >"$LOOP_STATE_DIR/loop.restart" 2>/dev/null
        return 0
    fi
    # a copy Herdr did not install never asks a loop of an installed Herdr copy to hand over (F30)
    if [ -n "$code" ] && copy_installed "$code" && ! copy_installed "$HERE"; then return 0; fi
    { read -r lv <"$LOOP_STATE_DIR/loop.version"; } 2>/dev/null
    [ -n "$lv" ] && [ ! -e "$LOOP_STATE_DIR/loop.restart" ] || return 0
    mine="$(copy_version "$HERE")"
    # at an equal version the later commit asks (copy_newer); the loop's own copy never asks
    [ "$code" != "$HERE" ] || return 0
    if [ -n "$code" ]; then copy_newer "$HERE" "$mine" "$code" "$lv" || return 0; else [ -n "$mine" ] && version_gt "$mine" "$lv" || return 0; fi
    printf '%s\n' "$HERE" >"$LOOP_STATE_DIR/loop.restart" 2>/dev/null
    return 0
}

# loop_gone PIDFILE: a loop of a test run (HERDR_GRAPH_TEST_RUN, its scratch folder) whose scratch
# or state folder is gone: the run ended without stopping it (a signal, a timeout), so it ends too.
# A tick of the loop may write under that folder again (mkdir -p of its state) after the run removed
# it, so the loop's own mark file in it (LOOP_MARK, written at the loop's start) decides: a folder
# made again has no mark.
loop_gone() {
    [ -n "${HERDR_GRAPH_TEST_RUN:-}" ] || return 1
    [ ! -d "$HERDR_GRAPH_TEST_RUN" ] || [ ! -d "$(dirname "$1")" ] || { [ -n "${LOOP_MARK:-}" ] && [ ! -e "$LOOP_MARK" ]; } || return 1
    LOOP_WHY="its test run's folder is gone"
}

# loop_ensure_for_facts: the tick keeps the facts fetcher running. Only the loop fills the GitHub
# facts cache and it ends by itself, so a lane started later would wait on "no GitHub facts yet"
# for good: when the loop is dead and an open lane of these repositories has a pull request or a
# branch, start it (loop --ensure). HERDR_GRAPH_NO_LOOP_ENSURE=1 skips it.
loop_ensure_for_facts() {
    local r f
    [ "${HERDR_GRAPH_NO_LOOP_ENSURE:-0}" != 1 ] || return 0
    if loop_pid_live; then loop_handover_ask; return 0; fi
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        for f in "$(lane_dir "$r")"/*.yaml; do
            [ -f "$f" ] || continue
            [ -n "$(yq -r 'select(tag == "!!map") | select((.lane // "") != "" and (.state // "") != "closed") | (.pr // "") + (.branch // "")' "$f" 2>/dev/null)" ] || continue
            loop 1 >/dev/null
            return 0
        done
    done < <(repo_list)
}

# real_home: the user's home from the account database (getent, else dscl on macOS), never $HOME;
# HERDR_GRAPH_REAL_HOME stands in for it in a test
real_home() {
    local u h=""
    [ -z "${HERDR_GRAPH_REAL_HOME:-}" ] || { printf '%s\n' "$HERDR_GRAPH_REAL_HOME"; return 0; }
    u="$(id -un 2>/dev/null)" || return 0
    h="$(getent passwd "$u" 2>/dev/null | cut -d: -f6)"
    [ -n "$h" ] || h="$(dscl . -read "/Users/$u" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
    printf '%s\n' "$h"
}

# loop_limit NAME DEFAULT: a loop child's time limit in seconds, from the variable NAME (a whole number)
loop_limit() {
    local v
    eval "v=\"\${$1:-}\""
    case "$v" in '' | *[!0-9]* | 0) v="$2" ;; esac
    printf '%s\n' "$v"
}

# loop_tenths S: S seconds (whole, or with a decimal part) in tenths of a second, at least 1; builtins
loop_tenths() {
    local i="${1%%.*}" f=0
    case "$1" in *.*) f="${1#*.}" f="${f:0:1}" ;; esac
    case "$i" in '' | *[!0-9]*) i=0 ;; esac
    case "$f" in '' | *[!0-9]*) f=0 ;; esac
    i=$((10#$i * 10 + f))
    [ "$i" -ge 1 ] || i=1
    printf '%s\n' "$i"
}

# loop_ticked: a loop tick ended: its time by this loop's clock (LOOP_TICK_S) and in loop.tick-at
# (epoch s), which a loop that starts again reads
loop_ticked() {
    LOOP_TICK_S=$SECONDS
    date +%s >"$LOOP_STATE/loop.tick-at" 2>/dev/null
}

# loop_run LIMIT LABEL CMD...: run one child of the loop under a watchdog (run_limit: no timeout(1) on
# macOS); past LIMIT seconds it and its children are stopped, with one line in loop.log, and the loop
# goes on. 1 when it could not start (126: what bash and env give for a command they cannot fork or
# run; 127: its script is missing), so the loop starts no more children and backs off.
loop_run() {
    local lim="$1" label="$2" rc
    shift 2
    run_limit "$lim" "$@" >/dev/null 2>&1
    rc=$?
    [ "$rc" -ne 124 ] || loop_log "$label ran past $lim s and was stopped"
    [ "$rc" -ne 126 ] && [ "$rc" -ne 127 ]
}

# loop_backoff: the wait after a child could not start: 5 s, doubled each time up to 300 s, in steps
# that honour loop.stop; one line in loop.log when a back-off begins, not one per cycle
loop_backoff() {
    local w=0
    if [ "$LOOP_BACKOFF" -eq 0 ]; then
        LOOP_BACKOFF=5
        printf '%s loop: could not start a child (fork or exec failed); back off from 5 s up to 300 s\n' "$(now 2>/dev/null)" >>"$LOOP_STATE/loop.log" 2>/dev/null
        log_trim "$LOOP_STATE/loop.log"
    else
        LOOP_BACKOFF=$((LOOP_BACKOFF * 2))
        [ "$LOOP_BACKOFF" -le 300 ] || LOOP_BACKOFF=300
    fi
    while [ "$w" -lt "$LOOP_BACKOFF" ] && [ ! -e "$LOOP_STATE/loop.stop" ]; do
        sleep 1
        w=$((w + 1))
    done
}

loop() {
    local pidf every fails=0 idle=0 ensure="$1" waited step rh costs_every costs_next=0 p="" target code tv
    local hlim glim tlim et wt gap skip=0 due=0 last="" now
    pidf="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/loop.pid"
    # a test's loop (a test run, or a stub herdr) never runs against the real home: a leaked one did,
    # with the stub herdr on PATH (item 27). Refused before anything is written.
    if [ -n "${HERDR_GRAPH_TEST_RUN:-}${HERDR_STUB_DIR:-}" ] && rh="$(real_home)" && [ -n "$rh" ]; then
        case "$pidf/" in "$rh"/*) die "LOOP REFUSED: a test run's engine.sh loop with the real home ($rh): set HOME and XDG_STATE_HOME to a scratch folder" 6 ;; esac
    fi
    LOOP_STATE="${pidf%/*}" LOOP_BACKOFF=0
    mkdir -p "$LOOP_STATE"
    if [ "$ensure" = start ]; then rm -f "$LOOP_STATE/loop.stop"; ensure=1; fi
    if [ "$ensure" = 1 ]; then
        if [ -e "$LOOP_STATE/loop.stop" ]; then echo "LOOP STOPPED: engine.sh loop --start starts it again"; return 0; fi
        copies_note
        # the newest copy known runs the loop, whichever copy asks (a checkout, Herdr's install, a
        # client's cache)
        target="$(loop_newest)"
        [ -n "$target" ] || target="$HERE"
        # a held lock, or one this check cannot read: no new loop. Only a free or stale lock starts one;
        # the new loop takes the lock itself, so of many concurrent callers one loop runs. A loop of an
        # older copy, or of a removed one, is asked to hand over (loop.restart with the newest copy).
        if [ -e "$LOOP_STATE/loop.lock" ] && ! lock_reap "$LOOP_STATE/loop.lock"; then
            { read -r p <"$LOOP_STATE/loop.lock/pid"; } 2>/dev/null
            code=""
            { read -r code <"$LOOP_STATE/loop.code"; } 2>/dev/null
            tv="$(copy_version "$target")"
            if [ -n "$code" ] && [ "$code" != "$target" ] && { [ ! -f "$code/engine.sh" ] || { copy_linked "$code" && ! copy_linked "$target"; } || { copy_installed "$target" && ! copy_installed "$code"; } || { [ -n "$tv" ] && copy_newer "$target" "$tv" "$code" "$(copy_version "$code")"; }; }; then
                printf '%s\n' "$target" >"$LOOP_STATE/loop.restart"
                echo "LOOP RUNNING ${p:-?}: asked it to hand over to $target (version $tv)"
                return 0
            fi
            echo "LOOP RUNNING ${p:-?}"
            return 0
        fi
        # a loop of an older copy takes no lock: its live pid in loop.pid (builtins, no fork)
        if [ ! -e "$LOOP_STATE/loop.lock" ] && { read -r p <"$pidf"; } 2>/dev/null && [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then
            echo "LOOP RUNNING $p"
            return 0
        fi
        loop_start "$target" "$(ps -o args= -p "$PPID" 2>/dev/null | cut -c1-200)"
        echo "LOOP STARTED"
        return 0
    fi
    [ ! -e "$LOOP_STATE/loop.stop" ] || { echo "LOOP STOPPED: engine.sh loop --start starts it again"; return 0; }
    loop_lock "$LOOP_STATE" || { echo "LOOP RUNNING"; return 0; }
    LOOP_WHY=""
    trap 'loop_exit_log $?; run_limit_stop; loop_unlock "$LOOP_STATE"' EXIT
    trap 'LOOP_WHY="signal HUP"; exit 129' HUP
    trap 'LOOP_WHY="signal INT"; exit 130' INT
    trap 'LOOP_WHY="signal TERM"; exit 143' TERM
    printf '%s\n' "$$" >"$pidf"
    # the timer's ticks are background work: they give way to the user's programs
    low_priority
    printf '%s\n' "$HERE" >"$LOOP_STATE/loop.code"
    LOOP_V="$(copy_version "$HERE")"
    printf '%s\n' "$LOOP_V" >"$LOOP_STATE/loop.version"
    copies_note
    loop_log "loop started from $HERE (version ${LOOP_V:-?}), pid $$; asked by: ${HERDR_GRAPH_LOOP_STARTER:-?}"
    unset HERDR_GRAPH_LOOP_STARTER
    LOOP_MARK=""
    if [ -n "${HERDR_GRAPH_TEST_RUN:-}" ] && [ -d "$HERDR_GRAPH_TEST_RUN" ] && : >"$HERDR_GRAPH_TEST_RUN/.engine-loop.$$" 2>/dev/null; then
        LOOP_MARK="$HERDR_GRAPH_TEST_RUN/.engine-loop.$$"
    fi
    every="${HERDR_GRAPH_TICK_EVERY:-60}"
    case "$every" in '' | *[!0-9.]*) every=60 ;; esac
    # the interval in tenths of a second, by builtins (a decimal interval is a test's)
    et="$(loop_tenths "$every")"
    gap="$(loop_limit HERDR_GRAPH_EXTRA_TICK_GAP 15)"
    LOOP_TICK_S=-100000
    # a loop that starts again (a hand-over, a self-update) skips its first tick when the last loop
    # tick ended less than the interval ago: it waits the rest of the interval instead
    { read -r last <"$LOOP_STATE/loop.tick-at"; } 2>/dev/null
    case "$last" in '' | *[!0-9]*) ;; *)
        now="$(date +%s)"
        if [ "$now" -ge "$last" ] && [ $(((now - last) * 10)) -lt "$et" ]; then
            skip=$((et - (now - last) * 10))
            LOOP_TICK_S=$((SECONDS - (now - last)))
            loop_log "loop: the last tick ended $((now - last)) s ago; the first tick waits $(((skip + 9) / 10)) s"
        fi ;;
    esac
    costs_every="${HERDR_GRAPH_COSTS_EVERY:-300}"
    case "$costs_every" in '' | *[!0-9]*) costs_every=300 ;; esac
    [ "$costs_every" -ge 60 ] || costs_every=60
    LOOP_OWNER_EVERY="$(loop_limit HERDR_GRAPH_LOOP_OWNER_EVERY 300)" LOOP_OWNER_NEXT=$((SECONDS + 1))
    # the watchdog of each child: herdr agent list 10 s, ghfacts.sh 60 s, a tick its budget, the last
    # lane's budget and 30 s
    hlim="$(loop_limit HERDR_GRAPH_LOOP_HERDR_LIMIT 10)"
    glim="$(loop_limit HERDR_GRAPH_LOOP_GH_LIMIT 60)"
    tlim="$(loop_limit HERDR_GRAPH_TICK_BUDGET 60)"
    tlim="$(loop_limit HERDR_GRAPH_LOOP_TICK_LIMIT $((tlim + $(loop_limit HERDR_GRAPH_LANE_BUDGET 45) + 30)))"
    while :; do
        ! loop_gone "$pidf" || return 0
        # a storage this release does not know (src/epoch.sh): the loop ends, its ticks act on nothing
        epoch_ok || { LOOP_WHY="its storage epoch is unknown to this release"; break; }
        [ ! -e "$LOOP_STATE/loop.stop" ] || { LOOP_WHY="loop.stop (engine.sh loop --stop)"; break; }
        # its copy removed, or a newer copy known: hand over (or end, with no copy left)
        loop_owner_ok || { loop_restart "$pidf" "$LOOP_HANDOVER"; return 0; }
        if [ -f "$LOOP_STATE/loop.restart" ]; then loop_restart "$pidf"; return 0; fi
        run_limit "$hlim" hx agent list >/dev/null 2>&1
        case $? in
            0) fails=0 ;;
            124) loop_log "herdr agent list ran past $hlim s and was stopped"; fails=$((fails + 1)) ;;
            *) fails=$((fails + 1)) ;;
        esac
        [ "$fails" -lt 3 ] || { LOOP_WHY="herdr agent list failed 3 times in a row"; break; }
        # a loop that started again with a recent tick: no tick now, the rest of the interval first
        if [ "$skip" -eq 0 ]; then
            # the state of the servers in the graph panel (servers.sh check): only when there is one, in the
            # background, before the steps that can fail. It asks an address at most once in 60 s
            [ ! -e "$LOOP_STATE/servers.json" ] || (env -u HERDR_GRAPH_IN_TICK bash "$HERE/servers.sh" check </dev/null >/dev/null 2>&1 &)
            # the prepared terminals (terminal.sh check): one whose program is gone is lost, a reported one closes, the next one
            # opens. Also for a NEEDS YOU item with a pane, and for a set-up: a pair that is broken is repaired
            { [ ! -e "$LOOP_STATE/terminals.json" ] && [ ! -d "$LOOP_STATE/setups" ] && ! grep -qsE '^ +pane: ' "$LOOP_STATE"/sessions/*.yaml; } || (env -u HERDR_GRAPH_IN_TICK bash "$HERE/terminal.sh" check </dev/null >/dev/null 2>&1 &)
            # the guided set-ups (setup.sh sweep): one whose program is gone has ended
            [ ! -d "$LOOP_STATE/setups" ] || (env -u HERDR_GRAPH_IN_TICK bash "$HERE/setup.sh" sweep </dev/null >/dev/null 2>&1 &)
            # the GitHub facts first: ghfacts.sh keeps its own interval (HERDR_GRAPH_GH_EVERY) and backoff
            loop_run "$glim" "ghfacts.sh fetch" env -u HERDR_GRAPH_IN_TICK bash "$HERE/ghfacts.sh" fetch || { loop_backoff; continue; }
            # a test run's loop whose scratch folder went away during the fetch or the tick ends now,
            # not after one more step
            ! loop_gone "$pidf" || return 0
            loop_run "$tlim" "engine.sh tick" env -u HERDR_GRAPH_IN_TICK HERDR_GRAPH_TICK_LIMITED=1 bash "$HERE/engine.sh" tick --act || { loop_backoff; continue; }
            # a refresh tick still waiting for its gap: this tick is it
            loop_ticked
            due=0
            LOOP_BACKOFF=0
            ! loop_gone "$pidf" || return 0
            if ! loop_lanes_open; then
                idle=$((idle + 1))
            else idle=0; fi
            # the lanes' cost caches (costs.sh fetch): only while a lane is open, at most every
            # HERDR_GRAPH_COSTS_EVERY seconds by this loop's own clock (no process at all while fresh),
            # in the background with its input and output closed: never in the tick's way, never waited on
            if [ "$idle" -eq 0 ] && [ "$SECONDS" -ge "$costs_next" ]; then
                costs_next=$((SECONDS + costs_every))
                (env -u HERDR_GRAPH_IN_TICK bash "$HERE/costs.sh" fetch </dev/null >/dev/null 2>&1 &)
            fi
            [ $((idle * et)) -lt 18000 ] || { LOOP_WHY="no open lane for 30 min"; break; }
            wt="$et"
        else wt="$skip" skip=0; fi
        # the wait in steps of at most 5 s: a refresh request (the panel's refresh key, ghfacts.sh
        # request) is honoured at the next step, with ghfacts.sh's 15 s gap and its backoff
        waited=0
        while [ "$waited" -lt "$wt" ]; do
            step=$((wt - waited))
            [ "$step" -le 50 ] || step=50
            sleep "$((step / 10)).$((step % 10))"
            ! loop_gone "$pidf" || return 0
            [ ! -e "$LOOP_STATE/loop.stop" ] || { LOOP_WHY="loop.stop (engine.sh loop --stop)"; break 2; }
            waited=$((waited + step))
            [ -f "$HERE/engine.sh" ] || { loop_restart "$pidf"; return 0; }
            if [ -f "$LOOP_STATE/loop.restart" ]; then loop_restart "$pidf"; return 0; fi
            # a refresh request fetches now; its tick waits until HERDR_GRAPH_EXTRA_TICK_GAP seconds
            # (15) after the last tick, so requests close together give one tick, not one each
            if [ -f "$LOOP_STATE/gh/refresh.request" ]; then
                loop_run "$glim" "ghfacts.sh refresh" env -u HERDR_GRAPH_IN_TICK bash "$HERE/ghfacts.sh" refresh
                due=1
            fi
            if [ "$due" -eq 1 ] && [ $((SECONDS - LOOP_TICK_S)) -ge "$gap" ]; then
                due=0
                loop_run "$tlim" "engine.sh tick" env -u HERDR_GRAPH_IN_TICK HERDR_GRAPH_TICK_LIMITED=1 bash "$HERE/engine.sh" tick --act
                loop_ticked
            fi
        done
    done
    loop_end "$pidf"
}

# ---- E.5 starts ------------------------------------------------------------------------------
# start_node REPO LANE NODE [KIND]: one code path for the tick and the chat. Claim (waiting ->
# starting), the foreign-agent check, the kind (kind.sh), the cap, a tab and the agent (each
# recorded around its create, G.6), the node running, then the brief as raw text (brief.sh).
# Prints STARTED <lane> <node> <agent>, WAIT <lane> <why> (0) or DO <lane> start ... (1).
# brief_inputs REPO LANE NODE LANE-JSON: an "## Inputs" section naming the file of each node this
# node needs: the need's recorded ref when it is a file, else its newest report in the lane's
# reports folder. A review of a plan reads the plan, and never searches the checkout for it.
# A task lane's verify (task-checker) and report (task-reporter) also get every earlier node: the
# survey, each written step (an agent step's report, a command step's newest gate log) and the
# snapshot report (<lane>-snapshot.md).
brief_inputs() {
    local r="$1" n="$2" node="$3" lj="$4" need ref lines="" todo seen=" " role k snap
    role="$(jq -r --arg n "$node" '.graph[$n].agent // ""' <<<"$lj")"
    case "$role" in
        task-checker | task-reporter)
            # a task lane's verify and report read the whole run: the survey, then every written
            # step in graph order (an agent step's report, a command step's newest log), and the
            # snapshot report; then their direct needs below (the report's verify)
            for k in $(jq -r --arg n "$node" '. as $l | [.graph | keys_unsorted[]] as $o | ($o | index($n)) as $i
                | $o[0:$i][] | select(. == "survey" or ($l.graph[.].written == true))' <<<"$lj"); do
                ref=""
                if [ "$(jq -r --arg k "$k" '.graph[$k].run // ""' <<<"$lj")" = command ]; then
                    ref="$(jq -r '.log // ""' "$(gate_dir "$r" "$n")/$k.json" 2>/dev/null)"
                    # else the newest run log (a run id starts with its epoch seconds)
                    [ -f "$ref" ] || ref="$(newest_since "$(gate_dir "$r" "$n")" "$k.*.log" "$(jq -r '.created // ""' <<<"$lj")")"
                else
                    ref="$(jq -r --arg d "$k" '.nodes[$d].ref // ""' <<<"$lj")"
                    [ -f "$ref" ] || ref="$(newest_since "$(lane_dir "$r")/reports" "$n-$k-*.md" "$(jq -r '.created // ""' <<<"$lj")")"
                fi
                [ -z "$ref" ] || { lines="$lines- $k: $ref"$'\n'; seen="$seen$k "; }
            done
            snap="$(lane_dir "$r")/reports/$n-snapshot.md"
            [ ! -f "$snap" ] || lines="$lines- snapshot: $snap"$'\n'
            ;;
    esac
    todo="$(jq -r --arg n "$node" '.graph[$n].needs // [] | .[]' <<<"$lj")"
    # a need that is no agent node and gives no file (a pr node, a gate without a log): its own
    # needs stand in for it, so an assert after the pr node reads the implementer's report
    while [ -n "$todo" ]; do
        need="${todo%%$'\n'*}"
        [ "$need" != "$todo" ] && todo="${todo#*$'\n'}" || todo=""
        case "$seen" in *" $need "*) continue ;; esac
        seen="$seen$need "
        ref="$(jq -r --arg d "$need" '.nodes[$d].ref // ""' <<<"$lj")"
        if [ -z "$ref" ] || [ ! -f "$ref" ]; then
            ref="$(newest_since "$(lane_dir "$r")/reports" "$n-$need-*.md" "$(jq -r '.created // ""' <<<"$lj")")"
        fi
        if [ -n "$ref" ]; then lines="$lines- $need: $ref"$'\n'
        elif [ -z "$(jq -r --arg d "$need" '.graph[$d].agent // ""' <<<"$lj")" ]; then
            todo="$todo${todo:+$'\n'}$(jq -r --arg d "$need" '.graph[$d].needs // [] | .[]' <<<"$lj")"
            todo="${todo%$'\n'}"
        fi
    done
    [ -z "$lines" ] || printf '\n## Inputs\nRead these files first: the output of each node this one needs.\n%s' "$lines"
}

# threads_inputs REPO LANE NODE LANE-JSON: for a reviewer of an open pull request, a "## Pull request
# threads" section naming one file per pull request with its reviews and review comments
# (pr-threads.sh). A pr-reviewer reviews the pull requests its brief names and the lane's input pr;
# a reviewer, the lane's own open pull request. The file is read once per pull request and review
# round of the lane (<lane folder>/threads/<lane>-<owner>-<repo>-<n>-r<round>.json, ROUND = the lane's
# .round after this start: lane.sh adds one on every retry and every node that runs again, so a
# skipped post or a rerun reads the threads again): every other reviewer of that pull request in the
# round gets the same file and calls no gh for it (gh
# usage audit, F5). A pull request that cannot be read gets a "Not read for you" line instead, with
# the read-only calls the reviewer then makes itself.
threads_inputs() {
    local r="$1" n="$2" node="$3" lj="$4" round="${5:-0}" role p f lines="" miss="" err
    role="$(jq -r --arg n "$node" '.graph[$n].agent // ""' <<<"$lj")"
    case "$role" in
        pr-reviewer) p="$(jq -r --arg n "$node" '[(.inputs.pr // empty), (.graph[$n].brief // "" | scan("https://[^ ,]*/pull/[0-9]+"))] | unique[]' <<<"$lj")" ;;
        reviewer) p="$(jq -r "$STATE_JQ"' select(pr_open) | lane_pr' <<<"$lj")" ;;
        *) return 0 ;;
    esac
    for p in $p; do
        if ! [[ "$p" =~ ^https://[^/]+/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]; then
            miss="${miss}Not read for you: $p (not a pull request URL). Find its pull request and read its threads yourself, read-only, every page."$'\n'
            continue
        fi
        f="$(lane_dir "$r")/threads/$n-${BASH_REMATCH[1]}-${BASH_REMATCH[2]}-${BASH_REMATCH[3]}-r$round.json"
        # a file from before this lane is of an earlier lane of its name: read again
        [ -n "$(newest_since "${f%/*}" "${f##*/}" "$(jq -r '.created // ""' <<<"$lj")")" ] || mv -f "$f" "$f.earlier" 2>/dev/null
        local api="repos/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/pulls/${BASH_REMATCH[3]}"
        if [ -s "$f" ] || err="$(bash "$HERE/pr-threads.sh" --pr "$p" --out "$f" 2>&1 >/dev/null)"; then
            lines="$lines- $p: $f"$'\n'
        else
            miss="${miss}Not read for you: $p (pr-threads.sh: $(head -1 <<<"${err:-failed}")). Read its threads yourself, read-only, every page: \`gh api $api/reviews --paginate\` and \`gh api $api/comments --paginate\`."$'\n'
        fi
    done
    [ -n "$lines$miss" ] || return 0
    printf '\n## Pull request threads\nThe reviews and review comments of each pull request, read once for every reviewer: read them here, not with gh.\n%s%s' "$lines" "$miss"
}

# review_max: the review round limit (HERDR_GRAPH_REVIEW_ROUNDS, default 3), as retry_changes counts it
review_max() {
    local lim="${HERDR_GRAPH_REVIEW_ROUNDS:-3}"
    case "$lim" in '' | *[!0-9]* | 0) lim=3 ;; esac
    printf '%s' "$lim"
}

# AGENTS_JQ: agents($r; $k), the agent pair of review $r for its briefs, without personal data:
# "Agents: implementer <kind> (<model>) · reviewer <kind> (<model>)". The implementer is the review's
# retry target as it ran (.nodes[to].kind); the reviewer is $k (the kind that starts now), else the
# kind it ran with. A model shows only when the lane records one (.inputs model.<node>, else model).
# cross($r; $k): both kinds known and not the same (a cross-family review).
AGENTS_JQ='
    def model_of($n): (.inputs // {}) | (."model.\($n)" // "") as $m | if $m != "" then $m else (.model // "") end;
    def kind_of($n; $k): if $k != "" then $k else (.nodes[$n].kind // "") end;
    def who($n; $k): . as $l | ($l | kind_of($n; $k)) as $kk | ($l | model_of($n)) as $m
        | (if $kk == "" then "unknown" else $kk end) + (if $m != "" then " (\($m))" else "" end);
    def agents($r; $k): (.graph[$r].retry.to // "") as $i
        | "Agents: implementer \(who($i; "")) · reviewer \(who($r; $k))";
    def cross($r; $k): (.graph[$r].retry.to // "") as $i | kind_of($i; "") as $a | kind_of($r; $k) as $b
        | $a != "" and $b != "" and $a != $b;'

# review_brief NODE LANE-JSON [HEAD] [KIND]: for a code reviewer whose round a post step posts (src/state.sh post_of)
# while the lane has an open pull request, a "## Pull request review" section: the pull request, the
# post step and round, the round of the limit (review_max), the agent pair (KIND: the reviewer's kind
# that starts now), the head it reviews (HEAD: lane.sh node --status running recorded it as
# start_head), the blocking bar, the scope of the round (round 1: the whole change; from round 2 the
# previous reviewed head, the post step's last post, and the incremental diff since it, with the
# concede and dispute rules), the final round's rule, the posting format, and the earlier rounds
# whose threads it answers. Always given, whether or not the threads could be read; a plan review
# (isplan) and a lane without an open pull request get none, as their post step is skipped.
review_brief() {
    jq -r --arg r "$1" --arg h "${3:-}" --arg k "${4:-}" --argjson max "$(review_max)" "$STATE_JQ$AGENTS_JQ"'. as $l | select(pr_open and (isplan($r) | not))
        | ([.graph | keys_unsorted[] | select(. as $p | $l | post_of($p) == $r)][0] // null) as $p | select($p != null)
        | (.nodes[$p].posts // []) as $old
        | review_round($r) as $n
        | ((($old | last // {}).head // "") as $ph | if $ph != "" then $ph else (.nodes[$r].head // "") end) as $prev
        | "\n## Pull request review\nPull request: \(lane_pr)\nPost step: \($p) posts your output file to this pull request (round \($n)).\n"
          + "Round: \($n) of \($max)\n"
          + "\(agents($r; $k))\n"
          + (if cross($r; $k) then "This is a cross-family review: your style priors differ from the implementer'"'"'s. Judge the change against the shared contract, not against your own taste.\n" else "" end)
          + (if $h != "" then "Review head: \($h). Review exactly this commit and write `Reviewed at \($h).`; the post is checked against it. If the branch moves during your review, say so in the file: a moved head means a new review round.\n" else "" end)
          + "Blocking bar: Only a blocking finding (critical or major) makes the result `changes`: a correctness bug, a security hole, data loss, a broken contract or API, a failing or misleading test, or a breach of the lane'"'"'s brief or the repository'"'"'s rules. Non-blocking findings (minor) alone: the result is `pass`; post them as information (nits, style, naming, small readability, optional follow-ups). Judge against the shared contract: the lane'"'"'s brief and its acceptance criteria, the repository'"'"'s rule files and its gate. Defer to the implementer on another valid design that meets it.\n"
          + (if $n <= 1 then "Scope: round 1, the whole change (`git diff <base>...HEAD`). Sweep every finding'"'"'s class now, so that the next round has nothing left to find.\n"
             else (if $prev != "" then "Previous reviewed head: \($prev)\n" else "Previous reviewed head: unknown: take it from the `Reviewed at` line of the earlier round'"'"'s posting file.\n" end)
                + "Scope: round \($n), incremental. Read every earlier thread and the implementer'"'"'s replies first. Then review `git diff \(if $prev != "" then $prev else "<previous reviewed head>" end)..HEAD`, the fix commits, not the whole change again. Give each earlier finding its verdict: fixed, partly fixed, not fixed, conceded or disputed. A new finding is only a blocking regression that the fix commits brought, or an unfixed instance of a blocking class named before. No new non-blocking or style finding on lines the fix commits did not touch, and no architectural rewrite.\n"
                + "A `Declined:` reply with evidence: concede it (`Verdict: conceded`) when the implementer'"'"'s code meets the brief, the repository'"'"'s rules and the tests with no concrete failure. Keep it `disputed` only with a concrete failure mode (an input or state, a broken contract, a breached rule) that the reply does not answer. A finding disputed in 2 rounds in a row is a deadlock: stop arguing it and write both sides in one line each for a human decision.\n" end)
          + (if $n >= $max then "Final round: a blocking-only verdict. Do not argue again: list each disputed finding with the implementer'"'"'s position and your concrete risk, one line each, for a human decision.\n" else "" end)
          + "Write your output file as the posting file of this round, in the draft format of references/review-brief.md: each finding with its file and line range in the diff (`- Where:`), its severity, how you verified it, and its comment in the comment format, ending with a self-contained fix prompt. Post nothing yourself.\n"
          + (if ($old | length) == 0 then "Earlier rounds: none\n"
             else "Earlier rounds: answer each of their threads under \"Replies\" (the fix holds, with the evidence, or it does not, and why; or the decline is conceded or disputed):\n"
                + ([$old[] | "- \(.review)" + ([(.urls // [])[] | "\n  - \(.)"] | join(""))] | join("\n")) + "\n" end)' <<<"$2"
}

# The convergence rule a retried implementer gets (retry_brief), for a posted round or not.
CONVERGE_FIX='Converge, do not churn. Fix every blocking finding (critical or major)'
CONVERGE_REST='A non-blocking finding (minor) is optional: fix it only when it is cheap and fits the repository'"'"'s conventions, else say it is deferred. Do not rewrite working code for a style preference, and never flip back a design point you kept in an earlier round: when the reviewer raises a declined point again without a concrete failure, keep the code, point to your earlier reply, and name the point as disputed in your report.'

# retry_brief NODE LANE-JSON: for a node a review round sent back (lane.sh retry: retry_from) when that
# review has a post step, the round as it reached the pull request (retry_post): posted, the review,
# the summary and its "Prompt for AI Agents" block, each inline thread, and the reply each finding
# gets after its fix is pushed; not posted, the posting file, with no thread to reply in. Both give
# the convergence rule: fix every blocking finding or decline it with evidence, a non-blocking one
# is optional, no churn on style, no flip-flop on a kept design point.
retry_brief() {
    local node="$1" lj="$2" rp sum block
    rp="$(jq -c --arg n "$node" 'select(.nodes[$n].retry_from != null) | .nodes[$n].retry_post // empty' <<<"$lj")"
    [ -n "$rp" ] || return 0
    local round
    # the review round that sent this node back (src/state.sh changes_rounds: its own line is written
    # by now), not the retries of this node, which gate failures raise too
    round="$(jq -r --arg n "$node" "$STATE_JQ"'.nodes[$n].retry_from.node as $f | if ($f // "") == "" then 1 else ([changes_rounds($f), 1] | max) end' <<<"$lj")"
    if [ "$(jq -r '.review // ""' <<<"$rp")" = "" ]; then
        printf '\n## Review round %s: not posted\nPosting file: %s\n%s it lists with the smallest change, or decline it with evidence in your report (`Declined: <evidence: file:line, the brief, a repository rule or a test output>.`). %s Nothing was posted to the pull request, so there is no thread to reply in.\n' \
            "$round" "$(jq -r --arg n "$node" '.nodes[$n].retry_from.ref // "the review node'"'"'s output"' <<<"$lj")" "$CONVERGE_FIX" "$CONVERGE_REST"
        return 0
    fi
    sum="$(jq -r '.summary // ""' <<<"$rp")"
    printf '\n## Review round %s: posted\nReview: %s\nSummary: %s\n' "$round" "$(jq -r .review <<<"$rp")" "${sum:-not recorded}"
    printf 'Inline threads:\n%s\n' "$(jq -r '(.urls // [])[] | "- \(.)"' <<<"$rp")"
    if [ -n "$sum" ] && [ -f "$sum" ]; then
        # the summary's "Prompt for AI Agents" block, as the summary holds it (references/review-summary.md)
        block="$(awk '/Prompt for AI Agents/ {on = 1; next} on && /^```/ {if (fence) exit; fence = 1; next} on && fence' "$sum")"
        [ -z "$block" ] || printf 'Prompt for AI Agents (from the summary):\n```\n%s\n```\n' "$block"
    fi
    [ -n "${block:-}" ] || printf 'The summary has no "Prompt for AI Agents" block here: read each finding from the review and its inline threads.\n'

    printf '%s with the smallest change, or decline it with evidence in its thread: `Declined: <evidence: file:line, the brief, a repository rule or a test output>.` %s\n' "$CONVERGE_FIX" "$CONVERGE_REST"
    printf 'After its fix is pushed, reply in that finding'"'"'s inline thread in the "Reply to a finding" format of references/review-brief.md (`gh api repos/<owner>/<repo>/pulls/<n>/comments/<comment id>/replies -f body=...`): one reply per finding, fixed, declined or deferred, never a new comment or review.\n'
}

# post_brief NODE LANE-JSON: for a post step (src/state.sh post_of), a "## Post" section: the lane's
# pull request, the head the review ran on, the round and the round limit (review_max), the agent
# pair, the scope of the round (full diff, or incremental since the previous reviewed head), and the
# earlier rounds' posts with their heads and summaries (their threads get the replies; the summary's
# convergence section is counted from them, with no extra gh call). Nothing for another node.
post_brief() {
    jq -r --arg p "$1" --argjson max "$(review_max)" "$STATE_JQ$AGENTS_JQ"'. as $l | post_of($p) as $r | select($r != null)
        | (.nodes[$p].posts // []) as $old
        | review_round($r) as $n
        | (($old | last // {}).head // "") as $prev
        | "\n## Post\nPull request: \(lane_pr)\nReviewed head: \(.nodes[$r].head // "unknown: read it from the review file")\nRound: \($n)\nMax rounds: \($max)\nReview node: \($r)\n"
          + "\(agents($r; ""))\n"
          + "Scope: " + (if $n <= 1 then "full diff (round \($n))" else "incremental since \(if $prev != "" then $prev[0:7] else "the previous reviewed head (unknown: read it from the earlier round'"'"'s posting file)" end) (round \($n))" end) + "\n"
          + (if ($old | length) == 0 then "Earlier rounds: none\n"
             else "Earlier rounds (reply in their threads):\n" + ([$old[] | "- \(.review)"
                    + (if (.head // "") != "" or (.summary // "") != "" then " (head \((.head // "unknown")[0:7]), summary \(.summary // "not recorded"))" else "" end)
                    + ([(.urls // [])[] | "\n  - \(.)"] | join(""))] | join("\n")) + "\n" end)
          + "Write the summary'"'"'s round line and its convergence section (references/review-summary.md) from these lines, this round'"'"'s posting file and the earlier rounds'"'"' summary files: no extra gh call.\n"' <<<"$2"
}

# brief_pr NODE LANE-JSON ROLE-FILE: a "## Pull request" section when the role pushes only as that
# section says (fast: the implementer opens the draft pull request, the pr node only checks it).
# A pr node of the lane that needs this node: push and open the draft pull request. Else, when the
# lane's pull request is open (lane_pr: .pr or the gh facts): push to update it, on every run and
# retry. Without it the agent never pushes and the pr node or the review reads an old head.
brief_pr() {
    local node="$1" lj="$2" rf="$3" prn branch url
    [ -n "$rf" ] && grep -q '`## Pull request` section' "$rf" 2>/dev/null || return 0
    prn="$(jq -r --arg n "$node" '[.graph | to_entries[] | select(.value.pr != null and ((.value.needs // []) | index($n))) | .key][0] // ""' <<<"$lj")"
    branch="$(jq -r '.branch // ""' <<<"$lj")"
    if [ -z "$prn" ]; then
        url="$(jq -r "$STATE_JQ"' if pr_open then lane_pr else "" end' <<<"$lj")"
        [ -n "$url" ] || return 0
        printf '\n## Pull request\nThe pull request of this branch is open: %s\n' "$url"
        printf '1. Push this branch to update it: `git push -u origin HEAD%s`.\n' "${branch:+:refs/heads/$branch}"
        printf '2. Do not open a new pull request.\n'
        printf '3. End a `pass` with the pull request URL.\n'
        printf '4. Read CI, or wait for it, only with `bash %s/pr-ci.sh --pr %s` (`--wait --timeout <seconds>` to wait): never a loop with `gh pr checks` or `gh run`.\n' "$HERE" "$url"
        return 0
    fi
    printf '\n## Pull request\nYou open the draft pull request; the node %s only checks and records it.\n' "$prn"
    printf '1. Push this branch: `git push -u origin HEAD%s`.\n' "${branch:+:refs/heads/$branch}"
    printf '2. Open its draft pull request with `gh pr create --draft`, title and body by the repository'"'"'s rules. When one is open already, the push updates it.\n'
    printf '3. End a `pass` with the pull request URL.\n'
    printf '4. Read CI, or wait for it, only with `bash %s/pr-ci.sh --pr <url>` (`--wait --timeout <seconds>` to wait): never a loop with `gh pr checks` or `gh run`.\n' "$HERE"
}

# brief_findings NODE LANE-JSON: a node that runs again because a later node asked for changes or
# failed (lane.sh retry: .nodes[NODE].retry_from) gets a "## Findings" section with that node's
# file, so the kept worker fixes exactly those findings.
brief_findings() {
    local node="$1" lj="$2" from ref
    from="$(jq -r --arg n "$node" '.nodes[$n].retry_from.node // ""' <<<"$lj")"
    [ -n "$from" ] || return 0
    ref="$(jq -r --arg n "$node" '.nodes[$n].retry_from.ref // ""' <<<"$lj")"
    if [ "$(jq -r --arg f "$from" '.graph[$f].gate != null and (.graph[$f].agent // "") == ""' <<<"$lj")" = true ]; then
        printf '\n## Findings\nThis run is a retry: gate %s failed. ' "$from"
        if [ -n "$ref" ]; then printf 'Read its log, fix every failure in it, then end as before: %s\n' "$ref"
        else printf 'Its log is not recorded: rerun the gate command yourself, fix every failure, then end as before.\n'; fi
        return 0
    fi
    printf '\n## Findings\nThis run is a retry: node %s asked for changes. ' "$from"
    if [ -n "$ref" ]; then printf 'Fix every finding in this file, then end as before: %s\n' "$ref"
    else printf 'Its findings name no file: read its output in the reports folder, fix every finding, then end as before.\n'; fi
}

# ---- data rules, phase 3: profiles at start (references/data-rules.md, "Agent profiles at start") ----
# data_need SESSION TITLE TEXT REPO LANE: one NEEDS YOU item of that title, once
data_need() {
    session_json "$1" | jq -e --arg t "$2" 'any((.needs // [])[]; .title == $t)' >/dev/null 2>&1 && return 0
    bash "$HERE/session.sh" add --session "$1" --list needs --person access --title "$2" --lane "$5" --repo "$4" --text "$3" >/dev/null 2>&1 || true
}
# data_need_done SESSION LANE NODE: the node runs, so its start items are done ("No allowed profile",
# "Profile not verified", "Plugin not enabled", "agy is not signed in" and "Brief not sent" of that lane and node; the lane's other needs stay)
data_need_done() {
    local id
    for id in $(session_json "$1" | jq -r --arg a "No allowed profile: $2 $3" --arg b "Profile not verified: $2 $3" --arg c "agy is not signed in: $2 $3" --arg d "Brief not sent: $2 $3" --arg e "Plugin not enabled: $2 $3" \
        '(.needs // [])[] | select(.title == $a or .title == $b or .title == $c or .title == $d or .title == $e) | .id // empty' 2>/dev/null); do
        bash "$HERE/session.sh" del --session "$1" --list needs --id "$id" >/dev/null 2>&1 || true
    done
}
# plugin_missing CHECKOUT [KEY=VALUE...]: 0 when Claude Code, in a profile's env, says that this plugin is
# not installed or is disabled; prints which and the command that fixes it. The verify check runs without
# the plugin (inline_hooks), but the tool guard and the report hooks of a marked lane's agent are the
# plugin's. 1: it is enabled. 2: no readable answer (the agent gets the tool guard inline too).
plugin_missing() {
    local id=herdr-graph-engineering@development-skills cwd="${1:-.}" list found pre="" kv
    shift
    list="$(cd "$cwd" 2>/dev/null && run_limit 20 env -u CLAUDE_CONFIG_DIR "$@" claude plugin list --json 2>/dev/null </dev/null)"
    found="$(jq -r 'if type != "array" then "unknown" else [.[] | select((.id // "") | startswith("herdr-graph-engineering@"))]
        | if length == 0 then "missing" elif any(.[]; .enabled != false) then "enabled" else .[0].id end end' 2>/dev/null <<<"$list")"
    case "$found" in enabled) return 1 ;; '' | unknown) return 2 ;; esac
    for kv in "$@"; do case "$kv" in CLAUDE_CONFIG_DIR=*) pre="CLAUDE_CONFIG_DIR=$(printf '%q' "${kv#*=}") " ;; esac; done
    if [ "$found" = missing ]; then
        printf 'is not installed; fix: %sclaude plugin marketplace add Zugruul/development-skills && %sclaude plugin install %s\n' "$pre" "$pre" "$id"
    else printf 'is disabled; fix: %sclaude plugin enable %s\n' "$pre" "$found"; fi
}
# inline_hooks SETTINGS EVENT...: prints the settings (one JSON object, claude --settings) with the data
# rules hooks of these events added, as hooks/hooks.json has them, with the path of this copy of the
# plugin: they run also in a profile where the plugin is not installed or is disabled. Beside the
# plugin's own hook the check runs twice, with the same result.
inline_hooks() {
    local set="$1"
    shift
    jq -c --arg s "bash $(printf '%q' "$HERE/data-rules.sh")" --slurpfile h "$PLUGIN_ROOT/hooks/hooks.json" '
        "bash \"${CLAUDE_PLUGIN_ROOT}/scripts/data-rules.sh\"" as $own
        | reduce $ARGS.positional[] as $e (.; .hooks[$e] = ((.hooks[$e] // []) + [$h[0].hooks[$e][]
            | .hooks |= map(select(.command | startswith($own)) | .command |= $s + ltrimstr($own))
            | select(.hooks | length > 0)]))' --args "$@" <<<"$set" 2>/dev/null
}
# verify_wait FILE PROFILE: waits for a started agent's own verify file (data-rules.sh verify --self) for
# HERDR_GRAPH_VERIFY_WAIT seconds (30); prints what it found. 0 only for VERIFIED of PROFILE.
verify_wait() {
    local f="$1" p="$2" w="${HERDR_GRAPH_VERIFY_WAIT:-30}" res rp why
    [ -f "$f" ] || bash "$HERE/wait.sh" --timeout "$w" --every 1 --file "$f" >/dev/null 2>&1
    [ -f "$f" ] || { echo "no verify file within $w s (the agent's SessionStart hook did not run; Codex runs hooks only after the user trusts them)"; return 1; }
    res="$(jq -r '.result // "UNKNOWN"' "$f" 2>/dev/null)" rp="$(jq -r '.profile // ""' "$f" 2>/dev/null)" why="$(jq -r '.reason // ""' "$f" 2>/dev/null)"
    [ "$rp" = "$p" ] || { echo "the verify file is for profile ${rp:-none}, not $p"; return 1; }
    echo "${res:-UNKNOWN}${why:+: $why}"
    [ "$res" = VERIFIED ]
}
# data_sweep REPO LANE LANE-JSON: a lane with a mark (.data.tags) keeps only agents whose recorded,
# verified profile covers it; each other owned agent is stopped (dispose.sh --data-rules, also a
# working one) and the node it ran goes back to waiting: it starts again only on an allowed profile.
# Skipped while a node is starting (its new agent is not verified yet) and for an agent that waits on
# its folder trust dialog (it verifies once past it).
data_sweep() {
    local r="$1" n="$2" lj="$3" t e a p v why out nd
    case "$lj" in *'"data"'*) ;; *) return 0 ;; esac
    t="$(jq -r '(.data.tags // []) | join(",")' <<<"$lj")"
    [ -n "$t" ] || return 0
    jq -e 'any((.nodes // {})[]; .status == "starting")' >/dev/null 2>&1 <<<"$lj" && return 0
    while IFS=$'\t' read -r e a p v; do
        [ -n "$e" ] || continue
        if [ -z "$p" ]; then why="it has no recorded profile"
        elif ! bash "$HERE/data-rules.sh" check --profile "$p" --tags "$t" >/dev/null 2>&1; then why="its profile $p may not handle $t"
        elif [ -z "$v" ]; then why="its profile $p was never verified"
        else continue; fi
        if out="$(bash "$HERE/dispose.sh" --repo "$r" --lane "$n" --data-rules --entry "$e" 2>&1)"; then
            for nd in $(jq -r --arg a "$a" '(.nodes // {}) | to_entries[] | select(.value.status == "running" and (.value.agent // "") == $a) | .key' <<<"$lj"); do
                lane_sh node --repo "$r" --lane "$n" --node "$nd" --status waiting --note "data rules: its agent $a was stopped ($why); it starts again on an allowed profile" >/dev/null 2>&1
            done
            printf 'DID %s stopped %s: data rules: the lane is marked %s and %s\n' "$n" "$a" "$t" "$why"
            MOVED=1
        else
            printf 'WAIT %s %s is not stopped yet (data rules: %s): %s; next: the next tick\n' "$n" "$a" "$why" "$(head -1 <<<"$out")"
        fi
    done < <(jq -r '[(.nodes // {})[] | .trust.agent // empty] as $tr | (.owned // [])[]
        | select(.kind == "agent" and .status == "owned" and ((.name // "") | IN($tr[]) | not))
        | [(.n | tostring), (.name // ""), (.profile // ""), (.verified_at // "")] | @tsv' <<<"$lj")
}

# ---- a start that goes on after a stop (.nodes[N].start, lane.sh start-step) -------------------
# A tick's watchdog can stop a start at any point. The start records each finished step, in this order:
#   agent    the agent exists (written with its owned entry, lane.sh own --node)
#   brief    its complete brief file exists (.run, .output, .sum, .head, .round)
#   sending  the send begins (.seq: the agent's state_change_seq before it)
#   sent     the agent has it; the node is recorded running next, and the record goes
#   unsure   the send was not confirmed: never sent again by itself
# The next start of the node reads the record and goes on from it: the same agent, one brief, one send.

# brief_text NODE LANE-JSON: BRIEF_TEXT is the lane's own text for the node: its prepared brief (lane.sh
# new --brief: .queue.brief of a queued lane, else the copy in .brief) for the first agent node, else the
# node's brief of the graph. Returns 1 with BRIEF_WHY when there is none: such a brief is never sent.
brief_text() {
    local b seen="" first
    BRIEF_TEXT="" BRIEF_WHY=""
    first="$(jq -r '[.graph | to_entries[] | select(.value.agent != null) | .key][0] // ""' <<<"$2")"
    if [ "$first" = "$1" ]; then
        while IFS= read -r b; do
            [ -n "$b" ] || continue
            if [ -f "$b" ] && grep -q '[^[:space:]]' "$b" 2>/dev/null; then BRIEF_TEXT="$(cat "$b")"; return 0; fi
            seen="${seen:-$b}"
        done < <(jq -r '(.queue.brief // ""), (.brief // "")' <<<"$2")
        [ -z "$seen" ] || { BRIEF_WHY="the lane's own text is missing: its brief file $seen is missing or empty; write it"; return 1; }
    fi
    BRIEF_TEXT="$(jq -r --arg n "$1" '.graph[$n].brief // ""' <<<"$2")"
    [ -n "${BRIEF_TEXT//[[:space:]]/}" ] || { BRIEF_WHY="the lane's own text is missing: node $1 has no brief; give it one"; return 1; }
}
# brief_evidence START-JSON AGENTS-JSON: whether the agent has the brief that a stopped start was sending:
# sent, unsent, wait (too early to say) or unsure. unsent only when nothing at all happened to the agent.
brief_evidence() {
    local fj now
    fj="$(cat "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/followups/$(jq -r .agent <<<"$1").json" 2>/dev/null)"
    jq -e . >/dev/null 2>&1 <<<"$fj" || fj='{}'
    now="$(date +%s)"
    jq -r --argjson l "$2" --argjson f "$fj" --argjson now "$now" --argjson settle "${HERDR_GRAPH_BRIEF_SETTLE:-30}" '. as $s
        | ([($l.result.agents // $l.agents // [])[]? | select(.name == $s.agent)][0] // {}) as $a
        | (($a.state_change_seq // "" | tostring) != ($s.seq // "")) as $moved
        # done with no move is the end of an older turn (a node that runs again)
        | if $s.step == "sent" or (($s.sum // "") != "" and $f.sum == $s.sum) or ($a.agent_status | IN("working", "blocked")) or ($a.agent_status == "done" and $moved) then "sent"
          elif ($now - (($s.at // "") | try fromdate catch 0)) < $settle then "wait"
          elif $s.step == "sending" and ($moved | not) then "unsent"
          else "unsure" end' <<<"$1"
}
# brief_unsent REPO LANE FILE LANE-JSON: a node an older release recorded running before it sent the brief,
# and whose start was stopped then: its brief file is missing or has no lane text (that release wrote the
# text last and sent after it), and its own agent is idle with nothing reported. Back to its start.
# Never an adopted lane, a reopened agent, or a run whose brief this engine sent (.briefed).
brief_unsent() {
    local r="$1" n="$2" lj="$4" node agent pane tab kind o
    while IFS=$'\x1f' read -r node agent pane tab kind o; do
        case "${o##*/}" in "$n-$node-"[0-9]*T[0-9]*.md) ;; *) continue ;; esac
        [ ! -e "$o" ] && [ ! -e "$o.result.json" ] && [ ! -e "$(claim_file "$(lane_dir "$r")" "$n" "$node")" ] || continue
        ! grep -qx '## Brief' "${o%.md}.brief.md" 2>/dev/null || continue
        agent_list_memo 2>/dev/null | jq -e --arg a "$agent" --arg p "$pane" 'any((.result.agents // [])[]; .name == $a and .pane_id == $p and .agent_status == "idle")' >/dev/null 2>&1 || continue
        lane_sh start-step --repo "$r" --lane "$n" --node "$node" --step agent --text "its brief was never sent; it is sent now" \
            --request "$(jq -cn --arg a "$agent" --arg p "$pane" --arg t "$tab" --arg k "$kind" '{agent: $a, pane: $p, tab: $t, kind: $k}')" >/dev/null
    done < <(jq -r 'select((.adopted // false) != true) | . as $l | (.nodes // {}) | to_entries[]
        | select(.value.status == "running" and .value.briefed == null and ($l.graph[.key].agent // "") != "") | .key as $k | .value as $v
        | [($l.owned // [])[] | select(.kind == "agent" and .status == "owned" and .name == $v.agent and (.pane // "") != "")][-1] // empty
        | select((.owned_by // "") != "reopened") | [$k, $v.agent, .pane, ($v.tab // ""), ($v.kind // ""), ($v.output // "")] | join("\u001f")' <<<"$lj")
}
# brief_late REPO LANE NODE FILE: the agent of a node that may run now has no brief for
# HERDR_GRAPH_BRIEF_LATE seconds (120), and its start still runs or at least one try to go on did not send it: a DO brief-late line
# (an event, notify.sh do) and one NEEDS YOU item, which the start that sends it removes. Returns 1 when
# nothing is late.
brief_late() {
    local r="$1" n="$2" node="$3" lj now agent pane why mins
    lj="$(read_json "$4" 2>/dev/null)" || return 1
    now=$(($(date +%s) + ${HERDR_GRAPH_TEST_SKEW:-0}))
    IFS=$'\x1f' read -r agent pane mins why < <(jq -r --arg n "$node" --argjson now "$now" --argjson late "${HERDR_GRAPH_BRIEF_LATE:-120}" '.nodes[$n] | . as $s | .start // empty
        | select(((.tries // 0) >= 1 or $s.status == "starting") and .step != "sent" and $s.trust == null) | ($now - ((.since // "") | try fromdate catch $now)) as $age | select($age >= $late)
        | [.agent, .pane, ($age / 60 | floor | tostring), (if $s.status == "starting" then "its start still runs" else $s.wait // "its start stopped" end | split("waits for its brief: ") | last)] | join("\u001f")' <<<"$lj")
    [ -n "$agent" ] || return 1
    printf 'DO %s brief-late %s: %s has no brief for %s min; why: %s; look at pane %s (herdr agent read %s --source visible --lines 40); the engine sends it by itself once the agent is idle with an empty input box, unless the send was not confirmed\n' \
        "$n" "$node" "$agent" "$mins" "$why" "$pane" "$agent"
    data_need "$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")" "Brief not sent: $n $node" \
        "Agent $agent (lane $n, node $node) waits for its brief in pane $pane: $why. Look at that pane. The engine sends the brief by itself once the agent is idle with an empty input box. If the send was not confirmed and the agent does not have the text, close its pane: a fresh agent starts." "$r" "$n"
}

# node_brief: the text of the brief of start_node (its variables): the role file's body, then the node's
# brief with its inputs filled (raw text). $head: the branch head the run starts at.
node_brief() {
    local base scratch scr
    brief="$(resolve roles "$role" "$r" 2>/dev/null | cut -f1)"
    # {base}: the branch the lane's pull request goes into (else its definition's, else origin's
    # default, else main); {scratch}: a folder of this run outside every checkout
    base="$(jq -r '.facts.pr.baseRefName // .definition.base // ""' <<<"$lj")"
    [ -n "$base" ] || base="$(git -C "$r" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" base="${base#origin/}"
    [ -n "$base" ] || base=main
    scratch="${TMPDIR:-/tmp}/herdr-graph/${bf##*/}"
    # a monitor runs for days: its brief names the live-scripts link, which follows updates (live_scripts)
    scr="$(newest_scripts)"
    [ "$role" != monitor ] || scr="$(live_scripts "$(lane_dir "$r")" "$scr")"
    [ -z "$brief" ] || awk 'NR == 1 && /^---$/ {fm = 1; next} fm && /^---$/ {fm = 0; next} !fm' "$brief" |
        sed -e "s|{node}|$node|g" -e "s|{lane}|$n|g" -e "s|{repo}|$r|g" -e "s|{run}|${run:-}|g" -e "s|{output_path}|$bf.md|g" -e "s|{scripts}|$scr|g" \
            -e "s|{base}|$base|g" -e "s|{scratch}|$scratch|g"
    brief_inputs "$r" "$n" "$node" "$lj"
    post_brief "$node" "$lj"
    review_brief "$node" "$lj" "$head" "$kind"
    threads_inputs "$r" "$n" "$node" "$lj" "$round"
    retry_brief "$node" "$lj"
    brief_findings "$node" "$lj"
    brief_pr "$node" "$lj" "$brief"
    # artifact-proofs on for the lane: proof goes to its pull request (src/artifactproofs.sh); off: nothing
    ap_brief "$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")" "$r" "$(jq -r '.pattern // ""' <<<"$lj")" "$n" "$role" "$scr"
    # a set gate policy: which tests run here and which on GitHub (src/gatepolicy.sh); none set: nothing
    gp_brief "$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")" "$r" "$(jq -r '.pattern // ""' <<<"$lj")" "$n" "$role"
    [ -z "${run:-}" ] || printf '\n## Run\nRun id: %s\n' "$run"
    printf '\n## Brief\n%s\n' "$BRIEF_TEXT"
    # the environment await-env.sh found for the pull request head (read before the node ran:
    # a new run clears its steps)
    [ -z "$(env_url "$lj" "$node")" ] ||
        printf '\nThe pull request head runs in its environment at %s: check there, not at the url above.\n' "$(env_url "$lj" "$node")"
}

# trust_blocked AGENT KIND [LIST]: 0 when AGENT is blocked on its client's folder trust dialog (trust_screen); after a
# send the screen can hold the brief's own words, so the state counts too
trust_blocked() {
    jq -e --arg a "$1" 'any((.result.agents // .agents // [])[]?; .name == $a and .agent_status == "blocked")' >/dev/null 2>&1 <<<"${3:-$(hx agent list 2>/dev/null)}" && trust_screen "$1" "$2"
}
# trust_wait: the agent of this start (name, pane) waits on its client's folder trust dialog, or on another dialog:
# it stays the lane's, the node keeps it (.trust, with .start: the last finished step) and waits, and the user
# gets one NEEDS YOU item with the pane. Only a standing answer (trust_standing), which covers every node kind, is
# typed, and only into the trust dialog (trust_apply). The next start sends the brief, once, when the agent is
# past the dialog. Reads the variables of start_node: r, n, node, name, kind, pane, me, lj
trust_wait() {
    local sess_t trtext trneed dlg="$TRUST_DLG"
    sess_t="$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")" trtext="$(trust_standing "$sess_t" "$r")"
    if [ -n "$trtext" ] && trust_apply "$n" "$node" "$name" "$pane" "$trtext" "$kind"; then
        lane_sh claim --repo "$r" --lane "$n" --node "$node" --release --pid "$me" --wait-reason "the folder trust dialog of its agent $name was answered with a standing answer" --trust "$name" --pane "$pane" >/dev/null
        return 0
    fi
    trust_screen "$name" "$kind" || dlg="a dialog"
    # the item's id is kept with the node (.trust.need): the start past the dialog removes it
    trneed="$(jq -r --arg n "$node" --arg a "$name" '.nodes[$n].trust | select(.agent == $a) | .need // ""' <<<"$lj")"
    [ -n "$trneed" ] || trneed="$(trust_need "$n" "$node" "$name" "$pane" "$dlg")" || true
    lane_sh claim --repo "$r" --lane "$n" --node "$node" --release --pid "$me" --wait-reason "its agent $name waits on $dlg in pane $pane" --trust "$name" --pane "$pane" ${trneed:+--need "$trneed"} >/dev/null
    printf 'WAIT %s %s waits on %s in pane %s; next: the user answers it there (NEEDS YOU)\n' "$n" "$name" "$dlg" "$pane"
}

start_node() {
    local r="$1" n="$2" node="$3" want="${4:-}" f lj role ws co out kind args agents live cap name pane tab entry run brief bf err head sum rc
    local pend="" pname="" ppane="" bstep="" round paused0="" START_NO="" starts=0
    pane="" tab=""
    f="$(lane_file "$r" "$n")"
    lj="$(read_json "$f")" || return 1
    role="$(jq -r --arg n "$node" '.graph[$n].agent // ""' <<<"$lj")"
    [ -n "$role" ] || { echo "NOT STARTED: $node is not an agent node"; return 1; }
    # a queued lane starts by its condition, in a tick; one that starts now has its first agent soon
    if start_claimed "$lj"; then printf 'STARTS ALREADY: the engine starts lane %s now (process %s)\n' "$n" "$START_CLAIM"; return 6; fi
    if [ "$(jq -r '.state // ""' <<<"$lj")" = queued ]; then
        printf 'NOT STARTED: lane %s is queued; lane.sh set --lane %s --key after --value now starts it\n' "$n" "$n"; return 6
    fi
    # where the agent works: the workspace the lane owns (G.6); without one the chat starts it
    ws="$(jq -r '[(.owned // [])[] | select(.status == "owned" and (.kind == "worktree" or .kind == "workspace") and (.workspace // "") != "")][-1].workspace // ""' <<<"$lj")"
    co="$(jq -r '[(.owned // [])[] | select(.status == "owned" and (.kind == "worktree" or .kind == "workspace") and (.path // "") != "" and (.extra | not))][-1].path // ""' <<<"$lj")"
    [ -n "$ws" ] || { printf 'DO %s start %s %s; why: the lane owns no workspace\n' "$n" "$node" "$role"; return 1; }
    paused0="$(jq -r 'if .paused == null then "" else "y" end' <<<"$lj")"
    # an older lane records no checkout path: Herdr's workspace names it; never the main checkout,
    # where the orchestrator's own pane works. Unknown: the agents in the workspace's panes count
    [ -n "$co" ] || co="$(hx workspace list 2>/dev/null | jq -r --arg w "$ws" '[(.result.workspaces // [])[] | select(.workspace_id == $w) | .worktree.checkout_path // .checkout_path // empty][0] // ""' 2>/dev/null)"
    # the claim names the process that does this start; the tick made it already for its job (start_launch)
    local me SELF_PID; self_pid; me="$SELF_PID"
    if [ -n "${START_JOB:-}" ]; then start_ok || { start_halted; return 1; }
    else out="$(lane_sh claim --repo "$r" --lane "$n" --node "$node" --pid "$me" 2>&1)" || {
        case "$out" in "NOT STARTED: "* | "STARTS ALREADY: "*) printf '%s\n' "$out"; return 1 ;; esac
        printf '%s\n' "${out#*: }" | sed "s/^/STARTED: /;s/^STARTED: STARTED: /STARTED: /"; return 0; }; fi
    fail_start() { lane_sh claim --repo "$r" --lane "$n" --node "$node" --release --pid "$me" --error "$1" >/dev/null; printf 'DO %s start %s %s; why: %s\n' "$n" "$node" "$role" "$1"; return 1; }
    # settle_half NAME KEEP: the agent entries of NAME a stopped start left creating (its agent now
    # owned by entry KEEP) are failed, so they never hold a release (dispose.sh: not confirmed)
    settle_half() {
        local e
        for e in $(read_json "$f" 2>/dev/null | jq -r --arg a "$1" --arg k "$2" '(.owned // [])[]
                | select(.kind == "agent" and .status == "creating" and (.name // "") == $a and ((.n | tostring) != $k)) | .n'); do
            lane_sh own --repo "$r" --lane "$n" --kind agent --entry "$e" --failed "half-finished start: replaced by entry $2" >/dev/null
        done
    }
    # released with why: kept as the node's wait reason (engine.sh why), one history line per reason
    # (with an agent that has no brief yet, .start, the reason says so)
    release_claim() { lane_sh claim --repo "$r" --lane "$n" --node "$node" --release --pid "$me" ${1:+--wait-reason "${pname:+its agent $pname waits for its brief: }$1"} >/dev/null; }
    # start_step STEP JSON [TEXT]: record a finished step; 1 when another start took the node over
    start_step_done() { lane_sh start-step --repo "$r" --lane "$n" --node "$node" --pid "$me" --step "$1" --request "$2" ${3:+--text "$3"} >/dev/null 2>&1; }
    # the file as this claim left it: another start may have moved it on since the first read
    lj="$(read_json "$f")" || return 1
    brief_text "$node" "$lj" || { fail_start "$BRIEF_WHY, then: engine.sh start --lane $n --node $node"; return 1; }
    # nothing after a review starts while its round is not posted (lane.sh node refuses to record it)
    if jq -e --arg n "$node" "$STATE_JQ"'post_blocked($n)' >/dev/null 2>&1 <<<"$lj"; then
        release_claim "the round of an earlier review is not posted yet"; printf 'WAIT %s %s: the round of an earlier review is not posted yet\n' "$n" "$node"; return 0
    fi
    # the agent an earlier start of this node made, which has no brief yet or was not recorded running
    pend="$(jq -c --arg n "$node" 'select((.adopted // false) != true) | (.nodes[$n].start // {}) as $s | select(($s.agent // "") != "" and any((.owned // [])[];
        .kind == "agent" and .status == "owned" and .name == $s.agent and (.owned_by // "") != "reopened" and (.pane // "") == ($s.pane // ""))) | $s' <<<"$lj")"
    # the other starts are counted before the agents are read (starts_live)
    [ -z "${HERDR_GRAPH_CAP:-}" ] || starts="$(starts_live "${START_SLOT:-}")"
    agents="$(hx agent list 2>/dev/null)" || { release_claim "herdr agent list failed"; printf 'WAIT %s herdr agent list failed; next: the next tick\n' "$n"; return 0; }
    if [ -n "$pend" ]; then
        IFS=$'\x1f' read -r pname ppane kind bstep tab < <(jq -r '[.agent, .pane, (.kind // ""), .step, (.tab // "")] | join("\u001f")' <<<"$pend")
        # gone, or the user asks for another kind: a fresh start
        if ! jq -e --arg a "$pname" --arg p "$ppane" 'any((.result.agents // .agents // [])[]?; .name == $a and .pane_id == $p)' >/dev/null 2>&1 <<<"$agents"; then
            pend="" pname="" bstep=""
        elif [ -n "$want" ] && [ "$want" != "$kind" ]; then
            entry="$(jq -r --arg a "$pname" --arg p "$ppane" '[(.owned // [])[] | select(.kind == "agent" and .status == "owned" and .name == $a and .pane == $p) | .n][-1] // ""' <<<"$lj")"
            if out="$(bash "$HERE/dispose.sh" --repo "$r" --lane "$n" --superseded --entry "$entry" 2>&1)"; then
                printf 'DID %s disposed of %s (pane %s): %s runs as %s now\n' "$n" "$pname" "$ppane" "$node" "$want"
                pend="" pname="" bstep=""
                agents="$(hx agent list 2>/dev/null)" || agents='{}'
            else release_claim "$(head -1 <<<"$out")"; printf 'WAIT %s %s is not disposed of yet: %s\n' "$n" "$pname" "$(head -1 <<<"$out")"; return 0; fi
        fi
    fi
    # this node's engine name for each kind of agent that is live (agent_name: a long one gets a hash)
    local enames="[]" ek
    for ek in $(jq -r '[(.result.agents // .agents // [])[]? | .agent // empty] | unique | .[]' <<<"$agents" 2>/dev/null); do
        enames="$(jq -c --arg x "$(agent_name "$ek" "$n" "$node")" '. + [$x]' <<<"$enames")"
    done
    # an agent the engine did not start, working in this checkout: never a second writer. The lane is read
    # after the agents: another node of it may start at this moment, and its agent is the lane's own
    if [ "$(jq -r '.adopted // false' <<<"$lj")" != true ]; then
        live="$(jq -r --arg c "$co" --arg w "$ws" --slurpfile lf <(read_json "$f" 2>/dev/null || printf '%s' "$lj") '$lf[0] as $l | [(.result.agents // .agents // [])[]?
            | select(if $c != "" then ((.cwd // "") == $c) or ((.cwd // "") | startswith($c + "/")) else ((.pane_id // "") | startswith($w + ":")) end)
            | select(.name as $a | .pane_id as $p | any(($l.owned // [])[]; .kind == "agent" and .name == $a and ((.pane // "") == "" or .pane == $p) and (.status | IN("owned", "creating"))) | not)
            # an agent with this node'"'"'s engine name (kind-lane-node) is replaced below
            | select(.name | IN($en[]) | not)][0] // empty | "\(.name), pane \(.pane_id)"' --argjson en "$enames" <<<"$agents")"
        [ -z "$live" ] || { release_claim "an agent not started by the engine works in the checkout ($live)"; printf 'WAIT %s an agent not started by the engine works in the checkout (%s)\n' "$n" "$live"; return 0; }
    fi
    cap="${HERDR_GRAPH_CAP:-}"
    if [ -z "$pend" ] && [ -n "$cap" ] && [ $(($(jq '[(.result.agents // .agents // [])[]?] | length' <<<"$agents") + starts)) -ge "$cap" ]; then
        release_claim "agent cap $cap reached"; printf 'WAIT %s agent cap %s reached\n' "$n" "$cap"; return 0
    fi
    want="${want:-$(jq -r --arg n "$node" '.graph[$n].kind // ""' <<<"$lj")}"
    # the preferred-agents setting of the lane's session limits the kind (kind.sh, src/prefs.sh)
    # (the owner's session; a lane with no owner: kind.sh takes HERDR_GRAPH_SESSION, else this chat's)
    local kowner kargs=(--role "$role" --repo "$r" --lane "$n")
    kowner="$(lane_fields "$lj"; printf '%s' "$LF_OWNER")"
    [ -z "$kowner" ] || kargs+=(--graph-session "$(lane_session "" "$kowner")")
    [ -z "$want" ] || kargs+=(--kind "$want")
    # the lane's data mark: only a profile that may handle it (kind.sh --data, data-rules.sh pick)
    local dtags
    dtags="$(jq -r '(.data.tags // []) | join(",")' <<<"$lj")"
    [ -z "$dtags" ] || kargs+=(--data "$dtags")
    # the model override (lane.sh --input model.<node>=M, else model=M): the node's entry wins over the
    # lane's, the lane's over the role's model: (kind.sh --model); read at each start, retry and reopen
    local lmodel
    lmodel="$(jq -r --arg n "$node" '(.inputs // {}) | (."model.\($n)" // "") as $m | if $m != "" then $m else (.model // "") end' <<<"$lj")"
    [ -z "$lmodel" ] || kargs+=(--model "$lmodel")
    # a start that goes on keeps the agent it has: no kind is picked, no agent is made
    local rule tgt profile="" vfile="" tenv=() penvs="" kv mine="" acmd="" swhy="node $node did not run with it last"
    if [ -n "$pend" ]; then name="$pname" mine="$ppane"; else
    rule="$(jq -r --arg n "$node" '.graph[$n].kind_rule // ""' <<<"$lj")"
    tgt="$(jq -r --arg n "$node" '.nodes[.graph[$n].retry.to // ""].kind // ""' <<<"$lj")"
    # a review is never by the implementer's kind while another kind is allowed: a definition's
    # kind_rule other, and every reviewing role whose retry goes to a node that ran
    if [ -n "$tgt" ] && { [ "$rule" = other ] || [[ "$role" == *review* ]]; }; then kargs+=(--not "$tgt"); fi
    if ! out="$(bash "$HERE/kind.sh" ${kargs[@]+"${kargs[@]}"} 2>&1)"; then
        if grep -q "^NOT SIGNED IN: agy" <<<"$out"; then
            data_need "$(lane_session "" "$kowner")" "agy is not signed in: $n $node" \
                "Node $node of lane $n runs on agy. $(head -1 <<<"$out") Then: engine.sh start --lane $n --node $node." "$r" "$n"
        fi
        if grep -q "NO ALLOWED PROFILE" <<<"$out"; then
            data_need "$(lane_session "" "$kowner")" "No allowed profile: $n $node" \
                "Lane $n is marked $dtags. No agent profile on this computer may run its node $node: $(head -1 <<<"$out"). Allow a profile for $dtags (/herdr-graph-engineering:data-rules, in a terminal), then: engine.sh start --lane $n --node $node." "$r" "$n"
        fi
        fail_start "kind.sh: $(head -1 <<<"$out")"; return 1
    fi
    kind="$(awk '$1 == "KIND" {print $2; exit}' <<<"$out")"
    args="$(sed -n 's/^ARGS //p' <<<"$out" | head -1)"
    [ -n "$kind" ] || { fail_start "no agent kind can run $role"; return 1; }
    # a registered command (kind.sh COMMAND, src/agentcmd.sh): kind is its schema
    acmd="$(awk '$1 == "COMMAND" {print $2; exit}' <<<"$out")"
    if grep -q '^DIVERSITY-OFF' <<<"$out"; then
        # preferred-agents allows only the implementer's kind: a fresh agent of it runs the review
        # (its own name, kind-lane-node), and the lane says that kind diversity was off
        lane_sh note --repo "$r" --lane "$n" --node "$node" --text "kind diversity off: $(sed -n 's/^DIVERSITY-OFF: //p' <<<"$out" | head -1)" >/dev/null 2>&1
    elif grep -q '^SAME-KIND' <<<"$out"; then
        [ "$rule" != other ] || { fail_start "only the implementer's kind can run this review (the definition asks for another kind)"; return 1; }
        # kind.sh refuses a chosen or pinned same kind while another is allowed: no other kind is installed
        lane_sh note --repo "$r" --lane "$n" --node "$node" --text "same-model review: $kind is also the implementer's kind and no other allowed kind is installed" >/dev/null 2>&1
    fi
    name="$(agent_name "$kind" "$n" "$node")"
    # the profile (kind.sh PROFILE, ENV): its env and the session's profile go to herdr tab create --env;
    # the started agent verifies the profile itself into its verify file (data-rules.sh verify --self)
    profile="$(awk '$1 == "PROFILE" {print $2; exit}' <<<"$out")"
    penvs="$(sed -n 's/^ENV //p' <<<"$out")"
    while IFS= read -r kv; do [ -z "$kv" ] || tenv+=(--env "$kv"); done <<<"$penvs"
    if [ -n "$profile" ]; then
        vfile="$(lane_dir "$r")/protected/verify/$name.json"
        tenv+=(--env "HERDR_GRAPH_PROFILE=$profile" --env "HERDR_GRAPH_VERIFY_FILE=$vfile")
    fi
    # every lane agent carries the mark HERDR_GRAPH_LANE_AGENT (with or without a profile): the data guard
    # denies it the decisions of the user (data requests); the engine's rule file is the agent's too
    tenv+=(--env "HERDR_GRAPH_LANE_AGENT=1" --env "XDG_CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.config}" --env "HOME=$HOME")
    fi
    # a node that runs again (a retry): the lane's live, finished agent of that name gets the new brief
    # in its pane (a working or blocked one is a WAIT); Herdr refuses a second agent with the same name (agent_name_taken)
    # only the node's own previous agent: the lane owns it and the node ran with it last (.nodes[node].agent)
    [ -n "$mine" ] || mine="$(jq -r --arg a "$name" --slurpfile lf <(printf '%s' "$lj") --arg n "$node" '$lf[0] as $l | [(.result.agents // .agents // [])[]? | select(.name == $a) | select(($l.nodes[$n].agent // "") == $a)
        | select(.pane_id as $p | any(($l.owned // [])[]; .kind == "agent" and .name == $a and .status == "owned" and ((.pane // "") == "" or .pane == $p)))][0].pane_id // ""' <<<"$agents")"
    # an agent this node started that waited on its client's folder trust dialog (.trust) is the
    # node's own: reused once it is past the dialog, never a second start
    if [ -z "$mine" ]; then
        local trpane
        trpane="$(jq -r --arg a "$name" --arg t "$(jq -r --arg n "$node" '.nodes[$n].trust.agent // ""' <<<"$lj")" \
            'if $t == $a then [(.result.agents // .agents // [])[]? | select(.name == $a)][0].pane_id // "" else "" end' <<<"$agents")"
        [ -z "$trpane" ] || mine="$trpane"
    fi
    # the node's agent runs another command than the pick (claude, now claude-unsloth): never reused
    if [ -z "$pend" ] && [ -n "$mine" ] && [ "$(agentcmd_of "$lj" "$name")" != "$acmd" ]; then mine="" swhy="it runs another agent command"; fi
    # an agent of that name that a start of this lane left creating (the start stopped after the
    # agent was made: Addition 8) is the node's own too: engine.sh start made it in a tab with the
    # lane-agent mark. It gets a new owned entry (the creating one fails as a half-finished start)
    # and is reused, never a second start. Only of the node's kind and in the lane checkout (else in
    # the lane's workspace).
    if [ -z "$mine" ]; then
        local hent hpane hcwd hkind hcmd
        IFS=$'\x1f' read -r hent hpane hcwd hkind hcmd < <(jq -r --arg a "$name" --slurpfile lf <(printf '%s' "$lj") '$lf[0] as $l
            | ([($l.owned // [])[] | select(.kind == "agent" and .status == "creating" and (.name // "") == $a)] | last) as $c | $c.n as $e
            | if $e == null then empty else ([(.result.agents // .agents // [])[]? | select(.name == $a)][0] // empty)
              | [($e | tostring), (.pane_id // ""), (.cwd // ""), (.agent // ""), ($c.command // "")] | join("\u001f") end' <<<"$agents")
        if [ -n "$hpane" ] && [ "$hkind" = "$kind" ] && [ "$hcmd" = "$acmd" ] && { { [ -n "$co" ] && { [ "$hcwd" = "$co" ] || [ "${hcwd#"$co"/}" != "$hcwd" ]; }; } ||
            { [ -z "$co" ] && [ "${hpane#"$ws":}" != "$hpane" ]; }; }; then
            hent="$(lane_sh own --repo "$r" --lane "$n" --kind agent --intent --id "$name" ${acmd:+--agent-command "$acmd"} | awk '/^ENTRY/ {print $2}')"
            lane_sh own --repo "$r" --lane "$n" --kind agent --entry "$hent" --id "$name" --pane "$hpane" \
                --node "$node" --request "$(jq -cn --arg k "$kind" '{kind: $k}')" >/dev/null
            settle_half "$name" "$hent"
            mine="$hpane"
        fi
    fi
    # an agent of that name the lane does not own (started or briefed outside engine.sh start): first
    # recorded as the lane's (lane.sh own), then disposed of by the prune rules (dispose.sh
    # --superseded: never a working or blocked one) and a fresh one starts. It is never adopted: its
    # pane has no lane-agent mark. The pane of the node's own agent at its trust dialog (.trust, above)
    # is one engine.sh start made, with the mark.
    local fname fpane fcwd fkind fent
    if [ -z "$mine" ]; then
        # this node's engine name of any kind (kind-lane-node), not owned by the lane: the second-writer
        # check above let it pass, so it is settled here
        IFS=$'\x1f' read -r fname fpane fcwd fkind < <(jq -r --arg a "$name" --argjson en "$enames" --slurpfile lf <(printf '%s' "$lj") '$lf[0] as $l |
            [(.result.agents // .agents // [])[]? | select(.name == $a or (.name | IN($en[])))
             | select(.name as $x | .pane_id as $p | any(($l.owned // [])[]; .kind == "agent" and .name == $x and .status == "owned" and ((.pane // "") == "" or .pane == $p)) | not)]
            | (map(select(.name == $a)) + .)[0] // empty
            | [.name, (.pane_id // ""), (.cwd // ""), (.agent // "")] | join("\u001f")' <<<"$agents")
        if [ -n "$fpane" ]; then
            fent="$(lane_sh own --repo "$r" --lane "$n" --kind agent --intent --id "$fname" | awk '/^ENTRY/ {print $2}')"
            lane_sh own --repo "$r" --lane "$n" --kind agent --entry "$fent" --id "$fname" --pane "$fpane" >/dev/null
            settle_half "$fname" "$fent"
            # never adopted, also in the lane checkout: its pane was not made with the lane-agent mark
            # (HERDR_GRAPH_LANE_AGENT), and a running process cannot get it, so the data guard would not
            # see it as a lane agent. A fresh one starts in a tab made with the mark.
            if out="$(bash "$HERE/dispose.sh" --repo "$r" --lane "$n" --superseded --entry "$fent" 2>&1)"; then
                printf 'DID %s disposed of %s (pane %s): not started by the lane, so it has no lane-agent mark (cwd %s, kind %s); a fresh one starts\n' "$n" "$fname" "$fpane" "${fcwd:-unknown}" "${fkind:-unknown}"
            else
                release_claim
                printf 'WAIT %s %s (pane %s) is not the lane'"'"'s (cwd %s, kind %s) and is not disposed of yet: %s; next: the next tick\n' "$n" "$fname" "$fpane" "${fcwd:-unknown}" "${fkind:-unknown}" "$(head -1 <<<"$out")"
                return 0
            fi
        fi
        # an agent of that name the lane owns but the node did not run with last is never reused (its
        # chat is another run's): disposed of by the prune rules (a working or blocked one is a WAIT),
        # then a fresh one starts; never a final refusal
        if [ -z "$mine" ] && [ -z "$fpane" ]; then
            IFS=$'\x1f' read -r fpane fent < <(jq -r --arg a "$name" --slurpfile lf <(printf '%s' "$lj") '$lf[0] as $l | [(.result.agents // .agents // [])[]? | select(.name == $a)
                | .pane_id as $p | ([($l.owned // [])[] | select(.kind == "agent" and .name == $a and .status == "owned" and ((.pane // "") == "" or .pane == $p)) | .n][0]) as $e
                | select($e != null) | [(.pane_id // ""), ($e | tostring)] | join("\u001f")][0] // empty' <<<"$agents")
            if [ -n "$fpane" ] && [ -n "$fent" ]; then
                if out="$(bash "$HERE/dispose.sh" --repo "$r" --lane "$n" --superseded --entry "$fent" 2>&1)"; then
                    printf 'DID %s disposed of %s (pane %s): %s; a fresh one starts\n' "$n" "$name" "$fpane" "$swhy"
                else
                    release_claim
                    printf 'WAIT %s %s (pane %s) is not node %s'"'"'s previous agent and is not disposed of yet: %s; next: the next tick\n' "$n" "$name" "$fpane" "$node" "$(head -1 <<<"$out")"
                    return 0
                fi
            fi
        fi
    fi
    # a marked lane reuses its own agent only on a recorded profile that covers the mark and that
    # its own check verified; any other is stopped (also a working one) and a fresh one starts
    if [ -n "$mine" ] && [ -n "$dtags" ]; then
        local oent oprof dwhy ost0 dres
        IFS=$'\t' read -r oent oprof < <(read_json "$f" 2>/dev/null | jq -r --arg a "$name" --arg p "$mine" '[(.owned // [])[]
            | select(.kind == "agent" and .name == $a and .status == "owned" and ((.pane // "") == "" or .pane == $p))][-1] // empty
            | [(.n | tostring), (.profile // "")] | @tsv')
        dwhy=""
        if [ -z "$oprof" ]; then dwhy="it has no recorded profile"
        elif ! bash "$HERE/data-rules.sh" check --profile "$oprof" --tags "$dtags" >/dev/null 2>&1; then dwhy="its profile $oprof may not handle $dtags"
        else
            ost0="$(jq -r --arg a "$name" '[(.result.agents // .agents // [])[]? | select(.name == $a)][0].agent_status // "unknown"' <<<"$agents")"
            case "$ost0" in idle | done)
                # VERIFIED: recorded on its entry, so the sweep of the next tick keeps it
                if dres="$(verify_wait "$(lane_dir "$r")/protected/verify/$name.json" "$oprof")"; then
                    [ -z "$oent" ] || lane_sh own --repo "$r" --lane "$n" --kind agent --entry "$oent" --verified >/dev/null
                else dwhy="its profile $oprof is not verified ($dres)"; fi ;;
            esac
        fi
        if [ -n "$dwhy" ]; then
            if [ -n "$oent" ] && out="$(bash "$HERE/dispose.sh" --repo "$r" --lane "$n" --data-rules --entry "$oent" 2>&1)"; then
                printf 'DID %s disposed of %s (pane %s): data rules: the lane is marked %s and %s; a fresh one starts\n' "$n" "$name" "$mine" "$dtags" "$dwhy"
                mine=""
                # a start that went on picked no kind: the next one starts from the beginning
                if [ -n "$pend" ]; then pname=""; release_claim; return 0; fi
            else
                release_claim "data rules: $name may not run this lane ($dwhy) and is not stopped yet"
                printf 'WAIT %s %s (pane %s) may not run this lane (data rules: %s) and is not stopped yet: %s; next: the next tick\n' "$n" "$name" "$mine" "$dwhy" "$(head -1 <<<"${out:-no owned entry}")"
                return 0
            fi
        fi
    fi
    # a send that met the folder trust dialog: the dialog took it, so the agent has no brief
    if [ -n "$pend" ] && [[ "$bstep" == sending || "$bstep" == unsure ]] && trust_blocked "$pname" "$kind" "$agents"; then
        pane="$mine"
        start_step_done brief '{}' || { start_halted; return 1; }
        trust_wait
        return 0
    fi
    # a start stopped at or after its send: the agent may have the brief, so it is never sent blindly
    case "$bstep" in sending | unsure | sent)
        case "$(brief_evidence "$pend" "$agents")" in
            sent) bstep=sent ;;
            unsent) bstep=brief ;;
            wait) release_claim "its send was stopped; the engine looks at the agent again"
                printf 'WAIT %s %s: the send of the brief of %s was stopped; next: the next tick\n' "$n" "$node" "$pname"; return 1 ;;
            *) release_claim "its send was not confirmed, so it is never sent again by itself"
                printf 'WAIT %s %s: the send of the brief of %s was not confirmed; next: it works on it, or its pane is closed\n' "$n" "$node" "$pname"; return 1 ;;
        esac ;;
    esac
    [ -z "$mine" ] || start_listed
    if [ "$bstep" = sent ]; then pane="$mine"
    elif [ -n "$mine" ]; then
        # a working or blocked one keeps its turn: the retry waits
        local ost
        ost="$(jq -r --arg a "$name" '[(.result.agents // .agents // [])[]? | select(.name == $a)][0].agent_status // "unknown"' <<<"$agents")"
        ost="$(agent_turn "$name" "$ost" "$agents")"
        case "$ost" in idle | done) ;; *) if [ "$(jq -r --arg n "$node" '.nodes[$n].trust.agent // ""' <<<"$lj")" = "$name" ]; then
                local sess_t trtext dlg="$TRUST_DLG" trneed="" trold
                sess_t="$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")" trtext="$(trust_standing "$sess_t" "$r")"
                # a standing answer covers the dialog: answered here, the brief goes on the next start
                if [ "$ost" = blocked ] && [ -n "$trtext" ] && trust_apply "$n" "$node" "$name" "$mine" "$trtext" "$kind"; then
                    release_claim "its agent $name waits on $dlg in pane $mine"; return 0
                fi
                # another dialog (a permission prompt) is only the user's, and it gets an item of its own
                if [ "$ost" = blocked ] && ! trust_screen "$name" "$kind"; then
                    dlg="a dialog"
                    trold="$(jq -r --arg n "$node" '.nodes[$n].trust.need // ""' <<<"$lj")"
                    if [ -z "$trold" ] || [[ "$(jq -r --arg n "$node" '.nodes[$n].wait // ""' <<<"$lj")" != *"waits on $dlg in pane"* ]]; then
                        trneed="$(trust_need "$n" "$node" "$name" "$mine" "$dlg")" || true
                        [ -z "$trold" ] || [ -z "$trneed" ] || bash "$HERE/session.sh" del --session "$sess_t" --list needs --id "$trold" >/dev/null 2>&1 || true
                    fi
                fi
                lane_sh claim --repo "$r" --lane "$n" --node "$node" --release --pid "$me" --wait-reason "its agent $name waits on $dlg in pane $mine" ${trneed:+--trust "$name" --pane "$mine" --need "$trneed"} >/dev/null
                printf 'WAIT %s %s waits on %s in pane %s; next: the user answers it there (NEEDS YOU)\n' "$n" "$name" "$dlg" "$mine"; return 0
            fi
            release_claim "its agent $name is $ost, on a turn the engine did not start; it starts when the agent is idle"; printf 'WAIT %s the previous agent %s is %s; next: the next tick\n' "$n" "$name" "$ost"; return 0 ;; esac
        pane="$mine"
        # an agent that waited may hold the user's own words in its input box: the brief would join them
        if [ -n "$pend" ]; then case "$kind" in claude | codex)
            if box_text "$(agent_screen_ansi "$name")" "$kind"; then
                release_claim "its input box holds text"
                printf 'WAIT %s %s: the input box of %s (pane %s) holds text, so its brief is not sent; next: the box is empty\n' "$n" "$node" "$name" "$pane"; return 1
            fi ;;
        esac; fi
        tab="$(hx pane get "$pane" 2>/dev/null | jq -r '.result.pane.tab_id // ""')"
        [ -n "$tab" ] || tab="$(jq -r --arg n "$node" '.nodes[$n].tab // ""' <<<"$lj")"
        [ "$bstep" = brief ] || start_step_done agent "$(jq -cn --arg a "$name" --arg p "$pane" --arg t "$tab" --arg k "$kind" '{agent: $a, pane: $p, tab: $t, kind: $k}')" ||
            { start_halted; return 1; }
    else
    start_ok || { start_halted; return 1; }
    # a marked lane on a Claude profile without this plugin: its agent would have no tool guard, so none
    # starts; where the plugin is not known to be enabled, the guard is passed inline (ihooks)
    local ihooks=(SessionStart)
    if [ -n "$dtags" ] && [ "$kind" = claude ]; then
        local penv=() pmiss="" prc=2
        while IFS= read -r kv; do [ -z "$kv" ] || penv+=("$kv"); done <<<"$penvs"
        if [[ "$args" != *--plugin-dir* ]]; then pmiss="$(plugin_missing "$co" ${penv[@]+"${penv[@]}"})"; prc=$?; fi
        [ "$prc" -ne 2 ] || ihooks+=(PreToolUse)
        if [ "$prc" -eq 0 ]; then
            data_need "$(lane_session "" "$kowner")" "Plugin not enabled: $n $node" \
                "Lane $n is marked $dtags, and its node $node runs on profile $profile. In that profile the plugin herdr-graph-engineering $pmiss. No agent was started. Run that command, then: engine.sh start --lane $n --node $node." "$r" "$n"
            fail_start "data rules: in profile $profile the plugin herdr-graph-engineering $pmiss"; return 1
        fi
    fi
    # the tab, recorded around its create
    entry="$(lane_sh own --repo "$r" --lane "$n" --kind tab --intent --workspace "$ws" | awk '/^ENTRY/ {print $2}')"
    if [ -n "$vfile" ]; then
        mkdir -p "${vfile%/*}" && chmod 700 "$(lane_dir "$r")/protected" "${vfile%/*}" 2>/dev/null
        rm -f "$vfile"
    fi
    if ! out="$(hx tab create --workspace "$ws" ${co:+--cwd "$co"} --label "$node" --no-focus ${tenv[@]+"${tenv[@]}"} 2>&1)"; then
        lane_sh own --repo "$r" --lane "$n" --kind tab --entry "$entry" --failed "$(head -1 <<<"$out")" >/dev/null
        fail_start "herdr tab create: $(head -1 <<<"$out")"; return 1
    fi
    pane="$(jq -r '.result.root_pane.pane_id // ""' <<<"$out")"
    tab="$(jq -r '.result.tab.tab_id // ""' <<<"$out")"
    [ -n "$tab" ] || tab="$(hx pane get "$pane" 2>/dev/null | jq -r '.result.pane.tab_id // ""')"
    lane_sh own --repo "$r" --lane "$n" --kind tab --entry "$entry" --id "$tab" --workspace "$ws" >/dev/null
    # taken back, or the lane is gone: no agent, and the empty tab goes (a pause holds before the brief)
    if ! start_ok && [ "$START_NO" != paused ]; then
        [ "$START_NO" != lost ] || { ! hx tab close "$tab" >/dev/null 2>&1 || lane_sh own --repo "$r" --lane "$n" --kind tab --entry "$entry" --released "its start was taken back" >/dev/null 2>&1; }
        start_halted; return 1
    fi
    # the agent, recorded around its start; its hooks must request ticks, so no HERDR_GRAPH_IN_TICK
    entry="$(lane_sh own --repo "$r" --lane "$n" --kind agent --intent --id "$name" ${acmd:+--agent-command "$acmd"} | awk '/^ENTRY/ {print $2}')"
    if [ -n "$acmd" ] && ! out="$(agentcmd_pane "$pane" "$acmd" "$kind" "${HERDR_GRAPH_START_WAIT:-30}")"; then
        lane_sh own --repo "$r" --lane "$n" --kind agent --entry "$entry" --failed "$out" >/dev/null
        fail_start "$out"; return 1
    fi
    local deadline=$((SECONDS + ${HERDR_GRAPH_START_WAIT:-30})) aargs=()
    [ -z "$args" ] || read -r -a aargs <<<"$args"
    # a Claude agent on a profile gets the verify hook on its command line, in the lane settings of kind.sh.
    # A --settings in the profile's args wins over them (Claude Code uses only the last one): the check then
    # needs the plugin's own hook, and with neither the start of a marked lane fails (verify_wait)
    if [ -n "$profile" ] && [ "$kind" = claude ]; then
        local ai iset
        iset="$(inline_hooks "$LANE_CLAUDE_SETTINGS" ${ihooks[@]+"${ihooks[@]}"})"
        for ((ai = 0; ai < ${#aargs[@]}; ai++)); do
            [ -z "$iset" ] || [ "${aargs[ai]}" != "$LANE_CLAUDE_SETTINGS" ] || aargs[ai]="$iset"
        done
    fi
    until err="$(hx -u HERDR_GRAPH_IN_TICK -u CLAUDE_AUTOCOMPACT_PCT_OVERRIDE agent start "$name" --kind "$kind" --pane "$pane" ${aargs[@]+-- ${aargs[@]+"${aargs[@]}"}} 2>&1 >/dev/null)"; do
        if [[ "$err" == *agent_not_ready* ]]; then
            # it started, but waits on its client's folder trust dialog, or on another dialog
            lane_sh own --repo "$r" --lane "$n" --kind agent --entry "$entry" --id "$name" --pane "$pane" ${profile:+--profile "$profile"} \
                --node "$node" --request "$(jq -cn --arg t "$tab" --arg k "$kind" '{tab: $t, kind: $k}')" >/dev/null
            settle_half "$name" "$entry"
            trust_wait
            return 0
        fi
        # an answer that is an error with the agent there (a timeout on a busy computer): it started
        if [[ "$err" != *agent_pane_busy* ]] && hx agent list 2>/dev/null | jq -e --arg a "$name" --arg p "$pane" 'any((.result.agents // .agents // [])[]?; .name == $a and .pane_id == $p)' >/dev/null 2>&1; then break; fi
        if [[ "$err" != *agent_pane_busy* ]] || [ "$SECONDS" -ge "$deadline" ]; then
            lane_sh own --repo "$r" --lane "$n" --kind agent --entry "$entry" --failed "$(head -1 <<<"$err")" >/dev/null
            fail_start "herdr agent start $name: $(head -1 <<<"$err")"; return 1
        fi
        sleep 1
    done
    lane_sh own --repo "$r" --lane "$n" --kind agent --entry "$entry" --id "$name" --pane "$pane" ${profile:+--profile "$profile"} \
        --node "$node" --request "$(jq -cn --arg t "$tab" --arg k "$kind" '{tab: $t, kind: $k}')" >/dev/null
    settle_half "$name" "$entry"
    start_memos_drop "$r"
    start_listed
    # Herdr says that it started, but it shows the dialog: a brief sent now would go into it
    if trust_screen "$name" "$kind"; then trust_wait; return 0; fi
    # a marked lane: the brief goes only after the agent's own check says VERIFIED for its profile;
    # else the agent goes, the node waits (no other profile is tried) and the user gets one NEEDS YOU item
    if [ -n "$dtags" ]; then
        local vres
        if vres="$(verify_wait "$vfile" "$profile")"; then
            lane_sh own --repo "$r" --lane "$n" --kind agent --entry "$entry" --verified >/dev/null
        else
            bash "$HERE/dispose.sh" --repo "$r" --lane "$n" --data-rules --entry "$entry" >/dev/null 2>&1
            data_need "$(lane_session "" "$kowner")" "Profile not verified: $n $node" \
                "Lane $n is marked $dtags. Its agent $name started on profile $profile, and its own check said: $vres. The agent is gone and the node waits. Fix the profile's account or env (data-rules.sh status), then: engine.sh start --lane $n --node $node." "$r" "$n"
            fail_start "data rules: agent $name did not verify profile $profile: $vres"; return 1
        fi
    fi
    fi
    # paused, taken back or closed while the agent started: no brief
    [ "$bstep" = sent ] || start_ok || { start_halted; return 1; }
    # the brief, whole or not at all: written beside its name, checked, then renamed. Its report path is the
    # node's output, so its result file and a monitor's check log are read
    pname="$name"
    round="$(yq -r '.round // 0' "$f" 2>/dev/null)"
    mkdir -p "$(lane_dir "$r")/reports"
    if [ "$bstep" = sent ] || { [ "$bstep" = brief ] && jq -e --arg d "$round" '(.round // "") == $d' >/dev/null <<<"$pend" &&
        [ "$(cksum <"$(jq -r '.output | sub("\\.md$"; ".brief.md")' <<<"$pend")" 2>/dev/null | awk '{print $1 "-" $2}')" = "$(jq -r .sum <<<"$pend")" ]; }; then
        IFS=$'\x1f' read -r run bf < <(jq -r '[.run, (.output | sub("\\.md$"; ""))] | join("\u001f")' <<<"$pend")
    else
        bstep=""
        bf="$(lane_dir "$r")/reports/$n-$node-$(date -u +%Y%m%dT%H%M%S)"
        run="$(date +%s)-$(sh -c 'echo $$')"
        head="$(jq -r '.branch // ""' <<<"$lj")"
        [ -z "$head" ] || head="$(git -C "$r" rev-parse --verify -q "refs/heads/$head")" || head=""
        node_brief >"$bf.brief.part"
        if [[ "$(cat "$bf.brief.part")" != *$'\n## Brief\n'"$BRIEF_TEXT"* ]]; then
            rm -f "$bf.brief.part"
            fail_start "the brief file could not be written with the lane's own text"; return 1
        fi
        mv -f "$bf.brief.part" "$bf.brief.md"
        sum="$(cksum <"$bf.brief.md" | awk '{print $1 "-" $2}')"
        start_step_done brief "$(jq -cn --arg r "$run" --arg o "$bf.md" --arg h "$head" --arg s "$sum" --arg d "$round" '{run: $r, output: $o, head: $h, sum: $s, round: $d}')" ||
            { start_halted; return 1; }
    fi
    if [ "$bstep" != sent ]; then
        start_ok || { start_halted; return 1; }
        start_step_done sending "$(hx agent list 2>/dev/null | jq -c --arg a "$name" '{seq: ([(.result.agents // [])[] | select(.name == $a)][0].state_change_seq // "" | tostring)}')" ||
            { start_halted; return 1; }
        out="$(bash "$HERE/brief.sh" send --agent "$name" --pane "$pane" --file "$bf.brief.md" 2>&1)"; rc=$?
        # blocked, or not confirmed: its folder trust dialog came up, so the agent has no brief
        case "$rc" in 3 | 5) if trust_blocked "$name" "$kind"; then start_step_done brief '{}'; trust_wait; return 0; fi ;; esac
        case "$rc" in
            0) start_step_done sent '{}' || { start_halted; return 1; } ;;
            5) # the agent may have it: never sent again by itself (brief_evidence)
                start_step_done unsure '{}'
                release_claim "its send was not confirmed, so it is never sent again by itself"
                printf 'WAIT %s %s: brief.sh: %s\n' "$n" "$node" "$(head -1 <<<"$out")"; return 1 ;;
            *) # nothing was sent: the next tick tries again
                start_step_done brief '{}'
                release_claim "$(head -1 <<<"$out")"
                printf 'WAIT %s %s: brief.sh: %s; next: the next tick\n' "$n" "$node" "$(head -1 <<<"$out")"; return 1 ;;
        esac
    fi
    # only now the node runs: its agent has the brief
    start_memos_drop "$r"
    lane_sh node --repo "$r" --lane "$n" --node "$node" --status running --run-id "$run" --agent "$name" --tab "$tab" --kind "$kind" --output "$bf.md" >/dev/null 2>&1 ||
        { printf 'WAIT %s %s: %s has its brief, but running is not recorded yet; next: the next tick\n' "$n" "$node" "$name"; return 1; }
    # the node runs, so its agent is past the folder trust dialog: that NEEDS YOU item is done (only
    # that item, by its id: the lane's other needs stay)
    local doneneed
    doneneed="$(jq -r --arg n "$node" '.nodes[$n].trust.need // ""' <<<"$lj")"
    [ -z "$doneneed" ] || bash "$HERE/session.sh" del --session "$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")" \
        --list needs --id "$doneneed" >/dev/null 2>&1 || true
    data_need_done "$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")" "$n" "$node"
    [ -z "$acmd" ] || lane_sh note --repo "$r" --lane "$n" --node "$node" --text "runs the registered command $acmd (schema $kind)" >/dev/null 2>&1
    printf 'STARTED %s %s %s%s\n' "$n" "$node" "$name" "${acmd:+ (command $acmd)}"
}

# env_waits LANE-JSON NODE: 0 while a node with an input waits for the pull request head's
# environment: the lane has an env input and the node has no env step that passed (await-env.sh
# records it; a new run of the node clears its steps, so a retry waits for the new head)
env_waits() {
    jq -e --arg n "$2" '(.graph[$n].input // null) != null and ((.inputs.env // "") | IN("", "none") | not)
        and ([(.nodes[$n].steps // [])[] | select(.name == "env" and .result == "pass")] | length) == 0' <<<"$1" >/dev/null 2>&1
}
# env_url LANE-JSON NODE: the url of the environment await-env.sh found, or nothing
env_url() {
    jq -r --arg n "$2" '[(.nodes[$n].steps // [])[] | select(.name == "env" and .result == "pass") | .ref][-1] // ""' <<<"$1"
}

# start_ready REPO FILE: for an open lane, start what is ready (E.5) or print who must act
start_ready() {
    local r="$1" f="$2" n lj line node type rest sess pid again=0 pane out gponly iref late
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    lane_fields "$lj"; n="$LF_LANE"
    # a mark on the lane stops each agent whose profile does not cover it (data rules, phase 3)
    case "$lj" in (*'"data"'*) data_sweep "$r" "$n" "$lj"; lj="$(read_json "$f" 2>/dev/null)" || return 0 ;; esac
    # a start whose process died, or that runs too long; one that runs is left alone (src/startjob.sh)
    claims_step "$r" "$n" "$f" "$lj"
    # a node an older release recorded running with no brief sent
    case "$lj" in (*'"running"'*) brief_unsent "$r" "$n" "$f" "$lj" ;; esac
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    # its open questions: decided, or put to the user (not again in a recursion)
    case "$lj" in (*'"answer": null'*|*'"answer":null'*)
        if [ "${START_DEPTH:-0}" -eq 0 ]; then ask_waiting "$r" "$n" "$lj"; lj="$(read_json "$f" 2>/dev/null)" || return 0; fi ;;
    esac
    local readyout rc=0
    # ready.sh prints a line this step acts on (READY, SKIP, HOLD) only for a node that can start: a
    # waiting node (no status counts as waiting) whose needs are done or skipped, one with an input,
    # or a poster. A lane with none starts no ready.sh: it could only print NOTHING READY or ALL NODES
    # DONE, which this step ignores (a jq error runs ready.sh as before)
    jq -e '. as $l | any(($l.graph // {}) | to_entries[]; .key as $n | .value as $g
        | (($l.nodes[$n].status // "waiting") == "waiting")
          and ((($g.input // null) != null) or (($g.agent // "") == "poster")
               or all(($g.needs // [])[]; (($l.nodes[.].status // "") | IN("done", "skipped")))))' >/dev/null 2>&1 <<<"$lj" || rc=$?
    if [ "$rc" -eq 1 ]; then fail_route "$r" "$f"; return 0; fi
    readyout="$(bash "$HERE/ready.sh" --repo "$r" --lane "$n" 2>/dev/null)"
    while IFS= read -r line; do
        # a node that runs only with an input the lane does not have (the browser check without a
        # url): skipped by when, at once, so it never holds the lane
        if [[ "$line" =~ ^SKIP\ ([a-z][a-z0-9-]*)\ \(input\ ([a-z_]+)\ not\ given\)$ ]]; then
            lane_sh node --repo "$r" --lane "$n" --node "${BASH_REMATCH[1]}" --status skipped --by when \
                --text "input ${BASH_REMATCH[2]} not given" >/dev/null 2>&1 &&
                { printf 'DID %s skipped %s: input %s not given\n' "$n" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"; MOVED=1; }
            continue
        fi
        # a post step with nothing to post to (no open pull request, a plan review): skipped by
        # when at once, so it never holds the lane
        if [[ "$line" =~ ^SKIP\ ([a-z][a-z0-9-]*)\ \((no\ open\ pull\ request|a\ plan\ review\ does\ not\ post)\)$ ]]; then
            lane_sh node --repo "$r" --lane "$n" --node "${BASH_REMATCH[1]}" --status skipped --by when \
                --text "${BASH_REMATCH[2]}" >/dev/null 2>&1 &&
                { printf 'DID %s skipped %s: %s\n' "$n" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"; MOVED=1; }
            continue
        fi
        # the post step of a review the user skipped before it started (lane.sh node --status skipped
        # --by user on a waiting node): no round to post, so skipped by when, and it never holds the lane
        if [[ "$line" =~ ^SKIP\ ([a-z][a-z0-9-]*)\ \(a\ node\ it\ needs\ was\ skipped\)$ ]] &&
            jq -e --arg p "${BASH_REMATCH[1]}" "$STATE_JQ"' post_of($p) as $v | $v != null and (.nodes[$v].status // "") == "skipped" and (.nodes[$v].by // "") == "user"' >/dev/null 2>&1 <<<"$lj"; then
            lane_sh node --repo "$r" --lane "$n" --node "${BASH_REMATCH[1]}" --status skipped --by when \
                --text "its review was skipped by the user" >/dev/null 2>&1 &&
                { printf 'DID %s skipped %s: its review was skipped by the user\n' "$n" "${BASH_REMATCH[1]}"; MOVED=1; }
            continue
        fi
        # a poster after a human node that said no (do not post): skipped by when, so the lane ends
        if [[ "$line" =~ ^SKIP\ ([a-z][a-z0-9-]*)\ \(when\ pass\ does\ not\ hold\)$ ]] &&
            jq -e --arg p "${BASH_REMATCH[1]}" '.graph as $g | . as $l | $g[$p].agent == "poster"
                and any(($g[$p].needs // [])[]; $g[.].human != null and $l.nodes[.].status == "done" and $l.nodes[.].result == "fail")' >/dev/null 2>&1 <<<"$lj"; then
            lane_sh node --repo "$r" --lane "$n" --node "${BASH_REMATCH[1]}" --status skipped --by when \
                --text "it is not posted" >/dev/null 2>&1 &&
                { printf 'DID %s skipped %s: it is not posted\n' "$n" "${BASH_REMATCH[1]}"; MOVED=1; }
            continue
        fi
        # under gate-policy none, a review or post step after a skipped gate is skipped by the setting
        # too (ready.sh says "a node it needs was skipped" or "when pass does not hold")
        if [[ "$line" =~ ^SKIP\ ([a-z][a-z0-9-]*)\ \((a\ node\ it\ needs\ was\ skipped|when\ .*\ does\ not\ hold)\)$ ]]; then
            node="${BASH_REMATCH[1]}"
            type=agent; [ "$(jq -r --arg n "$node" '.graph[$n].gate // "" | type' <<<"$lj")" != string ] || [ -z "$(jq -r --arg n "$node" '.graph[$n].gate // ""' <<<"$lj")" ] || type=gate
            line="READY $node $type"
            gponly=1
        else gponly=""; fi
        # a post step on a moved head: the review runs again first (ready.sh)
        case "$line" in READY\ *) ;; HOLD\ *) printf 'DO %s %s\n' "$n" "$line"; continue ;; *) continue ;; esac
        read -r _ node type rest <<<"$line"
        # gate-policy none (src/gatepolicy.sh gp_none): a gate, a review or a review's post step is
        # skipped by the setting at the moment it would start (item 21)
        if [ "$type" = gate ] || { [ "$type" = agent ] && jq -e --arg n "$node" "$STATE_JQ"' (.graph[$n].agent // "") as $a
                | ($a | IN("reviewer", "pr-reviewer")) or ($a == "poster" and post_of($n) != null)' >/dev/null 2>&1 <<<"$lj"; }; then
            if [ -z "${sess:-}" ]; then sess="$(lane_session "" "$(lane_fields "$lj"; printf '%s' "$LF_OWNER")")"; fi
            if gp_none "$sess" "$r" "$n"; then
                if lane_sh node --repo "$r" --lane "$n" --node "$node" --status skipped --by setting --text "gate-policy none" >/dev/null 2>&1; then
                    printf 'DID %s %s %s skipped (gate-policy none)\n' "$n" "$type" "$node"; MOVED=1 again=1
                else printf 'DO %s %s %s; why: recording the skip of %s (gate-policy none) failed\n' "$n" "$type" "$node" "$node"; fi
                continue
            fi
        fi
        # a SKIP line that gate-policy none did not take: the engine leaves it as before
        [ -z "$gponly" ] || continue
        case "$type" in
        agent)
            # the user answered an older question to post: their word decides, never the tick
            if [ "$rest" = poster ] && user_answered "$n" "$node" "$lj" ""; then :
            elif env_waits "$lj" "$node"; then
                printf 'DO %s await-env %s; why: the env input asks for the pull request head'"'"'s environment first (await-env.sh --lane %s --node %s)\n' "$n" "$node" "$n" "$node"
            # the old "does not own" refusals are no longer final: start_node disposes of that agent and starts a fresh one
            elif [ -n "$(jq -r --arg n "$node" '.nodes[$n].start_error // "" | select(test("does not own") | not)' <<<"$lj")" ]; then
                printf 'DO %s start %s %s; why: %s\n' "$n" "$node" "$rest" "$(jq -r --arg n "$node" '.nodes[$n].start_error' <<<"$lj")"
            else
                # an agent with no brief for too long is said before the try (a try can be stopped too), else after it
                late=0; ! brief_late "$r" "$n" "$node" "$f" || late=1
                if start_launch "$r" "$n" "$node" "$lj" "$late"; then MOVED=1
                elif [ "$late" -eq 0 ]; then brief_late "$r" "$n" "$node" "$f"; fi
            fi ;;
        gate)
            # the gates setting is off for the lane (src/afk.sh gates_state): skipped by the setting,
            # never started; merge.sh counts that skip as passed and says "(gates off)"
            if [ -z "${sess:-}" ]; then sess="$(lane_session "" "$(lane_fields "$lj"; printf '%s' "$LF_OWNER")")"; fi
            case "$(gates_state "$sess" "$r" "$n")" in off*)
                if lane_sh node --repo "$r" --lane "$n" --node "$node" --status skipped --by setting --text "gates off" >/dev/null 2>&1; then
                    printf 'DID %s gate %s skipped (gates off)\n' "$n" "$node"; MOVED=1 again=1
                else printf 'DO %s gate %s; why: recording the skip of gate %s (gates off) failed\n' "$n" "$node" "$node"; fi
                continue ;;
            esac
            # a gate of "true" (or empty) has nothing to run: it passes at once, with no tab
            case "$rest" in "" | true)
                if lane_sh node --repo "$r" --lane "$n" --node "$node" --status "done" --result pass --exit 0 \
                    --note "passed at once by the engine: the gate command is ${rest:-empty}" >/dev/null 2>&1; then
                    printf 'DID %s gate %s passed at once (%s)\n' "$n" "$node" "${rest:-empty}"; MOVED=1 again=1
                else printf 'DO %s gate %s; why: recording the pass of gate %s failed\n' "$n" "$node" "${rest:-empty}"; fi
                continue ;;
            esac
            pane="$(jq -r '.gate_pane // ""' <<<"$lj")"
            # no gate pane: the engine opens the gate tab in the lane's workspace itself
            [ -n "$pane" ] || pane="$(gate_tab "$r" "$n" "$node" "$lj")" || { printf 'DO %s gate %s; why: %s\n' "$n" "$node" "$pane"; continue; }
            if out="$(env -u HERDR_GRAPH_IN_TICK bash "$HERE/gate.sh" --repo "$r" --lane "$n" --node "$node" --pane "$pane" --detach 2>&1)"; then
                printf 'DID %s gate %s started\n' "$n" "$node"; MOVED=1
            else printf 'DO %s gate %s; why: gate.sh: %s\n' "$n" "$node" "$(head -1 <<<"$out")"; fi ;;
        pr)
            # the implementer it needs passed with "<head> <pull request url>" (recorded by hand, by
            # report.sh or by the engine): the pr node is recorded from it when that evidence still holds
            iref="$(jq -r --arg k "$node" '. as $l | [($l.graph[$k].needs // [])[] | $l.nodes[.] // {}
                | select(.status == "done" and (.result // "") == "pass" and ((.ref // "") | test("^[0-9a-f]{7,40} https?://")))
                | .ref][0] // ""' <<<"$lj")"
            if [ -n "$iref" ] && out="$(impl_evidence "$r" "$lj" "$iref")"; then
                if [ -z "${sess:-}" ]; then sess="$(lane_session "" "$(lane_fields "$lj"; printf '%s' "$LF_OWNER")")"; fi
                if record_node "$r" "$n" "$sess" "$node" "$out" "the implementer pushed $(cut -d' ' -f1 <<<"$iref") and opened it"; then
                    lane_sh set --repo "$r" --lane "$n" --key pr --value "$out" >/dev/null 2>&1
                    printf 'DID %s recorded %s pass %s\n' "$n" "$node" "$out"; MOVED=1 again=1
                    continue
                fi
            fi
            printf 'DO %s pr %s: push the lane branch, open or update its draft pull request, then record the node (references/running.md, pr node)\n' "$n" "$node" ;;
        human)
                # a decision of the orchestrator, or held for a person (human_step); at a plan approval node it is
                # about its finished plan (lane.sh plan)
                pref="$(jq -r --arg k "$node" "$STATE_JQ"' . as $l | if (plan_approval_node($k) | not)
                    or any((.questions // [])[]; .answer == null and .purpose == "plan-approval" and (.node // "") == $k) then ""
                    else [upstream($k)[] | . as $u | select($l | isplan($u)) | $l.nodes[$u] // {}
                          | select(.status == "done" and ((.ref // "") | test("^/.*\\.(md|html)$")))
                          | {p: ((.node // "") | test("^(re)?plan($|-)")), ref}] | (map(select(.p)) + .)[0].ref // "" end' <<<"$lj" 2>/dev/null)"
                human_step "$r" "$n" "$node" "$lj" "$pref" "$(sed -n "s/^PERSON $node \\([a-z]*\\):.*/\\1/p" <<<"$readyout")" ;;
        step) start_step "$r" "$n" "$node" "$rest" "$lj" && MOVED=1 ;;
        esac
    done <<<"$readyout"
    # a gate that passed at once makes its next node ready: started in this same tick
    if [ "$again" -eq 1 ] && [ "${START_DEPTH:-0}" -lt 4 ]; then
        START_DEPTH=$(( ${START_DEPTH:-0} + 1 )) start_ready "$r" "$f"
        return 0
    fi
    fail_route "$r" "$f"
}

# user_answered LANE NODE LANE-JSON [PLAN] [SOURCE]: true when the user answered the question of this run
# of NODE (the same round of the lane; a plan: about that file) and its result is not recorded yet. The
# engine never asks that again; HERDR_GRAPH_REARM seconds (60) after the answer it says so in a DO line,
# whose event comes again while it holds (src/events.sh do_events). A dismissed question is no answer.
user_answered() {
    local n="$1" node="$2" q_id="" since=""
    IFS=$'\t' read -r q_id since < <(jq -r --arg n "$node" --arg p "${4:-}" --arg s "${5:-}" --argjson now "$(date +%s)" '(.round // 0) as $rd
        | [(.questions // [])[] | select((.node // "") == $n and .kind == "human" and .answer != null and .withdrawn != true and .round == $rd
            and ($s == "" or .source == $s) and ($p == "" or (.ref // $p) == $p))][-1] // empty
        | "\(.id)\t\($now - ((.answered_at // "") | try fromdate catch 0))"' <<<"$3" 2>/dev/null)
    [ -n "$q_id" ] || return 1
    if [ "${since:-0}" -lt "${HERDR_GRAPH_REARM:-60}" ]; then
        printf 'WAIT %s question %s of %s has an answer; next: the orchestrator records %s\n' "$n" "$q_id" "$node" "$node"
    else
        printf 'DO %s ask-answered %s: question %s has an answer; do what it says and record %s (lane.sh node --lane %s --node %s), or ask again\n' "$n" "$node" "$q_id" "$node" "$n" "$node"
    fi
}

# lane_afk LANE-JSON: 0 while AFK is on for the session of the lane
lane_afk() { [ "$(afk_json "$(lane_session "" "$(jq -r '.owner // ""' <<<"$1")")" | jq -r .state)" = on ]; }

# around LANE NODE REASON WHAT: AFK is on, and the item of NODE waits for the user under NEEDS YOU. In place of the line
# that asks: the orchestrator works around it (references/needs-person.md). The same line at each tick, so one event
around() { printf 'DO %s around %s: only the user can do it (%s): %s; it waits under NEEDS YOU: open no dialog, never try it in another way, and go on with the other lanes\n' "$1" "$2" "$3" "${4%%$'\n'*}"; }

# human_step REPO LANE NODE LANE-JSON PLAN REASON: a ready human node. No REASON (ready.sh PERSON line): the
# orchestrator decides it now, with AFK on and off. With one: the question of this run of the node, once (the
# plan PLAN: lane.sh plan), with AFK on and off. With AFK on no line asks the user: it waits (around).
human_step() {
    local r="$1" n="$2" node="$3" lj="$4" plan="${5:-}" why="${6:-}" out text
    if user_answered "$n" "$node" "$lj" "$plan"; then return 0; fi
    text="$(jq -r --arg n "$node" '.graph[$n].human' <<<"$lj")"
    if [ -z "$why" ]; then
        [ -z "$plan" ] || lane_sh plan --repo "$r" --lane "$n" --node "$node" --ref "$plan" >/dev/null 2>&1 || true
        printf 'DO %s decide %s: %s; take the recommended option, record it (decide.sh add --class %s), then the node\n' "$n" "$node" "${text%%$'\n'*}" "$([ -n "$plan" ] && echo plan-approval || echo human-node)"
        return 0
    fi
    if [ -n "$plan" ] && [ -f "$plan" ]; then out="$(lane_sh plan --repo "$r" --lane "$n" --node "$node" --ref "$plan" --person "$why" 2>&1)"
    else out="$(lane_sh ask --repo "$r" --lane "$n" --person "$why" --kind human --by engine --node "$node" --title "$node" --text "$text" 2>&1)"; fi || {
        printf 'DO %s ask-unrecorded %s: %s; why: its question could not be recorded: %s\n' "$n" "$node" "${text%%$'\n'*}" "$(tail -1 <<<"$out")"
        return 0
    }
    MOVED=1
    # the text of its open question, as ask_waiting names it at the next tick
    text="$(read_json "$(lane_file "$r" "$n")" | jq -r --arg n "$node" --arg t "$text" '[(.questions // [])[] | select(.answer == null and .node == $n) | .text][0] // $t')"
    if lane_afk "$lj"; then around "$n" "$node" "$why" "$text"; else printf 'DO %s ask %s: %s\n' "$n" "$node" "${text%%$'\n'*}"; fi
}

# afk_post_decided REPO LANE NODE LANE-JSON: a post step the tick started while AFK is on for the lane
# is recorded as a decision (start-node), so the user sees it on return.
# It posts the lane's own review round on the lane's own pull request: a routine step.
# Any other node, or AFK off: nothing to record.
afk_post_decided() {
    local r="$1" n="$2" node="$3" lj="$4" sess rev
    rev="$(jq -r --arg n "$node" "$STATE_JQ$HUMAN_JQ"'select(post_step(.graph; $n)) | post_of($n) as $r | "round \(round_of($r)) of \($r)"' <<<"$lj" 2>/dev/null)"
    [ -n "$rev" ] || return 0
    sess="$(lane_session "" "$(lane_fields "$lj"; printf '%s' "$LF_OWNER")")"
    [ "$(afk_json "$sess" | jq -r .state)" = on ] || return 0
    # once per round: a start the tick reports again (already started) records nothing more
    ! bash "$HERE/decide.sh" list --session "$sess" --json 2>/dev/null | jq -e --arg l "$n" --arg n "$node" --arg w "posted $rev to the lane's own pull request" \
        'any(.[]; .lane == $l and .node == $n and .class == "start-node" and .what == $w)' >/dev/null 2>&1 || return 0
    bash "$HERE/decide.sh" add --session "$sess" --class start-node --lane "$n" --repo "$r" --node "$node" \
        --what "posted $rev to the lane's own pull request" \
        --why "a lane's own review round on its own draft pull request is a routine step of the lane, the same as with AFK off" \
        --reversible yes --undo "delete the posted review and its comments on the pull request" >/dev/null 2>&1 || true
    return 0
}

# ask_waiting REPO LANE LANE-JSON: a line at each tick for each open question. One with a reason that needs a
# person (question_person) and that nobody put to the user yet: DO ask, or with AFK on DO around (no line asks the
# user then). A step of the user that came up under AFK opens its window now that the user is back. Every other one is a question of an
# older release or of an agent: the orchestrator decides it now (DO decide). Nothing is deleted. The quiet kinds
# (close, cleanup, merged-early) and the kinds with a step of their own (start, merge) get no line; an advice only
# becomes a note, a hold-release goes with its hold (hold_release).
ask_waiting() {
    local r="$1" n="$2" lj="$3" sess q_id node how text p afk=false
    sess="$(lane_session "" "$(lane_fields "$lj"; printf '%s' "$LF_OWNER")")"
    [ "$(afk_json "$sess" | jq -r .state)" != on ] || afk=true
    while IFS=$'\x1f' read -r q_id node how p text; do
        case "$how" in
        decide) printf 'DO %s decide %s: %s; answer question %s (lane.sh answer --lane %s --id %s --by orchestrator --text TEXT), record it (decide.sh add), go on\n' "$n" "$node" "$text" "$q_id" "$n" "$q_id" ;;
        advice) lane_sh note --repo "$r" --lane "$n" --text "advice: $text" >/dev/null 2>&1
                lane_sh withdraw --repo "$r" --lane "$n" --id "$q_id" --reason "a note; the lane goes on" >/dev/null 2>&1 ;;
        post) lane_sh withdraw --repo "$r" --lane "$n" --id "$q_id" --reason "a lane's own review round needs no word of the user: the engine posts it" >/dev/null 2>&1 ;;
        ask) printf 'DO %s ask %s: %s\n' "$n" "$node" "$text" ;;
        around) around "$n" "$node" "$p" "$text" ;;
        open) step_open "$r" "$n" "$node" "$lj" ;;
        esac
    done < <(jq -r --argjson afk "$afk" --argjson lim "$(person_limits "$sess" "$r" "$n")" "$STATE_JQ$HUMAN_JQ$PERSON_JQ"'. as $l | (.questions // [])[]
        | select(.answer == null and ((.kind // "") | IN("close", "cleanup", "merged-early", "start", "merge", "hold-release") | not)) | . as $q
        | ($l | question_person($q; $lim)) as $p
        | (if .kind == "advice" then "advice"
           elif .source == "afk-waits" and $l.graph[.node // ""].human == null then "post"
           elif $p == "" then "decide"
           elif $afk then (if (.engine // "") != "" or .plan == true then "around" else empty end)
           elif .held == true then "open"
           elif .asked_at == null and (.engine // "") != "" then "ask" else empty end) as $how
        | [(.id | tostring), (if (.node // "") != "" then .node else "q\(.id)" end), $how, $p, (.text // "" | split("\n")[0])] | join("\u001f")' <<<"$lj" 2>/dev/null)
}

# gate_tab REPO LANE NODE LANE-JSON: open the lane's gate tab in its workspace (herdr tab create),
# recorded around its create (lane.sh own), and keep its pane as the lane's gate pane. Prints the
# pane, else why not (exit 1).
gate_tab() {
    local r="$1" n="$2" node="$3" lj="$4" ws co entry out pane tab
    ws="$(jq -r '[(.owned // [])[] | select(.status == "owned" and (.kind == "worktree" or .kind == "workspace") and (.workspace // "") != "")][-1].workspace // ""' <<<"$lj")"
    co="$(jq -r '[(.owned // [])[] | select(.status == "owned" and (.kind == "worktree" or .kind == "workspace") and (.path // "") != "" and (.extra | not))][-1].path // ""' <<<"$lj")"
    [ -n "$ws" ] || { echo "the lane owns no workspace to open the gate tab in"; return 1; }
    herdr_bin || { echo "herdr is not available to open the gate tab"; return 1; }
    entry="$(lane_sh own --repo "$r" --lane "$n" --kind tab --intent --workspace "$ws" | awk '/^ENTRY/ {print $2}')"
    if ! out="$(hx tab create --workspace "$ws" ${co:+--cwd "$co"} --label "gate $node" --no-focus 2>&1)"; then
        [ -z "$entry" ] || lane_sh own --repo "$r" --lane "$n" --kind tab --entry "$entry" --failed "$(head -1 <<<"$out")" >/dev/null
        echo "herdr tab create: $(head -1 <<<"$out")"; return 1
    fi
    pane="$(jq -r '.result.root_pane.pane_id // ""' <<<"$out" 2>/dev/null)"
    tab="$(jq -r '.result.tab.tab_id // ""' <<<"$out" 2>/dev/null)"
    [ -n "$pane" ] || { [ -z "$entry" ] || lane_sh own --repo "$r" --lane "$n" --kind tab --entry "$entry" --failed "no pane id" >/dev/null; echo "herdr tab create gave no pane id"; return 1; }
    [ -n "$tab" ] || tab="$(hx pane get "$pane" 2>/dev/null | jq -r '.result.pane.tab_id // ""')"
    lane_sh own --repo "$r" --lane "$n" --kind tab --entry "$entry" --id "${tab:-$pane}" --workspace "$ws" >/dev/null
    lane_sh set --repo "$r" --lane "$n" --key gate_pane --value "$pane" >/dev/null
    printf '%s\n' "$pane"
}

# start_step REPO LANE NODE MODE LANE-JSON: start a step node (references/steps.md). command: gate.sh
# runs step.sh run in the lane's gate pane (opened like a gate's); wait: the node runs, and step.sh tick
# checks its until each tick; user: step.sh open opens its window, program or URL, the node runs,
# and one question to the user (source step:<node>:<run>, options done and not done) waits for their
# word; the engine never answers it. A run: agent step is an agent node (start_node). Returns 0 when
# it started.
start_step() {
    local r="$1" n="$2" node="$3" mode="$4" lj="$5" pane out g d run what ask held=() q says
    g="$(jq -c --arg k "$node" '.graph[$k]' <<<"$lj")"
    case "$mode" in
    command)
        pane="$(jq -r '.gate_pane // ""' <<<"$lj")"
        [ -n "$pane" ] || pane="$(gate_tab "$r" "$n" "$node" "$lj")" || { printf 'DO %s step %s; why: %s\n' "$n" "$node" "$pane"; return 1; }
        if out="$(env -u HERDR_GRAPH_IN_TICK bash "$HERE/gate.sh" --repo "$r" --lane "$n" --node "$node" --pane "$pane" --detach 2>&1)"; then
            printf 'DID %s step %s started (command)\n' "$n" "$node"
        else printf 'DO %s step %s; why: gate.sh: %s\n' "$n" "$node" "$(head -1 <<<"$out")"; return 1; fi ;;
    wait)
        if lane_sh node --repo "$r" --lane "$n" --node "$node" --status running --goal "wait until $(jq -r '.until | tojson' <<<"$g")" \
            --note "wait until $(jq -r '.until | tojson' <<<"$g")" >/dev/null 2>&1; then
            printf 'DID %s step %s started (wait)\n' "$n" "$node"
        else printf 'DO %s step %s; why: recording the start of the wait failed\n' "$n" "$node"; return 1; fi ;;
    user)
        d="$(bash "$HERE/step.sh" dir --repo "$r" --lane "$n" 2>/dev/null)"
        what="$(jq -r '.open // ""' <<<"$g")" ask="$(jq -r '.ask // ""' <<<"$g")"
        # AFK on: nobody is here for it: the step waits under NEEDS YOU, and no window opens (step_open: when the user is back)
        if lane_afk "$lj"; then held=(--by engine --held); fi
        if [ -n "$what" ] && [ "${#held[@]}" -eq 0 ] && ! out="$(bash "$HERE/step.sh" open --what "$what" --dir "${d:-$r}" 2>&1)"; then
            printf 'DO %s step %s; why: %s\n' "$n" "$node" "$(head -1 <<<"$out")"; return 1
        fi
        out="$(lane_sh node --repo "$r" --lane "$n" --node "$node" --status running --goal "the user: ${ask:-$what}" 2>&1)" ||
            { printf 'DO %s step %s; why: recording its start failed: %s\n' "$n" "$node" "$(head -1 <<<"$out")"; return 1; }
        run="$(read_json "$(lane_file "$r" "$n")" | jq -r --arg k "$node" '.nodes[$k].run // ""')"
        says="${what:+ (opened: $what)}"
        [ "${#held[@]}" -eq 0 ] || says="${what:+ (it opens when AFK goes off: $what)}"
        q="${ask:-Do what the window asks.}$says Never typed for you: answer done when it is done."
        # the digest line that an older release wrote for this step had another title
        person_line_over access "$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")" "$n" "$r" "$node: ${ask:-$what}"
        lane_sh ask --repo "$r" --lane "$n" --person access --kind human ${held[@]+"${held[@]}"} --node "$node" --source "step:$node:$run" --title "$node" \
            --text "$q" --option "done" --option "not done" >/dev/null 2>&1 ||
            { printf 'DO %s step %s; why: the question to the user could not be recorded\n' "$n" "$node"; return 1; }
        [ "${#held[@]}" -eq 0 ] || { printf 'DID %s step %s started (user): nothing opens while AFK is on\n' "$n" "$node"; around "$n" "$node" access "$q"; return 0; }
        printf 'DID %s step %s started (user)%s\n' "$n" "$node" "${what:+: opened $what}" ;;
    *) printf 'DO %s step %s; why: unknown run mode %s\n' "$n" "$node" "$mode"; return 1 ;;
    esac
}

# step_open REPO LANE NODE LANE-JSON: the user is back, and the step NODE of the user came up under AFK (its open question
# is held): its window opens now, and the same question says so. Not opened: a DO line, and the next tick tries again
step_open() {
    local r="$1" n="$2" node="$3" lj="$4" what ask out d
    what="$(jq -r --arg k "$node" '.graph[$k].open // ""' <<<"$lj")" ask="$(jq -r --arg k "$node" '.graph[$k].ask // ""' <<<"$lj")"
    d="$(bash "$HERE/step.sh" dir --repo "$r" --lane "$n" 2>/dev/null)"
    if [ -n "$what" ] && ! out="$(bash "$HERE/step.sh" open --what "$what" --dir "${d:-$r}" 2>&1)"; then
        printf 'DO %s step %s; why: %s\n' "$n" "$node" "$(head -1 <<<"$out")"; return 0
    fi
    lane_sh ask --opened --repo "$r" --lane "$n" --person access --kind human --node "$node" --title "$node" --option "done" --option "not done" \
        --text "${ask:-Do what the window asks.}${what:+ (opened: $what)} Never typed for you: answer done when it is done." >/dev/null 2>&1 || true
    printf 'DO %s ask %s: %s\n' "$n" "$node" "${ask:-Do what the window asks.}${what:+ (opened: $what)} Never typed for you: answer done when it is done."
}

# fail_route REPO FILE: each failed node, and each done one that asks for changes, gets its route in
# this tick: its retry edge, when the edge's on (fail or changes) is absent or names the node's result
# (a failed gate is retried by the engine itself, lane.sh retry, like a review's changes in
# retry_changes: its implementer gets the gate's log as its findings; at the edge's max the question of
# lane.sh retry, kind retry-limit; when its failures are all on main's baseline (steer: the stuck check
# pauses the lane), or for any other node, a DO line for lane.sh retry); else one question to the
# user per failure (kind failed, its source the node and its revision, so a later tick does not ask
# again), for a gate with a DO ask line too (such as atomic's commits: its reference gives the choices).
# A review round that its post step has not posted yet gets no route: the post goes first. Once it
# is posted (its post step done), the review's changes go back to its retry target in this tick (retry_changes).
fail_route() {
    local r="$1" f="$2" lj n node to rev agent ref other edge gate atmax out why sess retried=0
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    lane_fields "$lj"; n="$LF_LANE"
    while IFS=$'\x1f' read -r node to rev agent ref other gate atmax; do
        [ -n "$node" ] || continue
        edge="has no retry edge"
        # at the edge's max lane.sh retry resets nothing: the orchestrator decides
        if [ -n "$to" ] && [ "$atmax" = yes ]; then
            out="$(lane_sh retry --repo "$r" --lane "$n" --node "$node" 2>&1)"
            case "$out" in "RETRY LIMIT"*)
                if jq -e --arg k "$node" '.nodes[$k].last_try == true' >/dev/null 2>&1 <<<"$lj"; then
                    printf 'DO %s decide %s: the last try is used; end the lane with what works, never drop the check; record it (decide.sh add --class retry-limit)\n' "$n" "$node"; continue
                fi
                printf 'DO %s decide %s: the retry limit is reached; one more try with a fresh agent and a new approach (lane.sh retry --lane %s --node %s --text APPROACH), then end the lane with what works; record it (decide.sh add --class retry-limit)\n' "$n" "$node" "$n" "$node"; continue ;; esac
        fi
        [ -z "$other" ] || edge="has no retry edge for this result (its edge is on: $other)"
        if [ -n "$to" ] && [ "$gate" = gate ] && [ "$atmax" = no ]; then
            # a failed gate goes back to its retry target in this tick, without the orchestrator
            # a failure that is all on main's baseline: no rerun, steer pauses the lane
            why="$(steer "$r" "$lj" working)"
            if [ -n "$why" ]; then
                printf 'DO %s retry %s: lane.sh retry --lane %s --node %s (reruns %s); why: not retried by the engine: %s\n' "$n" "$node" "$n" "$node" "$to" "${why%%:*}"
            elif out="$(lane_sh retry --repo "$r" --lane "$n" --node "$node" 2>&1)"; then
                printf 'DID %s retry %s: %s %s failed (%s)\n' "$n" "$to" "$(jq -r --arg k "$node" 'if (.graph[$k].run // null) != null then "step" else "gate" end' <<<"$lj")" "$node" "$(head -1 <<<"$out")"
                MOVED=1 retried=1
            else
                printf 'DO %s retry %s: lane.sh retry --lane %s --node %s (reruns %s); why: %s\n' "$n" "$node" "$n" "$node" "$to" "$(head -1 <<<"$out")"
            fi
        elif [ -n "$to" ] && [ "$gate" = changes ] && [ "$atmax" = no ]; then
            # a review that asked for changes, its round posted (retry_held is null): back to its retry
            # target in this tick, with the round limit of retry_changes, never a DO line to type by hand
            [ -n "${sess:-}" ] || sess="$(lane_session "" "$LF_OWNER")"
            out="$(retry_changes "$r" "$n" "$node" "$lj" "$ref" "$sess")"
            case "$out" in
            DID\ *) printf "%s\n" "$out"; MOVED=1 retried=1 ;;
            *) printf "DO %s retry %s: lane.sh retry --lane %s --node %s (reruns %s); why: %s\n" "$n" "$node" "$n" "$node" "$to" "$(head -1 <<<"${out#WAIT }")" ;;
            esac
        elif [ -n "$to" ]; then
            printf 'DO %s retry %s: lane.sh retry --lane %s --node %s (reruns %s)\n' "$n" "$node" "$n" "$node" "$to"
        else
            printf 'DO %s decide %s: it failed%s and %s; send it back to its agent with the log (lane.sh node --lane %s --node %s --status running, brief.sh), never skip it; record it (decide.sh add --class retry)\n' \
                "$n" "$node" "${ref:+ ($ref)}" "$edge" "$n" "$node"
        fi
    done < <(jq -r "$STATE_JQ"'. as $l | .graph | keys_unsorted[] | . as $k
        | ($l.nodes[$k] // {}) as $s
        | select($s.status == "failed" or ($s.status == "done" and $s.result == "changes"))
        | select(($l | retry_held($k)) == null)
        | ($s.rev // 0 | tostring) as $rev
        | select(any(($l.questions // [])[]; .kind == "failed" and .source == "\($k):\($rev)") | not)
        | (if $s.status == "failed" then "fail" else "changes" end) as $got
        | ($l.graph[$k].retry // {}) as $rt
        | (if ($rt.on // $got) == $got then ($rt.to // "") else "" end) as $to
        | (if ($rt.to // "") != "" and $to == "" then $rt.on else "" end) as $other
        | (if (($l.graph[$k].gate != null and ($l.graph[$k].agent // "") == "") or ($l.graph[$k].run // null) != null) and $s.status == "failed" then "gate" elif $got == "changes" and ($l.graph[$k].agent // "") != "" and any($l.graph | keys_unsorted[]; . as $p | ($l | post_of($p)) == $k and ($l.nodes[$p].status // "") == "done") then "changes" else "" end) as $gate
        | (if ($rt.max // null) != null and ($l.nodes[$to].retries // 0) >= $rt.max then "yes" else "no" end) as $atmax
        | [$k, $to, $rev, ($l.graph[$k].agent // ""), ($s.ref // ""), $other, $gate, $atmax] | join("\u001f")' <<<"$lj")
    # the retry target is ready now: started in this same tick
    if [ "$retried" -eq 1 ] && [ "${START_DEPTH:-0}" -lt 4 ]; then
        START_DEPTH=$(( ${START_DEPTH:-0} + 1 )) start_ready "$r" "$f"
    fi
    return 0
}

# ---- E.6 landing -----------------------------------------------------------------------------
# land REPO DIR: the landable lanes with auto-merge on, in the merge queue's order (merge.sh sweep,
# the only merge path): a version that is not above the base is bumped in the lane's worktree and
# pushed (never forced), a conflict that is not in the version lines only goes back to the
# implementer, everything else is merge.sh's own verdict. A gate or review that passed on an older head
# whose own diff changed is rerun by the tick itself (rerun_stale).
# The merge, the bump and its push take from seconds to minutes, so they run as a detached job outside
# the tick lock (land_job), like the standup archive: the tick only starts it and reads its result.
# The lock folder DIR/.land keeps a second job from starting while one runs, so a lane merges once.
# The job writes its lines to DIR/land.out.PID when it ends; the tick waits up to HERDR_GRAPH_LAND_WAIT
# seconds (1) for it, so a quick sweep still shows its lines in the same tick, and else the next tick
# prints them (land_take). merge.sh moves a lane it merged at once (engine.sh merged), so the lane does
# not wait for that tick.
land() {
    local r="$1" d="$2" f any=0 g="$2/.land" w n=0
    land_take "$r" "$d"
    for f in "$d"/*.yaml; do
        [ -f "$f" ] || continue
        [ "$(yq -r '.state // ""' "$f")" = landable ] || continue
        case "$(toggle_state automerge "$(lane_session "" "$(yq -r '.owner // ""' "$f")")" "$r" "$(path_base "$f" .yaml)")" in "on "*) any=1 ;; esac
    done
    [ "$any" -eq 1 ] || return 0
    lock_mkdir "$g" || { lock_reap "$g" && lock_mkdir "$g"; } || return 0
    ( (
        exec </dev/null >/dev/null 2>&1
        # the copies of the caller's output that bash keeps for the tick's redirections (fd 10 and
        # up): kept open, a caller that reads the tick's output would wait for the whole merge
        for fd in 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do eval "exec $fd>&-"; done
        self_pid
        lock_pid_write "$g" "$SELF_PID"
        land_job "$r" "$d" >"$d/.land-out.$SELF_PID" 2>/dev/null
        mv -f "$d/.land-out.$SELF_PID" "$d/land.out.$SELF_PID"
        rm -f "$g/pid" "$g/ident"
        lock_rmdir "$g"
    ) & )
    w="${HERDR_GRAPH_LAND_WAIT:-1}"
    case "$w" in "" | *[!0-9]*) w=1 ;; esac
    while [ -d "$g" ] && [ "$n" -lt $((w * 10)) ]; do sleep 0.1; n=$((n + 1)); done
    land_take "$r" "$d"
}

# land_take REPO DIR: the lines of each land job that ended (DIR/land.out.PID), into the tick's output:
# a DID line moves the view (MOVED); a stale pass is rerun by the tick, under its lock (rerun_stale),
# for a lane that is still open
land_take() {
    local r="$1" d="$2" o line ln
    for o in "$d"/land.out.[0-9]*; do
        [ -f "$o" ] || continue
        while IFS= read -r line; do
            ln="$(awk '{print $2}' <<<"$line")"
            case "$line" in
            WAIT\ *"passed on an older commit than the branch head"*"; next: rerun "*) [ ! -f "$d/$ln.yaml" ] || rerun_stale "$r" "$d" "$ln" "$line" ;;
            DID\ *) printf '%s\n' "$line"; MOVED=1 ;;
            ?*) printf '%s\n' "$line" ;;
            esac
        done <"$o"
        rm -f "$o"
    done
}

# land_job REPO DIR: the merge sweep (merge.sh sweep, the only merge path) and the bumps, outside the
# tick lock; it prints the lines that land_take shows
land_job() {
    local r="$1" d="$2" line ln wt out br url pre s
    while IFS= read -r line; do
        ln="$(awk '{print $2}' <<<"$line")"
        case "$line" in
        MERGED\ *) printf 'DID %s merged %s\n' "$ln" "${line#MERGED "$ln" }" ;;
        WAIT\ *"the version is not set"*)
            br="$(yq -r '.branch // ""' "$d/$ln.yaml")"
            wt="$(yq -r '[(.owned // [])[] | select(.kind == "worktree" and .status == "owned" and (.extra | not))][-1].path // ""' "$d/$ln.yaml")"
            [ -n "$wt" ] || wt="$(git -C "$r" worktree list --porcelain | awk -v b="branch refs/heads/$br" '/^worktree / {p = substr($0, 10)} $0 == b {print p; exit}')"
            if [ -z "$wt" ] || [ -z "$br" ]; then printf 'DO %s bump; why: no checkout of %s to bump in\n' "$ln" "${br:-its branch}"; continue; fi
            # a fresh read right before the bump and right before its push: a pull request GitHub
            # merged or closed meanwhile (auto-merge) gets no bump and no push (a bump made is taken back)
            url="$(jq -r "$PR_JQ" <<<"$(read_json "$d/$ln.yaml")")" pre="$(git -C "$wt" rev-parse HEAD)"
            if s="$(gh_pr_settled "$wt" "$url")"; then printf 'WAIT %s the pull request is %s: no bump, no push; next: engine.sh tick settles it\n' "$ln" "$s"; continue; fi
            if ! out="$(bash "$HERE/bump-at-merge.sh" --repo "$wt" 2>&1)"; then printf 'DO %s bump; why: %s\n' "$ln" "$(grep -m1 . <<<"$out")"
            elif s="$(gh_pr_settled "$wt" "$url")"; then
                git -C "$wt" reset -q --hard "$pre"
                printf 'WAIT %s the pull request is %s: the bump taken back, no push; next: engine.sh tick settles it\n' "$ln" "$s"
            elif git -C "$wt" push -q origin "HEAD:refs/heads/$br" 2>/dev/null; then
                printf 'DID %s bump: %s, pushed\n' "$ln" "$(grep -m1 '^BUMP' <<<"$out")"
            else printf 'DO %s bump; why: %s\n' "$ln" "$(grep -m1 . <<<"$out")"; fi ;;
        WAIT\ *conflict*)
            printf 'DO %s start impl; why: %s; follow-up: merge origin/%s, resolve, push\n' "$ln" "${line#WAIT "$ln" }" "$(yq -e -r '.facts.pr.baseRefName | select(. != "")' "$d/$ln.yaml" 2>/dev/null || git -C "$r" symbolic-ref --short -q refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||' || echo main)" ;;
        # a gate or review that passed on an older head whose own diff changed: the tick reruns it
        # itself (land_take: the node back to waiting, recorded), then starts what is ready
        WAIT\ *) printf '%s\n' "$line" ;;
        esac
    done < <(bash "$HERE/merge.sh" sweep --repo "$r" 2>&1)
}

# rerun_stale REPO DIR LANE LINE: the merge sweep's "rerun gate N on H, rerun review N on H" for a
# landable lane: each named node goes back to waiting with a note (DID <lane> rerun <node>: ...),
# then start_ready starts what is ready in the same tick. A node it cannot reset is a DO line.
rerun_stale() {
    local r="$1" d="$2" ln="$3" line="$4" item kind node head any=0
    while IFS= read -r item; do
        [[ "$item" =~ ^rerun\ (gate|review)\ ([a-z][a-z0-9-]*)\ on\ ([0-9a-f]+)$ ]] || continue
        kind="${BASH_REMATCH[1]}" node="${BASH_REMATCH[2]}" head="${BASH_REMATCH[3]}"
        if lane_sh node --repo "$r" --lane "$ln" --node "$node" --status waiting \
            --note "rerun by the engine: its pass is on an older commit than the head $head, and the lane's own diff changed" >/dev/null 2>&1; then
            printf 'DID %s rerun %s %s: passed on an older commit than the head %s\n' "$ln" "$kind" "$node" "$head"; MOVED=1 any=1
        else printf 'DO %s rerun %s %s on %s; why: setting it back to waiting failed\n' "$ln" "$kind" "$node" "$head"; fi
    done < <(sed -n 's/.*; next: //p' <<<"$line" | tr ',' '\n' | sed 's/^ *//; s/ *$//')
    [ "$any" -eq 0 ] || [ ! -f "$d/$ln.yaml" ] || start_ready "$r" "$d/$ln.yaml"
}

# ---- E.10 stuck ------------------------------------------------------------------------------
# stuck REPO FILE STATE: past the state's limit with no progress (no history line but the engine's
# own stuck records), first the state's recovery action (a DO line, recorded "stuck: recovery"),
# then, one more limit later, DO <lane> decide stuck. The retry clock: when a move back happened since
# the clock started (lane start) and the working plus the reviewing limit passed (planning: the planning
# limit), one lane note "advice: retried N times in ..." for each retry, however many ticks follow; it
# holds nothing and asks nobody.
# Limits: HERDR_GRAPH_STUCK="state=seconds,..." over the defaults in minutes: planning 60,
# working 60, reviewing 45, landable 20 (auto-merge on only), merged 5, done 10, feedback 30 (a merged
# lane that only waits for the feedback notes: no stuck question until then).
# A cause the engine knows, with a safe action toward the lane's result (steer), is no question:
# its DO line comes again each limit. Unknown PR facts in landable or merged: refresh them (the
# fetcher's error named); a failed gate whose failures are all on main's baseline (baseline.sh
# compare): pause until the lane that fixes main merges. Only the other causes ask the user.
# In planning, working and reviewing the age alone is no cause while the running node's agent works
# (Herdr status working): no DO line and no question. An answered stuck question is not asked
# again for the same run of that node until its agent stops (Herdr status idle, done or blocked).
# An agent that ended with a question did its part: no ping and no decide stuck, but DO <lane> answer
# <node>, until it is answered (the view puts that question under NEEDS YOU at the same limit).
# Test only: HERDR_GRAPH_TEST_SKEW=seconds is added to the clock these ages are read with, so a test
# moves time forward without a real sleep (default 0).
steer() { # REPO LANE-JSON STATE: the safe action for a known cause, or nothing
    local r="$1" lj="$2" st="$3" n e g gf log code dir cmd vs
    lane_fields "$lj"; n="$LF_LANE"
    case "$st" in landable | merged)
        e="$(jq -r '.facts.pr.error // ""' <<<"$lj")"
        [ -z "$e" ] || { printf 'refresh the GitHub facts: engine.sh facts --refresh --lane %s (PR facts unknown: %s)' "$n" "$e"; return 0; } ;;
    esac
    for g in $(jq -r '. as $l | .graph | to_entries[] | select((.value.gate // null) != null and ($l.nodes[.key].status // "") == "failed") | .key' <<<"$lj"); do
        gf="$(gate_dir "$r" "$n")/$g.json"
        [ -f "$gf" ] || continue
        log="$(jq -r '.log // ""' "$gf")" code="$(jq -r '.exit // ""' "$gf")" dir="$(jq -r '.dir // ""' "$gf")"
        cmd="$(jq -r --arg g "$g" '.graph[$g].gate | strings' <<<"$lj")"
        [ -f "$log" ] && [ -n "$code" ] && [ "$code" != 0 ] || continue
        vs="$(bash "$HERE/baseline.sh" compare --repo "${dir:-$r}" ${cmd:+--cmd "$cmd"} --log "$log" --exit "$code" 2>/dev/null)" || continue
        printf "pause until main is fixed: gate %s fails only on main's baseline (%s): engine.sh pause --lane %s --until <the lane that fixes main>" "$g" "$(tail -n 1 <<<"$vs")" "$n"
        return 0
    done
}

agent_status_of() { # agent name -> its Herdr status (working, idle, done, blocked, ...), or nothing
    agent_list_memo 2>/dev/null | jq -r --arg a "$1" '[(.result.agents // [])[]? | select(.name == $a)][0].agent_status // ""' 2>/dev/null
}

# stuck_lim: STUCK_LIM, the stuck limits (the defaults and HERDR_GRAPH_STUCK) as JSON, one jq per
# value: tick_repo reads it before the lanes, so each lane's step (a subshell) has it
STUCK_LIM="" STUCK_LIM_E=""
stuck_lim() {
    [ -z "$STUCK_LIM" ] || [ "$STUCK_LIM_E" != "${HERDR_GRAPH_STUCK:-}" ] || return 0
    STUCK_LIM="$(jq -cn --arg e "${HERDR_GRAPH_STUCK:-}" '{planning: 3600, working: 3600, reviewing: 2700, landable: 1200, merged: 300, done: 600, monitoring: 3600, monitor: 3600, feedback: 1800}
        + ($e | split(",") | map(select(contains("=")) | split("=") | {(.[0]): (.[1] | tonumber)}) | add // {})')" STUCK_LIM_E="${HERDR_GRAPH_STUCK:-}"
}

stuck() {
    local r="$1" f="$2" st="$3" n lj lim plan ast
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    lane_fields "$lj"; n="$LF_LANE"
    stuck_lim; lim="$STUCK_LIM"
    # a monitor node is watching: its agent waits between checks (Herdr may show it done or working),
    # so its clock is its last check line (its report written, a STEP line), never the lane's age
    case "$st" in planning | working | reviewing | monitoring)
        if { case "$lj" in (*'"monitor"'*) ;; (*) false ;; esac; } && jq -e '.pattern == "monitor" or (. as $l | any((.graph // {}) | to_entries[]; .value.agent == "monitor" and ($l.nodes[.key].status // "") == "running"))' >/dev/null 2>&1 <<<"$lj"; then
            stuck_monitor "$r" "$lj" "$st" "$lim"
            return 0
        fi ;;
    esac
    case "$st" in
        landable | merged | done) lane_sh withdraw --repo "$r" --lane "$n" --kind advice >/dev/null 2>&1 ;;
        # the planning advice ends when the plan is approved (the lane left planning)
        working | reviewing) ! { case "$lj" in (*'"advice"'*) ;; (*) false ;; esac; } || ! jq -e '[(.questions // [])[] | select(.kind == "advice" and .answer == null and (.text | contains("(planning)")))] | length > 0' >/dev/null <<<"$lj" ||
            lane_sh withdraw --repo "$r" --lane "$n" --kind advice --text "(planning)" >/dev/null 2>&1 ;;
    esac
    local skew="${HERDR_GRAPH_TEST_SKEW:-0}"
    case "$skew" in "" | *[!0-9]*) skew=0 ;; esac
    # a merged lane whose only wait is the feedback loop's notes (feedback.sh due; an after-merge node
    # not over returns before stuck) is not stuck: it waits for feedback, from its move to merged, up
    # to the feedback limit (HERDR_GRAPH_STUCK feedback=S, default 1800). Past it the missing notes are
    # recorded, so auto-done goes on without a question.
    if [ "$st" = merged ]; then
        local fsess fsince fleft
        fsess="$(lane_session "" "$(lane_fields "$lj"; printf '%s' "$LF_OWNER")")"
        if bash "$HERE/feedback.sh" due --lane "$n" --session "$fsess" >/dev/null 2>&1; then
            fsince="$(jq -r '.state_since // "" | try fromdate catch 0' <<<"$lj")"
            fleft=$(( $(jq -r '.feedback' <<<"$lim") - ($(date +%s) + skew - ${fsince:-0}) ))
            if [ "$fleft" -gt 0 ]; then
                printf 'WAIT %s waiting for feedback: %s min left; next: ask the live agents, then write the note\n' "$n" "$(( (fleft + 59) / 60 ))"
                return 0
            fi
            bash "$HERE/feedback.sh" add --session "$fsess" --from orchestrator --lane "$n" \
                --text "no notes: the feedback time limit passed before the notes came" >/dev/null 2>&1
            lane_sh note --repo "$r" --lane "$n" --text "feedback: the time limit passed, the notes are missing; auto-done goes on" >/dev/null 2>&1
            printf 'DID %s feedback time limit passed: the missing notes recorded; auto-done goes on\n' "$n"
            return 0
        fi
    fi
    plan="$(jq -r --argjson lim "$lim" --arg st "$st" --argjson now "$(( $(date +%s) + skew ))" "$HISTORY_JQ"'
        def ts: split(" ")[0] | (try fromdate catch null);
        # the own records of the engine about a lane that does not move: no progress
        def own_record: is_advice or test("^\\S+ note: stuck") or (test("^\\S+ ([^ :]+ )?question") and test(" stuck"));
        # an answered stuck question for the running node'"'"'s current run (its run id starts with the epoch)
        . as $lane
        | ([(.graph // {}) | keys_unsorted[] | select(($lane.nodes[.].status // "") == "running")][0] // "") as $rn
        | (($lane.nodes[$rn].run // "") | split("-")[0] | (try tonumber catch null)) as $runat
        | ($runat != null and ([(.questions // [])[] | select(.kind == "stuck" and .answer != null)
            | (.answered_at // "") | (try fromdate catch 0) | select(. >= $runat)] | length) > 0) as $answered
        | [(.history // [])[] | select(own_record | not) | ts | select(. != null)] as $prog
        | ([$prog[], (.state_since // "" | try fromdate catch empty)] | max // $now) as $last
        | ([(.history // [])[] | select(test("^\\S+ note: stuck: recovery")) | ts | select(. != null)] | max) as $rec
        | ($lim[$st] // 0) as $l
        | ([(.history // [])[] | select(own_record | not)] | last // "" | sub("^[^ ]+ "; "")) as $cause
        # a merged or done lane only waits for feedback or auto-done: one stuck question per stay in
        # that state, never a new one each time the last is withdrawn
        | (.state_since // "" | try fromdate catch 0) as $since
        | (($st | IN("merged", "done")) and any((.questions // [])[]; .kind == "stuck" and ((.at // "") | try fromdate catch 0) >= $since)) as $asked_here
        | (if $l > 0 and ($now - $last) > $l then
             (if $rec == null or $rec < $last then "recover\t\(($now - $last) / 60 | floor) min\t\($cause)"
              elif ($now - $rec) > $l and ($asked_here | not) and ([(.questions // [])[] | select(.kind == "stuck" and .answer == null)] | length) == 0 then "ask\t\(($now - $last) / 60 | floor) min\t\($cause)\t\(if $answered then "answered" else "" end)"
              else empty end)
           else empty end),
          # the retry clock: from the start of the lane (a queued lane: its move out of queued, not its
          # creation), or the last answered advice
          ( ([(.history[0] // "" | ts), ((.history // [])[] | select(test("^[^ ]+ state queued -> ")) | ts),
              ((.questions // [])[] | select(.kind == "advice" and .answer != null) | (.answered_at // "") | try fromdate catch empty)] | map(select(. != null)) | max) as $start
            | [(.history // [])[] | select(is_retry and (ts // 0) >= $start)] as $back
            # one note for a retry: none when one is newer than the last retry
            | (reduce (.history // [])[] as $h (false; if $h | is_retry then false elif $h | is_advice then true else . end)) as $noted
            | (if $st == "planning" then $lim.planning + $lim.reviewing else $lim.working + $lim.reviewing end) as $clock
            | if ($st | IN("planning", "working", "reviewing")) and ($back | length) > 0 and ($noted | not) and ($now - $start) >= $clock
                 and ([(.questions // [])[] | select(.kind == "advice" and .answer == null)] | length) == 0
              then "advice\t\($back | length)\t\(($now - $start) / 60 | floor) min\(if $st == "planning" then " (planning)" else "" end)\t\($back[-1] | sub("^[^ ]+ "; ""))" else empty end )' <<<"$lj")"
    local kind a b c action agent node steered asks=""
    # the running node whose agent asked and waits for the answer, when it is the one a ping would go to
    case "$st" in planning | working | reviewing)
        view_entry "$n" "{}"
        case "$VE" in *'"kind":"question"'*)
            asks="$(jq -r --argjson v "$VE" '. as $l | [.graph | keys_unsorted[] | select(($l.nodes[.].status // "") == "running")][0] // ""
                | select(. as $n | any(($v.nodes // [])[]; .node == $n and .drift.kind == "question"))' <<<"$lj" 2>/dev/null)" ;;
        esac ;;
    esac
    while IFS=$'\t' read -r kind a b c; do
        steered=""
        if [ -n "$asks" ] && [ "$kind" != advice ]; then
            # the action has no age: the same line at each tick is one event
            stuck_held "$r" "$n" "$lj" "$(jq -r --arg s "$st" '.[$s] // 3600' <<<"$lim")" ||
                printf 'DO %s answer %s: its agent ended with a question and waits; read it (status.sh), decide it, record it (decide.sh add), answer the agent\n' "$n" "$asks"
            continue
        fi
        # the age alone says nothing while the running node's agent works (Herdr status working),
        # and an answered stuck question is not asked again for the same run until the agent stops
        # (Herdr status idle, done or blocked)
        if [ "$kind" = recover ] || [ "$kind" = ask ]; then
            case "$st" in planning | working | reviewing)
                agent="$(jq -r '. as $l | [.graph | keys_unsorted[] | select(($l.nodes[.].status // "") == "running")][0] // "" | . as $n | $l.nodes[$n].agent // ""' <<<"$lj" 2>/dev/null)"
                ast=""
                [ -z "$agent" ] || ast="$(agent_turn "$agent" "$(agent_status_of "$agent")" "$(agent_list_memo 2>/dev/null)")"
                [ "$ast" != working ] || continue
                if [ "$kind" = ask ] && [ "$c" = answered ]; then
                    case "$ast" in idle | done | blocked) ;; *) continue ;; esac
                fi ;;
            esac
        fi
        case "$kind" in recover | ask) steered="$(steer "$r" "$lj" "$st")" ;; esac
        # a known cause with a safe action: its DO line again, never a question
        [ -z "$steered" ] || [ "$kind" != ask ] || kind=recover
        case "$kind" in
        recover)
            node="$(jq -r '. as $l | [.graph | keys_unsorted[] | select(($l.nodes[.].status // "") == "running")][0] // ""' <<<"$lj")"
            agent="$(jq -r --arg n "$node" '.nodes[$n].agent // ""' <<<"$lj")"
            case "${steered:+steer}$st" in
                steer*) action="$steered" ;;
                planning | working | reviewing)
                    # a node that writes no code (a reviewer, an investigator, a monitor) has a report, not a commit
                    if [ -n "$agent" ] && [ "$(jq -r --arg n "$node" '.graph[$n].agent // ""' <<<"$lj")" = poster ]; then
                        action="ping $node $agent: post the review round, write your report and its RESULT line (the orchestrator then runs post-check.sh), or say what blocks you"
                    elif [ -n "$agent" ] && { [ "$(jq -r --arg n "$node" '.graph[$n].access // ""' <<<"$lj")" = write ] ||
                        jq -r --arg n "$node" '.graph[$n].agent // ""' <<<"$lj" | grep -q implementer; }; then
                        action="ping $node $agent: push your finished commit, or say what blocks you"
                    elif [ -n "$agent" ]; then action="ping $node $agent: write your report and its RESULT line, or say what blocks you"
                    elif [ -n "$node" ]; then action="rerun $node"
                    else action="start what is ready"; fi ;;
                landable) action="merge-base: merge origin/<base> into the branch, push" ;;
                merged) action="dispose: release the lane's agents" ;;
                done) action="close: retry the release" ;;
            esac
            printf 'DO %s stuck in %s %s; %s; last: %s\n' "$n" "$st" "$a" "$action" "$b"
            lane_sh note --repo "$r" --lane "$n" --text "stuck: recovery ($action)" >/dev/null ;;
        ask)
            stuck_held "$r" "$n" "$lj" "$(jq -r --arg s "$st" '.[$s] // 3600' <<<"$lim")" ||
                printf 'DO %s decide stuck: in %s, the recovery did not help; last: %s; a fresh agent, a smaller step, or end it with what works; record it (decide.sh add --class stuck)\n' "$n" "$st" "$b" ;;
        advice)
            # a note, once for a retry: the lane goes on
            lane_sh note --repo "$r" --lane "$n" --text "advice: retried $a times in $b: $c" >/dev/null 2>&1 ;;
        esac
    done <<<"$plan"
}

# stuck_held REPO LANE LANE-JSON LIMIT: 0 while a stuck lane is quiet: the orchestrator decided about it less than
# LIMIT seconds ago, or it waits for the user: a question with a reason is open, or, with AFK on, a need of the lane, and
# no other node of it runs (an open item never hides an agent that hangs); or, with AFK on, a line of an older release
stuck_held() {
    local s runs
    runs="$(jq -r '[(.questions // [])[] | select(.answer == null and (.person // "") != "") | .node // ""] as $q
        | if any((.nodes // {}) | to_entries[]; .value.status == "running" and (.key | IN($q[]) | not)) then "yes" elif ($q | length) > 0 then "asked" else "no" end' <<<"$3" 2>/dev/null)"
    [ "$runs" != asked ] || return 0
    s="$(lane_session "" "$(jq -r '.owner // ""' <<<"$3")")"
    session_json "$s" | jq -e --arg runs "$runs" --arg r "$1" --arg l "$2" --argjson lim "$4" --argjson now "$(date +%s)" '(.afk.state // "off") as $afk
        | ($afk == "on" and $runs == "no" and any((.needs // [])[]; .lane == $l and ((.repo // "") | IN("", $r)) and .stays != true)) or any((.decisions // [])[]; .lane == $l and .repo == $r and ((.at | try fromdate catch 0) as $at
            | if .class == "needs-person" then $afk == "on" and .seen != true else $now - $at < $lim end))' >/dev/null 2>&1
}

# stuck_monitor REPO LANE-JSON STATE LIMITS: the stuck rule of a watching monitor node (item 28). Its
# clock starts at its last check line: the newest of its run's start, its report file written (the
# node's output), a STEP line of it, and an answer to a stuck question (an answer restarts the count).
# Past the monitor limit (HERDR_GRAPH_STUCK monitor=S, default 3600): one recovery ping for its next
# check line, never a push; past one more limit with no check line, one stuck question.
stuck_monitor() {
    local r="$1" lj="$2" st="$3" lim="$4" n node agent out mt=0 skew="${HERDR_GRAPH_TEST_SKEW:-0}" kind a
    case "$skew" in "" | *[!0-9]*) skew=0 ;; esac
    lane_fields "$lj"; n="$LF_LANE"
    node="$(jq -r '. as $l | [(.graph // {}) | keys_unsorted[] | select(($l.nodes[.].status // "") == "running")][0] // ""' <<<"$lj")"
    [ -n "$node" ] || return 0
    agent="$(jq -r --arg n "$node" '.nodes[$n].agent // ""' <<<"$lj")"
    out="$(jq -r --arg n "$node" '.nodes[$n].output // ""' <<<"$lj")"
    [ -z "$out" ] || [ ! -f "$out" ] || mt="$(mtime_of "$out")"
    IFS=$'\t' read -r kind a < <(jq -r --arg n "$node" --argjson lim "$lim" --argjson mt "${mt:-0}" --argjson now "$(( $(date +%s) + skew ))" '
        def ts: split(" ")[0] | (try fromdate catch null);
        def iso: try fromdate catch null;
        ([ (.nodes[$n].run // "" | split("-")[0] | tonumber? // empty), $mt,
           ((.nodes[$n].steps // [])[] | .at // "" | iso | select(. != null)),
           ((.questions // [])[] | select(.kind == "stuck" and .answer != null) | .answered_at // "" | iso | select(. != null)) ] | max // $now) as $last
        | ([(.history // [])[] | select(test("^\\S+ note: stuck: recovery")) | ts | select(. != null)] | max) as $rec
        | ($lim.monitor // 3600) as $l
        | if ($now - $last) > $l then
              (if $rec == null or $rec < $last then "recover\t\(($now - $last) / 60 | floor) min"
               elif ($now - $rec) > $l and ([(.questions // [])[] | select(.kind == "stuck" and .answer == null)] | length) == 0 then "ask\t\(($now - $last) / 60 | floor) min"
               else "" end)
          else "" end' <<<"$lj")
    case "$kind" in
        recover)
            printf 'DO %s stuck in %s %s; ping %s %s: write your next check line to your report, or say what blocks you; last: no check line\n' "$n" "$st" "$a" "$node" "${agent:--}"
            lane_sh note --repo "$r" --lane "$n" --text "stuck: recovery (ping $node ${agent:--}: write your next check line)" >/dev/null ;;
        ask)
            stuck_held "$r" "$n" "$lj" "$(jq -r '.monitor // 3600' <<<"$lim")" ||
                printf 'DO %s decide stuck: in %s, monitor %s wrote no check line after the recovery; start it again with a fresh agent; record it (decide.sh add --class stuck)\n' "$n" "$st" "$node" ;;
    esac
    return 0
}

# hold_release REPO DIR FILE: a user hold that names what releases it (a lane or a pull request merged): that
# until is the user's word, so once it holds the engine resumes the lane. Nothing lifts a hold with no until.
hold_release() {
    local r="$1" d="$2" f="$3" lj n ul up met="" xf
    lj="$(read_json "$f" 2>/dev/null)" || return 0
    lane_fields "$lj"; n="$LF_LANE"
    ul="$(jq -r '.paused.until.lane // ""' <<<"$lj")" up="$(jq -r '.paused.until.pr // ""' <<<"$lj")"
    [ -n "$ul$up" ] || return 0
    if [ -n "$ul" ]; then
        xf="$d/$ul.yaml"; [ -f "$xf" ] || xf="$d/closed/$ul.yaml"
        [ -f "$xf" ] && [ "$(yq -r '.facts.pr.state // ""' "$xf")" = MERGED ] && met="lane $ul merged"
    else
        [ "$(cache_pr "$up" | jq -r '.state // ""')" = MERGED ] && met="$up merged"
    fi
    [ -n "$met" ] || return 0
    lane_sh withdraw --repo "$r" --lane "$n" --kind hold-release >/dev/null 2>&1 || true
    lane_sh pause --repo "$r" --lane "$n" --value resume --text "$met: the hold ends as the user said" >/dev/null && MOVED=1 &&
        printf 'DID %s resumed: %s\n' "$n" "$met"
}

# ---- E.8 close -------------------------------------------------------------------------------
# the worktree checks of the old cleanup, kept: clean, no ignored file that is not build output,
# nothing unpushed (nothing beyond origin/<branch> or the recorded PR head), no other open lane records the path
# extra_common PATH: the git common dir when PATH is the top of a linked worktree (never a main
# checkout), else nothing
extra_common() {
    local p="$1" top gd cdir
    top="$(git -C "$p" rev-parse --show-toplevel 2>/dev/null)" || return 0
    [ "$(cd -P "$p" 2>/dev/null && pwd)" = "$(cd -P "$top" 2>/dev/null && pwd)" ] || return 0
    gd="$(git -C "$p" rev-parse --path-format=absolute --git-dir 2>/dev/null)" || return 0
    cdir="$(git -C "$p" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
    [ "$gd" != "$cdir" ] || return 0
    printf '%s\n' "$cdir"
}

# extra_release REPO LANE LANE-JSON ENTRY PATH: release an extra worktree of the lane (lane.sh own
# --extra, references/worktree-options.md) with git worktree remove, by the same keep rules as the
# lane's own checkout (worktree_kept, on the extra's own branch). Sets fails and kept of release_owned.
extra_release() {
    local r="$1" n="$2" lj="$3" ent="$4" p="$5" cdir br why out
    if [ ! -e "$p" ]; then
        lane_sh own --repo "$r" --lane "$n" --kind worktree --entry "$ent" --released "found absent" >/dev/null; return 0
    fi
    cdir="$(extra_common "$p")"
    [ -n "$cdir" ] || { fails="$fails${fails:+; }extra worktree $p: not a linked git worktree, left as it is"; return 0; }
    br="$(git -C "$p" symbolic-ref -q --short HEAD 2>/dev/null)" || br=""
    why="$(worktree_kept "$r" "$(jq -c --arg b "$br" '.branch = $b | del(.facts.pr)' <<<"$lj")" "$p")"
    if [ -n "$why" ] && [ "${force:-0}" -eq 1 ]; then
        lane_sh own --repo "$r" --lane "$n" --kind worktree --entry "$ent" --transferred "force close: kept, $why" >/dev/null
        kept="$kept${kept:+
}KEPT $p: $why"; return 0
    fi
    [ -z "$why" ] || { fails="$fails${fails:+; }extra worktree kept: $why ($p)"; return 0; }
    out="$(git --git-dir="$cdir" worktree remove "$p" 2>&1)" || { fails="$fails${fails:+; }extra worktree $p: $(head -1 <<<"$out")"; return 0; }
    lane_sh own --repo "$r" --lane "$n" --kind worktree --entry "$ent" --released "extra worktree removed" >/dev/null
}

worktree_kept() { # repo lane-json path -> a reason, or nothing
    local r="$1" lj="$2" wt="$3" head n other br seen st
    [ -d "$wt" ] || return 0
    # every read here runs with GIT_NO_LAZY_FETCH=1: in a partial clone a missing object fails at
    # once instead of a fetch from the promisor remote, one object at a time, without a time limit
    st="$(GIT_NO_LAZY_FETCH=1 git -C "$wt" status --porcelain 2>&1)" || { echo "cannot read the checkout's status: $(head -1 <<<"$st")"; return; }
    [ -z "$st" ] || { echo "the checkout has uncommitted changes"; return; }
    ignored_split "$wt"
    [ -z "$REFUSED" ] || { echo "build_output paths refused: $REFUSED"; return; }
    [ -z "$LOST" ] || { echo "ignored files that are not build output: $LOST; if they are build output, put this line in .herdr-graph/settings.yaml on the default branch: build_output: [$(build_output_line)]"; return; }
    # pushed: on the branch's remote ref (fetched now, for at most HERDR_GRAPH_CLOSE_FETCH_LIMIT s), or
    # in the recorded PR head (a remote branch deleted after the merge); a squash merge leaves the
    # branch's commits off the base
    br="$(jq -r '.branch // ""' <<<"$lj")" head="$(jq -r '.facts.pr.headRefOid // ""' <<<"$lj")" seen=()
    [ -z "$br" ] || git_limit_s "${HERDR_GRAPH_CLOSE_FETCH_LIMIT:-30}" -C "$wt" fetch -q origin "+refs/heads/$br:refs/remotes/origin/$br" </dev/null >/dev/null 2>&1 || true
    [ -z "$br" ] || ! GIT_NO_LAZY_FETCH=1 git -C "$wt" rev-parse --verify -q "refs/remotes/origin/$br^{commit}" >/dev/null 2>&1 || seen+=("refs/remotes/origin/$br")
    [ -z "$head" ] || ! GIT_NO_LAZY_FETCH=1 git -C "$wt" cat-file -e "$head^{commit}" 2>/dev/null || seen+=("$head")
    if [ "${#seen[@]}" -gt 0 ]; then
        n="$(GIT_NO_LAZY_FETCH=1 git -C "$wt" rev-list --count HEAD --not ${seen[@]+"${seen[@]}"} 2>&1)"
    elif ! n="$(GIT_NO_LAZY_FETCH=1 git -C "$wt" rev-list --count HEAD --not --exclude="$br" --branches --remotes 2>&1)"; then
        # a branch or remote ref whose commit is not on disk (a partial clone): count against the
        # refs whose commits are here
        n="$(GIT_NO_LAZY_FETCH=1 git -C "$wt" for-each-ref --format='%(objectname) %(refname)' refs/heads refs/remotes |
            awk -v x="refs/heads/$br" '$2 != x { print $1 }' |
            GIT_NO_LAZY_FETCH=1 git -C "$wt" cat-file --batch-check='%(objecttype) %(objectname)' |
            awk '$1 == "commit" { print "^" $2 }' |
            GIT_NO_LAZY_FETCH=1 git -C "$wt" rev-list --count --stdin HEAD 2>&1)"
    fi
    case "$n" in '' | *[!0-9]*) echo "cannot count unpushed commits: $(head -1 <<<"$n")"; return ;; esac
    [ "$n" -eq 0 ] || { echo "$n commit(s) not pushed"; return; }
    other="$(for f in "$(lane_dir "$r")"/*.yaml; do [ -f "$f" ] || continue; [ "$(path_base "$f" .yaml)" != "$(lane_fields "$lj"; printf '%s' "$LF_LANE")" ] || continue
        P="$wt" yq -e '(.owned // [])[] | select(.path == strenv(P) and .status == "owned")' "$f" >/dev/null 2>&1 && path_base "$f" .yaml; done | head -1)"
    [ -z "$other" ] || echo "lane $other records the same checkout"
}

# space_kept LANE-JSON WORKSPACE: why the lane's workspace must stay open, or nothing when it may
# close: an orchestrator's own workspace (a session's pane, or this process's), the main checkout's,
# a live agent in it, or a tab the lane does not own (its tab entries, its nodes' tabs, its gate
# pane's tab and the root tab created with the workspace are its own). A failed read keeps it.
space_kept() {
    local lj="$1" ws="$2" me="${HERDR_WORKSPACE_ID:-}" p sf al pl wl tabs foreign
    [ -n "$ws" ] || { echo "no workspace id"; return; }
    [ -n "$me" ] || { p="${HERDR_PANE_ID:-}"; me="${p%%:*}"; }
    [ "$ws" != "$me" ] || { echo "the orchestrator's own workspace"; return; }
    for sf in "$(session_dir)"/*.yaml; do
        [ -f "$sf" ] || continue
        p="$(yq -r '.pane // ""' "$sf" 2>/dev/null)"
        [ -z "$p" ] || [ "${p%%:*}" != "$ws" ] || { echo "the orchestrator's own workspace"; return; }
    done
    wl="$(hx workspace list 2>/dev/null)" || { echo "READ FAILED (herdr workspace list)"; return; }
    [ "$(jq -r --arg w "$ws" '[(.result.workspaces // [])[] | select(.workspace_id == $w) | .worktree.is_linked_worktree][0] // true' <<<"$wl" 2>/dev/null)" != false ] ||
        { echo "the main checkout's workspace"; return; }
    if ! al="$(hx agent list 2>/dev/null)" || ! jq -e '.result.agents | arrays' >/dev/null 2>&1 <<<"$al"; then echo "READ FAILED (herdr agent list)"; return; fi
    p="$(jq -r --arg w "$ws" '[.result.agents[] | select((.workspace_id // "") == $w or ((.pane_id // "") | startswith($w + ":")))][0].name // empty' <<<"$al")"
    [ -z "$p" ] || { echo "agent $p works in it"; return; }
    if ! pl="$(hx pane list 2>/dev/null)" || ! jq -e '.result.panes | arrays' >/dev/null 2>&1 <<<"$pl"; then echo "READ FAILED (herdr pane list)"; return; fi
    tabs="$(jq -c --arg g "$(jq -r '.gate_pane // ""' <<<"$lj")" '[(.owned // [])[] | select(.kind == "tab") | .tab // .name // empty]
        + [(.nodes // {})[] | .tab // empty] + [$g]' <<<"$lj")"
    foreign="$(jq -r --arg w "$ws" --argjson t "$tabs" '[.result.panes[] | select((.workspace_id // "") == $w or ((.pane_id // "") | startswith($w + ":")))] as $ps
        | ($t + [$ps[0].tab_id // empty] + [$ps[] | select(.pane_id as $p | $t | index($p)) | .tab_id]) as $own
        | [$ps[] | .tab_id // empty | select(. as $x | $own | index($x) | not)] | unique | join(" ")' <<<"$pl")"
    [ -z "$foreign" ] || echo "tab $foreign is not the lane's"
}

# space_close LANE-JSON WORKSPACE: closes the lane's workspace when space_kept allows it. Prints
# "closed" or "kept: WHY"; fails, printing why, when a read or the close fails (nothing is released).
space_close() {
    local why
    why="$(space_kept "$1" "$2")"
    case "$why" in "") ;; "READ FAILED"*) printf "%s\n" "$why"; return 1 ;; *) printf "kept: %s\n" "$why"; return 0 ;; esac
    hx workspace close "$2" >/dev/null 2>&1 || { echo "herdr workspace close failed"; return 1; }
    echo closed
}

# sweep_spaces DIR: a workspace a closed lane recorded (its workspace or worktree entry, owned
# or released, never one handed to the user) that is still open and empty is closed (a lane closed
# by hand, or a workspace kept open at the close). Never one an open lane owns.
sweep_spaces() {
    local d="$1" f o wl ws n out mine
    herdr_bin || return 0
    compgen -G "$d/closed/*.yaml" >/dev/null || return 0
    wl="$(hx workspace list 2>/dev/null)" && jq -e '.result.workspaces | arrays' >/dev/null 2>&1 <<<"$wl" || return 0
    while IFS=$'\t' read -r n ws; do
        [ -n "$n" ] && [ -n "$ws" ] || continue
        f="$d/closed/$n.yaml"
        # an open lane that records it owns it
        mine=0
        for o in "$d"/*.yaml; do
            [ -f "$o" ] || continue
            W="$ws" yq -e '(.owned // [])[] | select((.kind == "workspace" or .kind == "worktree") and .workspace == strenv(W) and .status == "owned")' "$o" >/dev/null 2>&1 && { mine=1; break; }
        done
        [ "$mine" -eq 0 ] || continue
        out="$(space_close "$(read_json "$f")" "$ws")" || { printf 'WAIT %s workspace %s left open: %s\n' "$n" "$ws" "$out"; continue; }
        [ "$out" != closed ] || printf 'DID %s closed workspace %s left open by the closed lane\n' "$n" "$ws"
    done < <(closed_spaces "$d" "$wl")
}

# closed_spaces DIR WORKSPACE-LIST: "lane TAB workspace" for each workspace a closed lane of DIR
# recorded (workspace or worktree entry, owned or released) that the list still shows, in lane
# name order. One jq for every closed lane (read_json's cache); a lane the closed-lane cache holds
# unchanged gives its workspaces from the cache index, unread (src/view.sh view_cache_same, SPACES_JQ). A
# stream jq cannot read (a lane file of two YAML documents) takes one yq per lane, as before.
closed_spaces() {
    local d="$1" wl="$2" f n j out ws same paths
    compgen -G "$d/closed/*.yaml" >/dev/null || return 0
    # "<lane file> TAB <workspace,...>" for each cached lane, and the set of those files
    same="$(tick_same "$d" spaces)"
    paths=$'\n'"$(printf '%s\n' "$same" | cut -f1)"$'\n'
    if out="$( { printf '%s\n' "$same" | awk -F'\t' '$1 != "" { n = $1; sub(/.*\//, "", n); sub(/\.yaml$/, "", n); print n "\t" $2 }' |
                jq -Rc 'split("\t") | {n: .[0], s: (.[1] // "")}'
            for f in "$d"/closed/*.yaml; do
                [ -f "$f" ] || continue
                case "$paths" in (*$'\n'"$f"$'\n'*) continue ;; esac
                n="${f##*/}"; n="${n%.yaml}"
                j="$(read_json "$f" 2>/dev/null)" && [ -n "$j" ] || continue
                printf '{"n":%s,"j":%s}\n' "$(json_text "$n")" "$j"
            done; } | jq -rs --slurpfile w <(printf '%s' "$wl") 'sort_by(.n) | .[] | .n as $n | (if has("s") then .s | split(",")[] else (try (.j | '"$SPACES_JQ"') catch empty) end)
        | select(. != "") | select(. as $ws | any($w[0].result.workspaces[]; .workspace_id == $ws)) | [$n, .] | @tsv' 2>/dev/null)"; then
        [ -z "$out" ] || printf '%s\n' "$out"
        return 0
    fi
    for f in "$d"/closed/*.yaml; do
        [ -f "$f" ] || continue
        n="${f##*/}"; n="${n%.yaml}"
        while IFS= read -r ws; do
            [ -n "$ws" ] || continue
            jq -e --arg w "$ws" 'any(.result.workspaces[]; .workspace_id == $w)' >/dev/null <<<"$wl" || continue
            printf '%s\t%s\n' "$n" "$ws"
        done < <(yq -r "$SPACES_JQ" "$f" 2>/dev/null)
    done
}

# release_gone REPO LANE FILE: each unconfirmed entry whose resource a successful Herdr read shows gone
# is released (J.5, here before a release as well): an agent no `herdr agent list` row names, a
# workspace (or worktree, with no checkout and no git record left) `herdr workspace list` does not
# list, a tab `herdr tab get` does not find. A failed read releases nothing.
release_gone() {
    local r="$1" n="$2" f="$3" lj al="" wl="" ent kind e gone out path
    lj="$(read_json "$f")" || return 0
    jq -e 'any((.owned // [])[]; .status == "unconfirmed")' >/dev/null <<<"$lj" || return 0
    al="$(hx agent list 2>/dev/null)" && jq -e '.result.agents | arrays' >/dev/null 2>&1 <<<"$al" || al=""
    wl="$(hx workspace list 2>/dev/null)" && jq -e '.result.workspaces | arrays' >/dev/null 2>&1 <<<"$wl" || wl=""
    while IFS=$'\t' read -r ent kind; do
        [ -n "$ent" ] || continue
        e="$(jq -c --argjson n "$ent" '.owned[] | select(.n == $n)' <<<"$lj")"
        gone=0
        case "$kind" in
        agent) [ -z "$al" ] || jq -e --arg a "$(jq -r '.name // ""' <<<"$e")" 'any(.result.agents[]; .name == $a)' >/dev/null <<<"$al" || gone=1 ;;
        workspace | worktree)
            path="$(jq -r '.path // ""' <<<"$e")"
            if [ -n "$wl" ] && ! jq -e --arg w "$(jq -r '.workspace // .name // ""' <<<"$e")" 'any(.result.workspaces[]; .workspace_id == $w)' >/dev/null <<<"$wl"; then
                gone=1
                if [ -n "$path" ]; then
                    { [ ! -e "$path" ] && out="$(git -C "$r" worktree list --porcelain 2>/dev/null)" && ! grep -qxF "worktree $path" <<<"$out"; } || gone=0
                fi
            fi ;;
        tab) out="$(hx tab get "$(jq -r '.tab // .name // ""' <<<"$e")" 2>&1)" || ! grep -q tab_not_found <<<"$out" || gone=1 ;;
        esac
        [ "$gone" -eq 0 ] || lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --released "found absent before the release" >/dev/null
    done < <(jq -r '(.owned // [])[] | select(.status == "unconfirmed") | [.n, .kind] | @tsv' <<<"$lj")
}

# resolve_creating REPO LANE FILE: each entry a create left `creating` for longer than
# HERDR_GRAPH_CREATING_STALE seconds (default 300; a start that stopped between its intent and its
# confirm) is settled from what a successful read shows, so it never blocks a close forever:
#   agent: `herdr agent list` names it: adopted (its pane); does not: failed (found absent).
#   tab: its workspace (the entry's, else the lane's) is not listed: failed (found absent); a tab a
#     node recorded that no entry holds and `herdr tab get` finds: adopted; else, when the lane owns
#     that workspace, failed (it closes with the lane's workspace).
#   workspace/worktree: a later entry of these kinds: failed (superseded); the checkout of the lane's
#     branch in `git worktree list`: adopted (its workspace when listed); none and no workspace on
#     it: failed (found absent).
# A failed read settles nothing: the entry stays and the close asks the user.
resolve_creating() {
    local r="$1" n="$2" f="$3" lj ent kind e al wl gl ws tab out co br later stale
    stale="${HERDR_GRAPH_CREATING_STALE:-300}"
    lj="$(read_json "$f")" || return 0
    jq -e --argjson s "$stale" 'any((.owned // [])[]; .status == "creating" and (now - ((.at // "") | try fromdate catch 0)) >= $s)' >/dev/null <<<"$lj" || return 0
    al="$(hx agent list 2>/dev/null)" && jq -e '.result.agents | arrays' >/dev/null 2>&1 <<<"$al" || al=""
    wl="$(hx workspace list 2>/dev/null)" && jq -e '.result.workspaces | arrays' >/dev/null 2>&1 <<<"$wl" || wl=""
    gl="$(git -C "$r" worktree list --porcelain 2>/dev/null)" || gl=""
    br="$(jq -r '.branch // ""' <<<"$lj")"
    while IFS=$'\t' read -r ent kind; do
        [ -n "$ent" ] || continue
        e="$(jq -c --argjson n "$ent" '.owned[] | select(.n == $n)' <<<"$lj")"
        case "$kind" in
        agent)
            [ -n "$al" ] || continue
            out="$(jq -r --arg a "$(jq -r '.name // ""' <<<"$e")" '[.result.agents[] | select(.name == $a)][0].pane_id // empty' <<<"$al")"
            if [ -n "$out" ]; then lane_sh own --repo "$r" --lane "$n" --kind agent --entry "$ent" --id "$(jq -r .name <<<"$e")" --pane "$out" >/dev/null
            elif [ -n "$(jq -r '.name // ""' <<<"$e")" ]; then lane_sh own --repo "$r" --lane "$n" --kind agent --entry "$ent" --failed "found absent: a start that stopped before its confirm" >/dev/null; fi ;;
        tab)
            [ -n "$wl" ] || continue
            ws="$(jq -r --argjson e "$e" '$e.workspace // ([(.owned // [])[] | select(.status == "owned" and (.kind | IN("worktree", "workspace")) and (.workspace // "") != "")][-1].workspace) // .workspace // ""' <<<"$lj")"
            if [ -z "$ws" ] || ! jq -e --arg w "$ws" 'any(.result.workspaces[]; .workspace_id == $w)' >/dev/null <<<"$wl"; then
                lane_sh own --repo "$r" --lane "$n" --kind tab --entry "$ent" --failed "found absent: its workspace ${ws:-?} is gone" >/dev/null; continue
            fi
            tab=""
            for out in $(jq -r '[(.owned // [])[] | select(.kind == "tab") | (.tab // .name // empty)] as $held
                | [(.nodes // {})[] | (.tab // "") | select(. != "" and (IN($held[]) | not))] | unique | .[]' <<<"$lj"); do
                hx tab get "$out" >/dev/null 2>&1 && { tab="$out"; break; }
            done
            if [ -n "$tab" ]; then lane_sh own --repo "$r" --lane "$n" --kind tab --entry "$ent" --id "$tab" --workspace "$ws" >/dev/null
            elif jq -e --arg w "$ws" 'any((.owned // [])[]; .status == "owned" and (.kind | IN("worktree", "workspace")) and .workspace == $w)' >/dev/null <<<"$lj"; then
                lane_sh own --repo "$r" --lane "$n" --kind tab --entry "$ent" --failed "never confirmed: it closes with the lane's workspace $ws" >/dev/null
            fi ;;
        workspace | worktree)
            # an extra worktree (lane.sh own --extra): owned when git lists its path, else failed
            out="$(jq -r 'if .extra then .path // "" else "" end' <<<"$e")"
            if [ -n "$out" ]; then
                if [ -n "$(extra_common "$out")" ]; then
                    lane_sh own --repo "$r" --lane "$n" --kind worktree --entry "$ent" --path "$out" >/dev/null
                else lane_sh own --repo "$r" --lane "$n" --kind worktree --entry "$ent" --failed "found absent: no worktree at $out" >/dev/null; fi
                continue
            fi
            later="$(jq -r --argjson n "$ent" '[(.owned // [])[] | select((.kind | IN("worktree", "workspace")) and .n > $n and .status != "creating" and (.extra | not)) | .n][0] // empty' <<<"$lj")"
            if [ -n "$later" ]; then
                lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --failed "superseded by entry $later" >/dev/null; continue
            fi
            [ -n "$wl" ] && [ -n "$gl" ] && [ -n "$br" ] || continue
            co="$(awk -v b="branch refs/heads/$br" '/^worktree / {p = substr($0, 10)} $0 == b {print p; exit}' <<<"$gl")"
            [ "$co" != "$r" ] || co=""
            ws=""
            [ -z "$co" ] || ws="$(jq -r --arg c "$co" '[.result.workspaces[] | select((.worktree.checkout_path // .checkout_path // "") == $c)][0].workspace_id // empty' <<<"$wl")"
            if [ -n "$co" ]; then lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" ${ws:+--workspace "$ws"} --path "$co" >/dev/null
            else lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --failed "found absent: no checkout of $br" >/dev/null; fi ;;
        esac
    done < <(jq -r --argjson s "$stale" '(.owned // [])[] | select(.status == "creating" and (now - ((.at // "") | try fromdate catch 0)) >= $s) | [.n, .kind] | @tsv' <<<"$lj")
}

# unsure_entries LANE-JSON: the owned entries that block any release ("" when none)
unsure_entries() {
    jq -r '[(.owned // [])[] | select(.status | IN("creating", "unconfirmed"))
        | if .status == "creating" then "creation not confirmed: \(.kind) started \(.at)" else "\(.kind) \(.name // .workspace // .tab // "?") not confirmed (old lane file, unconfirmed)" end] | join("; ")' <<<"$1"
}

# records_whole REPO: git's worktree records (<common dir>/worktrees/<name>) that still hold git's own
# gitdir and HEAD files, one per line: <name><TAB><checkout> (the checkout from the gitdir file)
records_whole() {
    local c d g
    c="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
    for d in "$c"/worktrees/*; do
        [ -f "$d/gitdir" ] && [ -f "$d/HEAD" ] || continue
        g=""; IFS= read -r g <"$d/gitdir" || true
        printf '%s\t%s\n' "${d##*/}" "${g%/.git}"
    done
    return 0
}
# records_harmed REPO LANE OWN BEFORE: after a worktree removal, every other record that held git's
# files before it (BEFORE: records_whole), lost them and whose checkout is still there (its record folder
# when no checkout is known) is said (stderr) and noted. A record whose checkout is gone was removed
# normally (a close of another lane at the same time, the user), also when its folder stays with another
# tool's files: nothing is said. Nothing is deleted or pruned here:
# such a record may belong to a live worktree, and its leftover files (another tool's) are not ours.
records_harmed() {
    local r="$1" n="$2" own="$3" c name co now lost=""
    c="$(git -C "$r" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
    now="$(records_whole "$r" | cut -f1)"
    while IFS=$'\t' read -r name co; do
        [ -n "$name" ] && [ "$name" != "$own" ] || continue
        grep -Fxq -- "$name" <<<"$now" && continue
        if [ -n "$co" ]; then [ -e "$co" ] || continue; else [ -d "$c/worktrees/$name" ] || continue; fi
        lost="$lost${lost:+, }$name"
    done <<<"$4"
    [ -n "$lost" ] || return 0
    local msg="OTHER WORKTREE RECORD DAMAGED: $lost lost git's own files during the removal of this lane's worktree; this close deleted nothing there; never run git worktree prune (it deletes those records); to repair one, see docs/lane-end.md (a damaged worktree record)"
    printf '%s\n' "$msg" >&2
    lane_sh note --repo "$r" --lane "$n" --text "$msg" >/dev/null
}

# trust_standing SESSION REPO: the session's standing answer to the folder trust dialog for REPO's
# checkouts (lane worktrees and clones), empty when there is none: a standing entry whose text names
# trust and that is recorded for this repository, or, recorded for none, whose text names this one
# (names_repo); else such a line of <scratch>/graph-dialogs. An answer for one repository never
# answers for another: when none names this one, the user is asked.
trust_standing() {
    local sj sc
    sj="$(session_json "$1")"
    jq -r --arg r "${2%/}" '[(.standing // [])[] | select(((.text // "") | test("trust"; "i")) and ((.repo // "") | rtrimstr("/")) == $r) | .text][0] // empty' <<<"$sj" 2>/dev/null | grep . && return 0
    jq -r '(.standing // [])[] | select(((.text // "") | test("trust"; "i")) and (.repo // "") == "") | .text | gsub("\n"; " ")' <<<"$sj" 2>/dev/null |
        names_repo "${2%/}" | grep . && return 0
    sc="$(jq -r '.scratch // ""' <<<"$sj" 2>/dev/null)"
    [ -n "$sc" ] && [ -s "$sc/graph-dialogs" ] || return 0
    grep -i 'trust' "$sc/graph-dialogs" | names_repo "${2%/}"
    return 0
}
# names_repo REPO: the first line of stdin that names this repository: its path or a path in it, or its
# folder name as a whole word (also as the end of owner/name). An absolute path that only ends in that
# name is another repository.
names_repo() {
    awk -v r="$1" -v h="$HOME" 'BEGIN { b = r; sub(/.*\//, "", b); if (b == "") exit }
        { n = split($0, w, /[ \t"`,;()\047]+/)
          for (i = 1; i <= n; i++) {
              t = w[i]; sub(/[.:!?\/]+$/, "", t)
              if (substr(t, 1, 2) == "~/") t = h substr(t, 2)
              if (t == "") continue
              if (t == b || t == r || index(t, r "/") == 1) { print; exit }
              if (substr(t, 1, 1) != "/" && length(t) > length(b) && substr(t, length(t) - length(b)) == "/" b) { print; exit }
          } }'
}
# trust_screen AGENT KIND: 0 when AGENT's screen shows the folder trust dialog of its client KIND, with the
# choice to trust selected: its question, and the last selected line is that choice. Any other dialog (a
# permission prompt, "Yes" selected) is 1, also when an answered trust dialog or a text about one is above it.
trust_screen() {
    screen_of "$1" visible 40 | LC_ALL=C awk -v kind="$2" '
        { l = tolower($0); all = all " " l
          if (match(l, /^([ \t]|│|\|)*(❯|›|>)[ \t]+([0-9]+[.)][ \t]+)?/)) pick = substr(l, RLENGTH + 1) }
        END {
            gsub(/([ \t]|│|\|)+/, " ", all)
            if (kind == "claude") ok = all ~ /quick safety check|do you trust the files in this folder|trust this folder\?/ && pick ~ /^yes, (i trust this folder|proceed)/
            else if (kind == "codex") ok = all ~ /do you trust the contents of this directory|trust this folder\?/ && pick ~ /^(yes, continue|trust and continue)/
            else if (kind == "agy") ok = all ~ /do you trust the contents of this project/ && pick ~ /^yes, i trust this folder/
            exit !ok
        }'
}
# trust_need LANE NODE AGENT PANE WHAT: one NEEDS YOU item for the dialog WHAT that AGENT waits on; prints its id
trust_need() {
    local title="Trust the folder: $3" text="Answer the trust dialog in that pane"
    [ "$5" = "$TRUST_DLG" ] || { title="Answer the dialog: $3"; text="Only you answer it, in that pane"; }
    bash "$HERE/session.sh" add --session "$sess_t" --list needs --person access --title "$title" --lane "$1" --repo "$r" \
        --text "Agent $3 (lane $1, node $2) waits on $5 in pane $4. $text; the engine sends the brief once the agent is past it." 2>/dev/null | awk '/^ADDED/ {print $3}'
}
TRUST_DLG="the folder trust dialog"

# trust_apply LANE NODE AGENT PANE TEXT KIND: answers the folder trust dialog of AGENT in PANE with the
# standing answer TEXT (Enter takes the dialog's first choice, trust, in Claude Code, Codex and agy) and
# records it; the next start sends the brief once the agent is past the dialog.
# Only when the screen shows that dialog now: 1, and no key, for another or an unreadable screen.
trust_apply() {
    trust_screen "$3" "$6" || return 1
    hx pane send-keys "$4" enter >/dev/null 2>&1 || return 1
    bash "$HERE/decide.sh" add --by engine --session "$sess_t" --class startup-answer --lane "$1" --repo "$r" \
        --what "answered the folder trust dialog of $3 (node $2, pane $4)" --why "a standing answer covers it" --source "$5" \
        --reversible no >/dev/null 2>&1 || true
    printf 'DID %s answered the folder trust dialog of %s in pane %s with the standing answer: %s\n' "$1" "$3" "$4" "$5"
}

# reviewr_clear REPO RECORD: before the lane's worktree removal, delete only the reviewr/ folder that the
# Herdr plugin persiyanov.reviewr writes into the lane's own record .git/worktrees/RECORD/ (git cannot
# delete that record while reviewr writes into it: "Directory not empty"). Nothing else in that record,
# never another record, never git worktree prune.
reviewr_clear() {
    local c
    case "$2" in "" | . | .. | */*) return 0 ;; esac
    c="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
    [ -n "$c" ] && [ -d "$c/worktrees/$2/reviewr" ] || return 0
    rm -rf "${c:?}/worktrees/${2:?}/reviewr"
}

# release_owned REPO LANE FILE: release every owned entry by its exact id, in order: agents, tabs,
# workspace and worktree. Sets $fails ("" when every entry is released, not ours or found absent).
release_owned() {
    local r="$1" n="$2" f="$3" lj ent kind e out tab ws path wl gl listed inlist why own_rec recs rm_rc
    lj="$(read_json "$f")"
    fails=""
    while IFS=$'\t' read -r ent kind; do
        [ -n "$ent" ] || continue
        e="$(jq -c --argjson n "$ent" '.owned[] | select(.n == $n)' <<<"$(read_json "$f")")"
        case "$kind" in
        agent)
            out="$(bash "$HERE/dispose.sh" --repo "$r" --lane "$n" --entry "$ent" --yes ${fopt:+"$fopt"} 2>&1)" || fails="$fails${fails:+; }agent $(jq -r .name <<<"$e"): $out" ;;
        tab)
            tab="$(jq -r '.tab // .name // ""' <<<"$e")" ws="$(jq -r '.workspace // ""' <<<"$e")"
            if out="$(hx tab get "$tab" 2>&1)"; then
                if [ -n "$ws" ] && [ "$(jq -r '.result.tab.workspace_id // ""' <<<"$out" 2>/dev/null)" != "$ws" ]; then
                    lane_sh own --repo "$r" --lane "$n" --kind tab --entry "$ent" --not-ours >/dev/null
                elif hx tab close "$tab" >/dev/null 2>&1; then
                    lane_sh own --repo "$r" --lane "$n" --kind tab --entry "$ent" --released "tab closed" >/dev/null
                else fails="$fails${fails:+; }tab $tab: herdr tab close failed"; fi
            elif grep -q tab_not_found <<<"$out"; then
                lane_sh own --repo "$r" --lane "$n" --kind tab --entry "$ent" --released "found absent" >/dev/null
            else fails="$fails${fails:+; }tab $tab: $(head -1 <<<"$out")"; fi ;;
        workspace | worktree)
            ws="$(jq -r '.workspace // ""' <<<"$e")" path="$(jq -r '.path // ""' <<<"$e")"
            if [ "$(jq -r '.extra // false' <<<"$e")" = true ]; then
                extra_release "$r" "$n" "$lj" "$ent" "$path"; continue
            fi
            if ! wl="$(hx workspace list 2>/dev/null)" || ! jq -e '.result.workspaces | arrays' >/dev/null 2>&1 <<<"$wl"; then
                fails="$fails${fails:+; }workspace $ws: READ FAILED (herdr workspace list)"; continue
            fi
            listed="$(jq -c --arg w "$ws" '[.result.workspaces[] | select(.workspace_id == $w)][0] // empty' <<<"$wl")"
            if [ "$kind" = workspace ] || [ -z "$path" ]; then
                if [ -z "$listed" ]; then lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --released "found absent" >/dev/null
                elif out="$(space_close "$lj" "$ws")"; then lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --released "workspace ${out/kept:/kept open:}" >/dev/null
                else fails="$fails${fails:+; }workspace $ws: $out"; fi
                continue
            fi
            gl="$(git -C "$r" worktree list --porcelain 2>/dev/null)" || { fails="$fails${fails:+; }worktree $path: READ FAILED (git worktree list)"; continue; }
            inlist=0; grep -qxF "worktree $path" <<<"$gl" && inlist=1
            if [ -z "$listed" ] && [ "$inlist" -eq 0 ] && [ ! -e "$path" ]; then
                lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --released "found absent" >/dev/null; continue
            fi
            if [ -z "$listed" ]; then
                # its workspace is gone (closed outside the engine): the checkout is never removed here;
                # the user owns it now, and the close goes on (KEPT)
                lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --transferred "kept: its workspace is gone" >/dev/null
                kept="$kept${kept:+
}KEPT $path: still there without its workspace; remove it with git worktree remove when it is not needed"; continue
            fi
            if [ "$(jq -r '.worktree.checkout_path // .checkout_path // ""' <<<"$listed")" != "$path" ]; then
                fails="$fails${fails:+; }workspace $ws is not the lane's any more"; continue
            fi
            # a retry after a removal whose workspace herdr left open, or after one where git kept its
            # record folder (only the git record is left, the checkout is gone): only that workspace is left
            if [ -e "$path" ]; then
                why="$(worktree_kept "$r" "$lj" "$path")"
                if [ -n "$why" ] && [ "${force:-0}" -eq 1 ]; then
                    # force close: the checkout stays, the user owns it now; the close goes on
                    lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --transferred "force close: kept, $why" >/dev/null
                    kept="$kept${kept:+
}KEPT $path: $why"; continue
                fi
                # a setting closes the lane: the folder stays, the record closes (one digest line names it)
                if [ -n "$why" ] && [ -n "${CLOSE_PERM:-}" ]; then
                    lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --transferred "kept: $why" >/dev/null
                    kept="$kept${kept:+
}KEPT $path: $why"; continue
                fi
                if [ -n "$why" ]; then fails="$fails${fails:+; }worktree kept: $why ($path)"; continue; fi
                # the lane's own record, found by its checkout path (a broken .git file cannot hide it)
                recs="$(records_whole "$r")"
                own_rec="$(awk -F'\t' -v p="$path" '$2 == p { print $1; exit }' <<<"$recs")"
                [ -n "$own_rec" ] || { own_rec="$(git -C "$path" rev-parse --path-format=absolute --git-dir 2>/dev/null)" own_rec="${own_rec##*/}"; }
                reviewr_clear "$r" "$own_rec"
                rm_rc=0; out="$(hx worktree remove --workspace "$ws" 2>&1)" || rm_rc=1
                records_harmed "$r" "$n" "$own_rec" "$recs"
                if [ "$rm_rc" -ne 0 ]; then
                    if [ -e "$path" ]; then fails="$fails${fails:+; }worktree $path: $(head -1 <<<"$out")"; continue; fi
                    # the checkout is gone; git could not delete .git/worktrees/<name> because another
                    # tool left files there. Those files are not ours: the folder is left as it is
                    lane_sh note --repo "$r" --lane "$n" --text "worktree $path removed; git kept its record folder: $(head -1 <<<"$out" | tr -d '\n' | cut -c1-200)" >/dev/null
                fi
            fi
            # released only when a successful read shows the workspace gone, or its close succeeds
            if ! wl="$(hx workspace list 2>/dev/null)" || ! jq -e '.result.workspaces | arrays' >/dev/null 2>&1 <<<"$wl"; then
                fails="$fails${fails:+; }worktree $path removed; workspace $ws: READ FAILED (herdr workspace list)"; continue
            fi
            listed="$(jq -c --arg w "$ws" '[.result.workspaces[] | select(.workspace_id == $w)][0] // empty' <<<"$wl")"
            if [ -n "$listed" ]; then
                if [ "$(jq -r '.worktree.checkout_path // .checkout_path // ""' <<<"$listed")" != "$path" ]; then
                    fails="$fails${fails:+; }worktree $path removed; workspace $ws is not the lane's any more"; continue
                fi
                out="$(space_close "$lj" "$ws")" || { fails="$fails${fails:+; }worktree $path removed; workspace $ws: $out"; continue; }
                case "$out" in kept:*) lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --released "worktree removed; workspace ${out/kept:/kept open:}" >/dev/null; continue ;; esac
            fi
            lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --released "worktree removed" >/dev/null ;;
        esac
    done < <(jq -r '[(.owned // [])[] | select(.status == "owned")] | sort_by({agent: 0, tab: 1, workspace: 2, worktree: 2}[.kind]) | .[] | [.n, .kind] | @tsv' <<<"$lj")
}

# mon_close_undo: the EXIT trap of a monitor close after its preparation (MON_UNDO: REPO<tab>LANE).
# The close was refused, so the monitor watches again: lane.sh restart (DONE -> MONITORING, the
# prepared run closed, a new run next tick). Said on stderr, after the refusal
MON_UNDO=""
mon_close_undo() {
    local r n
    [ -n "$MON_UNDO" ] || return 0
    r="${MON_UNDO%%$'\t'*}" n="${MON_UNDO#*$'\t'}"
    MON_UNDO=""
    [ -f "$(lane_file "$r" "$n")" ] || return 0
    if HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" restart --repo "$r" --lane "$n" --reason "its close was refused" >/dev/null 2>&1; then
        printf 'the monitor %s watches again: restarted after the refused close\n' "$n" >&2
    else
        printf 'WARNING: the monitor %s stays DONE after the refused close; monitor.sh restart --monitor %s watches again\n' "$n" "$n" >&2
    fi
}

close_lane() {
    local r n f lj st url pst ent kind ws path tab out wl gl why fails="" e perm=""
    r="$(repo_list | head -1)"
    [ -n "$r" ] || die "no repository" 2
    n="$lane" f="$(lane_file "$r" "$lane")"
    [ -f "$f" ] || die "NO LANE: $lane" 6
    lj="$(read_json "$f")"
    st="$(jq -r '.state // ""' <<<"$lj")"
    terminals_ask "$r" "$n" "NOT CLOSED"
    # --abandon: an unfinished (or paused) lane ends, only on the user's word, recorded; the same
    # release of owned entries (a checkout with changes is never removed); the branch and the pull
    # request stay as they are
    # a monitor agent works while it watches (it waits between checks): the user's yes to close or
    # abandon a monitor lane disposes of it even then (dispose.sh --force)
    if [ "$yes" -eq 1 ] && [ "$(jq -r '.pattern // ""' <<<"$lj")" = monitor ]; then fopt=--force; fi
    if [ "$abandon" -eq 1 ]; then
        [ "$force" -eq 0 ] || [ "$yes" -eq 1 ] || die "NOT CLOSED: --force closes lane $n ($st) only on the user's explicit word; ask the user, then engine.sh close --lane $n --force --yes --text WORDS" 6
        [ "$yes" -eq 1 ] || die "NOT CLOSED: --abandon ends lane $n ($st) only on the user's word; ask the user, then engine.sh close --lane $n --abandon --yes [--text WHY]" 6
    else
        # a monitor lane closes from MONITORING too, on the user's yes: monitor.sh close --prepare writes
        # its final report when the agent wrote none and moves it to done in one locked update. A
        # refused close never stops it: a pause refuses before anything changes, and any refusal after
        # the preparation restarts it (mon_close_undo), unless the user had stopped it before
        if [ "$st" = monitoring ] && [ "$(jq -r '.pattern // ""' <<<"$lj")" = monitor ]; then
            [ "$yes" -eq 1 ] || die "NOT CLOSED: lane $n is a monitor that watches; ask the user, then monitor.sh close --monitor $n --yes" 6
            [ "$(jq -r '.paused // null' <<<"$lj")" = null ] || die "NOT CLOSED: lane $n is paused ($(jq -r '.paused.text' <<<"$lj")); engine.sh resume first" 6
            out="$(bash "$HERE/monitor.sh" close --prepare --yes --repo "$r" --monitor "$n" 2>&1)" || die "NOT CLOSED: $(head -1 <<<"$out")" 6
            if [ "$(jq -r '.stop // null' <<<"$lj")" = null ]; then
                MON_UNDO="$r"$'\t'"$n"
                trap 'mon_close_undo' EXIT
            fi
            lj="$(read_json "$f")" st="$(jq -r '.state // ""' <<<"$lj")"
        fi
        [ "$st" = "done" ] || die "NOT CLOSED: lane $n is $st; only a done lane closes (to end an unfinished lane on the user's word: engine.sh close --lane $n --abandon --yes --text WHY)" 6
        [ "$(jq -r '.paused // null' <<<"$lj")" = null ] || die "NOT CLOSED: lane $n is paused ($(jq -r '.paused.text' <<<"$lj")); engine.sh resume first" 6
    fi
    # without the user's word (now, or recorded by an earlier close) no close ends a lane that is held:
    # an after-merge criterion not met, or a node that runs again (finish_hold, src/done.sh)
    if [ "$yes" -eq 0 ]; then
        why="$(jq -r "$STATE_JQ$DONE_JQ"' if (.close_permission.by // "") | IN("user", "migrated") then "" else finish_hold end' <<<"$lj")"
        [ -z "$why" ] || die "NOT CLOSED: $why" 6
        # an item of the lane that only the user can settle goes with the lane: no setting takes it away unseen
        why="$(jq -r "$STATE_JQ"'person_asked // empty | "question \(.id) (\((.title // .text) | split("\n")[0]))"' <<<"$lj")"
        [ -z "$why" ] || die "NOT CLOSED: its $why waits under NEEDS YOU; next: the user" 6
        why="$(lane_needs "$r" "$n" "$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")" waits | awk -F '\t' 'NR == 1 { print "#" $2 " (" $3 ")" }')"
        [ -z "$why" ] || die "NOT CLOSED: its item $why waits under NEEDS YOU; next: the user" 6
    fi
    # permission, recorded
    if [ "$force" -eq 1 ]; then
        perm="force-closed on the user's word${qid:+ (question $qid)} while $st${text:+: $text}"
        lane_sh note --repo "$r" --lane "$n" --text "close: $perm" >/dev/null
    elif [ "$abandon" -eq 1 ]; then
        perm="abandoned on the user's word${qid:+ (question $qid)} while $st${text:+: $text}"
        lane_sh note --repo "$r" --lane "$n" --text "close: $perm" >/dev/null
    elif [ "$yes" -eq 1 ]; then
        perm="the user said yes${qid:+ (question $qid)}"
        lane_sh note --repo "$r" --lane "$n" --text "close: $perm" >/dev/null
    elif [ "$(jq -r '.close_permission.by // ""' <<<"$lj")" != "" ]; then
        :
    elif [ "${CLOSE_PERM:-}" = "lifecycle on" ] && [ "$(bash "$HERE/lifecycle.sh" stage --repo "$r" --lane "$n" --json 2>/dev/null | jq -r '.lane // ""')" = closed ]; then
        # the lane's lifecycle reached its last stage (lane: closed), each stage after the merge the user's
        perm="lifecycle: its last stage"; lane_sh note --repo "$r" --lane "$n" --text "close: its lifecycle reached its last stage" >/dev/null
    elif [ "${CLOSE_PERM:-}" = "afk cleanup" ]; then
        # cleanup.sh run --afk, after the nine checks of an AFK worktree removal held
        perm="AFK worktree removal"; lane_sh note --repo "$r" --lane "$n" --text "close: AFK worktree removal: its nine checks held (cleanup.sh run --afk)" >/dev/null
    elif [ "${CLOSE_PERM:-}" = "close-on-merge on" ]; then
        perm="$CLOSE_PERM"; lane_sh note --repo "$r" --lane "$n" --text "close: close-on-merge on (the PR merged, nothing planned after it)" >/dev/null
    else
        case "$(toggle_state autoclose "$(lane_session "" "$(lane_fields "$lj"; printf '%s' "$LF_OWNER")")" "$r" "$n")" in
            "on "*) perm="auto-close on"; lane_sh note --repo "$r" --lane "$n" --text "close: auto-close on" >/dev/null ;;
            *) die "NOT CLOSED: auto-close is off for lane $n; ask the user, then engine.sh close --yes" 6 ;;
        esac
    fi
    # preconditions. A start that still runs ends first (src/startjob.sh start_hold), and what it left
    # half-made is settled now, so its agent is released with the lane's
    start_hold "$r" "$n"
    release_gone "$r" "$n" "$f"
    HERDR_GRAPH_CREATING_STALE="${START_HELD:-${HERDR_GRAPH_CREATING_STALE:-}}" resolve_creating "$r" "$n" "$f"
    lj="$(read_json "$f")"
    why="$(unsure_entries "$lj")"
    if [ -n "$why" ] && [ "$force" -eq 1 ]; then
        # force close: an entry not confirmed is never touched; it is the user's now
        while IFS=$'\t' read -r ent kind; do
            [ -n "$ent" ] || continue
            lane_sh own --repo "$r" --lane "$n" --kind "$kind" --entry "$ent" --transferred "force close: not confirmed, left as it is" >/dev/null
        done < <(jq -r '(.owned // [])[] | select(.status | IN("creating", "unconfirmed")) | [.n, .kind] | @tsv' <<<"$lj")
        kept="KEPT entries not confirmed (left as they are): $why"
        lj="$(read_json "$f")" why=""
    fi
    [ -z "$why" ] || die "NOT CLOSED: $why; ask the user" 6
    # a review lane offers its findings to the reviewed pull request's owner first
    if [ "$abandon" -eq 0 ] && [ -n "$(forwards "$lj")" ]; then
        die "NOT CLOSED: the findings of review lane $n were neither forwarded nor declined; forward them (the FORWARD line of engine.sh tick) or lane.sh set --key forwarded --value declined" 6
    fi
    url="$(jq -r "$PR_JQ" <<<"$lj")"
    if [ "$abandon" -eq 0 ] && { [ -n "$url" ] || [ -n "$(jq -r '.facts.pr.url // ""' <<<"$lj")" ]; }; then
        [ "$(jq -r '.facts.pr.state // ""' <<<"$lj")" = MERGED ] || { lane_sh facts --repo "$r" --lane "$n" --key pr --value '{"state":"UNKNOWN","error":"read again for the close"}' >/dev/null
            [ "$no_gh" -eq 1 ] || bash "$HERE/ghfacts.sh" refresh --repo "$r" >/dev/null 2>&1; gh_cache_load "$r"; own_pr "$r" "$f"; }
        lj="$(read_json "$f")"
        pst="$(jq -r '.facts.pr.state // ""' <<<"$lj")"
        case "$pst" in
            MERGED | CLOSED) ;;
            OPEN) die "NOT CLOSED: PR #$(jq -r '.facts.pr.number' <<<"$lj") is open; close it on GitHub or merge it" 6 ;;
            *) die "NOT CLOSED: PR facts unknown: $(jq -r '.facts.pr.error // "no read"' <<<"$lj")" 6 ;;
        esac
    fi
    # the ui-mode servers the lane recorded (ui-hub.sh serve) stop before its checkout goes, by lane and
    # by its worktrees; the hub too once nothing uses it (src/uiasks.sh ui_hub_release). Best effort
    ui_hub_release "$r" --lane "$n" >/dev/null
    while IFS= read -r path; do
        [ -z "$path" ] || ui_hub_release "$r" --worktree "$path" >/dev/null
    done < <(jq -r '(.owned // [])[] | select(.kind == "worktree") | .path // ""' <<<"$lj")
    # its servers on this computer too (servers.sh cleanup): a server holds its checkout
    [ ! -e "$(state_root)/servers.json" ] || bash "$HERE/servers.sh" cleanup --repo "$r" --lane "$n" </dev/null >/dev/null || printf 'WARNING: a server of %s was not stopped (servers.sh list)\n' "$n" >&2
    # its prepared terminals that do not run leave first, so the end of their pane is no lost terminal
    [ ! -e "$(state_root)/terminals.json" ] || bash "$HERE/terminal.sh" lane-closed --repo "$r" --lane "$n" >/dev/null 2>&1
    release_owned "$r" "$n" "$f"
    if [ -n "$fails" ]; then
        lane_sh note --repo "$r" --lane "$n" --text "close failed: $fails" >/dev/null
        die "NOT CLOSED: close failed: $fails" 6
    fi
    # force close: every open question is withdrawn (the lane ends; nothing waits for an answer)
    if [ "$force" -eq 1 ]; then
        for e in $(jq -r '(.questions // [])[] | select(.answer == null) | .id' <<<"$(read_json "$f")"); do
            lane_sh withdraw --repo "$r" --lane "$n" --id "$e" --reason "the lane was force-closed on the user's word" >/dev/null 2>&1 ||
                die "NOT CLOSED: could not withdraw question $e of lane $n" 6
        done
    fi
    out="$(HERDR_GRAPH_ENGINE_CLOSE=1 HERDR_GRAPH_ENGINE_ABANDON="$([ "$abandon" -eq 1 ] && echo 1)" bash "$HERE/lane.sh" close --repo "$r" --lane "$n" ${perm:+--permission "$perm"} 2>&1)" || die "${out:-NOT CLOSED: lane.sh close refused}" 6
    if [ -n "$MON_UNDO" ]; then MON_UNDO=""; trap - EXIT; fi
    # the lane is closed: the view and the other lanes need a tick, the caller does not. With the timer's
    # loop alive it runs detached, so a close never waits for a full tick
    if [ -n "${IN_ACT:-}" ]; then :
    elif loop_pid_live; then tick_hand "$r"
    else repos="$r"; tick >/dev/null; fi
    [ -z "$kept" ] || printf '%s\n' "$kept"
    if [ "$force" -eq 1 ]; then printf 'CLOSED %s (force-closed)\n' "$n"
    elif [ "$abandon" -eq 1 ]; then printf 'CLOSED %s (abandoned)\n' "$n"; else printf 'CLOSED %s\n' "$n"; fi
}

# dispose_worktree: the checkout that a CLOSED lane left on disk, on the user's word (the graph panel's
# [dispose of worktree]). Only a worktree entry that the close did not release (owned, or transferred to
# the user), a linked worktree of its repository, on the lane's branch, by the keep rules of a close
# (worktree_kept), and with nobody in it. Never --force; the branch stays.
dispose_worktree() {
    local r n="$lane" f lj ent path extra why al rc=0 removed=0
    r="$(repo_list | head -1)"
    [ -n "$r" ] || die "no repository" 2
    f="$(lane_dir "$r")/closed/$n.yaml"
    if [ ! -f "$f" ]; then
        [ ! -f "$(lane_file "$r" "$n")" ] || die "NOT REMOVED: lane $n is open; only a CLOSED lane's worktree goes this way (engine.sh close releases an open one's)" 6
        die "NO LANE: $n" 6
    fi
    [ "$yes" -eq 1 ] || die "NOT REMOVED: the worktree of lane $n goes only on the user's word; ask the user, then engine.sh dispose-worktree --lane $n --yes" 6
    lj="$(read_json "$f")" || die "could not read $f"
    [ "$(jq -r '.adopted // false' <<<"$lj")" != true ] || die "NOT REMOVED: lane $n was adopted; its checkout was never the graph's" 6
    if ! al="$(hx agent list 2>/dev/null)" || ! jq -e '.result.agents | arrays' >/dev/null 2>&1 <<<"$al"; then
        die "NOT REMOVED: READ FAILED (herdr agent list)" 6
    fi
    while IFS=$'\x1f' read -r ent extra path; do
        [ -n "$ent" ] || continue
        if [ ! -e "$path" ]; then
            lane_sh own --closed --repo "$r" --lane "$n" --kind worktree --entry "$ent" --released "found absent" >/dev/null; continue
        fi
        if why="$(dispose_checkout "$r" "$lj" "$path" "$extra" "$al")"; then
            removed=1
            lane_sh own --closed --repo "$r" --lane "$n" --kind worktree --entry "$ent" --released "worktree removed on the user's word" >/dev/null
            printf 'WORKTREE REMOVED %s: %s\n' "$n" "$path"
        else
            rc=6; printf 'KEPT %s: %s\n' "$path" "$why"
        fi
    done < <(jq -r '(.owned // [])[] | select(.kind == "worktree" and (.path // "") != "" and (.adopted // false | not) and (.status | IN("owned", "transferred")))
        | [(.n | tostring), (.extra // false | tostring), .path] | join("\u001f")' <<<"$lj")
    [ "$rc" -ne 0 ] || [ "$removed" -eq 1 ] || printf 'NO WORKTREE %s: no worktree of the lane is left on disk; nothing to remove\n' "$n"
    return "$rc"
}

# dispose_checkout REPO LANE-JSON PATH EXTRA AGENT-LIST: removes one checkout of dispose_worktree, or fails
# and prints why it stays
dispose_checkout() {
    local r="$1" lj="$2" p="$3" extra="$4" cdir own br want why ws wl out
    cdir="$(extra_common "$p")"
    [ -n "$cdir" ] || { echo "not a linked git worktree, left as it is"; return 1; }
    br="$(git -C "$p" symbolic-ref -q --short HEAD 2>/dev/null)" || br=""
    if [ "$extra" = true ]; then
        lj="$(jq -c --arg b "$br" '.branch = $b | del(.facts.pr)' <<<"$lj")"
    else
        # the same path can hold another checkout by now: only the lane's own branch is the lane's
        own="$(git -C "$r" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
        [ "$cdir" = "$own" ] || { echo "it belongs to another repository"; return 1; }
        want="$(jq -r '.branch // ""' <<<"$lj")"
        [ -n "$want" ] && [ "$br" = "$want" ] || { echo "it is on ${br:+branch }${br:-no branch}, not on the lane's branch ${want:-(none recorded)}"; return 1; }
    fi
    # no lane name: an open lane of the same name counts as another lane
    why="$(worktree_kept "$r" "$(jq -c '.lane = ""' <<<"$lj")" "$p")"
    [ -z "$why" ] || { printf '%s\n' "$why"; return 1; }
    why="$(jq -r --arg p "$p" '[.result.agents[] | select([.cwd, .foreground_cwd] | any(. != null and (. == $p or startswith($p + "/")))) | .name // .pane_id // "?"][0] // empty' <<<"$5")"
    [ -z "$why" ] || { echo "agent $why works in it"; return 1; }
    if ! wl="$(hx workspace list 2>/dev/null)" || ! jq -e '.result.workspaces | arrays' >/dev/null 2>&1 <<<"$wl"; then echo "READ FAILED (herdr workspace list)"; return 1; fi
    ws="$(jq -r --arg p "$p" '[.result.workspaces[] | select((.worktree.checkout_path // .checkout_path // "") == $p) | .workspace_id][0] // empty' <<<"$wl")"
    if [ -n "$ws" ]; then
        why="$(space_kept "$lj" "$ws")"
        [ -z "$why" ] || { printf '%s\n' "$why"; return 1; }
    fi
    out="$(git -C "$p" rev-parse --path-format=absolute --git-dir 2>/dev/null)"
    [ "$extra" = true ] || reviewr_clear "$r" "${out##*/}"
    if [ -n "$ws" ]; then out="$(hx worktree remove --workspace "$ws" 2>&1)"
    else out="$(git --git-dir="$cdir" worktree remove "$p" 2>&1)"; fi
    # the folder decides: git can fail on its own record only, after the checkout is gone
    [ -e "$p" ] || return 0
    printf 'the removal failed: %s\n' "$(head -1 <<<"${out:-no reason given}")"
    return 1
}

why_lane() { # one line: shown, reason, next, since
    local r f v w def='{}'
    r="$(repo_list | head -1)"
    f="$(lane_file "$r" "$lane")"
    # only the section: the panel's slim view has it, in a file much smaller than view.json. It is
    # written right after view.json, so an older one is of the view before
    w="$(lane_dir "$r")/view-panel.json"
    if [ ! -s "$w" ] || [ "$w" -ot "${w%/*}/view.json" ]; then w="${w%/*}/view.json"; fi
    [ -f "$f" ] || f="$(lane_dir "$r")/closed/$lane.yaml"
    [ -f "$f" ] || die "NO LANE: $lane" 6
    v="$(jq -c --arg l "$lane" '[.[] | select(.lane == $l)][0] // {}' "$w" 2>/dev/null)" || v="{}"
    read_json "$f" | jq -c '[.]' | starts_live_json | jq -r --argjson v "${v:-$def}" --arg am "$(toggle_state automerge "$(lane_session "" "$(yq -r '.owner // ""' "$f")")" "$r" "$lane")" "$STATE_JQ$DONE_JQ$START_TEXT_JQ$WHY_JQ"'
        # the one line view.json carries as "why" too (src/state.sh why_text); here with how long each start runs
        .[0] | . as $l | why_text($v.section // shown; $am)
        | reduce (($l.nodes // {}) | to_entries[] | select(.value.status == "starting" and .value.claim != null)) as $x (.;
            ([now - (($x.value.claim.at // "") | try fromdate catch now), 0] | max | floor) as $s
            | split("\($x.key) starting: its start runs;") | join("\($x.key) starting: its start runs for \(if $s < 120 then "\($s) s" else "\($s / 60 | floor) min" end);"))'
    if [ -f "$(lane_dir "$r")/.tick/pid" ]; then printf 'tick lock held by %s since %s\n' "$(cat "$(lane_dir "$r")/.tick/pid")" "$(date -r "$(lane_dir "$r")/.tick" -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)"; fi
}

# a copy in a lane's checkout (a linked worktree: copy_linked) runs no engine command on the shared
# state: it hands over to the copy the timer runs (loop_newest: the installed copy), with the same
# arguments. A script of the checkout starts a tick by its own path (signal.sh's event scan, lane.sh,
# merge.sh, resume.sh), and that tick took the shared tick lock. With no other copy known it runs as it is.
# HERDR_GRAPH_USE_LOCAL=1 keeps this copy (development; src/copies.sh copy_handover).
if [ -z "${HERDR_GRAPH_USE_LOCAL:-}" ] && copy_linked "$HERE"; then
    newest="$(loop_newest)"
    [ -z "$newest" ] || [ "$newest" = "$HERE" ] || HERDR_GRAPH_TICK_LIMITED="$TICK_LIMITED" exec bash "$newest/engine.sh" ${ENGINE_ARGS[@]+"${ENGINE_ARGS[@]}"}
fi
# the start slot of this request (src/tickgate.sh): its pid, for tick() only; no process started from here holds it
TICK_START_PID="${HERDR_GRAPH_TICK_START_PID:-}"
unset HERDR_GRAPH_TICK_START_PID

case "$cmd" in
tick)
    # a detached tick (an event, the again flag) is background work; a tick someone waits for is not
    [ -z "${HERDR_GRAPH_EVENT:-}" ] || low_priority
    # on the event, panel and hook paths gh is refused (src/gh.sh): the tick runs as --no-gh, so no
    # refused call turns into a pull request error; the refusal is logged once
    if [ "$no_gh" -eq 0 ] && why="$(gh_refused)"; then
        gh_refuse_log "$why" "(engine.sh tick ran as --no-gh)"
        no_gh=1
    fi
    # ready and land (gh pr ready, gh pr merge) only in the loop's tick or from a command (--act)
    [ "$act" -eq 1 ] || no_gh=1
    # this copy is known to the timer, so a loop of an older copy hands over (loop_newest)
    copies_note
    loop_ensure_for_facts
    [ -n "$repos$lane" ] || TICK_ALL=1
    tick ;;
view)
    # drift.sh, after its screen reads: view.json again from the lane files, the live cache and the
    # busy verdicts, with no lane step (one tick per event pass, not three). A folder whose tick lock
    # is held gets a full request instead: its holder runs once more, and that run writes the view
    # With --wait (a start job, src/startjob.sh) it asks for nothing: it waits up to 20 s for the lock
    no_gh=1
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        [ -d "$d" ] || continue
        got=0; tick_take "$d" && got=1
        for ((i = 0; wait == 1 && got == 0 && i < 100; i++)); do
            sleep 0.2
            lock_reap "$(tick_lock_dir "$d")" || true
            ! tick_take "$d" || got=1
        done
        if [ "$got" -eq 1 ]; then
            # stopped at its time limit, the view frees the lock (tick_tmp_clean)
            TICK_HELD="${TICK_HELD:-}$d"$'\n'
            tick_trap
            gh_cache_load "$r"
            build "$r"
            write_view "$d" "$r"
            # a request made while this held the lock goes to a tick that does not wait
            ! tick_release "$d" || tick_waiter "$d" || tick_hand_left "$r" "$d"
        elif [ "$wait" -ne 1 ]; then
            tick_defer "$d" ""
        fi
    done < <(repo_list) ;;
loop) loop "$(case "$text" in (ensure) echo 1 ;; (start) echo start ;; (*) echo 0 ;; esac)" ;;
facts)
    # the GitHub facts cache (ghfacts.sh). --refresh: fetch now (at most once per 15 s per
    # repository, never during backoff: BACKOFF until T, exit 4), then tick those repositories
    rargs=()
    while IFS= read -r r; do [ -n "$r" ] && rargs+=(--repo "$r"); done < <(repo_list)
    if [ "$refresh" -eq 1 ]; then
        # the fetch in the operation time log (src/optime.sh), apart from the tick after it: facts-fetch,
        # or facts-fetch:failed (a backoff, a busy fetcher, an error)
        ot_begin
        out="$(bash "$HERE/ghfacts.sh" refresh ${rargs[@]+"${rargs[@]}"} 2>&1)"; rc=$?
        if [ "$rc" -eq 0 ]; then ot_end facts-fetch; else ot_end facts-fetch:failed; fi
        [ -z "$out" ] || printf '%s\n' "$out"
        [ "$rc" -eq 0 ] || exit "$rc"
        [ -n "$repos$lane" ] || TICK_ALL=1
        repos="$(repo_list)" act=1
        tick
    else
        bash "$HERE/ghfacts.sh" status
        while IFS= read -r r; do
            [ -n "$r" ] || continue
            jq -c --arg r "$r" '{repo: (.repo // $r), fetched_at, ok_at, stale_since, backoff_until, error, prs: ((.prs // {}) | length)}' \
                "$(lane_dir "$r")/gh-facts.json" 2>/dev/null || printf '{"repo":"%s","error":"no cache yet"}\n' "$r"
        done < <(repo_list)
    fi ;;
done)
    # the user marks a lane done: only on their word, with their reason
    [ -n "$lane" ] || usage "engine.sh done --lane L --yes --text WHY [--repo DIR] [--question ID]"
    r="$(repo_list | head -1)"
    [ -n "$r" ] || die "no repository" 2
    f="$(lane_file "$r" "$lane")"
    [ -f "$f" ] || die "NO LANE: $lane (an open lane)" 6
    st="$(yq -r '.state // ""' "$f")"
    case "$st" in done) printf 'SAME %s done\n' "$lane"; exit 0 ;; "" | closed) die "NOT DONE: lane $lane is ${st:-not migrated}" 6 ;; esac
    [ "$yes" -eq 1 ] || die "NOT DONE: lane $lane ($st) moves to done only on the user's word; ask the user, then engine.sh done --lane $lane --yes --text WHY" 6
    [ -n "$text" ] || die "NOT DONE: say why the lane is done (--text WHY), in the user's words" 2
    why="done on the user's word${qid:+ (question $qid)} while $st: $text"
    # the table reads user_done, so it is written first; a refused move puts the old value back, so no
    # partial user_done opens a later move the user never made
    was="$(yq -r '.user_done // ""' "$f")"
    # its starts stop, and none begins until the lane is done (the claims go back after the move)
    start_hold "$r" "$lane"
    lane_sh set --repo "$r" --lane "$lane" --key user_done --value "$why" >/dev/null || { start_unhold "$r" "$lane"; die "NOT DONE: the lane file could not be written" 1; }
    if ! out="$(lane_sh transition --repo "$r" --lane "$lane" --to "done" --reason "$why" 2>&1)"; then
        lane_sh set --repo "$r" --lane "$lane" --key user_done --value "$was" >/dev/null ||
            printf 'WARNING: user_done of lane %s could not be put back\n' "$lane" >&2
        start_unhold "$r" "$lane"
        die "${out:-NOT DONE: lane.sh transition refused}" 6
    fi
    start_unhold "$r" "$lane"
    repos="$r"
    tick >/dev/null
    printf 'DONE %s (%s)\n' "$lane" "$why" ;;
ticktime) ticktime_report ;;
why) [ -n "$lane" ] || usage "engine.sh why --lane L [--repo DIR]"; why_lane ;;
close) [ -n "$lane" ] || usage "engine.sh close --lane L [--repo DIR] [--yes] [--abandon [--text WHY]] [--force --yes [--text WORDS]]"; ot_begin; close_lane; ot_end close ;;
dispose-worktree) [ -n "$lane" ] || usage "engine.sh dispose-worktree --lane L --yes [--repo DIR]"; dispose_worktree ;;
start)
    [ -n "$lane" ] || usage "engine.sh start --lane L [--node N [--kind K] [--force]] [--repo DIR]"
    r="$(repo_list | head -1)"
    [ -n "$r" ] || die "no repository" 2
    [ -f "$(lane_file "$r" "$lane")" ] || die "NO LANE: $lane" 6
    # no node: the start of the lane, whatever holds it (src/lanestart.sh)
    if [ -z "$node" ]; then start_lane "$r" "$lane"; exit; fi
    # a node whose needs have not passed (done, as ready.sh counts them; a gate skipped by the gates
    # setting counts as passed, src/state.sh gates_off) never starts by hand, unless --force
    if [ "$force" -eq 0 ]; then
        open="$(read_json "$(lane_file "$r" "$lane")" | jq -r --arg n "$node" "$STATE_JQ"'. as $l | [($l.graph[$n].needs // [])[]
            | select(. as $x | ($l.nodes[$x].status // "waiting") != "done" and ($l | gates_off($x) | not)) | "\(.) (\($l.nodes[.].status // "waiting"))"] | join(", ")')" ||
            die "could not read lane $lane" 1
        [ -z "$open" ] || die "NOT STARTED: $lane $node needs $open, not passed yet; start it once they pass, or with --force" 6
    fi
    start_node "$r" "$lane" "$node" "$kindopt" ;;
start-job)
    # the job of a tick (src/startjob.sh start_launch); nobody else calls it
    [ -n "$lane" ] && [ -n "$node" ] || usage "$USAGE"
    r="$(repo_list | head -1)"
    [ -n "$r" ] || die "no repository" 2
    start_job "$r" "$lane" "$node" ;;
lane-job)
    # the job of a tick (src/lanestart.sh lane_launch); nobody else calls it
    [ -n "$lane" ] || usage "$USAGE"
    r="$(repo_list | head -1)"
    [ -n "$r" ] || die "no repository" 2
    lane_job "$r" "$lane" ;;
release)
    # every owned entry by its exact id, whatever the state (lane.sh close calls it)
    [ -n "$lane" ] || usage "engine.sh release --lane L [--repo DIR]"
    r="$(repo_list | head -1)"
    [ -n "$r" ] || die "no repository" 2
    f="$(lane_file "$r" "$lane")"
    [ -f "$f" ] || die "NO LANE: $lane" 6
    release_gone "$r" "$lane" "$f"
    why="$(unsure_entries "$(read_json "$f")")"
    [ -z "$why" ] || die "NOT RELEASED: $why; ask the user" 6
    terminals_ask "$r" "$lane" "NOT RELEASED"
    release_owned "$r" "$lane" "$f"
    if [ -n "$fails" ]; then
        lane_sh note --repo "$r" --lane "$lane" --text "release failed: $fails" >/dev/null
        die "NOT RELEASED: $fails" 6
    fi
    printf 'RELEASED %s\n' "$lane" ;;
merged)
    # merge.sh, right after its own merge: the lane moves to merged at once, without the tick lock
    # (a busy tick or one past its budget would leave it landable). The facts come from the cache
    # merge.sh just patched; the view is written; the next tick does the rest (act, close-on-merge)
    [ -n "$lane" ] || usage "engine.sh merged --lane L [--repo DIR]"
    r="$(repo_list | head -1)"
    [ -n "$r" ] || die "no repository" 2
    f="$(lane_file "$r" "$lane")"
    [ -f "$f" ] || die "NO LANE: $lane" 6
    gh_cache_load "$r"
    own_pr "$r" "$f" >/dev/null
    lj="$(read_json "$f")" || die "NOT MERGED: lane $lane cannot be read" 6
    st="$(jq -r '.state // ""' <<<"$lj")"
    case "$st" in merged | done | closed | "") printf 'SAME %s %s\n' "$lane" "${st:-not migrated}"; exit 0 ;; esac
    jq -e "$STATE_JQ$DONE_JQ"' settled and (monitor_lane | not)' >/dev/null <<<"$lj" ||
        die "NOT MERGED: lane $lane has no merged pull request in its facts; the next tick reads it" 6
    out="$(lane_sh transition --repo "$r" --lane "$lane" --to merged --reason "PR #$(jq -r '.facts.pr.number // "?"' <<<"$lj") merged" 2>&1)" ||
        die "${out:-NOT MERGED: lane.sh transition refused}" 6
    # the settle of E.2 (settle_merged without its self-update: merge.sh runs that, shown)
    lane_sh settle --repo "$r" --lane "$lane" >/dev/null || true
    build "$r"
    write_view "$(lane_dir "$r")" "$r"
    printf '%s\n' "$out" ;;
migrate)
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        [ -d "$d" ] || continue
        migrate_dir "$d" "$r"
    done < <(if [ -n "$repos" ]; then repo_list; else git rev-parse --show-toplevel 2>/dev/null; fi) ;;
pause | resume)
    [ -n "$lane" ] || usage "engine.sh $cmd --lane L [--repo DIR] [--text WHY]"
    r="$(repo_list | head -1)"
    [ -n "$r" ] || die "no repository" 2
    lane_sh pause --repo "$r" --lane "$lane" --value "$cmd" ${text:+--text "$text"} ${huntil:+--until "$huntil"} || exit $?
    repos="$r"
    tick ;;
*) usage "$USAGE" ;;
esac
