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

