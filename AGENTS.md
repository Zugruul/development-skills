# AGENTS.md

This repo is [Zugruul/development-skills](https://github.com/Zugruul/development-skills), a plugin marketplace for Claude Code and Codex whose plugins also work in OpenCode. This file is the canonical instruction file for all three clients: Codex and OpenCode read it, and `CLAUDE.md` only points here (Claude Code).

## Layout

| Path | What is there |
| --- | --- |
| `plugins/<name>/` | The maintained plugins, listed by `.claude-plugin/marketplace.json` and `.agents/plugins/marketplace.json` |
| `docs/`, `SPEC*.md` | Specs, backlogs, design notes and history |
| `install-skills.sh` | Links the maintained plugins' skills (and OpenCode plugins) into a client's folders: OpenCode's install, and a second way for Claude Code and Codex |
| `.github/` | CI, the release workflows and their scripts (`scripts/semver.sh`, `scripts/changelog.sh`), `scripts/check-marketplaces.sh`, and `tests/` for these and `install-skills.sh` |

Specs and history in `docs/` and `SPEC*.md` also name plugins that were removed: see [Archived plugins (removed)](#archived-plugins-removed).

## Plugins

| Plugin | What it is | Needs |
| --- | --- | --- |
| [`herdr`](plugins/herdr/README.md) | Teaches an agent to use [Herdr](https://herdr.dev): worktrees, agents, prompts, listening, status. Only Herdr, no workflow of its own, no knowledge of other plugins. | `herdr`, `bash`, `jq`, `git` |
| [`herdr-graph-engineering`](plugins/herdr-graph-engineering/README.md) | Graph engineering on `herdr`: one orchestrator chat, each idea a lane running a small graph from a pattern until its definition of done. | `herdr` plugin, `jq`, `yq`, `git`; `gh` for pull requests |
| [`monitors-extended`](plugins/monitors-extended/README.md) | Ready-made monitor lanes (presets) for the `monitor` pattern of herdr-graph-engineering: `plugin-health`, `plugin-panel-truth`, `plugin-perf`, `monitor-system-metrics`, `monitor-system-logs`, `monitor-networking`. Renders a preset for this machine; the orchestrator starts the lane. Also the ingest presets for ingest lanes: `plugin-ingest-github-issues`, `plugin-ingest-jira`, `plugin-ingest-clickup`, `plugin-ingest-clickup-connector`, `plugin-ingest-command`. | `herdr-graph-engineering` plugin, `jq`, `yq`, `git` |
| [`monitors-datadog`](plugins/monitors-datadog/README.md) | Ready-made Datadog monitor lane (preset) for the `monitor` pattern of herdr-graph-engineering: `datadog-slo`, a pup/install/login preflight, then SLO state, error budget left, burn and links through the user's own `pup` login, with generic filters and thresholds and no organization or personal data. Renders the preset; the orchestrator starts the lane. | `herdr-graph-engineering` plugin, `pup`, `jq`, `yq`, `git` |
| [`ui-design`](plugins/ui-design/README.md) | Mocks UI options before implementation and lets the human decide on a local hub; accessibility in both themes, test ids, i18n. No workflow, no knowledge of other plugins. | `bash`, `jq`, `git`, `socat` (else `node` or `python3`) |

A `herdr-graph-engineering` lane may carry a **ticket**: the deliverable it works toward, which several lanes can share. The one definition is in that plugin's README, [Tickets](plugins/herdr-graph-engineering/README.md#tickets); point to it, never repeat it.

## Three clients: Claude Code, Codex and OpenCode

**Every plugin, skill, script and hook must work with Claude Code, Codex and OpenCode.**

- A change states how each of the three is covered and how it was tested (a hermetic test, a run of the real client with isolated config folders, or "not run" with the reason). Put this in the pull request.
- A feature that only one client has needs a working fallback for the others, written down in the plugin's README. Never drop a client without saying so.
- Check a client's behaviour in its own documentation or with the real command. A fake client in a test only does what you assumed: a real OpenCode found a deadlock that the fake one did not.
- Never run such a check against your own `~/.claude`, `~/.codex` or OpenCode config, or against a live Herdr. Point `CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `HOME` and the `XDG_*` folders into a scratch folder, and put a stub `herdr` on `PATH`.

| Subject | Claude Code | Codex | OpenCode |
| --- | --- | --- | --- |
| Install | `.claude-plugin/` marketplace | `.agents/plugins/` marketplace | `./install-skills.sh opencode [--global]` |
| Manifest | `.claude-plugin/plugin.json` | `.codex-plugin/plugin.json` | none |
| Plugin dependencies | installed with the plugin | not installed: the README says to install them | the installer installs every plugin |
| Skill name | `plugin:skill` | `plugin:skill` | the frontmatter `name` alone, which must be the folder's name and unique; the installer renames a duplicate |
| Hooks | `hooks/hooks.json` | `hooks/hooks.json`, after the user trusts them; no `StopFailure`, no `asyncRewake` | `opencode/<name>.js`, a plugin that calls the same scripts |
| Skill argument | `$ARGUMENTS` | left as written: the skill says to read the user's message | the same as Codex |
| Question to the user | `AskUserQuestion` | `request_user_input` only where offered: plain text fallback | `question` |

`agy` (Antigravity CLI) is not a client of the marketplace. `herdr-graph-engineering` can run it as a lane agent: `plugins/herdr-graph-engineering/docs/agy.md`. Never start a real `agy` with an empty or other `HOME` in a check or a test: without a login it opens the browser. Tests use a fake `agy`.

In a skill: say what to do without a client's tool, take `../../` paths from the real folder of a linked skill, and give OpenCode's name for another plugin's skill. `tests/section-clients.sh` in each plugin and `check-marketplaces.sh` check what can be checked cheaply.

## Rules for every plugin

- **One plugin, one job.** A plugin carries the scripts it needs and nothing else. It never reaches into another plugin's folder: installed plugins live in versioned folders, so a path into another plugin breaks. It uses another plugin through that plugin's skills, by name (`herdr:worktree`), and declares the dependency in `.claude-plugin/plugin.json` (`"dependencies"`).
- **No Python in maintained plugins.** Scripts are `bash` (3.2 or later, so the macOS default works; WSL on Windows) with `jq` for JSON. Shared helpers sit in a flat `scripts/src/` folder, one level deep. There are four exceptions. (1) An OpenCode plugin (`opencode/*.js`), because OpenCode loads only JavaScript: keep it a thin adapter that calls the bash scripts and holds no rule of its own. Its tests need `node`. (2) The Ink side panel of `herdr-graph-engineering` (`panel/`, TypeScript, Node 20 or later; plan in `docs/panel-ink-plan.md`). Its bundle `panel/dist/panel.mjs` is committed, so an install needs no `npm`. It is the only side panel (the bash panel is removed): `scripts/panel-ink.sh` starts it, and prints a clear error when Node 20 or the bundle is missing. The rest of the plugin works without Node. Packages install only inside `panel/`, never globally. The panel makes no `gh` or GitHub call: it reads GitHub facts from the facts cache through `view.json`, and asks for new facts only through `ghfacts.sh request` (the engine loop fetches within 5 s; the panel never runs a tick). A second front end is planned under the same exception: a Herdr app mod in `gui/mods/`, built from `panel/` with esbuild, its bundle committed. No file under `gui/` exists yet; the user decides before one is added. (3) The fallback server of the `ui-design` hub and index: when socat is missing, `scripts/src/listen.sh` (used by `ui-hub.sh` and `ui-index.sh`) runs a small inline server in `node`, else in `python3`. It holds no rule of its own: it only accepts TCP on 127.0.0.1 and runs the bash handler for each connection. (4) The Rust engine of `herdr-graph-engineering` (`engine/`, one binary `herdr-graph`; [docs/engine-rust.md](plugins/herdr-graph-engineering/docs/engine-rust.md)). Every script keeps its name and path. A ported script starts with the `src/bin.sh` line and keeps its bash body, which is the default and the fallback (`HERDR_GRAPH_ENGINE`). The plugin needs no Rust: without a binary every script runs bash. `scripts/engine-preflight.sh` checks, installs (rustup into the home, never sudo) and builds. Rust code follows the Google Rust style guide as `engine/rustfmt.toml`, `engine/clippy.toml` and the `[workspace.lints]` table apply it. No unsafe code: `unsafe_code` is forbidden in every crate, and an exception needs the user's approval. Rust packages stay inside `engine/`. A port keeps every output line, exit code and file byte-equal to its bash body: `tests/section-engineparity.sh` compares them.
- **Two front ends, one feature set** (`herdr-graph-engineering`). The plugin has two front ends on one data layer: the CLI front end (the Ink panel, `panel/`) and the GUI front end (the Herdr app mod, `gui/mods/`, when it is added). Both read the same files: the view contract (`references/view-contract.md`, `references/view.schema.json`). Neither holds a rule of its own.
  1. The GUI front end shows every CLI panel in the same overall layout, with native components. A difference is listed as CLI-only or GUI-only, with the reason.
  2. A change that adds or changes a feature in one front end changes the other in the same pull request. Else the pull request says why it is CLI-only or GUI-only and names a follow-up. The CLI-only items today are the panel's render log, `--timings`, the PTY bench and the Look styles (`V`, `panel-ui.json` key `look`): they are terminal glyph styles, and the GUI draws native charts. GUI follow-up: none needed. Native charts have no glyph styles. The Herdr app mod ignores the `look` key and the `look` popup kind; when the mod adds a chart-style choice of its own, it reads the same `look` kinds. GUI follow-up: the ingest board (the detail of an ingest lane: sections, owner filter, statuses editor, workflow line; `references/ingest.md`, The view). Its data is in the data modules (`panel/src/model/ingest-board.ts`); the owner choice is `panel-ui.json` key `board_owner`.
  3. A new data field goes into the view contract and its schema first. The schema test must pass.
  4. Before the GUI front end exists, a panel change keeps the data modules (the `data` lines of `panel/module-kinds.txt`) free of terminal-cell imports, and adds no Node-only call outside `panel/src/platform/node.ts`. The lints in `tests/section-panel-ink.sh` check both.
  5. When a parity suite is added (the same data gives the same screen model in both front ends), it must pass for every front-end change.
- **Only scripts that are really needed.** When the tool's own CLI does a step in one call, the skill calls the CLI directly. A script exists for a wait, a retry or a safety check the CLI cannot do.
- **Tests are hermetic.** Each plugin has `tests/run-tests.sh`, sourcing `section-*.sh` files, with stubs for external binaries. No live session, no network. In `herdr-graph-engineering`, no test process or event outlives or escapes its test:
  1. A test that starts a background process stops it before the test ends, also when a check fails. Record its pid, or start it in a process group of its own, and stop the whole group.
  2. A test sets a short interval for a loop it starts (`HERDR_GRAPH_TICK_EVERY`, `HERDR_GRAPH_LOOP_TICK_LIMIT`). A loop never sleeps longer than the test needs.
  3. A section that starts an engine loop calls `stop_loops` (`tests/_lib.sh`) before its end. This applies also when a script under test starts the loop (`start.sh`, `resume.sh`, a hook). `stop_loops` finds each loop process by its path, not only by its pid file: a loop's watchdog can outlive the pid file. It waits until no loop is left. To fake a crash with `kill -9`, use `kill9_tree`, so that the children stop too.
  4. A test uses only its own scratch folders: `mktemp -d`, `HOME`, `XDG_STATE_HOME`, `XDG_CONFIG_HOME`, a session name and the stub `herdr`. `run-tests.sh` sets all of them for each section. `TMPDIR` is in the section's scratch, so each `mktemp -d` is too.
  5. At the end of each section and of the run, `run-tests.sh` finds each process whose command line or working folder is in a section's folders. A folder that is already removed counts too. The runner stops each process (by its group when the test made one) and prints `FAIL <section>: LEFTOVER <pid> <cmd>`.
  6. `run-tests.sh` refuses a section whose state folder is the real one (`~/.local/state/herdr-graph`). At the end of the run, a file in the real state folder that names a test's scratch is a FAIL.
  7. `run_limit` (`scripts/src/proc.sh`) stops its command and its watchdog when the shell that started it is gone. The engine loop's exit trap stops them at once (`run_limit_stop`).
  8. `run-tests.sh --one SECTION-FILE` accepts a relative path. A missing file is `FAIL` with exit 2.
  9. `run-tests.sh` fails a section with a syntax error, a section that ends before its last line (`return`, `exit`), and a section that runs no check. It names the file. A section never uses `return` or `exit` at its top level.
 10. A trial by hand follows the same rule: run the panel, or any program that can open a browser, with `bash plugins/herdr-graph-engineering/scripts/trial.sh DIR COMMAND...` and without real links. Never use the user's browser.
 11. The suite never builds or downloads the Rust binary. `HERDR_GRAPH_TEST_ENGINE=rust` runs it on a binary that exists (`HERDR_GRAPH_BIN`, else `engine/target/release/herdr-graph`); the default runs every bash body.
- **Two manifests, same version.** `.claude-plugin/plugin.json` and `.codex-plugin/plugin.json`, with the same version, and an entry in both `.claude-plugin/marketplace.json` and `.agents/plugins/marketplace.json`. Bump the version when behaviour changes, once, at merge time: never in a lane or feature branch; right before the merge, run `bash plugins/herdr-graph-engineering/scripts/bump-at-merge.sh` in the branch's checkout (it sets both manifests, the marketplace entry and `herdr-plugin.toml`), then push.
- **Skill descriptions** have no angle brackets (Codex rejects them) and name the triggers a user would type.
- No AI attribution or `Co-Authored-By` lines in commits, pull requests or files.
- **Fixes go on a branch.** Make every plugin fix on its own branch, in its own worktree, and merge it through a pull request. Never commit a fix on a `main` checkout that other agents or people share. This repository is public: commits, pull requests and files hold no local paths, session details, user names or private commit references.

## Validating a change

Run the checks of every plugin you touched, green, before calling the work done:

```bash
bash plugins/herdr/tests/run-tests.sh
bash plugins/herdr-graph-engineering/tests/run-tests.sh
# when you change the Rust engine or a ported script (docs/engine-rust.md):
(cd plugins/herdr-graph-engineering/engine && cargo fmt --all --check && cargo clippy --workspace --all-targets --locked -- -D warnings && cargo test --workspace --locked)
bash plugins/herdr-graph-engineering/scripts/engine-preflight.sh build && HERDR_GRAPH_TEST_ENGINE=rust bash plugins/herdr-graph-engineering/tests/run-tests.sh
bash plugins/monitors-extended/tests/run-tests.sh
bash plugins/monitors-datadog/tests/run-tests.sh
bash plugins/ui-design/tests/run-tests.sh
bash .github/tests/run-tests.sh
shellcheck -x .github/scripts/*.sh .github/tests/*.sh install-skills.sh
shellcheck -x plugins/herdr/scripts/*.sh plugins/herdr/scripts/src/*.sh plugins/herdr/tests/*.sh plugins/herdr/tests/fixtures/stub-herdr/herdr
shellcheck -x plugins/herdr-graph-engineering/scripts/*.sh plugins/herdr-graph-engineering/scripts/src/*.sh plugins/herdr-graph-engineering/tests/*.sh plugins/herdr-graph-engineering/tests/fixtures/stub-herdr/herdr
shellcheck -x plugins/monitors-extended/scripts/*.sh plugins/monitors-extended/tests/*.sh plugins/monitors-extended/tests/fixtures/stub-ps/ps
shellcheck -x plugins/monitors-datadog/scripts/*.sh plugins/monitors-datadog/tests/*.sh plugins/monitors-datadog/tests/fixtures/pup
shellcheck -x plugins/ui-design/scripts/*.sh plugins/ui-design/scripts/src/*.sh plugins/ui-design/tests/*.sh plugins/ui-design/tests/fixtures/stub-socat/socat plugins/ui-design/tests/fixtures/stub-server/server plugins/ui-design/tests/fixtures/stub-chrome/chrome plugins/ui-design/tests/fixtures/stub-wsl/wslpath plugins/ui-design/tests/fixtures/stub-probe/probe
claude plugin validate . && claude plugin validate plugins/herdr && claude plugin validate plugins/herdr-graph-engineering && claude plugin validate plugins/monitors-extended && claude plugin validate plugins/monitors-datadog && claude plugin validate plugins/ui-design
bash .github/scripts/check-marketplaces.sh
```

The Node tests of the Ink panel run in `panel/`: `npm ci`, `npm run typecheck`, `npm test`. On GitHub, the `panel-tests` job of `ci.yml` runs them for each pull request and on `main`.

On GitHub, `ci.yml` cancels a pull request's older run when a new push to that pull request starts one (concurrency group `ci-pr-<number>`); a run on `main` is never cancelled, and `semver.yml` and `changelog.yml` have no concurrency group.

`check-marketplaces.sh` also checks, for each maintained plugin: equal versions in both manifests, skill names and descriptions that all three clients accept, an OpenCode plugin beside any `hooks.json`, and a `## Clients` section in its README that names all three.

## Updating yourself

When you orchestrate work on this repository, update yourself as changes land: ask the user to run `/herdr-graph-engineering:auto-update on` for this repository. Only that command turns it on.

## Releases

On a push to `main` two workflows run, for the plugins of the root marketplace only:

1. `.github/workflows/semver.yml` runs `.github/scripts/semver.sh --base <github.event.before>`. It compares the push's base with the new head, so every commit of the push counts. A plugin counts when the push changed one of its paths (`README.md` and `tests/` alone do not count). A plugin whose version already changed in the push keeps it (`BUMP UNCHANGED`); a later change in the same push gets its own step. A version the base already had is no change of the push, also when a merge brings it in again. A merge changes a plugin only by its own change (what differs from every parent and from git's own merge of them, such as an edit made during the merge), never by what it inherits, in every merge shape (first parent, second parent, octopus, criss-cross): a clean merge after a bump gets no second bump, an edit made in a merge after a bump gets its own step. The rest get one bump from `plugins/herdr-graph-engineering/scripts/bump-at-merge.sh --plugin <name> --exclude <base>`, with the step from the kinds of the commits that changed that plugin and that the base does not have, merges with their own change included. All bumps are one commit, `chore(release): <plugin> <version>[, ...]`, pushed, never forced. Content decides, never a commit subject: a release commit changes only version values and a changelog commit no plugin, so neither gets a bump. A first push (base all zeros) is skipped. A force push, a base missing from the clone, a dirty checkout or an active git operation fails the job with nothing committed.
2. `.github/workflows/changelog.yml` runs after it and calls `.github/scripts/changelog.sh`. The script regenerates `CHANGELOG.md` in full from the history: one section per plugin, one heading per version from the version lines of its `plugin.json`, with the commits merged for that version. It copies the frozen history below the line `## Archived history (spec-workflow versions, frozen 2026-11-29)` as it is. The same history gives the same file, and it leaves out its own `chore(changelog)` commits, so its push changes nothing more.

Run `bash .github/scripts/changelog.sh` to see the result locally. Never edit `CHANGELOG.md` above the frozen line by hand.

## Archived plugins (removed)

`spec-workflow`, `remote-compute`, `peer-review`, `scaffold-project` and `herdr-development-skills` were archived in `archived/`, with their own marketplace, `development-skills-archived`. They are removed from this repository. Their last version is in the parent of the commit that removed archived/. This command gives the removal commit: `git log -1 --format=%H --diff-filter=D -- archived/README.md`. Its parent, `<removal>^`, holds the last version. To read it, with `<hash>` that parent:

- `git show <hash>:archived/README.md` shows one file.
- `git checkout <hash> -- archived/` in a scratch branch restores the folder.
- `git worktree add ../archived-ref <hash>` opens the whole tree beside this checkout.

In `docs/` and `SPEC*.md`, read a `plugins/<name>/` path of one of these plugins as `archived/plugins/<name>/` in that commit.

`herdr-simple-orchestrate` (the old orchestrator role and multi-PR code review, deprecated in favour of [`herdr-graph-engineering`](plugins/herdr-graph-engineering/README.md)) was removed directly, without a stay in `archived/`. Commit `70a7dc265cf0` is the last one that holds `plugins/herdr-simple-orchestrate/`. Read or restore it with the commands above, with that hash and the path `plugins/herdr-simple-orchestrate/`. Its versions stay in the history of `.claude-plugin/plugin.json` in that commit.

To uninstall it from a client:

- Claude Code: `claude plugin uninstall herdr-simple-orchestrate@development-skills`.
- Codex: `codex plugin remove herdr-simple-orchestrate@development-skills`, then start a new chat.
- OpenCode (and skill folders made by `install-skills.sh`): delete the links and pointers `orchestrate-code-reviews` and `herdr-simple-orchestrate-orchestrate` in the client's `skills/` folder, then run `./install-skills.sh <client>` again.

## Adding a plugin

1. `plugins/<name>/` with `.claude-plugin/plugin.json`, `.codex-plugin/plugin.json`, `README.md` with a `## Clients` section, `skills/<skill>/SKILL.md`, `tests/run-tests.sh` with a `section-clients.sh` (copy one), and `scripts/` only if needed. Hooks need an `opencode/*.js` beside them.
2. Register it in both marketplace files.
3. Add it to the tables in this file and in the root `README.md`.
