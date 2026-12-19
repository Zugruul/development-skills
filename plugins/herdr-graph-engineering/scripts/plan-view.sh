#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# plan-view.sh -- the plan's two views and the approval question (plan G.8, R-APPROVE).
# The planner writes each revision once, as Markdown with zero or more ```mermaid blocks:
# <dir>/<lane>-plan-r<N>.md (each revision its own file; earlier ones are kept). This script reads
# the newest one and never edits it; the HTML beside it is rendered, never edited.
# Usage:
#   plan-view.sh newest   --lane L --dir D               the newest revision's path
#   plan-view.sh render   --lane L --dir D               write <lane>-plan-r<N>.html; print its path: the preferred
#       presentation (plan-format: HERDR_GRAPH_PLAN_FORMAT, else the repository file), else the default
#       template src/plan-html.awk (header, plain-words part, technical part, SVG diagrams, offline)
#   plan-view.sh render-file --file F.md [--kind plan|doc]   write the HTML view beside any lane document
#       (a report, guide, investigation or plan); print its path. --kind plan: the plan template (lane.sh plan
#       renders a recorded plan with it); --kind doc: src/doc-html.awk (the summary and "What you must still
#       do" first, then one card per section). Default: plan for a plan file (<lane>-plan-r<N>.md, <lane>-plan.md), else doc. Both
#       share the Markdown blocks of src/md-html.awk and the preferred presentation (plan-format)
#   plan-view.sh open-file --file F.md [--kind plan|doc]     render-file, then open the view in the preferred
#       browser (src/browser.sh): VIEW <html>, then NOT OPENED: <why> when it could not open it
#   plan-view.sh question --lane L --dir D [--no-retry] [--plain]
#       labelled lines for a TL;DR-first question: SUMMARY (the "## TL;DR" section, up to 3 lines; else
#       the first plain line and SUMMARY FALLBACK; else SUMMARY MISSING), RISKS (the "## Risks" lines, or
#       RISKS NOT LISTED), RISK HINT (a line outside "## Risks" with a risk word), CHANGED (from "## Changes
#       since revision <n>"), PREVIEW Approve (the "## Decisions" lines), OPTIONS, recommended first:
#       Approve | See visual plan (HTML) | See Markdown plan | Request changes (no Request changes when
#       the approve node has no retry edge), and one OPTION line each with its one sentence. --plain:
#       the options lettered A-D with both absolute paths and "Detail: <md>", for a client without a
#       question tool.
#   plan-view.sh open md|html --lane L --dir D [--repo R]          show one view, then ASK AGAIN (a view is never
#       an answer): in Herdr a tab of the lane's workspace (a pager, or the system opener); without
#       Herdr both absolute paths
#       It also records the plan as the lane's waiting plan (lane.sh plan, the repository R or the current
#       folder): PLAN <lane> question <id> revision <n>, or PLAN NOT RECORDED: <why>
#   plan-view.sh answer --lane L --dir D --text T [--no-retry]   what free text means:
#       APPROVE (the text is the option label "Approve") | DECLINE <why> (the option "decline") | STEER <text>
#       and FIX <text> (the options "steer" and "fix": send the text to the lane's agent with brief.sh) | DECISIONS S4=b (approve with the other recommended
#       options) | REQUEST CHANGES (also the option label "Request changes", with or without ": <why>") (retry the plan
#       node with the text) | ANSWER (no retry edge: the user's answer, for the chat)
# Exit codes: 0 ok, 2 usage, 6 no plan file.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="plan-view.sh newest|render|render-file|open-file|question|open md|html|answer --lane L --dir D [--repo R] [--file F.md] [--kind plan|doc] [--no-retry] [--plain] [--text T]"
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
view=""
case "$cmd" in open) view="${1:-}"; shift || true; case "$view" in md | html) ;; *) usage "$USAGE" ;; esac ;; esac
lane="" dir="" noretry=0 plain=0 text="" prepo="" pfile="" kind=plan pkind=""
while [ $# -gt 0 ]; do
    case "$1" in
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --dir) need_value "$1" $#; dir="$2"; shift 2 ;;
        --text) need_value "$1" $#; text="$2"; shift 2 ;;
        --repo) need_value "$1" $#; prepo="$2"; shift 2 ;;
        --file) need_value "$1" $#; pfile="$2"; shift 2 ;;
        --kind) need_value "$1" $#; pkind="$2"; shift 2 ;;
        --no-retry) noretry=1; shift ;;
        --plain) plain=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
