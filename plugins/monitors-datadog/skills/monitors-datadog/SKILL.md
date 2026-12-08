---
name: monitors-datadog
description: Ready-made Datadog monitor lanes for herdr-graph-engineering - datadog-slo watches SLO state, error budget left, burn and links through the user's own pup login, with generic filters and thresholds. Lists the preset, shows it, and starts it with options. Use for '/monitors-datadog:monitors-datadog', 'list the Datadog monitor presets', 'start the datadog-slo monitor', 'watch our SLO error budgets', 'monitor SLO breaches', 'watch SLO budget burn'. Requires herdr-graph-engineering, pup, jq, yq and git.
---

# Datadog monitor presets

A preset is a ready-made monitor lane: its targets, interval, until, probes, checks, finding rules and data streams. This skill never starts a lane itself. It renders a preset into a start request, and the orchestrator skill `herdr-graph-engineering:orchestrate` starts the lane with its own scripts. OpenCode names a skill without its plugin: there the orchestrator skill is `orchestrate`.

Paths: `../../` is this plugin's folder. If this skill folder is a symlink (`install-skills.sh` links it), take `../../` from the real folder of the link, not from the link.

## The argument

The argument is `list`, `show NAME` or `start NAME [--lane L] [KEY=VALUE ...]`. Claude Code puts it in `$ARGUMENTS`. A client other than Claude Code leaves that placeholder as it is: then read the argument from the user's message. No argument: run `list`. The preset is `datadog-slo`.

## list and show

```bash
bash "../../scripts/preset.sh" list --repo "$(git rev-parse --show-toplevel)"
bash "../../scripts/preset.sh" show datadog-slo --repo "$(git rev-parse --show-toplevel)"
```

`list` prints one preset a line: name, source (`repo`, `user` or `plugin`) and summary. `show` prints where the file comes from and the file, with every option and its default. Both work without herdr-graph-engineering.

## start

1. **Dependencies.** Check `jq`, `yq` and `git`. Check that `pup` is installed and that the user already uses it (its own login or environment); never read, print or store a credential or token. The rendered runtime checks `pup --no-agent --read-only --org ORG auth status --site SITE` before every SLO read. When pup or its login is missing, the lane raises a `pup-access` finding under NEEDS YOU: say what is missing and that the user installs pup or runs `pup auth login --site SITE [--org ORG]` themselves. Check that the orchestrator skill is in your skill list (`herdr-graph-engineering:orchestrate`; OpenCode: `orchestrate`). Look at the skill list, never at a folder path. When it is missing, print the install command and stop:
   - Claude Code: `claude plugin install herdr-graph-engineering@development-skills` (it is installed with this plugin; a missing one means the install failed).
   - Codex: `codex plugin add herdr-graph-engineering@development-skills`, then start a new chat.
   - OpenCode: `./install-skills.sh opencode` in the marketplace checkout.
2. **Render.** Pass each option as `--set KEY=VALUE`:

   ```bash
   bash "../../scripts/preset.sh" render datadog-slo --repo "$(git rev-parse --show-toplevel)" [--lane L] [--set KEY=VALUE ...]
   ```

   It prints one JSON object: `lane`, `idea`, `inputs` (`targets`, `interval`, `until`, `source`: the preset file), `probes` (the probes file text), `probes_file`, `runtime_file`, `runtime` (the runtime helper text), `streams` and `approvals`. A `REFUSED` line names the key and the rule (exit 2): show it to the user and ask for a new value. An interval is at most 45m.
