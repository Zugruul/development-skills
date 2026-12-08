#!/usr/bin/env bash
# pup-gate.sh -- the read-only pup preflight and the Datadog SLO reads of monitors-datadog.
#
# Every mode first checks that pup is on PATH and authenticated for the chosen site and org, with
# `pup --no-agent --read-only ... auth status`. Only a successful check runs the SLO list or search
# read. The auth output is inspected for `.authenticated` and never printed: no token, credential or
# auth file is read, printed or stored by this script. On a failure the script prints one fixed
# marker and exits before any SLO read:
#
#   PUP_MISSING    exit 10   pup is not on PATH
#   AUTH_ERROR     exit 11   `pup auth status` failed or gave no readable answer
#   AUTH_REQUIRED  exit 12   pup is not authenticated for the site/org
#
# Modes (all values are arguments, never eval'ed; the probe commands pass them single-quoted):
#   pup-gate.sh auth ORG SITE
#   pup-gate.sh list ORG SITE QUERY TAG NAME_REGEX IDS TAGS SERVICE_TAG LIMIT
#   pup-gate.sh status ORG SITE QUERY TAG NAME_REGEX IDS TAGS SERVICE_TAG LIMIT
#
# The projections keep only id, name, tags, type, target, timeframe, the service value and, for the
# status read, state, SLI, error budget left, budget unit, burn and link. A creator, email, handle or
# description is never in the output. Bash 3.2, jq, pup.
set -uo pipefail

usage() {
    printf 'usage: pup-gate.sh auth ORG SITE | list ORG SITE QUERY TAG NAME_REGEX IDS TAGS SERVICE_TAG LIMIT | status ORG SITE QUERY TAG NAME_REGEX IDS TAGS SERVICE_TAG LIMIT\n' >&2
    exit 2
}

mode="${1:-}"
[ "$#" -gt 0 ] && shift
org="${1:-}"
site="${2:-}"
if [ "$#" -ge 2 ]; then shift 2; else shift "$#"; fi
case "$mode" in
    auth) [ "$#" -eq 0 ] || usage ;;
    list | status)
        [ "$#" -eq 7 ] || usage
        query="$1" tag="$2" name="$3" ids="$4" tags="$5" svc="$6" limit="$7"
        ;;
    *) usage ;;
esac

login_hint() {
    if [ -n "$org" ]; then
        printf 'pup auth login --site %s --org %s' "$site" "$org"
    else
        printf 'pup auth login --site %s' "$site"
    fi
}
session_text() {
    if [ -n "$org" ]; then printf 'org %s' "$org"; else printf 'the default session'; fi
}
status_hint() {
    if [ -n "$org" ]; then
        printf 'pup --no-agent --read-only --org %s auth status --site %s' "$org" "$site"
    else
        printf 'pup --no-agent --read-only auth status --site %s' "$site"
    fi
}
auth_check() {
    local out rc
    if ! command -v pup >/dev/null 2>&1; then
        printf 'PUP_MISSING: pup is not installed on PATH. Install pup, then run %s yourself. The monitor retries on its next check.\n' "$(login_hint)"
        exit 10
    fi
    out="$(pup --no-agent --read-only --org "$org" auth status --site "$site" 2>/dev/null)"
    rc=$?
    if [ "$rc" -ne 0 ]; then
        printf 'AUTH_ERROR: pup could not check authentication for site %s (%s), exit %s. Run %s yourself to see why, then log in if needed. The monitor retries on its next check.\n' \
            "$site" "$(session_text)" "$rc" "$(status_hint)"
        exit 11
    fi
    if ! printf '%s' "$out" | jq -e 'type == "object" and (.authenticated | type == "boolean")' >/dev/null 2>&1; then
        printf 'AUTH_ERROR: pup auth status gave no readable answer for site %s (%s). Run %s yourself to see why, then log in if needed. The monitor retries on its next check.\n' \
            "$site" "$(session_text)" "$(status_hint)"
        exit 11
    fi
    if [ "$(printf '%s' "$out" | jq -r '.authenticated')" != true ]; then
        printf 'AUTH_REQUIRED: pup is not authenticated for site %s (%s). Run %s yourself. The monitor retries on its next check.\n' \
            "$site" "$(session_text)" "$(login_hint)"
        exit 12
    fi
}

