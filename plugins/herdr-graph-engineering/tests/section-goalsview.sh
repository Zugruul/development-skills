#!/usr/bin/env bash
# section-goalsview.sh -- sourced by run-tests.sh; do not run standalone.
# The detail view's goals tab: the lane's current and past goals with their result,
# evidence, report and brief; its cursor, folds and scroll; and the checksum lines.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

G_TMP="$(mktemp -d)"
G_REPO="$G_TMP/repo"
git init -q -b main "$G_REPO" && git -C "$G_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p "$G_TMP/out"
printf '{}' >"$G_TMP/state.json"
: >"$G_TMP/calls.log"
: >"$G_TMP/opener.log"
vg() { local s="$1"; shift; (cd "$G_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID -u VISUAL -u EDITOR TZ=UTC PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$G_TMP" HERDR_ENV=1 NO_COLOR="${GV_COLOR-1}" HOME="$G_TMP/home" XDG_CONFIG_HOME="$G_TMP/config" XDG_STATE_HOME="$G_TMP/xdg" GRAPH_BROWSER="$G_TMP/browser" GRAPH_OPENER="$G_TMP/opener" bash "$PLUGIN/scripts/$s.sh" "$@"); }
# shellcheck disable=SC2016  # $1 belongs to the written script
for p in browser opener; do printf '#!/bin/sh\nprintf "%%s\\n" "$1" >>"%s/%s.log"\n' "$G_TMP" "$p" >"$G_TMP/$p" && chmod +x "$G_TMP/$p"; done
GD="$(git -C "$G_REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
vnew() { vg lane new --repo "$G_REPO" --lane "$1" --pattern "${2:-pair}" --idea "${3:-add a limiter}" --gate "npm test" >/dev/null 2>&1; }
vn() { vg lane node --repo "$G_REPO" --lane "$1" --node "$2" --status "$3" "${@:4}" >/dev/null 2>&1; }
vclick() { printf '\\033[<0;%s;%sM\\033[<0;%s;%sm' "$1" "$2" "$1" "$2"; }
# the click on a text of a frame, as printf %b input: vat FRAME TEXT [nth line match]
vat() {
    local line row col
    row="$(grep -nF -- "$2" <<<"$1" | sed -n "${3:-1}p" | cut -d: -f1)"
    [ -n "$row" ] || { printf 'MISSING %s' "$2"; return 1; }
    line="$(sed -n "${row}p" <<<"$1")"
    col="$(jq -Rr --arg t "$2" 'split($t)[0] | length + 2' <<<"$line")"
    vclick "$col" "$row"
}
VDOWN='\033[B' VUP='\033[A' VRIGHT='\033[C' VLEFT='\033[D' VENTER='\n' VWDOWN='\033[<65;5;6M' VWUP='\033[<64;5;6M'
# gv LANE WIDTH HEIGHT [INPUT...]: the lane's view on its goals tab, then the input
gv() {
    local l="$1" w="$2" h="$3" f t x
    shift 3
    f="$(vg panel --frame --width "$w" --height "$h" --view "$l")"
    t="[goals]"
    [ "$w" -ge 32 ] || t="[gls]"
    f="$(vat "$f" "$t")"
    { printf '%b' "$f"; for x in "$@"; do printf '%b' "$x"; done; } | vg panel --frame --width "$w" --height "$h" --view "$l" --feed
}
vrow() { sed -n "$2p" <<<"$1"; }
vwidest() { jq -Rn '[inputs | length] | max' <<<"$1"; }
TODAY="$(TZ=UTC date +%Y-%m-%d)"

echo "== goals view: the tabs =="
vnew flow
printf 'the first report\n' >"$G_TMP/out/o1.md"
printf 'the brief\n' >"$G_TMP/out/b1.md"
printf 'the gate log: 2 tests failed\n' >"$G_TMP/out/tests.log"
vn flow impl running --goal "Build the limiter" --output "$G_TMP/out/o1.md" --brief "$G_TMP/out/b1.md"
vg lane step --repo "$G_REPO" --lane flow --node impl --name red --result pass --ref abc1234 >/dev/null 2>&1
vn flow impl "done" --result pass --ref aaa1111
vn flow tests running
vn flow tests failed --ref "$G_TMP/out/tests.log" --exit 1
vg lane retry --repo "$G_REPO" --lane flow --node tests >/dev/null 2>&1
vn flow impl running --goal "Fix the 2 failing panel tests" --output "$G_TMP/out/o2.md"
T="$TODAY" yq -i '.goals[0].started = strenv(T) + "T00:00:00Z" | .goals[0].ended = strenv(T) + "T00:01:00Z"
    | .goals[1].started = strenv(T) + "T00:02:00Z" | .goals[1].ended = strenv(T) + "T00:05:00Z"' "$GD/flow.yaml"

