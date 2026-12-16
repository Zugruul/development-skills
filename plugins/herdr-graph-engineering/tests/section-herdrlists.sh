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
hl_world; lists write
# an agent starts to wait: Herdr runs the hook
hset '(.workspaces[] | select(.workspace_id == "wS2") | .agent_status) = "blocked"'
t0="$(ms_now)"; HERDR_PLUGIN_EVENT_JSON='{"event":"pane_agent_status_changed","data":{"pane_id":"wS2:p1"}}' lists event
check "a task that waits: its icon" "●! cart-total" "$(draw 36)"
check "its epic counts it" "▾ Quick checkout !2" "$(draw 36)"
check "its repository counts it" " shop !2" "$(draw 36)"
took=$(($(ms_now) - t0))
check "a state change is in the list after at most 2 s ($took ms)" "yes" "$([ "$took" -le 2000 ] && echo yes || echo "no: $took ms")"
echo "     measured: state change $took ms"
hset --argjson s "$(space wS6 refund-flow shop true unknown)" '.workspaces += [$s]'
epicview shop quick-checkout pay-button needs wS1 quick-checkout cart-total working wS2 quick-checkout card-errors working wS3 new-search search-index-impl quiet wS4 - lint-red working wS5 quick-checkout refund-flow working ""
t0="$(ms_now)"; HERDR_PLUGIN_EVENT_JSON='{"event":"workspace_created"}' lists event; took=$(($(ms_now) - t0))
check "a new space is in the list after at most 2 s ($took ms)" "yes" "$([ "$took" -le 2000 ] && echo yes || echo "no: $took ms")"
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
check_eq "only who waits or works" '{"op":"in","field":"status","values":["blocked","working"]}' "$(hs '.agent_view.filter | tojson')"
check_eq "the waiting ones first, then the newest change" '["attention desc","state_change_seq desc"]' "$(hs '[.agent_view.sort[] | "\(.field) \(.order)"] | tojson')"
check_eq "its title" "needs you first" "$(hs .agent_view.label)"
check_eq "it belongs to the plugin, so it goes away with the plugin" "plugin:$(sed -n 's/^id = "\(.*\)"/\1/p' "$PLUGIN/herdr-plugin.toml" | head -1)" "$(hs .agent_view.source)"
check_eq "an agent of a task shows its step" "impl" "$(hs '.agents.a.tokens.task_step')"
check_eq "another agent has no step" "null" "$(hs '.agents.b.tokens.task_step')"
calls; lists event
check_eq "nothing changed: one request, which sets the same view" "1 1 0" "$(nsock .) $(nsock agent.view.set) $(ncalls report-metadata)"
hset 'del(.agent_view)'; lists event # Herdr drops the view when the plugin is disabled, and runs no startup on enable
check_eq "the plugin was disabled and enabled: the next event sets it again" "needs you first" "$(hs .agent_view.label)"
hset 'del(.agent_view)'; lists startup
check_eq "and again when Herdr starts" "needs you first" "$(hs .agent_view.label)"
hset '.plugin_missing = true | del(.agent_view)'; lists startup; rc=$?
check_rc "Herdr refuses it: exit 0" 0 "$rc"
hset '.plugin_missing = false'; lists event
check_eq "the next pass tries again" "needs you first" "$(hs .agent_view.label)"
cp "$HL_CFG" "$HL_TMP/cfg.on"
sed '/ui\.sidebar\.agents/,$d' "$HL_TMP/cfg.on" >"$HL_CFG"; lists event
check_eq "the agents rows are gone: the plain agents list is back" "null" "$(hs .agent_view)"
check_absent "the spaces list stays" "EMPTY" "$(draw 36)"
cp "$HL_TMP/cfg.on" "$HL_CFG"; lists event; printf '[ui]\n' >"$HL_CFG"; calls; lists event
check_eq "both are gone: the view is cleared once" "null 1" "$(hs .agent_view) $(nsock agent.view.clear)"
calls; lists event
check_eq "then nothing runs any more" "0 0" "$(nsock .) $(ncalls .)"

echo "== herdr lists: the text in single quotes, or on one line =="
tr '"' "'" <"$HL_TMP/cfg.on" >"$HL_CFG"; hl_world
hset '.agents = {a: {name: "claude-cart-total-impl", pane_id: "wS2:p1", workspace_id: "wS2", agent: "claude", agent_status: "working"}}'
check "config finds it" "SET ALREADY: [ui.sidebar.spaces]" "$(lists config)"
lists write
check_eq "single quotes: the spaces have their texts" "$HL_36" "$(draw 36)"
check_eq "single quotes: the agents list is the queue, with the step" "needs you first impl" "$(hs '"\(.agent_view.label) \(.agents.a.tokens.task_step)"')"
printf '[ui]\nsidebar = { width = 36, spaces = { rows = [["$epic_head"], ["$epic_row"]] }, agents = { rows = [["$task_step"]] } }\n' >"$HL_CFG"; hl_world
lists write
check_absent "both tables on one line: the spaces have their texts" "EMPTY" "$(draw 36)"
check_eq "both tables on one line: the agents list is the queue" "needs you first" "$(hs .agent_view.label)"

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
check_eq "and both have the agents list as a queue" "needs you first needs you first" "$(hs .agent_view.label) $(jq -r .agent_view.label "$HL_TWO/state.json")"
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
HL_TICK="" hl lane ask --repo "$HL_TMP/shop" --lane pay-button --text "Which card?" >/dev/null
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
with="$(hl_quiet)"; calls; hl engine tick --repo "$HL_TMP/shop" --no-gh >/dev/null
check_eq "a quiet tick writes no list" "0 0" "$(ncalls 'api snapshot') $(nsock .)"
rm -f "$HL_CFG"; without="$(hl_quiet)"
check_eq "a quiet tick starts no more processes with the lists" "$without" "$with"

echo "== herdr lists: the manifest =="
mj="$(yq -p=toml -o=json '.' "$PLUGIN/herdr-plugin.toml")"
check_eq "the lists are written when Herdr starts" "1" "$(jq '[.startup[] | select(.command[1:] == ["scripts/herdr-lists.sh", "startup"])] | length' <<<"$mj")"
for ev in workspace.created workspace.closed workspace.renamed pane.agent_status_changed pane.closed pane.exited; do
    check_eq "they are written on $ev" "1" "$(jq --arg e "$ev" '[.events[] | select(.on == $e and .command[1:] == ["scripts/herdr-lists.sh", "event"])] | length' <<<"$mj")"
done
out="$(lists nonsense)"; rc=$?
check_rc "an unknown command: exit 2" 2 "$rc"

for p in $HL_SRV; do kill "$p" 2>/dev/null; wait "$p" 2>/dev/null; done
rm -rf "${HL_TMP:?}"
