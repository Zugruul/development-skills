#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# lane.sh -- the only writer of lane state files.
#
# A lane file, <git common dir>/herdr-graph/<lane>.yaml, holds only what Herdr and git
# cannot show: the idea, the pattern and a copy of its graph, the gate command the user
# approved, each node's last result, retries, the open question, the owner and history.
# Every write takes the repository's lock, writes a temporary file and renames it.
# new and restore also add the repository to the user's registry (src/common.sh lane_repos), so
# its lanes stay visible when no Herdr workspace or pane points to it.
#
# Usage (every command takes --repo DIR, default: the current directory; --task L is --lane L):
#   lane.sh new --lane L (--pattern P | --pattern-file FILE) --idea TEXT [--input K=V]... [--gate CMD] [--gate-unchecked] [--branch B]
#               [--branch-new | --reuse-branch]   a branch B that exists (locally or as the push remote's tracking
#               ref) and is not its base (--base, else the remote's primary branch) is refused (BRANCH EXISTS, 6)
#               with the next free name (B-2, B-3, ...); --branch-new takes that name, --reuse-branch takes B.
#               B of an earlier CLOSED lane whose pull request is merged or closed, with no open lane and no open
#               pull request on it (lane files and facts cache, no gh): the next free name is taken by itself (BRANCH NEW)
#               The records of an earlier lane of the name L move to <lane dir>/earlier/L/ (earlier_aside)
#               A refused --queued lane is one event new-refused for the session of --owner (notify.sh new-refused)
#               [--why REASON] [--words WORDS]   why this lane type, and the user's words that name it (one line each,
#               kept as .type_why and .type_words). Prints a line TYPE <lane> <type>: <reason> (words: "..."). Pattern
#               hotfix without --words is refused (HOTFIX WITHOUT WORDS, 6). Warnings, never a stop: fast without
#               --words, any type without --why (NO REASON), a --gate that the pattern has no gate node for (GATE UNUSED)
#               [--gate-policy VALUE]   the lane's own gate policy (references/gate-policy.md), set before the lane exists, so
#               no tick sees the lane without it: a preset (hotfix, fast, strict, ci-browser, ci-only, none) or the user's text (words
#               with a space between them). The same as session.sh setting gate-policy ... --lane L, in the session of --owner
#               [--workspace ID] [--owner NAME] [--adopted [--baseline JSON]]   (adopted: by adopt.sh)
#               [--not-production WORDS]   with a url input: the user's words that the url is no
#               production site (refused without them, 2); a url whose host is on the repository setting
#               browser-forbid (.herdr-graph/settings.yaml, a list of globs) is refused always (6)
#               [--replaces LANE]   this lane redoes the work of LANE (open or closed, of this repository): kept as
#               .replaces; while both are open, the panel and status.sh --text say it under LANE. A missing lane, the
#               lane itself and a cycle are refused (6). Later: lane.sh set --key replaces
#               Optional inputs (the pattern's optional list) may be left out; a brief then reads "none"
#               --input epic=E: the epic of the lane, by id or name (src/epics.sh), any pattern. A closed epic
#               opens again; an unknown one is a warning, never a stop. Prints a second line EPIC <lane> <id> · <name>
#               No --input epic while open epics exist (src/epics.sh, epics_fit): the one that clearly fits the
#               idea, lane name and branch is the lane's, with a line EPIC CHOSEN <lane>: ... and why; none fits:
#               NO EPIC FIT <lane>: ... and one "epic <id> · <name>" line each. Never a stop. epic=none: no epic
#               --input model=M: the model of every agent node; --input model.<node>=M: of that node (it wins over
#               model, and model over the role's model:); one word, a node of the pattern (2 else). kind.sh --model
#               [--definition FILE|none]   the lane level of the definition of done (src/defn.sh); without it
#               the first level found (repo, team, user) or the pattern's done; a broken level refuses (6)
#               pattern hotfix: priority emergency, no review node, and the definition ends with the merge
#               (pr: merged), or at the open pull request with --input merge=off (its after_merge nodes skipped)
#               [--queued --after COND --branch B [--brief FILE] [--base REF] [--path DIR]]   a queued lane: state
#               queued, kept as .queue {after, brief, base, path}. COND: now, user, slot, merged:LANE or
#               done:LANE (src/startwhen.sh). The engine starts it when COND holds: it makes the worktree
#               (herdr worktree create on B, from REF, at DIR), moves the lane to its first state and starts
#               its first agent node with FILE as the brief. Queue a lane only after the user approved it
#               [--brief FILE] without --queued: the lane keeps a copy (<lane dir>/briefs/<lane>.md, as .brief)
#               and its first agent node gets it as its brief; a missing FILE is refused (2)
#   lane.sh show --lane L [--json]
#   lane.sh item --repo DIR --lane L [--id N | --node N --agent A [--gen G]]  read-only, no tick: OPEN or
#                                                 STALE for a NEEDS YOU item ([start]); a live ask (--node
#                                                 --agent) and a lane without a recorded reason read the
#                                                 lane folder's view.json too, as the last tick wrote it
#   lane.sh list [--all]                          open lanes (--all: closed ones too)
#   lane.sh node --lane L --node N --status waiting|running|done|failed|blocked|skipped
#               [--result pass|changes|fail|question] [--ref X] [--exit N] [--agent NAME] [--tab TAB] [--note TEXT]
#                                                 A pr node is done only with --ref <pull request URL>
#                                                 A node recorded done keeps the lane branch's head (--head SHA: the
#                                                 commit it really ran on, as gate.sh gives it)
#                                                 --tab: the Herdr tab the node runs in (a new tab clears tab_closed)
#                                                 [--output PATH] the agent's output file; PATH.result.json is its result file.
#                                                 A node that starts running (or gets another agent) gets a new run id,
#                                                 printed as RUN <id>: claims and result files of another run are ignored
#                                                 Phase goals (src/goals.sh): running opens the node's goal or keeps
#                                                 the open one; done, failed and skipped close it with this call's
#                                                 result, ref and exit; waiting closes it as stopped. With running only:
#                                                 [--goal TEXT] one line, what is true when the work ends (without it a
#                                                 default; NO GOAL warns), [--why follow-up|finding|user|rerun] (with
#                                                 --goal), [--brief PATH], [--from PATH|URL] the evidence it answers.
#                                                 A new goal text replaces the open goal. retry resets the open goals of
#                                                 the nodes it resets; close and restore close and reopen them
#                                                 A post step (src/state.sh post_of) is done with pass only after
#                                                 lane.sh posted for its current run
#   lane.sh posted --lane L --node N --review URL [--url URL]... [--head SHA] [--path SUMMARY]   a post step's
#                                                 verified post (post-check.sh calls it): .nodes[N].posted {run, review,
#                                                 urls, head, pr, summary, at}, also kept in .nodes[N].posts (the earlier rounds,
#                                                 whose threads the next round replies in). N must be a post step
#   lane.sh step --lane L --node N --name S --result pass|fail [--ref X]   a step of a node done; it stays running
#   lane.sh graph --lane L --file GRAPH.yaml        a task lane's written graph (references/steps.md): its step nodes
#                                                 go between approve and verify (verify needs the last ones, a verify fail
#                                                 retries the first); prints GRAPH <lane> <n> steps; refused (6) with its
#                                                 problems, or once a step started
#   lane.sh merge-word --lane L --base B --text WORDS [--value conflict]   only merge.sh run --words: the
#                                                 user's word to merge an open pull request, a done lane opens again
#   lane.sh checked --lane L --node N --result pass|fail [--text WHAT]   the check of a step node (references/steps.md)
#                                                 for its run: pass lets the nodes that need it start; fail fails it (its retry runs)
#   lane.sh reject --lane L --node N --ref R --text WHY      a claimed result that did not hold: never reported again
#   lane.sh tab-closed --lane L --node N          record that the node's tab was closed (by close-done.sh)
#   lane.sh retry --lane L --node N               N failed: rerun its retry target; exit 7 at the limit, or when
#                                                  the edge's on (fail or changes) is not N's result
#   lane.sh ask --lane L --text Q [--title T] [--node N] [--kind agent|human|cleanup|merged-early|failed|finding|proposal|ingest-error|lifecycle] [--source TEXT]
#                                                 --kind finding (monitor.sh finding raise) and --kind lifecycle (lifecycle.sh: the
#                                                 stage and what it asks) need --source, the finding id:
#                                                 raised once; a second ask with that id prints QUESTION <id> (already raised)
#                                                 --kind proposal and --kind ingest-error (ingest.sh) need --source, the item id or
#                                                 "fetch": one open question per source; a second ask prints QUESTION <id> (already raised)
#                                                 add an open question (a lane keeps every one); prints QUESTION <id>.
#                                                 .question holds the open texts, joined with " | "
#                                                 --title: a few words the panel shows as the title (one line);
#                                                 without it, the first words of the text
#                                                 [--ref FILE] the file the question is about (kept as an absolute path);
#                                                 [--option LABEL]... its answer options (at most 6, one line of at most 40
#                                                 characters each, no leading -): the panel offers them as buttons;
#                                                 [--file "LABEL | PATH"]... a file or folder the user must see to answer it
#                                                 (references/file-refs.md; at most 40, each one there now): the panel shows
#                                                 its open button, open-files.sh show opens it before the dialog;
#                                                 [--purpose plan-approval] (with --kind human --node N --ref PLAN.md) the plan
#                                                 approval question: N must need a plan node (state.sh plan_approval_node),
#                                                 the ref a regular .md file, and N has no other open approval question;
#                                                 [--by engine] the engine's own question on --node (engine.sh ask_user,
#                                                 fail_route): none while the node has an open one. A later ask on that node
#                                                 replaces its text in place and prints the same id; the node recorded
#                                                 done, skipped or failed withdraws it
#   lane.sh plan --lane L --ref PLAN.md|PLAN.html [--node N] [--text CHANGED]
#                                                 a plan that waits for the user's decision (the engine records a plan node's
#                                                 plan at its approval node; a lane agent records its own, a plan-only
#                                                 follow-up; plan-view.sh open records the one it opens): the plan approval
#                                                 question, options approve, decline, steer and fix, titled "Plan r<N> waits
#                                                 for you: <file>", its text with the changed-since note (--text, else the
#                                                 plan's "## Changes since revision" lines) and a file:// link to the HTML
#                                                 view (a Markdown plan is rendered, plan-view.sh render-file). It replaces
#                                                 the lane's open plan item (withdrawn: replaced by revision <N>); the same
#                                                 plan again changes nothing. Prints PLAN <lane> question <id> revision <N>.
#                                                 Refused (6) on a merged or done lane. An ask-plan event wakes the orchestrator.
#   lane.sh plan --lane L --withdraw              withdraw the open plan item: PLAN <lane> withdrawn <count>
#   lane.sh asked --lane L --id N                 record that the question was put to the user
#   lane.sh answer --lane L [--id N] [--by user|orchestrator] --text A
#                                                 record the user's answer to one question (--id may be left out
#                                                 while only one is open). It acknowledges the node's question event
#                                                 (notify.sh ack). A node blocked by it returns to running
#                                                 while its agent is live (or liveness is unknown), else to waiting.
#                                                 --by: who answered, user (default) or orchestrator (it decided), as answered_by
#   lane.sh tab-answer --lane L --node N [--until TIME] [--text A] [--live]
#                                                 the user answered the agent of N in its own tab (hook.sh; the engine for a
#                                                 client with no hooks): each open question of that agent asked until TIME
#                                                 (default now) gets the answer "answered in the agent's tab: A" (one line, 200
#                                                 characters; never a secret, nor any text on a marked lane). Not a plan
#                                                 approval, a data request, a failure or a question of the engine. --live: it
#                                                 asked live; with no recorded question the answer is a note. The question in
#                                                 its result file is over too (the file becomes <file>.answered)
#   lane.sh withdraw --lane L --kind cleanup|merged-early|advice    close that kind's open questions without an answer of
#                                                 the user's (they no longer hold); node states are never changed
#   lane.sh withdraw --lane L --id N --reason WHY   close one open question of any kind without an answer of the
#                                                 user's (the panel's [x]: "dismissed by the user in the panel"); its
#                                                 nodes go on as after an answer, never as after a yes
#   lane.sh offer --lane L --ref PR-URL --head SHA --path DIR   what a cleanup question showed: a yes covers only it
#   lane.sh dismiss --lane L --reason pr-merged --ref PR-URL (--text WHY | --undo)   hide one wrong merge entry:
#                                                 that pull request for that lane only; a later merge still reports
#   lane.sh note --lane L --text T [--node N] [--ref X] [--goal G]   a lane fact the chat would lose: a follow-up sent to
#                                                 a node, scope the user added, the brief or a file path. --goal G
#                                                 (with --node, running or blocked): the follow-up replaces the node's
#                                                 open goal (why follow-up, --ref as its brief); with the same goal
#                                                 text the goal stays and a new --ref becomes its brief
#   lane.sh done-extra --lane L (--text T [--after-merge] | --met N)   a done criterion the user added beyond the pattern's
#                                                 (for example "merged and the new plugin version runs");
#                                                 --met N marks the Nth one met; on a done lane a new one
#                                                 opens the lane again, working until it is met
#                                                 (not one with --after-merge).
#                                                 --after-merge: work planned after the merge: until it is met,
#                                                 the merged lane stays MERGED with its agents (src/done.sh
#                                                 finish_hold); only the user's word ends it before
#   lane.sh supersede --lane L --text BY          engine.sh close-on-merge, on a verified merge with nothing
#                                                 planned after it: every unmet criterion (not after-merge)
#                                                 gets .superseded {by, at}; its text stays, it is never met
#   lane.sh set --lane L --key owner|workspace|branch|gate|gate_pane|pr|priority|cleanup|forwarded|quick|follow_up|after|targets|until|ticket|epic|replaces|model[.<node>]|stop --value V [--gate-unchecked]
#                                                 model, model.<node>: the model override (as --input model[.<node>]=M),
#                                                 also on a queued lane; --value "" clears it. The next start of the
#                                                 node uses it. Prints MODEL <lane> <key> <M>. A running agent the
#                                                 lane owns gets it now (model-switch.sh), one MODEL <lane> <node> <M>
#                                                 (running agent switched | not switched: why | not confirmed: why)
#                                                 ticket: the lane's ticket (.inputs.ticket, as --input ticket=ID; the
#                                                 standup reads it first), attached after the lane started, changed, or
#                                                 cleared with --value ""; one line, at most 200 characters (2 else)
#                                                 (what a ticket is: README.md, "Tickets" #tickets)
#                                                 epic: the epic of the lane (.inputs.epic, as --input epic=E), by its
#                                                 id or name; --value "" takes it out; a closed lane: with --closed.
#                                                 An unknown epic is refused (6). Prints EPIC <lane> <id> · <name>
#                                                 (README.md, "Epics"; epic.sh undo takes it back)
#                                                 targets (a monitor lane): its watched set, .inputs.targets; each
#                                                 node brief that holds the old set changes with it
#                                                 until (a monitor lane): its end condition, .inputs.until, the same way
#                                                 stop (a monitor lane, monitor.sh stop inside a tick): the user's STOP,
#                                                 .stop; only while it is monitoring, checked under the lock (NOT
#                                                 WATCHING, 6, else)
#                                                 after: a queued lane's start condition (as --after); it
#                                                 clears a failed start (.queue.error). The user's "start it
#                                                 now": --key after --value now
#                                                 replaces: the lane whose work this lane redoes, checked
#                                                 as lane.sh new --replaces; "" clears it
#                                                 follow_up: a follow-up lane queued after the merge (work
#                                                 planned after it; "" clears it)
#                                                 gate: checked like lane.sh new --gate; every gate node that holds the
#                                                 old gate changes with it; refused (6) when gate nodes run their own command
#                                                 priority: emergency, high, normal (default) or low, the
#                                                 lane's place in the merge queue (src/queue.sh). .queued_at is
#                                                 recorded once, at the first of: its implementer passed, its
#                                                 pull request was recorded
#                                                 quick (atomic lanes): the input .inputs.quick, the
#                                                 per-commit command, only after the user approved it
#                                                 pr: the lane's pull request; cleanup: ready or blocked: REASON
#                                                 (written by cleanup.sh), confirmed or declined (the user's
#                                                 answer; confirmed only after ready); forwarded (a review
#                                                 lane): OWNER-LANE/AGENT its findings were sent to, or declined.
#                                                 status is no key: only the engine moves a lane to done, from
#                                                 the definition of done (engine.sh why --lane L says what holds it)
#   lane.sh agents --lane L                       record each live agent of the lane: its kind and session id
#                                                 (also done whenever a node with an agent is recorded)
#   lane.sh disposed --lane L --value user|auto    record the agents as disposed of (by dispose.sh; a node
#                                                 that starts running again takes it back)
#   lane.sh claim --lane L --node N [--pid P] [--take-from PID]     a waiting node becomes starting (engine.sh start), else
#                                                 STARTED (6); a starting node whose claim pid is gone (or
#                                                 0) is taken over ("claim of gone process P taken over");
#                                                 --take-from PID: the lane ends, so the live start PID loses its
#                                                 claim to --pid; while that process lives, NOT STARTED (6)
#                                                 for every other claim of the lane;
#                                                 --wait-reason T alone: a waiting node keeps T as its .wait;
#                                                 --release [--error T]: back to waiting;
#                                                 --release --wait-reason T: back to waiting, T kept as the
#                                                 node's .wait (one history line per new reason)
#                                                 [--trust AGENT --pane P [--need ID]]: its new agent waits on the folder
#                                                 trust dialog; kept as .trust (with the id of its NEEDS YOU
#                                                 item), reused by the next start, which removes that item
#                                                 --release --pid P: only while P holds the claim
#   lane.sh start-step --lane L --node N --step agent|brief|sending|sent|unsure [--pid P] [--request OBJ] [--text T]
#                                                 engine.sh start: the last finished step of a start that is not
#                                                 over, as .nodes[N].start (agent, pane, tab, kind, run, output, head,
#                                                 sum, seq, round, since, tries), so that a stopped start goes on
#                                                 from it. --pid P: refused (6) unless P holds the claim. Gone once
#                                                 the node runs (lane.sh node --status running --run-id ID)
#   lane.sh close --lane L [--permission TEXT]    move the file to closed/. Only inside engine.sh close (its mark
#                                                 HERDR_GRAPH_ENGINE_CLOSE=1), which checks the permission and reads
#                                                 the PR again; refused (exit 6) otherwise. Only a
#                                                 DONE lane, not paused, with the close permission (TEXT: the
#                                                 user's yes, recorded; or a recorded one; or auto-close on), its
#                                                 own PR merged or closed; after engine.sh release of every owned
#                                                 entry (refused when one fails or is not confirmed)
#   lane.sh clear --lane L                        a closed lane: move its file to closed/cleared/ (kept, off the panel)
#   lane.sh clear-closed (--repo R | --every-repo) (--all | --oldest N | --keep N | --lanes a,b | --older-than DAYS)
#               [--expect-snapshot HASH] [--dry-run] [--reason TEXT]   clear many closed lanes as clear does.
#                                                 --every-repo: every repository of lane_repos. --oldest N: the N
#                                                 oldest of one list over all of them (closed_at, "" first, then root,
#                                                 lane); --keep N: per repository, all but its N newest (closed-keep);
#                                                 --older-than DAYS: closed before then ("" counts as older); --lanes
#                                                 (with --repo): those names, SKIP L not closed for another. Prints
#                                                 WOULD CLEAR (--dry-run) or CLEARED <repo> <lane> [<dest>], REPO <repo>
#                                                 <count> per repository, TOTAL <count> SNAPSHOT <hash> (src/common.sh
#                                                 snapshot_hash of root, lane, close_id; "none (N lanes have no close
#                                                 id)" when one has none). A change takes every repository lock in one
#                                                 order (src/common.sh lock_all; LOCK BUSY <repo>, 6, nothing cleared)
#                                                 and holds them from the hash to the last move. --expect-snapshot:
#                                                 another hash prints SNAPSHOT DIFFERS and the counts now (6), a
#                                                 selected lane with no close id NO CLOSE ID <repo> <lane> (6); nothing
#                                                 is cleared. --reason: the history line of each cleared file. A lane
#                                                 whose history line or move fails stays: NOT CLEARED <repo> <lane>:
#                                                 <reason>, and exit 1 after the others
#   lane.sh clear-closed (--repo R | --every-repo) --list   read only: <closed_at or -> <repo> <lane> <close_id or ->
#                                                 <pattern> <branch>, tab-separated, oldest first
#   lane.sh restore --lane L                      a closed lane: move its file back to the open lanes with its last
#                                                 status (open or done); the record only, never a worktree or branch.
#                                                 A monitor lane comes back open (MONITORING), not paused, its monitor
#                                                 node waiting with its old run closed, in the same update
#   lane.sh restart --lane L --reason WHY [--targets LIST] [--until COND]   a DONE monitor (or ingest) lane back to
#                                                 MONITORING in one locked update (monitor.sh, inside a tick): new
#                                                 targets or until, .stop cleared, the monitor node waiting, its old
#                                                 run in .closed_runs (report.sh refuses it), the close question
#                                                 withdrawn. NOT DONE (6) for any other state
#   lane.sh stop-close --lane L --ref REPORT      a MONITORING monitor lane (monitor.sh close, inside a tick): in
#                                                 one locked update, the monitor node passed with REPORT, .stop set,
#                                                 state done; engine.sh close then closes it. NOT WATCHING (6) else
#   lane.sh rename --lane L --to NEW [--closed]    give a lane a new name (a lowercase slug no other lane, open
#                                                 or closed, has): its file, .lane, its merge verdict, claims and
#                                                 gate folders, its session settings, a monitor lane's status,
#                                                 findings and probes files, and the other lanes' paused --until
#                                                 and queued --after that name it. Refused while a node is starting.
#                                                 Agents, tabs, worktree and branch keep their exact names (the lane
#                                                 owns them by id).
#   lane.sh transition --lane L --to STATE --reason TEXT [--closed] [--if-after COND [--pid P]]   (the same STATE: only its reason, from the engine)
#                                                 move the lane's state (src/state.sh, plan table D). Refused (BAD
#                                                 MOVE, exit 6) outside the engine (no HERDR_GRAPH_IN_TICK), when the
#                                                 table has no such move, for closed without --closed (a file in
#                                                 closed/: engine.sh close), and from closed without a restore. Sets
#                                                 state_since and appends "state A -> B: reason".
#                                                 --if-after COND (a queued lane's start, engine.sh): under the lane
#                                                 lock, refused (CHANGED, exit 6) when the lane's start condition is no
#                                                 longer COND or its state moved, so a start never follows an old read
#                                                 --pid P: the start is claimed for process P (.queue.claim) in the
#                                                 same write. Until set --key workspace ends it, own, set --key
#                                                 workspace and claim of any other caller are refused (STARTS
#                                                 ALREADY, 6) and record nothing
#   lane.sh node ... --status skipped [--by user|merge|when|agent|blocked|setting] [--text WORDS]   who skipped it: a skip by the
#                                                 user (with the user's words) counts as passed for every move and
#                                                 for merge.sh, also on a waiting node the engine has not started (it
#                                                 never starts it; a review's post step is then skipped by when);
#                                                 by merge: the lane's pull request merged first; by setting:
#                                                 a gate the engine skipped while the gates setting is off ("gates
#                                                 off"), passed for a gate node only
#   lane.sh own --lane L --kind agent|tab|workspace|worktree (--intent [--id ...] | --id ID [--pane P]
#               [--workspace W] [--path DIR] | --entry N --failed TEXT | --entry N --released TEXT
#               | --entry N --transferred QID | --entry N --owned-by TEXT [--id ...] | --entry N --not-ours)
#               --kind worktree --extra (--intent) --path DIR: a lane's extra pure Git worktree, no workspace
#               (references/worktree-options.md); released at close with git worktree remove
#                                                 the resources the lane created, by exact id (engine.sh close
#                                                 releases only these). --intent before a create (status creating),
#                                                 --id after it (owned), --failed when it failed. Prints ENTRY <n>.
#                                                 --unconfirmed: an id from an old lane file (migrate), owned only
#                                                 by the user's answer
#               [--profile P] (with --id: the data rules profile the agent started with, data-rules.sh
#               pick) | --entry N --verified (its own verify check said VERIFIED: verified_at)
#               [--agent-command NAME] (with --id: the registered command the agent runs, src/agentcmd.sh)
#   lane.sh mark --lane L --tags T [--from TEXT]  the lane's data mark (.data: {tags, from}): T is a list of
#                                                 phi, pii and baa, added to the tags it has (a mark is never
#                                                 removed while the lane is open). Prints MARKED <lane> <tags>.
#                                                 engine.sh then stops each agent of the lane whose profile does
#                                                 not cover the tags, and a node starts only on an allowed profile
#   lane.sh data-request --lane L --request OBJ --text T [--from-state S]   one data request of the lane (data-rules.sh request,
#                                                 allow, deny, fetch-write; fetch.sh): OBJ's fields merged into
#                                                 .data_requests by its id (<lane>-dr<n>), with history line T.
#                                                 Ids, names, states and checked request text only, never fetched data.
#                                                 A question of kind data-request is answered only through
#                                                 data-rules.sh allow|deny (never --by orchestrator); its withdraw closes the request
#   lane.sh settle --lane L                      engine.sh, on a verified merge: nodes not done (but those marked
#                                                 after_merge, planned after it) become skipped by merge, open questions are withdrawn (the close question
#                                                 stays), unmet extras are follow-ups; records .settled
#                                                 (the close question stays); records .settled, once per lane
#   lane.sh facts --lane L --key pr|own_prs|mentioned|follow-up|rework --value JSON   facts the engine read (its own pull
#                                                 request, the pull requests the lane mentions); never a state
#   lane.sh pr --lane L --add|--remove PR-URL      a pull request of the lane in any repository, kept in
#                                                 .attached_prs (a follow-up PR in another repository, a PR
#                                                 the lane works on): listed under the lane with its facts
#                                                 (engine.sh mentioned), never its own PR, so it never makes the
#                                                 lane merged or done. lane.sh node --ref and report.sh attach
#                                                 each PR URL of a result the same way. Leaves a facts refresh
#                                                 request (ghfacts.sh request). Prints PR ADDED|REMOVED|SAME L URL
#   lane.sh pause --lane L --value pause|resume [--text WHY] [--until LANE|PR-URL]   pause a lane (engine.sh pause|resume):
#                                                 a paused lane is shown, never advanced, never closed. It keeps
#                                                 who paused it when that is known: an orchestrator (its pane) or
#                                                 --by epic (the park of an epic)
#   lane.sh migrate --lane L [--closed]           an old lane file without .state: map its fields once (status,
#                                                 cleanup, node states) to state, paused and close permission. No gh,
#                                                 no herdr. A second run changes nothing (MIGRATED NOTHING)
#   lane.sh standup add --lane L --type T --text WORDS [--reviewer R] [--node N] [--ref X] [--by agent|orchestrator|engine]
#                                                 one entry of the lane's standup timeline (src/standup.sh): T is
#                                                 started, main, scope, review, blocker, in_review or done; one line
#                                                 of words, never a secret; review names the human reviewer (--reviewer).
#                                                 Kept in .standup.entries, apart from history and notes (one history
#                                                 line per write; no entry is ever made from history). Prints STANDUP L ID T
#   lane.sh standup progress --lane L --text WORDS  the pinned In progress line (.standup.in_progress), replaced in place
#   lane.sh standup mark --lane L --id E          shared up to entry E (.standup.shared): the panel's [x] only
#   lane.sh standup unmark --lane L               no entry shared: the panel's [x] on the first entry only
#   lane.sh standup share --lane L --all [--closed]   every entry shared: the marker at the newest entry, as
#                                                 the [ ] click on it (the panel's [share all] and [share]);
#                                                 excluded entries stay as they are; nothing new: says so
#   lane.sh standup auto --lane L [--text HOLD]   the engine's entries (engine.sh reconcile, inside a tick): started,
#                                                 in_review, done and the blocker trigger, each once per event
#   lane.sh standup backfill --lane L | --all     the automatic entries (started, in_review, done, the blocker
#                                                 trigger) of a lane made before the timeline, from what its file
#                                                 records (history, questions, PR facts) and the facts cache: each at
#                                                 its event time, by engine, backfilled: true, once per source event.
#                                                 No started for a lane still queued; each text one short line,
#                                                 no local path (src/standup.sh su_short).
#                                                 Never main, review, scope or In progress; a lane with a shared marker
#                                                 is SKIPPED (its ids never move). Prints BACKFILLED L N TYPES or
#                                                 BACKFILL NOTHING L
#   lane.sh standup exclude|include --lane L --id E   the user's toggle (the panel only): entry E left out of
#                                                 the standup (A, B, show, the skill, the badge) or back in; it
#                                                 stays in the lane file. The marker keeps its meaning
#   lane.sh standup copy [--lane L] [--day DAY]   read-only: the standup as a note to paste into Slack, grouped by
#                                                 ticket, day first: Still going (one bold status line: In progress,
#                                                 In review or Blocked, then Fixed, Scope change, Review changes,
#                                                 Approach), the done tickets day by day, Next (no ticket, no PR),
#                                                 each by repository and project; --day: that day only; PR links as [#N](url); what
#                                                 the standup skill prints
#   lane.sh standup show [--lane L] [--unshared] [--all]  read-only (--all: the excluded entries too, marked): per lane its PR or ticket, A (every entry, never
#                                                 shared) or B (the entries after the marker), the In progress line;
#                                                 without --lane every open lane; --unshared leaves out a lane with
#                                                 nothing new. The full timeline the standup skill prints on request
#   lane.sh standup title --lane L --text WORDS   the orchestrator only: the name of the item in the standup
#                                                 summary, a few plain words (a title entry, the newest wins;
#                                                 never shown or counted as an entry)
#   lane.sh standup summary [--json | --note] [--now TIME]  read-only: every lane (open, CLOSED, cleared)
#                                                 since the oldest started change, at most 14 days back:
#                                                 Still going, then one block per day of finished changes
#                                                 (day first: each block by repository and project; --day DAY: that
#                                                 day only, its summary line, then its block)
#                                                 (src/standup.sh su_summary, the panel's standup tab;
#                                                 the engine writes the same object to view-standup.json);
#                                                 --json the object, --note the note to paste into Slack
#   lane.sh standup summary --since start|window|DAY   the whole history (from the day the oldest CLOSED lane,
#                                                 else the oldest lane, was made; every lane file and the
#                                                 archived days) or the window, or from DAY on; without --since what
#                                                 standup-settings.json asks for. Always without the
#                                                 projects it excludes, and without bookkeeping lanes (no
#                                                 PR: action items, a finished investigate or plan lane)
#   lane.sh standup settings [--since start|window] [--drop-project P] [--keep-project P]
#                                                 standup-settings.json beside the lane files: since start
#                                                 shows the whole history in the panel's standup screen too
#                                                 (the engine writes view-standup.json so); a dropped project
#                                                 (a removed plugin) is left out of every summary. Prints
#                                                 STANDUP SETTINGS JSON
#   lane.sh standup archive [--since DAY] [--json]   read-only: the standup archive (standup-archive.jsonl),
#                                                 newest day first: the archived summary days (their done
#                                                 lines) and the archived entries with their change's name;
#                                                 --since DAY only that day and later, --json the object
#   lane.sh standup archive --run [--now TIME]    archive now (the engine runs it at the first tick of each
#                                                 local day): entries older than the summary window (14 days)
#                                                 or already shared, and the summary days before the window,
#                                                 move out of the lane files into standup-archive.jsonl; never
#                                                 deleted. A lane keeps the newest entry of each type while it
#                                                 runs or while that entry is in the window, and its newest
#                                                 title. Prints ARCHIVED N entries, M days or ARCHIVE NOTHING;
#                                                 a second run changes nothing
# After every write, lane.sh runs `engine.sh tick --lane L --no-gh` (not while HERDR_GRAPH_IN_TICK=1:
# the engine's own writes, which its running tick already reads). While the engine's loop lives, that tick
# runs detached: the command ends after its write, and the view follows.
# Exit codes: 0 ok, 1 error, 2 usage, 6 invalid pattern or lane, 7 retry limit reached.
# jq programs are single-quoted on purpose: $names in them are jq variables.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
ot_begin
# shellcheck source=src/panes.sh
. "$HERE/src/panes.sh"
# shellcheck source=src/pattern.sh
. "$HERE/src/pattern.sh"
# shellcheck source=src/goals.sh
. "$HERE/src/goals.sh"
# shellcheck source=src/state.sh
. "$HERE/src/state.sh"
# shellcheck source=src/defn.sh
. "$HERE/src/defn.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/person.sh
. "$HERE/src/person.sh"
# shellcheck source=src/startwhen.sh
. "$HERE/src/startwhen.sh"
# shellcheck source=src/epics.sh
. "$HERE/src/epics.sh"
# shellcheck source=src/stream.sh
. "$HERE/src/stream.sh"
# shellcheck source=src/standup.sh
. "$HERE/src/standup.sh"
# shellcheck source=src/agy.sh
. "$HERE/src/agy.sh"
# shellcheck source=src/files.sh
. "$HERE/src/files.sh"
# shellcheck source=src/owndiff.sh
. "$HERE/src/owndiff.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="lane.sh new|show|list|rename|node|pr|posted|step|reject|tab-closed|retry|ask|plan|asked|answer|tab-answer|withdraw|offer|dismiss|note|done-extra|set|agents|disposed|close|clear|clear-closed|restore|restart|stop-close|own|mark|data-request|facts|settle|supersede|pause|transition|migrate|standup [options] (see the header of lane.sh)"
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
# standup takes a sub-command first: add, progress, mark, unmark, show (and auto, the engine's)
sub=""
if [ "$cmd" = standup ]; then sub="${1:-}"; [ $# -eq 0 ] || shift; fi
sutype="" reviewer="" unshared=0 su_note=0 su_now="" su_since="" su_day="" su_run=0 su_drop="" su_keep=""
# standup summary --note is a flag (elsewhere --note takes a value)
if [ "$cmd" = standup ] && [ "$sub" = summary ]; then
    su_args=()
    for a in "$@"; do if [ "$a" = --note ]; then su_note=1; else su_args+=("$a"); fi; done
    set -- ${su_args[@]+"${su_args[@]}"}
fi
pr_add="" pr_remove=""
# branch_check REPO BRANCH BASE: a lane branch that exists already (locally, or as the push remote's
# tracking ref) and does not equal its base would start the lane on an old tree. Prints nothing when
# BRANCH is new or equals the base; else "<where>\t<n behind>\t<base>\t<next free name>". BASE empty:
# the remote's copy of the primary checkout's branch. Local refs only: no network call. TAKEN: branch
# names (one a line) that are not free either.
branch_check() { # repo, branch, base, [taken]
    local r="$1" b="$2" bref="$3" rm where="" c bc tip="" ok=1 n free i=2 ref
    rm="$(git -C "$r" config --get remote.pushDefault 2>/dev/null)"
    [ -n "$rm" ] || rm=origin
    git -C "$r" remote get-url "$rm" >/dev/null 2>&1 || rm=""
    if [ -z "$bref" ]; then
        bref="$(git -C "$r" symbolic-ref -q --short HEAD 2>/dev/null)"
        [ -z "$rm" ] || ! git -C "$r" rev-parse -q --verify "refs/remotes/$rm/$bref^{commit}" >/dev/null || bref="$rm/$bref"
    fi
    bc="$(git -C "$r" rev-parse -q --verify "$bref^{commit}" 2>/dev/null)" || bc=""
    for ref in "refs/heads/$b" ${rm:+"refs/remotes/$rm/$b"}; do
        c="$(git -C "$r" rev-parse -q --verify "$ref^{commit}" 2>/dev/null)" || continue
        case "$ref" in refs/heads/*) where="local" ;; *) where="${where:+$where and }on $rm" ;; esac
        [ -n "$tip" ] || tip="$c"
        [ "$c" = "$bc" ] || ok=0
    done
    [ -n "$tip" ] && [ "$ok" -eq 0 ] || return 0
    n="?"
    [ -z "$bc" ] || n="$(git -C "$r" rev-list --count "$tip..$bc" 2>/dev/null)" || n="?"
    while git -C "$r" rev-parse -q --verify "refs/heads/$b-$i" >/dev/null ||
        { [ -n "$rm" ] && git -C "$r" rev-parse -q --verify "refs/remotes/$rm/$b-$i" >/dev/null; } ||
        grep -qxF -- "$b-$i" <<<"${4:-}"; do i=$((i + 1)); done
    free="$b-$i"
    printf '%s\t%s\t%s\t%s\n' "$where" "$n" "${bref:-HEAD}" "$free"
}
# open_branches: the branch of every open lane of $dir, one a line; 1 when a lane file cannot be read
open_branches() {
    local f j
    for f in "$dir"/*.yaml; do
        [ -f "$f" ] || continue
        j="$(read_json "$f" 2>/dev/null)" && jq -r '.branch // ""' <<<"$j" || return 1
    done
}
# branch_ended BRANCH OPEN-BRANCHES: 0 when BRANCH is the one of an earlier CLOSED lane and its work ended: the
# pull request of each closed lane on it is merged or closed, and no open lane (OPEN-BRANCHES) and no open pull
# request uses it. Only what the lane files and the facts cache hold: a fact that is not known is a no
branch_ended() {
    local b="$1" f j hit=0 gf="$dir/gh-facts.json"
    ! grep -qxF -- "$b" <<<"$2" || return 1
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        j="$(read_json "$f" 2>/dev/null)" && [ -n "$j" ] || return 1
        [ "$(jq -r '.branch // ""' <<<"$j")" = "$b" ] || continue
        jq -e '(.facts.pr // {}) as $p | ($p.error // "") == "" and (($p.state // "") | IN("MERGED", "CLOSED"))
            and all((.facts.own_prs // [])[]; .state != "OPEN")' >/dev/null 2>&1 <<<"$j" || return 1
        hit=1
    done < <(find "$dir/closed" -maxdepth 2 -name '*.yaml' -type f -exec grep -lF -- "$b" {} + 2>/dev/null)
    [ "$hit" -eq 1 ] || return 1
    [ ! -e "$gf" ] || jq -e --arg b "$b" 'all((.prs // {})[]; .headRefName != $b or .state != "OPEN" or .isCrossRepository == true)' "$gf" >/dev/null 2>&1
}
# earlier_aside: under the lane lock, before a new lane is written: what an earlier lane of its name left under
# that name goes to <lane dir>/earlier/<lane>/ (the same path below it; .N when it is there), so the new lane reads
# none of it. The files that the old lane names by path stay (reports, gate logs): their readers take only
# those of the lane's own time (newest_since, src/gatefile.sh). A monitor's default probes file stays: it is input
earlier_aside() {
    local p t n uf
    for p in "merge/$lane.json" "costs/$lane.json" "autoresolve/$lane.json" "lifecycle/$lane.json" "snapshots/$lane.tsv" \
        "$lane-status.json" "reports/$lane-snapshot.md" "reports/$lane-findings.md" \
        "$dir/claims/$lane"/*.json "$dir/late/$lane"/*.json "$dir/gates/$lane"/*.json; do
        p="${p#"$dir/"}"
        [ -f "$dir/$p" ] || continue
        t="$dir/earlier/$lane/$p" n=2
        while [ -e "$t" ]; do t="$dir/earlier/$lane/$p.$n" n=$((n + 1)); done
        { mkdir -p "${t%/*}" && mv "$dir/$p" "$t"; } || return 1
    done
    # the cards of the old lane that the user dismissed (src/uiasks.sh)
    uf="$(state_root)/ui-dismissed.tsv" t="$(repo_entry "$repo")"
    t="${t#*$'\t'}"$'\t'"$lane"$'\tcard\t'
    if grep -qF -- "$t" "$uf" 2>/dev/null; then
        T="$t" awk 'index($0, ENVIRON["T"]) != 1' "$uf" >"$uf.$$" && mv "$uf.$$" "$uf"
    fi
    return 0
}
# new_refused: at the exit of a lane.sh new --queued that made no lane, one event for the owner's session: the
# call often runs in the background, where nobody reads its output. die and usage keep what they said
REFUSED="" WHY_REFUSED=""
die() { WHY_REFUSED="$1"; printf '%s\n' "$1" >&2; exit "${2:-1}"; }
usage() { WHY_REFUSED="usage: $1"; printf 'usage: %s\n' "$1" >&2; exit 2; }
new_refused() {
    [ -n "$REFUSED" ] || return 0
    REFUSED=""
    local why="${WHY_REFUSED%%$'\n'*}"
    ! looks_secret "$why" || why="${why%%:*}"
    bash "$HERE/notify.sh" new-refused --repo "$repo" --lane "${lane:-unnamed}" --owner "$owner" --note "${why:-lane.sh new ended with no lane}" >/dev/null 2>&1 || true
}
# switch_running ".NODE" or "" (the lane's model), MODEL: the live agents of those nodes get the model now
# (model-switch.sh), only agents the lane owns. A node with its own model.<node> keeps it over the lane's
switch_running() {
    local node agent pane owned out
    while IFS=$'\037' read -r node agent owned pane; do
        if [ "$owned" = 1 ]; then out="$(bash "$HERE/model-switch.sh" --agent "$agent" --pane "$pane" --model "$2" 2>&1)"
        elif bash "$HERE/model-switch.sh" --agent "$agent" --pane - --model "$2" 2>/dev/null | grep -q .; then
            out="running agent not switched: the lane does not own agent $agent"
        else out=""; fi
        [ -z "$out" ] || { printf 'MODEL %s %s %s (%s)\n' "$lane" "$node" "$2" "${out%%$'\n'*}"
            case "$out" in *$'\n'*) printf '%s\n' "${out#*$'\n'}" ;; esac; }
    done < <(read_json "$file" | jq -r --arg only "${1#.}" '. as $l | [(.nodes // {}) | to_entries[]
        | select((.value.agent // "") != "" and (if $only != "" then .key == $only else ($l.inputs["model.\(.key)"] // "") == "" end))
        | . as $n | ([($l.owned // [])[] | select(.kind == "agent" and .status == "owned" and .name == $n.value.agent)] | last) as $o
        | {node: .key, agent: .value.agent, owned: (if $o then "1" else "0" end), pane: ($o.pane // "")}]
        | unique_by(.agent)[] | [.node, .agent, .owned, .pane] | join("\u001f")')
}
# a model override (--input model[.<node>]=M, set --key model[.<node>]): one word, as kind.sh --model takes it
model_valid() { [ -n "$1" ] && case "$1" in *[!]A-Za-z0-9._:/@+[-]*) false ;; *) true ;; esac; }
repo="$(pwd)" huntil="" gate_unchecked=0 definition="" cpid="" cfrom="" cident="" old_id="" crelease=0 creason="" cerror="" ctrust="" cneed="" lane="" pattern="" pattern_file="" idea="" gate="" branch="" workspace="" owner="" node="" status=""
typewords="" person="" goal="" why="" brief="" from="" title="" gen="" purpose="" options="[]" noptions=0 gfile="" qfiles=()
pwithdraw=0 qheld=false qopened=false planwait=0 live_ask=0
branch_new=0 reuse_branch=0
review="" urls="[]" djson="" dfrom="" nrun="" sstep=""
tags="" profile="" agentcmd="" verified=0
repo_given=0 every=0 oldest="" keep="" lanes_sel="" older="" expect="" ccl=0 dry=0
to="" replaces="" permission="" closed=0 by="" pane="" entry="" failed="" released="" transferred="" ownedby="" notours=0 intent=0 extra=0 unconfirmed=0 result="" ref="" exitc="" agent="" tab="" note="" text="" key="" value="" value_set=0 as_json=0 all=0 inputs="{}" met="" id="" kind="" source="" output="" name="" reason="" head="" path="" undo=0 adopted=false baseline=null after_merge=false queued=0 after="" ifafter="" targets="" base="" notprod="" gpol=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; repo_given=1; shift 2 ;;
        --every-repo) every=1; shift ;;
        --oldest) need_value "$1" $#; oldest="$2"; shift 2 ;;
        --keep) need_value "$1" $#; keep="$2"; shift 2 ;;
        --lanes) need_value "$1" $#; lanes_sel="$2"; shift 2 ;;
        --older-than) need_value "$1" $#; older="$2"; shift 2 ;;
        --expect-snapshot) need_value "$1" $#; expect="$2"; shift 2 ;;
        --list) ccl=1; shift ;;
        --dry-run) dry=1; shift ;;
        # task is the word of the user for a lane
        --lane | --task) need_value "$1" $#; lane="$2"; shift 2 ;;
        --pattern) need_value "$1" $#; pattern="$2"; shift 2 ;;
        --pattern-file) need_value "$1" $#; pattern_file="$2"; shift 2 ;;
        --idea) need_value "$1" $#; idea="$2"; shift 2 ;;
        --input) need_value "$1" $#
            case "$2" in *=*) ;; *) die "--input needs KEY=VALUE" 2 ;; esac
            inputs="$(jq -cn --argjson i "$inputs" --arg k "${2%%=*}" --arg v "${2#*=}" '$i + {($k): $v}')"; shift 2 ;;
        --gate) need_value "$1" $#; gate="$2"; shift 2 ;;
        --gate-unchecked) gate_unchecked=1; shift ;;
        --gate-policy) need_value "$1" $#; gpol="$2"; shift 2 ;;
        --definition) need_value "$1" $#; definition="$2"; shift 2 ;;
        --not-production) need_value "$1" $#; notprod="$2"; shift 2 ;;
        --pid) need_value "$1" $#; cpid="$2"; shift 2 ;;
        --take-from) need_value "$1" $#; cfrom="$2"; shift 2 ;;
        --release) crelease=1; shift ;;
        --run-id) need_value "$1" $#; nrun="$2"; shift 2 ;;
        --step) need_value "$1" $#; sstep="$2"; shift 2 ;;
        --wait-reason) need_value "$1" $#; creason="$2"; shift 2 ;;
        --trust) need_value "$1" $#; ctrust="$2"; shift 2 ;;
        --need) need_value "$1" $#; cneed="$2"; shift 2 ;;
        --error) need_value "$1" $#; cerror="$2"; shift 2 ;;
        --branch) need_value "$1" $#; branch="$2"; shift 2 ;;
        --workspace) need_value "$1" $#; workspace="$2"; shift 2 ;;
        --owner) need_value "$1" $#; owner="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --status) need_value "$1" $#; status="$2"; shift 2 ;;
        --result) need_value "$1" $#; result="$2"; shift 2 ;;
        --ref) need_value "$1" $#; ref="$2"; shift 2 ;;
        --add) need_value "$1" $#; pr_add="$2"; shift 2 ;;
        --remove) need_value "$1" $#; pr_remove="$2"; shift 2 ;;
        --exit) need_value "$1" $#; exitc="$2"; shift 2 ;;
        --agent) need_value "$1" $#; agent="$2"; shift 2 ;;
        --tab) need_value "$1" $#; tab="$2"; shift 2 ;;
        --note) need_value "$1" $#; note="$2"; shift 2 ;;
        --text) need_value "$1" $#; text="$2"; shift 2 ;;
        --type) need_value "$1" $#; sutype="$2"; shift 2 ;;
        --reviewer) need_value "$1" $#; reviewer="$2"; shift 2 ;;
        --unshared) unshared=1; shift ;;
        --now) need_value "$1" $#; su_now="$2"; shift 2 ;;
        --since) need_value "$1" $#; su_since="$2"; shift 2 ;;
        --day) need_value "$1" $#; su_day="$2"; shift 2 ;;
        --drop-project) need_value "$1" $#; su_drop="$2"; shift 2 ;;
        --keep-project) need_value "$1" $#; su_keep="$2"; shift 2 ;;
        --run) su_run=1; shift ;;
        --title) need_value "$1" $#
            case "$2" in *[[:cntrl:]]*) die "--title must be one line of text" 2 ;; esac
            title="$2"; shift 2 ;;
        --until) need_value "$1" $#; huntil="$2"; shift 2 ;;
        --key) need_value "$1" $#; key="$2"; shift 2 ;;
        --value) need_value "$1" $#; value="$2"; value_set=1; shift 2 ;;
        --met) need_value "$1" $#; met="$2"; shift 2 ;;
        --gen) need_value "$1" $#; gen="$2"; shift 2 ;;
        --id) need_value "$1" $#; id="$2"; shift 2 ;;
        --kind) need_value "$1" $#; kind="$2"; shift 2 ;;
        --source) need_value "$1" $#; source="$2"; shift 2 ;;
        --output) need_value "$1" $#; output="$2"; shift 2 ;;
        --goal) need_value "$1" $#; goal="$2"; shift 2 ;;
        --why) need_value "$1" $#; why="$2"; shift 2 ;;
        --words) need_value "$1" $#; typewords="$2"; shift 2 ;;
        --replaces) need_value "$1" $#; replaces="$2"; shift 2 ;;
        --brief) need_value "$1" $#; brief="$2"; shift 2 ;;
        --from) need_value "$1" $#; from="$2"; shift 2 ;;
        --name) need_value "$1" $#; name="$2"; shift 2 ;;
        --reason) need_value "$1" $#; reason="$2"; shift 2 ;;
        --head) need_value "$1" $#; head="$2"; shift 2 ;;
        --review) need_value "$1" $#; review="$2"; shift 2 ;;
        --url) need_value "$1" $#; urls="$(jq -cn --argjson u "$urls" --arg v "$2" '$u + [$v]')"; shift 2 ;;
        --option) need_value "$1" $#; noptions=$((noptions + 1))
            options="$(jq -cn --argjson o "$options" --arg v "$2" '$o + [$v]')"; shift 2 ;;
        --person) need_value "$1" $#; person="$2"; shift 2 ;;
        --purpose) need_value "$1" $#; purpose="$2"; shift 2 ;;
        --path) need_value "$1" $#; path="$2"; shift 2 ;;
        --file) need_value "$1" $#; gfile="$2"; qfiles+=("$2"); shift 2 ;;
        --undo) undo=1; shift ;;
        --withdraw) pwithdraw=1; shift ;;
        --held) qheld=true; shift ;;
        --opened) qopened=true; shift ;;
        --live) live_ask=1; shift ;;
        --plan-wait) planwait=1; shift ;;
        --after-merge) after_merge=true; shift ;;
        --queued) queued=1; shift ;;
        --branch-new) branch_new=1; shift ;;
        --reuse-branch) reuse_branch=1; shift ;;
        --after) need_value "$1" $#; after="$2"; shift 2 ;;
        --if-after) need_value "$1" $#; ifafter="$2"; shift 2 ;;
        --targets) need_value "$1" $#; targets="$2"; shift 2 ;;
        --base) need_value "$1" $#; base="$2"; shift 2 ;;
        --adopted) adopted=true; shift ;;
        --baseline) need_value "$1" $#; baseline="$2"; shift 2 ;;
        --to) need_value "$1" $#; to="$2"; shift 2 ;;
        --by) need_value "$1" $#; by="$2"; shift 2 ;;
        --pane) need_value "$1" $#; pane="$2"; shift 2 ;;
        --entry) need_value "$1" $#; entry="$2"; shift 2 ;;
        --failed) need_value "$1" $#; failed="$2"; shift 2 ;;
        --released) need_value "$1" $#; released="$2"; shift 2 ;;
        --permission) need_value "$1" $#; permission="$2"; shift 2 ;;
        --transferred) need_value "$1" $#; transferred="$2"; shift 2 ;;
        --owned-by) need_value "$1" $#; ownedby="$2"; shift 2 ;;
        --not-ours) notours=1; shift ;;
        --tags) need_value "$1" $#; tags="$2"; shift 2 ;;
        --profile) need_value "$1" $#; profile="$2"; shift 2 ;;
        --agent-command) need_value "$1" $#; agentcmd="$2"; shift 2 ;;
        --verified) verified=1; shift ;;
        --intent) intent=1; shift ;;
        --extra) extra=1; shift ;;
        --unconfirmed) unconfirmed=1; shift ;;
        --closed) closed=1; shift ;;
        --json) as_json=1; shift ;;
        --request) need_value "$1" $#; djson="$2"; shift 2 ;;
        --from-state) need_value "$1" $#; dfrom="$2"; shift 2 ;;
        --all) all=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
if [ "$cmd" = new ] && [ "$queued" -eq 1 ]; then REFUSED=1; trap new_refused EXIT; fi
require_tools jq yq git
[ -z "$gpol" ] || [ "$cmd" = new ] || die "--gate-policy is only for lane.sh new; for a lane that exists: session.sh setting gate-policy <value> --repo DIR --lane L" 2
rdir="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $rdir" 2
repo="$rdir"
# a plain folder (no git): its lanes belong to the plain-folder home (src/common.sh repo_or_home);
# lane.sh new makes the home once and gives the lane the folder as its target input
if [ "$(repo_or_home "$repo")" != "$repo" ]; then
    if [ "$cmd" = new ]; then
        jq -e 'has("target")' >/dev/null <<<"$inputs" || inputs="$(jq -c --arg t "$repo" '. + {target: $t}' <<<"$inputs")"
        printf 'PLAIN FOLDER: %s has no git repository; its lanes live in %s\n' "$repo" "$(state_root)"
        repo="$(ensure_home_repo)" || exit 1
    else
        repo="$(home_repo)"
    fi
fi
dir="$(lane_dir "$repo")"

need_lane() {
    [ -n "$lane" ] || usage "lane.sh $cmd --lane L ..."
    file="$dir/$lane.yaml"
    [ "$closed" -eq 0 ] || file="$dir/closed/$lane.yaml"
    [ -f "$file" ] || die "NO LANE: $lane (no $file)" 6
}
# replaces_check LANE OLD: may LANE replace OLD? OLD is a lane of this repository (open or closed), not LANE
# itself, and no chain of .replaces leads from it back to LANE. Refuses with 6; the caller holds the lock
replaces_check() {
    local at="$2" f seen=" "
    [ "$1" != "$2" ] || { unlock; die "NOT LINKED: lane $1 cannot replace itself" 6; }
    while [ -n "$at" ]; do
        case "$seen" in *" $at "*) return 0 ;; esac
        seen="$seen$at "
        f="$dir/$at.yaml"; [ -f "$f" ] || f="$dir/closed/$at.yaml"
        if [ ! -f "$f" ]; then
            [ "$at" != "$2" ] || { unlock; die "NO LANE: $2 (a lane replaces only a lane of this repository, open or closed)" 6; }
            return 0
        fi
        at="$(yq -r '.replaces // ""' "$f")" || { unlock; die "could not read $f"; }
        [ "$at" != "$1" ] || { unlock; die "CYCLE: lane $2 already replaces $1 (directly or through other lanes)" 6; }
    done
}
# lane_data_tags: the data tags of the lane file $file, comma separated ("" for no mark; references/data-rules.md)
lane_data_tags() { yq -r '(.data.tags // []) | join(",")' "$file" 2>/dev/null; }

# The engine reconciles the lane after a write (engine.sh tick), unless this write is its own.
request_tick() {
    [ -n "$lane" ] && [ -z "${HERDR_GRAPH_IN_TICK:-}" ] || return 0
    # a tick reads every lane of the repository: with the timer's loop alive it runs detached, so the
    # write ends at once (a held tick lock gave the same: the caller never waited for that tick)
    if loop_pid_live; then
        (nohup bash "$HERE/engine.sh" tick --lane "$lane" --repo "$repo" --no-gh </dev/null >/dev/null 2>&1 &)
        return 0
    fi
    bash "$HERE/engine.sh" tick --lane "$lane" --repo "$repo" --no-gh >/dev/null 2>&1 || true
}
# runs at the exit of a write command, whatever its exit code (src/common.sh calls it too)
exit_hook() { new_refused; request_tick; }

# attach(TEXT): each pull request URL in TEXT added to .attached_prs once (lower case compared), in
# order; no key for a text without one (lane.sh pr --add, a node's --ref)
ATTACH_JQ='def attach($s): [$s | scan("https?://github\\.com/[^/ ]+/[^/ ]+/pull/[0-9]+")] as $u
    | if ($u | length) == 0 then . else .attached_prs = (reduce $u[] as $x ((.attached_prs // []);
        if any(.[]; ascii_downcase == ($x | ascii_downcase)) then . else . + [$x] end)) end; '

# The open questions, kept in .questions; .question is their texts for every reader of one
# line. A lane written before .questions keeps its one question as a legacy entry.
QJQ='
    def migrate: if has("questions") then . else
        .questions = (if (.question // "") != "" then [{id: 1, text: .question, legacy: true}] else [] end) end;
    def openq: [.questions[] | select(.answer == null)];
    # the close question and the retry-clock advice hold nothing: they are not in .question
    def sync: .question = ([openq[] | select((.kind // "") | IN("close", "advice") | not) | .text] | join(" | "));
    def addq($text; $node; $kind; $source; $now):
        migrate
        | (if $node != "" then
              ([openq[] | select(.node == $node) | .was][0] // .nodes[$node].status) else null end) as $was
        | .questions += [{id: (([.questions[].id] | max // 0) + 1), text: $text, at: $now, asked_at: null, answer: null}
              + (if $node != "" then {node: $node, was: $was} else {} end)
              + (if $kind != "" then {kind: $kind} else {} end)
              + (if $source != "" then {source: $source} else {} end)]
        | (if $node != "" then .nodes[$node].status = "blocked" else . end)
        | sync;'

# The names of the live agents, or "unknown" when herdr does not say.
live_agents() {
    local out
    herdr_bin && out="$(hx agent list 2>/dev/null)" &&
        jq -ce '.result.agents | arrays | [.[] | .name // empty]' <<<"$out" 2>/dev/null && return 0
    echo '"unknown"'
}

# What brings an agent back later: for each live agent of the lane, its kind, session id and
# folder, as Herdr shows them now. What was recorded before stays when Herdr no longer says it.
# An agy agent that Herdr gives no id gets it from agy's own folder (src/agy.sh).
record_agents() {
    local list found
    herdr_bin && list="$(hx agent list 2>/dev/null)" || return 0
    case "$list" in *'"agy"'*) list="$(agy_sessions "$list" "$(read_json "$file")")" ;; esac
    found="$(read_json "$file" | jq -c --argjson l "$list" '
        . as $f | [(.nodes // {}) | to_entries[] | select((.value.agent // "") != "") | {node: .key, name: .value.agent}] as $mine
        | reduce $mine[] as $m ({}; ([$l.result.agents[]? | select(.name == $m.name)][0]) as $a
            | if $a == null then . else
                ((($f.agents // {})[$m.name] // {}) + {node: $m.node}
                 + ({kind: ($a.agent // ""), session: ($a.agent_session.value // ""), cwd: ($a.cwd // "")} | with_entries(select(.value != "")))) as $new
                | if $new == ($f.agents // {})[$m.name] then . else .[$m.name] = $new end end)' 2>/dev/null)" || return 0
    [ -n "$found" ] && [ "$found" != '{}' ] || return 0
    update '.agents = ((.agents // {}) + $a)' "agents recorded: $(jq -r '[to_entries[] | "\(.key) \(.value.kind // "?") \(.value.session // "no session id")"] | join(", ")' <<<"$found")" --argjson a "$found"
}

# Apply a jq program to the lane under the lock, append one history line, write back.
# gate_missing CMD: the first word of each command of CMD (split at &&, ||, ;, | and newlines,
# outside quotes, never at the & or | of a redirection such as 2>&1, >&2, &> or >|; after (, {, ! and
# NAME=VALUE assignments, and past redirection words such as > log or 2>err) that is not found: not
# a command, builtin or keyword on PATH, nor an executable path (relative to the repository). A word
# with a $ or a backquote is not checked. A PATH=... statement (alone in its command) sets the PATH
# the later commands are looked up in; a PATH=... prefix applies to its own command only. Prints one
# "WORD (in: COMMAND)" line per missing word.
gate_missing() {
    local s="$1" i c q="" seg="" segs=() w words v gpath="$PATH" unknown=0 spath sunknown cmd skip op rest isredir
    for ((i = 0; i < ${#s}; i++)); do
        c="${s:i:1}"
        if [ -n "$q" ]; then
            [ "$c" != "$q" ] || q=""
            seg="$seg$c"; continue
        fi
        case "$c" in
            "'" | '"') q="$c"; seg="$seg$c" ;;
            '&')
                # the & of a redirection (2>&1, >&2, <&0, &>, &>>) belongs to its command
                case "${seg#"${seg%?}"}" in '>' | '<') seg="$seg$c"; continue ;; esac
                [ "${s:i+1:1}" != '>' ] || { seg="$seg$c"; continue; }
                segs+=("$seg"); seg="" ;;
            '|')
                # the | of >| (a clobber redirection) belongs to its command
                [ "${seg#"${seg%?}"}" != '>' ] || { seg="$seg$c"; continue; }
                segs+=("$seg"); seg="" ;;
            ';' | $'\n') segs+=("$seg"); seg="" ;;
            *) seg="$seg$c" ;;
        esac
    done
    segs+=("$seg")
    for seg in ${segs[@]+"${segs[@]}"}; do
        # the words, without what quotes hold (an assignment's quoted value stays one word)
        words="$(printf '%s' "$seg" | sed -E "s/'[^']*'/Q/g; s/\"[^\"]*\"/Q/g")"
        spath="$gpath" sunknown="$unknown" cmd=0 skip=0
        for w in $words; do
            [ "$skip" -eq 0 ] || { skip=0; continue; }
            w="${w#"${w%%[!({!]*}"}"
            [ -n "$w" ] || continue
            # a redirection word: skipped, and its target too when it is the next word (> log). The
            # complete operator is matched first, longest first, so >| or <> is never read as > or <
            # with the rest taken for an attached target ('&>''>' is &>>, written in two parts so
            # the bash 3.2 lint does not take this string for the bash 4 operator)
            rest="${w#"${w%%[!0-9]*}"}" isredir=0
            for op in '&>''>' '<<<' '<<-' '&>' '>>' '>|' '>&' '<&' '<>' '<<' '>' '<'; do
                [ "${rest#"$op"}" != "$rest" ] || continue
                isredir=1
                [ -n "${rest#"$op"}" ] || skip=1
                break
            done
            [ "$isredir" -eq 0 ] || continue
            # PATH=...: the commands after it are looked up there ($HOME, $PATH and ~ expanded); a
            # value with anything else to expand makes the rest unknown: not checked
            case "$w" in
                PATH=*)
                    v="${w#PATH=}"
                    v="${v//\$\{HOME\}/$HOME}" v="${v//\$HOME/$HOME}"
                    v="${v//\$\{PATH\}/$spath}" v="${v//\$PATH/$spath}"
                    case "$v" in "~"*) v="$HOME${v#\~}" ;; esac
                    v="${v//:~/:$HOME}"
                    case "$v" in *'$'* | *'`'*) sunknown=1 ;; esac
                    case "${w#PATH=}" in *Q*) sunknown=1 ;; esac
                    spath="$v"; continue ;;
                [A-Za-z_]*=*) continue ;;
            esac
            cmd=1
            [ "$sunknown" -eq 0 ] || break
            case "$w" in *'$'* | *'`'*) break ;; esac
            case "$w" in
                */*) [ -x "$w" ] || [ -x "$repo/$w" ] || printf '%s (in: %s)\n' "$w" "$(printf '%s' "$seg" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')" ;;
                *) (PATH="$spath"; command -v "$w" >/dev/null 2>&1) || printf '%s (in: %s)\n' "$w" "$(printf '%s' "$seg" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')" ;;
            esac
            break
        done
        # no command in it: a statement, whose PATH (and unknown value) the later commands keep
        [ "$cmd" -eq 1 ] || gpath="$spath" unknown="$sunknown"
    done
}

