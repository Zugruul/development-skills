#!/usr/bin/env bash
# tests/eval/content-preserve.sh -- prove a split lost no content line.
#
#   content-preserve.sh [PLUGIN-DIR] <source.md>
#   BASELINE=<plugin-dir-of-origin/main> ... to compare against an exported tree instead of git
#
# For one of the monoliths (data-rules.md, running.md, monitor.md, view-contract.md, closing.md):
# read the ORIGINAL from git (origin/main), or from BASELINE when that is set (a `git archive` export,
# which is how a tree outside the repository is measured), and the REPLACEMENT set from
# references/<stem>/ (the new per-section files). Every heading line and every substantive content line
# of the original must appear, whitespace-normalized, in the replacement set. ZERO missing lines
# allowed; a rewrite that drops or rewords a line is reported.
#
# One difference is expected and allowed: a pointer's target. A line whose only change is where its
# pointers point (redact.awk takes the targets out on both sides) counts as present and is printed as
# POINTER-ONLY for review. Any other word still has to match exactly.
#
# Before the split there is no references/<stem>/ folder: then the tool compares the original against
# itself (a sanity run that proves the checker works) and says NOT-SPLIT-YET.
#
# Read-only. bash 3.2 safe. Not run by run-tests.sh. Exit 0 lossless, 1 missing lines.
set -eu
PLUGIN="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${2:?usage: content-preserve.sh [PLUGIN-DIR] <source.md>}"

stem="${SRC%.md}"
REPO="$(git -C "$PLUGIN" rev-parse --show-toplevel 2>/dev/null || true)"
ORIG_PATH="plugins/herdr-graph-engineering/references/$SRC"
DIR="$PLUGIN/references/$stem"

# norm: trim, collapse runs of whitespace to one space, drop empty lines. One normalized line per line.
norm() { sed -e 's/[[:space:]]\{1,\}/ /g' -e 's/^ //' -e 's/ $//' | grep -v '^$'; }

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT

# the original: BASELINE when given, else origin/main, else the working tree (so it runs before a commit)
if [ -n "${BASELINE:-}" ] && [ -f "$BASELINE/references/$SRC" ]; then
    cp "$BASELINE/references/$SRC" "$TMP/orig.raw"
elif [ -z "$REPO" ] || ! git -C "$REPO" show "origin/main:$ORIG_PATH" >"$TMP/orig.raw" 2>/dev/null; then
    if [ -f "$PLUGIN/references/$SRC" ]; then
        cp "$PLUGIN/references/$SRC" "$TMP/orig.raw"
    else
        echo "MISSING original: $ORIG_PATH (not in BASELINE, not in origin/main, not in the tree)"
        exit 1
    fi
fi

mode="split"
if [ -d "$DIR" ]; then
    find "$DIR" -name '*.md' -print0 | xargs -0 cat >"$TMP/new.raw" 2>/dev/null || : >"$TMP/new.raw"
else
    # not split yet: compare the original against itself (sanity), and say so
    cp "$TMP/orig.raw" "$TMP/new.raw"
    mode="not-split-yet"
fi

norm <"$TMP/orig.raw" >"$TMP/orig.norm"
norm <"$TMP/new.raw"  >"$TMP/new.norm"
awk -f "$HERE/redact.awk" "$TMP/new.norm" >"$TMP/new.red"

: >"$TMP/missing"
: >"$TMP/moved"
# each normalized original line must be a full line of the normalized replacement (grep -Fx); when it is
# not, allow only a pointer move and keep both versions for review
while IFS= read -r line; do
    grep -Fxq -- "$line" "$TMP/new.norm" && continue
    red="$(printf '%s\n' "$line" | awk -f "$HERE/redact.awk")"
    hit="$(grep -nFx -- "$red" "$TMP/new.red" | head -1 | cut -d: -f1 || true)"
    if [ -n "$hit" ]; then
        printf '%s\n%s\n' "$line" "$(awk -v n="$hit" 'NR == n { print; exit }' "$TMP/new.norm")" \
            >>"$TMP/moved"
        continue
    fi
    printf '%s\n' "$line" >>"$TMP/missing"
done <"$TMP/orig.norm"

n_orig="$(wc -l <"$TMP/orig.norm" | tr -d ' ')"
n_missing="$(wc -l <"$TMP/missing" | tr -d ' ')"
n_moved="$(( $(wc -l <"$TMP/moved" | tr -d ' ') / 2 ))"

if [ "$n_moved" -ne 0 ]; then
    echo "POINTER-ONLY $SRC: $n_moved line(s) changed only where their pointers point (review each):"
    awk 'NR % 2 { print "   old|" $0; next } { print "   new|" $0 }' "$TMP/moved"
fi
if [ "$n_missing" -ne 0 ]; then
    echo "LOSSY $SRC: $n_missing of $n_orig content lines are not in the replacement set:"
    sed 's/^/   |/' "$TMP/missing"
    exit 1
fi
if [ "$mode" = "split" ]; then
    ob="$(wc -c <"$TMP/orig.raw" | tr -d ' ')"
    nb="$(wc -c <"$TMP/new.raw" | tr -d ' ')"
    nf="$(find "$DIR" -name '*.md' | wc -l | tr -d ' ')"
    : >"$TMP/oversize"
    while IFS= read -r f; do
        fb="$(wc -c <"$f" | tr -d ' ')"
        [ "$fb" -le "$ob" ] || printf '%s is %s bytes, more than the whole source\n' "${f#"$PLUGIN"/}" "$fb" >>"$TMP/oversize"
    done < <(find "$DIR" -name '*.md' | sort)
    if [ -s "$TMP/oversize" ]; then
        echo "GROWTH $SRC: a section may not be bigger than the document it came from:"
        sed 's/^/   /' "$TMP/oversize"
        exit 1
    fi
    echo "       bytes: source $ob -> $nf section files, $nb total ($((nb - ob)) difference)"
fi
case "$mode" in
    split) echo "SPLIT $SRC: lossless ($n_orig/$n_orig content lines present, $n_moved pointer-only)" ;;
    *)     echo "NOT-SPLIT-YET $SRC: lossless against itself ($n_orig lines, checker sanity pass)" ;;
esac
