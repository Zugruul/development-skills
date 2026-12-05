# monitors-extended

Ready-made monitor lanes for the `monitor` pattern of `herdr-graph-engineering`. A **preset** holds a monitor lane's targets, interval, until, probes, checks, finding rules and data streams. The presets:

| Preset | Watches | Default interval |
| --- | --- | --- |
| `plugin-health` | the herdr-graph engine of this repository: one loop, top-level ticks, the tick lock, the view age, load, orphans, zombies, the graph panel's memory | 15m |
| `plugin-panel-truth` | the graph panel's screen against `view.json`: every open lane once, in the right group, true counts, a fresh view | 30m |
| `plugin-perf` | host and process performance of the processes you name: CPU, RSS, process counts, load, memory, zombies, disk growth | 5m |
| `monitor-system-metrics` | host metrics on Linux, macOS, WSL (the Linux VM and its Windows host) and Windows (Git Bash): CPU, memory, disk per mount, load, temperatures; n/a where a platform has no such metric | 5m |

The default lane name is `monitor-NAME`, with 2 exceptions: `plugin-panel-truth` starts `monitor-plugin-panel` (a lane name has at most 24 characters), and `monitor-system-metrics` starts `monitor-system-metrics`.

The plugin never copies the monitor pattern, its role or `monitor.sh`, and never calls a script of herdr-graph-engineering by path. Its skill renders a preset into a start request, and the orchestrator (`herdr-graph-engineering:orchestrate`) starts the lane with its own scripts. Every read still passes the read-only guard of `monitor.sh`.

Needs: `herdr-graph-engineering`, `bash`, `jq`, `yq`, `git`.

The presets `plugin-health` and `plugin-panel-truth` read the tick lock, the view age and the load through the read kind `graph: health` of herdr-graph-engineering (one stable JSON object, version 1), never through its file layout. An older herdr-graph-engineering without that read kind gives those probes an `error` (unknown read kind): update it.

## Use

`/monitors-extended:monitors list`, `show NAME`, or `start NAME [--lane L] [KEY=VALUE ...]`. For example `start plugin-perf process_regex=node cpu_pct=80`. The skill checks the options, proposes a free lane name (`monitor-plugin-perf-2` when `monitor-plugin-perf` is open), shows everything once to confirm, and hands the start to the orchestrator in the same chat. Outside the orchestrator chat it writes a request file for it.

Nothing is tied to one machine: paths, the user name, the OS and the CPU count are filled in at render time, the panel is found at read time (`panel:`), and every threshold is an option.

## Options

`bash scripts/preset.sh show NAME` prints every option with its type, default and help. Types: `duration` (`30s`, `15m`, `2h`), `int`, `mb`, `regex` (an extended regular expression), `path-list` (paths separated by `:`), `time` (ISO-8601 UTC such as `YYYY-MM-DDTHH:MM:SSZ`, or `7d`, `12h` from the start), `bool`. A default `auto` is found at render time: the CPU count, 7 days from the start, herdr's plugin folder.

`render` refuses, with a message that names the key and the rule:

- an unknown key, or a value of the wrong type;
- a value with a single quote, a newline or another control character (probe reads keep option values inside single quotes);
- a `--lane` that is no lowercase slug of at most 24 characters;
- an interval over 45m: the monitor stuck rule pings a monitor whose last check line is older than 60 min.

`plugin-perf` notes: `all_users=true` reads every user's processes (`ps -e`); the default is the user who runs the lane. The own-line filter (`grep -v -e grep -e 'bash -c'`) also hides a watched process whose own command line starts with `bash -c`. On macOS the memory probe reads `vm_stat` only with `macos_mem=true` and the user's approval.

