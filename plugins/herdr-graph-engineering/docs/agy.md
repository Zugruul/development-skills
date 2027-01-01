# agy (Antigravity CLI)

Purpose: what works when a lane agent runs on `agy`, Google's Antigravity CLI, what does not work, and what nobody checked. Also: the permissions of an orchestrator that you start in agy.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

`agy` is a kind as `claude`, `codex` and `opencode` are, with one difference: **it runs only when you name it.** An installed agy changes nothing by itself. You name it:

- in `preferred-agents`, for example `claude; impl: agy`;
- in a role file of your own (`kind: [agy]`);
- for one node, when the orchestrator asks which kind runs it (`--kind agy`), or as a standing choice.

No shipped role names agy. `any` and `any other` do not name it. The list of kinds shows it as `on-request`, never as recommended. When the other kinds fail, `kind.sh` says `NO KIND` and does not fall back to agy.

**Reviews.** For a review or a second opinion agy stays behind each other allowed kind, also behind the kind of the implementer. `agy, claude` gives a review to claude. Agy reviews only with `--kind agy`, a standing choice, or a preference or a role file that names only agy, such as `claude; review: agy`. With `agy, claude` and a claude that is missing or failed, a review gets `NO KIND`. A role of your own whose name holds `review` is a review too, and so is each pick that must differ from the implementer.

