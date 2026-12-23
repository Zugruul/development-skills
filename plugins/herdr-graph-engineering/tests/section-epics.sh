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
ep() { local s="$1"; shift; (cd "$EP_A" && export PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$EP_TMP" GH_STUB_DIR="$EP_TMP" XDG_STATE_HOME="${EP_STATE%/herdr-graph/epics}" XDG_CONFIG_HOME="$EP_TMP/config" \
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
check_eq "park: the pause is the one of the epic" '"epic"' "$(ljq "$EP_A" q1 '.paused.by')"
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
check_eq "only closed lanes: closeable" '["close",1,1]' "$(jq -c '.epics[] | select(.id == "new-look") | [.work, .total, .closed]' "$VE")"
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
check_eq "every lane closed, the epic open: closeable" '["close","closeable"]' "$(jq -c '.epics[] | select(.id == "new-look") | [.work, .work_text]' <<<"$js")"
check "show E: closeable in the text" "EPIC new-look · New look · closeable · " "$(epic show new-look)"

echo "== epics: show gives the short PR names that the user set (pr-abbrev) =="
pa() { ep session --session t setting pr-abbrev "$@"; }
check_eq "none set: an empty object" "{}" "$(epic show --json | jq -c '.pr_abbrevs')"
check "status: none, made from the name" "PR-ABBREV $EP_A none (the panel makes one from the name shop)" "$(pa status --repo "$EP_A")"
check "set for one repository" "PR-ABBREV sp for $EP_A" "$(pa sp --repo "$EP_A")"
check_eq "is kept in the lane folder" "sp" "$(cat "$EP_A/.git/herdr-graph/pr-abbrev")"
check "status: the value and where it is from" "PR-ABBREV $EP_A sp (repository)" "$(pa status --repo "$EP_A")"
mkdir -p "$EP_B/.herdr-graph"; printf 'pr-abbrev: ar\n' >"$EP_B/.herdr-graph/settings.yaml"
git -C "$EP_A" remote add origin https://example.com/acme/tidy-shop.git
js="$(epic show --json)"
check_eq "show --json with pr_abbrevs validates" "" "$(valid epicsShow <<<"$js" 2>&1)"
check_eq "by the repository name of the remote, else of the folder; also from the repository file" '{"ar":"art","sp":"tidy-shop"}' "$(jq -cS '.pr_abbrevs | to_entries | map({(.value): .key}) | add' <<<"$js")"
for v in "" "a-b" "toolongname" "x y"; do
    check_rc "pr-abbrev '$v' is refused" 2 "$(pa "$v" --repo "$EP_A" >/dev/null 2>&1; echo $?)"
done
check_rc "pr-abbrev without --repo is refused" 2 "$(pa sp >/dev/null 2>&1; echo $?)"
check "clear" "PR-ABBREV cleared for $EP_A" "$(pa clear --repo "$EP_A")"
rm -rf "${EP_B:?}/.herdr-graph"; git -C "$EP_A" remote remove origin
check_eq "cleared: none again" "{}" "$(epic show --json | jq -c '.pr_abbrevs')"
check "settings: the pr-abbrev row" '`pr-abbrev`' "$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "contract: pr_abbrevs" '`pr_abbrevs`' "$(cat "$PLUGIN/references/view-contract.md")"
unset -f pa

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
# one clock for every counted tick: in a new hour the view's stats window moves, and the tick after that
# writes the view once more (9 processes), which has nothing to do with what is compared here
export HERDR_GRAPH_CLOCK; HERDR_GRAPH_CLOCK="$(date +%s)"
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
unset HERDR_GRAPH_CLOCK

echo "== epics: show reads the costs of all lanes with one jq =="
EP_K="$EP_C/.git/herdr-graph/costs"
mkdir -p "$EP_K"
# show_jq: the jq processes of one show --json
show_jq() { : >"$EP_TMP/proc.count"; (PATH="$EP_TMP/shim:$PATH"; epic show --json >/dev/null); grep -c '^jq$' "$EP_TMP/proc.count"; }
costs_of() { epic show --json | jq -c '[.epics[] | select(.id == "race-1" or .id == "race-2") | [.id, .cost.usd, .cost.unknown]] | sort'; }
printf '{"total":{"cost":1.234,"unknown":false}}\n' >"$EP_K/c1.json"
one="$(show_jq)"
check_eq "one lane with a cost" '[["race-1",1.23,false],["race-2",null,null]]' "$(costs_of)"
for i in 2 3 5 6; do printf '{\n  "total": {"cost": %s.25}\n}' "$i" >"$EP_K/c$i.json"; done
printf '{"total":{"unknown":true}}' >"$EP_K/c4.json"
six="$(show_jq)"
check_eq "six lanes with a cost start no more jq than one ($one and $six)" "$one" "$six"
check_eq "the sums of six lanes" '[["race-1",6.73,false],["race-2",11.5,true]]' "$(costs_of)"
printf '{ cut' >"$EP_K/c2.json"; : >"$EP_K/c5.json"; printf '[1]' >"$EP_K/c6.json"
check_eq "a cost file that cannot be read counts for nothing, the others still do" '[["race-1",4.48,false],["race-2",0,true]]' "$(costs_of)"

# the sections below have their own state folder (ep takes it from EP_STATE) and repository
EP_D="$EP_TMP/lab"
git init -q -b main "$EP_D" && git -C "$EP_D" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
fresh() { EP_STATE="$EP_TMP/state-$1/herdr-graph/epics"; }
states() { ejq '[.initiatives[0].state, .epics[0].state]'; }
age() { yq -i "$1.closed_at = \"2020-01-01T00:00:00Z\"" "$EP_STATE/epics.yaml"; }   # yq path of a row

echo "== epics: an epic that opens again opens its closed initiative =="
fresh reopen
epic make initiative --name Grow >/dev/null
epic make epic --name Echo --done x --initiative grow >/dev/null
epic close echo >/dev/null; epic close grow >/dev/null
n="$(hist)"
newlane "$EP_D" e1 --input epic=echo >/dev/null
check_eq "a new lane opens the epic and its initiative" '["open","open"]' "$(states)"
check_eq "a new lane opens both: no closed_at is left" '[false,false]' "$(ejq '[.initiatives[0], .epics[0] | has("closed_at")]')"
check_eq "a new lane opens both: one history line" "$((n + 1))" "$(hist)"
epic undo >/dev/null
check_eq "one undo closes both again" '["closed","closed"]' "$(states)"
check_eq "one undo: the lane is out" "null" "$(ljq "$EP_D" e1 '.inputs.epic')"
n="$(hist)"
epic open echo >/dev/null
check_eq "open E opens the epic and its initiative" '["open","open"]' "$(states)"
check_eq "open E: one history line" "$((n + 1))" "$(hist)"
epic undo >/dev/null
check_eq "one undo of open E closes both again" '["closed","closed"]' "$(states)"
lane "$EP_D" set --lane e1 --key epic --value echo >/dev/null
check_eq "a lane that moves in opens both" '["open","open"]' "$(states)"

echo "== epics: show hides no open work =="
ticks "$EP_D"
yq -i '.initiatives[0].state = "closed"' "$EP_STATE/epics.yaml"; age '.initiatives[0]'
out="$(epic show)"
check "show: an initiative closed long ago with an open epic" "INITIATIVE grow · Grow · closed" "$out"
check "show: the open epic in it" "EPIC echo · Echo · working" "$out"
check "show: the lane of that epic" "working  e1" "$out"
yq -i '.epics[0].state = "closed"' "$EP_STATE/epics.yaml"; age '.epics[0]'
out="$(epic show)"
check "show: an epic closed long ago with an open lane, in its initiative" "EPIC echo · Echo · closed" "$out"
check "show: the open lane of the closed epic" "working  e1" "$out"
yq -i 'del(.epics[0].initiative)' "$EP_STATE/epics.yaml"
out="$(epic show)"
check "show: the same epic with no initiative" "EPIC echo · Echo · closed" "$out"
check_absent "show: an initiative closed long ago with no open work stays hidden" "INITIATIVE grow" "$out"

echo "== epics: a restore lifts the pauses of the parks that it removes =="
for how in present lost broken; do
    fresh "park-$how"
    epic make epic --name First --done x >/dev/null
    t="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    sleep 1
    epic make epic --name Golf --done x >/dev/null
    newlane "$EP_D" "p-$how" --input epic=golf --queued --after user --branch "feat/p-$how" >/dev/null
    newlane "$EP_D" "u-$how" --input epic=golf --queued --after user --branch "feat/u-$how" >/dev/null
    lane "$EP_D" pause --lane "u-$how" --value pause --text "wait for me" >/dev/null
    epic park golf >/dev/null
    check_eq "$how: the park pauses the lane" '"epic golf is parked"' "$(ljq "$EP_D" "p-$how" '.paused.text')"
    case "$how" in lost) rm -f "$EP_STATE/epics.yaml" ;; broken) printf 'epics: [oops\n' >"$EP_STATE/epics.yaml" ;; esac
    epic restore --at "$t" >/dev/null
    check_eq "$how: the restore removed the epic" '["first"]' "$(ejq '[.epics[].id]')"
    check_eq "$how: the pause of its park is lifted" "null" "$(ljq "$EP_D" "p-$how" '.paused')"
    check_eq "$how: the pause of the user stays" '"wait for me"' "$(ljq "$EP_D" "u-$how" '.paused.text')"
