# monitors-datadog

Ready-made Datadog monitor lanes for the `monitor` pattern of `herdr-graph-engineering`. A **preset** holds a monitor lane's targets, interval, until, probes, checks, finding rules and data streams. This plugin starts with one preset:

| Preset | Watches | Default interval |
| --- | --- | --- |
| `datadog-slo` | the selected Datadog SLOs: a table by error budget left, a breached count and the lowest budget left; findings for a new breach, budget below a bar, a fast budget drop, a burn level, and NO DATA after a reporting check | 5m |

The default lane name is `monitor-datadog-slo`.

The plugin never copies the monitor pattern, its role or `monitor.sh`, and never calls a script of herdr-graph-engineering by path. Its skill renders the preset into a start request, and the orchestrator (`herdr-graph-engineering:orchestrate`) starts the lane with its own scripts. Every read passes the read-only guard of `monitor.sh`.

Needs: `herdr-graph-engineering`, `pup`, `bash`, `jq`, `yq`, `git`. `pup` uses the user's existing login. The preset has no credential option: it never reads, prints or stores a credential or token, and it never runs an auth command.

## Use

`/monitors-datadog:monitors-datadog list`, `show datadog-slo`, or `start datadog-slo [--lane L] [KEY=VALUE ...]`. The skill checks the options, proposes a free lane name (`monitor-datadog-slo-2` when `monitor-datadog-slo` is open), shows everything once to confirm, and hands the start to the orchestrator in the same chat. Outside the orchestrator chat it writes a request file for it.

Nothing is tied to one organization: the Datadog site and pup org session, the query, the tag filters, the name regex, the ids, the service tag, the thresholds, the interval and the top N are options with neutral defaults. `bash scripts/preset.sh show datadog-slo` prints every option with its type, default and help.

A running preset shows as one line in the MONITORING group of the graph panel. Its table, gauge and lines show in the data pane (`D` on its row).

## The reads and their approvals

A check makes **five pup calls**, no more, whatever the number of SLOs: the preflight target (one `auth status`), plus one `auth status` and one SLO read in each of the two probes. There is no `pup slos status <id>` call and no per-SLO fan-out.

| Read | What it does |
| --- | --- |
| target: `<runtime> auth '<org>' '<site>'` | checks that `pup` is on PATH and authenticated for the site/org; it runs before the probes in `monitor.sh check` |
| `slo-list`: `<runtime> list '<org>' '<site>' '<query>' '<tag>' '<name_regex>' '<slo_ids>' '<tags>' '<service_tag>' '<list_limit>'` | the same preflight, then one `pup slos list` page, projected to the selected fields |
| `slo-status`: `<runtime> status '<org>' '<site>' '<query>' '<tag>' '<name_regex>' '<slo_ids>' '<tags>' '<service_tag>' '<status_limit>'` | the same preflight, then one batched `pup api v1/slo/search` page with state, SLI, error budget and burn |

`<runtime>` is `runtime_file` from the render: `<lane reports folder>/<lane>-pup-gate-<version>.sh`. The render also carries the `runtime` text; the skill writes it, makes it executable and writes the probes file before the lane starts. The version in the name means a changed helper gets a new approval instead of inheriting an old one. The helper is `scripts/pup-gate.sh`, and it only runs `pup --no-agent --read-only ... auth status`, `pup --no-agent --read-only ... slos list` and `pup --no-agent --read-only ... api v1/slo/search`, each piped to `jq` (a read filter the guard accepts). There is no `bash -c`, no redirect, no command substitution in the probe command, and no per-SLO loop.

**Preflight.** `pup auth status` is the cheapest read-only check of the user's existing login. The helper runs it with `--no-agent --read-only`, the chosen `--org` and `--site`, captures the answer, and only checks `.authenticated == true`. It never prints or saves that answer, and it never reads, prints or stores a token or credential file. Each probe runs this check before its SLO endpoint:

| Result | Exit | What the monitor does |
| --- | --- | --- |
| pup is not on PATH | 10, `PUP_MISSING` | no SLO read runs; one `pup-access` finding (tier user) says to install pup and then log in |
| `pup auth status` failed or gave no readable answer | 11, `AUTH_ERROR` | no SLO read runs; the finding says to run the auth status check and log in if needed |
| `.authenticated` is false | 12, `AUTH_REQUIRED` | no SLO read runs; the finding names the site/org and the exact `pup auth login --site ... [--org ...]` command to run yourself |
| `.authenticated` is true | 0 | the SLO read runs, its projected JSON is saved, and the normal streams and findings resume |

A failed preflight never turns into empty or `n/a` SLO data: the table, gauge and budget line are not pushed, and no SLO finding is raised from a read that did not run. The finding is tier user, so the orchestrator routes it to NEEDS YOU. On the first check whose preflight passes, the finding clears by itself and normal checks resume. The target and both probes all carry this check, so a missing or expired login cannot let an SLO read slip through.

