#!/usr/bin/env bash
# design-registry.sh — find past UI designs by tag and record the human's pick.
#
# Every options page carries its own record, an inert JSON block in its head:
#   <script type="application/json" id="design-meta">{"designId": "...", "round": 1,
#     "tags": [...], "createdDate": "YYYY-MM-DD", "finalizedOption": null, "pickDate": null}</script>
# There is no separate index to go stale: each call rescans the pages.
#
#   design-registry.sh index                  every design: id, round, tags, pick, page
#   design-registry.sh find --tags a,b        designs carrying ANY of the tags
#   design-registry.sh pick <id>[-r<N>] <option> [--date YYYY-MM-DD] [--no-shots]
#       record the final pick (finalizedOption, pickDate) in the page's block,
#       in place; a bare id means its highest round. A page that only lives in
#       the hub is also copied to docs/ui-options/ so the decision is tracked.
#       It also renders the chosen option in light and dark into
#       docs/ui-options/screenshots/<id>/ (<id>-r<N>/ for a later round) and
#       lists them in the block (screenshots); --no-shots skips that, and
#       without a Chrome the pick is recorded without them.
#   design-registry.sh check
#       each design and round with a tracked and a hub copy: in sync, or
#       which copy is newer (the block is left out of the comparison);
#       exit 1 when any copy diverged.
#
# Pages: <repo>/docs/ui-options/*.html (tracked, this checkout) and
# <main checkout>/.claude/ui-hub/html/*.html (the hub's copies, shared by every
# worktree). A tracked copy wins over the hub copy of the same design and round.
# Other keys in a block are kept as given. $DESIGN_REGISTRY_ROOT overrides the
# repository root. Needs: bash, jq, awk, git.
set -uo pipefail

usage() {
    echo "usage: design-registry.sh index | find --tags a,b | pick <id>[-r<N>] <option> [--date YYYY-MM-DD] [--no-shots] | check"
}

canon() { (cd -P "$1" 2>/dev/null && pwd -P) || printf '%s\n' "$1"; }

if [[ -n "${DESIGN_REGISTRY_ROOT:-}" ]]; then
    ROOT="$(canon "$DESIGN_REGISTRY_ROOT")"
else
    top="$(git rev-parse --show-toplevel 2>/dev/null || true)"
    ROOT="$(canon "${top:-$PWD}")"
fi
# The main checkout, even when ROOT is a linked worktree: the hub's pages live there.
SHARED="$ROOT"
common="$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
if [[ -n "$common" && -d "$(dirname "${common%/}")" ]]; then
    SHARED="$(canon "$(dirname "${common%/}")")"
fi
UI_OPTIONS_DIR="$ROOT/docs/ui-options"
LIVE_HTML_DIR="$SHARED/.claude/ui-hub/html"

