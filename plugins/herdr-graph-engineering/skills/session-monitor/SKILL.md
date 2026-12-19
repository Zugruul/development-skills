---
name: session-monitor
description: Turns the session monitor of the graph engineering orchestrator on or off, or shows it (off by default) - while it is on, one monitor lane per orchestrator session watches every open lane, its watched set following lanes as they open and close, and the host health (engine loop count, tick lock age, load, engine memory, main's CI), and start.sh and resume.sh start it when it is missing. Use for '/herdr-graph-engineering:session-monitor on', '/herdr-graph-engineering:session-monitor off', '/herdr-graph-engineering:session-monitor status', 'watch all my lanes', 'start the session monitor'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Session monitor

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool (Codex: `request_user_input` where it is offered; OpenCode: `question`); without a question tool, ask in plain text and wait for the answer.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`: `on`, `off` or `status`.

The session monitor is one monitor lane per orchestrator session, named `monitor-session-<session>` (`session-monitor.sh name`; a lane that still has the old name `session-monitor-<session>` is found too, so no second one starts). It runs the `monitor` pattern (`../../references/monitor.md`): it changes nothing and raises each symptom as a finding. It watches:

- every open lane of its repository but done lanes and monitor lanes; its watched set follows the lanes as they open and close (`session-monitor.sh sync`, run by each engine tick; `monitor.sh targets --monitor monitor-session-<session>` shows it);
- the host health, a read-only `cmd:` target (`session-monitor.sh health`): the engine loop count (exactly 1), the tick lock's age, the load, the memory of the engine's processes and main's last CI run (its last known state, with the age, while the GitHub calls wait).

The setting `session-monitor` is **off by default**, session scope only, kept in the session file. Only the user's command sets it: this skill, or the user's yes to the orchestrator's startup question ("Start the session monitor?"). Never from AFK, a timeout or a standing answer. While it is on, `start.sh` and `resume.sh` run `session-monitor.sh ensure`: a missing monitor lane is queued at once and the engine starts it at its next tick. There is never a second one: `ensure` finds an open one in any known repository and keeps it.

## The command

The session is what `bash "../../scripts/session.sh" find --pane "$HERDR_PANE_ID"` prints (nothing: `graph`).

| Argument | Run |
| --- | --- |
| `on` | `bash "../../scripts/session.sh" setting session-monitor on --session <session>`, then `bash "../../scripts/session-monitor.sh" ensure --session <session> --repo <repo>` |
| `off` | `bash "../../scripts/session.sh" setting session-monitor off --session <session>`, then `bash "../../scripts/session-monitor.sh" stop --session <session>` |
| `status` or nothing | `bash "../../scripts/session-monitor.sh" status --session <session>` |

`<repo>` is the repository the orchestrator works in (its starting folder's repository); the monitor lane lives there.

Without `on` or `off` and with no clear word from the user, ask once with AskUserQuestion: "Start the session monitor?" with **Off** first ("nothing watches the lanes as a whole", the default), then **On** ("one monitor lane watches every open lane and the host health"). No answer is off.

## What each line means

| Line | Meaning |
| --- | --- |
| `SESSION MONITOR STARTED <name> in <repo>` | a queued monitor lane was made; the engine starts its worktree and agent at its next tick |
| `SESSION MONITOR RUNNING <name> (<state>) in <repo>` | it exists; nothing new was made |
| `SESSION MONITOR STOPPED <name> in <repo>: DONE` | `off`: the lane is DONE on the user's word (`engine.sh done --yes`) and its agent is released (`dispose.sh --yes`); `AGENT STAYS` names an agent that was busy, which the lane's close releases |
| `SESSION MONITOR DONE <name>` | a done one holds the name: close it (`engine.sh close`), then `on` again |
| `SESSION MONITOR off` | the setting is off: nothing started |

Say in one line what is now on or off, and which lane runs.
