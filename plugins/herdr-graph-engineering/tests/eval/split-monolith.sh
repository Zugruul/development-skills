#!/usr/bin/env bash
# split-monolith.sh -- cut one reference document into one file per level-2 section, losslessly.
#
# The five large references are split so a task reads the section it needs instead of the whole
# document. The cut is mechanical: every line of the source lands in exactly one section file, in
# source order, with nothing added, removed or reworded. So `cat <out-dir>/*.md` reproduces the
# source byte for byte, which is what --check proves and what content-preserve.sh then measures.
#
# usage:
#   split-monolith.sh <source.md> <out-dir>       write the section files (out-dir must be empty)
#   split-monolith.sh --check <source.md> <out-dir>  exit non-zero unless the files rebuild the source
#   split-monolith.sh --index <source.md> <out-dir>  print the table of contents for those files
#
# <source.md> may be `-`: the original is read from standard input. Once a split lands, the old path
# holds its table of contents instead of the monolith, so the original comes from git:
#   git show origin/main:plugins/herdr-graph-engineering/references/running.md |
#       split-monolith.sh --check - references/running
#
# Names: 00-intro.md holds whatever stands above the first level-2 heading; then NN-<slug>.md in
# source order, the slug taken from the heading. A duplicate slug gains -2, -3, and so on.
#
# --check stays true after the pointers are repointed to the section files: when the rebuild is not
# byte-identical it compares again with every document pointer redacted (redact.awk), so a moved pointer
# passes and any other word fails. content-preserve.sh then proves the same against origin/main.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"

# shellcheck disable=SC2209  # a mode name, not a command
mode=split
case "${1:-}" in
    --check) mode=check; shift ;;
    --index) mode=index; shift ;;
esac

if [ $# -ne 2 ]; then
    printf 'usage: split-monolith.sh [--check|--index] <source.md> <out-dir>\n' >&2
    exit 2
fi
SRC=$1
OUT=$2
src_tmp=""
src_label=$SRC

if [ "$SRC" = "-" ] && [ "$mode" != check ]; then
    printf '- (standard input) is only for --check\n' >&2
    exit 2
fi

if [ "$SRC" = "-" ]; then # the original through a pipe: see the usage above
    src_tmp="$(mktemp)"
    cat >"$src_tmp"
    SRC="$src_tmp"
    OUT="${OUT%/}"
    src_label="$(basename "$(dirname "$OUT")")/$(basename "$OUT").md"
fi

if [ ! -f "$SRC" ]; then
    printf 'not a file: %s\n' "$1" >&2
    exit 2
fi

# mkslug: a heading to a file-name stem, POSIX shell only.
mkslug() {
    printf '%s' "$1" | tr '[:upper:]' '[:lower:]' \
        | sed -e 's/[^a-z0-9][^a-z0-9]*/-/g' -e 's/^-*//' -e 's/-*$//' \
        | cut -c1-42 | sed -e 's/-*$//'
}

if [ "$mode" = check ]; then
    if [ ! -d "$OUT" ]; then
        printf 'no such directory: %s\n' "$OUT" >&2
        exit 2
    fi
    tmp=$(mktemp)
    # shellcheck disable=SC2329  # the EXIT trap calls it
    cleanup() { rm -f "$tmp"; [ -z "$src_tmp" ] || rm -f "$src_tmp"; }
    trap cleanup EXIT
    set -- "$OUT"/*.md
    cat "$@" >"$tmp"
    if cmp -s "$tmp" "$SRC"; then
        printf 'rebuild: %s files -> %s identical (%s bytes)\n' \
            "$#" "$src_label" "$(wc -c <"$SRC" | tr -d ' ')"
        exit 0
    fi
    # not byte-identical: allow the one expected difference, a pointer that now names its section file
    awk -f "$HERE/redact.awk" "$SRC" >"$tmp.a"
    awk -f "$HERE/redact.awk" "$tmp" >"$tmp.b"
    if cmp -s "$tmp.a" "$tmp.b"; then
        printf 'rebuild: %s files -> %s identical but for %s pointer line(s) (%s bytes)\n' \
            "$#" "$src_label" \
            "$(diff "$SRC" "$tmp" | sed -n '/^</p' | wc -l | tr -d ' ')" \
            "$(wc -c <"$SRC" | tr -d ' ')"
        exit 0
    fi
    printf 'rebuild: %s does NOT rebuild %s\n' "$OUT" "$src_label" >&2
    diff "$SRC" "$tmp" | head -20 >&2 || true
    exit 1
fi

if [ "$mode" = index ]; then
    stem=$(basename "$SRC" .md)
    bt=$(printf '\140')   # a backtick, written as an octal escape so the shell leaves it alone
    old="$bt$stem.md$bt"
    printf '# %s, in sections\n\n' "$stem"
    printf 'The whole of the old %s, cut one file per level-2 section so a task reads only the\n' "$old"
    printf 'section it needs. Nothing was reworded: reading every file below in name order rebuilds the\n'
    printf 'document, with each pointer naming the section file that holds its text now. Read the row that\n'
    printf 'matches your task, then open that file.\n\n'
    printf '| Section | What it opens with, and its sub-headings | File |\n| --- | --- | --- |\n'
    for f in "$OUT"/*.md; do
        awk -v f="$(basename "$f")" '
        function esc(s) { gsub(/\|/, "\\|", s); return s }
        function clip(s, n) {
            if (n == 0) n = 150
            if (length(s) <= n) return s
            t = substr(s, 1, n); sub(/ [^ ]*$/, "", t); return t " ..."
        }
        BEGIN { fence = 0 }
        /^```/ { fence = !fence }
        /^(#+) / && !fence {
            lvl = length($1)
            if (h == "") { h = $0; sub(/^#+ +/, "", h) }
            else if (lvl == 3) {
                s = substr($0, 5)
                subs = (subs == "" ? clip(s, 60) : subs "; " clip(s, 60))
            }
            next
        }
        !fence && open == "" && NF > 0 && $0 !~ /^<!--/ && $0 !~ /^\|/ { open = clip($0) }
        END {
            if (h == "") h = "intro"
            cell = esc(open)
            if (subs != "") cell = cell " — also: " esc(subs)
            printf "| %s | %s | [%s](%s) |\n", esc(h), cell, f, f
        }' "$f"
    done
    exit 0
fi

if [ -d "$OUT" ] && [ -n "$(ls -A "$OUT" 2>/dev/null)" ]; then
    printf 'refusing to write into a non-empty directory: %s\n' "$OUT" >&2
    exit 1
fi
mkdir -p "$OUT"

awk -v out="$OUT" '
function slug(s) {
    gsub(/[^A-Za-z0-9]+/, "-", s)
    sub(/^-+/, "", s); sub(/-+$/, "", s)
    return substr(tolower(s), 1, 42)
}
BEGIN { n = 0; fence = 0; file = out "/00-intro.md"; wrote_intro = 0 }
/^```/ { fence = !fence }
/^## / && !fence {
    n++
    t = $0; sub(/^## +/, "", t)
    s = slug(t)
    base = s; k = 2
    while (("@" used_base) ~ ("@" base "@")) { base = s "-" k; k++ }
    used_base = used_base base "@"
    file = sprintf("%s/%02d-%s.md", out, n, base)
    print > file
    next
}
{
    if (n == 0) { wrote_intro = 1 }
    print > file
}
END {
    if (n == 0) { printf "no level-2 heading in the source\n" > "/dev/stderr"; exit 1 }
    if (!wrote_intro) { system("rm -f \"" out "/00-intro.md\"") }
    printf "%d section files in %s\n", n, out
}
' "$SRC"