done

echo "== epics: undo of a restore gives the same order =="
fresh order
ids() { ejq '[[.initiatives[].id], [.epics[].id]]'; }
epic make initiative --name Alto >/dev/null
epic make epic --name Alpha --done x >/dev/null
t="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
sleep 1
for x in Kilo Juliet Iota; do epic make initiative --name "$x" >/dev/null; done
for x in Delta Bravo Charlie; do epic make epic --name "$x" --done x >/dev/null; done
epic order charlie --first >/dev/null
was="$(ejq .)"
check_eq "the order before the restore" '[["alto","kilo","juliet","iota"],["charlie","alpha","delta","bravo"]]' "$(ids)"
epic restore --at "$t" >/dev/null
check_eq "the restore removes three of each" '[["alto"],["alpha"]]' "$(ids)"
out="$(epic undo)"; rc=$?
check_rc "undo of the restore: exit 0" 0 "$rc"
check_eq "undo of the restore: the same rows in the same order" "$was" "$(ejq .)"
n="$(hist)"
epic restore --at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >/dev/null
check_eq "a restore to the present time changes nothing" "$was" "$(ejq .)"
check_eq "a restore to the present time: no history line" "$n" "$(hist)"
epic restore --at 2020-01-01 >/dev/null
check_eq "a restore to a time before every epic: empty" '[[],[]]' "$(ids)"
epic undo >/dev/null
check_eq "undo of it: the same order" "$was" "$(ejq .)"
epic undo >/dev/null
check_eq "undo again: the order before --first" '["alpha","delta","bravo","charlie"]' "$(ejq '[.epics[].id]')"
check_eq "the history still validates" "" "$(valid epicsHistory <"$EP_STATE/history.jsonl")"
# a line of the first format: the order holds only the ids that are in both lists
yq -i '.epics = [.epics[1], .epics[0]]' "$EP_STATE/epics.yaml"
printf '%s\n' '{"n":99,"at":"2026-01-01T00:00:00Z","op":"restore","text":"an old line","changes":[{"kind":"epic","id":"gone","old":{"id":"gone","name":"Gone","state":"open"},"new":null},{"kind":"order","of":"epic","old":["alpha","delta"],"new":["delta","alpha"]}]}' >>"$EP_STATE/history.jsonl"
epic undo >/dev/null
check_eq "an old history line is still undone" '["alpha","delta","gone"]' "$(ejq '[.epics[].id]')"

