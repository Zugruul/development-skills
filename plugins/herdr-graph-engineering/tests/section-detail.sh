#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2015,SC2001  # single quotes: jq text and literal file content; "a && echo x || echo y"; sed over lines
# section-detail.sh -- sourced by run-tests.sh; do not run standalone.
# The panel's in-panel detail view: input rules, [detail] and [close], the graph, report and
# info tabs, sizes, pan and zoom, clickable files and links, "since last look" and the timer.
# Everything goes through the real input loop (--feed) against the stub herdr and the stub
# termaid. No live terminal, no network.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

D_TMP="$(mktemp -d)"
D_REPO="$D_TMP/repo"
git init -q -b main "$D_REPO" && git -C "$D_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p "$D_TMP/stub"
printf '{}' >"$D_TMP/state.json"
dg() { local s="$1"; shift; (cd "$D_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID -u VISUAL -u EDITOR PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$D_TMP" HERDR_ENV=1 NO_COLOR=1 HOME="$D_TMP/home" XDG_CONFIG_HOME="$D_TMP/config" XDG_STATE_HOME="$D_TMP/xdg" GRAPH_BROWSER="$D_TMP/browser" GRAPH_OPENER="$D_TMP/opener" TERMAID_STUB_DIR="$D_TMP/stub" bash "$PLUGIN/scripts/$s.sh" "$@"); }
# shellcheck disable=SC2016  # $1 belongs to the written script
for p in browser opener; do printf '#!/bin/sh\nprintf "%%s\\n" "$1" >>"%s/%s.log"\n' "$D_TMP" "$p" >"$D_TMP/$p" && chmod +x "$D_TMP/$p"; done
dclick() { printf '\033[<0;%s;%sM\033[<0;%s;%sm' "$1" "$2" "$1" "$2"; }

dg lane new --repo "$D_REPO" --lane aaa --pattern investigate --idea one >/dev/null 2>&1

echo "== detail: input rules =="
# Every case ends with a marker click on the interval button: it must still act.
D_ROWS="$(dg panel --frame --width 48 --height 20 | wc -l | tr -d ' ')"
D_IV="$(dg panel --buttons --width 48 --interval 5 --rows "$D_ROWS" | sed 's/^IV \([0-9]*\)-.*/\1/')"
dmark() { { printf '%b' "$1"; dclick "$D_IV" 20; } | dg panel --frame --width 48 --height 20 --interval 5 --feed; }
for seq in '\033\033' '\033+' '\033\033[B' '\033[1;5A' '\033[F' '\033OF' '\033x'; do
    check "after $seq the next click acts" "every 10s" "$(dmark "$seq")"
done
# ESC then a click: the click's own ESC is a kept byte, so the click still acts in the list
out="$({ printf '\033'; dclick "$D_IV" 20; } | dg panel --frame --width 48 --height 20 --interval 5 --feed)"
check "ESC then a click: both arrive, the list keeps the click" "every 10s" "$out"

echo "== detail: [detail] opens the view, [close] brings the list back =="
cat >"$D_TMP/big.yaml" <<'YAML'
when: x
nodes:
  plan: {human: "ok?"}
  impl: {human: "ok?", needs: [plan]}
  docs: {human: "ok?", needs: [plan]}
  tests: {human: "ok?", needs: [impl], retry: {to: impl, max: 3}}
  review: {human: "ok?", needs: [tests], when: pass, retry: {to: impl, max: 2, on: changes}}
  sec-audit: {human: "ok?", needs: [tests], when: pass}
  approve: {human: "ok?", needs: [docs, review, sec-audit]}
  post: {human: "ok?", needs: [approve], when: pass}
done: [report]
YAML
printf '%b' 'when: x\nnodes:\n  impl: {human: q}\n  tests: {human: q, needs: [impl]}\n  review: {human: q, needs: [tests]}\ndone: [report]\n' >"$D_TMP/small.yaml"
printf '%b' 'when: x\nnodes:\n  api: {human: q}\n  schema: {human: q}\n  client: {human: q, needs: [api]}\n  cli: {human: q, needs: [api, schema]}\ndone: [report]\n' >"$D_TMP/split.yaml"
for l in big sm split; do dg lane new --repo "$D_REPO" --lane "$l" --pattern-file "$D_TMP/$(case "$l" in sm) echo small ;; *) echo "$l" ;; esac).yaml" --idea "$l idea" >/dev/null 2>&1; done
dnode() { dg lane node --repo "$D_REPO" --lane "$1" --node "$2" --status "$3" ${4:+--result "$4"} >/dev/null 2>&1; }
dnode big plan "done" pass
dnode big docs running
dnode sm impl "done" pass
dnode sm tests running

# the display index of a lane, in the list's order
didx() { dg status --json | jq -r --arg l "$1" '[("needs", "planning", "working", "reviewing", "landable", "paused", "done") as $s | .[] | select(.section == $s)] | map(.lane) | index($l)'; }
BIG="$(didx big)" SMALL="$(didx sm)" SPLIT="$(didx split)"
check "the sample lanes are in the list" "numbers" "$(case "$BIG$SMALL$SPLIT" in *null* | "") echo missing ;; *) echo numbers ;; esac)"
# the click on a lane's [detail] (WIDTH HEIGHT INDEX), as SGR bytes
dbutton() {
    local m row col
    m="$(dg panel --frame --width "$1" --height "$2" --selected "$3" --rowmap | grep -E "^[0-9]+ $3h@.*detail=" | head -1)"
    row="${m%% *}" col="${m#*detail=}" col="${col%%-*}"
    dclick "$col" "$row"
}
# dview WIDTH HEIGHT INDEX [INPUT...]: open the lane's detail view, then the input (printf %b)
dview() {
    local w="$1" h="$2" i="$3" open x
    shift 3
    open="$(dbutton "$w" "$h" "$i")"
    { printf '%s' "$open"; for x in "$@"; do printf '%b' "$x"; done; } | dg panel --frame --width "$w" --height "$h" --selected "$i" --interval 5 --feed
}
# the click on a text of a frame, as printf %b input: dat FRAME TEXT [nth line match]
dat() {
    local line row col
    row="$(grep -nF -- "$2" <<<"$1" | sed -n "${3:-1}p" | cut -d: -f1)"
    [ -n "$row" ] || { printf 'MISSING %s' "$2"; return 1; }
    line="$(sed -n "${row}p" <<<"$1")"
    col="$(jq -Rr --arg t "$2" 'split($t)[0] | length + 2' <<<"$line")"
    printf '\\033[<0;%s;%sM\\033[<0;%s;%sm' "$col" "$row" "$col" "$row"
}
dwidest() { jq -Rn '[inputs | length] | max' <<<"$1"; }
drow() { sed -n "$2p" <<<"$1"; } # frame, row

