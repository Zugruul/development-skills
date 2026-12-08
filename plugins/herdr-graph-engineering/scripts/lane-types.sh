#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# lane-types.sh -- every lane type for the lane type question, ranked by fit.
# Usage: lane-types.sh --recommend NAME [--repo DIR] [--stack] [--custom NAME]
# Prints one line per lane type, best first: <name> TAB <label> TAB <repo|user|plugin|proposed> TAB <reason>.
# The recommended one is first. atomic is second where it fits; never with improve, adopt,
# investigate, plan, review, monitor, design-report, task or a review stack (--stack). Then the changing
# patterns, design-report, task, the repository and user patterns, the reading patterns, and the special
# ones (improve, adopt); a reading recommendation puts the reading patterns before the changing
# ones. A proposed custom graph (--custom) is last. Only a plugin pattern keeps its bare name as its label.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"

USAGE="lane-types.sh --recommend NAME [--repo DIR] [--stack] [--custom NAME]"
rec="" repo="" stack="" custom=""
while [ $# -gt 0 ]; do
    case "$1" in
        --recommend) need_value "$1" $#; rec="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --custom) need_value "$1" $#; custom="$2"; shift 2 ;;
        --stack) stack=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$rec" ] || usage "$USAGE"
require_tools yq
resolve patterns "$rec" "$repo" >/dev/null || die "NO PATTERN: $rec (looked in the repository, ~/.config/herdr-graph and the plugin)" 6

CHANGING="solo pair fast hotfix preview"
# writes only docs: after the changing patterns, and atomic (a code change commit by commit) never fits it
DESIGN="design-report"
# non-programming work with no pull request (a setup, a fix outside the code): after design-report
TASK="task"
READING="investigate plan review monitor ingest"
SPECIAL="improve adopt"
in_list() { case " $2 " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

# every name the lookup can find, once
all="$(for d in "${repo:+$repo/.herdr-graph/patterns}" "${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph/patterns" "$PLUGIN_ROOT/patterns"; do
    [ -n "$d" ] && [ -d "$d" ] || continue
    for f in "$d"/*.yaml; do
        [ -f "$f" ] || continue
        n="${f##*/}"; n="${n%.yaml}"
        case "$n" in ('' | *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) continue ;; esac
        printf '%s\n' "$n"
    done
done | sort -u)"

atomic_ok=1
if [ -n "$stack" ] || in_list "$rec" "$SPECIAL $READING $DESIGN $TASK"; then atomic_ok=""; fi

others="" extra=""
for n in $all; do
    in_list "$n" "$rec atomic $CHANGING $DESIGN $TASK $READING $SPECIAL" || extra="$extra $n"
done
if in_list "$rec" "$READING"; then
    others="$READING $CHANGING $DESIGN $TASK $extra $SPECIAL"
else
    others="$CHANGING $DESIGN $TASK $extra $READING $SPECIAL"
fi
order="$rec"
[ -n "$atomic_ok" ] && [ "$rec" != atomic ] && order="$order atomic"
for n in $others; do
    [ "$n" = "$rec" ] || order="$order $n"
done

for n in $order; do
    found="$(resolve patterns "$n" "$repo")" || continue
    file="${found%%	*}" where="${found##*	}"
    label="$n"
    [ "$where" = plugin ] || label="custom: $n"
    reason="$(yq -r '.when // ""' "$file" 2>/dev/null | tr '\n\t' '  ')"
    printf '%s\t%s\t%s\t%s\n' "$n" "$label" "$where" "${reason% }"
done
if [ -n "$custom" ]; then
    label="custom: $custom"
    [ "$custom" = custom ] && label="custom"
    printf '%s\t%s\tproposed\t%s\n' "$custom" "$label" "A hand-written graph you propose for this idea."
fi
