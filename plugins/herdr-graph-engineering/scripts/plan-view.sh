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
#       labelled lines for a TL;DR-first question: SUMMARY (the "## TL;DR" section, up to 3 lines; else
#       the first plain line and SUMMARY FALLBACK; else SUMMARY MISSING), RISKS (the "## Risks" lines, or
#       RISKS NOT LISTED), RISK HINT (a line outside "## Risks" with a risk word), CHANGED (from "## Changes
#       since revision <n>"), PREVIEW Approve (the "## Decisions" lines), OPTIONS, recommended first:
#       Approve | See visual plan (HTML) | See Markdown plan | Request changes (no Request changes when
#       the approve node has no retry edge), and one OPTION line each with its one sentence. --plain:
#       the options lettered A-D with both absolute paths and "Detail: <md>", for a client without a
#       question tool.
#   plan-view.sh open md|html --lane L --dir D          show one view, then ASK AGAIN (a view is never
#       an answer): in Herdr a tab of the lane's workspace (a pager, or the system opener); without
#       Herdr both absolute paths
#   plan-view.sh answer --lane L --dir D --text T [--no-retry]   what free text means:
#       APPROVE (the text is the option label "Approve") | DECISIONS S4=b (approve with the other recommended
#       options) | REQUEST CHANGES (also the option label "Request changes", with or without ": <why>") (retry the plan
#       node with the text) | ANSWER (no retry edge: the user's answer, for the chat)
# Exit codes: 0 ok, 2 usage, 6 no plan file.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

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
    # labelled lines; the orchestrator builds the short question from them (running.md, "The approval question")
    summary="$(section "$md" '^## TL;DR' | sed 's/^[-*] *//' | head -3)"
    if [ -n "$summary" ]; then
        awk '{ print "SUMMARY " $0 }' <<<"$summary"
    else
        summary="$(awk '/^```/ { skip = !skip; next } skip { next }
                        /^## / { sec = ($0 ~ /^## (Decisions|Changes since revision|Risks)/); next }
                        /^#/ || sec || !NF { next } { print; exit }' "$md")"
        if [ -n "$summary" ]; then printf 'SUMMARY %s\nSUMMARY FALLBACK\n' "$summary"; else echo "SUMMARY MISSING"; fi
    fi
    if grep -q '^## Risks' "$md"; then
        section "$md" '^## Risks' | sed 's/^[-*] *//; s/^/RISKS /'
    else echo "RISKS NOT LISTED"; fi
    hints="$(awk '/^## / { risks = ($0 ~ /^## Risks/); next } /^#/ || risks || !NF { next }
                  tolower($0) ~ /secret|token|password|credential|push|force|delete|drop|rm -rf|reset --hard|migration|irreversible|cannot be undone/' "$md")"
    [ -z "$hints" ] || head -10 <<<"$hints" | sed 's/^/RISK HINT /'
    [ "$(grep -c . <<<"$hints")" -le 10 ] || printf 'RISK HINT ... %s more lines name a risk word: read the plan\n' "$(($(grep -c . <<<"$hints") - 10))"
    changed="$(section "$md" '^## Changes since revision' | sed 's/^[-*] *//' | paste -sd ';' - | sed 's/;/; /g')"
    [ -z "$changed" ] || printf 'CHANGED %s\n' "$changed"
    if [ "$plain" -eq 1 ]; then
        printf 'A. Approve (with every recommended decision)\nB. See visual plan (HTML): %s\nC. See Markdown plan: %s\n' "$html" "$md"
        [ "$noretry" -eq 1 ] || printf 'D. Request changes\n'
        printf 'Or write a decision choice, for example "S4 b".\nDetail: %s\n' "$md"
    else
        decisions="$(section "$md" '^## Decisions' | sed 's/^[-*] *//')"
        if [ -n "$decisions" ]; then awk '{ print "PREVIEW Approve: " $0 }' <<<"$decisions"; else echo "PREVIEW Approve: (no open decisions)"; fi
        if [ "$noretry" -eq 1 ]; then echo "OPTIONS Approve | See visual plan (HTML) | See Markdown plan"
        else echo "OPTIONS Approve | See visual plan (HTML) | See Markdown plan | Request changes"; fi
        printf 'OPTION Approve: the implementer starts with the recommended decisions.\nOPTION See visual plan (HTML): opens it, then asks again.\nOPTION See Markdown plan: opens it, then asks again.\n'
        [ "$noretry" -eq 1 ] || echo "OPTION Request changes: the plan goes back to the planner."
    fi ;;
open)
    [ -f "$html" ] || render "$md" >/dev/null
    target="$md"; [ "$view" = md ] || target="$html"
    if [ -n "${HERDR_ENV:-}" ] && command -v herdr >/dev/null 2>&1 && [ -n "${HERDR_WORKSPACE_ID:-}" ]; then
        if [ "$view" = md ]; then hx tab create --workspace "$HERDR_WORKSPACE_ID" --label "$lane plan" --command "less $target" >/dev/null 2>&1
        else opener="$(command -v xdg-open || command -v open || command -v wslview || true)"; [ -z "$opener" ] || "$opener" "$target" >/dev/null 2>&1 & fi
    fi
    printf 'PLAN %s\nPLAN HTML %s\nASK AGAIN: a view is never an answer; put the same question again\n' "$md" "$html" ;;
answer)
    [ -n "$text" ] || usage "$USAGE"
    # an option label of the approval question (lane.sh ask --option; the panel sends it as the answer)
    lower="$(tr "[:upper:]" "[:lower:]" <<<"$text" | sed "s/^[[:space:]]*//; s/[[:space:].]*\$//")"
    if [ "$lower" = approve ]; then printf "APPROVE (with every recommended decision)\n"; exit 0; fi
    reqc=0
    case "$lower" in "request changes:"* | "request changes") reqc=1; text="$(sed -E "s/^[[:space:]]*[Rr]equest [Cc]hanges:?[[:space:]]*//" <<<"$text")" ;; esac
    [ -n "$text" ] || text="(no reason given)"
    if [ "$reqc" -eq 0 ] && grep -qE '^[[:space:]]*([A-Z][0-9]+[[:space:]]+[a-z]([[:space:]]*,?[[:space:]]*|$))+$' <<<"$text"; then
        printf 'DECISIONS %s (the others stay recommended); approve\n' "$(grep -oE '[A-Z][0-9]+[[:space:]]+[a-z]' <<<"$text" | sed -E 's/[[:space:]]+/=/' | paste -sd ' ' -)"
    elif [ "$noretry" -eq 1 ]; then printf 'ANSWER %s (no retry edge: record it as the user'"'"'s answer)\n' "$text"
    else printf 'REQUEST CHANGES %s (record the approve node --result changes, then lane.sh retry with this text)\n' "$text"; fi ;;
*) usage "$USAGE" ;;
esac
