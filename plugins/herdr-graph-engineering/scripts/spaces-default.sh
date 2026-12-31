#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# spaces-default.sh -- Herdr's spaces list as Herdr makes it (docs/herdr-lists.md, "The spaces list").
#
# Usage:
#   spaces-default.sh [--replace]   takes the epic rows of an older release out of Herdr's configuration, loads it and
#                                   clears their texts. Rows that hold more than the old texts: exit 6 (OWN ROWS), and
#                                   --replace takes all of them out, only after the user's yes
#
# It changes only the rows of [ui.sidebar.spaces] (src/herdrcfg.sh: the backup, the check, the way back when Herdr
# refuses the file). A table with nothing else in it goes away too. The order of the spaces stays: Herdr keeps it, and
# the user can drag them. Exit 1: nothing changed. Needs jq and yq. bash 3.2, Linux, macOS, WSL.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/lists.sh
. "$HERE/src/lists.sh"
# shellcheck source=src/herdrcfg.sh
. "$HERE/src/herdrcfg.sh"
replace=0
case "$#:${1:-}" in 0:) ;; 1:--replace) replace=1 ;; *) echo "usage: spaces-default.sh [--replace]" >&2; exit 2 ;; esac
for t in jq yq; do command -v "$t" >/dev/null 2>&1 || { echo "spaces-default.sh needs $t" >&2; exit 1; }; done
herdrcfg_load
epoch_guard

# clear_texts: the texts of the old rows go away; Herdr would keep them until it stops
clear_texts() {
    local snap w
    herdr_bin && snap="$(hx api snapshot 2>/dev/null)" || return 0
    while IFS= read -r w; do
        [ -z "$w" ] || hx workspace report-metadata "$w" --source herdr-graph-lists --clear-token epic_head --clear-token epic_row </dev/null >/dev/null 2>&1
    done < <(jq -r '(.result.snapshot // .result).workspaces[]? | select((.tokens.epic_head // .tokens.epic_row) != null) | .workspace_id' <<<"$snap" 2>/dev/null)
}

# none, old (each cell is a text of the old rows) or mixed
# shellcheck disable=SC2016  # a jq program
kind="$(jq -r '[.ui.sidebar?.spaces?.rows? // [] | .. | if type == "object" then .token // empty else strings end | select(startswith("$"))] as $t
    | [.ui.sidebar?.spaces?.rows? // [] | .[]? | if type == "array" then .[] else . end | if type == "object" then .token // "" else . end] as $cells
    | if any($t[]; IN("$epic_head", "$epic_row")) | not then "none" elif all($cells[]; IN("$epic_head", "$epic_row")) then "old" else "mixed" end' <<<"$JS")" || exit 1
if [ "$kind" = none ]; then
    clear_texts
    printf 'UNCHANGED: %s has no epic rows of this plugin for the spaces list.\n' "$CFG"
    exit 0
fi
if [ "$kind" = mixed ] && [ "$replace" = 0 ]; then
    printf 'OWN ROWS: %s has the old epic rows together with rows of the user in [ui.sidebar.spaces]. Nothing changed. Ask the user; after a yes: spaces-default.sh --replace\n' "$CFG"
    jq -r '"rows = \(.ui.sidebar.spaces.rows | tojson)"' <<<"$JS"
    exit 6
fi
herdrcfg_rows spaces spaces-default "" 0 1
printf 'APPLIED: the spaces list is as Herdr makes it. The epic rows are out of %s\nBACKUP %s\n' "$CFG" "$B"
if [ "$RELOAD" = down ]; then printf 'Herdr is not running: the list shows at the next start.\n'
else
    [ -z "$WHY" ] || printf 'NOTE Herdr says: %s\n' "$WHY"
    clear_texts
fi
exit 0
