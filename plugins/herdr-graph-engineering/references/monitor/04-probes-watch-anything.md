## Probes: watch anything

The user describes the target in plain words. The orchestrator writes the probes and shows them to the user once, at lane approval. A probe has three parts:

1. **read**: what to read. `cmd: <command>`, `http: [GET|HEAD] <url>`, `file: <path>`, `lane: <name>`, `pr: <url>` (the facts cache), `mcp: <server.tool>` and `page: <url>` (the agent reads them and passes what it saw), `panel:` (the graph panel's screen: see the table below), and `graph: health` (the engine's health as one JSON object: see "The read kind graph: health" below).
2. **parse**: how to get a value. `exit` (the exit code), `regex:<RE>` (the first group, else the match), `jq:<path>`, `json:<$.path>`, `text:<string>` (true or false), `judge` (the agent's verdict, with its evidence). Default: the output, the HTTP status, or the lane or pull request state.
3. **test**: the condition. `== V`, `!= V`, `< N`, `> N`, `<= N`, `>= N`, `contains S`, `matches RE`, `exists`, `count OP N` (matching lines, or the length of a jq array).

```yaml
probes:
  - name: health
    read: "http: https://staging.example.org/health"
    test: "== 200"
    stage: rollout
  - name: errors
    read: "cmd: kubectl logs deploy/api -n staging --since 10m | grep -c ERROR"
    test: "< 1"
    stage: app
    every: 120        # seconds between runs; never under 10
    limit: 30         # seconds; at most 60
  - name: prod-health
    read: "http: https://api.example.com/health"
    production: true
    production_ok: "yes, read the prod health endpoint"   # the user's words
```

`monitor.sh probe --monitor M` runs every probe of the file, or one (`--name`), and prints one JSON line per probe: `{probe, read, value, state, evidence, time, stage, test}`. State `ok`, `fail`, `error` (it could not read, or it timed out; a command that failed is an error, also with a test, unless `parse: exit` makes its exit code the value; `grep` with no match and a filter that stopped reading, such as `head`, are no failure), `refused` or `needs-approval`. A probe that ran within its interval is not run again: its last line comes back with `"cached": true`. `--read R --parse P --test T` runs one probe that no file declares. Exit 0 every probe ok, 1 one failed or erred, 6 one refused or needs approval.

**The whole read in a file.** A probe line keeps only the last 20 lines of a read (400 characters a line, 500 bytes of value). A probe with `save: true` (`--save` for one probe, with `--monitor M`) also writes the whole read, masked and after the guard, to the monitor lane's own reads folder: `<git common dir>/herdr-graph/reads/<lane>/<file name>.txt`. The file name is the probe name as a slug (lower case, other characters as `-`). When the name is not its own slug (`a.b`, `Panel Screen`), the checksum of the name is added (`a-b-<checksum>`), so two probe names never share a file. The read before it stays as `<file name>.1.txt`; there is no third copy. A file holds at most 256 KiB (the top of the read is kept, and the line says `cut: true` with `read_bytes`). The folder holds at most 4 MiB: the oldest files go first, hidden ones too (a temporary file that a killed run left), never the new one. The line stays short: `saved: {path, bytes, sha256}`, the evidence only names the file, and with no `parse` the value of a `cmd:`, `file:` or `panel:` read is the sha256 (so `!=` on it shows a change). An `http:`, `lane:`, `pr:` or `graph:` read keeps its own value (the status, the state, the health object): use `saved.sha256` in the line for a change in the body. A parse still sees the whole read. `save` is `true` or `false`, never a path: a read is written only there, and never through a link (a reads folder that is a link is a probe `error`; a link at a file's place is replaced). A refused or unapproved read saves nothing. Read the file with your own file tool: one read of the whole graph panel instead of one probe per lane.

