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

