#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# ui-report-check.sh -- does a design report hold only options the user approved? (ui-reporter)
# Usage, with the lane checkout as the current folder:
#   ui-report-check.sh --report FILE [--report FILE ...] [--pages DIR]
# Each option in a report carries one marker, an HTML comment that both the HTML report and its
# Markdown twin hold:
#   <!-- ui-option design="<design-id>" option="Option B" screen="<screen>" role="primary|alternative" origin="<origin>" -->
# origin is "adapted from <link>", "new idea" or "derived from <pick>".
# Approval: an options page in DIR (default <checkout>/docs/ui-options/*.html) whose design-meta
# block has that designId and finalizedOption equal to the option (the ui-design plugin's
# design-registry.sh pick records it there). Nothing else counts as an approval.
# Rules: every marker is approved and has a known origin; every screen has a primary and at least
# one alternative; a report has at least one option; two reports (the HTML and its twin) hold the
# same markers.
# Prints REPORT OK <n> options, <m> screens, or one line per problem:
#   NOT APPROVED: design=<id> option=<option>     NO ORIGIN: design=<id> option=<option>
#   BAD ORIGIN: ...   BAD MARKER: <marker>   NO PRIMARY: screen=<s>   NO ALTERNATIVE: screen=<s>
#   NO OPTIONS: <file>   TWIN MISMATCH: <file> and <file>
# Exit codes: 0 ok, 1 a problem, 2 usage or a missing file.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"

USAGE="ui-report-check.sh --report FILE [--report FILE ...] [--pages DIR]"
reports=() pages=""
while [ $# -gt 0 ]; do
    case "$1" in
        --report) need_value "$1" $#; reports+=("$2"); shift 2 ;;
        --pages) need_value "$1" $#; pages="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ "${#reports[@]}" -gt 0 ] || usage "$USAGE"
require_tools jq awk
if [ -z "$pages" ]; then
    top="$(git rev-parse --show-toplevel 2>/dev/null)" || top="$(pwd)"
    pages="$top/docs/ui-options"
fi
for f in ${reports[@]+"${reports[@]}"}; do [ -f "$f" ] || die "no such file: $f" 2; done

# the design-meta block of a page, or nothing
meta_of() {
    awk 'BEGIN { RS = "\001" }
        {
            if (!match($0, /<script[^>]*[^A-Za-z0-9_]id="design-meta"[^>]*>/)) exit 1
            rest = substr($0, RSTART + RLENGTH)
            end = index(rest, "</script>")
            if (!end) exit 1
            printf "%s", substr(rest, 1, end - 1)
        }' "$1" 2>/dev/null
}

# every approval: <designId> TAB <finalizedOption>
approved=""
if [ -d "$pages" ]; then
    for p in "$pages"/*.html; do
        [ -f "$p" ] || continue
        m="$(meta_of "$p")" || continue
        a="$(jq -r 'select(type == "object" and (.designId // "") != "" and (.finalizedOption | type) == "string" and .finalizedOption != "")
            | "\(.designId)\t\(.finalizedOption)"' <<<"$m" 2>/dev/null)"
        [ -n "$a" ] && approved="$approved$a"$'\n'
    done
fi

attr() { # name, marker
    sed -nE "s/.* $1=\"([^\"]*)\".*/\\1/p" <<<"$2"
}

# the markers of a file, one per line: design TAB option TAB screen TAB role TAB origin
markers() {
    local m
    grep -oE '<!-- ui-option [^>]*-->' "$1" | while IFS= read -r m; do
        printf '%s\t%s\t%s\t%s\t%s\n' "$(attr design "$m")" "$(attr option "$m")" "$(attr screen "$m")" "$(attr role "$m")" "$(attr origin "$m")"
    done
}

bad=0
problem() { printf '%s\n' "$1"; bad=1; }
first="" first_file="" count=0 screens=0
for f in ${reports[@]+"${reports[@]}"}; do
    rows="$(markers "$f")"
    if [ -z "$rows" ]; then
        problem "NO OPTIONS: $f"
        continue
    fi
    sorted="$(LC_ALL=C sort -u <<<"$rows")"
    if [ -z "$first_file" ]; then
        first="$sorted" first_file="$f"
    elif [ "$sorted" != "$first" ]; then
        problem "TWIN MISMATCH: $first_file and $f"
    fi
    while IFS=$'\t' read -r d o s r g; do
        if [ -z "$d" ] || [ -z "$o" ] || [ -z "$s" ] || { [ "$r" != primary ] && [ "$r" != alternative ]; }; then
            problem "BAD MARKER: design=$d option=$o screen=$s role=$r ($f)"
            continue
        fi
        if ! grep -qxF "$d	$o" <<<"$approved"; then
            problem "NOT APPROVED: design=$d option=$o ($f)"
        fi
        case "$g" in
            '') problem "NO ORIGIN: design=$d option=$o ($f)" ;;
            "adapted from "?* | "new idea" | "new idea: "?* | "derived from "?*) ;;
            *) problem "BAD ORIGIN: design=$d option=$o origin=$g ($f): adapted from <link>, new idea or derived from <pick>" ;;
        esac
    done <<<"$sorted"
    while IFS= read -r s; do
        [ -n "$(awk -F'\t' -v s="$s" '$3 == s && $4 == "primary"' <<<"$sorted")" ] || problem "NO PRIMARY: screen=$s ($f)"
        [ -n "$(awk -F'\t' -v s="$s" '$3 == s && $4 == "alternative"' <<<"$sorted")" ] || problem "NO ALTERNATIVE: screen=$s ($f)"
    done < <(cut -f3 <<<"$sorted" | LC_ALL=C sort -u)
    count="$(wc -l <<<"$sorted" | tr -d ' ')"
    screens="$(cut -f3 <<<"$sorted" | LC_ALL=C sort -u | wc -l | tr -d ' ')"
done
[ "$bad" = 0 ] || exit 1
printf 'REPORT OK %s options, %s screens\n' "$count" "$screens"