3. **The lane name.** Ask the orchestrator for its lane list (in the orchestrator chat: its lane list command; never run its scripts by path from here). When a lane that is not CLOSED has the name, propose the next free name `monitor-NAME-2`, `monitor-NAME-3`, ... (for `datadog-slo`: `monitor-datadog-slo-2`, `monitor-datadog-slo-3`), and let the user choose it or their own. Render again with `--lane` and the chosen name.
4. **Confirm.** Show the user the lane name, targets, interval, until, every probe, the finding rules, the streams and the approvals. The target and both probes run the runtime helper, which only runs read-only pup commands with `--no-agent --read-only` and the auth preflight; the approvals are those exact runtime commands. Ask once to confirm. Use AskUserQuestion in Claude Code, `request_user_input` in Codex where offered, `question` in OpenCode. Without a question tool, ask in plain text and wait for the answer.
5. **Hand off.** First write the `runtime` text to `runtime_file` and make it executable (`chmod +x`), then write the `probes` text to `probes_file`, the default probes file of the lane, so the preflight helper and the probes exist before the first check. A path into this plugin's versioned folder breaks after an update; the runtime file lives in the lane's own reports folder. Then use `herdr-graph-engineering:orchestrate` (OpenCode: `orchestrate`) in this chat to start a monitor lane with `--pattern monitor` itself, never a pattern of its own (the engine knows a monitor lane only by the pattern monitor): the rendered `lane`, `idea` as the idea, and the inputs `targets`, `interval`, `until` and `source` (the graph panel shows it as the monitor's "from:" file).
6. **Not the orchestrator chat.** Write the rendered JSON to a request file in the system temporary folder (`${TMPDIR:-/tmp}/monitor-preset-LANE.json`). Tell the user to start the orchestrator (`/herdr-graph-engineering:orchestrate`) and to give it that request file.
7. **Approvals.** The orchestrator asks the user for each command in `approvals` and stores the user's words with `monitor.sh allow --cmd "COMMAND" --words "THEIR WORDS"`. This plugin never stores an approval itself. An unapproved probe has state `needs-approval` and does not stop the other probes. The commands are fixed for a rendered lane: changing an option changes the exact command and asks for one new approval. The runtime helper is versioned in its file name, so a changed helper also gets a new approval.

## What a check reads

**Preflight first.** The target and each probe run the runtime helper, which checks that `pup` is on PATH and authenticated for the chosen site/org before any SLO read:

```bash
pup --no-agent --read-only --org '<org>' auth status --site '<site>'
```

The helper inspects only `.authenticated` in that answer. It never prints or saves the auth answer, and never reads, prints or stores a token or credential file. Its results:

| Result | Exit | Effect |
| --- | --- | --- |
| `PUP_MISSING` | 10 | no SLO endpoint is called; a `pup-access` finding (tier user) says to install pup and log in |
| `AUTH_ERROR` | 11 | no SLO endpoint is called; the finding says to run the auth status check and log in if needed |
| `AUTH_REQUIRED` | 12 | no SLO endpoint is called; the finding names the site/org and the exact `pup auth login --site SITE [--org ORG]` command to run yourself |
| `OK` | 0 | the SLO read runs and normal checks and streams resume |

A failed preflight never becomes empty or `n/a` SLO data: no table, gauge or budget line is pushed, and no SLO finding comes from a read that did not run. The finding is tier user, so it goes to NEEDS YOU. On the first check whose preflight passes, it clears by itself.

Then the two reads, each with its own preflight:

- `pup --no-agent --read-only --org '<org>' slos list ...`: the selected SLOs. The jq projection keeps only `id`, `name`, `tags`, `type`, `target`, `timeframe` and the service value. `slos list` returns creator name, email and handle: the projection drops them before anything is printed, saved, streamed or reported.
- `pup --no-agent --read-only --org '<org>' api v1/slo/search ...`: one batched status read. It returns state, SLI, error budget remaining, raw budget and burn for a page of SLOs, without one `pup slos status <id>` call per SLO. The same projection applies; no creator field is kept.

That is five pup calls a check: one auth status for the target, and one auth status plus one SLO read for each probe. `query` and `tag` reach both reads: the search joins them with one space when both are set (empty stays `query=`), and both projections also apply `tag`, `tags`, `name_regex` and `slo_ids` locally, so a status row outside the selection is not shown and never raises a finding. `list_limit` and `status_limit` bound the page sizes (at most 1000 each). A selected SLO with no status row is NOT READ, never NO DATA; narrow the filters or raise the limits when the selection seems incomplete. The monitor has no credential option: pup uses the user's existing login.

## The preset

| Preset | Watches | Main options |
| --- | --- | --- |
| `datadog-slo` | a pup/install/login preflight (a `pup-access` finding under NEEDS YOU when it fails), then SLO state, error budget left, burn and links for the selected SLOs; a table by budget left, a breached count, and findings on new breaches, budget below a bar or dropping fast, a burn match, and NO DATA after reporting | `interval` 5m, `org`, `site`, `query`, `tag`, `tags`, `name_regex`, `slo_ids`, `service_tag`, `budget_pct`, `drop_pct`, `burn`, `top`, `list_limit`, `status_limit`, `max_findings` |

Every option, its type and its default: `preset.sh show datadog-slo`. A user adds a preset with a file in `<repo>/.herdr-graph/monitor-presets/` (the team's) or `${XDG_CONFIG_HOME:-~/.config}/herdr-graph/monitor-presets/` (their own); the README of this plugin gives the schema.
