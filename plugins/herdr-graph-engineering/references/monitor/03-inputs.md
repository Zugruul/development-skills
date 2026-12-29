## Inputs

| Input | What it holds | Default |
| --- | --- | --- |
| `targets` | lane names, pull request URLs, or `cmd: <read command>` (a deploy or process), separated by `;` or `,` | required |
| `probes` | the probes file the orchestrator writes (below) | `<git common dir>/herdr-graph/reports/<lane>-probes.yaml` |
| `interval` | the wait between checks | `5m` |
| `until` | one condition for every target, or `TARGET=COND` pairs separated by `;`. COND: `merged`, `closed`, `merged-or-closed` (a DONE lane counts), `node NAME passed`, `time ISO-8601`. A `cmd:` target ends only by `time` | `merged-or-closed` |
| `report` | a second path for the report copy | none |

```bash
lane.sh new --lane watch-e2e --pattern monitor --idea "Keep an eye on e2e-tests until it merges" \
    --input targets="e2e-tests, flow-hotfix-2" --input until="flow-hotfix-2=node assert passed"
```

