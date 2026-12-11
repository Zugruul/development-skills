//! Lines on stdout and stderr, written as raw bytes.
//!
//! A script prints paths as the bytes it was given, so the ports do too. In a script, SIGPIPE has
//! its default action: a `printf` into a stdout whose reader went away kills the shell, and its
//! caller reads exit 141 (128 + SIGPIPE). The Rust runtime ignores SIGPIPE, so the write fails
//! with `BrokenPipe` instead; `line` then ends the process with exit 141, the same `$?` for a
//! shell caller, and no unsafe code is needed to restore the signal.

use std::io::{self, ErrorKind, Write};
use std::process;

/// The exit code of a shell that SIGPIPE killed: 128 + 13.
const SIGPIPE_EXIT: i32 = 141;

/// Writes `text` and a newline to stdout.
///
/// When the reader of stdout went away, ends the process with exit 141, as bash ends; any other
/// failed write is dropped.
pub(crate) fn line(text: &[u8]) {
    let mut stdout = io::stdout().lock();
    let written = stdout
        .write_all(text)
        .and_then(|()| stdout.write_all(b"\n"))
        .and_then(|()| stdout.flush());
    if written.is_err_and(|error| error.kind() == ErrorKind::BrokenPipe) {
        process::exit(SIGPIPE_EXIT);
    }
}

/// Writes `text` and a newline to stderr.
///
/// A failed write is dropped, and the exit code stays the command's own. bash differs here: an
/// `echo ... >&2` into a closed stderr pipe also gets SIGPIPE and ends the script with exit 141.
/// The ports write to stderr only the usage lines before exit 2, and a caller that closes stderr
/// reads none of them.
pub(crate) fn error_line(text: &[u8]) {
    let mut stderr = io::stderr().lock();
    // A failed write is dropped on purpose: see the documentation above.
    let _ = stderr
        .write_all(text)
        .and_then(|()| stderr.write_all(b"\n"));
}
