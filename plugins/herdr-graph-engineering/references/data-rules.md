# data-rules, in sections

The whole of the old `data-rules.md`, cut one file per level-2 section so a task reads only the
section it needs. Nothing was reworded: reading every file below in name order rebuilds the
document, with each pointer naming the section file that holds its text now. Read the row that
matches your task, then open that file.

**Who reads which:** the orchestrator — `04`, `08` when a lane asks, `08b` for its own read or write, `09`, `12`; the guard hook (`data-rules.sh guard`) — `05`, `06`, `14`, and `08b` "The guard"; a lane agent — `07`, and `08` where its brief names it (the fetcher); a person in a terminal — `01`, `03`, `10`, `11`; the panel's data pane — `13`. `15` is the build plan of the repository and has no runtime reader.

| Section | What it opens with, and its sub-headings | File |
| --- | --- | --- |
| Data rules (PHI, PII, BAA) | The data rules of a computer say which agent profiles may handle protected data, and which sources and vendors hold it. A source is where an ingest ... | [00-intro.md](00-intro.md) |
| The rule file | `${XDG_CONFIG_HOME:-~/.config}/herdr-graph/data-rules.yaml`, mode 600. | [01-the-rule-file.md](01-the-rule-file.md) |
| The four states | `data-rules.sh status` prints one state. It exits 0 for `none` and `protected`, and 3 for `missing` and `unconfirmed`. — also: The built-in list; The content hash; Declarations are keyed by content | [02-the-four-states.md](02-the-four-states.md) |
| Setup, in a terminal | `data-rules.sh setup` (or the skill `/herdr-graph-engineering:data-rules`, which gives the command) is a dialog. It runs only when its stdin is a ... | [03-setup-in-a-terminal.md](03-setup-in-a-terminal.md) |
| Weakening changes | A change of confirmed rules is **weakening** when it is one of these (`data-rules.sh weakening --new JSON` lists them): — also: Changes from a chat (`--words`) | [04-weakening-changes.md](04-weakening-changes.md) |
| The block before setup | In state `missing` and `unconfirmed`: — also: The command word | [05-the-block-before-setup.md](05-the-block-before-setup.md) |
| The tool guard | `data-rules.sh guard [--client claude\|codex\|opencode]` reads the hook JSON of one tool call on stdin (`tool_name`, `tool_input`). It denies with exit ... — also: The short check | [06-the-tool-guard.md](06-the-tool-guard.md) |
| The intake sanitizer | An ingest (intake) lane pulls items from a source, for example ClickUp tasks. On a computer that handles protected data, each item of a marked source ... — also: The steps; The limit; The allow-list in the rule file; Command sources; An adapter on a profile; Retention and purge; A lane the user starts: new-lane | [07-the-intake-sanitizer.md](07-the-intake-sanitizer.md) |
| Data requests: a lane asks, fetches and hands over | A lane whose profile may not read a marked source can ask for the data. The user allows each request. A separate fetch agent, on a profile that may ... — also: The request; The action item; The fetch agent; The hand-off | [08-data-requests.md](08-data-requests.md) |
| Data requests: the orchestrator's own read or write, then the audit, the guard and the limit | The orchestrator itself may run on a profile that may not read a marked source (an engineering account, while only an enterprise account ... — also: Protected writes (from the orchestrator); The audit; The guard; The limit | [08b-protected-from-the-orchestrator.md](08b-protected-from-the-orchestrator.md) |
| The state at the orchestrator's start | `start.sh` and the orchestrator's SessionStart hook run `data-rules.sh needs --session S`. It prints `DATA RULES <state>`. In `missing` and ... | [09-the-state-at-the-orchestrator-s-start.md](09-the-state-at-the-orchestrator-s-start.md) |
| Commands | ``` | [10-commands.md](10-commands.md) |
| Agent profiles found on this computer | `data-rules.sh profiles --detect` prints one line for each profile it finds: | [11-agent-profiles-found-on-this-computer.md](11-agent-profiles-found-on-this-computer.md) |
| Agent profiles at start | A profile is a kind, the env that selects its account or provider, its args and a verify check (section "The rule file"). The engine starts every ... — also: A lane's mark; Which profile; The start; The agent's own check; Reuse, adopt and a new mark; Second opinions | [12-agent-profiles-at-start.md](12-agent-profiles-at-start.md) |
| Monitor marks | A monitor lane reads outside systems with probes and feeders (references/monitor.md). When a read reaches a marked vendor or source, its text can ... — also: The match; Probes; Feeders and streams; The data pane; Cross-lane watchers | [13-monitor-marks.md](13-monitor-marks.md) |
| Leak guards | These rules keep a marked lane's text out of the places that are not protected. | [14-leak-guards.md](14-leak-guards.md) |
| Phases | The plan builds the data rules in small pull requests: | [15-phases.md](15-phases.md) |
