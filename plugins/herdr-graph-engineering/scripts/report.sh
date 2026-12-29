#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# report.sh -- an agent node reports its own completion, so the engine records it at once and the
# orchestrator is woken: no wait for its screen to settle or for a client hook.
# Usage: report.sh --lane L --node N --result pass|changes|fail|question [--ref X] [--run ID] [--repo DIR] [--closed PR-URL]...
#                  [--ask "NEED DECISION: <the ask>" [--option "<answer>"]...]... [--file "LABEL | PATH"]...
#   --ask     with a question: the ask itself, one line, as NEEDS YOU shows it, once for each ask: several are
#             numbered in order. Without it, the NEED lines of the agent's screen; with neither, or with only a
#             path, the question is refused (NO QUESTION, exit 2): references/orchestrator-needs.md
#   --option  an answer of the --ask before it, repeatable; the recommended one ends with "(Recommended)"
#   --file    with a question: a file or folder the user must see to answer it (references/file-refs.md),
#             repeatable: the panel shows an open button for each. One that does not exist is said and kept
#   --artifact a link of a pull request artifact the agent uploaded (artifact-proofs), repeatable: recorded
#             with the node (lane.sh note --node, "artifacts: LINK ..."). A value that is not such a link is said and left out
#   --closed  a pull request the agent closed or replaced (any repository), repeatable: attached to the lane
#             (lane.sh pr --add), listed with its CLOSED state, never its own PR
# Each role's brief ends with this command, run just before its RESULT line; the RESULT line on the
# screen stays the fallback (drift.sh, the stop hook).
# It writes the node's claim (<lane folder>/claims/<lane>/<node>.json, src/result.sh claim_file):
# {kind: result, result, ref, source: report, run, at}. The view counts a claim of source report at
# once, also while the agent still works (src/view.sh). The run is --run, else the node's current
# run; an older run id of the running node (a retry runs as a new run) counts for the current one.
# A word the role's brief does not allow (roles/<role>.md, its RESULT line) is refused (exit 2).
# A node that is not running keeps a new result as a late one (<lane folder>/late/<lane>/<node>.json,
# src/result.sh late_file; prints LATE): every tick says it as a DO line (late-result) until the
# node's ref is that result or the file is removed. The same ref as the node's recorded one is refused.
# Every pull request URL of the ref (a late one too: a follow-up's PR, in any repository) and of --closed is
# attached to the lane first, before any check of the node, with no GitHub facts needed (lane.sh pr --add):
# listed under the lane; engine.sh own_pr makes one of the lane's branch its own PR once its facts are read.
# Then engine.sh tick --lane L records it (auto_record: the next node starts, a changes verdict goes
# back to the kept worker, each record raises one orchestrator event, every DO line one more), and
# notify.sh signal runs in the background (a question shows under NEEDS YOU).
# Prints REPORTED <lane> <node> <result>, then the tick's lines for the lane, but its DO lines: those
# are the orchestrator's (each one raises its own event), never the node agent's to act on.
# An agent can forget to register its server: the rule is one line of a long brief, and nothing checked it. So a
# server of this computer that the ask or the report names (http://localhost:4300, 127.0.0.1:4000/udp), that answers and is not in
# the SERVERS list is added to it (servers.sh lane-report), with one line SERVER ADDED.
# Exit codes: 0 reported (or kept late), 2 usage or a word the role does not allow, 6 no such lane or
# node, the node is not running and its result is the recorded one, or --run names a run that ended
# before a restart of its monitor lane (NOT CURRENT: lane.sh restart and restore close the old run).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/result.sh
. "$HERE/src/result.sh"
# shellcheck source=src/uiasks.sh
. "$HERE/src/uiasks.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

# an agent started on an older copy of the plugin reports through the newest installed one
if [ -z "${HERDR_GRAPH_NEWEST:-}" ]; then
    newest="$(newest_scripts)"
    [ "$newest" = "$HERE" ] || HERDR_GRAPH_NEWEST=1 exec bash "$newest/report.sh" "$@"
fi
unset HERDR_GRAPH_NEWEST

