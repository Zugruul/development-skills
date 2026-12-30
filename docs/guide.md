# Install, update and use

Purpose: the full install, update and uninstall steps for each client, the plugin details, and how to work on this repository.

Back to the [README](../README.md).

## Client support

| Plugin | Claude Code | Codex | OpenCode |
| --- | --- | --- | --- |
| `herdr` | full | full | full (skill names without the plugin prefix) |
| `herdr-graph-engineering` | full | works; no hook for the client's own error (screen instead), no waiter (the Herdr plugin wakes it), hooks need your trust | full, through the plugin's OpenCode plugin |
| `monitors-extended` | full | works; install herdr-graph-engineering first (Codex installs no dependencies) | full (skill name `monitors`) |
| `monitors-datadog` | full | works; install herdr-graph-engineering first (Codex installs no dependencies) | full (skill name `monitors-datadog`) |
| `ui-design` | full | works; the agent does not wake by itself on your pick | works; the same as Codex, and no resume command on the page |

"Full" means that every feature has a way to work in that client. No client was run against a live Herdr. Each plugin's README has a `## Clients` section with the detail and what was tested. Versions used: Claude Code 2.1.332, Codex 0.165.0, OpenCode 1.19.4.

## Install

Use one install method per client. Two methods give duplicate skills.

### Claude Code

1. Add the marketplace:

   ```bash
   claude plugin marketplace add Zugruul/development-skills
   ```

2. Install a plugin. Replace `herdr` with the name of the plugin you want:

   ```bash
   claude plugin install herdr@development-skills
   ```

3. Start a new session.

To share the plugins with everyone who opens a repository, put this in its `.claude/settings.json`:

```json
{
    "extraKnownMarketplaces": {
        "development-skills": {
            "source": { "source": "github", "repo": "Zugruul/development-skills" }
        }
    },
    "enabledPlugins": { "herdr@development-skills": true }
}
```

### Codex

1. Add the marketplace:

   ```bash
   codex plugin marketplace add Zugruul/development-skills
   ```

   For a local checkout, run `codex plugin marketplace add .` from the repository root.

2. Install each plugin:
   - In the Codex CLI: `codex plugin add <plugin>@development-skills`.
   - In the ChatGPT desktop app: restart the app, open the Plugins Directory, select **Development Skills** and install the plugins you need.
3. Install each dependency yourself. Codex does not install a plugin's dependencies. For `herdr-graph-engineering`, install `herdr` too.
4. For `herdr-graph-engineering`, open `/hooks` and trust its hooks. Do this again after each install or update.
5. Start a new chat, so Codex loads the skills.

Marketplace installs keep the skills together with their scripts, references and templates.

### OpenCode

OpenCode has no plugin marketplace for these plugins. Install from a clone:

1. Clone the repository:

   ```bash
   git clone https://github.com/Zugruul/development-skills.git
   ```

2. Run the installer:

   ```bash
   ./development-skills/install-skills.sh opencode --global
   ```

3. Restart OpenCode.

The installer links the skills of every maintained plugin into `~/.config/opencode/`. It also links the OpenCode plugin of `herdr-graph-engineering`. It honours `OPENCODE_CONFIG_DIR` and `XDG_CONFIG_HOME`. Without `--global`, it installs into the current project only.

OpenCode names a skill without its plugin: `herdr:worktree` is `worktree`. OpenCode also reads `.claude/skills` and `.agents/skills`. So when two plugins have a skill of one name, the installer installs the second as `<plugin>-<skill>`.

### Antigravity (`agy`)

Each plugin ships a native `.antigravity-plugin/plugin.json` manifest under `plugins/<name>/`. Point `agy plugin install` at the repository root (GitHub URL or local clone) to install all five plugins at once:

```bash
# Install all plugins from GitHub
agy plugin install https://github.com/Zugruul/development-skills

# Or install all plugins from a local checkout (root folder)
agy plugin install /path/to/development-skills
```

To install a single plugin instead, point at its subfolder:

```bash
agy plugin install /path/to/development-skills/plugins/herdr
```

You can also load the local `plugins/` directory directly via `~/.gemini/config/plugins.json` (or `.agents/plugins.json` in a workspace):

```json
{
  "entries": [
    { "path": "/path/to/development-skills/plugins" }
  ]
}
```

### Skill folders (all three clients)

The same installer also serves Claude Code and Codex, in place of their marketplaces:

```bash
./install-skills.sh all        # or: claude | opencode | codex; add --global for your user folders
```

