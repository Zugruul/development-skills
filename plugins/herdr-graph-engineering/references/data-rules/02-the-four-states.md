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