echo "== epics: a failed write is an error =="
fresh write
mkdir -p "$EP_TMP/badyq"
# fails only for the epics file: lane files are written
cat >"$EP_TMP/badyq/yq" <<SH
#!/usr/bin/env bash
case " \$* " in *" -o=yaml "*)
    in="\$(cat)"
    case "\$in" in *'"initiatives"'*) exit 1 ;; esac
    printf '%s' "\$in" | "$(command -v yq)" "\$@"; exit ;;
esac
exec "$(command -v yq)" "\$@"
SH
chmod +x "$EP_TMP/badyq/yq"
bad() { (PATH="$EP_TMP/badyq:$PATH"; "$@"); }
three() { cat "$EP_STATE/epics.yaml" "$EP_STATE/epics.json" "$EP_STATE/history.jsonl" 2>&1; }
epic make epic --name Alpha --done x >/dev/null
t="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
sleep 1
epic make epic --name Bravo --done x >/dev/null
before="$(three)"
out="$(bad epic rename alpha --name Broken)"; rc=$?
check_rc "rename with a failed write: exit 1" 1 "$rc"
check "rename with a failed write: says so" "could not write" "$out"
check_absent "rename with a failed write: no EPIC line" "EPIC alpha" "$out"
check_eq "rename with a failed write: the three files are as before" "$before" "$(three)"
out="$(bad epic restore --at "$t")"; rc=$?
check_rc "restore with a failed write: exit 1" 1 "$rc"
check_absent "restore with a failed write: not RESTORED" "RESTORED" "$out"
check_eq "restore with a failed write: the three files are as before" "$before" "$(three)"
out="$(bad epic undo)"; rc=$?
check_rc "undo with a failed write: exit 1" 1 "$rc"
check_eq "undo with a failed write: the three files are as before" "$before" "$(three)"
epic close alpha >/dev/null
before="$(three)"
out="$(bad newlane "$EP_D" w1 --input epic=alpha)"; rc=$?
check_rc "a lane with a failed write of the epics: it starts" 0 "$rc"
check "a lane with a failed write of the epics: a warning" "WARNING: the epic of lane w1 is not in the history" "$out"
check_eq "a lane with a failed write of the epics: the three files are as before" "$before" "$(three)"
rm -f "$EP_STATE/epics.yaml"
before="$(three)"
out="$(bad epic restore --at "$t")"; rc=$?
check_rc "restore of a lost file with a failed write: exit 1" 1 "$rc"
check_eq "restore of a lost file with a failed write: nothing is written" "$before" "$(three)"

