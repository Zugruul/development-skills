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

