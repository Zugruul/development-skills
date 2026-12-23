#!/usr/bin/env bash
# section-lanetypewhy.sh -- sourced by run-tests.sh; do not run standalone.
# The right lane type each time, with a reason: lane.sh new refuses hotfix without the user's words
# (--words), warns about fast without them, about a type with no reason (--why) and about a gate that
# no node runs (GATE UNUSED); the lane file, view.json and the resume block keep and show both; the
# scripts that start lanes themselves pass them on; the router, AFK and summary rules say it.
# shellcheck disable=SC2016  # the backticks are text in the skills and references
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

W_TMP="$(mktemp -d)"
W_REPO="$W_TMP/repo"
W_DIR="$W_REPO/.git/herdr-graph"
git init -q -b main "$W_REPO" && git -C "$W_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '{}' >"$W_TMP/state.json"
data_rules_none "$W_TMP/config"
w() { local s="$1"; shift; (cd "$W_REPO" && XDG_CONFIG_HOME="$W_TMP/config" XDG_STATE_HOME="$W_TMP/xdg" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$W_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 GRAPH_GH=/nonexistent bash "$PLUGIN/scripts/$s.sh" "$@"); }
wn() { w lane new --repo "$W_REPO" --idea "fix the total" "$@"; }
wl() { yq -r "$2" "$W_DIR/$1.yaml"; }

echo "== lane type reason: hotfix needs the user's words =="
out="$(wn --lane h0 --pattern hotfix --why "it is quick" 2>&1)"; rc=$?
check_rc "hotfix without words is refused" 6 "$rc"
check "the refusal names the option" "--words \"<the user's words>\"" "$out"
check "and solo as the normal type" "the normal type is solo" "$out"
check_rc "nothing is stored" 1 "$(if [ -e "$W_DIR/h0.yaml" ]; then echo 0; else echo 1; fi)"
out="$(wn --lane h0 --pattern hotfix --words "   " 2>&1)"; rc=$?
check_rc "blank words are no words" 6 "$rc"
out="$(wn --lane h0 --pattern hotfix --pattern-file "$PLUGIN/patterns/hotfix.yaml" 2>&1)"; rc=$?
check_rc "a pattern file under the name hotfix needs them too" 6 "$rc"
out="$(wn --lane h0 --pattern hotfix --words "password=hunter22" 2>&1)"; rc=$?
check_rc "words that look like a secret are refused" 2 "$rc"
check_rc "still nothing is stored" 1 "$(if [ -e "$W_DIR/h0.yaml" ]; then echo 0; else echo 1; fi)"
out="$(wn --lane h1 --pattern hotfix --words "urgent: land it
now" --why "the user asked for a hotfix" 2>&1)"; rc=$?
check_rc "with words it starts" 0 "$rc"
check_eq "the words are kept, on one line" "urgent: land it now" "$(wl h1 .type_words)"
check_eq "so is the reason" "the user asked for a hotfix" "$(wl h1 .type_why)"
check "the start line shows type, reason and words" "TYPE h1 hotfix: the user asked for a hotfix (words: \"urgent: land it now\")" "$out"
check_absent "no warning" "WARNING" "$out"