out="$(gv flow 60 40)"
check "the goals tab is the second of four, and the open one" " [graph] ‹goals› [report] [info]" "$(vrow "$out" 2)"
check "[detail] opens the graph" "‹graph› [goals] [report] [info]" "$(vg panel --frame --width 48 --height 20 --view flow)"
check "32 columns keep the full names" "[graph] ‹goals› [report] [info]" "$(gv flow 32 40)"
check "below 32 columns the names are short" " [grf] ‹gls› [rpt] [inf]" "$(vrow "$(gv flow 28 40)" 2)"
check "a click on another tab leaves it" "‹info›" "$(gv flow 48 40 "$(vat "$out" "[info]")")"

echo "== goals view: Now and Past =="
check "Now comes first" " Now" "$(vrow "$out" 4)"
check "the cursor starts on the open goal, which is open" "›▾ ⟳ impl · goal 2" "$(vrow "$out" 5)"
check "with its sentence" "     Fix the 2 failing panel tests" "$(vrow "$out" 6)"
check "why: the retry and the node that failed" "     why      retry 1 after tests" "$out"
check "from: the evidence of that failure" "     from     tests $G_TMP/out/tests.log" "$out"
check "when it started" "     started  " "$out"
check "and its result so far" "     result   running" "$out"
check "Past is counted, newest first" " Past (2), newest first" "$out"
check "a past entry is folded: its mark, node, number, times and result" "1" "$(grep -cE '^ ▸ ✗ tests · goal 1 +00:02 → 00:05 · fail$' <<<"$out")"
check "and its sentence on a second row" "     Gate passes: npm test" "$out"
check "the older one comes after it" "ok" "$([ "$(grep -n 'tests · goal 1' <<<"$out" | cut -d: -f1)" -lt "$(grep -n 'impl · goal 1' <<<"$out" | cut -d: -f1)" ] && echo ok)"
check_absent "a folded entry shows no fields" "aaa1111" "$out"
check "a narrow pane drops the times and keeps the result" "1" "$(grep -cE '^ ▸ ✗ tests · goal 1 +fail$' <<<"$(gv flow 34 40)")"
check "the status line names the keys" "↑↓ move · Enter open · Esc close" "$out"
for w in 28 32 40 60; do
    f="$(gv flow "$w" 30)"
    check "at $w columns every row fits" "ok" "$(if [ "$(vwidest "$f")" -le "$w" ]; then echo ok; else vwidest "$f"; fi)"
    check "at $w columns the view is as high as the pane" "30" "$(wc -l <<<"$f" | tr -d ' ')"
done

echo "== goals view: a click and the keys open and fold entries =="
past="$(gv flow 60 40 "$(vat "$out" "▸ ✗ tests · goal 1")")"
check "a click on a header opens the entry and moves the cursor" "›▾ ✗ tests · goal 1" "$past"
check "a closed goal shows when it finished and how long it took" "     finished 00:05  (3m)" "$past"
check "its result with the exit code" "     result   fail  exit 1" "$past"
check "its evidence" "     evidence $G_TMP/out/tests.log" "$past"
check "a goal that is not a retry says why it opened" "     why      node start" "$past"
check_absent "and shows no empty field" "     brief    " "$(sed -n '/tests · goal 1/,/impl · goal 1/p' <<<"$past")"
two="$(gv flow 60 40 "$VDOWN")"
check "Down moves the cursor to the next entry" "›▸ ✗ tests · goal 1" "$two"
check "and takes it from the first" " ▾ ⟳ impl · goal 2" "$two"
check "Enter opens it" "›▾ ✗ tests · goal 1" "$(gv flow 60 40 "$VDOWN" "$VENTER")"
check "Enter folds it again" "›▸ ✗ tests · goal 1" "$(gv flow 60 40 "$VDOWN" "$VENTER" "$VENTER")"
check "Right opens it" "›▾ ✗ tests · goal 1" "$(gv flow 60 40 "$VDOWN" "$VRIGHT")"
check "Right keeps an open one open" "›▾ ✗ tests · goal 1" "$(gv flow 60 40 "$VDOWN" "$VRIGHT" "$VRIGHT")"
check "Left folds it" "›▸ ✗ tests · goal 1" "$(gv flow 60 40 "$VDOWN" "$VRIGHT" "$VLEFT")"
check "an open goal folds too" "›▸ ⟳ impl · goal 2" "$(gv flow 60 40 "$VLEFT")"
check "Up goes back" "›▾ ⟳ impl · goal 2" "$(gv flow 60 40 "$VDOWN" "$VUP")"
check "Up stops at the first entry" "›▾ ⟳ impl · goal 2" "$(gv flow 60 40 "$VUP" "$VUP")"
check "Esc closes the view" "WORKING (" "$(gv flow 60 40 '\033')"
check "the other tabs keep their keys: Enter changes nothing there" "‹info›" "$(gv flow 48 40 "$(vat "$out" "[info]")" "$VENTER" "$VRIGHT")"
check "G goes to the goals tab from another one" "‹goals›" "$(gv flow 60 40 "$(vat "$out" "[info]")" 'G')"

