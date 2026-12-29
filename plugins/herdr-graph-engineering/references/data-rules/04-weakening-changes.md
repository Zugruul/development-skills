## Weakening changes

A change of confirmed rules is **weakening** when it is one of these (`data-rules.sh weakening --new JSON` lists them):

- a change of `answer`, or `orchestrator` from `strict` to `blind`;
- a new tag in a profile's `may_handle` (a new allowed profile too);
- a change of `kind`, `env`, `args` or `verify` of a profile that may handle a tag;
- a mark removed, a tag removed from a mark, or a `match` entry removed from a vendor;
- a `declared.sources` or `declared.probes` entry that reads `none` or a system with no mark (new, or with a new command), or that reads a system with fewer tags than before;
- a new `declared.releases` entry, a new label in it, or a change of its `vendor` or read.
- a new kind of write in `actions.<source>` (`allow-action`, section "Protected writes");
- a lifecycle's writes allowed in `lifecycle_writes.<source>.<name>`, new or for a changed file (`allow-lifecycle`, section "Protected writes");
- a sanitizer allow-list (`sources.<name>.keep`) that keeps a field more than the list in force, also a removed list when the built-in list is wider (section "The intake sanitizer").

Every change of rules that are not confirmed (`missing`, `unconfirmed`) counts as weakening.

`mark`, `declare` and `keep` change confirmed rules (in `missing` or `unconfirmed` they print `NOT CONFIRMED` and exit 3: run the setup first). A weakening change prints `WEAKENING <change>` lines and needs the typed line in a terminal, for example `I confirm: remove the mark of vendor datadog.` or `I confirm: ingest-notes reads none.`. A stricter change (a new mark, a profile with fewer tags, a declaration that reads a marked system) needs no typed line in a terminal.

### Changes from a chat (`--words`)

With no terminal, a stricter change needs `--words "<the user's words>"`. The script records them with `via: chat`.

- A weakening change with `--words` is refused: `WEAKENING ...`, exit 6, nothing saved.
- With no terminal and no `--words`: `NO WORDS`, exit 6.
- While AFK is on in any session of this user: `AFK`, exit 6. The change waits for the user.
- The setup from a chat gives only the answer none: `setup --none --words "<the user's words>"`. It writes the strictest rules (`answer: none`, no profile may handle a tag) with `confirmed` (`via: chat`, `words`, `at`, `hash`), and reads the file back, as the terminal setup does. It keeps the file's marks, and the declarations of confirmed rules. Over confirmed rules, a change that drops a mark or a declaration is refused (`WEAKENING ...`, exit 6). `NO WORDS` and `AFK` apply as above.
- `setup --words` without `--none` is refused (`WEAKENING ...`, exit 6, nothing saved): a setup that lets any profile handle protected data runs only in a terminal. Another flag is a usage error (exit 2).
- The skill asks the chat question with the client's question tool: "May agents on this computer handle PHI, PII or BAA-only data?", with the options "None (Recommended)" and "Some (terminal setup)". On "None" it runs the call above with the user's answer as `--words`; on "Some" it gives the terminal command.

