#!/usr/bin/env bash
# _ghcache.sh -- shared helper for run-tests.sh's section-*.sh files; sourced by run-tests.sh.
# merge.sh check and sweep read the GitHub facts cache (ghfacts.sh), not gh pr view. A section that
# gives the stub gh's pull requests (gh.json, pr-N.json) calls gh_stub_cache before merge.sh, so the
# cache holds what the timer's fetcher would have read from them.

gh_stub_cache() { # repo stub-dir: <lane folder>/gh-facts.json from the stub's pull requests (a test fixture)
    local d f
    d="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/herdr-graph" || return 0
    mkdir -p "$d" || return 0
    { [ ! -f "$2/gh.json" ] || jq -c '.[] | objects' "$2/gh.json"
      for f in "$2"/pr-*.json; do [ ! -f "$f" ] || jq -c 'objects' "$f"; done; } 2>/dev/null |
        jq -cs --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
            [.[] | select((.url // "") | test("github\\.com/[^/]+/[^/]+/pull/[0-9]+"))
             | . + {_m: (.url | capture("github\\.com/(?<o>[^/]+/[^/]+)/pull/(?<k>[0-9]+)"))}] as $ps
            | {schema: 1, repo: ($ps[0]._m.o // "o/r"), fetched_at: $now, ok_at: $now, stale_since: null, error: null,
               prs: (reduce $ps[] as $p ({}; .[$p._m.k] = ($p | del(._m)
                   | . + {mergeable: (.mergeable // ""), checks: (.statusCheckRollup // []),
                          mergedBy: (.mergedBy // "" | if type == "object" then .login // "" else . end)}))),
               branches: {}, foreign: {}}' >"$d/gh-facts.json.tmp" && mv "$d/gh-facts.json.tmp" "$d/gh-facts.json"
}
