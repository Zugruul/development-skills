# Data rules (PHI, PII, BAA)

The data rules of a computer say which agent profiles may handle protected data, and which sources and vendors hold it. A source is where an ingest (intake) lane reads items, for example ClickUp or Jira. A vendor is a system a monitor or an agent reads, for example Datadog or Sentry.

- Script: `scripts/data-rules.sh`. Tests: `tests/section-datarules.sh`.
- This release is phase 1: **read only**. The script reads the rule file and prints its state. It never writes the file. Setup with the typed confirmation, the block before setup and the tool guard come in later phases (see "Phases").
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

- A profile name is lower-case letters, digits and `-`. `kind` is `claude`, `codex` or `opencode`. `env` is a map of text values. `args` is a list of text. `verify.check` is required.
- The verify checks are `claude-auth`, `claude-bedrock`, `claude-vertex`, `codex-login` and `opencode-provider`. A profile with another check is never allowed for a mark.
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
| datadog | `datadoghq.com`, `datadoghq.eu`, `ddog-gov.com` | `datadog` | `datadog-ci`, `dog` |
| sentry | `sentry.io` | `sentry` | `sentry-cli` |
| clickup | `api.clickup.com`, `app.clickup.com` | `clickup` | none |
| jira | `atlassian.net`, `atlassian.com` | `atlassian`, `jira` | `jira`, `acli` |

In `missing` and `unconfirmed`, each entry counts as a marked source and a marked vendor, with `phi`, `pii` and `baa`. In `none` and `protected`, only the confirmed marks count: the user chose them.

### The content hash

`confirmed.hash` is `sha256:` and the hex SHA-256 of the canonical content: the file as JSON, without the `confirmed` block, with sorted keys, on one line, with its newline (`yq -o=json . FILE | jq -S -c 'del(.confirmed)'`). Each `status` and `check` compares it.

- The hash detects a hand edit that did not compute the hash again: that edit gives `unconfirmed`.
- The hash has no secret. A process of the same user can compute it again and write it, so the hash is no barrier against an agent. No command of the script prints it: only the setup of phase 2 writes it, after the typed line.
- The barrier is the tool guard of phase 2: it denies every session a write to the rule file.

### Declarations are keyed by content

A declaration lets data out: a command source that reads no marked system, a probe that reaches no vendor, or the numbers a marked vendor may show. Each entry holds the SHA-256 of the command or read that the user confirmed:

- `declared.sources.<lane>` and `declared.probes.<lane>/<probe>`: `reads` (`none` or a marked name) and `cmd_sha256`.
- `declared.releases.<lane>/<feeder>`: `vendor`, `labels` and `read_sha256`.

An entry applies only when the current command or read has the same hash. A new lane or probe with an old name and another command gets no old declaration: `UNDECLARED SOURCE`, `UNDECLARED PROBE` or `UNDECLARED RELEASE`, exit 6. An entry with no hash never applies, and `status` prints a `WARNING` for it. `data-rules.sh hash --read TEXT` prints the hash of a command. No declaration applies in `missing` or `unconfirmed`.

## Commands

```text
data-rules.sh status [--json]
data-rules.sh profiles [--detect]
data-rules.sh check --profile P --tags T
data-rules.sh check --source NAME | --vendor NAME
data-rules.sh check --declared sources|probes|releases --key K --read TEXT
data-rules.sh hash --read TEXT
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
```

| Kind | What it finds | How it reads the account |
| --- | --- | --- |
| Claude Code | the normal login (`~/.claude.json` or `~/.claude`); each folder `~/.claude-<name>` that holds a `.claude.json`; `CLAUDE_CONFIG_DIR` of the shell; `CLAUDE_CODE_USE_BEDROCK=1` or `CLAUDE_CODE_USE_VERTEX=1` of the shell | `claude auth status --json` in that environment: `loggedIn`, `apiProvider`, `orgName`, `subscriptionType`, `email` |
| Codex | `CODEX_HOME` (default `~/.codex`); each `$CODEX_HOME/<name>.config.toml` (the form of the current `codex --profile`); each `[profiles.<name>]` of `config.toml` (older Codex) | `codex login status` with that `CODEX_HOME` |
| OpenCode | each provider of `opencode providers list` | the provider list |

- Each name is printed once, so a name tells one profile apart. A folder `~/.claude-<name>` whose name is a fixed one (`default`, `env`, `bedrock`, `vertex`) gets `claude-dir-<name>`. A name that was printed before gets `-2`, `-3` and so on (for example the folders `~/.claude-Work` and `~/.claude-work`, or two OpenCode providers with one slug).
- It never prints a token. It masks emails (`a***@example.com`) and API keys (`sk-***`).
- A client that is not on `PATH` gives no line.
- Each status call has a time limit (20 s, OpenCode 30 s).
- Seen with the real clients and scratch config folders: `claude auth status --json` prints `loggedIn`, `authMethod` and `apiProvider` (`firstParty`, or `bedrock` with `CLAUDE_CODE_USE_BEDROCK=1`); `codex login status` prints `Not logged in`; `opencode providers list` prints `0 credentials`. The fields of a logged-in Claude account (`orgName`, `subscriptionType`, `email`) are not checked with a real account yet. When they are absent, the line says `logged in (<authMethod>)`.

## Phases

The plan builds the data rules in small pull requests:

1. **Rule file and status (read only).** This release: `status`, `profiles --detect`, `check`, `hash --read`, the four states, the content hash, the built-in list, declarations keyed by content.
2. **Setup with the typed confirmation.** `setup` (a terminal dialog, typed line), weakening changes, `declare` (it writes `cmd_sha256` or `read_sha256` of the command it declares), the skill, the state at orchestrator start, the block of ingest lanes and outside-vendor reads before setup, and the first rules of the tool guard.
3. **Profiles at agent start.** `kind.sh --data`, the started agent verifies its own profile.
4. **Ingest marks.** Marked sources, the `protected/` folder, no item title outside it.
5. **Monitor marks.** Vendor match in probes and feeders, numbers releases with fixed labels.
6. **Tool guard and leak guards.**
7. **(Later) repository marks**, which can only add.

The rule file follows `XDG_CONFIG_HOME`, and `HOME` when `XDG_CONFIG_HOME` is not set. So the engine (phase 3) starts agents with the engine's own `XDG_CONFIG_HOME` and `HOME`, and the tool guard (phase 2) reads the rule file of the engine's `XDG_CONFIG_HOME` and `HOME`, not the one of the calling process.
