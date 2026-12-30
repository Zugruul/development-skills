# tests/eval -- measuring tools, not test sections

These scripts measure the plugin's context cost and the integrity of its pointers. They are **not**
`section-*.sh` files: `run-tests.sh` does not run them, because they read git history and count bytes
rather than exercise behaviour. Run them by hand, before a change and after it. One exception:
`section-doclint.sh` runs `doclint.sh` on this plugin, so CI refuses a dead pointer.

| Tool | Answers | Exit |
| --- | --- | --- |
| `pointer-inventory.sh [PLUGIN]` | every `.md` pointer a loaded skill can send the model to, as CSV on stdout | 0 |
| `doclint.sh [PLUGIN]` | does each pointer name a real file and a real heading; does each reference a skill names open from that skill's own folder; is any reference file unreferenced; is each skill description at most 150 characters | 0 clean, 1 with failures listed |
| `content-preserve.sh [PLUGIN] <file.md>` | did splitting one monolith lose a single content line, or grow a section past its source | 0 lossless, 1 with the missing lines |
| `token-ledger.sh [PLUGIN]` | what each skill costs in context: description, body, the documents its pointers name, and their transitive closure; plus the target lines | 0 |
| `token-ledger.sh --diff BEFORE.csv AFTER.csv` | the change per row between two trees, biggest drop first, `TOTAL` last | 0 |
| `pointers.awk` | the extractor the two pointer tools share (`-v skipc=1` for shell comments, `2` for `//`) | - |

Script comments never enter model context, so they are skipped when pointers are collected; a bare
generated name (a lane's `notes.md`) is counted as an artifact mention, not treated as a pointer.

**What doclint counts.** A POINTER is a mention written as a path into the plugin or carrying a section
hint: its file must exist, and its hint must match a heading of that file (case- and markup-insensitive).
Skills, roles, patterns, the references themselves (a reference may send the model to another) are scanned
whole; panel sources with `skipc=2` and shell sources with `skipc=1`, so comments do not rescue a dead
pointer and do not count as reachability either. ORPHAN fires only when no scanned source carries the
file's name at all, with or without a path: a section file nobody can find is a file that will never be read.

**What the ledger measures.** `ref_bytes` for a skill is the size of the documents its own pointers name --
what reading what it names costs. That is the hot-path number to drive down: after a split a skill names
one section file instead of a monolith. A pointer that carries an anchor (`README.md#tickets`) is priced at
the section that heading owns, because that is what a reader opens; the same document named bare is priced
at all of it, and so is an anchored pointer whose heading does not exist (doclint reports that one). `closure_bytes` adds the documents named inside those (three hops),
which is the hidden cost a pointer graph can hide. Reference rows list every `references/**.md` on disk, so
a split that adds bytes rather than moving them shows up there.

## Measuring a branch against main

Nothing here writes into the repository, so a baseline comes from an export of `origin/main`:

```bash
PLUGIN=plugins/herdr-graph-engineering
mkdir -p /tmp/ledger && git archive origin/main | tar -x -C /tmp/ledger
bash $PLUGIN/tests/eval/token-ledger.sh /tmp/ledger/$PLUGIN  > /tmp/ledger/before.csv
bash $PLUGIN/tests/eval/token-ledger.sh "$PLUGIN"            > /tmp/ledger/after.csv
bash $PLUGIN/tests/eval/token-ledger.sh --diff /tmp/ledger/before.csv /tmp/ledger/after.csv
for f in data-rules running monitor view-contract closing; do
    bash $PLUGIN/tests/eval/content-preserve.sh "$PLUGIN" "$f.md"
done
bash $PLUGIN/tests/eval/doclint.sh "$PLUGIN"
```

`content-preserve.sh` reads the original from `origin/main` through git. A tree that is not a repository
(an export, a staged copy) gets it from `BASELINE` instead:

```bash
BASELINE=/tmp/ledger/$PLUGIN bash $PLUGIN/tests/eval/content-preserve.sh /tmp/split/$PLUGIN running.md
```
