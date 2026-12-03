#!/usr/bin/env bash
# swipe.sh — the swipe page of Iterative UI mode: build it, and score its answer.
#
#   swipe.sh build --cards FILE --id ID --title TITLE --out FILE
#       FILE: a JSON list of cards {"id", "trait", "value", "title", "text"?, "link"?, "mock"?}.
#       Fills templates/ui-swipe.html (never edited) and adds the page's design-meta block
#       (tags ["swipe"]), so design-registry.sh finds it. Prints BUILT <out> (<n> cards).
#       A card with no id, trait, value or title, or two cards with one id: BAD CARD, exit 1.
#   swipe.sh scores [FILE]
#       Reads the answer (the page's text, or a hub answer JSON line with .selection) from
#       FILE or stdin, and prints JSON: {"traits": {trait: {value: score}}, "liked": [...],
#       "disliked": [...], "notes": "..."}. Like = +1, Dislike = -1, Skip = 0, summed per
#       trait value; liked and disliked list "trait=value" with a score above or below 0.
#       An answer with no Like, Dislike or Skip line: NO SWIPE, exit 1.
#
# Needs: bash, jq, awk.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
TEMPLATE="$PLUGIN/templates/ui-swipe.html"

usage() {
    echo "usage: swipe.sh build --cards FILE --id ID --title TITLE --out FILE | swipe.sh scores [FILE]" >&2
    exit 2
}

cmd_build() {
    local cards="" id="" title="" out="" bad json meta n
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --cards) cards="${2:-}"; shift 2 ;;
            --id) id="${2:-}"; shift 2 ;;
            --title) title="${2:-}"; shift 2 ;;
            --out) out="${2:-}"; shift 2 ;;
            *) usage ;;
        esac
    done
    [[ -n "$cards" && -n "$id" && -n "$title" && -n "$out" ]] || usage
    [[ -f "$cards" ]] || { echo "no such file: $cards" >&2; exit 2; }
    json="$(jq -c 'if type == "array" then . else error("not a list") end' "$cards" 2>/dev/null)" || { echo "BAD CARDS: $cards is not a JSON list" >&2; exit 1; }
    bad="$(jq -r '
        (.[] | select((.id | type) != "string" or .id == "" or (.trait | type) != "string" or .trait == ""
            or (.value | type) != "string" or .value == "" or (.title | type) != "string" or .title == "")
            | "BAD CARD: \(.id // "(no id)") needs id, trait, value and title"),
        (group_by(.id)[] | select(length > 1) | "BAD CARD: \(.[0].id) is used by \(length) cards")' <<<"$json")"
    if [[ -n "$bad" ]]; then echo "$bad"; exit 1; fi
    n="$(jq 'length' <<<"$json")"
    # "</" in a card would end the script block early: write it as "<\/" (the same JSON string)
    json="${json//<\//<\\/}"
    meta="$(jq -cn --arg id "$id" --arg d "$(date +%F)" \
        '{designId: $id, round: 1, tags: ["swipe"], createdDate: $d, finalizedOption: null, pickDate: null}')"
    mkdir -p "$(dirname "$out")"
    CARDS="$json" ID="$id" TITLE="$title" META="$meta" awk '
        function esc(s) { gsub(/&/, "\\&amp;", s); gsub(/</, "\\&lt;", s); gsub(/>/, "\\&gt;", s); return s }
        function put(s, k, v,   i) { while ((i = index(s, k)) > 0) s = substr(s, 1, i - 1) v substr(s, i + length(k)); return s }
        {
            line = $0
            line = put(line, "__CARDS_JSON__", ENVIRON["CARDS"])
            line = put(line, "__DESIGN_TITLE__", esc(ENVIRON["TITLE"]))
            line = put(line, "__DESIGN_ID__", esc(ENVIRON["ID"]))
            if (line ~ /^<\/head>/) print "<script type=\"application/json\" id=\"design-meta\">" ENVIRON["META"] "</script>"
            print line
        }' "$TEMPLATE" >"$out" || { echo "could not write $out" >&2; exit 1; }
    echo "BUILT $out ($n cards)"
}

cmd_scores() {
    local text
    if [[ $# -gt 0 ]]; then text="$(cat "$1")" || exit 2; else text="$(cat)"; fi
    if [[ "$text" == "{"* ]]; then
        text="$(jq -r '.selection // ""' <<<"$text" 2>/dev/null)"
    fi
    if ! grep -qE '^(Like|Dislike|Skip): ' <<<"$text"; then
        echo "NO SWIPE: no Like, Dislike or Skip line in the answer"
        exit 1
    fi
    awk '
        /^(Like|Dislike|Skip): [^ ]+ [^=]+=/ {
            kind = $1; sub(/:$/, "", kind)
            tv = $0; sub(/^[A-Za-z]+: [^ ]+ /, "", tv)
            s = (kind == "Like") ? 1 : (kind == "Dislike") ? -1 : 0
            printf "%s\t%d\n", tv, s
        }' <<<"$text" | jq -R -s --arg notes "$(sed -n 's/^Notes: //p' <<<"$text" | head -1)" '
        [split("\n")[] | select(length > 0) | split("\t") | {tv: .[0], s: (.[1] | tonumber)}
         | .t = (.tv | split("=")[0]) | .v = (.tv | split("=")[1:] | join("="))]
        | group_by(.tv) | map({t: .[0].t, v: .[0].v, tv: .[0].tv, s: (map(.s) | add)}) as $g
        | {traits: (reduce $g[] as $x ({}; .[$x.t][$x.v] = $x.s)),
           liked: [$g[] | select(.s > 0) | .tv] | sort,
           disliked: [$g[] | select(.s < 0) | .tv] | sort,
           notes: $notes}'
}

case "${1:-}" in
    build) shift; cmd_build "$@" ;;
    scores) shift; cmd_scores "$@" ;;
    *) usage ;;
esac
