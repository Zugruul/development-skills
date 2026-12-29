## Setup, in a terminal

`data-rules.sh setup` (or the skill `/herdr-graph-engineering:data-rules`, which gives the command) is a dialog. It runs only when its stdin is a terminal: a Herdr popup pane, or the user's own terminal. The typed text goes straight to the script, with no model between. With no terminal it prints `NOT A TERMINAL` and saves nothing (exit 6). The tool guard also denies an agent's setup. Only the answer none may come from a chat (`setup --none --words`, "Changes from a chat" below). The script cannot tell a pty that an agent starts (`script`, `expect`, `unbuffer`) from the user's terminal, so the tool guard is the barrier there: it denies every shell call that runs `data-rules` under a pty wrapper, and every `setup` call (next sections). A spelling with no literal name `data-rules` is not seen (see "Limits" under "The tool guard").

```
Data rules for this computer.
This setting is for this computer only. It is not in any repository.

Do you handle PHI or PII, or must some tasks use a specific agent because of a BAA?
Type yes or no: no

You answered: no. No agent on this computer may handle PHI or PII.
To confirm, type: none
> none
Saved. Data rules: none.
```

The answer yes lists the profiles found on this computer (`profiles --detect`) and the file's other profiles, numbered. `add` adds one that is not in the list (name, kind, the environment that selects it, the value its verify check compares). The user types the numbers of the profiles that may handle protected data, then the tags (`phi`, `pii`, `baa` or `all`). The dialog prints a summary and the line to type, for example `I confirm: claude-enterprise and opencode-amazon-bedrock may handle phi, pii and baa data.`. When a picked profile has provider `any`, the summary says so and the line ends with it: `I confirm: claude-enterprise and opencode-any may handle phi, pii and baa data, opencode-any on any provider.`. `add` for an opencode profile asks for a provider id or `any`. Then it asks for the marked sources (clickup, jira, github, other) and vendors (datadog, sentry, other); a built-in vendor gets its `hosts`, `mcp` and `commands`. The marks get the same tags.

- A wrong typed line saves nothing: `The text is not the same. Nothing is saved. Try again.`
- The profiles are saved right after the typed line, before the mark questions. If the input ends during those questions, setup prints `No input. The profiles are saved; no source or vendor is marked by this setup. Run data-rules.sh mark to mark them.` (exit 6). Before the typed line, the end of the input saves nothing.
- The file is written with mode 600, in a folder with mode 700, with `confirmed` (`at`, `via: terminal`, `words`, `hash`). After the write the script reads the file back: it must have the state it wrote.
- Setup keeps the file's marks (they only add) and its profiles. It keeps the declarations only of confirmed rules: a declaration in a file that is `missing` or `unconfirmed` is not confirmed by this dialog, so it is dropped.
- A profile entry holds no key. Keys come only from the environment of the client.