`monitor-system-metrics` notes: the OS variant is found at render time (`--os linux|macos|wsl|windows` sets it). A metric that cannot be read gives `n/a: <why>` and never fails the check: a tool that is not installed renders its probe as a read that prints that line, and so do temperature files that do not exist. Render again after you install a tool. The reads that need your approval once: `sensors` (Linux), `vm_stat` and `pmset -g therm` (macOS), and the four `powershell.exe` CIM reads of the Windows host (WSL and Windows). `windows_host=false` drops them: on WSL the Linux reads stay; on Windows CPU, memory and temperatures give `n/a: windows_host=false: ...`, and `df` gives the disks. On WSL a `/mnt/X` mount and the `win-disk` drive `X:` are one drive: one row and at most one finding. CPU on Linux is the change of `/proc/stat` since the last check, so the first check gives `n/a: first sample`. macOS gives no temperature without root: `powermetrics` needs sudo and is skipped, and `pmset -g therm` gives the thermal warning levels. `MSAcpi_ThermalZoneTemperature` answers on most Windows hosts only to an administrator: n/a then. `wmic` is not used: current Windows releases remove it.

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
| `options` | `key`, `default`, `type`, `help` |
| `targets` | one or more `cmd:` reads, with no `;` (the monitor splits targets on it) |
| `probes` | the monitor probe format (`name`, `read`, `parse`, `test`, `stage`, `every`, `limit`), plus `os` for a variant (`linux`, `macos`, `wsl`, `windows`, or a list; `linux` is kept on `wsl` too), `when: BOOL-OPTION` (kept when the option is true), `unless: BOOL-OPTION` (kept when it is false), `each: PATH-LIST-OPTION` (with `{n}` and `{path}`), `requires: [TOOL, ...]` (a tool that is not installed renders the probe as `n/a: TOOL is not installed`), `files: "GLOB ..."` (the readable files found at render time fill `{files}`, single-quoted; none gives `n/a: no file matches ...`) and `approve: true` (the rendered read joins `approvals`) |
| `checks`, `findings` | the text the monitor agent follows at each check, and the finding rules in general words |
| `streams` | `id`, `kind`, `title`, `unit`, `from`: the data streams the agent pushes (`monitor.sh push`) |
| `approvals` | reads that need the user's approval once, as exact commands (a string, or `cmd` with `os` and `when`) |

Placeholders in braces are filled at render time: `{user}`, `{gcd}` (the git common dir), `{repo}`, `{ps}` (`-u USER`, or `-e` with `all_users=true`), `{files}` (with `files:`) and every option key. Write a path placeholder inside single quotes (`'{gcd}/herdr-graph'`), so a path with a space stays one word. render refuses a repository path with a quote, a backslash or a control character.

```yaml
name: disk
summary: The size of the build folder.
lane: monitor-disk
options:
  - {key: interval, default: 15m, type: duration, help: wait between checks}
  - {key: until, default: auto, type: time, help: end time}
targets:
  - "cmd: du -sk '{repo}/build' | cut -f1"
probes:
  - {name: build-size, read: "cmd: du -sk '{repo}/build' | cut -f1", stage: disk}
checks: |
  - build-size: the size in KB; growth of more than 1 GB a day is a finding.
findings: |
  - The build folder grows more than 1 GB a day (tier user).
streams:
  - {id: size, kind: line, title: Build folder, unit: KB, from: build-size}
  - {id: alerts, kind: alert, title: Findings, unit: "", from: one alert for each finding}
approvals: []
```

### Probe rules

- **P1. A process read counts each real process once.** A `cmd:` read runs as `bash -c "<read>"`, so the `bash -c` line and each `grep` or `awk` of the pipe hold the read's own text. Use a field test in `awk` on the `args` fields, or `grep -v -e grep -e 'bash -c'`. A bash script forks subshells with its own `args`: a count keeps only top-level processes (in `awk`, keep `p[pid] = ppid` and count each pid whose ppid is not in `p`).
- **P2. Every read passes the guard** (`monitor.sh guard --cmd "..."` prints `ALLOWED`), or is listed in `approvals`.
- **P3. No `judge` on a read that `monitor.sh` runs** (`cmd:`, `file:`, `panel:`): it never runs such a read and stops the probes after it. An age, a difference or a growth that the agent computes uses a probe with no `parse` and no `test`. A test never does time arithmetic.
- **P4. A read that may find nothing is no error.** Read the parent folder of a path that may be missing and filter it.
- **P5. A read fits in its probe line**: 20 lines of evidence, 400 characters a line, 500 bytes of value. End a long read in `head -n N` (N at most 20), sorted first when the order matters, and `cut -c1-300`. A read that needs the whole text (the panel screen) sets `save: true`: `monitor.sh` writes the whole masked read to the lane's reads folder and the probe line gives only its path, size and sha256; the agent reads the file once a check. `save` is `true` or `false`, never a path. A `regex:` or `text:` parse also sees the whole text, for one fact. `save` needs a herdr-graph-engineering release with `monitor.sh probe --save`.

Re-raise bars: a routed finding is raised again only when its value passes the last raised value plus the preset's bar, never for small rises.