echo "== lane type reason: warnings, never a stop =="
out="$(wn --lane f1 --pattern fast --gate "git status" --why "a small fix" 2>&1)"; rc=$?
check_rc "fast without words starts" 0 "$rc"
check "with a warning" "WARNING: FAST WITHOUT WORDS" "$out"
out="$(wn --lane f2 --pattern fast --gate "git status" --why "a small fix" --words "make it fast" 2>&1)"
check_absent "fast with words: none" "WARNING" "$out"
out="$(wn --lane s1 --pattern solo --gate "git status" --why "a change in one area" 2>&1)"
check "the start line of solo" "TYPE s1 solo: a change in one area" "$out"
check_absent "solo with a reason: no warning" "WARNING" "$out"
out="$(wn --lane s2 --pattern solo --gate "git status" 2>&1)"; rc=$?
check_rc "a type without a reason starts" 0 "$rc"
check "with a warning" "WARNING: NO REASON" "$out"
check_eq "no empty field is stored" "false" "$(wl s2 'has("type_why") or has("type_words")')"
check_eq "the first line stays the lane line" "LANE s3 $W_DIR/s3.yaml" "$(wn --lane s3 --pattern investigate 2>/dev/null | head -1)"
out="$(wn --lane g1 --pattern investigate --gate "git status" --why "a question" 2>&1)"; rc=$?
check_rc "a gate that no node runs does not stop the lane" 0 "$rc"
check "but it is named" "WARNING: GATE UNUSED: investigate has no gate node" "$out"
check_absent "a type with a gate node: no such warning" "GATE UNUSED" "$(wn --lane g2 --pattern solo --gate "git status" 2>&1)"

echo "== lane type reason: the view and the resume block =="
w engine tick --repo "$W_REPO" --no-gh >/dev/null 2>&1
v="$(w status --json --repo "$W_REPO" 2>/dev/null)"
check_eq "view: the reason" "a change in one area" "$(jq -r '.[] | select(.lane == "s1") | .type_why' <<<"$v")"
check_eq "view: the words" "urgent: land it now" "$(jq -r '.[] | select(.lane == "h1") | .type_words' <<<"$v")"
check_eq "view: a lane without them has empty texts" "[]" "$(jq -r '.[] | select(.lane == "s2") | "[\(.type_why)\(.type_words)]"' <<<"$v")"
# an old lane file: no reason, and a lane that is closed
mkdir -p "$W_DIR/closed"
yq '.lane = "old1" | .state = "closed" | .created = "2020-01-01T00:00:00Z"' "$W_DIR/s2.yaml" >"$W_DIR/closed/old1.yaml"
out="$(w resume 2>&1)"
check "resume: the type of a lane with its reason" "  type: solo: a change in one area" "$out"
check "resume: the words too" "  type: hotfix: the user asked for a hotfix (words: \"urgent: land it now\")" "$out"
top="$(sed -n 1,20p <<<"$out")"
check "resume: the rule is near the top" "Route each idea with the router table; never copy a type from a summary" "$top"
check "resume: and the rule for the summary" 'write a start command with <type>, never with a real type' "$top"
check "resume: the last lanes with their types" "LAST LANE TYPES" "$top"
check "resume: one line per lane" "  s1 solo: a change in one area" "$top"
check "resume: an old lane says that it has no reason" "  s2 solo (no reason recorded)" "$top"
check "resume: a closed lane counts" "  old1 solo (no reason recorded)" "$out"
for i in 1 2 3 4 5; do wn --lane "n$i" --pattern investigate --why "question $i" >/dev/null 2>&1; done
last="$(w resume 2>&1 | sed -n '/^LAST LANE TYPES/,/^$/p' | grep '^  ')"
check_eq "resume: at most 10" "10" "$(grep -c . <<<"$last")"
check_absent "resume: the oldest is left out" "old1" "$last"

