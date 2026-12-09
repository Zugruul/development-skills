---
name: standup
description: Prints the standup timeline of the graph engineering lanes - per lane its pull request or ticket, the In progress line and the entries not shared yet (or every entry when the lane was never shared), as the lane agents, the orchestrator and the engine recorded them. Read-only. Use for '/herdr-graph-engineering:standup', 'standup', 'what do I say at standup', 'what changed since the last standup', 'standup for lane X'. Requires jq and yq.
allowed-tools: Bash
---

# Standup

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Claude Code and Codex list this skill as `herdr-graph-engineering:standup`. OpenCode lists it as `standup`, or as `herdr-graph-engineering-standup` when another skill named `standup` was already installed in the same skills folder (the installer renames the later one).

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`: a lane name, or nothing for every open lane.

This skill writes nothing: no entry, no In progress line and no shared marker. Only the user marks entries shared, with the `[x]` of the panel's standup tab (6).

## What to do

1. Print the timeline with the script, so every client prints the same:

   ```bash
   bash "../../scripts/lane.sh" standup show --repo <repository> [--lane <lane>] [--unshared]
   ```

   - With a lane name: that lane. Without one: every open lane (no monitor or ingest lane).
   - `--unshared`: leave out the lanes with nothing new since their last share and no In progress line.
2. Show the output to the user as it is. Per lane it holds:
   - `== <the change>`: its pull request (`PR #N: <title>` and its link), else its ticket, else its first sentence;
   - `Not shared yet: every update`, or `New since the last share`: the entries after the newest entry the user marked shared;
   - `In progress: <one line>`;
   - the entries, oldest first: time, a human label (Started, Approach, Scope, Review with its reviewer, Blocked, In review, Done), the text and its link.
   The user can exclude an entry they judge unnecessary (the panel's `[-]` toggle; `[+]` puts it back): it stays recorded but is left out here and from the count. `--all` shows the excluded entries too, marked.
3. Do not reword, summarise or merge the entries, and do not add any of your own: they are the words of the agent, the orchestrator or the engine that recorded them. When the user wants another wording, they say it at the standup themselves.
4. Then print the same standup once more, as the note to paste into Slack, in a plain ```` ```text ```` block, exactly as the script prints it:

   ```bash
   bash "../../scripts/lane.sh" standup copy --repo <repository> [--lane <lane>]
   ```

   Its layout is the user's: a bold title line `**Standup, <Mon D>**` followed directly by the first section; the sections `**Done**`, `**In progress**`, `**In review**` and `**Blocked / needs help**`, only those with something in them, one blank line between them; each change one item line `- [#N](url) <title>` (its own words when it has no pull request), each update under it on its own line as `  - <update>`. Excluded entries are left out. Next is no section of the record: the user adds it by hand when they want one. Never reformat the note.
5. When the user says they shared the update, tell them to tick it in the panel: the standup tab (6), a click on the `[ ]` of the newest entry they shared. This skill never sets the marker.

`NO STANDUP` means no open lane (or none with anything new, with `--unshared`).

## The entry types

| Type | Written by | When |
| --- | --- | --- |
| `started` | the engine | the lane's pull request is first seen, or its first node runs |
| `main` | the lane's implementer | once: the core approach of the original scope, in words |
| `scope` | the orchestrator | what the pull request covers changed (beside its `lane.sh note --goal`) |
| `review` | the agent that fixed it | after fixing a human reviewer's feedback or requested changes; names the reviewer |
| `blocker` | the engine, then the agent or orchestrator | the engine when the work stops or shared CI fails; the reason in words after it. A blocker stops progress and needs someone or something outside your control (another team, a decision, a broken shared CI or service, an investigation). A local hiccup you or the user can just fix (Docker not running, a service not started, a stale lock) is not a blocker: write no entry for it |
| `in_review` | the engine | the lane enters review (reviewing or landable), once per review period |
| `done` | the engine | the lane's pull request merged |

`In progress` is one pinned line, replaced in place (`lane.sh standup progress`).

**For the orchestrator.** When what a lane's pull request covers changes, record it beside your `lane.sh note --goal`: `bash "../../scripts/lane.sh" standup add --repo <repository> --lane <lane> --type scope --by orchestrator --text "<what it now covers, in words>"`. A blocker's reason, in words, the same way with `--type blocker`. A change that answers review feedback is the lane agent's `review` entry, not scope. Write only what happened, in words for humans (PR, ticket, change, review; never lane, node, gate, worktree, agent or orchestrator): never copy history, never summarise or rewrite an entry. The engine writes `started`, `in_review`, `done` and the blocker trigger itself; the shared marker is the user's.
