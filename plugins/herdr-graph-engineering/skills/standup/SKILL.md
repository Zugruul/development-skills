---
name: standup
description: Prints the standup note of the graph engineering work, ready to paste into Slack - grouped by ticket, day first: Still going with one status line each (In progress, In review, Blocked), then the done tickets day by day, then Next, each by project, from the updates not shared yet; the full timeline on request. Read-only. Use for '/herdr-graph-engineering:standup', 'standup', 'write my standup', 'what do I say at standup', 'what changed since the last standup', 'standup for lane X'. Requires jq and yq.
allowed-tools: Bash
---

# Standup

**Language.** Every standup text follows [the language rules](references/language.md): a summary on top, outcome first, one plain line per item, technical terms as engineers say them (PR, commit, branch, merge, deploy, CI, test), no internal notes, ids or code tokens, blockers as needs, no bookkeeping items. They come from the most used standup guides and skills; the file says which and why.

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Claude Code and Codex list this skill as `herdr-graph-engineering:standup`. OpenCode lists it as `standup`, or as `herdr-graph-engineering-standup` when another skill named `standup` was already installed in the same skills folder (the installer renames the later one).

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`: a lane name, or nothing for every open lane.

This skill writes nothing: no entry, no In progress line and no shared marker (only `standup archive --run`, when the user asks to archive now, moves older updates; it changes no words). Only the user marks entries shared: the `[x]` or `[share all]` of the panel's standup tab (6), `[share]` (or `s`) beside a change or a day on the standup screen, or `lane.sh standup share --lane <lane> --all` (every entry of the lane, the marker at its newest entry).

## What to do

1. Print the standup note with the script, so every client prints the same:

   ```bash
   bash "../../scripts/lane.sh" standup copy --repo <repository> [--lane <lane>]
   ```

   With a lane name: that lane. Without one: every open lane (no monitor or ingest lane).
2. Show it to the user inside one ```` ```text ```` block, exactly as the script prints it, ready to paste into Slack. Never reformat it. Its layout is the user's own:

   ```text
   **Standup, <Mon D>**

   <summary: 1 to 3 plain sentences: what finished, what is still going, each blocker or "No blockers.">

   **Still going**
   _<repository>_
   - **<ticket name>** (<ticket id>): [#124](url)
     - **In progress:** <one line: where it stands>
     - Fixed: <a past blocker, if any>
   - **<ticket name>** (<ticket id>): [#125](url)
     - **In review:** <waiting on CI or human review>
   _<other repository>_
   - **<ticket name>** (<ticket id>): [#126](url)
     - **Blocked:** <what it waits for>

   **Today · <Wed Dec 9>**
   _<repository>_
   - **<ticket name>** (<ticket id>): [#123](url)
   _<other repository>_
   - **<ticket name>**: [#127](url)

   **Yesterday · <Tue Dec 8>**
   _<repository>_
   - ...

   **Next**
   _<repository>_
   - <only work not tied to a listed ticket>
   ```

   - The summary comes first, always, also when nothing is new: what finished, what is still going (named when 3 or fewer, else counted by status) and each blocker with what it waits for, else "No blockers." The engine writes it from the items (`su_brief`); it adds no word of its own.
   - Day first: **Still going** first, then one bold block per day of done tickets (the day of the newest done update), newest first, then **Next**. Under each block, one italic heading per repository, `_<repository>_`, then its items, ordered by project (no project heading; an item with no project last). The project is the conventional-commit scope of the pull request title (`feat(herdr-graph-engineering): ...` gives `herdr-graph-engineering`), else the one plugin or package folder (`plugins/X`, `packages/X`, `apps/X`, `libs/X`, `services/X`, `crates/X`, `modules/X`) its branch changes; with neither, the item has no project. The headings are sorted by repository.

   - Grouped by ticket: each ticket appears exactly once, with every pull request of it as a link `[#N](url)`. The ticket ([what it is](../../README.md#tickets): the deliverable, which several lanes can share) is the lane's ticket input or ingest item, else a ticket key (like `ABC-123`) in its branch, PR title or idea; a ticket made after the lane started is attached with `lane.sh set --lane <lane> --key ticket --value <id>` (`--value ""` clears it); its name is the PR title, else the first sentence of the idea.
   - **Still going** comes first: each open ticket once, with exactly one bold status line first (**In progress:**, **In review:** or **Blocked:**), then context lines when there are any (Fixed:, Scope change:, Review changes:, Approach:).
   - A ticket is **Blocked** only while it is stuck now on someone or something outside the person's control; a resolved blocker becomes a "Fixed:" line.
   - The day blocks: a plain list of merged tickets, no summary lines.
   - **Next**: only work tied to no ticket and no pull request; left out otherwise. An empty block is left out.
   - A blank line after the title and between blocks; a bold title and block headings, repository headings in italics; items start with `- `, context lines with two spaces then `- `.
   - It tells only what was not shared yet (every update when nothing was ever shared). The user can exclude an entry they judge unnecessary (the panel's `[-]` toggle; `[+]` puts it back): it stays recorded but never shows here.
3. Do not reword, summarise or merge the entries, and do not add any of your own: they are the words of the agent, the orchestrator or the engine that recorded them. The script already cleans the names by mechanical rules (no "User <date>:" prefix, no quoted chat, no notes in brackets, no lint ids or code tokens; see [the language rules](references/language.md)); do not clean them further by hand. When the user wants another wording, they say it at the standup themselves.
4. When the user asks for the full timeline (every update with its time), print it with `bash "../../scripts/lane.sh" standup show --repo <repository> [--lane <lane>] [--unshared] [--all]` (`--all`: the excluded entries too, marked).
5. When the user asks for everything since the start (a reminder, day by day), print `bash "../../scripts/lane.sh" standup summary --repo <repository>`: the summary sentences first, then Still going, then one block per day, newest first, each with one heading per repository (as in step 2) and its items under it, ordered by project. With `--note` it is a Slack note (`**Standup since <Mon D>**`, then `**Still going**` and one bold block per day, with italic repository headings), shown in a ````text```` block as in step 2. The panel's standup screen (`` ` ``) shows the same. For one day only, `standup copy --day <YYYY-MM-DD>` prints that day as a Slack note: its title, a line with how many changes finished that day, then the day block (the panel's `[copy]` on a day heading copies the same).
6. When the user asks for older standups (older than the 14 days of the summary, or already shared), print `bash "../../scripts/lane.sh" standup archive --repo <repository> [--since <YYYY-MM-DD>]` exactly as it prints it, in a ````text```` block: one heading per repository, and under each its archived days, newest first, with its done changes and its archived updates. The engine moves them there once a day; nothing is deleted. Only when the user asks to archive now, run it with `--run`; it changes no words. The panel's standup screen opens the same with `A`.
7. When the user says they shared the update, tell them to tick it in the panel: the standup tab (6), a click on the `[ ]` of the newest entry they shared. To share every update of a change at once: `[share]` beside it on the standup screen, or `[share all]` in its standup tab. This skill never sets the marker.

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

A lane with several pull requests of its own branch gets one `started` and one `done` per pull request, at its opening and merge times (a pull request only mentioned is not its own).

**The title.** One short name for the change, in words, written once by its implementer at the lane's start (the orchestrator may write it too): `bash "../../scripts/lane.sh" standup title --repo <repository> --lane <lane> --text "<name>"`. It names the change in the standup summary over the PR title; it is no entry of the timeline and never shows in `standup show` or `copy`. A later title replaces it.

**For the orchestrator.** When what a lane's pull request covers changes, record it beside your `lane.sh note --goal`: `bash "../../scripts/lane.sh" standup add --repo <repository> --lane <lane> --type scope --by orchestrator --text "<what it now covers, in words>"`. A blocker's reason, in words, the same way with `--type blocker`. A change that answers review feedback is the lane agent's `review` entry, not scope. Write only what happened, in words for humans (PR, ticket, change, review; never lane, node, gate, worktree, agent or orchestrator), in the style of [the language rules](references/language.md): never copy history, never summarise or rewrite an entry. The engine writes `started`, `in_review`, `done` and the blocker trigger itself; the shared marker is the user's.
