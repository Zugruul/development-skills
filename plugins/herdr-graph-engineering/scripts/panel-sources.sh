#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# panel-sources.sh -- the lane folders the Ink panel reads, one absolute path per line: the
# <git-common-dir>/herdr-graph folder of each repository lane_repos finds (Herdr workspaces and
# panes, the repository registry, this folder), only when that folder exists. Each repository once.
# The Ink panel runs it at its start and when the registry changes, never on a timer.
# Usage: panel-sources.sh
# bash 3.2 (macOS), Linux and WSL. Needs jq and git; herdr when it is on PATH.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"

[ "$#" -eq 0 ] || usage "panel-sources.sh"
require_tools jq git

while IFS= read -r repo; do
    [ -n "$repo" ] || continue
    dir="$(lane_dir "$repo" 2>/dev/null)" || continue
    [ -d "$dir" ] && printf '%s\n' "$dir"
done < <(lane_repos) | awk '!seen[$0]++'
exit 0