echo "== epics: a history line that cannot be added =="
fresh append
# a folder in the place of the history: no append works, also not for root
noappend() { mv "$EP_STATE/history.jsonl" "$EP_TMP/history.keep"; mkdir "$EP_STATE/history.jsonl"; "$@"; local rc=$?; rmdir "$EP_STATE/history.jsonl"; mv "$EP_TMP/history.keep" "$EP_STATE/history.jsonl"; return "$rc"; }
mkdir -p "$EP_STATE/history.jsonl"
out="$(epic make epic --name First --done x)"; rc=$?
check_rc "the first epic with no history line: exit 1" 1 "$rc"
check_eq "the first epic with no history line: no file is left" "history.jsonl" "$(ls "$EP_STATE")"
rmdir "$EP_STATE/history.jsonl"
epic make epic --name Alpha --done x >/dev/null
t="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
sleep 1
epic make epic --name Bravo --done x >/dev/null
before="$(three)"
out="$(noappend epic rename alpha --name Broken)"; rc=$?
check_rc "rename with no history line: exit 1" 1 "$rc"
check "rename with no history line: says so" "could not write" "$out"
check_eq "rename with no history line: the three files are as before" "$before" "$(three)"
check_eq "rename with no history line: no other file is left" "" "$(find "$EP_STATE" -name "*.old" -o -name "*.yaml.*" -o -name "*.json.*")"
out="$(noappend epic restore --at 2020-01-01)"; rc=$?
check_rc "restore with no history line: exit 1" 1 "$rc"
check_eq "restore with no history line: the three files are as before" "$before" "$(three)"
newlane "$EP_D" h1 --input epic=alpha >/dev/null
before="$(three)"
# the undo must read the history, so the file is only read-only (root can still write it: no check then)
chmod 444 "$EP_STATE/history.jsonl"
if [ ! -w "$EP_STATE/history.jsonl" ]; then
    out="$(epic undo)"; rc=$?
    check_rc "undo with no history line: exit 1" 1 "$rc"
    check_eq "undo with no history line: the lane has its epic" '"alpha"' "$(ljq "$EP_D" h1 '.inputs.epic')"
    check_eq "undo with no history line: the three files are as before" "$before" "$(three)"
    for how in lost broken; do
        if [ "$how" = lost ]; then rm -f "$EP_STATE/epics.yaml"; else printf 'epics: [oops\n' >"$EP_STATE/epics.yaml"; fi
        out="$(epic restore --at "$t")"; rc=$?
        check_rc "$how: restore with no history line: exit 1" 1 "$rc"
        check "$how: restore with no history line: says what stays" "the list is now as the history has it last, not as at $t" "$out"
        check_eq "$how: restore with no history line: the last known list" '["alpha","bravo"]' "$(ejq '[.epics[].id]')"
    done
