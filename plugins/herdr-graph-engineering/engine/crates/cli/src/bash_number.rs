//! Whole numbers as bash arithmetic reads them.
//!
//! The scripts check a number with `case "$n" in *[!0-9]*)` and then use it in `$(( ))`, where a
//! leading `0` means octal (`010` is 8) and the value is a signed 64-bit integer that wraps
//! (`18446744073709551615` is -1). The ports read the same text the same way.

/// Reads `digits` (ASCII digits only, already checked by the caller) as bash arithmetic does.
///
/// The value wraps in `i64`, as bash's `intmax_t` arithmetic does: a number of 2^63 or more can
/// come out zero or negative. Returns `None` only where bash fails with "value too great for
/// base": an `8` or `9` after a leading `0`.
pub(crate) fn parse(digits: &[u8]) -> Option<i64> {
    let (radix, body) = match digits {
        [b'0', rest @ ..] if !rest.is_empty() => (8, rest),
        _ => (10, digits),
    };
    body.iter().try_fold(0_i64, |value, &byte| {
        let digit = i64::from(byte.checked_sub(b'0')?);
        if digit >= radix {
            return None;
        }
        Some(value.wrapping_mul(radix).wrapping_add(digit))
    })
}

#[cfg(test)]
mod tests {
    use super::parse;

    #[test]
    fn decimal() {
        assert_eq!(parse(b"0"), Some(0), "a lone zero is decimal zero");
        assert_eq!(parse(b"7"), Some(7), "one digit");
        assert_eq!(parse(b"120"), Some(120), "several digits");
    }

    #[test]
    fn leading_zero_is_octal() {
        assert_eq!(parse(b"010"), Some(8), "bash reads 010 as octal 8");
        assert_eq!(parse(b"00"), Some(0), "00 is octal zero");
        assert_eq!(parse(b"08"), None, "bash refuses 08");
    }

    #[test]
    fn large_values_wrap_as_in_bash() {
        assert_eq!(
            parse(b"18446744073709551615"),
            Some(-1),
            "2^64 - 1 wraps to -1"
        );
        assert_eq!(
            parse(b"18446744073709551617"),
            Some(1),
            "2^64 + 1 wraps to 1"
        );
        assert_eq!(
            parse(b"9223372036854775808"),
            Some(i64::MIN),
            "2^63 wraps to the smallest i64"
        );
        assert_eq!(parse(b"09"), None, "bash refuses 09");
    }
}
