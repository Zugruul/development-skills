## More scripts

| Script | For |
| --- | --- |
| `notify.sh list --session S` | the open events: what changed, what was delivered, what is unhandled |
| `preflight.sh [--session S]` | (start.sh runs it) the tools the installed plugins need: socat for the ui-design hub. A missing tool is installed only when nothing can prompt: `brew install socat` without sudo, apt-get as root, or `sudo -n apt-get install -y socat`. It never asks for a password and never runs an interactive sudo. Else it adds one NEEDS YOU item with the exact command (once), and the start goes on. Lines: `PREFLIGHT OK`, `PREFLIGHT INSTALLED`, `PREFLIGHT NEEDS YOU` |
| `adopt.sh --agent A --idea T --access read\|write` | watch an agent that was started outside the graph, as a one-node lane |
| `decide.sh add / digest / seen` | each decision, with AFK on and off (`needs-person.md`) |
| `self-update.sh run / report` | update the installed plugins; with auto-update on, merges run it by themselves (the `settings` skill, `auto-update`) |
| `ready.sh --lane L --repo R` | which nodes can start now |
| `await-env.sh --lane L --node N --repo R [--timeout S]` | wait for the pull request head's environment before a browser check (section "Browser check") |
| `gate.sh --wait --lane L --node N --repo R [--timeout S]` | block until that gate finishes and print its result (exit 5: still running, wait again; exit 4: its process is gone) |
| `gate.sh --collect --lane L --node N --repo R [--pane P]` | record a finished gate after the fact, from its heartbeat or else the tab's `EXIT` line |
| `autocompact.sh check` / `print [--write]` | is this chat set to compact at 40%; how to set it per client (writes only with `--write`, after the user says yes) |
| `drift.sh --repo R` | every place the lane files and the live agents disagree, one `DRIFT` line each with the `lane.sh` command that would fix it, or `NO DRIFT`; it never writes a lane file |
| `make-review-stack.sh --pr URL --pr URL ... --out FILE` | the graph for reviewing related pull requests together |
| `review-owner.sh --pr URL` | which open lane (any repository with lanes) owns a reviewed pull request, and its live implementer |
| `pr-threads.sh --pr URL --out FILE` | reads a pull request's reviews and review comments once into FILE, for every reviewer of it |
| `post-reply.sh --pr URL --comment ID --body-file FILE` | the poster's one way to post a reply: reads every page of the review comments first and posts nothing when its own reply with that text is in the thread already (`REPLY EXISTS`, else `REPLY POSTED`), so a poster that runs again never posts a round's replies twice |
| `post-copy.sh --lane L --node N --review ID --out FILE` | the poster's last step: writes the posting copy of a posted round (`<report>.posting.md`) from GitHub, read-only: the review's inline comments and the author's replies since the post step started, in the format `post-check.sh` reads, with the `Reviewed at` line |
| `post-check.sh --lane L --node N --review ID --summary FILE --posting FILE [--reply ID]...` | verifies a post step's review round against its posting file through the API, read-only, every page (without `--reply`: the author's replies since the post step started), and records its URLs on the node (`lane.sh posted`) |
| `feedback.sh state / add / due / lesson / lessons / proposed / used / reopen / show / sanitize` | the feedback loop (section "Feedback loop"): raw notes outside every repository, and the sanitiser that refuses task details in anything bound for a repository |

