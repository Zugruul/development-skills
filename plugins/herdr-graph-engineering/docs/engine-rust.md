# The Rust engine

Purpose: the move of the engine's scripts to one Rust binary, `herdr-graph`. This page covers how to build it, how to switch to it, the fallback, the compatibility contract, the code style and the decisions taken so far.

Back to the [quick start](../README.md). All reference pages: [index](README.md).

## State

The move is at its first step (plan revision 3):

- The binary is built from source on your computer. No prebuilt binary is downloaded.
- One command is ported: `wait` (`scripts/wait.sh`).
- The bash engine is the default. Every script keeps its name, its path and its bash body.
- Every other script runs its bash body in both modes: the tick, the hooks, the views, the lane writes and Herdr's lists. A change on main to one of them needs no port. A port is needed only when main changes `wait.sh`, how its callers (`engine.sh` `verify_wait`, `fetch.sh`) call it, or a file that the binary reads.

Without a Rust toolchain, nothing changes: every script runs its bash body.

## Build

```bash
bash plugins/herdr-graph-engineering/scripts/engine-preflight.sh check     # the toolchain and the binary
bash plugins/herdr-graph-engineering/scripts/engine-preflight.sh install   # rustup and the pinned toolchain, into your home
bash plugins/herdr-graph-engineering/scripts/engine-preflight.sh build     # engine/target/release/herdr-graph
```

| Command | What it does | Exit codes |
| --- | --- | --- |
| `check` | Prints one line each for rustup, the pinned toolchain, cargo, clippy, rustfmt, the binary (`fresh`, or `stale` when a source file is newer) and the switch. | 0: ready. 3: toolchain missing; the line `PREFLIGHT NEEDS rust: <command>` names the fix. |
| `install` | Installs rustup into `${CARGO_HOME:-~/.cargo}` when it is missing: the official installer over https, `--no-modify-path`, no sudo. Then installs the toolchain of `engine/rust-toolchain.toml` with clippy and rustfmt. Ends with `check`. | 0, 1 (an install failed), 3 |
| `build [--jobs N]` | `cargo build --release --locked` with the pinned toolchain. N jobs: `--jobs`, else `CARGO_BUILD_JOBS`, else 4. Prints `BUILT <binary>`. | 0, 1 (`FAILED engine build`), 3 (no toolchain) |
| `path` | Prints the binary the scripts would run. | 0, 1 (none) |

Without rustup, a `cargo`, `rustc`, clippy and rustfmt on `PATH` count when `rustc` is the pinned version.

Targets: any Linux (WSL included) or macOS computer where the pinned toolchain runs, built natively. CI builds Linux x86_64 and macOS. Native Windows is not supported, as for the bash engine.

## Switch and fallback

`scripts/src/bin.sh` decides. A ported script starts with this line, above its bash body:

```bash
. "$(dirname "${BASH_SOURCE[0]}")/src/bin.sh" && bin_exec wait "$@"
```

