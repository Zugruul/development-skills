## The state at the orchestrator's start

`start.sh` and the orchestrator's SessionStart hook run `data-rules.sh needs --session S`. It prints `DATA RULES <state>`. In `missing` and `unconfirmed` the line also says what to do, for example `DATA RULES missing: Set the data rules for this computer. Run: /herdr-graph-engineering:data-rules`, and it adds one NEEDS YOU item, `Set the data rules`, with the skill as its prompt (once). When the rules are set, the item goes.