## Ingest presets

Ingest presets feed an ingest lane of herdr-graph-engineering (its `references/ingest.md` and its skill `herdr-graph-engineering:ingest`): a persistent lane that keeps a buffer of upcoming items from one source and feeds the orchestrator a regular lane for the next item when ongoing work runs out.

| Preset | Source | Scope | Query | Environment |
| --- | --- | --- | --- | --- |
| `plugin-ingest-github-issues` | open GitHub issues through `gh issue list` | `OWNER/REPO` | a gh search, like `is:open label:bug` | `gh auth login` |
| `plugin-ingest-jira` | open Jira Cloud issues through the REST search; an epic prints one line with its children | `project KEY` or `epic KEY-N` | JQL added with AND | `JIRA_SITE`, `JIRA_EMAIL`, `JIRA_API_TOKEN` |
| `plugin-ingest-clickup` | open ClickUp tasks of one list | `list ID` | extra list API parameters, like `tags[]=agent` | `CLICKUP_TOKEN` |
| `plugin-ingest-command` | any command that prints one JSON item a line | free text | free text | what the command needs |

`bash scripts/preset.sh ingest-render NAME --scope S [--query Q] [--instance I] [--lane L] [--set KEY=VALUE]...` prints one JSON object. Its `new` array holds the arguments of `ingest.sh new`; the orchestrator adds `--repo` and the approved `--gate`. Its `env` names the variables the adapter reads, and `requires` the tools.

- The rendered command holds no value of the user: it reads `INGEST_SCOPE`, `INGEST_QUERY` and `INGEST_LIMIT` at run time, so no value is ever run as code.
- Credentials come from the environment or a connector, never from a file. A value that looks like a token, key or password is refused.
- Ids are qualified and lowercase where the source ignores case: `github:owner/repo#905`, `jira:<site>:PAY-131`, `clickup:<list>:<task>`.
- Priority is a number, lowest first: a GitHub label `P1` or `priority:1`, the Jira priority id, the ClickUp priority (1 urgent to 4 low).
- `writeback` stays off: nothing is posted upstream.
- Your own ingest presets go in `<repo>/.herdr-graph/ingest-presets/` or `${XDG_CONFIG_HOME:-~/.config}/herdr-graph/ingest-presets/`: `name`, `summary`, `source`, `scope`, `scope_pattern` (an extended regular expression), `query`, `requires`, `env` and `command`.

## Clients

| | Claude Code | Codex | OpenCode |
| --- | --- | --- | --- |
| Install | `claude plugin install monitors-extended@development-skills`; it installs herdr-graph-engineering with it | `codex plugin add herdr-graph-engineering@development-skills`, then `codex plugin add monitors-extended@development-skills`: Codex does not install dependencies | a clone, then `./install-skills.sh opencode --global` (it links every plugin) |
| Skill name | `monitors-extended:monitors` | `monitors-extended:monitors` | `monitors` |
| Orchestrator skill | `herdr-graph-engineering:orchestrate` | the same | `orchestrate` |
| Argument | `$ARGUMENTS` | read from the user's message | the same as Codex |
| Question | AskUserQuestion | `request_user_input` where offered, else plain text | `question` |

The plugin has no hooks, so it has no OpenCode plugin. When herdr-graph-engineering is missing, `list` and `show` still work; `start` prints the install command and stops.

**Tested**: `tests/run-tests.sh` (hermetic: scratch HOME and XDG folders, a stub `ps`, stub tools and fixture `/proc` and `/sys` files for `monitor-system-metrics`; stub `gh` and `curl` for the ingest adapters, no network; `HERDR_PRESET_TOOL_PATH` and `HERDR_PRESET_ROOT` point its tool and file lookups at them) and the repository's `.github/tests` section, which runs every rendered read through `monitor.sh guard` and each probes file whole through `monitor.sh probe` on a scratch monitor lane with a stub `herdr`. Not run: a real start from Claude Code, Codex or OpenCode.

## Scripts

| Script | What it does |
| --- | --- |
| `scripts/preset.sh list\|show\|check\|render` | Finds presets (repo, user, plugin), checks the schema, checks the options and renders the start request as JSON. Bash 3.2, `jq`, `yq`, `git`. |
| `scripts/preset.sh ingest-list\|ingest-show\|ingest-render` | The same for the ingest presets: renders the arguments of `ingest.sh new`. |
