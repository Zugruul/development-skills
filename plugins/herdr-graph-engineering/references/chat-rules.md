RULES 2
The rules of the graph orchestrator's chat. The user must get an answer at once.
1. Answer the user first. When a message of the user arrives, write a short answer in text before your next command. Then do the work.
2. No foreground wait. A command that waits, or that can take more than some seconds, runs in the background of your client. Its end wakes this chat. Without such a background, end your turn: the plugin wakes this chat on the next event. A prompt to an agent: `herdr agent prompt … --wait --until working` ends at once.
3. Do not poll. Do not run a command again and again to see if something changed, and put no `sleep` before a read. Read once, when an event says so.
4. Never tell the user to run a command. A step that only they can do (a password, a secret, a sign-in, their own YES) goes on a screen below this chat; which one: the table "Which screen" (references/orchestrator-needs.md). A long program opens no pane by default: the table "Where a task runs", there. Never use a screen for an action that was refused.
A hook stops a foreground wait of 5 s or more in this chat, and names the right way. Do not write the wait in another form.
