#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# baseline.sh -- one shared run of a gate command per main commit, so lanes do not each run the
# full suite on main to compare failures.
# Usage:
#   baseline.sh run     [--repo DIR] [--ref REF] [--cmd CMD] [--force] [--timeout S]
#       run CMD once on the commit REF names (default origin/main, else main), in a shared clone
#       outside the checkout, and keep its FAIL list; a kept list is reused, and a run another
#       lane started is waited for (S seconds, default 7200), never started twice
#   baseline.sh show    [--repo DIR] [--ref REF] [--cmd CMD]
#       print the kept list's path; exit 3 when there is none
#   baseline.sh compare [--repo DIR] [--ref REF] [--cmd CMD] --log LOG [--exit N]
#       compare a gate log with the baseline of the branch's main commit (git merge-base HEAD REF);
#       N is the gate's exit code: a failed gate whose log has no FAIL line is unknown, not clean;
#       without N, a log with no FAIL, ok or ALL PASS line (a crash before any test) is unknown
# CMD defaults to the repository's gate setting (.herdr-graph/settings.yaml, key gate).
# The lists live outside every repository, per user, by repository, commit and command:
#   ${XDG_CACHE_HOME:-~/.cache}/herdr-graph/baselines/<repo key>/<commit>-<command key>.fails
# with .json (exit, counts, times) and .log beside it. A FAIL name is the line without its
# "FAIL "/"not ok" start, cut before " — " (a check's detail) and with temp paths made equal.
# Prints:
#   BASELINE <commit> EXIT=<n> <n> FAIL: <file>          a new run
#   BASELINE CACHED <commit> <n> FAIL: <file>            the kept list
#   NEW FAIL <name>                                      (compare) failing here, not on main
#   VS MAIN <commit>: <n> new FAIL, <n> also on main, <n> fixed (baseline: <file>)
#   VS MAIN <commit>: unknown (the gate failed, EXIT=<n>, with no FAIL line; read <log>)
#   VS MAIN <commit>: unknown (no FAIL, ok or ALL PASS line; read <log>)
#   NO BASELINE <commit>: baseline.sh run --repo DIR --ref <commit> --cmd ...
#   NO LOG: <log>                                        (compare) the log is missing or unreadable
# Exit codes: 0 ok (compare: no new failure), 1 compare: new failures / error, 2 usage,
# 3 no baseline, 4 compare: unknown (a failed gate without FAIL lines), 5 timed out waiting for
# another lane's run.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/gatefile.sh
. "$HERE/src/gatefile.sh"

USAGE="baseline.sh run|show|compare [--repo DIR] [--ref REF] [--cmd CMD] [--log LOG] [--exit N] [--force] [--timeout S]"
mode="${1:-}"
case "$mode" in run | show | compare) shift ;; *) usage "$USAGE" ;; esac
repo="$(pwd)" ref="" cmd="" log="" gexit="" force=0 timeout=7200
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --ref) need_value "$1" $#; ref="$2"; shift 2 ;;
        --cmd) need_value "$1" $#; cmd="$2"; shift 2 ;;
        --log) need_value "$1" $#; log="$2"; shift 2 ;;
        --exit) need_value "$1" $#; gexit="$2"; shift 2 ;;
        --timeout) need_value "$1" $#; timeout="$2"; shift 2 ;;
        --force) force=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
case "$timeout" in '' | *[!0-9]*) usage "$USAGE" ;; esac
[ "$mode" != compare ] || [ -n "$log" ] || usage "$USAGE"
case "$gexit" in *[!0-9]*) usage "$USAGE" ;; esac
# a log that cannot be read is no comparison (never "0 new FAIL")
[ "$mode" != compare ] || { [ -f "$log" ] && [ -r "$log" ]; } || die "NO LOG: $log" 1
git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || die "NOT A REPOSITORY: $repo" 1
if [ -z "$ref" ]; then
    if git -C "$repo" rev-parse -q --verify origin/main >/dev/null; then ref=origin/main; else ref=main; fi
fi
[ -n "$cmd" ] || cmd="$(repo_setting gate "$repo" 2>/dev/null)"
[ -n "$cmd" ] || die "NO COMMAND: pass --cmd, or set the repository's gate setting" 2

sha="$(git -C "$repo" rev-parse -q --verify "$ref^{commit}")" || die "NO COMMIT: $ref" 1
# compare: the main commit this branch stands on
if [ "$mode" = compare ]; then
    sha="$(git -C "$repo" merge-base HEAD "$sha")" || die "NO MERGE BASE: HEAD and $ref" 1
fi
key() { printf '%s' "$1" | cksum | awk '{print $1}'; }
common="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir)"
dir="${XDG_CACHE_HOME:-$HOME/.cache}/herdr-graph/baselines/$(key "$common")"
base="$dir/$sha-$(key "$cmd")"

# FAIL names of a log, one per line, sorted, each once; fails when the log cannot be read
names() { # log
    local plain
    [ -r "$1" ] && plain="$(gate_plain "$1")" || return 1
    { grep -E "$GATE_FAIL_RE" <<<"$plain" || [ $? -eq 1 ]; } | sed -E 's/^(FAIL|not ok)[[:space:]]*//; s/ — .*$//' |
        sed -E "s#(/private)?(${TMPDIR:-/tmp}|/tmp)/tmp\\.[A-Za-z0-9]+#<tmp>#g" | LC_ALL=C sort -u
}
cached() { [ -f "$base.fails" ] && [ -f "$base.json" ]; }
count() { grep -c . "$base.fails" 2>/dev/null | tr -d ' '; }