fi
chmod 644 "$EP_STATE/history.jsonl"
out="$(epic undo)"; rc=$?
check_rc "after it, undo works: exit 0" 0 "$rc"
check_eq "after it, undo works: the lane is out" "null" "$(ljq "$EP_D" h1 '.inputs.epic')"

echo "== epics: an undo that stops after it moved the lane =="
fresh half
mkdir -p "$EP_TMP/midyq"
# $EP_TMP/during runs once, while a lane file is written; with $EP_TMP/nowrite no YAML is written
cat >"$EP_TMP/midyq/yq" <<SH
#!/usr/bin/env bash
case " \$* " in *" -o=yaml "*)
    [ ! -f "$EP_TMP/nowrite" ] || exit 1
    in="\$(cat)"
    if [ -f "$EP_TMP/during" ]; then mv "$EP_TMP/during" "$EP_TMP/during.run"; bash "$EP_TMP/during.run" >/dev/null 2>&1 </dev/null; fi
    printf '%s' "\$in" | "$(command -v yq)" "\$@"; exit ;;
esac
exec "$(command -v yq)" "\$@"
SH
chmod +x "$EP_TMP/midyq/yq"
# mid COMMAND: epic.sh undo while COMMAND runs; a run that did not start COMMAND fails its check
mid() { printf '%s\n' "$1" >"$EP_TMP/during"; (PATH="$EP_TMP/midyq:$PATH"; epic undo); }
undos() { grep -c '"op":"undo"' "$EP_STATE/history.jsonl"; }
epic make epic --name C1 --done x >/dev/null
newlane "$EP_D" z --input epic=c1 >/dev/null
out="$(mid "bash '$PLUGIN/scripts/epic.sh' make epic --name Other --done x")"; rc=$?
check_rc "another writer during the undo: refused (6)" 6 "$rc"
check "another writer during the undo: says so" "NOT UNDONE: lane z in epic c1" "$out"
check "another writer during the undo: the lane is back" "lane z is back in epic c1" "$out"
check_absent "another writer during the undo: no advice to undo again" "undo again" "$out"
check_eq "another writer during the undo: the lane has its epic" '"c1"' "$(ljq "$EP_D" z '.inputs.epic')"
check_eq "another writer during the undo: its epic is there" '["c1","other"]' "$(ejq '[.epics[].id]')"
check_eq "another writer during the undo: no history line of the undo" "0" "$(undos)"
epic undo >/dev/null
check_eq "the next undos work: first the other epic" '["c1"] "c1"' "$(ejq '[.epics[].id]') $(ljq "$EP_D" z '.inputs.epic')"
out="$(mid "yq -i '.epics[0].state = \"closed\"' '$EP_STATE/epics.yaml'")"; rc=$?
check_rc "another writer closes the epic during the undo: refused (6)" 6 "$rc"
check_eq "another writer closes the epic: the lane is back and opens it" '"c1" "open"' "$(ljq "$EP_D" z '.inputs.epic') $(ejq '.epics[0].state')"
fresh half2
epic make epic --name K1 --done x >/dev/null
newlane "$EP_D" y >/dev/null; newlane "$EP_D" x >/dev/null; shut "$EP_D" x
epic close k1 >/dev/null
# the lane opens the epic, so the undo writes the lane and the list
lane "$EP_D" set --lane y --key epic --value k1 >/dev/null
before="$(three)"
out="$(bad epic undo)"; rc=$?
check_rc "the epics are not written after the lane: exit 1" 1 "$rc"
check_eq "the epics are not written after the lane: the lane has its epic" '"k1"' "$(ljq "$EP_D" y '.inputs.epic')"
check_eq "the epics are not written after the lane: the three files are as before" "$before" "$(three)"
sleep 60 & EP_PID=$!
out="$(mid "mkdir -p '$EP_STATE/.lock'; echo $EP_PID >'$EP_STATE/.lock/pid'")"; rc=$?
kill "$EP_PID" 2>/dev/null; wait "$EP_PID" 2>/dev/null
rm -rf "${EP_STATE:?}/.lock"
check_rc "a busy lock after the lane: exit 1" 1 "$rc"
check "a busy lock after the lane: says who holds it" "LOCKED" "$out"
check_eq "a busy lock after the lane: the lane has its epic" '"k1"' "$(ljq "$EP_D" y '.inputs.epic')"
check_eq "a busy lock after the lane: the three files are as before" "$before" "$(three)"
out="$(mid "touch '$EP_TMP/nowrite'")"; rc=$?
rm -f "$EP_TMP/nowrite"
check_rc "a lane that cannot be put back: exit 1" 1 "$rc"
check "a lane that cannot be put back: named with its epic" "NOT PUT BACK: lane y was in epic k1" "$out"
check_absent "a lane that cannot be put back: no advice to undo again" "undo again" "$out"
lane "$EP_D" set --lane y --key epic --value k1 >/dev/null
# nowrite COMMAND...: no YAML file is written meanwhile
nowrite() { touch "$EP_TMP/nowrite"; (PATH="$EP_TMP/midyq:$PATH"; "$@"); local rc=$?; rm -f "$EP_TMP/nowrite"; return "$rc"; }
before="$(three)"
out="$(nowrite lane "$EP_D" set --lane y --key epic --value "")"; rc=$?
check_rc "set --key epic with a failed lane write: exit 1" 1 "$rc"
out="$(nowrite newlane "$EP_D" w2 --input epic=k1)"; rc=$?
check_rc "new with a failed lane write: exit 1" 1 "$rc"
lane "$EP_D" set --lane x --closed --key epic --value k1 >/dev/null
before2="$(three)"
out="$(nowrite lane "$EP_D" restore --lane x)"; rc=$?
check_rc "restore of a lane with a failed write: exit 1" 1 "$rc"
check_eq "restore of a lane with a failed write: the closed lane stays" '"k1"' "$(ljq "$EP_D" closed/x '.inputs.epic')"
check_eq "a failed lane write: the history of the epics has no line of it" "$before2" "$(three)"
epic undo >/dev/null
check_eq "a failed lane write of set and new: no line either" "$(grep -c . <<<"$before")" "$(($(grep -c . <<<"$before2") - 1))"
lane "$EP_D" set --lane x --closed --key epic --value k1 >/dev/null
before="$(three)"
out="$(mid "bash '$PLUGIN/scripts/epic.sh' rename k1 --name C2")"; rc=$?
check_rc "another writer during the undo of a closed lane: refused (6)" 6 "$rc"
check_eq "another writer during the undo of a closed lane: it has its epic" '"k1"' "$(ljq "$EP_D" closed/x '.inputs.epic')"
epic undo >/dev/null
lane "$EP_D" set --lane x --closed --key epic --value "" >/dev/null
out="$(mid "bash '$PLUGIN/scripts/epic.sh' rename k1 --name C3")"; rc=$?
check_rc "a lane that had no epic: refused (6)" 6 "$rc"
check "a lane that had no epic: says so" "lane x is back in no epic" "$out"
check_eq "a lane that had no epic: it has none" "null" "$(ljq "$EP_D" closed/x '.inputs.epic')"