out="$(dview 48 18 "$BIG")"
check "the title: lane, type and section, [close] at the right end" "1" "$(drow "$out" 1 | grep -cE '^ big · custom · PLANNING +\[close\]$')"
check "[close] ends one column short of the edge" "47" "$(drow "$out" 1 | jq -Rr length)"
check "the tabs, the graph active" " ‹graph› [goals] [report] [info]" "$(drow "$out" 2)"
check "a rule under the tabs" "───" "$(drow "$out" 3)"
check "the view is exactly as high as the pane" "18" "$(wc -l <<<"$out" | tr -d ' ')"
check "the footer keeps the interval and refresh buttons" "[◷ 5s] [↻]" "$(tail -1 <<<"$out")"
check_absent "no popup opens" "plugin pane open" "$(cat "$D_TMP/calls.log")"
# a goal line's age moves between the two frames
dstill() { grep -v updated | sed -E '/◎/s/ · [0-9]+[smhd]/ · Ns/'; }
before="$(dg panel --frame --width 48 --height 18 --selected "$BIG" | dstill)"
close="$(dat "$out" "[close]")"
out="$(dview 48 18 "$BIG" "$close" | dstill)"
check "[close] brings back the list with the same selection" "same" "$([ "$out" = "$before" ] && echo same || diff <(echo "$before") <(echo "$out"))"
check "[detail] opens at 30 columns, with the short tab names" "‹grf›" "$(dview 30 18 "$BIG")"
for w in 40 48; do
    check "[detail] opens at $w columns" "‹graph›" "$(dview "$w" 18 "$BIG")"
done
# a fold and the scroll survive the view
srow="$(dg panel --frame --width 48 --height 60 --rowmap | grep -E "^[0-9]+ ${SMALL}h" | cut -d' ' -f1)"
folded="$({ dclick 2 "$srow"; } | dg panel --frame --width 48 --height 60 --feed | grep -v updated)"
check "the fixture folds a lane" "▸ sm" "$folded"
m="$({ dclick 2 "$srow"; printf '\033[<65;5;5M'; } | dg panel --frame --width 48 --height 12 --feed --rowmap | grep -E 'h@detail=' | head -1)"
if [ -n "$m" ]; then
    row="${m%% *}" col="${m#*detail=}" col="${col%%-*}"
    scrolled="$({ dclick 2 "$srow"; printf '\033[<65;5;5M'; } | dg panel --frame --width 48 --height 12 --feed | grep -v updated)"
    again="$({ dclick 2 "$srow"; printf '\033[<65;5;5M'; dclick "$col" "$row"; printf '%b' "$(dat "$(dview 48 12 "$SMALL")" "[close]")"; } | dg panel --frame --width 48 --height 12 --feed | grep -v updated)"
    check "folds and scroll are as before after [close]" "same" "$([ "$again" = "$scrolled" ] && echo same || diff <(echo "$scrolled") <(echo "$again"))"
fi
dg session add --session graph --list needs --text "Approve it" >/dev/null 2>&1
check "an orchestrator entry has no [detail]" "o entries=1 detail=0" "$(m="$(dg panel --frame --width 60 --rowmap | grep -E '^[0-9]+ o')"; echo "o entries=$(grep -c done= <<<"$m") detail=$(grep -c detail= <<<"$m")")"
rm -rf "$D_TMP/xdg/herdr-graph/sessions"

echo "== detail: the graph tab, without a renderer =="
out="$(dview 48 18 "$BIG")"
check "the list: every node name, no pan needed" "8" "$(grep -cE '(plan|impl|docs|tests|review|sec-audit|approve|post)$' <<<"$(sed -n '4,11p' <<<"$out")")"
check "marks by state" "╰─│─⟳           docs" "$out"
check "the condition rows under the graph" " if pass: review, sec-audit, post" "$out"
check "the retry rows under the graph" " ↺ review→impl changes, max 2" "$out"
check "boxes off, and why" "boxes off: no termaid" "$out"
check_absent "no zoom buttons while boxes are off" "[+]" "$out"
out="$(dview 30 18 "$BIG")"
check "a narrow status uses the short form" "boxes off: no termaid" "$out"

echo "== detail: boxes =="
export GRAPH_MERMAID_BIN="$FIX/stub-termaid/termaid"
dreset() { : >"$D_TMP/stub/calls"; printf '%s' "${1:-}" >"$D_TMP/stub/mode"; }
dcalls() { grep -c -- '--format' "$D_TMP/stub/calls"; }
dreset
out="$(dview 48 18 "$SMALL")"
check "the first view is the boxes when they fit" "[✓ impl]  [⟳ tests]  [· review]" "$out"
check "and the status says so" "step 2/3: boxes" "$out"
check "zoom and fit buttons" "[−] [+] [fit]" "$out"
check "opening renders once" "renders=1" "renders=$(dcalls)"
dreset
out="$(dview 48 18 "$BIG")"
check "when they do not fit, the first view is the list" "step 1/3: list" "$out"
check "after one render" "renders=1" "renders=$(dcalls)"
dreset
# (by name: the lane's row is below an 18-row list, so there is no [detail] to click)
out="$(dg panel --frame --width 48 --height 18 --view split)"
check "a shape the boxes would draw wrong stays a list" "boxes off: lines would mislead" "$out"
check_absent "with no zoom buttons" "[fit]" "$out"
check "and no render" "renders=0" "renders=$(dcalls)"
check "short form" "boxes off: wrong lines" "$(dg panel --frame --width 30 --height 18 --view split)"
dreset exit1
check "a renderer error" "boxes off: render error" "$(dview 48 18 "$SMALL")"
dreset hang
check "a renderer that hangs" "boxes off: timed out" "$(dview 48 18 "$SMALL")"

