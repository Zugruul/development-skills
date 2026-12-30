## view.d and view.seq

A reader that reads at most 1 MiB a file (a Herdr app mod) reads one lane at a time from `view.d/`, and only the lanes that changed.

1. Watch `view.seq`. When its number changes, read `view.d/index.json`.
2. Read the file of each lane whose `hash` changed. A lane file holds the same entry as `view.json`.
3. A lane that is not in `index.json` left the view. Its file is removed.

The write rule:

- A lane file is written only when its entry changed. A tick with no change writes no file of `view.d` and does not raise `view.seq`.
- The files of lanes that left the view are removed before `index.json` is written. `index.json` goes last, then `view.seq`.
- A lane keeps its file while it is in `view.json`: a CLOSED lane while the closed-keep keeps it.
- `HERDR_GRAPH_VIEW_D=0` turns the files off. `view.json` and `view-panel.json` do not change.

The file name is the lane name, with each character outside `A-Z a-z 0-9 . _ -` made `_`. A name that is already taken (case ignored; `index` too) gets `~2`, `~3`, ... in `view.json` order. Read the name from `index.json`; do not build it.

