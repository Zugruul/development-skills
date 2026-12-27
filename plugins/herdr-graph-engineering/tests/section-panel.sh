#!/usr/bin/env bash
# section-panel.sh -- sourced by run-tests.sh; do not run standalone.
# The Herdr panel plugin: its manifest, the actions (toggle, refresh, next-needs-me,
# worktree-removed, restore), the sidebar tokens and the answer popup, against the stub herdr.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

P_TMP="$(mktemp -d)"
SC="$PLUGIN/scripts"
PREPO="$P_TMP/repo"
git init -q -b main "$PREPO" && git -C "$PREPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
pg() { local s="$1"; shift; (cd "$PREPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID ${P_TAB:+HERDR_TAB_ID=$P_TAB} PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$P_TMP/config" bash "$SC/$s.sh" "$@"); }
# pgc: the same, with colour (NO_COLOR unset).
pgc() { local s="$1"; shift; (cd "$PREPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID -u NO_COLOR PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" HERDR_ENV=1 XDG_CONFIG_HOME="$P_TMP/config" bash "$SC/$s.sh" "$@"); }
E=$'\033'
pst() { printf '%s' "$1" >"$P_TMP/state.json"; : >"$P_TMP/calls.log"; }
sj() { jq -r "$1" "$P_TMP/state.json"; }
pst '{}'

echo "== panel: manifest =="
m="$PLUGIN/herdr-plugin.toml"
mj="$(yq -p=toml -o=json '.' "$m" 2>&1)"
check "the Herdr manifest parses" "herdr-graph-engineering.graph" "$(jq -r .id <<<"$mj")"
for k in id name version min_herdr_version; do
    check "manifest has $k" "ok" "$(jq -r --arg k "$k" 'if has($k) then "ok" else "missing" end' <<<"$mj")"
done
check "the panel is a split pane" "split" "$(jq -r '.panes[] | select(.id == "panel") | .placement' <<<"$mj")"
for e in answer viewer; do
    check "the $e popup is a popup" "popup" "$(jq -r --arg e "$e" '.panes[] | select(.id == $e) | .placement' <<<"$mj")"
done
check "the popups: no detail popup, the view replaced it" "answer data data-popup panel viewer" "$(jq -r '[.panes[].id] | sort | join(" ")' <<<"$mj")"
check "the actions" "data-toggle next-blocked next-done next-failed next-needs-me open-link refresh restart toggle" "$(jq -r '[.actions[].id] | sort | join(" ")' <<<"$mj")"
check "restore runs at startup" "restore" "$(jq -r '.startup[0].command | join(" ")' <<<"$mj")"
check "a removed worktree closes its lane" "worktree.removed" "$(jq -r '.events[0].on' <<<"$mj")"
check "the manifest version matches the plugin" "$(jq -r .version "$PLUGIN/.claude-plugin/plugin.json")" "$(jq -r .version <<<"$mj")"
while IFS= read -r f; do
    ok=0; [[ -f "$PLUGIN/$f" ]] || ok=1
    check_rc "manifest command exists: $f" 0 "$ok"
done < <(jq -r '[.panes[], .actions[], .startup[], .events[]] | .[].command[1]' <<<"$mj" | sort -u)

echo "== panel: lanes =="
pg lane new --repo "$PREPO" --lane task-x --pattern solo --idea x --gate "npm test" >/dev/null
pg lane new --repo "$PREPO" --lane task-y --pattern solo --idea z --gate "npm test" >/dev/null
pg lane new --repo "$PREPO" --lane why-slow --pattern investigate --idea y >/dev/null
pg lane ask --person access --repo "$PREPO" --lane why-slow --node investigate --text "Staging or production?" >/dev/null
RED="${E}[38;2;248;81;73m"
pr() { jq -cn --argjson n "$1" --arg s "$2" --argjson d "$3" --arg r "$4" '{number: $n, url: "https://github.com/o/r/pull/\($n)", state: $s, isDraft: $d, reviewDecision: $r}'; }

echo "== panel: actions =="
pst '{"agents":{"g":{"name":"graph","pane_id":"w1:p1","tab_id":"w1:t1","workspace_id":"w1","agent":"claude","agent_status":"working"}}}'
out="$(P_TAB=w1:t1 pg panel-action toggle)"
check "toggle opens the panel when none is open" "PANEL OPEN" "$out"
check "it opens the panel entrypoint as a split" "panel" "$(sj '.opened[0].entrypoint')"
check "it opens next to the orchestrator when called from elsewhere" "w1:p1" "$(sj '.opened[0].target')"
pst '{"pane_list":[{"pane_id":"w1:p5","tab_id":"w1:t1","terminal_title_stripped":"herdr-graph-panel"},{"pane_id":"w2:p1","tab_id":"w2:t1","terminal_title_stripped":"herdr-graph-panel"}]}'
out="$(P_TAB=w1:t1 pg panel-action toggle)"
check "toggle closes the panel in this tab" "PANEL CLOSED" "$out"
check "only this tab's panel is closed" '["w1:p5"]' "$(jq -c .closed "$P_TMP/state.json")"
# restart (after a plugin update): the panel stays open, in its place; no panel stays none
pst '{"pane_list":[{"pane_id":"w1:p5","tab_id":"w1:t1","terminal_title_stripped":"herdr-graph-panel"}]}'
out="$(pg panel-action restart 2>&1)"
check "restart replaces the open panel" "PANEL RESTARTED 1" "$out"
check "the new panel opens split from the old one" '["w1:p5"]' "$(jq -c '[.opened[].target]' "$P_TMP/state.json")"
check "then the old one closes" '["w1:p5"]' "$(jq -c .closed "$P_TMP/state.json")"
pst '{"plugin_open":"fail","pane_list":[{"pane_id":"w1:p5","tab_id":"w1:t1","terminal_title_stripped":"herdr-graph-panel"}]}'
pg panel-action restart >/dev/null 2>&1
check "a new panel that cannot open: the old one stays open" "null" "$(jq -c .closed "$P_TMP/state.json")"
pst '{"pane_list":[{"pane_id":"w1:p2","tab_id":"w1:t1","terminal_title_stripped":"zsh"}]}'
check "restart with no panel open opens none" "PANEL RESTARTED 0" "$(pg panel-action restart 2>&1)"
check "and closes nothing" "null null" "$(jq -c '.opened, .closed' "$P_TMP/state.json" | tr '\n' ' ' | sed 's/ $//')"
pst '{"pane_list":[{"pane_id":"w1:p5","tab_id":"w1:t1","terminal_title_stripped":"herdr-graph-panel"},{"pane_id":"w1:p2","tab_id":"w1:t1","terminal_title_stripped":"zsh"}]}'
pg panel-action refresh >/dev/null
check "refresh sends no key to a panel pane (the Ink panel watches view.json)" "null" "$(jq -c .sent "$P_TMP/state.json")"
check "refresh writes the request for the engine loop" "REQUESTED" "$(pg ghfacts request)"
pg lane node --repo "$PREPO" --lane why-slow --node investigate --status running --agent claude-why-slow-inv >/dev/null
pst '{"agents":{"a":{"name":"claude-why-slow-inv","pane_id":"w4:p1","workspace_id":"w4","agent":"claude","agent_status":"blocked"}}}'
# the engine loop writes view.json; next-needs-me reads it as it is
pg engine tick --repo "$PREPO" --no-gh >/dev/null 2>&1
out="$(pg panel-action next-needs-me)"
check "next-needs-me focuses the blocked lane agent" "FOCUSED claude-why-slow-inv" "$out"
pst '{"agents":{}}'
pg engine tick --repo "$PREPO" --no-gh >/dev/null 2>&1
check "next-needs-me says when nothing needs you" "NOTHING NEEDS YOU" "$(pg panel-action next-needs-me)"

