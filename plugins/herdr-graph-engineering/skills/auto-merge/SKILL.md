---
name: auto-merge
description: Turns auto-merge on or off for the graph engineering orchestrator (off by default), for this session, one repository or one lane - while it is on, the orchestrator may merge a lane's pull request after its gate and reviews pass; while it is off, every merge waits for you. Use for '/herdr-graph-engineering:auto-merge on', '/herdr-graph-engineering:auto-merge off', 'turn auto-merge on for this lane'. Requires jq, yq, git and gh.
allowed-tools: Bash, AskUserQuestion
---

# Auto-merge: on or off

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. Without a question tool (Codex by default), ask in plain text with lettered options, end your turn and wait.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`.

Auto-merge is **off by default**, and a new orchestrator session starts off. **Only this command changes it.** Never turn it on from other words, from AFK, or because a lane is waiting to merge.

## Set it

1. Read the argument: `on` or `off` (or `status`), and optionally a scope: `session`, `repo` (or a repository path), or `lane <name>`.
2. If it lacks `on`/`off`, or `on` lacks a scope, ask with one AskUserQuestion dialog (without a question tool, ask in plain text and wait). Question 1: "Auto-merge?" with **Off** first, then **On**. Question 2: "For what?" with "One lane" (name them), "This repository", "This whole session". No answer means off. `status` asks nothing.
3. Run it. The session is what `bash "../../scripts/session.sh" find --pane "$HERDR_PANE_ID"` prints (nothing: `graph`).

| Choice | Command |
| --- | --- |
| this session | `bash "../../scripts/session.sh" automerge on --session <session>` |
| one repository | `... automerge on --repo <dir> --session <session>` |
| one lane | `... automerge on --repo <dir> --lane <lane> --session <session>` |
| off for one repository or lane | the same with `off`; it wins over a wider "on" |
| off for everything | `... automerge off --session <session>` |
| status | `... automerge status [--repo <dir> --lane <lane>] --session <session>` |

4. Say in one line what is on or off. When you turn it on, also say what it allows, in these words: "I may merge this pull request after its gate and reviews pass. A draft pull request is marked ready first."

## What on means

Only `bash "../../scripts/merge.sh" check|run --lane L --repo R [--method squash|merge|rebase]` merges; never run `gh pr merge` yourself. It merges only when, all together: auto-merge is on for the lane; the pull request is the lane's recorded one; it is no review lane; no question is open; every node passed (or was skipped, never a gate or a review), with at least one gate; no extra done criterion written as a missing ask (`ask <n>: ...`) is unmet (other criteria, which may need the merge first, do not block it); each gate and each review of the code (one that needs the last implementer node; a plan review does not count here) passed on the pull request's head commit, or on an older one since which the lane's own diff is the same (only merges of the base, version lines and changelog files; base edits next to the lane's lines count as part of a merge that Git made cleanly, with no hand edit); each `plugins/<name>/` that the branch changes has a version above the one on the base, which it fetches from `origin` first; the checkout is clean and pushed; no changes requested or required review missing; no conflict; every CI check passed (one exception: billing, below). It marks a draft ready first, because GitHub merges no draft, and merges only that commit. It pushes only to re-bump a version conflict (below). It never approves, force-pushes, uses `--admin` or `--auto`, or deletes a branch. For every lane but an `atomic` one, pick `--method` as the repository's history does (default `squash`).

**`atomic` lanes.** A squash loses their commits, so for an `atomic` lane the default is `rebase`, and `merge.sh` never changes the method by itself. Before it marks anything ready it checks, for `rebase`, that the repository permits it, that the branch has no merge commit and that GitHub says it is rebaseable; and with no `--method`, that no `accept-broken` note names a commit of the branch. Its `NOT MERGEABLE` message names what fails and what each remaining method does on main: put that to the user as it stands. You pass `--method` for an `atomic` lane only after the user's answer. The watcher sends `merge-ready` only when `check` passes, so it never wakes you for a method problem: at lane done, run `merge.sh check` yourself and ask when it stops for this reason.

**Sweep, so a finished lane reaches MERGED by itself.** When a lane's last node passes, check its brief first (the `orchestrate` skill, "Check the brief before done"), and record each missing ask: the sweep merges at once. While auto-merge is on, run `bash "../../scripts/merge.sh" sweep --repo R` (each repository you run lanes in) after every event and every recorded node result. It runs the same checks, merges what passes and prints `MERGED <lane> <pr>` or `WAIT <lane> <reason>; next: <action>`. Do each `next:` action yourself when your permissions and, under AFK, its tiers allow it; else it waits for the user. A ready gate that never ran (`start gate N (gate.sh --detach)`): start it at once, as the `orchestrate` skill starts a gate node, ending with `gate.sh ... --detach`; under AFK this is tier 1 (`start-node`), so record it and do not wait for the user. A merged pull request (`the pull request is MERGED; next: run cleanup.sh check`): run that check, whatever the node states are. A stale gate (`rerun gate N on <commit>`): start it again with `gate.sh` without asking; under AFK, first record it (`decide.sh add --tier 1 --class rerun-stale-gate`). A stale review: run the reviewer again on that commit. Only a review that needs the last implementer node can be stale; a plan review never is. `status.sh` and the panel show such a lane as "waiting to merge: <reason>".

**One merge queue per repository.** The sweep takes the lanes with a pull request and auto-merge on in queue order: priority first (`lane.sh set --lane L --key priority --value emergency|high|normal|low`, default `normal`), then first in, first out, by when the lane's implementer first passed or its pull request was first recorded. Set a priority only when the user asks for it, or for a fix they call urgent (`emergency`). Merge with the sweep: `merge.sh run` on one lane does not look at the queue, so use it only for the lane the sweep would merge. `status.sh` and the panel show each place as "queue 2/5".

- **The head is protected.** While a gate, a review or CI of the head runs (or is the next step) on a commit that includes the base, a ready lane behind it prints `WAIT <lane> held for queue head <head>`. Do not merge it, by hand or with `merge.sh run`: moving the base would cost the head another round. Finish the head's round first.
- **The head is skipped** while it waits on its implementer, a person or a fix (a failed node or check, a conflict, a head without the base), and after 45 minutes on one commit (`HERDR_GRAPH_QUEUE_HOLD`, in minutes). Its line says `head <lane> skipped: <why>`, and the next ready lane may merge.
- **An emergency lane** goes first and is never held.

**Versions are set only at merge time, and the sweep refuses a lane without one.** For a lane with no new version, or whose number another merge has reached or passed, the sweep and `merge.sh run` print `plugin <name> is at <v> on the branch, not above <v> on <base>`. The `next:` action is the `bump-at-merge.sh` command it prints, then a push of the lane branch. Its commit and its clean merge of the base keep the gate and review passes. A conflict is a separate case, which `merge.sh run` handles: see the `concurrency` skill, "Version bumps happen once, at merge time".

**Billing.** A CI job that GitHub never started because of failed payments or the spending limit counts as skipped, not failed. Every annotation of its check run must say so. All the other conditions still hold, the local gate included. A check that ran and failed, a cancelled or pending check, and a job not started for another reason still block the merge. The `MERGE READY` and `MERGED` lines and the merge record name the skipped checks: include them in your report. Do not wait for CI on GitHub for them; if their result is needed, run them locally.

It applies whether the user is present or AFK. Every merge is recorded for the user like any AFK decision (`decide.sh digest`): show it in your next report. `NOT MERGEABLE` names what is missing: wait or fix it; never work around it. `MERGE FAILED`: tell the user, and try nothing else.

With AFK also on, no human node makes a lane wait: decide each at once, as the `herdr-graph-engineering:afk` skill's "Human nodes while AFK and auto-merge are on" says.

With auto-merge off, a merge always waits for the user, and the orchestrator does not merge even on their yes: they merge, or they turn auto-merge on.
