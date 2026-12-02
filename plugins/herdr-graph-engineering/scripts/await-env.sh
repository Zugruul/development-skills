#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# await-env.sh -- wait until the pull request head runs in its ephemeral environment, before the
# browser check starts. A script because it is a wait with a timeout, which no gh call does alone.
# Usage: await-env.sh --lane L --node N [--repo DIR] [--timeout S] [--interval S]
# The lane's env input says what to wait for:
#   deployment:<environment>  the newest GitHub deployment of the head commit to that environment;
#                             ready when its newest status is success; its environment_url (else
#                             the lane's url) is where the check runs
#   check:<check run name>    that check run on the head commit; ready when it completed with
#                             success; the check runs at the lane's url
# The head commit is the lane branch's head here; the pull request is the lane's (.pr).
# It records the outcome on the node, so nothing waits on the chat:
#   ENV READY <url>          lane.sh step --name env --result pass --ref <url>   (exit 0)
#   ENV FAILED <why>         the deployment or check failed, or no pull request  (exit 4)
#   ENV TIMEOUT <why>        not ready within --timeout seconds (default 1800)   (exit 5)
#   ENV FORBIDDEN <url>      the environment's host is on browser-forbid         (exit 6)
# Every outcome but READY is recorded as lane.sh node --status skipped --by blocked: the browser
# check never fails a lane for an environment. Exit 2: usage, or a lane without an env input.
# gh goes through src/gh.sh (refused on event and panel paths). bash 3.2, jq, yq, git.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/gh.sh
. "$HERE/src/gh.sh"

USAGE="await-env.sh --lane L --node N [--repo DIR] [--timeout S] [--interval S]"
repo="$(pwd)" lane="" node="" timeout=1800 interval=30
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --timeout) need_value "$1" $#; timeout="$2"; shift 2 ;;
        --interval) need_value "$1" $#; interval="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$lane" ] && [ -n "$node" ] || usage "$USAGE"
case "$timeout$interval" in *[!0-9]*) die "--timeout and --interval are whole seconds" 2 ;; esac
require_tools jq yq git
file="$(lane_file "$repo" "$lane")"
[ -f "$file" ] || die "NO LANE: $lane" 6
lj="$(read_json "$file")" || die "could not read $file"
jq -e --arg n "$node" '.graph | has($n)' <<<"$lj" >/dev/null || die "NO NODE: $node in lane $lane" 6
spec="$(jq -r '.inputs.env // ""' <<<"$lj")"
case "$spec" in '' | none) die "NO ENV: lane $lane has no env input; nothing to wait for" 2 ;; esac
case "$spec" in deployment:?* | check:?*) ;; *) die "BAD ENV: $spec (deployment:<environment> or check:<check run name>)" 2 ;; esac
url="$(jq -r '.inputs.url // ""' <<<"$lj")"
[ "$url" != none ] || url=""

skip() { # outcome text, exit code
    printf '%s\n' "$1"
    bash "$HERE/lane.sh" node --repo "$repo" --lane "$lane" --node "$node" --status skipped --by blocked \
        --text "env not ready: ${1#ENV }" >/dev/null 2>&1 || printf 'could not record the skip: lane.sh node --lane %s --node %s --status skipped --by blocked\n' "$lane" "$node" >&2
    exit "$2"
}

pr="$(jq -r '.pr // ""' <<<"$lj")"
[[ "$pr" =~ ^https://[^/]+/([^/]+)/([^/]+)/pull/[0-9]+ ]] || skip "ENV FAILED no pull request for the lane yet (its head has no environment)" 4
nwo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
branch="$(jq -r '.branch // ""' <<<"$lj")"
sha=""
[ -z "$branch" ] || sha="$(git -C "$repo" rev-parse --verify -q "refs/heads/$branch")"
[ -n "$sha" ] || skip "ENV FAILED no head commit for branch ${branch:-(none)}" 4
kind="${spec%%:*}" name="${spec#*:}"
enc() { jq -rn --arg v "$1" '$v | @uri'; }

# one look: READY <url> | FAILED <why> | WAIT <why>
look() {
    local out id st
    if [ "$kind" = deployment ]; then
        gh_read "$repo" api "repos/$nwo/deployments?sha=$sha&environment=$(enc "$name")" || { echo "WAIT the deployments could not be read: $GH_ERR"; return; }
        out="$GH_OUT"
        id="$(jq -r '[.[]? | .id] | max // empty' <<<"$out" 2>/dev/null)"
        [ -n "$id" ] || { echo "WAIT no deployment of $sha to $name yet"; return; }
        gh_read "$repo" api "repos/$nwo/deployments/$id/statuses" || { echo "WAIT the deployment's status could not be read: $GH_ERR"; return; }
        out="$GH_OUT"
        st="$(jq -r '.[0].state // ""' <<<"$out" 2>/dev/null)"
        case "$st" in
            success) printf 'READY %s\n' "$(jq -r --arg u "$url" '.[0].environment_url // "" | if . == "" then $u else . end' <<<"$out")" ;;
            failure | error | inactive) echo "FAILED deployment $id to $name: $st" ;;
            *) echo "WAIT deployment $id to $name: ${st:-no status}" ;;
        esac
    else
        gh_read "$repo" api "repos/$nwo/commits/$sha/check-runs?check_name=$(enc "$name")" || { echo "WAIT the check runs could not be read: $GH_ERR"; return; }
        out="$GH_OUT"
        st="$(jq -r '(.check_runs // [])[0] | if . == null then "" else "\(.status) \(.conclusion // "")" end' <<<"$out" 2>/dev/null)"
        case "$st" in
            "completed success") printf 'READY %s\n' "$url" ;;
            completed\ *) echo "FAILED check $name: ${st#completed }" ;;
            *) echo "WAIT check $name: ${st:-not started}" ;;
        esac
    fi
}

deadline=$((SECONDS + timeout))
while :; do
    seen="$(look)"
    case "$seen" in
        READY\ ?*)
            env_url="${seen#READY }"
            ! why="$(url_forbidden "$env_url" "$repo")" || skip "ENV FORBIDDEN $env_url ($why)" 6
            bash "$HERE/lane.sh" step --repo "$repo" --lane "$lane" --node "$node" --name env --result pass --ref "$env_url" >/dev/null 2>&1 ||
                die "could not record the env step: lane.sh step --lane $lane --node $node --name env --result pass --ref $env_url" 1
            printf 'ENV READY %s\n' "$env_url"
            exit 0 ;;
        READY*) skip "ENV FAILED the environment is up but has no url (pass --input url=...)" 4 ;;
        FAILED\ *) skip "ENV FAILED ${seen#FAILED }" 4 ;;
    esac
    [ "$SECONDS" -lt "$deadline" ] || skip "ENV TIMEOUT after ${timeout}s: ${seen#WAIT }" 5
    sleep "$interval"
done
