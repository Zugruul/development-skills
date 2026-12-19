//! `wait`: the port of `scripts/wait.sh`, the one safe wait of a lane agent.
//!
//! It waits on a pid or a file, always with a time limit, and never searches process command
//! lines. Arguments, output lines and exit codes are the script's: `DONE <what>` and exit 0 when
//! the condition holds, a `TIMEOUT wait.sh: ...` line and exit 124 at the limit, the usage line on
//! stderr and exit 2 for bad arguments.

use std::ffi::{OsStr, OsString};
use std::fs;
use std::io;
use std::os::unix::ffi::OsStrExt;
use std::path::Path;
use std::process::{Command, ExitCode, Stdio};
use std::thread;
use std::time::{Duration, Instant};

use crate::bash_number;
use crate::output;

/// The usage line of `wait.sh`, word for word.
const USAGE: &[u8] = b"usage: wait.sh --timeout S (--pid PID | --file PATH [--contains TEXT] | --gone PATH) [--every S]";

/// The line `wait.sh` prints before the usage line when `--timeout` is missing or not a number.
const TIMEOUT_REQUIRED: &[u8] =
    b"wait.sh: --timeout S (whole seconds) is required: every wait ends";

/// The shortest pause between two looks. `--every 00` passes the script's check and makes bash
/// look again at once (`sleep 0`), and an `--every` that wraps to below zero makes its `sleep` fail
/// at once; the port pauses this long instead of spinning a core.
const MINIMUM_PAUSE: Duration = Duration::from_millis(50);

/// What one wait looks for, in the order of precedence of the script.
#[derive(Debug, PartialEq, Eq)]
enum Condition {
    /// `--pid PID`: until the process no longer runs (`kill -0` fails).
    ProcessEnds(OsString),
    /// `--gone PATH`: until the path no longer exists.
    PathGone(OsString),
    /// `--file PATH --contains TEXT`: until the regular file holds the text.
    FileHolds {
        /// The file to read.
        path: OsString,
        /// The fixed text, as `grep -F` reads it (a newline separates alternatives).
        text: OsString,
    },
    /// `--file PATH`: until the path exists.
    PathExists(OsString),
}

/// One parsed `wait` call.
#[derive(Debug, PartialEq, Eq)]
struct Request {
    /// The `--timeout` text as given; the messages repeat it as given.
    limit_text: OsString,
    /// The limit in whole seconds, as bash arithmetic reads it (`bash_number`): it may be zero or
    /// below. `None` when bash cannot read it (`08`): bash then never sets its end, and `set -u`
    /// stops the script with exit 1 after the first look.
    limit: Option<i64>,
    /// The pause between two looks in whole seconds, as bash arithmetic reads it. `None` when bash
    /// cannot read it (`09`): the arithmetic error leaves bash's loop after the first look, and the
    /// `TIMEOUT` line follows at once.
    every: Option<i64>,
    /// What to wait for.
    condition: Condition,
}

/// Why the arguments were refused.
#[derive(Debug, PartialEq, Eq)]
enum Refusal {
    /// The usage line alone.
    Usage,
    /// The `--timeout` line, then the usage line.
    TimeoutRequired,
}

/// Runs `wait` with the script's arguments and returns its exit code.
pub(crate) fn run(arguments: &[OsString]) -> ExitCode {
    let request = match parse(arguments) {
        Ok(request) => request,
        Err(refusal) => {
            if refusal == Refusal::TimeoutRequired {
                output::error_line(TIMEOUT_REQUIRED);
            }
            output::error_line(USAGE);
            return ExitCode::from(2);
        }
    };
    let start = Instant::now();
    loop {
        if is_met(&request.condition) {
            let mut text = b"DONE ".to_vec();
            text.extend_from_slice(&describe(&request.condition));
            output::line(&text);
            return ExitCode::SUCCESS;
        }
        let Some(limit) = request.limit else {
            return ExitCode::from(1);
        };
        let elapsed = i64::try_from(start.elapsed().as_secs()).unwrap_or(i64::MAX);
        if elapsed >= limit {
            break;
        }
        let Some(every) = request.every else {
            break;
        };
        // elapsed is not negative and below limit, so left is one second or more.
        let left = limit - elapsed;
        let pause = u64::try_from(every.min(left))
            .ok()
            .filter(|&seconds| seconds > 0)
            .map_or(MINIMUM_PAUSE, Duration::from_secs);
        thread::sleep(pause);
    }
    output::line(&timeout_line(&request));
    ExitCode::from(124)
}

