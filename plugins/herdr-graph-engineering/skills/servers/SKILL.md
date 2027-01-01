---
name: servers
description: Adds, updates, lists and removes the servers and environments the user can test, with links, ports, state and a test checklist, in the panel.
allowed-tools: Bash
---

# Servers

**Clients.** If this skill folder is a symlink (an install by the repository's `./install-skills.sh`), take `../../` from the folder it links to (`cd -P <this skill folder> && pwd` prints it). Only Claude Code fills in the argument placeholder: in a client that leaves that placeholder as it is, take the argument from the user's message. OpenCode lists this skill as `servers`.

Paths are relative to this `SKILL.md`; the script is `../../scripts/servers.sh`, the only writer of the servers. The argument is `$ARGUMENTS`: what the user wants to add, change or see. With no argument, run `list`.

A server is a place where the user can test a change: a type (the name of its environment) and an id, with links, a version, and a list of what a person must test there.

## The type

| Type | Use it for | Example link |
| --- | --- | --- |
| `local` | A server on this computer | `http://localhost:4300` |
| `production` | The environment with that name | `https://shop.example.test` |
| `preview` | The environment with that name | `https://preview.example.test` |
| `staging` | The environment with that name | `https://staging.example.test` |
| `development` | The environment with that name | `https://dev.example.test` |
| `ephemeral` | Only an environment that is made for a short time and then goes away, such as one of a pull request | `https://pr-1234.example.test` |

- `NOT STORED` for `ephemeral` means that each link is on this computer or on a private address. Use the type that the message names.
- `WARNING` for `local` means that each link is on another host. Use the name of that environment.
- A server that is in the list keeps its type. To change it, add it with the new type, then remove the old one with `del`.

## The commands

| The user wants | Run `bash "../../scripts/servers.sh"` with |
| --- | --- |
| Start a server on this computer: always so, it registers itself and leaves the list when it ends | `run --id <id> [--port <port>/udp] [the options of add] -- <command>` |
| Add a server, or change its version, lane, project or end | `add --type <type> --id <id> [--project <p>] [--lane <l>] [--version <v>] [--until <time, or +8h>] [--link [<label>=]<url>]... [--port [<label>=][<host>:]<port>/udp]...` |
| Say that a server ended | `end --id <id> [--repo <r>]` |
| Remove a port | `port del --type <type> --id <id> --label <label>` |
| Add or change one link; remove one | `link add --type <type> --id <id> --label <label> --url <url> [--check]`; `link del ... --label <label>` |
| Add a check to the test list | `item add --type <type> --id <id> --text "<what to test>"` (`--cannot "<why>"` when it cannot be tested there) |
| Change or remove a check | `item set ... --item <n> [--text ...] [--cannot ... or --can]`; `item del ... --item <n>` |
| Tick a check, only when the user says that they tested it | `item tick ... --item <n>`; `item untick ... --item <n>` |
| Add many servers at once | `apply`, with `{"servers": [...]}` on standard input |
| See them, or find their state now | `list`; `check --now`, then `list` |
| Remove a server | `del --type <type> --id <id>` |
| Stop and remove the local servers of a lane | `cleanup --repo <r> --lane <l>` |
| Remove the local servers whose process is gone or whose lane is closed | `cleanup --prune-dead` |

- The same `add` again changes nothing. A new version keeps the links, the checks and the ticks: an old tick then shows "tested on the version before".
- A local id is unique in its repository: another `add` with the same id changes that server. For a server of a lane, use the lane's name as the id, and `<lane>-<name>` for a second one.
- A server that is not a web page: `--port 7777/udp` in place of `--link` (`udp` or `tcp`; `game=127.0.0.1:7777/udp` with a label and a host). Its state comes from the open sockets of this computer: no packet goes to it.
- `run` starts the program as itself: same terminal, signals and exit code. Its entry leaves the list when the program ends, in each way. An entry with a test list shows `ended` in place of that, and leaves a day later.
- A `local` server that already runs: `add --type local ... --pid <its process id> --lane <its lane>`. Without `--pid` nobody sees its end, and the entry stays. Without `--lane` it does not go with its lane.
- A hook refuses a dev server (`next dev`, `vite`, `npm run dev`, `python3 -m http.server`) that is started without `run`, and names the command to use.
- The engine runs `cleanup` for a lane that is DONE or closes. It stops the processes that `--pid` or `run` recorded.
- `ended` keeps the checks and the ticks: the next `add` or `run` with the same id starts the entry again.
- `TWO SERVERS` means that the type and id name more than one: ask the user which, then add `--project` or `--repo`.
- Show the script's lines as they are. Add nothing else.

## What only the user decides

- **`allow <host>`** lets the state check ask a host that is not this computer. Run it only when the user asks for that host in their own words. A server with a host that is not permitted shows `unknown`, and `list` names the command: tell the user, and do not run it.
- **Secrets.** A text or a URL that looks like a token, key or password is refused (`SECRET`): say so, and store nothing. The script cannot find a secret in the path of a URL (a webhook address, for example): do not register such a link.

## In the graph panel

The panel shows the servers under **SERVERS**, before NOTES: `●` up, `×` down, `?` unknown, `–` ended, and the test list as `2/5`. A local server shows its ports (`:4300`): one press on a port opens it in the browser. The port of a server that is not a web page shows its protocol (`:7777 udp`): nothing opens it, and `y` copies its `host:port`. `o` opens the first link of the selected server. Enter opens the detail of a server. There, Space ticks a check, `o` opens a link and `y` copies it. Pressing `x` twice removes the server. `-` on a server, or a click on the header, folds the section to one line that keeps the counts; Space, Enter or a click on the header opens it again.

Without the panel (no Node.js 20), `list` prints the same: the ports, the state, the links and the checks.