# next --kind (the actions next-blocked, next-failed, next-done): the jump file for this tab, then this tab's panel takes the focus
JUMP_FILE="$XDG_STATE_HOME/herdr-graph/panel-jump.json"
rm -f "$JUMP_FILE"
pst '{"pane_list":[{"pane_id":"w1:p5","tab_id":"w1:t1","terminal_title_stripped":"herdr-graph-panel"},{"pane_id":"w2:p5","tab_id":"w2:t1","terminal_title_stripped":"herdr-graph-panel"}]}'
out="$(P_TAB=w1:t1 pg panel-action next --kind failed)"
check "next --kind says what it asked" "JUMP failed w1:t1" "$out"
check "next --kind writes the kind and this tab" "failed w1:t1" "$(jq -r '"\(.kind) \(.tab)"' "$JUMP_FILE")"
check "next --kind stamps the time and an id" "ok" "$(jq -r 'if (.at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T")) and (.id | length > 0) then "ok" else "bad" end' "$JUMP_FILE")"
check "next --kind focuses this tab's panel only" '["w1:p5"]' "$(jq -c .plugin_focused "$P_TMP/state.json")"
id1="$(jq -r .id "$JUMP_FILE")"
P_TAB=w1:t1 pg panel-action next --kind "done" >/dev/null
check "a second press is a new jump (another id)" "new" "$([ "$(jq -r .id "$JUMP_FILE")" != "$id1" ] && echo new || echo same)"
pst '{"pane_list":[{"pane_id":"w1:p2","tab_id":"w1:t1","terminal_title_stripped":"zsh"}]}'
P_TAB=w1:t1 pg panel-action next --kind blocked >/dev/null
check "with no panel in the tab, next --kind opens one first" "panel" "$(sj '.opened[0].entrypoint')"
check "then focuses it" '["w9:p9"]' "$(jq -c .plugin_focused "$P_TMP/state.json")"
check_rc "next --kind refuses an unknown kind" 2 "$(P_TAB=w1:t1 pg panel-action next --kind soon >/dev/null 2>&1; echo $?)"

echo "== panel: sidebar tokens and restore =="
pst '{"agents":{"a":{"name":"claude-why-slow-inv","pane_id":"w4:p1","workspace_id":"w4","agent":"claude","agent_status":"working"}}}'
pg status --tokens --repo "$PREPO" >/dev/null
check "tokens go to the lane agent's pane" "w4:p1" "$(sj '.tokens[0].pane')"
check "the tokens name lane, node and step" "--token lane=why-slow --token node=investigate --token step=running" "$(sj '.tokens[0].args')"
pst '{"agents":{"g":{"name":"graph","pane_id":"w1:p1","tab_id":"w1:t1","workspace_id":"w1","agent":"claude","agent_status":"idle"}},"pane_list":[{"pane_id":"w1:p1","tab_id":"w1:t1"}]}'
pg panel-action restore >/dev/null
check "restore reopens the panel next to the orchestrator" "panel w1:p1" "$(sj '"\(.opened[0].entrypoint) \(.opened[0].target)"')"

