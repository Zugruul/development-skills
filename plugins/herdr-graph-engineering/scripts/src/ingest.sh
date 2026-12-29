#!/usr/bin/env bash
# src/ingest.sh -- sourced by ingest.sh (after src/common.sh); not run by itself.
# The ingest lane's rules that more than one command reads: the slug rules, the settings with their
# spec defaults and checks, the folders, the clock and the item file names (references/ingest.md).
# shellcheck disable=SC2016,SC2034

INGEST_RESERVED="index archive tmp"
# the per-lane settings and their defaults (the spec); lane-pattern, fetch-timeout and error-ask-after
# are this plugin's own additions (references/ingest.md, "Settings")
INGEST_DEFAULTS='{"buffer-size": 10, "refill-below": 3, "poll-every": "15m", "order": "priority",
    "max-active": 1, "max-starts-per-hour": 2, "max-active-per-source": "off", "idle-trigger": "idle",
    "mode": "propose", "epic-expand": "on", "archive-retain": "30d", "archive-compact": "on",
    "writeback": "lifecycle", "lane-pattern": "pair", "fetch-timeout": "120s", "error-ask-after": 3, "profile": "off", "statuses": "", "owner": "me", "board-done-days": 14}'
INGEST_KEYS="buffer-size refill-below poll-every order max-active max-starts-per-hour max-active-per-source idle-trigger mode epic-expand archive-retain archive-compact writeback lane-pattern fetch-timeout error-ask-after profile statuses owner board-done-days"
# the built-in presets (a custom source slug takes plugin-ingest-command)
INGEST_PRESETS="plugin-ingest-github-issues plugin-ingest-jira plugin-ingest-clickup plugin-ingest-clickup-connector plugin-ingest-command"

# ingest_slug_problem NAME: prints why NAME is no good slug, nothing when it is one
ingest_slug_problem() {
    local s="$1" w
    [ -n "$s" ] || { echo "empty"; return 0; }
    case "$s" in *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) echo "lowercase a-z, 0-9 and - only"; return 0 ;; esac
    case "$s" in -* | *-) echo "no dash at the start or end"; return 0 ;; esac
    [ "${#s}" -le 48 ] || { echo "at most 48 characters (${#s})"; return 0; }
    for w in $INGEST_RESERVED; do [ "$s" != "$w" ] || { echo "reserved (index, archive and tmp are)"; return 0; }; done
    return 0
}

# ingest_slug TEXT [MAX]: a slug of TEXT, at most MAX characters (48)
ingest_slug() {
    printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sed -e 's/[^a-z0-9][^a-z0-9]*/-/g' -e 's/^-*//' -e 's/-*$//' |
        cut -c1-"${2:-48}" | LC_ALL=C sed -e 's/-*$//'
}

ingest_root() { printf '%s/ingest\n' "$(lane_dir "$1")"; }

# the clock, epoch seconds (HERDR_GRAPH_CLOCK in tests)
ingest_now() { printf '%s\n' "${HERDR_GRAPH_CLOCK:-$(date -u +%s)}"; }
ingest_iso() { jq -rn --argjson t "$1" '$t | todate'; }
# the sortable UTC stamp of an epoch: 20261205t150412z
ingest_ts() { jq -rn --argjson t "$1" '$t | strftime("%Y%m%dt%H%M%Sz")'; }

# ingest_secs DURATION: seconds of 90, 90s, 15m, 2h or 30d; fails on anything else
ingest_secs() {
    case "$1" in
        '' | *[!0-9smhd]*) return 1 ;;
        *[0-9]) printf '%s\n' "$1" ;;
        *s) case "${1%s}" in '' | *[!0-9]*) return 1 ;; *) printf '%s\n' "${1%s}" ;; esac ;;
        *m) case "${1%m}" in '' | *[!0-9]*) return 1 ;; *) printf '%s\n' "$((${1%m} * 60))" ;; esac ;;
        *h) case "${1%h}" in '' | *[!0-9]*) return 1 ;; *) printf '%s\n' "$((${1%h} * 3600))" ;; esac ;;
        *d) case "${1%d}" in '' | *[!0-9]*) return 1 ;; *) printf '%s\n' "$((${1%d} * 86400))" ;; esac ;;
        *) return 1 ;;
    esac
}

