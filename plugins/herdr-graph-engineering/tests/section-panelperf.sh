#!/usr/bin/env bash
# section-panelperf.sh -- sourced by run-tests.sh; do not run standalone.
# The panel's cost per action, by spawn counts (timings are printed, with wide bounds): a refresh
# reads view.json only and never runs or requests a tick, [↻] and panel-action.sh refresh ask the
# loop for one, the panel's background path (notify.sh tick, drift.sh) runs none and drift.sh
# reads the view once, a wheel burst is drawn once, a wheel notch or an arrow reuses the layout,
# a click runs at most 2 jq. The counts come from wrappers around jq, status.sh and engine.sh in
# a scratch copy of the plugin.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

PF_TMP="$(mktemp -d)"
PF_PLUGIN="$PF_TMP/plugin"
mkdir -p "$PF_PLUGIN" "$PF_TMP/bin"
cp -R "$PLUGIN/." "$PF_PLUGIN/" && rm -rf "$PF_PLUGIN/tests"
# status.sh and engine.sh log each call (its arguments, one line), then run the real script
for s in status engine; do
    mv "$PF_PLUGIN/scripts/$s.sh" "$PF_PLUGIN/scripts/$s-real.sh"
    cat >"$PF_PLUGIN/scripts/$s.sh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$PF_TMP/$s.log"
