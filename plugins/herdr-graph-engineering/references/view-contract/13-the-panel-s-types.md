## The panel's types

`panel/src/model/types.ts` is the panel's typed copy of these files. The panel reads each file through `panel/src/source/parse-view.ts`, and some fields change on the way:

| View file | The panel's model |
| --- | --- |
| `queue`, a text `queue N/M` | `queue`, `{place, of}` or null |
| `closed`, empty while open | `closed`, null while open |
| `epic`, `created`, `priority`, empty when not set | absent when empty |
| `history`, a count | `history_total` |
| `costs`, the `costs.sh` cache with `snake_case` names | `LaneCosts`, with `camelCase` names |
| a node's `gate`, the raw heartbeat | `GateView` |
| `view-repos.json` | `RepoFacts` |

`addressedNote` is the panel's own field ("answer sent 12s ago"). It is in no view file.

`panel/test/view-contract.test.tsx` checks that every field of `types.ts` and of the panel's fixture (`src/model/fixture.ts`) has its name in the schema, with the changes above. A new interface in `types.ts` must be named there as a copy of a schema definition or as no copy.

