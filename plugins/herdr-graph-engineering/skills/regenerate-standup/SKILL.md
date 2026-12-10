---
name: regenerate-standup
description: Regenerates the standup of the graph engineering work since the start of the work (the day the oldest closed lane was made) or since a given day, from every lane file, the closed lanes and the standup archive - day by day, each day grouped by repository with its items ordered by project, without removed projects and without bookkeeping lanes - and shows how to see the whole history in the panel's standup screen. Read-only on lane files and the archive. Use for '/herdr-graph-engineering:regenerate-standup', '/herdr-graph-engineering:regenerate-standup 2026-12-01', 'regenerate the standup', 'standup since the start', 'the whole standup history', 'standup since Monday'. Requires jq, yq and git.
allowed-tools: Bash
---

# Regenerate standup

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Claude Code and Codex list this skill as `herdr-graph-engineering:regenerate-standup`. OpenCode lists it as `regenerate-standup`, or as `herdr-graph-engineering-regenerate-standup` when another skill of that name was already installed in the same skills folder.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`: nothing or `start` (since the start of the work), or a day `YYYY-MM-DD` (from that day on). A word such as "Monday": turn it into that day's date first.

This skill never deletes or edits a lane file, a closed lane or a line of `standup-archive.jsonl`, and it writes no standup entry. The only file it may write is `standup-settings.json`, and only in step 4 or 5, when the user asks for it.

## Where the standup comes from

You need no search; everything is here.

| What | Where |
| --- | --- |
| The lane folder | `<git common dir>/herdr-graph/`: `git rev-parse --git-common-dir` in the repository, then `herdr-graph` |
| Open lanes | `*.yaml` in the lane folder |
| Closed lanes | `closed/*.yaml`; cleared ones in `closed/cleared/*.yaml` |
| Archived updates and days | `standup-archive.jsonl` (one record a line: `entry`, `day`, `run`); the counts in `standup-archive.json` |
| What the panel's standup screen shows | `view-standup.json`, written by the engine on a tick when something changed |
| The settings of the standup | `standup-settings.json`: `since` (`start`, else the 14-day window) and `exclude_projects` |
| The code | `../../scripts/src/standup.sh` (`su_summary_opts`, `su_sum_lane`, `su_idea_name`, `standup_summary`); the command in `../../scripts/lane.sh` (`standup summary`, `standup settings`) |

## What to do

1. Find the repository: the folder the user names, else the current one.
2. Print the regenerated standup with the script, so every client prints the same:

   ```bash
   bash "../../scripts/lane.sh" standup summary --repo <repository> --since <start|YYYY-MM-DD>
   ```

   With `--note` it is a note to paste into Slack; with `--json` the object. It reads every lane file, open and closed, whatever its age, so it takes up to a minute on a big lane folder: wait for it, do not run it twice.
3. Show the output to the user in one ```` ```text ```` block, exactly as the script prints it. Its first lines are the summary (1 to 3 plain sentences: what finished, what is still going, each blocker or "No blockers."); keep it on top. Do not reword, merge or shorten it. When it is long, show the first 40 lines and say how many lines there are in all.
4. When the output still shows a project that was removed (a plugin archived or deleted as part of other work), ask the user before you leave it out. On their word, run once per project:

   ```bash
   bash "../../scripts/lane.sh" standup settings --repo <repository> --drop-project <project>
   ```

   `--keep-project <project>` puts it back. Then run step 2 again and show the new output.
5. Tell the user how to see the whole history in the panel: the panel's standup screen (`` ` `` or a click on `standup` in its first line) shows the 14-day window by default. To make it show everything since the start, with their consent run `bash "../../scripts/lane.sh" standup settings --repo <repository> --since start`; the engine rewrites `view-standup.json` at its next tick. `--since window` goes back to 14 days.

## Traps

- **The window.** Without `--since`, `standup summary` and the panel show at most 14 days, and they read a closed lane file only when it changed in the last 15 days. Only `--since start` (or a day, or the `since: start` setting) reads every file.
- **The start.** The start is the day the oldest closed lane was made (its `created`), else the oldest lane. Old lanes may hold no entries at all (archived, or made before the timeline): they still count for the start day, but they add no line.
- **The archive.** The engine moves updates older than 14 days, and shared ones, out of the lane files into `standup-archive.jsonl` once a day; the 14-day retention is the user's decision, so never change it. Since the start, the done lines of the archived days are shown when no lane gives that change again (matched by PR, else by key). The archive stays as it is; `lane.sh standup archive` prints it on its own.
- **Names.** A change's name is its title (`lane.sh standup title`), else its PR title, else its implementer's approach line (`main`), else a cleaned first sentence of the idea: no `User <date>:` prefix of a pasted ask, no quotes, no `new lane ...:` or `Hotfix (user ...):` label; then [the language rules](../standup/references/language.md) by mechanical rules: no notes in brackets for the orchestrator, no lint ids, `$?` in words, a `[label]` in quotes. Old lane files often keep a PR without its title: then the title comes from the squash-merge subject `type(scope): title (#N)` on the main branch (`origin/main`, else `main`). A name that still looks raw means neither had it.
- **Bookkeeping lanes.** A lane without its own PR that only holds the action items of another lane, or a finished investigate or plan lane, or a lane of no ticket and no PR closed before it was done with no work of its own (only opened or closed by the orchestrator), is no change: it is left out. With a PR it is a normal change.
- **Groups.** Day first: Still going comes first, then one block per day, newest first; under each block every item sits under its repository, with no project heading; the items are ordered by project, an item with no project last. The project is the scope of its PR title, else the one plugin or package folder its branch changes, else the one project folder (`plugins/X`, `packages/X`, ..., `archived/X`) its idea, branch or lane name names. A project name with a dash counts as a word; a plain word such as `herdr` counts only as a folder (`plugins/herdr`) or a scope (`(herdr)`).
- **Exclusions.** `exclude_projects` leaves a project out by its project: the PR scope, the branch folder or the folder the idea names. A change in such a project with no project found stays under the repository alone: tell the user, do not hide it another way.
- **Slow host.** The run reads every lane file with `yq` and asks git for each branch's folder; run it once, not in a loop.

`could not build the standup summary` means a lane file or the archive could not be read: show the message, and do not edit any file to fix it.