echo "== detail: zoom, fit, pan and drag =="
dreset
list="$(dview 48 18 "$BIG")"
plus="$(dat "$list" "[+]")" minus="$(dat "$list" "[−]")" fit="$(dat "$list" "[fit]")"
out="$(dview 48 18 "$BIG" "$plus")"
check "[+] goes to the boxes" "step 2/3: boxes" "$out"
check "and centres on the node that needs a look, the running one" "⟳ docs" "$out"
check "[+] again: boxes with details" "step 3/3: details" "$(dview 48 18 "$BIG" "$plus" "$plus")"
check "details name the state" "running" "$(dview 48 18 "$BIG" "$plus" "$plus")"
check "step 3 is the last" "step 3/3" "$(dview 48 18 "$BIG" "$plus" "$plus" "$plus")"
check "[−] steps back to the list" "step 1/3: list" "$(dview 48 18 "$BIG" "$plus" "$minus" "$minus")"
check "the + key" "step 2/3" "$(dview 48 18 "$BIG" '+')"
check "the = key" "step 2/3" "$(dview 48 18 "$BIG" '=')"
check "the - key" "step 1/3" "$(dview 48 18 "$BIG" '+-')"
check "the wheel up zooms in" "step 2/3" "$(dview 48 18 "$BIG" '\033[<64;5;5M')"
check "the wheel down zooms out" "step 1/3" "$(dview 48 18 "$BIG" '+' '\033[<65;5;5M')"
dreset
out="$(dview 200 18 "$BIG" '0')"
check "fit: the largest step that fits" "step 3/3" "$out"
check "with at most two renders after the first" "1" "$([ "$(dcalls)" -le 3 ] && echo 1 || echo 0)"
check "[fit] where no boxes fit gives the list" "step 1/3" "$(dview 48 18 "$BIG" '+' "$fit")"
# pan: the first box row of the 8-node boxes
LT='\033[D' RT='\033[C' DN='\033[B' UP='\033[A'
dreset
left="$(dview 48 18 "$BIG" '+' "$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT")"
check "left stops at the first column" " [✓ plan]  [" "$(drow "$left" 4)"
one="$(dview 48 18 "$BIG" '+' "$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT$LT" "$RT")"
check "right moves 4 columns" "$(drow "$left" 4 | jq -Rr '.[5:30]')" "$(drow "$one" 4 | jq -Rr '.[1:26]')"
check "the rows under the graph never move sideways" " if pass: review, sec-audit, post" "$one"
many="$(printf "$RT%.0s" $(seq 1 60))"
right="$(dview 48 18 "$BIG" '+' "$many")"
check "right stops where the last column shows" "· post]" "$(drow "$right" 4)"
check "one more changes nothing" "same" "$([ "$(grep -v updated <<<"$right")" = "$(dview 48 18 "$BIG" '+' "$many$RT" | grep -v updated)" ] && echo same || echo moved)"
drag="$(dview 48 18 "$BIG" '+' "$(printf "$LT%.0s" $(seq 1 30))" '\033[<0;30;4M\033[<32;26;4M\033[<0;26;4m')"
check "a drag pans with the pointer" "$(drow "$one" 4)" "$(drow "$drag" 4)"
again="$(dview 48 18 "$BIG" '+' "$(printf "$LT%.0s" $(seq 1 30))" '\033[<0;30;4M\033[<32;26;4M\033[<0;26;4m\033[<32;2;4M')"
check "after the release a move does nothing" "$(drow "$drag" 4)" "$(drow "$again" 4)"
check "pan renders nothing" "renders=1" "$(dreset; dview 48 18 "$BIG" '+' "$RT$RT$LT$DN$UP" >/dev/null; echo "renders=$(dcalls)")"
vert="$(dview 48 10 "$BIG" "$DN")"
check "down scrolls the list 2 rows" "╰─│─⟳           docs" "$(drow "$vert" 4)"

dreset
panned="$(dview 48 18 "$BIG" '+' "$many")"
tabs="$(dat "$panned" "[info]")" back="$(dat "$panned" "[graph]" 2>/dev/null || dat "$panned" "‹graph›")"
check "a visit to another tab keeps the graph's step and position" "$(drow "$panned" 4)" "$(drow "$(dview 48 18 "$BIG" '+' "$many" "$tabs" "$back")" 4)"

echo "== detail: lane strings in the title are cleaned =="
printf 'lane: rtl\npattern: "a\\u202eb\\u200bc"\npattern_from: user\nstatus: open\nrepo: repo\nidea: i\ngraph:\n  one: {human: q}\nnodes:\n  one: {status: waiting, retries: 0}\nhistory: []\n' >"$D_REPO/.git/herdr-graph/rtl.yaml"
# the panel reads view.json as it is: the loop's tick (here status.sh) brings in a change made by hand
dg status --json --repo "$D_REPO" >/dev/null
check "no direction or zero-width character in the title" " rtl · custom: abc · WORKING" "$(drow "$(dg panel --frame --width 60 --height 18 --view rtl)" 1)"
rm "$D_REPO/.git/herdr-graph/rtl.yaml"

echo "== detail: the view names a section as the list does =="
# a finished lane whose definition ends with the merge (not a report): LANDABLE
sed 's/^done: \[report\]$/done: [draft-pr]/' "$D_TMP/small.yaml" >"$D_TMP/small-pr.yaml"
dg lane new --repo "$D_REPO" --lane waits --pattern-file "$D_TMP/small-pr.yaml" --idea "waits idea" >/dev/null 2>&1
for n in impl tests review; do dnode waits "$n" "done" pass; done
dg lane node --repo "$D_REPO" --lane waits --node review --status "done" --result pass --ref "https://github.com/o/r/pull/7" >/dev/null 2>&1
check "the list files the lane under LANDABLE" "LANDABLE (1)" "$(dg panel --frame --width 60)"
out="$(dg panel --frame --width 60 --height 24 --view waits)"
check "the title uses the list's name" " waits · custom · LANDABLE" "$(drow "$out" 1)"
check "the info tab too" "· LANDABLE" "$(printf '%b' "$(dat "$out" "[info]")" | dg panel --frame --width 60 --height 24 --view waits --feed | grep -F 'status')"
rm "$D_REPO/.git/herdr-graph/waits.yaml"

echo "== detail: every row fits, at every size =="
for w in 28 30 40 48; do
    for h in 10 18; do
        for i in big sm split; do
            out="$(dg panel --frame --width "$w" --height "$h" --view "$i")"
            check "${w}x$h lane $i: $h rows, none wider than the pane" "$h fits" "$(wc -l <<<"$out" | tr -d ' ') $([ "$(dwidest "$out")" -le "$w" ] && echo fits || echo "wide $(dwidest "$out")")"
        done
    done
