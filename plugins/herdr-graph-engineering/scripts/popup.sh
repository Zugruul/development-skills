#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# popup.sh -- the graph plugin's popups. Herdr starts it with HERDR_PLUGIN_ENTRYPOINT_ID:
#   answer  show the lane's question; send your answer to the orchestrator chat, which relays it
#   viewer  a clicked report file, in a pager; a clicked pull request: its cached GitHub facts
#           (gh-facts.json, ghfacts.sh), and the URL opens in the browser. No gh call.
# The lane comes from GRAPH_LANE and GRAPH_REPO, the clicked address from GRAPH_URL.
# Styled like the panel (src/style.sh): bold lane names and headings, red questions, grey
# secondary text; no colour when NO_COLOR is set.
# Usage outside Herdr: popup.sh answer|viewer
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/style.sh
. "$HERE/src/style.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

mode="${1:-${HERDR_PLUGIN_ENTRYPOINT_ID:-}}"
lane="${GRAPH_LANE:-}" repo="${GRAPH_REPO:-}"
pause() { printf '\n%s%s%s' "$S_GREY" "${1:-Press any key to close.}" "$S_FG"; IFS= read -rsn1 _ || true; }

# pr_facts URL: the cached facts of a pull request (gh-facts.json of GRAPH_REPO, else of every
# repository that may hold lanes), or nothing
pr_facts() {
    local u="$1" r f
    { [ -z "$repo" ] || printf '%s\n' "$repo"; lane_repos 2>/dev/null; } | awk 'NF && !seen[$0]++' | while IFS= read -r r; do
        f="$(lane_dir "$r" 2>/dev/null)/gh-facts.json"
        [ -f "$f" ] || continue
        jq -ce --arg u "$u" '((.prs // {}) | to_entries | map(.value) | map(select(.url == $u)) | .[0]) // (.foreign // {})[$u]
            | select(objects) | . + {fetched_at: $c.fetched_at, stale_since: $c.stale_since}' --argjson c "$(jq -c '{fetched_at, stale_since}' "$f")" "$f" 2>/dev/null && break
    done
}

# open_url URL: the browser, in the background; 0 when it was started, else its exit code and OPEN_WHY.
# BROWSER, HERDR_GRAPH_OPEN_CMD, the system opener, or none under the tests (src/common.sh)
open_url() { open_in_browser "$1" "${BROWSER:-}"; }

lane_json() {
    local f
    f="$(lane_file "$repo" "$lane")"
    [ -f "$f" ] || die "no lane $lane in $repo"
    read_json "$f"
}