# squeeze TEXT: the text on one line, each run of spaces, tabs and newlines one space, none at the ends
squeeze() {
    case "$1" in
        *[[:cntrl:]]* | *'  '* | ' '* | *' ') printf '%s' "$1" | LC_ALL=C tr -s '[:cntrl:][:space:]' ' ' | sed 's/^ //; s/ $//' ;;
        *) printf '%s' "$1" ;;
    esac
}

# check_gate CMD: dies when a command of the gate is not found, unless --gate-unchecked was given
check_gate() {
    local miss
    [ -n "$1" ] && [ "$gate_unchecked" -eq 0 ] || return 0
    miss="$(cd "$repo" 2>/dev/null && gate_missing "$1")"
    [ -z "$miss" ] || die "$(printf 'GATE NOT FOUND: the gate must be a shell command; not found:\n%s\nfix the gate, or pass --gate-unchecked when it runs where these commands exist' "$(printf '%s\n' "$miss" | sed 's/^/  /')")" 2
}

update() { # jq program, history text, extra jq args...
    lock "$repo"
    update_locked "$@"
    unlock
}

# start_guard: under the lane lock: 6 while the engine starts the queued lane (.queue.claim, src/startwhen.sh
# start_claimed): another caller that saw the new workspace records nothing
start_guard() {
    ! start_claimed "$(read_json "$file")" || { unlock; die "STARTS ALREADY: the engine starts lane $lane now (process $START_CLAIM); nothing was recorded. Its worktree, its workspace and its first agent come by themselves" 6; }
}

update_locked() { # the same, for a caller that holds the lock already
    local prog="$1" msg="$2" out
    shift 2
    [ -z "${START_GUARD:-}" ] || start_guard
    out="$(read_json "$file" | jq -c --arg now "$(now)" --arg msg "$msg" "$@" "$prog | .history += [\"\(\$now) \(\$msg)\"]")" || die "could not update $file"
    printf '%s' "$out" | write_yaml "$file"
}