done
check "28 columns: the zoom, interval and refresh buttons share the last row" "[−] [+] [fit]   [◷ 5s] [↻]" "$(dg panel --frame --width 28 --height 18 --view sm | tail -1)"
check "28 columns: the title is cut, [close] stays" "[close]" "$(drow "$(dg panel --frame --width 28 --height 18 --view big)" 1)"
open48="$(dbutton 48 9 "$BIG")"
out="$(printf '%s' "$open48" | dg panel --frame --width 48 --height 9 --selected "$BIG" --feed)"
check "9 rows: too short, one row" "pane too short for detail [close]" "$out"
check "nothing else" "[1]" "[$(grep -c . <<<"$out")]"
check "9 rows, narrow: the short form" "too short [close]" "$(dg panel --frame --width 30 --height 9 --view big)"
col="$(jq -Rr 'split("[close]")[0] | length + 1' <<<"$out")"
out="$({ printf '%s' "$open48"; dclick "$col" 1; } | dg panel --frame --width 48 --height 9 --selected "$BIG" --feed)"
check "its [close] works: the list is back, the lane selected" "big  custom ◂" "$out"
check_absent "and the view is gone" "too short" "$out"

echo "== detail: colour =="
out="$(cd "$D_REPO" && printf '%s' "$(dbutton 48 18 "$SMALL")" | env -u NO_COLOR PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$D_TMP" XDG_CONFIG_HOME="$D_TMP/config" XDG_STATE_HOME="$D_TMP/xdg" TERMAID_STUB_DIR="$D_TMP/stub" bash "$PLUGIN/scripts/panel.sh" --frame --width 48 --height 18 --selected "$SMALL" --feed)"
check "a done box is green" $'\033[38;2;63;185;80m[' "$out"
check "a running box is amber" $'\033[38;2;210;153;34m[' "$out"
check_absent "NO_COLOR: no escape codes in the view" $'\033' "$(dview 48 18 "$SMALL")"

echo "== detail: input in the view =="
out="$(dview 48 18 "$BIG" '\033\033')"
check "Esc closes the view" "WORKING" "$out"
out="$(dview 48 18 "$BIG" '\033[1;5A' '\033[F')"
check "an ignored sequence leaves no rest that acts as a key" "step 1/3" "$(dview 200 18 "$BIG" '-' '\033[1;5A' '\033[F' '\033[0;0Z')"
check "and the view stays open" "‹graph›" "$out"
# a click right after the Esc that closed the view was aimed at the view: it is dropped
D18="$(dg panel --buttons --width 48 --interval 5 --rows 18 | sed 's/^IV \([0-9]*\)-.*/\1/')"
mk="$(printf '\\033[<0;%s;18M' "$D18")"
check "Esc, then a click: the view closes, the click is dropped, the next one acts" "every 10s" "$(dview 48 18 "$BIG" '\033' "$mk" "$mk")"
check "Esc + arrow: the arrow arrives in the list" "every 10s" "$(dview 48 18 "$BIG" '\033\033[B' "$mk")"
check "Esc then +: the + is not lost and does nothing in the list" "every 10s" "$(dview 48 18 "$BIG" '\033+' "$mk")"
check "Enter and letters do nothing in the view" "‹graph›" "$(dview 48 18 "$BIG" '\nqxr ')"
check "the interval button works in the view" "[◷ 10s]" "$(dview 48 18 "$BIG" "$(dat "$list" "[↻]" | sed 's/;/;/')" "$(dat "$list" "[◷ 5s]")")"

echo "== detail: the renderer's cache =="
mkdir -p "$D_TMP/tmpdir"
dreset
TMPDIR="$D_TMP/tmpdir" dview 48 18 "$SMALL" '+' >/dev/null
check "the panel removes its render cache when it ends" "left=0 rendered" "left=$(find "$D_TMP/tmpdir" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ') $([ "$(dcalls)" -ge 1 ] && echo rendered)"

echo "== detail: mouse mode =="
export GRAPH_PANEL_TTY="$D_TMP/tty"
dgtty() { dview 48 18 "$BIG" "$@" >/dev/null; od -An -c "$D_TMP/tty" | tr -d ' \n'; }
: >"$D_TMP/tty"
check "open turns on drag reports" '033[?1002h' "$(dgtty)"
: >"$D_TMP/tty"
check "close turns them off and keeps click reports" '033[?1002l033[?1000h' "$(dgtty "$close")"
unset GRAPH_PANEL_TTY
check "the panel's exit turns drag reports off" '?1002l' "$(grep -A1 '^restore()' "$PLUGIN/scripts/panel.sh")"

echo "== detail: since last look, refresh and the timer =="
iaaa="$(didx big)"
SEEN='{"aaa":"working","big":"working","sm":"working","split":"working"}'
open="$(dbutton 48 30 "$iaaa")"
frame_open="$(dview 48 30 "$iaaa")"
out="$({ printf '%s' "$open"; sleep 1; dg lane ask --repo "$D_REPO" --lane aaa --node investigate --text "Which one?" >/dev/null 2>&1; printf '\033[99~'; printf '%b' "$(dat "$frame_open" "[info]")" "$(dat "$frame_open" "[graph]" 2>/dev/null || true)" "$(dat "$frame_open" "[close]")"; } |
    dg panel --frame --width 48 --height 30 --selected "$iaaa" --seen "$SEEN" --feed)"
check "clicks in the view, [close] too, never mark the list as seen" "Since last look: aaa → needs you" "$out"
# the answer moves aaa out of NEEDS YOU, so the lanes below keep their rows in the 18-row list
dg lane answer --repo "$D_REPO" --lane aaa --text "that one" >/dev/null 2>&1
BIG="$(didx big)" SMALL="$(didx sm)" SPLIT="$(didx split)"
dreset
open="$(dbutton 48 18 "$SMALL")"
out="$({ printf '%s' "$open"; sleep 1; dnode sm tests "done" pass; printf '\033[99~'; } | dg panel --frame --width 48 --height 18 --selected "$SMALL" --feed)"
check "a refresh draws the new state" "[✓ tests]" "$out"
check "one render for the state change" "renders=2" "renders=$(dcalls)"
: >"$D_TMP/calls.log"
{ printf '%s' "$open"; sleep 2; printf '\033[B'; printf '\033[B'; } | dg panel --frame --width 48 --height 18 --selected "$SMALL" --interval 1 --feed >/dev/null
# each refresh reads view.json (status.sh --cached), which asks Herdr for the repositories once
check "events do not stop the automatic refresh: it reads again while they arrive" "again" "$([ "$(grep -c 'workspace list' "$D_TMP/calls.log")" -ge 2 ] && echo again || echo no)"
out="$({ printf '%s' "$open"; sleep 1; lane_closed_file "$D_REPO" sm; dg status --json --repo "$D_REPO" >/dev/null; printf '\033[99~'; } | dg panel --frame --width 48 --height 18 --selected "$SMALL" --feed)"
check "a lane that closed stays open in the view" "sm · custom · CLOSED" "$out"
dg lane restore --repo "$D_REPO" --lane sm >/dev/null 2>&1
SMALL="$(didx sm)"
open="$(dbutton 48 18 "$SMALL")"
out="$({ printf '%s' "$open"; sleep 1; rm "$D_REPO/.git/herdr-graph/sm.yaml"; dg status --json --repo "$D_REPO" >/dev/null; printf '\033[99~'; } | dg panel --frame --width 48 --height 18 --selected "$SMALL" --feed)"
check "a lane that is gone closes the view and says so" "lane sm is gone" "$out"
check "back on the list" "▾ aaa  investigate" "$out"