/// Parses the arguments as the script does: flag and value pairs, the last value of a flag wins,
/// then the checks in the script's order.
fn parse(arguments: &[OsString]) -> Result<Request, Refusal> {
    let mut limit = OsString::new();
    let mut every = OsString::from("2");
    let mut pid = OsString::new();
    let mut file = OsString::new();
    let mut text = OsString::new();
    let mut gone = OsString::new();
    for pair in arguments.chunks(2) {
        let [flag, value] = pair else {
            return Err(Refusal::Usage);
        };
        let slot = match flag.as_bytes() {
            b"--timeout" => &mut limit,
            b"--every" => &mut every,
            b"--pid" => &mut pid,
            b"--file" => &mut file,
            b"--contains" => &mut text,
            b"--gone" => &mut gone,
            _ => return Err(Refusal::Usage),
        };
        slot.clone_from(value);
    }
    if !is_digits(&limit) {
        return Err(Refusal::TimeoutRequired);
    }
    if !is_digits(&every) || every.as_bytes() == b"0" {
        return Err(Refusal::Usage);
    }
    if pid.is_empty() && file.is_empty() && gone.is_empty() {
        return Err(Refusal::Usage);
    }
    if !pid.is_empty() && !is_digits(&pid) {
        return Err(Refusal::Usage);
    }
    // bash cannot read 08 or 09 ("value too great for base"), and wraps a number of 2^63 or more:
    // `Request` says what each case does; `run` does the same.
    let limit_seconds = bash_number::parse(limit.as_bytes());
    let every_seconds = bash_number::parse(every.as_bytes());
    let condition = if !pid.is_empty() {
        Condition::ProcessEnds(pid)
    } else if !gone.is_empty() {
        Condition::PathGone(gone)
    } else if !text.is_empty() {
        Condition::FileHolds { path: file, text }
    } else {
        Condition::PathExists(file)
    };
    Ok(Request {
        limit_text: limit,
        limit: limit_seconds,
        every: every_seconds,
        condition,
    })
}

/// Whether `value` is one or more ASCII digits (the script's `"" | *[!0-9]*` refusal, negated).
fn is_digits(value: &OsStr) -> bool {
    !value.is_empty() && value.as_bytes().iter().all(u8::is_ascii_digit)
}

/// Whether the condition holds now.
fn is_met(condition: &Condition) -> bool {
    match condition {
        Condition::ProcessEnds(pid) => !process_runs(pid),
        Condition::PathGone(path) => !Path::new(path).exists(),
        Condition::FileHolds { path, text } => file_holds(Path::new(path), text.as_bytes()),
        Condition::PathExists(path) => Path::new(path).exists(),
    }
}

/// Whether `kill -0 PID` succeeds, as the script's `kill -0` does: a process of another user
/// (permission denied) counts as not running, as it does for bash.
///
/// `kill` is the system's command (std has no safe `kill(2)` and the engine has no unsafe code);
/// one call per look: `kill` from `PATH`, else `/bin/kill`. bash's builtin `kill` needs no new
/// process, so when neither command starts (no `kill` at all, or no free process slot on a busy
/// host), this look counts the process as still running and the next look asks again: the time
/// limit still ends the wait, and a process is never reported as ended without an answer of `kill`.
fn process_runs(pid: &OsStr) -> bool {
    ["kill", "/bin/kill"]
        .iter()
        .find_map(|program| {
            Command::new(program)
                .arg("-0")
                .arg(pid)
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status()
                .ok()
        })
        .is_none_or(|status| status.success())
}

/// Whether the regular file at `path` holds `text` as `grep -qF -- TEXT FILE` finds it.
///
/// `grep -F` reads a newline in the text as a separator of alternatives; any one in any line is
/// a match, and an empty alternative matches any line, so only a file with a line at all. A file
/// that cannot be read holds nothing, and grep says why on stderr at each look: so does this.
fn file_holds(path: &Path, text: &[u8]) -> bool {
    let is_file = fs::metadata(path).is_ok_and(|metadata| metadata.is_file());
    if !is_file {
        return false;
    }
    let content = match fs::read(path) {
        Ok(content) => content,
        Err(error) => {
            output::error_line(&grep_error_line(path.as_os_str(), &error));
            return false;
        }
    };
    text.split(|&byte| byte == b'\n').any(|alternative| {
        if alternative.is_empty() {
            !content.is_empty()
        } else {
            content
                .windows(alternative.len())
                .any(|window| window == alternative)
        }
    })
}

/// The line grep prints on stderr for a file it cannot read: `grep: PATH: TEXT`, with the text of
/// the system's `strerror`, as GNU grep and BSD grep both print it.
fn grep_error_line(path: &OsStr, error: &io::Error) -> Vec<u8> {
    let message = error.to_string();
    let reason = error
        .raw_os_error()
        .and_then(|code| message.strip_suffix(&format!(" (os error {code})")))
        .unwrap_or(&message);
    [b"grep: ", path.as_bytes(), b": ", reason.as_bytes()].concat()
}

/// The `<what>` of the `DONE` line: `pid PID` or `file PATH`.
fn describe(condition: &Condition) -> Vec<u8> {
    let (kind, value): (&[u8], &OsStr) = match condition {
        Condition::ProcessEnds(pid) => (b"pid ", pid),
        Condition::PathGone(path)
        | Condition::PathExists(path)
        | Condition::FileHolds { path, .. } => (b"file ", path),
    };
    [kind, value.as_bytes()].concat()
}

