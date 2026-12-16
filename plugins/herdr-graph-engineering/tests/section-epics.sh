#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2030,SC2031  # jq programs and text in single quotes; each runner sets its own subshell
# section-epics.sh -- sourced by run-tests.sh; do not run standalone.
# Initiatives, epics and the epic of a lane: epic.sh (make, set, rename, merge, order, park, open, close,
# undo, restore, show, find, count, week), lane.sh new --input epic= and set --key epic, the state file
# with its lock and history, and the counts per epic that the engine writes (view-epics.json).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

EP_TMP="$(cd "$(mktemp -d)" && pwd -P)"
EP_STATE="$EP_TMP/state/herdr-graph/epics"
EP_A="$EP_TMP/shop" EP_B="$EP_TMP/art"
for r in "$EP_A" "$EP_B"; do
    git init -q -b main "$r" && git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
done
printf '{}' >"$EP_TMP/state.json"
# ep SCRIPT ARG...: one script with the stub herdr, its own state folder and no tick of its own
ep() { local s="$1"; shift; (cd "$EP_A" && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$EP_TMP" GH_STUB_DIR="$EP_TMP" XDG_STATE_HOME="$EP_TMP/state" XDG_CONFIG_HOME="$EP_TMP/config" \
    HERDR_GRAPH_JSON_CACHE="$EP_TMP/jcache" HERDR_GRAPH_IN_TICK="${EP_TICK-1}" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 NO_COLOR=1 && bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
epic() { ep epic "$@"; }
lane() { local r="$1"; shift; ep lane "$@" --repo "$r"; }
lf() { printf '%s/.git/herdr-graph/%s.yaml' "$1" "$2"; }
ljq() { yq -o=json '.' "$(lf "$1" "$2")" | jq -c "$3"; }        # repo lane filter
ejq() { yq -o=json '.' "$EP_STATE/epics.yaml" | jq -c "$1"; }   # filter
hist() { wc -l <"$EP_STATE/history.jsonl" | tr -d ' '; }
newlane() { local r="$1" l="$2"; shift 2; lane "$r" new --lane "$l" --pattern solo --idea "work on $l" --gate true "$@"; }
# put a lane in closed/ as the engine leaves it (its close path is tested elsewhere)
shut() { mkdir -p "$1/.git/herdr-graph/closed"; yq -i '.state = "closed" | .close_id = "c-" + .lane | .history += ["2026-01-02T00:00:00Z lane closed"]' "$(lf "$1" "$2")"; mv "$(lf "$1" "$2")" "$1/.git/herdr-graph/closed/$2.yaml"; }
ticks() { EP_TICK="" ep engine tick --repo "$1" --no-gh >/dev/null; }
valid() { jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def "$1" -f "$PLUGIN/tests/view-schema.jq" 2>&1; }

echo "== epics: make an initiative and an epic =="
out="$(epic show)"; rc=$?
check_rc "show with no epics: exit 0" 0 "$rc"
check "show with no epics: says so" "No epics" "$out"
out="$(epic make initiative --name "Sell more")"; rc=$?
check_rc "make initiative: exit 0" 0 "$rc"
check_eq "make initiative: one line" "INITIATIVE sell-more · Sell more" "$out"
out="$(epic make epic --name "Fast checkout" --done "A buyer pays in one step" --initiative sell-more)"; rc=$?
check_rc "make epic: exit 0" 0 "$rc"
check_eq "make epic: one line" "EPIC fast-checkout · Sell more · done when A buyer pays in one step" "$out"
check_eq "epics.yaml: the epic" '{"id":"fast-checkout","name":"Fast checkout","done":"A buyer pays in one step","initiative":"sell-more","state":"open"}' "$(ejq '.epics[0]')"
check_eq "epics.yaml: the initiative" '{"id":"sell-more","name":"Sell more","state":"open"}' "$(ejq '.initiatives[0]')"
check_eq "epics.json is the same data" "$(ejq '.')" "$(jq -c . "$EP_STATE/epics.json")"
check_eq "epics.yaml validates against \$defs/epicsFile" "" "$(ejq '.' | valid epicsFile)"
out="$(epic make epic --name "No end")"; rc=$?
check_rc "an epic needs --done (2)" 2 "$rc"
check "an epic needs --done: says why" "--done" "$out"
out="$(epic make epic --name "fast CHECKOUT" --done x)"; rc=$?
check_rc "an open epic of that name: refused (6)" 6 "$rc"
check "an open epic of that name: names it" "EPIC EXISTS: fast-checkout" "$out"
out="$(epic make epic --name "Linked" --done x --link https://example.com/1)"; rc=$?
check_rc "a URL is no link (2)" 2 "$rc"
out="$(epic make epic --name "Parent" --done x --initiative nope)"; rc=$?
check_rc "an unknown initiative: refused (6)" 6 "$rc"
out="$(epic make epic --name "$(printf 'two\nlines')" --done x)"; rc=$?
check_rc "a name of two lines: refused (2)" 2 "$rc"
check_eq "a refused change writes nothing" "1" "$(ejq '.epics | length')"
epic make epic --name "New look" --done "Each page has the new style" --link github:acme/shop#12 >/dev/null
check_eq "the link is kept" '"github:acme/shop#12"' "$(ejq '.epics[1].link')"
epic set new-look --initiative sell-more --done "Each page has the new colours" >/dev/null
check_eq "set: a new parent and a new end" '["sell-more","Each page has the new colours"]' "$(ejq '.epics[1] | [.initiative, .done]')"
epic set new-look --initiative "" >/dev/null
check_eq "set: no parent" 'false' "$(ejq '.epics[1] | has("initiative")')"

echo "== epics: the epic of a lane =="
newlane "$EP_A" old >/dev/null
check_eq "an old lane file has no epic" "null" "$(ljq "$EP_A" old '.inputs.epic')"
out="$(newlane "$EP_A" cart --input epic=fast-checkout)"; rc=$?
check_rc "new --input epic=: exit 0" 0 "$rc"
check "new --input epic=: the lane line" "LANE cart " "$out"
check "new --input epic=: names the epic" "EPIC cart fast-checkout · Fast checkout" "$out"
check_eq "new --input epic=: .inputs.epic" '"fast-checkout"' "$(ljq "$EP_A" cart '.inputs.epic')"
out="$(newlane "$EP_A" typo --input epic=fast-chekout)"; rc=$?
check_rc "new with an unknown epic: the lane starts (0)" 0 "$rc"
check "new with an unknown epic: one warning" "WARNING: NO EPIC" "$out"
check_eq "new with an unknown epic: the id stays" '"fast-chekout"' "$(ljq "$EP_A" typo '.inputs.epic')"
out="$(lane "$EP_A" set --lane old --key epic --value "fast checkout")"; rc=$?
check_rc "set --key epic by name: exit 0" 0 "$rc"
check_eq "set --key epic: says so" "EPIC old fast-checkout · Fast checkout" "$out"
check_eq "set --key epic: the id is written" '"fast-checkout"' "$(ljq "$EP_A" old '.inputs.epic')"
check "set --key epic: one history line in the lane" "epic = fast-checkout" "$(ljq "$EP_A" old '.history[-1]')"
check_eq "set --key epic: one line in history.jsonl" "[\"$EP_A\",\"old\",\"\",\"fast-checkout\"]" "$(tail -n 1 "$EP_STATE/history.jsonl" | jq -c '.changes[0] | [.repo, .lane, .old, .new]')"
n="$(hist)"
out="$(lane "$EP_A" set --lane old --key epic --value nope)"; rc=$?
check_rc "set an unknown epic: refused (6)" 6 "$rc"
check "set an unknown epic: names it" "NO EPIC: nope" "$out"
out="$(lane "$EP_A" set --lane old --key epic)"; rc=$?
check_rc "set with no --value: refused (2)" 2 "$rc"
lane "$EP_A" set --lane old --key epic --value fast-checkout >/dev/null
check_eq "refused or same: no history line" "$n" "$(hist)"
out="$(lane "$EP_A" set --task old --key epic --value "")"; rc=$?
check_rc "--task is --lane: exit 0" 0 "$rc"
check_eq "take it out: says so" "EPIC old cleared" "$out"
check_eq "take it out: the field is gone" "false" "$(ljq "$EP_A" old '.inputs | has("epic")')"
check_eq "the history validates against \$defs/epicsHistory" "" "$(valid epicsHistory <"$EP_STATE/history.jsonl")"

echo "== epics: rename, then move, then undo =="
epic rename fast-checkout --name "One-step checkout" >/dev/null
check_eq "rename: the id stays" '["fast-checkout","One-step checkout"]' "$(ejq '.epics[0] | [.id, .name]')"
lane "$EP_A" set --lane old --key epic --value new-look >/dev/null
out="$(epic undo)"; rc=$?
check_rc "undo the move: exit 0" 0 "$rc"
check "undo the move: says so" "UNDONE" "$out"
check_eq "undo the move: the lane has its old value" "false" "$(ljq "$EP_A" old '.inputs | has("epic")')"
check_eq "undo the move: the name stays" '"One-step checkout"' "$(ejq '.epics[0].name')"
epic undo >/dev/null
check_eq "undo again: the rename goes back" '"Fast checkout"' "$(ejq '.epics[0].name')"

echo "== epics: an undo after a change by hand changes nothing =="
epic rename new-look --name "Fresh look" >/dev/null
yq -i '.epics[1].name = "By hand"' "$EP_STATE/epics.yaml"
before="$(cat "$EP_STATE/epics.yaml")"
out="$(epic undo)"; rc=$?
check_rc "undo after a hand change: refused (6)" 6 "$rc"
check "undo after a hand change: names the difference" "By hand" "$out"
check_eq "undo after a hand change: the file is as it was" "$before" "$(cat "$EP_STATE/epics.yaml")"
yq -i '.epics[1].name = "Fresh look"' "$EP_STATE/epics.yaml"
epic undo >/dev/null
check_eq "with the value back, the undo works" '"New look"' "$(ejq '.epics[1].name')"
lane "$EP_A" set --lane old --key epic --value new-look >/dev/null
yq -i '.inputs.epic = "fast-checkout"' "$(lf "$EP_A" old)"
out="$(epic undo)"; rc=$?
check_rc "undo of a lane changed by hand: refused (6)" 6 "$rc"
check "undo of a lane changed by hand: names the lane" "old" "$out"
check_eq "undo of a lane changed by hand: the lane stays" '"fast-checkout"' "$(ljq "$EP_A" old '.inputs.epic')"
yq -i '.inputs.epic = "new-look"' "$(lf "$EP_A" old)"
epic undo >/dev/null

echo "== epics: a closed lane, and the close of an epic =="
newlane "$EP_A" done1 >/dev/null; shut "$EP_A" done1
out="$(lane "$EP_A" set --lane done1 --key epic --value new-look)"; rc=$?
check_rc "set on a closed lane without --closed: refused (6)" 6 "$rc"
check "set on a closed lane: says --closed" "--closed" "$out"
lane "$EP_A" set --lane done1 --closed --key epic --value new-look >/dev/null
check_eq "set --closed: written in closed/" '"new-look"' "$(ljq "$EP_A" closed/done1 '.inputs.epic')"
out="$(epic close fast-checkout)"; rc=$?
check_rc "close with an open lane: refused (6)" 6 "$rc"
check "close with an open lane: names it" "cart" "$out"
check_eq "close with an open lane: still open" '"open"' "$(ejq '.epics[0].state')"
out="$(epic close new-look --proof "the style guide is live")"; rc=$?
check_rc "close: exit 0" 0 "$rc"
check "close: one line" "EPIC DONE New look · 1 task" "$out"
check "close: how to open it" 'say "resume epic" to open it again' "$out"
check_eq "close: the state and the time" '["closed",true]' "$(ejq '.epics[1] | [.state, (.closed_at | test("^20"))]')"
newlane "$EP_A" again --input epic=new-look >/dev/null
check_eq "a new lane opens a closed epic" '["open",false]' "$(ejq '.epics[1] | [.state, has("closed_at")]')"
epic undo >/dev/null
check_eq "one undo: the lane is out and the epic is closed" '[null,"closed"]' "[$(ljq "$EP_A" again '.inputs.epic'),$(ejq '.epics[1].state')]"
epic open new-look >/dev/null
check_eq "open: a closed epic is open" '"open"' "$(ejq '.epics[1].state')"
out="$(epic close sell-more)"; rc=$?
check_rc "close an initiative with an open epic: refused (6)" 6 "$rc"
check "close an initiative: names the epic" "fast-checkout" "$out"

echo "== epics: park and resume, with one lane that the user paused =="
newlane "$EP_A" q1 --input epic=fast-checkout --queued --after user --branch feat/q1 >/dev/null
newlane "$EP_B" q2 --input epic=fast-checkout --queued --after user --branch feat/q2 >/dev/null
newlane "$EP_A" q3 --input epic=fast-checkout --queued --after user --branch feat/q3 >/dev/null
lane "$EP_A" pause --lane q3 --value pause --text "wait for the shop" >/dev/null
epic park fast-checkout >/dev/null
check_eq "park: the state" '"parked"' "$(ejq '.epics[0].state')"
check_eq "park: a queued lane is paused" '"epic fast-checkout is parked"' "$(ljq "$EP_A" q1 '.paused.text')"
check_eq "park: also in another repository" '"epic fast-checkout is parked"' "$(ljq "$EP_B" q2 '.paused.text')"
check_eq "park: the user's pause stays" '"wait for the shop"' "$(ljq "$EP_A" q3 '.paused.text')"
check_eq "park: a running lane runs on" "null" "$(ljq "$EP_A" cart '.paused')"
newlane "$EP_A" q4 --input epic=fast-checkout --queued --after user --branch feat/q4 >/dev/null
check_eq "a new queued lane in a parked epic waits too" '"epic fast-checkout is parked"' "$(ljq "$EP_A" q4 '.paused.text')"
lane "$EP_A" set --lane q4 --key epic --value "" >/dev/null
check_eq "a lane taken out of a parked epic goes on" "null" "$(ljq "$EP_A" q4 '.paused')"
epic open fast-checkout >/dev/null
check_eq "resume: the pauses of the park are lifted" 'null null' "$(ljq "$EP_A" q1 '.paused') $(ljq "$EP_B" q2 '.paused')"
check_eq "resume: the user's pause stays" '"wait for the shop"' "$(ljq "$EP_A" q3 '.paused.text')"
epic park fast-checkout >/dev/null
epic undo >/dev/null
check_eq "undo of a park: open, and its pauses are lifted" '"open" null' "$(ejq '.epics[0].state') $(ljq "$EP_A" q1 '.paused')"

echo "== epics: order and merge =="
epic order new-look --first >/dev/null
check_eq "order: first in the file" '["new-look","fast-checkout"]' "$(ejq '[.epics[].id]')"
epic undo >/dev/null
check_eq "undo of an order" '["fast-checkout","new-look"]' "$(ejq '[.epics[].id]')"
sum="$(cksum <"$(lf "$EP_A" closed/done1)")"
epic merge new-look --into fast-checkout >/dev/null
check_eq "merge: A keeps its id and names B" '["new-look","fast-checkout"]' "$(ejq '.epics[1] | [.id, .into]')"
check_eq "merge: no lane file changes" "$sum" "$(cksum <"$(lf "$EP_A" closed/done1)")"
out="$(epic merge fast-checkout --into new-look)"; rc=$?
check_rc "merge in a circle: refused (6)" 6 "$rc"
out="$(epic open new-look)"; rc=$?
check_rc "a merged epic is not opened (6)" 6 "$rc"
lane "$EP_A" set --lane old --key epic --value new-look >/dev/null
check_eq "a lane put in a merged epic goes to its target" '"fast-checkout"' "$(ljq "$EP_A" old '.inputs.epic')"

echo "== epics: the counts of the engine (view-epics.json) =="
ticks "$EP_A"; ticks "$EP_B"
VE="$EP_A/.git/herdr-graph/view-epics.json"
check_eq "view-epics.json validates" "" "$(valid viewEpics <"$VE" 2>&1)"
check_eq "an epic by its id in the lane file, not the target" '["fast-checkout","fast-chekout","new-look",""]' "$(jq -c '[.epics[].id]' "$VE")"
check_eq "counts of a repository: total and closed" '[4,0]' "$(jq -c '.epics[] | select(.id == "fast-checkout") | [.total, .closed]' "$VE")"
check_eq "the open lanes by work" '{"needs":0,"working":2,"landable":0,"queued":1,"quiet":1}' "$(jq -c '.epics[] | select(.id == "fast-checkout") | .open' "$VE")"
check_eq "the work of the epic" '"working"' "$(jq -c '.epics[] | select(.id == "fast-checkout") | .work' "$VE")"
check_eq "only closed lanes: ready to close" '["close",1,1]' "$(jq -c '.epics[] | select(.id == "new-look") | [.work, .total, .closed]' "$VE")"
check_eq "view.json names the epic of a lane" '"fast-checkout"' "$(jq -c '.[] | select(.lane == "cart") | .epic' "$EP_A/.git/herdr-graph/view.json")"
check_eq "view.json: a lane with no epic has an empty one" '""' "$(jq -c '.[] | select(.lane == "again") | .epic' "$EP_A/.git/herdr-graph/view.json")"
check_eq "view.json still validates" "" "$(valid view <"$EP_A/.git/herdr-graph/view.json" 2>&1)"
check_eq "view-panel.json still validates" "" "$(valid viewPanel <"$EP_A/.git/herdr-graph/view-panel.json" 2>&1)"
lane "$EP_A" clear --lane done1 >/dev/null
ticks "$EP_A"
check_eq "a cleared lane stays in the count" '["close",1,1,"cleared"]' "$(jq -c '.epics[] | select(.id == "new-look") | [.work, .total, .closed, .lanes[0].place]' "$VE")"
ino="$(ls -i "$VE")"
ticks "$EP_A"
check_eq "nothing changed: the file is not written again" "$ino" "$(ls -i "$VE")"

echo "== epics: show adds the repositories up =="
js="$(epic show --json)"
check_eq "show --json validates" "" "$(valid epicsShow <<<"$js" 2>&1)"
check_eq "a merge and two repositories are one count" '[6,1,["art","shop"],["new-look"]]' "$(jq -c '.epics[] | select(.id == "fast-checkout") | [.total, .closed, ([.repos[].repo] | sort), .merged]' <<<"$js")"
check_eq "the merged epic is not a row" "0" "$(jq -c '[.epics[] | select(.id == "new-look")] | length' <<<"$js")"
check_eq "an unknown id is a row with its id as the name" '["fast-chekout",false]' "$(jq -c '.epics[] | select(.id == "fast-chekout") | [.name, .known]' <<<"$js")"
check_eq "the initiative counts its epics" '["working",6,1]' "$(jq -c '.initiatives[0] | [.work, .total, .closed]' <<<"$js")"
out="$(epic show)"
check "show: the initiative" "INITIATIVE sell-more · Sell more · working · 1/6 done" "$out"
check "show: the epic" "EPIC fast-checkout · Fast checkout · working · 1/6 done · 2 repositories" "$out"
check "show: an open lane with its work" "working  cart" "$out"
check "show: the lanes with no epic" "No epic" "$out"
check "show E: one epic" "done when A buyer pays in one step" "$(epic show fast-checkout)"
epic undo >/dev/null; epic undo >/dev/null
js="$(epic show --json)"
check_eq "undo of the merge: both are rows" '["fast-checkout","new-look"]' "$(jq -c '[.epics[] | select(.known) | .id]' <<<"$js")"
check_eq "every lane closed, the epic open: ready to close?" '["close","ready to close?"]' "$(jq -c '.epics[] | select(.id == "new-look") | [.work, .work_text]' <<<"$js")"

echo "== epics: rule 4, another lane with the same ticket =="
lane "$EP_A" set --lane cart --key ticket --value SHOP-7 >/dev/null
check "find --ticket: the epic of that lane" "EPIC fast-checkout" "$(epic find --ticket SHOP-7)"
check "find --ticket: none" "NO EPIC" "$(epic find --ticket SHOP-70)"

echo "== epics: rule 2, the lane of the action items takes the epic of its parent =="
rep="$EP_TMP/report.md"
printf '# Report\n\n## Action items\n\n- [agent] other | Read the tax rules | the total is wrong | -\n' >"$rep"
lane "$EP_A" new --lane study --pattern investigate --idea "why is the total wrong" --input epic=fast-checkout >/dev/null
R="$rep" yq -i '.nodes.investigate.ref = strenv(R)' "$(lf "$EP_A" study)"
lane_done "$(lf "$EP_A" study)"
ticks "$EP_A"
check_eq "the queued work lane has the epic of its parent" '"fast-checkout"' "$(ljq "$EP_A" study-work '.inputs.epic')"

echo "== epics: two writers at once =="
for i in 1 2 3 4; do (epic make epic --name "Race $i" --done "done $i" >"$EP_TMP/race.$i") & done
wait
check_eq "every writer's epic is there" '["race-1","race-2","race-3","race-4"]' "$(ejq '[.epics[].id | select(startswith("race"))] | sort')"
check_eq "each history line has its own number" "$(hist)" "$(jq -s '[.[].n] | unique | length' "$EP_STATE/history.jsonl")"
mkdir -p "$EP_STATE/.lock"; sleep 60 & EP_PID=$!
printf '%s\n' "$EP_PID" >"$EP_STATE/.lock/pid"
before="$(cat "$EP_STATE/epics.yaml")"
out="$(epic make epic --name "Too late" --done x)"; rc=$?
check_rc "a lock that stays: the writer fails (1)" 1 "$rc"
check "a lock that stays: says who holds it" "LOCKED" "$out"
check_eq "a lock that stays: nothing is written" "$before" "$(cat "$EP_STATE/epics.yaml")"
kill "$EP_PID" 2>/dev/null; wait "$EP_PID" 2>/dev/null
rm -rf "${EP_STATE:?}/.lock"

echo "== epics: a lost or broken file =="
good="$(ejq '.')"
t="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
sleep 1
lane "$EP_A" set --lane cart --key epic --value race-1 >/dev/null
for how in lost broken; do
    if [ "$how" = lost ]; then rm -f "$EP_STATE/epics.yaml"; else printf 'epics: [oops\n' >"$EP_STATE/epics.yaml"; fi
    ticks "$EP_A"; rc=$?
    check_rc "$how: the tick works" 0 "$rc"
    out="$(newlane "$EP_A" "run-$how" --input epic=race-1)"; rc=$?
    check_rc "$how: a lane still starts" 0 "$rc"
    check_eq "$how: the lane keeps its epic id" '"race-1"' "$(ljq "$EP_A" "run-$how" '.inputs.epic')"
    out="$(epic show)"; rc=$?
    check_rc "$how: show works" 0 "$rc"
    check_eq "$how: one warning" "1" "$(grep -c '^WARNING' <<<"$out")"
    check "$how: the id is the heading" "EPIC race-1 · race-1" "$out"
    out="$(epic make epic --name Other --done x)"; rc=$?
    check_rc "$how: no write over it (6)" 6 "$rc"
    check "$how: says how to get it back" "epic.sh restore --at" "$out"
    out="$(epic restore --at "$t")"; rc=$?
    check_rc "$how: restore works" 0 "$rc"
    check_eq "$how: restore gives the file of that time" "$good" "$(ejq '.')"
    check "$how: restore names the lane that moved after it" "cart" "$out"
    check_eq "$how: restore moves no lane" '"race-1"' "$(ljq "$EP_A" cart '.inputs.epic')"
done

echo "== epics: the counts of the week of use =="
for k in type type list epic correction question; do epic count "$k" >/dev/null; done
out="$(epic count nonsense)"; rc=$?
check_rc "count of an unknown kind: refused (2)" 2 "$rc"
out="$(epic week --json)"
check_eq "week: the counts of today" '{"type":2,"list":1,"epic":1,"correction":1,"question":1,"missed":0}' "$(jq -c '.total' <<<"$out")"
check_eq "week: one day" "1" "$(jq '.days | length' <<<"$out")"
check "week: the lanes with no epic" '"again"' "$(jq -c '[.no_epic[].lane]' <<<"$out")"
check_absent "week: a lane with an epic is not there" '"cart"' "$(jq -c '[.no_epic[].lane]' <<<"$out")"
out="$(epic week)"
check "week: the rule for corrections" "corrections per day: 1 (keep the model at 1 or less)" "$out"
check "week: the rule for missed lanes" "missed lanes: 0 of" "$out"

echo "== epics: the process count of a tick =="
mkdir -p "$EP_TMP/shim"
for t in jq yq mv awk grep find mktemp stat sort; do
    printf '#!/usr/bin/env bash\necho %s >>"%s/proc.count"\nexec "%s" "$@"\n' "$t" "$EP_TMP" "$(command -v "$t")" >"$EP_TMP/shim/$t"
    chmod +x "$EP_TMP/shim/$t"
done
# ep_cost REPO: the counted processes of one quiet tick (the third after the last change)
ep_cost() {
    ticks "$1"; ticks "$1"
    : >"$EP_TMP/proc.count"
    (PATH="$EP_TMP/shim:$PATH"; ticks "$1")
    wc -l <"$EP_TMP/proc.count" | tr -d ' '
}
EP_C="$EP_TMP/cost"
git init -q -b main "$EP_C" && git -C "$EP_C" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
for i in 1 2 3 4 5 6; do newlane "$EP_C" "c$i" >/dev/null; done
for i in 4 5 6; do shut "$EP_C" "c$i"; done
without="$(ep_cost "$EP_C")"
for i in 1 2 3; do lane "$EP_C" set --lane "c$i" --key epic --value race-1 >/dev/null; done
for i in 4 5 6; do lane "$EP_C" set --lane "c$i" --closed --key epic --value race-2 >/dev/null; done
with="$(ep_cost "$EP_C")"
check "a quiet tick with epics starts no more processes ($without without, $with with)" "same" "$([ "$with" -le "$without" ] && echo same || echo "more: $with, $without before")"
rm -f "$EP_C/.git/herdr-graph/view-epics.json"
: >"$EP_TMP/proc.count"; (PATH="$EP_TMP/shim:$PATH"; ticks "$EP_C"); with="$(wc -l <"$EP_TMP/proc.count" | tr -d ' ')"
check "a tick that writes view-epics.json starts at most 5 more ($with)" "few" "$([ "$with" -le $((without + 5)) ] && echo few || echo "$with, $without before")"
echo x >"$EP_STATE/note"
with="$( : >"$EP_TMP/proc.count"; (PATH="$EP_TMP/shim:$PATH"; ticks "$EP_C"); wc -l <"$EP_TMP/proc.count" | tr -d ' ')"
check "a change in the epics folder makes no full tick ($with)" "skipped" "$([ "$with" -le $((without + 5)) ] && echo skipped || echo "full: $with, $without before")"

echo "== epics: the skill, the router and the contract =="
sk="$(cat "$PLUGIN/skills/epic/SKILL.md" 2>/dev/null)"
rt="$(cat "$PLUGIN/references/router.md")"
vc="$(cat "$PLUGIN/references/view-contract.md")"
for c in make rename merge order park open close undo restore show; do check "skill: epic.sh $c" "epic.sh\" $c" "$sk"; done
check "skill: 'task' is the user's word for lane" "a task is a lane" "$sk"
check "router: one answer for the list of an epic" "One answer settles the lane types of every lane in the list" "$rt"
check "router: the rule outside a list stays" "One lane type question per lane" "$rt"
check "router: small repairs get no epic" "small repair" "$rt"
check "router: what is next names the ready epics" "ready to close?" "$rt"
check "router: start task X is a new lane of any type" "start task: X" "$rt"
check "router: the lane type task keeps its name" 'lane type `task`' "$rt"
check "router: AFK adds no lane to a list" "AFK never adds a lane to an approved list" "$rt"
check "contract: the file" '`view-epics.json`' "$vc"
check "contract: the show object" "epicsShow" "$vc"
check "README: the Epics section" "## Epics" "$(cat "$PLUGIN/README.md")"
check "orchestrate: reads the epic rules" "Epics" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"

rm -rf "${EP_TMP:?}"
unset -f ep epic lane lf ljq ejq hist newlane shut ticks valid ep_cost