echo "== goals view: links, checksums and files that are gone =="
old="$(gv flow 60 60 "$VDOWN" "$VDOWN" "$VENTER")"
check "the first goal's report, since it differs from its evidence" "     report   $G_TMP/out/o1.md" "$old"
check "its brief" "     brief    $G_TMP/out/b1.md" "$old"
check "its steps" "     steps    red ✓ abc1234" "$old"
check "a commit id is its evidence, as plain text" "     evidence aaa1111" "$old"
gmap="$(printf '%b' "$(vat "$(vg panel --frame --width 60 --height 60 --view flow)" "[goals]")" | vg panel --frame --width 60 --height 60 --view flow --feed --rowmap)"
check "each entry's header row is a target" "goal:3=" "$gmap"
check "a past one too" "goal:2=" "$gmap"
: >"$G_TMP/opener.log"
gv flow 60 60 "$VDOWN" "$VDOWN" "$VENTER" "$(vat "$old" "$G_TMP/out/o1.md")" >/dev/null
sleep 0.3
check "a click on a path in an entry opens the file" "$G_TMP/out/o1.md" "$(cat "$G_TMP/opener.log")"
: >"$G_TMP/opener.log"
gv flow 60 60 "$VDOWN" "$VDOWN" "$VENTER" "$(vat "$old" "aaa1111")" >/dev/null
sleep 0.3
check "a commit id opens nothing" "0" "$(grep -c . "$G_TMP/opener.log")"
check_absent "an unchanged file has no warning" "changed after" "$old$past"
printf 'rewritten\n' >"$G_TMP/out/tests.log"
printf 'rewritten\n' >"$G_TMP/out/o1.md"
rm "$G_TMP/out/b1.md"
check "evidence that changed after the goal closed says so" "              file changed after this goal closed" "$(gv flow 60 60 "$VDOWN" "$VENTER")"
changed="$(gv flow 60 60 "$VDOWN" "$VDOWN" "$VENTER")"
check "so does a changed report" "file changed after this goal closed" "$changed"
check "a brief that is gone says so" "              (no such file)" "$changed"
plain="$(vg panel --frame --width 60 --height 60 --view flow)"
cf="$({ printf '%b' "$(vat "$plain" "[goals]")" "$VDOWN" "$VENTER"; } | GV_COLOR='' vg panel --frame --width 60 --height 60 --view flow --feed)"
check "the warning is red" "$(printf '\033[38;2;248;81;73mfile')" "$cf"
rm "$G_TMP/out/o1.md"
check "a report that was stored and is gone stays, and says so" "report   $G_TMP/out/o1.md" "$(gv flow 60 60 "$VDOWN" "$VDOWN" "$VENTER")"
check_absent "the report of an open goal shows only once it exists" "     report   " "$(sed -n '/goal 2/,/Past/p' <<<"$(gv flow 60 40)")"
printf 'second report\n' >"$G_TMP/out/o2.md"
check "then it shows" "     report   $G_TMP/out/o2.md" "$(gv flow 60 40)"

