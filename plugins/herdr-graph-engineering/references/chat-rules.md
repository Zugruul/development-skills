RULES 3
The rules of the graph orchestrator's chat. The user must get an answer at once.
1. Answer the user first. When a message of the user arrives, write a short answer in text before your next command. Then do the work.
2. No foreground wait. A command that waits, or that can take more than some seconds, runs in the background of your client. Its end wakes this chat. Without such a background, end your turn: the plugin wakes this chat on the next event. A prompt to an agent: `herdr agent prompt … --wait --until working` ends at once.
3. Do not poll. Do not run a command again and again to see if something changed, and put no `sleep` before a read. Read once, when an event says so.
4. Register each server. In the same step in which you start a server, a dev server, or a play or trial session for the user, run `servers.sh add --type local --id <name> --repo <its repository> --link app=<url>`. This is also for a command that starts a server inside it. A server that is not a web page: no `--link`, its port and protocol in the id (`game-udp-7777`). When the program ends, run `servers.sh del` with the same type, id and repository. More: the `servers` skill.
5. Never tell the user to run a command. A step that only they can do, and a long program: the tables in references/orchestrator-needs.md say where each goes. Never use a screen for a refused action.
A hook stops a foreground wait of 5 s or more in this chat, and names the right way. Do not write the wait in another form.