**The orchestrator in agy** works only in part: no hook of this plugin runs there. See [The orchestrator in agy](#the-orchestrator-in-agy).

## Sign in first

An agy without a login opens your browser on a sign-in page. So the engine never starts agy when it sees no login. When you named agy, it asks you with a NEEDS YOU item, `agy is not signed in: <lane> <node>`, and `kind.sh` says `NOT SIGNED IN`. The list of kinds leaves agy out, with a `WARNING`.

The plugin sees these logins. It never reads or prints a credential:

- the token file of agy in `~/.gemini/antigravity-cli/` (only: is it there, and not empty);
- `GEMINI_API_KEY`, when the settings of agy have `"modelProvider": "gemini"`;
- `AGY_ADC_AUTH`.

A login in the keyring of the system is not visible. When you are signed in that way, say so once:

```bash
mkdir -p ~/.config/herdr-graph && touch ~/.config/herdr-graph/agy-signed-in
```

Remove the file when you sign out.

## What works and what does not

| Subject | agy | How |
| --- | --- | --- |
| Model and effort of a role | Yes | `model:` gives `--model`. Options behind the model are kept. `effort:` gives `--effort`. Most names of `agy models` already hold the effort, such as `gemini-4-hydrogen-low` |
| Write role | Yes, with no question for each edit | Your saved `agentMode` when it is `auto` or `accept-edits`; `auto` when none is saved; else `accept-edits`. In `accept-edits` agy asks before commands. `--dangerously-skip-permissions` is never used |
| Read role | Held by agy in part | See "Read roles" |
| Brief and follow-up | Yes | As for each kind, with `brief.sh`. It waits until agy shows its input box at the bottom of the screen: Herdr says `idle` earlier, and a text sent then goes to the shell. An earlier prompt in the transcript does not count. An agent that stopped and shows no input box, such as a menu, gets no nudge; the orchestrator hears `stopped` |
| More folders | Yes | The lane input `add_dirs` gives `--add-dir` |
| Result | From the result file and the screen | No hook of this plugin runs in agy |
| Blocked on a question or a permission | Yes | Herdr shows `blocked` |
| A running subagent | Counts as work | Herdr says `idle` then. The last line of the screen (`1 subagent(s)`) decides. There is no nudge and no `stopped` event. A retry waits and records no run. A follow-up without `--steer` is refused |
| A running task, such as a server | Counts as work only for the nudge | The last line says `1 task`. There is no nudge, but a retry or a follow-up is sent |
| A text sent while agy works | Waits in its queue | `brief.sh` says `QUEUED`. It does not send the same text again while one waits, and a retry waits too |
| Folder trust dialog | Yes | Enter takes "Yes, I trust this folder", only when the screen shows that choice selected. A standing answer holds only for its own repository |
| Session id | Yes | From Herdr when its agy integration is installed, else from agy's own folder. With two agy agents in one folder the plugin does not guess |
| `reopen.sh`, `restore.sh` | Yes | `--conversation <id>`, with the model and the rights of the role, for the folder that the agent starts in. A `WARNING` says which rule could not be set |
| Prune and close | Yes | As for each kind. An agent whose subagent works, or that has a text in its queue, counts as working: it is not closed (`NOT DISPOSED: <agent> is working`). A running task alone does not stop it. A force close and the data rules close it also while it works |
| Tokens | Yes | From the transcript of the conversation and of its subagents |
| Cost | **Not known** | agy records none and `references/prices.json` has no Gemini price. The panel shows `?`, never 0 |
| Data rules (PHI, PII, BAA) | **Refused** | No guard of this plugin runs in agy, so agy never gets marked work |
| Skills and hooks of this plugin | **No** | See "Plugins" |
| Orchestrator | In part | You start it. See "The orchestrator in agy" |
| Waiter, resume block after a compaction, auto-compact | **No** | Not built |

## Protected data of other lanes

No guard of this plugin runs in agy. So each session, of a read role and of a write role, has the rule deny `read_file(<lane folder>/protected)`. The rule cannot be set when the path of the lane folder holds a space or a pattern sign, when your agy settings do not parse, or when the session settings cannot be written. Then a `WARNING` says that agy can read this data. A command that runs outside the sandbox is not held by the rule.

## The orchestrator in agy

agy asks before each command that no rule allows. An orchestrator runs many small commands, so agy asks again and again. `start.sh` and `resume.sh` print one line in an agy chat:

- `AGY PERMISSIONS OK`: the rules are there;
- `AGY PERMISSIONS MISSING`: they are not, and the line names the command that adds them.

It is opt-in. Nothing writes the rules but this command, on your yes:

```bash
bash <plugin>/scripts/agy-permissions.sh print    # the rules; writes nothing
bash <plugin>/scripts/agy-permissions.sh on       # a backup, then the rules; restart agy
bash <plugin>/scripts/agy-permissions.sh off      # a backup, then only its own rules go away
bash <plugin>/scripts/agy-permissions.sh status   # or check: exit 1 when rules are missing
```

`on` writes `~/.gemini/antigravity-cli/settings.json`. Each other setting and each rule of yours stays. The backup is `settings.json.bak.<time>` beside it. Run `on` again after a plugin update that moves the plugin, and for a new repository. A lane agent cannot run `on` or `off`.

What the rules allow:

| Rule | For |
| --- | --- |
| `command(bash <plugin>/scripts/<script>.sh)` | Each script that the orchestrator runs as routine, by its full path. Of `servers.sh`, `monitor.sh`, `autocompact.sh` and `install-keys.sh` only some subcommands. The same for the copy of the plugin that Herdr has installed |
| `command(herdr <group> <verb>)` | Reading, `agent prompt`, and making a tab or a worktree |
| `command(git <verb>)`, and a pattern for `git -C <folder> <verb>` | Reading, and `git fetch` |
| `command(jq)`, `command(yq)` | Each call |
| `read_file`, `write_file` | The state folder. The plugin folders: read only. The lane folder of each known repository: read, and write in `reports` |

These rules deny, also to your own allow rules: the values of guided set-ups (`setups`), the protected data of the lanes, and a write in the `hooks` and `agy` folders of the state folder.

agy still asks for: `merge.sh`, `data-rules.sh`, `self-update.sh` and `agy-permissions.sh` itself; a script that runs a command from its arguments (`trial.sh`, `hx.sh`, `step.sh`, `baseline.sh`, `events.sh`, `servers.sh run`); `servers.sh cleanup`, because it stops the process that a `servers.sh add --pid` names; `herdr pane run`, `herdr agent send-keys` and `herdr agent start`; each `herdr` command that closes or removes; `git push` and `gh`.

Know these limits:

- **It is a convenience, not a lock.** agy lets an allowed command write its output to a file (`git log > file`), and `yq -i` changes a file. A lane that the orchestrator makes runs its gate command.
- **Lane agents do not get the rules.** A monitor has a short list of its own: [the monitor role](#the-monitor-role). `kind.sh` takes them out of the session settings of each lane agent, and the rules of `--settings` replace the saved ones. Two cases are open: the session settings cannot be written, or somebody deleted `<state folder>/agy/permissions-added.json`, the record of the added rules. Without the record, `off` finds nothing to remove: use the backup.
- **Each agy that you start by hand has the rules**, in each folder. agy documents no file for the rules of one folder.
- A regex rule must match the whole line. So `git -C <folder> log | head` passes, and `git -C <folder> log && git status` asks.
- An organization can forbid such rules in agy. Business and enterprise accounts need `unsandboxed(...)` rules to leave the sandbox; this command does not write them.

## Read roles

`kind.sh` starts agy with session settings (`--settings`, a file in the state folder `herdr-graph/agy/`). Your own settings file does not change. The file holds your own permission rules and these:

- allow `write_file(<lane folder>/reports)`, so the report needs no question;
- deny `write_file(<checkout>)`, and the same for each folder of `add_dirs`;
- allow `read_file(<Git folder>)` and `read_file(<repository>)`. The sandbox shows a command only the work folder, and the Git folder of a worktree is outside it. Without this rule `git rev-parse` fails, agy asks to run it outside the sandbox, and the node stops on that question. The rule mounts both read-only. `--add-dir` is not used for this: it makes a folder writable;
- deny `read_file(<lane folder>/protected)`, as for each role.

A deny rule of agy wins over each other rule and mode. Its sandbox enforces it for commands too. A trial with the real agy showed both: the file tool was refused, and a shell write in the checkout failed as read-only. `kind.sh` prints `GUARD agy` when this rule is set. A command that runs outside the sandbox is not held. So the orchestrator still checks that the checkout did not change.

When git cannot work there (no checkout is known, a path holds a space, or your agy settings do not parse), `kind.sh` picks another allowed kind for the read role and says why in a `WARNING`. When agy is the only allowed kind, or you chose it, it runs with that `WARNING`.

Only the brief guards (`GUARD brief`) when:

- the checkout of the lane is not known;
- the lane works in the main checkout, because the report folder is inside it;
- a path holds a space or a pattern sign;
- your agy settings do not parse.

The `plan` mode of agy is not used: it is an instruction to the model, not a lock.

## The monitor role

A monitor runs the same few commands at each check, and its state is outside the checkout. So its session settings also hold the rules below. No other role gets them. `reopen.sh` and `restore.sh` set them again.

| Allowed for the role `monitor` | For |
| --- | --- |
| `command(bash <scripts>/monitor.sh <subcommand>)` | `check`, `sweep`, `until`, `targets`, `probe`, `guard`, `mask`, `push`, `streams`, `inbox`, `status`, `findings`, `finding raise`, `finding clear` |
| `command(bash <scripts>/<script>.sh)` | `report.sh`, `wait.sh`, `pr-ci.sh`; `feeder.sh list` and `check`; `lane.sh standup add` and `progress` |
| `command(regex:...)` | `pwd`, `sleep <seconds>` and `date`, as a whole line |
| `write_file(<lane folder>/<path>)` | Its own state: `<lane>-status.json`, `reads/<lane>`, `streams/lanes/<lane>`, `feeders/<lane>`. Its report and its findings are in `reports`, as for each role |

`<scripts>` is the `live-scripts` link in the lane folder, which the brief names, and the scripts folder of the plugin.

The rules of a read role stay: no write in the checkout, and no read of the protected data. A command that a rule allows runs outside the sandbox, so these deny rules do not hold it. For this reason the list is short:

- `monitor.sh probe` runs each read through its own read-only guard. `monitor.sh allow`, which approves a command for that guard, still asks. So do the steps of the orchestrator: `finding route`, `finding ack`, `tell`, `report-now`, `stop`, `restart` and `close`.
- `jq` and `yq` have no rule: outside the sandbox they could read the protected data, and `yq -i` writes files. Inside the sandbox they need no rule in `auto` mode. In `accept-edits` mode agy asks.
- `trial.sh`, `git push`, `gh` and each other script have no rule.
- A rule is a prefix, so agy lets `monitor.sh check > <file>` pass. The orchestrator still checks that the checkout did not change.

The tests check the settings file with a fake agy. No trial ran a monitor in the real agy.

Claude Code, Codex and OpenCode get no such rules: the engine starts them with your own permission settings, and removes none of your rules. When such a client asks for `monitor.sh`, allow it in the settings of that client.

## Facts about agy

Checked with agy 1.5.32, and the rows on permission rules with 1.6.7. "Trial" is a small run with the real agy in a temporary repository.

| Fact | Source |
| --- | --- |
| Conversations are in `~/.gemini/antigravity-cli/`: `conversations/<id>.db` and `brain/<id>/.system_generated/logs/transcript.jsonl` | Trial |
| `cache/last_conversations.json` holds the latest conversation id of each folder | Trial |
| `--conversation <id>` opens a conversation again. agy prints this command when it ends | `agy --help`, trial |
| Tokens are in the transcript: `input_tokens` (without cached ones), `cache_read_tokens`, `output_tokens` and `model` for each answer | Trial |
| Subagents are conversations of their own, named in `brain/<id>/.system_generated/subagents/` | Files of agy |
| Instruction files: `AGENTS.md` and `GEMINI.md`, from the folder up to the repository root; the part of a file above 24 KB is cut | Documentation that agy installs |
| Modes: `--mode accept-edits`, `auto`, `plan`. `auto` needs a working sandbox and is not offered to each account | [Modes](https://antigravity.google/docs/cli/modes) |
| A read role in a worktree outside the temp folder: `git rev-parse`, `log`, `status` and `diff` ran with no question, the repository was readable, the protected folder was not visible, and a write in the Git folder failed as read-only | Trial |
| The rule for a command is `command(...)`. `run_command` is the name of the tool, not of a rule. A target is a prefix, word by word; `regex:` makes it a pattern | [Permissions](https://antigravity.google/docs/permissions) |
| A prefix rule: a quoted path, a pipe and `2>&1` pass; each command of a chain needs its own rule; `$(...)` asks; `git fetch --upload-pack=...` asks | Trial |
| A regex rule must match the whole line, with its pipes, and agy does not look at the options of the command then: a loose pattern let `--upload-pack` pass | Trial |
| `--settings` with `permissions` replaces the saved rules, also with an empty list. Without `permissions` the saved rules hold | Trial |
| With `--sandbox`, a command that a `command` rule allows ran outside the sandbox with no question, and `herdr` reached its socket | Trial |
| agy sets `ANTIGRAVITY_AGENT` for the commands that it runs | Trial |
| Rules: deny, then ask, then allow, in each mode | [Permissions](https://antigravity.google/docs/permissions) |
| The sandbox has no network. A command that needs it, such as `git push`, leaves the sandbox and is reviewed | [Sandbox](https://antigravity.google/docs/sandbox) |
| Hooks: `hooks.json` with `SessionStart`, `PreToolUse`, `PostToolUse`, `PreInvocation`, `PostInvocation`, `Stop`. `PreToolUse` can deny. A hook that fails or is too slow lets the call through | [Hooks](https://antigravity.google/docs/hooks) |
| Plugins: `agy plugin install`, `import`, `list`, `validate` | `agy plugin --help` |

Not known:

- the name of agy's login in the keyring of each system;
- git in a write role in a worktree. No rule opens the Git folder for a write role, so a commit can need to leave the sandbox. By the documentation, `auto` then checks the command and lets a safe one pass, and `accept-edits` asks you. No trial checked this outside the temp folder;
- the rule on the protected data in a write role and in the main checkout: the tests check the settings file, and the trial checked only a read role in a worktree;
- what `auto` does for an account that does not have it;
- whether a review in `auto` lets each `git push` and `gh` call of an implementer pass.

## Plugins

This marketplace is not installed in agy. `agy plugin install` takes a Claude Code plugin folder, but that is not enough: the tools of agy have other names (`run_command`, `write_file`) and its hooks get and give other JSON. A copied hook would look like a guard and would not guard. A lane agent does not need the plugin: its brief holds its role and its result protocol.