# ingest_value_problem KEY VALUE: prints why VALUE is no good for KEY, nothing when it is
ingest_value_problem() {
    local k="$1" v="$2" n
    case "$k" in
        buffer-size | max-active | max-starts-per-hour | error-ask-after)
            case "$v" in '' | *[!0-9]*) echo "a whole number of 1 or more" ;; *) [ "$v" -ge 1 ] || echo "a whole number of 1 or more" ;; esac ;;
        refill-below)
            case "$v" in '' | *[!0-9]*) echo "a whole number of 0 or more" ;; esac ;;
        poll-every | fetch-timeout)
            n="$(ingest_secs "$v")" && [ "$n" -ge 1 ] || echo "a time: 90s, 15m, 2h or 1d" ;;
        order) case "$v" in priority | oldest | source) ;; *) echo "priority, oldest or source" ;; esac ;;
        max-active-per-source)
            case "$v" in off) ;; '' | *[!0-9]*) echo "off or a whole number of 1 or more" ;; *) [ "$v" -ge 1 ] || echo "off or a whole number of 1 or more" ;; esac ;;
        idle-trigger)
            case "$v" in idle) ;; "below "*) case "${v#below }" in '' | *[!0-9]*) echo "idle, or below N (N a whole number)" ;; esac ;; *) echo "idle, or below N (N a whole number)" ;; esac ;;
        mode) case "$v" in propose | auto) ;; *) echo "propose or auto" ;; esac ;;
        epic-expand | archive-compact) case "$v" in on | off) ;; *) echo "on or off" ;; esac ;;
        archive-retain)
            case "$v" in
                *d) case "${v%d}" in '' | *[!0-9]*) echo "days (30d) or a count (50) of 1 or more" ;; esac ;;
                '' | *[!0-9]*) echo "days (30d) or a count (50) of 1 or more" ;;
                *) [ "$v" -ge 1 ] || echo "days (30d) or a count (50) of 1 or more" ;;
            esac ;;
        statuses) [ -z "$v" ] || { printf "%s" "$v" | awk -F, '{ for (i = 1; i <= NF; i++) { s = $i; gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); if (s == "") bad = 1; else if (s ~ /^@/ && s !~ /^@(not-started|active|done|closed)$/) bad = 1 } } END { exit bad }' || echo "a list of status names and groups (@not-started, @active, @done, @closed), separated by commas, with no empty name"; } ;;
        owner) case "$v" in me | everyone) ;; *) printf "%s" "$v" | grep -Eq "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$" || echo "me, everyone, or one member handle (letters, digits and . _ -)" ;; esac ;;
        board-done-days) case "$v" in "" | *[!0-9]*) echo "a whole number of days, 1 or more" ;; *) [ "$v" -ge 1 ] || echo "a whole number of days, 1 or more" ;; esac ;;
        profile) case "$v" in off | claude | codex | opencode) ;; *) echo "off, or the agent kind whose allowed profile runs the adapter: claude, codex or opencode" ;; esac ;;
        writeback) case "$v" in lifecycle | none) ;; *) echo "lifecycle (the repository's lifecycle sets the statuses) or none (read only)" ;; esac ;;
        lane-pattern) [ "$(slug "$v")" = "$v" ] && [ -n "$v" ] || echo "a pattern name" ;;
        *) echo "UNKNOWN" ;;
    esac
}

# ITEM_ORDER_JQ: def item_order($o): an array of items sorted by the order setting. priority: the
# lowest number first, no priority last, then the oldest update, then the adapter's own order
# (rank); oldest: the oldest update first; source: the adapter's own order
ITEM_ORDER_JQ='
    def item_order($o):
        if $o == "priority" then sort_by([(.priority | if type == "number" then . else 1e9 end), (.updated_at // "~"), (.rank // 0), (.file // "")])
        elif $o == "oldest" then sort_by([(.updated_at // "~"), (.rank // 0), (.file // "")])
        else sort_by([(.rank // 0), (.file // "")]) end;'
