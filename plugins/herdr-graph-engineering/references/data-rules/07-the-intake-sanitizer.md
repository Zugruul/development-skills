## The intake sanitizer

An ingest (intake) lane pulls items from a source, for example ClickUp tasks. On a computer that handles protected data, each item of a marked source goes through the sanitizer before it enters the buffer. So the buffer, and everything the orchestrator pulls from it, holds sanitized text only, and any agent can work from it (also an agent on a profile that may not handle protected data). The raw item is never stored.

- Command: `data-rules.sh sanitize --source NAME [--reads NAME]`. It reads JSON lines (one item each) on stdin and prints the sanitized items. `--reads`: the marked system that a command source reads (its `declared.sources` entry).
- `data-rules.sh sanitize --text [--source NAME] [--own ID]...` does the free-text step alone, one line at a time. `--own`: an id of the item, which stays.
- When it applies:

| State | What `sanitize` does |
| --- | --- |
| `none` | a pass-through: every line stays as it is, and ingest works as before |
| `protected` | a source with a mark (`phi`, `pii` or `baa`: the source, a name it is under, or the system it reads) is sanitized; a source with no mark passes as it is |
| `missing`, `unconfirmed` | every source is sanitized (fail closed); no ingest lane fetches in these states anyway |

### The steps

1. **The allow-list.** The item keeps only the fields of its source's allow-list, and drops every other field. The allow-list is `sources.<name>.keep` in the rule file, else the one of a name it is under (`clickup` for `clickup/team`), else of the system a command source reads, else the built-in list of its first part (`clickup`, `jira`, `github`), else the built-in list for any source:

   | Built-in list | Fields |
   | --- | --- |
   | any source | `id`, `qualified_id`, `url`, `state`, `status`, `status_group`, `priority`, `labels`, `tags`, `updated_at`, `created_at`, `due_date`, `start_date`, `closed_at`, `assignee`, `assignees`, `parent`, `action`, `ok`, `before`, `after` (the outcome of a protected write) |
   | `clickup` | the list above, and `custom_id`, `list_id`, `folder_id`, `space_id` |
   | `jira` | the list above, and `key`, `issue_type`, `project_key` |
   | `github` | the list above, and `number`, `repository` |

   An assignee keeps only its handle: `id` (an id shape), and `username`, `login` or `handle` only when the value is one word of letters, digits and `. _ -` (a display name such as `Jane Roewen` is dropped). A string assignee stays only in that shape too. Never a name or an email.

   A kept field that is no free text, label or tag gets the PII check: an id field (`id`, `qualified_id`, `number`, `key`, `custom_id`, `list_id`, `folder_id`, `space_id`, `project_key`) must be an id shape (letters, digits and `_ . : / # -`); a link (`url`), a date, any other kept string and each key of a kept object must stay the same through the placeholders (the long numbers of a link's path, and a date shape, stay). Any other value refuses the item (step 3), so a link never breaks silently. An `id` or `qualified_id` that is no id shape drops the item.

   Labels and tags go through the free-text step, and are always a list: `null` gives `[]`, one string a list of one, and a null or nameless label is left out. A free-text field whose value is `null` is left out (never the text `null`), and so is a null comment.
2. **The free text.** `title`, `body`, `description` and `comments` always stay, through the placeholders. `children` (the items of an epic) are sanitized one by one, with the same steps. The placeholders replace these shapes:

   | Shape | Placeholder |
   | --- | --- |
   | an email address | `[email]` |
   | a phone number (`555-201-7788`, `(555) 201-7788`, `+44 20 7946 0958`) | `[phone]` |
   | a US social security number (`123-45-6789`) | `[ssn]` |
   | a date after `DOB`, `date of birth`, `birth date`, `birthday` or `born` | `[dob]` |
   | a street address (`42 Elm Street`) | `[address]` |
   | a number of 6 digits or more that is not part of the item's own id, and a card number | `[number]` |
   | a person after `Mr`, `Mrs`, `Ms`, `Miss`, `Mx`, `Dr` or `Prof`; a name after `Patient:`, `Client:`, `Customer:`, `Member:`, `Contact:`, `Name:` and similar words | `[person]` |

   Names of things that are not people (products, systems, organizations) stay. A plain date (`2026-12-01`) and a version (`1.2.3`) stay.
3. **The check.** The sanitized item must not hold a value of a dropped field (each text or number of 4 characters or more, case ignored). A value that is also in a kept field that is no text, label or tag (for example the same handle as the assignee) does not count. On a hit the item is refused: the buffer gets only its `id`, `qualified_id`, `state`, the labels that hold no dropped value, the title `[refused by sanitizer]`, no body text, and `refused: true`. Ingest never proposes or starts a refused item (`ingest.sh start` says `REFUSED`, exit 6); the user skips it and reads it at the source.
4. **No model.** No model sees the raw text in these steps. There is no model pass.

An adapter's workflow line (`{"_meta": {...}}`, [Ingest lanes](ingest.md#adapters)) is no item: it keeps only `me` in a handle shape, and each status's `name` (only when the placeholders leave it as it is), `group` (one of the four groups) and `order`; the ingest keeps nothing else of it. A line that is not a JSON object is dropped, never passed. An item the sanitizer cannot read is dropped too. A dropped line is counted, never shown: when some lines are items, `sanitize` prints `DROPPED: <n> of <m> line(s)` on stderr and exits 0, and the fetch line says `<n> line(s) dropped`. When no line is an item (an adapter that prints a JSON array, or pretty-printed JSON), it prints `NO ITEM LINE: <m> line(s) ...` on stderr and exits 1, so the fetch fails ("the sanitizer failed") and keeps nothing: a broken adapter shows as an error, never as 0 new items. Each sanitized item has `sanitized: true`.

### The limit

The free-text step is a heuristic. It catches common PII shapes. It cannot catch every name of a person, or a diagnosis written in plain words. The allow-list is the main control: a field that is not on it never reaches the buffer, and the check refuses an item whose text repeats a dropped value. Keep the adapter's output small (the presets of `monitors-extended` print only `id`, `title`, `url`, `body`, `priority`, `labels`, `updated_at` and `state`). A dropped short word (4 characters or more) that the text uses too refuses the item: put that field on the allow-list, or leave it out of the adapter's output.

### The allow-list in the rule file

```yaml
sources:
  clickup:
    keep: [id, qualified_id, url, state, priority, labels, updated_at]
```

- `data-rules.sh keep --source NAME --fields a,b,c [--words W]` sets it. `data-rules.sh keep --source NAME --reset [--words W]` goes back to the built-in list.
- A field name is letters, digits and `. _ -`. A free-text field (`title`, `body`, `description`, `comments`) and `children` are no keep fields (exit 2): they are always sanitized.
- A list that keeps a field more than the list in force (also `--reset` to a wider built-in list) is a weakening change: `WEAKENING source NAME keeps more fields: <fields>`. It needs the typed line in a terminal: `I confirm: source NAME keeps the fields a, b, c.` A narrower list is stricter.
- `status` prints one `KEEP source NAME <fields>` line for each list in the file.

### Command sources

A command source may read any system. It is every ingest lane but a built-in source (`github`, `jira`, `clickup`) with its own preset that runs that preset's own adapter command, word for word, as the `monitors-extended` plugin beside this one ships it (`ingest-presets/<preset>.yaml`; a preset file of the repository or the user does not count). The rule keys on the source and the command, not on the preset label: a lane file edited to another preset, a built-in source with a command of its own, and a built-in adapter with one line added are command sources too. With no `monitors-extended` beside this plugin, every lane is a command source (fail closed). `ingest.sh new` refuses a built-in preset on another source (`BAD PRESET`, exit 2). and `ingest.sh new` refuses a built-in preset on another source (`BAD PRESET`, exit 2). On a computer whose rules hold any mark, its ingest lane needs an entry `declared.sources.<lane>` in the confirmed rules, for its command: `data-rules.sh declare --source L --reads none|NAME --cmd CMD`. With no entry, `ingest.sh fetch` prints `UNDECLARED SOURCE L: ...` (exit 6), and the tick writes `WAIT L UNDECLARED SOURCE ...` and fetches nothing. An entry that reads a marked system makes the sanitizer treat the items as that system's: a marked source (`--reads clickup`, with the source's allow-list) or a marked vendor (`--reads helpdesk`, with the built-in list for any source).

### An adapter on a profile

A source that only one account reaches (a connector of an enterprise account) is read by an adapter on that account's profile: the ingest setting `profile` (an agent kind) picks the allowed profile for the source's marks (`pick`), runs the adapter with its env, `HERDR_GRAPH_PROFILE` and a fresh verify file, and keeps the items only when the client the adapter started verified that profile ([Ingest lanes](ingest.md#an-adapter-on-a-profile)). No allowed profile, no mark or no `VERIFIED`: the fetch fails and keeps nothing. The sanitizer runs on every item as before.

### Retention and purge

- An archived sanitized item keeps its file 7 days at the most, whatever `archive-retain` says. Its summary line in `archive/index.jsonl` keeps the id and the outcome, never a title or a reason.
- `data-rules.sh purge --repo DIR --lane L` (it runs `ingest.sh purge`) removes the stored items of a stopped ingest lane: buffer, consumed, archive, briefs, the proposal and a fetch folder. Each id stays in `archive/seen.jsonl`, so the item never comes back. It waits (`PURGE WAITS`, exit 6) while the lane runs or a lane it fed is open.
- `ingest.sh close` prints a `PURGE:` line with that command when the lane keeps sanitized items.

### A lane the user starts: new-lane

`data-rules.sh new-lane --lane NAME [--repo DIR] [--pattern P] [--why REASON] [--words WORDS] [--gate CMD]` reads the task text on stdin (in a terminal: the lines up to one that holds only a dot). Unless the rules are `none`, the text goes through the free-text step before anything is stored. The lane's idea is the first line of the sanitized text, and its brief holds the sanitized text. It prints `NEW LANE NAME: <idea>`. `--why` and `--words` are the reason of the lane type and your words that name it, sanitized the same way; `--pattern hotfix` needs `--words`.

