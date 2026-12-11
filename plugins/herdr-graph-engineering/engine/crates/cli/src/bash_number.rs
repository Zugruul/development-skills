//! Whole numbers as bash arithmetic reads them.
//!
//! The scripts check a number with `case "$n" in *[!0-9]*)` and then use it in `$(( ))`, where a
//! leading `0` means octal: `010` is 8. The ports read the same text the same way.

/// Reads `digits` (ASCII digits only, already checked by the caller) as bash arithmetic does.
///
/// Returns `None` when bash would refuse the number: an `8` or `9` after a leading `0`
/// ("value too great for base"), or a value past `u64`.
pub(crate) fn parse(digits: &[u8]) -> Option<u64> {
    let (radix, body) = match digits {
        [b'0', rest @ ..] if !rest.is_empty() => (8, rest),
        _ => (10, digits),
    };
    body.iter().try_fold(0_u64, |value, &byte| {
        let digit = u64::from(byte.checked_sub(b'0')?);
        if digit >= radix {
            return None;
        }
        value.checked_mul(radix)?.checked_add(digit)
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
