---
name: force-close-lane
description: Force-closes one graph engineering lane from any state (queued, planning, working, reviewing, landable, merged, done, paused, with open questions or running agents), only on the user's explicit word - stops and disposes of its agents, closes its gate and agent tabs, withdraws its open questions, records the user's words and moves it to CLOSED; the branch stays, a checkout with changes stays. Use for '/herdr-graph-engineering:force-close-lane L', 'force close lane L', 'kill this lane', 'close it anyway'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Force-close a lane

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it).

The lane is `$ARGUMENTS` (a client that leaves that placeholder as it is: take it from the user's message). No lane named: ask which one. Paths are relative to this `SKILL.md`. Only the user's explicit word force-closes a lane: never from AFK, from a setting or on your own.

1. Read the lane: `bash "../../scripts/lane.sh" show --lane L --repo R`. Note its state, its live agents (working ones too), its tabs, its open questions, its worktree and its branch.
2. Confirm once, unless the user already said yes to this force close in this request. One question, TL;DR first: "Force-close lane L (STATE)?" Under it, what will be released: the N agents (name which are working), the tabs, the M open questions withdrawn, the worktree (removed only if clean). Say that the branch and the pull request stay. Use `AskUserQuestion` (Codex: `request_user_input` where offered; OpenCode: `question`). Without a question tool: ask in plain text, then wait.
3. On no: stop, change nothing.
4. On yes, record the user's words and close:

   ```bash
   bash "../../scripts/engine.sh" close --lane L --repo R --force --yes --text "<the user's words>"
   ```

5. Report what it printed:
   - `CLOSED L (force-closed)`: the lane is CLOSED.
   - Each `KEPT <path>: <why>` line: that checkout stays, with changes, ignored files or unpushed commits; it is the user's now. Say where it is.
   - `NOT CLOSED: <reason>`: the lane stays open. Show the reason (a failed agent dispose, tab close or Herdr read). Fix it, then run step 4 again.

The close never force-pushes, never deletes a branch and never touches the pull request. `bash "../../scripts/restore.sh" --lane L --repo R` brings the lane back. Every rule of the close: `../../references/closing.md`, "Force close".
