#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# panel-action.sh -- the Herdr plugin's actions and hooks (see herdr-plugin.toml).
# Usage: panel-action.sh toggle | data-toggle | restart | refresh | next-needs-me | next --kind K | open-link | restore | worktree-removed
#   toggle           close the graph panel in this tab, or open it to the right of the orchestrator
#   data-toggle      [--lane L] [--repo DIR] [--source PANE]: close the data pane in this tab, or open it
#                    right of the graph panel (a split with its widths set, else a popup); D in the panel
#   restart          (after a plugin update) replace each open panel with a new one in its place: the
#                    new panel opens split from the old one, then the old one closes; no panel open
#                    stays none, and an old panel stays when the new one cannot open. One locked run:
#                    two toggles race, as the action call returns before the action ran. Each
#                    recorded split data pane is replaced too: closed first, opened again after
#   refresh          ask the engine loop for new facts and a tick (ghfacts.sh request, honoured within
#                    5 s); it sends no key to a panel pane: the Ink panel watches view.json
#   next-needs-me    focus the next agent that waits on the user
#   next --kind K    the panel of this tab moves its cursor to the next blocked, failed or done lane (panel-jump.json)
#   open-link        (a link handler) open a clicked report path or pull request in a popup
#   restore          (startup hook) replace stale panel shells in place, reopen the panel next to the
#                    orchestrator and the data panes that were open, rewrite the sidebar tokens
#   worktree-removed (event hook) close the lanes whose worktree was removed by hand
# A panel is a pane whose terminal title is the panel's, or a pane this plugin opened as the
# panel entrypoint (its pane id is kept in the plugin state folder, and forgotten once Herdr
# no longer lists it). Herdr's pane records carry no plugin identity, and the title is only
# set once the panel runs, so the title alone misses a panel that is starting or lost it.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

PANEL_TITLE="herdr-graph-panel"
PLUGIN_ID="${HERDR_PLUGIN_ID:-herdr-graph-engineering.graph}"
# One state folder for every run: Herdr sets HERDR_PLUGIN_STATE_DIR for plugin actions and startup
# entries only, so a run without it (the SessionStart hook's detached restore) takes Herdr's own
# plugin state path, and shares the toggle lock and the panels file with them.
STATE_DIR="${HERDR_PLUGIN_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/herdr/plugins/$PLUGIN_ID}"
OPENED="$STATE_DIR/panels" # the panels this plugin opened: "pane id<TAB>terminal id" per line
# The panels file of the old fallback folder (earlier releases) joins this one once, then goes.
OLD_OPENED="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph-engineering/panels"
if [ -s "$OLD_OPENED" ] && [ "$OLD_OPENED" != "$OPENED" ]; then
    mkdir -p "$STATE_DIR" && { cat "$OPENED" 2>/dev/null; cat "$OLD_OPENED"; } | awk 'NF && !seen[$0]++' >"$OPENED.$$" &&
        mv "$OPENED.$$" "$OPENED" && rm -f "$OLD_OPENED"
    rm -f "$OPENED.$$"
fi
require_tools jq herdr