# clear_move SRC DIR LANE: a closed lane's file to DIR/closed/cleared/LANE.yaml, or LANE.N.yaml when
# that name is taken (lane.sh clear and clear-closed); sets $dest. The caller holds the folder's lock.
clear_move() {
    local n=2
    mkdir -p "$2/closed/cleared"
    dest="$2/closed/cleared/$3.yaml"
    while [ -e "$dest" ]; do dest="$2/closed/cleared/$3.$n.yaml" n=$((n + 1)); done
    mv "$1" "$dest"
}

# cc_records DIR ROOT: one line per readable closed lane file of the lane folder DIR (repository
# ROOT): closed_at, root, lane, close_id, pattern, branch and the file, tab-separated. The lane name is
# the file's .lane, as view.json gives it, else the file name. Each field as it is (tabs and newlines
# made spaces): not @tsv, which doubles a backslash of a path.
cc_records() {
    local d="$1" r="$2" f j prog out
    prog="$CLOSED_AT_JQ"' select((.j | type) == "object") | .f as $f | .r as $r | .j
        | [closed_at, $r, (.lane // ($f | split("/")[-1] | rtrimstr(".yaml"))), (.close_id // ""), (.pattern // ""), (.branch // ""), $f]
        | map(tostring | gsub("[\t\n]"; " ")) | join("\t")'
    if out="$(for f in "$d"/closed/*.yaml; do
            [ -f "$f" ] || continue
            j="$(read_json "$f" 2>/dev/null)" && [ -n "$j" ] || continue
            printf '{"f":%s,"r":%s,"j":%s}\n' "$(json_text "$f")" "$(json_text "$r")" "$j"
        done | jq -r "$prog" 2>/dev/null)"; then
        [ -z "$out" ] || printf '%s\n' "$out"
        return 0
    fi
    # a stream jq could not read to its end (a file of two YAML documents): one jq per file
    for f in "$d"/closed/*.yaml; do
        [ -f "$f" ] || continue
        j="$(read_json "$f" 2>/dev/null)" && [ -n "$j" ] || continue
        printf '{"f":%s,"r":%s,"j":%s}\n' "$(json_text "$f")" "$(json_text "$r")" "$j" | jq -r "$prog" 2>/dev/null | head -1
    done
}

# clear_closed: lane.sh clear-closed (the header). The selection and its hash are read again under
# every lock, so what is compared is what moves.
clear_closed() {
    local roots="" dirs="" r e d recs sel n t cut hash noid line root ln f k
    [ "$every" -eq 1 ] || [ "$repo_given" -eq 1 ] || usage "lane.sh clear-closed (--repo R | --every-repo) ..."
    [ "$every" -eq 0 ] || [ "$repo_given" -eq 0 ] || usage "lane.sh clear-closed: --repo or --every-repo, not both"
    n=0
    for k in "$all" "${oldest:+1}" "${keep:+1}" "${lanes_sel:+1}" "${older:+1}"; do [ "$k" != 1 ] || n=$((n + 1)); done
    if [ "$ccl" -eq 1 ]; then [ "$n" -eq 0 ] || usage "lane.sh clear-closed --list takes no selector"
    else [ "$n" -eq 1 ] || usage "lane.sh clear-closed: one of --all, --oldest N, --keep N, --lanes a,b, --older-than DAYS"; fi
    for k in "$oldest" "$keep" "$older"; do case "$k" in *[!0-9]*) die "--oldest, --keep and --older-than take a whole number" 2 ;; esac; done
    [ -z "$lanes_sel" ] || [ "$repo_given" -eq 1 ] || usage "lane.sh clear-closed --lanes a,b needs --repo R"
    # the repositories, each by its primary checkout (view.json's root) and lane folder
    if [ "$every" -eq 1 ]; then roots="$(lane_repos)"; else roots="$repo"; fi
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        e="$(repo_entry "$r")" || continue
        d="${e%%$'\t'*}/herdr-graph" r="${e#*$'\t'}"
        case "$dirs" in *"$d"$'\t'*) continue ;; esac
        dirs="$dirs$d"$'\t'"$r"$'\n'
    done <<<"$roots"
    dirs="$(printf '%s' "$dirs" | LC_ALL=C sort)"
    if [ "$ccl" -eq 0 ] && [ "$dry" -eq 0 ]; then
        # each lane folder whole, as one argument: a path may hold spaces (lock_all sorts them)
        local lockdirs=()
        while IFS=$'\t' read -r d _; do [ -z "$d" ] || lockdirs+=("$d"); done <<<"$dirs"
        if ! lock_all ${lockdirs[@]+"${lockdirs[@]}"}; then
            # a path reaches awk through the environment: awk -v would read its backslashes as escapes
            printf 'LOCK BUSY %s\n' "$(printf '%s\n' "$dirs" | D="$LOCK_BUSY" awk -F'\t' '$1 == ENVIRON["D"] {print $2}')"
            exit 6
        fi
        trap 'unlock_all; exit_hook' EXIT
    fi
    # every closed lane, oldest first: closed_at ("" first), root, lane
    recs="$(while IFS=$'\t' read -r d r; do [ -z "$d" ] || cc_records "$d" "$r"; done <<<"$dirs" | LC_ALL=C sort -t $'\t' -k1,1 -k2,2 -k3,3)"
    if [ "$ccl" -eq 1 ]; then
        [ -z "$recs" ] || printf '%s\n' "$recs" | awk -F'\t' -v OFS='\t' '{print ($1 == "" ? "-" : $1), $2, $3, ($4 == "" ? "-" : $4), $5, $6}'
        return 0
    fi
    if [ -n "$oldest" ]; then sel="$(printf '%s\n' "$recs" | awk 'NF' | head -n "$oldest")"
    elif [ -n "$keep" ]; then
        # per repository: drop its N newest (the last N of its oldest-first lines)
        sel="$(printf '%s\n' "$recs" | awk -F'\t' -v k="$keep" 'NF { n[$2]++; line[NR] = $0; root[NR] = $2 }
            END { for (i = 1; i <= NR; i++) if (i in line) { seen[root[i]]++; if (seen[root[i]] <= n[root[i]] - k) print line[i] } }')"
    elif [ -n "$older" ]; then
        cut="$(jq -rn --argjson d "$older" --argjson now "${HERDR_GRAPH_CLOCK:-$(date +%s)}" '($now - $d * 86400) | todate')"
        sel="$(printf '%s\n' "$recs" | awk -F'\t' -v c="$cut" 'NF && $1 < c')"
    elif [ -n "$lanes_sel" ]; then
        sel=""
        for ln in $(printf '%s' "$lanes_sel" | tr ',' ' '); do
            line="$(printf '%s\n' "$recs" | awk -F'\t' -v l="$ln" 'NF && $3 == l' | head -1)"
            if [ -n "$line" ]; then sel="$sel$line"$'\n'; else printf 'SKIP %s not closed\n' "$ln"; fi
        done
        sel="$(printf '%s' "$sel" | LC_ALL=C sort -t $'\t' -k1,1 -k2,2 -k3,3 -u)"
    else sel="$(printf '%s\n' "$recs" | awk 'NF')"; fi
    noid="$(printf '%s\n' "$sel" | awk -F'\t' 'NF && $4 == ""' | grep -c .)"
    hash="$(printf '%s\n' "$sel" | awk -F'\t' -v OFS='\t' 'NF {print $2, $3, $4}' | snapshot_hash)"
    [ "$noid" -eq 0 ] || hash="none ($noid lanes have no close id)"
    cc_counts() { # the REPO and TOTAL lines of $1
        while IFS=$'\t' read -r d r; do
            [ -n "$d" ] || continue
            printf 'REPO %s %s\n' "$r" "$(printf '%s\n' "$1" | R="$r" awk -F'\t' 'NF && $2 == ENVIRON["R"]' | grep -c .)"
        done <<<"$dirs"
        printf 'TOTAL %s SNAPSHOT %s\n' "$(printf '%s\n' "$1" | grep -c .)" "$2"
    }
    if [ -n "$expect" ]; then
        if [ "$noid" -gt 0 ]; then
            printf '%s\n' "$sel" | awk -F'\t' 'NF && $4 == "" {print "NO CLOSE ID " $2 " " $3}'
            exit 6
        fi
        if [ "$hash" != "$expect" ]; then
            printf 'SNAPSHOT DIFFERS\n'
            cc_counts "$sel" "$hash"
            exit 6
        fi
    fi
    t="$(now)"
    local failed=0 err errf=/dev/null
    [ "$dry" -eq 1 ] || errf="$(mktemp "${TMPDIR:-/tmp}/clear-closed.XXXXXX")" || errf=/dev/null
    # read with a separator that is no blank: a tab run would join empty fields (no close id, no branch)
    while IFS=$'\037' read -r _ root ln _ _ _ f; do
        [ -n "$f" ] || continue
        if [ "$dry" -eq 1 ]; then printf 'WOULD CLEAR %s %s\n' "$root" "$ln"; continue; fi
        # the lane folder from the file itself (<folder>/closed/<lane>.yaml)
        d="${f%/closed/*}"
        # a lane is CLEARED only when its history line is written and its file moved; else it stays
        if ! out="$(read_json "$f" | jq -c --arg m "$t ${reason:-cleared by clear-closed} $t" '.history += [$m]')" || [ -z "$out" ] \
            || ! printf '%s' "$out" | write_yaml "$f" 2>/dev/null; then
            printf 'NOT CLEARED %s %s: its history line was not written\n' "$root" "$ln"
            failed=$((failed + 1))
            continue
        fi
        k="${f##*/}"
        # not in a subshell: clear_move sets $dest; its error goes to a file
        if ! clear_move "$f" "$d" "${k%.yaml}" 2>"$errf"; then
            err="$(tail -1 "$errf" 2>/dev/null)"
            printf 'NOT CLEARED %s %s: %s\n' "$root" "$ln" "${err:-the move failed}"
            failed=$((failed + 1))
            continue
        fi
        printf 'CLEARED %s %s %s\n' "$root" "$ln" "$dest"
    done < <(printf '%s\n' "$sel" | tr '\t' '\037')
    [ "$errf" = /dev/null ] || rm -f "$errf"
    cc_counts "$sel" "$hash"
    [ "$failed" -eq 0 ] || exit 1
    return 0
}

# Sets $id to an open question of the lane: the given --id, else the only open one.
pick_question() {
    local open_ids
    case "$id" in *[!0-9]*) die "--id must be a number" 2 ;; esac
    open_ids="$(read_json "$file" | jq -r "$QJQ"' migrate | openq | map(.id | tostring) | join(", ")')"
    if [ -n "$id" ]; then
        case ", $open_ids, " in *", $id, "*) ;; *) die "NO QUESTION: $id is not open in lane $lane (open: ${open_ids:-none})" 6 ;; esac
    else
        case "$open_ids" in *,*) die "WHICH QUESTION: lane $lane has several open ($open_ids); pass --id N" 2 ;; esac
        id="$open_ids"
    fi
}

