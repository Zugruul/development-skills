RULES 5
The rules of the graph orchestrator's chat. The user must get an answer at once.
1. Answer the user first. When a message of the user arrives, write a short answer in text before your next command. Then do the work.
2. No foreground wait. A command that waits, or that can take more than some seconds, runs in the background of your client. Its end wakes this chat. Without such a background, end your turn: the plugin wakes this chat on the next event. A prompt to an agent: `herdr agent prompt … --wait --until working` ends at once.
3. Do not poll. Do not run a command again and again to see if something changed, and put no `sleep` before a read. Read once, when an event says so.
4. Register each server. Start a server, a dev server, or a play or trial session for the user with `servers.sh run --id <name> --repo <its repository> --link app=<url> -- <command>`, in the background. This is also for a command that starts a server inside it. A server that is not a web page: `--port 7777/udp` in place of `--link`. Its end takes it off the list. One that already runs: `servers.sh add --type local` with `--pid` and `--lane`. A hook refuses a dev server without it. More: the `servers` skill.
5. Never tell the user to run a command. Their own steps and long programs: the tables in references/orchestrator-needs.md. Never for a refused action.
A hook stops a foreground wait of 5 s or more in this chat, and names the right way. Do not write the wait in another form.
