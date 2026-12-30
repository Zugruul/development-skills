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

