#!/usr/bin/env bash
# _ghcache.sh -- shared helper for run-tests.sh's section-*.sh files; sourced by run-tests.sh.
# merge.sh check and sweep read the GitHub facts cache (ghfacts.sh), not gh pr view. A section that
# gives the stub gh's pull requests (gh.json, pr-N.json) calls gh_stub_cache before merge.sh, so the
# cache holds what the timer's fetcher reads from them: the real fetcher (gh_fill of _lib.sh) asks
# the stub gh with its batched query.

gh_stub_cache() { # repo stub-dir: <lane folder>/gh-facts.json filled by ghfacts.sh fetch from the stub gh
    local c stub
    c="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/herdr-graph/gh-facts.json"
    # a section changes what GitHub never changes (a fixture): a merged pull request put back to
    # open, or another annotation of a completed check run. The cache forgets both: the pull
    # request whose state the stub changed, and every billing verdict
    if [ -f "$c" ]; then
        stub="$({ [ ! -f "$2/gh.json" ] || jq -c '.[] | objects' "$2/gh.json"
            for f in "$2"/pr-*.json; do [ ! -f "$f" ] || jq -c 'objects' "$f"; done; } 2>/dev/null | jq -cs 'map({(.url // ""): (.state // "")}) | add // {}')"
        jq --argjson s "$stub" 'del(.billing) | .prs |= with_entries(select(.value.url as $u | ($s[$u] // .value.state) == .value.state))' "$c" >"$c.tmp" 2>/dev/null &&
            mv "$c.tmp" "$c"
    fi
    (cd "$1" 2>/dev/null && GH_STUB_DIR="$2" GRAPH_GH="$FIX/stub-gh/gh" gh_fill "$1")
}
