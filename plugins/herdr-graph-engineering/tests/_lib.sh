#!/usr/bin/env bash
# _lib.sh -- shared helpers for run-tests.sh's section-*.sh files.
# Sourced once by run-tests.sh, after it sets HERE/PLUGIN/fails and before
# any section-*.sh is sourced. Not runnable standalone.

check() { # name  expected-substring  actual-output
    if grep -qF -- "$2" <<<"$3"; then
        echo "ok   $1"
    else
        echo "FAIL $1 — expected to contain: $2"
        echo "     got: $(head -3 <<<"$3")"
        fails=$((fails + 1))
    fi
}

# scratch_prune REPO: git worktree prune, only in a test's own scratch repository in the temp folder.
# A bare `git -C "$X" worktree prune` with X empty prunes the current folder's repository: from a lane
# worktree, the user's real one, whose record folders may hold another tool's data.
scratch_prune() {
    local t="${TMPDIR:-/tmp}"
    t="${t%/}"
    case "$1" in "$t"/?* | /tmp/?*) ;; *) echo "scratch_prune: refused, not in the temp folder: '$1'" >&2; return 1 ;; esac
    [ -d "$1/.git" ] || { echo "scratch_prune: refused, no main checkout: $1" >&2; return 1; }
    git -C "$1" worktree prune
}

check_rc() { # name  expected-exit-code  actual-exit-code
    if [[ "$2" -eq "$3" ]]; then
        echo "ok   $1"
    else
        echo "FAIL $1 — expected exit $2, got $3"
        fails=$((fails + 1))
    fi
}