case "$mode" in
show)
    cached || { printf 'NO BASELINE %s\n' "$sha"; exit 3; }
    printf '%s\n' "$base.fails"; exit 0 ;;
compare)
    if ! cached; then
        printf 'NO BASELINE %s: baseline.sh run --repo %s --ref %s --cmd %q\n' "$sha" "$repo" "$sha" "$cmd"
        exit 3
    fi
    mine="$(names "$log")" || die "NO LOG: $log (could not read it)" 1
    if [ -z "$mine" ] && [ -n "$gexit" ] && [ "$gexit" != 0 ]; then
        printf 'VS MAIN %s: unknown (the gate failed, EXIT=%s, with no FAIL line; read %s)\n' "$sha" "$gexit" "$log"
        exit 4
    fi
    # without the exit code: a log that shows no test result at all is no clean comparison
    if [ -z "$mine" ] && [ -z "$gexit" ] && ! gate_plain "$log" | grep -qE "$GATE_OK_RE|^ALL PASS"; then
        printf 'VS MAIN %s: unknown (no FAIL, ok or ALL PASS line; read %s)\n' "$sha" "$log"
        exit 4
    fi
    new="$(LC_ALL=C comm -23 <(printf '%s\n' "$mine" | grep .) "$base.fails")"
    both="$(LC_ALL=C comm -12 <(printf '%s\n' "$mine" | grep .) "$base.fails")"
    fixed="$(LC_ALL=C comm -13 <(printf '%s\n' "$mine" | grep .) "$base.fails")"
    n() { grep -c . <<<"$1" | tr -d ' '; }
    [ -z "$new" ] || while IFS= read -r t; do printf 'NEW FAIL %s\n' "$t"; done <<<"$new"
    printf 'VS MAIN %s: %s new FAIL, %s also on main, %s fixed (baseline: %s)\n' "$sha" "$(n "$new")" "$(n "$both")" "$(n "$fixed")" "$base.fails"
    [ -z "$new" ] ;
    exit $? ;;
esac

# run: one at a time per commit and command; a second lane waits for the first and reuses it
mkdir -p "$dir" || die "NOT WRITABLE: $dir" 1
held="" work=""
release() { [ -z "$held" ] || rm -rf "$held"; [ -z "$work" ] || rm -rf "$work"; }
trap release EXIT
end=$((SECONDS + timeout))
while :; do
    if [ "$force" -eq 0 ] && cached; then
        printf 'BASELINE CACHED %s %s FAIL: %s\n' "$sha" "$(count)" "$base.fails"; exit 0
    fi
    if mkdir "$base.lock" 2>/dev/null; then
        printf '%s\n' "$$" >"$base.lock/pid"; held="$base.lock"; break
    fi
    pid="$(cat "$base.lock/pid" 2>/dev/null)"
    # a lock whose run is gone is taken over
    if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then rm -rf "$base.lock"; continue; fi
    [ "$SECONDS" -lt "$end" ] || die "TIMEOUT: another run of this baseline (pid ${pid:-?}) did not finish in ${timeout}s" 5
    sleep 1
done
# another lane may have finished it between the check and the lock
[ "$force" -eq 0 ] && cached && { printf 'BASELINE CACHED %s %s FAIL: %s\n' "$sha" "$(count)" "$base.fails"; exit 0; }

# a shared clone (the objects are borrowed, nothing is copied) at the commit, outside the checkout
work="$(mktemp -d "${TMPDIR:-/tmp}/herdr-baseline.XXXXXX")" || die "NO TEMP FOLDER" 1
if ! { git clone -q --shared --no-checkout "$common" "$work/c" 2>/dev/null && git -C "$work/c" checkout -q --detach "$sha" 2>/dev/null; }; then
    die "NO CHECKOUT: could not check out $sha in a shared clone" 1
fi
started="$(date +%s)"
(cd "$work/c" && bash -c "$cmd") </dev/null >"$base.log.tmp" 2>&1
code=$?
names "$base.log.tmp" >"$base.fails.tmp" || die "NO LOG: could not read the run's log $base.log.tmp" 1
mv "$base.log.tmp" "$base.log"
jq -cn --arg sha "$sha" --arg ref "$ref" --arg cmd "$cmd" --argjson exit "$code" --argjson s "$started" --argjson e "$(date +%s)" \
    --argjson ok "$(gate_plain "$base.log" | grep -cE "$GATE_OK_RE")" --argjson fail "$(grep -c . "$base.fails.tmp")" \
    '{commit: $sha, ref: $ref, cmd: $cmd, exit: $exit, ok: $ok, fail: $fail, started: $s, ended: $e}' >"$base.json.tmp"
# the list last: a reader sees a whole baseline or none
mv "$base.json.tmp" "$base.json" && mv "$base.fails.tmp" "$base.fails"
printf 'BASELINE %s EXIT=%s %s FAIL: %s\n' "$sha" "$code" "$(count)" "$base.fails"
