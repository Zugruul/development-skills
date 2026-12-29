# Data rules (PHI, PII, BAA)

The data rules of a computer say which agent profiles may handle protected data, and which sources and vendors hold it. A source is where an ingest (intake) lane reads items, for example ClickUp or Jira. A vendor is a system a monitor or an agent reads, for example Datadog or Sentry.

- Script: `scripts/data-rules.sh`. Skill: `skills/data-rules/SKILL.md`. Tests: `tests/section-datarules.sh`, `section-datarulessetup.sh`, `section-datarulesblock.sh`, `section-datarulesguard.sh`, `section-datarulesstart.sh`, `section-datarulessanitize.sh`, `section-ingestsanitize.sh`.
- This release is phase 4: the intake sanitizer of ingest lanes (section "The intake sanitizer"), on top of phases 1 to 3 (the rule file, the setup with the typed line, the tool guard's first rules, agent profiles at start). Monitor marks and the other guards come in later phases (see "Phases").
- The tags are `phi`, `pii` and `baa`. `baa` means: only an agent covered by a Business Associate Agreement may read it.

## The rule file

`${XDG_CONFIG_HOME:-~/.config}/herdr-graph/data-rules.yaml`, mode 600.

- It is per user and per computer. It is never in a repository and never committed.
- Claude Code, Codex and OpenCode run the same bash script, so all three read the same answer.
- The rule file follows `XDG_CONFIG_HOME`, and `HOME` when `XDG_CONFIG_HOME` is not set, as for the other user files of the plugin. There is no other path and no other variable.
- A client started with another `XDG_CONFIG_HOME`, or another `HOME`, reads another rule file.

```yaml
version: 1
answer: protected            # none | protected
orchestrator: blind          # blind | strict (default blind)
confirmed:
  at: 2026-12-08T09:12:44Z
  via: terminal              # terminal | chat
  words: "I confirm: claude-enterprise and opencode-bedrock may handle phi, pii and baa data."
  hash: "sha256:<hash of the canonical content without the confirmed block>"
profiles:
  claude-default:            # the normal login: no CLAUDE_CONFIG_DIR
    kind: claude
    env: {}
    verify: { check: claude-auth, org_id: "<org id of the Team account>" }
    may_handle: []
  claude-enterprise:
    kind: claude
    env: { CLAUDE_CONFIG_DIR: "$HOME/.claude-enterprise" }
    verify: { check: claude-auth, org_id: "<org id of the Enterprise account>" }
    may_handle: [phi, pii, baa]
  opencode-bedrock:
    kind: opencode
    env: { AWS_PROFILE: "<aws profile>" }
    args: ["-m", "amazon-bedrock/<model id>"]
    verify: { check: opencode-provider, provider: amazon-bedrock }
    may_handle: [phi, pii, baa]
marks:
  sources:                   # ingest source slug, or slug/instance
    clickup: [baa]
    jira/acme: [phi, pii]
  vendors:
    datadog:
      tags: [baa]
      match:
        hosts: ["datadoghq.com", "datadoghq.eu"]
        mcp: ["datadog"]
        commands: ["datadog-ci", "dog"]
declared:                    # each entry holds the hash of what the user confirmed
  sources:                   # <ingest lane>: what its command source reads
    ingest-release-notes: { reads: none, cmd_sha256: "<sha256 of the command>" }
  probes:                    # <monitor lane>/<probe>: what a cmd: read reaches
    monitor-build/ci-queue: { reads: none, cmd_sha256: "<sha256 of the command>" }
  releases:                  # <monitor lane>/<feeder>: numbers a marked vendor may show
    monitor-slo/slo-checkout:
      vendor: datadog
      labels: [checkout, availability, target]
      read_sha256: "<sha256 of the feeder's read>"
```

Rules of the format:

- A profile name is lower-case letters, digits and `-`. `kind` is `claude`, `codex` or `opencode`. There is no `agy` profile: no guard of this plugin runs in agy, so `pick --kind agy` refuses each mark. `env` is a map of text values. `args` is a list of text. `verify.check` is required.
- The verify checks are `claude-auth`, `claude-bedrock`, `claude-vertex`, `codex-login` and `opencode-provider`. A profile with another check is never allowed for a mark.
- `opencode-provider` needs `verify.provider`: an opencode provider id (`amazon-bedrock`), or `any`: any provider opencode can use. A profile with no provider is never picked. `any` is chosen only in the setup dialog, in a terminal: the line the user types names the profile, `..., opencode-any on any provider.`, and a change of a picked profile to `any` is weakening. An agent, a chat or `--words` cannot set it: a hand edit leaves the rules unconfirmed. With a specific provider, a model in `args` (`-m provider/model`) must be of that provider; with `any`, the model may be of any provider.
- A tag other than `phi`, `pii` or `baa`, a wrong type or an unknown `version` makes the file invalid. An invalid file counts as `missing`.

## The four states

`data-rules.sh status` prints one state. It exits 0 for `none` and `protected`, and 3 for `missing` and `unconfirmed`.

| State | What it means | Marks in force | Profiles allowed |
| --- | --- | --- | --- |
| `missing` | no file, a file that does not parse, an invalid file, or an unknown `version` | every entry of the built-in list, with every tag | none |
| `unconfirmed` | the content hash is not `confirmed.hash` (a hand edit), or the file was never confirmed | the built-in list with every tag, plus the file's marks (a mark can only add) | none |
| `none` | `answer: none`, confirmed | the confirmed marks | none |
| `protected` | `answer: protected`, confirmed | the confirmed marks | each profile for the tags of its `may_handle` |

Work with no mark runs in every state. Only marked work needs an allowed profile.

### The built-in list

The script ships a fixed list, `BUILTIN_VENDORS`. A user never edits it. A change of it is a plugin pull request.

| Name | hosts | mcp | commands |
| --- | --- | --- | --- |
| datadog | `datadoghq.com`, `datadoghq.eu`, `ddog-gov.com` | `datadog` | `datadog-ci`, `dog`, `@datadog/datadog-ci`, `pup` |
| sentry | `sentry.io` | `sentry` | `sentry-cli`, `@sentry/cli` |
| clickup | `api.clickup.com`, `app.clickup.com` | `clickup` | none |
| jira | `atlassian.net`, `atlassian.com` | `atlassian`, `jira` | `jira`, `acli` |

In `missing` and `unconfirmed`, each entry counts as a marked source and a marked vendor, with `phi`, `pii` and `baa`. In `none` and `protected`, only the confirmed marks count: the user chose them.

### The content hash

`confirmed.hash` is `sha256:` and the hex SHA-256 of the canonical content: the file as JSON, without the `confirmed` block, with sorted keys, on one line, with its newline (`yq -o=json . FILE | jq -S -c 'del(.confirmed)'`). Each `status` and `check` compares it.

- The hash detects a hand edit that did not compute the hash again: that edit gives `unconfirmed`.
- The hash has no secret. A process of the same user can compute it again and write it, so the hash is no barrier against an agent. No command of the script prints it: only a confirmed change (setup, mark, declare) writes it.
- The barrier is the tool guard: it denies every session a write to the rule file.

### Declarations are keyed by content

A declaration lets data out: a command source that reads no marked system, a probe that reaches no vendor, or the numbers a marked vendor may show. Each entry holds the SHA-256 of the command or read that the user confirmed:

- `declared.sources.<lane>` and `declared.probes.<lane>/<probe>`: `reads` (`none` or a marked name) and `cmd_sha256`. `declare` refuses `--reads` with a name that has no mark (`NOT MARKED`, exit 2): such an entry lets data out like `none`, so use `--reads none`.
- `declared.releases.<lane>/<feeder>`: `vendor`, `labels` and `read_sha256`.

An entry applies only when the current command or read has the same hash. A new lane or probe with an old name and another command gets no old declaration: `UNDECLARED SOURCE`, `UNDECLARED PROBE` or `UNDECLARED RELEASE`, exit 6. An entry with no hash never applies, and `status` prints a `WARNING` for it. `data-rules.sh hash --read TEXT` prints the hash of a command. No declaration applies in `missing` or `unconfirmed`.

## Setup, in a terminal

`data-rules.sh setup` (or the skill `/herdr-graph-engineering:data-rules`, which gives the command) is a dialog. It runs only when its stdin is a terminal: a Herdr popup pane, or the user's own terminal. The typed text goes straight to the script, with no model between. With no terminal it prints `NOT A TERMINAL` and saves nothing (exit 6). The tool guard also denies an agent's setup. Only the answer none may come from a chat (`setup --none --words`, "Changes from a chat" below). The script cannot tell a pty that an agent starts (`script`, `expect`, `unbuffer`) from the user's terminal, so the tool guard is the barrier there: it denies every shell call that runs `data-rules` under a pty wrapper, and every `setup` call (next sections). A spelling with no literal name `data-rules` is not seen (see "Limits" under "The tool guard").

```
Data rules for this computer.
This setting is for this computer only. It is not in any repository.

Do you handle PHI or PII, or must some tasks use a specific agent because of a BAA?
Type yes or no: no

You answered: no. No agent on this computer may handle PHI or PII.
To confirm, type: none
> none
Saved. Data rules: none.
```

The answer yes lists the profiles found on this computer (`profiles --detect`) and the file's other profiles, numbered. `add` adds one that is not in the list (name, kind, the environment that selects it, the value its verify check compares). The user types the numbers of the profiles that may handle protected data, then the tags (`phi`, `pii`, `baa` or `all`). The dialog prints a summary and the line to type, for example `I confirm: claude-enterprise and opencode-amazon-bedrock may handle phi, pii and baa data.`. When a picked profile has provider `any`, the summary says so and the line ends with it: `I confirm: claude-enterprise and opencode-any may handle phi, pii and baa data, opencode-any on any provider.`. `add` for an opencode profile asks for a provider id or `any`. Then it asks for the marked sources (clickup, jira, github, other) and vendors (datadog, sentry, other); a built-in vendor gets its `hosts`, `mcp` and `commands`. The marks get the same tags.

- A wrong typed line saves nothing: `The text is not the same. Nothing is saved. Try again.`
- The profiles are saved right after the typed line, before the mark questions. If the input ends during those questions, setup prints `No input. The profiles are saved; no source or vendor is marked by this setup. Run data-rules.sh mark to mark them.` (exit 6). Before the typed line, the end of the input saves nothing.
- The file is written with mode 600, in a folder with mode 700, with `confirmed` (`at`, `via: terminal`, `words`, `hash`). After the write the script reads the file back: it must have the state it wrote.
- Setup keeps the file's marks (they only add) and its profiles. It keeps the declarations only of confirmed rules: a declaration in a file that is `missing` or `unconfirmed` is not confirmed by this dialog, so it is dropped.
- A profile entry holds no key. Keys come only from the environment of the client.

## Weakening changes

A change of confirmed rules is **weakening** when it is one of these (`data-rules.sh weakening --new JSON` lists them):

- a change of `answer`, or `orchestrator` from `strict` to `blind`;
- a new tag in a profile's `may_handle` (a new allowed profile too);
- a change of `kind`, `env`, `args` or `verify` of a profile that may handle a tag;
- a mark removed, a tag removed from a mark, or a `match` entry removed from a vendor;
- a `declared.sources` or `declared.probes` entry that reads `none` or a system with no mark (new, or with a new command), or that reads a system with fewer tags than before;
- a new `declared.releases` entry, a new label in it, or a change of its `vendor` or read.
- a new kind of write in `actions.<source>` (`allow-action`, section "Protected writes");
- a lifecycle's writes allowed in `lifecycle_writes.<source>.<name>`, new or for a changed file (`allow-lifecycle`, section "Protected writes");
- a sanitizer allow-list (`sources.<name>.keep`) that keeps a field more than the list in force, also a removed list when the built-in list is wider (section "The intake sanitizer").

Every change of rules that are not confirmed (`missing`, `unconfirmed`) counts as weakening.

`mark`, `declare` and `keep` change confirmed rules (in `missing` or `unconfirmed` they print `NOT CONFIRMED` and exit 3: run the setup first). A weakening change prints `WEAKENING <change>` lines and needs the typed line in a terminal, for example `I confirm: remove the mark of vendor datadog.` or `I confirm: ingest-notes reads none.`. A stricter change (a new mark, a profile with fewer tags, a declaration that reads a marked system) needs no typed line in a terminal.

### Changes from a chat (`--words`)

With no terminal, a stricter change needs `--words "<the user's words>"`. The script records them with `via: chat`.

- A weakening change with `--words` is refused: `WEAKENING ...`, exit 6, nothing saved.
- With no terminal and no `--words`: `NO WORDS`, exit 6.
- While AFK is on in any session of this user: `AFK`, exit 6. The change waits for the user.
- The setup from a chat gives only the answer none: `setup --none --words "<the user's words>"`. It writes the strictest rules (`answer: none`, no profile may handle a tag) with `confirmed` (`via: chat`, `words`, `at`, `hash`), and reads the file back, as the terminal setup does. It keeps the file's marks, and the declarations of confirmed rules. Over confirmed rules, a change that drops a mark or a declaration is refused (`WEAKENING ...`, exit 6). `NO WORDS` and `AFK` apply as above.
- `setup --words` without `--none` is refused (`WEAKENING ...`, exit 6, nothing saved): a setup that lets any profile handle protected data runs only in a terminal. Another flag is a usage error (exit 2).
- The skill asks the chat question with the client's question tool: "May agents on this computer handle PHI, PII or BAA-only data?", with the options "None (Recommended)" and "Some (terminal setup)". On "None" it runs the call above with the user's answer as `--words`; on "Some" it gives the terminal command.

## The block before setup

In state `missing` and `unconfirmed`:

- **Ingest lanes.** `ingest.sh new`, `fetch` and `start` print `DATA RULES NOT SET (state S)` and exit 6. The engine's `tick` writes `WAIT <lane> data rules not set (state S)` and fetches and starts nothing.
- **Monitor reads and feeders.** Each probe (`monitor.sh probe`), each `cmd` target and each feeder asks `data-rules.sh check --reach READ` before it reads. It is refused for an `mcp:` read; an `http:` or `page:` read of a host that is not this computer (`localhost`, `127.x.x.x`, `::1`); and a `cmd:` read whose command word (see "The command word" below) is a command of a built-in vendor, or whose text holds a vendor host or a URL of an outside host. `file:`, `lane:`, `pr:`, `panel:` and `graph:` reads run.
- **Agent calls.** The tool guard denies every session the built-in vendors (next section).

In state `none` and `protected` these reads run. Phase 5 matches monitor reads to the marked vendors.

### The command word

`check --reach` and the tool guard (rule 4) match a marked command by the command word of each part of the text. The parts are split at `|`, `;`, `&`, a new line, `$(`, a backtick and brackets. In each part, these words before the command word are skipped:

- env assignments (`FOO=1`);
- wrappers, also with a folder (`/usr/bin/env`, `/bin/bash -lc`): `sudo`, `doas`, `env`, `command`, `builtin`, `exec`, `time`, `nohup`, `nice`, `xargs`, `timeout`, `watch`, `stdbuf`, `unbuffer`, `script`, `flock`, `ionice`, `chrt`, `caffeinate`, `eval`, `su`, `setsid`, `taskset`, `strace`, `ltrace`, `parallel`, `busybox`, `corepack`, `chronic`, `unshare`, `firejail`, `dotenv`, the shells `bash`, `sh`, `zsh`, `dash` and `ksh` (so `bash -c 'jira ...'` and Codex's `["bash", "-lc", "..."]` match the command they run), the package runners `npx`, `pnpx`, `uvx`, `npm`, `pnpm`, `yarn`, `bunx` and `dlx`, and a runner with its subcommand: `uv run`, `pipx run`, `bun x`, `bun run`, `op run`, `doppler run`, `mise exec`, `asdf exec`, `poetry run`, `pdm run`, `hatch run`, `pixi run`, `devbox run`, `bundle exec`, `direnv exec <dir>` and `aws-vault exec <profile>`;
- options, and the value of an option that takes one (`sudo -u bob`, `timeout -s KILL`, `nice -n 5`, `bash -o pipefail`, `npx -p pkg`, `doppler run -p proj`, `uv run --with x`, `pipx run --spec x`); a runner's options count before and after its subcommand (`poetry -C dir run`, `hatch -e x run`, `uv --directory d run`);
- after a wrapper or a runner, the words up to its first `--`: the word after `--` is a command word too (`doppler run --any-option v -- sentry-cli`), and the guard matches both readings. It reads the words of a part once, left to right, so the work grows with the number of words, also for many `nice --` pairs;
- a number or a duration after a wrapper (`timeout 10`, `chrt 5`), the mask of `taskset`, the lock file of `flock`, and the user of `su` before `-c` (`su -l bob -c ...`).

The command word is then compared without its folder (`/usr/local/bin/sentry-cli`). A scoped package keeps its scope and loses its version (`@sentry/cli@2` is `@sentry/cli`). A vendor name that is only an argument does not match: `echo jira` and `ps aux | grep jira` run. A wrapper or a runner that is not in this list is not seen: its own name is the command word (`foo-runner sentry-cli` runs).

## The tool guard

`data-rules.sh guard [--client claude|codex|opencode]` reads the hook JSON of one tool call on stdin (`tool_name`, `tool_input`). It denies with exit 2 and `DENIED by data rules: <why>` on stderr; else it exits 0 and prints nothing. It runs in every session of every client where the plugin is installed, also outside Herdr.

| Rule | It denies |
| --- | --- |
| 1 | a path under `<git common dir>/herdr-graph/protected/` (also `protected/questions`, `tmp`, `ingest`, `streams` or `verify` alone) when the session's verified profile does not cover the tags of the lane the path belongs to: the path of a read or search tool (`Read`, `Grep`, `Glob`, `LS`, `NotebookRead`, OpenCode `read`, `grep`, `glob`, `list`), of a write tool, or a word of a shell call (read with its quotes and backslashes removed). The lane is the second part after `protected/` (`questions/<lane>-<n>.md`, `tmp/<lane>/`). A glob, a folder or an unknown name needs the tags of every open marked lane of that lane folder. With no marked lane, it denies nothing A search root at, inside or above a protected folder counts too, read as written and resolved (`..`, links, the folder part of a glob): the path of a read tool, the folder a `Grep` or `Glob` with no path searches (its `cwd`), a `Glob` pattern joined to its path, and each path of a recursive shell reader (`grep -r`, `-R` or `--recursive`, `rg`, `ag`, `ack`, `fd`, `find`, `tree`, `du`, `ls -R`, `cp -r` or `-a`, `tar`, `zip`, `rsync`, `scp`, `mv`; a reader that names no path reads its folder, and a `cd` in the call moves that folder). A root above a protected folder (the lane folder, the git folder, the checkout that holds it) needs the tags of every open marked lane of that folder: `It may not search, list or copy <root>: it holds the protected folder of a lane marked <tags>`. A root the guard cannot read (a variable, a command substitution, `cd -`) is taken as `/` (fail closed). So a session that does not cover the tags searches a folder of the checkout that does not hold the git folder (`src`), or a lane worktree, not the main checkout's top. |
| 2 | `herdr pane read` or `herdr pane listen` (also through `hx.sh`) of a pane that a marked lane owns (an `owned` entry or its gate pane), when the session's verified profile does not cover the lane's tags. A pane id from a variable or a command substitution needs the tags of every open marked lane |
| 3 | an MCP tool of a marked vendor: `mcp__<server>__<tool>` (Claude Code, Codex), `<server>_<tool>` (OpenCode), when a word of the server is one of the vendor's `mcp` names (`mcp__claude_ai_Atlassian__getJiraIssue` matches `atlassian`) |
| 4 | a shell call (`Bash`, Codex `shell`) whose text holds a marked host, or whose command word is a marked command (see "The command word"); a web call (`WebFetch`, `WebSearch`, OpenCode `webfetch`) whose input holds a marked host |
| 5 | a write to the rule file: a write tool (`Write`, `Edit`, `MultiEdit`, `NotebookEdit`, `apply_patch`, OpenCode `write`) whose target path is named `data-rules.yaml` or resolves to the rule file, in any case (a disk that ignores case, as on macOS and Windows drives, takes `DATA-RULES.yaml` for the rule file), also as a Windows path with backslashes (`C:\Users\me\.config\herdr-graph\data-rules.yaml`) and in the name forms Win32 opens as the same file (a trailing dot or space, `::$DATA`) (its `file_path`, `filePath`, `path` or `notebook_path`, and a patch's `*** Add File:`, `*** Update File:`, `*** Delete File:` and `*** Move to:` lines; the text it writes does not count), or a shell call whose text names `data-rules.yaml` (a read or a `grep` too: use the client's own read and search tools for those); and a shell call that names `data-rules` (`.sh` optional), read with its quotes and backslashes removed: every such call under a pty wrapper (`script`, `expect`, `unbuffer`, `socat ... pty`, a Python `pty`), the word `setup` anywhere after it (except the chat setup of the answer none: a call with no `$`, backtick or `eval` in which each part that holds `setup`, split at `|`, `;`, `&` and brackets, runs `data-rules` with `setup`, `--none` and `--words` after it), and `mark` or `declare` anywhere after it unless their own part of the call (split at `|`, `;`, `&` and `$(`) holds `--words` after `data-rules`. For the shell rules, the body of a quoted heredoc (`<<'D'` or `<<"D"`) that a line of its own, `cat >FILE`, `cat >>FILE` or `tee [-a] FILE`, writes to a file is text, not a call (a brief that mentions the setup); a heredoc with no end line, an unquoted delimiter or another reader, or a call that also holds a pty wrapper, is read whole. Also a write to the session's own verify file, while `HERDR_GRAPH_VERIFY_FILE` is set: a write tool whose path resolves to it, or a shell call that names its path or its file name, or (read with its quotes and backslashes removed) names `HERDR_GRAPH_VERIFY_FILE` or the folder `protected/verify` (a read or a `grep` too: use the client's own read and search tools for those), or runs a verify check: a part of the call (split at `|`, `;`, `&`, a new line, `$(`, a backtick and brackets) in which `data-rules` (`.sh` optional) has `verify` as its next word, or a part (split at `|`, `;`, `&` and a new line) that holds the words `verify --self` (also in a commit message), or the word `verify` after a variable (a word that starts with `$`) or after the end of a command substitution (a backtick, or a `)` in a part with `$(`); line continuations (a backslash before a new line) are joined first; a commit message or a `grep` that only mentions both passes (section "The agent's own check") |

- The marks it checks: in `none` and `protected` the confirmed marks; in `missing` and `unconfirmed` every built-in vendor with every tag, plus the file's marks. A marked source whose first part is a built-in name (`jira/acme`) marks that built-in vendor's hosts, MCP servers and commands: a call cannot tell instances apart.
- What the session may reach: a call passes only when the session's profile covers every tag of the vendor. The session's profile is `HERDR_GRAPH_PROFILE`, and it counts only in state `protected`, for a profile with a known verify check, when the file `HERDR_GRAPH_VERIFY_FILE` holds `{"result": "VERIFIED", "profile": "<the same name>"}`. The started agent writes that file in its own verify check (section "Agent profiles at start"). A session with no verified profile covers no tag, so every marked vendor is denied to it. The guard also denies a write to the session's own verify file.
- The message names the session's profile, the vendor and the tags: `DENIED by data rules: this session runs on no verified profile. It may not reach datadog data (phi, pii and baa). ...`
- Input that is not JSON is denied. A call the guard cannot read in 8 s (each of the two parses of the complete check, under `timeout` or `gtimeout` when one is on the PATH) is denied, and so is a call with a part that needs a process of its own (a search program, a pane, a protected path) more than 10 s after the start: a hook that runs past the client's limit (20 s) lets the call run. With no `jq` or `yq`, a call that may reach a vendor or the rule file is denied.
- Hooks: Claude Code and Codex run it as a `PreToolUse` hook (`hooks/hooks.json`, matcher `Bash|Write|Edit|MultiEdit|NotebookEdit|Read|Grep|Glob|LS|NotebookRead|WebFetch|WebSearch|mcp__.*|shell|exec_command|local_shell|unified_exec|apply_patch|web_search`). Codex runs it only after the user trusts the hooks. OpenCode runs it in `tool.execute.before` (`opencode/herdr-graph.js`), which throws to stop the tool.
- Leak guards (phase 6, section "Leak guards"): a commit or GitHub text from a marked lane's checkout with a PII shape is denied.
- Limits of rule 1 for search roots: the guard knows the protected folder of the session's checkout, of the repository a root is in, and of the home (the state folder). A root above another repository (a parent folder of many checkouts) is checked against those only, so a protected folder of a third repository under it is not seen. A shell reader that is not in the list above (a script, `python -c`, `cat` of a file list) is not seen either.
- Limits of every shell-text rule (rules 1, 2, 4 and 5, the verify-file rule, the leak guard): such a rule reads the text of the call. It cannot catch a computed subcommand (`$(printf ...)`, a variable that holds the word), a computed file path, an encoded call (`base64 -d | sh`), or a file written first and run later. The real controls are the write-tool rules (they read the path a tool writes, never its text) and the session coverage check (a session with no verified profile covers no tag, so a marked lane's agent never starts on it).
- Limits: the guard is a hook, not a wall of the operating system. A script an agent writes and runs can still reach a vendor. The same holds for the typed line: a pty that an agent starts looks like a terminal to `data-rules.sh`, so the guard's pty and `setup` rules are what stop an agent from typing it; a spelling of the call that does not hold the literal name `data-rules` (a script the agent writes first, a link, a name built by `printf`) is not seen, also in one call. A pty wrapper (`script`, `expect`, `unbuffer`, `socat`, a Python `pty`) with a variable, a command substitution or `eval` is denied, because the guard cannot read the name in it. The pty wrapper counts behind every word that "The command word" skips (`timeout 60 script`, `sudo -u me script`, `bash -c "script ..."`, `{ script ...; }`, `then script`). What remains is a pty wrapper with no expansion that runs a link or a script by another name. A vendor command behind a wrapper or a runner that is not in "The command word", with no `--` before the command, is not matched. A vendor reached through a proxy host or a renamed MCP server is not matched: add the name to its `match`. It reads the rule file of the session's own environment (`XDG_CONFIG_HOME`, else `HOME`): a client started with another one reads another file. The engine starts lane agents with its own (`herdr tab create --env`).

### The short check

The complete check of a shell call starts 55 to 75 processes, and more for each part of a long call. So the guard first runs a short check: two parses in at most four programs (`cat`, `yq` when there is a rule file, `jq` under `timeout`). It has one answer, "harmless", and then the call passes. Any other result runs the complete check: another answer, an error, its time limit (2 s), a file it cannot read. It never refuses a call itself, and it keeps nothing between two calls: a stored answer would be a file that an agent could write.

A call is harmless when all of this holds:

- The input is one JSON value and a shell call. Its text has at most 16,000 characters, all of them printable ASCII, tabs or new lines. The session has no verify file.
- The text, read without quotes and backslashes and in any case, holds none of the words that a refusal of rules 1, 2 and 5 or of a lane-agent rule needs (for example the name of this script, the protected folder, `herdr pane`, the lane-agent mark). The word alone sends the call to the complete check.
- It holds no `git commit`, `git tag` or GitHub text command (the leak guard), and no program that reads or moves a folder tree (`find`, `rg`, `mv`, `tar`, ..., `grep -r`, `ls -R`, `cp -r`).
- With a variable, a command substitution or `eval` in it, no part runs a pty wrapper.
- Rule 4 finds no marked host and no marked command, with the same jq code as the complete check, for each state that the rule file can be in: its answer, and unconfirmed. So a mark of an everyday word (`make`, `vault`) counts too, and the short check needs no hash of the file.

A new refusal rule for shell calls needs its word in the short check (`DR_SHORT_JQ`) and its cases in `tests/_guardcases.sh`. `tests/guard-compare.sh OLD-SCRIPTS NEW-SCRIPTS` compares two versions of the guard on every case and on generated calls. The three clients run the same script, so the short check is the same in each.

## The intake sanitizer

An ingest (intake) lane pulls items from a source, for example ClickUp tasks. On a computer that handles protected data, each item of a marked source goes through the sanitizer before it enters the buffer. So the buffer, and everything the orchestrator pulls from it, holds sanitized text only, and any agent can work from it (also an agent on a profile that may not handle protected data). The raw item is never stored.

- Command: `data-rules.sh sanitize --source NAME [--reads NAME]`. It reads JSON lines (one item each) on stdin and prints the sanitized items. `--reads`: the marked system that a command source reads (its `declared.sources` entry).
- `data-rules.sh sanitize --text [--source NAME] [--own ID]...` does the free-text step alone, one line at a time. `--own`: an id of the item, which stays.
- When it applies:

| State | What `sanitize` does |
| --- | --- |
| `none` | a pass-through: every line stays as it is, and ingest works as before |
| `protected` | a source with a mark (`phi`, `pii` or `baa`: the source, a name it is under, or the system it reads) is sanitized; a source with no mark passes as it is |
| `missing`, `unconfirmed` | every source is sanitized (fail closed); no ingest lane fetches in these states anyway |

### The steps

1. **The allow-list.** The item keeps only the fields of its source's allow-list, and drops every other field. The allow-list is `sources.<name>.keep` in the rule file, else the one of a name it is under (`clickup` for `clickup/team`), else of the system a command source reads, else the built-in list of its first part (`clickup`, `jira`, `github`), else the built-in list for any source:

   | Built-in list | Fields |
   | --- | --- |
   | any source | `id`, `qualified_id`, `url`, `state`, `status`, `status_group`, `priority`, `labels`, `tags`, `updated_at`, `created_at`, `due_date`, `start_date`, `closed_at`, `assignee`, `assignees`, `parent`, `action`, `ok`, `before`, `after` (the outcome of a protected write) |
   | `clickup` | the list above, and `custom_id`, `list_id`, `folder_id`, `space_id` |
   | `jira` | the list above, and `key`, `issue_type`, `project_key` |
   | `github` | the list above, and `number`, `repository` |

   An assignee keeps only its handle: `id` (an id shape), and `username`, `login` or `handle` only when the value is one word of letters, digits and `. _ -` (a display name such as `Jane Roewen` is dropped). A string assignee stays only in that shape too. Never a name or an email.

   A kept field that is no free text, label or tag gets the PII check: an id field (`id`, `qualified_id`, `number`, `key`, `custom_id`, `list_id`, `folder_id`, `space_id`, `project_key`) must be an id shape (letters, digits and `_ . : / # -`); a link (`url`), a date, any other kept string and each key of a kept object must stay the same through the placeholders (the long numbers of a link's path, and a date shape, stay). Any other value refuses the item (step 3), so a link never breaks silently. An `id` or `qualified_id` that is no id shape drops the item.

   Labels and tags go through the free-text step, and are always a list: `null` gives `[]`, one string a list of one, and a null or nameless label is left out. A free-text field whose value is `null` is left out (never the text `null`), and so is a null comment.
2. **The free text.** `title`, `body`, `description` and `comments` always stay, through the placeholders. `children` (the items of an epic) are sanitized one by one, with the same steps. The placeholders replace these shapes:

   | Shape | Placeholder |
   | --- | --- |
   | an email address | `[email]` |
   | a phone number (`555-201-7788`, `(555) 201-7788`, `+44 20 7946 0958`) | `[phone]` |
   | a US social security number (`123-45-6789`) | `[ssn]` |
   | a date after `DOB`, `date of birth`, `birth date`, `birthday` or `born` | `[dob]` |
   | a street address (`42 Elm Street`) | `[address]` |
   | a number of 6 digits or more that is not part of the item's own id, and a card number | `[number]` |
   | a person after `Mr`, `Mrs`, `Ms`, `Miss`, `Mx`, `Dr` or `Prof`; a name after `Patient:`, `Client:`, `Customer:`, `Member:`, `Contact:`, `Name:` and similar words | `[person]` |

   Names of things that are not people (products, systems, organizations) stay. A plain date (`2026-12-01`) and a version (`1.2.3`) stay.
3. **The check.** The sanitized item must not hold a value of a dropped field (each text or number of 4 characters or more, case ignored). A value that is also in a kept field that is no text, label or tag (for example the same handle as the assignee) does not count. On a hit the item is refused: the buffer gets only its `id`, `qualified_id`, `state`, the labels that hold no dropped value, the title `[refused by sanitizer]`, no body text, and `refused: true`. Ingest never proposes or starts a refused item (`ingest.sh start` says `REFUSED`, exit 6); the user skips it and reads it at the source.
4. **No model.** No model sees the raw text in these steps. There is no model pass.

An adapter's workflow line (`{"_meta": {...}}`, [Ingest lanes](ingest.md#adapters)) is no item: it keeps only `me` in a handle shape, and each status's `name` (only when the placeholders leave it as it is), `group` (one of the four groups) and `order`; the ingest keeps nothing else of it. A line that is not a JSON object is dropped, never passed. An item the sanitizer cannot read is dropped too. A dropped line is counted, never shown: when some lines are items, `sanitize` prints `DROPPED: <n> of <m> line(s)` on stderr and exits 0, and the fetch line says `<n> line(s) dropped`. When no line is an item (an adapter that prints a JSON array, or pretty-printed JSON), it prints `NO ITEM LINE: <m> line(s) ...` on stderr and exits 1, so the fetch fails ("the sanitizer failed") and keeps nothing: a broken adapter shows as an error, never as 0 new items. Each sanitized item has `sanitized: true`.

### The limit

The free-text step is a heuristic. It catches common PII shapes. It cannot catch every name of a person, or a diagnosis written in plain words. The allow-list is the main control: a field that is not on it never reaches the buffer, and the check refuses an item whose text repeats a dropped value. Keep the adapter's output small (the presets of `monitors-extended` print only `id`, `title`, `url`, `body`, `priority`, `labels`, `updated_at` and `state`). A dropped short word (4 characters or more) that the text uses too refuses the item: put that field on the allow-list, or leave it out of the adapter's output.

### The allow-list in the rule file

```yaml
sources:
  clickup:
    keep: [id, qualified_id, url, state, priority, labels, updated_at]
```

- `data-rules.sh keep --source NAME --fields a,b,c [--words W]` sets it. `data-rules.sh keep --source NAME --reset [--words W]` goes back to the built-in list.
- A field name is letters, digits and `. _ -`. A free-text field (`title`, `body`, `description`, `comments`) and `children` are no keep fields (exit 2): they are always sanitized.
- A list that keeps a field more than the list in force (also `--reset` to a wider built-in list) is a weakening change: `WEAKENING source NAME keeps more fields: <fields>`. It needs the typed line in a terminal: `I confirm: source NAME keeps the fields a, b, c.` A narrower list is stricter.
- `status` prints one `KEEP source NAME <fields>` line for each list in the file.

### Command sources

A command source may read any system. It is every ingest lane but a built-in source (`github`, `jira`, `clickup`) with its own preset that runs that preset's own adapter command, word for word, as the `monitors-extended` plugin beside this one ships it (`ingest-presets/<preset>.yaml`; a preset file of the repository or the user does not count). The rule keys on the source and the command, not on the preset label: a lane file edited to another preset, a built-in source with a command of its own, and a built-in adapter with one line added are command sources too. With no `monitors-extended` beside this plugin, every lane is a command source (fail closed). `ingest.sh new` refuses a built-in preset on another source (`BAD PRESET`, exit 2). and `ingest.sh new` refuses a built-in preset on another source (`BAD PRESET`, exit 2). On a computer whose rules hold any mark, its ingest lane needs an entry `declared.sources.<lane>` in the confirmed rules, for its command: `data-rules.sh declare --source L --reads none|NAME --cmd CMD`. With no entry, `ingest.sh fetch` prints `UNDECLARED SOURCE L: ...` (exit 6), and the tick writes `WAIT L UNDECLARED SOURCE ...` and fetches nothing. An entry that reads a marked system makes the sanitizer treat the items as that system's: a marked source (`--reads clickup`, with the source's allow-list) or a marked vendor (`--reads helpdesk`, with the built-in list for any source).

### An adapter on a profile

A source that only one account reaches (a connector of an enterprise account) is read by an adapter on that account's profile: the ingest setting `profile` (an agent kind) picks the allowed profile for the source's marks (`pick`), runs the adapter with its env, `HERDR_GRAPH_PROFILE` and a fresh verify file, and keeps the items only when the client the adapter started verified that profile ([Ingest lanes](ingest.md#an-adapter-on-a-profile)). No allowed profile, no mark or no `VERIFIED`: the fetch fails and keeps nothing. The sanitizer runs on every item as before.

### Retention and purge

- An archived sanitized item keeps its file 7 days at the most, whatever `archive-retain` says. Its summary line in `archive/index.jsonl` keeps the id and the outcome, never a title or a reason.
- `data-rules.sh purge --repo DIR --lane L` (it runs `ingest.sh purge`) removes the stored items of a stopped ingest lane: buffer, consumed, archive, briefs, the proposal and a fetch folder. Each id stays in `archive/seen.jsonl`, so the item never comes back. It waits (`PURGE WAITS`, exit 6) while the lane runs or a lane it fed is open.
- `ingest.sh close` prints a `PURGE:` line with that command when the lane keeps sanitized items.

### A lane the user starts: new-lane

`data-rules.sh new-lane --lane NAME [--repo DIR] [--pattern P] [--why REASON] [--words WORDS] [--gate CMD]` reads the task text on stdin (in a terminal: the lines up to one that holds only a dot). Unless the rules are `none`, the text goes through the free-text step before anything is stored. The lane's idea is the first line of the sanitized text, and its brief holds the sanitized text. It prints `NEW LANE NAME: <idea>`. `--why` and `--words` are the reason of the lane type and your words that name it, sanitized the same way; `--pattern hotfix` needs `--words`.

## Data requests

A lane whose profile may not read a marked source can ask for the data. The user allows each request. A separate fetch agent, on a profile that may read the source, fetches the data and anonymizes it. The requesting lane gets only the anonymized result. It never sees raw data.

### The request

1. The lane agent writes, on a line of its own, `NEED DATA: <source or vendor> | <what: query, ids or item> | <why>`, and ends its turn with the `question` RESULT line.
2. The engine reads that ask on its next tick (the agent's Stop hook claim or its screen) and runs `data-rules.sh request --lane L --node N --line "<the ask>"`. The orchestrator can run the same command with `--source S --what W --why Y`.
3. The request text names the source, ids and fields only, never client data. It gets the same scan as a question of a marked lane: a request with a PII shape, or a key, is refused (`PROTECTED TEXT`, exit 6). Its text is not stored; the lane is told to ask again with ids and fields only.
4. The same ask of the same run of the node is the same request: a tick that reads it again prints `(already recorded)` and does nothing.

| State of the rules, source | What `request` does |
| --- | --- |
| `missing`, `unconfirmed` | refuses: `NOT CONFIRMED: Set the data rules first` (exit 3) |
| `none` | no request is needed: `DATA DIRECT <id>: rules none: read the source directly`. The lane agent gets that answer. |
| `protected`, a source or vendor with no mark | `DATA DIRECT <id>: <source> has no mark: read the source directly` |
| `protected`, a marked source or vendor | one NEEDS YOU item (next section): `DATA REQUEST <id> asked` |
| `protected`, a standing rule for this lane and source | allowed at once, with no item: `DATA REQUEST <id> allowed by the standing rule` |

The request id is `<lane>-dr<n>`. The lane file records each request in `.data_requests`: the id, the node and its run, the source, what, why, the tags, the profile that would fetch, the anonymizer rules and the state. It never holds fetched data.

### The action item

The NEEDS YOU item is a question of kind `data-request`, with the request id as its source. It names the lane, the node, the source and its tags, what, why, the profile that would fetch (or `none`: then an allow ends with `NO PROFILE`) and the anonymizer rules (the source's allow-list, the placeholders, the refusal check). Its options are `Allow once (Recommended)` and `Deny`. The lane shows `waits for data <id>`.

- Only the user decides it. The orchestrator puts it to the user (auto-ask puts it in a dialog when AFK is off) and records the user's own words: `data-rules.sh allow --lane L --id ID --words "<their words>"`, or `data-rules.sh deny ...`.
- It is never decided by the orchestrator (reason `secret`): `allow` and `deny` refuse while AFK is on, the request then waits under NEEDS YOU, and `lane.sh answer --by afk|orchestrator` refuses the question. A plain `lane.sh answer` of it is refused too: it would start nothing.
- The panel's `[x]` on it withdraws the request (state `withdrawn`): nothing is fetched.
- **A standing rule.** Only the user's own command makes one, for one lane and one source: `data-rules.sh allow-fetch --lane L --source S --words "<their words>"`. It is saved in the rule file (`fetch_allow`), under the content hash, never under AFK. Nothing else makes one. Then each request of that lane for that source is allowed with no question.

| Command | Prints | Exit |
| --- | --- | --- |
| `allow` | `ALLOWED <id>: profile P (kind) fetches; next: fetch.sh start ...`, or `NO PROFILE <id>: ...` (the request fails; tell the user) | 0, 6 refused (`NO WORDS`, `FOR THE USER`, `NOT OPEN`, `NO PROFILE`) |
| `deny` | `DENIED <id>: denied by the user`. The lane agent is told `denied by the user`. | 0, 6 refused |
| `allow-fetch` | `STANDING FETCH L S: ...` | 0, 2 usage, 3 `NOT CONFIRMED`, 6 nothing saved |

### The fetch agent

On allow, `fetch.sh start --lane L --id ID` starts the fetch agent (role `fetcher`, `roles/fetcher.md`). The engine tick does it too, for an allowed request; a claim under the lane lock lets only one start go on.

1. It picks the request's profile again (`data-rules.sh pick`). A profile that may no longer read the source fails the request with `NO PROFILE`.
2. It opens a tab of its own in the lane's workspace with `herdr tab create --env`: the profile's env, `HERDR_GRAPH_PROFILE`, `HERDR_GRAPH_VERIFY_FILE`, and the engine's `XDG_CONFIG_HOME` and `HOME`. The lane owns the agent, with its profile.
3. The brief goes only after the agent's own check says `VERIFIED` for that profile. Any other result: the agent is stopped, the request fails, and the user gets one NEEDS YOU item, `Data request failed: <id>`.
4. The fetcher:
   1. fetches only what the request names, with the source's declared command, its CLI or its MCP server;
   2. keeps raw data in memory, or in a `mktemp -d` folder under `protected/tmp/<id>/` that a `trap` in the same shell removes. Nothing raw goes to its brief, report, RESULT line, logs, lane files, events or the panel;
   3. pipes the fetch into `data-rules.sh fetch-write --lane L --id ID [--format json|md]`. It may add its own anonymization step before it, never in place of it;
   4. ends with `NODE fetch RESULT: pass <inbox file>` or `fail <reason>`.
5. A fetch whose agent is gone, or ended with a fail, fails the request; the user gets the NEEDS YOU item. So does a fetch that `fetch-write` refuses: the next tick stops the fetch agent and adds the item, once (`fetcher_stopped_at`).

`fetch-write` reads the raw data on stdin and keeps it in the process. Only a session whose profile (`HERDR_GRAPH_PROFILE`) may read the source writes, and only for a request in state `allowed` or `fetching`. It runs `data-rules.sh sanitize --source S` (JSON lines, one record each; `md`: the free-text step), and the refusal check on the result: a PII shape left writes nothing. It writes `<lane folder>/inbox/<id>.json` (or `.md`), mode 600, with a header: `source`, `request`, `at`, `fields_dropped`, `placeholders`, `refused` (ids only). It also writes the SHA-256 of each raw word (4 characters or more) and each pair of raw words that the result does not hold to `protected/fetch/<id>/raw.sha` (700/600), for the hand-off check. It prints `WRITTEN <id> <inbox file>`.

`data-rules.sh sanitize --check` is the refusal check alone, in every state: exit 3 with one `PROTECTED TEXT line N: <kinds>` line per line with a PII shape (never the value), else 0.

### The hand-off

`fetch.sh handoff --lane L --id ID` (the engine tick runs it for a written request):

1. `data-rules.sh handoff` checks the file again: it is the request's inbox file, it passes `sanitize --check`, and none of its words or pairs of words has a hash in `raw.sha` (no raw value of the fetch). Then the protected fetch folder goes.
2. The requesting agent gets one prompt (`fetch.sh deliver`, `brief.sh send`): the inbox path and the header. The request is `handed-over`.
3. The fetch agent is stopped at once (`dispose.sh --data-rules`).
4. A failed check: the file is removed, the request fails, the lane is told that nothing is handed over, and the user gets one NEEDS YOU item.

Each text for the requesting agent (direct read, refused, denied, failed, handed over) waits in the request's `tell` until `fetch.sh deliver` sends it, once (`told_at`).

### Protected requests (from the orchestrator)

The orchestrator itself may run on a profile that may not read a marked source (an engineering account, while only an enterprise account covered by a BAA reads ClickUp or Datadog). It asks with no lane of its own:

`data-rules.sh protected-request --source S --what W --why Y [--workspace WS] [--repo DIR]`

1. The same checks as a lane's request: the rules must be confirmed (`NOT CONFIRMED`, exit 3), and the text names ids and fields only (`PROTECTED TEXT`, exit 6).
2. Nothing to ask: rules `none`, or a source with no mark: `DATA DIRECT S: ... read it directly` (exit 0). No allowed profile may read it: `NO PROFILE` (exit 6). In both cases no lane is made.
3. Else it makes a **protected lane**, `protected-<source>-<n>` (pattern `protected`), marked with the source's tags, with the orchestrator's workspace (`WS`, default the caller's `HERDR_WORKSPACE_ID`): the fetch agent's tab opens there. Its one node, `request`, runs from the start and waits; the engine never asks it.
4. It raises the data request on that node: the NEEDS YOU item (Allow once, Deny) that only the user decides, never under AFK; a standing rule (`allow-fetch`) for that lane name and source skips the question. It prints `PROTECTED REQUEST <lane> <id> asked` (or `allowed by the standing rule`).
5. The fetch runs as for any request: the fetch agent on the allowed profile, read only (its role: a vendor CLI only with its read commands and its read-only flag, such as `pup --read-only`; logs as counts, ids, statuses and a summary, never a line as it is), `fetch-write` through the sanitizer and the refusal check, then the hand-off check.
6. The lane's node ends with the outcome: handed over, `pass` with the inbox file as its ref; denied or failed, `fail` with the reason. The orchestrator reads only that inbox file, never the source.

### Protected writes (from the orchestrator)

The same command asks for **one write upstream** on a marked source: a status change, a label, or a comment from a template.

`data-rules.sh protected-request --source S --action status|label|comment --item ID --value V [--var KEY=VALUE]... --why Y [--workspace WS]`

- **The allow-list.** Only an action kind in `actions.<source>` of the confirmed rules (`actions: {clickup: [status, comment]}`). Else `ACTION NOT ALLOWED <kind> on <source>` (exit 6), and no lane. `data-rules.sh allow-action --source S --action KIND` adds a kind: it is weakening, so only the user's typed line in a terminal adds it (`I confirm: the orchestrator may ask for KIND writes to S, each one after my allow.`); `--words` is refused. `--remove` takes a kind off (stricter).
- **A comment only from a template.** `--value template:NAME` names `${XDG_CONFIG_HOME:-~/.config}/herdr-graph/action-templates/NAME.md`, the user's own file; `--var KEY=VALUE` fills each `{KEY}`. Free text is refused (exit 2), a missing template is `NO TEMPLATE` (exit 6), a field left is `TEMPLATE FIELDS LEFT` (exit 6). The item, the value and each variable get the same PII scan as the request (`PROTECTED TEXT`).
- **Every write waits for the user.** The request records `action: {kind, item, value}` and its NEEDS YOU question starts `WRITE to <source>: ...`. A standing fetch rule (`allow-fetch`) never skips a write. Under AFK it waits.
- **A lifecycle's writes** ([lifecycle.md](lifecycle.md)): `protected-request ... --lifecycle NAME --lane L` is the status a lane's lifecycle stage sets. The item must be a task lane L works on (the item an ingest lane fed it, or an `ingest.sh link`), else `NOT LINKED` (exit 6). It is allowed without a question (`allowed by the lifecycle rule`, the request's `by: lifecycle NAME`) only when the user ran `data-rules.sh allow-lifecycle --source S --lifecycle NAME` in a terminal (weakening: the typed line `I confirm: lifecycle NAME may set its statuses on S tasks without asking me each time.`; `--words` is refused), the lifecycle file still writes the same (the allow keeps the hash of its name, tracker and statuses, `lifecycle.sh writes NAME --source S --sha`), and the value is one of its statuses. Any other case asks, as every write. `--remove` takes the allow back.
- **The fetch agent** gets a section "The write" in its brief: it makes that one change with the source's own write tool, nothing else, and pipes one line into `fetch-write`: `{id, action, ok, before, after}`. These four fields are on every built-in allow-list; the item's text is never written back.
- The lane's node ends as for a read: `pass` with the inbox file (the outcome), or `fail` with the reason.

### The audit

Each request, each allow or deny (with the user's words), the fetch and the hand-off is one line in the lane history and one `decide.sh` record of class `data-request` (`--by data-rules`), ids only. `decide.sh list` shows them.

### The guard

Every lane agent carries the mark `HERDR_GRAPH_LANE_AGENT=1`, with or without a profile. Each path that starts or resumes one makes its tab with `herdr tab create --env HERDR_GRAPH_LANE_AGENT=1`: the engine (a start, a retry, a new kind), `fetch.sh`, `restore.sh` (a new tab in the restored workspace, never its root pane) and `reopen.sh` (also with `--pane P`: a new tab in the workspace of P). A retry reuses only the node's own agent, in a pane that one of these paths made with the mark (also an agent at its folder trust dialog, which the engine started). The engine never adopts an agent that the lane does not own (one started outside these paths, with the node's name, also in the lane checkout): its pane may have no mark, and a running process cannot get one. The engine disposes of it (a working or blocked one is a WAIT) and starts a fresh one in a tab with the mark. A session with the mark or with `HERDR_GRAPH_VERIFY_FILE` is a lane agent.

The mark limits the lane agent's own tool calls only. `engine.sh` clears it (and `HERDR_GRAPH_VERIFY_FILE` and `HERDR_GRAPH_PROFILE`) at its entry: an engine process that a lane agent's session starts (`report.sh`'s tick, the SessionStart hook's `loop --ensure`) is no lane agent, so its loop, its ticks and their fetch steps run. The guard still denies the agent a direct `fetch.sh` call.

The tool guard denies a lane agent:

- `data-rules.sh allow`, `deny`, `allow-fetch` and `handoff`;
- a state write of a request (`lane.sh data-request`) and a fetch step (`fetch.sh start`, `handoff`, `deliver` or `tick`);
- a call that clears or sets the mark (`env -u`, `unset`, an assignment), or that sets the internal mark of `data-rules.sh` (`HERDR_GRAPH_DR_INTERNAL`).

Only the subcommand counts: the first word after `data-rules.sh`. A word inside a value (`--what "the allow list"`) is no subcommand. A lane agent may still run `request`, and the fetch agent runs `fetch-write`. Any session's `allow`, `deny` and `allow-fetch` need `--words` in the same part of the call.

The scripts check it again behind the guard. In a lane agent's session, `allow`, `deny`, `allow-fetch`, `handoff`, `fetch.sh` and `lane.sh data-request` exit 6 with `LANE AGENT: ...`. `data-rules.sh` itself writes the state of a request for the fetch agent (`fetch-write`). Like every rule of the guard, these checks read the call and the session's env. They stop an agent that follows its brief, not one that hides the call (section "The tool guard", the limits).

### The limit

The free-text step of the sanitizer is a heuristic: it catches common PII shapes, never every name or a diagnosis in plain words. The allow-list is the main control: a field that is not on it never reaches the inbox. The hand-off check finds a raw word of the fetch that the result did not hold, by its hash; it cannot find a raw value that the sanitizer kept. It hashes every word, with no cap: one file per word in a `mktemp -d` folder under the protected fetch folder, one hash run, then the folder goes. A word of 4 characters or more has a short hash input: the hash file is under the protected folder (700/600, guard rule 1) and goes at the hand-off.

## The state at the orchestrator's start

`start.sh` and the orchestrator's SessionStart hook run `data-rules.sh needs --session S`. It prints `DATA RULES <state>`. In `missing` and `unconfirmed` the line also says what to do, for example `DATA RULES missing: Set the data rules for this computer. Run: /herdr-graph-engineering:data-rules`, and it adds one NEEDS YOU item, `Set the data rules`, with the skill as its prompt (once). When the rules are set, the item goes.

## Commands

```text
data-rules.sh status [--json]
data-rules.sh profiles [--detect]
data-rules.sh check --profile P --tags T
data-rules.sh check --source NAME | --vendor NAME
data-rules.sh check --declared sources|probes|releases --key K --read TEXT
data-rules.sh hash --read TEXT
data-rules.sh check --reach READ
data-rules.sh check --match READ [--key M/P] [--approved]
data-rules.sh scrub [--json]
data-rules.sh leak-check --lane L [--repo DIR]
data-rules.sh strict-check [--repo DIR]
data-rules.sh setup
data-rules.sh setup --none --words W
data-rules.sh mark --source NAME|--vendor NAME (--tags T [--host H]... [--mcp S]... [--command C]... | --remove) [--words W]
data-rules.sh declare --source L|--probe M/P --reads none|NAME --cmd CMD [--words W]
data-rules.sh declare --release M/F --vendor V --labels a,b --read TEXT [--words W]
data-rules.sh weakening --new JSON
data-rules.sh guard [--client claude|codex|opencode]
data-rules.sh needs --session S
data-rules.sh pick --kind claude|codex|opencode|agy --tags T
data-rules.sh verify --self
data-rules.sh keep --source NAME (--fields a,b | --reset) [--words W]
data-rules.sh sanitize --source NAME [--reads NAME]
data-rules.sh sanitize --text [--source NAME] [--own ID]...
data-rules.sh purge --repo DIR --lane L
data-rules.sh new-lane --lane NAME [--repo DIR] [--pattern P] [--why REASON] [--words WORDS] [--gate CMD]
data-rules.sh request --lane L [--node N] (--source S --what W --why Y | --line TEXT) [--repo DIR]
data-rules.sh protected-request --source S --what W --why Y [--workspace WS] [--repo DIR]
data-rules.sh protected-request --source S --action status|label|comment --item ID --value V [--var K=V]... --why Y [--workspace WS] [--repo DIR]
data-rules.sh allow-action --source S --action status|label|comment [--remove] [--words W]
data-rules.sh protected-request --source S --lifecycle NAME --lane L --action status --item ID --value V --why Y [--workspace WS] [--repo DIR]
data-rules.sh allow-lifecycle --source S --lifecycle NAME [--remove] [--words W]
data-rules.sh allow|deny --lane L --id ID --words W [--repo DIR]
data-rules.sh allow-fetch --lane L --source S [--words W]
data-rules.sh sanitize --check
data-rules.sh fetch-write --lane L --id ID [--format json|md] [--repo DIR]
data-rules.sh handoff --lane L --id ID [--repo DIR]
```

| Command | Prints | Exit |
| --- | --- | --- |
| `status` | `STATE`, `FILE`, `REASON`, `ANSWER`, `ORCHESTRATOR`, `CONFIRMED`, one `PROFILE` line each, one `MARK` line each, one `DECLARED` line each, `WARNING` lines, `NEXT` (what to do in `missing` and `unconfirmed`). In `missing` and `unconfirmed`, a `PROFILE` line ends `in the file: not allowed until the rules are confirmed`, and a `DECLARED` line ends `(not in force until the rules are confirmed)`. In `unconfirmed`, `ANSWER` and `ORCHESTRATOR` end `(in the file: not in force until the rules are confirmed)`, and `CONFIRMED` ends `(for other content: the rules changed since)` when `confirmed.hash` is for other content, or `(not confirmed: the file has no confirmed.hash)` when there is no `confirmed.hash`. `NEXT` says `The data rules changed. Confirm them again.` or, with no `confirmed.hash`, `The data rules were never confirmed. Confirm them.`. `--json`: the same as one JSON object; each profile and each declaration has `allowed` (`true` only for a profile with a known verify check in `protected`, and for a complete declaration in `none` or `protected`), and `reason_code` is `never` (no `confirmed.hash`) or `changed` (a hash of other content) in `unconfirmed`, else `null` | 0, or 3 for `missing` and `unconfirmed` |
| `profiles` | the profiles of the file, one `PROFILE` line each, in the words of `status` | 0, or 3 when the file is missing or invalid |
| `profiles --detect` | the agent profiles found on this computer (next section) | 0 |
| `check --profile P --tags T` | `ALLOWED P: ...` or `DENIED P: <reason>`. `T` is a list of `phi`, `pii`, `baa`, or `none` | 0 allowed, 6 denied, 2 for an unknown tag or a list that gives no tag (for example `,`) |
| `check --source NAME` | `MARK source NAME <tags or none>`. A name adds the marks of every name it is under: `a/b/c` adds the marks of `a` and `a/b` | 0, or 2 when `NAME` is not lower-case letters, digits and `. _ -`, in parts split by `/`, each part starting with a letter or digit (the form of the file's names) |
| `check --vendor NAME` | `MARK vendor NAME <tags or none>`. A name adds the marks of every name it is under, as for `--source` | 0, or 2 for a bad `NAME`, as for `--source` |
| `check --declared KIND --key K --read TEXT` | `DECLARED ...` or `UNDECLARED SOURCE/PROBE/RELEASE K: <reason>` | 0 declared, 6 undeclared |
| `hash --read TEXT` | the hex SHA-256 of `TEXT`. `hash` with no `--read` is a usage error: no command prints the file hash | 0, or 2 with no `--read` |
| `check --reach READ` | `REACH ALLOWED READ: ...` or `REACH DENIED READ: <why>. Set the data rules first: ...` (section "The block before setup") | 0 allowed, 6 denied |
| `check --match READ` | `MATCH <tags> <names>`, `NO MATCH <read>`, or `UNDECLARED PROBE M/P: ...` (section "Monitor marks") | 0, 6 undeclared |
| `scrub` | stdin through the placeholders, in every state; `--json`: each JSON line with its strings through them, its shape kept | 0 |
| `leak-check` | `CLEAN L (<tags>)`, `NO MARK L`, or `PROTECTED TEXT line N: <kinds>` lines (section "Leak guards") | 0, 3 a PII shape |
| `strict-check` | nothing, or `STRICT: ...` (section "Leak guards") | 0, 6 refused |
| `setup` | the dialog (section "Setup, in a terminal") | 0 saved, 6 nothing saved (`NOT A TERMINAL`, a wrong typed line, the end of the input) |
| `setup --none --words W` | the answer none from a chat (section "Changes from a chat"). `Saved. Data rules: none.` | 0 saved, 2 usage, 6 nothing saved (`WEAKENING` for `--words` without `--none`, `NO WORDS`, `AFK`) |
| `mark` | adds a mark (union of tags; a built-in vendor gets its match), or removes one (`--remove`, weakening). `Saved.`, or `NO MARK` when there is none to remove | 0, 2 usage, 3 `NOT CONFIRMED`, 6 nothing saved |
| `declare` | a declaration with the SHA-256 of `--cmd` or `--read`. `reads none` and a release are weakening | 0, 2 usage, 3 `NOT CONFIRMED`, 6 nothing saved |
| `weakening --new JSON` | one line per weakening change from the confirmed rules to JSON; nothing when there is none | 0, 2 usage |
| `guard` | nothing, or `DENIED by data rules: ...` on stderr (section "The tool guard") | 0 allowed, 2 denied |
| `needs --session S` | `DATA RULES <state>[: what to do]`; the NEEDS YOU item (section "The state at the orchestrator's start") | 0 |
| `pick --kind K --tags T` | `PROFILE`, `ENV` and `ARG` lines, `NO ALLOWED PROFILE` or `NO PROFILE` (section "Agent profiles at start") | 0, 6 for `NO ALLOWED PROFILE`, 2 usage |
| `verify --self` | nothing; it writes the verify file of the started agent (section "Agent profiles at start") | 0 |
| `keep` | sets the sanitizer's allow-list of a source, or `--reset` to the built-in list; a list with a field more is weakening (section "The intake sanitizer"). `Saved.` | 0, 2 usage, 3 `NOT CONFIRMED`, 6 nothing saved |
| `sanitize` | the sanitized items, one JSON line each; with `--text`, the text through the placeholders (section "The intake sanitizer") | 0, 2 usage |
| `purge` | `PURGED L: ...`, or `PURGE WAITS: ...` (section "The intake sanitizer") | 0, 6 waits |
| `new-lane` | `NEW LANE NAME: <idea>`, or `NOT CREATED: ...` | 0, 2 usage, 6 not created |
| `request` | `DATA REQUEST <id> asked: ...`, `DATA REQUEST <id> allowed by the standing rule ...`, `DATA DIRECT <id>: ...`, or `PROTECTED TEXT: ...` (section "Data requests") | 0, 2 usage, 3 `NOT CONFIRMED`, 6 refused |
| `allow`, `deny`, `allow-fetch` | section "Data requests" | 0, 2 usage, 6 refused |
| `sanitize --check` | nothing, or one `PROTECTED TEXT line N: <kinds>` line each | 0, 3 a PII shape |
| `fetch-write` | `WRITTEN <id> <inbox file>`, or `NOT ALLOWED: ...` / `NOT WRITTEN: ...` | 0, 6 nothing written |
| `handoff` | `HANDOFF <id> <inbox file>`, or `NOT HANDED OVER <id>: ...` | 0, 6 not handed over |

`check` answers one question per call. A flag given twice, the flags of two questions (`--profile`/`--tags`, `--source`, `--vendor`, `--declared`/`--key`/`--read`), or `--tags`, `--key` or `--read` without its question, exits 2 and prints no `ALLOWED`, `MARK` or `DECLARED` line.

`status` warns when the file mode is not 600.

## Agent profiles found on this computer

`data-rules.sh profiles --detect` prints one line for each profile it finds:

```text
PROFILE claude-default | claude | normal login (~/.claude.json) | <org> (team), a***@example.com
PROFILE claude-enterprise | claude | CLAUDE_CONFIG_DIR=~/.claude-enterprise | <org> (enterprise), a***@example.com
PROFILE codex | codex | CODEX_HOME=~/.codex | ChatGPT login
PROFILE codex-work | codex | CODEX_HOME=~/.codex --profile work | ChatGPT login
PROFILE opencode-amazon-bedrock | opencode | provider Amazon Bedrock | logged in
PROFILE opencode-google-vertex | opencode | provider google-vertex | credentials from the environment
PROFILE opencode-any | opencode | any provider | any provider opencode can use
```

| Kind | What it finds | How it reads the account |
| --- | --- | --- |
| Claude Code | the normal login (`~/.claude.json` or `~/.claude`); each folder `~/.claude-<name>` that holds a `.claude.json`; `CLAUDE_CONFIG_DIR` of the shell; `CLAUDE_CODE_USE_BEDROCK=1` or `CLAUDE_CODE_USE_VERTEX=1` of the shell | `claude auth status --json` in that environment: `loggedIn`, `apiProvider`, `orgName`, `subscriptionType`, `email` |
| Codex | `CODEX_HOME` (default `~/.codex`); each `$CODEX_HOME/<name>.config.toml` (the form of the current `codex --profile`); each `[profiles.<name>]` of `config.toml` (older Codex) | `codex login status` with that `CODEX_HOME` |
| OpenCode | each provider of `opencode providers list` (stored logins); each other provider of `opencode models`, but opencode's own free models (credentials from the environment or an SDK, such as Amazon Bedrock through an AWS profile; `AWS_PROFILE` of the shell goes into its env; with no `AWS_PROFILE`, an Amazon Bedrock whose AWS profile is in opencode's own config, `provider.amazon-bedrock.options.profile`, shows `provider amazon-bedrock, AWS profile from the opencode config`, without the profile's name); and `opencode-any`, any provider opencode can use | the provider list, the model list |

- Each name is printed once, so a name tells one profile apart. A folder `~/.claude-<name>` whose name is a fixed one (`default`, `env`, `bedrock`, `vertex`) gets `claude-dir-<name>`. A name that was printed before gets `-2`, `-3` and so on (for example the folders `~/.claude-Work` and `~/.claude-work`, or two OpenCode providers with one slug).
- It never prints a token. It masks emails (`a***@example.com`) and API keys (`sk-***`).
- A client that is not on `PATH` gives no line.
- Each status call has a time limit (20 s, OpenCode 30 s).
- Seen with the real clients and scratch config folders: `claude auth status --json` prints `loggedIn`, `authMethod` and `apiProvider` (`firstParty`, or `bedrock` with `CLAUDE_CODE_USE_BEDROCK=1`); `codex login status` prints `Not logged in`; `opencode providers list` prints `0 credentials`. The fields of a logged-in Claude account (`orgName`, `subscriptionType`, `email`) are not checked with a real account yet. When they are absent, the line says `logged in (<authMethod>)`.

## Agent profiles at start

A profile is a kind, the env that selects its account or provider, its args and a verify check (section "The rule file"). The engine starts every agent node on a profile: implementers, reviewers, posters, the browser check and monitor agents all start through `engine.sh start`.

### A lane's mark

A lane has a mark, `.data: {tags, from}`, with tags from `phi`, `pii` and `baa`. `lane.sh mark --lane L --tags T [--from TEXT]` adds tags to it and prints `MARKED <lane> <tags>`. A mark is never removed while the lane is open: `--tags none` and an unknown tag exit 2. Phases 4 and 5 set the mark of ingest and monitor lanes; until then the user sets it.

### Which profile

`kind.sh --data T` (and, with `--lane`, the lane's mark) limits the pick to the kinds that have an allowed profile for the tags. For each kind it runs `data-rules.sh pick --kind K --tags T`:

| Case | `pick` prints | Exit |
| --- | --- | --- |
| tags, state `protected`, a profile of the kind with a known verify check whose `may_handle` covers every tag, and whose env and args may start | `PROFILE <name>`, one `ENV KEY=VALUE` line per env value, one `ARG <arg>` line per arg | 0 |
| tags, any other case | `NO ALLOWED PROFILE <kind> for <tags>: <why>` | 6 |
| no tags | `PROFILE <name>` of the kind's default profile (no env, no args), else `NO PROFILE <kind>` | 0 |

- It takes the first matching profile in the order of the file.
- It expands a leading `~` (alone or as `~/`) and every `$HOME` or `${HOME}` in an env value. Herdr does not expand them. A value with any other variable (also `$HOMEBREW` or `$HOME_DIR`, which are not `$HOME`), another user's `~user`, a command or a line break is refused: the script never guesses.
- Keys come only from the environment. A profile whose env holds a key that names a key, a secret, a token, a password or a credential, or a value that looks like a key, is refused.
- An env key that the engine sets itself (`HERDR_GRAPH_PROFILE`, `HERDR_GRAPH_VERIFY_FILE`, `XDG_CONFIG_HOME`, `HOME`) is refused. An arg with a space is refused.
- An OpenCode profile whose model (`-m provider/model`) is of another provider than `verify.provider` is refused.

`kind.sh` prints `PROFILE` and the `ENV` lines after `KIND`, and adds the profile's args to `ARGS`. No installed kind with an allowed profile: `NO ALLOWED PROFILE` (exit 6). A chosen kind (`--kind`) or a standing kind with no allowed profile is refused or skipped. `preferred-agents` limits the kinds; it never adds a profile. When the data rules leave only the implementer's kind for a review, `kind.sh` prints `DIVERSITY-OFF`: a fresh agent of that kind runs the review, and the lane notes it.

### The start

1. `engine.sh start` reads the lane's mark and runs `kind.sh --data`.
2. `NO ALLOWED PROFILE`: no tab and no agent start. The node waits with its start error, and the user gets one NEEDS YOU item, `No allowed profile: <lane> <node>`.
   On a Claude Code profile, a marked lane also needs this plugin there: the engine runs `claude plugin list --json` with the profile's env. Not installed or disabled: no tab and no agent start, and one NEEDS YOU item, `Plugin not enabled: <lane> <node>`, names the profile and the command that fixes it. The verify check does not need the plugin there, but the tool guard does. An answer it cannot read, or a profile with `--plugin-dir` in its args, stops nothing: the agent then gets the tool guard inline too, and the verify check of step 5 always runs. Codex and OpenCode have only that check.
3. It creates the tab with `herdr tab create --env` for each `ENV` line, `HERDR_GRAPH_PROFILE=<profile>`, `HERDR_GRAPH_VERIFY_FILE=<git common dir>/herdr-graph/protected/verify/<agent>.json`, and the engine's own `XDG_CONFIG_HOME` and `HOME`. So the agent's guard and its verify check read the engine's rule file.
4. The owned agent entry records its profile (`owned[].profile`).
5. For a marked lane, the engine waits for the verify file (`HERDR_GRAPH_VERIFY_WAIT` seconds, 30 by default). Only `VERIFIED` for that profile sends the brief, and the entry records `verified_at` (`lane.sh own --entry N --verified`).
6. `MISMATCH`, `UNKNOWN`, a file of another profile, or no file: the engine disposes of the agent (`dispose.sh --data-rules`), the node waits with its start error, and the user gets one NEEDS YOU item, `Profile not verified: <lane> <node>`. No other profile is tried.
7. When the node starts later (the user fixed the profile, then `engine.sh start --lane L --node N`), the engine removes the items `No allowed profile: <lane> <node>`, `Plugin not enabled: <lane> <node>` and `Profile not verified: <lane> <node>` from NEEDS YOU. The lane's other items stay.

A lane with no mark starts as before, on the kind's default profile when the rule file has one, with no wait. Its session still gets `HERDR_GRAPH_PROFILE`, so the guard knows its profile once the agent's own check writes the file.

### The agent's own check

`data-rules.sh verify --self` runs inside the started agent, in its own env: a shell start file can change the env after `herdr tab create`. It does nothing when `HERDR_GRAPH_PROFILE` or `HERDR_GRAPH_VERIFY_FILE` is not set. It prints nothing (a hook's output reaches the chat), exits 0, and writes `{result, profile, check, reason, at}` to the verify file, mode 600.

| Client | Where it runs |
| --- | --- |
| Claude Code | a `SessionStart` hook (matcher `startup|resume`). `engine.sh start` passes it inline (`claude --settings`) to each agent it starts on a profile, so it runs whether or not the plugin is installed or enabled in that account. The plugin has the same hook (`hooks/hooks.json`); with both, the check runs twice, with the same result. Claude Code uses only its last `--settings`: with a `--settings` in the profile's `args`, only the plugin's own hook runs. The agent of a data request (`fetch.sh`) gets no inline hook: it needs the plugin |
| Codex | the same `SessionStart` hook, after the user trusts the hooks. Until then there is no file and a marked node waits |
| OpenCode | the plugin (`opencode/herdr-graph.js`) runs it once when it loads, before the session starts |

The result:

1. The rules are not in state `protected`, or the profile is not in them: `UNKNOWN`.
2. An env value of the profile (expanded as `pick` gives it) differs from the agent's env: `MISMATCH`.
3. A variable that selects the account of the kind is set, and the profile does not set it: `MISMATCH`. Claude: `CLAUDE_CONFIG_DIR`, `CLAUDE_CODE_USE_BEDROCK`, `CLAUDE_CODE_USE_VERTEX`, `AWS_PROFILE`, `AWS_REGION`, `ANTHROPIC_VERTEX_PROJECT_ID`, `CLOUD_ML_REGION`. Codex: `CODEX_HOME`. OpenCode: `OPENCODE_CONFIG`, `AWS_PROFILE`.
4. Then the verify check:

| Check | `VERIFIED` when | `MISMATCH` | `UNKNOWN` |
| --- | --- | --- | --- |
| `claude-auth` | `claude auth status --json`: logged in, provider `firstParty`, organization id equal to `verify.org_id` | not logged in, another provider, another organization, `ANTHROPIC_API_KEY` set | no answer, no organization id in it, no `org_id` in the profile |
| `claude-bedrock`, `claude-vertex` | the provider flag is 1, `AWS_PROFILE` and `AWS_REGION` (Vertex: project and region) equal the profile's, and `claude auth status --json` says provider `bedrock` (`vertex`) | another value, another provider, `ANTHROPIC_API_KEY` set | no answer |
| `codex-login` | `codex login status` says `Logged in` (`Logged in using ChatGPT`), or `API key configured` (an API-key login, codex-cli 0.173) | `Not logged in` | any other answer |
| `opencode-provider` | `opencode providers list` shows `verify.provider` (a stored login); or `opencode models` lists models of it (credentials from the environment or an SDK), and for `amazon-bedrock` the AWS credential chain works (`aws sts get-caller-identity`, its answer dropped; with no `AWS_PROFILE` in the env and an AWS profile in opencode's own config, `aws sts get-caller-identity --profile <that profile>`, with `--region` when the config sets one). `any`: the same for the provider of the profile's model, else for one provider opencode can use (opencode's own free models do not count) | another provider only; the AWS credential chain, or the AWS profile of the opencode config, fails | no answer, no provider in the profile; the AWS CLI is missing or gives no answer |
| any other | | | always |

Amazon Bedrock in OpenCode takes its AWS profile from `AWS_PROFILE` or from its own config. When the env sets no `AWS_PROFILE`, the check reads only `provider.amazon-bedrock.options.profile` and `region` from opencode's config files: the global ones (`$XDG_CONFIG_HOME/opencode`, default `~/.config/opencode`: `config.json`, `opencode.json`, `opencode.jsonc`), then `OPENCODE_CONFIG`, then the project's `opencode.json` and `opencode.jsonc` from the git root down to the agent's folder. A later file wins. JSONC comments (`//`, `/* */`) and trailing commas are allowed. A value that opencode substitutes (`{env:...}`, `{file:...}`) is skipped, and the check falls back to the default credential chain. It never reads an AWS credential or SSO cache file, and it never prints the account, the profile's name or the config. `AWS_PROFILE` in the env always wins over the config.

When the check still says `MISMATCH` while `opencode models` lists `amazon-bedrock`, the AWS login has usually expired. Log in again with the AWS CLI (`aws sso login --profile <profile>` for an SSO profile), make sure `aws sts get-caller-identity --profile <profile>` works in a terminal, and start the lane's agent again.

The tool guard denies a write to the session's own verify file (a write tool whose path resolves to it, a shell call that names it). While `HERDR_GRAPH_VERIFY_FILE` is set, it also denies a shell call whose text, read with its quotes and backslashes removed, names the variable `HERDR_GRAPH_VERIFY_FILE` (also `${HERDR_GRAPH_VERIFY_FILE%/*}`), names the verify folder `protected/verify` (also with backslashes), or runs `data-rules` with `verify` as its next word in one part of the call, split at `|`, `;`, `&`, a new line, `$(`, a backtick and brackets (a second verify check with an env the agent chose). It joins line continuations (a backslash before a new line) first. It also denies, in a part split at `|`, `;`, `&` and a new line, the words `verify --self` (the only form of a verify check, also in a commit message), and the word `verify` after a variable (`bash $S verify`) or after the end of a command substitution (`$(echo x) verify`, a backtick): a variable may name the script, so the guard fails closed. A read or a `grep` that names the variable or the folder is denied too: read the file with the client's own read tool. A commit message such as `fix(data-rules): verify the profile` passes. Only the agent's own session start runs that check. The engine removes an old verify file before each start.

### Reuse, adopt and a new mark

- An agent the lane does not own is never adopted (section "The guard": it has no lane-agent mark). A node that runs again reuses its agent only when the agent's recorded profile covers the lane's mark and its verify file says `VERIFIED` for that profile. Any other agent (no recorded profile, another profile, not verified) is disposed of (`dispose.sh --data-rules`, also a working one), and a fresh one starts on an allowed profile. An agent that waits on its folder trust dialog keeps its turn: it verifies once it is past the dialog.
- A mark added to a running lane (`lane.sh mark`): on each tick, the engine stops every owned agent of the lane whose profile does not cover the mark or was never verified, and the node it ran goes back to waiting. The node starts again only on an allowed profile, else it waits with `No allowed profile`.

### Second opinions

A second opinion for a marked lane picks its kind with `kind.sh --scenario second-opinion --lane L` (the lane's mark counts). Start it on the profile that `kind.sh` prints, with the same steps as the engine:

1. Set the verify file: `HERDR_GRAPH_VERIFY_FILE=<git common dir>/herdr-graph/protected/verify/<agent name>.json`. Make the folder with mode 700 when it is missing, and remove that file before `herdr tab create`: an old file of an earlier agent must never count.
2. Run `herdr tab create --env` for each `ENV` line, `HERDR_GRAPH_PROFILE=<the PROFILE kind.sh printed>` and `HERDR_GRAPH_VERIFY_FILE`, then start the agent.
3. Wait for the file: `scripts/wait.sh --timeout 30 --file <that file>`.
4. Give the agent the question only when the file holds `"result": "VERIFIED"` and `"profile": "<the PROFILE kind.sh printed>"`. Any other result, another profile or no file: stop the agent, and take the option that can be undone.

`NO ALLOWED PROFILE`: no second opinion; take the option that can be undone.

## Monitor marks

A monitor lane reads outside systems with probes and feeders (references/monitor.md). When a read reaches a marked vendor or source, its text can hold protected data. These rules keep that text out of the orchestrator, the findings and the data pane.

### The match

`data-rules.sh check --match READ --key M/P [--approved]` matches one read against the marks:

1. Any read matches a vendor or source with a `match.hosts` name that its text holds as a host name (`api.datadoghq.com` holds `datadoghq.com`).
2. An `mcp:` read matches a `match.mcp` server name.
3. A `cmd:` read matches a `match.commands` word: the command word of any part of the command, wrappers such as `env` and `timeout` skipped, by its base name.
4. A `cmd:` read with a `declared.probes` entry for `M/P`, whose `cmd_sha256` is the hash of the command, adds the marks of its `reads` (none adds nothing).

It prints `MATCH <tags> <names>`, or `NO MATCH <read>`. With `--approved` (a command the user approved with `monitor.sh allow`) and any mark in the rules, a command that matches nothing and has no `declared.probes` entry prints `UNDECLARED PROBE M/P: ...` and exits 6: the guard cannot see where an approved tool reads, so it fails closed. Declare it with `data-rules.sh declare --probe M/P --reads none|NAME --cmd CMD`.

### Probes

`monitor.sh probe` runs the match before each `cmd:`, `http:`, `mcp:` and `page:` read (`src/probe.sh probe_mark`):

1. A match marks the monitor lane first (`lane.sh mark`, add only), with the tags and `monitor read <probe>: <names>`.
2. The read runs only when the session's profile (`HERDR_GRAPH_PROFILE`) may handle the tags (`check --profile`). Else the probe line is `refused`, with `PROTECTED READ <read>: it reaches <names> (<tags>), and this session (profile P) may not handle it`. An agent on an allowed profile reads it.
3. `UNDECLARED PROBE`: the probe line is `refused`, and nothing runs.
4. The text of a matched read always goes through the placeholders (`data-rules.sh scrub`), in every state. A saved read (`save: true`) holds that text. The probe line's evidence is only a pointer: `protected (<tags>): see reads/<lane>/<file>`, or `protected (<tags>): the read is not kept in the line`. The value goes through the placeholders too; a number stays a number.
5. `monitor.sh finding raise` on a marked lane sets the evidence to `protected (<tags>): see reads/<lane>`, and puts the symptom, the action and the undo through the placeholders.

### Feeders and streams

A feeder is bash with no model, so it needs no profile. Its read still marks the lane before it runs (`feeder.sh`, with `PROBE_NO_PROFILE=1`), and it passes its read to each push (`--from-read`).

`monitor.sh push` to a stream of a marked lane gives the stream a class, in `class.json` in the stream folder (`{class, tags, lane}`; `lane` is the creation time of the lane that wrote it):

| The push | Class | What is written |
| --- | --- | --- |
| `--from-read READ`, and a `declared.releases` entry `<lane>/<stream>` whose `read_sha256` is the hash of `READ` | `released` | Only `pt`, `pts`, `gauge` and `bar` records, with series names, labels and categories from the entry's `labels`, and a title, unit and series in `labels`. Anything else: `PROTECTED TEXT ...` (exit 6), nothing written, and a feeder stops. |
| any other push | `protected` | Every text through the placeholders first: the records (`scrub --json` keeps a JSON record's shape and scrubs its keys and its string values at every depth: bar categories, series names, `kv` keys, labels and attributes), the title, the unit and the series names. Two keys that become one placeholder merge: their values add when both are numbers, else the last one stays. |

A stream of a lane with no mark has no `class.json` and is written as before.

The push writes `class.json` before the stream's meta, records and state. So a push that stops halfway leaves a stream with its lock, or a class with no records.

A release opens only the records that it names:

- A `released` push to a stream that holds other records is refused (`REFUSED: released push: ...`, exit 6), with nothing written. Other records are protected records, records with no class, and records of another lane of that name. To release that stream, delete it (`monitor.sh streams --monitor M --drop S`) and push again, or release another stream.
- A push that is not released locks a `released` stream again, before its text. No later release opens it.
- A `released` class ends with its lane: when a new lane takes the name, the class of the earlier lane opens nothing.

A push to a lane whose file cannot be read is refused: its data mark is not known.

### The data pane

The data pane locks a `protected` stream: its card and its zoom show only `protected (<tags>) · r reveals it for 5 minutes`. `r` on the focused stream reveals it for 5 minutes; `r` again, or the end of the 5 minutes, locks it again. A `released` stream shows as before, with `released` on its title line.

The rule behind the lock: when it is not certain that text is free, it stays locked. A stream shows without a reveal only in two cases:

- Its class is `released`, and the lane that the class names is the last lane of that name.
- It has no `class.json`, and no data mark holds for it.

So a stream also locks when `class.json` holds no class that can be read, and when it has data from before the lane's mark. `r` reveals each of them in the same way.

A locked stream shows only its lock line: no title, no unit, no kind and no counts. This holds in the grid, the zoom and the data tab of the details. A lock that comes while the pane is paused applies at once; the data stays frozen.

The scripts use the same rule (`src/stream.sh`; one table of cases, `tests/fixtures/stream-lock.json`, runs against both):

- `monitor.sh streams --show S` refuses a locked stream (exit 6) with the same words, and prints no part of it.
- `monitor.sh streams` and `--json` show the lock in place of the kind and the title. The record count, the bytes and the times stay.

A streams folder goes by the lane's name, and a new lane can take the name of a closed or cleared one. These marks hold for a stream:

- The mark of the open lane, for every stream of the name.
- The mark of the lane that the stream was made in: the last lane of the name made before the stream. So a plain lane has no lock from an earlier lane with a mark, also after it closes.
- Every mark of the name, when the creation time of the stream, or that lane, is not known.

The pane reads the lanes from `view-panel.json`, else `view.json`. A cleared lane is in no view, so the pane reads its file in `closed/cleared/`. A close never overwrites the closed file of an earlier lane of the name: that file moves to `closed/cleared/` first.

What cannot be read counts as marked: a lane file, a cleared file, the folder of the cleared files, a view that was never read, and a stream whose lane has no file. The pane tries a failed read again at each pass, so the lock goes when the read works. A cleared file cannot be read when it is not whole YAML of the form that the scripts write, or when it names no lane. The pane has its own strict reader for it (`panel/src/model/lane-yaml.ts`), which refuses each file that `yq` refuses.

A `released` class that an older plugin version wrote names no lane. Its stream shows as locked until the next released push. That push writes the lane into the class when the stream is no older than the lane and all its records pass the check of the release; a running feeder does it with no step of yours. Else the push is refused as above. On a closed lane no push comes: the stream stays locked until its grace ends, and `r` reveals it.

While a reveal is on, the pane writes `${XDG_STATE_HOME}/herdr-graph/data-reveal/<pid>.json` (`{lane, stream, until}`) before it draws the stream, and removes it at the end and when the pane exits. A `panel:` probe is `refused` while any such file is in force (a file that does not parse counts as in force). So no agent reads a revealed screen.

### Cross-lane watchers

- `view.json` carries a marked lane's tags (`data.tags`), never where they came from.
- The session monitor never watches a marked lane (`session-monitor.sh targets`). Its `health` prints `protected lanes not watched: N`, with no lane names.
- The `plugin-panel-truth` preset of monitors-extended leaves marked lanes out of its row reads.

## Leak guards

These rules keep a marked lane's text out of the places that are not protected.

| Where | Rule |
| --- | --- |
| Questions | `lane.sh ask --kind agent|human|failed` on a marked lane writes the text to `protected/questions/<lane>-<id>.md` (folder 700, file 600). The lane file, the view, NEEDS YOU and the orchestrator get only `<node> asks a question (protected: <tags>). Open pane <id> to read and answer it ...`, with `protected: true` and the file as its `ref`. |
| Decisions | A marked lane's question never gets an answer of the orchestrator (`lane.sh answer --by afk|orchestrator`, exit 6), and `decide.sh add` refuses `answer`, `choice`, `human-node`, `no-post` and `startup-answer` on it (exit 6, `PROTECTED LANE`). It is an item for the user (`secret`), with AFK on and off. |
| RESULT refs and notes | `lane.sh node --ref` and `--note` of a marked lane go through the placeholders (`scrub`). |
| Review summary | `review-table.sh` on a marked lane shows each finding as `protected finding (<tags>)` with its severity, and the whole block through the placeholders. |
| Action items | The engine puts each action item and split part of a marked lane through the placeholders before NEEDS YOU and the brief of the follow-up lane. Its open findings at the review round limit are one item for the user (`secret`): they get no lane. |
| Feedback loop | `feedback.sh add --lane L` exits 4 (`PROTECTED LANE`) for a marked lane, and `feedback.sh due` is never due for it. |
| Commits and GitHub | The tool guard denies `git commit`, `git tag` and `gh pr|issue|release create|edit|comment|review` from the checkout of a marked lane (its branch) when the call's text, or a file it names after `-F`, `--file` or `--body-file`, holds a PII shape (an email, a phone number, an SSN, a name with a title, a long number). Trailer lines (`Co-Authored-By:`, `Signed-off-by:`, `Reviewed-by:`, `Acked-by:`, `Tested-by:`, `Helped-by:`) are exempt. `data-rules.sh leak-check --lane L` checks a text the same way (exit 3, one `PROTECTED TEXT line N: <kinds>` line each, never the value). |
| Logs | The audit of phase 6: the lane history and events take the text above, so they hold the protected pointer and the placeholders. The gh call log (`HERDR_GRAPH_GH_LOG=on`) keeps only the first two arguments of each call. |
| `orchestrator: strict` | `start.sh` runs `data-rules.sh strict-check`: in state `protected`, with `orchestrator: strict`, and an open marked lane in the repository, a chat whose verified profile does not cover the tags does not start (`NOT STARTED: STRICT: ...`, exit 6). It names no lane. |

The scrub is a heuristic: it catches common PII shapes, never every name.

## Phases

The plan builds the data rules in small pull requests:

1. **Rule file and status (read only).** Released: `status`, `profiles --detect`, `check`, `hash --read`, the four states, the content hash, the built-in list, declarations keyed by content.
2. **Setup with the typed confirmation.** Released: `setup` (a terminal dialog, typed line), weakening changes, `declare` (it writes `cmd_sha256` or `read_sha256` of the command it declares), the skill, the state at orchestrator start, the block of ingest lanes and outside-vendor reads before setup, and the first rules of the tool guard.
3. **Profiles at agent start.** Released: a lane's mark (`lane.sh mark`), `pick`, `kind.sh --data`, `--env` on the tab with `~` and `$HOME` expanded, the started agent verifies its own profile (`verify --self`), `owned[].profile`, the profile check on reuse and adopt, a mark added to a running lane, NEEDS YOU on no allowed profile, reviewers and second opinions.
4. **Ingest marks and the intake sanitizer.** This release: each item of a marked source is sanitized in a pipe before the buffer (`sanitize`, the allow-list `sources.<name>.keep` and `keep`, the placeholders, the refusal), so no raw item is stored and any agent can work from the buffer; `declared.sources` for command sources; retention of sanitized items, `purge` and `new-lane` (section "The intake sanitizer"). The user's decision of 2026-12-08 replaced the plan's raw item store under `protected/`.
5. **Monitor marks.** This release: the match of probe and feeder reads (`check --match`), the lane marked before the read, the profile check of a probe, scrubbed reads and findings, protected and released streams (`class.json`, `declared.releases`), the lock and reveal of the data pane, and the watchers that skip marked lanes (section "Monitor marks").
6. **Tool guard and leak guards.** This release: guard rules 1 and 2 (the protected folder, the panes of a marked lane), the read tools in the guard's hooks, the leak guards (protected questions, no AFK answer, scrubbed RESULT refs, review summary and action items, feedback off, the commit and GitHub scrub, `orchestrator: strict`), and the limits of the shell-text rules (sections "The tool guard" and "Leak guards").
7. **(Later) repository marks**, which can only add.

The rule file follows `XDG_CONFIG_HOME`, and `HOME` when `XDG_CONFIG_HOME` is not set. The tool guard reads the rule file of the session's own environment. So the engine starts agents with its own `XDG_CONFIG_HOME` and `HOME` (`herdr tab create --env`): then every lane agent's guard reads the engine's rule file. A shell start file of the agent can still change them; the agent's verify check then reads that file.
