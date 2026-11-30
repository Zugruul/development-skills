#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# plan-view.sh -- the plan's two views and the approval question (plan G.8, R-APPROVE).
# The planner writes each revision once, as Markdown with zero or more ```mermaid blocks:
# <dir>/<lane>-plan-r<N>.md (each revision its own file; earlier ones are kept). This script reads
# the newest one and never edits it; the HTML beside it is rendered, never edited.
# Usage:
#   plan-view.sh newest   --lane L --dir D               the newest revision's path
#   plan-view.sh render   --lane L --dir D               write <lane>-plan-r<N>.html; print its path
#   plan-view.sh question --lane L --dir D [--no-retry] [--plain]
#       the question: the plan's first lines (3 to 5), "changed since the version you saw: ..." from its
#       "## Changes since revision <n>" section, the open decisions (its "## Decisions" lines), then
#       the options, recommended first: Approve | See visual plan (HTML) | See Markdown plan |
#       Request changes (no Request changes when the approve node has no retry edge). --plain: the
#       options lettered A-D with both absolute paths, for a client without a question tool.
#   plan-view.sh open md|html --lane L --dir D          show one view, then ASK AGAIN (a view is never
#       an answer): in Herdr a tab of the lane's workspace (a pager, or the system opener); without
#       Herdr both absolute paths
#   plan-view.sh answer --lane L --dir D --text T [--no-retry]   what free text means:
#       DECISIONS S4=b (approve with the other recommended options) | REQUEST CHANGES (retry the plan
#       node with the text) | ANSWER (no retry edge: the user's answer, for the chat)
# Exit codes: 0 ok, 2 usage, 6 no plan file.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"

USAGE="plan-view.sh newest|render|question|open md|html|answer --lane L --dir D [--no-retry] [--plain] [--text T]"
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
view=""
case "$cmd" in open) view="${1:-}"; shift || true; case "$view" in md | html) ;; *) usage "$USAGE" ;; esac ;; esac
lane="" dir="" noretry=0 plain=0 text=""
while [ $# -gt 0 ]; do
    case "$1" in
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --dir) need_value "$1" $#; dir="$2"; shift 2 ;;
        --text) need_value "$1" $#; text="$2"; shift 2 ;;
        --no-retry) noretry=1; shift ;;
        --plain) plain=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$lane" ] && [ -n "$dir" ] || usage "$USAGE"
dir="$(cd "$dir" 2>/dev/null && pwd)" || die "NO DIR: $dir" 2

newest() {
    local f best="" bn=-1 n
    for f in "$dir/$lane"-plan-r*.md "$dir/$lane-plan.md"; do
        [ -f "$f" ] || continue
        n="$(sed -n 's/.*-plan-r\([0-9]*\)\.md$/\1/p' <<<"$f")"
        [ -n "$n" ] || n=0
        [ "$n" -le "$bn" ] || { bn="$n"; best="$f"; }
    done
    [ -n "$best" ] || die "NO PLAN: no $lane-plan-r<N>.md in $dir" 6
    printf '%s\n' "$best"
}

render() { # md -> html path
    local md="$1" html="${1%.md}.html"
    {
        printf '<!doctype html>\n<html><head><meta charset="utf-8"><title>%s plan</title>\n' "$lane"
        printf '<script src="https://cdn.jsdelivr.net/npm/mermaid@10.9.1/dist/mermaid.min.js"></script>\n'
        printf '<script>mermaid.initialize({startOnLoad: true});</script>\n'
        printf '<style>body{font-family:sans-serif;max-width:60rem;margin:2rem auto}pre{white-space:pre-wrap}</style></head><body>\n'
        awk 'function esc(s) { gsub(/&/, "\\&amp;", s); gsub(/</, "\\&lt;", s); return s }
             /^```mermaid/ { if (open) print "</pre>"; open = 0; print "<pre class=\"mermaid\">"; m = 1; next }
             m && /^```/ { print "</pre>"; m = 0; next }
             m { print esc($0); next }
             !open { print "<pre>"; open = 1 }
             { print esc($0) }
             END { if (open) print "</pre>" }' "$md"
        printf '</body></html>\n'
    } >"$html.$$" && mv "$html.$$" "$html"
    printf '%s\n' "$html"
}

section() { # md heading-regex -> the lines under it, up to the next ## heading
    awk -v h="$2" '$0 ~ "^## " { on = ($0 ~ h); next } on && NF' "$1"
}

md="$(newest)" || exit $?
html="${md%.md}.html"
case "$cmd" in
newest) printf '%s\n' "$md" ;;
render) render "$md" ;;
question)
    [ -f "$html" ] || render "$md" >/dev/null
    awk '/^#/ || /^```/ { if (/^```/) skip = !skip; next } !skip && NF { print; n++ } n == 5 { exit }' "$md" | head -5
    changed="$(section "$md" '^## Changes since revision' | sed 's/^[-*] *//' | paste -sd ';' - | sed 's/;/; /g')"
    [ -z "$changed" ] || printf 'changed since the version you saw: %s\n' "$changed"
    section "$md" '^## Decisions' | sed 's/^[-*] *//'
    if [ "$plain" -eq 1 ]; then
        printf 'A. Approve (with every recommended decision)\nB. See visual plan (HTML): %s\nC. See Markdown plan: %s\n' "$html" "$md"
        [ "$noretry" -eq 1 ] || printf 'D. Request changes\n'
        printf 'Or write a decision choice, for example "S4 b".\n'
    elif [ "$noretry" -eq 1 ]; then echo "Approve | See visual plan (HTML) | See Markdown plan"
    else echo "Approve | See visual plan (HTML) | See Markdown plan | Request changes"; fi ;;
open)
    [ -f "$html" ] || render "$md" >/dev/null
    target="$md"; [ "$view" = md ] || target="$html"
    if [ -n "${HERDR_ENV:-}" ] && command -v herdr >/dev/null 2>&1 && [ -n "${HERDR_WORKSPACE_ID:-}" ]; then
        if [ "$view" = md ]; then herdr tab create --workspace "$HERDR_WORKSPACE_ID" --label "$lane plan" --command "less $target" >/dev/null 2>&1
        else opener="$(command -v xdg-open || command -v open || command -v wslview || true)"; [ -z "$opener" ] || "$opener" "$target" >/dev/null 2>&1 & fi
    fi
    printf 'PLAN %s\nPLAN HTML %s\nASK AGAIN: a view is never an answer; put the same question again\n' "$md" "$html" ;;
answer)
    [ -n "$text" ] || usage "$USAGE"
    if grep -qE '^[[:space:]]*([A-Z][0-9]+[[:space:]]+[a-z]([[:space:]]*,?[[:space:]]*|$))+$' <<<"$text"; then
        printf 'DECISIONS %s (the others stay recommended); approve\n' "$(grep -oE '[A-Z][0-9]+[[:space:]]+[a-z]' <<<"$text" | sed -E 's/[[:space:]]+/=/' | paste -sd ' ' -)"
    elif [ "$noretry" -eq 1 ]; then printf 'ANSWER %s (no retry edge: record it as the user'"'"'s answer)\n' "$text"
    else printf 'REQUEST CHANGES %s (record the approve node --result changes, then lane.sh retry with this text)\n' "$text"; fi ;;
*) usage "$USAGE" ;;
esac
