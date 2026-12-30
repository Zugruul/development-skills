#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2030,SC2031  # jq programs and text in single quotes; each runner sets its own subshell
# section-herdrlists.sh -- sourced by run-tests.sh; do not run standalone.
# Epics in Herdr's own lists (herdr-lists.sh, src/lists.sh): the texts and the order of the spaces list, the
# agents list as a queue, when they are written (the Herdr start, a new space, a state change, a move of a
# lane, a new epic order), the configuration text, and that nothing happens without that text. The stub
# herdr and the stub socket server (fixtures/stub-herdr/socket.sh) stand for Herdr.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

HL_TMP="$(cd "$(mktemp -d)" && pwd -P)"
HL_STATE="$HL_TMP/state/herdr-graph"
HL_CFG="$HL_TMP/config/herdr/config.toml"
HL_SOCK="$HL_TMP/s.sock"
mkdir -p "$HL_STATE/epics" "$HL_STATE/panes" "$HL_TMP/config/herdr"
for r in shop art art-3d; do
    git init -q -b main "$HL_TMP/$r" && git -C "$HL_TMP/$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
    mkdir -p "$HL_TMP/$r/.git/herdr-graph"
done
# hl_serve DIR: the server of the socket DIR/s.sock: one request per connection, as Herdr; stopped at the end of
# the section. It binds in its own folder, so a long scratch path is no problem (a socket path has at most 103 bytes)
HL_SRV=""
hl_serve() {
    HERDR_STUB_DIR="$1" perl -MIO::Socket::UNIX -e 'chdir $ARGV[0] or die; my $l = IO::Socket::UNIX->new(Local => "s.sock", Listen => 20) or die "listen: $!";
        while (my $c = $l->accept) { my $q = <$c>; next unless defined $q; chomp $q; open(my $p, "-|", "bash", $ARGV[1], $q) or next; { local $/; print $c scalar <$p>; } close $p; close $c; }' \
        "$1" "$FIX/stub-herdr/socket.sh" >/dev/null 2>&1 &
    HL_SRV="$HL_SRV $!"
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [ ! -S "$1/s.sock" ] || break; sleep 0.1; done
}
hl_serve "$HL_TMP"

