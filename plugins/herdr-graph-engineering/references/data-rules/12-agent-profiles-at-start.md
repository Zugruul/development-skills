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