`pup api` is still the pup CLI with the user's own login and the same two safety flags, and the search endpoint is the one batched status read that returns the SLOs with their `overall_status` and burn. `query` and `tag` reach both reads: the list uses `--query` and `--tags-query`, and the search sends them as one query string (`query` and `tag` joined by a single space when both are set; an empty pair stays `query=`). Both jq projections also apply `tag`, `tags`, `name_regex` and `slo_ids` locally, so a status row outside the selection is never shown and never raises a finding. One `api` page holds at most `status_limit` statuses (1-1000, default 100), and the list at most `list_limit` (1-1000, default 100). A selected SLO with no status row is NOT READ: it is never called NO DATA and raises no finding. Narrow the filters or raise the limits when the selection seems incomplete.

The guard does not know the runtime helper's path, so each of the three exact rendered commands (the target and the two probes) needs the user's approval once. The rendered `approvals` array holds them. They are shown at lane confirmation and stored by the orchestrator with `monitor.sh allow --cmd "COMMAND" --words "THEIR WORDS"`; this plugin never stores an approval. Changing an option changes the command and therefore asks for a new approval. A read that is refused, needs approval or errors is reported, never turned into SLO data.

### Personal data

`slos list` and the search response both include the creator's name, email and handle. Every probe pipes its raw response through a jq whitelist before anything is printed or saved: the list keeps only `id`, `name`, `tags`, `type`, `target`, `timeframe` and the service value; the status read keeps only those plus `state`, `sli`, `budget_left`, `budget_unit`, `burn`, `burn_timeframe` and `link`. The target prints only the fixed preflight result (`OK`, `PUP_MISSING`, `AUTH_ERROR` or `AUTH_REQUIRED`), never the auth response. No creator, email, handle, user id, description, query text or metric query is in a probe output, saved read, stream, finding or report. All filters are applied to those projected fields or passed to pup as arguments. Tests use synthetic ids, names, tags and fixture-only addresses.

## Options

`bash scripts/preset.sh show datadog-slo` prints the options with their types, defaults and help. Types:

| Type | Meaning |
| --- | --- |
| `duration` | `30s`, `15m`, `2h`; an interval is at most `45m` |
| `time` | ISO-8601 UTC such as `YYYY-MM-DDTHH:MM:SSZ`, or `7d`, `12h` from the start; `auto` is 7 days |
| `int` | a whole number with no leading zero, within the option's `min` and `max` |
| `bool` | `true` or `false` |
| `text` | any text without a single quote, newline or control character, up to 300 characters; empty is allowed |
| `host` | a host name such as `datadoghq.com` |
| `tag-key` | letters, digits, dots, underscores and dashes, for example `service` |
| `id-list` | comma-separated ids of letters, digits, dots, underscores and dashes, or empty; spaces around a comma are dropped |
| `match` | a regular expression that both `grep -E` and jq accept, or empty (the readers match it with jq, case ignored); `\<` and `\>` are refused, write `\b` |

The main filters are `org` (the named pup session, empty uses the current login), `site` (for links and the auth check), `query` (server-side search on both reads), `tag` (one tag sent to both reads and applied locally), `tags` (all required locally on both reads), `name_regex` (case-insensitive local regex) and `slo_ids` (local id selection). `service_tag` chooses the tag key shown as the service column; an SLO without it shows `-`. The findings use `budget_pct`, `drop_pct`, `burn` (a level regex, empty turns the burn rule off) and `max_findings`. `top` limits the table rows.

`render` refuses, with a message that names the key and the rule:

- an unknown key, or a value of the wrong type or outside its `min`/`max`;
- a value with a single quote, a newline or another control character (probe reads keep option values inside single quotes);
- a `--lane` that is no lowercase slug of at most 24 characters;
- an interval over 45m: the monitor stuck rule pings a monitor whose last check line is older than 60 min.

## Streams and findings

The probes save two whole projected JSON arrays (the reads are bounded, and the probe line itself stays short). A check joins them by id, sorts by error budget left with NO DATA and NOT READ last, and pushes:

| Stream | Kind | What it holds |
| --- | --- | --- |
| `slos` | table | the top `top` rows: name, service, state (`OK`, `WARNING`, `BREACHED`, `NO DATA`), target/timeframe, budget left % and the SLO link |
| `breached` | gauge | the count of BREACHED states; 0 is a value |
| `budget-left` | line | the lowest numeric error budget left, n/a when no status has one |
| `log` | log | one line a check: selected count, read status count, breached count, lowest budget left and any n/a reason |
| `alerts` | alert | one alert record for each raised finding |

The finding rules, applied to the current check and the previous check's states and budgets kept in the lane:

- pup is missing, its auth check fails, or it is not authenticated for the site/org: one `pup-access` finding (tier user, so NEEDS YOU) with the marker and the exact install/login action; it clears by itself on the first successful preflight, and a blocked check pushes no SLO table, gauge or budget line;
- an SLO is newly BREACHED (it was not BREACHED at the previous check);
- its error budget left is below `budget_pct`;
- its error budget left dropped by at least `drop_pct` points since the previous check;
- its burn rate level matches `burn`;
- it reports NO DATA after reporting OK, WARNING or BREACHED at the previous check.