| Client | In a project | With `--global` | Marketplace alternative |
| --- | --- | --- | --- |
| Claude Code | `.claude/skills/` | `~/.claude/skills/` | `.claude-plugin/marketplace.json` (also brings the hooks) |
| Codex | `.agents/skills/` | `~/.agents/skills/` | `.agents/plugins/marketplace.json` (also brings the hooks) |
| OpenCode | `.opencode/skills/` and `.opencode/plugins/` | `~/.config/opencode/` | none |

- The installer links and never copies, so edits are live. The one exception is the small pointer file for a duplicate name.
- Linked skill folders carry no hooks for Claude Code or Codex. Use the marketplace for `herdr-graph-engineering` there.
- Set `DEV_SKILLS_PROJECT_ROOT` to install into another project.

## First steps

1. Open [Herdr](https://herdr.dev) and start your client in a pane.
2. Ask for a skill by name, for example `herdr:status` (in OpenCode, `status`). It lists the live agents and open worktrees.
3. For graph engineering, follow the quick start in [`herdr-graph-engineering`](../plugins/herdr-graph-engineering/README.md).
4. For UI design, read [`ui-design`](../plugins/ui-design/README.md).

## Update

### Claude Code

1. Refresh the marketplace listing:

   ```bash
   claude plugin marketplace update development-skills
   ```

2. Update the installed plugin:

   ```bash
   claude plugin update herdr@development-skills
   ```

3. Verify the installed copy. Then reload plugins or start a new session.

In Claude Code's `/plugin` Installed view, **Update now** updates one plugin.

### Codex

1. Run `codex plugin marketplace list`. Confirm it includes `development-skills` in the same runtime and profile as the desktop's active skill path.
2. Run `codex plugin marketplace upgrade development-skills`.
3. Verify that the installed files changed.
4. Restart the desktop app, or start a new chat.

An empty CLI listing does not prove that the desktop has no plugin. Resolve the difference before you add or reinstall anything.

### OpenCode

1. Run `git pull` in the clone.
2. Run the installer again: `./development-skills/install-skills.sh opencode --global`.
3. Restart OpenCode.

## Uninstall

| Client | Command |
| --- | --- |
| Claude Code | `claude plugin uninstall <plugin>@development-skills` |
| Codex | `codex plugin remove <plugin>@development-skills`, then start a new chat |
| OpenCode and skill folders | Delete the links and pointer folders that `install-skills.sh` made in the client's `skills/` (and OpenCode's `plugins/`) folder |

To remove the marketplace from Claude Code: `claude plugin marketplace remove development-skills`. This also uninstalls the plugins installed from it.

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| A skill shows twice. | Two install methods for one client (marketplace and `install-skills.sh`). | Keep one method. Remove the other. |
| In Codex, `herdr-graph-engineering` cannot find the `herdr` skills. | Codex does not install dependencies. | Run `codex plugin add herdr@development-skills`. |
| In Codex, the hooks of `herdr-graph-engineering` do not run. | Codex runs plugin hooks only after you trust them. | Open `/hooks` and trust them. Do it again after an update. |
| In Claude Code or Codex, the hooks of `herdr-graph-engineering` do not run after `install-skills.sh`. | Linked skill folders carry no hooks. | Install the plugin from the marketplace. |
| In OpenCode, a skill has a `<plugin>-<skill>` name. | Two plugins have a skill of one name. | Use that name. |
| After an update, the client uses the old skills. | The session still has the old plugin loaded. | Start a new session or chat. |
| `install-skills.sh` refuses to write a path. | A file or folder there was not made by the installer. It never overwrites one. | Move that file or folder away, then run the installer again. |

Each plugin's README has more troubleshooting for that plugin.

## Plugin details

### herdr

