//! The command table: which subcommand runs which port, and the binary's own commands.

use std::ffi::OsString;
use std::os::unix::ffi::OsStrExt;
use std::process::ExitCode;

use crate::output;
use crate::wait;

/// The entry point of one ported command: its arguments (the script's), its exit code.
type Command = fn(&[OsString]) -> ExitCode;

/// The ported commands, in the order `herdr-graph commands` prints them. `BIN_PORTED` in
/// `scripts/src/bin.sh` lists the same names (`tests/section-bin.sh` checks both).
const PORTED: &[(&str, Command)] = &[("wait", wait::run)];

/// The usage line of the binary itself.
const USAGE: &[u8] =
    b"usage: herdr-graph COMMAND [ARGUMENTS...]   (herdr-graph commands lists them)";

/// Runs the command that `arguments[0]` names with the rest of `arguments`.
///
/// `version` prints the binary's version, `commands` the ported commands, one per line. An unknown
/// or missing command prints one line on stderr and exits 2, as a script's usage error does.
pub(crate) fn run(arguments: &[OsString]) -> ExitCode {
    let Some((name, rest)) = arguments.split_first() else {
        output::error_line(USAGE);
        return ExitCode::from(2);
    };
    if let Some((_, command)) = PORTED
        .iter()
        .find(|(ported, _)| name.as_bytes() == ported.as_bytes())
    {
        return command(rest);
    }
    match name.as_bytes() {
        b"version" => {
            output::line(concat!("herdr-graph ", env!("CARGO_PKG_VERSION")).as_bytes());
            ExitCode::SUCCESS
        }
        b"commands" => {
            for (ported, _) in PORTED {
                output::line(ported.as_bytes());
            }
            ExitCode::SUCCESS
        }
        unknown => {
            let mut text = b"herdr-graph: unknown command ".to_vec();
            text.extend_from_slice(unknown);
            output::error_line(&text);
            output::error_line(USAGE);
            ExitCode::from(2)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::PORTED;

    #[test]
    fn ported_names_are_unique_and_lower_case() {
        let mut names: Vec<&str> = PORTED.iter().map(|(name, _)| *name).collect();
        names.sort_unstable();
        names.dedup();
        assert_eq!(names.len(), PORTED.len(), "a command is listed twice");
        for name in names {
            assert!(
                name.bytes()
                    .all(|byte| byte.is_ascii_lowercase() || byte == b'-'),
                "{name} is not a script name"
            );
        }
    }
}