echo "== epics: two epics of one name =="
fresh names
epic make epic --name Foxtrot --done x >/dev/null
epic close foxtrot >/dev/null
epic make epic --name Foxtrot --done x >/dev/null
out="$(epic open foxtrot)"; rc=$?
check_rc "open a closed epic whose name is used again: refused (6)" 6 "$rc"
check "open a closed epic whose name is used again: names the other" "EPIC EXISTS: foxtrot-2" "$out"
check_eq "open a closed epic whose name is used again: still closed" '["closed","open"]' "$(ejq '[.epics[].state]')"
newlane "$EP_D" f1 --input epic=foxtrot >/dev/null
check_eq "a lane is never stopped: it opens the epic by its id" '["open","open"]' "$(ejq '[.epics[].state]')"
out="$(epic show Foxtrot)"; rc=$?
check_rc "show a name of two epics: refused (6)" 6 "$rc"
check "show a name of two epics: says so" "TWO OF THAT NAME: Foxtrot; use the id" "$out"
check "show by the id still works" "EPIC foxtrot · Foxtrot" "$(epic show foxtrot)"
newlane "$EP_D" f2 >/dev/null
out="$(lane "$EP_D" set --lane f2 --key epic --value Foxtrot)"; rc=$?
check_rc "set --key epic with a name of two epics: refused (6)" 6 "$rc"
check "set --key epic with a name of two epics: says so" "TWO OF THAT NAME: Foxtrot; use the id" "$out"
check_eq "set --key epic with a name of two epics: the lane stays" "null" "$(ljq "$EP_D" f2 '.inputs.epic')"
out="$(newlane "$EP_D" f3 --input epic=Foxtrot)"; rc=$?
check_rc "new with a name of two epics: the lane starts" 0 "$rc"
check "new with a name of two epics: says so" "WARNING: TWO OF THAT NAME: Foxtrot; use the id" "$out"
check_eq "new with a name of two epics: in none of them" "null" "$(ljq "$EP_D" f3 '.inputs.epic')"
epic make initiative --name Tango >/dev/null; epic close tango >/dev/null
epic make initiative --name Tango >/dev/null
out="$(epic open tango)"; rc=$?
check_rc "open a closed initiative whose name is used again: refused (6)" 6 "$rc"
out="$(epic make epic --name Uniform --done x --initiative tango)"; rc=$?
check_rc "make in a closed initiative whose name is used again: refused (6)" 6 "$rc"
out="$(epic set foxtrot-2 --initiative tango)"; rc=$?
check_rc "set to a closed initiative whose name is used again: refused (6)" 6 "$rc"
epic rename tango-2 --name Samba >/dev/null
epic make epic --name Victor --done x --initiative tango >/dev/null
epic close victor >/dev/null; epic close tango >/dev/null
epic rename tango-2 --name Tango >/dev/null
out="$(epic open victor)"; rc=$?
check_rc "open an epic whose closed initiative has a used name: refused (6)" 6 "$rc"
epic make epic --name Whisky --done x >/dev/null; epic close whisky >/dev/null
epic make initiative --name Whisky >/dev/null
check "an id finds its row, also when another kind has that name" "EPIC whisky · done when y" "$(epic set whisky --done y)"
check "a name finds the open row, not the closed one of another kind" "INITIATIVE whisky-2 · Scotch" "$(epic rename Whisky --name Scotch)"

