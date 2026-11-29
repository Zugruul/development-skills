---
name: auto-update
description: Turns auto-update on or off for the graph engineering orchestrator (off by default), for this session or one repository - while it is on, a pull request that merges in the repository the installed plugins come from updates the plugins at once for Claude Code, Herdr, Codex and OpenCode. Use for '/herdr-graph-engineering:auto-update on', '/herdr-graph-engineering:auto-update off', '/herdr-graph-engineering:auto-update status', 'update yourself as changes land'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Auto-update: on or off

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. Without a question tool (Codex by default), ask in plain text with lettered options, end your turn and wait.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`.

Auto-update is **off by default**, and a new orchestrator session starts off. **Only this command changes it.**

## Set it

1. Read the argument: `on`, `off` or `status` (nothing: `status`), and optionally a scope: `session` or `repo` (or a repository path).
2. If `on` lacks a scope, ask with one AskUserQuestion dialog: "For what?" with "This repository" first, then "This whole session". No answer means off.
3. Run it. The session is what `bash "../../scripts/session.sh" find --pane "$HERDR_PANE_ID"` prints (nothing: `graph`).

| Choice | Command |
| --- | --- |
| this session | `bash "../../scripts/session.sh" autoupdate on --session <session>` |
| one repository | `bash "../../scripts/session.sh" autoupdate on --repo <dir> --session <session>` |
| off for one repository | the same with `off`; it wins over a session "on" |
| off for everything | `bash "../../scripts/session.sh" autoupdate off --session <session>` |
| status | `bash "../../scripts/session.sh" autoupdate status [--repo <dir>] --session <session>` |

4. Say in one line what is on or off. When you turn it on, also say what it allows: "After a merge in the repository the plugins come from, I fast-forward its clean main checkout and update the installed plugins."

## What on means

`merge.sh` (after its merge) and `cleanup.sh check` (a merge done elsewhere, also from the sweep) run `self-update.sh merged`, once per pull request. It does something only when the repository is the source of an installed marketplace. It sees only the pull requests of lanes. To update by hand, at any time: `bash "../../scripts/self-update.sh" run --repo <dir>` (safe to run twice).

- A local checkout is fast-forwarded only when it is on `main` and clean. On `SKIP checkout`, tell the user why; never stash, commit, switch or reset there.
- Claude Code: `claude plugin marketplace update`, then `claude plugin update` for each plugin behind. Codex: `codex plugin marketplace upgrade` (a Git marketplace), then `codex plugin add` for each plugin behind. Herdr: `herdr plugin update ID --yes`, tried twice, and the graph panel toggled twice when its plugin changed. OpenCode (and any `./install-skills.sh` install): the installer runs again.

## The report

Show the user every `UPDATED`, `SKIP` and `FAILED` line. On `RESTART:`, say that this chat keeps the old skills and hooks until it restarts (one exception, seen in Claude Code with a marketplace added from a local folder: its hook scripts run from that folder, so they change as soon as the folder does). Do not restart it yourself. On the watcher's `plugins/- self-updated` event (a merge seen by the sweep), run `bash "../../scripts/self-update.sh" report --session <session>`, which prints the kept report once. On `FAILED`, tell the user; try nothing else but `self-update.sh run`.
