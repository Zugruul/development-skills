---
name: gate-policy
description: Sets or shows the gate policy of the graph engineering orchestrator - what must pass locally before a lane's agent pushes and reports done, and what must hold on GitHub before a lane is landable - as a preset (hotfix, fast, strict, ci-browser, ci-only, none) or free text, for this session, one repository, one lane type or one lane, with a sensible default per lane type. Use for '/herdr-graph-engineering:gate-policy strict', 'gate policy fast for fast lanes', 'CI is the gate here', 'no browser tests on this computer, CI runs them', 'show the gate policy'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Gate policy

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. Without a question tool (Codex by default), ask in plain text with lettered options, end your turn and wait.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`: a preset, `custom` with the user's text, `status` or `clear`, and a scope. The presets, the defaults per lane type, the scopes and what the engine does: `../../references/gate-policy.md`.

## Set it

1. Read the argument: the value (`hotfix`, `fast`, `strict`, `ci-browser` (no browser tests on this computer; the lane lands only when CI passed), `ci-only`, `none` (no gate and no review: the engine skips gate, review and post nodes), or the user's own words, which become `custom --text "<their words>"`), and a scope: `session`, `repo` (or a repository path), `type <lane type>` or `lane <name>`.
2. If the value or the scope is missing, ask with one AskUserQuestion dialog, recommended first, one sentence per option, a preview of the resulting row each (without a question tool, ask in plain text and wait). Question 1: "Which gate policy?" with the presets and the user's own text. Question 2: "For what?" with "One lane type" (name it), "One lane" (name it), "This repository", "This whole session". `status` asks nothing.
3. Run `bash "../../scripts/session.sh" setting gate-policy <preset|custom|status|clear> [--text "<text>"] [--repo <dir> [--lane <lane>] | --pattern <lane type>] --session <session>`. The session is what `bash "../../scripts/session.sh" find --pane "$HERDR_PANE_ID"` prints (nothing: `graph`).
4. Show the status table as the script prints it: `bash "../../scripts/session.sh" setting gate-policy status [--repo <dir>] --session <session>`. Say in one line what changed. When the command printed a `NOTE` line, tell the user which lanes have an agent that does not know the policy yet: nothing was sent to them.

A lane that you start now: pass the user's value in the start command instead, `lane.sh new ... --gate-policy <value>` (`../../references/gate-policy.md`, "Scopes").

**Only the user's command changes it**: never from other words, from AFK or from another setting.
