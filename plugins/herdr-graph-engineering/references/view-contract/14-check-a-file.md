## Check a file

`tests/view-schema.jq` checks JSON values against one schema definition, with jq alone:

```bash
jq -r --slurpfile s references/view.schema.json --arg def view -f tests/view-schema.jq <lane dir>/view.json
```

- `--arg def` takes `view`, `viewPanel`, `viewRepos`, `viewIndex`, `viewEpics`, `epicsShow`, `epicsFile`, `epicsHistory`, `streamMeta`, `streamState` or `streamRecord`.
- A JSONL file gives one value per line, and each line is checked.
- Each problem is one line, `<path>: <what>`. No output means that the file matches.
- The checker knows the keywords that the schema uses: `$ref`, `anyOf`, `type`, `const`, `enum`, `properties`, `required`, `additionalProperties` and `items`. It ignores other keywords.

`tests/section-panel.sh` ("the view contract") makes lanes of each kind, a CLOSED lane and one stream for each record type of `tests/fixtures/view-contract/streams.jsonl`. It runs a tick and checks every file against the schema. It also fails when the engine writes a lane or node field that the schema does not name. `tests/section-epics.sh` checks the four definitions of the epics.

