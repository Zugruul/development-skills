# Files and state

Purpose: where lane and session state lives, which repositories the views show, and how the orchestrator survives a compaction.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## Which repositories are shown

Lane files live inside each repository, so the panel, `status.sh`, `drift.sh`, `resume.sh`, `prs.sh`, `review-owner.sh`, the worktree-removed hook and `cleanup.sh check` without `--repo` first find the repositories. They share one function (`lane_repos` in `scripts/src/common.sh`), which adds up:

1. the repository Herdr records for each worktree workspace;
2. the git toplevel of every Herdr pane's folder. A workspace made with `herdr workspace create` (for example on a standalone clone) records no repository, so this is how it is found while a pane is in it;
3. the registry `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/repos`, one primary checkout per line, which `lane.sh new` and `lane.sh restore` write. It keeps a repository visible after its workspaces close;
4. the current folder.

Each repository is listed once, as its primary checkout. A path that is gone or no longer a repository is skipped without an error; its registry line is kept, because a drive may only be away for a while (delete the line to forget it). A lane made before the registry existed is found only through 1, 2 and 4 until a new or restored lane registers its repository. The panel and the orchestrator must see the same `XDG_STATE_HOME`.

Make a lane's checkout with the `herdr:worktree` skill (`herdr worktree create`): it is what Herdr links to the repository, and what cleanup removes with `herdr worktree remove`. A standalone clone is for when you ask for one.

## Surviving a compaction

The orchestrator is one long chat. When the client compacts it, the conversation is summarised and details are lost, so nothing the orchestrator needs may live only in the chat:

- **Lane facts** go in the lane file: `lane.sh note` (a follow-up sent to a node, scope you added, a brief or file path) and `lane.sh done-extra` (a done criterion beyond the pattern's, such as "merged to main and this window runs the new plugin version"; `--met N` marks it).
- **Session facts** go in the session file, `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/sessions/<name>.yaml`, written only by `session.sh`: the orchestrator's pane and scratch folder, your standing answers that have no file of their own (such as the worktree approval), renames, notes and scratch files (queued lanes are lanes: see [Queued lanes](lane-types.md#queued-lanes)). One file per orchestrator and per user, because lanes span repositories. Text that looks like a token, key or password is refused.
- **`resume.sh`** prints all of it in one block: every open lane of every repository with lanes (nodes, agents live or gone, what a finished agent printed as its RESULT line (it runs `drift.sh --quiet` first), open question, pull requests, done checks, notes) with its next action, then the queued lanes with their start conditions, the standing answers, and the standing kind and dialog choices that `kind.sh --remember` and the orchestrator keep in `<scratch>/graph-kinds` and `<scratch>/graph-dialogs`, renames, notes and files. The orchestrate skill runs it first after a compaction or in a new session, then re-starts `herdr:listen` only where the user asked to watch an agent.

`start.sh` is the orchestrator's first command, so the session file exists from the start; it also holds AFK, auto-merge and the recorded decisions, and `resume.sh` prints them with the open events.

**Claude Code and Codex** do this by themselves through the plugin's hooks (`hooks/hooks.json`; Codex once you trusted them): `PreCompact` writes a fresh block to `<session folder>/<name>.resume.md`, and `SessionStart` with the `compact` matcher puts the block back into the chat. Both do nothing outside the orchestrator's pane (the session whose `pane` is `$HERDR_PANE_ID`) and never fail the chat. In a pane whose agent is named `graph` with no session file, the block still comes back and says why it has no session. To compact by hand, give the summary a focus:

```text
/compact Keep: that I am the graph orchestrator (herdr-graph-engineering:orchestrate), my session name, and every user decision not yet written with lane.sh or session.sh. Lane and session state is in the files: after compacting, run resume.sh and follow it.
```

**OpenCode** does it through `opencode/herdr-graph.js`: `experimental.session.compacting` writes the snapshot, and after `session.created` (a new orchestrator chat, not a subagent) and `session.compacted` the block, with every setting, goes back into the chat as a message that starts no turn. Where no hook or plugin runs, after a compaction or in a new session run `bash <plugin>/scripts/resume.sh` (or start the orchestrate skill again, which runs it first).

### Compacting at 40%

The orchestrator compacts by itself at 40% of its context: early and often, so the chat stays fast and the files carry the state. A plugin cannot set this (Claude Code reads it only from its environment or a settings file's `env`, and plugins ship neither), so `autocompact.sh` prints how and checks it, and writes only with `--write`:

| Client | Setting | Scope it to the orchestrator |
| --- | --- | --- |
| Claude Code | `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40` (documented: the percentage of the auto-compact window at which auto-compaction triggers; it only lowers the threshold) | start only the orchestrator with it, or `autocompact.sh --write` puts it in `<folder>/.claude/settings.local.json` of the folder the orchestrator starts in (backup first; the home folder, which would be the global settings, is refused) |
| Codex | `model_auto_compact_token_limit` (a token count: 40% of the model's window, `--window`) | `codex -c model_auto_compact_token_limit=N` for the orchestrator only |
| OpenCode | `compaction.reserved` (a token count kept free: 60% of the window, `--window`; OpenCode 1.19.4 has no share setting and uses it only for a model that declares an input limit) | the `opencode.json` of the folder the orchestrator starts in |

The orchestrate skill runs `autocompact.sh check` at the start; when it is not on, it asks once, "Compact at 40% (Recommended)" first, and records the answer as a standing answer (no question after a compaction). `/herdr-graph-engineering:auto-compact on [percentage]|off|status` (`autocompact.sh on|off|status --dir <folder>`) sets, removes or shows it at any time. Lane agents keep the default. In Claude Code the `PreCompact` hook has no matcher, so it runs on an automatic compaction as on `/compact`, and `SessionStart` with `compact` brings the block back either way.
