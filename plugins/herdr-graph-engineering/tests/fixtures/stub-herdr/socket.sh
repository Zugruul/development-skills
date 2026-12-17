#!/usr/bin/env bash
# socket.sh REQUEST -- the answer of the stub Herdr server to one request of its socket (one JSON line),
# for the methods that the herdr CLI does not have. It works on $HERDR_STUB_DIR/state.json, as the stub
# CLI beside it, and appends each request to $HERDR_STUB_DIR/socket.log. section-herdrlists.sh runs the server.
set -uo pipefail
d="${HERDR_STUB_DIR:?HERDR_STUB_DIR is not set}"
printf '%s\n' "$1" >>"$d/socket.log"
save() { printf '%s' "$1" >"$d/state.json.sock" && mv "$d/state.json.sock" "$d/state.json"; }
refuse() { printf '{"id":"s","error":{"code":"%s","message":"%s"}}\n' "$1" "$1"; exit 0; }
case "$(jq -r '.method // ""' <<<"$1")" in
    workspace.move_block)
        # state.move_max = N: only the first N moves of socket.log are taken; after a refused one,
        # state.refused_then is the new state.workspace_list ("fail": Herdr gives no snapshot any more)
        n="$(jq -r '.move_max // ""' "$d/state.json")"
        if [ -n "$n" ] && [ "$(grep -c workspace.move_block "$d/socket.log")" -gt "$n" ]; then
            save "$(jq -c 'if .refused_then then .workspace_list = .refused_then else . end' "$d/state.json")"
            refuse workspace_move_block_failed
        fi
        # as Herdr 0.9.5: the ids are unique and known, and the anchor is none of them
        jq -e --argjson q "$1" '($q.params.workspace_ids) as $ids | ($q.params.before_workspace_id) as $b | [.workspaces[].workspace_id] as $all
            | ($ids | length) > 0 and ($ids | unique | length) == ($ids | length) and all($ids[]; IN($all[])) and ($b == null or (($b | IN($all[])) and ($b | IN($ids[]) | not)))' \
            "$d/state.json" >/dev/null || refuse workspace_move_block_failed
        save "$(jq -c --argjson q "$1" '($q.params.workspace_ids) as $ids | ($q.params.before_workspace_id) as $b | .workspaces as $w
            | [$ids[] as $i | $w[] | select(.workspace_id == $i)] as $block | [$w[] | select(.workspace_id | IN($ids[]) | not)] as $rest
            | .workspaces = (if $b == null then $rest + $block else [$rest[] | if .workspace_id == $b then $block[], . else . end] end)' "$d/state.json")"
        jq -c '{id: "s", result: {type: "workspace_list", workspaces}}' "$d/state.json" ;;
    agent.view.set)
        # state.plugin_missing = true: Herdr refuses the view of a plugin that it does not know
        [ "$(jq -r '.plugin_missing // false' "$d/state.json")" = false ] || refuse plugin_not_found
        save "$(jq -c --argjson q "$1" '.agent_view = $q.params' "$d/state.json")"
        echo '{"id":"s","result":{"type":"agent_view","active":true}}' ;;
    agent.view.clear)
        save "$(jq -c --argjson q "$1" 'if .agent_view.source == $q.params.source then del(.agent_view) else . end' "$d/state.json")"
        echo '{"id":"s","result":{"type":"agent_view","active":false}}' ;;
    *) refuse unknown_method ;;
esac
