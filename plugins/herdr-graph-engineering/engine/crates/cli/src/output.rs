//! Lines on stdout and stderr, written as raw bytes.
//!
//! A script prints paths as the bytes it was given, so the ports do too. A closed stdout or stderr
//! (a reader that went away) is no error of the command: the line is dropped, as a bash `printf`
//! into a closed pipe drops it, and the exit code stays the command's own.

use std::io::{self, Write};

/// Writes `text` and a newline to stdout.
pub(crate) fn line(text: &[u8]) {
    let mut stdout = io::stdout().lock();
    // A failed write is dropped on purpose: see the module documentation.
    let _ = stdout
        .write_all(text)
        .and_then(|()| stdout.write_all(b"\n"))
        .and_then(|()| stdout.flush());
}

/// Writes `text` and a newline to stderr.
pub(crate) fn error_line(text: &[u8]) {
    let mut stderr = io::stderr().lock();
    // A failed write is dropped on purpose: see the module documentation.
    let _ = stderr
        .write_all(text)
        .and_then(|()| stderr.write_all(b"\n"));
}
