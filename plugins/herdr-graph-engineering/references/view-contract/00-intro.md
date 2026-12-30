# The view contract

This file is the contract between the engine and a front end. A front end is a program that shows the lanes: the Ink side panel today, a GUI front end later. The contract names the files that the engine writes for a front end, their fields and their rules.

- [`view.schema.json`](view.schema.json) gives the type of every field (JSON Schema, `$defs`).
- This file gives the rules that a schema cannot give.
- `view_version` 1 is the version of this contract.