echo "== goals view: reports, replaced goals and defaults =="
vnew rep solo
vn rep impl running --goal "first" --output "$G_TMP/out/never.md"
vn rep impl running --goal "second" --output "$G_TMP/out/r2.md"
printf 'r2\n' >"$G_TMP/out/r2.md"
vn rep impl failed
vn rep impl running --goal "third" --output "$G_TMP/out/late.md"
vn rep impl "done"
printf 'written after the close\n' >"$G_TMP/out/late.md"
rf="$(gv rep 60 60 "$VRIGHT" "$VDOWN" "$VRIGHT" "$VDOWN" "$VRIGHT")"
check_absent "a report that was never written does not show" "never.md" "$rf"
check "a failed goal with no ref keeps its report" "     report   $G_TMP/out/r2.md" "$rf"
check "a replaced goal has its own mark" "↷ impl · goal 1" "$rf"
check "a file written after the close says it has no checksum" "no checksum: the file did not exist" "$(tr -s ' \n' ' ' <<<"$rf")"
check "a goal after a failure is a new run" "     why      run again" "$rf"
check "a replaced goal's successor is a follow-up" "     why      follow-up" "$rf"
vnew dflt solo "make it faster"
vn dflt impl running
check "a default text says that no goal was given" "     (default text; no goal was given)" "$(gv dflt 60 40)"
vn dflt impl "done"
yq -i '.goals[0].started = null | .goals[0].ended = "2026-01-02T11:34:00Z"' "$GD/dflt.yaml"
f="$(gv dflt 60 40)"
check "with no goal open, Now says so" " No current goal." "$f"
check "no start time: the header says when it ended, with the date on another day" "ended Jan 02 11:34 · pass" "$f"
check_absent "and the open entry has no started field" "started" "$(gv dflt 60 40 "$VENTER")"
vnew empty investigate
check "a lane with no goals says so" "No recorded goals." "$(gv empty 48 30)"
check "and when recording starts" "next node update" "$(gv empty 48 30 | tr -s ' \n' ' ')"
vnew odd solo
vn odd impl running --goal "plain"
BAD=$'bad \033[2J text \xe2\x80\xae here' yq -i '.goals[0].text = strenv(BAD)' "$GD/odd.yaml"
check "the lane file holds the real escape byte" "1b" "$(yq -r '.goals[0].text' "$GD/odd.yaml" | od -An -tx1 | tr -s ' ' '\n' | grep -x 1b)"
check "control and direction characters never reach the pane" "bad [2J text here" "$(gv odd 60 30)"
check_absent "not one escape byte" $'\033[2J' "$(gv odd 60 30)"
# the panel reads view.json as it is: the loop's tick (here status.sh) brings in a change made by hand
vg status --json --repo "$G_REPO" >/dev/null
g="$(vg panel --frame --width 60 --height 30 --view odd)"
check "the graph tab's goal line is cleaned too" "goal: bad [2J text here" "$g"
check_absent "with no direction character" $'\xe2\x80\xae' "$g"

echo "== goals view: a human node =="
cat >"$G_TMP/human.yaml" <<'YAML'
when: x
nodes:
  impl: {agent: implementer, access: write, brief: "{idea}"}
  approve: {human: "Merge it?", needs: [impl]}
done: [report]
YAML
vg lane new --repo "$G_REPO" --lane ask --pattern-file "$G_TMP/human.yaml" --idea y >/dev/null 2>&1
vn ask impl "done"
vg lane ask --repo "$G_REPO" --lane ask --node approve --kind human --text "Merge it?" >/dev/null 2>&1
f="$(gv ask 60 30)"
check "an open question: the goal waits for you" "waiting for you · " "$f"
check "its mark is the question's" "▾ ? approve · goal 1" "$f"
check "and the result says the same" "     result   waiting for your answer" "$f"
qid="$(yq -r '.questions[0].id' "$GD/ask.yaml")"
vg lane answer --repo "$G_REPO" --lane ask --id "$qid" --text yes >/dev/null 2>&1
check "answered and not yet recorded" "     result   answered, not yet recorded" "$(gv ask 60 30)"

echo "== goals view: a long entry scrolls, the wheel only scrolls =="
vnew long solo
vn long impl running --goal "older"
vn long impl running --goal "a long one"
for i in 01 02 03 04 05 06 07 08 09 10 11 12; do vg lane step --repo "$G_REPO" --lane long --node impl --name "step-$i" --result pass >/dev/null 2>&1; done
vn long impl "done"
vn long impl running --goal "newest"
# entry 1 (newest) is open; entry 2 (a long one) is long once opened
downs() { local i; for ((i = 0; i < $1; i++)); do printf '%s' "$VDOWN"; done; }
ups() { local i; for ((i = 0; i < $1; i++)); do printf '%s' "$VUP"; done; }
first="$(gv long 48 16 "$VDOWN" "$VRIGHT")"
check "opening a long entry shows its header" "›▾ ✓ impl · goal 2" "$first"
check_absent "not its last step yet" "step-12" "$first"
one="$(gv long 48 16 "$VDOWN" "$VRIGHT" "$VDOWN")"
check_absent "Down scrolls three rows and does not jump back to the header" "impl · goal 2" "$one"
seen=""
for n in 0 1 2 3 4 5; do seen="$seen$(gv long 48 16 "$VDOWN" "$VRIGHT" "$(downs "$n")")"; done
for i in 01 02 03 04 05 06 07 08 09 10 11 12; do
    check "Down reaches step $i" "step-$i" "$seen"