echo "== detail: the report tab =="
mkdir -p "$D_REPO/docs" "$D_REPO/src"
printf 'x\n' >"$D_REPO/src/main.sh"
printf 'x\n' >"$D_REPO/docs/other.md"
printf 'x\n' >"$D_REPO/docs/sibling.md"
printf 'x\n' >"$D_REPO/README.md"
printf 'x\n' >"$D_REPO/tool.command"
cat >"$D_REPO/docs/report.md" <<'MD'
---
title: hidden front matter
---
<!-- a hidden comment -->
# The report

The **intro** has `code words` and a line that is long enough to wrap in a narrow pane.

## First section

- a list item that is also long enough to wrap onto a second row of the pane
1. a numbered item

> a quoted line

| Option | Memory | A note on the choice |
|---|---|---|
| Stream | 40 MB | uses little memory |

```sh
line one of the code, which is much too long to fit in any pane of this test run
l2
l3
l4
l5
l6
l7
l8
l9
l10
```

```mermaid
flowchart LR
  a --> b
```

## Second section

SECRET-BODY is not part of the summary.

### A subsection

## Third section
MD
printf 'plan text\n' >"$D_TMP/plan.txt"
touch -t 202601010000 "$D_TMP/plan.txt"
for l in rep none odd; do dg lane new --repo "$D_REPO" --lane "$l" --pattern-file "$D_TMP/small.yaml" --idea "$l idea" >/dev/null 2>&1; done
dg lane node --repo "$D_REPO" --lane rep --node impl --status "done" --result pass --ref docs/report.md >/dev/null
dg lane node --repo "$D_REPO" --lane rep --node tests --status running --output "$D_TMP/plan.txt" --ref https://github.com/o/r/pull/5 >/dev/null
dg lane node --repo "$D_REPO" --lane rep --node review --status waiting --ref docs/gone.md >/dev/null
# rview LANE WIDTH HEIGHT TAB [INPUT...]: the lane's view with TAB open
rview() {
    local l="$1" w="$2" h="$3" tab="$4" f x
    shift 4
    f="$(dg panel --frame --width "$w" --height "$h" --view "$l")"
    local name="$tab"
    # below 32 columns the tabs have short names
    if [ "$w" -lt 32 ]; then case "$tab" in report) name=rpt ;; info) name=inf ;; esac; fi
    f="$(dat "$f" "[$name]")"
    { printf '%b' "$f"; for x in "$@"; do printf '%b' "$x"; done; } | dg panel --frame --width "$w" --height "$h" --view "$l" --feed
}
# rclick LANE WIDTH HEIGHT TAB TEXT [nth]: click TEXT in that tab
rclick() {
    local l="$1" w="$2" h="$3" tab="$4" f
    f="$(rview "$l" "$w" "$h" "$tab")"
    rview "$l" "$w" "$h" "$tab" "$(dat "$f" "$5" "${6:-1}")"
}
out="$(rview rep 48 60 report)"
check "the report tab is open" "‹report›" "$out"
check "the newest file first, with its node and the count" " impl: docs/report.md (1/3)" "$out"
check "buttons for the next file and to open it" "[next 2/3] [open]" "$out"
check_absent "front matter is skipped" "hidden front matter" "$out"
check_absent "comments are skipped" "hidden comment" "$out"
check "headings without #" " The report" "$out"
check "bold and backticks are removed" " The intro has code words and a line" "$out"
check "the first section" " First section" "$out"
check "a list keeps its marker and indents the rows that wrap" "1" "$(grep -A1 '^ • a list item' <<<"$out" | tail -1 | grep -c '^   [^ ]')"
check "a numbered item" " 1. a numbered item" "$out"
check "a quote" " │ a quoted line" "$out"
check "a table that fits keeps its columns" " Stream  40 MB   uses little memory" "$out"
check "code is cut, not wrapped" "…" "$(grep 'line one of the code' <<<"$out")"
check "at most 8 lines of code" "… 2 more code lines" "$out"
check_absent "the ninth is gone" " l9" "$out"
check "a Mermaid block is not drawn" "[mermaid block, 2 lines: not drawn]" "$out"
check_absent "the summary ends before the second section" "SECRET-BODY" "$out"
check "then the other sections" " Other sections:" "$out"
check "with their headings" "   Second section" "$out"
check "subsections indented" "     A subsection" "$out"
check "a table that does not fit: one wrapped item for each row" "• Option: Stream · Memory:" "$(rview rep 30 70 report)"
out="$(rview rep 48 60 report "$(dat "$(rview rep 48 60 report)" "[next 2/3]")")"
check "[next] shows the next file, the older one" " tests: $D_TMP/plan.txt" "$(tr -d '\n' <<<"$out" | sed 's/  */ /g')"
check "its text" " plan text" "$out"
out="$(rview rep 48 60 report "$(dat "$(rview rep 48 60 report)" "[next 2/3]")" "$(dat "$out" "[next 3/3]")")"
check "a missing file comes last, and the view says it is gone" "The file is gone: docs/gone.md" "$out"
check "and offers no [open] for it" "no-open" "$(grep -qF '[open]' <<<"$out" && echo open || echo no-open)"
: >"$D_TMP/opener.log"
rclick rep 48 60 report "[open]" >/dev/null; sleep 0.3
check "[open] opens the file as a file click does" "$D_REPO/docs/report.md" "$(cat "$D_TMP/opener.log")"
check "a lane with no file says so" "No report or plan file yet." "$(rview none 48 20 report)"
for w in 28 30 40 48; do
    out="$(rview rep "$w" 18 report)"
    check "report at $w columns: every row fits" "18 fits" "$(wc -l <<<"$out" | tr -d ' ') $([ "$(dwidest "$out")" -le "$w" ] && echo fits || echo "wide $(dwidest "$out")")"