# The recorded panes still listed by Herdr, as the same lines. A recorded terminal id must
# match too, so a pane id Herdr hands to a new pane later is not taken for the panel.
# shellcheck disable=SC2016  # a jq program, not shell
LIVE_OPENED='($k | split("\n") | map(select(. != "") | split("\t") | {p: .[0], t: (.[1] // "")})) as $k
    | [.result.panes[]? | . as $x | select(any($k[]; .p == $x.pane_id and (.t == "" or .t == ($x.terminal_id // ""))))]'

panels() { # [tab] -> pane ids of open panels, in that tab when given; forgets closed ones
    local list known=""
    list="$(hx pane list 2>/dev/null)" || list='{}'
    [ -s "$OPENED" ] && known="$(cat "$OPENED")"
    if [ -n "$known" ]; then
        jq -r --arg k "$known" "$LIVE_OPENED"' | .[] | "\(.pane_id)\t\(.terminal_id // "")"' <<<"$list" >"$OPENED.tmp" 2>/dev/null &&
            mv "$OPENED.tmp" "$OPENED"
    fi
    jq -r --arg tab "${1:-}" --arg t "$PANEL_TITLE" --arg k "$known" "$LIVE_OPENED"' as $mine
        | .result.panes[]? | select(((.terminal_title_stripped // .terminal_title // "") == $t) or (.pane_id as $p | any($mine[]; .pane_id == $p)))
        | select($tab == "" or .tab_id == $tab) | .pane_id' <<<"$list"
}

forget() { # pane id
    [ -s "$OPENED" ] || return 0
    awk -F '\t' -v p="$1" '$1 != p' "$OPENED" >"$OPENED.tmp"
    mv "$OPENED.tmp" "$OPENED"
}

# Toggle and restore run one at a time, so two quick presses (or a press during the startup
# restore) cannot both see no panel and open two. A lock whose process is gone is taken over.
LOCK="$STATE_DIR/toggle.lock"
HELD_LOCKS=()
release_locks() { local l; for l in ${HELD_LOCKS[@]+"${HELD_LOCKS[@]}"}; do rm -rf "$l"; done; }
lock_take() { # lock folder, message when it stays busy
    local tries=0 max="${HERDR_GRAPH_LOCK_TRIES:-30}"
    mkdir -p "$STATE_DIR"
    while ! lock_mkdir "$1"; do
        lock_reap "$1" && continue
        tries=$((tries + 1))
        [ "$tries" -lt "$max" ] || die "$2" 1
        sleep 0.1
    done
    lock_pid_write "$1"
    HELD_LOCKS+=("$1")
    trap release_locks EXIT
}
take_lock() { lock_take "$LOCK" "another graph panel toggle is running; try again"; }
lock_drop() { # lock folder: released before the process ends (restore's long data wait holds no toggle lock)
    local l keep=()
    rm -rf "${1:?}"
    for l in ${HELD_LOCKS[@]+"${HELD_LOCKS[@]}"}; do [ "$l" = "$1" ] || keep+=("$l"); done
    HELD_LOCKS=(${keep[@]+"${keep[@]}"})
}

orchestrator_pane() { # the pane of the live graph orchestrator, if any
    local list pane f
    list="$(hx agent list 2>/dev/null)" || return 0
    pane="$(jq -r '[.result.agents[]? | select((.name // "") | test("^graph(-[0-9]+)?$"))][0].pane_id // empty' <<<"$list")"
    if [ -z "$pane" ]; then
        for f in "$(session_dir)"/*.yaml; do
            [ -f "$f" ] || continue
            pane="$(read_json "$f" 2>/dev/null | jq -r '.pane // empty')"
            [ -n "$pane" ] && jq -e --arg p "$pane" 'any(.result.agents[]?; .pane_id == $p and (.name // "") == "")' <<<"$list" >/dev/null 2>&1 && break
            pane=""
        done
    fi
    [ -z "$pane" ] || printf '%s\n' "$pane"
}

# The recorded pane of an unnamed live orchestrator matching NAME, if unique and unambiguous.
orchestrator_unnamed_pane() { # name
    local f s oname spane found="" list pdir ofile osess oowner
    pdir="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/panes"
    for f in "$(session_dir)"/*.yaml; do
        [ -f "$f" ] || continue
        s="$(path_base "$f" .yaml)"
        oname="$(read_json "$f" 2>/dev/null | jq -r --arg s "$s" 'if (.orchestrator // "") != "" then .orchestrator else $s end')"
        spane="$(read_json "$f" 2>/dev/null | jq -r '.pane // empty')"
        [ -n "$spane" ] || continue
        if [ "$oname" = "$1" ]; then
            ofile="$pdir/${spane//[^A-Za-z0-9]/_}.orch"
            if [ -f "$ofile" ]; then
                osess="$(tr -d '\r\n' <"$ofile" 2>/dev/null)"
                if [ -n "$osess" ]; then
                    oowner="$osess"
                    [ ! -f "$(session_dir)/$osess.yaml" ] || oowner="$(read_json "$(session_dir)/$osess.yaml" 2>/dev/null | jq -r --arg s "$osess" 'if (.orchestrator // "") != "" then .orchestrator else $s end')"
                    [ "$oowner" = "$1" ] || continue
                fi
            fi
            [ -z "$found" ] || [ "$found" = "$spane" ] || return 1
            found="$spane"
        fi
    done
    [ -n "$found" ] || return 1
    ofile="$pdir/${found//[^A-Za-z0-9]/_}.orch"
    osess=""
    [ ! -f "$ofile" ] || osess="$(tr -d '\r\n' <"$ofile" 2>/dev/null)"
    if [ -n "$osess" ]; then
        oowner="$osess"
        [ ! -f "$(session_dir)/$osess.yaml" ] || oowner="$(read_json "$(session_dir)/$osess.yaml" 2>/dev/null | jq -r --arg s "$osess" 'if (.orchestrator // "") != "" then .orchestrator else $s end')"
        [ "$oowner" = "$1" ] || return 1
    else
        for f in "$(session_dir)"/*.yaml; do
            [ -f "$f" ] || continue
            s="$(path_base "$f" .yaml)"
            oname="$(read_json "$f" 2>/dev/null | jq -r --arg s "$s" 'if (.orchestrator // "") != "" then .orchestrator else $s end')"
            spane="$(read_json "$f" 2>/dev/null | jq -r '.pane // empty')"
            [ "$spane" = "$found" ] && [ "$oname" != "$1" ] && return 1
        done
    fi
    list="$(hx agent list 2>/dev/null)" || return 1
    jq -e --arg p "$found" --arg n "$1" 'all(.result.agents[]?; .name != $n) and any(.result.agents[]?; .pane_id == $p and (.name // "") == "")' <<<"$list" >/dev/null 2>&1 || return 1
    printf '%s\n' "$found"
}

# The first orchestrator with an open NEEDS YOU entry of its own (session.sh add --list needs).
orchestrator_needing() {
    local f
    for f in "$(session_dir)"/*.yaml; do
        [ -f "$f" ] || continue
        read_json "$f" | jq -er --arg s "$(basename "$f" .yaml)" 'select((.needs // []) | length > 0) | if (.orchestrator // "") != "" then .orchestrator else $s end' && return 0
    done 2>/dev/null
    return 1
}

open_panel() { # target pane
    local args=(plugin pane open --plugin "$PLUGIN_ID" --entrypoint panel --placement split --direction right --no-focus)
    local out pane
    [ -n "$1" ] && args+=(--target-pane "$1")
    if ! out="$(hx ${args[@]+"${args[@]}"} 2>&1)"; then
        # An action's output is not on screen: say it where the user looks.
        hx notification show "Graph panel did not open" --body "Is the herdr-graph-engineering plugin linked and enabled? herdr plugin list" >/dev/null 2>&1
        die "could not open the graph panel (is the plugin linked and enabled?): $out"
    fi
    pane="$(jq -r '.result.plugin_pane.pane | select(.pane_id) | "\(.pane_id)\t\(.terminal_id // "")"' <<<"$out" 2>/dev/null)"
    [ -n "$pane" ] && printf '%s\n' "$pane" >>"$OPENED"
    return 0
}

# A stale panel: after a Herdr restart the panel pane comes back as a plain shell, with the
# label "Graph", a folder of this plugin as its cwd, a new terminal id and no title. The folder
# is the current one or any other copy of this plugin (an older installed update, a link, a
# pruned copy that no longer exists), matched by its path alone. It is not a panel by title or
# record, so it is replaced in place: a new panel opens split from it (it takes
# the stale pane's spot and width), then the stale pane closes. A pane that fails either check
# (label and cwd) is never closed. Prints how many it replaced.
ROOT_REAL="$(cd "$PLUGIN_ROOT" 2>/dev/null && pwd -P)"
sweep_stale() { # [tab] -> replaces the stale panels in that tab, in every tab when none is given
    local list known="" stale p n=0
    list="$(hx pane list 2>/dev/null)" || { echo 0; return 0; }
    [ -s "$OPENED" ] && known="$(cat "$OPENED")"
    stale="$(jq -r --arg tab "${1:-}" --arg t "$PANEL_TITLE" --arg k "$known" --arg r "$PLUGIN_ROOT" --arg rr "$ROOT_REAL" "$LIVE_OPENED"' as $mine
        | .result.panes[]? | select((.label // "") == "Graph" and ((.cwd // "") as $c | $c != "" and ($c == $r or $c == $rr or ($c | test("(^|/)plugins/herdr-graph-engineering/?$")))))
        | select((.terminal_title_stripped // .terminal_title // "") != $t)
        | .pane_id as $p | select(any($mine[]; .pane_id == $p) | not)
        | select($tab == "" or .tab_id == $tab) | .pane_id' <<<"$list" 2>/dev/null)"
    for p in $stale; do
        open_panel "$p" >&2
        hx pane close "$p" >/dev/null 2>&1
        forget "$p"
        n=$((n + 1))
    done
    echo "$n"
}

# ---- the data pane (data-toggle, and the data part of restore) ----
# A second plugin pane right of the graph panel that runs the same bundle with --data. It opens
# 50/50 in the graph panel's area; then two ratio steps set the widths (pane resize, at most 0.5 a
# call, at most 2 calls a split). A tab too narrow, or a resize that misses its target, gets the
# popup instead. Every open is recorded at once from the open answer, one line a pane, in
# $DATA_REC: tab, pane, terminal, placement (split or popup), graph panel, repository (git common
# dir), lane, outer ratio before the open, outer and inner ratios after the resize. A close by the
# user deletes the line; a Herdr stop leaves it, so after a restart the line means "it was open".
# A field may be empty (no lane, a popup's ratios): every read of a tab-separated line turns the tabs
# into \x1f first, because bash joins consecutive tabs (IFS white space) and would shift the fields.
DATA_TITLE="herdr-graph-data"
DATA_REC="$STATE_DIR/data-panes"
DATA_LOG="$STATE_DIR/data-pane.log"
DATA_LOCK="$STATE_DIR/data-toggle.lock"
DATA_POPUP_PID="$STATE_DIR/data-popup.pid" # written by panel-ink.sh in the popup
DATA_SELECT="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/data-select"
# targets as pane rect widths (the terminal inside a pane is rect width - 3 columns): work pane
# >= 80 inner columns, graph panel >= 48 (and never narrower than before), data pane >= 60
DATA_W_WORK=83 DATA_W_GRAPH=51 DATA_W_DATA=63
# restore waits at most this long (seconds) for Herdr to list the panes it restores, polling
DATA_RESTORE_WAIT=10 DATA_RESTORE_POLL=1
if [ -n "${HERDR_GRAPH_TEST_RUN:-}" ]; then
    DATA_RESTORE_WAIT="${HERDR_GRAPH_DATA_RESTORE_WAIT:-$DATA_RESTORE_WAIT}"
    DATA_RESTORE_POLL="${HERDR_GRAPH_DATA_RESTORE_POLL:-$DATA_RESTORE_POLL}"
fi
take_data_lock() { lock_take "$DATA_LOCK" "another data pane toggle is running; try again"; }

# The graph panel's place in a layout: the outer split whose divider is its left edge, and the
# pane left of it (the work pane). Prints "split width, ratio, split id, work pane, graph width";
# nothing when the graph panel or its outer split is not in the layout.
# shellcheck disable=SC2016  # a jq program, not shell
DATA_GEOM='.result.layout as $L | ($L.panes[]? | select(.pane_id == $g) | .rect) as $gr
    | [$L.splits[]? | select(.direction == "right") | select(((.rect.x + .rect.width * .ratio) - $gr.x | fabs) <= 1)
        | select(.rect.y <= $gr.y and (.rect.y + .rect.height) >= ($gr.y + $gr.height))][0] as $o
    | select($o != null)
    | ([$L.panes[] | select(.pane_id != $g) | select(((.rect.x + .rect.width) - $gr.x | fabs) <= 1)
        | select(.rect.y < ($gr.y + $gr.height) and (.rect.y + .rect.height) > $gr.y)][0].pane_id // "") as $w
    | [$o.rect.width, $o.ratio, $o.id, $w, $gr.width] | @tsv'

data_layout() { hx pane layout --pane "$1" 2>/dev/null; } # pane -> its tab's layout, or nothing
data_width() { jq -r --arg p "$2" '[.result.layout.panes[]? | select(.pane_id == $p) | .rect.width][0] // 0' <<<"$1" 2>/dev/null; } # layout pane

# step_split LAYOUT SPLIT TARGET NEG_PANE NEG_DIR POS_PANE POS_DIR: moves one split's ratio to TARGET,
# at most 2 resize calls (each at most 0.5); the NEG pane and direction lower the ratio, the POS ones
# raise it. Prints the layout after the last call (Herdr's answer carries it).
step_split() {
    local lay="$1" id="$2" target="$3" i cur way amt pane dir out
    for i in 1 2; do
        cur="$(jq -r --arg id "$id" '[.result.layout.splits[]? | select(.id == $id) | .ratio][0] // empty' <<<"$lay" 2>/dev/null)"
        [ -n "$cur" ] || break
        read -r way amt < <(awk -v c="$cur" -v t="$target" 'BEGIN { d = t - c; a = d < 0 ? -d : d; if (a > 0.5) a = 0.5
            printf "%s %.7g\n", (d < -0.0005 ? "neg" : (d > 0.0005 ? "pos" : "none")), a }')
        [ "$way" != none ] || break
        if [ "$way" = neg ]; then pane="$4" dir="$5"; else pane="$6" dir="$7"; fi
        [ -n "$pane" ] || break
        out="$(hx pane resize --pane "$pane" --direction "$dir" --amount "$amt" 2>/dev/null)" || break
        lay="$(jq -c '{result: {layout: .result.resize.layout}}' <<<"$out" 2>/dev/null)" || break
        [ "$i" -lt 2 ] || break
    done
    printf '%s' "$lay"
}

# data_outer_to GRAPH RATIO: steps the graph panel's outer split back to RATIO (after a close, before
# a reopen); the graph panel's left divider lowers it, its right side (no divider there) raises it
data_outer_to() {
    local lay geom oid
    [ -n "$2" ] || return 0
    lay="$(data_layout "$1")"
    [ -n "$lay" ] || return 0
    geom="$(jq -r --arg g "$1" "$DATA_GEOM" <<<"$lay" 2>/dev/null)"
    oid="$(cut -f3 <<<"$geom")"
    [ -n "$oid" ] || return 0
    step_split "$lay" "$oid" "$2" "$1" left "$1" right >/dev/null
}

data_rec_add() { # fields... (one record line, tab-separated), written by a temporary file and a rename
    mkdir -p "$STATE_DIR"
    { [ ! -s "$DATA_REC" ] || cat "$DATA_REC"; (IFS=$'\t'; printf '%s\n' "$*"); } >"$DATA_REC.$$.tmp" && mv "$DATA_REC.$$.tmp" "$DATA_REC"
}
data_rec_del() { # pane id: deletes its record lines
    [ -s "$DATA_REC" ] || return 0
    awk -F '\t' -v p="$1" '$2 != p' "$DATA_REC" >"$DATA_REC.$$.tmp" && mv "$DATA_REC.$$.tmp" "$DATA_REC"
}
data_rec_after() { # pane id, outer ratio after, inner ratio after: completes its line
    [ -s "$DATA_REC" ] || return 0
    awk -F '\t' -v OFS='\t' -v p="$1" -v a="$2" -v b="$3" '$2 == p {$9 = a; $10 = b} {print}' "$DATA_REC" >"$DATA_REC.$$.tmp" && mv "$DATA_REC.$$.tmp" "$DATA_REC"
}

# data_popup TAB GRAPH REPO LANE WHY: opens the popup (the narrow fallback). Herdr 0.9.5 (a scratch
# Herdr run): its open answer is {"type":"ok"} with no pane id, no pane list shows a popup, and one
# popup at a time is allowed (ui_busy). So a popup is not recorded and data-toggle cannot close it:
# it takes the focus, and its own keys (x, D, Ctrl+C) end the pane, which closes the popup.
data_popup() {
    local out
    if ! out="$(hx plugin pane open --plugin "$PLUGIN_ID" --entrypoint data-popup --env "DATA_SOURCE=$2" --env "DATA_TAB=$1" --env "DATA_REPO=$3" --env "DATA_LANE=$4" 2>&1)"; then
        case "$out" in
            *ui_busy*) die "not opened: a data popup is already open; press D (or x in it) to close it" 1 ;;
        esac
        hx notification show "Data pane did not open" --body "Is the herdr-graph-engineering plugin linked and enabled? herdr plugin list" >/dev/null 2>&1
        die "could not open the data pane: $out"
    fi
    echo "DATA OPEN popup ($5)"
}

# data_popup_close: ends the open data popup by the pid panel-ink.sh recorded (the popup gets no keys
# in Herdr 0.9.5), only while that pid runs the data pane bundle; a stale file goes. 0: it closed one.
data_popup_close() {
    local pid args i
    [ -s "$DATA_POPUP_PID" ] || return 1
    pid="$(head -1 "$DATA_POPUP_PID")"
    rm -f "$DATA_POPUP_PID"
    case "$pid" in '' | *[!0-9]*) return 1 ;; esac
    args="$(ps -o args= -p "$pid" 2>/dev/null)"
    case "$args" in
        *panel.mjs*--data*) kill "$pid" 2>/dev/null || return 1 ;;
        *) return 1 ;;
    esac
    # Herdr closes the popup when its process ends: wait for it (at most 2 s), so a next open is free
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.1
    done
    return 0
}

# data_fallback TAB GRAPH REPO LANE WHY MODE: the popup, except in restore (MODE nopopup): a popup shows
# over the tab on screen, which may be another tab, so restore logs it and opens nothing
data_fallback() {
    if [ "${6:-}" = nopopup ]; then
        printf '%s tab %s: data pane not reopened as a popup (%s); D in its graph panel opens it\n' "$(now)" "$1" "$5" >>"$DATA_LOG"
        echo "DATA NOT REOPENED ($5)"
        return 0
    fi
    data_popup "$1" "$2" "$3" "$4" "$5"
}

# data_open TAB GRAPH REPO LANE [OUTER RATIO BEFORE] [nopopup]: the split with its widths, else the popup
data_open() {
    local tab="$1" g="$2" repo="$3" lane="$4" lay geom S r0 oid wid G gt need out pane term keep r0t r1t iid ww gw dw why=""
    lay="$(data_layout "$g")"
    geom=""
    [ -z "$lay" ] || geom="$(jq -r --arg g "$g" "$DATA_GEOM" <<<"$lay" 2>/dev/null)"
    IFS=$'\x1f' read -r S r0 oid wid G <<<"${geom//$'\t'/$'\x1f'}"
    S="${S%.*}" G="${G%.*}"
    gt="${G:-0}"; [ "$gt" -ge "$DATA_W_GRAPH" ] 2>/dev/null || gt="$DATA_W_GRAPH"
    need=$((DATA_W_WORK + gt + DATA_W_DATA))
    if [ -z "$oid" ]; then data_fallback "$tab" "$g" "$repo" "$lane" "no layout to split" "${6:-}"; return; fi
    if [ "${S:-0}" -lt "$need" ] 2>/dev/null; then data_fallback "$tab" "$g" "$repo" "$lane" "narrow: $S < $need columns" "${6:-}"; return; fi
    if ! out="$(hx plugin pane open --plugin "$PLUGIN_ID" --entrypoint data --placement split --target-pane "$g" --direction right --no-focus \
        --env "DATA_SOURCE=$g" --env "DATA_TAB=$tab" --env "DATA_REPO=$repo" --env "DATA_LANE=$lane" 2>&1)"; then
        hx notification show "Data pane did not open" --body "Is the herdr-graph-engineering plugin linked and enabled? herdr plugin list" >/dev/null 2>&1
        die "could not open the data pane: $out"
    fi
    IFS=$'\x1f' read -r pane term < <(jq -r '.result.plugin_pane.pane | "\(.pane_id // "")\u001f\(.terminal_id // "")"' <<<"$out" 2>/dev/null)
    [ -n "$pane" ] || die "the data pane opened, but Herdr gave no pane id: $out"
    # the record first, before any resize: a pane is never on screen long without its record
    data_rec_add "$tab" "$pane" "$term" split "$g" "$repo" "$lane" "${5:-$r0}" "" ""
    # the work pane keeps half of what the graph panel leaves (at least 83), the data pane the rest
    keep=$(((S - gt) / 2)); [ "$keep" -ge "$DATA_W_WORK" ] || keep="$DATA_W_WORK"
    r0t="$(awk -v k="$keep" -v s="$S" 'BEGIN { r = k / s; if (r < 0.1) r = 0.1; if (r > 0.9) r = 0.9; printf "%.7f", r }')"
    r1t="$(awk -v g="$gt" -v t="$((S - keep))" 'BEGIN { r = g / t; if (r < 0.1) r = 0.1; if (r > 0.9) r = 0.9; printf "%.7f", r }')"
    lay="$(data_layout "$g")"
    lay="$(step_split "$lay" "$oid" "$r0t" "$g" left "$wid" right)"
    iid="$(jq -r --arg d "$pane" '.result.layout as $L | ($L.panes[]? | select(.pane_id == $d) | .rect) as $dr
        | [$L.splits[]? | select(.direction == "right") | select(((.rect.x + .rect.width * .ratio) - $dr.x | fabs) <= 1)][0].id // empty' <<<"$lay" 2>/dev/null)"
    [ -z "$iid" ] || lay="$(step_split "$lay" "$iid" "$r1t" "$pane" left "$pane" right)"
    lay="$(data_layout "$g")"
    ww="$(data_width "$lay" "$wid")" gw="$(data_width "$lay" "$g")" dw="$(data_width "$lay" "$pane")"
    # a rounding miss of one column is allowed
    [ -z "$wid" ] || [ "${ww%.*}" -ge $((DATA_W_WORK - 1)) ] || why="the work pane would be $ww columns"
    [ "${gw%.*}" -ge $((gt - 1)) ] || why="the graph panel would be $gw columns"
    [ "${dw%.*}" -ge $((DATA_W_DATA - 1)) ] || why="the data pane would be $dw columns"
    if [ -n "$why" ]; then
        hx plugin pane close "$pane" >/dev/null 2>&1
        data_rec_del "$pane"
        data_outer_to "$g" "$r0"
        [ "${6:-}" = nopopup ] || hx notification show "Data pane opened as a popup" --body "The widths did not fit: $why." >/dev/null 2>&1
        data_fallback "$tab" "$g" "$repo" "$lane" "$why" "${6:-}"
        return
    fi
    data_rec_after "$pane" "$(jq -r --arg id "$oid" '[.result.layout.splits[]? | select(.id == $id) | .ratio][0] // ""' <<<"$lay")" \
        "$(jq -r --arg id "$iid" '[.result.layout.splits[]? | select(.id == $id) | .ratio][0] // ""' <<<"$lay")"
    echo "DATA OPEN split"
}

# The live data panes of a tab, from a pane list: a recorded pane still listed with its terminal id,
# or a pane with the data pane's title. Prints "pane, placement, outer ratio before, graph panel".
# shellcheck disable=SC2016  # a jq program, not shell
DATA_LIVE='($k | split("\n") | map(select(. != "") | split("\t") | {tab: .[0], p: .[1], t: (.[2] // ""), pl: (.[3] // ""), g: (.[4] // ""), r0: (.[7] // "")})) as $k
    | .result.panes[]? | select(.tab_id == $tab) | . as $x
    | ([$k[] | select(.p == $x.pane_id and (.t == "" or .t == ($x.terminal_id // "")))][0]) as $r
    | select($r != null or ((.terminal_title_stripped // .terminal_title // "") == $title))
    | [.pane_id, ($r.pl // ""), ($r.r0 // ""), ($r.g // "")] | @tsv'

# data_select_sweep LIST: deletes data-select/<pane id>.json of panes Herdr no longer lists; only
# those files, and nothing when the list is not a pane list
data_select_sweep() {
    local ids f id
    [ -d "$DATA_SELECT" ] || return 0
    jq -e '.result.panes | type == "array"' <<<"$1" >/dev/null 2>&1 || return 0
    ids="$(jq -r '.result.panes[].pane_id // empty' <<<"$1")"
    for f in "$DATA_SELECT"/*.json; do
        [ -f "$f" ] || continue
        id="${f##*/}"; id="${id%.json}"
        grep -qxF -- "$id" <<<"$ids" || rm -f "$f"
    done
}

# data_close PANE PLACEMENT OUTER-RATIO-BEFORE GRAPH: closes a data pane, gives the widths back
data_close() {
    hx plugin pane close "$1" >/dev/null 2>&1
    data_rec_del "$1"
    [ "$2" != split ] || [ -z "$4" ] || data_outer_to "$4" "$3"
}

data_toggle() { # [--lane L] [--repo DIR] [--source GRAPH PANE]
    local lane="${DATA_LANE:-}" repo="" src="${DATA_SOURCE:-}" tab list known="" live common row p pl r0 g ctx
    while [ $# -gt 0 ]; do
        case "$1" in
            --lane) need_value "$1" "$#"; lane="$2"; shift 2 ;;
            --repo) need_value "$1" "$#"; repo="$2"; shift 2 ;;
            --source) need_value "$1" "$#"; src="$2"; shift 2 ;;
            *) usage "panel-action.sh data-toggle [--lane L] [--repo DIR] [--source PANE]" ;;
        esac
    done
    tab="${HERDR_TAB_ID:-}"
    if [ -z "$tab" ] && [ -n "$src" ]; then
        tab="$(hx pane get "$src" 2>/dev/null | jq -r '.result.pane.tab_id // empty')"
    fi
    [ -n "$tab" ] || die "no tab for the data pane: run this from a Herdr pane, or from the graph panel" 2
    take_data_lock
    # an open data popup (in no pane list) closes first: D toggles it too
    if data_popup_close; then
        echo "DATA CLOSED"
        return 0
    fi
    list="$(hx pane list 2>/dev/null)" || list='{}'
    data_select_sweep "$list"
    [ -s "$DATA_REC" ] && known="$(cat "$DATA_REC")"
    live="$(jq -r --arg k "$known" --arg tab "$tab" --arg title "$DATA_TITLE" "$DATA_LIVE" <<<"$list" 2>/dev/null)"
    if [ -n "$live" ]; then
        while IFS= read -r row; do
            IFS=$'\x1f' read -r p pl r0 g <<<"${row//$'\t'/$'\x1f'}"
            [ -n "$p" ] || continue
            data_close "$p" "$pl" "$r0" "$g"
        done <<<"$live"
        echo "DATA CLOSED"
        return 0
    fi
    # record lines of this tab whose pane Herdr no longer lists (closed by Herdr's own keys) go
    if [ -s "$DATA_REC" ] && jq -e '.result.panes | type == "array"' <<<"$list" >/dev/null 2>&1; then
        # shellcheck disable=SC2013  # pane ids hold no spaces
        for p in $(awk -F '\t' -v t="$tab" '$1 == t {print $2}' "$DATA_REC"); do
            jq -e --arg p "$p" 'any(.result.panes[]; .pane_id == $p)' <<<"$list" >/dev/null 2>&1 || data_rec_del "$p"
        done
    fi
    [ -n "$src" ] || src="$(panels "$tab" | head -1)"
    [ -n "$src" ] || die "no graph panel in this tab: open the graph panel first (Graph: toggle panel)" 2
    # the Herdr action runs in the plugin folder: without --repo, the focused pane's cwd, else the
    # workspace cwd (HERDR_PLUGIN_CONTEXT_JSON), else this folder
    common=""
    if [ -n "$repo" ]; then
        common="$(git_common_dir "$repo")" || common=""
    else
        ctx="${HERDR_PLUGIN_CONTEXT_JSON:-}"
        [ -n "$ctx" ] || ctx='{}'
        while IFS= read -r repo; do
            [ -n "$repo" ] || continue
            common="$(git_common_dir "$repo")" && [ -n "$common" ] && break
            common=""
        done < <(jq -r '.focused_pane_cwd // empty, .workspace_cwd // empty' <<<"$ctx" 2>/dev/null; printf '%s\n' "$PWD")
    fi
    [ -n "$common" ] || die "${repo:-$PWD} is not in a git repository: give --repo" 2
    data_open "$tab" "$src" "$common" "$lane"
}

# data_restore: the data part of the startup hook (plan section 1, "After a Herdr restart"). For each
# record line: close the stale "Data" shell Herdr restored in its place (pane close: it is no plugin
# pane any more), but only a pane whose pane id and tab are recorded, labelled "Data", that does not
# run the data pane (another terminal id, not the data pane's title); then open the data pane again
# with the recorded repository, lane and ratios. Any other pane is never closed. A record line whose
# tab is gone is deleted. It waits (polling) at most DATA_RESTORE_WAIT s for the recorded panes.
data_restore() {
    local i n list snap line tab pane term pl g repo lane r0b r0a r1a row label title tt stale ids orch
    [ -s "$DATA_REC" ] || return 0
    take_data_lock
    n="$(awk -v w="$DATA_RESTORE_WAIT" -v p="$DATA_RESTORE_POLL" 'BEGIN { printf "%d", (p > 0 ? w / p : 0) }')"
    for ((i = 0; ; i++)); do
        list="$(hx pane list 2>/dev/null)" || list=""
        if [ -n "$list" ] && [ "$(jq -r --arg k "$(cat "$DATA_REC")" '($k | split("\n") | map(select(. != "") | split("\t")[1])) as $want
            | [.result.panes[]?.pane_id] as $have | [$want[] | select(. as $w | $have | index([$w]) | not)] | length' <<<"$list" 2>/dev/null)" = 0 ]; then
            break
        fi
        [ "$i" -lt "$n" ] || break
        sleep "$DATA_RESTORE_POLL"
    done
    jq -e '.result.panes | type == "array"' <<<"$list" >/dev/null 2>&1 || return 0
    snap="$(cat "$DATA_REC")"
    # unknown panes labelled "Data" in a tab with a record are left open, and the log says so
    while IFS=$'\t' read -r tab ids; do
        jq -r --arg tab "$tab" --arg ids "$ids" '($ids | split(" ")) as $mine | .result.panes[]
            | select(.tab_id == $tab and (.label // "") == "Data") | select(.pane_id as $p | $mine | index([$p]) | not) | .pane_id' <<<"$list" |
            while IFS= read -r p; do
                [ -n "$p" ] && printf '%s unknown pane %s labelled Data left open\n' "$(now)" "$p" >>"$DATA_LOG"
            done
    done < <(awk -F '\t' '{a[$1] = a[$1] (a[$1] == "" ? "" : " ") $2} END {for (t in a) print t "\t" a[t]}' <<<"$snap")
    # shellcheck disable=SC2034  # r0a and r1a hold the fields read past
    while IFS= read -r line; do
        IFS=$'\x1f' read -r tab pane term pl g repo lane r0b r0a r1a <<<"${line//$'\t'/$'\x1f'}"
        [ -n "$tab" ] || continue
        if ! jq -e --arg t "$tab" 'any(.result.panes[]; .tab_id == $t)' <<<"$list" >/dev/null 2>&1; then
            data_rec_del "$pane" # its tab is gone
            continue
        fi
        row="$(jq -c --arg p "$pane" --arg t "$tab" '[.result.panes[] | select(.pane_id == $p and .tab_id == $t)][0] // empty' <<<"$list")"
        stale=0
        if [ -n "$row" ]; then
            label="$(jq -r '.label // ""' <<<"$row")"
            title="$(jq -r '.terminal_title_stripped // .terminal_title // ""' <<<"$row")"
            tt="$(jq -r '.terminal_id // ""' <<<"$row")"
            # it still runs the data pane: it stays, and it is not opened a second time
            if [ "$tt" = "$term" ] || [ "$title" = "$DATA_TITLE" ]; then continue; fi
            # its label changed: no longer provably ours; it stays and its line goes
            if [ "$label" != Data ] || [ "$pl" != split ]; then data_rec_del "$pane"; continue; fi
            hx pane close "$pane" >/dev/null 2>&1
            stale=1
        fi
        data_rec_del "$pane"
        # the graph panel of that tab, opened first when it is not open yet
        g="$(panels "$tab" | head -1)"
        if [ -z "$g" ]; then
            orch="$(orchestrator_pane)"
            [ -n "$orch" ] && [ "$(hx pane get "$orch" 2>/dev/null | jq -r '.result.pane.tab_id // empty')" = "$tab" ] ||
                orch="$(jq -r --arg t "$tab" '[.result.panes[] | select(.tab_id == $t) | .pane_id][0] // empty' <<<"$list")"
            # the graph toggle lock only around the open (restore released it before its data wait)
            [ -z "$orch" ] || (HELD_LOCKS=(); take_lock; open_panel "$orch") >&2
            g="$(panels "$tab" | head -1)"
        fi
        [ -n "$g" ] || continue
        # the widths from before the first open come back, then the open sets them again
        [ -z "$r0b" ] || data_outer_to "$g" "$r0b"
        (data_open "$tab" "$g" "$repo" "$lane" "$r0b" nopopup) >&2
    done <<<"$snap"
}

# data_restart_close and data_restart_open: the data part of restart. After a plugin update a data
# pane runs the old copy too, as a graph panel does. Each recorded split data pane that still runs
# (its pane id, tab and terminal id listed) closes first, with its widths given back; once the graph
# panels are replaced, it opens again next to its tab's graph panel, with its repository, lane and
# ratio from before its first open (no popup: restore's rule). A popup has no pane id and no record:
# it stays until it is closed. The data lock is taken before the toggle lock (restore takes them in
# turn, never both at once).
DATA_REOPEN=""
data_restart_close() {
    local list snap line tab pane term pl g repo lane r0b r0a r1a
    [ -s "$DATA_REC" ] || return 0
    take_data_lock
    list="$(hx pane list 2>/dev/null)" || return 0
    jq -e '.result.panes | type == "array"' <<<"$list" >/dev/null 2>&1 || return 0
    snap="$(cat "$DATA_REC")"
    # shellcheck disable=SC2034  # r0a and r1a hold the fields read past
    while IFS= read -r line; do
        IFS=$'\x1f' read -r tab pane term pl g repo lane r0b r0a r1a <<<"${line//$'\t'/$'\x1f'}"
        [ -n "$pane" ] && [ "$pl" = split ] || continue
        jq -e --arg p "$pane" --arg tab "$tab" --arg t "$term" \
            'any(.result.panes[]; .pane_id == $p and .tab_id == $tab and ($t == "" or (.terminal_id // "") == $t))' <<<"$list" >/dev/null 2>&1 || continue
        data_close "$pane" split "$r0b" "$g"
        DATA_REOPEN="$DATA_REOPEN$tab"$'\x1f'"$repo"$'\x1f'"$lane"$'\x1f'"$r0b"$'\n'
    done <<<"$snap"
}
data_restart_open() {
    local tab repo lane r0b g
    while IFS=$'\x1f' read -r tab repo lane r0b; do
        [ -n "$tab" ] || continue
        g="$(panels "$tab" | head -1)"
        [ -n "$g" ] || continue
        (data_open "$tab" "$g" "$repo" "$lane" "$r0b" nopopup) >&2
    done <<<"$DATA_REOPEN"
}

# the panel's actions never call gh (src/gh.sh refuses it on this path). Not worktree-removed: its
# checked close (engine.sh close) reads the lane's pull request once, as the user's own action.
[ "${1:-}" = worktree-removed ] || export HERDR_GRAPH_PANEL=1
case "${1:-}" in
toggle)
    # The tab this is about: the caller's, else the tab of the pane the panel would open next to.
    target="${HERDR_PANE_ID:-}"
    [ -n "$target" ] || target="$(orchestrator_pane)"
    tab="${HERDR_TAB_ID:-}"
    if [ -z "$tab" ] && [ -n "$target" ]; then
        tab="$(hx pane get "$target" 2>/dev/null | jq -r '.result.pane.tab_id // empty')"
    fi
    [ -n "$tab" ] || die "no tab to toggle the panel in: run this from a Herdr pane, or start the orchestrator first" 2
    take_lock
    # a stale panel shell in this tab becomes the panel: never a second one beside it
    swept="$(sweep_stale "$tab")"
    if [ "${swept:-0}" -gt 0 ] 2>/dev/null; then
        echo "PANEL OPEN"
        exit 0
    fi
    open="$(panels "$tab")"
    if [ -n "$open" ]; then
        for p in $open; do
            hx plugin pane close "$p" >/dev/null 2>&1
            forget "$p"
        done
        echo "PANEL CLOSED"
    else
        open_panel "$target"
        echo "PANEL OPEN"
    fi ;;
restart)
    # the data panes close first and open again after the graph panels (data_restart_close)
    data_restart_close
    take_lock
    n=0
    for p in $(panels); do
        (open_panel "$p") >&2 || continue # it dies when the open fails: the old panel stays
        hx plugin pane close "$p" >/dev/null 2>&1
        forget "$p"
        n=$((n + 1))
    done
    data_restart_open
    echo "PANEL RESTARTED $n" ;;
data-toggle)
    # D in the graph panel (on a monitor row), D or x in the data pane, or the Herdr action
    shift
    data_toggle "$@" ;;
refresh)
    # a refresh request for the loop: within 5 s it refreshes the GitHub facts (15 s gap, never in
    # backoff) and runs a tick; the panel watches view.json and redraws by itself, so no key is sent
    # to it, and it never runs a tick itself
    bash "$HERE/ghfacts.sh" request >/dev/null 2>&1 || true ;;
next-needs-me)
    agent="$(bash "$HERE/status.sh" --json --cached | jq -r '[.[] | select(.section == "needs") | ((.blocks // [])[], (.nodes[] | select(.live == "blocked"))) | .agent][0] // empty')"
    if [ -n "$agent" ]; then
        hx agent focus "$agent" >/dev/null 2>&1 && echo "FOCUSED $agent"
    elif orch="$(orchestrator_needing)" && [ -n "$orch" ]; then
        if hx agent focus "$orch" >/dev/null 2>&1; then
            echo "FOCUSED $orch"
        elif opane="$(orchestrator_unnamed_pane "$orch")" && hx agent focus "$opane" >/dev/null 2>&1; then
            echo "FOCUSED $orch"
        fi
    else
        hx notification show "Nothing needs you" --body "No lane agent is waiting on you." >/dev/null 2>&1
        echo "NOTHING NEEDS YOU"
    fi ;;
next)
    # next --kind blocked|failed|done (the actions next-blocked, next-failed, next-done): the jump file
    # for this tab's panel ({kind, at, tab, id}; the panel moves its cursor on its next poll), then that
    # panel takes the focus; with no panel in the tab, one opens first
    shift
    kind=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --kind) kind="${2:-}"; shift 2 ;;
            *) usage "panel-action.sh next --kind blocked|failed|done" ;;
        esac
    done
    case "$kind" in blocked | failed | done | needs) ;; *) usage "panel-action.sh next --kind blocked|failed|done" ;; esac
    target="${HERDR_PANE_ID:-}"
    [ -n "$target" ] || target="$(orchestrator_pane)"
    tab="${HERDR_TAB_ID:-}"
    if [ -z "$tab" ] && [ -n "$target" ]; then
        tab="$(hx pane get "$target" 2>/dev/null | jq -r '.result.pane.tab_id // empty')"
    fi
    [ -n "$tab" ] || die "no tab for the panel: run this from a Herdr pane, or start the orchestrator first" 2
    jump="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/panel-jump.json"
    mkdir -p "$(dirname "$jump")"
    jq -cn --arg k "$kind" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg t "$tab" --arg id "$$-$RANDOM" \
        '{kind: $k, at: $at, tab: $t, id: $id}' >"$jump.$$" && mv "$jump.$$" "$jump"
    take_lock
    # a stale panel shell in this tab becomes the panel (the toggle path): never a second one beside it
    sweep_stale "$tab" >/dev/null
    panel="$(panels "$tab" | head -n 1)"
    if [ -z "$panel" ]; then
        open_panel "$target"
        panel="$(panels "$tab" | head -n 1)"
    fi
    [ -z "$panel" ] || hx plugin pane focus "$panel" >/dev/null 2>&1 || true
    echo "JUMP $kind $tab" ;;
