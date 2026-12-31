#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR disable=SC2329  # coalesce calls pass, and pass the others
# herdr-lists.sh -- Herdr's agents list (docs/herdr-lists.md): every agent, the orchestrator first, then by what
# it does. Herdr's spaces list is Herdr's own: no text and no order from here.
#
# Usage:
#   herdr-lists.sh config    prints the text that the user adds to Herdr's configuration, says when a rows
#                            setting is there already, and how to go back to the plain lists. It writes nothing
#   herdr-lists.sh status    the state of each display setting that the display skill offers, for the SETTINGS
#                            block: on, own rows (of the user), off, or cannot read; then the layout
#                            of the agents list (agents-sidebar-layout.sh status). It writes nothing
#   herdr-lists.sh write     writes what changed: the texts and the order of the agents
#   herdr-lists.sh startup   the same after a start of Herdr, which forgets both
#   herdr-lists.sh event     the same after an event of Herdr; a burst of events gives one pass and one more
#   herdr-lists.sh agents    prints each agent as one JSON line: {i, rank, lane, icon, space, tab, agent, type, cli},
#                            also without the text in the configuration. It writes nothing
#
# Without the text in the configuration, write, startup and event end at once and change nothing. The
# configuration of the user is only read (agents-sidebar-layout.sh and spaces-default.sh write it, on the user's
# command). The data: view-epics.json of each repository (the engine writes it) and the live state of each space.
# An older release had rows with epics for the spaces list. While they are in the configuration, each space gets its
# name as their text: without it Herdr would draw blank rows. Else the old texts of the spaces are taken back.
# Failures are silent (exit 0): the list is a view, and the next pass writes it again.
# Needs jq; the order and the agents list also need perl or node (hx_socket). bash 3.2, Linux, macOS, WSL.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
USAGE="herdr-lists.sh config | status | write | startup | event | agents"
# shellcheck source=src/lists.sh
. "$HERE/src/lists.sh"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph"
SOURCE="plugin:herdr-graph-engineering.graph" # the id of herdr-plugin.toml: Herdr takes the list back with the plugin
cmd="${1:-}"
case "$cmd" in config | status | write | startup | event | agents) ;; *) printf 'usage: %s\n' "$USAGE" >&2; exit 2 ;; esac
[ $# -eq 1 ] || { printf 'usage: %s\n' "$USAGE" >&2; exit 2; }

lists_config
# off, and nothing of ours to take back: no process
if [ "$cmd" != config ] && [ "$cmd" != status ] && [ "$cmd" != agents ] && [ "$LISTS_OLD$LISTS_AGENTS" = 00 ] && ! compgen -G "$STATE/lists/*.view" >/dev/null; then exit 0; fi

if [ "$cmd" = config ] || [ "$cmd" = status ]; then
    if ! command -v jq >/dev/null 2>&1 || ! command -v yq >/dev/null 2>&1; then echo "herdr-lists.sh $cmd needs jq and yq" >&2; exit 1; fi
    note="" js='{}' bad=0
    if [ -s "$LISTS_CFG" ]; then js="$(yq -p=toml -o=json '.' "$LISTS_CFG" 2>/dev/null)" || bad=1; fi
fi

if [ "$cmd" = status ]; then
    all="AGENTS-LIST, TAB-BAR"
    # shellcheck disable=SC2016  # a jq program
    if [ ! -e "$LISTS_CFG" ]; then echo "$all off (no Herdr config)"
    elif [ "$bad" -eq 1 ] || ! jq -r '(.ui.sidebar // {}) as $s | ($s.agents // {}) as $a
        | def has($re): tojson | test($re);
          def state($on): if . == null then "off" elif $on then "on" else "own rows" end;
        ([$a.rows_by_agent // {} | to_entries[] | select(.value | has("\\$task_step|\\$task_cli|\\$node|\\$step") | not) | .key]) as $own
        | ([.ui.tab_bar_right // empty] | flatten) as $bar
        | "AGENTS-LIST \($a.rows | state(has("\\$task_step|\\$task_cli|\\$node|\\$step"))) ("
            + ($a.rows | if has("\\$task_step|\\$task_cli") then "by priority; " elif has("\\$node|\\$step") then "node and step; " else "" end)
            + (if $own == [] then "" else "own rows for \($own | join(", ")); " end) + "Herdr\u0027s config)",
          ($s.spaces.rows // empty | select(has("\\$epic_head|\\$epic_row"))
            | "SPACES-LIST old epic rows (Herdr\u0027s config; take them out: /herdr-graph-engineering:settings spaces-list default)"),
          "TAB-BAR \(if $bar == [] then null else $bar end | state(has("status\\.sh.*--line"))) (Herdr\u0027s config)"' <<<"$js" 2>/dev/null; then
        echo "$all cannot read Herdr's config as TOML"
    fi
    layout="$(bash "$HERE/agents-sidebar-layout.sh" status 2>/dev/null)"
    case "$layout" in "CURRENT "*" ("*) layout="${layout#CURRENT }"; layout="${layout%% (*}" ;; *) layout="cannot read" ;; esac
    echo "AGENTS-SIDEBAR-LAYOUT $layout (change: /herdr-graph-engineering:agents-sidebar-layout)"
    exit 0
fi

if [ "$cmd" = config ]; then
    if [ "$bad" -eq 1 ]; then
        note="CANNOT READ $LISTS_CFG as TOML. Look yourself for [ui.sidebar.agents] before you add the text."$'\n'
        js='{}'
    fi
    # shellcheck disable=SC2016  # a jq program
    note="$note$(jq -r '(.ui.sidebar // {}) as $s
        | ($s.spaces.rows // empty | select(tojson | test("\\$epic_head|\\$epic_row")) | "OLD ROWS: [ui.sidebar.spaces] has the epic rows of an older release. To take them out: /herdr-graph-engineering:settings spaces-list default"),
          ($s.agents // empty
            | (if (.rows // null) == null then "TABLE EXISTS ALREADY: [ui.sidebar.agents]. A second table with that name is an error: put only the rows line of the text below into your table."
               elif (.rows | tojson | test("\\$task_step|\\$task_cli")) then "SET ALREADY: [ui.sidebar.agents]. There is nothing to add."
               else "ROWS EXIST ALREADY: [ui.sidebar.agents]. Keep a copy of your rows, then put the rows of the text below in their place. A second table with that name is an error." end),
              (if ((.rows_by_agent // {}) | length) > 0 then "ROWS FOR ONE AGENT KIND: [ui.sidebar.agents.rows_by_agent] (\(.rows_by_agent | keys | join(", "))). These agents keep those rows: remove them to see the step of the task." else empty end))' <<<"$js" 2>/dev/null)"
    [ -z "${note%$'\n'}" ] || printf '%s\n\n' "${note%$'\n'}"
    printf 'Add this text at the end of %s. This command does not write it. The skill agents-sidebar-layout does, with a preview.\n\n' "$LISTS_CFG"
    cat <<'TOML'
[ui.sidebar.agents]
rows = [["state_icon", "machine", "workspace", "$task_step"]]
# end of the text of herdr-graph-engineering
TOML
    printf '\nThen run: herdr server reload-config\nThe list fills at the next change of an agent. At once: bash %s/herdr-lists.sh write\n\n' "$HERE"
    printf 'To go back to the plain list: remove the text (or put your own rows back), then run herdr server reload-config.\n'
    printf 'With no text of the plugin in the file, the plugin writes nothing to the list.\n'
    exit 0
fi

# the storage epoch fence: nothing happens in a storage this release does not know
# shellcheck source=src/epoch.sh
. "$HERE/src/epoch.sh"
epoch_guard --hook
command -v jq >/dev/null 2>&1 || exit 0
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/coalesce.sh
. "$HERE/src/coalesce.sh"
exit_hook() { :; } # no tick of the engine: this only shows

# sock_key: SOCK_KEY, the number Herdr names the client state of a server by (64-bit FNV-1a of the path of
# its client socket, NAME-client.sock beside NAME.sock), so the lists of two Herdr servers never mix. Builtins; bash wraps at 64 bits
SOCK_KEY=""
sock_key() {
    local LC_ALL=C s i c h=$((0xcbf29ce484222325))
    hx_sock
    [ -n "$HX_SOCK" ] || HX_SOCK="/session/${HERDR_SESSION:-}" # only the name of a session is known
    s="${HX_SOCK##*/}"
    case "$s" in ?*.*) s="${s%.*}" ;; esac
    s="${HX_SOCK%/*}/$s-client.sock"
    for ((i = 0; i < ${#s}; i++)); do
        printf -v c '%d' "'${s:i:1}"
        h=$(((h ^ (c & 255)) * 0x100000001b3))
    done
    printf -v SOCK_KEY '%016x' "$h"
}

# width_load: WIDTH: the edge that the user dragged (Herdr keeps it per socket), else the configuration
WIDTH=26
width_load() {
    local f="${XDG_STATE_HOME:-$HOME/.local/state}/herdr/client-shell/local-$SOCK_KEY.json" t="" line re
    WIDTH="$LISTS_WIDTH"
    if [ -r "$f" ]; then
        while IFS= read -r line || [ -n "$line" ]; do t="$t$line"; done <"$f"
        re='"sidebar_width"[[:space:]]*:[[:space:]]*([0-9]{1,4})'
        [[ "$t" =~ $re ]] && WIDTH="${BASH_REMATCH[1]}"
    fi
    WIDTH=$((10#$WIDTH))
    [ "$WIDTH" -le "$((10#$LISTS_MAX))" ] || WIDTH=$((10#$LISTS_MAX))
    [ "$WIDTH" -ge "$((10#$LISTS_MIN))" ] || WIDTH=$((10#$LISTS_MIN))
}

# PLAN_JQ: the snapshot of Herdr to what must change, one line each, fields separated by U+001F:
#   T <space> <name>    a space whose old texts change: epic_head goes, epic_row is the name ($old) or goes too
#   S <pane> <step> <r> <cli>  the step (an orchestrator: "orchestrator", an agent of no task: the label of its tab) and
#                        the rank of an agent: task_step and graph_rank (agents_view); with $cli its program: task_cli
# $ranks: 1 when the view of the agents list is set: only then an agent gets a rank
# $show: 1: every agent as a JSON object in place of these lines
# $cmds: for the pane files of open tasks, the registered command of the agent ("": none); $reg: all registered commands
# $open: the pane files of the agents of open tasks, one path on each line
# shellcheck disable=SC2016
PLAN_JQ='
    def wide: . >= 4352 and (. <= 4447 or (. >= 11904 and . <= 42191) or (. >= 44032 and . <= 55203) or (. >= 63744 and . <= 64255)
        or (. >= 65040 and . <= 65135) or (. >= 65281 and . <= 65376) or (. >= 127744 and . <= 129791) or (. >= 131072 and . <= 262141));
    def cells: if wide then 2 else 1 end;
    def width: [explode[] | cells] | add // 0;
    # cut($n): at most $n columns, with … when something is cut off
    def cut($n): ([$n, 3] | max) as $n | if width <= $n then . else
        (reduce explode[] as $c ({s: [], w: 0, full: false}; if .full or .w + ($c | cells) >= $n then .full = true else .s += [$c] | .w += ($c | cells) end)
            | .s | implode | sub("\\s+$"; "")) + "…" end;
    def clean: gsub("[[:cntrl:]]"; " ") | sub("^\\s+"; "") | sub("\\s+$"; "");
    (.result.snapshot // .result) as $snap | ($snap.workspaces // []) as $ws
    | [$files[] | select((.v | type) == "object")] as $files
    # every open lane: {key, lane, work, workspace}
    | [$files[] | select(.f | endswith("/view-epics.json")) | (if .f == $home_view then $home_key else (.f | rtrimstr("/herdr-graph/view-epics.json")) end) as $k
        | .v.epics[]?.lanes[]? | select(.place == "open") | {key: $k, lane, work, workspace: (.workspace // "")}] as $lanes
    # a lane that needs the user only because its agent asked: the view is of the last pass of the engine, so
    # an agent that works again has its answer
    | ([$files[] | select(.f | contains("/view.d/")) | select(.v.question_live == true and (.v.manual // null | IN(null, false))
            and (any(.v.nodes[]?; .status | IN("blocked", "failed")) | not)) | {key: .f, value: true}] | from_entries) as $asked
    | def key: .worktree.repo_key // "";
      def linked: .worktree.is_linked_worktree == true;
      def info: . as $x | key as $k | (.agent_status // "unknown") as $st
        | (if $k == "" or (linked | not) then null else
             ([$lanes[] | select(.key == $k and .lane == $x.label)][0] // [$lanes[] | select(.key == $k and .workspace != "" and .workspace == $x.workspace_id)][0]) end) as $l
        | ($l.work == "needs" and $asked[(if $k == $home_key then $home_view | rtrimstr("/view-epics.json") else $k + "/herdr-graph" end) + "/view.d/" + $l.lane + ".json"] == true) as $ask
        # the status of a space is that of its done agent until the user looks, so ask the agents too
        | ($st | IN("working", "blocked")) as $busy | ($busy or any(($snap.agents // [])[]; .workspace_id == $x.workspace_id and (.agent_status | IN("working", "blocked")))) as $busy
        # a need of the task itself: not only an agent that waits, whose own status says it
        | {id: .workspace_id, label: (.label // ""), own: ($l.work == "needs" and (($ask and $busy) | not))};
      [$ws[] | info] as $s
    | (if $show == 1 then empty else $ws[] | (if $old == 1 then .label // "" | clean | cut(78) else "" end) as $t
          | select((.tokens.epic_head // "") != "" or (.tokens.epic_row // "") != $t) | "T\u001f\(.workspace_id)\u001f\($t)" end),
      (if $agents == 1 then ([$files[] | select(.f | endswith(".lane")) | {key: (.f | split("/")[-1] | rtrimstr(".lane")), value: .v}] | from_entries) as $p
          | [($snap.agents // [])[] | select((.pane_id // "") != "")] as $ag
          # the orchestrators: by the name in the session file (Herdr can have moved it to another pane), else by the
          # recorded pane: an agent that was resumed by hand has no name
          | ([$files[] | select(.f | test("/herdr-graph/sessions/[^/]+$")) | (.f | split("/")[-1] | rtrimstr(".json")) as $n | .v as $v
              | (if ($v.orchestrator // "") != "" then $v.orchestrator else $n end) as $name | [$ag[] | select(.name == $name)] as $c
              | (if ($c | length) == 1 then $c[0] else [($c[], ($ag[] | select((.name // "") == ""))) | select(.pane_id == $v.pane)][0] end)
              | select(. != null) | {key: .pane_id, value: (("0-" + $n)[:60])}] | from_entries) as $orch
          | ($open | split("\n") | map(select(. != "") | {key: (split("/")[-1] | rtrimstr(".lane")), value: true}) | from_entries) as $opens
          | ([$s[] | select(.own) | {key: .id, value: true}] | from_entries) as $own
          # the tabs with a label of their own: the default label of Herdr is only a number, not always that of the tab.
          # The columns around it: the edge, the icon, the space, " · " and a scroll bar
          | ([$s[] | {key: .id, value: (.label | clean)}] | from_entries) as $names
          | ([($snap.tabs // [])[] | ($names[.workspace_id // ""] // "") as $n | ((.label // "") | clean) as $t
              | select($t != $n and ($t | test("^[0-9]*$") | not)) | {key: .tab_id, value: ($t | cut([$width - 8 - ($n | width), 78] | min))}] | from_entries) as $tabs
          | $ag[] | . as $a | (.pane_id | gsub("[^A-Za-z0-9]"; "_")) as $f | ($p[$f] // null) as $l
          | (if $orch[.pane_id] != null then "orchestrator" elif $l == null or ((.name // "") != "" and ($l.agent // "") != "" and $l.agent != .name) then "" else ($l.node // "") end) as $step
          # done and idle are one rank: a look of the user turns the one into the other
          | (if $ranks == 0 then "" elif $orch[.pane_id] != null then $orch[.pane_id]
             elif $step != "" and $own[.workspace_id // ""] then "1"
             elif .agent_status == "blocked" then "2"
             elif .agent_status == "working" then "4"
             elif (.agent_status | IN("done", "idle")) then (if $step != "" and $opens[$f] then "3" else "5" end)
             else "6" end) as $rank
          | ($step != "") as $lane
          | (if $step != "" then $step else $tabs[.tab_id // ""] // "" end) as $step
          # the program: the registered command that the lane started; an agent of no open lane: by its own name; else the kind
          | (if $cli == 0 then "" elif $cmds | has($f) then ($cmds[$f] | select(. != "")) // $a.agent // ""
             else ([$reg | to_entries[] | .key as $k | select(.value.schema == $a.agent and (($a.name // "") | . == $k or startswith($k + "-"))) | $k] | max_by(length)) // $a.agent // "" end) as $prog
          | if $show == 1 then {i: ([$ag[].pane_id] | index($a.pane_id)), rank: $rank, lane: $lane, icon: (if .agent_status | IN("working", "blocked") then "●" else "○" end),
                space: ($names[.workspace_id // ""] // ""), tab: ([($snap.tabs // [])[] | select(.tab_id == $a.tab_id) | .label // "" | clean | select(test("^[0-9]*$") | not)][0] // ""),
                agent: ((.name // .agent // "") | clean), type: $step, cli: $prog}
            else select($step != (.tokens.task_step // "") or $rank != (.tokens.graph_rank // "") or $prog != (.tokens.task_cli // ""))
                | "S\u001f\(.pane_id)\u001f\($step)\u001f\($rank)\u001f\($prog)" end else empty end)'

# plan SNAPSHOT-FILE: the lines of PLAN_JQ. FILES and OPEN are set by pass
FILES=() OPEN="" CMDS="{}" REG="{}" SHOW=0
plan() {
    local hr ranks=0
    hr="$(home_repo)"
    [ ! -f "$STATE/lists/$SOCK_KEY.view" ] || ranks=1
    [ "$SHOW" = 0 ] || ranks=1
    jq -r --argjson show "$SHOW" --argjson cli "$LISTS_CLI" --argjson reg "$REG" --argjson cmds "$CMDS" --arg open "$OPEN" --argjson ranks "$ranks" --argjson width "$WIDTH" --argjson old "$LISTS_OLD" --argjson agents "$LISTS_AGENTS" \
        --arg home_key "$hr/.git" --arg home_view "$(state_root)/view-epics.json" \
        --slurpfile files <([ "${#FILES[@]}" -eq 0 ] || jq -c '{f: input_filename, v: .}' ${FILES[@]+"${FILES[@]}"} 2>/dev/null) "$PLAN_JQ" "$1" 2>/dev/null
}

# file_add FILE: to FILES when it holds one whole JSON object (a broken file never takes the others with it)
file_add() {
    local l=""
    [ -f "$1" ] || return 0
    { IFS= read -r l <"$1"; } 2>/dev/null
    case "$l" in '{'*'}') FILES[${#FILES[@]}]="$1" ;; esac
}

# texts SNAPSHOT-FILE: writes the changed texts
texts() {
    local kind a b c e args lines
    lines="$(plan "$1")"
    [ -n "$lines" ] || return 0
    while IFS=$'\x1f' read -r kind a b c e; do
        case "$kind" in
            T)
                if [ -n "$b" ]; then args=(--token "epic_row=$b"); else args=(--clear-token epic_row); fi
                hx workspace report-metadata "$a" --source herdr-graph-lists --clear-token epic_head ${args[@]+"${args[@]}"} </dev/null >/dev/null 2>&1 ;;
            S)
                if [ -n "$b" ]; then args=(--token "task_step=$b"); else args=(--clear-token task_step); fi
                if [ -n "$c" ]; then args=(${args[@]+"${args[@]}"} --token "graph_rank=$c"); else args=(${args[@]+"${args[@]}"} --clear-token graph_rank); fi
                if [ -n "$e" ]; then args=(${args[@]+"${args[@]}"} --token "task_cli=$e"); else args=(${args[@]+"${args[@]}"} --clear-token task_cli); fi
                hx pane report-metadata "$a" --source herdr-graph-lists ${args[@]+"${args[@]}"} </dev/null >/dev/null 2>&1 ;;
        esac
    done <<<"$lines"
    return 0
}

# agents_view: every agent, by the token graph_rank, then by the place of the pane. The ranks:
#   0-<session> an orchestrator
#   1 an agent of a task that needs the user, 2 one that waits for an answer
#   3 an agent of an open task that stopped
#   4 one that works
#   5 a quiet one of no open task, 6 one of unknown status
# Never by a status of Herdr (attention, status, seen): a look of the user turns done into idle, and the row
# would jump before a pass could hold it. A look changes no rank, so it writes nothing.
# No filter: an agent that the user resumed is idle, and Herdr itself leaves out a pane with no agent.
# Each pass sets it: Herdr drops the view when the plugin is disabled, and starts nothing when it is enabled
# again. The marker only says that there are a view and ranks to take back when the text is gone; it stays until
# Herdr took the view back
agents_view() {
    local m="$STATE/lists/$SOCK_KEY.view" snap p
    if [ "$LISTS_AGENTS" = 1 ]; then
        hx_socket '{"id":"lists","method":"agent.view.set","params":{"source":"'"$SOURCE"'","label":"by priority","sort":[{"field":{"token":"graph_rank"},"order":"asc"},{"field":"workspace_order","order":"asc"},{"field":"tab_order","order":"asc"},{"field":"pane_order","order":"asc"}]}}' >/dev/null || return 0
        [ -f "$m" ] || { mkdir -p "$STATE/lists" && : >"$m"; }
    elif [ -f "$m" ]; then
        hx_socket '{"id":"lists","method":"agent.view.clear","params":{"source":"'"$SOURCE"'"}}' >/dev/null || return 0
        herdr_bin && snap="$(hx api snapshot 2>/dev/null)" || return 0
        while IFS= read -r p; do
            [ -z "$p" ] || hx pane report-metadata "$p" --source herdr-graph-lists --clear-token graph_rank </dev/null >/dev/null 2>&1
        done < <(jq -r '(.result.snapshot // .result).agents[]? | select(.tokens.graph_rank != null) | .pane_id' <<<"$snap" 2>/dev/null)
        rm -f "$m"
    fi
}

# pass: one write from the present state. SHOW=1: it only prints the agents
pass() {
    local snap key lane d line n agent keys=$'\n' us=$'\x1f'
    lists_config # the user may have changed it since the last pass of this process
    if [ "$SHOW" = 1 ]; then LISTS_AGENTS=1 LISTS_CLI=1; else agents_view; fi
    [ "$LISTS_OLD$LISTS_AGENTS" != 00 ] || return 0
    herdr_bin || return 0
    snap="$(mktemp "${TMPDIR:-/tmp}/herdr-lists.XXXXXX")" || return 0
    if hx api snapshot >"$snap" 2>/dev/null; then
        width_load
        FILES=() OPEN="" CMDS="{}" REG="{}"
        if [ "$LISTS_AGENTS" = 1 ]; then
            # the view of each repository in Herdr: a task that needs the user
            while IFS= read -r key; do
                [ -n "$key" ] || continue
                if [ "$key" = "$(home_repo)/.git" ]; then d="$(state_root)"; else d="$key/herdr-graph"; fi
                case "$keys" in *$'\n'"$d"$'\n'*) ;; *) keys="$keys$d"$'\n'; file_add "$d/view-epics.json" ;; esac
            done < <(jq -r '(.result.snapshot // .result).workspaces[]?.worktree.repo_key // empty' "$snap" 2>/dev/null)
            # the view of each task there that needs the user. By its lane: the user can give its space another name
            while IFS="$us" read -r d lane; do
                case "$lane" in '' | */*) ;; *) file_add "${d%/*}/view.d/$lane.json" ;; esac
            done < <([ "${#FILES[@]}" -eq 0 ] || jq -r '.epics[]?.lanes[]? | select(.place == "open" and .work == "needs") | "\(input_filename)\u001f\(.lane)"' ${FILES[@]+"${FILES[@]}"} 2>/dev/null)
            # the agents of the tasks, and the orchestrators by the mirrors of their session files (write_session)
            n="${#FILES[@]}"
            if [ "$LISTS_CLI" = 1 ]; then
                # shellcheck source=src/agentcmd.sh
                . "$HERE/src/agentcmd.sh"
                REG="$(agentcmd_json)"; [ -n "$REG" ] || REG="{}"
            fi
            while IFS= read -r key; do
                [ -z "$key" ] || file_add "$STATE/panes/$key.lane"
            done < <(jq -r '(.result.snapshot // .result).agents[]?.pane_id // empty | gsub("[^A-Za-z0-9]"; "_")' "$snap" 2>/dev/null)
            # the file of a pane stays when its task is closed: the task is open while its own file is there
            while IFS="$us" read -r d line lane agent; do
                if [ "$line" = "$(home_repo)" ]; then line="$(state_root)"; elif [ -d "$line/.git" ]; then line="$line/.git/herdr-graph"; else line="$(lane_dir "$line" 2>/dev/null)"; fi
                [ -n "$lane" ] && [ -f "$line/$lane.yaml" ] || continue
                OPEN="$OPEN$d"$'\n'
                [ "$REG" = "{}" ] || CMDS="$(jq -c --arg k "$(basename "$d" .lane)" --arg c "$(agentcmd_of "$(read_json "$line/$lane.yaml")" "$agent" 2>/dev/null)" '.[$k] = $c' <<<"$CMDS")"
            done < <([ "${#FILES[@]}" -eq "$n" ] || jq -r '"\(input_filename)\u001f\(.repo // "")\u001f\(.lane // "")\u001f\(.agent // "")"' "${FILES[@]:$n}" 2>/dev/null)
            for d in "$STATE"/sessions/*.yaml; do file_add "${d%.yaml}.json"; done
        fi
        if [ "$SHOW" = 1 ]; then plan "$snap"; else texts "$snap"; fi
    fi
    rm -f "$snap"
}

# event_pass: a pass, then half a second in which more events fold into one next pass
event_pass() { pass; sleep 0.5; }

# one queue and one marker for each server: a pass writes only the list of its own server
sock_key
if [ "$cmd" = agents ]; then SHOW=1; pass; exit 0; fi
[ "$LISTS_OLD$LISTS_AGENTS" != 00 ] || [ -f "$STATE/lists/$SOCK_KEY.view" ] || exit 0
case "$cmd" in
    startup) rm -f "$STATE/lists/$SOCK_KEY.view"; coalesce "herdr-lists-$SOCK_KEY" pass ;;
    event) coalesce "herdr-lists-$SOCK_KEY" event_pass ;;
    write) coalesce "herdr-lists-$SOCK_KEY" pass ;;
esac
exit 0
