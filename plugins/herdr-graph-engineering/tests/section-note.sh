#!/usr/bin/env bash
# section-note.sh -- sourced by run-tests.sh; do not run standalone.
# The user's notes (the note skill, /note): named ideas the user writes down, kept in the session
# file under `ideas` (session.sh idea add|list|show|del). A note is not a lane and starts nothing.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

NT_TMP="$(mktemp -d)"
nt() { env XDG_STATE_HOME="$NT_TMP/state" NO_COLOR=1 bash "$PLUGIN/scripts/session.sh" "$@"; }
ntj() { nt show --session notes --json | jq -c "$1"; }

echo "== note: add, append, list, show, delete =="
out="$(nt idea add --session notes --name "faster ci" --text "cache the panel bundle")"
check "add: a new note says so" "NOTE ADDED faster ci" "$out"
check "add: the note has its name and one entry" '["faster ci",1]' "$(ntj '[.ideas[0].name, (.ideas[0].entries | length)]')"
check "add: the entry keeps its text" '"cache the panel bundle"' "$(ntj '.ideas[0].entries[0].text')"
check "add: the entry has a time" "true" "$(ntj '.ideas[0].entries[0].at | test("^[0-9]{4}-")')"
out="$(nt idea add --session notes --name "faster ci" --text "and the node modules")"
check "append: the same name adds to that note" "NOTE APPENDED faster ci (2)" "$out"
check "append: still one note, two entries in order" '[1,"and the node modules"]' "$(ntj '[(.ideas | length), .ideas[0].entries[1].text]')"
nt idea add --session notes --name "dark theme" --text "try a dim palette" >/dev/null
out="$(nt idea list --session notes)"
check "list: each note with its entry count" "faster ci (2)" "$out"
check "list: the second note" "dark theme (1)" "$out"
check "list: oldest first" "faster ci" "$(head -1 <<<"$out")"
check "list --json: names and entries" '["faster ci","dark theme"]' "$(nt idea list --session notes --json | jq -c '[.[].name]')"
out="$(nt idea show --session notes --name "faster ci")"
check "show: every entry of the note" "and the node modules" "$out"
out="$(nt idea del --session notes --name "faster ci")"
check "delete: says what it removed" "NOTE DELETED faster ci" "$out"
check "delete: the other note stays" '["dark theme"]' "$(ntj '[.ideas[].name]')"
nt idea del --session notes --name "faster ci" >/dev/null 2>&1
check_rc "delete: a missing note exits 6" 6 $?
nt idea show --session notes --name nope >/dev/null 2>&1
check_rc "show: a missing note exits 6" 6 $?

echo "== note: what is refused =="
nt idea add --session notes --name "" --text x >/dev/null 2>&1
check_rc "an empty name is refused" 2 $?
nt idea add --session notes --name $'two\nlines' --text x >/dev/null 2>&1
check_rc "a name with a newline is refused" 2 $?
nt idea add --session notes --name ok >/dev/null 2>&1
check_rc "add without text is refused" 2 $?
nt idea add --session notes --name key --text "ghp_abcdefghijklmnopqrstuvwxyz0123456789" >/dev/null 2>&1
check_rc "a secret is refused" 2 $?
check "a note starts no lane and adds no NEEDS YOU item" '[0,0]' "$(ntj '[(.needs | length), (.queued | length)]')"
check "list with no session file says so" "NO NOTES" "$(nt idea list --session empty)"

echo "== note: the skill =="
NT_SKILL="$PLUGIN/skills/note/SKILL.md"
check "skill: the note skill exists" "name: note" "$(cat "$NT_SKILL" 2>/dev/null)"
check "skill: adds or appends with session.sh idea add" "session.sh\" idea add" "$(cat "$NT_SKILL" 2>/dev/null)"
check "skill: lists with session.sh idea list" "session.sh\" idea list" "$(cat "$NT_SKILL" 2>/dev/null)"
check "skill: only the user writes notes" "Only the user" "$(cat "$NT_SKILL" 2>/dev/null)"
check "skill: a note starts no lane" "starts nothing" "$(cat "$NT_SKILL" 2>/dev/null)"
check "skill: the panel shows them after CLOSED" "after CLOSED" "$(cat "$NT_SKILL" 2>/dev/null)"

[ -n "$NT_TMP" ] && [ -d "$NT_TMP" ] && rm -rf "$NT_TMP"
unset -f nt ntj