if [ "$cmd" = render-file ] || [ "$cmd" = open-file ]; then
    # any lane document (a report, guide, investigation, or a plan: lane.sh plan): its HTML view beside it
    [ -n "$pfile" ] || usage "plan-view.sh render-file|open-file --file F.md [--kind plan|doc]"
    case "${pkind:-}" in
    "") case "$(basename "$pfile")" in *-plan.md | *-plan-r[0-9]*.md | plan.md | plan-r[0-9]*.md) kind=plan ;; *) kind=doc ;; esac ;;
    plan | doc) kind="$pkind" ;;
    *) usage "plan-view.sh render-file|open-file --file F.md [--kind plan|doc]" ;;
    esac
    case "$pfile" in *.md) ;; *) die "NOT MARKDOWN: $pfile" 2 ;; esac
    [ -f "$pfile" ] || die "NO PLAN: $pfile" 6
    lane="${lane:-$(basename "${pfile%.md}")}"
    dir="$(cd "$(dirname "$pfile")" && pwd)"
fi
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

# The accent pairs of the default template (light, dark, soft light, soft dark), one per lane by a
# hash of its name: the layout stays, the colour follows the subject. Each pair keeps WCAG AA
# contrast (tests/section-planview.sh checks every one).
PLAN_ACCENTS="#0a58ca,#79b8ff,#e7f0fd,#12243d #0f6e6e,#5fd4d4,#e3f4f4,#0e2a2a #1a7f37,#6fdd8b,#e6f4ea,#10281a #6f42c1,#c8a2ff,#f1ebfb,#231a3a #a3246e,#f59ac8,#fbe9f3,#351327 #9a4a00,#ffb366,#fcefe3,#33210e #b42318,#ff9b91,#fdecea,#3a1513 #3d5a80,#9fc1e8,#e9eef5,#18212e"

