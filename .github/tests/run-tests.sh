#!/usr/bin/env bash
# shellcheck disable=SC2329  # the sourced section files call the helpers
# run-tests.sh -- tests of the repository's own scripts: install-skills.sh, the release
# scripts and .github/scripts/check-marketplaces.sh. Hermetic: temporary folders stand in for the
# project, the home folder and the client config folders; nothing real is touched.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC2034  # REPO is used by the section-*.sh files
REPO="$(cd "$HERE/../.." && pwd)"
fails=0
# a command that does not exist (an undefined assertion) is a failure, also inside $(...):
# the log file counts the ones a subshell lost
CNF_LOG="$(mktemp)"
command_not_found_handle() {
    echo "FAIL command not found: $1" >&2
    echo "$1" >>"$CNF_LOG"
    return 127
}

check() { # name  expected-substring  actual-output
    if grep -qF -- "$2" <<<"$3"; then
        echo "ok   $1"
    else
        echo "FAIL $1 — expected to contain: $2"
        echo "     got: $(head -3 <<<"$3")"
        fails=$((fails + 1))
    fi
}

check_rc() { # name  expected-exit-code  actual-exit-code
    if [[ "$2" -eq "$3" ]]; then
        echo "ok   $1"
    else
        echo "FAIL $1 — expected exit $2, got $3"
        fails=$((fails + 1))
    fi
}

check_absent() { # name  forbidden-substring  actual-output
    if grep -qF -- "$2" <<<"$3"; then
        echo "FAIL $1 — must NOT contain: $2"
        fails=$((fails + 1))
    else
        echo "ok   $1"
    fi
}

# data_rules_none CONFIG-DIR: a confirmed herdr-graph-engineering rule file with answer none in that
# XDG_CONFIG_HOME, as its setup writes it. Before the data rules are set no ingest lane and no monitor
# read of an outside system runs, so the sections that run those presets need one.
data_rules_none() {
    local f="$1/herdr-graph/data-rules.yaml" h
    mkdir -p "$1/herdr-graph" && chmod 700 "$1/herdr-graph"
    printf 'version: 1\nanswer: none\norchestrator: blind\n' >"$f"
    h="$(yq -o=json '.' "$f" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T00:00:00Z", "via": "terminal", "words": "none", "hash": strenv(H)}' "$f"
    chmod 600 "$f"
}

# bash 3.2 (macOS /bin/bash) has no command_not_found_handle: there each section's stderr is kept
# and bash's own "<name>: command not found" lines of this shell and its $(...) count instead
SEC_ERR="$(mktemp)"
for section in "$HERE"/section-*.sh; do
    if [ "${BASH_VERSINFO[0]}" -ge 4 ]; then
        # shellcheck source=/dev/null
        source "$section"
    else
        # shellcheck source=/dev/null
        source "$section" 2>"$SEC_ERR"
        cat "$SEC_ERR" >&2
        sed -n "s/^.*: line [0-9]*: \([^:]*\): command not found$/\1/p" "$SEC_ERR" | while IFS= read -r c; do
            echo "FAIL command not found: $c" >&2
            echo "$c" >>"$CNF_LOG"
        done
    fi
done
rm -f "$SEC_ERR"

fails=$((fails + $(wc -l <"$CNF_LOG" | tr -d " ")))
rm -f "$CNF_LOG"
echo "---"
if [[ "$fails" -eq 0 ]]; then
    echo "ALL PASS"
    exit 0
else
    echo "$fails FAILURE(S)"
    exit 1
fi
