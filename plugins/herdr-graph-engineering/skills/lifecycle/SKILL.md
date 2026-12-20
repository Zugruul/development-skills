---
name: lifecycle
description: Makes, checks, shares and applies your own lifecycle for graph engineering lanes - the stages a task goes through from its start to production (started, review, pull request, a preview check, your validations, merge, deploy), the tracker status each stage sets, which steps are yours, and lanes kept open after the merge until the last stage - per repository or group of repositories. Use for '/herdr-graph-engineering:lifecycle', 'this is how I work: todo, in progress, in review, ...', 'set the task status in clickup as the lane moves', 'keep lanes open until deployed', 'mark this lane validated', 'show my lifecycle'. Requires jq, yq and git.
allowed-tools: Bash, Read, Write, AskUserQuestion
---

# Lifecycle

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool: AskUserQuestion in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered. Without a question tool (Codex by default), ask in plain text with lettered options, end your turn and wait.

The argument is `$ARGUMENTS`: nothing or `show`, `new`, `check`, `use`, `mark`, `share`. Everything a lifecycle is and does is in `../../references/lifecycle.md`; read it first. The script is `bash "../../scripts/lifecycle.sh"`.

A lifecycle is the user's own: never put one, or a company's status names, into a repository or the plugin. It lives in `${XDG_CONFIG_HOME:-~/.config}/herdr-graph/lifecycles/`.

1. **Look first.** `lifecycle.sh list`, and for the current repository `lifecycle.sh for --repo <dir>`. A colleague may already have one: never overwrite it; `import` takes another name or `--force` only on their word.
2. **Make one** (`new`, or the user describes how they work): ask in one AskUserQuestion dialog only what the words do not settle, recommended first: the tracker (an ingest source of the repository, or none), each step that is theirs and never the plugin's (merge, deploy: `manual: true`), where the lane goes DONE and where it closes. Write the stages with `lifecycle.sh new NAME`, then edit that file. Each status must be the tracker's exact status name.
3. **Check it**: `lifecycle.sh check NAME --repo <dir>` compares every status with the board an ingest lane of the tracker read (`UNKNOWN STATUS` lines). Fix the file until it says `LIFECYCLE OK`. Without a board, ask the user to confirm each status name.
4. **Apply it**: `lifecycle.sh use NAME --repo <dir>` (each repository of the group); it sets the repository settings the file names (auto-merge, close-on-merge, auto-close). Say what it set.
5. **Tracker writes.** Under protected data rules each status write is a protected request: one question each, unless the user allows this lifecycle's writes once, **in their own terminal**: give them `bash <plugin>/scripts/data-rules.sh allow-lifecycle --source <tracker> --lifecycle NAME` to run (`! ` prefix in Claude Code). Never run it for them, never from AFK. Any change of the file's statuses makes the allow lapse until they allow it again.
6. **Marks**: `lifecycle.sh mark --repo <dir> --lane L --event <word>` only on the user's word for that lane (validated, deployed, problem, ...), or their click on the panel's button. Never mark from AFK or by inference.
7. **Show**: `lifecycle.sh show NAME`, and for a lane `lifecycle.sh stage --repo <dir> --lane L`.
8. **Share**: `lifecycle.sh export NAME --out FILE` (no repositories in it); a colleague runs `lifecycle.sh import FILE`, then `check` and `use` with their own repositories.