done
check "at 28 columns the footer takes two rows" "[next 2/3] [open]" "$(rview rep 28 18 report | tail -2 | head -1)"
top="$(rview rep 48 18 report)"
check "the status counts the rows" "rows 1-12 of " "$top"
check "down scrolls one row" "rows 2-13 of " "$(rview rep 48 18 report '\033[B')"
check "up comes back" "rows 1-12 of " "$(rview rep 48 18 report '\033[B\033[A\033[A')"
check "the wheel scrolls three rows" "rows 4-15 of " "$(rview rep 48 18 report '\033[<65;5;5M')"
{ printf '# Long\n\n'; for i in $(seq 1 60); do printf -- '- item %s\n' "$i"; done; } >"$D_REPO/docs/long.md"
dg lane node --repo "$D_REPO" --lane none --node impl --status "done" --ref docs/long.md >/dev/null
check "the summary stops at 40 rows" "more rows: [open]" "$(rview none 48 80 report)"

echo "== detail: a report file is not trusted =="
printf '# T\n\nred \033[31mtext\033[0m bell\a rtl\xe2\x80\xaeevil zero\xe2\x80\x8bwidth c1\xc2\x9bx wide \xe6\xbc\xa2\xf0\x9f\x98\x80 end\ttab\n' >"$D_REPO/docs/evil.md"
dg lane node --repo "$D_REPO" --lane odd --node impl --status "done" --ref docs/evil.md >/dev/null
out="$(rview odd 80 20 report)"
check "no control, direction or zero-width characters reach the terminal; wide ones become boxes" "red [31mtext[0m bell rtlevil zerowidth c1x wide □□ end tab" "$(tr -s ' ' <<<"$out")"
check "no escape byte at all" "[0]" "[$(grep -c "$(printf '\033')" <<<"$out")]"
ln -sf "$D_REPO/README.md" "$D_REPO/docs/link.md"
dg lane node --repo "$D_REPO" --lane odd --node impl --status "done" --ref docs/link.md >/dev/null
check "a symbolic link is not read" "Cannot show this file: not a regular file" "$(rview odd 80 20 report)"
check_absent "and offers no [open]" "[open]" "$(rview odd 80 20 report)"
# a file that becomes a link after [open] was drawn: the click checks again
printf 'plain\n' >"$D_REPO/docs/swap.md"
dg lane node --repo "$D_REPO" --lane odd --node impl --status "done" --ref docs/swap.md >/dev/null
f="$(rview odd 80 20 report)"
check "a regular file offers [open]" "[open]" "$f"
tab="$(dat "$(dg panel --frame --width 80 --height 20 --view odd)" "[report]")" press="$(dat "$f" "[open]")"
: >"$D_TMP/opener.log"; : >"$D_TMP/browser.log"
out="$({ printf '%b' "$tab"; sleep 3; ln -sf "$D_REPO/README.md" "$D_REPO/docs/swap.md"; printf '%b' "$press"; } | dg panel --frame --width 80 --height 20 --view odd --feed)"
sleep 0.3
check "[open] on a symbolic link runs no opener" "[]" "[$(cat "$D_TMP/opener.log" "$D_TMP/browser.log")]"
check "and says why" "not opened: not a regular file" "$out"
mkdir -p "$D_REPO/docs/dir.md"
dg lane node --repo "$D_REPO" --lane odd --node impl --status "done" --ref docs/dir.md >/dev/null
check "a directory is not read" "Cannot show this file: not a regular file" "$(rview odd 80 20 report)"
{ printf '# Big\n\n'; head -c 300000 /dev/zero | tr '\0' 'a' | fold -w 200; printf '\n## B\n\n## LAST-HEADING\n'; } >"$D_REPO/docs/big.md"
dg lane node --repo "$D_REPO" --lane odd --node impl --status "done" --ref docs/big.md >/dev/null
out="$(rview odd 80 70 report)"
check "only the first 256 KiB are read, and the view says so" "Only the first 256 KiB are shown." "$out"
check_absent "nothing after them" "LAST-HEADING" "$out"

echo "== detail: a report cannot block the panel =="
# jq, counted: one line in summaries for each build of a report summary
mkdir -p "$D_TMP/jqcount"
printf '#!/usr/bin/env bash\nfor a in "$@"; do case "$a" in *"def summary:"*) echo build >>"%s/summaries" ;; esac; done\nexec "%s" "$@"\n' "$D_TMP" "$(command -v jq)" >"$D_TMP/jqcount/jq"
chmod +x "$D_TMP/jqcount/jq"
dbuilds() { grep -c build "$D_TMP/summaries"; }
# the report tab of lane odd with file docs/NAME, then the input: out, took (seconds)
dslow() {
    local name="$1" start tab
    shift
    dg lane node --repo "$D_REPO" --lane odd --node impl --status "done" --ref "docs/$name" >/dev/null
    tab="$(dat "$(dg panel --frame --width 80 --height 20 --view odd)" "[report]")"
    : >"$D_TMP/summaries"
    start=$SECONDS
    out="$({ printf '%b' "$tab"; local x; for x in "$@"; do printf '%b' "$x"; done; } | PATH="$D_TMP/jqcount:$PATH" dg panel --frame --width 80 --height 20 --view odd --feed)"
    took=$((SECONDS - start))
}
dsoon() { [ "$took" -lt "$1" ] && echo soon || echo "took ${took}s"; }
head -c 50000 /dev/zero | tr '\0' '\n' >"$D_REPO/docs/empty.md"
dslow empty.md
check "50,000 empty lines: only the first lines are summed up, and the view says so" "Only the first 2000 lines are shown." "$out"
check "and the panel answers soon" "soon" "$(dsoon 20)"
# one line of 256 KiB of words: within the line limit, and far over the time limit
awk 'BEGIN { for (i = 0; i < 52000; i++) printf "word " }' >"$D_REPO/docs/slow.md"
dslow slow.md '\033[99~' '\033[99~'
check "a summary over the time limit gives a way to read the file" "The summary takes too long to build: [open] shows the file." "$out"
check "[open] is still offered" "[open]" "$(tail -1 <<<"$out")"
check "the panel answers soon" "soon" "$(dsoon 30)"
check "two refreshes do not build it again" "builds=1" "builds=$(dbuilds)"
dslow slow.md "$(dat "$out" "[close]")"
check "[close] acts after it" "[detail]" "$out"
printf '# Quick\n\nshort text\n' >"$D_REPO/docs/quick.md"
dslow quick.md '\033[99~' '\033[99~'
check "a quick summary is shown" "short text" "$out"
check "and is built again after each refresh, as the file may have changed" "builds=3" "builds=$(dbuilds)"

