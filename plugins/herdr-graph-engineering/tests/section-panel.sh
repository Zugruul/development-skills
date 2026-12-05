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
check "the popups: no detail popup, the view replaced it" "answer panel viewer" "$(jq -r '[.panes[].id] | sort | join(" ")' <<<"$mj")"
check "the actions" "next-needs-me open-link refresh restart toggle" "$(jq -r '[.actions[].id] | sort | join(" ")' <<<"$mj")"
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
pg lane ask --repo "$PREPO" --lane why-slow --node investigate --text "Staging or production?" >/dev/null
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
rm -rf "$P_TMP"