done
check "then Down moves to the next entry" "›▸ ↷ impl · goal 1" "$(gv long 48 16 "$VDOWN" "$VRIGHT" "$(downs 8)")"
upseen=""
# three Downs end at the bottom of the long entry, the cursor still on it
for n in 1 2 3 4 5; do upseen="$upseen$(gv long 48 16 "$VDOWN" "$VRIGHT" "$(downs 3)" "$(ups "$n")")"; done
for i in 01 05 09; do
    check "Up scrolls back to step $i" "step-$i" "$upseen"
done
wheel="$(gv long 48 16 "$VDOWN" "$VRIGHT" "$VWDOWN" "$VWDOWN" "$VWDOWN" "$VWDOWN" "$VWDOWN" "$VWDOWN")"
check "the wheel scrolls past the cursor's entry and stays there" "0" "$(grep -cE '^›' <<<"$wheel")"
check "and shows what is below" "impl · goal 1" "$wheel"
check "the next Down moves the cursor and brings it into sight" "›▸ ↷ impl · goal 1" "$(gv long 48 16 "$VDOWN" "$VRIGHT" "$VWDOWN" "$VWDOWN" "$VWDOWN" "$VWDOWN" "$VWDOWN" "$VWDOWN" "$VDOWN")"
check "after the wheel went up past it, Down still moves on" "›▸ ↷ impl · goal 1" "$(gv long 48 12 "$VDOWN" "$VWUP" "$VWUP" "$VWUP" "$VDOWN")"
check "a click does not move the view" "step-0" "$(gv long 48 16 "$VDOWN" "$VRIGHT" "$VWDOWN" "$(vclick 40 15)")"

echo "== goals view: a refresh =="
f="$(vg panel --frame --width 48 --height 40 --view flow)"
tab="$(vat "$f" "[goals]")"
out="$({ printf '%b' "$tab" "$VDOWN" "$VRIGHT"; sleep 3; vn flow impl running --goal "Added while open" --why user; printf '\033[99~'; } | vg panel --frame --width 48 --height 40 --view flow --feed)"
check "a refresh reads the new goal" "Added while open" "$out"
check "and keeps the cursor and the open entry" "›▾ ✗ tests · goal 1" "$out"
lane_close_fixture vg "$G_REPO" flow >/dev/null 2>&1
f="$(gv flow 60 40)"
check "a closed lane's goals are read from closed/" "Past (4), newest first" "$f"
check "a goal closed with the lane says so" "· closed" "$f"

echo "== goals view: a large lane, and report files cannot make a goal target =="
vnew huge solo
vn huge impl running --goal "in a large lane"
head -c 140000 /dev/zero | tr '\0' x >"$G_TMP/huge.txt"
HUGE="$G_TMP/huge.txt" yq -i '.notes = [{"at": "2026-01-01T00:00:00Z", "text": load_str(strenv(HUGE))}]' "$GD/huge.yaml"
f="$(gv huge 48 30 2>&1)"
check "a lane file above 128 KiB shows its goals" "in a large lane" "$f"
check_absent "with no argument error" "Argument list too long" "$f"
vnew links solo
mkdir -p "$G_REPO/docs"
printf 'see goal.md and [x](goal.md) and [g](goal:3) and goal:3\n' >"$G_REPO/docs/r.md"
printf 'g\n' >"$G_REPO/docs/goal.md"
vn links impl "done" --ref docs/r.md
f="$(vg panel --frame --width 60 --height 30 --view links)"
rtab="$(vat "$f" "[report]")"
m="$(printf '%b' "$rtab" | vg panel --frame --width 60 --height 30 --view links --feed --rowmap)"
check "a report keeps goal.md and a link to it as two links" "2" "$(grep -o 'ref\.[0-9]*=' <<<"$m" | grep -vc 'ref\.0=')"
check_absent "and no text of a report makes a goal target" "goal:" "$m"

rm -rf "$G_TMP"
unset -f vg vnew vn vclick vat gv vrow vwidest downs ups
unset GV_COLOR VDOWN VUP VRIGHT VLEFT VENTER VWDOWN VWUP TODAY