case "$mode" in
    auth)
        auth_check
        printf 'OK: pup is installed and authenticated for site %s (%s).\n' "$site" "$(session_text)"
        ;;
    list)
        auth_check
        pup --no-agent --read-only --org "$org" slos list --limit "$limit" --query "$query" --tags-query "$tag" \
            | jq --arg name "$name" --arg ids "$ids" --arg tags "$tags" --arg tag "$tag" --arg svc "$svc" \
              'def tagval($k): [ .[]? | select(startswith($k + ":")) | ltrimstr($k + ":") ] | .[0] // "-"; ($ids | split(",") | map(select(length > 0))) as $idwant | ($tags | split(",") | map(select(length > 0))) as $tagwant | [.data[]? | (.tags // []) as $t | select(($idwant | length) == 0 or (.id as $i | $idwant | index($i) != null)) | select($name == "" or (.name // "" | test($name; "i"))) | select($tag == "" or ($t | index($tag) != null)) | select(($tagwant | length) == 0 or all($tagwant[]; . as $x | $t | index($x) != null)) | {id: (.id // ""), name: (.name // ""), tags: $t, type: (.type // ""), target: (.target_threshold // (.thresholds[0].target // null)), timeframe: (.timeframe // (.thresholds[0].timeframe // "")), service: ($t | tagval($svc))}]'
        exit $?
        ;;
    status)
        auth_check
        search_query="$query"
        if [ -n "$tag" ]; then
            if [ -n "$search_query" ]; then search_query="$search_query $tag"; else search_query="$tag"; fi
        fi
        pup --no-agent --read-only --org "$org" api v1/slo/search -F "page[size]=$limit" -F 'page[number]=0' -F "query=$search_query" \
            | jq --arg name "$name" --arg ids "$ids" --arg tags "$tags" --arg tag "$tag" --arg svc "$svc" --arg site "$site" \
              'def tagval($k): [ .[]? | select(startswith($k + ":")) | ltrimstr($k + ":") ] | .[0] // "-"; ($ids | split(",") | map(select(length > 0))) as $idwant | ($tags | split(",") | map(select(length > 0))) as $tagwant | [.data.attributes.slos[]? | .data as $d | ($d.attributes // {}) as $a | ($a.all_tags // $a.tags // []) as $t | select(($idwant | length) == 0 or ($d.id as $i | $idwant | index($i) != null)) | select($name == "" or ($a.name // "" | test($name; "i"))) | select($tag == "" or ($t | index($tag) != null)) | select(($tagwant | length) == 0 or all($tagwant[]; . as $x | $t | index($x) != null)) | {id: ($d.id // ""), name: ($a.name // ""), tags: $t, type: ($a.slo_type // $a.type // ""), target: ($a.target_threshold // ($a.thresholds[0].target // null)), timeframe: ($a.timeframe // ($a.thresholds[0].timeframe // "")), service: ($t | tagval($svc)), state: (($a.status.state // $a.overall_status[0].state // "no_data") | ascii_upcase | gsub("_"; " ")), sli: ($a.status.sli // $a.overall_status[0].status // null), budget_left: ($a.status.error_budget_remaining // $a.overall_status[0].error_budget_remaining // null), budget_unit: ($a.status.raw_error_budget_remaining.unit // $a.overall_status[0].raw_error_budget_remaining.unit // ""), burn: ($a.burn_rate.level // "no_data"), burn_timeframe: ($a.burn_rate.timeframe // ""), link: ("https://app." + $site + "/slo?slo_id=" + ($d.id // ""))}] | sort_by(.state == "NO DATA", .budget_left // 1000000000)'
        exit $?
        ;;
esac