echo "== detail: every file path and link is clickable =="
cat >"$D_REPO/docs/report.md" <<'MD'
# Links

See `src/main.sh` and [the other doc](docs/other.md), PR https://github.com/o/r/pull/7.
Also README.md:12 and sibling.md (beside this report).
Not links: and/or e.g. Node.js /herdr:afk javascript:alert(1)
A [web page](https://example.com/page) and [bad](javascript:alert(1)) text.
Missing: docs/nothing-here.md
Danger: [run me](./tool.command)

```
cat src/main.sh
```
MD
clicked() { # log, TEXT [nth] -> what that click opened
    : >"$D_TMP/opener.log"; : >"$D_TMP/browser.log"
    rclick rep 60 40 report "$2" "${3:-1}" >"$D_TMP/clicked.out"
    sleep 0.3
    cat "$D_TMP/$1.log"
}
check "a path in backticks opens in your editor" "$D_REPO/src/main.sh" "$(clicked opener "src/main.sh")"
check "a Markdown link shows its text and opens its target" "$D_REPO/docs/other.md" "$(clicked opener "the other doc")"
check "and says what it opened" "opened docs/other.md" "$(cat "$D_TMP/clicked.out")"
check "a pull request link opens in the browser, without the full stop" "https://github.com/o/r/pull/7" "$(clicked browser "https://github.com/o/r/pull/7")"
check "exactly" "https://github.com/o/r/pull/7=" "$(cat "$D_TMP/browser.log")="
check "a bare file name, its line number left out" "$D_REPO/README.md" "$(clicked opener "README.md:12")"
check "a path the repository has not: the report's own folder" "$D_REPO/docs/sibling.md" "$(clicked opener "sibling.md")"
check "a Markdown link to a web page" "https://example.com/page" "$(clicked browser "web page")"
check "a path inside a code block" "$D_REPO/src/main.sh" "$(clicked opener "cat src/main.sh" 1 >/dev/null; : >"$D_TMP/opener.log"; f="$(rview rep 60 40 report)"; row="$(grep -n 'cat src/main.sh' <<<"$f" | cut -d: -f1)"; col="$(jq -Rr 'split("src/main.sh")[0] | length + 2' <<<"$(sed -n "${row}p" <<<"$f")")"; rview rep 60 40 report "$(printf '\\033[<0;%s;%sM' "$col" "$row")" >/dev/null; sleep 0.3; cat "$D_TMP/opener.log")"
for t in "and/or" "e.g." "Node.js" "/herdr:afk" "javascript:alert(1)" "bad"; do
    check "not a link: $t" "[]" "[$(clicked opener "$t")$(cat "$D_TMP/browser.log")]"
done
check "a path that does not exist says so" "no such file: " "$(clicked opener "docs/nothing-here.md" >/dev/null; cat "$D_TMP/clicked.out")"
check "a link from a file never starts a program or launcher" "[]" "[$(clicked opener "run me")]"
check "and says why" "not opened: a program or launcher" "$(cat "$D_TMP/clicked.out")"
# a long path wraps over rows; every row opens it
long="docs/a-very-long-folder-name/with-a-very-long-file-name-too.md"
mkdir -p "$D_REPO/${long%/*}" && printf 'x\n' >"$D_REPO/$long"
printf '# W\n\n%s\n' "$long" >"$D_REPO/docs/report.md"
f="$(rview rep 28 24 report)"
check "the long path takes more than one row" "wrapped" "$(grep -qF "$long" <<<"$f" && echo whole || echo wrapped)"
: >"$D_TMP/opener.log"
rview rep 28 24 report "$(dat "$f" "too.md")" >/dev/null; sleep 0.3
check "a click on its last row opens the whole path" "$D_REPO/$long" "$(cat "$D_TMP/opener.log")"
check "--rowmap names each link's columns, on every row of a wrapped one" "rows=3" "rows=$(printf '%b' "$(dat "$(dg panel --frame --width 28 --height 24 --view rep)" "[rpt]")" | dg panel --frame --width 28 --height 24 --view rep --feed --rowmap | grep -cE '^[0-9]+ V@ref\.1=[0-9]+-[0-9]+$')"

echo "== detail: a lane that waits to merge has the list's section name =="
dg lane new --repo "$D_REPO" --lane wtm --pattern-file "$D_TMP/small-pr.yaml" --idea w >/dev/null 2>&1
for n in impl tests review; do dg lane node --repo "$D_REPO" --lane wtm --node "$n" --status "done" --result pass >/dev/null 2>&1; done
dg lane set --repo "$D_REPO" --lane wtm --key pr --value https://github.com/o/r/pull/9 >/dev/null
check "the fixture waits to merge" "landable" "$(dg status --json | jq -r '.[] | select(.lane == "wtm") | .section')"
check "the title names it as the list does" "wtm · custom · LANDABLE" "$(drow "$(dg panel --frame --width 60 --height 18 --view wtm)" 1)"
check "so does the info tab" "open · LANDABLE" "$(rview wtm 70 40 info)"
lane_close_fixture dg "$D_REPO" wtm >/dev/null 2>&1

echo "== detail: the info tab =="
dg lane new --repo "$D_REPO" --lane inf --pattern-file "$D_TMP/big.yaml" --idea "$(printf 'ship the \033[31mexport; see docs/other.md \xe2\x80\xaenow')" --gate "npm test" >/dev/null 2>&1
dg lane set --repo "$D_REPO" --lane inf --key branch --value feat/inf >/dev/null
dg lane set --repo "$D_REPO" --lane inf --key owner --value graph >/dev/null
dg lane node --repo "$D_REPO" --lane inf --node tests --status failed --result fail >/dev/null
check "the fixture retries tests" "RETRY inf impl 1/3" "$(dg lane retry --repo "$D_REPO" --lane inf --node tests 2>&1)"
dg lane node --repo "$D_REPO" --lane inf --node plan --status "done" --result pass --ref docs/other.md >/dev/null
dg lane node --repo "$D_REPO" --lane inf --node impl --status running --ref https://github.com/o/r/pull/12 >/dev/null
for i in $(seq 1 12); do dg lane node --repo "$D_REPO" --lane inf --node docs --status running --note "step-$i" >/dev/null; done
dg lane ask --repo "$D_REPO" --lane inf --node impl --text "Stream or batch?" >/dev/null
dg lane facts --repo "$D_REPO" --lane inf --key pr --value '{"number":12,"state":"OPEN","isDraft":true,"reviewDecision":"","url":"https://github.com/o/r/pull/12"}' >/dev/null
out="$(rview inf 70 70 info)"
check "the info tab is open" "‹info›" "$out"
for want in "type    custom" "status  open · NEEDS YOU" "idea    ship the [31mexport; see docs/other.md now" "branch  feat/inf" "gate    npm test" "plan ✓  done pass  docs/other.md" "impl ?  blocked  retries 1  https://github.com/o/r/pull/12" "? Stream or batch?" "● #12 draft  https://github.com/o/r/pull/12" "history" "step-12"; do
    check "info: $want" "$want" "$(sed 's/^ //' <<<"$out")"
done
check_absent "info: only the last 10 history lines" "step-1 " "$(sed 's/$/ /' <<<"$out")"
check "info: lane strings are cleaned" "[0]" "[$(grep -c "$(printf '\033')\|$(printf '\xe2\x80\xae')" <<<"$out")]"
check "info: [answer] while the lane asks" "[answer]" "$(tail -1 <<<"$out")"
pst() { printf '{}' >"$D_TMP/state.json"; : >"$D_TMP/calls.log"; }
pst
rclick inf 60 70 info "[answer]" >/dev/null
check "info: [answer] opens the answer popup for the lane" "GRAPH_LANE=inf" "$(cat "$D_TMP/calls.log")"
: >"$D_TMP/opener.log"; rclick inf 60 70 info "docs/other.md" 2 >/dev/null; sleep 0.3
check "info: a node's file opens" "$D_REPO/docs/other.md" "$(cat "$D_TMP/opener.log")"
: >"$D_TMP/browser.log"; rclick inf 60 70 info "https://github.com/o/r/pull/12" 2 >/dev/null; sleep 0.3
check "info: a pull request link opens" "https://github.com/o/r/pull/12" "$(cat "$D_TMP/browser.log")"
check "the used retries show once, on the target" "retries 1" "$(grep -E '^ impl ' <<<"$out")"
for w in 28 48; do
    out="$(rview inf "$w" 18 info)"
    check "info at $w columns: every row fits" "18 fits" "$(wc -l <<<"$out" | tr -d ' ') $([ "$(dwidest "$out")" -le "$w" ] && echo fits || echo "wide $(dwidest "$out")")"
done
check "the title of a lane that asks" "inf · custom · NEEDS YOU" "$out"
check "the old detail popup is gone from popup.sh" "usage: popup.sh answer|viewer" "$(bash "$PLUGIN/scripts/popup.sh" detail 2>&1)"

echo "== detail: with the filters =="
D_FILTERS="$D_TMP/xdg/herdr-graph/panel-filters.json"
dfilters() { printf '{"version":1,"pr":"any","hidden":{"sections":%s,"prStates":[],"patterns":[],"repos":[]}}\n' "$1" >"$D_FILTERS"; }
# dfeed [INPUT...]: the list after the inputs (printf %b). 120 columns: no line wraps, so a
# text row of the frame is a screen row, as dat counts them.
dfeed() { local x; { for x in "$@"; do printf '%b' "$x"; done; } | dg panel --frame --width 120 --height 80 --feed; }
dfilters '[]'
line="$(dat "$(dfeed)" "split  custom")"
press="$(dat "$(dfeed "$line")" "[detail]")"
check "the fixture: the picked lane's [detail] opens its view" "split · custom" "$(dfeed "$line" "$press")"
# the sheet is open
sheet="$(dfeed "$line" F)"
check "the fixture: the sheet is open" "── Filters" "$sheet"
under="$(dat "$sheet" "[detail]")"
out="$(dfeed "$line" F "$under")"
check_absent "[detail] with the sheet open opens no view" "‹graph›" "$out"
check_absent "it only closes the sheet" "── Filters" "$out"
check "a second click opens the view" "‹graph›" "$(dfeed "$line" F "$under" "$press")"
view="$(dfeed "$line" "$press")"
check_absent "Shift+F in the view opens no sheet, also not after [close]" "── Filters" "$(dfeed "$line" "$press" F "$(dat "$view" "[close]")")"
# a lane of the hidden group that needs you
dfilters '["needs"]'
show="$(dat "$(dfeed)" "[show]")"
row="$(dat "$(dfeed "$show")" "inf  custom")"
press="$(dat "$(dfeed "$show" "$row")" "[detail]")"
view="$(dfeed "$show" "$row" "$press")"
check "[detail] in the hidden group opens the view" "inf · custom · NEEDS YOU" "$view"
out="$(dfeed "$show" "$row" "$press" "$(dat "$view" "[close]")")"
check "[close]: the hidden group still shows" "HIDDEN, NEED YOU" "$out"
check "with the lane still selected" "inf  custom ◂" "$out"
# a refresh hides the open lane: it starts to ask while its view is open
# dasks LANE NODE [INPUT...]: open the lane's view, the lane asks, a refresh, then the input
dasks() {
    local lane="$1" node="$2" line press
    shift 2
    line="$(dat "$(dfeed)" "$lane  custom")"
    press="$(dat "$(dfeed "$line")" "[detail]")"
    { printf '%b' "$line" "$press"; sleep 3; dg lane ask --repo "$D_REPO" --lane "$lane" --node "$node" --text "Which way?" >/dev/null 2>&1
      printf '\033[99~'; local x; for x in "$@"; do printf '%b' "$x"; done; } | dg panel --frame --width 120 --height 80 --feed
}
check "the view stays open on a lane a refresh hid" "big · custom · NEEDS YOU" "$(dasks big tests)"
line="$(dat "$(dfeed)" "split  custom")"
shut="$(dat "$(dfeed "$line" "$(dat "$(dfeed "$line")" "[detail]")")" "[close]")"
out="$(dasks split api "$shut")"
check "[close] then says why the lane is not there" "lane split is hidden by your filters" "$(tr '\n' ' ' <<<"$out" | tr -s ' ')"
check_absent "nothing is selected" "◂" "$out"
check_absent "so no lane shows [detail]" "[detail]" "$out"
dfilters '[]'
export GRAPH_MERMAID_BIN=/nonexistent
rm -rf "$D_TMP"
