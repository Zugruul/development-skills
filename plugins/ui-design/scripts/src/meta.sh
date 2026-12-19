#!/usr/bin/env bash
# meta.sh -- sourced helper: read and rewrite an options page's design-meta block,
#   <script type="application/json" id="design-meta">{...}</script>
# Used by design-registry.sh and ui-options.sh. Not runnable standalone.

# meta_of <html> — the design-meta block's JSON, or nothing (no block, or
# one that does not parse).
meta_of() {
    local raw
    raw="$(awk 'BEGIN { RS = "\001" }
        {
            if (!match($0, /<script[^>]*[^A-Za-z0-9_]id="design-meta"[^>]*>/)) exit 1
            rest = substr($0, RSTART + RLENGTH)
            end = index(rest, "</script>")
            if (!end) exit 1
            printf "%s", substr(rest, 1, end - 1)
            exit 0
        }' "$1" 2>/dev/null)" || return 0
    jq -ce 'select(type == "object")' <<<"$raw" 2>/dev/null || true
}

# write_meta <html> <json> — replace the block's JSON in place, keeping every
# other byte of the page.
write_meta() {
    local tmp
    tmp="$(mktemp "${1}.XXXXXX")" || return 1
    if NEW_BLOCK="<script type=\"application/json\" id=\"design-meta\">$2</script>" awk 'BEGIN { RS = "\001" }
        {
            if (!match($0, /<script[^>]*[^A-Za-z0-9_]id="design-meta"[^>]*>/)) exit 1
            start = RSTART
            rest = substr($0, RSTART + RLENGTH)
            end = index(rest, "</script>")
            if (!end) exit 1
            printf "%s%s%s", substr($0, 1, start - 1), ENVIRON["NEW_BLOCK"], substr(rest, end + 9)
        }' "$1" >"$tmp"; then
        mv "$tmp" "$1"
    else
        rm -f "$tmp"
        return 1
    fi
}
