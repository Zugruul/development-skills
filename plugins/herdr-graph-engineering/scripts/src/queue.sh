#!/usr/bin/env bash
# src/queue.sh -- sourced by merge.sh and status.sh, after src/common.sh and src/afk.sh.
# One merge queue per repository: the open lanes, no review lane, with a pull request not seen
# merged (the engine's state: not merged, done or closed), and auto-merge on (a lane whose merge waits for the user holds no place). Order:
# priority (lane.sh set --key priority: emergency, high, normal, low), then the time the lane
# entered the queue (.queued_at, recorded once by lane.sh; a lane without one: .created).

# the lane's recorded pull request: .pr, else a URL a node points to
# shellcheck disable=SC2016
PR_JQ='. as $l | if (.pr // "") != "" then .pr else ([.graph | to_entries[] | select(.value.pr) | .key as $k | $l.nodes[$k].ref // "" | select(test("^https?://"))] | .[0] // "") end'

# queue_json SESSION ME: a JSON array of lanes on stdin, each a lane file plus {root,
# mergecheck, prs}; prints [{root, lane, pos, of}] in queue order. A lane of orchestrator ME,
# or with no owner, is judged by SESSION's toggles (SESSION "": by its owner's session).
# A third argument, a JSON map {"root|lane": toggle state} (src/view.sh view_automerge), gives the
# toggles already read: a lane that is not in it is off.
queue_json() {
    local all elig on="" root lane owner s
    all="$(cat)"
    # the lanes that can join the queue, for both ways to learn their toggles
    elig="$(jq -r '.[] | ('"$PR_JQ"') as $u | select($u != "" and .state != "closed" and .pattern != "review"
            and ((.branch // "") | startswith("look/pr-") | not)
            and ((.state // "") | IN("merged", "done", "closed") | not)
            and (.facts.pr.state // "") != "MERGED")
        | [.root, .lane, "=\(.owner // "")"] | @tsv' <<<"$all")"
    if [ -n "${3:-}" ]; then
        on="$(jq -r --arg e "$elig" '($e | split("\n") | map(select(. != "") | split("\t") | "\(.[0])|\(.[1])")) as $e
            | to_entries[] | select((.value | startswith("on ")) and (.key | IN($e[]))) | .key' <<<"$3")"$'\n'
    else
        while IFS=$'\t' read -r root lane owner; do
            [ -n "$lane" ] || continue
            owner="${owner#=}"
            s="$1"
            { [ -n "$s" ] && { [ -z "$owner" ] || [ "$owner" = "$2" ]; }; } || s="$(lane_session "" "$owner")"
            case "$(automerge_state "$s" "$root" "$lane")" in "on "*) on="$on$root|$lane"$'\n' ;; esac
        done <<<"$elig"
    fi
    jq -c --arg on "$on" '($on | split("\n")) as $on
        | [.[] | select("\(.root)|\(.lane)" | IN($on[]))] | group_by(.root)
        | map(sort_by([({emergency: 0, high: 1, low: 3}[.priority // ""] // 2), (.queued_at // .created // ""), .lane])
              | length as $n | to_entries | map({root: .value.root, lane: .value.lane, pos: (.key + 1), of: $n}))
        | add // []' <<<"$all"
}