echo "== panel: a stale panel shell after a Herdr restart =="
# Herdr restores the panel pane as a plain shell: label Graph, the plugin folder as cwd, no title
P_ROOT="$(cd "$PLUGIN" && pwd)"
STALE="{\"pane_id\":\"w1:p2\",\"tab_id\":\"w1:t1\",\"label\":\"Graph\",\"cwd\":\"$P_ROOT\",\"terminal_id\":\"term_new\"}"
pst "{\"agents\":{\"g\":{\"name\":\"graph\",\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\",\"workspace_id\":\"w1\",\"agent\":\"claude\",\"agent_status\":\"idle\"}},\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"},$STALE]}"
out="$(P_TAB=w1:t1 pg panel-action toggle)"
check "toggle with a stale panel shell opens the panel" "PANEL OPEN" "$out"
check "toggle replaces the stale shell in place: one panel, split from it" '["w1:p2"]' "$(jq -c '[.opened[].target]' "$P_TMP/state.json")"
check "toggle closes the stale shell" '["w1:p2"]' "$(jq -c .panes_closed "$P_TMP/state.json")"
# next --kind takes the toggle path: the stale shell becomes the panel, never a second one beside it
pst "{\"agents\":{\"g\":{\"name\":\"graph\",\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\",\"workspace_id\":\"w1\",\"agent\":\"claude\",\"agent_status\":\"idle\"}},\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"},$STALE]}"
out="$(P_TAB=w1:t1 pg panel-action next --kind failed)"
check "next --kind with a stale panel shell says what it asked" "JUMP failed w1:t1" "$out"
check "next --kind replaces the stale shell in place: one panel, split from it" '["w1:p2"]' "$(jq -c '[.opened[].target]' "$P_TMP/state.json")"
check "next --kind closes the stale shell" '["w1:p2"]' "$(jq -c .panes_closed "$P_TMP/state.json")"
check "next --kind focuses the new panel" '["w9:p9"]' "$(jq -c .plugin_focused "$P_TMP/state.json")"
# the orchestrator came back without its name (Herdr 0.9.5): restore still replaces the stale shell
pst "{\"agents\":{\"g\":{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\",\"workspace_id\":\"w1\",\"agent\":\"claude\",\"agent_status\":\"idle\"}},\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"},$STALE]}"
pg panel-action restore >/dev/null
check "restore replaces a stale shell without a named orchestrator" '["w1:p2"]' "$(jq -c '[.opened[].target]' "$P_TMP/state.json")"
check "restore closes the stale shell" '["w1:p2"]' "$(jq -c .panes_closed "$P_TMP/state.json")"
pst "{\"agents\":{\"g\":{\"name\":\"graph\",\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\",\"workspace_id\":\"w1\",\"agent\":\"claude\",\"agent_status\":\"idle\"}},\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"},$STALE]}"
pg panel-action restore >/dev/null
check "restore with the orchestrator named: the stale shell becomes the one panel" '["w1:p2"]' "$(jq -c '[.opened[].target]' "$P_TMP/state.json")"
# a user shell with the label alone or the cwd alone, and a live panel, are never closed
USERS="{\"pane_id\":\"w1:p3\",\"tab_id\":\"w1:t1\",\"label\":\"Graph\",\"cwd\":\"/home/u\"},{\"pane_id\":\"w1:p4\",\"tab_id\":\"w1:t1\",\"cwd\":\"$P_ROOT\"}"
pst "{\"agents\":{\"g\":{\"name\":\"graph\",\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\",\"workspace_id\":\"w1\",\"agent\":\"claude\",\"agent_status\":\"idle\"}},\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"},$USERS]}"
pg panel-action restore >/dev/null
check "restore never closes a user shell with only the label or only the cwd" "null" "$(jq -c .panes_closed "$P_TMP/state.json")"
check "and opens the panel next to the orchestrator" '["w1:p1"]' "$(jq -c '[.opened[].target]' "$P_TMP/state.json")"
pst "{\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"},$USERS]}"
P_TAB=w1:t1 pg panel-action toggle >/dev/null
check "toggle never closes a user shell with only the label or only the cwd" "null" "$(jq -c .panes_closed "$P_TMP/state.json")"
# case 6: the stale shell sits in an older copy of the plugin (an earlier update; a pruned copy
# that no longer exists): it is still replaced, never left beside a second panel
for OLD in "/h/.config/herdr/plugins/github-installations/herdr-graph-engineering.graph-0a1b/12-0/checkout/plugins/herdr-graph-engineering" "$P_TMP/pruned/99-0/checkout/plugins/herdr-graph-engineering/"; do
    case "$OLD" in /h/*) W="an older update" ;; *) W="a pruned copy that is gone" ;; esac
    OLDS="{\"pane_id\":\"w1:p6\",\"tab_id\":\"w1:t1\",\"label\":\"Graph\",\"cwd\":\"$OLD\",\"terminal_id\":\"term_new\"}"
    pst "{\"agents\":{\"g\":{\"name\":\"graph\",\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\",\"workspace_id\":\"w1\",\"agent\":\"claude\",\"agent_status\":\"idle\"}},\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"},$OLDS]}"
    pg panel-action restore >/dev/null
    check "restore replaces a stale shell in an older plugin copy ($W)" '["w1:p6"] ["w1:p6"]' "$(jq -c '[.opened[].target], .panes_closed' "$P_TMP/state.json" | paste -sd" " -)"
    pst "{\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"},$OLDS]}"
    P_TAB=w1:t1 pg panel-action toggle >/dev/null
    check "toggle replaces a stale shell in an older plugin copy ($W): no second panel" '["w1:p6"] ["w1:p6"]' "$(jq -c '[.opened[].target], .panes_closed' "$P_TMP/state.json" | paste -sd" " -)"
done
pst "{\"pane_list\":[{\"pane_id\":\"w1:p5\",\"tab_id\":\"w1:t1\",\"label\":\"Graph\",\"cwd\":\"$P_ROOT\",\"terminal_title_stripped\":\"herdr-graph-panel\"}]}"
pg panel-action restore >/dev/null
check "a live panel (its title) is not taken for a stale shell" "null null" "$(jq -c '[.panes_closed, .opened] | map(tostring) | join(" ")' -r "$P_TMP/state.json")"

echo "== panel: the data pane (data-toggle) =="
# its own state folders: the opened-pane record (data-panes) and the selection files (data-select/)
PD="$P_TMP/dstate" PX="$P_TMP/xstate"
PSEL="$PX/herdr-graph/data-select"
mkdir -p "$PD" "$PSEL"
pgd() { local s="$1"; shift; (cd "${PGD_CWD:-$PREPO}" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID ${P_TAB:+HERDR_TAB_ID=$P_TAB} PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$P_TMP/config" HERDR_PLUGIN_STATE_DIR="$PD" XDG_STATE_HOME="$PX" bash "$SC/$s.sh" "$@"); }
PCOMMON="$(git -C "$PREPO" rev-parse --path-format=absolute --git-common-dir)"
# work w1:p1 | graph panel w1:p2 in one tab of W columns; the graph panel at ratio R0 of the outer split
dlay() { # W R0 [extra state json]
    pst "$(jq -cn --argjson w "$1" --argjson r "$2" --argjson x "${3:-"{}"}" '{lay: {W: $w, r0: $r, r1: null, work: "w1:p1", graph: "w1:p2", data: null},
        pane_list: [{pane_id: "w1:p1", tab_id: "w1:t1"}, {pane_id: "w1:p2", tab_id: "w1:t1", terminal_title_stripped: "herdr-graph-panel"}]} * $x')"
}
widths() { HERDR_STUB_DIR="$P_TMP" "$FIX/stub-herdr/herdr" pane layout | jq -c '[.result.layout.panes[].rect.width]'; }
rm -f "$PD/data-panes"
check "the manifest has the data pane: a split running the panel bundle with --data" "split bash scripts/panel-ink.sh --data" "$(jq -r '.panes[] | select(.id == "data") | "\(.placement) \(.command | join(" "))"' <<<"$mj")"
check "the split data pane has no width (Herdr refuses one on a split)" "null" "$(jq -c '.panes[] | select(.id == "data") | .width' <<<"$mj")"
check "the narrow fallback is a 90% x 80% popup" "popup 90% 80%" "$(jq -r '.panes[] | select(.id == "data-popup") | "\(.placement) \(.width) \(.height)"' <<<"$mj")"
check "the data-toggle action" "Graph: toggle data pane" "$(jq -r '.actions[] | select(.id == "data-toggle") | .title' <<<"$mj")"
# 260 columns, work 200 | graph 60: the work pane keeps half of what the graph panel leaves (100),
# the data pane gets the other 100, the graph panel keeps its 60
dlay 260 0.7692308
out="$(P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2)"
check "data-toggle opens the data pane when none is open" "DATA OPEN split" "$out"
check "it splits the graph panel to the right" "data w1:p2" "$(sj '"\(.opened[0].entrypoint) \(.opened[0].target)"')"
check "the pane gets its graph panel, the repository (git common dir) and the lane" "w1:p2 $PCOMMON mon" "$(sj '"\(.opened[0].env.DATA_SOURCE) \(.opened[0].env.DATA_REPO) \(.opened[0].env.DATA_LANE)"')"
check "the widths reach their targets: work 100, graph 60, data 100" "[100,60,100]" "$(widths)"
check "one resize call a split when the change is at most 0.5" "2" "$(sj '.resizes | length')"
check "the outer split moves from the graph panel, the inner from the data pane" "w1:p2 left|w1:p7 left" "$(sj '[.resizes[] | "\(.pane) \(.direction)"] | join("|")')"
check "the record holds tab, pane, terminal, placement, graph panel, repository, lane and ratios" "w1:t1 w1:p7 term_d1 split w1:p2 $PCOMMON mon 0.7692308" "$(cut -f1-8 "$PD/data-panes" | tr '\t' ' ')"
out="$(P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2)"
check "data-toggle closes the open data pane" "DATA CLOSED" "$out"
check "the close is the plugin pane close" '["w1:p7"]' "$(jq -c .closed "$P_TMP/state.json")"
check "the close gives work and graph panel their old widths back" "[200,60]" "$(widths)"
check "the close deletes the record line" "0" "$(grep -c . "$PD/data-panes" 2>/dev/null || echo 0)"
# 240 columns, work 216 | graph 24: the outer change is 0.508, so it takes 2 calls; the graph panel grows to 51
dlay 240 0.9
P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2 >/dev/null
check "a change over 0.5 takes 2 calls on that split" "w1:p2 0.5|w1:p2" "$(sj '[.resizes[] | select(.pane == "w1:p2") | "\(.pane) \(.amount)"] | .[0] + "|" + (.[1] | split(" ")[0])')"
check "a graph panel under 51 columns grows to 51; the data pane gets at least 63" "[94,51,95]" "$(widths)"
# under 83 + 51 + 63 = 197 columns: the popup, no split, no resize
dlay 190 0.7
out="$(P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2)"
check "a tab under 197 columns opens the popup" "DATA OPEN popup" "$out"
check "the popup entrypoint, no split" "data-popup" "$(sj '[.opened[].entrypoint] | join(" ")')"
check "and no resize" "0" "$(sj '.resizes | length')"
# the scratch Herdr run: a popup open answers {"type":"ok"} (no pane id) and no pane list has it
check "a popup is not recorded (no pane id to close or restore)" "0" "$(grep -c . "$PD/data-panes" 2>/dev/null || echo 0)"
check "the popup takes the focus: its keys (x, D, Ctrl+C) end it, which closes it" "yes" "$(sj 'if [.opened[] | select(.entrypoint == "data-popup")][0].focus == "focus" then "yes" else "no" end')"
out="$(P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2 2>&1)"
check "data-toggle while a popup is open says how to close it" "a data popup is already open" "$out"
# the popup gets no keys in Herdr 0.9.5 (the scratch run): D in the graph panel closes it. panel-ink.sh
# records the popup's pid; data-toggle ends that process, only while it runs the data pane bundle
PFB="$P_TMP/fakebin"; mkdir -p "$PFB"
# shellcheck disable=SC2016  # the stub's own text
printf '#!/bin/bash\n[ "${1:-}" = --version ] && { echo v24.0.0; exit 0; }\necho "pid $$"\n' >"$PFB/node"; chmod +x "$PFB/node"
out="$(PATH="$PFB:$PATH" HERDR_PLUGIN_ENTRYPOINT_ID=data-popup HERDR_PLUGIN_STATE_DIR="$PD" bash "$SC/panel-ink.sh" --data)"
check "panel-ink.sh records the data popup's pid (exec keeps it)" "$(sed -n 's/^pid //p' <<<"$out")" "$(cut -f1 "$PD/data-popup.pid" 2>/dev/null)"
rm -f "$PD/data-popup.pid"
PATH="$PFB:$PATH" HERDR_PLUGIN_ENTRYPOINT_ID=data HERDR_PLUGIN_STATE_DIR="$PD" bash "$SC/panel-ink.sh" --data >/dev/null
check "the split data pane records no popup pid" "none" "$([ -e "$PD/data-popup.pid" ] && echo kept || echo none)"
(exec -a "node $PLUGIN/panel/dist/panel.mjs --data" sleep 30) & ppid_fake=$!
printf '%s\n' "$ppid_fake" >"$PD/data-popup.pid"
out="$(P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2 2>&1)"
check "data-toggle closes an open data popup by ending its process" "DATA CLOSED" "$out"
check "the popup process is gone" "gone" "$(kill -0 "$ppid_fake" 2>/dev/null && echo alive || echo gone)"
check "its pid file is gone" "gone" "$([ -e "$PD/data-popup.pid" ] && echo kept || echo gone)"
(exec -a "sleep-not-ours" sleep 30) & pother=$!
printf '%s\n' "$pother" >"$PD/data-popup.pid"
pst '{"lay": null}'
P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2 >/dev/null 2>&1
check "a pid file naming another process: that process is never ended" "alive" "$(kill -0 "$pother" 2>/dev/null && echo alive || echo gone)"
kill "$pother" 2>/dev/null; wait "$pother" 2>/dev/null
rm -f "$PD/data-popup.pid"
# a resize that misses its target: close the split, give the widths back, open the popup, say why
dlay 260 0.7692308 '{"resize_frozen": true}'
out="$(P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2)"
check "a resize that misses its target falls back to the popup" "DATA OPEN popup" "$out"
check "the split is closed first" '["w1:p7"]' "$(jq -c .closed "$P_TMP/state.json")"
check "and a notification says why" "Data pane opened as a popup" "$(sj '.notified | join(" ")')"
check "the split's record line is gone; the popup has none" "0" "$(grep -c . "$PD/data-panes" 2>/dev/null || echo 0)"
rm -f "$PD/data-panes"
# its own lock: two presses at the same moment never open two panes
dlay 260 0.7692308
(P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2 >/dev/null 2>&1) &
(P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2 >/dev/null 2>&1) &
wait
check "two presses at once open one data pane at most" "1" "$(sj '[.opened[] | select(.entrypoint == "data" or .entrypoint == "data-popup")] | length')"
# on a failure, what each open was and the calls the two presses made
[ "$(sj "[.opened[] | select(.entrypoint == \"data\" or .entrypoint == \"data-popup\")] | length")" -le 1 ] || { jq -c .opened "$P_TMP/state.json"; cat "$P_TMP/calls.log"; } | sed "s/^/     /"
check "data-toggle has a lock of its own, never the graph toggle's" "data-toggle.lock" "$(grep -o 'data-toggle\.lock' "$SC/panel-action.sh" | head -1)"
rm -f "$PD/data-panes"
# the data pane's title is never taken for the graph panel: the graph toggle opens a graph panel
pst '{"pane_list":[{"pane_id":"w1:p7","tab_id":"w1:t1","terminal_title_stripped":"herdr-graph-data"}]}'
check "the graph toggle does not take the data pane for the graph panel" "PANEL OPEN" "$(P_TAB=w1:t1 pgd panel-action toggle)"
# selection files of panes Herdr no longer lists are deleted; nothing else in the folder is touched
dlay 260 0.7692308
printf '{}' >"$PSEL/w1:p2.json"; printf '{}' >"$PSEL/w5:p1.json"; printf 'x' >"$PSEL/notes.txt"
P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2 >/dev/null
# shellcheck disable=SC2012  # the file names are plain
check "data-toggle deletes the selection files of closed panes only" "notes.txt w1:p2.json" "$(cd "$PSEL" && ls | tr '\n' ' ' | sed 's/ $//')"
pst '{"pane_list_fail": true}'
printf '{}' >"$PSEL/w5:p1.json"
P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2 >/dev/null 2>&1
check "with no pane list, no selection file is deleted" "yes" "$([ -f "$PSEL/w5:p1.json" ] && echo yes || echo no)"
rm -f "$PD/data-panes" "$PSEL"/*

echo "== panel: restart replaces the data pane too (after a plugin update) =="
# F24: a data pane kept the old copy through self-updates; restart now replaces it like the graph panel
dlay 260 0.7692308
P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2 >/dev/null
pst "$(jq -c '.opened = [] | .closed = [] | .resizes = []' "$P_TMP/state.json")"
out="$(pgd panel-action restart 2>/dev/null)"
check "restart with a data pane open still replaces the graph panel" "PANEL RESTARTED 1" "$out"
check "the data pane closes first, then the old graph panel" '["w1:p7","w1:p2"]' "$(jq -c .closed "$P_TMP/state.json")"
check "the data pane opens again next to the new graph panel, with its repository and lane" "data w9:p9 $PCOMMON mon" "$(sj '[.opened[] | select(.entrypoint == "data")][0] | "\(.entrypoint) \(.target) \(.env.DATA_REPO) \(.env.DATA_LANE)"')"
check "its widths are set again: work 100, graph 60, data 100" "[100,60,100]" "$(widths)"
check "its new record names the new graph panel and keeps the ratio from before the first open" "w1:p7 split w9:p9 mon 0.7692308" "$(cut -f2,4,5,7,8 "$PD/data-panes" | tr '\t' ' ')"
# a record whose pane runs no more (another terminal id): restart leaves it alone, and opens no data pane
pst "$(jq -c '.opened = [] | .closed = [] | .pane_list |= map(if .pane_id == "w1:p7" then .terminal_id = "term_other" else . end)' "$P_TMP/state.json")"
pgd panel-action restart >/dev/null 2>&1
check "a recorded data pane that no longer runs is not closed or reopened" "[] []" "$(jq -c '[.closed[] | select(. == "w1:p7")], [.opened[] | select(.entrypoint == "data")]' "$P_TMP/state.json" | paste -sd' ' -)"
rm -f "$PD/data-panes" "$PD/panels"

echo "== panel: the data pane after a Herdr restart (restore) =="
# Herdr restored the data split as a /bin/sh labelled "Data", same pane id, a new terminal id; its
# ratios came back. plugin pane close fails on it (plugin_pane_not_found); pane close works.
drec() { # lines of: tab pane terminal placement graph lane
    : >"$PD/data-panes"
    while read -r t p term pl g l; do
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$t" "$p" "$term" "$pl" "$g" "$PCOMMON" "$l" 0.7692308 0.3846154 0.375 >>"$PD/data-panes"
    done
}
dstale() { # W [extra state json]: the restored layout with a stale Data shell w1:p7
    pst "$(jq -cn --argjson w "$1" --argjson x "${2:-"{}"}" '{lay: {W: $w, r0: 0.3846154, r1: 0.375, work: "w1:p1", graph: "w1:p2", data: "w1:p7"},
        data_pane_id: "w1:p6", plugin_close_fail: ["w1:p7"],
        agents: {g: {name: "graph", pane_id: "w1:p1", tab_id: "w1:t1", workspace_id: "w1", agent: "claude", agent_status: "idle"}},
        pane_list: [{pane_id: "w1:p1", tab_id: "w1:t1"}, {pane_id: "w1:p2", tab_id: "w1:t1", terminal_title_stripped: "herdr-graph-panel"},
                    {pane_id: "w1:p7", tab_id: "w1:t1", label: "Data", terminal_id: "term_new"}]} * $x')"
}
dclosed() { jq -c '[.panes_closed // [] | .[]]' "$P_TMP/state.json"; }
dopened() { jq -c '[.opened // [] | .[] | select(.entrypoint == "data" or .entrypoint == "data-popup") | "\(.entrypoint) \(.env.DATA_LANE)"]' "$P_TMP/state.json"; }
export HERDR_GRAPH_DATA_RESTORE_POLL=0.2 HERDR_GRAPH_DATA_RESTORE_WAIT=1
printf 'w1:t1 w1:p7 term_old split w1:p2 mon\n' | drec
dstale 260
pgd panel-action restore >/dev/null 2>&1
check "restore closes the recorded stale Data shell with pane close" '["w1:p7"]' "$(dclosed)"
check "never with plugin pane close (it fails on a restored shell)" "0" "$(grep -c 'plugin pane close w1:p7' "$P_TMP/calls.log")"
check "and opens the data pane again with its lane" '["data mon"]' "$(dopened)"
check "with its repository" "$PCOMMON" "$(sj '[.opened[] | select(.entrypoint == "data")][0].env.DATA_REPO')"
check "the new record keeps the ratio from before the first open" "w1:p6 0.7692308" "$(cut -f2,8 "$PD/data-panes" | tr '\t' ' ')"
check "the widths are set again: work 100, graph 60, data 100" "[100,60,100]" "$(widths)"
# never closed: a pane no record names, in any form
for case in norecord emptyrecord; do
    rm -f "$PD/data-panes"; [ "$case" = emptyrecord ] && : >"$PD/data-panes"
    dstale 260
    pgd panel-action restore >/dev/null 2>&1
    check "no record ($case): no pane is closed" "[]" "$(dclosed)"
    check "no record ($case): no data pane opens" "[]" "$(dopened)"
done
printf 'w1:t1 w1:p7 term_old split w1:p2 mon\n' | drec
dstale 260 '{"pane_list": [{"pane_id": "w1:p1", "tab_id": "w1:t1"}, {"pane_id": "w1:p2", "tab_id": "w1:t1", "terminal_title_stripped": "herdr-graph-panel"},
    {"pane_id": "w1:p5", "tab_id": "w1:t1", "label": "Data", "terminal_id": "term_user"}]}'
rm -f "$PD/data-pane.log"
pgd panel-action restore >/dev/null 2>&1
check "a pane labelled Data whose pane id is not recorded (a user's or another plugin's) stays" "[]" "$(dclosed)"
check "and the log says it was left" "unknown pane w1:p5 labelled Data left open" "$(cat "$PD/data-pane.log" 2>/dev/null)"
printf 'w1:t1 w1:p7 term_old split w1:p2 mon\n' | drec
dstale 260 '{"pane_list": [{"pane_id": "w1:p1", "tab_id": "w1:t1"}, {"pane_id": "w1:p2", "tab_id": "w1:t1", "terminal_title_stripped": "herdr-graph-panel"},
    {"pane_id": "w1:p7", "tab_id": "w2:t1", "label": "Data", "terminal_id": "term_new"}]}'
pgd panel-action restore >/dev/null 2>&1
check "a recorded pane id in another tab stays" "[]" "$(dclosed)"
printf 'w1:t1 w1:p7 term_old split w1:p2 mon\n' | drec
dstale 260 '{"pane_list": [{"pane_id": "w1:p1", "tab_id": "w1:t1"}, {"pane_id": "w1:p2", "tab_id": "w1:t1", "terminal_title_stripped": "herdr-graph-panel"},
    {"pane_id": "w1:p7", "tab_id": "w1:t1", "label": "Notes", "terminal_id": "term_new"}]}'
pgd panel-action restore >/dev/null 2>&1
check "a recorded pane whose label changed stays" "[]" "$(dclosed)"
printf 'w1:t1 w1:p7 term_old split w1:p2 mon\n' | drec
dstale 260 '{"pane_list": [{"pane_id": "w1:p1", "tab_id": "w1:t1"}, {"pane_id": "w1:p2", "tab_id": "w1:t1", "terminal_title_stripped": "herdr-graph-panel"},
    {"pane_id": "w1:p7", "tab_id": "w1:t1", "label": "Data", "terminal_id": "term_old"}]}'
pgd panel-action restore >/dev/null 2>&1
check "a recorded pane that still runs the data pane (its terminal id) stays" "[]" "$(dclosed)"
check "and is not opened a second time" "[]" "$(dopened)"
printf 'w1:t1 w1:p7 term_old split w1:p2 mon\n' | drec
dstale 260 '{"pane_list": [{"pane_id": "w1:p1", "tab_id": "w1:t1"}, {"pane_id": "w1:p2", "tab_id": "w1:t1", "terminal_title_stripped": "herdr-graph-panel"},
    {"pane_id": "w1:p7", "tab_id": "w1:t1", "label": "Data", "terminal_id": "term_new", "terminal_title_stripped": "herdr-graph-data"}]}'
pgd panel-action restore >/dev/null 2>&1
check "a recorded pane that still runs the data pane (its title) stays" "[]" "$(dclosed)"
# two tabs keep their own record lines: each is closed and opened again with its own lane
printf 'w1:t1 w1:p7 term_old split w1:p2 mon\nw2:t1 w2:p7 term_old2 split w2:p2 mon-b\n' | drec
dstale 260 '{"pane_list": [{"pane_id": "w1:p1", "tab_id": "w1:t1"}, {"pane_id": "w1:p2", "tab_id": "w1:t1", "terminal_title_stripped": "herdr-graph-panel"},
    {"pane_id": "w1:p7", "tab_id": "w1:t1", "label": "Data", "terminal_id": "term_new"},
    {"pane_id": "w2:p2", "tab_id": "w2:t1", "terminal_title_stripped": "herdr-graph-panel"}, {"pane_id": "w2:p7", "tab_id": "w2:t1", "label": "Data", "terminal_id": "term_new2"}]}'
pgd panel-action restore >/dev/null 2>&1
check "two tabs: both stale shells are closed" '["w1:p7","w2:p7"]' "$(dclosed)"
check "two tabs: each tab with room opens again with its own lane; no popup" '["data mon"]' "$(dopened)"
# a tab too narrow after the restart: no popup (Herdr shows a popup over the tab on screen, which
# may be another tab), and the log says why
printf 'w1:t1 w1:p7 term_old split w1:p2 mon\n' | drec
dstale 180
rm -f "$PD/data-pane.log"
pgd panel-action restore >/dev/null 2>&1
check "a narrow tab after the restart opens no popup" '[]' "$(dopened)"
check "and the log says why" "not reopened" "$(cat "$PD/data-pane.log" 2>/dev/null)"
# a record whose tab is gone is deleted, and nothing opens for it
printf 'w3:t1 w3:p7 term_old split w3:p2 mon\n' | drec
dstale 260
pgd panel-action restore >/dev/null 2>&1
check "a record whose tab is gone opens nothing" "[]" "$(dopened)"
check "and its line is deleted" "0" "$(grep -c . "$PD/data-panes")"
# panes that Herdr lists 3 s after the hook started are still found
printf 'w1:t1 w1:p7 term_old split w1:p2 mon\n' | drec
dstale 260 "$(jq -cn --argjson at "$(( $(date +%s) + 3 ))" '{late_at: $at, late_panes: [{pane_id: "w1:p7", tab_id: "w1:t1", label: "Data", terminal_id: "term_new"}],
    pane_list: [{pane_id: "w1:p1", tab_id: "w1:t1"}, {pane_id: "w1:p2", tab_id: "w1:t1", terminal_title_stripped: "herdr-graph-panel"}]}')"
HERDR_GRAPH_DATA_RESTORE_WAIT=10 pgd panel-action restore >/dev/null 2>&1
check "a stale shell listed 3 s after the hook starts is still closed" '["w1:p7"]' "$(dclosed)"
# nothing waits past the limit (10 s; a test sets 2 s): a recorded pane that never comes back
printf 'w1:t1 w1:p7 term_old split w1:p2 mon\n' | drec
dstale 260 '{"lay": {"r0": 0.7692308, "r1": null, "data": null}, "pane_list": [{"pane_id": "w1:p1", "tab_id": "w1:t1"}, {"pane_id": "w1:p2", "tab_id": "w1:t1", "terminal_title_stripped": "herdr-graph-panel"}]}'
t0="$(ms)"
HERDR_GRAPH_DATA_RESTORE_WAIT=2 pgd panel-action restore >/dev/null 2>&1
t1="$(ms)"
check "the wait for restored panes ends at its limit" "bounded" "$( [ $((t1 - t0)) -lt 5000 ] && echo bounded || echo "waited $((t1 - t0)) ms")"
check "the limit is 10 s" "DATA_RESTORE_WAIT=10" "$(grep -o 'DATA_RESTORE_WAIT=10' "$SC/panel-action.sh" | head -1)"
check "a recorded pane that never came back: the data pane opens again in its tab" '["data mon"]' "$(dopened)"
# an empty field (the Herdr action passes no --lane) keeps its place: a tab is IFS white space, so a
# plain read joins two tabs and moves every later field one place left
rm -f "$PD/data-panes"
dlay 260 0.7692308
P_TAB=w1:t1 pgd panel-action data-toggle --repo "$PREPO" --source w1:p2 >/dev/null
check "an open without --lane records an empty lane" "w1:p7|split||0.7692308" "$(cut -f2,4,7,8 "$PD/data-panes" | tr '\t' '|')"
dstale 260 '{"pane_list": [{"pane_id": "w1:p1", "tab_id": "w1:t1"}, {"pane_id": "w1:p2", "tab_id": "w1:t1", "terminal_title_stripped": "herdr-graph-panel"},
    {"pane_id": "w1:p7", "tab_id": "w1:t1", "label": "Data", "terminal_id": "term_new"}]}'
pgd panel-action restore >/dev/null 2>&1
check "restore of a record with an empty lane: the split again, not the popup" '["data "]' "$(dopened)"
check "with its widths: work 100, graph 60, data 100" "[100,60,100]" "$(widths)"
check "the new record keeps the empty lane and the ratio from before the first open" "w1:p6|split||0.7692308" "$(cut -f2,4,7,8 "$PD/data-panes" | tr '\t' '|')"
P_TAB=w1:t1 pgd panel-action data-toggle --source w1:p2 >/dev/null 2>&1
check "its close gives the widths from before the first open back" "[200,60]" "$(widths)"
# the geometry read keeps an empty field too: no pane left of the graph panel
rm -f "$PD/data-panes"
dlay 260 0.7692308 '{"lay": {"work": null}}'
out="$(P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2)"
check "no pane left of the graph panel: the split still opens" "DATA OPEN split" "$out"
check "and the graph panel keeps its 60 columns" "60" "$(widths | jq '.[1]')"
rm -f "$PD/data-panes"
# restore waits for recorded panes without the graph toggle lock: a toggle in that time works
printf 'w1:t1 w1:p7 term_old split w1:p2 mon\n' | drec
dstale 260 '{"lay": {"r0": 0.7692308, "r1": null, "data": null}, "pane_list": [{"pane_id": "w1:p1", "tab_id": "w1:t1"}, {"pane_id": "w1:p2", "tab_id": "w1:t1", "terminal_title_stripped": "herdr-graph-panel"}]}'
(HERDR_GRAPH_DATA_RESTORE_WAIT=2 pgd panel-action restore >/dev/null 2>&1) &
rpid=$!
sleep 0.8
out="$(P_TAB=w1:t1 HERDR_GRAPH_LOCK_TRIES=2 pgd panel-action toggle 2>&1)"
wait "$rpid"
check "a graph toggle while restore waits for data panes is not refused" "PANEL" "$out"
check "restore prints the sidebar tokens before its data wait" "yes" "$(awk '/^restore\)/,/;;/' "$SC/panel-action.sh" | awk '/status\.sh/ {s = NR} /data_restore/ {d = NR} END {print (s && d && s < d) ? "yes" : "no"}')"
rm -f "$PD/data-panes"
# one state folder: a data-toggle without HERDR_PLUGIN_STATE_DIR (D runs it from the graph panel's
# process) records where the startup restore (Herdr sets the folder) reads it
PH="$PX/herdr/plugins/herdr-graph-engineering.graph"
rm -f "$PH/data-panes"
dlay 260 0.7692308
(PD=; P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2 >/dev/null)
check "data-toggle without HERDR_PLUGIN_STATE_DIR records in Herdr's plugin state folder" "1" "$(grep -c . "$PH/data-panes" 2>/dev/null || echo 0)"
dstale 260 '{"pane_list": [{"pane_id": "w1:p1", "tab_id": "w1:t1"}, {"pane_id": "w1:p2", "tab_id": "w1:t1", "terminal_title_stripped": "herdr-graph-panel"},
    {"pane_id": "w1:p7", "tab_id": "w1:t1", "label": "Data", "terminal_id": "term_new"}]}'
# shellcheck disable=SC2030  # PD only for this call
(PD="$PH"; pgd panel-action restore >/dev/null 2>&1)
check "the startup restore (HERDR_PLUGIN_STATE_DIR set) reads that record" '["w1:p7"]' "$(dclosed)"
rm -rf "${PH:?}"
# the data pane gets its tab too: the selection file key without a pane id is the tab
# shellcheck disable=SC2031  # PD is set again for each call
rm -f "$PD/data-panes"
dlay 260 0.7692308
P_TAB=w1:t1 pgd panel-action data-toggle --lane mon --repo "$PREPO" --source w1:p2 >/dev/null
check "the data pane gets its tab (DATA_TAB, the selection key without a pane id)" "w1:t1" "$(sj '[.opened[] | select(.entrypoint == "data")][0].env.DATA_TAB')"
# the Herdr action runs in the plugin folder (the scratch Herdr run): without --repo the repository is
# the focused pane's cwd from HERDR_PLUGIN_CONTEXT_JSON, else the workspace cwd
# shellcheck disable=SC2031  # PD is set again for each call
rm -f "$PD/data-panes"
dlay 260 0.7692308
# shellcheck disable=SC2031  # PD is set again for each call
out="$(cd "$PD" && P_TAB=w1:t1 PGD_CWD="$PD" HERDR_PLUGIN_CONTEXT_JSON="{\"workspace_cwd\":\"/nowhere\",\"focused_pane_cwd\":\"$PREPO\"}" pgd panel-action data-toggle --source w1:p2 2>&1)"
check "the Herdr action (no --repo, run in the plugin folder) takes the focused pane's repository" "DATA OPEN split" "$out"
check "its DATA_REPO is that git common dir" "$PCOMMON" "$(sj '[.opened[] | select(.entrypoint == "data")][0].env.DATA_REPO')"
unset HERDR_GRAPH_DATA_RESTORE_POLL HERDR_GRAPH_DATA_RESTORE_WAIT
check "restore takes the data-toggle lock for its data part" "yes" "$(grep -q 'take_data_lock' "$SC/panel-action.sh" && echo yes || echo no)"
# shellcheck disable=SC2016  # a literal command
check "the README names the data pane, its key and its action" "D" "$(grep -o 'data-toggle' "$PLUGIN/README.md" >/dev/null && grep -o '`D`' "$PLUGIN/README.md" | head -1 | tr -d '`')"
# shellcheck disable=SC2031  # PD is set again for each call
rm -f "$PD/data-panes"

echo "== panel: one state folder for the startup restore and the hook restore =="
# Herdr's startup entry sets HERDR_PLUGIN_STATE_DIR; the SessionStart hook's detached restore
# (resume.sh) runs without it: both must take the same toggle lock and the same panels file
P_XS="$P_TMP/xs"
P_HS="$P_XS/herdr/plugins/herdr-graph-engineering.graph"
pgs() { XDG_STATE_HOME="$P_XS" HERDR_GRAPH_LOCK_TRIES=2 pg "$@"; }
pgh() { (unset HERDR_PLUGIN_STATE_DIR; XDG_STATE_HOME="$P_XS" HERDR_GRAPH_LOCK_TRIES=2 pg "$@"); }
P_ORCH='{"agents":{"g":{"name":"graph","pane_id":"w1:p1","tab_id":"w1:t1","workspace_id":"w1","agent":"claude","agent_status":"idle"}},"pane_list":[{"pane_id":"w1:p1","tab_id":"w1:t1"}]}'
mkdir -p "$P_HS/toggle.lock" && printf '%s\n' "$$" >"$P_HS/toggle.lock/pid"
pst "$P_ORCH"
out="$(pgh panel-action restore 2>&1)"
check "the hook restore waits on the lock the startup restore holds" "another graph panel toggle is running" "$out"
check "and opens no second panel" "null" "$(sj .opened)"
rm -rf "${P_HS:?}/toggle.lock"
pst "$P_ORCH"
pgh panel-action restore >/dev/null 2>&1
check "the hook restore records its panel in Herdr's plugin state folder" "1" "$(grep -c . "$P_HS/panels" 2>/dev/null)"
# shellcheck disable=SC2010  # the folder names are plain
check "the hook restore uses no other state folder" "none" "$(ls "$P_XS" | grep -vx herdr || echo none)"
pst "$(jq -c --arg p "$(cut -f1 "$P_HS/panels")" '.pane_list += [{pane_id: $p, tab_id: "w1:t1"}]' <<<"$P_ORCH")"
HERDR_PLUGIN_STATE_DIR="$P_HS" pgs panel-action restore >/dev/null 2>&1
check "the startup restore sees the hook's panel: no second one" "null" "$(sj .opened)"
# the race: the first restore's new panel has no title yet (the stub lists it untitled) when the
# second restore runs; the panels record alone makes it a panel, in either order and at once
for P_ORDER in hook-first startup-first; do
    rm -f "${P_HS:?}/panels"
    pst "$P_ORCH"
    if [ "$P_ORDER" = hook-first ]; then
        pgh panel-action restore >/dev/null 2>&1
        HERDR_PLUGIN_STATE_DIR="$P_HS" pgs panel-action restore >/dev/null 2>&1
    else
        HERDR_PLUGIN_STATE_DIR="$P_HS" pgs panel-action restore >/dev/null 2>&1
        pgh panel-action restore >/dev/null 2>&1
    fi
    check "restore race ($P_ORDER), the new panel still untitled: one panel" "1 null" "$(sj '"\(.opened | length) \([.pane_list[] | select(.pane_id == "w9:p9") | .terminal_title // empty][0])"')"
done
rm -f "${P_HS:?}/panels"
pst "$P_ORCH"
(unset HERDR_PLUGIN_STATE_DIR; XDG_STATE_HOME="$P_XS" pg panel-action restore >/dev/null 2>&1) &
P_PID1=$!
(XDG_STATE_HOME="$P_XS" HERDR_PLUGIN_STATE_DIR="$P_HS" pg panel-action restore >/dev/null 2>&1) &
P_PID2=$!
wait "$P_PID1" "$P_PID2"
check "restore race, both restores at once: one panel" "1" "$(sj '.opened | length')"
# on a failure, what each open was and what the panels file held
[ "$(sj ".opened | length")" = 1 ] || { jq -c .opened "$P_TMP/state.json"; cat "$P_HS/panels" 2>/dev/null; } | sed "s/^/     /"
# a record in the old fallback folder of earlier releases joins the shared panels file once
mkdir -p "$P_XS/herdr-graph-engineering" && printf 'w1:p9\tterm_old\n' >"$P_XS/herdr-graph-engineering/panels"
pst "$(jq -c '.pane_list += [{pane_id: "w1:p9", tab_id: "w1:t1", terminal_id: "term_old"}]' <<<"$P_ORCH")"
pgh panel-action restore >/dev/null 2>&1
check "an old fallback record is kept as a panel: no second one" "null" "$(sj .opened)"
check "the old record joins the shared panels file" "1" "$(grep -c '^w1:p9' "$P_HS/panels")"
check "the old panels file is gone" "gone" "$([ -e "$P_XS/herdr-graph-engineering/panels" ] && echo kept || echo gone)"

echo "== panel: actions read the cached view, never run a tick =="
# a copy of the scripts whose engine.sh marks every tick, then runs the real one
P_SC="$P_TMP/scripts-copy"
cp -R "$SC" "$P_SC"
mv "$P_SC/engine.sh" "$P_SC/engine.real.sh"
# shellcheck disable=SC2016  # the $ are for the copied engine.sh
printf '#!/usr/bin/env bash\n[ "${1:-}" != tick ] || echo "tick $*" >>"%s/tick-mark"\nexec bash "$(dirname "$0")/engine.real.sh" "$@"\n' "$P_TMP" >"$P_SC/engine.sh"
pgx() { local s="$1"; shift; (cd "$PREPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$P_TMP/config" bash "$P_SC/$s.sh" "$@"); }
pst '{"agents":{"a":{"name":"claude-why-slow-inv","pane_id":"w4:p1","workspace_id":"w4","agent":"claude","agent_status":"blocked"}}}'
pgx engine tick --repo "$PREPO" --no-gh >/dev/null 2>&1
rm -f "$P_TMP/tick-mark"
out="$(pgx panel-action next-needs-me)"
check "next-needs-me (cached view) focuses the blocked lane agent" "FOCUSED claude-why-slow-inv" "$out"
check "next-needs-me runs no engine tick" "no tick" "$([ -s "$P_TMP/tick-mark" ] && echo ticked || echo "no tick")"
pst '{"agents":{"g":{"name":"graph","pane_id":"w1:p1","tab_id":"w1:t1","workspace_id":"w1","agent":"claude","agent_status":"idle"}},"pane_list":[{"pane_id":"w1:p1","tab_id":"w1:t1"}]}'
rm -f "$P_TMP/tick-mark"
pgx panel-action restore >/dev/null
check "restore runs no engine tick" "no tick" "$([ -s "$P_TMP/tick-mark" ] && echo ticked || echo "no tick")"
check_rc "every status.sh call of panel-action.sh reads the cached view" 0 \
    "$(grep -n 'status\.sh' "$SC/panel-action.sh" | grep -v '^[0-9]*: *#' | grep -cv -- '--cached')"

echo "== panel: a worktree removed by hand =="
pg lane set --repo "$PREPO" --lane task-x --key workspace --value w7 >/dev/null
pst "{\"workspaces\":[{\"workspace_id\":\"w1\",\"worktree\":{\"repo_root\":\"$PREPO\"}}]}"
out="$(HERDR_PLUGIN_EVENT_JSON='{"workspace_id":"w7"}' pg panel-action worktree-removed 2>&1)"
check "an open lane of the removed workspace is not closed: the close is checked" "NOT CLOSED" "$out"
# DONE, its PR merged, and the user's yes recorded earlier (the close question)
pg lane facts --repo "$PREPO" --lane task-x --key pr --value "$(pr 8 MERGED false APPROVED)" >/dev/null
lane_done "$(git -C "$PREPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/task-x.yaml"
yq -i '.close_permission = {"by": "user", "text": "the user said yes", "at": "2026-01-01T00:00:00Z"}' "$(git -C "$PREPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/task-x.yaml"
out="$(HERDR_PLUGIN_EVENT_JSON='{"workspace_id":"w7"}' pg panel-action worktree-removed 2>&1)"
check "a DONE lane with the recorded yes is closed" "CLOSED task-x" "$out"
check_absent "other lanes stay open" "CLOSED why-slow" "$out"

echo "== panel: answer popup =="
pg lane set --repo "$PREPO" --lane why-slow --key owner --value graph >/dev/null
pst '{"agents":{"g":{"name":"graph","pane_id":"w1:p1","workspace_id":"w1","agent":"claude","agent_status":"idle"}}}'
out="$(printf 'staging\n' | GRAPH_LANE=why-slow GRAPH_REPO="$PREPO" pg popup answer 2>&1)"
check "the popup shows the question" "Staging or production?" "$out"
check "the answer goes to the orchestrator" "Sent to graph" "$out"
# review round 4: the message names its kind; one open recorded question is answered by its id
check "the orchestrator gets lane, the recorded question's id and the answer" "agent prompt graph Answer for lane why-slow, recorded question 1 (node investigate, \"Staging or production?\"): staging. Record it with lane.sh answer --repo $PREPO --lane why-slow --id 1" "$(cat "$P_TMP/calls.log")"
pg lane new --repo "$PREPO" --lane old-line --pattern investigate --idea z --owner graph >/dev/null
yq -i '.question = "Old line?"' "$(git -C "$PREPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/old-line.yaml"
: >"$P_TMP/calls.log"
printf 'yes\n' | GRAPH_LANE=old-line GRAPH_REPO="$PREPO" pg popup answer >/dev/null 2>&1
check "a question line with no recorded question is a legacy item" 'agent prompt graph Answer for lane old-line, legacy item (no question id, no agent: "Old line?"): yes.' "$(cat "$P_TMP/calls.log")"
check "and is never recorded with lane.sh answer" "none" "$(grep -q 'lane.sh answer --' "$P_TMP/calls.log" || echo none)"
echo "== panel: popup styling =="
out="$(printf '\n' | GRAPH_LANE=why-slow GRAPH_REPO="$PREPO" pgc popup answer 2>&1)"
check "answer: the lane name is bold" "${E}[1mwhy-slow${E}[22m" "$out"
check "answer: the question is red" "${RED}? Staging or production?${E}[39m" "$out"

echo "== panel: the view contract =="
# references/view-contract.md and view.schema.json: the files the engine writes for a front end.
# tests/view-schema.jq checks a value against one schema definition with jq alone (no new tool).
VC_SCHEMA="$PLUGIN/references/view.schema.json"
vc() { jq -r --slurpfile s "$2" --arg def "$1" -f "$PLUGIN/tests/view-schema.jq" "${@:3}" 2>&1; }
vcs() { local d="$1"; shift; vc "$d" "$VC_SCHEMA" "$@"; }
# shellcheck disable=SC2319  # $? is the result of the [ -f ] test
check_rc "view contract: the document is there" 0 "$([ -f "$PLUGIN/references/view-contract.md" ]; echo $?)"
check_rc "view contract: the schema parses and defines view, viewPanel, viewRepos and the stream files" 0 \
    "$(jq -e '."$defs" | (.view and .viewPanel and .viewRepos and .streamMeta and .streamState and .streamRecord)' "$VC_SCHEMA" >/dev/null 2>&1; echo $?)"
for f in view.json view-panel.json view-repos.json meta.json state.json active.jsonl view_version; do
    check "view contract: the document names $f" "$f" "$(cat "$PLUGIN/references/view-contract.md" 2>/dev/null)"
done
# the checker itself, on a small schema of its own
VC_T="$P_TMP/vc-check.json"
# shellcheck disable=SC2016  # $defs and $ref are JSON schema keys
printf '%s' '{"$defs":{"top":{"type":"object","required":["n","k"],"properties":{"n":{"type":"integer"},"k":{"enum":["a","b"]},
  "c":{"const":1},"l":{"type":"array","items":{"$ref":"#/$defs/item"}},"o":{"anyOf":[{"type":"string"},{"type":"null"}]},
  "x":{"type":"object","additionalProperties":false},"m":{"type":"object","additionalProperties":{"type":"number"}}}},
  "item":{"type":["string","null"]}}}' >"$VC_T"
check_eq "checker: a valid value gives no line" "" "$(jq -n '{n: 1, k: "a", c: 1, l: ["s", null], o: null, x: {}, m: {a: 1}, extra: true}' | vc top "$VC_T")"
out="$(jq -n '{n: 1.5, c: 2, l: [3], o: 4, x: {y: 1}, m: {a: "s"}}' | vc top "$VC_T")"
check "checker: a missing field" "top: missing field k" "$out"
check "checker: a number that is not whole is no integer" "top.n: number is not integer" "$out"
check "checker: const" "top.c: 2 is not 1" "$out"
check "checker: items through \$ref" "top.l[0]: number is not string or null" "$out"
check "checker: anyOf" "top.o: matches no choice" "$out"
check "checker: additionalProperties false" "top.x: unknown field y" "$out"
check "checker: additionalProperties as a schema" "top.m.a: string is not number" "$out"
check "checker: enum" "top.k: \"c\" is not one of" "$(jq -n '{n: 1, k: "c"}' | vc top "$VC_T")"
check "checker: an unknown definition fails" "no definition nope" "$(echo '{}' | vc nope "$VC_T")"

# a real view: open lanes (a question with options, a paused lane), a CLOSED lane, a monitor lane with
# one stream per record type of the fixture; the files are checked against the schema
VC_REPO="$P_TMP/vc-repo"
git init -q -b main "$VC_REPO" && git -C "$VC_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
VC_D="$(git -C "$VC_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
pst '{}'
pg lane new --repo "$VC_REPO" --lane vc-task --pattern solo --idea "contract" --gate "npm test" >/dev/null
pg lane ask --person access --repo "$VC_REPO" --lane vc-task --node impl --text "Which one?" --option yes --option no >/dev/null
pg lane new --repo "$VC_REPO" --lane vc-held --pattern investigate --idea "held" >/dev/null
pg lane pause --repo "$VC_REPO" --lane vc-held --value pause --text "held for the test" >/dev/null
pg lane set --repo "$VC_REPO" --lane vc-held --key priority --value emergency >/dev/null
pg lane new --repo "$VC_REPO" --lane vc-old --pattern investigate --idea "old" >/dev/null
pg lane set --repo "$VC_REPO" --lane vc-old --key priority --value low >/dev/null
lane_close_fixture pg "$VC_REPO" vc-old >/dev/null 2>&1
pg lane new --repo "$VC_REPO" --lane vc-mon --pattern monitor --idea "watch" --owner graph --input targets="cmd: echo ok" --input until="closed" >/dev/null 2>&1
while IFS= read -r line; do
    printf '%s\n' "$(jq -c .rec <<<"$line")" | pg monitor push --repo "$VC_REPO" --monitor vc-mon --stream "$(jq -r .stream <<<"$line")" >/dev/null 2>&1
done <"$FIX/view-contract/streams.jsonl"
pg engine tick --repo "$VC_REPO" --no-gh >/dev/null 2>&1
check_eq "view contract: view.json matches the schema" "" "$(vcs view "$VC_D/view.json")"
check_eq "view contract: view-panel.json matches the schema" "" "$(vcs viewPanel "$VC_D/view-panel.json")"
check_eq "view contract: view-repos.json matches the schema" "" "$(vcs viewRepos "$VC_D/view-repos.json")"
check "view contract: the view has a CLOSED lane and its slim entry" "closed true" "$(jq -r '.[] | select(.lane == "vc-old") | "\(.section) \(.slim)"' "$VC_D/view-panel.json")"
check "view contract: the view has the paused lane" "held for the test" "$(jq -r '.[] | select(.lane == "vc-held") | .paused.text' "$VC_D/view.json")"
check_eq "view contract: the view has each lane's priority, empty when none is set" "vc-held=emergency vc-old=low vc-task= " \
    "$(jq -r '[.[] | select(.lane != "vc-mon")] | sort_by(.lane)[] | "\(.lane)=\(.priority)"' "$VC_D/view.json" | tr '\n' ' ')"
check_eq "view contract: a slim entry keeps the priority" "low" "$(jq -r '.[] | select(.lane == "vc-old") | .priority' "$VC_D/view-panel.json")"
check "view contract: the view has the monitor lane's facts" "streams" "$(jq -c '.[] | select(.lane == "vc-mon") | .monitor' "$VC_D/view.json")"
# every field the engine writes is named in the contract: a new field is added to the schema first
vc_names() { jq -r --arg d "$1" '."$defs"[$d].properties | keys[]' "$VC_SCHEMA" 2>/dev/null | sort -u; }
vc_extra() { comm -23 <(jq -r "$2" "$3" | sort -u) <(vc_names "$1") | tr '\n' ' '; }
check_eq "view contract: every lane field of view.json is in the schema" "" "$(vc_extra lane '.[] | keys[]' "$VC_D/view.json")"
check_eq "view contract: every node field of view.json is in the schema" "" "$(vc_extra node '.[].nodes[]? | keys[]' "$VC_D/view.json")"
check_eq "view contract: every field of a slim entry is in the schema" "" "$(vc_extra laneSlim '.[] | select(.slim == true) | keys[]' "$VC_D/view-panel.json")"
check_eq "view contract: every field of view-repos.json is in the schema" "" "$(vc_extra viewRepos 'keys[]' "$VC_D/view-repos.json")"
# the stream files of the fixture records
VC_S="$VC_D/streams/lanes/vc-mon/s"
vc_files() { find "$VC_S" -name "$1" -type f | sort; }
check_rc "view contract: every fixture stream has its folder" "$(jq -r .stream "$FIX/view-contract/streams.jsonl" | sort -u | wc -l | tr -d ' ')" "$(find "$VC_S" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')"
check_eq "view contract: every meta.json matches the schema" "" "$(vc_files meta.json | while IFS= read -r f; do vcs streamMeta "$f"; done)"
check_eq "view contract: every state.json matches the schema" "" "$(vc_files state.json | while IFS= read -r f; do vcs streamState "$f"; done)"
check_eq "view contract: every active.jsonl record matches the schema" "" "$(vc_files active.jsonl | while IFS= read -r f; do vcs streamRecord "$f"; done)"
check_eq "view contract: every record type of the fixture is on disk" \
    "$(jq -r '.rec.t | select(. != "meta")' "$FIX/view-contract/streams.jsonl" | sort -u | tr '\n' ' ')" \
    "$(cat "$VC_S"/*/state.json "$VC_S"/*/active.jsonl 2>/dev/null | jq -r .t | sort -u | tr '\n' ' ')"
check_eq "view contract: the bad view of a broken lane file matches the schema" "" \
    "$(jq -n '[{view_version: 1, lane: "x", root: "/r", section: "not migrated", error: "not migrated: bad", nodes: [], attention: [], prs: []}]' | vcs view)"
check "view contract: a lane with a wrong section fails" "matches no choice" "$(jq '.[0].section = "nowhere"' "$VC_D/view.json" | vcs view)"
check "view contract: a newer view_version fails" "matches no choice" "$(jq '.[0].view_version = 2' "$VC_D/view.json" | vcs view)"
rm -rf "$P_TMP"