# Closes question $id with an answer (the user's, or "(withdrawn)") and the extra fields given. A node
# blocked by it returns to running while its agent is live (or liveness is unknown), or when it is a
# step with no agent (user, wait, command; references/steps.md), else to waiting.
# It acknowledges the node's question event (notify.sh answered).
settle_question() { # answer, history text, extra fields (JSON object)
    local live qnode
    live="$(live_agents)"
    update "$QJQ$GOAL_JQ"'
        def live($a): $a != "" and ($live == "unknown" or ($live | index($a)) != null);
        migrate
        | ($i | if . == "" then null else tonumber end) as $qid
        | ([.questions[] | select(.id == $qid)][0]) as $q
        | (.questions[] | select(.id == $qid)) |= (. + $extra | .answer = $a | .answered_at = $now)
        # the nodes this question blocked (an old lane did not say which: every blocked one)
        | (if $q == null then [] elif $q.legacy then [.nodes | to_entries[] | select(.value.status == "blocked") | .key]
           else [$q.node // empty] end) as $ns
        | reduce $ns[] as $n (.; .nodes[$n].rev = ((.nodes[$n].rev // 0) + 1)
            |
              if .nodes[$n].status != "blocked" or any(openq[]; .node == $n) then .
              # a step with no agent (a user step waits for this answer: step.sh tick records it) runs on
              else .nodes[$n].status = (if (live(.nodes[$n].agent // "") or ((.graph[$n].run // "") | IN("user", "wait", "command")))
                                            and (($q.was // "running") | IN("running", "blocked"))
                                        then "running" else "waiting" end)
                  # a human node keeps its goal until its result is recorded
                  | if .nodes[$n].status == "waiting" and .graph[$n].human == null then close_open($n; "stopped"; $sums) else . end
                  # a status line: the run ends here, so a later start is a new run (view.sh, the time view)
                  | if .nodes[$n].status == "waiting" then .history += ["\($now) \($n) waiting - question \($qid) settled; its agent is not live"] else . end
              end)
        | sync' "$2" --arg a "$1" --arg i "$id" --argjson extra "$3" --argjson live "$live" --argjson sums "$(goal_sums "$file")"
    # the claim that asked it is handled: the watcher does not send it again
    qnode="$(read_json "$file" | jq -r --arg i "$id" '[.questions[]? | select((.id | tostring) == $i) | .node // ""][0] // ""')"
    [ -z "$qnode" ] || bash "$HERE/notify.sh" answered --repo "$repo" --lane "$lane" --node "$qnode" >/dev/null 2>&1 || true
}

case "$cmd:$sub" in
show:* | list:* | item:* | transition:* | migrate:* | standup:show | standup:copy | standup:summary) exit_hook() { :; } ;;
*) trap 'unlock; exit_hook; ot_end lane-write "$dir"' EXIT ;;
esac

case "$cmd" in
new)
    if [ -z "$lane" ] || [ -z "$idea" ] || { [ -z "$pattern" ] && [ -z "$pattern_file" ]; }; then
        usage "lane.sh new --lane L (--pattern P | --pattern-file FILE) --idea TEXT ..."
    fi
    [ "$(slug "$lane")" = "$lane" ] || die "LANE NAME: '$lane' must be a lowercase slug of at most 24 characters, for example $(slug "$lane")" 2
    [ -z "$replaces" ] || [ "$(slug "$replaces")" = "$replaces" ] || die "LANE NAME: --replaces '$replaces' is not a lane name" 2
    # the reason of the type and the words of the user that name it, each on one line. Only the user makes a
    # hotfix (no gate, no review): without their words it is refused before anything is stored
    why="$(squeeze "$why")" typewords="$(squeeze "$typewords")"
    if looks_secret "$why"$'\n'"$typewords"; then die "SECRET: --why or --words looks like it holds a token, key or password; it is never stored" 2; fi
    if [ "$pattern" = hotfix ] && [ -z "$typewords" ]; then
        die "HOTFIX WITHOUT WORDS: a hotfix lane has no gate and no review, so only the user picks it: pass --words \"<the user's words>\" (AFK does not replace them). Without them the normal type is solo: --pattern solo --why \"<reason>\"" 6
    fi
    # the lane's own gate policy: one word is a preset, more words are the user's text
    gpreset="" gptext=""
    if [ -n "$gpol" ]; then
        gpol="$(squeeze "$gpol")"
        case "$gpol" in
            *' '*) gpreset=custom gptext="$gpol" ;;
            custom) die "--gate-policy takes the text itself: --gate-policy \"<what must pass locally and on GitHub>\"" 2 ;;
            *) gpreset="$gpol" ;;
        esac
        gp_check_value "$gpreset" "$gptext"
        if looks_secret "$gptext"; then die "SECRET: --gate-policy looks like it holds a token, key or password; it is never stored" 2; fi
    fi
    # a prepared brief (every lane): it must exist; the first agent node gets it as its brief
    [ -z "$brief" ] || [ -f "$brief" ] || die "NO FILE: --brief $brief" 2
    [ -z "$brief" ] || brief="$(cd "$(dirname "$brief")" && pwd)/$(basename "$brief")"
    # a queued lane (state queued): its start condition, its branch, and its prepared brief when given
    if [ "$queued" -eq 1 ]; then
        [ -n "$after" ] || die "a queued lane needs --after COND ($START_CONDS)" 2
        start_cond_valid "$after" || die "--after must be $START_CONDS (got: $after)" 2
        [ -n "$branch" ] || die "a queued lane needs --branch B: the engine makes its worktree on it" 2
        [ "$after" != "merged:$lane" ] && [ "$after" != "done:$lane" ] || die "a lane cannot wait for itself" 2
    else
        [ -z "$after$base" ] || die "--after and --base are only for a queued lane (--queued)" 2
    fi
    # an existing branch that is not the base is never taken by chance: refused, or with --branch-new
    # the next free name; --reuse-branch takes it on purpose. The branch of an earlier closed lane whose
    # work ended (branch_ended): the next free name too, never one that an open lane has
    if [ -n "$branch" ] && [ "$reuse_branch" -eq 0 ]; then
        bchk="$(branch_check "$repo" "$branch" "$base")"
        if [ -n "$bchk" ]; then
            IFS=$'\t' read -r bwhere bbehind bbase bfree <<<"$bchk"
            if [ "$branch_new" -eq 0 ] && opened="$(open_branches)" && branch_ended "$branch" "$opened"; then
                branch_new=1
                IFS=$'\t' read -r _ _ _ bfree <<<"$(branch_check "$repo" "$branch" "$base" "$opened")"
            fi
            [ "$branch_new" -eq 1 ] || die "BRANCH EXISTS: $branch ($bwhere, $bbehind commits behind $bbase); pass another --branch, for example $bfree (--branch-new takes it; --reuse-branch keeps $branch)" 6
            printf 'BRANCH NEW: %s exists (%s, %s commits behind %s); the lane takes %s\n' "$branch" "$bwhere" "$bbehind" "$bbase" "$bfree" >&2
            branch="$bfree"
        fi
    fi
    if [ -n "$pattern_file" ]; then
        [ -f "$pattern_file" ] || die "NO PATTERN FILE: $pattern_file" 6
        pfile="$pattern_file" pwhere="custom"
        [ -n "$pattern" ] || pattern="custom"
    else
        found="$(resolve patterns "$pattern" "$repo")" || die "NO PATTERN: $pattern" 6
        pfile="${found%%	*}" pwhere="${found##*	}"
    fi
    pjson="$(yq -o=json '.' "$pfile")" || die "PROBLEM: $pfile is not valid YAML" 6
    problems="$(pattern_problems "$pjson" "$repo")"
    [ -z "$problems" ] || die "$(printf '%s\n' "$problems" | sed 's/^/PROBLEM: /')" 6
    # a monitor lane is named monitor-<slug> (references/router.md, "3. Lane name"); another name is
    # the user's choice, so it is only warned about
    case "$pattern:$lane" in
        monitor:monitor-*) ;;
        monitor:*) printf 'WARNING: LANE NAME: a monitor lane is named monitor-<slug>, for example %s; %s is kept\n' "$(slug "monitor-${lane%-monitor}")" "$lane" >&2 ;;
    esac
    # every declared input must be given (idea is always given)
    missing="$(jq -rn --argjson p "$pjson" --argjson i "$inputs" '[($p.inputs // [])[] | . as $n | select($n != "idea" and ($i | has($n) | not))] | join(", ")')" || die "could not read the pattern's inputs"
    [ -z "$missing" ] || die "MISSING INPUT: $missing (pass --input KEY=VALUE)" 2
    # the model override: model=M for every agent node, model.<node>=M for one node of the pattern
    while IFS=$'\t' read -r mk mv; do
        [ -n "$mk" ] || continue
        model_valid "$mv" || die "BAD MODEL: --input $mk=$mv must be one word of letters, digits and . _ : / @ + - [ ]" 2
        mnode="${mk#model.}"
        [ "$mk" = model ] || jq -en --argjson p "$pjson" --arg n "$mnode" '($p.nodes // {}) | has($n)' >/dev/null || die "NO NODE: --input $mk: the pattern has no node $mnode" 2
    done < <(jq -r 'to_entries[] | select(.key == "model" or (.key | startswith("model."))) | [.key, .value] | @tsv' <<<"$inputs")
    # the browser check's target: http(s) only, never a forbidden host, and only with the user's
    # words that it is no production site
    url_in="$(jq -r '.url // ""' <<<"$inputs")"
    if [ -n "$url_in" ] && [ "$url_in" != none ]; then
        [[ "$url_in" =~ ^https?://[^[:space:]/]+ ]] || die "BAD URL: --input url=$url_in is not an http(s) URL" 2
        ! why_forbidden="$(url_forbidden "$url_in" "$repo")" || die "FORBIDDEN URL: $url_in: $why_forbidden (never a production site)" 6
        [ -n "$notprod" ] || die "NOT CONFIRMED: a url input needs --not-production \"<the user's words>\": only a message of the user can say that $url_in is no production site; with none, start the lane with no url" 2
    fi
    if jq -en --argjson p "$pjson" 'any($p.nodes[]; (.gate // "") | test("\\{gate\\}"))' >/dev/null && [ -z "$gate" ]; then
        # ci-local (session.sh setting ci-local): the repository's gate, without the question
        rgate="$(repo_setting gate "$repo" 2>/dev/null)"
        cil="$(setting_state ci-local "${HERDR_GRAPH_SESSION:-graph}" "$repo" "" 2>/dev/null)"
        # no explicit ci-local value: a set gate-policy that asks for the full suite takes the
        # repository's gate when there is one (src/gatepolicy.sh); else the question as before
        gpnew="$(gp_new_preset "${HERDR_GRAPH_SESSION:-graph}" "$repo" "$pattern" "$gpreset")"
        [ "$cil" != off ] || [ -z "$rgate" ] || [ "$gpnew" != strict ] || cil="on (gate-policy)"
        case "$cil" in
            on*) [ -n "$rgate" ] || die "MISSING GATE: ci-local on: no repository gate (.herdr-graph/settings.yaml has no gate); pass --gate CMD after the user approved it" 2
                 gate="$rgate" ;;
            *) rec=""
               [ -z "$rgate" ] || rec=" (recommended: the repository's gate: $rgate)"
               [ -n "$rgate" ] || ! gp_focused_default "$gpnew" "$pattern" ||
                   rec=" (the default for $pattern: the tests of the changed parts plus the lint of the changed files)"
               # ci-browser: never a repository gate that looks as if it runs browser tests
               [ "$gpnew" != ci-browser ] || { [ -n "$rgate" ] && ! gp_browser_run "$rgate"; } ||
                   rec=" (gate policy ci-browser: the lint, the types and the unit tests of the changed parts, no browser tests)"
               die "MISSING GATE: this pattern runs the approved gate command; pass --gate CMD after the user approved it$rec" 2 ;;
        esac
    fi
    check_gate "$gate"
    # a gate node that runs `true` checks nothing: a finding, said at lane start (and in the view)
    for g in $(jq -r --arg gate "$gate" '[(.nodes // {}) | to_entries[] | select((.value.gate // null) != null)
        | select((.value.gate | gsub("\\{gate\\}"; $gate) | gsub("^\\s+|\\s+$"; "")) | IN("true", ":")) | .key] | join(" ")' <<<"$pjson"); do
        printf 'WARNING: GATE TRUE: node %s runs gate true: it checks nothing, and the lane can land with no local check; pass --gate with the checks of the change (shellcheck of the changed files and the focused test at least), or set the gate policy\n' "$g" >&2
    done
    # the definition of done, resolved once at lane start (src/defn.sh): a broken level stops here
    [ -z "$definition" ] || [ "$definition" = none ] || [ -f "$definition" ] || die "NO FILE: --definition $definition" 2
    dres="$(defn_resolve "$repo" "$definition" "$pjson")" || die "$dres" 6
    # a hotfix lane (patterns/hotfix.yaml): no review node, and it ends with the merge, or with the
    # open pull request when the input merge=off (its after_merge nodes are then skipped)
    hmerge=""
    if [ "$pattern" = hotfix ]; then
        hmerge="$(jq -r '.merge // "on"' <<<"$inputs")"
        case "$hmerge" in on | off) ;; *) die "--input merge must be on or off" 2 ;; esac
        dres="$(jq -c --arg m "$hmerge" --arg base "$(defn_default_base "$repo")" '
            (if $m == "off" then "draft" else "merged" end) as $pr
            | .definition = ((.definition // {base: "", bots: [], custom: []}) + {pr: $pr, review: null}
                | .base = (if $pr == "merged" then (if (.base // "") == "" then $base else .base end) else "" end))
            | .from = "\(.from) (hotfix: pr \($pr), no review node)"' <<<"$dres")" || die "could not set the hotfix definition"
    fi
    # no --input epic (epic=none: no epic on purpose) while open epics exist: the one that clearly fits the
    # idea, lane name and branch is the lane's (src/epics.sh, epics_fit); none fits: the lane starts with no
    # epic and its last lines name the open epics. Never a stop
    epic_fit=0
    if ! jq -e 'has("epic")' <<<"$inputs" >/dev/null; then
        epics_fit "$idea $lane $branch"
        if [ -n "$EPIC_FIT_ID" ]; then epic_fit=1 inputs="$(jq -c --arg e "$EPIC_FIT_ID" '.epic = $e' <<<"$inputs")"
        elif [ -n "$EPICS_OPEN" ]; then epic_fit=2; fi
    fi
    # the epic of the lane (src/epics.sh): an id or a name. An unknown one never stops the lane: it keeps
    # the id. A name of two epics gives no epic
    epic_in="$(jq -r '(.epic // "") | if . == "none" then "" else . end' <<<"$inputs")"
    if [ -n "$epic_in" ]; then
        epic_id "$epic_in"; epic_in="$EPIC_ID"
        if [ -n "$EPIC_TWO" ]; then printf 'WARNING: %s: the lane starts with no epic\n' "$EPIC_TWO" >&2
        elif [ "$EPIC_KNOWN" -eq 0 ]; then
            why_epic="$(epics_warning)"
            printf 'WARNING: NO EPIC %s: the lane starts and keeps this id%s\n' "$epic_in" "${why_epic:+ ($why_epic)}" >&2
        fi
    fi
    inputs="$(jq -c --arg e "$epic_in" 'if has("epic") then (if $e == "" then del(.epic) else .epic = $e end) else . end' <<<"$inputs")"
    lock "$repo"
    [ ! -e "$dir/$lane.yaml" ] || { unlock; die "LANE EXISTS: $lane ($dir/$lane.yaml); pick another name" 6; }
    [ -z "$replaces" ] || replaces_check "$lane" "$replaces"
    # nothing of an earlier lane of this name counts for this one: its records, its events
    earlier_aside || { unlock; die "NO LANE MADE: the records of the earlier lane $lane could not move to $dir/earlier/$lane" 1; }
    ! grep -qF -- "|$lane|" "$(session_dir)"/*.events.json 2>/dev/null ||
        bash "$HERE/notify.sh" new-lane --repo "$repo" --lane "$lane" >/dev/null 2>&1 || true
    # a lane that starts now keeps a copy of its prepared brief: a removed or changed file cannot
    # change what its first agent gets
    pbrief=""
    if [ -n "$brief" ] && [ "$queued" -ne 1 ]; then
        pbrief="$dir/briefs/$lane.md"
        if ! { mkdir -p "$dir/briefs" && cp "$brief" "$pbrief"; }; then unlock; die "could not keep the brief in $dir/briefs" 1; fi
    fi
    # its own gate policy first: a lane that a tick can see always has it. Stored in the session that the
    # engine reads for this lane (its owner's)
    gpsess="$(lane_session "" "$owner")"
    if [ -n "$gpreset" ]; then
        gpargs=(setting gate-policy "$gpreset" --repo "$repo" --lane "$lane" --session "$gpsess")
        [ -z "$gptext" ] || gpargs+=(--text "$gptext")
        if ! gpout="$(bash "$HERE/session.sh" ${gpargs[@]+"${gpargs[@]}"} 2>&1)"; then
            unlock; die "NO LANE MADE: the gate policy of $lane was not stored: $gpout" 1
        fi
    fi
    jq -cn --argjson r "$dres" --argjson p "$pjson" --argjson i "$inputs" --arg lane "$lane" --arg repo "$repo" --arg idea "$idea" \
        --arg pattern "$pattern" --arg from "$pwhere" --arg gate "$gate" --arg branch "$branch" \
        --arg ws "$workspace" --arg owner "$owner" --arg now "$(now)" --arg np "$notprod" --argjson adopted "$adopted" --argjson baseline "$baseline" \
        --argjson queued "$queued" --arg after "$after" --arg qbrief "$brief" --arg pbrief "$pbrief" --arg base "$base" --arg qpath "$path" --arg hmerge "$hmerge" \
        --arg why "$why" --arg words "$typewords" --arg replaces "$replaces" "$STATE_JQ$STEP_NORM_JQ"'
        (($p.optional // []) | map({(.): "none"}) | add // {}) as $unset
        | ($unset + ($i | with_entries(select(.value != "" or ($unset | has(.key) | not)))) + {idea: $idea, gate: $gate}) as $vals
        | def fill: if type == "string" then
              reduce ($vals | to_entries[]) as $e (.; gsub("\\{" + $e.key + "\\}"; $e.value)) else . end;
        {lane: $lane, repo: $repo, idea: $idea, pattern: $pattern, pattern_from: $from,
         gate: $gate, branch: $branch, workspace: $ws, owner: $owner, inputs: $i, created: $now,
         graph: ($p.nodes | map_values(walk(fill) | step_norm)), done: ($p.done // []),
         nodes: ($p.nodes | map_values({status: (if $hmerge == "off" and (.after_merge // false) == true then "skipped" else "waiting" end), retries: 0})),
         question: "", questions: [], history: ["\($now) lane created from pattern \($pattern) (\($from))"]}
        + (if $why != "" then {type_why: $why} else {} end) + (if $words != "" then {type_words: $words} else {} end)
        + (if $np != "" then {not_production: $np} else {} end)
        + (if $replaces != "" then {replaces: $replaces} else {} end)
        + (if $pbrief != "" then {brief: $pbrief} else {} end)
        + (if $adopted then {adopted: true} else {} end) + (if $baseline != null then {baseline: $baseline} else {} end)
        # a hotfix lane is never held in the merge queue (src/queue.sh)
        + (if $pattern == "hotfix" then {priority: "emergency"} else {} end)
        | (if $hmerge == "off" then .history += ["\($now) merge=off: the lane ends at the open pull request; \([.graph | to_entries[] | select(.value.after_merge == true) | .key] | join(", ")) skipped"] else . end)
        # the first state: planning when the first node is a plan node, else working; a monitor lane
        # watches from its start: monitoring (src/state.sh)
        | . + {state: (if monitor_lane then "monitoring" elif (.graph | keys_unsorted[0]) as $f | $f != null and isplan($f) then "planning" else "working" end),
               state_since: $now, state_reason: "lane created"}
        | if $queued == 1 then
              .state = "queued" | .state_reason = "lane queued: \($after)"
              | .queue = ({after: $after, since: $now}
                  + (if $qbrief != "" then {brief: $qbrief} else {} end)
                  + (if $base != "" then {base: $base} else {} end)
                  + (if $qpath != "" then {path: $qpath} else {} end))
              | .history += ["\($now) lane queued: starts when \($after)"]
          else . end
        | '"$DEFN_FILL_JQ" | write_yaml "$dir/$lane.yaml" || {
        [ -z "$gpreset" ] || bash "$HERE/session.sh" setting gate-policy clear --repo "$repo" --lane "$lane" --session "$gpsess" >/dev/null 2>&1
        exit 1 # write_yaml said why; no epic gets this lane
    }
    REFUSED=""
    unlock
    register_repo "$repo"
    printf 'LANE %s %s\n' "$lane" "$dir/$lane.yaml"
    [ -z "$replaces" ] || printf 'REPLACES %s %s\n' "$lane" "$replaces"
    # the start line: the type with its reason and the user's words
    printf 'TYPE %s %s\n' "$lane" "$(jq -rn --arg p "$pattern" --arg f "$pwhere" --arg y "$why" --arg w "$typewords" "$LANE_TYPE_JQ"' {pattern: $p, pattern_from: $f, type_why: $y, type_words: $w} | type_text')"
    if [ -n "$gpreset" ]; then printf 'GATE POLICY %s %s\n' "$lane" "$gpreset${gptext:+: $gptext}"
    else
        # a policy stored before for this name (a closed lane had it, or the user set it first) applies: say so
        gpold="$(gp_resolve "$(session_json "$gpsess")" "$(gp_root "$repo")" "" "$lane")"
        case "$gpold" in *$'\t'lane$'\t'*) printf 'GATE POLICY %s %s (set before for this name; session.sh setting gate-policy clear --repo DIR --lane %s removes it)\n' "$lane" "${gpold%%$'\t'*}" "$lane" ;; esac
    fi
    # warnings, never a stop, and only for a lane that was made: a caller shows the first line of a refusal
    [ -n "$why" ] || printf 'WARNING: NO REASON: no --why "<reason>" for lane type %s; the panel and the resume block show the type alone\n' "$pattern" >&2
    [ "$pattern" != fast ] || [ -n "$typewords" ] ||
        printf 'WARNING: FAST WITHOUT WORDS: fast is for when the user asks for it; pass --words "<the user'"'"'s words>", or use solo\n' >&2
    [ -z "$gate" ] || jq -e 'any(.nodes[]; (.gate // "") != "")' <<<"$pjson" >/dev/null ||
        printf 'WARNING: GATE UNUSED: %s has no gate node, so nothing runs the gate command: %s\n' "$pattern" "$gate" >&2
    # the lane's gate policy: a gate that looks as if it breaks it, and browser tests that nothing checks
    gp_gate_warning "$gpsess" "$repo" "$pattern" "$lane" "$(jq -r --arg gate "$gate" '[$gate, ((.nodes // {})[] | .gate // empty | strings | split("{gate}") | join($gate))]
        | map(select(. != "")) | unique | join("\n")' <<<"$pjson")"
    gp_unchecked "$gpsess" "$repo" "$pattern" "$lane"
    if [ -n "$epic_in" ]; then
        epic_lane_changed "$repo" "$lane" "" "$epic_in"
        printf 'EPIC %s %s · %s\n' "$lane" "$epic_in" "$EPIC_NAME"
    fi
    if [ "$epic_fit" -eq 1 ]; then
        printf 'EPIC CHOSEN %s: no --input epic; the idea shares %s with epic %s. Wrong: lane.sh set --lane %s --key epic --value <id|none>\n' \
            "$lane" "$EPIC_FIT_WHY" "$epic_in" "$lane"
    elif [ "$epic_fit" -eq 2 ]; then
        printf 'NO EPIC FIT %s: no --input epic, and no open epic clearly fits; ask the user or leave it in no epic (under AFK: leave it). To set one: lane.sh set --lane %s --key epic --value <id>\n%s\n' \
            "$lane" "$lane" "$EPICS_OPEN"
    fi ;;
show)
    need_lane
    if [ "$as_json" -eq 1 ]; then read_json "$file"; else
        cat "$file"
        # the model override, when one is set (a YAML comment: the output stays the lane's YAML)
        mtext="$(read_json "$file" | jq -r '(.inputs // {}) | [(if (.model // "") != "" then "lane \(.model)" else empty end),
            (to_entries[] | select((.key | startswith("model.")) and (.value // "") != "") | "\(.key | ltrimstr("model.")) \(.value)")] | join(" · ")')"
        [ -z "$mtext" ] || printf '# model override: %s\n' "$mtext"
    fi ;;
item)
    # read-only, no tick, no other script (references/start-item.md): is a NEEDS YOU item
    # still open? The lane file first (the lane's state, its questions and blocked nodes); a live ask
    # lives only in view.json (the asks the last tick saw), so --node/--agent and a lane with no
    # recorded reason read it too, as it is. --id N: that question; --node N --agent A [--gen G]: that
    # agent's live ask (of that generation); neither: the lane's reasons.
    iusage="lane.sh item --repo DIR --lane L [--id N | --node N --agent A [--gen G]]"
    [ -n "$lane" ] || usage "$iusage"
    case "$id" in '' | *[!0-9]*) [ -z "$id" ] || usage "$iusage" ;; esac
    { [ -n "$node" ] && [ -n "$agent" ]; } || { [ -z "$node" ] && [ -z "$agent" ] && [ -z "$gen" ]; } || usage "$iusage"
    [ -z "$id" ] || [ -z "$node" ] || usage "$iusage"
    file="$dir/$lane.yaml"
    [ -f "$file" ] || file="$dir/closed/$lane.yaml"
    [ -f "$file" ] || { printf 'STALE: lane %s is gone\n' "$lane"; exit 0; }
    # this lane's live asks in view.json ([] without one)
    asks="$(jq -c --arg l "$lane" '[.[]? | select(.lane == $l) | .asks // [] | .[]]' "$dir/view.json" 2>/dev/null)" || asks='[]'
    [ -n "$asks" ] || asks='[]'
    # and its agents that wait for the user in their pane: a refused action, a permission prompt, another dialog
    blocks="$(jq -c --arg l "$lane" '[.[]? | select(.lane == $l) | .blocks // [] | .[]]' "$dir/view.json" 2>/dev/null)" || blocks='[]'
    [ -n "$blocks" ] || blocks='[]'
    # a refused action is the engine's to handle (refused_step), never the user's
    blocks="$(jq -c 'map(select(.kind != "refused"))' <<<"$blocks" 2>/dev/null)" || blocks='[]'
    # an event that stayed unhandled after two reminders puts the lane under NEEDS YOU too (view.json manual)
    manual="$(jq -c --arg l "$lane" 'any(.[]?; .lane == $l and .manual == true)' "$dir/view.json" 2>/dev/null)" || manual=false
    read_json "$file" | jq -r --arg l "$lane" --arg id "$id" --arg node "$node" --arg agent "$agent" --arg gen "$gen" --argjson asks "$asks" --argjson blocks "$blocks" --argjson manual "${manual:-false}" \
        --argjson closed "$([ "$file" = "$dir/closed/$lane.yaml" ] && echo true || echo false)" "$STATE_JQ"'
        (.state // "working") as $st
        | if $closed or $st == "closed" then "STALE: lane \($l) is CLOSED"
          elif $st == "done" or $st == "merged" then "STALE: lane \($l) is \($st | ascii_upcase)"
          elif $node != "" then
              ([$asks[] | select(.node == $node and .agent == $agent)][0]) as $a
              | if $a == null then "STALE: \($node) (\($agent)) of \($l) asks nothing now"
                elif $gen != "" and ($a.gen // "") != $gen then "STALE: \($node) (\($agent)) of \($l) asks something else now (ask \($a.gen // "-"))"
                else "OPEN: \($node) (\($agent)) of \($l) asks (ask \($a.gen // "-"))" end
          elif $id != "" then
              ([(.questions // [])[] | select((.id | tostring) == $id)][0]) as $q
              | if $q == null then "STALE: question \($id) of \($l) is gone"
                elif $q.answer != null then "STALE: question \($id) of \($l) is \(if $q.withdrawn == true then "withdrawn" else "answered" end)"
                else "OPEN: question \($id) of \($l)" end
          else
              ([open_user_qs[] | .id | tostring]) as $qs
              | ([(.nodes // {}) | to_entries[] | select(.value.status == "blocked") | .key]) as $bl
              | if ($qs | length) > 0 then "OPEN: \($l) waits for the user (question\(if ($qs | length) > 1 then "s" else "" end) \($qs | join(", ")))"
                elif ($bl | length) > 0 then "OPEN: \($l) waits for the user (blocked: \($bl | join(", ")))"
                elif ($asks | length) > 0 then "OPEN: \($l) waits for the user (live ask\(if ($asks | length) > 1 then "s" else "" end): \([$asks[] | "\(.node) (\(.agent))"] | join(", ")))"
                elif ($blocks | length) > 0 then "OPEN: \($l) waits for the user (\([$blocks[] | "\(.kind): \(.node)"] | join(", "))); only the user acts, in the pane of the agent"
                elif $manual then "OPEN: \($l) has an event that nobody handled"
                else "STALE: \($l) has no open question, no blocked node and no live ask" end
          end' ;;
list)
    [ -d "$dir" ] || exit 0
    for f in "$dir"/*.yaml; do
        [ -f "$f" ] || continue
        st="$(lane_status "$f")"
        [ "$all" -eq 1 ] || [ "$st" != "closed" ] || continue
        printf '%s\t%s\t%s\n' "$(basename "$f" .yaml)" "$st" "$(read_json "$f" | jq -r "$LANE_TYPE_JQ lane_type")"
    done
    if [ "$all" -eq 1 ] && [ -d "$dir/closed" ]; then
        for f in "$dir"/closed/*.yaml; do
            [ -f "$f" ] && printf '%s\tclosed\t%s\n' "$(basename "$f" .yaml)" "$(read_json "$f" | jq -r "$LANE_TYPE_JQ lane_type")"
        done
    fi ;;
node)
    need_lane
    [ -n "$node" ] && [ -n "$status" ] || usage "lane.sh node --lane L --node N --status S ..."
    # a marked lane (data rules, phase 6): its RESULT ref and note go through the placeholders, so the
    # lane file, the view and the orchestrator get no raw text
    if [ -n "$(lane_data_tags)" ]; then
        [ -z "$ref" ] || ref="$(printf '%s' "$ref" | bash "$HERE/data-rules.sh" scrub)" || die "the scrub of the ref of a marked lane failed: nothing recorded" 1
        [ -z "$note" ] || note="$(printf '%s' "$note" | bash "$HERE/data-rules.sh" scrub)" || die "the scrub of the note of a marked lane failed: nothing recorded" 1
    fi
    case "$status" in waiting | running | done | failed | blocked | skipped) ;; *) die "--status must be waiting, running, done, failed, blocked or skipped" 2 ;; esac
    case "$result" in '' | pass | changes | fail | question) ;; *) die "--result must be pass, changes, fail or question" 2 ;; esac
    case "$exitc" in '' | *[!0-9]*) [ -z "$exitc" ] || die "--exit must be a number" 2 ;; esac
    yq -e ".graph | has(\"$node\")" "$file" >/dev/null 2>&1 || die "NO NODE: $node in lane $lane" 6
    # a merged lane may run a node again: that is re-opened work (references/rework.md). engine.sh records it
    # (.facts.rework) and the lane leaves merged for the state of that work, until a new own PR exists
    # one rule for an agent's fail: a failed node, which lane.sh retry and the tick's route take up
    # (a human node's fail is the user's no and stays done)
    if [ "$status" = "done" ] && [ "$result" = fail ] && yq -e ".graph[\"$node\"].agent != null" "$file" >/dev/null 2>&1; then
        status=failed
    fi
    # the lane's implementer opens the pull request: a pr node records it, so it needs its URL
    if [ "$status" = "done" ] && [ "$result" != fail ] && yq -e ".graph[\"$node\"] | has(\"pr\")" "$file" >/dev/null 2>&1; then
        [[ "$ref" =~ ^https?://[^[:space:]]+$ ]] || die "NO PR URL: pr node $node is done only with --ref <the URL of the pull request the lane's implementer opened>; without one, send the implementer back" 6
    fi
    # a post step is done with a pass only once its post of this run is verified and recorded
    if [ "$status" = "done" ] && [ "$result" != fail ] &&
        read_json "$file" | jq -e --arg n "$node" "$STATE_JQ"' post_of($n) != null and ((.nodes[$n].posted.run // "-") != (.nodes[$n].run // ""))' >/dev/null; then
        die "NOT POSTED: $node is done only after its post is verified: post-check.sh --lane $lane --node $node --review <id> --summary <file> --posting <file> (it records lane.sh posted)" 6
    fi
    # after the merge no node commits to or pushes the lane branch: an after_merge node's pass is
    # refused while the branch (local or origin) holds a commit beyond the merged PR head
    if [ "$status" = "done" ] && [ "$result" != fail ] && yq -e ".graph[\"$node\"].after_merge == true" "$file" >/dev/null 2>&1; then
        b="$(yq -r '.branch // ""' "$file")" mh="$(yq -r '.facts.pr.headRefOid // ""' "$file")"
        if [ -n "$b" ] && [ -n "$mh" ] && git -C "$repo" cat-file -e "$mh^{commit}" 2>/dev/null; then
            for ref_b in "refs/heads/$b" "refs/remotes/origin/$b"; do
                git -C "$repo" rev-parse --verify -q "$ref_b^{commit}" >/dev/null || continue
                k="$(git -C "$repo" rev-list --count "$ref_b" "^$mh")"
                [ "${k:-0}" -eq 0 ] || die "BRANCH MOVED AFTER MERGE: ${ref_b#refs/} has $k commit(s) beyond the merged head ${mh:0:12}; after the merge no node commits to or pushes the lane branch" 6
            done
        fi
    fi
    if [ "$status" != running ] && [ -n "$goal$why$brief$from" ]; then
        die "--goal, --why, --brief and --from go only with --status running" 2
    fi
    case "$why" in '' | follow-up | finding | user | rerun) ;; *) die "--why must be follow-up, finding, user or rerun" 2 ;; esac
    case "$by" in '' | user | merge | when | agent | blocked | setting) ;; *) die "--by must be user, merge, when, agent, blocked or setting" 2 ;; esac
    [ -z "$by" ] || [ "$status" = skipped ] || die "--by goes only with --status skipped" 2
    [ "$by" != user ] || [ -n "$text" ] || die "a skip by the user keeps the user's words: pass --text" 2
    case "$by" in agent | blocked | setting) [ -n "$text" ] || die "a skip by $by keeps the reason: pass --text" 2 ;; esac
    [ -z "$why" ] || [ -n "$goal" ] || die "--why goes only with --goal" 2
    # --run-id: the run id the brief was sent with (engine.sh start_node, report.sh). A node that is already
    # past the start of that run keeps its record: a report can come before the start records running
    if [ "$status" = running ] && [ -n "$nrun" ]; then
        IFS=$'\t' read -r x k < <(read_json "$file" | jq -r --arg n "$node" '.nodes[$n] | [(.status // "-"), (.run // "-")] | @tsv')
        if [ "$k" = "$nrun" ]; then case "$x" in waiting | starting) ;; *) printf 'RUN %s\n' "$nrun"; exit 0 ;; esac; fi
    fi
    [ -z "$goal" ] || goal_check --goal "$goal" 160
    [ -z "$brief" ] || goal_check --brief "$brief" 1024
    [ -z "$from" ] || goal_check --from "$from" 1024
    dflt="$(goal_default "$file" "$node")"
    sums="$(goal_sums "$file" "$ref" "$output" "$from")"
    last_id="$(read_json "$file" | jq '[(.goals // [])[].id] | max // 0')"
    node_head="$head"
    b="$(yq -r '.branch // ""' "$file")" bhead=""
    [ -z "$b" ] || bhead="$(git -C "$repo" rev-parse --verify -q "refs/heads/$b")" || bhead=""
    # nothing after a review starts while its round is not posted (src/state.sh post_blocked)
    if [ "$status" = running ]; then
        held="$(read_json "$file" | jq -r --arg n "$node" "$STATE_JQ"'. as $l | select(post_blocked($n)) | [held_reviews[] | (. as $r | "\($l | post_step_of($r)) posts the round of \($r)")] | join(", ")')"
        [ -z "$held" ] || die "POST FIRST: $held; $node starts after it is verified (post-check.sh) or skipped" 6
    fi
    # a review is of the head it started at (start_head, recorded at --status running): its done
    # record keeps that head, and another --head is refused
    shead="$(read_json "$file" | jq -r --arg n "$node" 'if ((.graph[$n].agent // "") | IN("reviewer", "pr-reviewer")) then .nodes[$n].start_head // "" else "" end')"
    if [ "$status" = "done" ] && [ -n "$shead" ]; then
        [ -z "$node_head" ] || [ "$node_head" = "$shead" ] ||
            die "HEAD MISMATCH: $node started at $shead, not $node_head; a review is of the head it started at: run it again for a new round" 6
        node_head="$shead"
    fi
    [ -n "$node_head" ] || [ "$status" != "done" ] || node_head="$bhead"
    # a report whose first line is "browser: <verdict> <n> screenshots" gives the node its summary (the panel)
    summary=""
    if [ -n "$ref" ] && [ -f "$ref" ]; then
        summary="$(head -c 256 "$ref" | head -1 | sed -nE 's/^browser: ((pass|fail|blocked|skipped)( [0-9]+ screenshots?)?)[[:space:]]*$/\1/p')"
    fi
    msg="$node $status${by:+ by $by}${result:+ $result}${exitc:+ EXIT=$exitc}${ref:+ $ref}${tab:+ tab $tab}${note:+ - $note}"
    update "$GOAL_JQ$ATTACH_JQ"'(.nodes[$n]) as $old
        | (if $s == "running" and ($old.status != "running" or ($old.run // "") == "" or ($a != "" and $a != ($old.agent // "")))
           then .nodes[$n] |= (.run = $run | del(.steps)) else . end)
        | (if $s == "running" then del(.disposed) else . end)
        # each start: the head it starts at, and its run count; a node that runs again after it was
        # over starts a new round of the lane (.round keys the threads file, engine.sh threads_inputs)
        | (if $s == "running" and $old.status != "running" then .nodes[$n].start_head = (if $given then $old.start.head // $bh else $bh end) | .nodes[$n].runs = (($old.runs // 0) + 1) else . end)
        | (if ($s | IN("running", "waiting")) and (($old.status // "") | IN("done", "failed", "skipped")) then .round = ((.round // 0) + 1) else . end)
        # the retry_post lane.sh retry kept is read once, by the brief of this start (engine.sh start_node)
        | (if $s == "running" then del(.nodes[$n].retry_post) else . end)
        # a done lane opens again for this run (src/state.sh reopen_run)
        | (if $s == "running" and .state == "done" and (.graph[$n].after_merge // false) != true then .run_after_done = {node: $n, at: $now} else . end)
        | (if $o != "" then .nodes[$n].output = $o else . end)
        | (if $s == "done" and $head != "" then .nodes[$n].head = $head else . end)
        | .nodes[$n].rev = (($old.rev // 0) + 1)
        | (if $sum != "" then .nodes[$n].summary = $sum elif $ref != "" then del(.nodes[$n].summary) else . end)
        # the start is over; .briefed: the engine sent the brief of this run itself (engine.sh brief_unsent)
        | (if $s != "waiting" then del(.nodes[$n].start) else . end)
        | (if $s != "running" then . elif $given then .nodes[$n].briefed = $now else del(.nodes[$n].briefed) end)
        # the lane has started (src/lanestart.sh)
        | (if $s != "waiting" then del(.lane_start) else . end)
        # a node that runs is past any trust dialog of its agent (engine.sh start_node, .trust)
        | .nodes[$n] |= ((if $s == "running" then del(.trust) else . end) | del(.by, .words) + {status: $s}
            + (if $r != "" then {result: $r} else {} end)
            + (if $ref != "" then {ref: $ref} else {} end)
            + (if $x != "" then {exit: ($x | tonumber)} else {} end)
            + (if $a != "" then {agent: $a} else {} end)
            + (if $s == "skipped" and $by != "" then {by: $by} + (if $words != "" then {words: $words} else {} end) else {} end))
        | (if $s == "done" and ($r | IN("", "pass")) and (.graph[$n] | .pr != null or .access == "write" or ((.agent // "") | test("implementer")))
           then .queued_at //= $now else . end)
        | if $t != "" then .nodes[$n] |= (.tab = $t | del(.tab_closed)) else . end
        # a PR URL in a result stays attached to the lane when a retry records another ref (lane.sh pr)
        | attach($ref)
        | node_goals($n; $old; {goal: $goal, why: $why, brief: $brief, from: $from, output: $o, result: $r, ref: $ref, exit: $x}; $dflt; $sums)' "$msg" \
        --arg goal "$goal" --arg why "$why" --arg brief "$brief" --arg from "$from" --argjson dflt "$dflt" --argjson sums "$sums" \
        --arg n "$node" --arg s "$status" --arg r "$result" --arg ref "$ref" --arg x "$exitc" --arg a "$agent" --arg t "$tab" --arg o "$output" --arg run "${nrun:-$(date +%s)-$$}" --argjson given "$([ -n "$nrun" ] && echo true || echo false)" --arg head "$node_head" --arg by "$by" --arg words "$text" --arg bh "$bhead" --arg sum "$summary"
    record_agents
    # an implementer's pass at a new head: each gate and review whose pass does not hold on it (the
    # rule of merge.sh, src/owndiff.sh stale_passes) goes back to waiting, and so does the post step of
    # such a review, so the lane is never landable on a check of an older head
    if [ "$status" = "done" ] && [ "$result" != fail ] && [ -n "$node_head" ] &&
        yq -e ".graph[\"$node\"] | .access == \"write\" or ((.agent // \"\") | test(\"implementer\"))" "$file" >/dev/null 2>&1; then
        lj="$(read_json "$file")"
        while IFS=$'\t' read -r sn skind; do
            [ -n "$sn" ] && [ "$sn" != "$node" ] && [ "$skind" != implementer ] || continue
            for x in "$sn" $(jq -r --arg r "$sn" "$STATE_JQ"'. as $l | .nodes | to_entries[] | select(.value.status == "done" and ($l | post_of(.key)) == $r) | .key' <<<"$lj"); do
                bash "$HERE/lane.sh" node --repo "$repo" --lane "$lane" --node "$x" --status waiting \
                    --note "rerun: its pass is on an older commit than the head ${node_head:0:7}, and the lane's own diff changed" >/dev/null
            done
        done <<<"$(stale_passes "$repo" "$lj" "$node_head" "$(lane_base "$repo" "$lj")")"
    fi
    # a goal this call opened from a default text that says nothing about the work
    n="$node" id="$last_id" yq -e '(.goals // [])[] | select(.node == strenv(n) and .id > env(id) and (.source == "pattern" or .source == "retry-default"))' "$file" >/dev/null 2>&1 &&
        printf 'NO GOAL %s: pass --goal\n' "$node" >&2
    # the kind the node's agent runs with: a definition's review counts only by its kind rule
    if [ "$status" = running ] && [ -n "$kind" ]; then
        update '.nodes[$n].kind = $k' "$node runs as $kind" --arg n "$node" --arg k "$kind"
    fi
    # an approval node that ended (done, skipped, failed): its waiting plan item (lane.sh plan) is
    # withdrawn; so is the question the engine recorded on a node
    case "$status" in done | skipped | failed)
        for q in $(read_json "$file" | jq -r --arg n "$node" '(.questions // [])[] | select(.answer == null and (.plan == true or (.engine // "") != "") and (.node // "") == $n) | .id'); do
            bash "$HERE/lane.sh" withdraw --repo "$repo" --lane "$lane" --id "$q" --reason "its node $node is $status" >/dev/null 2>&1 || true
        done ;;
    esac
    if [ "$status" = running ]; then
        printf 'RUN %s\n' "$(yq -r ".nodes[\"$node\"].run" "$file")"
        # where this node's agent lives, so its hooks and Herdr events find the node (src/panes.sh)
        a="$(yq -r ".nodes[\"$node\"].agent // \"\"" "$file")"
        if [ -n "$a" ] && herdr_bin; then
            p="$(hx agent get "$a" 2>/dev/null | jq -r '.result.agent.pane_id // ""' 2>/dev/null)"
            [ -z "$p" ] || pane_lane_set "$p" "$repo" "$lane" "$node" "$a"
            # the agent the node started is the lane's own, by its name and pane (engine.sh close and
            # dispose.sh release only owned entries); an adopted lane's agent is the user's
            if [ -n "$p" ] && [ "$(yq -r '.adopted // false' "$file")" != true ] &&
                ! A="$a" P="$p" yq -e '(.owned // [])[] | select(.kind == "agent" and .name == strenv(A) and .pane == strenv(P) and .status == "owned")' "$file" >/dev/null 2>&1; then
                update '.owned = ((.owned // []) + [{n: (([(.owned // [])[].n] | max // 0) + 1), kind: "agent", status: "owned", at: $now, name: $a, pane: $p}])' \
                    "own agent owned name=$a pane=$p" --arg a "$a" --arg p "$p"
            fi
        fi
    fi ;;
posted)
    need_lane
    [ -n "$node" ] && [ -n "$review" ] || usage "lane.sh posted --lane L --node N --review URL [--url URL]... [--head SHA] [--path SUMMARY]"
    [[ "$review" =~ ^https?://[^[:space:]]+$ ]] || die "--review must be the URL of the posted review" 2
    jq -e 'all(.[]; test("^https?://[^[:space:]]+$"))' >/dev/null <<<"$urls" || die "--url must be a URL" 2
    read_json "$file" | jq -e --arg n "$node" "$STATE_JQ"' post_of($n) != null' >/dev/null ||
        die "NOT A POST STEP: $node is no poster node that needs a reviewer node" 6
    update "$STATE_JQ"'({run: (.nodes[$n].run // ""), review: $rv, urls: $u, head: $h, pr: lane_pr, summary: $sm, at: $now}) as $p
        | .nodes[$n].posted = $p | .nodes[$n].posts = ((.nodes[$n].posts // []) + [$p])' \
        "$node posted $review ($(jq length <<<"$urls") more links)" --arg n "$node" --arg rv "$review" --argjson u "$urls" --arg h "$head" --arg sm "$path"
    printf 'POSTED %s %s %s\n' "$lane" "$node" "$review" ;;
step)
    need_lane
    [ -n "$node" ] && [ -n "$name" ] || usage "lane.sh step --lane L --node N --name S --result pass|fail [--ref X]"
    case "$result" in pass | fail) ;; *) die "--result must be pass or fail" 2 ;; esac
    yq -e ".graph | has(\"$node\")" "$file" >/dev/null 2>&1 || die "NO NODE: $node in lane $lane" 6
    update '.nodes[$n].steps = ((.nodes[$n].steps // []) + [{name: $s, result: $r, ref: $ref, at: $now}])' \
        "$node step $name $result${ref:+ $ref}" --arg n "$node" --arg s "$name" --arg r "$result" --arg ref "$ref" ;;
graph)
    # a task lane's written graph (references/steps.md): the survey's step nodes go between approve
    # and verify. Only step nodes, checked like a pattern; no fixed node's name; a browser step only
    # on a local URL. A graph whose steps (or verify, report) started is not replaced.
    need_lane
    [ -n "$gfile" ] || usage "lane.sh graph --lane L --file GRAPH.yaml"
    [ -f "$gfile" ] || die "NO FILE: --file $gfile" 2
    lj="$(read_json "$file")" || die "could not read lane $lane" 1
    jq -e '(.graph.approve.human // null) != null and (.graph.verify // null) != null' >/dev/null <<<"$lj" ||
        die "NOT A TASK GRAPH: lane $lane has no approve (human) and verify nodes to put steps between" 6
    gjson="$(yq -o=json '.' "$gfile" 2>/dev/null)" || gjson=""
    jq -e '(.nodes | type) == "object"' >/dev/null 2>&1 <<<"$gjson" || die "PROBLEM: $gfile is no YAML map with nodes" 6
    gpat="$(jq -c --slurpfile lf <(printf '%s' "$lj") '$lf[0] as $l | {when: "A task lane'"'"'s written graph.", inputs: (["idea"] + ($l.inputs // {} | keys) | unique), nodes: .nodes, done: ["report"]}' <<<"$gjson")"
    problems="$(jq -r --slurpfile lf <(printf '%s' "$lj") '$lf[0] as $l |
        ([$l.graph | to_entries[] | select(.value.written != true) | .key]) as $fixed
        | (.nodes | to_entries[] | .key as $n | .value
            | (if (type == "object" and (has("run") or has("preset"))) then empty else "node \($n): a written graph has only step nodes (run or preset)" end),
              (if ($fixed | index($n)) != null then "step \($n) has the name of a fixed node" else empty end),
              (if type == "object" and .run == "agent" and (.role // "") == "browser-validator"
                  and ([(.brief // "") | scan("https?://[^/\\s\"]+")] | any(test("^https?://(localhost|127\\.[0-9.]+|\\[::1\\])(:[0-9]+)?$") | not))
               then "step \($n): a browser step checks only a local URL (localhost, 127.0.0.1, ::1)" else empty end)),
        ('"$ROOT_PROBLEM_JQ"')' <<<"$gjson")"
    problems="$(printf '%s\n%s\n' "$problems" "$(pattern_problems "$gpat" "$repo")" | sed '/^$/d')"
    [ -z "$problems" ] || die "$(printf '%s\n' "$problems" | sed 's/^/PROBLEM: /')" 6
    started="$(jq -r '. as $l | [.graph | to_entries[] | select(.value.written == true or .key == "verify" or .key == "report") | .key
        | select(($l.nodes[.].status // "waiting") != "waiting") | "step \(.) is \($l.nodes[.].status)"][0] // ""' <<<"$lj")"
    [ -z "$started" ] || die "NOT REPLACED: $started; the written graph changes only before its steps start" 6
    count="$(jq '.nodes | length' <<<"$gjson")"
    update "$STEP_NORM_JQ"'
        ((.inputs // {}) + {idea: .idea, gate: (.gate // "")}) as $vals
        | def fill: if type == "string" then reduce ($vals | to_entries[]) as $e (.; gsub("\\{" + $e.key + "\\}"; ($e.value | tostring))) else . end;
        ([.graph | to_entries[] | select(.value.written == true) | .key]) as $old
        | [.graph | to_entries[] | select(.value.written != true)] as $fixed
        | ($fixed | map(.key) | index("approve")) as $ai
        | [$g.nodes | to_entries[] | .value |= (walk(fill) | step_norm | . + {written: true}
            | if ((.needs // []) | length) == 0 then .needs = ["approve"] else . end)] as $w
        | ($w | map(.key)) as $wk
        | [$wk[] | . as $k | select(all($w[]; ((.value.needs // []) | index($k)) == null))] as $sinks
        | .graph = ($fixed[0:($ai + 1)] + $w + $fixed[($ai + 1):] | from_entries)
        | .graph.verify.needs = (if ($sinks | length) > 0 then $sinks else ["approve"] end)
        # a verify fail runs the root step again (the one that needs only approve), not the first key of the file
        | ([$w[] | select(.value.needs == ["approve"]) | .key][0] // $wk[0]) as $root
        | (if ($wk | length) > 0 then .graph.verify.retry = {to: $root, on: "fail", max: 2} else del(.graph.verify.retry) end)
        | .nodes = ((.nodes | with_entries(select(.key as $k | $old | index($k) | not)))
            + ($wk | map({(.): {status: "waiting", retries: 0}}) | add // {}))' \
        "graph written: $count steps from $gfile" --argjson g "$gjson"
    printf 'GRAPH %s %s steps\n' "$lane" "$count" ;;

checked)
    # the check of a step node (references/steps.md), recorded for its run: pass lets the nodes that
    # need it start (ready.sh); fail fails the step, so its retry edge runs (engine.sh fail_route)
    need_lane
    [ -n "$node" ] || usage "lane.sh checked --lane L --node N --result pass|fail [--text WHAT]"
    case "$result" in pass | fail) ;; *) die "--result must be pass or fail" 2 ;; esac
    read_json "$file" | jq -e --arg n "$node" '.graph | has($n)' >/dev/null || die "NO NODE: $node in lane $lane" 6
    read_json "$file" | jq -e --arg n "$node" '(.graph[$n].check // null) != null' >/dev/null || die "NO CHECK: node $node has no check" 6
    read_json "$file" | jq -e --arg n "$node" '(.nodes[$n].status // "") == "done" and (.nodes[$n].result // "pass") == "pass"' >/dev/null ||
        die "NOT DONE: node $node is not done with pass; its check runs after it" 6
    update '.nodes[$n].check = {result: $r, text: $t, run: (.nodes[$n].run // ""), at: $now}
        | if $r == "fail" then .nodes[$n].status = "failed" | .nodes[$n].result = "fail" | .nodes[$n].rev = ((.nodes[$n].rev // 0) + 1) else . end' \
        "$node check $result${text:+: $text}" --arg n "$node" --arg r "$result" --arg t "$text"
    printf 'CHECKED %s %s %s\n' "$lane" "$node" "$result" ;;
reject)
    need_lane
    [ -n "$node" ] && [ -n "$ref" ] && [ -n "$text" ] || usage "lane.sh reject --lane L --node N --ref R --text WHY"
    yq -e ".graph | has(\"$node\")" "$file" >/dev/null 2>&1 || die "NO NODE: $node in lane $lane" 6
    update '.nodes[$n].rejected = ((.nodes[$n].rejected // []) + [{ref: $ref, why: $t, at: $now}])' \
        "$node claim rejected: $ref - $text" --arg n "$node" --arg ref "$ref" --arg t "$text" ;;
tab-closed)
    need_lane
    [ -n "$node" ] || usage "lane.sh tab-closed --lane L --node N"
    t="$(yq -r ".nodes[\"$node\"].tab // \"\"" "$file")"
    [ -n "$t" ] || die "NO TAB: node $node in lane $lane has no tab recorded" 6
    update '.nodes[$n].tab_closed = true' "$node tab $t closed" --arg n "$node" ;;
retry)
    need_lane
    [ -n "$node" ] || usage "lane.sh retry --lane L --node N"
    nstatus="$(yq -r ".nodes[\"$node\"].status // \"\"" "$file")" nresult="$(yq -r ".nodes[\"$node\"].result // \"\"" "$file")"
    # a failed node with no retry edge waits on the question the engine recorded
    if [ "$nstatus" = blocked ] && [ "$nresult" = fail ] && [ "$(yq -r ".graph[\"$node\"].retry // \"\"" "$file")" = "" ]; then
        die "NO RETRY: node $node has no retry edge; its question is open: decide it (send it back to its agent with the log)" 7
    fi
    [ "$nstatus" = failed ] || [ "$nresult" = changes ] || die "NOT FAILED: $node is $nstatus${nresult:+ ($nresult)}; only a failed node, or one that asks for changes, is retried" 6
    # a review round goes to the lane's pull request before its fixes start (references/reviews.md)
    # also a retry that would reset a review whose round is not posted (src/state.sh retry_held)
    pstep="$(read_json "$file" | jq -r --arg k "$node" "$STATE_JQ"'. as $l | retry_held($k) as $r | select($r != null) | "\($l | post_step_of($r)) posts this round of \($r)"')"
    [ -z "$pstep" ] || die "POST FIRST: $pstep to the pull request before the retry; run it, verify it (post-check.sh), record it, then retry" 6
    spec="$(yq -o=json ".graph[\"$node\"].retry // null" "$file")"
    [ "$spec" != "null" ] || die "NO RETRY: node $node has no retry edge; decide it: send it back to its agent with the log" 7
    # the edge is taken only for the result its on names (fail or changes); without on, for both
    on="$(printf '%s' "$spec" | jq -r '.on // ""')" got=changes
    [ "$nstatus" != failed ] || got=fail
    [ -z "$on" ] || [ "$on" = "$got" ] || die "NO RETRY: node $node has no retry edge for a $got (its edge is on: $on); decide it: send it back to its agent with the log" 7
    to="$(printf '%s' "$spec" | jq -r .to)" max="$(printf '%s' "$spec" | jq -r '.max // ""')"
    done_retries="$(yq -r ".nodes[\"$to\"].retries // 0" "$file")"
    # no default limit: only a max the pattern or lane set stops the retries (the retry clock asks)
    if [ -n "$max" ] && [ "$done_retries" -ge "$max" ]; then
        # one more try is a decision of the orchestrator (--text: the new approach), once
        if [ -z "$text" ] || jq -e --arg n "$node" '.nodes[$n].last_try == true' >/dev/null 2>&1 <<<"$(read_json "$file")"; then
            printf 'RETRY LIMIT %s: %s retried %s/%s times; decide (decide.sh add --class retry-limit): %s\n' "$lane" "$to" "$done_retries" "$max" \
                "$([ -z "$text" ] && echo "one more try with a fresh agent and a new approach (--text APPROACH), then end the lane with what works" || echo "the last try is used; end the lane with what works")"
            exit 7
        fi
        update '.nodes[$n].last_try = true' "$node: one more try after the limit: $text" --arg n "$node"
    fi
    # reset the target and everything downstream of it, keep the counters
    update "$STATE_JQ$GOAL_JQ"'
        .graph as $g
        | def down($s): [$s] + ([$g | to_entries[] | select((.value.needs // []) | index($s)) | .key] | map(down(.)) | add // []);
        (down($to) | unique) as $reset
        | retry_source($n) as $source
        | reduce $reset[] as $r (.; close_open($r; "reset"; $sums))
        | .nodes[$to].retry_from = $source
        # the round of a review with a post step: its verified post (the posted review, the summary,
        # the threads), or {} when the round was not posted; engine.sh start_node gives it to the agent
        | (. as $l | [$g | keys_unsorted[] | select(. as $p | $l | post_of($p) == $n)][0] // null) as $ps
        | (if $ps == null then del(.nodes[$to].retry_post)
           else .nodes[$to].retry_post = (if (.nodes[$ps].status // "") == "done" and (.nodes[$ps].posted.run // "") != ""
                   and .nodes[$ps].posted.run == (.nodes[$ps].run // "") then .nodes[$ps].posted + {step: $ps} else {step: $ps} end) end)
        | .nodes |= with_entries(if (.key | IN($reset[])) then .value.status = "waiting" | del(.value.result) | del(.value.exit)
            # a start that waits: the agent stays, its brief is written again; one that may have a brief is not reused
            | (if .value.start == null then . elif .value.start.step | IN("agent", "brief") then .value.start.step = "agent" else del(.value.start) end) else . end)
        | .nodes[$to].retries += 1
        | (if .state == "done" then .run_after_done = {node: $to, at: $now} else . end)
        | .round = ((.round // 0) + 1)' \
        "$node $([ "$got" = changes ] && echo "asked for changes" || echo failed), retry $to $((done_retries + 1))${max:+/$max}" --arg to "$to" --arg n "$node" --argjson sums "$(goal_sums "$file")"
    printf 'RETRY %s %s %s%s\n' "$lane" "$to" "$((done_retries + 1))" "${max:+/$max}" ;;
ask)
    need_lane
    [ -n "$text" ] || usage "lane.sh ask --lane L --text Q --person REASON [--node N]"
    # only what needs a person is a question for the user (src/person.sh); the rest is decided
    person_ok "$person" || { person_refusal >&2; exit 6; }
    case "$kind" in '' | agent | human | cleanup | merged-early | close | merge | advice | stuck | hold-release | failed | finding | proposal | ingest-error | data-request | lifecycle | start) ;; *) die "--kind must be agent, human, close, merge, advice, stuck, hold-release, failed, finding, proposal, ingest-error, data-request, lifecycle, start, cleanup or merged-early" 2 ;; esac
    # a finding (monitor.sh finding raise) is raised once: its --source (the finding id) names it for good;
    # an ingest proposal or fetch error (ingest.sh) is open once per --source (the item id, "fetch")
    # and the question of a queued lane whose start can never come (engine.sh start_never) once per start condition
    if [ "$kind" = finding ] || [ "$kind" = lifecycle ] || [ "$kind" = start ]; then
        [ -n "$source" ] || die "--kind $kind needs --source (the finding id; for lifecycle, the stage and what it asks; for start, the start condition)" 2
        had="$(read_json "$file" | jq -r --arg s "$source" '[(.questions // [])[] | select(.kind == "'"$kind"'" and .source == $s) | .id][0] // ""')"
        [ -z "$had" ] || { printf 'QUESTION %s (already raised)\n' "$had"; exit 0; }
    elif [ "$kind" = proposal ] || [ "$kind" = ingest-error ] || [ "$kind" = data-request ]; then
        [ -n "$source" ] || die "--kind $kind needs --source (the item id, fetch, or the data request id)" 2
        had="$(read_json "$file" | jq -r --arg k "$kind" --arg s "$source" '[(.questions // [])[] | select(.kind == $k and .source == $s and .answer == null) | .id][0] // ""')"
        [ -z "$had" ] || { printf 'QUESTION %s (already raised)\n' "$had"; exit 0; }
    fi
    # --by engine: the engine's own question on a node (engine.sh ask_user, fail_route): never a second
    # one while the node has an open question
    case "$by" in '' | engine) ;; *) die "--by goes with ask only as engine" 2 ;; esac
    if [ "$by" = engine ]; then
        [ -n "$node" ] || die "--by engine needs --node" 2
        had="$(read_json "$file" | jq -r --arg n "$node" '[(.questions // [])[] | select(.answer == null and (.node // "") == $n) | .id][0] // ""')"
        [ -z "$had" ] || { printf 'QUESTION %s (already raised)\n' "$had"; exit 0; }
    fi
    # --option: the answer options the panel may offer as buttons, one line each
    [ "$noptions" -le 6 ] || die "--option: at most 6 options" 2
    while IFS= read -r o; do
        [ -n "$o" ] || continue
        case "$o" in *[[:cntrl:]]*) die "--option must be one line of text without control characters" 2 ;; -*) die "--option must not start with -: $o" 2 ;; esac
        [ "${#o}" -le 40 ] || die "--option: at most 40 characters: $o" 2
    done < <(jq -r '.[] | gsub("\n"; "\u0001")' <<<"$options")
    jq -e 'all(.[]; length > 0)' <<<"$options" >/dev/null || die "--option must not be empty" 2
    # --ref: the file the question is about, kept as an absolute path
    qref=""
    if [ -n "$ref" ]; then
        ! looks_secret "$ref" || die "SECRET: that looks like a token, key or password; it is never stored" 2
        qref="$ref"
        if [ -e "$ref" ] && [[ "$ref" != /* ]]; then qref="$(cd "$(dirname "$ref")" && pwd)/$(basename "$ref")"; fi
    fi
    # --file: the files and folders the question is about (src/files.sh), each one there now
    fj='[]'
    [ "${#qfiles[@]}" -le "$FILES_MAX" ] || die "--file: at most $FILES_MAX files; give their folder" 2
    for o in ${qfiles[@]+"${qfiles[@]}"}; do
        ! looks_secret "$o" || die "SECRET: that looks like a token, key or password; it is never stored" 2
        one="$(file_ref "$o" 2>&1)" || die "--file: $(head -1 <<<"$one")" 2
        fj="$(jq -c --argjson f "$one" '. + [$f]' <<<"$fj")"
    done
    # --purpose plan-approval: the one approval question of a plan approval node (state.sh plan_approval_node)
    if [ -n "$purpose" ]; then
        [ "$purpose" = plan-approval ] || die "--purpose must be plan-approval" 2
        [ "$kind" = human ] || die "--purpose plan-approval needs --kind human" 2
        # --plan-wait (lane.sh plan): a waiting plan, with or without its approval node, Markdown or HTML
        if [ "$planwait" -eq 0 ] || [ -n "$node" ]; then
            [ -n "$node" ] || die "--purpose plan-approval needs --node (the approval node)" 2
            read_json "$file" | jq -e --arg n "$node" "$STATE_JQ"' plan_approval_node($n)' >/dev/null ||
                die "--purpose plan-approval: $node is not a plan approval node (a human node that needs a plan node, directly or not)" 2
        fi
        [ -n "$ref" ] || die "--purpose plan-approval needs --ref (the plan's Markdown file)" 2
        [ -f "$qref" ] || die "--purpose plan-approval: --ref $ref is not a regular file" 2
        case "$qref" in *.md) ;; *.html) [ "$planwait" -eq 1 ] || die "--purpose plan-approval: --ref $ref is not a .md file" 2 ;; *) die "--purpose plan-approval: --ref $ref is not a .md file" 2 ;; esac
        had="$(read_json "$file" | jq -r --arg n "$node" '[(.questions // [])[] | select(.answer == null and .node == $n and .purpose == "plan-approval") | .id][0] // ""')"
        # the lane's own plan item on that node (lane.sh plan, the engine): the orchestrator's question takes
        # it over in place, same id, with its own title, text, plan file and options
        if [ -n "$had" ] && [ "$planwait" -eq 0 ] && read_json "$file" | jq -e --arg i "$had" '.questions[] | select((.id | tostring) == $i) | .plan == true' >/dev/null; then
            ! looks_secret "$text$title" || die "SECRET: that looks like a token, key or password; it is never stored" 2
            update '(.questions[] | select((.id | tostring) == $i)) |= (del(.plan) | .text = $q | .ref = $qr | .options = $op
                | (if ($fj | length) > 0 then .files = $fj else . end)
                | if $ti != "" then .title = $ti else del(.title) end)' "question $had taken over by the approval question of $node" \
                --arg i "$had" --arg q "$text" --arg qr "$qref" --arg ti "$title" --argjson op "$options" --argjson fj "$fj"
            printf 'QUESTION %s\n' "$had"; exit 0
        fi
        [ -z "$had" ] || die "--purpose plan-approval: $node already has the open approval question $had; answer or withdraw it first (question $had)" 2
    fi
    # an agent whose client has no hooks: its Herdr state now, so the engine sees that it works again
    # after the user answered in its tab (engine.sh tab_answers)
    aseq=""
    case "$kind" in '' | agent | human)
        qagent="$(read_json "$file" | jq -r --arg n "$node" '.nodes[$n].agent // ""')"
        [ -z "$qagent" ] || ! herdr_bin || aseq="$(hx agent list 2>/dev/null | jq -r --arg a "$qagent" '[.result.agents[]?
            | select(.name == $a and ((.agent // "") | IN("claude", "codex", "opencode") | not)) | .state_change_seq // empty][0] // ""' 2>/dev/null)" ;;
    esac
    # one lock from the search for an open question to the write: equal asks at the same moment are one item
    lock "$repo"
    # the open question the engine recorded on this node, or its plan item: this ask replaces its text
    # in place (same id), never a second entry
    over="" again=false
    case "$kind" in '' | agent | human | failed)
        [ -z "$node" ] || over="$(read_json "$file" | jq -r --arg n "$node" '[(.questions // [])[]
            | select(.answer == null and (.node // "") == $n and ((.engine // "") != "" or .plan == true)) | .id][0] // ""')" ;;
    esac
    [ -z "$over" ] || ! looks_secret "$text$title" || die "SECRET: that looks like a token, key or password; it is never stored" 2
    # a marked lane (data rules, phase 6): the text of an agent's, a human node's or a failure's question
    # goes to <lane folder>/protected/questions/<lane>-<id>.md (700/600); the lane file, the view, NEEDS
    # YOU and the orchestrator get only who asks and where to read it
    qprot=false
    qtags="$(lane_data_tags)"
    if [ -n "$qtags" ]; then case "$kind" in '' | agent | human | failed)
        qdir="$(dirname "$file")/protected/questions"
        qbody="$(printf '%s%s' "${title:+$title$'\n\n'}" "$text")"
        # the same question again: the text of an open one is only in its protected file
        if [ -z "$over" ]; then
            for o in $(read_json "$file" | jq -r --arg n "$node" --arg p "$person" --arg k "$kind" --arg s "$source" '(.questions // [])[]
                | select(.answer == null and .protected == true and (.node // "") == $n and .person == $p and (.kind // "") == $k and (.source // "") == $s) | .id'); do
                [ "$(tail -n +3 "$qdir/$lane-$o.md" 2>/dev/null)" = "$qbody" ] || continue
                # a node that ran again meanwhile waits again, with the same question
                if [ -z "$node" ] || [ "$(NODE="$node" yq -r '.nodes[strenv(NODE)].status // ""' "$file")" = blocked ]; then printf 'QUESTION %s (already raised)\n' "$o"; exit 0; fi
                over="$o" again=true; break
            done
        fi
        qnext="${over:-$(read_json "$file" | jq -r '([(.questions // [])[].id] | max // 0) + 1')}"
        qf="$qdir/$lane-$qnext.md"
        (umask 077 && mkdir -p "$qdir" && chmod 700 "$(dirname "$qdir")" "$qdir" &&
            printf '# Question %s of lane %s%s\n\n%s\n' "$qnext" "$lane" "${node:+, node $node}" "$qbody" >"$qf.$$.tmp" &&
            mv -f "$qf.$$.tmp" "$qf") || { rm -f "$qf.$$.tmp"; die "the protected question file could not be written: nothing raised" 1; }
        qpane="$(read_json "$file" | jq -r --arg n "$node" '. as $l | (($l.nodes // {})[$n].agent // "") as $a
            | [(.owned // [])[] | select(.kind == "agent" and .status == "owned" and ($a == "" or .name == $a)) | .pane // empty][0] // ""')"
        text="${node:-the lane} asks a question (protected: $qtags). Open ${qpane:+pane $qpane}${qpane:-its pane} to read and answer it, or read the protected file on an allowed profile."
        title="" qref="$qf" options="[]" fj="[]" qprot=true ;;
    esac; fi
    # the same question of an agent or of the orchestrator again, still open: one item, one number. With other options,
    # files or another --ref these replace the old ones; a node that ran again meanwhile waits again
    if [ -z "$over" ] && [ "$qprot" = false ]; then case "$kind" in '' | agent | human | failed)
        had="$(read_json "$file" | jq -r --arg n "$node" --arg p "$person" --arg k "$kind" --arg s "$source" --arg t "$title" --arg q "$text" --arg r "$qref" --argjson o "$options" --argjson f "$fj" '(.nodes[$n].status // "") as $st | [(.questions // [])[]
            | select(.answer == null and (.node // "") == $n and .person == $p and (.kind // "") == $k and (.source // "") == $s and (.title // "") == $t and .text == $q)
            | "\(.id) \(($n == "" or $st == "blocked") and ($o == [] or $o == .options) and ($f == [] or $f == .files) and ($r == "" or $r == .ref))"][0] // ""')"
        case "$had" in
            *" true") printf 'QUESTION %s (already raised)\n' "${had% *}"; exit 0 ;;
            *" false") over="${had% *}" again=true ;;
        esac ;;
    esac; fi
    # an older release wrote a digest line in place of this question: it goes once the question is there
    line_over() { person_line_over "$person" "$(lane_session "" "$(read_json "$file" | jq -r '.owner // ""')")" "$lane" "$repo" "${title:-${text%%$'\n'*}}"; }
    # a human node's own question opens its goal; an agent's question or a retry limit opens none
    hgoal=null
    if [ "$kind" = human ] && [ -n "$node" ] && [ -n "$(NODE="$node" yq -r '.graph[strenv(NODE)].human // ""' "$file")" ]; then
        shown="$text"
        ! looks_secret "$shown" || shown="A question (text not shown)"
        hgoal="$(printf '%s' "$shown" | jq -Rsc "$GOAL_CLEAN_JQ"' {text: clean, source: "default"}')"
    fi
    if [ -n "$over" ]; then
        update_locked "$QJQ"' (.questions[] | select((.id | tostring) == $i)) |= ((.plan == true) as $item | .text = $q
            | .person = $per | (if $qo then del(.held) else . end)
            | (if $ti != "" then .title = $ti else . end)
            | (if $pu != "" then .purpose = $pu else . end)
            | (if $src != "" then .source = $src else . end)
            | (if $qr != "" and ($item | not) then .ref = $qr else . end)
            | (if ($op | length) > 0 then .options = $op else . end)
            | (if ($fj | length) > 0 then .files = $fj else . end)
            | (if $qp then .protected = true | del(.title) else . end)
            | (if $ag and $aseq != "" then .agent_seq = $aseq else . end)
            | (if $pw then .plan = true else . end))
            | (if $ag and $n != "" then .nodes[$n].status = "blocked" else . end) | sync
            # the open goal of the human node has the new text too
            | if $h == null or (.goals // null) == null then . else (.goals[] | select(.node == $n and .ended == null and .source == "default") | .text) = $h.text end' "question $over from $node, its text replaced: ${text%%$'\n'*}" \
            --arg per "$person" --argjson qo "$qopened" --argjson ag "$again" --arg aseq "$aseq" --arg i "$over" --arg n "$node" --argjson h "$hgoal" --arg q "$text" --arg src "$source" --arg ti "$title" --arg pu "$purpose" --arg qr "$qref" --argjson op "$options" --argjson fj "$fj" --argjson qp "$qprot" --argjson pw "$([ "$planwait" -eq 1 ] && echo true || echo false)"
        unlock
        line_over
        printf 'QUESTION %s\n' "$over"; exit 0
    fi
    update_locked "$QJQ$GOAL_JQ"' addq($q; $n; $k; $src; $now)
        | .questions[-1].person = $per
        | (if $ti != "" then .questions[-1].title = $ti else . end)
        # .engine: the first line of a question the engine recorded, as its tick names it; .round: the round
        # of the lane a person was asked in, so an answer counts for that run of the node only
        | (if $en != "" then .questions[-1].engine = $en else . end)
        | (if $aseq != "" then .questions[-1].agent_seq = $aseq else . end)
        | (if $k == "human" and $n != "" then .questions[-1].round = (.round // 0) else . end)
        | (if $pu != "" then .questions[-1].purpose = $pu else . end)
        | (if $qr != "" then .questions[-1].ref = $qr else . end)
        | (if ($op | length) > 0 then .questions[-1].options = $op else . end)
        | (if ($fj | length) > 0 then .questions[-1].files = $fj else . end)
        | (if $qp then .questions[-1].protected = true else . end)
        | (if $pw then .questions[-1].plan = true else . end)
        # .held: a step of the user that came up under AFK; its window opens when the user is back (engine.sh step_open)
        | (if $qh then .questions[-1].held = true else . end)
        | if $h == null or open_at($n) != null then .
          else add_goal($n; {why: why_of($n; ""; false), started: $now}; $h; $sums) end' "question${node:+ from $node}: ${text%%$'\n'*}" \
        --arg per "$person" --arg aseq "$aseq" --arg q "$text" --arg n "$node" --arg k "$kind" --arg src "$source" --arg ti "$title" --arg en "$([ "$by" != engine ] || printf '%s' "${text%%$'\n'*}")" --arg pu "$purpose" --arg qr "$qref" --argjson op "$options" --argjson fj "$fj" --argjson qp "$qprot" --argjson pw "$([ "$planwait" -eq 1 ] && echo true || echo false)" --argjson qh "$qheld" --argjson h "$hgoal" --argjson sums "$(goal_sums "$file")"
    had="$(yq -r '[.questions[].id] | max' "$file")"
    unlock
    line_over
    printf 'QUESTION %s\n' "$had" ;;
plan)
    # a plan that waits for the user's decision: the plan approval question with its own options (header)
    need_lane
    case "$(read_json "$file" | jq -r '.state // ""')" in merged | done) die "NOT WAITING: lane $lane is $(read_json "$file" | jq -r '.state'); no plan waits there" 6 ;; esac
    plan_open() { read_json "$file" | jq -r '[(.questions // [])[] | select(.answer == null and .purpose == "plan-approval")] | .[] | .id'; }
    plan_drop() { # why: withdraw every open plan item; prints how many
        local q n=0
        for q in $(plan_open); do
            bash "$HERE/lane.sh" withdraw --repo "$repo" --lane "$lane" --id "$q" --reason "$1" >/dev/null 2>&1 && n=$((n + 1))
        done
        printf '%s' "$n"
    }
    if [ "$pwithdraw" -eq 1 ]; then printf 'PLAN %s withdrawn %s\n' "$lane" "$(plan_drop "plan withdrawn")"; exit 0; fi
    [ -n "$ref" ] || usage "lane.sh plan --lane L --ref PLAN.md|PLAN.html [--node N] [--text CHANGED] | --withdraw"
    ! looks_secret "$ref$text" || die "SECRET: that looks like a token, key or password; it is never stored" 2
    [ -f "$ref" ] || die "NO PLAN FILE: $ref is not a regular file" 2
    pref="$(cd "$(dirname "$ref")" && pwd)/$(basename "$ref")"
    case "$pref" in
    *.md) phtml="$(bash "$HERE/plan-view.sh" render-file --kind plan --file "$pref" 2>&1)" || die "the HTML view could not be rendered: $(tail -1 <<<"$phtml")" 1 ;;
    *.html) phtml="$pref" ;;
    *) die "NOT A PLAN: $ref is no .md or .html file" 2 ;;
    esac
    pbase="$(basename "$pref")"
    # its revision: the file's -r<N>, else one more than the lane's earlier plans
    prev="$(sed -n 's/.*-r\([0-9][0-9]*\)\.[a-z]*$/\1/p' <<<"$pbase")"
    [ -n "$prev" ] || prev="$(read_json "$file" | jq -r '[(.questions // [])[] | select(.plan == true)] | length + 1')"
    # the changed-since note: --text, else the plan's own "## Changes since revision <n>" lines
    pnote=""
    if [ -n "$text" ]; then pnote="Changed since: $text"
    elif [ "${pref##*.}" = md ]; then
        pfrom="$(sed -n 's/^## Changes since revision \([0-9][0-9]*\).*/\1/p' "$pref" | head -1)"
        plines="$(awk '/^## / { on = ($0 ~ /^## Changes since revision/); next } on && NF' "$pref" | sed 's/^[-*] *//' | paste -sd ';' - | sed 's/;/; /g')"
        [ -z "$plines" ] || pnote="Changed since revision ${pfrom:-?}: $plines"
    fi
    # the user reserved the plans (a standing answer with --limit plan-approval): their limit holds the plan, with no flag
    psess="$(lane_session "" "$(read_json "$file" | jq -r '.owner // ""')")"
    person_ok "$person" || [ -z "$(person_limit "$(session_json "$psess")" "$repo" "$lane" plan-approval)" ] || person=limit
    ptitle="Plan r$prev waits for you: $pbase"
    ptext="Plan $pbase (revision $prev) waits for your decision: approve, decline, steer or fix."
    [ -z "$pnote" ] || ptext="$ptext"$'\n'"$pnote"
    ptext="$ptext"$'\n'"Open: file://$phtml"
    plan_show() { # auto-open-plans on (session, repository or lane; never while AFK is on): its HTML opens in the
        # browser once per plan revision (.plans_opened keeps "<file>#r<N>"), also when the orchestrator decides the plan
        pkey="$pref#r$prev"
        case "$(toggle_state autoopenplans "$psess" "$repo" "$lane")" in
        "on "*)
            if [ "$(afk_json "$psess" | jq -r '.state')" = on ]; then echo "NOT OPENED: AFK is on (auto-open-plans waits for you)"
            elif read_json "$file" | jq -e --arg k "$pkey" '(.plans_opened // []) | index($k) != null' >/dev/null; then :
            elif open_in_browser "$phtml"; then
                update '.plans_opened = ((.plans_opened // []) + [$k])[-50:]' "plan opened in the browser: $pbase r$prev" --arg k "$pkey"
                printf 'OPENED %s\n' "$phtml"
            else echo "NOT OPENED: ${OPEN_WHY:-no browser opener}"; fi ;;
        esac
    }
    # no reason of the list (a limit: the user reserved it): the orchestrator decides the plan, nobody is asked
    if ! person_ok "$person"; then plan_show; printf 'PLAN %s decide revision %s: %s; after its review, take it to the build and record it (decide.sh add --class plan-approval)\n' "$lane" "$prev" "$phtml"; exit 0; fi
    # the same plan again: nothing changes
    had="$(read_json "$file" | jq -r --arg r "$pref" --arg t "$ptext" '[(.questions // [])[] | select(.answer == null and .purpose == "plan-approval" and .ref == $r and .text == $t) | .id][0] // ""')"
    if [ -n "$had" ]; then printf 'PLAN %s question %s revision %s (already open)\n' "$lane" "$had" "$prev"; exit 0; fi
    plan_drop "replaced by revision $prev" >/dev/null
    out="$(bash "$HERE/lane.sh" ask --repo "$repo" --lane "$lane" --kind human --purpose plan-approval --plan-wait --person "$person" ${node:+--node "$node"} \
        --ref "$pref" --title "$ptitle" --text "$ptext" --option approve --option decline --option steer --option fix 2>&1)" ||
        die "the plan could not be recorded: $(tail -1 <<<"$out")" 1
    plan_show
    printf 'PLAN %s question %s revision %s\n' "$lane" "$(sed -n 's/^QUESTION \([0-9]*\).*/\1/p' <<<"$out" | tail -1)" "$prev" ;;
asked)
    need_lane
    case "$id" in '' | *[!0-9]*) usage "lane.sh asked --lane L --id N" ;; esac
    open_ids="$(read_json "$file" | jq -r "$QJQ"' migrate | openq | map(.id | tostring) | join(" ")')"
    case " $open_ids " in *" $id "*) ;; *) die "NO QUESTION: $id is not open in lane $lane" 6 ;; esac
    update "$QJQ"' migrate | (.questions[] | select(.id == ($i | tonumber))).asked_at = $now' "question $id put to the user" --arg i "$id" ;;
