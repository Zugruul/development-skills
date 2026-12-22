//! Lines on stdout and stderr, written as raw bytes.
//!
//! A script prints paths as the bytes it was given, so the ports do too.
//!
//! A `printf` of a script into a stdout whose reader went away meets SIGPIPE, and the shell does
//! what the caller left SIGPIPE to do:
//!
//! - At its default action, SIGPIPE kills the shell, and its caller reads exit 141 (128 + SIGPIPE).
//! - Ignored by the caller (a parent such as the macOS CI runner), it stays ignored: bash cannot trap a signal that
//!   was ignored when it started. The `printf` fails with a write error line on stderr, and the
//!   script goes on to its own exit code.
//!
//! The Rust runtime ignores SIGPIPE in both cases, so a write fails with `BrokenPipe` instead.
//! `src/bin.sh` tells the binary which case holds in `HERDR_GRAPH_SIGPIPE`, and `line` does the
//! same as the shell. No unsafe code is needed to read or restore the signal.

use std::env;
use std::ffi::OsStr;
use std::io::{self, ErrorKind, Write};
use std::process;

/// The exit code of a shell that SIGPIPE killed: 128 + 13.
const SIGPIPE_EXIT: i32 = 141;

/// The variable in which `src/bin.sh` says how the caller left SIGPIPE: `default` or `ignore`.
const SIGPIPE_VARIABLE: &str = "HERDR_GRAPH_SIGPIPE";

/// The line on stderr when a write meets a closed stdout and SIGPIPE is ignored. bash prints
/// `<script>: line <n>: printf: write error: Broken pipe` here; the port has no script path and
/// line number (`docs/engine-rust.md`, "Known differences").
const WRITE_ERROR: &[u8] = b"herdr-graph: printf: write error: Broken pipe";

/// What a write into a stdout whose reader went away does.
#[derive(Debug, PartialEq, Eq)]
enum BrokenPipe {
    /// End the process with exit 141, as SIGPIPE at its default action ends a shell.
    Exit,
    /// Print the write error line and go on, as a shell does when the caller ignored SIGPIPE.
    GoOn,
}

/// Reads the value of `HERDR_GRAPH_SIGPIPE`: only `ignore` means the caller ignored SIGPIPE. Any
/// other value, or none (the binary run without `src/bin.sh`), means the default action.
fn broken_pipe(value: Option<&OsStr>) -> BrokenPipe {
    if value == Some(OsStr::new("ignore")) {
        BrokenPipe::GoOn
    } else {
        BrokenPipe::Exit
    }
}

/// Writes `text` and a newline to stdout.
///
/// When the reader of stdout went away, does what the caller's SIGPIPE does to a shell (see the
/// module documentation); any other failed write is dropped.
pub(crate) fn line(text: &[u8]) {
    let mut stdout = io::stdout().lock();
    let written = stdout
        .write_all(text)
        .and_then(|()| stdout.write_all(b"\n"))
        .and_then(|()| stdout.flush());
    if written.is_err_and(|error| error.kind() == ErrorKind::BrokenPipe) {
        match broken_pipe(env::var_os(SIGPIPE_VARIABLE).as_deref()) {
            BrokenPipe::Exit => process::exit(SIGPIPE_EXIT),
            BrokenPipe::GoOn => error_line(WRITE_ERROR),
        }
    }
}

/// Writes `text` and a newline to stderr.
///
/// A failed write is dropped, and the exit code stays the command's own. bash differs here when
/// SIGPIPE is at its default action: an `echo ... >&2` into a closed stderr pipe also gets SIGPIPE
/// and ends the script with exit 141. The ports write to stderr the usage lines before exit 2, the
/// write error line above, and grep's error line of `wait` for a `--contains` file it cannot read.
/// A caller that closes stderr reads none of them. A failed write of the grep line keeps bash's
/// exit code too: in bash, the `grep` child gets the SIGPIPE, not the script.
pub(crate) fn error_line(text: &[u8]) {
    let mut stderr = io::stderr().lock();
    // A failed write is dropped on purpose: see the documentation above.
    let _ = stderr
        .write_all(text)
        .and_then(|()| stderr.write_all(b"\n"));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_ignore_goes_on_after_a_broken_pipe() {
        assert_eq!(broken_pipe(Some(OsStr::new("ignore"))), BrokenPipe::GoOn);
        assert_eq!(broken_pipe(Some(OsStr::new("default"))), BrokenPipe::Exit);
        assert_eq!(broken_pipe(Some(OsStr::new(""))), BrokenPipe::Exit);
        assert_eq!(broken_pipe(Some(OsStr::new("IGNORE"))), BrokenPipe::Exit);
        assert_eq!(broken_pipe(None), BrokenPipe::Exit);
    }
}