At most `max_findings` findings are raised a check, most severe first. A first check has no previous values: only a breach, a budget below the bar and a burn match count. The monitor's standard re-raise rule then applies: a routed finding is raised again only when its value passes the last raised value plus its bar, never for small rises.

## Add your own preset

Put a file `NAME.yaml` in one of these folders. The first match wins:

1. `<repo>/.herdr-graph/monitor-presets/` (the team's presets, committed)
2. `${XDG_CONFIG_HOME:-~/.config}/herdr-graph/monitor-presets/` (your own)
3. this plugin's `presets/`

`preset.sh list` marks a preset that overrides a plugin preset. `preset.sh check FILE` checks the schema.

| Field | What it holds |
| --- | --- |
| `name`, `lane` | the preset id and the default lane name (`monitor-NAME`), lowercase slugs |
| `summary` | one line for `list` |
| `options` | `key`, `default`, `type`, `help`; an `int` may have `min` and `max` |
| `targets` | one or more `cmd:` reads, with no `;` (the monitor splits targets on it) |
| `probes` | the monitor probe format (`name`, `read`, `parse`, `test`, `stage`, `every`, `limit`, `save`), plus `requires: [TOOL, ...]` (a missing tool renders the probe as `n/a: TOOL is not installed`) and `approve: true` (the rendered read joins `approvals`) |
| `checks`, `findings` | the text the monitor agent follows at each check, and the finding rules in general words |
| `streams` | `id`, `kind`, `title`, `unit`, `from`: the data streams the agent pushes (`monitor.sh push`) |
| `approvals` | reads that need the user's approval once, as exact commands (a string, or an object with `cmd`) |

Placeholders in braces are filled at render time: `{user}`, `{gcd}` (the git common dir), `{repo}`, `{runtime}` (the runtime helper path), `{window_s}` and `{window_m}` (the interval plus 60 s), and every option key. Write a path placeholder inside single quotes (`'{gcd}/herdr-graph'`), so a path with a space stays one word. Render refuses a repository path with a quote, a backslash or a control character.

### Probe rules

- **P2. Every read passes the guard** (`monitor.sh guard --cmd "..."` prints `ALLOWED`), or is listed in `approvals`.
- **P3. No `judge` on a read that `monitor.sh` runs** (`cmd:`, `file:`, `panel:`): it never runs such a read and stops the probes after it. An age, a difference or a growth that the agent computes uses a probe with no `parse` and no `test`.
- **P5. A read fits in its probe line**: 20 lines of evidence, 400 characters a line, 500 bytes of value. A read that needs the whole text, such as these JSON arrays, sets `save: true`: `monitor.sh` writes the whole masked read to the lane's reads folder and the probe line gives only its path, size and sha256; the agent reads the file once a check. `save` is `true` or `false`, never a path.

## Clients

| | Claude Code | Codex | OpenCode |
| --- | --- | --- | --- |
| Install | `claude plugin install monitors-datadog@development-skills`; it installs herdr-graph-engineering with it | `codex plugin add herdr-graph-engineering@development-skills`, then `codex plugin add monitors-datadog@development-skills`: Codex does not install dependencies | a clone, then `./install-skills.sh opencode --global` (it links every plugin) |
| Skill name | `monitors-datadog:monitors-datadog` | `monitors-datadog:monitors-datadog` | `monitors-datadog` |
| Orchestrator skill | `herdr-graph-engineering:orchestrate` | the same | `orchestrate` |
| Argument | `$ARGUMENTS` | read from the user's message | the same as Codex |
| Question | AskUserQuestion | `request_user_input` where offered, else plain text | `question` |

The plugin has no hooks, so it has no OpenCode plugin. When herdr-graph-engineering is missing, `list` and `show` still work; `start` prints the install command and stops.

**Tested**: `tests/run-tests.sh` (hermetic: scratch HOME and XDG folders, a synthetic fixture and a stub `pup`, no live Datadog and no network) and the repository's `.github/tests` section, which runs every rendered read and the target through `monitor.sh guard` and each probes file through `monitor.sh probe` on a scratch monitor lane with a stub `pup` and a stub `herdr`. Not run: a real start from Claude Code, Codex or OpenCode, and a read against a real Datadog organization.

## Scripts

| Script | What it does |
| --- | --- |
| `scripts/preset.sh list\|show\|check\|render` | Finds presets (repo, user, plugin), checks the schema, checks the options and renders the start request as JSON, with the runtime helper text and path. Bash 3.2, `jq`, `yq`, `git`. |
| `scripts/pup-gate.sh` | The runtime helper the skill writes to the lane's reports folder: preflight (`pup` on PATH, then `auth status`), then the projected list or batched status read. Bash 3.2, `jq`, `pup`. |