answer)
    need_lane
    [ -n "$text" ] || usage "lane.sh answer --lane L [--id N] [--by user|orchestrator] --text A"
    # who answered, for the panel's stats (src/view.sh answer_stats): the user, unless the orchestrator decided it
    case "$by" in '' | user | orchestrator) ;; afk) by=orchestrator ;; *) die "--by must be user or orchestrator" 2 ;; esac
    # a marked lane's question, a data request and a merge are never answered by the orchestrator
    [ "$by" != orchestrator ] || [ -z "$(lane_data_tags)" ] || die "NEEDS A PERSON (secret): lane $lane has a data mark; only the user answers its questions" 6
    pick_question
    # a data request (data-rules.sh request) is decided only by the user, through data-rules.sh allow or
    # deny: never by the orchestrator, never a plain answer that would start nothing
    qkind="$(read_json "$file" | jq -r --arg i "$id" '[(.questions // [])[] | select((.id | tostring) == $i) | .kind // ""][0] // ""')"
    if [ "$qkind" = data-request ]; then
        [ "$by" != orchestrator ] || die "NEEDS A PERSON (secret): only the user decides a data request" 6
        [ "${HERDR_GRAPH_DATA_DECIDE:-}" = 1 ] ||
            die "DATA REQUEST: question $id is a data request; decide it with the user's words: data-rules.sh allow|deny --lane $lane --id <request id> --words \"<their words>\"" 6
    fi
    # the merge question of a done lane (engine.sh): only the user answers it, and a plain "merge it" or yes
    # merges (merge.sh run --words, which answers the question itself). Any other answer keeps the lane
    if [ "$qkind" = merge ]; then
        [ "$by" != orchestrator ] || die "NOT ANSWERED: the merge follows auto-merge; recorded as ready to merge" 6
        if jq -Rse 'ascii_downcase | gsub("[\\s,.!]+"; " ") | gsub("^ | $"; "")
            | test("^(yes|y|ok|okay|sure|((yes|ok|okay|sure|please) )*merge( it| this| the pr| the pull request)?( now| please)*)$")' >/dev/null <<<"$text"; then
            exec bash "$HERE/merge.sh" run --repo "$repo" --lane "$lane" --words "$text"
        fi
        printf 'KEPT %s: not a plain "merge it", so nothing merges; to merge later: merge.sh run --lane %s --words "<the user'"'"'s words>"\n' "$lane" "$lane"
    fi
    # a question held by one of the 5 reasons (src/person.sh question_person, an older one by its node): only the user
    if [ "$by" = orchestrator ]; then
        psess="$(lane_session "" "$(read_json "$file" | jq -r '.owner // ""')")"
        why="$(read_json "$file" | jq -r --arg i "$id" --argjson lim "$(person_limits "$psess" "$repo" "$lane")" "$STATE_JQ$HUMAN_JQ$PERSON_JQ"'. as $l
            | [(.questions // [])[] | select((.id | tostring) == $i)][0] // {} | . as $q | $l | question_person($q; $lim)')" || die "could not read question $id of lane $lane"
        ! person_ok "$why" || die "NEEDS A PERSON ($why): only the user answers question $id" 6
    fi
    settle_question "$text" "answer${by:+ by $by}: $text" "$(jq -cn --arg b "${by:-user}" '{answered_by: $b}')" ;;
tab-answer)
    need_lane
    [ -n "$node" ] || usage "lane.sh tab-answer --lane L --node N [--until TIME] [--text A] [--live]"
    text="$(printf '%s' "$text" | jq -Rrs 'gsub("[[:space:][:cntrl:]]+"; " ") | ltrimstr(" ") | rtrimstr(" ")')"
    if [ -n "$text" ] && { [ -n "$(lane_data_tags)" ] || looks_secret "$text"; }; then text="(text not kept)"; fi
    text="$(printf '%s' "$text" | jq -Rrs 'if length > 200 then .[0:199] + "…" else . end')"
    text="answered in the agent's tab${text:+: $text}"
    ids="$(read_json "$file" | jq -r --arg n "$node" --arg u "${huntil:-$(now)}" '
        select(.graph[$n].human == null and ((.graph[$n].run // "agent") == "agent"))
        | (.questions // [])[] | select(.answer == null and .node == $n and ((.kind // "") | IN("", "agent", "human"))
            and .purpose == null and .plan != true and (.engine // "") == "" and .at <= $u) | .id')"
    out="$(read_json "$file" | jq -r --arg n "$node" '.nodes[$n].output // ""')"
    for id in $ids; do settle_question "$text" "answer: $text" '{"answered_by": "user", "answered_in": "tab"}'; done
    [ -n "$ids" ] || [ "$live_ask" -eq 0 ] || update '.' "note: $text ($node)"
    # its result file still says question: without this the answered ask comes back at the end of the turn
    if [ -n "$out" ] && jq -e '.result == "question"' "$out.result.json" >/dev/null 2>&1; then mv -f "$out.result.json" "$out.result.json.answered"; fi ;;
withdraw)
    need_lane
    if [ -n "$id" ]; then
        # one question of any kind, by id: the panel's [x] (never a yes; its nodes go on as after an answer)
        [ -n "$reason" ] || usage "lane.sh withdraw --lane L --id N --reason WHY"
        ! looks_secret "$reason" || die "SECRET: that looks like a token, key or password; it is never stored" 2
        pick_question
        settle_question "(withdrawn)" "question $id withdrawn: $reason" "$(jq -cn --arg r "$reason" '{withdrawn: true, withdrawn_reason: $r}')"
        # a withdrawn data request is closed with it: nothing is fetched
        wsrc="$(read_json "$file" | jq -r --arg i "$id" '[(.questions // [])[] | select((.id | tostring) == $i and .kind == "data-request") | .source][0] // ""')"
        [ -z "$wsrc" ] || update '(.data_requests // []) |= map(if .id == $s and .state == "asked" then .state = "withdrawn" | .decided_at = $now else . end)' \
            "data request $wsrc withdrawn with question $id" --arg s "$wsrc"
        exit 0
    fi
    case "$kind" in cleanup | merged-early | advice | stuck) ;; *) die "--kind must be cleanup, merged-early, advice or stuck" 2 ;; esac
    # with --text, only the questions of that kind whose text holds it
    # a question written before questions had kinds: a cleanup one by its first word
    # nothing open of that kind: no write and no history line (the tick calls this every round)
    read_json "$file" | jq -e --arg k "$kind" --arg t "$text" 'def is($k): (.kind == $k or ($k == "cleanup" and .kind == null and ((.text // "") | startswith("Cleanup ")))) and ($t == "" or ((.text // "") | contains($t)));
        any((.questions // [])[]; .answer == null and is($k))' >/dev/null 2>&1 || exit 0
    update "$QJQ"' def is($k): (.kind == $k or ($k == "cleanup" and .kind == null and (.text | startswith("Cleanup ")))) and ($t == "" or (.text | contains($t)));
        migrate | (.questions[] | select(.answer == null and is($k))) |= (.answer = "(withdrawn)" | .withdrawn = true | .answered_at = $now) | sync' \
        "$kind question withdrawn" --arg k "$kind" --arg t "$text" ;;
offer)
    need_lane
    [ -n "$head" ] && [ -n "$path" ] || usage "lane.sh offer --lane L --ref PR-URL --head SHA --path DIR"
    update '.cleanup_offer = {pr: $ref, head: $h, path: $p, at: $now}' "cleanup offer: ${ref:-no pull request} ${head:0:7} $path" \
        --arg ref "$ref" --arg h "$head" --arg p "$path" ;;
dismiss)
    need_lane
    [ -n "$ref" ] || usage "lane.sh dismiss --lane L --reason pr-merged --ref PR-URL (--text WHY | --undo)"
    if [ "$undo" -eq 1 ]; then
        update '.dismissed = [(.dismissed // [])[] | select(.ref != $ref)]' "dismissal undone: $ref" --arg ref "$ref"
    else
        [ "$reason" = pr-merged ] && [ -n "$text" ] || usage "lane.sh dismiss --lane L --reason pr-merged --ref PR-URL --text WHY"
        update '.dismissed = ((.dismissed // []) + [{reason: $r, ref: $ref, why: $t, at: $now}])' "dismissed $reason $ref: $text" \
            --arg r "$reason" --arg ref "$ref" --arg t "$text"
    fi ;;
note)
    need_lane
    [ -n "$text" ] || usage "lane.sh note --lane L --text T [--node N] [--ref X] [--goal G]"
    { ! looks_secret "$text" && ! looks_secret "$ref"; } || die "SECRET: that looks like a token, key or password; it is never stored" 2
    [ -z "$node" ] || yq -e ".graph | has(\"$node\")" "$file" >/dev/null 2>&1 || die "NO NODE: $node in lane $lane" 6
    if [ -n "$goal" ]; then
        # a follow-up that changes a running node's scope: its open goal is replaced (why follow-up, the
        # note's --ref as its brief), so the panel's goal line and the node's brief follow the new scope
        [ -n "$node" ] || die "--goal needs --node: the follow-up's node" 2
        ! looks_secret "$goal" || die "SECRET: that looks like a token, key or password; it is never stored" 2
        st="$(NODE="$node" yq -r '.nodes[strenv(NODE)].status // "waiting"' "$file")"
        case "$st" in running | blocked) ;; *) die "NOT RUNNING: $node is $st; start it with its goal: lane.sh node --lane $lane --node $node --status running --goal TEXT" 6 ;; esac
    fi
    update "$GOAL_JQ"'.notes = ((.notes // []) + [{at: $now, text: $t} + (if $n != "" then {node: $n} else {} end) + (if $ref != "" then {ref: $ref} else {} end)])
        | if $g == "" then .
          else (open_at($n)) as $i
            # the same goal text: the open goal stays, and a new --ref becomes its brief
            | if $i != null and .goals[$i].text == $g then (if $ref != "" then .goals[$i].brief = $ref else . end)
              else (if $i == null then . else close_at($i; "replaced"; ""; null; (.nodes[$n].steps // []); $sums) end)
                | add_goal($n; {goal: $g, why: "follow-up", brief: $ref, started: $now}; {text: $g, source: "given"}; $sums) end end' \
        "note: $text${node:+ ($node)}${ref:+ $ref}${goal:+ (goal: $goal)}" --arg t "$text" --arg n "$node" --arg ref "$ref" --arg g "$goal" --argjson sums "$(goal_sums "$file")" ;;
done-extra)
    need_lane
    if [ -n "$met" ]; then
        case "$met" in *[!0-9]* | 0) die "--met must be a number from 1" 2 ;; esac
        [ "$(yq -r ".done_extra // [] | length" "$file")" -ge "$met" ] || die "NO CRITERION $met in lane $lane" 6
        update '.done_extra[($m | tonumber) - 1].met = true' "extra done $met met" --arg m "$met"
    else
        [ -n "$text" ] || usage "lane.sh done-extra --lane L (--text T [--after-merge] | --met N)"
        ! looks_secret "$text" || die "SECRET: that looks like a token, key or password; it is never stored" 2
        update '.done_extra = ((.done_extra // []) + [{text: $t, met: false, at: $now} + (if $am == "true" then {after_merge: true} else {} end)])' \
            "extra done: $text$([ "$after_merge" = false ] || echo " (after the merge)")" --arg t "$text" --arg am "$after_merge"
    fi ;;
supersede)
    # engine.sh close-on-merge: the user's merge replaces every unmet criterion; never recorded met
    need_lane
    [ -n "$text" ] || usage "lane.sh supersede --lane L --text BY"
    update '.done_extra = [(.done_extra // [])[] | if .met != true and .superseded == null and .after_merge != true and ((.dropped // false) | not)
        then .superseded = {by: $t, at: $now} else . end]' "criteria not met superseded by the $text" --arg t "$text" ;;