open-link)
    url="${HERDR_PLUGIN_CLICKED_URL:-}"
    [ -n "$url" ] || die "no clicked URL" 2
    hx plugin pane open --plugin "$PLUGIN_ID" --entrypoint viewer --env "GRAPH_URL=$url" >/dev/null 2>&1 ||
        die "could not open the viewer" ;;
restore)
    # first the stale panel shells of every tab: a restart leaves one even with no named orchestrator
    take_lock
    sweep_stale >/dev/null
    target="$(orchestrator_pane)"
    if [ -n "$target" ]; then
        tab="$(hx pane get "$target" 2>/dev/null | jq -r '.result.pane.tab_id // empty')"
        [ -n "$(panels "$tab")" ] || open_panel "$target"
    fi
    # the graph panel part is done: the data part waits up to DATA_RESTORE_WAIT s without this lock,
    # so a graph toggle in that time is not refused
    lock_drop "$LOCK"
    # the cached view: the engine loop writes view.json; an action never runs a tick
    bash "$HERE/status.sh" --tokens --cached
    # then the data panes that were open before the restart (their record lines), under data-toggle.lock
    data_restore ;;
worktree-removed)
    ev="${HERDR_PLUGIN_EVENT_JSON:-}"
    [ -n "$ev" ] || ev='{}'
    ws="$(jq -r '.workspace_id // .data.workspace_id // empty' <<<"$ev" 2>/dev/null)"
    repo="$(jq -r '.worktree.repo_root // .data.worktree.repo_root // empty' <<<"$ev" 2>/dev/null)"
    [ -n "$ws" ] || exit 0
    { printf '%s\n' "$repo"; lane_repos; } | while IFS= read -r r; do
        [ -n "$r" ] && [ -d "$r" ] || continue
        bash "$HERE/lane.sh" list --repo "$r" 2>/dev/null | cut -f1 | while IFS= read -r lane; do
            [ -n "$lane" ] || continue
            [ "$(yq -r '.workspace // ""' "$(lane_file "$r" "$lane")")" = "$ws" ] || continue
            # the checked close: only a DONE lane with the close permission closes (engine.sh close)
            bash "$HERE/engine.sh" close --repo "$r" --lane "$lane"
        done
    done ;;
*) usage "panel-action.sh toggle|data-toggle|refresh|next-needs-me|next --kind K|open-link|restore|worktree-removed" ;;
esac
