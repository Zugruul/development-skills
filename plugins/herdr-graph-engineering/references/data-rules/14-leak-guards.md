## Leak guards

These rules keep a marked lane's text out of the places that are not protected.

| Where | Rule |
| --- | --- |
| Questions | `lane.sh ask --kind agent|human|failed` on a marked lane writes the text to `protected/questions/<lane>-<id>.md` (folder 700, file 600). The lane file, the view, NEEDS YOU and the orchestrator get only `<node> asks a question (protected: <tags>). Open pane <id> to read and answer it ...`, with `protected: true` and the file as its `ref`. |
| Decisions | A marked lane's question never gets an answer of the orchestrator (`lane.sh answer --by afk|orchestrator`, exit 6), and `decide.sh add` refuses `answer`, `choice`, `human-node`, `no-post` and `startup-answer` on it (exit 6, `PROTECTED LANE`). It is an item for the user (`secret`), with AFK on and off. |
| RESULT refs and notes | `lane.sh node --ref` and `--note` of a marked lane go through the placeholders (`scrub`). |
| Review summary | `review-table.sh` on a marked lane shows each finding as `protected finding (<tags>)` with its severity, and the whole block through the placeholders. |
| Action items | The engine puts each action item and split part of a marked lane through the placeholders before NEEDS YOU and the brief of the follow-up lane. Its open findings at the review round limit are one item for the user (`secret`): they get no lane. |
| Feedback loop | `feedback.sh add --lane L` exits 4 (`PROTECTED LANE`) for a marked lane, and `feedback.sh due` is never due for it. |
| Commits and GitHub | The tool guard denies `git commit`, `git tag` and `gh pr|issue|release create|edit|comment|review` from the checkout of a marked lane (its branch) when the call's text, or a file it names after `-F`, `--file` or `--body-file`, holds a PII shape (an email, a phone number, an SSN, a name with a title, a long number). Trailer lines (`Co-Authored-By:`, `Signed-off-by:`, `Reviewed-by:`, `Acked-by:`, `Tested-by:`, `Helped-by:`) are exempt. `data-rules.sh leak-check --lane L` checks a text the same way (exit 3, one `PROTECTED TEXT line N: <kinds>` line each, never the value). |
| Logs | The audit of phase 6: the lane history and events take the text above, so they hold the protected pointer and the placeholders. The gh call log (`HERDR_GRAPH_GH_LOG=on`) keeps only the first two arguments of each call. |
| `orchestrator: strict` | `start.sh` runs `data-rules.sh strict-check`: in state `protected`, with `orchestrator: strict`, and an open marked lane in the repository, a chat whose verified profile does not cover the tags does not start (`NOT STARTED: STRICT: ...`, exit 6). It names no lane. |

The scrub is a heuristic: it catches common PII shapes, never every name.

