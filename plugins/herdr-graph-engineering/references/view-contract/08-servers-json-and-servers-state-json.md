## servers.json and servers-state.json

The servers that the user can test: the SERVERS section of the panel. Both files are in `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/`, one pair for the computer, not one for each repository. `scripts/servers.sh` is the only writer. A missing file means no server, or no check result.

| File | Holds | Schema |
| --- | --- | --- |
| `servers.json` | The servers with their links, their test list and its ticks | `serversFile` |
| `servers-state.json` | The last check result of each address | `serversState` |

A front end calls `servers.sh` for each change: `item tick`, `item untick` and `del`. It gives the version on the screen with a tick (`--version`), and exit code 6 means that the server has a new version. It names a server of type `local` with `--repo`, and each other one with `--project`, also when the value is empty.

The rules of what a front end shows:

- **The state** comes from one link or one port: the one with `check: true`, else the first link, else the first port. The result of a link is the one with the same `url`, and with `how` equal to `port` for the type `local`, else `http`. The result of a port has `how` `socket` and the `url` `<proto>://<host>:<port>`.
- **ended**: `until` is not empty and is in the past. This comes before each other state.
- **unknown**: no link and no port; no result; a result whose `started` is absent or earlier than that of the server; a result older than 5 minutes. A result with `denied: true` has no age: the host waits for `servers.sh allow`, which only the user decides.
- **The ports** of a server of type `local` are those of its links on this computer or on a private address, each one time, in the order of the links. The port of a link with no written port is 80 or 443. A press on a port opens the first link with it. Another type has no ports of links.
- **The port of a server that is not a web page** (`ports`) shows after those, with its protocol: `:4000 udp`. A `tcp` one that a link shows too is left out. A front end never opens it: a copy gives `host:port`.
- **The count** has the items without `cannot`. An item is done when `tick.version` equals the `version` of the server. Another tick means "tested on the version before".
- A front end checks again that a link is an http or https URL before it opens it.

