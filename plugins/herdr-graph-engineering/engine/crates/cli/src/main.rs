//! `herdr-graph`: the Rust engine of herdr-graph-engineering.
//!
//! Each subcommand is the port of one script in `scripts/`, named as the script without `.sh`.
//! The script's `src/bin.sh` line runs the binary in place of its bash body when
//! `HERDR_GRAPH_ENGINE` is `auto` or `rust`. The bash body is the reference: a port keeps the
//! script's arguments, output lines, files and exit codes byte for byte
//! (`docs/engine-rust.md`, "Compatibility contract").
#![forbid(unsafe_code)]

mod bash_number;
mod commands;
mod output;
mod wait;

use std::env;
use std::process::ExitCode;

/// Runs the command that the first argument names.
fn main() -> ExitCode {
    let arguments: Vec<_> = env::args_os().skip(1).collect();
    commands::run(&arguments)
}
