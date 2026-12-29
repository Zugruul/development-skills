#!/usr/bin/env bash
# tests/eval/pointer-inventory.sh -- every ".md" pointer the model can be sent to, as CSV.
#
#   pointer-inventory.sh [PLUGIN-DIR] > pointers.csv
#
# Model context only: skills, roles, patterns, panel sources and the strings inside scripts. Script
# comment lines never enter model context, so they are skipped (panel doc-comments count: the brief
# names panel code). One row per pointer mention:
#
#   kind,source,line,target,section
#
# Take this inventory before a reference split and again after it, so a pointer that stops resolving
# shows up in the diff. The extraction itself lives in pointers.awk, shared with doclint.sh.
# Read-only analysis: it changes nothing. bash 3.2 safe. Not run by run-tests.sh.
set -eu
PLUGIN="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
HERE="$(cd "$(dirname "$0")" && pwd)"

run() { # run SKIPCOMMENT FILE... : one TSV row per pointer found in the files that exist
    sc="$1"
    shift
    found=""
    for f in "$@"; do
        [ -f "$f" ] || continue
        found="$found$f"$'\n'
    done
    [ -n "$found" ] || return 0
    printf '%s' "$found" | tr '\n' '\0' | xargs -0 awk -v skipc="$sc" -f "$HERE/pointers.awk"
}

printf 'kind,source,line,target,section\n'
{
    run 0 "$PLUGIN"/skills/*/*.md
    run 0 "$PLUGIN"/roles/*.md
    run 0 "$PLUGIN"/patterns/*.yaml
    if [ -d "$PLUGIN/panel/src" ]; then
        while IFS= read -r f; do run 2 "$f"; done < <(find "$PLUGIN/panel/src" -type f \( -name '*.ts' -o -name '*.tsx' \) | sort)
    fi
    run 1 "$PLUGIN"/scripts/*.sh
    if [ -d "$PLUGIN/scripts/src" ]; then
        while IFS= read -r f; do run 1 "$f"; done < <(find "$PLUGIN/scripts/src" -type f -name '*.sh' | sort)
    fi
} | awk -F '\t' '{
    s = $2; gsub(/"/, "\"\"", s)
    g = $4; gsub(/"/, "\"\"", g)
    t = $5; gsub(/"/, "\"\"", t)
    printf "%s,\"%s\",%s,\"%s\",\"%s\"\n", $1, s, $3, g, t
}'