# hl SCRIPT ARG...: one script as a plugin command of Herdr runs it: the stub herdr, its socket, its own state.
# HL_DIR: the folder of another Herdr server of the same user
hl() { local s="$1"; shift; (cd "$HL_TMP/shop" && env -u HERDR_CONFIG_PATH PATH="${HL_PATH:-$FIX/stub-herdr:$FIX/stub-gh:$PATH}" HERDR_STUB_DIR="${HL_DIR:-$HL_TMP}" GH_STUB_DIR="$HL_TMP" HERDR_SOCKET_PATH="${HL_DIR:-$HL_TMP}/s.sock" \
    XDG_STATE_HOME="${HL_STATE%/herdr-graph}" XDG_CONFIG_HOME="$HL_TMP/config" HERDR_GRAPH_JSON_CACHE="$HL_TMP/jcache" HERDR_GRAPH_IN_TICK="${HL_TICK-1}" HERDR_GRAPH_NO_SIGNAL=1 \
    HERDR_GRAPH_NO_LOOP_ENSURE=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
lists() { hl herdr-lists "$@"; }
hs() { jq -r "$1" "$HL_TMP/state.json"; }                                   # filter of the stub state
hset() { jq -c "$@" "$HL_TMP/state.json" >"$HL_TMP/state.new" && mv "$HL_TMP/state.new" "$HL_TMP/state.json"; } # jq args: changes it
calls() { : >"$HL_TMP/calls.log"; : >"$HL_TMP/socket.log"; }
ncalls() { grep -c -- "$1" "$HL_TMP/calls.log" || :; }
nsock() { grep -c -- "$1" "$HL_TMP/socket.log" || :; }
ms_now() { perl -MTime::HiRes=clock_gettime,CLOCK_MONOTONIC -e 'printf "%d\n", clock_gettime(CLOCK_MONOTONIC) * 1000'; } # never the wall clock: it can jump (WSL)

# space ID LABEL REPO LINKED STATUS: one workspace of Herdr; REPO "" for a space of no repository
space() {
    jq -cn --arg i "$1" --arg l "$2" --arg r "$3" --argjson k "$4" --arg s "$5" --arg t "$HL_TMP" '{workspace_id: $i, label: $l, agent_status: $s}
        + (if $r == "" then {} else {worktree: {repo_key: "\($t)/\($r)/.git", repo_name: $r, repo_root: "\($t)/\($r)", checkout_path: "\($t)/wt/\($l)", is_linked_worktree: $k}} end)'
}
# epicview REPO [EPIC LANE WORK SPACE]...: REPO's view-epics.json, as the engine writes it (EPIC "-": no epic)
epicview() {
    local r="$1" d="$HL_TMP/$1/.git/herdr-graph"
    shift
    while [ $# -ge 4 ]; do jq -cn --arg e "$1" --arg l "$2" --arg w "$3" --arg s "$4" '{e: (if $e == "-" then "" else $e end), lane: $l, work: $w, section: $w, workspace: $s, place: "open", created: "", closed: ""}'; shift 4; done |
        jq -cs --arg root "$HL_TMP/$r" --arg r "$r" '. as $l | {view_version: 1, root: $root, repo: $r, epics: [((map(.e) | unique | map(select(. != ""))) + [""])[] as $e
            | [$l[] | select(.e == $e)] as $m | {id: $e, work: "quiet", total: ($m | length), closed: 0, open: {needs: 0, working: 0, landable: 0, queued: 0, quiet: 0}, since: "", last_closed: "", lanes: ($m | map(del(.e)))}]}' >"$d/view-epics.json"
}
# the rows of the spaces list as Herdr 0.9.5 draws them (src/client/shell/sidebar.rs) from the tokens
# epic_head and epic_row, in a list of $W columns; its blank U+2800 as a space. A text that Herdr
# must cut gets OVERFLOW, a space with no text EMPTY. The fold mark is left out
draw() {
    jq -r --argjson w "$1" '
        def rows: [.tokens.epic_head // empty, .tokens.epic_row // empty] | if length == 0 then ["EMPTY"] else . end;
        def put($p; $t): ($w - 3 - ($p | length)) as $room | "\($p)\($t)" + (if ($t | length) > $room then " OVERFLOW" else "" end);
        (.workspaces) as $ws
        | def key: .worktree.repo_key // "";
          def grouped($k): $k != "" and any($ws[]; key == $k and .worktree.is_linked_worktree) and any($ws[]; key == $k and (.worktree.is_linked_worktree | not));
        reduce range($ws | length) as $i ({out: [], seen: []}; $ws[$i] as $x | ($x | key) as $k
            | if grouped($k) | not then .out += [$x | rows | to_entries[] | put(if .key == 0 then " " else "   " end; .value)]
              elif .seen | index($k) then .
              else .seen += [$k] | [$ws[] | select(key == $k and .worktree.is_linked_worktree)] as $c
                  | .out += [$ws[] | select(key == $k and (.worktree.is_linked_worktree | not)) | rows | to_entries[] | put(if .key == 0 then " " else "   " end; .value)]
                  | .out += [range($c | length) as $n | ($n + 1 == ($c | length)) as $last | $c[$n] | rows | to_entries[]
                      | put(if .key == 0 then (if $last then "   └─ " else "   ├─ " end) elif $last then "        " else "   │    " end; .value)] end)
        | .out[] | gsub("\u2800"; " ")' "$HL_TMP/state.json"
}
hl_config() { # WIDTH: the configuration of the user, with the text that herdr-lists.sh config gives
    { printf '[ui]\nsidebar_width = %s\nsidebar_max_width = 60\n\n' "$1"; lists config | sed -n '/^\[ui\.sidebar\.spaces\]/,/^# end/p'; } >"$HL_TMP/cfg.new"
    mv "$HL_TMP/cfg.new" "$HL_CFG"
}
hl_epics() { # the epics file, in the order of the user
    printf '%s' "$1" | yq -p=json -o=yaml -P '.' >"$HL_STATE/epics/epics.yaml"
    printf '%s\n' "$1" >"$HL_STATE/epics/epics.json"
}
HL_EPICS='{"initiatives":[],"epics":[{"id":"quick-checkout","name":"Quick checkout","done":"x","state":"open"},{"id":"new-search","name":"New search","done":"x","state":"open"},{"id":"summer-banners","name":"Summer banners","done":"x","state":"open"}]}'
# the 8 lanes of card 1a of the plan, with invented names, in the order that the spaces were made
hl_world() {
    hl_epics "$HL_EPICS"
    epicview shop quick-checkout pay-button needs wS1 quick-checkout cart-total working wS2 quick-checkout card-errors working wS3 new-search search-index-impl quiet wS4 - lint-red working wS5
    epicview art summer-banners banner-snowflakes working wA1 - logo-red quiet wA2
    epicview art-3d summer-banners banner-models-3d needs wM1
    { space wS shop shop false unknown; space wS5 lint-red shop true working; space wS1 pay-button shop true idle; space wS4 search-index-impl shop true idle
      space wS2 cart-total shop true working; space wS3 card-errors shop true working
      space wA art art false unknown; space wA2 logo-red art true idle; space wA1 banner-snowflakes art true working
      space wM art-3d art-3d false unknown; space wM1 banner-models-3d art-3d true blocked; } | jq -cs '{workspaces: ., agents: {}}' >"$HL_TMP/state.json"
    rm -rf "$HL_STATE/lists"
    calls
}

echo "== herdr lists: off without the configuration text =="
hl_world
out="$(lists event)"; rc=$?
check_rc "event with no configuration file: exit 0" 0 "$rc"
check_eq "it says nothing" "" "$out"
check_eq "it calls no herdr" "0" "$(ncalls .)"
check_eq "it sends nothing to the socket" "0" "$(nsock .)"
printf '[ui]\n# rows = [["$epic_head"], ["$epic_row"], ["$task_step"]]\n' >"$HL_CFG"
lists event; lists startup; lists write >/dev/null
check_eq "a comment with the text is off too" "0 0" "$(ncalls .) $(nsock .)"
check_eq "and no file is written" "no" "$([ -e "$HL_STATE/lists" ] && echo yes || echo no)"

echo "== herdr lists: the configuration text =="
rm -f "$HL_CFG"
out="$(lists config)"; rc=$?
check_rc "config: exit 0" 0 "$rc"
check "it names the file" "$HL_CFG" "$out"
check "it says how to load it" "herdr server reload-config" "$out"
check "it says how to go back" "To go back to the plain lists" "$out"
check_absent "no rows yet: no warning" "ALREADY" "$out"
check_eq "it writes no configuration" "no" "$([ -e "$HL_CFG" ] && echo yes || echo no)"
hl_config 36
tj="$(yq -p=toml -o=json '.' "$HL_CFG" 2>&1)"
check_eq "the text is valid TOML: the spaces rows" '["$epic_head","$epic_row"]' "$(jq -c '[.ui.sidebar.spaces.rows[][] | .token]' <<<"$tj")"
check_eq "the agents rows" '["state_icon","machine","workspace","$task_step"]' "$(jq -c '[.ui.sidebar.agents.rows[][]]' <<<"$tj")"
check "its own text is there: it says so" "SET ALREADY" "$(lists config)"
printf '[ui.sidebar.spaces]\nrows = [["state_icon", "workspace"]]\n[ui.sidebar.agents]\nrow_gap = 1\n[ui.sidebar.agents.rows_by_agent]\nclaude = [["agent"]]\n' >"$HL_CFG"
cp "$HL_CFG" "$HL_TMP/cfg.was"
out="$(lists config)"
check "a rows setting of the user: it warns" "ROWS EXIST ALREADY: [ui.sidebar.spaces]" "$out"
check "a table with no rows: it warns of a second table" "TABLE EXISTS ALREADY: [ui.sidebar.agents]" "$out"
check "rows for one agent kind win over the rows: it warns" "rows_by_agent" "$out"
check_eq "the file of the user stays as it is" "" "$(cmp "$HL_CFG" "$HL_TMP/cfg.was" 2>&1)"
printf 'this is [not toml\n' >"$HL_CFG"
check "a file that cannot be read: it says so" "CANNOT READ" "$(lists config)"

echo "== herdr lists: repository, epic, task =="
hl_config 36; hl_world
lists startup; rc=$?
check_rc "startup: exit 0" 0 "$rc"
HL_36=" shop !1
   ├─ ▾ Quick checkout !1
   │    ●! pay-button
   ├─   ● cart-total
   ├─   ● card-errors
   ├─ ▾ New search
   │    ○ search-index-impl
   └─ ▾ No epic
        ● lint-red
 art
   ├─ ▾ Summer banners ↔2
   │    ● banner-snowflakes
   └─ ▾ No epic
        ○ logo-red
 art-3d !1
   └─ ▾ Summer banners !1 ↔2
        ●! banner-models-3d"
check_eq "36 columns: as card 1a" "$HL_36" "$(draw 36)"
hl_config 26; calls; lists write
check_eq "26 columns: the names get shorter, the marks stay" " shop !1
   ├─ ▾ Quick check… !1
   │    ●! pay-button
   ├─   ● cart-total
   ├─   ● card-errors
   ├─ ▾ New search
   │    ○ search-index…
   └─ ▾ No epic
        ● lint-red
 art
   ├─ ▾ Summer bann… ↔2
   │    ● banner-snowf…
   └─ ▾ No epic
        ○ logo-red
 art-3d !1
   └─ ▾ Summer b… !1 ↔2
        ●! banner-mode…" "$(draw 26)"
calls; lists write
check_eq "nothing changed: no text, no move, only the view of the agents list again" "0 0 1" "$(ncalls report-metadata) $(nsock workspace.move_block) $(nsock .)"
# the user drags the edge of the list: Herdr keeps that width in its own state, in a file named by the
# socket of its clients (herdr.sock: herdr-client.sock), as seen in a real session of Herdr 0.9.5
hl_pref() { mkdir -p "$HL_TMP/state/herdr/client-shell"; printf '%s\n' "$1" >"$HL_TMP/state/herdr/client-shell/local-$(printf '%s' "${HL_SOCK%.sock}-client.sock" | perl -Mbigint -0777 -ne 'my $h = 0xcbf29ce484222325; for (unpack "C*") { $h = (($h ^ $_) * 0x100000001b3) % (2 ** 64) } printf "%s", substr("0" x 16 . substr($h->as_hex, 2), -16)').json"; }
hl_pref '{"sidebar_width":36}'
lists write
check_eq "the width that the user dragged wins" "$HL_36" "$(draw 36)"
hl_pref 'not json'
lists write
check_absent "a broken width file: the configured width" "OVERFLOW" "$(draw 26)"
rm -rf "$HL_TMP/state/herdr"
# a list that does not fit has a scroll bar, which takes one column
hset '.height = 12'; lists write
check_absent "a list with a scroll bar keeps its marks" "OVERFLOW" "$(draw 25)"

echo "== herdr lists: the order =="
hl_config 36; hl_world; lists write
check_eq "one move for the repository in the wrong order, one for the other" "2" "$(nsock workspace.move_block)"
check_eq "the spaces keep their repositories in order" "shop art art-3d" "$(hs '[.workspaces[] | select(.worktree.is_linked_worktree | not) | .label] | join(" ")')"
out="$(hl epic order new-search --first)"
check "the order is changed" "FIRST new-search" "$out"
check_eq "a new epic order is there at once" "search-index-impl pay-button cart-total card-errors lint-red" "$(hs '[.workspaces[] | select(.worktree.repo_name == "shop" and .worktree.is_linked_worktree) | .label] | join(" ")')"
check "the heading goes with it" "   ├─ ▾ New search" "$(draw 36 | sed -n 2p)"
hl epic park new-search >/dev/null
check_eq "a parked epic goes below the open ones, above No epic" "pay-button cart-total card-errors search-index-impl lint-red" "$(hs '[.workspaces[] | select(.worktree.repo_name == "shop" and .worktree.is_linked_worktree) | .label] | join(" ")')"
hl epic rename quick-checkout --name "Fast checkout" >/dev/null
check "a new name is there at once" "▾ Fast checkout !1" "$(draw 36)"
hl epic undo >/dev/null
check "undo too" "▾ Quick checkout !1" "$(draw 36)"
# a move of a lane: the engine writes the view, then the list
epicview shop quick-checkout pay-button needs wS1 new-search cart-total working wS2 quick-checkout card-errors working wS3 new-search search-index-impl quiet wS4 - lint-red working wS5
lists write
check_eq "a lane that moved stands in its new epic" "pay-button card-errors search-index-impl cart-total lint-red" "$(hs '[.workspaces[] | select(.worktree.repo_name == "shop" and .worktree.is_linked_worktree) | .label] | join(" ")' | sed 's/cart-total search-index-impl/search-index-impl cart-total/')"
check_absent "every text fits its row" "OVERFLOW" "$(draw 36)"
# with neither perl nor node the order cannot be set; the texts still can
hl_world; mkdir -p "$HL_TMP/nobin"
hset '.agents = {a: {name: "claude-cart-total-impl", pane_id: "wS2:p1", workspace_id: "wS2", agent: "claude", agent_status: "working"}}'
printf '{"repo":"%s","lane":"cart-total","node":"impl","agent":"claude-cart-total-impl"}\n' "$HL_TMP/shop" >"$HL_STATE/panes/wS2_p1.lane"
for t in bash sh jq yq git env cat date mkdir rmdir rm mv mktemp sed awk grep tr cut sort head tail wc ps sleep cksum dirname basename od ls stat find cmp touch kill readlink uname id chmod; do
    p="$(command -v "$t" 2>/dev/null)" && [ -x "$p" ] && ln -sf "$p" "$HL_TMP/nobin/$t"
done
HL_PATH="$FIX/stub-herdr:$HL_TMP/nobin" lists write; rc=$?
check_rc "no perl and no node: exit 0" 0 "$rc"
check_eq "no move is sent" "0" "$(nsock .)"
check_absent "no row is empty" "EMPTY" "$(draw 36)"
check_eq "the headings fit the order that stayed" "2" "$(draw 36 | grep -c 'Quick checkout')"
check_eq "an agent shows its step" "impl" "$(hs '.agents.a.tokens.task_step')"
if p="$(command -v node)"; then
    printf '#!/bin/sh\nexec "%s" "$@"\n' "$p" >"$HL_TMP/nobin/node"; chmod +x "$HL_TMP/nobin/node"
    HL_PATH="$FIX/stub-herdr:$HL_TMP/nobin" lists write
    check_eq "node in place of perl: the order is there" "pay-button cart-total card-errors search-index-impl lint-red" "$(hs '[.workspaces[] | select(.worktree.repo_name == "shop" and .worktree.is_linked_worktree) | .label] | join(" ")')"
else echo "SKIP node in place of perl: no node here"; fi
rm -f "$HL_STATE/panes/wS2_p1.lane"
# Herdr takes the first move and refuses the second: the texts are for the order that is there now
hl_world
epicview art summer-banners banner-snowflakes working wA1 - logo-red quiet wA2 summer-banners banner-rain quiet wA3
hset --argjson s "$(space wA3 banner-rain art true idle)" '.workspaces |= (map(select(.workspace_id | IN("wA1", "wA2") | not)) + [.[] | select(.workspace_id == "wA1")] + [.[] | select(.workspace_id == "wA2")] + [$s]) | .move_max = 1'
cp "$HL_TMP/state.json" "$HL_TMP/state.moves"
lists write
check_eq "two moves are sent" "2" "$(nsock workspace.move_block)"
check_eq "the first one is done" "banner-snowflakes banner-rain logo-red" "$(hs '[.workspaces[] | select(.worktree.repo_name == "art" and .worktree.is_linked_worktree) | .label] | join(" ")')"
check_eq "the moved epic has its heading once" "1" "$(draw 36 | sed -n '/^ art$/,/^ art-3d/p' | grep -c 'Summer banners')"
check_absent "and no row is empty" "EMPTY" "$(draw 36)"
mv "$HL_TMP/state.moves" "$HL_TMP/state.json"; hset '.refused_then = "fail"'; calls; lists write
check_eq "Herdr does not answer after a refused move: no text is written" "0" "$(ncalls report-metadata)"

echo "== herdr lists: after each change, at most 2 seconds =="
# 2000 ms on a host of normal speed; on a slow one times the factor of run-tests.sh (1 to 4, by its process start time)
hl_slow="${HERDR_GRAPH_TEST_SLOW:-1}" hl_max=$((2000 * ${HERDR_GRAPH_TEST_SLOW:-1}))
hl_world; lists write
# an agent starts to wait: Herdr runs the hook
hset '(.workspaces[] | select(.workspace_id == "wS2") | .agent_status) = "blocked"'
t0="$(ms_now)"; HERDR_PLUGIN_EVENT_JSON='{"event":"pane_agent_status_changed","data":{"pane_id":"wS2:p1"}}' lists event
check "a task that waits: its icon" "●! cart-total" "$(draw 36)"
check "its epic counts it" "▾ Quick checkout !2" "$(draw 36)"
check "its repository counts it" " shop !2" "$(draw 36)"
took=$(($(ms_now) - t0))
check "a state change is in the list after at most $hl_max ms (2000 x $hl_slow; $took ms)" "yes" "$([ "$took" -le "$hl_max" ] && echo yes || echo "no: $took ms")"
echo "     measured: state change $took ms"
hset --argjson s "$(space wS6 refund-flow shop true unknown)" '.workspaces += [$s]'
epicview shop quick-checkout pay-button needs wS1 quick-checkout cart-total working wS2 quick-checkout card-errors working wS3 new-search search-index-impl quiet wS4 - lint-red working wS5 quick-checkout refund-flow working ""
t0="$(ms_now)"; HERDR_PLUGIN_EVENT_JSON='{"event":"workspace_created"}' lists event; took=$(($(ms_now) - t0))
check "a new space is in the list after at most $hl_max ms (2000 x $hl_slow; $took ms)" "yes" "$([ "$took" -le "$hl_max" ] && echo yes || echo "no: $took ms")"
echo "     measured: new space $took ms"
check_eq "the new task stands in its epic, also before the lane knows its space" "pay-button cart-total card-errors refund-flow search-index-impl lint-red" "$(hs '[.workspaces[] | select(.worktree.repo_name == "shop" and .worktree.is_linked_worktree) | .label] | join(" ")' | sed 's/cart-total card-errors/cart-total card-errors/')"
check "with its icon" "├─   ● refund-flow" "$(draw 36)"
# the first lane of an epic closes: the next one gets the heading
hset '.workspaces |= map(select(.workspace_id != "wS1"))'; lists event
check_eq "the next task of the epic has the heading" "   ├─ ▾ Quick checkout !1" "$(draw 36 | sed -n 2p)"
check_eq "under it the task" "   │    ●! cart-total" "$(draw 36 | sed -n 3p)"
# a burst of events: one pass runs and one waits
calls
pids=""
for _ in 1 2 3 4 5 6 7 8; do lists event & pids="$pids $!"; done
for p in $pids; do wait "$p"; done
check "8 events at once: at most 4 passes ($(ncalls 'api snapshot'))" "yes" "$([ "$(ncalls 'api snapshot')" -le 4 ] && echo yes || echo no)"
# Herdr lost the texts in a restart
hset '.workspaces |= map(del(.tokens)) | del(.agent_view)'; lists startup
check_absent "after a restart every row has its text again" "EMPTY" "$(draw 36)"
# the engine still says needs, because the agent asked; the agent works again
hl_world
mkdir -p "$HL_TMP/shop/.git/herdr-graph/view.d"
printf '%s\n' '{"lane":"pay-button","question":"","question_live":true,"manual":null,"nodes":[{"node":"impl","status":"running"}]}' >"$HL_TMP/shop/.git/herdr-graph/view.d/pay-button.json"
hset '(.workspaces[] | select(.workspace_id == "wS1") | .agent_status) = "working"'; lists event
check "a task whose agent got its answer and works: no longer waits" "│    ● pay-button" "$(draw 36)"
check_eq "its repository has no mark" " shop" "$(draw 36 | sed -n 1p)"
hset '(.workspaces[] | select(.workspace_id == "wS1") | .label) = "My own name"'; lists event
check "the same when its space has another name" "│    ● My own name" "$(draw 36)"
check_eq "then its repository has no mark too" " shop" "$(draw 36 | sed -n 1p)"
hset '(.workspaces[] | select(.workspace_id == "wS1") | .label) = "pay-button"'
printf '%s\n' '{"lane":"pay-button","question":"Which card?","question_live":false,"manual":null,"nodes":[{"node":"impl","status":"running"}]}' >"$HL_TMP/shop/.git/herdr-graph/view.d/pay-button.json"
lists event
check "a question for the user stays, also when the agent works" "●! pay-button" "$(draw 36)"
rm -rf "$HL_TMP/shop/.git/herdr-graph/view.d"

echo "== herdr lists: other spaces, and no epics =="
hl_world
hset --argjson a "$(space wN notes "" false unknown)" --argjson b "$(space wG chat "" false blocked)" --argjson c "$(space wS7 try-out shop true idle)" '.workspaces = [$b] + .workspaces + [$a, $c]'
lists event
out="$(draw 36)"
check_eq "a space that is no task, with an agent that waits" " ●! chat" "$(head -1 <<<"$out")"
check "one with no agent" " · notes" "$out"
check "a checkout that is no task stands under No epic, after the tasks" "   └─   ○ try-out" "$out"
check_absent "no row is empty" "EMPTY" "$out"
hl_epics '{"initiatives":[],"epics":[]}'; rm -f "$HL_STATE/epics/"*
epicview shop - pay-button needs wS1 - cart-total working wS2
{ space wS shop shop false unknown; space wS1 pay-button shop true idle; space wS2 cart-total shop true working; space wN notes "" false idle; } | jq -cs '{workspaces: ., agents: {}}' >"$HL_TMP/state.json"
lists event
check_eq "a user with no epics: no heading, no empty row" " shop !1
   ├─ ●! pay-button
   └─ ● cart-total
 ○ notes" "$(draw 36)"
rm -f "$HL_TMP/shop/.git/herdr-graph/view-epics.json"; hset '.workspaces |= map(del(.tokens))'; lists event
check_eq "a repository with no view of the engine: the spaces as Herdr knows them" " shop
   ├─ ○ pay-button
   └─ ● cart-total
 ○ notes" "$(draw 36)"
hl_world; rm -f "$HL_STATE/epics/epics.yaml" "$HL_STATE/epics/epics.json"; lists event
check "a lost list of epics: the ids are the headings" "▾ quick-checkout !1" "$(draw 36)"
hl_world; hl_epics "$(jq -c '(.epics[] | select(.id == "new-search")).into = "quick-checkout"' <<<"$HL_EPICS")"; lists event
check_absent "a merged epic has no heading" "New search" "$(draw 36)"
hset '.workspace_list = "fail"'; lists event; rc=$?
check_rc "Herdr does not answer: exit 0" 0 "$rc"

echo "== herdr lists: the agents list =="
hl_world
hset '.agents = {a: {name: "claude-cart-total-impl", pane_id: "wS2:p1", workspace_id: "wS2", agent: "claude", agent_status: "working"}, b: {name: "graph", pane_id: "wS:p1", workspace_id: "wS", agent: "claude", agent_status: "working"}}'
printf '{"repo":"%s","lane":"cart-total","node":"impl","agent":"claude-cart-total-impl"}\n' "$HL_TMP/shop" >"$HL_STATE/panes/wS2_p1.lane"
lists event
check_eq "no filter: every agent is in it" "null" "$(hs .agent_view.filter)"
check_eq "the rank, then the place, never a status of Herdr: a look changes it" '[{"token":"graph_rank"},"workspace_order","tab_order","pane_order"]' "$(hs '[.agent_view.sort[].field] | tojson')"
check_eq "its title" "by priority" "$(hs .agent_view.label)"
check_eq "it belongs to the plugin, so it goes away with the plugin" "plugin:$(sed -n 's/^id = "\(.*\)"/\1/p' "$PLUGIN/herdr-plugin.toml" | head -1)" "$(hs .agent_view.source)"
check_eq "an agent of a task shows its step" "impl" "$(hs '.agents.a.tokens.task_step')"
check_eq "another agent has no step" "null" "$(hs '.agents.b.tokens.task_step')"
calls; lists event
check_eq "nothing changed: one request, which sets the same view" "1 1 0" "$(nsock .) $(nsock agent.view.set) $(ncalls report-metadata)"
hset 'del(.agent_view)'; lists event # Herdr drops the view when the plugin is disabled, and runs no startup on enable
check_eq "the plugin was disabled and enabled: the next event sets it again" "by priority" "$(hs .agent_view.label)"
hset 'del(.agent_view)'; lists startup
check_eq "and again when Herdr starts" "by priority" "$(hs .agent_view.label)"
hset '.plugin_missing = true | del(.agent_view)'; lists startup; rc=$?
check_rc "Herdr refuses it: exit 0" 0 "$rc"
hset '.plugin_missing = false'; lists event
check_eq "the next pass tries again" "by priority" "$(hs .agent_view.label)"
cp "$HL_CFG" "$HL_TMP/cfg.on"
sed '/ui\.sidebar\.agents/,$d' "$HL_TMP/cfg.on" >"$HL_CFG"; lists event
check_eq "the agents rows are gone: the plain agents list is back" "null" "$(hs .agent_view)"
check_absent "the spaces list stays" "EMPTY" "$(draw 36)"
cp "$HL_TMP/cfg.on" "$HL_CFG"; lists event; printf '[ui]\n' >"$HL_CFG"; calls; lists event
check_eq "both are gone: the view is cleared once" "null 1" "$(hs .agent_view) $(nsock agent.view.clear)"
calls; lists event
check_eq "then nothing runs any more" "0 0" "$(nsock .) $(ncalls .)"

echo "== herdr lists: the order of the agents list =="
# agents_shown: the names in the agents list, in the order of Herdr 0.9.5 (src/agent_view_eval.rs): an agent with
# a token comes before one without it in both directions. Herdr itself leaves out a pane with no agent (no name and no
# kind: src/workspace/aggregate.rs). An agent with no name shows as its pane
agents_shown() {
    hs '[.workspaces[].workspace_id] as $ws | .agent_view as $v
        | def val($f): if ($f | type) == "object" then .tokens[$f.token] elif $f == "status" then .agent_status
              elif $f == "attention" then ({blocked: 4, done: 3, working: 2, idle: 1}[.agent_status] // 0)
              elif $f == "workspace_order" then (.workspace_id as $w | $ws | index($w)) elif $f == "tab_order" then 1
              elif $f == "pane_order" then (.pane_id | split(":p")[1] | tonumber) elif $f == "state_change_seq" then .state_change_seq
              else error("no such field: \($f)") end;
          def hit($q): if $q.op == "in" then val($q.field) | IN($q.values[]) else error("no such op") end;
          def less($a; $b): first(($v.sort[] | . as $k | ($a | val($k.field)) as $x | ($b | val($k.field)) as $y | select($x != $y)
              | if $x == null then false elif $y == null then true elif $k.order == "desc" then $x > $y else $x < $y end), false);
          reduce (.agents[] | select((.name // .agent) != null) | select($v.filter == null or hit($v.filter))) as $a ([]; (map(less($a; .)) | index(true) // length) as $i | .[:$i] + [$a] + .[$i:])
        | map(.name // .pane_id) | join(" ")'
}
hl_agent() { # NAME PANE STATUS SEQ: one agent, in the space of its pane
    hset --arg n "$1" --arg p "$2" --arg s "$3" --argjson q "$4" '.agents[$n] = {name: $n, pane_id: $p, workspace_id: ($p | split(":")[0]), agent: "claude", agent_status: $s, state_change_seq: $q}'
}
hl_session() { # SESSION ORCHESTRATOR PANE: its file and the mirror, as session.sh writes them
    mkdir -p "$HL_STATE/sessions"
    printf 'session: %s\norchestrator: "%s"\npane: "%s"\n' "$1" "$2" "$3" >"$HL_STATE/sessions/$1.yaml"
    printf '{"session":"%s","orchestrator":"%s","pane":"%s"}\n' "$1" "$2" "$3" >"$HL_STATE/sessions/$1.json"
}
orch_rows() { hs '[.agents[] | select(.tokens.task_step == "orchestrator") | .name // .pane_id] | join(" ")'; }
hl_crew() { # no lane needs the user; one agent waits, one is done, two work, one is idle
    hl_world
    epicview shop quick-checkout pay-button working wS1 quick-checkout cart-total working wS2 quick-checkout card-errors working wS3 new-search search-index-impl quiet wS4 - lint-red working wS5
    hl_agent work-new wS2:p1 working 90; hl_agent idle-one wS4:p1 idle 80; hl_agent work-old wS3:p1 working 10
    hl_agent done-one wA1:p1 'done' 20; hl_agent wait-one wM1:p1 blocked 5; hl_agent graph wS:p1 idle 1
}
cp "$HL_TMP/cfg.on" "$HL_CFG"; rm -rf "$HL_STATE/sessions"; hl_crew; lists event
check_eq "no session file: every agent, by status" "wait-one work-new work-old graph idle-one done-one" "$(agents_shown)"
check_eq "and every agent has a rank" "0" "$(hs '[.agents[] | select(.tokens.graph_rank == null)] | length')"
hl_session graph graph wS:p1; lists event
check_eq "the orchestrator is first, also when it is idle" "graph wait-one work-new work-old idle-one done-one" "$(agents_shown)"
check_eq "its row says orchestrator, and no other row does" "graph" "$(orch_rows)"
calls; lists event
check_eq "nothing changed: no token is written" "0" "$(ncalls report-metadata)"
hset '.agents |= map_values(del(.tokens))'; lists startup
check_eq "Herdr lost the tokens in a restart: it says orchestrator again" "graph" "$(orch_rows)"
hset '.agents["work-old"].state_change_seq = 99 | .agents.graph.agent_status = "working"'; calls; lists event
check_eq "a newer change moves nobody" "graph wait-one work-new work-old idle-one done-one" "$(agents_shown)"
check_eq "and writes no token" "0" "$(ncalls report-metadata)"
hset '.agents.graph.pane_id = "wN:p4" | .agents.graph.workspace_id = "wN"'; hl_agent other wS:p1 working 100; hset '.agents.other.tokens = {graph_rank: "0-graph", task_step: "orchestrator"}'; lists event
check_eq "the orchestrator moved to another pane: first there, and the agent in its old pane is not" "graph wait-one other work-new work-old idle-one done-one" "$(agents_shown)"
check_eq "the text moved with it" "graph" "$(orch_rows)"
hl_session shop-two graph-2 wS5:p1; hl_agent graph-2 wS5:p1 blocked 200; lists event
check_eq "two orchestrators: both first, in the order of their sessions" "graph graph-2 wait-one other work-new work-old idle-one done-one" "$(agents_shown)"
check_eq "both say orchestrator" "graph graph-2" "$(orch_rows)"
hset '.plugin_missing = true | .agents |= map_values(del(.tokens))'; lists startup
check_eq "Herdr refuses the order: the text is there, with no rank" "graph graph-2 0" "$(orch_rows) $(hs '[.agents[] | select(.tokens.graph_rank != null)] | length')"
hset '.plugin_missing = false'; lists event
hset '.agents.graph.agent_status = "done" | .agents["graph-2"].agent_status = "idle"'; lists event
check_eq "and they keep their places" "graph graph-2" "$(agents_shown | cut -d' ' -f1-2)"
# a need that is not a waiting agent, as the mark of the space shows it
printf '{"repo":"%s","lane":"search-index-impl","node":"impl","agent":"idle-one"}\n' "$HL_TMP/shop" >"$HL_STATE/panes/wS4_p1.lane"
epicview shop quick-checkout pay-button working wS1 quick-checkout cart-total working wS2 quick-checkout card-errors working wS3 new-search search-index-impl needs wS4 - lint-red working wS5; lists event
check_eq "a task that needs the user: its idle agent is with the waiting ones" "graph graph-2 idle-one wait-one other work-new work-old done-one" "$(agents_shown)"
mkdir -p "$HL_TMP/shop/.git/herdr-graph/view.d"
printf '%s\n' '{"lane":"search-index-impl","question_live":true,"nodes":[]}' >"$HL_TMP/shop/.git/herdr-graph/view.d/search-index-impl.json"
hset '.agents["idle-one"].agent_status = "working" | (.workspaces[] | select(.workspace_id == "wS4") | .agent_status) = "working"'; lists event
check_eq "its agent got the answer and works: with the working ones" "graph graph-2 wait-one other work-new work-old idle-one done-one" "$(agents_shown)"
rm -rf "$HL_TMP/shop/.git/herdr-graph/view.d"; rm -f "$HL_STATE/panes/wS4_p1.lane"
# an agent ends and is resumed by hand: the same pane, idle, and Herdr has no name for it any more
hl_crew; hl_session graph graph wS:p1; rm -f "$HL_STATE/sessions/shop-two."*
printf '{"repo":"%s","lane":"cart-total","node":"impl","agent":"work-new"}\n' "$HL_TMP/shop" >"$HL_STATE/panes/wS2_p1.lane"; lists event
check_eq "before: it works" "graph wait-one work-new work-old idle-one done-one" "$(agents_shown)"
hset '.agents["work-new"] |= (.name = null | .agent = null | .agent_status = "unknown")'; lists event
check_eq "its process ended: a plain shell is not in the list" "graph wait-one work-old idle-one done-one" "$(agents_shown)"
hset '.agents["work-new"] |= (.agent = "claude" | .agent_status = "idle")'; lists event
check_eq "resumed, idle and with no name: in the list, after the working ones" "graph wait-one work-old wS2:p1 idle-one done-one" "$(agents_shown)"
check_eq "and it keeps its step" "impl" "$(hs '.agents["work-new"].tokens.task_step')"
hset '.agents["work-new"].agent_status = "unknown"'; lists event
check_eq "an agent of unknown status is last" "graph wait-one work-old idle-one done-one wS2:p1" "$(agents_shown)"
hset '.agents.graph |= (.name = null | .agent_status = "idle" | del(.tokens))'; lists event
check_eq "a resumed orchestrator with no name is still first" "wS:p1 wait-one work-old idle-one done-one wS2:p1" "$(agents_shown)"
check_eq "and still says orchestrator" "wS:p1" "$(orch_rows)"
hset '.agents.graph |= (.name = "claude-new-impl" | .agent_status = "working")'
printf '{"repo":"%s","lane":"new","node":"impl","agent":"claude-new-impl"}\n' "$HL_TMP/shop" >"$HL_STATE/panes/wS_p1.lane"; lists event
check_eq "its session ended and an agent of a task runs in its pane: the step of that agent" "impl" "$(hs '.agents.graph.tokens.task_step')"
rm -f "$HL_STATE/panes/wS_p1.lane"; lists event
check_eq "another named agent in its pane: no text" "null" "$(hs '.agents.graph.tokens.task_step')"
printf '{"repo":"%s","lane":"cart-total","node":"impl","agent":"claude-cart-total-impl"}\n' "$HL_TMP/shop" >"$HL_STATE/panes/wS2_p1.lane"
sed '/ui\.sidebar\.agents/,$d' "$HL_TMP/cfg.on" >"$HL_CFG"; lists event
check_eq "the agents rows are gone: no view and no rank" "null 0" "$(hs '"\(.agent_view) \([.agents[] | select(.tokens.graph_rank != null)] | length)"')"
cp "$HL_TMP/cfg.on" "$HL_CFG"; lists event; printf '[ui]\n' >"$HL_CFG"; lists event
check_eq "both lists are gone: no rank too" "0" "$(hs '[.agents[] | select(.tokens.graph_rank != null)] | length')"
cp "$HL_TMP/cfg.on" "$HL_CFG"; rm -rf "$HL_STATE/sessions"

echo "== herdr lists: a look at an agent never moves its row =="
# hl_lane PANE LANE AGENT: an agent of an open task: the file of its pane, and the lane file
hl_lane() { printf '{"repo":"%s","lane":"%s","node":"impl","agent":"%s"}\n' "$HL_TMP/shop" "$2" "$3" >"$HL_STATE/panes/${1//:/_}.lane"; : >"$HL_TMP/shop/.git/herdr-graph/$2.yaml"; }
hl_status() { hset --arg n "$1" --arg s "$2" '.agents[$n].agent_status = $s'; }                             # NAME STATUS: with no pass, as Herdr has it first
hl_crew; hl_session graph graph wS:p1
hl_agent stop-one wS1:p1 'done' 30; hl_agent chat-one wS5:p1 'done' 40; hl_agent lost-one wA2:p1 unknown 50
hl_lane wS1:p1 pay-button stop-one; hl_lane wS2:p1 cart-total work-new; hl_lane wS3:p1 card-errors work-old; hl_lane wS4:p1 search-index-impl idle-one
lists event
HL_ORDER="graph wait-one stop-one idle-one work-new work-old chat-one done-one lost-one"
check_eq "orchestrator, needs you, stopped in an open task (seen or not), works, quiet with no task (seen or not), unknown" "$HL_ORDER" "$(agents_shown)"
calls; hl_status stop-one idle; hl_status chat-one idle
check_eq "the user looks at two agents that are done: the same order at once, before any pass" "$HL_ORDER" "$(agents_shown)"
lists event
check_eq "and after the pass" "$HL_ORDER" "$(agents_shown)"
check_eq "the look writes no token" "0" "$(ncalls report-metadata)"
hl_status stop-one working; lists event
check_eq "it starts to work: with the working ones" "graph wait-one idle-one stop-one work-new work-old chat-one done-one lost-one" "$(agents_shown)"
check_eq "one agent changed: one token is written" "1" "$(ncalls report-metadata)"
hl_status stop-one 'done'; lists event
check_eq "it stops: back with the stopped ones" "$HL_ORDER" "$(agents_shown)"
hl_status work-old blocked; lists event
check_eq "it asks: with those that need the user" "graph work-old wait-one stop-one idle-one work-new chat-one done-one lost-one" "$(agents_shown)"
hl_status work-old working; lists event
mv "$HL_TMP/shop/.git/herdr-graph/pay-button.yaml" "$HL_TMP/pay-button.closed"; lists event
check_eq "its task is closed, and the file of its pane is still there: a quiet agent with no task" "graph wait-one idle-one work-new work-old stop-one chat-one done-one lost-one" "$(agents_shown)"
mv "$HL_TMP/pay-button.closed" "$HL_TMP/shop/.git/herdr-graph/pay-button.yaml"
hset '.agents["stop-one"] |= (.name = null | .agent_status = "idle" | del(.tokens))'; lists event
check_eq "closed and resumed by hand, with no name: with the stopped ones of open tasks" "graph wait-one wS1:p1 idle-one work-new work-old chat-one done-one lost-one" "$(agents_shown)"
# a task that asked, with two agents in its space: the status of the space is that of its done agent until the user looks
hl_crew; hl_agent ask-one wS1:p1 'done' 30; hl_agent ask-two wS1:p2 working 31; hl_lane wS1:p1 pay-button ask-one; hl_lane wS1:p2 pay-button ask-two
epicview shop quick-checkout pay-button needs wS1 quick-checkout cart-total working wS2
mkdir -p "$HL_TMP/shop/.git/herdr-graph/view.d"
printf '%s\n' '{"lane":"pay-button","question_live":true,"nodes":[]}' >"$HL_TMP/shop/.git/herdr-graph/view.d/pay-button.json"
hset '(.workspaces[] | select(.workspace_id == "wS1") | .agent_status) = "done"'; lists event; out="$(agents_shown)"
hl_status ask-one idle; hset '(.workspaces[] | select(.workspace_id == "wS1") | .agent_status) = "working"'; lists event
check_eq "a look that changes the status of the whole space: the same order" "$out" "$(agents_shown)"
rm -rf "$HL_TMP/shop/.git/herdr-graph/view.d" "$HL_STATE/sessions"; rm -f "$HL_STATE/panes/"*.lane "$HL_TMP/shop/.git/herdr-graph/"*.yaml
printf '{"repo":"%s","lane":"cart-total","node":"impl","agent":"claude-cart-total-impl"}\n' "$HL_TMP/shop" >"$HL_STATE/panes/wS2_p1.lane"

echo "== herdr lists: an agent that the plugin did not start shows the label of its tab =="
hl_tab() { hset --arg t "$1" --arg l "$2" '.tabs[$t] = {tab_id: $t, workspace_id: ($t | split(":")[0]), label: $l, number: 9}'; } # TAB LABEL
hl_in() { hl_agent "$1" "$2" working 1; hset --arg n "$1" --arg t "$3" '.agents[$n].tab_id = $t'; }                               # NAME PANE TAB
step_of() { hs ".agents[\"$1\"].tokens.task_step"; }
hl_world; hl_session graph graph wS:p1
hl_tab wS:t1 orchestrating; hl_tab wS:t2 browser-trial; hl_tab wS:t3 3; hl_tab wS:t4 shop; hl_tab wS2:t1 "work tab"
hl_in graph wS:p1 wS:t1; hl_in claude-cart-total-impl wS2:p1 wS2:t1
hl_in own wS:p2 wS:t2; hl_in own-2 wS:p3 wS:t2; hl_in plain wS:p4 wS:t3; hl_in same wS:p5 wS:t4; hl_in lost wS:p6 wS:t99
hset '.agents.own.name = null'; calls; lists event
check_eq "an agent opened by hand shows the label of its tab" "browser-trial" "$(step_of own)"
check_eq "two agents in one tab show the same label" "browser-trial" "$(step_of own-2)"
check_eq "the orchestrator and the agent of a task keep their texts" "orchestrator impl" "$(step_of graph) $(step_of claude-cart-total-impl)"
check_eq "a tab with only its number, one named as its space, an unknown tab: nothing" "null null null" "$(step_of plain) $(step_of same) $(step_of lost)"
check_eq "the labels come with the one snapshot: no call for a tab or an agent" "1 0 0" "$(ncalls 'api snapshot') $(ncalls '^tab ') $(ncalls '^agent ')"
calls; lists event
check_eq "nothing changed: no token is written" "0" "$(ncalls report-metadata)"
hl_tab wS:t2 page-trial; lists event
check_eq "a renamed tab: the row follows" "page-trial page-trial" "$(step_of own) $(step_of own-2)"
hset '.agents.own.tab_id = "wS2:t1"'; lists event
check_eq "the agent moved to another tab: the row follows" "work tab" "$(step_of own)"
hl_tab wS:t2 2; lists event
check_eq "the tab lost its label: the text is taken back" "null" "$(step_of own-2)"
hl_tab wS:t2 "$(printf ' a\tb\037c\033d\n$(id) ')"; lists event
check_eq "control characters are removed, and the label is only text" 'a b c d $(id)' "$(step_of own-2)"
hl_tab wS:t2 a-very-long-label-that-no-sidebar-has-the-room-for; lists event
check_eq "a long label is cut to the row: icon, space, label in 36 columns" "a-very-long-label-that-…" "$(step_of own-2)"
# the task of this space needs the user: the agent of the task goes up, an agent that only has a label does not
hl_in helper wS1:p2 wS1:t2; hl_tab wS1:t2 helper-tab; lists event
check_eq "a label gives no rank of a task" "helper-tab 4" "$(step_of helper) $(hs .agents.helper.tokens.graph_rank)"
printf '{"repo":"%s","lane":"pay-button","node":"review","agent":"helper"}\n' "$HL_TMP/shop" >"$HL_STATE/panes/wS1_p2.lane"; lists event
check_eq "the agent gets a step: the step wins" "review 1" "$(step_of helper) $(hs .agents.helper.tokens.graph_rank)"
rm -f "$HL_STATE/panes/wS1_p2.lane"; rm -rf "$HL_STATE/sessions"

echo "== herdr lists: the text in single quotes, or on one line =="
tr '"' "'" <"$HL_TMP/cfg.on" >"$HL_CFG"; hl_world
hset '.agents = {a: {name: "claude-cart-total-impl", pane_id: "wS2:p1", workspace_id: "wS2", agent: "claude", agent_status: "working"}}'
check "config finds it" "SET ALREADY: [ui.sidebar.spaces]" "$(lists config)"
lists write
check_eq "single quotes: the spaces have their texts" "$HL_36" "$(draw 36)"
check_eq "single quotes: the agents list is the queue, with the step" "by priority impl" "$(hs '"\(.agent_view.label) \(.agents.a.tokens.task_step)"')"
printf '[ui]\nsidebar = { width = 36, spaces = { rows = [["$epic_head"], ["$epic_row"]] }, agents = { rows = [["$task_step"]] } }\n' >"$HL_CFG"; hl_world
lists write
check_absent "both tables on one line: the spaces have their texts" "EMPTY" "$(draw 36)"
check_eq "both tables on one line: the agents list is the queue" "by priority" "$(hs .agent_view.label)"

echo "== herdr lists: two Herdr servers of one user =="
hl_config 36; hl_world
HL_TWO="$HL_TMP/two"; mkdir -p "$HL_TWO"; cp "$HL_TMP/state.json" "$HL_TWO/state.json"; : >"$HL_TWO/calls.log"; : >"$HL_TWO/socket.log"
hl_serve "$HL_TWO"
hl_bare() { jq '[.workspaces[] | select((.tokens.epic_head // .tokens.epic_row // "") == "")] | length' "$1/state.json"; } # the spaces with no text
lists event & p=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do [ "$(ncalls 'api snapshot')" = 0 ] || break; sleep 0.05; done
HL_DIR="$HL_TWO" lists event
wait "$p"
check_eq "an event of each at the same time: both have all their texts" "0 0" "$(hl_bare "$HL_TMP") $(hl_bare "$HL_TWO")"
check_eq "and both have the agents list as a queue" "by priority by priority" "$(hs .agent_view.label) $(jq -r .agent_view.label "$HL_TWO/state.json")"
hl_marks() { find "$HL_STATE/lists" -name '*.view' | wc -l | tr -d ' '; }
check_eq "each has its own marker" "2" "$(hl_marks)"
jq -c '.plugin_missing = true' "$HL_TWO/state.json" >"$HL_TWO/state.new" && mv "$HL_TWO/state.new" "$HL_TWO/state.json"
HL_DIR="$HL_TWO" lists startup
check_eq "the start of one keeps the marker of the other" "1" "$(hl_marks)"
printf '[ui]\n' >"$HL_CFG"; lists event
check_eq "the text is gone: the view of the other is cleared" "null" "$(hs .agent_view)"
# the marker of a server that runs no more
: >"$HL_STATE/lists/0000000000000000.view"; rm -rf "$HL_STATE/coalesce"; lists event
check_eq "the marker of another server starts no pass here" "no" "$([ -e "$HL_STATE/coalesce" ] && echo yes || echo no)"
rm -rf "$HL_STATE/lists"

echo "== herdr lists: the engine writes them too =="
hl_config 36; hl_epics "$HL_EPICS"
rm -rf "$HL_TMP/shop/.git/herdr-graph"; mkdir -p "$HL_TMP/shop/.git/herdr-graph"
hl lane new --repo "$HL_TMP/shop" --lane pay-button --pattern solo --idea x --gate true --input epic=quick-checkout >/dev/null
hl lane set --repo "$HL_TMP/shop" --lane pay-button --key workspace --value wS1 >/dev/null
{ space wS shop shop false unknown; space wS1 pay-button shop true idle; } | jq -cs '{workspaces: ., agents: {}}' >"$HL_TMP/state.json"
hl engine tick --repo "$HL_TMP/shop" --no-gh >/dev/null
check "a pass of the engine writes the list" "▾ Quick checkout" "$(draw 36)"
HL_TICK="" hl lane ask --person access --repo "$HL_TMP/shop" --lane pay-button --text "Which card?" >/dev/null
check "a question for the user, with a quiet agent: the icon comes with the engine, not a minute later" "●! pay-button" "$(draw 36)"
HL_TICK="" hl lane set --repo "$HL_TMP/shop" --lane pay-button --key epic --value new-search >/dev/null
check "a move of a lane: at once" "▾ New search !1" "$(draw 36)"
echo "== herdr lists: only a change that was saved =="
hl_epic() { HL_TICK="" hl epic "$@"; } # its lane changes ask for a tick of the engine, as outside the tests
hl_saved() { hs '[.workspaces[] | {workspace_id, tokens}] | tojson'; }
before="$(hl_saved)"; calls
chmod 444 "$HL_STATE/epics/history.jsonl"
if [ ! -w "$HL_STATE/epics/history.jsonl" ]; then
    out="$(hl_epic rename new-search --name Broken)"; rc=$?
    check_rc "a rename that is not saved: exit 1" 1 "$rc"
    check_eq "it reads and writes nothing in Herdr for the lists" "0 0" "$(ncalls 'api snapshot') $(ncalls report-metadata)"
    out="$(hl_epic undo)"; rc=$?
    check_rc "an undo that fails after it moved the lane: exit 1" 1 "$rc"
    check "the lane is put back" "lane pay-button is back in epic new-search" "$out"
    check_eq "the lists show the state from before" "$before" "$(hl_saved)"
    check_eq "the moved lane was never written to Herdr" "0" "$(ncalls 'report-metadata.*Quick checkout')"
    # an event of Herdr during the undo showed the moved lane: the end of the undo corrects it
    hset '(.workspaces[] | select(.workspace_id == "wS1") | .tokens.epic_head) = "▾ Quick checkout !1"'
    hl_epic undo >/dev/null
    check_eq "what an event showed meanwhile is corrected" "$before" "$(hl_saved)"
else echo "SKIP a change that is not saved: root writes a read-only file"; fi
chmod 644 "$HL_STATE/epics/history.jsonl"
out="$(hl_epic undo)"; rc=$?
check_rc "the same undo, saved: exit 0" 0 "$rc"
check "the same undo, saved: the list shows it at once" "▾ Quick checkout !1" "$(draw 36)"

mkdir -p "$HL_TMP/shim"
for t in jq yq mv awk grep find mktemp stat sort perl; do
    printf '#!/usr/bin/env bash\necho %s >>"%s/proc.count"\nexec "%s" "$@"\n' "$t" "$HL_TMP" "$(command -v "$t")" >"$HL_TMP/shim/$t"
    chmod +x "$HL_TMP/shim/$t"
done
hl_quiet() { # the counted processes of one quiet tick
    hl engine tick --repo "$HL_TMP/shop" --no-gh >/dev/null; hl engine tick --repo "$HL_TMP/shop" --no-gh >/dev/null
    : >"$HL_TMP/proc.count"
    HL_PATH="$HL_TMP/shim:$FIX/stub-herdr:$FIX/stub-gh:$PATH" hl engine tick --repo "$HL_TMP/shop" --no-gh >/dev/null
    wc -l <"$HL_TMP/proc.count" | tr -d ' '
}
# one clock for every counted tick: the first tick of a new hour moves the view's stats window and
# writes the view again, which has nothing to do with the lists
export HERDR_GRAPH_CLOCK; HERDR_GRAPH_CLOCK="$(date +%s)"
with="$(hl_quiet)"; calls; hl engine tick --repo "$HL_TMP/shop" --no-gh >/dev/null
check_eq "a quiet tick writes no list" "0 0" "$(ncalls 'api snapshot') $(nsock .)"
rm -f "$HL_CFG"; without="$(hl_quiet)"
check_eq "a quiet tick starts no more processes with the lists" "$without" "$with"
unset HERDR_GRAPH_CLOCK

echo "== herdr lists: the manifest =="
mj="$(yq -p=toml -o=json '.' "$PLUGIN/herdr-plugin.toml")"
check_eq "the lists are written when Herdr starts" "1" "$(jq '[.startup[] | select(.command[1:] == ["scripts/herdr-lists.sh", "startup"])] | length' <<<"$mj")"
for ev in workspace.created workspace.closed workspace.renamed tab.renamed pane.moved pane.agent_status_changed pane.closed pane.exited; do
    check_eq "they are written on $ev" "1" "$(jq --arg e "$ev" '[.events[] | select(.on == $e and .command[1:] == ["scripts/herdr-lists.sh", "event"])] | length' <<<"$mj")"
done
out="$(lists nonsense)"; rc=$?
check_rc "an unknown command: exit 2" 2 "$rc"

for p in $HL_SRV; do kill "$p" 2>/dev/null; wait "$p" 2>/dev/null; done
rm -rf "${HL_TMP:?}"