check_eq() { # name  expected-exact-output  actual-output
    if [[ "$2" == "$3" ]]; then
        echo "ok   $1"
    else
        echo "FAIL $1 — expected exactly:"
        printf '%s\n' "$2" | sed 's/^/     want|/'
        printf '%s\n' "$3" | sed 's/^/     got |/'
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

lane_done() { # lane-file: the lane DONE, as the engine records it once the definition of done holds
    # (a test fixture: no command records done by hand)
    yq -i '.state = "done" | .state_since = "2026-01-01T00:00:00Z" | .history += ["2026-01-01T00:00:00Z state " + (.state // "working") + " -> done: test fixture"]' "$1"
}

lane_close_fixture() { # runner repo lane: close a lane the checked way (a test fixture): DONE, not
    # paused, its own PR not open, the user's yes. The runner is the section's script function.
    local f
    f="$(git -C "$2" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/$3.yaml"
    if [ -f "$f" ]; then
        [ "$(yq -r '.state // ""' "$f")" = "done" ] || lane_done "$f"
        yq -i 'del(.paused) | (select((.pr // "") != "" and ((.facts.pr.state // "") | test("^(MERGED|CLOSED)$") | not)) | .facts.pr.state) = "CLOSED"' "$f"
    fi
    HERDR_GRAPH_ENGINE_CLOSE=1 "$1" lane close --repo "$2" --lane "$3" --permission "test fixture"
}

lane_nudged_fixture() { # runner repo lane node: the node's current run was nudged once already (the
    # note engine.sh nudge_stopped writes, #716), so a stopped agent stays stopped for the orchestrator
    # and no tick prompts it again (a test fixture, written with no tick)
    local f run
    f="$(git -C "$2" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/$3.yaml"
    run="$(yq -r ".nodes[\"$4\"].run // \"\"" "$f")"
    HERDR_GRAPH_IN_TICK=1 "$1" lane note --repo "$2" --lane "$3" --node "$4" --text "nudged $4 run $run" >/dev/null
}

lane_closed_file() { # repo lane: an old lane file closed while it was open (before only a DONE lane
    # could close): moved to closed/ with its state, as old data
    local d
    d="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
    mkdir -p "$d/closed"
    yq -i '.history += ["2026-01-01T00:00:00Z state " + (.state // "working") + " -> closed: test fixture (old data)"] | .state = "closed"' "$d/$2.yaml"
    mv "$d/$2.yaml" "$d/closed/$2.yaml"
}

gh_fill() { # [repo]: the GitHub facts cache of the repository (else the current folder's) filled now
    # from the stub gh, as the timer's fetcher fills it (ghfacts.sh fetch; a test fixture): its
    # interval and backoff cleared
    local f
    f="$(git -C "${1:-.}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/herdr-graph/gh-facts.json"
    [ ! -f "$f" ] || { jq '.fetched_at = null' "$f" >"$f.tmp" && mv "$f.tmp" "$f"; }
    # the backoff lives in status.json and in the gh budget file (#668)
    rm -f "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/gh/status.json" "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/gh/budget"
    bash "$PLUGIN/scripts/ghfacts.sh" fetch >/dev/null 2>&1
}

gh_run() { # script args...: a plugin script, run as the section's runner runs it; an engine tick
    # first gets the facts cache filled (gh_fill) and acts as the timer's tick does (--act)
    local s="$1" a r=""
    shift
    if [ "$s" = engine ] && [ "${1:-}" = tick ]; then
        for a in "$@"; do [ "$r" != next ] || r="$a"; [ "$a" != --repo ] || r=next; done
        [ "$r" != next ] || r=""
        gh_fill "$r"
        shift
        set -- tick --act "$@"
    fi
    bash "$PLUGIN/scripts/$s.sh" "$@"
}

fixture_posted() { # lane-file node: a post step's verified post, as post-check.sh records it with
    # lane.sh posted (a test fixture), so a fixture that records every node done may record it too.
    # Nothing for a node that is no poster.
    N="$2" yq -i '(select(.graph[strenv(N)].agent == "poster") | .nodes[strenv(N)].posted) = {"run": (.nodes[strenv(N)].run // ""), "review": "https://github.com/o/r/pull/1#pullrequestreview-1", "urls": []}' "$1"
}

plugin_docs() { # the plugin's human docs: the quick start README.md and every reference page under docs/
    cat "$PLUGIN/README.md" "$PLUGIN"/docs/*.md
}

# data_rules_none CONFIG-DIR: a confirmed rule file with answer none in that XDG_CONFIG_HOME, as the
# setup writes it (a test fixture): the sections that read outside systems (ingest, monitor reads,
# feeders) run on a computer whose data rules are set (references/data-rules.md)
data_rules_none() {
    local f="$1/herdr-graph/data-rules.yaml" h
    mkdir -p "$1/herdr-graph" && chmod 700 "$1/herdr-graph"
    printf 'version: 1\nanswer: none\norchestrator: blind\n' >"$f"
    h="$(yq -o=json '.' "$f" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T00:00:00Z", "via": "terminal", "words": "none", "hash": strenv(H)}' "$f"
    chmod 600 "$f"
}

# touch_at EPOCH FILE...: sets the files' times to EPOCH seconds; GNU touch -d @EPOCH, else BSD
# (macOS) touch -t from date -r (both local time)
touch_at() {
    local e="$1"
    shift
    touch -d "@$e" "$@" 2>/dev/null || touch -t "$(date -r "$e" +%Y%m%d%H%M.%S)" "$@"
}

# utc_at EPOCH [FORMAT]: EPOCH seconds as UTC text (default 2026-01-02T03:04:05Z); GNU date -d @EPOCH,
# else BSD (macOS) date -r
utc_at() {
    date -u -d "@$1" "+${2:-%Y-%m-%dT%H:%M:%SZ}" 2>/dev/null || date -u -r "$1" "+${2:-%Y-%m-%dT%H:%M:%SZ}"
}

# kill9_tree PID: KILL for PID, then for every process under it (listed first: once PID is gone they
# have no parent to find them by). A test that kills a gate or a loop with -9 to fake a crash stops its
# children too, so none is left at the section's end (run-tests.sh: LEFTOVER)
kill9_tree() {
    local kids
    kids="$(ps -A -o pid=,ppid= 2>/dev/null | awk -v top="$1" '{ kid[$2] = kid[$2] " " $1 }
        END { n = 1; q[1] = top; while (n > 0) { p = q[n]; n--; m = split(kid[p], k, " "); for (i = 1; i <= m; i++) { print k[i]; n++; q[n] = k[i] } } }')"
    kill -9 "$1" 2>/dev/null
    # shellcheck disable=SC2086  # a list of pids
    [ -z "$kids" ] || kill -9 $kids 2>/dev/null
    return 0
}

# stop_loops [DIR]: stops every engine loop whose loop.pid lies under DIR (default: the section's
# scratch, TMPDIR) and waits up to 5 s for each to end. A start.sh, resume.sh or hook under test starts
# the loop; the section stops it before its end, so none is left (run-tests.sh: LEFTOVER)
stop_loops() {
    local f p i
    while IFS= read -r f; do
        p="$(cat "$f" 2>/dev/null)"
        [ -n "$p" ] && ps -p "$p" -o args= 2>/dev/null | grep -q 'engine\.sh loop' || continue
        kill "$p" 2>/dev/null
        i=0
        while kill -0 "$p" 2>/dev/null && [ "$i" -lt 25 ]; do sleep 0.2; i=$((i + 1)); done
    done < <(find "${1:-$TMPDIR}" -name loop.pid -path '*/herdr-graph/*' 2>/dev/null)
    return 0
}