exec bash "\$(dirname "\${BASH_SOURCE[0]}")/$s-real.sh" "\$@"
EOF
done
# jq logs one line per call
cat >"$PF_TMP/bin/jq" <<EOF
#!/usr/bin/env bash
echo x >>"$PF_TMP/jq.log"
exec "$(command -v jq)" "\$@"
EOF
chmod +x "$PF_TMP/bin/jq"
PF_REPO="$PF_TMP/repo"
git init -q -b main "$PF_REPO" && git -C "$PF_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
PF_DIR="$(git -C "$PF_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
printf '{}' >"$PF_TMP/state.json"
pf() { local s="$1"; shift; (cd "$PF_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT PATH="$PF_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$PF_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$PF_TMP/config" bash "$PF_PLUGIN/scripts/$s.sh" "$@"); }
pf_reset() { : >"$PF_TMP/jq.log"; : >"$PF_TMP/status.log"; : >"$PF_TMP/engine.log"; rm -f "$PF_DIR/.tick-again"; }
jqn() { wc -l <"$PF_TMP/jq.log" | tr -d ' '; }
ms() { local t="${EPOCHREALTIME/./}"; echo $((t / 1000)); }
# the frame without its "updated" time
nodate() { grep -v "updated "; }
wheel() { printf '\033[<%s;5;3M' "$1"; } # 64 up, 65 down
click() { printf '\033[<0;%s;%sM\033[<0;%s;%sm' "$1" "$2" "$1" "$2"; }

# 8 open lanes and 4 closed ones: more lines than a 14-row pane holds
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
    pf lane new --repo "$PF_REPO" --lane "lane-$i" --pattern solo --idea "idea $i" --gate "npm test" >/dev/null
done
for i in 9 10 11 12; do lane_close_fixture pf "$PF_REPO" "lane-$i" >/dev/null; done

echo "== panelperf: a refresh reads view.json only and never runs or requests a tick =="
pf status --json --repo "$PF_REPO" >/dev/null # view.json current, then left alone
rm -rf "$PF_DIR/.tick"
touch -d '2000-01-01 00:00:00' "$PF_DIR/view.json"
before="$(cat "$PF_DIR/view.json")"
pf_reset
t0="$(ms)"; out="$(pf panel --frame --width 40 --height 14)"; t1="$(ms)"
echo "     refresh + one draw, the tick lock free: $((t1 - t0)) ms"
check "the frame draws the lanes" "lane-1" "$out"
check "the refresh reads with status.sh --cached" "--json --cached" "$(cat "$PF_TMP/status.log")"
check "every status.sh call of the panel is --cached" "0" "$(grep -vc -- "--cached" "$PF_TMP/status.log")"
check "the panel runs no engine.sh (no tick)" "0" "$(wc -l <"$PF_TMP/engine.log" | tr -d ' ')"
check "the panel requests no tick (no .tick-again flag)" "absent" "$([ -e "$PF_DIR/.tick-again" ] && echo present || echo absent)"
check "the panel takes no tick lock" "absent" "$([ -e "$PF_DIR/.tick" ] && echo present || echo absent)"
check "view.json is not rewritten" "2000" "$(date -r "$PF_DIR/view.json" +%Y)"
check "view.json is unchanged" "1" "$([ "$before" = "$(cat "$PF_DIR/view.json")" ] && echo 1 || echo 0)"
check "a refresh is quick with the lock free (wide bound: 3000 ms)" "1" "$([ $((t1 - t0)) -lt 3000 ] && echo 1 || echo 0)"

echo "== panelperf: [↻] and panel-action.sh refresh ask the loop for a tick =="
REQ="$XDG_STATE_HOME/herdr-graph/gh/refresh.request"
rm -f "$REQ"
rows="$(pf panel --frame --width 60 | wc -l | tr -d ' ')"
last="$(pf panel --frame --width 60 | tail -1)"
rcol="$(jq -Rr 'split("[↻]")[0] | length + 2' <<<"$last")"
pf_reset
click "$rcol" "$rows" | pf panel --frame --width 60 --feed >/dev/null
check "[↻] leaves the loop's refresh request" "present" "$([ -e "$REQ" ] && echo present || echo absent)"
check "[↻] runs no engine.sh in the panel" "0" "$(wc -l <"$PF_TMP/engine.log" | tr -d ' ')"
check "[↻] requests no tick itself" "absent" "$([ -e "$PF_DIR/.tick-again" ] && echo present || echo absent)"
rm -f "$REQ"
pf_reset
pf panel-action refresh >/dev/null
check "panel-action.sh refresh leaves the loop's refresh request" "present" "$([ -e "$REQ" ] && echo present || echo absent)"
check "panel-action.sh refresh runs no engine.sh" "0" "$(wc -l <"$PF_TMP/engine.log" | tr -d ' ')"
# the loop honours the request at its next 5 s step with a tick
pf_reset
rm -f "$REQ"
(cd "$PF_REPO" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT PATH="$PF_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$PF_TMP" HERDR_ENV=1 \
    HERDR_GRAPH_TICK_EVERY=600 XDG_CONFIG_HOME="$PF_TMP/config" bash "$PF_PLUGIN/scripts/engine.sh" loop </dev/null >/dev/null 2>&1 &) >/dev/null 2>&1
for _ in $(seq 1 100); do [ "$(grep -c '^tick --act' "$PF_TMP/engine.log")" -ge 1 ] && break; sleep 0.1; done
pf ghfacts request >/dev/null
for _ in $(seq 1 120); do [ "$(grep -c '^tick --act' "$PF_TMP/engine.log")" -ge 2 ] && break; sleep 0.1; done
check "the loop runs a tick for the request within its 5 s step" "2" "$(grep -c '^tick --act' "$PF_TMP/engine.log")"
check "and removes the request" "absent" "$([ -e "$REQ" ] && echo present || echo absent)"
lp="$(cat "$XDG_STATE_HOME/herdr-graph/loop.pid" 2>/dev/null)"
{ [ -z "$lp" ] || { kill "$lp"; pkill -P "$lp"; }; sleep 0.2; } >/dev/null 2>&1
rm -rf "$PF_DIR/.tick"

echo "== panelperf: the panel's background path runs no tick; drift.sh reads the view once =="
pf_reset
(cd "$PF_REPO" && HERDR_GRAPH_PANEL=1 PATH="$PF_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$PF_TMP" HERDR_ENV=1 NO_COLOR=1 \
    XDG_CONFIG_HOME="$PF_TMP/config" bash "$PF_PLUGIN/scripts/notify.sh" tick >/dev/null 2>&1)
check "notify.sh tick on the panel path runs no engine.sh" "0" "$(wc -l <"$PF_TMP/engine.log" | tr -d ' ')"
check "and requests no tick" "absent" "$([ -e "$PF_DIR/.tick-again" ] && echo present || echo absent)"
check "its status.sh calls are all --cached" "0" "$(grep -vc -- "--cached" "$PF_TMP/status.log")"
pf_reset
(cd "$PF_REPO" && HERDR_GRAPH_PANEL=1 PATH="$PF_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$PF_TMP" HERDR_ENV=1 NO_COLOR=1 \
    XDG_CONFIG_HOME="$PF_TMP/config" bash "$PF_PLUGIN/scripts/drift.sh" --quiet >/dev/null 2>&1)
check "drift.sh --quiet on the panel path reads the view once" "1" "$(wc -l <"$PF_TMP/status.log" | tr -d ' ')"
check "with --cached" "--cached" "$(cat "$PF_TMP/status.log")"
pf_reset
(cd "$PF_REPO" && HERDR_GRAPH_EVENT=1 PATH="$PF_TMP/bin:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$PF_TMP" HERDR_ENV=1 NO_COLOR=1 \
    XDG_CONFIG_HOME="$PF_TMP/config" bash "$PF_PLUGIN/scripts/drift.sh" >/dev/null 2>&1)
check "drift.sh on the event path reads the view once, printed list included" "1" "$(wc -l <"$PF_TMP/status.log" | tr -d ' ')"
check "and runs no engine.sh" "0" "$(wc -l <"$PF_TMP/engine.log" | tr -d ' ')"
pf_reset
pf drift --quiet >/dev/null 2>&1
check "drift.sh --quiet elsewhere still reads a current view, twice (no third read)" "2" "$(wc -l <"$PF_TMP/status.log" | tr -d ' ')"

echo "== panelperf: a wheel burst is one draw; a wheel notch and an arrow reuse the layout =="
pf_reset
t0="$(ms)"; none="$(: | pf panel --frame --width 40 --height 14 --feed)"; t1="$(ms)"
base="$(jqn)" tbase=$((t1 - t0))
pf_reset
t0="$(ms)"; burst="$(for _ in $(seq 1 20); do wheel 65; done | pf panel --frame --width 40 --height 14 --feed)"; t1="$(ms)"
nburst="$(jqn)" tburst=$((t1 - t0))
echo "     --feed: no input $tbase ms, $base jq; 20 wheel notches in one write $tburst ms, $nburst jq"
check "20 wheel notches in one write run no more jq than no input (+2 at most)" "1" "$([ "$nburst" -le $((base + 2)) ] && echo 1 || echo 0)"
check "the notches scroll the list" "1" "$([ "$(nodate <<<"$none")" != "$(nodate <<<"$burst")" ] && echo 1 || echo 0)"
check "20 notches cost under 1500 ms more than no input (timing, wide bound)" "1" "$([ $((tburst - tbase)) -lt 1500 ] && echo 1 || echo 0)"
pf_reset
slow="$(for _ in $(seq 1 20); do wheel 65; sleep 0.05; done | pf panel --frame --width 40 --height 14 --feed)"
nslow="$(jqn)"
echo "     20 wheel notches one by one: $nslow jq"
check "20 notches one by one run no jq for the notches (+2 at most)" "1" "$([ "$nslow" -le $((base + 2)) ] && echo 1 || echo 0)"
check "one by one or in one write, the list ends at the same place" "1" "$([ "$(nodate <<<"$slow")" = "$(nodate <<<"$burst")" ] && echo 1 || echo 0)"
pf_reset
: | pf panel --frame --width 40 --height 14 --feed --rowmap >"$PF_TMP/map0"
nmap="$(jqn)"
pf_reset
{ wheel 65; wheel 64; } | pf panel --frame --width 40 --height 14 --feed --rowmap >"$PF_TMP/map1"
check "down and up again: the row map is the same as with no input" "1" "$(cmp -s "$PF_TMP/map0" "$PF_TMP/map1" && echo 1 || echo 0)"
check "and the notches ran no more jq (+2 at most)" "1" "$([ "$(jqn)" -le $((nmap + 2)) ] && echo 1 || echo 0)"
row="$(pf panel --frame --width 40 --height 14 | grep -n "lane-1  solo" | cut -d: -f1)"
pf_reset
click 7 "$row" | pf panel --frame --width 40 --height 14 --feed >/dev/null
one="$(jqn)"
pf_reset
arrows="$( { click 7 "$row"; for _ in $(seq 1 10); do printf '\033[B'; sleep 0.02; done; } | pf panel --frame --width 40 --height 14 --feed)"
narr="$(jqn)"
echo "     1 click: $one jq; 1 click + 10 Down arrows: $narr jq"
check "an arrow runs at most 1 jq (the body for the new selection)" "1" "$([ $((narr - one)) -le 10 ] && echo 1 || echo 0)"
check "the arrows move the selection" "◂" "$(grep -v "lane-1  solo" <<<"$arrows")"

echo "== panelperf: a click runs at most 2 jq =="
row2="$(pf panel --frame --width 40 --height 14 | grep -n "lane-2  solo" | cut -d: -f1)"
pf_reset
: | pf panel --frame --width 40 --height 14 --feed >/dev/null
base="$(jqn)"
pf_reset
t0="$(ms)"
for i in 1 2 3 4 5; do click 7 "$row"; sleep 0.02; click 7 "$row2"; sleep 0.02; done | pf panel --frame --width 40 --height 14 --feed >/dev/null
t1="$(ms)"
nclk="$(jqn)"
echo "     10 clicks: $((nclk - base)) jq more than no input, $((t1 - t0)) ms in all"
check "10 clicks run at most 20 jq more than no input" "1" "$([ $((nclk - base)) -le 20 ] && echo 1 || echo 0)"
rm -rf "$PF_TMP"
