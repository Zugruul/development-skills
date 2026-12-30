## The block before setup

In state `missing` and `unconfirmed`:

- **Ingest lanes.** `ingest.sh new`, `fetch` and `start` print `DATA RULES NOT SET (state S)` and exit 6. The engine's `tick` writes `WAIT <lane> data rules not set (state S)` and fetches and starts nothing.
- **Monitor reads and feeders.** Each probe (`monitor.sh probe`), each `cmd` target and each feeder asks `data-rules.sh check --reach READ` before it reads. It is refused for an `mcp:` read; an `http:` or `page:` read of a host that is not this computer (`localhost`, `127.x.x.x`, `::1`); and a `cmd:` read whose command word (see "The command word" below) is a command of a built-in vendor, or whose text holds a vendor host or a URL of an outside host. `file:`, `lane:`, `pr:`, `panel:` and `graph:` reads run.
- **Agent calls.** The tool guard denies every session the built-in vendors (next section).

In state `none` and `protected` these reads run. Phase 5 matches monitor reads to the marked vendors.

### The command word

`check --reach` and the tool guard (rule 4) match a marked command by the command word of each part of the text. The parts are split at `|`, `;`, `&`, a new line, `$(`, a backtick and brackets. In each part, these words before the command word are skipped:

- env assignments (`FOO=1`);
- wrappers, also with a folder (`/usr/bin/env`, `/bin/bash -lc`): `sudo`, `doas`, `env`, `command`, `builtin`, `exec`, `time`, `nohup`, `nice`, `xargs`, `timeout`, `watch`, `stdbuf`, `unbuffer`, `script`, `flock`, `ionice`, `chrt`, `caffeinate`, `eval`, `su`, `setsid`, `taskset`, `strace`, `ltrace`, `parallel`, `busybox`, `corepack`, `chronic`, `unshare`, `firejail`, `dotenv`, the shells `bash`, `sh`, `zsh`, `dash` and `ksh` (so `bash -c 'jira ...'` and Codex's `["bash", "-lc", "..."]` match the command they run), the package runners `npx`, `pnpx`, `uvx`, `npm`, `pnpm`, `yarn`, `bunx` and `dlx`, and a runner with its subcommand: `uv run`, `pipx run`, `bun x`, `bun run`, `op run`, `doppler run`, `mise exec`, `asdf exec`, `poetry run`, `pdm run`, `hatch run`, `pixi run`, `devbox run`, `bundle exec`, `direnv exec <dir>` and `aws-vault exec <profile>`;
- options, and the value of an option that takes one (`sudo -u bob`, `timeout -s KILL`, `nice -n 5`, `bash -o pipefail`, `npx -p pkg`, `doppler run -p proj`, `uv run --with x`, `pipx run --spec x`); a runner's options count before and after its subcommand (`poetry -C dir run`, `hatch -e x run`, `uv --directory d run`);
- after a wrapper or a runner, the words up to its first `--`: the word after `--` is a command word too (`doppler run --any-option v -- sentry-cli`), and the guard matches both readings. It reads the words of a part once, left to right, so the work grows with the number of words, also for many `nice --` pairs;
- a number or a duration after a wrapper (`timeout 10`, `chrt 5`), the mask of `taskset`, the lock file of `flock`, and the user of `su` before `-c` (`su -l bob -c ...`).

The command word is then compared without its folder (`/usr/local/bin/sentry-cli`). A scoped package keeps its scope and loses its version (`@sentry/cli@2` is `@sentry/cli`). A vendor name that is only an argument does not match: `echo jira` and `ps aux | grep jira` run. A wrapper or a runner that is not in this list is not seen: its own name is the command word (`foo-runner sentry-cli` runs).

