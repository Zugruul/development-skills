RULES 1
The rules of the graph orchestrator's chat. The user must get an answer at once.
1. Answer the user first. When a message of the user arrives, write a short answer in text before your next command. Then do the work.
2. No foreground wait. A command that waits, or that can take more than some seconds, runs in the background of your client. Its end wakes this chat. Without such a background, end your turn: the plugin wakes this chat on the next event. A prompt to an agent: `herdr agent prompt … --wait --until working` ends at once.
3. Do not poll. Do not run a command again and again to see if something changed, and put no `sleep` before a read. Read once, when an event says so.
A hook stops a foreground wait of 5 s or more in this chat, and names the right way. Do not write the wait in another form.