echo "== epics: a new lane with no --input epic =="
EP_KEEP="$EP_STATE" EP_STATE="$EP_TMP/fit/state/herdr-graph/epics" EP_C="$EP_TMP/fit/pay"
git init -q -b main "$EP_C" && git -C "$EP_C" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
out="$(lane "$EP_C" new --lane quiet --pattern solo --idea "make checkout faster" --gate true)"; rc=$?
check_rc "no open epic: the lane starts (0)" 0 "$rc"
check_absent "no open epic: no epic line" "EPIC" "$out"
epic make epic --name "Fast checkout" --done "A buyer pays in one step" >/dev/null
epic make epic --name "New look" --done "Each page has the new colours" >/dev/null
out="$(lane "$EP_C" new --lane pay-step --pattern solo --idea "make checkout faster" --gate true)"; rc=$?
check_rc "an epic fits: the lane starts (0)" 0 "$rc"
check "an epic fits: says which and why" "EPIC CHOSEN pay-step: no --input epic; the idea shares checkout, step with epic fast-checkout" "$out"
check_eq "an epic fits: .inputs.epic" '"fast-checkout"' "$(ljq "$EP_C" pay-step '.inputs.epic')"
out="$(lane "$EP_C" new --lane readme --pattern solo --idea "fix a typo in the readme" --gate true)"; rc=$?
check_rc "no epic fits: the lane starts (0)" 0 "$rc"
check "no epic fits: says so" "NO EPIC FIT readme: no --input epic, and no open epic clearly fits; ask the user or leave it in no epic (under AFK: leave it)" "$out"
check "no epic fits: names the open epics" "epic fast-checkout · Fast checkout"$'\n'"epic new-look · New look" "$out"
check_eq "no epic fits: no epic" "null" "$(ljq "$EP_C" readme '.inputs.epic')"
out="$(lane "$EP_C" new --lane both --pattern solo --idea "checkout with the new look" --gate true)"
check "two epics fit as well: none is chosen" "NO EPIC FIT both" "$out"
check_eq "two epics fit as well: no epic" "null" "$(ljq "$EP_C" both '.inputs.epic')"
out="$(lane "$EP_C" new --lane plain --pattern solo --idea "make checkout faster" --gate true --input epic=none)"; rc=$?
check_rc "epic=none: the lane starts (0)" 0 "$rc"
check_absent "epic=none: no epic line" "EPIC" "$out"
check_eq "epic=none: no epic" "null" "$(ljq "$EP_C" plain '.inputs.epic')"
EP_STATE="$EP_KEEP"