# add_servers: the servers that the ask, the file of the ref and the node's report name. Best effort: no report
# is refused for a server. The ui-design hub is no server to test, so its port does not count
add_servers() {
    local f out hub
    [ "$(yq -r '.state // ""' "$file")" != closed ] || return 0
    out="$(NODE="$node" yq -r '.nodes[strenv(NODE)].output // ""' "$file")"
    hub="$(cat "$repo/.claude/ui-hub/port" 2>/dev/null)"
    case "$hub" in '' | *[!0-9]*) hub=none ;; esac
    {
        printf '%s\n' "$ask" "$(jq -r '.ask // ""' <<<"$said")"
        for f in "$ref" "$out"; do [ ! -f "$f" ] || { head -c 500000 "$f"; echo; }; done
    } | sed -E "s/:$hub([^0-9]|\$)/\\1/g" | bash "$HERE/servers.sh" lane-report --repo "$repo" --lane "$lane" 2>/dev/null || true
}

USAGE="report.sh --lane L --node N --result pass|changes|fail|question [--ref X] [--run ID] [--repo DIR] [--ask TEXT [--option TEXT]...]... [--file 'LABEL | PATH']... [--closed PR-URL]... [--artifact LINK]..."
# shellcheck disable=SC2016
ONE_LINE='def one_line($n): gsub("[\\p{Cc}\\p{Cf}\\s]+"; " ") | sub("^ "; "") | sub(" $"; "") | .[0:$n];'
repo="$(pwd)" lane="" node="" result="" ref="" run="" closed="" ask="" asks='[]' files='[]' noted="" artifacts="" said='{}'
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --node) need_value "$1" $#; node="$2"; shift 2 ;;
        --result) need_value "$1" $#; result="$2"; shift 2 ;;
        --ref) need_value "$1" $#; ref="$2"; shift 2 ;;
        --run) need_value "$1" $#; run="$2"; shift 2 ;;
        --ask) need_value "$1" $#
            asks="$(jq -c --arg t "$2" "$ONE_LINE"'. + [{t: ($t | one_line(300)), o: []}]' <<<"$asks")"; shift 2 ;;
        --option) need_value "$1" $#
            [ "$asks" != '[]' ] || die "--option belongs to the --ask before it" 2
            asks="$(jq -c --arg t "$2" "$ONE_LINE"'.[-1].o += [$t | one_line(120)]' <<<"$asks")"; shift 2 ;;
        --file) need_value "$1" $#
            ! looks_secret "$2" || die "SECRET: that looks like a token, key or password; it is never stored" 2
            one="$(file_ref "$2" 2>&1 >/dev/null)"; rc=$?
            [ "$rc" -ne 2 ] || die "--file: $one" 2
            [ -z "$one" ] || noted="$noted$one"$'\n'
            files="$(jq -c --argjson f "$(file_ref "$2" 2>/dev/null)" --argjson m "$FILES_MAX" '. + [$f] | .[:$m]' <<<"$files")"; shift 2 ;;
        --closed) need_value "$1" $#; closed="$closed $2"; shift 2 ;;
        --artifact) need_value "$1" $#
            if printf '%s\n' "$2" | grep -qxE 'https://[^/[:space:]]+/[^/[:space:]]+/[^/[:space:]]+/pull/[0-9]+/artifacts/[0-9]+'; then artifacts="$artifacts $2"
            else noted="${noted}NOTE --artifact $2 is not a pull request artifact link: left out"$'\n'; fi; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$lane" ] && [ -n "$node" ] || usage "$USAGE"
require_tools jq yq git
if [ "$asks" != '[]' ]; then
    [ "$(jq 'length > 1 and any(.[]; .t | startswith("NEED DATA:"))' <<<"$asks")" = false ] || die "a NEED DATA ask stands alone: report it by itself" 2
    # an ask that is only a path is none
    ask="$(jq -r "$ASK_WORDS_JQ"'map(select(.t | only_path | not) | .t + (if (.o | length) > 0 then " Options: "
        + ([.o | to_entries[] | "\([65 + .key] | implode). \(.value)"] | join("; ")) + "." else "" end)) | number_asks' <<<"$asks")"