Skills that teach an agent to use [Herdr](https://herdr.dev), the terminal workspace manager for AI coding agents. It starts worktrees and agents, prompts them without duplicates, listens to their work and shows what is running. It only teaches Herdr: no workflow of its own and no knowledge of other plugins. It is thin over the `herdr` CLI, with three bash scripts for what the CLI cannot do in one call. See [herdr](../plugins/herdr/README.md).

| Skill | Purpose |
| --- | --- |
| `worktree` | Start a Herdr worktree after read-only checks and the user's approval, optionally with agents on it, each with a first prompt |
| `agent` | Start an agent in an existing pane, retrying while the pane is busy, then send its first prompt |
| `prompt` | Send a follow-up prompt with `herdr agent prompt --wait`, or relay the user's answer to a blocked agent; never submits the same text twice |
| `listen` | Report what agents are doing, wait until one blocks or finishes, and surface its question, asking which agent or tab when unclear |
| `status` | Read-only lists of live agents and the repository's open worktrees |

### herdr-graph-engineering

Graph engineering on Herdr, kept thin. One orchestrator chat takes your ideas. Each idea becomes a lane (its own worktree) that runs a small graph from a pattern:

- `solo`: an implementer, then a tests gate with bounded retries.
- `pair`: the same, plus a second-opinion reviewer.
- `fast`: urgent fixes, on request; the draft pull request opens before the tests gate.
- `investigate`: a read-only report.

Scripts decide what is ready and record results in one lane file per lane. The orchestrator checks the evidence and records the draft pull request when a lane is done. It asks you only when a lane needs you. **It requires the `herdr` plugin**, `jq`, `yq` and `git`. See [herdr-graph-engineering](../plugins/herdr-graph-engineering/README.md).

| Skill | Purpose |
| --- | --- |
| `orchestrate` | The one chat: route ideas into lanes and run them until their definition of done |
| `display` | Opens or closes the Herdr graph panel next to the orchestrator (refresh, interval toggle, jump, answer), or prints the picture as text |
| `concurrency` | Guidance for running many lanes at once; no limit by default, a cap only when you ask |
| `settings` | Turns a setting on or off, or shows it, and holds the table of every setting |
| `definition-of-lane-done` | Sets what done means for lanes, for the session, a repository or all repositories |
| `lifecycle` | Your own stages of a task from start to production, per repository: the tracker status each sets, your validated and deployed steps, and lanes kept open after the merge until the last stage |
| `afk` | While on, the orchestrator decides the safe things itself, records each and shows the list when you return |
| `auto-merge` | While on (off by default), the orchestrator may merge a lane's pull request after its gate and reviews pass |
| `auto-done` | While on (off by default), a finished lane's agent is disposed of without asking |
| `auto-close` | While on (off by default), a DONE lane's worktree is removed without asking |
| `auto-open-plans` | While on (off by default), a lane's finished plan opens in the browser once per revision, never while AFK is on |
| `auto-open-files` | While on (the default), the files a question is about open right before the orchestrator asks it, at most 4, never while AFK is on |
| `force-close-lane` | Force-closes one lane from any state on your explicit word; the branch and a checkout with changes stay |
| `auto-update` | While on (off by default), a merge in the repository the installed plugins come from updates them at once |
| `auto-compact` | Compacts the orchestrator's chat by itself at a share of its context, 40% recommended |
| `ignore-ci-gates` | While on, a failed or running GitHub CI check does not stop auto-merge |
| `gate-policy` | Sets what must pass locally and on GitHub before a lane is done or landable |
| `feedback-loop` | While on (off by default), lanes' lessons become improvement pull requests, never with task details |
| `session-monitor` | While on (off by default), one monitor lane per orchestrator session watches every open lane and the host health |
| `preferred-agents` | Limits which agent kinds run which scenario (`claude only`, `claude except review`, `claude; review: codex`); every installed kind by default |
| `ingest` | Starts, shows, steers and stops ingest lanes: a buffer of items from GitHub, Jira, ClickUp or any command feeds a lane when work runs out; each item waits for you by default |
| `note` | Notes down your idea under a name, or adds to that note, and lists the notes; the panel shows them under NOTES, after CLOSED. A note starts nothing |

### monitors-extended

Ready-made monitor lanes for the `monitor` pattern of herdr-graph-engineering. A preset holds the targets, interval, until, probes, checks, finding rules and data streams of a monitor lane. Options set the thresholds; paths, the user and the CPU count are filled in for your machine. The orchestrator starts the lane.

| Preset | Watches |
| --- | --- |
| `plugin-health` | the engine of this repository: one loop, ticks, the tick lock, the view age, load, orphans, zombies, panel memory |
| `plugin-panel-truth` | the graph panel against `view.json`: every open lane once, in the right group, true counts |
| `plugin-perf` | CPU, memory, process counts, load and disk growth of the processes you name |
| `monitor-system-metrics` | host CPU, memory, disk per mount, load and temperatures on Linux, macOS, WSL (with its Windows host) and Windows; n/a where a platform has no such metric |
| `monitor-system-logs` | system log errors and critical events on Linux (journald or syslog), macOS (the unified log), WSL and Windows (the Windows Event Log), with any filter and an investigate window for a problem; n/a where a log cannot be read |
| `monitor-networking` (alias `monitor-net`) | packet loss and RTT on Linux and WSL: background pings every 30 s to the gateway and to internet hosts on different networks (IPv4, and IPv6 when an IPv6 default route exists), the DNS query time of each resolver; loss grouped into episodes, each with a class (local, WAN, ISP path, one provider, DNS, IPv4-only or IPv6-only) and one finding with every fact you need to act. No speed test, under 1 packet/s |

Add your own preset in `.herdr-graph/monitor-presets/` of a repository, or in `~/.config/herdr-graph/monitor-presets/`. See [monitors-extended](../plugins/monitors-extended/README.md).

It also holds the ingest presets for the ingest lanes of herdr-graph-engineering (skill `ingest`):

| Preset | Source | Scope | Query | Environment |
| --- | --- | --- | --- | --- |
| `plugin-ingest-github-issues` | open GitHub issues through `gh issue list` | `OWNER/REPO` | a gh search, like `is:open label:bug` | `gh auth login` |
| `plugin-ingest-jira` | open Jira Cloud issues through the REST search; an epic prints one line with its children | `project KEY` or `epic KEY-N` | JQL added with AND | `JIRA_SITE`, `JIRA_EMAIL`, `JIRA_API_TOKEN` |
| `plugin-ingest-clickup` | open ClickUp tasks of one list | `list ID` | extra list API parameters, like `tags[]=agent` | `CLICKUP_TOKEN` |
| `plugin-ingest-command` | any command that prints one JSON item a line | free text | free text | what the command needs |


| Skill | Purpose |
| --- | --- |
| `monitors` | List, show and start a monitor preset |

### monitors-datadog

A ready-made Datadog monitor lane for the `monitor` pattern of herdr-graph-engineering. It reads only through `pup` with `--no-agent --read-only` and the user's existing login. A runtime preflight checks that pup is installed and authenticated before any SLO read; a missing pup or login raises a `pup-access` finding under NEEDS YOU, and no SLO read or empty stream is produced. When it passes, the check is one list read and one batched status read, never one status call per SLO. The probes project away the creator's name, email and handle before anything is saved or shown.

| Preset | Watches |
| --- | --- |
| `datadog-slo` | the selected SLOs: state, error budget left, burn and links; a table by budget left, a breached gauge, and findings for a new breach, a low or fast-dropping budget, a burn match and NO DATA after a reporting check |

The org session, site, query, tag filters, name regex, ids, service tag, thresholds, interval and top N are options with neutral defaults. See [monitors-datadog](../plugins/monitors-datadog/README.md).

| Skill | Purpose |
| --- | --- |
| `monitors-datadog` | List, show and start the Datadog SLO monitor preset |

### ui-design

![](.././docs/ui-mode-example.png)
![](.././docs/ui-mode-annotate.png)
![](.././docs/ui-mode-accessibility.png)

Mock a UI before it is built, and let the human decide. The agent mocks 2–4 different options at the target's real size. It serves them on a local decision hub. The human picks, favorites, ticks aspects or annotates elements, and the answer comes straight back.

- Every page passes an accessibility audit in both themes: WCAG contrast, real semantics, target size, input purpose, axe-core.
- Every control carries a `data-testid`.
- Pages are translated when asked.
- It is standalone: no workflow, tracker or other plugin. Other skills call it by name.
- It needs `bash`, `jq`, `git` and `socat` (else `node` or `python3` for the hub).

See [ui-design](../plugins/ui-design/README.md).

| Skill | Purpose |
| --- | --- |
| `ui-mode` | Show or toggle Iterative UI mode (the human decides UIs, or the agent does) |
| `ui-options` | Mock the options, gate them, ask on the hub, iterate until the human commits, record the pick |

## Work on this repository

1. Run the tests and checks:

   ```bash
   bash plugins/herdr/tests/run-tests.sh                    # hermetic: runs against a stub herdr, no Herdr install needed
   bash plugins/herdr-graph-engineering/tests/run-tests.sh
   bash plugins/monitors-extended/tests/run-tests.sh       # hermetic: scratch HOME and XDG folders, a stub ps
   bash plugins/monitors-datadog/tests/run-tests.sh         # hermetic: a synthetic fixture and a stub pup
   bash plugins/ui-design/tests/run-tests.sh                # hermetic: stub socat, the hub handler driven on stdin
   bash .github/tests/run-tests.sh                          # install-skills.sh, check-marketplaces.sh and the release scripts
   bash .github/scripts/check-marketplaces.sh               # the marketplace: manifests, sources, the three clients
   ```

2. To try your changes in Claude Code, point the marketplace at your clone. With a `directory` source, skill edits reach new sessions at once (no version bump):

   ```bash
   claude plugin marketplace remove development-skills
   claude plugin marketplace add /path/to/development-skills
   ```

3. Reinstall the plugins you need. Removing a marketplace uninstalls the plugins installed from it.

## Read more

- [`AGENTS.md`](../AGENTS.md): the rules for agents and contributors, for Claude Code, Codex and OpenCode. [`CLAUDE.md`](../CLAUDE.md) points to it.
- [`CHANGELOG.md`](../CHANGELOG.md): generated on `main`.
- Each plugin's README: its quick start, its `## Clients` section and its reference.