case "$mode" in
answer)
    require_tools jq yq git herdr
    l="$(lane_json)"
    q="$(jq -r '.question // ""' <<<"$l")" owner="$(jq -r '.owner // ""' <<<"$l")"
    if [ -n "$q" ]; then
        printf '\n  %s%s%s\n\n  %s? %s%s\n\n' "$S_BOLD" "$lane" "$S_UNBOLD" "$S_RED" "$q" "$S_FG"
    else
        printf '\n  %s%s%s\n\n  %sThis lane asks nothing right now.%s\n\n' "$S_BOLD" "$lane" "$S_UNBOLD" "$S_GREY" "$S_FG"
    fi
    [ -n "$q" ] || { pause; exit 0; }
    [ -n "$owner" ] || { pause "No orchestrator owns this lane; answer in its chat. Press any key."; exit 0; }
    printf '  > '
    IFS= read -r answer || answer=""
    if [ -z "$answer" ]; then
        exit 0
    fi
    # the message names its kind (references/start-item.md, "Answers typed in the panel"): the lane's
    # one open recorded question by its id; a question line with no single recorded question is a
    # legacy item, never recorded with lane.sh answer
    rq="$(jq -c '[(.questions // [])[] | select(.answer == null)] | if length == 1 then .[0] | {id, node: (.node // "-")} else null end' <<<"$l")"
    at="--repo $(printf '%q' "$repo") --lane $(printf '%q' "$lane")"
    if [ "$rq" != null ] && [ -n "$rq" ]; then
        msg="Answer for lane $lane, recorded question $(jq -r .id <<<"$rq") (node $(jq -r .node <<<"$rq"), \"$q\"): $answer. Record it with lane.sh answer $at --id $(jq -r .id <<<"$rq") --text \"<the answer>\", then send it to the node's agent."
    else
        msg="Answer for lane $lane, legacy item (no question id, no agent: \"$q\"): $answer. It is no recorded question: find the asking agent (lane.sh item $at), send it the answer, then lane.sh note $at --text \"<the answer>\". Never lane.sh answer."
    fi
    prompt_owner() { # owner, message
        local o="$1" m="$2" out f s oname spane pane="" list target pdir ofile osess oowner
        if out="$(hx agent prompt "$o" "$m" 2>&1)"; then return 0; fi
        case "$out" in
            *agent_blocked*) PROMPT_WHY=" (blocked on a dialog)"; return 1 ;;
            *agent_not_found*) ;;
            *) return 1 ;;
        esac
        pdir="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/panes"
        for f in "$(session_dir)"/*.yaml; do
            [ -f "$f" ] || continue
            s="$(path_base "$f" .yaml)"
            oname="$(read_json "$f" 2>/dev/null | jq -r --arg s "$s" 'if (.orchestrator // "") != "" then .orchestrator else $s end')"
            spane="$(read_json "$f" 2>/dev/null | jq -r '.pane // empty')"
            [ -n "$spane" ] || continue
            if [ "$oname" = "$o" ]; then
                ofile="$pdir/${spane//[^A-Za-z0-9]/_}.orch"
                if [ -f "$ofile" ]; then
                    osess="$(tr -d '\r\n' <"$ofile" 2>/dev/null)"
                    if [ -n "$osess" ]; then
                        oowner="$osess"
                        [ ! -f "$(session_dir)/$osess.yaml" ] || oowner="$(read_json "$(session_dir)/$osess.yaml" 2>/dev/null | jq -r --arg s "$osess" 'if (.orchestrator // "") != "" then .orchestrator else $s end')"
                        [ "$oowner" = "$o" ] || continue
                    fi
                fi
                [ -z "$pane" ] || [ "$pane" = "$spane" ] || return 1
                pane="$spane"
            fi
        done
        [ -n "$pane" ] || return 1
        ofile="$pdir/${pane//[^A-Za-z0-9]/_}.orch"
        osess=""
        [ ! -f "$ofile" ] || osess="$(tr -d '\r\n' <"$ofile" 2>/dev/null)"
        if [ -n "$osess" ]; then
            oowner="$osess"
            [ ! -f "$(session_dir)/$osess.yaml" ] || oowner="$(read_json "$(session_dir)/$osess.yaml" 2>/dev/null | jq -r --arg s "$osess" 'if (.orchestrator // "") != "" then .orchestrator else $s end')"
            [ "$oowner" = "$o" ] || return 1
        else
            for f in "$(session_dir)"/*.yaml; do
                [ -f "$f" ] || continue
                s="$(path_base "$f" .yaml)"
                oname="$(read_json "$f" 2>/dev/null | jq -r --arg s "$s" 'if (.orchestrator // "") != "" then .orchestrator else $s end')"
                spane="$(read_json "$f" 2>/dev/null | jq -r '.pane // empty')"
                [ "$spane" = "$pane" ] && [ "$oname" != "$o" ] && return 1
            done
        fi
        list="$(hx agent list 2>/dev/null)" || return 1
        jq -e --arg p "$pane" --arg n "$o" 'all(.result.agents[]?; .name != $n) and any(.result.agents[]?; .pane_id == $p and (.name // "") == "")' <<<"$list" >/dev/null 2>&1 || return 1
        target="$o"
        hx agent rename "$pane" "$o" >/dev/null 2>&1 || target="$pane"
        out="$(hx agent prompt "$target" "$m" 2>&1)" && return 0
        case "$out" in *agent_blocked*) PROMPT_WHY=" (blocked on a dialog)" ;; esac
        return 1
    }
    PROMPT_WHY=""
    if prompt_owner "$owner" "$msg"; then
        printf '\n  %sSent to %s.%s\n' "$S_GREY" "$owner" "$S_FG"
        sleep 1
    else
        pause "Could not reach $owner$PROMPT_WHY; answer in its chat. Press any key."
    fi ;;
viewer)
    url="${GRAPH_URL:-}"
    case "$url" in
        file://*) path="${url#file://}" ;;
        /*) path="$url" ;;
        *) path="" ;;
    esac
    if [ -n "$path" ] && [ -f "$path" ]; then
        ${PAGER:-less} -R "$path"
    elif printf '%s' "$url" | grep -Eq '^https://github\.com/[^/]+/[^/]+/pull/[0-9]+'; then
        url="$(printf '%s' "$url" | grep -Eo '^https://github\.com/[^/]+/[^/]+/pull/[0-9]+')"
        facts="$(pr_facts "$url")"
        printf '\n  %s%s%s\n\n' "$S_BOLD" "$url" "$S_UNBOLD"
        if [ -n "$facts" ]; then
            jq -r '"  state     \(.state // "?")\(if .isDraft then " (draft)" else "" end)",
                "  branch    \(.headRefName // "?") -> \(.baseRefName // "?")",
                "  head      \(.headRefOid // "?" | .[0:12])",
                "  review    \(if (.reviewDecision // "") == "" then "-" else .reviewDecision end)",
                "  updated   \(.updatedAt // "?")",
                (if (.reviews // []) | length > 0 then "  reviews" else empty end),
                ((.reviews // [])[-10:][] | "    \(.state) \(.login) on \(.commit[0:12]) \(.submittedAt // "")"),
                "",
                "  facts from the cache, fetched \(.fetched_at // "?")\(if .stale_since then "; stale since \(.stale_since)" else "" end)"' <<<"$facts"
        else
            printf '  %sNo cached facts for this pull request yet.%s\n' "$S_GREY" "$S_FG"
        fi
        open_url "$url"; opened=$?
        if [ "$opened" -eq 0 ]; then pause "Opened in the browser. Press any key to close."
        elif [ "$opened" -eq 4 ]; then pause "Not opened: $OPEN_WHY. Press any key to close."
        else pause "No browser opener found (BROWSER, wslview, xdg-open, open). Press any key to close."; fi
    else
        pause "Nothing to show for $url. Press any key."
    fi ;;
*) usage "popup.sh answer|viewer" ;;
esac