fi
repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2
file="$(lane_file "$repo" "$lane")"
[ -f "$file" ] || die "NO LANE: $lane" 6
# link first (no facts, no node check): each PR of the ref and each closed one is the lane's at once
while IFS= read -r u; do
    [ -n "$u" ] || continue
    HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" pr --repo "$repo" --lane "$lane" --add "$u" >/dev/null 2>&1 || true
done < <(printf '%s %s\n' "$ref" "$closed" | grep -oE 'https?://github\.com/[^/[:space:]]+/[^/[:space:]]+/pull/[0-9]+')
# a word no role ends with (pending, a typo) still linked its PRs above
case "$result" in pass | changes | fail | question) ;; *) usage "$USAGE" ;; esac
# a start was stopped after it sent the brief and before it recorded the node running: this report, with
# the run id of that brief, proves that the agent has it (engine.sh start_node, .start)
IFS=$'\x1f' read -r sagent stab skind sout < <(read_json "$file" | jq -r --arg n "$node" --arg r "$run" '.nodes[$n] // {} | select(.status | IN("starting", "waiting")) | .start // empty
    | select($r != "" and .run == $r and (.step | IN("sending", "sent", "unsure"))) | [.agent, (.tab // ""), (.kind // ""), .output] | join("\u001f")')
[ -z "${sagent:-}" ] || HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" node --repo "$repo" --lane "$lane" --node "$node" --status running --run-id "$run" \
    --agent "$sagent" --tab "$stab" --kind "$skind" --output "$sout" >/dev/null 2>&1
st="$(NODE="$node" yq -r '.nodes[strenv(NODE)].status // ""' "$file")"
cur="$(NODE="$node" yq -r '.nodes[strenv(NODE)].run // ""' "$file")"
role="$(NODE="$node" yq -r '.graph[strenv(NODE)].agent // ""' "$file")"
# a word the node's role does not end with (its brief's RESULT line) is refused: a reviewer's fail
# would be recorded as a failed node, not routed back as changes
words="$(role_words "$role")"
[ -z "$words" ] || case "|$words|" in *"|$result|"*) ;; *) die "NOT ALLOWED: node $node ($role) ends with $words, not $result" 2 ;; esac
# a run that ended before a restart of its monitor lane (lane.sh restart, restore): never recorded for
# the new run, never kept as a late result
if [ -n "$run" ] && read_json "$file" | jq -e --arg r "$run" --arg n "$node" '(.nodes[$n].closed_runs // []) | index($r) != null' >/dev/null 2>&1; then
    die "NOT CURRENT: run $run of node $node ended before a restart of lane $lane" 6
fi
# the artifacts the agent uploaded (artifact-proofs) are recorded with the node, also for a late result
if [ -n "$artifacts" ] && [ -n "$st" ]; then
    HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" note --repo "$repo" --lane "$lane" --node "$node" --text "artifacts:$artifacts" >/dev/null 2>&1 ||
        noted="${noted}NOTE the artifact links of $node were not recorded"$'\n'
fi
if [ "$st" != running ]; then
    [ -n "$st" ] || die "NOT RUNNING: node $node of lane $lane is not in the lane" 6
    # the same result again is no news; a new one (a follow-up after the node ended, or after the
    # merge) is kept for the orchestrator: every tick says it as a DO line until it is handled
    [ "$ref" != "$(NODE="$node" yq -r '.nodes[strenv(NODE)].ref // ""' "$file")" ] || die "NOT RUNNING: node $node of lane $lane is $st" 6
    # the words of a late question go with it, unless they look like a secret
    if [ "$result" != question ] || looks_secret "$ask"; then ask=""; fi
    lf="$(late_file "$(lane_dir "$repo")" "$lane" "$node")"
    if ! mkdir -p "$(dirname "$lf")" || ! jq -cn --arg res "$result" --arg ref "$ref" --arg st "$st" --arg ask "$ask" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        '{result: $res, ref: $ref, status: $st, at: $at} + (if $ask != "" then {ask: $ask} else {} end)' >"$lf"; then
        die "could not keep the late result of $lane/$node" 1
    fi
    # this late result is the follow-up round's event: no followup-result line for the same round
    ag="$(NODE="$node" yq -r '.nodes[strenv(NODE)].agent // ""' "$file")"
    [ -z "$ag" ] || rm -f "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/followups/${ag:?}.json" 2>/dev/null
    printf 'LATE %s %s %s: node %s is %s, so the orchestrator records it or starts a follow-up lane\n' "$lane" "$node" "$result" "$node" "$st"
    add_servers
    env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT bash "$HERE/engine.sh" tick --lane "$lane" --repo "$repo" --no-gh --wait >/dev/null 2>&1
    (env -u HERDR_GRAPH_IN_TICK bash "$HERE/notify.sh" signal >/dev/null 2>&1 &)
    exit 0
fi
# a retry runs as a new run: an older run id of the running node counts for the live one
[ -z "$run" ] || [ "$run" = "$cur" ] || printf 'NOTE node %s runs as run %s, not %s: recorded for run %s\n' "$node" "$cur" "$run" "$cur"
# a question: its ask and files as given, else as the agent's screen shows them (it wrote its NEED line
# before this command), so the item never shows only the path of a report
said='{}'
if [ "$result" = question ]; then
    ! looks_secret "$ask" || die "SECRET: the ask looks like it holds a token, key or password; it is never stored" 2
    if [ -z "$ask" ] || [ "$files" = '[]' ]; then
        ag="$(NODE="$node" yq -r '.nodes[strenv(NODE)].agent // ""' "$file")"
        [ -z "$ag" ] || ! herdr_bin || said="$(screen_ask "$(screen_of "$ag")")"
        jq -e 'type == "object"' >/dev/null 2>&1 <<<"$said" || said='{}'
    fi
    # the screen's files belong to the screen's ask: they never join another one
    [ -z "$ask" ] || same_ask "$ask" "$(jq -r '.ask // ""' <<<"$said")" || said='{}'
    said="$(jq -c --arg a "$ask" --argjson f "$files" '
        (if $a != "" then .ask = $a else . end) | (if ($f | length) > 0 then .files = $f else . end)' <<<"$said")"
    if looks_secret "$(jq -r '.ask // ""' <<<"$said")"; then said='{}'; fi
    [ -n "$(jq -r "$ASK_WORDS_JQ"'ask_words' <<<"$said")" ] ||
        die 'NO QUESTION: a path is no question. Write the question in words: --ask "<the question>" for each ask, then --option "<answer>" for each answer it has' 2
fi
cf="$(claim_file "$(lane_dir "$repo")" "$lane" "$node")"
mkdir -p "$(dirname "$cf")" || die "could not write the claim of $lane/$node" 1
if ! jq -cn --arg res "$result" --arg ref "$ref" --arg run "$cur" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson said "$said" \
    '{kind: "result", result: $res, ref: $ref, name: "", line: "", source: "report", run: $run, at: $at} + $said' >"$cf.tmp" || ! mv "$cf.tmp" "$cf"; then
    rm -f "$cf.tmp"
    die "could not write the claim of $lane/$node" 1
fi
printf 'REPORTED %s %s %s\n' "$lane" "$node" "$result"
[ -z "$noted" ] || printf '%s' "$noted"
# a node that finished stops the ui-mode servers it recorded (ui-hub.sh serve --lane --node); the hub
# stays for the lane's next nodes, its close stops it once nothing uses it. A question still needs them
[ "$result" = question ] || ui_hub_release "$repo" --lane "$lane" --node "$node" --keep-hub
add_servers
# the agent's own write: its tick is a request like any other (never HERDR_GRAPH_IN_TICK), and it
# waits for a tick that runs already (HERDR_GRAPH_TICK_WAIT), so its record is done when it returns
env -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_EVENT bash "$HERE/engine.sh" tick --lane "$lane" --repo "$repo" --no-gh --wait 2>/dev/null |
    grep -E "^(DID|WAIT|STARTED|ASK) $lane " || true
(env -u HERDR_GRAPH_IN_TICK bash "$HERE/notify.sh" signal >/dev/null 2>&1 &)
exit 0
