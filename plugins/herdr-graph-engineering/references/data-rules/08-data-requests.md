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

