#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# review-table.sh -- the summary block of a lane's finished review, ready to print as it is.
# The orchestrator prints this block verbatim when a review node records (pass, changes or fail);
# it never rebuilds the table from the report by hand.
# Usage:
#   review-table.sh --repo R --lane L [--node N]
#       N: a review node of the lane (default: the node of the newest summary file, else the last
#       reviewer or pr-reviewer node with a report).
# The reviewer writes <report>.summary.json next to its report (roles/reviewer.md, pr-reviewer.md;
# the schema is in references/review-brief.md, "Summary file"). Without that file the block comes
# from the report's "### [<n>.] <title>" headings that have a "Severity: <word>" line, and its last line says so.
# "Next" is the engine's own words from the lane history: the line after the node's last result
# (for example "review asked for changes, retry plan 1/2").
# Exit codes: 0 ok, 1 no review report found, 2 usage.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"

USAGE='review-table.sh --repo R --lane L [--node N]'
ARGS=("$@")
repo="" lane="" node=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$repo" ] && [ -n "$lane" ] || usage "$USAGE"
require_tools jq yq

f="$(lane_file "$repo" "$lane" 2>/dev/null)"
[ -f "$f" ] || f="$(lane_dir "$repo" 2>/dev/null)/closed/$lane.yaml"
[ -f "$f" ] || die "no lane file for $lane"
# a marked lane (data rules, phase 6): each finding is "protected finding" with its severity, and the
# whole block goes through the placeholders before the orchestrator prints it
prot="$(yq -r '(.data.tags // []) | join(",")' "$f" 2>/dev/null)"
if [ -n "$prot" ] && [ -z "${REVIEW_TABLE_INNER:-}" ]; then
    out="$(REVIEW_TABLE_INNER=1 bash "$0" ${ARGS[@]+"${ARGS[@]}"})"; rc=$?
    printf '%s\n' "$out" | bash "$HERE/data-rules.sh" scrub || { echo "the scrub of a marked lane's summary failed: nothing shown" >&2; exit 1; }
    exit "$rc"
fi

report_of() { # node -> its report path
    # a retry's new run names a new output while ref still names the finished report: while the
    # node runs (running, starting, blocked), only ref is a finished report, also once the new run
    # has written its summary; after the result is recorded a summary file decides (output's, else ref's)
    local o r s
    o="$(yq -r ".nodes[\"$1\"].output // \"\"" "$f")" r="$(yq -r ".nodes[\"$1\"].ref // \"\"" "$f")"
    s="$(yq -r ".nodes[\"$1\"].status // \"\"" "$f")"
    case "$s" in running|starting|blocked) echo "$r"; return ;; esac
    if [ -n "$o" ] && [ -f "$o.summary.json" ]; then echo "$o"
    elif [ -n "$r" ] && [ -f "$r.summary.json" ]; then echo "$r"
    elif [ -n "$o" ] && [ "$s" != running ] && [ -f "$o" ]; then echo "$o"
    elif [ -n "$r" ]; then echo "$r"
    else echo "$o"; fi
}

if [ -z "$node" ]; then
    # the node of the newest summary file; else the last reviewer node that has a report
    best="" best_t=0
    for n in $(yq -r '.nodes | keys | .[]' "$f"); do
        r="$(report_of "$n")"
        [ -n "$r" ] && [ -f "$r.summary.json" ] || continue
        t="$(stat -c %Y "$r.summary.json" 2>/dev/null || stat -f %m "$r.summary.json" 2>/dev/null)"
        [ "${t:-0}" -ge "$best_t" ] || continue
        best="$n" best_t="${t:-0}"
    done
    node="$best"
    if [ -z "$node" ]; then
        for n in $(yq -r '.graph // {} | to_entries[] | select((.value.agent // "") | test("^(pr-)?reviewer$")) | .key' "$f"); do
            r="$(report_of "$n")"
            [ -n "$r" ] && [ -f "$r" ] && node="$n"
        done
    fi
    [ -n "$node" ] || { echo "no review report recorded for lane $lane" >&2; exit 1; }
fi
report="$(report_of "$node")"
[ -n "$report" ] || { echo "node $node of lane $lane has no report" >&2; exit 1; }

# the engine's words after the node's last result line
next="$(yq -r '.history // [] | .[] | split("\n") | .[0]' "$f" | sed 's/^[^ ]* //' | awk -v n="$node" '
    index($0, n " done ") == 1 || index($0, n " failed") == 1 { seen = 1; next_line = ""; next }
    seen && next_line == "" && index($0, n " ") == 1 { next_line = $0 }
    END { print next_line }')"