| Variable | Value | Effect |
| --- | --- | --- |
| `HERDR_GRAPH_ENGINE` | unset, empty or `bash` | The bash body. This is the default. |
| | `auto` | The binary when it resolves and runs, else the bash body. No message when no binary resolves. A binary that cannot run (a wrong architecture, a truncated file, a `noexec` mount) leaves only the exec error line of bash on stderr. |
| | `rust` | The binary. Without one: one line on stderr and exit 127. A binary that cannot run: one line on stderr and exit 126. CI uses it to prove each port. |
| | another value | The bash body, with one line on stderr. |
| `HERDR_GRAPH_ENGINE_BASH` | command names, such as `lane wait` | These commands always run their bash body: the way back for one command. |
| `HERDR_GRAPH_BIN` | a path | The binary to run. Else `engine/target/release/herdr-graph` of this plugin copy. |
| `HERDR_GRAPH_SIGPIPE` | `default` or `ignore` | Set by `bin.sh` for the binary, never by a caller (a caller's value is replaced): how the caller left SIGPIPE. See "Compatibility contract". |

A command that the binary does not port always runs its bash body. The binary runs with `exec`: the same pid, stdin, stdout, stderr and exit code as the script.

A stale binary still runs. `engine-preflight.sh check` shows `stale`; run `build` after an update.

### Which copy finds the binary

The switch reaches a script only through its environment. The engine loop gets the environment of the shell that starts it. A lane agent gets the environment of its Herdr pane, so it usually runs the bash body. Both bodies give the same result.

The engine loop and the hooks run the installed plugin copy (README, "One copy runs"). `engine/target/` is not in git, so a new installed copy has no binary. Each plugin update makes a new copy folder. So:

- With `auto` and no `HERDR_GRAPH_BIN`, the installed copy runs the bash body until you run `engine-preflight.sh build` in that copy. Nothing fails.
- With `rust` and no binary in the copy that runs, each ported call fails with exit 127. The engine calls `wait.sh` with its output sent to `/dev/null` (`verify_wait` in `engine.sh`, and `fetch.sh`), so you see only that the agent's verify file did not come, at once and not after `HERDR_GRAPH_VERIFY_WAIT` seconds. Use `rust` only where a binary resolves: CI, the test suite, or with `HERDR_GRAPH_BIN`.
- To run one binary in every copy, set `HERDR_GRAPH_BIN` to an absolute path outside the plugin folders, and copy the build there after each `build`.

## Tests on the binary

```bash
bash plugins/herdr-graph-engineering/scripts/engine-preflight.sh build
HERDR_GRAPH_TEST_ENGINE=rust bash plugins/herdr-graph-engineering/tests/run-tests.sh
```

- `HERDR_GRAPH_TEST_ENGINE=rust` runs the whole suite with `HERDR_GRAPH_ENGINE=rust`. The suite never builds the binary: without one, it stops at once.
- `HERDR_GRAPH_TEST_ENGINE=bash` (the default) runs every bash body, whatever your own `HERDR_GRAPH_ENGINE` says.
- `section-engineparity.sh` runs each ported command through its bash body and through the binary on the same input. Stdout, stderr and the exit code must be byte-equal. It also plays one story of epics, lanes, ticks, a resumed agent and list passes in each mode, and compares the files and the calls to the stub Herdr. Only clock values are masked. Without a binary, it prints `SKIP` and checks only that `auto` falls back to bash.
- `section-bin.sh` tests the switch with a fake binary. `section-enginepreflight.sh` tests the preflight with stub tools.

In CI, the `engine` job runs `cargo fmt --check`, `cargo clippy -D warnings`, `cargo doc`, `cargo test` and the release build on Linux. The `herdr-graph-tests-rust` jobs then run the whole suite on that binary. The `engine-macos` job runs clippy, the tests and the release build on macOS, and the engine sections on that binary with bash 3.2. No Linux job waits for it.

Sections that run the same in both modes: a section that sources `scripts/src/*.sh` tests bash functions, and a section that calls a script with `env -i` or its own environment drops the switch. Both run bash bodies in both modes. This is correct: only a ported command changes.

## Compatibility contract

Each port keeps, byte for byte:

1. Every script path and name, every subcommand and flag, and the argument errors.
2. Every output line that agents or scripts read, on the same stream (stdout or stderr).
3. Every exit code. A panic is a bug: the binary aborts (status 134). `HERDR_GRAPH_ENGINE=bash` is the way back.
4. The `HERDR_GRAPH_*` variables: names, defaults, empty against unset.
5. Every file the engine writes: lane YAML, JSON state, `view.json`, `events.jsonl`, reports, caches, locks.
6. The calls to git, gh, herdr and agent CLIs: the same arguments, in the same order.
7. Mixed running: bash and Rust processes share files and locks at any time.
8. bash 3.2 for `bin.sh` and every shim.
9. The three clients: no hook or client file changes.

Known differences of the `wait` port, each on input that no caller gives:

- `--timeout 08` or `--every 09` (a leading zero, then 8 or 9): bash prints an arithmetic error with its script path and line number on stderr. The port prints no such line. Stdout, the exit code and the timing are equal: with `--timeout 08`, one look, then `DONE` (exit 0) or no stdout and exit 1; with `--every 09`, one look, then `DONE` or the `TIMEOUT` line at once (exit 124).
- `--every 00`, or an `--every` that wraps to below zero: bash looks again at once, in a busy loop. The port pauses 50 ms.
- A closed stderr pipe with a usage error, SIGPIPE at its default action: bash dies of SIGPIPE (exit 141). The port exits 2.
- A closed stdout, SIGPIPE ignored by the caller: bash prints `<script>: line <n>: printf: write error: Broken pipe` on stderr. The port prints `herdr-graph: printf: write error: Broken pipe`. The exit code is equal.
- A `--contains` file that cannot be read, under a translated locale: GNU grep can print its error text in that language (`setlocale`). The port prints the C text, such as `Permission denied`. The exit code and stdout are equal.
- A closed stdout or stderr file descriptor (`>&-`, `2>&-`): the Rust runtime opens `/dev/null` on a closed fd 0, 1 or 2 when it starts. bash writes to the closed fd and prints `<script>: line <n>: printf: write error: Bad file descriptor` for stdout. The port prints no such line. The exit code is equal.

A closed stdout (the reader of the output went away) gives the exit code of bash. The shell does what the caller left SIGPIPE to do. At its default action, SIGPIPE kills the script: exit 141. When the caller ignored it (a parent that set SIGPIPE to ignored before the start, such as the macOS CI runner), bash cannot trap it, the write fails, and the script goes on to its own exit code (0 after `DONE`, 124 after `TIMEOUT`). The Rust runtime ignores SIGPIPE in both cases. So `bin.sh` tries a trap on SIGPIPE before the `exec`: the trap takes only when SIGPIPE was not ignored. `bin.sh` then passes `HERDR_GRAPH_SIGPIPE=default` or `ignore` to the binary, which does the same as bash. The binary run without `bin.sh` acts as `default`.

Numbers of 2^63 or more wrap as in bash arithmetic (`18446744073709551615` is -1): a limit of zero or below gives the `TIMEOUT` line after the first look, in bash and in the port.

A `--contains` file that cannot be read (no read permission) holds nothing. At each look, bash's `grep` prints `grep: PATH: <reason>` on stderr, with the system's error text, and so does the port.

## Code style

Rust code follows the [Google Rust style guide](https://google.github.io/styleguide/rustguide.html):

- `engine/rustfmt.toml`: `max_width = 100`, edition 2024. The guide's `format_macro_matchers`, `imports_granularity = "Module"` and `hex_literal_case = "Lower"` need nightly rustfmt. The engine keeps one stable toolchain, so these are written by hand and the review checks them.
- `[workspace.lints]` in `engine/Cargo.toml`: the guide's rules as rust, clippy and rustdoc lints. CI runs clippy with `-D warnings`. To lift a lint, use `#[expect(lint, reason = "...")]` on the smallest item. A bare `#[allow]` fails.
- `engine/clippy.toml`: no `catch_unwind`, no poisoned mutex, no `Rc` or `Arc` without a reason.
- Every item has documentation. Errors and panics are documented. `unwrap` is denied outside tests.
- Rust names have no abbreviations. The outside names (commands, flags, variables, files) stay as they are: they are the contract.

## Unsafe code

The engine has no unsafe code:

- `unsafe_code = "forbid"` is a workspace lint, and each crate root has `#![forbid(unsafe_code)]`.
- CI and `section-bin.sh` fail on the word `unsafe` in any engine source line that is not a comment.
- An exception needs its own crate (`engine/crates/sys`), a written reason, a test, a Miri run where Miri can run it, and the user's approval.
- Where unsafe code is usual, a safe way is used. Example: the `wait` port checks a pid with the system's `kill -0` command, not with `kill(2)`.

## Decisions

| Decision | Why |
| --- | --- |
| Toolchain 1.99.0, pinned in `engine/rust-toolchain.toml`; MSRV 1.85 | Edition 2024 needs 1.85. One pinned release gives the same lints everywhere. |
| No dependencies yet | `wait` needs only std. The plan's dependencies (serde, serde_json, a YAML parser, rustix, signal-hook) come with the step that needs them, together with `cargo deny` and the unsafe audit of their code. |
| One crate (`crates/cli`) | The plan's other crates (core, ext, view, engine, datarules) come with the steps that fill them. |
| Build from source, no download | A prebuilt binary needs a release workflow and committed checksums, a step of its own. Until then: `engine-preflight.sh build`, else bash. |
| `bash` is the default; `auto` is quiet; `rust` is strict | The user asked for no change by default. `auto` never adds stderr lines that a caller could read. `rust` proves that the binary ran. |
| `panic = "abort"` | The guide forbids `catch_unwind`. A crash is a bug, and the switch is the way back. |
| `wait` is the first port | It is a pure leaf: no jq, yq, git or herdr, and every lane agent calls it. It proves the switch, the parity check and CI before the core library moves. |

The next step of the plan ports the core library and the leaf commands `check.sh`, `events.sh` and `report.sh`, and adds the golden checks for lane YAML and JSON output.