echo "== lane type reason: the scripts that start lanes =="
w session add --list standing --text x >/dev/null 2>&1
sf="$(w session path)"
yq -i '.queued = [{"id": 1, "lane": "mq", "text": "old idea"}]' "$sf"
out="$(w session migrate-queued --pattern hotfix 2>&1)"; rc=$?
check_rc "migrate-queued to hotfix without words moves nothing" 1 "$rc"
check "and says why" "NOT MIGRATED #1 mq: HOTFIX WITHOUT WORDS" "$out"
w session migrate-queued --pattern hotfix --words "urgent" >/dev/null 2>&1
check_eq "with words it does" "urgent" "$(wl mq .type_words)"
check_eq "and gives a reason" "true" "$(wl mq '.type_why != null')"
out="$(printf 'fix it\n' | w data-rules new-lane --repo "$W_REPO" --lane dr1 --pattern hotfix 2>&1)"; rc=$?
check_rc "data-rules new-lane: hotfix without words" 6 "$rc"
check "with the reason of the refusal" "NOT CREATED: HOTFIX WITHOUT WORDS" "$out"
printf 'fix it\n' | w data-rules new-lane --repo "$W_REPO" --lane dr1 --pattern hotfix --words "a hotfix please" --why "a live fault" >/dev/null 2>&1
check_eq "with words" "a hotfix please|a live fault" "$(wl dr1 '.type_words + "|" + .type_why')"
out="$(w ingest new --repo "$W_REPO" --source custom --instance bugs --command true --set lane-pattern=hotfix 2>&1)"; rc=$?
check_rc "ingest new: lane-pattern hotfix without words" 2 "$rc"
check "it names the option" "MISSING WORDS" "$out"
w ingest new --repo "$W_REPO" --source custom --instance bugs --command true --set lane-pattern=hotfix --words "each bug is a hotfix" >/dev/null 2>&1
check_eq "with words it keeps them" "each bug is a hotfix" "$(yq -r .words "$W_DIR/ingest/custom/bugs/lane.yaml")"
w ingest new --repo "$W_REPO" --source custom --instance chores --command true --set lane-pattern=investigate >/dev/null 2>&1
out="$(w ingest set --repo "$W_REPO" --lane ingest-chores --key lane-pattern --value hotfix 2>&1)"; rc=$?
check_rc "ingest set: the same" 2 "$rc"
w ingest set --repo "$W_REPO" --lane ingest-chores --key lane-pattern --value hotfix --words "urgent ones" >/dev/null 2>&1
check_eq "ingest set keeps the words" "urgent ones hotfix" "$(yq -r '.words + " " + .settings["lane-pattern"]' "$W_DIR/ingest/custom/chores/lane.yaml")"
check_eq "every lane.sh new of a script gives a reason" \
    "$(cat "$PLUGIN"/scripts/*.sh | grep -cE '(lane\.sh" |lane_sh |lsh |largs=\()new ')" \
    "$(grep -A3 -E '(lane\.sh" |lane_sh |lsh |largs=\()new ' "$PLUGIN"/scripts/*.sh | grep -c -- '--why ')"

echo "== lane type reason: AFK and the texts =="
w session afk on >/dev/null 2>&1
check "the choice of a type is a tier 1 decision" "DECIDED" "$(w decide add --tier 1 --class lane-type --lane s1 --what "lane type solo" --why "a change in one area" --reversible yes --undo "force-close-lane s1" 2>&1)"
out="$(wn --lane h9 --pattern hotfix --why "AFK" 2>&1)"; rc=$?
check_rc "AFK alone never permits hotfix" 6 "$rc"
w session afk off >/dev/null 2>&1
rt="$(cat "$PLUGIN/references/router.md")" or="$(cat "$PLUGIN/skills/orchestrate/SKILL.md")" st="$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "router: with AFK off, always ask" "**AFK off: ALWAYS ask the user for the lane type**, one question for each lane" "$rt"
check "router: with AFK on, no dialog" "**AFK on: open no dialog.**" "$rt"
check "router: hotfix takes the words" '`--words "<the user'"'"'s words>"`' "$rt"
check "orchestrate: always ask" "AFK off: ALWAYS ask" "$or"
check "orchestrate: the start command has the reason" '--why "<reason>"' "$or"
check "orchestrate: the summary rule" 'with `<type>`, never with a real type' "$or"
row="$(grep -F '(`lane-type`)' <<<"$st")"
check "settings: one AFK row for the type" "router table" "$row"
check "settings: AFK never permits hotfix" 'AFK alone never permits `hotfix`' "$row"
rm -rf "${W_TMP:?}"
