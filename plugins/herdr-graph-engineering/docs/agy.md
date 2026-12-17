# agy (Antigravity CLI) as a lane agent

Purpose: what works when a lane agent runs on `agy`, Google's Antigravity CLI, what does not work, and what nobody checked.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

`agy` is a kind as `claude`, `codex` and `opencode` are. Each role lists it last, so the recommended kind stays the same. Choose it with `preferred-agents`, for example `claude; impl: agy`, or for one node when the orchestrator asks.

**The orchestrator does not run in agy.** Only lane agents do.

## Sign in first

An agy without a login opens your browser on a sign-in page. So the engine never starts agy when it sees no login. It asks you with a NEEDS YOU item, `agy is not signed in: <lane> <node>`, and `kind.sh` says `NOT SIGNED IN`. While other kinds are installed, agy is left out of the list with a `WARNING`.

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
| Brief and follow-up | Yes | As for each kind, with `brief.sh` |
| More folders | Yes | The lane input `add_dirs` gives `--add-dir` |
| Result | From the result file and the screen | No hook of this plugin runs in agy |
| Blocked on a question or a permission | Yes | Herdr shows `blocked` |
| A running subagent or task | Counts as work | Herdr says `idle` then. The last line of the screen (`1 subagent(s)`, `1 task`) decides. There is no nudge and no `stopped` event |
| A text sent while agy works | Waits in its queue | `brief.sh` says `QUEUED`. It does not send the same text again while one waits |
| Folder trust dialog | Yes | Enter takes "Yes, I trust this folder". A standing answer holds only for its own repository |
| Session id | Yes | From Herdr when its agy integration is installed, else from agy's own folder. With two agy agents in one folder the plugin does not guess |
| `reopen.sh`, `restore.sh` | Yes | `--conversation <id>`, with the model and the rights of the role |
| Prune and close | Yes | As for each kind |
| Tokens | Yes | From the transcript of the conversation and of its subagents |
| Cost | **Not known** | agy records none and `references/prices.json` has no Gemini price. The panel shows `?`, never 0 |
| Data rules (PHI, PII, BAA) | **Refused** | No guard of this plugin runs in agy, so agy never gets marked work |
| Skills and hooks of this plugin | **No** | See "Plugins" |
| Orchestrator, waiter, resume block, auto-compact | **No** | Not built |

## Read roles

`kind.sh` starts agy with session settings (`--settings`, a file in the state folder `herdr-graph/agy/`). Your own settings file does not change. The file holds your own permission rules and these:

- allow `write_file(<lane folder>/reports)`, so the report needs no question;
- deny `write_file(<checkout>)`, and the same for each folder of `add_dirs`.

A deny rule of agy wins over each other rule and mode. Its sandbox enforces it for commands too. A trial with the real agy showed both: the file tool was refused, and a shell write in the checkout failed as read-only. `kind.sh` prints `GUARD agy` when this rule is set. A command that runs outside the sandbox is not held. So the orchestrator still checks that the checkout did not change.

Only the brief guards (`GUARD brief`) when:

- the checkout of the lane is not known;
- the lane works in the main checkout, because the report folder is inside it;
- a path holds a space or a pattern sign;
- your agy settings do not parse.

The `plan` mode of agy is not used: it is an instruction to the model, not a lock.

## Facts about agy

Checked with agy 1.5.32. "Trial" is a small run with the real agy in a temporary repository.

| Fact | Source |
| --- | --- |
| Conversations are in `~/.gemini/antigravity-cli/`: `conversations/<id>.db` and `brain/<id>/.system_generated/logs/transcript.jsonl` | Trial |
| `cache/last_conversations.json` holds the latest conversation id of each folder | Trial |
| `--conversation <id>` opens a conversation again. agy prints this command when it ends | `agy --help`, trial |
| Tokens are in the transcript: `input_tokens` (without cached ones), `cache_read_tokens`, `output_tokens` and `model` for each answer | Trial |
| Subagents are conversations of their own, named in `brain/<id>/.system_generated/subagents/` | Files of agy |
| Instruction files: `AGENTS.md` and `GEMINI.md`, from the folder up to the repository root; the part of a file above 24 KB is cut | Documentation that agy installs |
| Modes: `--mode accept-edits`, `auto`, `plan`. `auto` needs a working sandbox and is not offered to each account | [Modes](https://antigravity.google/docs/cli/modes) |
| Rules: deny, then ask, then allow, in each mode | [Permissions](https://antigravity.google/docs/permissions) |
| The sandbox has no network. A command that needs it, such as `git push`, leaves the sandbox and is reviewed | [Sandbox](https://antigravity.google/docs/sandbox) |
| Hooks: `hooks.json` with `SessionStart`, `PreToolUse`, `PostToolUse`, `PreInvocation`, `PostInvocation`, `Stop`. `PreToolUse` can deny. A hook that fails or is too slow lets the call through | [Hooks](https://antigravity.google/docs/hooks) |
| Plugins: `agy plugin install`, `import`, `list`, `validate` | `agy plugin --help` |

Not known:

- whether the rules of `--settings` replace your saved rules or add to them, so the plugin copies yours;
- the name of agy's login in the keyring of each system;
- what `auto` does for an account that does not have it;
- whether a review in `auto` lets each `git push` and `gh` call of an implementer pass.

## Plugins

This marketplace is not installed in agy. `agy plugin install` takes a Claude Code plugin folder, but that is not enough: the tools of agy have other names (`run_command`, `write_file`) and its hooks get and give other JSON. A copied hook would look like a guard and would not guard. A lane agent does not need the plugin: its brief holds its role and its result protocol.
