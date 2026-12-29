---
name: ingest
description: Starts, shows, steers and stops ingest lanes of the graph engineering orchestrator - a persistent lane, like a monitor, that keeps a buffer of upcoming items from one source (GitHub issues, Jira tickets or epics, ClickUp tasks, or any command that prints JSON lines) and feeds the orchestrator a regular lane for the next item when ongoing work runs out; mode propose by default, each item first waits for you. Use for '/herdr-graph-engineering:ingest', 'ingest the bug issues of this repo', 'feed lanes from Jira epic PAY-120', 'what is in the ingest buffer', 'start the next ingested item', 'stop the ingest lane'. Requires jq, yq and git.
allowed-tools: Bash, AskUserQuestion
---

# Ingest lanes

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. Where this skill says AskUserQuestion, use your client's question tool (Codex: `request_user_input` where it is offered; OpenCode: `question`); without a question tool, ask in plain text and wait for the answer. OpenCode names a skill without its plugin: there `monitors-extended:monitors` is `monitors`.

Paths are relative to this `SKILL.md`; the scripts are in `../../scripts/`. The argument is `$ARGUMENTS`: what the user wants, in their words. The whole reference is `../../references/ingest.md`.

An ingest lane runs no agent and costs no tokens: each engine tick runs `ingest.sh tick` for it. It fetches, keeps a buffer, and when the orchestrator is idle it proposes the next item (mode propose, the default) or queues its lane (mode auto). It shows in the panel's INGESTION section, under MONITORING, grouped by source. A proposal shows the ingest lane under NEEDS YOU with the options start and skip.

## Start one

1. Find the source, the scope and the query in the user's words. Ask with AskUserQuestion only for what is missing.
2. Build the adapter command:
   - When the `monitors-extended` plugin is installed, render its preset: `bash <monitors-extended>/scripts/preset.sh ingest-render NAME --scope S [--query Q] [--instance I] [--lane L] [--set KEY=VALUE]...`. The presets are `plugin-ingest-github-issues` (scope `OWNER/REPO`), `plugin-ingest-jira` (scope `project KEY` or `epic KEY-N`), `plugin-ingest-clickup` (scope `list ID`, a ClickUp token), `plugin-ingest-clickup-connector` (scope `list ID`, the ClickUp connector of the allowed Claude profile: it sets `profile=claude`, see "An adapter on a profile" in the reference) and `plugin-ingest-command` (`--source SLUG --command CMD`). Its `new` array holds the arguments of `ingest.sh new`; its `env` names the variables the adapter needs, and `requires` the tools.
   - Else take a command of the user's that prints one JSON object a line (`id` and `title`, then `url`, `body`, `priority`, `labels`, `state`, `children`), and pass `--source SLUG --scope S --command CMD`.
3. Credentials come from the environment or a connector, never in a file: never put a token, key or password in the scope, the query, the command or a setting. ingest.sh new refuses one (`SECRET`), and so does the preset render (`REFUSED`). Tell the user which variables to set (`JIRA_SITE`, `JIRA_EMAIL`, `JIRA_API_TOKEN`; `CLICKUP_TOKEN`; `gh auth login`) before the first fetch. The connector preset needs no variable: its account is the allowed profile of the data rules, and its first fetch is the user's to approve (mode propose).
4. The gate: each lane it feeds runs `lane-pattern` (default `pair`), which has a gate node. Use the approved gate command of this repository (the one the user approved for its lanes). Ask with AskUserQuestion when there is none.
5. Ask once to confirm, with AskUserQuestion: the source, the scope, the query, the lane name, the mode (propose by default; auto only on the user's word), the gate and the caps (`max-active 1`, `max-starts-per-hour 2`). Options: **Start it**, then **Change something**. No answer is no start.
6. Run `bash "../../scripts/ingest.sh" new --repo <repo> <the arguments> --gate "<approved gate>"`. `INGEST <lane> <source>/<instance>` means it runs; the next engine tick fetches. `NAME CLASH` asks for `--lane`; `MISSING GATE` for `--gate`; `BAD SLUG` names the rule.

The ingest lane never writes upstream. The setting `writeback` says who writes its tasks' statuses back: `lifecycle` (the default: the repository's lifecycle, `../../references/lifecycle.md`, through the protected write path and the user's allow) or `none` (read only). To have statuses written, set up a lifecycle with the `lifecycle` skill; never offer another way.

## Steer one

| The user wants | Run |
| --- | --- |
| what it holds | `bash "../../scripts/ingest.sh" status --repo <repo> --lane L`, `items --lane L [--stage buffered\|consumed\|archived]`, `list` |
| the next item now | `bash "../../scripts/ingest.sh" start --repo <repo> --lane L [--item ID]` (the open proposal first; no idle trigger, no caps: it is the user's word) |
| skip an item | `bash "../../scripts/ingest.sh" skip --repo <repo> --lane L --item ID --reason WHY` |
| answer a proposal | `bash "../../scripts/lane.sh" answer --repo <repo> --lane L --id N --text start`, or `--text "skip: why"` |
| a setting | `bash "../../scripts/ingest.sh" set --repo <repo> --lane L --key KEY --value V` (the table is in `../../references/ingest.md`); `mode auto` only on the user's word |
| fetch now | `bash "../../scripts/ingest.sh" fetch --repo <repo> --lane L` |
| stop it | `bash "../../scripts/ingest.sh" stop --repo <repo> --lane L`: DONE, its files stay |
| run a stopped one again | `bash "../../scripts/ingest.sh" resume --repo <repo> --lane L`: MONITORING again, its buffer and board as they were |
| close it | `bash "../../scripts/ingest.sh" close --repo <repo> --lane L --yes`, after the user's yes: stopped first, then CLOSED |

A proposal is the user's (`limit`: they chose the mode `propose`); with AFK on it waits under NEEDS YOU, and the item stays in the buffer. An ingest lane never stops or closes by itself, also with auto-close on.

## What each line means

| Line | Meaning |
| --- | --- |
| `DID L fetched N new, R refreshed, D dropped, S skipped` | a fetch ran; `skipped` items were claimed by another ingest lane |
| `DID L proposed ID` | the item waits in NEEDS YOU for start or skip |
| `DID L queued lane X for ID` | a regular lane was queued; the engine starts it when an agent slot is free |
| `WAIT L not idle: ...`, `WAIT L max-active N reached ...` | the idle trigger or a cap holds the next item |
| `WAIT L fetch failed (N in a row): WHY` | the adapter failed; after `error-ask-after` failures the user is asked once |
| `DID L archived ID (merged)` | the fed lane is DONE or closed; its item is in the archive |

Say in one line what runs, what it fetched and what waits for the user.
