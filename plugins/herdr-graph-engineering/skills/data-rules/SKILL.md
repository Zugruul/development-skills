---
name: data-rules
description: Sets up and shows the data rules of this computer for graph engineering - whether agents here may handle PHI, PII or BAA-only data, which agent profiles may, and which sources and vendors hold it; the setup runs in a terminal with a typed confirmation, and the answer none may come from a chat question. Use for '/herdr-graph-engineering:data-rules', 'set the data rules', 'we handle PHI', 'no PHI on this computer', 'show the data rules', 'mark Datadog as protected'. Requires jq and yq.
allowed-tools: Bash
---

# Data rules

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message.

Paths are relative to this `SKILL.md`; the script is `../../scripts/data-rules.sh`. The argument is `$ARGUMENTS`: what the user wants, in their words. The whole reference is `data-rules.md`.

The data rules are per computer, in the user's config folder, never in a repository. Until they are set, no ingest lane, no monitor read of an outside system and no agent call to a built-in vendor (Datadog, Sentry, ClickUp, Jira) runs.

## Show them

Run `bash "../../scripts/data-rules.sh" status` and give the user its lines as they are: `STATE`, the profiles, the marks, `NEXT`.

## Set them up from this chat (the answer none only)

When the user wants the setup from the chat (not in a terminal), ask one question with the client's question tool (`AskUserQuestion` in Claude Code, `question` in OpenCode, `request_user_input` in Codex when it is offered; without a question tool, ask in plain text with lettered options, end your turn and wait), TL;DR first: "May agents on this computer handle PHI, PII or BAA-only data?" Options:

- "None (Recommended)": no agent on this computer handles PHI, PII or BAA-only data.
- "Some (terminal setup)": some profiles may; that setup runs in a terminal.

On "None", run `bash "../../scripts/data-rules.sh" setup --none --words "<the user's answer, as they gave it>"`, then `status`. On "Some", give the terminal command of the next section. Never write `--words` from your own reasoning: only the user's answer. The script refuses `--words` without `--none` (`WEAKENING`) and refuses it under AFK (`AFK`). It keeps the file's marks and confirmed declarations.

## Set them up (the first time, or a weakening change)

The setup is a dialog in a terminal. The typed text goes straight to the script, with no model between. Never run this setup yourself, and never ask the user to type the confirmation in this chat: the tool guard denies an agent's setup, except `setup --none --words` (previous section).

1. Tell the user, in these words: "The data rules are set in a terminal, not in this chat: never type protected text or the confirmation line here."
2. Give the command to run in a terminal that the user opens (a Herdr popup pane, or their own terminal): `bash "<the absolute path of ../../scripts>/data-rules.sh" setup`. This is a different case from a prepared terminal: no agent may start or prepare this setup, so you make no pane and no item for it.
3. Say what the dialog asks: "Do you handle PHI or PII, or must some tasks use a specific agent because of a BAA?" No: the user types `none`. Yes: the user picks the profiles that may handle protected data, the tags (`phi`, `pii`, `baa`), types the confirmation line the dialog shows, then marks the protected sources and vendors.
4. When the user says it is done, run `status` and show the state.

A weakening change of confirmed rules (remove a mark, declare a source that reads `none`, a numbers release, a sanitizer allow-list that keeps a field more) also needs the typed line in a terminal: give the user the `mark ... --remove`, `declare ...` or `keep ...` command to run there.

## Mark a lane

When the user says a lane's work holds protected data, mark the lane: `bash "../../scripts/lane.sh" mark --lane L --tags T --from "<the user's words>"` (`phi`, `pii`, `baa`). A mark is never removed while the lane is open. Each node of the lane then starts only on a profile that may handle the tags, and the engine stops an agent of the lane on any other profile. When no profile may, the node waits and the user sees `No allowed profile` under NEEDS YOU.

## A stricter change from this chat

A change that only makes the rules stricter (a new mark, a declaration that reads a marked system; a name with no mark is refused with `NOT MARKED`) can run from this chat with the user's own words: `bash "../../scripts/data-rules.sh" mark --vendor NAME --tags T --words "<the user's words>"` or `declare --source L --reads NAME --cmd CMD --words "<the user's words>"`. The words are recorded `via: chat`.

- Only the user's words: never write `--words` from your own reasoning.
- Never under AFK: the script refuses it (`AFK`). The change waits for the user.
- A weakening change through `--words` is refused (`WEAKENING`): give the terminal command instead.

## Ingest items and task text

On a computer that handles protected data, ingest lanes sanitize each item of a marked source before the buffer: the allow-list of the source (`sources.<name>.keep`), typed placeholders such as `[email]`, `[phone]` and `[person]` in the free text, and a refusal of an item that still holds a dropped value. No raw item is stored, so any agent can work from the buffer ([The intake sanitizer](../../references/data-rules/07-the-intake-sanitizer.md#the-intake-sanitizer)).

- A narrower allow-list from this chat, with the user's own words: `bash "../../scripts/data-rules.sh" keep --source NAME --fields a,b,c --words "<the user's words>"`. A list with a field more is weakening: give the user the command to run in a terminal, without `--words`.
- When the user wants to start a lane from task text that may hold protected data, do not ask for the text in this chat. Give the command to run in a terminal: `bash "<the absolute path of ../../scripts>/data-rules.sh" new-lane --repo DIR --lane NAME --gate "<the approved gate>"`. It reads the text, sanitizes it, and makes the lane.
- After a marked ingest lane stops, the user may remove its stored items: `bash "../../scripts/data-rules.sh" purge --repo DIR --lane L`.

## Protected data the orchestrator needs

When the orchestrator itself needs data from a marked source or vendor (ClickUp tasks, Datadog logs) and its own profile may not read it, it never reads the source: `bash "../../scripts/data-rules.sh" protected-request --repo DIR --source S --what "<ids and fields only>" --why "<why>"`. It makes a protected lane for the request and puts it under NEEDS YOU for the user's Allow once or Deny; the fetch agent on the allowed profile reads it, read only, and the lane's node ends with the checked inbox file as its ref: read only that file ([Protected requests](../../references/data-rules/08b-protected-from-the-orchestrator.md#protected-requests-from-the-orchestrator)). `DATA DIRECT`: read the source directly. `NO PROFILE`: tell the user which profile is missing.

A write upstream (a status change, a label, a comment from a template) goes the same way, one per request: `bash "../../scripts/data-rules.sh" protected-request --repo DIR --source S --action status|label|comment --item ID --value V [--var KEY=VALUE]... --why "<why>"`. Each write waits for the user's Allow once, also under a standing rule and never under AFK. `ACTION NOT ALLOWED`: the user allows that kind for the source in a terminal (`data-rules.sh allow-action`); never ask them to type it here. A comment is only `template:NAME`, a file of the user's in `~/.config/herdr-graph/action-templates/` ([Protected writes](../../references/data-rules/08b-protected-from-the-orchestrator.md#protected-writes-from-the-orchestrator)). A lane's lifecycle sets its stage statuses the same way (`--lifecycle NAME --lane L`); they go without a question only after the user ran `data-rules.sh allow-lifecycle --source S --lifecycle NAME` in a terminal, and only while the lifecycle file is unchanged ([lifecycle.md](../../references/lifecycle.md)). Never ask them to type it here.