/// The `TIMEOUT wait.sh: ...` line of the script, for each condition.
fn timeout_line(request: &Request) -> Vec<u8> {
    let limit = request.limit_text.as_bytes();
    let parts: Vec<&[u8]> = match &request.condition {
        Condition::ProcessEnds(pid) => {
            vec![
                b"TIMEOUT wait.sh: pid ",
                pid.as_bytes(),
                b" still runs after ",
                limit,
                b" s",
            ]
        }
        Condition::PathGone(path) => {
            vec![
                b"TIMEOUT wait.sh: file ",
                path.as_bytes(),
                b" still there after ",
                limit,
                b" s",
            ]
        }
        Condition::FileHolds { path, text } => vec![
            b"TIMEOUT wait.sh: file ",
            path.as_bytes(),
            b" does not hold \"",
            text.as_bytes(),
            b"\" after ",
            limit,
            b" s",
        ],
        Condition::PathExists(path) => {
            vec![
                b"TIMEOUT wait.sh: file ",
                path.as_bytes(),
                b" not there after ",
                limit,
                b" s",
            ]
        }
    };
    parts.concat()
}

#[cfg(test)]
mod tests {
    use std::ffi::OsString;

    use super::{Condition, Refusal, Request, grep_error_line, parse, timeout_line};

    fn arguments(list: &[&str]) -> Vec<OsString> {
        list.iter().map(OsString::from).collect()
    }

    #[test]
    fn refusals_follow_the_script() {
        assert_eq!(
            parse(&arguments(&[])),
            Err(Refusal::TimeoutRequired),
            "no timeout"
        );
        assert_eq!(
            parse(&arguments(&["--timeout"])),
            Err(Refusal::Usage),
            "a flag without value"
        );
        assert_eq!(
            parse(&arguments(&["--timeout", "5"])),
            Err(Refusal::Usage),
            "nothing to wait on"
        );
        assert_eq!(
            parse(&arguments(&["--timeout", "1.5", "--file", "x"])),
            Err(Refusal::TimeoutRequired),
            "not whole seconds"
        );
        assert_eq!(
            parse(&arguments(&[
                "--timeout",
                "5",
                "--every",
                "0",
                "--file",
                "x"
            ])),
            Err(Refusal::Usage),
            "every 0"
        );
        assert_eq!(
            parse(&arguments(&["--timeout", "5", "--pid", "1a"])),
            Err(Refusal::Usage),
            "a pid that is not a number"
        );
        assert_eq!(
            parse(&arguments(&[
                "--timeout",
                "5",
                "--file",
                "x",
                "--loud",
                "y"
            ])),
            Err(Refusal::Usage),
            "an unknown flag"
        );
    }

    #[test]
    fn precedence_and_last_value() {
        let request = parse(&arguments(&[
            "--timeout",
            "010",
            "--file",
            "a",
            "--gone",
            "b",
            "--file",
            "c",
        ]))
        .expect("valid arguments");
        assert_eq!(
            request,
            Request {
                limit_text: OsString::from("010"),
                limit: Some(8),
                every: Some(2),
                condition: Condition::PathGone(OsString::from("b")),
            },
            "--gone wins over --file, and 010 is octal"
        );
        let request = parse(&arguments(&[
            "--timeout",
            "5",
            "--gone",
            "b",
            "--pid",
            "12",
        ]))
        .expect("valid");
        assert_eq!(
            request.condition,
            Condition::ProcessEnds(OsString::from("12")),
            "--pid wins"
        );
    }

    #[test]
    fn numbers_as_bash_arithmetic_reads_them() {
        let request = parse(&arguments(&[
            "--timeout",
            "08",
            "--every",
            "09",
            "--file",
            "f",
        ]))
        .expect("08 and 09 pass the script's checks");
        assert_eq!(request.limit, None, "bash cannot read 08");
        assert_eq!(request.every, None, "bash cannot read 09");
        let request = parse(&arguments(&[
            "--timeout",
            "18446744073709551615",
            "--every",
            "00",
            "--file",
            "f",
        ]))
        .expect("valid arguments");
        assert_eq!(request.limit, Some(-1), "2^64 - 1 wraps to -1");
        assert_eq!(request.every, Some(0), "00 is octal zero");
    }

    #[test]
    fn timeout_lines() {
        let request = parse(&arguments(&[
            "--timeout",
            "1",
            "--file",
            "f",
            "--contains",
            "ALL PASS",
        ]))
        .expect("valid arguments");
        assert_eq!(
            timeout_line(&request),
            b"TIMEOUT wait.sh: file f does not hold \"ALL PASS\" after 1 s".to_vec(),
            "the --contains line"
        );
    }

    #[test]
    fn grep_error_line_has_no_rust_suffix() {
        let error = std::io::Error::from_raw_os_error(13);
        let reason = error.to_string();
        let reason = reason
            .strip_suffix(" (os error 13)")
            .unwrap_or(&reason)
            .to_owned();
        assert_eq!(
            grep_error_line(std::ffi::OsStr::new("a/f"), &error),
            format!("grep: a/f: {reason}").into_bytes(),
            "grep's own format: no (os error N)"
        );
        let other = std::io::Error::other("no reason code");
        assert_eq!(
            grep_error_line(std::ffi::OsStr::new("f"), &other),
            b"grep: f: no reason code".to_vec(),
            "an error without a code keeps its text"
        );
    }
}