set)
    if [ "$key" = epic ] && [ "$closed" -eq 0 ] && [ -n "$lane" ] && [ ! -f "$dir/$lane.yaml" ] && [ -f "$dir/closed/$lane.yaml" ]; then
        die "CLOSED: lane $lane is closed; add --closed to change its epic" 6
    fi
    need_lane
    [ "$key" != status ] || die "NO STATUS: only the engine moves a lane to done, from the definition of done; engine.sh why --lane $lane says what holds it" 2
    case "$key" in owner | workspace | branch | base_commit | gate | gate_pane | pr | priority | cleanup | cleanup_code | merged_early | protocol_sent | forwarded | quick | follow_up | after | queue_error | queue_never | queue_claim | start_why | start_late | actions | findings_open | targets | until | ticket | epic | replaces | model | model.*) ;; stop) [ -n "${HERDR_GRAPH_IN_TICK:-}" ] || die "--key stop is set only by monitor.sh stop (the user's word)" 6 ;; user_done) [ -n "${HERDR_GRAPH_IN_TICK:-}" ] || die "--key user_done is set only by engine.sh done (the user's word)" 6 ;; *) die "--key must be owner, workspace, branch, base_commit, gate, gate_pane, pr, priority, cleanup, forwarded, quick, follow_up, targets, until, ticket, epic, replaces, model, model.<node> or after" 2 ;; esac
    # epic: the one epic of the lane, .inputs.epic (src/epics.sh), the field lane.sh new --input epic=E writes:
    # an id or a name; "" takes the lane out. The history line of the epics is written after the lane lock
    # is free. epic.sh undo (HERDR_GRAPH_EPIC_UNDO) puts the old value back as it was, known or not
    if [ "$key" = epic ]; then
        [ "$value_set" = 1 ] || die "--key epic needs --value E; --value \"\" takes the lane out of its epic" 2
        [ "$value" != none ] || value=""
        EPIC_NAME="$value"
        if [ -n "$value" ] && [ -z "${HERDR_GRAPH_EPIC_UNDO:-}" ]; then
            case "$value" in *$'\n'* | *$'\r'*) die "epic must be one line" 2 ;; esac
            epic_id "$value"
            [ -z "$EPIC_TWO" ] || die "$EPIC_TWO" 6
            if [ "$EPIC_KNOWN" -eq 0 ]; then
                case "$EPICS_STATE" in
                    lost | broken) printf 'WARNING: %s\n' "$(epics_warning)" >&2 ;;
                    *) die "NO EPIC: $value (epic.sh show --all lists them)" 6 ;;
                esac
            fi
            value="$EPIC_ID"
        fi
        lock "$repo"
        old_epic="$(read_json "$file" | jq -r '.inputs.epic // ""')"
        if [ "$old_epic" != "$value" ]; then
            if [ -z "$value" ]; then update_locked 'del(.inputs.epic)' "epic cleared (was $old_epic)"
            else update_locked '.inputs.epic = $v' "epic = $value" --arg v "$value"; fi || exit 1 # write_yaml said why
        fi
        unlock
        epic_lane_changed "$repo" "$lane" "$old_epic" "$value"
        if [ -z "$value" ]; then printf 'EPIC %s cleared\n' "$lane"; else printf 'EPIC %s %s · %s\n' "$lane" "$value" "$EPIC_NAME"; fi
        exit 0
    fi
    # model, model.<node>: the model override (.inputs.model, .inputs["model.<node>"], as --input model[.<node>]=M),
    # also on a queued lane; "" clears it. The next start of the node uses it (engine.sh start_node,
    # kind.sh --model). A running agent the lane owns is switched too (switch_running)
    if [ "$key" = model ] || [[ "$key" == model.* ]]; then
        [ "$value_set" = 1 ] || die "--key $key needs --value M; --value \"\" clears it" 2
        if [ "$key" != model ]; then
            mnode="${key#model.}"
            NODE="$mnode" yq -e '.graph | has(strenv(NODE))' "$file" >/dev/null 2>&1 || die "NO NODE: $mnode in lane $lane" 6
        fi
        if [ -z "$value" ]; then
            update 'del(.inputs[$k])' "$key cleared" --arg k "$key"
            printf 'MODEL %s %s cleared\n' "$lane" "$key"
            exit 0
        fi
        model_valid "$value" || die "BAD MODEL: $value must be one word of letters, digits and . _ : / @ + - [ ]" 2
        update '.inputs[$k] = $v' "$key = $value" --arg k "$key" --arg v "$value"
        printf 'MODEL %s %s %s\n' "$lane" "$key" "$value"
        switch_running "${key#model}" "$value"
        exit 0
    fi
    # ticket: the lane's ticket, attached after the lane started (made later), changed or cleared ("").
    # It is .inputs.ticket, the field lane.sh new --input ticket=ID writes and the standup reads first
    if [ "$key" = ticket ]; then
        [ "$value_set" = 1 ] || die "--key ticket needs --value ID; --value \"\" clears it" 2
        if [ -z "$value" ]; then
            update 'del(.inputs.ticket)' "ticket cleared"
            printf 'TICKET %s cleared\n' "$lane"
            exit 0
        fi
        case "$value" in *$'\n'* | *$'\r'*) die "ticket must be one line" 2 ;; esac
        [ -n "${value//[[:space:]]/}" ] || die "ticket must not be blank; --value \"\" clears it" 2
        [ "${#value}" -le 200 ] || die "ticket must be at most 200 characters" 2
        ! looks_secret "$value" || die "SECRET: that looks like a token, key or password; it is never stored" 2
        update '.inputs.ticket = $v' "ticket = $value" --arg v "$value"
        printf 'TICKET %s %s\n' "$lane" "$value"
        exit 0
    fi
    # replaces: the lane whose work this one redoes (.replaces), as lane.sh new --replaces; "" clears it
    if [ "$key" = replaces ]; then
        [ "$value_set" = 1 ] || die "--key replaces needs --value LANE; --value \"\" clears it" 2
        if [ -z "$value" ]; then
            update 'del(.replaces)' "replaces cleared"
            printf 'REPLACES %s cleared\n' "$lane"
            exit 0
        fi
        [ "$(slug "$value")" = "$value" ] || die "LANE NAME: '$value' is not a lane name" 2
        lock "$repo"
        replaces_check "$lane" "$value"
        update_locked '.replaces = $v' "replaces = $value" --arg v "$value"
        unlock
        printf 'REPLACES %s %s\n' "$lane" "$value"
        exit 0
    fi
    # after: a queued lane's start condition (src/startwhen.sh); a new one clears a failed start
    if [ "$key" = after ]; then
        start_cond_valid "$value" || die "after must be $START_CONDS (got: $value)" 2
        [ "$(yq -r '.state // ""' "$file")" = queued ] || die "NOT QUEUED: lane $lane has started; after is only for a queued lane" 6
        [ "$value" != "merged:$lane" ] && [ "$value" != "done:$lane" ] || die "a lane cannot wait for itself" 2
        update "$QJQ$START_OVER_JQ"'.queue.after = $v | del(.queue.error) | start_over("a new start condition")' "start condition: $value" --arg v "$value"
        printf 'AFTER %s %s\n' "$lane" "$value"
        exit 0
    fi
    # stop: the user stopped a monitor lane (monitor.sh stop): .stop, written only while the lane is
    # monitoring, checked under the lock, so a STOP that reaches a lane the engine just moved to done
    # writes nothing. The engine moves the lane to done once its final report is recorded (stop_done)
    if [ "$key" = stop ]; then
        [ "$(yq -r '.pattern // ""' "$file")" = monitor ] || die "NOT A MONITOR: lane $lane is no monitor lane; stop is only for one" 6
        lock "$repo"
        st="$(read_json "$file" | jq -r '.state // ""')"
        [ "$st" = monitoring ] || { unlock; die "NOT WATCHING: lane $lane is $st, not monitoring" 6; }
        update_locked '.stop = {by: "user", at: $now} + (if $v != "" then {text: $v} else {} end)' "stopped by the user${value:+: $value}" --arg v "$value"
        unlock
        printf 'STOP %s\n' "$lane"
        exit 0
    fi
    # until: a monitor lane's end condition (monitor.sh until --set): .inputs.until, and every node
    # brief that holds the old one changes with it
    if [ "$key" = until ]; then
        [ "$(yq -r '.pattern // ""' "$file")" = monitor ] || die "NOT A MONITOR: lane $lane is no monitor lane; until is only for one" 6
        [ -n "$value" ] || die "until needs a condition" 2
        was="$(yq -r '.inputs.until // ""' "$file")"
        update '.inputs.until = $v | .graph |= map_values(if ((.brief // null) | type) == "string" then .brief |= (if $o != "" and contains("Until: " + $o) then (split("Until: " + $o) | join("Until: " + $v)) else (split("Until: none") | join("Until: " + $v)) end) else . end)' \
            "until = $value" --arg v "$value" --arg o "$was"
        printf 'UNTIL %s %s\n' "$lane" "$value"
        exit 0
    fi
    # targets: a monitor lane's watched set (monitor.sh targets --set): .inputs.targets, and every node
    # brief that holds the old set changes with it, so the node goal and the panel show the current one
    if [ "$key" = targets ]; then
        [ "$(yq -r '.pattern // ""' "$file")" = monitor ] || die "NOT A MONITOR: lane $lane is no monitor lane; targets is only for one" 6
        [ -n "$value" ] || die "targets needs at least one target" 2
        ! looks_secret "$value" || die "SECRET: that looks like a token, key or password; it is never stored" 2
        was="$(yq -r '.inputs.targets // ""' "$file")"
        update '.inputs.targets = $v | (if $o != "" then .graph |= map_values(if ((.brief // null) | type) == "string" then .brief |= (split($o) | join($v)) else . end) else . end)' \
            "targets = $value" --arg v "$value" --arg o "$was"
        printf 'TARGETS %s %s\n' "$lane" "$value"
        exit 0
    fi
    # queue_error: written by the engine when the start of a queued lane failed (its worktree)
    if [ "$key" = queue_error ]; then
        # its state moved first (transition --pid): back to queued, in the same write
        update '.queue.error = $v | if .queue.claim == null then . else del(.queue.claim)
            | .history += ["\($now) state \(.state) -> queued: its start failed"]
            | del(.lane_start) | .state = "queued" | .state_since = $now | .state_reason = "its start failed" end' "queued lane not started: $value" --arg v "$value"
        exit 0
    fi
    # queue_never: written by the engine: why the start condition can never hold ("": it can)
    if [ "$key" = queue_never ]; then
        update 'if $v == "" then del(.queue.never) else .queue.never = $v end' "start condition: ${value:-it can hold again}" --arg v "$value"
        exit 0
    fi
    # queue_claim: the process that goes on with a start whose process is gone (engine.sh start_queued)
    if [ "$key" = queue_claim ]; then
        [ -n "${HERDR_GRAPH_IN_TICK:-}" ] || die "--key queue_claim is set only by the engine" 6
        cident="$(proc_ident "$value")" || cident=""
        lock "$repo"
        # never over the claim of a live process; --take-from PID: the lane ends, so that start stops at its next step
        if [ -z "$cfrom" ]; then start_guard
        elif [ "$(read_json "$file" | jq -r '.queue.claim.pid // 0')" != "$cfrom" ]; then unlock; die "NOT THE STARTER: process $cfrom does not start lane $lane" 6; fi
        update_locked '.queue.claim = ({pid: ($v | tonumber), ident: $id, at: $now} + (if $from != "" then {ends: true} else {} end)) | .lane_start.since //= $now' \
            "$([ -z "$cfrom" ] && echo "its start goes on (process $value)" || echo "its start is stopped: the lane ends")" --arg v "$value" --arg id "$cident" --arg from "$cfrom"
        unlock
        exit 0
    fi
    # start_why, start_late: written by the engine (src/lanestart.sh): what the start of the lane waits for, and why
    # it is late with the command that repairs it (--text); "" takes it away
    if [ "$key" = start_why ] || [ "$key" = start_late ]; then
        [ -n "${HERDR_GRAPH_IN_TICK:-}" ] || die "--key $key is set only by the engine" 6
        update 'if .lane_start == null then . elif $v == "" then del(.lane_start[$k]) else .lane_start[$k] = (if $k == "late" then {why: $v, run: $t, at: $now} else $v end) end' \
            "start: $(if [ -z "$value" ]; then echo "goes on"; elif [ "$key" = start_late ]; then echo "late"; else printf '%s' "$value"; fi)" --arg v "$value" --arg k "${key#start_}" --arg t "$text"
        exit 0
    fi
    # a workspace set by the engine ends the start of a queued lane; by anyone else it is refused meanwhile
    [ "$key" != workspace ] || [ -n "${HERDR_GRAPH_IN_TICK:-}" ] || START_GUARD=1
    # findings_open: written by the engine: a findings file that got no lane at the review limit (engine.sh findings_left)
    if [ "$key" = findings_open ]; then
        [ -n "${HERDR_GRAPH_IN_TICK:-}" ] || die "--key findings_open is set only by the engine" 6
        update '.findings_open = [(.findings_open // [])[] | select(.ref != $v)] + [{ref: $v, at: $now}]' "findings with no lane: $value" --arg v "$value"
        exit 0
    fi
    # actions: written by the engine once it added a DONE lane's action items to NEEDS YOU (their count)
    [ "$key" != actions ] || case "$value" in '' | *[!0-9]*) die "actions must be a count" 2 ;; esac
    [ "$key" != priority ] || case "$value" in emergency | high | normal | low) ;; *) die "priority must be emergency, high, normal or low" 2 ;; esac
    [ "$key" != quick ] || [ -n "$value" ] || die "quick needs a command, or none" 2
    [ "$key" != forwarded ] || case "$value" in declined | ?*/?*) ;; *) die "forwarded must be LANE/AGENT or declined" 2 ;; esac
    [ "$key" != cleanup ] || case "$value" in '' | ready | confirmed | declined | "blocked: "?* | "afk-approved: "?* | "auto-approved: "?*) ;; *) die "cleanup must be ready, confirmed, declined or blocked: REASON" 2 ;; esac
    # a yes only answers a cleanup question that was asked
    if [ "$key" = cleanup ] && [ "$value" = confirmed ]; then
        was="$(yq -r '.cleanup // ""' "$file")"
        [ "$was" = ready ] || [ "$was" = confirmed ] || die "NOT ASKED: lane $lane has no cleanup question to confirm (cleanup is '$was')" 6
    fi
    msg="$key = $value"
    if [ "$key" = gate ]; then
        # gate.sh runs each gate node's own copy (filled from {gate} at lane start): the nodes that
        # hold the old gate change with it, never silently apart
        check_gate "$value"
        was="$(yq -r '.gate // ""' "$file")"
        moved="$(read_json "$file" | jq -r --arg o "$was" '[.graph // {} | to_entries[] | select($o != "" and ((.value.gate // null) | type) == "string" and (.value.gate | contains($o))) | .key] | join(", ")')"
        own="$(read_json "$file" | jq -r '[.graph // {} | to_entries[] | select((.value.gate // "") != "") | .key] | join(", ")')"
        # a gate node with a command of its own (not from the lane's gate) would silently keep it
        [ -n "$moved" ] || [ -z "$own" ] || die "NOT SET: gate node(s) $own run their own command, not the lane's gate '$was'; changing the lane's gate would not change what they run. Start a new lane (lane.sh new --gate CMD) to run another gate" 6
        [ -z "$moved" ] || msg="$msg (gate nodes changed: $moved)"
    fi
    update '(if $k == "gate" and $o != "" then .graph |= map_values(if ((.gate // null) | type) == "string" and (.gate | contains($o)) then .gate |= (split($o) | join($v)) else . end) else . end) | (if $k == "quick" then .inputs.quick = $v else .[$k] = $v end) | (if $k == "workspace" then del(.queue.claim) else . end) | (if $k == "pr" and $v != "" then .queued_at //= $now else . end) | (if $k == "cleanup" and $v == "" then del(.cleanup_code, .cleanup_offer) else . end)' "$msg" --arg k "$key" --arg v "$value" --arg o "${was:-}"
    # a changed gate that looks as if it breaks the lane's gate policy: one warning, the value stays
    [ "$key" != gate ] || gp_gate_warning "$(lane_session "" "$(yq -r '.owner // ""' "$file")")" "$repo" "$(yq -r '.pattern // ""' "$file")" "$lane" "$value" ;;
agents)
    need_lane
    record_agents
    read_json "$file" | jq -r '(.agents // {}) | to_entries[] | "AGENT \(.key) \(.value.kind // "?") \(.value.session // "-")"' ;;
disposed)
    need_lane
    case "$value" in user | auto) ;; *) die "--value must be user or auto" 2 ;; esac
    update '.disposed = {by: $v, at: $now}' "agents disposed of ($value)" --arg v "$value" ;;
close)
    need_lane
    # only engine.sh close calls it: the engine checks the permission (the user's yes, a recorded one or
    # auto-close) and reads the PR again before it; a --permission text alone is no yes
    [ -n "${HERDR_GRAPH_ENGINE_CLOSE:-}" ] || die "NOT CLOSED: only engine.sh close closes lane $lane: ask the user, then engine.sh close --lane $lane --yes (or auto-close)" 6
    # the checks of engine.sh close (E.8), here where the file moves: a DONE lane, not paused, with
    # the close permission (the user's yes, recorded, or auto-close on), and its own PR not open
    lj="$(read_json "$file")" || die "could not read $file"
    st="$(jq -r '.state // ""' <<<"$lj")"
    # engine.sh close --abandon (HERDR_GRAPH_ENGINE_ABANDON, the user's word as --permission): an
    # unfinished or paused lane ends; its PR is not read and stays as it is
    abandon="${HERDR_GRAPH_ENGINE_ABANDON:-}"
    [ -z "$abandon" ] || [ -n "$permission" ] || die "NOT CLOSED: lane $lane is abandoned only on the user's word (engine.sh close --abandon --yes)" 6
    if [ -z "$abandon" ]; then
        [ "$st" = "done" ] || die "NOT CLOSED: lane $lane is ${st:-not migrated}; only a done lane closes (engine.sh close)" 6
        [ "$(jq -r '.paused // null' <<<"$lj")" = null ] || die "NOT CLOSED: lane $lane is paused ($(jq -r '.paused.text' <<<"$lj")); engine.sh resume first" 6
    fi
    if [ -z "$permission" ] && [ -z "$(jq -r '.close_permission.by // ""' <<<"$lj")" ]; then
        case "$(toggle_state autoclose "$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")" "$repo" "$lane")" in
            "on "*) permission="auto-close on" ;;
            *) die "NOT CLOSED: lane $lane has no close permission: ask the user, then engine.sh close --yes (or auto-close)" 6 ;;
        esac
    fi
    if [ -z "$abandon" ] && [ -n "$(jq -r '(.pr // "") + (.facts.pr.url // "")' <<<"$lj")" ]; then
        case "$(jq -r '.facts.pr.state // ""' <<<"$lj")" in
            MERGED | CLOSED) ;;
            OPEN) die "NOT CLOSED: PR #$(jq -r '.facts.pr.number // "?"' <<<"$lj") is open; close it on GitHub or merge it" 6 ;;
            *) die "NOT CLOSED: PR facts unknown; engine.sh close reads them" 6 ;;
        esac
    fi
    # every resource the lane created is released first, by its exact id (engine.sh release; engine.sh
    # close has already done it): a failed or unsure release refuses the close
    if [ -n "$(read_json "$file" | jq -r '[(.owned // [])[] | select(.status | IN("owned", "creating", "unconfirmed"))] | .[0].n // ""')" ]; then
        out="$(bash "$HERE/engine.sh" release --repo "$repo" --lane "$lane" 2>&1)" || die "NOT CLOSED: ${out#NOT RELEASED: }" 6
    fi
    # the permission is recorded only now, every check passed, in the update before the move; every
    # open question of the lane is withdrawn (a closed lane waits for no answer: Item 3). The close id
    # (new_close_id, the identity of this close for the CLOSED snapshot of lane.sh clear-closed) is set
    # in this same update, so the file reaches closed/ with it: the move after it is a second lock
    update "$QJQ$GOAL_JQ"'migrate
        | .close_id = $cid
        | (.questions[] | select(.answer == null)) |= (.answer = "(withdrawn: the lane closed)" | .withdrawn = true | .withdrawn_reason = "the lane closed" | .answered_at = $now)
        | sync
        |
        (if $p == "" then . else .close_permission = {by: (if $p == "auto-close on" then "auto-close" elif ($p | startswith("close-on-merge")) then "close-on-merge" else "user" end), text: $p, at: $now} end)
        | reduce [goals[] | select(.ended == null) | .node][] as $n (.;
              open_at($n) as $i | close_open($n; "closed"; $sums) | .goals[$i].closed_with_lane = true)' "lane closed${permission:+ (close permission: $permission)}" --arg p "$permission" --arg cid "$(new_close_id)" --argjson sums "$(goal_sums "$file")"
    mkdir -p "$dir/closed"
    lock "$repo"
    # an earlier lane of this name still in closed/ is cleared first, never overwritten: its file holds
    # its history and its data mark
    if [ -e "$dir/closed/$lane.yaml" ]; then
        clear_move "$dir/closed/$lane.yaml" "$dir" "$lane" || { unlock; die "NOT CLOSED: the file of the earlier closed lane $lane could not move to $dir/closed/cleared/" 1; }
        printf 'CLEARED %s %s (an earlier lane of this name)\n' "$lane" "$dest"
    fi
    mv "$file" "$dir/closed/$lane.yaml"
    unlock
    # its data streams become read only (.closed): out of the open count, deleted after the grace
    stream_mark_closed "$dir" "$lane"
    # its local servers leave the graph panel (servers.sh); the other ones can outlive the lane
    [ ! -e "$(state_root)/servers.json" ] || bash "$HERE/servers.sh" lane-closed --repo "$repo" --lane "$lane" >/dev/null || printf 'WARNING: the servers of %s were not removed (servers.sh del)\n' "$lane" >&2
    # its prepared terminals that do not run (engine.sh close closed them already, and asks first for a running one)
    [ ! -e "$(state_root)/terminals.json" ] || bash "$HERE/terminal.sh" lane-closed --repo "$repo" --lane "$lane" >/dev/null || printf 'WARNING: the terminals of %s were not closed (terminal.sh close)\n' "$lane" >&2
    # its session needs go with it, but not what it left for the user (--stays) and not the item of a terminal
    lane_needs "$repo" "$lane" "$(lane_session "" "$(jq -r '.owner // ""' <<<"$lj")")" | while IFS=$'\t' read -r o one _; do
        bash "$HERE/session.sh" del --session "$o" --list needs --id "$one" </dev/null >/dev/null || printf 'WARNING: the item #%s of %s was not removed (session.sh del)\n' "$one" "$lane" >&2
    done
    printf 'CLOSED %s %s\n' "$lane" "$dir/closed/$lane.yaml" ;;