plan_format() { # -> the preferred plan presentation: default | skill:NAME | command:CMD (with its source)
    local v repo
    if [ -n "${HERDR_GRAPH_PLAN_FORMAT:-}" ]; then printf 'user\t%s\n' "$HERDR_GRAPH_PLAN_FORMAT"; return; fi
    repo="${prepo:-}"
    [ -n "$repo" ] || case "$dir" in */.git/*) repo="${dir%%/.git/*}" ;; *) repo="$(pwd)" ;; esac
    v="$(repo_setting plan-format "$repo" 2>/dev/null)"
    printf 'repo\t%s\n' "${v:-default}"
}

render() { # md -> html path; the preferred presentation first (plan-format), else the default template
    local md="$1" html="${1%.md}.html" pf src fmt note="" rev acc n
    pf="$(plan_format)"; src="${pf%%$'\t'*}"; fmt="${pf#*$'\t'}"
    case "$fmt" in
    "" | default) ;;
    skill:*) # the planner wrote the view with that skill: keep it while it is not older than the plan
        if [ -f "$html" ] && ! grep -qE 'name="generator" content="herdr-graph (plan|doc)-view"' "$html" && ! [ "$html" -ot "$md" ]; then printf '%s\n' "$html"; return 0; fi
        note="The preferred presentation (${fmt}) wrote no view for this revision: this is the default view." ;;
    command:*)
        if [ "$src" != user ]; then note="The repository's plan-format names a command; a command runs only from your own HERDR_GRAPH_PLAN_FORMAT: this is the default view."
        elif bash -c "${fmt#command:}"' "$1"' plan-format "$md" >"$html.$$" 2>/dev/null && [ -s "$html.$$" ]; then mv "$html.$$" "$html"; printf '%s\n' "$html"; return 0
        else rm -f "$html.$$"; note="The preferred presentation command failed: this is the default view."; fi ;;
    *) note="plan-format \"$fmt\" is not default, skill:NAME or command:CMD: this is the default view." ;;
    esac
    rev="$(sed -n 's/.*-r\([0-9][0-9]*\)\.md$/\1/p' <<<"$md")"
    n="$(printf '%s' "$lane" | cksum | cut -d' ' -f1)"
    # shellcheck disable=SC2086  # the list is split on purpose
    set -- $PLAN_ACCENTS; shift $((n % $#)); acc="$1"
    if [ "$kind" = doc ]; then # a report, guide or investigation: src/doc-html.awk
        local label=Document
        case "$(basename "$md" | tr '[:upper:]' '[:lower:]')" in *report*) label=Report ;; *guide*) label=Guide ;; *investigat*) label=Investigation ;; *plan*) label=Plan ;; esac
        awk -v doc=1 -v kind="$label" -v date="$(date -r "$md" +%Y-%m-%d 2>/dev/null || date +%Y-%m-%d)" \
            -v al="${acc%%,*}" -v ad="$(cut -d, -f2 <<<"$acc")" -v sl="$(cut -d, -f3 <<<"$acc")" -v sd="${acc##*,}" \
            -v note="$note" -v src_name="$(basename "$md")" \
            -f "$HERE/src/md-html.awk" -f "$HERE/src/doc-html.awk" "$md" >"$html.$$" && mv "$html.$$" "$html"
        printf '%s\n' "$html"; return 0
    fi
    awk -v lane="$lane" -v rev="${rev:-1}" -v date="$(date -r "$md" +%Y-%m-%d 2>/dev/null || date +%Y-%m-%d)" \
        -v al="${acc%%,*}" -v ad="$(cut -d, -f2 <<<"$acc")" -v sl="$(cut -d, -f3 <<<"$acc")" -v sd="${acc##*,}" \
        -v badge="$(printf '%s' "$lane" | cut -c1 | tr '[:lower:]' '[:upper:]')" -v note="$note" -v src_name="$(basename "$md")" \
        -f "$HERE/src/md-html.awk" -f "$HERE/src/plan-html.awk" "$md" >"$html.$$" && mv "$html.$$" "$html"
    printf '%s\n' "$html"
}

section() { # md heading-regex -> the lines under it, up to the next ## heading
    awk -v h="$2" '$0 ~ "^## " { on = ($0 ~ h); next } on && NF' "$1"
}

if [ "$cmd" = render-file ] || [ "$cmd" = open-file ]; then md="$(cd "$(dirname "$pfile")" && pwd)/$(basename "$pfile")"; else md="$(newest)" || exit $?; fi
html="${md%.md}.html"
case "$cmd" in
newest) printf '%s\n' "$md" ;;
render | render-file) render "$md" ;;
open-file) # the view a person reads: rendered the same way every time, then the preferred browser
    html="$(render "$md")" || exit 1
    printf 'VIEW %s\n' "$html"
    open_in_browser "$html" || printf 'NOT OPENED: %s\n' "$OPEN_WHY" ;;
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
    if [ -n "${HERDR_ENV:-}" ] && herdr_bin && [ -n "${HERDR_WORKSPACE_ID:-}" ]; then
        if [ "$view" = md ]; then hx tab create --workspace "$HERDR_WORKSPACE_ID" --label "$lane plan" --command "less $target" >/dev/null 2>&1
        else open_in_browser "$target" || printf 'NOT OPENED: %s\n' "$OPEN_WHY"; fi
    fi
    # the plan it opens is the lane's waiting plan in NEEDS YOU (lane.sh plan; a repeat changes nothing)
    if rec="$(cd "${prepo:-.}" 2>/dev/null && bash "$HERE/lane.sh" plan --repo "$(pwd)" --lane "$lane" --ref "$md" 2>&1)"; then printf '%s\n' "$(tail -1 <<<"$rec")"
    else printf 'PLAN NOT RECORDED: %s\n' "$(tail -1 <<<"$rec")"; fi
    printf 'PLAN %s\nPLAN HTML %s\nASK AGAIN: a view is never an answer; put the same question again\n' "$md" "$html" ;;
answer)
    [ -n "$text" ] || usage "$USAGE"
    # an option label of the approval question (lane.sh ask --option; the panel sends it as the answer)
    lower="$(tr "[:upper:]" "[:lower:]" <<<"$text" | sed "s/^[[:space:]]*//; s/[[:space:].]*\$//")"
    if [ "$lower" = approve ]; then printf "APPROVE (with every recommended decision)\n"; exit 0; fi
    # the waiting plan's other options (lane.sh plan): decline, steer, fix, each with its text after ":"
    case "$lower" in decline | decline:* | steer | steer:* | fix | fix:*)
        word="${lower%%:*}" rest="$(sed -E "s/^[[:space:]]*[A-Za-z]+:?[[:space:]]*//" <<<"$text")"
        case "$word" in
        decline) printf 'DECLINE %s (record the answer; stop the plan step: the approve node --result fail with no retry, or the plan-only follow-up ends; tell the agent with brief.sh)\n' "${rest:-(no reason given)}" ;;
        *) printf '%s %s (send it to the lane'"'"'s agent with brief.sh; lane.sh asked, never lane.sh answer: keep the plan item open until the agent records its new revision with lane.sh plan)\n' "$(tr "[:lower:]" "[:upper:]" <<<"$word")" "${rest:-(no text given)}" ;;
        esac
        exit 0 ;;
    esac
    reqc=0
    case "$lower" in "request changes:"* | "request changes") reqc=1; text="$(sed -E "s/^[[:space:]]*[Rr]equest [Cc]hanges:?[[:space:]]*//" <<<"$text")" ;; esac
    [ -n "$text" ] || text="(no reason given)"
    if [ "$reqc" -eq 0 ] && grep -qE '^[[:space:]]*([A-Z][0-9]+[[:space:]]+[a-z]([[:space:]]*,?[[:space:]]*|$))+$' <<<"$text"; then
        printf 'DECISIONS %s (the others stay recommended); approve\n' "$(grep -oE '[A-Z][0-9]+[[:space:]]+[a-z]' <<<"$text" | sed -E 's/[[:space:]]+/=/' | paste -sd ' ' -)"
    elif [ "$noretry" -eq 1 ]; then printf 'ANSWER %s (no retry edge: record it as the user'"'"'s answer)\n' "$text"
    else printf 'REQUEST CHANGES %s (record the approve node --result changes, then lane.sh retry with this text)\n' "$text"; fi ;;
*) usage "$USAGE" ;;
esac