lane_repo="$(yq -r '.repo // ""' "$f")"
fallback_round="$(yq -r ".nodes[\"$node\"].runs // 1" "$f")"
# a running retry counts its new run: the finished report it shows is of the run before
[ "$(yq -r ".nodes[\"$node\"] | .status == \"running\" and (.output // \"\") != \"$report\"" "$f")" = true ] && [ "$fallback_round" -gt 1 ] 2>/dev/null && fallback_round=$((fallback_round - 1))
fallback_head="$(yq -r ".nodes[\"$node\"].head // \"\"" "$f")"
fallback_verdict="$(yq -r ".nodes[\"$node\"].result // \"\"" "$f")"
# a node that runs again has no result: its last "<node> done <result>" line has it
[ -n "$fallback_verdict" ] || fallback_verdict="$(yq -r '.history // [] | .[] | split("\n") | .[0]' "$f" | sed 's/^[^ ]* //' | awk -v n="$node" 'index($0, n " done ") == 1 { split($0, w, " "); v = w[3] } index($0, n " failed") == 1 { v = "fail" } END { print v }')"

if [ -f "$report.summary.json" ] && jq -e 'type == "object"' "$report.summary.json" >/dev/null 2>&1; then
    summary="$(cat "$report.summary.json")" fell=""
else
    [ -f "$report" ] || { echo "no report file at $report" >&2; exit 1; }
    # one finding: a "### [<n>.] <title>" heading with a "Severity:" line under it (a heading
    # without one, such as a reply's URL, is no finding)
    summary="$(awk '
        /^### / { t = $0; sub(/^### +([0-9]+\. *)?/, "", t); titles[++k] = t; open = 1; next }
        /^#{1,3} / { open = 0 }
        open && sev[k] == "" && tolower($0) ~ /^[-*+ \t]*severity:/ {
            s = tolower($0); sub(/^[^:]*: */, "", s); sub(/^[^a-z]*/, "", s); sub(/[^a-z].*/, "", s); sev[k] = s }
        END { for (i = 1; i <= k; i++) if (sev[i] != "") printf "%s\t%s\n", sev[i], titles[i] }' "$report" |
        jq -Rn '{findings: [inputs | split("\t") | {severity: .[0], title: (.[1:] | join("\t"))}]}')"
    fell="fell back: no summary file; the table is parsed from the report's \"### \" and \"Severity:\" lines"
fi

jq -r --arg prot "$prot" --arg repo "$(path_base "$lane_repo")" --arg lane "$lane" --arg node "$node" --arg round "$fallback_round" \
    --arg head "$fallback_head" --arg verdict "$fallback_verdict" --arg report "$report" --arg next "$next" --arg fell "$fell" '
    def cell: tostring | gsub("\\|"; "\\|") | gsub("\n"; " ");
    def short: if length > 8 then .[0:8] else . end;
    (.findings // []) as $f
    | ([$f[] | (.severity // "" | ascii_downcase)]) as $sev
    | (.counts // {critical: ([$sev[] | select(. == "critical")] | length),
                   major: ([$sev[] | select(. == "major")] | length),
                   minor: ([$sev[] | select(. == "minor")] | length)}) as $c
    # the blocking split (critical and major block, minor does not) and the convergence status: only
    # when the file has blocking, non_blocking or convergence, so an older file prints as before
    | (has("blocking") or has("non_blocking") or has("convergence")) as $split
    | (.blocking // (($c.critical // 0) + ($c.major // 0))) as $blk
    | (.non_blocking // ($c.minor // 0)) as $nblk
    | (.target // {}) as $t
    | ($t.head // $head) as $h
    | "Review finished: repository `\(.repo // $repo)` · lane `\(.lane // $lane)` · node `\(.node // $node)`, round \(.round // $round)",
      "Reviewed: \(if ($t.pr // "") != "" then "pull request \($t.pr)" else "file `\($t.file // $report)`" end)\(if $h != "" then " at `\($h | short)`" else "" end)",
      "Verdict: \(.verdict // $verdict) · \($c.critical // 0) critical, \($c.major // 0) major, \($c.minor // 0) minor\(if $split then " · \($blk) blocking, \($nblk) non-blocking" else "" end)",
      (if (.convergence // "") != "" then "Convergence: \(.convergence | cell)" else empty end),
      (if $next != "" then "Next: \($next)" else empty end),
      "",
      (if ($f | length) == 0 then "No findings."
       else "| # | Severity | Finding |", "| --- | --- | --- |",
            ($f | to_entries[] | "| \(.value.n // (.key + 1)) | \(.value.severity // "?" | cell) | \(if $prot != "" then "protected finding (\($prot))" else (.value.title // "" | cell) end) |") end),
      (if ((.earlier // []) | length) > 0 then
           "", "Earlier rounds:", "", "| # | Finding | Verdict |", "| --- | --- | --- |",
           (.earlier[] | "| \(.n // "") | \(if $prot != "" then "protected finding (\($prot))" else (.title // "" | cell) end) | \(.verdict // "" | cell) |")
       else empty end),
      # each disputed earlier finding with both sides, for the human who decides it
      (if any((.earlier // [])[]; (.verdict // "") == "disputed") then
           "", "Disputed, for a human decision:",
           (.earlier[] | select((.verdict // "") == "disputed")
            | "- \(.n // "?"). \(if $prot != "" then "protected finding (\($prot))" else (.title // "" | cell) end)"
              + (if $prot == "" and ((.implementer // "") != "" or (.reviewer // "") != "")
                 then ": implementer: \(.implementer // "not given" | cell); reviewer: \(.reviewer // "not given" | cell)" else "" end))
       else empty end),
      (if $fell != "" then "", "(\($fell))" else empty end)' <<<"$summary"