# relpath <abs> — <abs> relative to ROOT (with ../ when outside it).
relpath() {
    local target="$1" base="$ROOT" up=""
    while [[ "$target" != "$base"/* ]]; do
        [[ "$base" == / ]] && { printf '%s\n' "$target"; return; }
        base="$(dirname "$base")"; up="../$up"
    done
    printf '%s%s\n' "$up" "${target#"$base"/}"
}

# meta_of and write_meta: the design-meta block (src/meta.sh).
# shellcheck source=plugins/ui-design/scripts/src/meta.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/src/meta.sh"
# shellcheck source=plugins/ui-design/scripts/src/chrome.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/src/chrome.sh"

# discover — one JSON record per line, sorted by id then round:
# {designId, round, tags, finalizedOption, page, pageSource}
discover() {
    local dir source f meta
    for dir in "$UI_OPTIONS_DIR" "$LIVE_HTML_DIR"; do
        [[ -d "$dir" ]] || continue
        if [[ "$dir" == "$UI_OPTIONS_DIR" ]]; then source=tracked; else source=hub; fi
        for f in "$dir"/*.html; do
            [[ -f "$f" ]] || continue
            meta="$(meta_of "$f")"
            [[ -n "$meta" ]] || continue
            jq -c --arg page "$(relpath "$f")" --arg src "$source" '
                select(.designId != null and .designId != "")
                | {designId, round: (.round // 1), tags: (.tags // []),
                   finalizedOption, page: $page, pageSource: $src}' <<<"$meta"
        done
    done | jq -sc '
        # tracked pages come first; the first record for an id+round wins
        reduce .[] as $r ({}; ($r.designId + "\u0000" + ($r.round | tostring)) as $k
            | if has($k) then . else . + {($k): $r} end)
        | [.[]] | sort_by(.designId, .round) | .[]'
}

line_of() {
    jq -r '"\(.designId) r\(.round) tags=[\(.tags | join(","))] finalized=\(.finalizedOption // "DRAFT/UNDECIDED") page=\(.page)"
        + (if .finalizedOption and .pageSource == "hub" then " ANOMALY=hub-only-not-archived" else "" end)'
}

cmd_index() {
    local records
    records="$(discover)"
    if [[ -z "$records" ]]; then echo "design-registry: no designs discovered"; return 0; fi
    line_of <<<"$records"
}

cmd_find() {
    local tags="" wanted records
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --tags) tags="${2:-}"; shift ;;
            --tags=*) tags="${1#--tags=}" ;;
        esac
        shift
    done
    wanted="$(jq -cn --arg t "$tags" '[$t | split(",")[] | gsub("^\\s+|\\s+$"; "") | select(. != "")]')"
    if [[ "$wanted" == "[]" ]]; then
        echo "design-registry find: --tags must name at least one tag"
        return 2
    fi
    records="$(discover | jq -c --argjson w "$wanted" 'select([.tags[] | IN($w[])] | any)')"
    if [[ -z "$records" ]]; then
        echo "design-registry: no design matches tags [$(jq -r 'map("'"'"'" + . + "'"'"'") | join(", ")' <<<"$wanted")]"
        return 0
    fi
    line_of <<<"$records"
}

# body_sum <html> — checksum of the page without its design-meta block (the
# block holds the pick, which may differ between copies on purpose).
body_sum() {
    awk 'BEGIN { RS = "\001" }
        {
            if (match($0, /<script[^>]*[^A-Za-z0-9_]id="design-meta"[^>]*>/)) {
                rest = substr($0, RSTART + RLENGTH); end = index(rest, "</script>")
                if (end) $0 = substr($0, 1, RSTART - 1) substr(rest, end + 9)
            }
            printf "%s", $0
        }' "$1" | cksum | cut -d' ' -f1
}

mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }

# cmd_check — every design and round that has both a tracked and a hub copy:
# in sync when they match without their blocks, else which one is newer.
cmd_check() {
    local dir f meta key tracked="" pairs=0 same=0 bad=0 tp hp tt ht newer
    [[ -d "$UI_OPTIONS_DIR" ]] && for f in "$UI_OPTIONS_DIR"/*.html; do
        [[ -f "$f" ]] || continue
        meta="$(meta_of "$f")"
        key="$(jq -r 'select(.designId != null and .designId != "") | "\(.designId) r\(.round // 1)"' <<<"$meta" 2>/dev/null)"
        [[ -n "$key" ]] && tracked+="$key"$'\t'"$f"$'\n'
    done
    dir="$LIVE_HTML_DIR"
    [[ -d "$dir" ]] && for f in "$dir"/*.html; do
        [[ -f "$f" ]] || continue
        meta="$(meta_of "$f")"
        key="$(jq -r 'select(.designId != null and .designId != "") | "\(.designId) r\(.round // 1)"' <<<"$meta" 2>/dev/null)"
        [[ -n "$key" ]] || continue
        tp="$(awk -F'\t' -v k="$key" '$1 == k { print $2; exit }' <<<"$tracked")"
        [[ -n "$tp" ]] || continue
        hp="$f"; pairs=$((pairs + 1))
        if [[ "$(body_sum "$tp")" == "$(body_sum "$hp")" ]]; then same=$((same + 1)); continue; fi
        bad=$((bad + 1))
        tt="$(mtime "$tp")"; ht="$(mtime "$hp")"
        if [[ "$ht" -gt "$tt" ]]; then newer="the hub copy is newer"
        elif [[ "$tt" -gt "$ht" ]]; then newer="the tracked copy is newer"
        else newer="both copies have the same time"; fi
        echo "design-registry: $key diverged: $newer (tracked $(relpath "$tp"), hub $(relpath "$hp"))"
    done
    if [[ $pairs -eq 0 ]]; then
        echo "design-registry: nothing to compare (no design has both a tracked and a hub copy)"
        return 0
    fi
    echo "design-registry: $same in sync, $bad diverged"
    [[ $bad -eq 0 ]]
}

# shots_for <page> <dir> <option> — the option in light and dark as PNG files
# in <dir>; prints the paths it wrote, relative to ROOT. Needs a Chrome.
shots_for() {
    local page="$1" dir="$2" option="$3" chrome safe t png url
    option="${option#Option }"   # the skill records "Option X"; the tab is X
    chrome="$(ui_design_find_chrome 2>/dev/null)" || return 1
    safe="$(printf '%s' "$option" | tr -c 'A-Za-z0-9._-' '-')"
    mkdir -p "$dir" || return 1
    url="$(ui_design_file_url "$chrome" "$(canon "$(dirname "$page")")/$(basename "$page")")"
    for t in light dark; do
        png="$dir/$safe-$t.png"
        ui_design_shot "$chrome" "${UI_GATE_TIMEOUT:-120}" "$url?theme=$t&tab=$(jq -rn --arg v "$option" '$v | @uri')&shot=1" "$png" \
            && relpath "$png"
    done
}

cmd_pick() {
    local id="" option="" date_="" round="" records rec page src abs meta dest note="" shots=1 tracked sdir paths
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --date) date_="${2:-}"; shift ;;
            --date=*) date_="${1#--date=}" ;;
            --no-shots) shots=0 ;;
            *) if [[ -z "$id" ]]; then id="$1"; elif [[ -z "$option" ]]; then option="$1"; fi ;;
        esac
        shift
    done
    if [[ -z "$id" || -z "$option" ]]; then
        echo "usage: design-registry.sh pick <id>[-r<N>] <option> [--date YYYY-MM-DD]" >&2
        return 2
    fi
    [[ -n "$date_" ]] || date_="$(date +%F)"
    records="$(discover)"
    if [[ "$id" =~ ^(.*)-r([0-9]+)$ ]]; then
        id="${BASH_REMATCH[1]}"; round="${BASH_REMATCH[2]}"
    else
        round="$(jq -rs --arg id "$id" '[.[] | select(.designId == $id) | .round] | max // 1' <<<"$records")"
    fi
    rec="$(jq -c --arg id "$id" --argjson r "$round" 'select(.designId == $id and .round == $r)' <<<"$records" | head -1)"
    if [[ -z "$rec" ]]; then
        echo "design-registry: no page with a design-meta block for $id r$round -- nothing recorded"
        return 1
    fi
    page="$(jq -r .page <<<"$rec")"; src="$(jq -r .pageSource <<<"$rec")"
    if [[ "$page" == /* ]]; then abs="$page"; else abs="$ROOT/$page"; fi
    meta="$(meta_of "$abs" | jq -Sc --arg o "$option" --arg d "$date_" '. + {finalizedOption: $o, pickDate: $d} | del(.screenshots)')"
    if [[ -z "$meta" ]] || ! write_meta "$abs" "$meta"; then
        echo "design-registry: could not rewrite the design-meta block in $page -- nothing recorded"
        return 1
    fi
    if [[ "$src" == hub ]]; then
        if [[ "$round" == 1 ]]; then dest="$UI_OPTIONS_DIR/$id.html"; else dest="$UI_OPTIONS_DIR/$id-r$round.html"; fi
        if [[ ! -f "$dest" ]]; then
            mkdir -p "$UI_OPTIONS_DIR" && cp "$abs" "$dest" \
                && note="; archived a tracked copy to $(relpath "$dest") (was hub-only)"
        fi
    fi
    # D12: the chosen option in both themes, next to the tracked page
    if [[ $shots -eq 1 ]]; then
        tracked="$abs"; [[ "$src" == hub && -f "${dest:-}" ]] && tracked="$dest"
        if [[ "$round" == 1 ]]; then sdir="$UI_OPTIONS_DIR/screenshots/$id"; else sdir="$UI_OPTIONS_DIR/screenshots/$id-r$round"; fi
        paths="$(shots_for "$tracked" "$sdir" "$option")"
        if [[ -n "$paths" ]]; then
            meta="$(meta_of "$tracked" | jq -Sc --arg p "$paths" '. + {screenshots: ($p | split("\n") | map(select(. != "")))}')"
            write_meta "$tracked" "$meta" && [[ "$tracked" != "$abs" ]] && write_meta "$abs" "$meta"
            note="$note; screenshots in $(relpath "$sdir")"
        else
            note="$note; no screenshots (no Chrome found: set UI_GATE_CHROME, or pass --no-shots)"
        fi
    fi
    echo "design-registry: recorded pick for $id r$round in page $page$note"
}

verb="${1:-}"
[[ $# -gt 0 ]] && shift
case "$verb" in
    index) cmd_index ;;
    find) cmd_find "$@" ;;
    pick) cmd_pick "$@" ;;
    check) cmd_check ;;
    *) usage >&2; exit 2 ;;
esac