echo "== epics: the skill, the router and the contract =="
sk="$(cat "$PLUGIN/skills/epic/SKILL.md" 2>/dev/null)"
rt="$(cat "$PLUGIN/references/router.md")"
vc="$(cat "$PLUGIN/references/view-contract.md")"
for c in make rename merge order park open close undo restore show; do check "skill: epic.sh $c" "epic.sh\" $c" "$sk"; done
check "skill: 'task' is the user's word for lane" "a task is a lane" "$sk"
check "skill: the request of [set up epics] in the panel" "Epics setup request v1" "$sk"
check "skill: the panel sends that name" "Epics setup request v1" "$(cat "$PLUGIN/panel/src/model/epics-message.ts")"
check "router: one answer for the list of an epic" "One answer settles the lane types of every lane in the list" "$rt"
check "router: the rule outside a list stays" "One lane type question per lane" "$rt"
check "router: small repairs get no epic" "small repair" "$rt"
check "router: what is next names the closeable epics" 'Closeable: Faster checkout' "$rt"
check "router: start task X is a new lane of any type" "start task: X" "$rt"
check "router: the lane type task keeps its name" 'lane type `task`' "$rt"
check "router: under AFK a list is a tier 2 choice with a second opinion" 'Under AFK a list is a split of work into lanes: decide it as a tier 2 `choice` with a fresh second opinion' "$rt"
check "contract: the file" '`view-epics.json`' "$vc"
check "contract: the show object" "epicsShow" "$vc"
check "README: the Epics section" "## Epics" "$(cat "$PLUGIN/README.md")"
check "orchestrate: reads the epic rules" "Epics" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"

rm -rf "${EP_TMP:?}"
unset -f ep epic lane lf ljq ejq hist newlane shut ticks valid ep_cost show_jq costs_of fresh states age ids bad three noappend mid undos nowrite
