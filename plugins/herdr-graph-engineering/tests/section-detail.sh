#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: jq text and literal file content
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
dnode big plan done pass
dnode big docs running
dnode sm impl done pass
dnode sm tests running

# the display index of a lane, in the list's order
didx() { dg status --json | jq -r --arg l "$1" '[.[] | select(.section == "needs")] + [.[] | select(.section == "working")] + [.[] | select(.section == "done")] | map(.lane) | index($l)'; }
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
check "the title: lane, type and section, [close] at the right end" "1" "$(drow "$out" 1 | grep -cE '^ big · custom · WORKING +\[close\]$')"
check "[close] ends one column short of the edge" "47" "$(drow "$out" 1 | jq -Rr length)"
check "the tabs, the graph active" " ‹graph› [report] [info]" "$(drow "$out" 2)"
check "a rule under the tabs" "───" "$(drow "$out" 3)"
check "the view is exactly as high as the pane" "18" "$(wc -l <<<"$out" | tr -d ' ')"
check "the footer keeps the interval and refresh buttons" "[◷ 5s] [↻]" "$(tail -1 <<<"$out")"
check_absent "no popup opens" "plugin pane open" "$(cat "$D_TMP/calls.log")"
before="$(dg panel --frame --width 48 --height 18 --selected "$BIG" | grep -v updated)"
close="$(dat "$out" "[close]")"
out="$(dview 48 18 "$BIG" "$close" | grep -v updated)"
check "[close] brings back the list with the same selection" "same" "$([ "$out" = "$before" ] && echo same || diff <(echo "$before") <(echo "$out"))"
for w in 30 40 48; do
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
out="$(dview 48 18 "$SPLIT")"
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
check "nothing else" "1" "$(grep -c . <<<"$out")"
check "9 rows, narrow: the short form" "too short [close]" "$(dg panel --frame --width 30 --height 9 --view big)"
col="$(jq -Rr 'split("[close]")[0] | length + 1' <<<"$out")"
check "its [close] works" "WORKING" "$({ printf '%s' "$open48"; dclick "$col" 1; } | dg panel --frame --width 48 --height 9 --selected "$BIG" --feed)"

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
BIG="$(didx big)" SMALL="$(didx sm)" SPLIT="$(didx split)"
dreset
open="$(dbutton 48 18 "$SMALL")"
out="$({ printf '%s' "$open"; sleep 1; dnode sm tests done pass; printf '\033[99~'; } | dg panel --frame --width 48 --height 18 --selected "$SMALL" --feed)"
check "a refresh draws the new state" "[✓ tests]" "$out"
check "one render for the state change" "renders=2" "renders=$(dcalls)"
: >"$D_TMP/calls.log"
{ printf '%s' "$open"; sleep 2; printf '\033[B'; printf '\033[B'; } | dg panel --frame --width 48 --height 18 --selected "$SMALL" --interval 1 --feed >/dev/null
check "events do not stop the automatic refresh: it reads again while they arrive" "again" "$([ "$(grep -c 'agent list' "$D_TMP/calls.log")" -ge 2 ] && echo again || echo no)"
out="$({ printf '%s' "$open"; sleep 1; dg lane close --repo "$D_REPO" --lane sm >/dev/null 2>&1; printf '\033[99~'; } | dg panel --frame --width 48 --height 18 --selected "$SMALL" --feed)"
check "a lane that closed stays open in the view" "sm · custom · CLOSED" "$out"
dg lane restore --repo "$D_REPO" --lane sm >/dev/null 2>&1
SMALL="$(didx sm)"
open="$(dbutton 48 18 "$SMALL")"
out="$({ printf '%s' "$open"; sleep 1; rm "$D_REPO/.git/herdr-graph/sm.yaml"; printf '\033[99~'; } | dg panel --frame --width 48 --height 18 --selected "$SMALL" --feed)"
check "a lane that is gone closes the view and says so" "lane sm is gone" "$out"
check "back on the list" "NEEDS YOU" "$out"
export GRAPH_MERMAID_BIN=/nonexistent
rm -rf "$D_TMP"