rename)
    need_lane
    [ -n "$to" ] || usage "lane.sh rename --lane L --to NEW [--closed]"
    [ "$to" != "$lane" ] || { printf 'SAME %s\n' "$lane"; exit 0; }
    [ "$(slug "$to")" = "$to" ] || die "LANE NAME: '$to' must be a lowercase slug of at most 24 characters, for example $(slug "$to")" 2
    for f in "$dir/$to.yaml" "$dir/closed/$to.yaml" "$dir/closed/cleared/$to.yaml"; do
        [ ! -e "$f" ] || die "NOT RENAMED: a lane named $to exists ($f)" 6
    done
    [ -z "$(read_json "$file" | jq -r '[(.nodes // {})[] | select(.status == "starting")] | .[0] // empty')" ] ||
        die "NOT RENAMED: a node of lane $lane is starting; rename it after the start" 6
    # its workspace gets the lane's name, by which a start that goes on knows it
    [ -z "$(read_json "$file" | jq -r '.queue.claim.pid // empty')" ] || die "NOT RENAMED: the worktree of lane $lane is made now; rename it after the start" 6
    # its data streams move with it: refused onto a streams folder of that name; both stream locks
    # are held from here to the move, so no push writes or admits in between (src/stream.sh)
    stream_rename_ok "$dir" "$to" || die "NOT RENAMED: a streams folder for $to exists ($(stream_root "$dir")/lanes/$to)" 6
    stream_rename_lock "$dir" "$lane" || die "NOT RENAMED: the data streams of $lane stay locked by a push; try again" 4
    update '.lane = $n' "renamed from $lane to $to" --arg n "$to"
    lock "$repo"
    mv "$file" "${file%/*}/$to.yaml" || { unlock; die "NOT RENAMED: could not move $file" 1; }
    [ ! -e "$dir/merge/$lane.json" ] || mv "$dir/merge/$lane.json" "$dir/merge/$to.json"
    for sub in claims gates; do [ ! -d "$dir/$sub/$lane" ] || mv "$dir/$sub/$lane" "$dir/$sub/$to"; done
    stream_rename_move "$dir" "$lane" "$to"
    # a monitor lane's own files, which monitor.sh finds by the lane name: its status file (probes,
    # findings, inbox; its .monitor field too), findings file, default probes file and reads folder. Its dated
    # reports (report-now, final) keep their paths: the lane and its events name them by path.
    if [ -f "$dir/$lane-status.json" ]; then
        if jq -c --arg n "$to" 'objects | .monitor = $n' "$dir/$lane-status.json" >"$dir/$to-status.json.tmp" 2>/dev/null; then
            mv "$dir/$to-status.json.tmp" "$dir/$to-status.json" && rm -f "$dir/$lane-status.json"
        else
            rm -f "$dir/$to-status.json.tmp"
            mv "$dir/$lane-status.json" "$dir/$to-status.json"
        fi
    fi
    for f in findings.md probes.yaml; do
        [ ! -e "$dir/reports/$lane-$f" ] || mv "$dir/reports/$lane-$f" "$dir/reports/$to-$f"
    done
    # its reads folder (monitor.sh probe --save): never a link, never onto another lane's folder
    if [ -d "$dir/reads/$lane" ] && [ ! -L "$dir/reads/$lane" ] && [ ! -e "$dir/reads/$to" ]; then mv "$dir/reads/$lane" "$dir/reads/$to"; fi
    # the other lanes that wait for it, or replace it, by name
    for f in "$dir"/*.yaml; do
        [ -f "$f" ] && [ "$f" != "$dir/$to.yaml" ] || continue
        out="$(read_json "$f" 2>/dev/null | jq -c --arg o "$lane" --arg n "$to" --arg now "$(now)" 'objects
            | select((.paused.until.lane // "") == $o or (.replaces // "") == $o or ((.queue.after // "") | IN("merged:" + $o, "done:" + $o)))
            | (if (.paused.until.lane // "") == $o then .paused.until.lane = $n else . end)
            | (if (.replaces // "") == $o then .replaces = $n else . end)
            | (if ((.queue.after // "") | IN("merged:" + $o, "done:" + $o)) then .queue.after = ((.queue.after | split(":")[0]) + ":" + $n) else . end)
            | .history += ["\($now) lane \($o) renamed to \($n)"]' 2>/dev/null)" || continue
        [ -z "$out" ] || printf '%s' "$out" | write_yaml "$f"
    done
    unlock
    # its settings in each session (keyed by repository and lane name): session.sh writes them
    bash "$HERE/session.sh" rename-lane --session "$(lane_session "" "$(read_json "$dir/$to.yaml" | jq -r '.owner // ""')")" --repo "$repo" --lane "$lane" --to "$to" >/dev/null || printf 'WARNING: the session settings of %s were not moved\n' "$lane" >&2
    # and its servers in the graph panel
    [ ! -e "$(state_root)/servers.json" ] || bash "$HERE/servers.sh" lane-renamed --repo "$repo" --lane "$lane" --to "$to" >/dev/null || printf 'WARNING: the servers of %s keep the old lane name\n' "$lane" >&2
    # and its prepared terminals
    [ ! -e "$(state_root)/terminals.json" ] || bash "$HERE/terminal.sh" lane-renamed --repo "$repo" --lane "$lane" --to "$to" >/dev/null || printf 'WARNING: the terminals of %s keep the old lane name\n' "$lane" >&2
    printf 'RENAMED %s %s\n' "$lane" "$to" ;;
clear)
    # Only a closed lane, never an open one: its file leaves closed/ for closed/cleared/.
    [ -n "$lane" ] || usage "lane.sh clear --lane L"
    [ "$(slug "$lane")" = "$lane" ] || die "LANE NAME: '$lane' is not a lane name" 2
    src="$dir/closed/$lane.yaml"
    [ -f "$src" ] || die "NOT CLOSED: $lane (no $src); only a closed lane is cleared" 6
    lock "$repo"
    # no CLEARED unless the file moved (the panel's [x] trusts the exit code)
    if ! clear_move "$src" "$dir" "$lane"; then
        unlock
        die "NOT CLEARED: $lane: its file could not move to $dir/closed/cleared/" 1
    fi
    unlock
    printf 'CLEARED %s %s\n' "$lane" "$dest" ;;
clear-closed)
    clear_closed ;;
restore)
    # Only a closed lane, and only when no open lane has its name. It comes back done when it
    # was done before the close (its history: "state done -> closed"), else open, and the engine
    # moves it (src/state.sh). A lane restored to done is also paused ("restored by the user"),
    # so auto-close does not close it again; engine.sh resume lets it close.
    [ -n "$lane" ] || usage "lane.sh restore --lane L"
    [ "$(slug "$lane")" = "$lane" ] || die "LANE NAME: '$lane' is not a lane name" 2
    src="$dir/closed/$lane.yaml" file="$dir/$lane.yaml"
    [ -f "$src" ] || die "NOT CLOSED: $lane (no $src); only a closed lane is restored" 6
    lock "$repo"
    [ ! -e "$file" ] || { unlock; die "LANE EXISTS: $lane ($file) is open; close or rename it first" 6; }
    out="$(read_json "$src" | jq -c --arg now "$(now)" "$HELD_JQ"'
        ([(.history // [])[] | capture("^\\S+ state (?<s>[a-z]+) -> closed:") | .s][-1] // "") as $was
        | ((.pattern // "") == "monitor") as $mon
        # a monitor lane comes back open and not paused (a pause before the close is cleared): it
        # watches again (MONITORING)
        | (if $mon then "open" elif $was == "done" and (unmet_extra | length) == 0 then "done" else "open" end) as $s
        | .restored = $s
        # its monitor node waits for a new run, in this same update: the engine moves the lane to
        # monitoring and starts the run from one read; a result of the old run is refused (report.sh)
        | (if $mon then . as $l | .nodes |= with_entries(if ($l.graph[.key].agent // "") == "monitor" then
              .value |= ((if (.run // "") != "" then .closed_runs = (((.closed_runs // []) + [.run]) | unique) else . end)
                  | .status = "waiting" | del(.result, .ref, .exit, .claim)) else . end) | del(.stop) | del(.paused) else . end)
        # a close permission held for that close only: a restored lane closes on a new yes; its close
        # id too (the next close writes a new one)
        | del(.close_permission, .close_id)
        | (if $s == "done" then .paused = {by: "user", text: "restored by the user", at: $now} else . end)
        # the goals the close closed are open again
        | (if .goals == null then . else .goals |= map(if .closed_with_lane == true then
              (.ended = null | .result = "" | .ref = "" | .ref_sum = "" | .output_sum = "" | .exit = null | del(.closed_with_lane)) else . end) end)
        | .history += ["\($now) lane restored (\($s))"]')" || { unlock; die "could not read $src"; }
    printf '%s' "$out" | write_yaml "$file" || exit 1 # write_yaml said why; the closed lane stays
    rm -f "$src"
    unlock
    # its data streams are open again, while fewer than 64 lanes hold data (else one line says so)
    stream_reopen "$dir" "$lane"
    register_repo "$repo"
    # an open lane opens its closed epic again
    old_epic="$(jq -r '.inputs.epic // ""' <<<"$out")"
    [ -z "$old_epic" ] || epic_lane_changed "$repo" "$lane" "$old_epic" "$old_epic"
    printf 'RESTORED %s %s %s\n' "$lane" "$(jq -r .restored <<<"$out")" "$file" ;;
restart)
    # monitor.sh restart, targets --set, until --set, report-now on a DONE monitor lane: DONE ->
    # MONITORING in one update under the lane lock (no marker, no order of two writes): the new
    # targets or until, the stop and any pause cleared, the monitor node waiting with its old run closed (a late
    # result of it is refused: report.sh NOT CURRENT), the open close question withdrawn, the state.
    # The engine then starts a new run (start_ready). Only monitor.sh and ingest.sh (resume) call it, inside a tick.
    need_lane
    [ -n "${HERDR_GRAPH_IN_TICK:-}" ] || die "lane.sh restart is run only by monitor.sh restart (the user's word)" 6
    [ -n "$reason" ] || usage "lane.sh restart --lane L --reason WHY [--targets LIST] [--until COND]"
    [ -z "$targets" ] || ! looks_secret "$targets" || die "SECRET: that looks like a token, key or password; it is never stored" 2
    lock "$repo"
    lj="$(read_json "$file")" || { unlock; die "could not read $file"; }
    # a monitor lane (monitor.sh restart) or an ingest lane (ingest.sh resume)
    case "$(jq -r '.pattern // ""' <<<"$lj")" in monitor | ingest) ;; *) unlock; die "NOT A MONITOR: lane $lane is no monitor or ingest lane" 6 ;; esac
    st="$(jq -r '.state // ""' <<<"$lj")"
    [ "$st" = "done" ] || { unlock; die "NOT DONE: lane $lane is $st; only a done monitor or ingest lane restarts" 6; }
    out="$(jq -c --arg now "$(now)" --arg t "$targets" --arg u "$huntil" --arg why "$reason" "$QJQ"'
        (.inputs.targets // "") as $ot | (.inputs.until // "") as $ou
        | (if $t != "" then .inputs.targets = $t
              | (if $ot != "" then .graph |= map_values(if ((.brief // null) | type) == "string" then .brief |= (split($ot) | join($t)) else . end) else . end) else . end)
        | (if $u != "" then .inputs.until = $u
              | .graph |= map_values(if ((.brief // null) | type) == "string" then .brief |= (if $ou != "" and contains("Until: " + $ou) then (split("Until: " + $ou) | join("Until: " + $u)) else (split("Until: none") | join("Until: " + $u)) end) else . end) else . end)
        # a restart by the user is an order to watch again: a pause (also one set while DONE) ends
        | del(.stop) | del(.paused)
        | . as $l | .nodes |= with_entries(if ($l.graph[.key].agent // "") == "monitor" then
              .value |= ((if (.run // "") != "" then .closed_runs = (((.closed_runs // []) + [.run]) | unique) else . end)
                  | .status = "waiting" | del(.result, .ref, .exit, .claim)) else . end)
        | migrate | (.questions[] | select(.answer == null and .kind == "close")) |= (.answer = "(withdrawn: the monitor restarted)" | .withdrawn = true | .answered_at = $now) | sync
        | .state = "monitoring" | .state_since = $now | .state_reason = "restarted by the user: \($why)"
        | .history += ["\($now) state done -> monitoring: restarted by the user: \($why)"
              + (if $t != "" then "; targets = \($t)" else "" end) + (if $u != "" then "; until = \($u)" else "" end)]' <<<"$lj")" || { unlock; die "could not update $file"; }
    printf '%s' "$out" | write_yaml "$file"
    unlock
    printf 'RESTARTED %s\n' "$lane" ;;
stop-close)
    # monitor.sh close on a MONITORING lane: in one update under the lock, the monitor node passed
    # with the final report (--ref), the stop set and the state done; engine.sh close then closes it.
    # A tick between the two sees a done lane, which it does not move.
    need_lane
    [ -n "${HERDR_GRAPH_IN_TICK:-}" ] || die "lane.sh stop-close is run only by monitor.sh close (the user's word)" 6
    [ -n "$ref" ] || usage "lane.sh stop-close --lane L --ref REPORT"
    lock "$repo"
    lj="$(read_json "$file")" || { unlock; die "could not read $file"; }
    [ "$(jq -r '.pattern // ""' <<<"$lj")" = monitor ] || { unlock; die "NOT A MONITOR: lane $lane is no monitor lane" 6; }
    st="$(jq -r '.state // ""' <<<"$lj")"
    [ "$st" = monitoring ] || { unlock; die "NOT WATCHING: lane $lane is $st, not monitoring" 6; }
    out="$(jq -c --arg now "$(now)" --arg ref "$ref" '
        . as $l | .nodes |= with_entries(if ($l.graph[.key].agent // "") == "monitor" and ((.value.status // "waiting") | IN("done", "skipped") | not) then
              .value |= (.status = "done" | .result = "pass" | .ref = $ref | del(.claim)) else . end)
        | .stop = (.stop // {by: "user", at: $now})
        | .state = "done" | .state_since = $now | .state_reason = "closed by the user while monitoring"
        | .history += ["\($now) state monitoring -> done: closed by the user while monitoring; final report \($ref)"]' <<<"$lj")" || { unlock; die "could not update $file"; }
    printf '%s' "$out" | write_yaml "$file"
    unlock
    printf 'STOPPED %s\n' "$lane" ;;
reapply)
    # done.sh reapply (the user's): the new definition, its review node again, new custom criteria
    need_lane
    [ -n "$value" ] || usage "lane.sh reapply --lane L --value RESOLVED-JSON"
    old="$(yq -r '.definition_from // "pattern"' "$file")"
    update '(.definition.review.node // "") as $old
        | (if $old != "" then del(.graph[$old]) | del(.nodes[$old]) else . end)
        | .done_extra = [(.done_extra // [])[] | if .from == "definition" then .dropped = true else . end]
        | del(.facts.bots)
        | ($r) as $r | '"$DEFN_FILL_JQ" "definition reapplied: $old -> $(jq -r .from <<<"$value")" --argjson r "$value" ;;
merge-word)
    # merge.sh run --words, after its guards: the user's word to merge the lane's open pull request. One
    # update: the words, the definition ends at the merge (into the base the pull request has; a definition
    # that ended there already keeps its base), the after_merge nodes that merge=off skipped wait again,
    # the merge question is answered, and a done lane opens again in the state its nodes give
    need_lane
    [ -n "${HERDR_GRAPH_MERGE_WORD:-}" ] || die "NOT RECORDED: only merge.sh run --words records the user's word to merge" 6
    [ -n "$text" ] && [ -n "$base" ] || usage "lane.sh merge-word --lane L --base BRANCH --text WORDS"
    ! looks_secret "$text" || die "SECRET: that looks like a token, key or password; it is never stored" 2
    update "$QJQ$STATE_JQ"'
        (if (.definition.pr // "merged") != "merged" then
            .definition += {pr: "merged", base: $b} | .definition_from = "\(.definition_from // "pattern"), then the merge on the word of the user"
            | reduce (.graph | to_entries[] | select(.value.after_merge == true) | .key) as $k (.;
                if .nodes[$k].status == "skipped" and (.nodes[$k].by // "") == "" then .nodes[$k].status = "waiting" else . end)
         else . end)
        | .merge_word = {text: $t, at: $now, base: $b}
        | (if .done_extra != null then .done_extra |= map(del(.reopened)) else . end)
        | migrate
        | (.questions[] | select(.answer == null and .kind == "merge")) |= (.answer = $t | .answered_by = "user" | .answered_at = $now)
        | (.questions[] | select(.answer == null and .kind == "close")) |= (.answer = "(withdrawn: the user merges)" | .withdrawn = true | .answered_at = $now)
        | sync
        | if .state != "done" then . else
            del(.user_done, .run_after_done, .restored) | .state = "working"
            | .state = (node_state | if . == "done" or (. == "landable" and $c == "1") then (if $c == "1" then "working" else "landable" end) else . end)
            | .state_since = $now | .state_reason = "open again: the user said to merge its pull request"
            | .history += ["\($now) state done -> \(.state): \(.state_reason)"] end' "merge on the word of the user, into $base: $text" \
        --arg b "$base" --arg t "$text" --arg c "$([ "$value" != conflict ] || echo 1)"
    printf 'OPEN %s %s\n' "$lane" "$(yq -r '.state' "$file")" ;;
claim)
    # the one claim both starters honour (engine.sh start, from the tick or the chat): a waiting
    # node becomes starting, in one locked update; any other status is refused
    need_lane
    [ -n "$node" ] || usage "lane.sh claim --lane L --node N [--pid P] | --release [--error T | --wait-reason T [--trust AGENT --pane P [--need ID]]]"
    yq -e ".graph | has(\"$node\")" "$file" >/dev/null 2>&1 || die "NO NODE: $node in lane $lane" 6
    if [ "$crelease" -eq 1 ] && [ -n "$creason" ] && [ -z "$cerror" ]; then
        # back to waiting with why (engine.sh why, the panel): the same reason again writes no
        # history and takes back the "starting" line of this try, so a node that waits on its
        # agent's turn leaves one line, not two per tick
        lock "$repo"
        # --trust AGENT --pane P: the agent the start made waits on its client's folder trust dialog; the
        # node keeps it (.trust), and its next start reuses that agent once it is past the dialog
        out="$(read_json "$file" | jq -c --arg n "$node" --arg why "$creason" --arg now "$(now)" --arg tr "$ctrust" --arg tp "$pane" --arg nd "$cneed" --arg p "$cpid" '
            (if $tr != "" and (.nodes[$n].status // "") == "starting" and ($p == "" or ((.nodes[$n].claim.pid // 0) | tostring) == $p) then .nodes[$n].trust = ({agent: $tr, pane: $tp, at: $now} + (if $nd != "" then {need: $nd} else {} end)) else . end)
            | if (.nodes[$n].status // "") != "starting" or ($p != "" and ((.nodes[$n].claim.pid // 0) | tostring) != $p) then .
            elif (.nodes[$n].wait // "") == $why then
                .nodes[$n] |= (.status = "waiting" | del(.claim))
                | .history |= (if (.[-1] // "" | split(" ")[1:] == [$n, "starting"]) then .[:-1] else . end)
            else .nodes[$n] |= (.status = "waiting" | del(.claim) | .wait = $why)
                | .history += ["\($now) \($n) start released: \($why)"] end')" || { unlock; die "could not update $file"; }
        printf '%s' "$out" | write_yaml "$file"
        unlock
        exit 0
    fi
    if [ "$crelease" -eq 1 ]; then
        # back to waiting; with --error the tick leaves the node to the chat until its next start
        if [ -n "$cpid" ] && [ "$(read_json "$file" | jq -r --arg n "$node" '.nodes[$n].claim.pid // 0')" != "$cpid" ]; then exit 0; fi
        update '(.nodes[$n] | select(.status == "starting" and ($p == "" or ((.claim.pid // 0) | tostring) == $p))) |= (.status = "waiting" | del(.claim) | if $e != "" then .start_error = $e else del(.start_error) end)' \
            "$node start released${cerror:+: $cerror}" --arg n "$node" --arg e "$cerror" --arg p "$cpid"
        exit 0
    fi
    if [ -n "$creason" ]; then
        # a waiting node that was not claimed keeps why (no start slot is free): once per reason
        lock "$repo"
        out="$(read_json "$file" | jq -c --arg n "$node" --arg why "$creason" --arg now "$(now)" '
            if (.nodes[$n].status // "waiting") != "waiting" or (.nodes[$n].wait // "") == $why then .
            else .nodes[$n].status = "waiting" | .nodes[$n].wait = $why | .history += ["\($now) \($n) waits: \($why)"] end')" || { unlock; die "could not update $file"; }
        printf '%s' "$out" | write_yaml "$file"
        unlock
        exit 0
    fi
    # the process by its identity too, so that a later process with the same pid is no live start (pid_is)
    cident="$(proc_ident "${cpid:-$PPID}")" || cident=""
    lock "$repo"
    # a queued lane starts by its start condition only, and its nodes after its worktree is there
    start_guard
    [ -n "$cfrom" ] || [ "$(read_json "$file" | jq -r '.state // ""')" != queued ] ||
        { unlock; die "NOT STARTED: lane $lane is queued; lane.sh set --lane $lane --key after --value now starts it" 6; }
    # a live process that ends the lane holds a claim (--take-from): no start begins meanwhile
    if [ -z "$cfrom" ]; then
        while IFS=$'\x1f' read -r old_pid old_id; do
            ! pid_is "$old_pid" "$old_id" || { unlock; die "NOT STARTED: the lane ends (process $old_pid)" 6; }
        done < <(read_json "$file" | jq -r '(.nodes // {})[] | select(.status == "starting" and .claim.ends == true) | [(.claim.pid | tostring), (.claim.ident // "")] | join("\u001f")')
    fi
    st="$(read_json "$file" | jq -r --arg n "$node" '.nodes[$n].status // "waiting"')"
    # a starting node whose claimer is gone (a tick stopped at its budget, a restarted loop): the
    # start never ends by itself, so this start takes it over (engine.sh start disposes of the agent
    # that start may have made, which never got its brief, and starts a fresh one). A pid of 0 or none
    # names no process: kill -0 0 would signal the group.
    took=""
    if [ "$st" = starting ]; then
        IFS=$'\x1f' read -r old_pid old_id < <(read_json "$file" | jq -r --arg n "$node" '[(.nodes[$n].claim.pid // 0 | tostring), (.nodes[$n].claim.ident // "")] | join("\u001f")')
        # --take-from PID: the claim of that live start goes to --pid (engine.sh close: the start stops at its next step)
        if [ -n "$cfrom" ]; then [ "$old_pid" != "$cfrom" ] || took="$old_pid"
        else pid_is "$old_pid" "$old_id" || took="$old_pid"; fi
    fi
    { [ "$st" = waiting ] && [ -z "$cfrom" ]; } || [ -n "$took" ] || { unlock; die "STARTED: $node ($st)" 6; }
    out="$(read_json "$file" | jq -c --arg n "$node" --arg p "${cpid:-$PPID}" --arg now "$(now)" --arg took "$took" --arg from "$cfrom" --arg id "$cident" \
        '.nodes[$n] |= (.status = "starting" | .claim = ({pid: ($p | tonumber), at: $now} + (if $id != "" then {ident: $id} else {} end) + (if $from != "" then {ends: true} else {} end)) | del(.start_error)
            | (if .start != null then .start.tries = ((.start.tries // 0) + 1) else . end))
        # the first start of the lane begins (src/lanestart.sh start_late_step)
        | (if $from == "" and all(.nodes[]; (.status // "waiting" | IN("waiting", "starting")) and (.runs // 0) == 0) then .lane_start.since //= $now else . end)
        | .history += [if $from != "" then "\($now) \($n) its start is stopped: the lane ends" elif $took != "" then "\($now) \($n) claim of gone process \($took) taken over" else "\($now) \($n) starting" end]')" || { unlock; die "could not update $file"; }
    printf '%s' "$out" | write_yaml "$file"
    unlock
    printf 'CLAIMED %s %s\n' "$lane" "$node" ;;
start-step)
    # the last finished step of a start, for a start that goes on after a stop (engine.sh start_node):
    # agent -> brief (its file is complete) -> sending -> sent, or unsure (never sent again by itself)
    need_lane
    case "$node:$sstep" in :* | *:) usage "lane.sh start-step --lane L --node N --step agent|brief|sending|sent|unsure [--pid P] [--request OBJ] [--text T]" ;; esac
    case "$sstep" in agent | brief | sending | sent | unsure) ;; *) die "--step must be agent, brief, sending, sent or unsure" 2 ;; esac
    lock "$repo"
    # only the start that holds the claim records a step: another one took the node over
    if [ -n "$cpid" ] && [ "$(read_json "$file" | jq -r --arg n "$node" '.nodes[$n] | if .status == "starting" then .claim.pid // 0 else "" end')" != "$cpid" ]; then
        unlock; die "NOT THE STARTER: $node is not claimed by process $cpid" 6
    fi
    out="$(read_json "$file" | jq -c --arg n "$node" --arg s "$sstep" --arg p "$cpid" --argjson j "${djson:-null}" --arg t "$text" --arg now "$(now)" '
        .nodes[$n].start = ((.nodes[$n].start // {since: $now, tries: 0}) + ($j // {}) + {step: $s, at: $now})
        # without a claim: a node recorded running whose brief was never sent goes back to its start
        | (if $p == "" and .nodes[$n].status == "running" then .nodes[$n].status = "waiting" else . end)
        | (if $t != "" then .history += ["\($now) \($n) start: \($t)"] else . end)')" || { unlock; die "could not update $file"; }
    printf '%s' "$out" | write_yaml "$file"
    unlock
    printf 'STEP %s %s %s\n' "$lane" "$node" "$sstep" ;;
own)
    need_lane
    case "$kind" in agent | tab | workspace | worktree) ;; *) die "--kind must be agent, tab, workspace or worktree" 2 ;; esac
    [ -n "${HERDR_GRAPH_IN_TICK:-}" ] || START_GUARD=1
    ids="$(jq -cn --arg a "$id" --arg p "$pane" --arg w "$workspace" --arg d "$path" --arg pr "$profile" --arg c "$agentcmd" '{name: $a, pane: $p, workspace: $w, path: $d, profile: $pr, command: $c} | with_entries(select(.value != ""))')"
    # --extra: a worktree the lane's agent made for more work of the same lane (references/worktree-options.md):
    # a pure Git worktree, no workspace; never the lane's own checkout
    if [ "$extra" -eq 1 ]; then
        [ "$kind" = worktree ] && [ -z "$entry" ] && [ -n "$path" ] && [ -z "$workspace" ] || die "--extra is for a new worktree entry with --path and no --workspace" 2
        ids="$(jq -c '. + {extra: true}' <<<"$ids")"
    fi
    if [ -z "$entry" ]; then
        # a new entry: the intent before a create, the ids after it, or an old id (migrate)
        st=owned
        [ "$intent" -eq 0 ] || st=creating
        [ "$unconfirmed" -eq 0 ] || st=unconfirmed
        [ "$st" != owned ] || [ "$ids" != '{}' ] || die "an owned entry needs its ids (--id, --pane, --workspace, --path)" 2
        # its number is read under the lock: another start of the lane may add an entry right after
        lock "$repo"
        update_locked '.owned = ((.owned // []) + [{n: (([(.owned // [])[].n] | max // 0) + 1), kind: $k, status: $st, at: $now} + $ids])' \
            "own $kind $st $(jq -r 'to_entries | map("\(.key)=\(.value)") | join(" ")' <<<"$ids")" --arg k "$kind" --arg st "$st" --argjson ids "$ids"
        cur="$(yq -r '[.owned[].n] | max' "$file")"
        unlock
        printf 'ENTRY %s\n' "$cur"
    else
        case "$entry" in *[!0-9]* | '') die "--entry must be a number" 2 ;; esac
        yq -e ".owned[] | select(.n == $entry)" "$file" >/dev/null 2>&1 || die "NO ENTRY: $entry in lane $lane" 6
        if [ -n "$failed" ]; then new='{status: "failed", error: $t}' t="$failed"
        elif [ -n "$released" ]; then new='{status: "released", released_at: $now, how: $t}' t="$released"
        elif [ -n "$transferred" ]; then new='{status: "transferred", by: "user", question: $t}' t="$transferred"
        elif [ "$notours" -eq 1 ]; then new='{status: "not-ours"}' t="not the lane's"
        elif [ "$verified" -eq 1 ]; then new='{verified_at: $now}' t="profile verified"
        elif [ -n "$ownedby" ]; then new='({status: "owned", owned_by: $t} + $ids)' t="$ownedby"
        elif [ "$ids" != '{}' ]; then new='({status: "owned"} + $ids)' t="created"
        else usage "lane.sh own --lane L --kind K --entry N (--failed T | --released T | --transferred QID | --owned-by T | --not-ours | --id ...)"; fi
        # --node N --request {tab, kind}: the agent of a node that starts; its start record (.nodes[N].start,
        # lane.sh start-step) is in the same write, so no stop leaves an agent that nobody waits for
        update '(.owned[] | select(.n == ($e | tonumber))) |= (. + '"$new"')
            | if $sn != "" and $j != null then .nodes[$sn].start = ({step: "agent", agent: $ids.name, pane: $ids.pane, since: $now, tries: 0} + $j) else . end' "own $kind entry $entry: $t" \
            --arg e "$entry" --arg t "$t" --argjson ids "$ids" --arg sn "$node" --argjson j "${djson:-null}"
        printf 'ENTRY %s\n' "$entry"
    fi ;;
data-request)
    # one data request of the lane (data-rules.sh and fetch.sh): the fields of --request merged into
    # .data_requests by id (ids, names, states and checked request text only, never fetched data),
    # with one history line --text. A lane agent (the mark HERDR_GRAPH_LANE_AGENT, or a verify file)
    # never writes it itself; data-rules.sh writes for it (fetch-write, request) with HERDR_GRAPH_DR_INTERNAL
    if { [ -n "${HERDR_GRAPH_VERIFY_FILE:-}" ] || [ "${HERDR_GRAPH_LANE_AGENT:-}" = 1 ]; } && [ "${HERDR_GRAPH_DR_INTERNAL:-}" != 1 ]; then
        printf 'LANE AGENT: a lane agent never writes a data request state: the user decides it, and the engine runs the fetch.\n'; exit 6
    fi
    need_lane
    [ -n "$text" ] && [ -n "$djson" ] || usage "lane.sh data-request --lane L --request OBJ --text T"
    jq -e 'type == "object" and ((.id // "") | type == "string" and test("^[a-z0-9][a-z0-9-]*-dr[0-9]+$"))' >/dev/null 2>&1 <<<"$djson" ||
        die "--request must be an object with the request id (<lane>-dr<n>)" 2
    # --from-state S: only while the request is in state S, checked under the lock (a claim: two
    # starters of one fetch never both pass); else NOT IN STATE, exit 6, nothing written
    lock "$repo"
    if [ -n "$dfrom" ]; then
        dcur="$(read_json "$file" | jq -r --arg i "$(jq -r .id <<<"$djson")" '[(.data_requests // [])[] | select(.id == $i) | .state // ""][0] // ""')"
        [ "$dcur" = "$dfrom" ] || { unlock; printf 'NOT IN STATE %s: data request %s is %s\n' "$dfrom" "$(jq -r .id <<<"$djson")" "${dcur:-not recorded}"; exit 6; }
    fi
    update_locked '(.data_requests // []) as $r | ($j.id) as $id
        | .data_requests = (if any($r[]; .id == $id) then $r | map(if .id == $id then . + $j else . end) else $r + [$j] end)' \
        "$text" --argjson j "$djson"
    unlock
    printf 'DATA REQUEST %s %s\n' "$(jq -r .id <<<"$djson")" "$(read_json "$file" | jq -r --arg i "$(jq -r .id <<<"$djson")" '.data_requests[] | select(.id == $i) | .state // ""')" ;;
mark)
    # the lane's data mark: add only (references/data-rules.md, "Agent profiles at start")
    need_lane
    [ -n "$tags" ] || usage "lane.sh mark --lane L --tags T [--from TEXT]"
    tj="[]"
    for t in $(printf '%s' "$tags" | tr ',' ' '); do
        case "$t" in phi | pii | baa) tj="$(jq -c --arg t "$t" '. + [$t]' <<<"$tj")" ;;
            *) usage "lane.sh mark --lane L --tags T [--from TEXT] (unknown tag $t: the tags are phi, pii and baa; a mark is never removed)" ;; esac
    done
    [ "$tj" != "[]" ] || usage "lane.sh mark --lane L --tags T [--from TEXT] (a mark needs a tag)"
    update '.data = {tags: ((((.data.tags // []) + $t) | unique) as $u | ["phi", "pii", "baa"] | map(select(. as $x | $u | index($x)))),
                     from: (((.data.from // []) + (if $f != "" then [$f] else [] end)) | unique)}' \
        "data mark $(jq -r 'join(",")' <<<"$tj")${from:+ from $from}" --argjson t "$tj" --arg f "$from"
    printf 'MARKED %s %s\n' "$lane" "$(yq -r '.data.tags | join(",")' "$file")" ;;
settle)
    # engine.sh, when the lane's own pull request merged (E.2): in one update
    need_lane
    update "$QJQ"'
        migrate
        | .graph as $g
        # the nodes that never ran (no run, no exit), in graph order: never skipped without a word
        | . as $l | [$g | keys_unsorted[] | . as $k | ($l.nodes[$k] // {}) as $s
            | select((($s.status // "waiting") | IN("done", "skipped") | not) and ($g[$k].after_merge // false) != true
                     and ($s.run // "") == "" and ($s.exit // null) == null and ($s.runs // 0) == 0)] as $never
        | .nodes |= with_entries(if ((.value.status // "waiting") | IN("done", "skipped")) or $g[.key].after_merge == true then .
                                 else .value.status = "skipped" | .value.by = "merge"
                                      | (if (.key | IN($never[])) then .value.words = "never ran: the PR merged first" else . end) end)
        | .settled = {pr: (.facts.pr.number // null), at: $now}
        | (.questions[] | select(.answer == null and .kind != "close")) |= (.answer = "(withdrawn: the PR merged)" | .withdrawn = true | .answered_at = $now)
        | sync
        | (.facts.pr.baseRefName // "") as $into | (.definition.base // "") as $want
        | ([(.done_extra // [])[] | select(.met != true) | .text]
           + (if $want != "" and $into != "" and $into != $want then ["merged into \($into), not \($want)"] else [] end)
           + (if ($never | length) > 0 then ["nodes that never ran, skipped by the merge: \($never | join(", "))"] else [] end)) as $fu
        | .notes = ((.notes // []) + [$fu[] | {at: $now, text: "follow-up: \(.)"}])
        | .facts["follow-up"] = [$fu[] | {text: .}]
        # a new own pull request merged: its items are follow-ups now, they hold the lane no more
        | (if .done_extra != null then .done_extra |= map(del(.reopened)) else . end)' "settled: the PR merged; nodes not done skipped by merge, open questions withdrawn" ;;
pr)
    # a pull request of the lane in any repository (.attached_prs): listed with its facts, never its own
    need_lane
    if [ -z "$pr_add$pr_remove" ] || { [ -n "$pr_add" ] && [ -n "$pr_remove" ]; }; then usage "lane.sh pr --lane L --add|--remove PR-URL"; fi
    u="$pr_add$pr_remove"
    [[ "$u" =~ ^https?://github\.com/[^/[:space:]]+/[^/[:space:]]+/pull/[0-9]+$ ]] || die "BAD PR: $u is not a pull request URL (https://github.com/OWNER/REPO/pull/N)" 2
    # the history line names the PR without its URL: a URL anywhere in the lane file lists it
    short="$(sed -E 's#^https?://github\.com/([^/]+/[^/]+)/pull/([0-9]+)$#\1\#\2#' <<<"$u")"
    has="$(read_json "$file" | jq --arg u "$u" 'any((.attached_prs // [])[]; ascii_downcase == ($u | ascii_downcase))')"
    if [ -n "$pr_add" ]; then
        [ "$has" != true ] || { printf 'PR SAME %s %s\n' "$lane" "$u"; exit 0; }
        update "$ATTACH_JQ"'attach($u)' "attached PR $short" --arg u "$u"
        printf 'PR ADDED %s %s\n' "$lane" "$u"
    else
        [ "$has" = true ] || { printf 'PR SAME %s %s (not attached)\n' "$lane" "$u"; exit 0; }
        update '.attached_prs |= map(select(ascii_downcase != ($u | ascii_downcase)))' "detached PR $short" --arg u "$u"
        printf 'PR REMOVED %s %s\n' "$lane" "$u"
    fi
    # its facts at the fetcher's next check (no gh call here; the fetcher keeps its limits and backoff)
    [ -z "$pr_add" ] || bash "$HERE/ghfacts.sh" request >/dev/null 2>&1 || true ;;
facts)
    need_lane
    case "$key" in pr | own_prs | mentioned | follow-up | bots | rework) ;; *) die "--key must be pr, own_prs, mentioned, follow-up, bots or rework" 2 ;; esac
    jq -e . >/dev/null 2>&1 <<<"$value" || die "--value must be JSON" 2
    # the same facts again write nothing: a repeated read is no history line
    same="$(read_json "$file" | jq --arg k "$key" --argjson v "$value" '(.facts // {})[$k] == $v')"
    [ "$same" != true ] || exit 0
    # a pull request change the engine saw gets its own "post <kind> <detail>" line in the same
    # write, for the panel's lane flow (src/view.sh flow.post.events): ready (a draft no longer
    # one), review-decision (a new decision), merged. Only facts read without an error count.
    update '(.facts.pr // {}) as $o
        | (if $k == "pr" and ($v.error // null) == null and ($o.error // null) == null and ($v.number // null) != null then
              [ (if $o.number == $v.number and $o.isDraft == true and $v.isDraft == false then "post ready" else empty end),
                (if $o.number == $v.number and ($v.reviewDecision // "") != "" and ($o.reviewDecision // "") != $v.reviewDecision
                 then "post review-decision \($v.reviewDecision)" else empty end),
                (if $v.state == "MERGED" and ($o.state // "") != "MERGED" then "post merged #\($v.number)" else empty end) ]
           else [] end) as $post
        | .history += [$post[] | "\($now) \(.)"]
        | .facts[$k] = $v' "$(jq -r --arg k "$key" 'if $k == "pr" then "PR facts: " + (if .error then "unknown: \(.error)" elif .number == null then "no pull request yet" else "#\(.number) \(.state)" end)
        elif $k == "mentioned" then "mentioned PRs: " + (map("#\(.number // "?") \(.state // "unknown")") | join(", "))
        elif $k == "rework" and .withdrawn != null then "no new work after \(.withdrawn)"
        elif $k == "rework" then "re-opened work after \(.pr): \(if .via == "item" then "a done item" else "node \(.node)" end)"
        else "follow-up: " + (map(.text) | join("; ")) end' <<<"$value")" --arg k "$key" --argjson v "$value" ;;
pause)
    need_lane
    case "$value" in
    pause)
        # who paused it, only when it is known: --by epic (the park of an epic, src/epics.sh), or the pane of
        # an orchestrator; else no name, never "user" for a pause that the user may not have made
        case "$by" in '' | epic) ;; *) die "--by must be epic" 2 ;; esac
        if [ -z "$by" ] && [ -n "${HERDR_PANE_ID:-}" ] && bash "$HERE/session.sh" find --pane "$HERDR_PANE_ID" >/dev/null 2>&1; then by=orchestrator; fi
        # the user holds the lane: a question of the engine that nobody put to them waits with it, so the lane
        # shows as paused; its node is as before, and the tick after the resume asks again
        update "$QJQ"' migrate | reduce (openq[] | select((.engine // "") != "" and .asked_at == null)) as $q (.;
                (.questions[] | select(.id == $q.id)) |= (.answer = "(withdrawn)" | .withdrawn = true | .withdrawn_reason = "the lane is paused" | .answered_at = $now)
                | (if .nodes[$q.node].status == "blocked" then .nodes[$q.node] |= (.status = ($q.was // "waiting") | .rev = ((.rev // 0) + 1)) else . end)
                | (if (.goals // null) == null or .graph[$q.node].human == null then . else .goals |= map(select((.node == $q.node and .ended == null) | not)) end))
            | sync
            | .paused = ((if $by == "" then {} else {by: $by} end) + {text: (if $t == "" then "no reason given" else $t end), at: $now}
                + (if $u == "" then {} elif ($u | test("^https?://")) then {until: {pr: $u}} else {until: {lane: $u}} end))' \
               "paused${text:+: $text}${huntil:+ (until $huntil merges)}" --arg t "$text" --arg u "$huntil" --arg by "$by"; echo "PAUSED $lane" ;;
    resume) update 'del(.paused)' "resumed${text:+: $text}" ; echo "RESUMED $lane" ;;
    *) die "--value must be pause or resume" 2 ;;
    esac ;;
transition)
    need_lane
    [ -n "$to" ] && [ -n "$reason" ] || usage "lane.sh transition --lane L --to STATE --reason TEXT [--closed]"
    case " $LANE_STATES " in *" $to "*) ;; *) die "--to must be one of: $LANE_STATES" 2 ;; esac
    from="$(yq -r '.state // ""' "$file")"
    [ -n "$from" ] || die "NOT MIGRATED: lane $lane has no state; engine.sh migrate first" 6
    # only the engine moves a lane by facts: it calls this with HERDR_GRAPH_IN_TICK=1
    [ -n "${HERDR_GRAPH_IN_TICK:-}" ] || [ "$from" = "$to" ] || die "BAD MOVE: only engine.sh moves lane $lane (engine.sh tick, close, or restore.sh)" 6
    if [ "$from" = "$to" ]; then
        # the same state with a new reason (the current node moved on): the reason follows, one history line
        if [ -n "${HERDR_GRAPH_IN_TICK:-}" ] && [ "$reason" != "$(yq -r '.state_reason // ""' "$file")" ]; then
            update '.state_reason = $r' "reason: $reason" --arg r "$reason"
            printf 'REASON %s %s: %s\n' "$lane" "$to" "$reason"
        else printf 'SAME %s %s\n' "$lane" "$to"; fi
        exit 0
    fi
    # closed only for a file already in closed/ (engine.sh close, then lane.sh close), whatever its state was
    if [ "$to" = closed ]; then
        [ "$closed" -eq 1 ] || die "BAD MOVE: lane $lane closes only through engine.sh close" 6
    else
        read_json "$file" | jq -e --arg a "$from" --arg b "$to" "$STATE_JQ"' allowed($a; $b)' >/dev/null ||
            die "BAD MOVE: lane $lane cannot go from $from to $to (plan table D)" 6
    fi
    lock "$repo"
    # the state and the table read again under the lock: another writer (lane.sh restart, restore,
    # stop-close, a second tick) may have moved the lane since the read above
    now_state="$(read_json "$file" | jq -r '.state // ""')"
    [ "$now_state" = "$from" ] || { unlock; die "CHANGED: lane $lane is $now_state now, not $from" 6; }
    if [ "$to" != closed ] && ! read_json "$file" | jq -e --arg a "$from" --arg b "$to" "$STATE_JQ"' allowed($a; $b)' >/dev/null; then
        unlock; die "CHANGED: lane $lane cannot go from $from to $to now (plan table D)" 6
    fi
    if [ -n "$ifafter" ]; then
        # a queued lane's start: the condition the engine read must still be the lane's, read again
        # under the lock that lane.sh set --key after takes too
        now_after="$(read_json "$file" | jq -r '.queue.after // "user"')"
        [ "$now_after" = "$ifafter" ] || { unlock; die "CHANGED: lane $lane's start condition is $now_after now, not $ifafter" 6; }
    fi
    # a move to monitoring (a migration, a restore) clears an old stop of the user
    # a done lane that opens again: its close and merge questions and the old done are over
    # --pid P: the process that starts a queued lane. The state moves first and the claim is in the same
    # write, so the row leaves QUEUED at once and no second caller starts the lane (start_guard)
    cident=""
    [ -z "$cpid" ] || cident="$(proc_ident "$cpid")" || cident=""
    update_locked "$QJQ$STATE_JQ$START_OVER_JQ"'(if .state == "queued" and $to != "closed" then start_over("the lane starts")
            | (if $p != "" then .queue.claim = {pid: ($p | tonumber), ident: $id, at: $now} | .lane_start = {since: $now} else . end) else . end)
        | (if .state == "done" and $to != "closed" then
            # the done items added since it was done hold it open until they are met (src/state.sh new_items)
            (new_items | length > 0) as $new | .state_since as $since
            | (if $new then .done_extra |= map(if .met != true and (.at // "") > $since then .reopened = true else . end) else . end)
            | del(.user_done, .run_after_done) | migrate
            | (.questions[] | select(.answer == null and (.kind == "close" or .kind == "merge"))) |= (.answer = "(withdrawn: the lane is open again)" | .withdrawn = true | .answered_at = $now)
            | sync else . end)
        | .state = $to | .state_since = $now | .state_reason = $r
        | del(.restored, .status) | (if $to == "monitoring" then del(.stop) else . end)' "state $from -> $to: $reason" --arg to "$to" --arg r "$reason" --arg p "$cpid" --arg id "$cident"
    unlock
    printf 'STATE %s %s -> %s\n' "$lane" "$from" "$to" ;;
migrate)
    need_lane
    if [ -n "$(yq -r '.state // ""' "$file")" ]; then
        # a closed lane with no close id (closed before lane.sh close wrote one): one now, under the
        # lock (//=: a second writer that read "no id" too keeps the first id), before the old-keys
        # step, which exits early
        if [ "$closed" -eq 1 ] && [ -z "$(yq -r '.close_id // ""' "$file")" ]; then
            # (a subshell: update dies on a failed write; the engine log keeps the WARN line)
            if ! (update 'if (.close_id // "") == "" then .close_id = $cid else . end' "migrated: close id given" --arg cid "$(new_close_id)"); then
                printf 'WARN close_id %s %s: could not write %s\n' "$repo" "$lane" "$file" >&2; exit 1
            fi
            mig=1
        fi
        # an agent node stored done with result fail (PR #651): a failed node, as lane.sh node now stores it
        if yq -e "$OLD_FAIL_YQ" "$file" >/dev/null 2>&1; then  # migrated once
            update '.graph as $g | .nodes |= with_entries(if .value.status == "done" and .value.result == "fail" and ($g[.key].agent // null) != null then .value.status = "failed" else . end)' \
                "migrated: an agent node done (fail) is a failed node"
            mig=1
        fi
        # the old status writer's keys, once: the engine proves done from the definition of done
        if yq -e "$OLD_KEYS_YQ" "$file" >/dev/null 2>&1; then  # migrated once
            update 'del(.recorded_done, .reopen)' "migrated: recorded done dropped; the engine proves done from the definition of done"
            printf 'MIGRATED %s %s\n' "$lane" "$(yq -r '.state' "$file")"; exit 0
        fi
        if [ -n "${mig:-}" ]; then printf 'MIGRATED %s %s\n' "$lane" "$(yq -r '.state' "$file")"; else printf 'MIGRATED NOTHING %s\n' "$lane"; fi
        exit 0
    fi
    # the old stage rule, copied once: status, cleanup and the node states only
    update "$STATE_JQ"'
        (if $closed == 1 or .status == "closed" then "closed" elif .status == "done" then "done"
         else node_state | if . == "done" then "landable" else . end end) as $s
        | .state = $s | .state_since = $now | .state_reason = "migrated"
        | (if $s == "closed" and (.close_id // "") == "" then .close_id = $cid else . end)
        | (if .cleanup == "confirmed" then .close_permission = {by: "migrated", text: "cleanup confirmed by the user", at: $now} else . end)
        | (if .cleanup == "declined" then .paused = {by: "user", text: "kept by the user", at: $now} else . end)
        | del(.merged_early, .status)
        # J.5: each exact id the old file records, owned only by the user'"'"'s answer
        | ([.workspace // empty | select(. != "") | {kind: "workspace", workspace: .}]
           + [(.nodes // {})[] | .tab // empty | select(. != "") | {kind: "tab", tab: .}]
           + ([(.nodes // {})[] | .agent // empty] + ((.agents // {}) | keys) | map(select(. != "")) | unique | map({kind: "agent", name: .}))) as $old
        | .owned = ((.owned // []) + [$old | to_entries[] | .value + {n: (.key + 1), status: "unconfirmed", at: $now}])
        | .history += ["\($now) state migrated: \(.status // "open") -> \($s)"]' "lane file migrated" --argjson closed "$closed" --arg cid "$(new_close_id)"
    printf 'MIGRATED %s %s\n' "$lane" "$(yq -r '.state' "$file")" ;;
standup)
    # the standup timeline (src/standup.sh): entries apart from history and notes, never made from history
    SECRET_MSG="SECRET: that looks like a token, key or password; it is never stored"
    one_line() { case "$1" in *[[:cntrl:]]*) return 1 ;; esac; [ -n "${1//[[:space:]]/}" ]; }
    case "$sub" in
    add)
        need_lane
        [ -n "$sutype" ] || usage "lane.sh standup add --lane L --type T --text T [--reviewer R] [--node N] [--ref X] [--by agent|orchestrator|engine]"
        case " $STANDUP_TYPES " in *" $sutype "*) ;; *) die "TYPE: --type must be one of: $STANDUP_TYPES (In progress is lane.sh standup progress)" 2 ;; esac
        one_line "$text" || die "TEXT: --text must be one line of words, not empty" 2
        case "${by:-agent}" in agent | orchestrator | engine) ;; *) die "--by must be agent, orchestrator or engine" 2 ;; esac
        [ "$sutype" != review ] || [ -n "$reviewer" ] || die "REVIEWER: a review entry names the human reviewer (--reviewer); a bot or agent review gets no review entry" 2
        { ! looks_secret "$text" && ! looks_secret "$ref" && ! looks_secret "$reviewer"; } || die "$SECRET_MSG" 2
        [ -z "$node" ] || yq -e ".graph | has(\"$node\")" "$file" >/dev/null 2>&1 || die "NO NODE: $node in lane $lane" 6
        e="$(jq -cn --arg ty "$sutype" --arg t "$text" --arg b "${by:-agent}" --arg n "$node" --arg r "$reviewer" --arg ref "$ref" \
            '{type: $ty, text: $t, by: $b} + (if $n != "" then {node: $n} else {} end) + (if $r != "" then {reviewer: $r} else {} end) + (if $ref != "" then {ref: $ref} else {} end)')"
        update "$STANDUP_JQ"' su_append([$e]; $now)' "standup: $sutype${node:+ ($node)}" --argjson e "$e"
        printf 'STANDUP %s %s %s\n' "$lane" "$(read_json "$file" | jq -r '.standup.entries[-1].id')" "$sutype" ;;
    progress)
        need_lane
        one_line "$text" || die "TEXT: --text must be one line of words, not empty" 2
        ! looks_secret "$text" || die "$SECRET_MSG" 2
        update '.standup = ((.standup // {}) + {in_progress: {at: $now, text: $t}})' "standup: in progress updated" --arg t "$text"
        printf 'STANDUP %s in progress\n' "$lane" ;;
    title)
        # the name of the item in the standup summary, in words, by the orchestrator: a title entry, the
        # newest one wins; never shown or counted as an entry (src/standup.sh su_entries)
        need_lane
        one_line "$text" || die "TEXT: --text must be one line of words, not empty" 2
        ! looks_secret "$text" || die "$SECRET_MSG" 2
        e="$(jq -cn --arg t "$text" '{type: "title", text: $t, by: "orchestrator"}')"
        update "$STANDUP_JQ"' su_append([$e]; $now)' "standup: title" --argjson e "$e"
        printf 'STANDUP %s title\n' "$lane" ;;
    summary)
        # read-only: the standup summary of every lane, open, CLOSED and cleared, since the start
        # (src/standup.sh su_summary; the engine writes the same object to view-standup.json): the
        # blocks as text, --json the object, --note the note to paste into Slack of the same items.
        # --now TIME: the summary at that time (RFC 3339 UTC), else now
        # --since start: the whole history (src/standup.sh standup_summary DAYS start); --since window: the
        # window; else what standup-settings.json asks for (lane.sh standup settings), the panel's too
        [[ -z "$su_now" || "$su_now" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || die "--now must be an RFC 3339 UTC time (2026-12-09T15:00:00Z)" 2
        # --day DAY: that day only (its finished changes by project, the summary line of that day)
        [[ -z "$su_day" || "$su_day" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || die "--day must be a day (YYYY-MM-DD)" 2
        [ -z "$su_day" ] || su_since=start
        # --since DAY: the whole history from that day on (Still going stays whole)
        case "$su_since" in start) sudays=start ;; window) sudays="$STANDUP_SUMMARY_DAYS" ;; "") sudays="$(standup_days "$dir")" ;;
            [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) sudays=start ;;
            *) die "--since must be start, window or a day (YYYY-MM-DD)" 2 ;; esac
        sj="$(standup_summary "$dir" "${su_now:-$(now)}" "" "$sudays")" || die "could not build the standup summary"
        case "$su_since" in [0-9]*) sj="$(jq -c --arg d "$su_since" "$STANDUP_JQ"' .since = $d | .days = [.days[] | select(.day >= $d)]
            | .groups = ([.still_going[], .days[].done[]] | su_gorder)' <<<"$sj")" ;; esac
        [ -z "$su_day" ] || sj="$(jq -c --arg d "$su_day" "$STANDUP_JQ"' .summary = su_day_brief($d) | .since = $d | .still_going = [] | .days = [.days[] | select(.day == $d)]
            | .groups = ([.days[].done[]] | su_gorder)' <<<"$sj")"
        if [ "$as_json" -eq 1 ]; then printf '%s\n' "$sj"
        elif [ "$su_note" -eq 1 ] && [ -n "$su_day" ]; then jq -r --arg d "$su_day" "$STANDUP_JQ"' su_day_note($d)' <<<"$sj"
        elif [ "$su_note" -eq 1 ]; then
            jq -r --arg title "Standup since $(jq -r "$STANDUP_JQ"' .since | su_day_epoch | strftime("%b %e") | gsub("  +"; " ")' <<<"$sj")" "$STANDUP_JQ"' su_summary_note($title)' <<<"$sj"
        else jq -r "$STANDUP_JQ"' su_summary_text' <<<"$sj"; fi ;;
    settings)
        # standup-settings.json of the lane folder (src/standup.sh standup_settings): --since start (the
        # whole history in the panel's standup screen) or window (the default), --drop-project P (P left
        # out of the standup, such as a removed plugin) or --keep-project P (back in). Prints the settings
        case "$su_since" in "" | start | window) ;; *) die "--since must be start or window" 2 ;; esac
        for x in "$su_drop" "$su_keep"; do
            [ -z "$x" ] || [[ "$x" =~ ^[A-Za-z0-9._-]+$ ]] || die "a project is one name of letters, digits, dots, dashes or underscores (got: $x)" 2
        done
        mkdir -p "$dir"
        cur="$(standup_settings "$dir")"
        if [ -n "$su_since$su_drop$su_keep" ]; then
            lock "$repo"
            cur="$(standup_settings "$dir" | jq -c --arg s "$su_since" --arg d "$su_drop" --arg k "$su_keep" '
                (if $s == "start" then .since = "start" elif $s == "window" then del(.since) else . end)
                | .exclude_projects = (((.exclude_projects // []) + (if $d != "" then [$d] else [] end)) | unique | map(select(. != $k)))
                | if (.exclude_projects | length) == 0 then del(.exclude_projects) else . end')"
            tmp="$(mktemp "$dir/standup-settings.json.XXXXXX")" || { unlock; die "could not write the standup settings"; }
            if printf '%s\n' "$cur" >"$tmp"; then mv "$tmp" "$dir/standup-settings.json"; else rm -f "$tmp"; unlock; die "could not write the standup settings"; fi
            unlock
        fi
        printf 'STANDUP SETTINGS %s\n' "$cur" ;;
    mark)
        # the panel's [x]: shared up to this entry (it and every older one)
        need_lane
        [[ "$id" =~ ^[0-9]+$ ]] || usage "lane.sh standup mark --lane L --id E"
        lock "$repo"
        read_json "$file" | jq -e --argjson i "$id" 'any((.standup.entries // [])[]; .id == $i)' >/dev/null || { unlock; die "NO ENTRY: $id in the standup of lane $lane" 6; }
        update_locked '.standup.shared = $i' "standup: shared up to entry $id" --argjson i "$id"
        unlock
        printf 'STANDUP %s shared %s\n' "$lane" "$id" ;;
    share)
        # the panel's [share all] (and [share] on the standup screen): every entry of the lane shared, the
        # same marker as the [ ] click on its newest entry; an excluded entry stays as it is
        need_lane
        [ "$all" -eq 1 ] || usage "lane.sh standup share --lane L --all"
        lock "$repo"
        newest="$(read_json "$file" | jq -r '[(.standup.entries // [])[].id] | max // empty')"
        cur="$(read_json "$file" | jq -r '.standup.shared // empty')"
        if [ -z "$newest" ] || [ "$cur" = "$newest" ]; then
            unlock
            printf 'STANDUP %s nothing to share\n' "$lane"
            exit 0
        fi
        update_locked '.standup.shared = $i' "standup: every entry shared (up to entry $newest)" --argjson i "$newest"
        unlock
        printf 'STANDUP %s shared %s\n' "$lane" "$newest" ;;
    exclude | include)
        # the user's toggle in the panel: an entry left out of the standup (it stays in the file), or back in
        need_lane
        [ -n "$id" ] || usage "lane.sh standup $sub --lane L --id E"
        [[ "$id" =~ ^[0-9]+$ ]] || usage "lane.sh standup $sub --lane L --id E (E: an entry id)"
        lock "$repo"
        read_json "$file" | jq -e --argjson i "$id" 'any((.standup.entries // [])[]; .id == $i)' >/dev/null || { unlock; die "NO ENTRY: $id in the standup of lane $lane" 6; }
        if [ "$sub" = exclude ]; then
            update_locked '.standup.entries |= map(if .id == $i then .excluded = true else . end)' "standup: entry $id excluded" --argjson i "$id"
        else
            update_locked '.standup.entries |= map(if .id == $i then del(.excluded) else . end)' "standup: entry $id included" --argjson i "$id"
        fi
        unlock
        printf 'STANDUP %s %sd %s\n' "$lane" "$sub" "$id" ;;
    unmark)
        need_lane
        update '.standup = ((.standup // {}) | del(.shared))' "standup: shared marker removed"
        printf 'STANDUP %s unshared\n' "$lane" ;;
    auto)
        # the engine's entries (engine.sh reconcile): started, in_review, done and the blocker trigger,
        # each once per event, computed under the lock. --text: the CI hold text the engine has
        need_lane
        lock "$repo"
        due="$(read_json "$file" | jq -c --arg h "$text" "$STANDUP_JQ"' su_due($h)')" || { unlock; die "could not read $file"; }
        if [ "$(jq -c '[(.add | length), .review]' <<<"$due")" = '[0,null]' ]; then unlock; exit 0; fi
        # a text that looks like a secret (a question's words) is never stored
        add="[]"
        while IFS= read -r e; do
            [ -n "$e" ] || continue
            ! looks_secret "$(jq -r .text <<<"$e")" || e="$(jq -c '.text = "\(.type): the text is not shown (it looked like a secret)"' <<<"$e")"
            add="$(jq -c --argjson e "$e" '. + [$e]' <<<"$add")"
        done < <(jq -c '.add[]' <<<"$due")
        update_locked "$STANDUP_JQ"' su_append([$add[] | del(.key) + {by: "engine"}]; $now)
            | .standup.auto = ((.standup.auto // {}) | .keys = ((.keys // []) + [$add[] | .key // empty])
                | if $rev == null then . else .review = $rev end)' \
            "standup: engine $(jq -r '[.add[].type] | if length == 0 then "review period ended" else join(", ") end' <<<"$due")" \
            --argjson add "$add" --argjson rev "$(jq -c .review <<<"$due")"
        unlock
        jq -r --arg l "$lane" '.add[] | "STANDUP \($l) \(.type)"' <<<"$due" ;;
    backfill)
        # the automatic entries of lanes made before the timeline, from what their files record
        # (src/standup.sh su_backfill); a lane with a shared marker is skipped (its ids are never moved)
        [ -n "$lane" ] || [ "$all" -eq 1 ] || usage "lane.sh standup backfill --lane L | --all [--repo R]"
        # the facts cache (gh-facts.json), or an empty one
        cfile="$dir/gh-facts.json" ctmp=""
        if ! jq -e 'type == "object"' "$cfile" >/dev/null 2>&1; then
            ctmp="$(mktemp)" && printf '{}' >"$ctmp" && cfile="$ctmp"
        fi
        backfill_one() {
            local lj due add e n
            lock "$repo"
            lj="$(read_json "$file" 2>/dev/null)" || { unlock; printf 'SKIPPED %s: the lane file cannot be read\n' "$lane"; return 0; }
            if jq -e '((.pattern // "") | IN("monitor", "ingest")) or (.state // "") == "monitoring"' >/dev/null <<<"$lj"; then
                unlock; printf 'SKIPPED %s: a monitor or ingest lane has no standup\n' "$lane"; return 0
            fi
            if jq -e '(.standup.shared // null) != null' >/dev/null <<<"$lj"; then
                unlock; printf 'SKIPPED %s: its standup has a shared marker; backfill never moves it\n' "$lane"; return 0
            fi
            if jq -e '(.standup.archived // null) != null' >/dev/null <<<"$lj"; then
                unlock; printf 'SKIPPED %s: its standup has archived entries; backfill never moves their ids\n' "$lane"; return 0
            fi
            due="$(jq -c --slurpfile c "$cfile" "$STANDUP_JQ"' su_backfill($c[0] // {})' <<<"$lj")" || { unlock; die "could not read $file"; }
            if [ "$(jq '.add | length' <<<"$due")" -eq 0 ]; then unlock; printf 'BACKFILL NOTHING %s\n' "$lane"; return 0; fi
            add="[]"
            while IFS= read -r e; do
                [ -n "$e" ] || continue
                ! looks_secret "$(jq -r .text <<<"$e")" || e="$(jq -c '.text = "\(.type): the text is not shown (it looked like a secret)"' <<<"$e")"
                add="$(jq -c --argjson e "$e" '. + [$e]' <<<"$add")"
            done < <(jq -c '.add[]' <<<"$due")
            n="$(jq 'length' <<<"$add")"
            update_locked '.standup = ((.standup // {}) as $st
                | $st + {entries: ((($st.entries // []) + [$add[] | del(.key) + {by: "engine", backfilled: true}])
                      | sort_by([(.at // "~"), (.id // 1000000000)]) | to_entries | map(.value + {id: (.key + 1)})),
                    auto: (($st.auto // {}) | .keys = ((.keys // []) + [$add[].key]) | if $rev == true then .review = true else . end)})' \
                "standup: backfilled $n entries ($(jq -r '[.[].type] | unique | join(", ")' <<<"$add"))" --argjson add "$add" --argjson rev "$(jq -c .review <<<"$due")"
            unlock
            printf 'BACKFILLED %s %s %s\n' "$lane" "$n" "$(jq -r '[.[].type] | unique | join(",")' <<<"$add")"
        }
        if [ -n "$lane" ]; then
            need_lane
            backfill_one
        else
            for f in "$dir"/*.yaml; do
                [ -f "$f" ] || continue
                file="$f" lane="$(basename "$f" .yaml)"
                backfill_one
            done
            lane=""
        fi
        [ -z "$ctmp" ] || rm -f "$ctmp" ;;
    copy)
        # read-only: the note to paste into Slack (the standup skill prints it), the user's layout
        # (src/standup.sh su_copy, su_note): each ticket once; day first: Still going (one bold status line
        # each), the done tickets day by day, Next, each by project; a blank line between blocks
        # --day DAY: that day only, the note of standup summary --day --note (the panel day copy)
        if [ -n "$su_day" ]; then exec bash "$0" standup summary --note --day "$su_day" ${su_now:+--now "$su_now"} --repo "$repo"; fi
        parts="[]"
        if [ -n "$lane" ]; then need_lane; files="$file"; else files="$(ls "$dir"/*.yaml 2>/dev/null)"; fi
        while IFS= read -r f; do
            [ -n "$f" ] && [ -f "$f" ] || continue
            lj="$(read_json "$f" 2>/dev/null)" || continue
            jq -e '((.pattern // "") | IN("monitor", "ingest")) or (.state // "") == "monitoring"' >/dev/null <<<"$lj" && continue
            # its repository and project (su_group): what only git knows first
            standup_lane_extra <<<"$lj"
            parts="$(jq -c --argjson p "$parts" "$STANDUP_JQ"' $p + [su_copy]' <<<"$STANDUP_LANE_JSON")" || continue
        done <<<"$files"
        jq -r --arg title "Standup, $(date '+%b %-d')" --argjson off "$(standup_utc_offset)" --arg today "$(date '+%Y-%m-%d')" "$STANDUP_JQ"' su_note($title; $off; $today)' <<<"$parts" ;;
    show)
        # read-only: the full timeline (the standup skill prints it on request), the same in every client
        if [ -n "$lane" ]; then
            need_lane
            read_json "$file" | jq -r --argjson all "$all" "$STANDUP_JQ"' su_show($all == 1)'
        else
            n=0
            for f in "$dir"/*.yaml; do
                [ -f "$f" ] || continue
                lj="$(read_json "$f" 2>/dev/null)" || continue
                jq -e '((.pattern // "") | IN("monitor", "ingest")) or (.state // "") == "monitoring"' >/dev/null <<<"$lj" && continue
                [ "$unshared" -eq 0 ] || jq -e "$STANDUP_JQ"' (su_unshared | length) > 0 or (.standup.in_progress.text // "") != ""' >/dev/null <<<"$lj" || continue
                [ "$n" -eq 0 ] || echo
                jq -r --argjson all "$all" "$STANDUP_JQ"' su_show($all == 1)' <<<"$lj"
                n=$((n + 1))
            done
            [ "$n" -gt 0 ] || echo "NO STANDUP: no open lane$([ "$unshared" -eq 0 ] || echo " with anything new since its last share")"
        fi ;;
    archive)
        # the archive of older and shared entries and of the summary days older than the window
        # (src/standup.sh su_archive_*): printed, or (--run) archived now; the engine runs it once a day
        [[ -z "$su_since" || "$su_since" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || die "--since must be a day (YYYY-MM-DD)" 2
        [[ -z "$su_now" || "$su_now" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || die "--now must be an RFC 3339 UTC time (2026-12-09T15:00:00Z)" 2
        if [ "$su_run" -eq 0 ]; then
            standup_repo_name "$repo"
            aj="$(standup_archive_view "$dir" "$su_since" "$STANDUP_REPO_NAME")" || die "could not read the standup archive"
            if [ "$as_json" -eq 1 ]; then printf '%s\n' "$aj"; else jq -r "$STANDUP_JQ"' su_archive_text' <<<"$aj"; fi
            exit 0
        fi
        at="${su_now:-$(now)}" off="$(standup_utc_offset)" af="$dir/standup-archive.jsonl"
        floor="$(jq -rn --arg t "$at" --argjson off "$off" --argjson n "$STANDUP_SUMMARY_DAYS" "$STANDUP_JQ"' su_floor($t; $off; $n)')"
        mkdir -p "$dir"
        lock "$repo"
        # the summary days before the window that no run archived yet (a run archives the days before its
        # window start, its through), read before any entry moves (a done entry places its line)
        since="$(standup_summary "$dir" "$at" | jq -r '.since')"
        through=""
        [ ! -f "$af" ] || through="$(jq -rs '[.[] | objects | select(.kind == "run") | .through // empty] | max // ""' "$af")"
        drecs="$(STANDUP_SUMMARY_ALL=1 standup_summary "$dir" "$at" "" 36500 |
            jq -c --arg s "$since" --arg th "$through" --arg t "$at" '.days[] | select(.day < $s and ($th == "" or .day >= $th))
                | {kind: "day", day, archived_at: $t, done}')"
        nd=0 ne=0
        [ -z "$drecs" ] || { printf '%s\n' "$drecs" >>"$af"; nd="$(grep -c . <<<"$drecs")"; }
        # each lane file, open, CLOSED and cleared: its records first (never twice), then the lane without them
        while IFS=$'\t' read -r w f; do
            [ -n "$f" ] && [ -f "$f" ] || continue
            lj="$(read_json "$f" 2>/dev/null)" || continue
            # each record names its repository and project (su_group): what only git knows first
            standup_lane_extra <<<"$lj"
            recs="$(printf '%s\n' "$STANDUP_LANE_JSON" | jq -c --arg w "$w" --arg fl "$floor" --argjson off "$off" --arg t "$at" \
                "$STANDUP_JQ"' . + {_where: $w} | su_archive_records($fl; $off; $t)' 2>/dev/null)" || continue
            [ -n "$recs" ] || continue
            have="$af"; [ -f "$have" ] || have=/dev/null
            printf '%s\n' "$recs" | jq -c --slurpfile h "$have" '([$h[] | objects | select(.kind == "entry") | [.lane, .created, .entry.id]]) as $k
                | select(([.lane, .created, .entry.id]) as $me | any($k[]; . == $me) | not)' >>"$af"
            n="$(grep -c . <<<"$recs")"
            file="$f"
            update_locked "$STANDUP_JQ"' . + {_where: $w} | su_archive_apply($fl; $off; $t) | del(._where)' "standup: $n entries archived" \
                --arg w "$w" --arg fl "$floor" --argjson off "$off" --arg t "$at"
            ne=$((ne + n))
        done < <(STANDUP_SUMMARY_ALL=1 standup_summary_files "$dir")
        file=""
        if [ $((ne + nd)) -gt 0 ]; then
            jq -cn --arg t "$at" --arg s "$since" --argjson e "$ne" --argjson d "$nd" '{kind: "run", at: $t, through: $s, entries: $e, days: $d}' >>"$af"
            standup_archive_meta "$dir"
        fi
        unlock
        if [ $((ne + nd)) -eq 0 ]; then echo "ARCHIVE NOTHING"
        else printf 'ARCHIVED %s entr%s, %s day%s\n' "$ne" "$([ "$ne" -eq 1 ] && echo y || echo ies)" "$nd" "$([ "$nd" -eq 1 ] || echo s)"; fi ;;
    *) usage "lane.sh standup add|progress|title|mark|unmark|exclude|include|backfill|copy|show|summary|archive [options] (see the header of lane.sh)" ;;
    esac ;;
*) usage "$USAGE" ;;
esac
