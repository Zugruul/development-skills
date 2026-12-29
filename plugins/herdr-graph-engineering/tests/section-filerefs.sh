#!/usr/bin/env bash
# section-filerefs.sh -- sourced by run-tests.sh; do not run standalone.
# The files a question is about (src/files.sh, references/file-refs.md): one format, "LABEL | PATH" or
# "PATH", in lane.sh ask --file, session.sh add --list needs --file, report.sh --file and an agent's
# FILE: lines; view.json gives them as files [{path, kind, label?}]. open-files.sh opens them with the
# right program per system, refuses what could run, and show puts them on the screen before a dialog.
# A live ask shows the agent's NEED line, never only its report path.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

F_TMP="$(mktemp -d)"
F_REPO="$F_TMP/repo"
git init -q -b main "$F_REPO" && git -C "$F_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
F_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$F_TMP/state"
F_DIR="$F_REPO/.git/herdr-graph"
F_LOG="$F_TMP/opened.log"; : >"$F_LOG"
fr() { local s="$1"; shift; (cd "$F_REPO" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$F_TMP" HERDR_ENV=1 HERDR_GRAPH_NO_SIGNAL=1 NO_COLOR=1 HERDR_GRAPH_OPEN_CMD="$FIX/stub-open/record-open" HERDR_GRAPH_OPEN_LOG="$F_LOG" bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
fl() { fr lane show --repo "$F_REPO" --lane f --json | jq -r "$1"; }
fv() { fr status --json --repo "$F_REPO" | jq -r ".[] | select(.lane == \"f\") | $1"; }
fopened() { grep -c . "$F_LOG" || true; }
printf '%s' '{"agents": {"o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "idle"}, "a": {"name": "claude-f", "pane_id": "w1:p2", "agent": "claude", "agent_status": "working"}}}' >"$F_TMP/state.json"
fr session set --key pane --value w1:p1 >/dev/null
fr session set --key orchestrator --value graph >/dev/null
fr lane new --repo "$F_REPO" --lane f --pattern investigate --idea x --owner graph >/dev/null

A="$F_TMP/art"; mkdir -p "$A/My App.app" "$A/b dir"
for n in rain sun fog snow wind; do printf '\211PNG\r\n' >"$A/$n.png"; done
printf '# notes\n' >"$A/notes.md"
printf 'const a = 1\n' >"$A/code.js"
printf '<html></html>\n' >"$A/page.html"
printf '#!/bin/sh\ntouch "%s/ran"\n' "$F_TMP" >"$A/run.sh"; chmod +x "$A/run.sh"
printf '#!/bin/sh\ntouch "%s/ran"\n' "$F_TMP" >"$A/tool"; chmod +x "$A/tool"
printf '#!/bin/sh\n' >"$A/fake.png"
printf 'x\n' >"$A/a.desktop"; printf 'x\n' >"$A/a.lnk"; printf 'x\n' >"$A/a.bat"; printf 'MZ\n' >"$A/a.exe"; printf 'x\n' >"$A/a.ps1"; printf 'x\n' >"$A/A.BAT"
printf 'a\0b\1' >"$A/blob.bin"
printf 'pic\n' >"$A/b dir/a b;\$(touch x).png"
ln -s "$A/run.sh" "$A/link.png"
mkfifo "$A/pipe.png"

echo "== file refs: lane.sh ask --file =="
fr lane ask --person access --repo "$F_REPO" --lane f --node investigate --text "Which scene?" --option "Rain" --option "Sun" --file "Rain | $A/rain.png" --file "$A/sun.png" --file "all | $A" >/dev/null
check "each reference has its path, kind and label" "[{\"path\":\"$A/rain.png\",\"kind\":\"file\",\"label\":\"Rain\"},{\"path\":\"$A/sun.png\",\"kind\":\"file\"},{\"path\":\"$A\",\"kind\":\"folder\",\"label\":\"all\"}]" "$(fl '.questions[0].files | tojson')"
(cd "$A" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$F_TMP" HERDR_GRAPH_NO_SIGNAL=1 bash "$PLUGIN/scripts/lane.sh" ask --person access --repo "$F_REPO" --lane f --text "q2" --file sun.png >/dev/null 2>&1)
check "a relative path is kept as an absolute one" "$A/sun.png" "$(fl '.questions[1].files[0].path')"
fr lane ask --person access --repo "$F_REPO" --lane f --text "q3" --file $'ra\x1b[31min‮] | '"$A/run.sh" >/dev/null
check "control, direction and bracket characters leave the label" "ra31min" "$(fl '.questions[2].files[0].label')"
check "a script is kind blocked" "blocked" "$(fl '.questions[2].files[0].kind')"
fr lane ask --person access --repo "$F_REPO" --lane f --text "q4" --file "$A/gone.png" >/dev/null; rc=$?
check_rc "a missing file is refused" 2 "$rc"
check "and says which" "NO SUCH FILE: $A/gone.png" "$(fr lane ask --person access --repo "$F_REPO" --lane f --text q4 --file "$A/gone.png")"
for u in "https://example.com/a.png" "file://$A/rain.png" "javascript:alert(1)"; do
    fr lane ask --person access --repo "$F_REPO" --lane f --text q4 --file "$u" >/dev/null; rc=$?
    check_rc "a URL is no path: $u" 2 "$rc"
done
fr lane ask --person access --repo "$F_REPO" --lane f --text q4 --file "$A/a"$'\n'"b" >/dev/null; rc=$?
check_rc "a path with a line break is refused" 2 "$rc"
check "nothing was recorded for a refused one" "3" "$(fl '.questions | length')"
fr lane ask --person access --repo "$F_REPO" --lane f --text "an old question" --ref "$A/notes.md" >/dev/null
check "a question without references has no files" "null $A/notes.md" "$(fl '.questions[3] | "\(.files) \(.ref)"')"

echo "== file refs: view.json and its schema =="
fr engine tick --repo "$F_REPO" --lane f --no-gh >/dev/null
check "the view gives the files" "$A/rain.png Rain" "$(fv '.questions[0].files[0] | "\(.path) \(.label)"')"
check "an old question has no files field" "false" "$(fv '.questions[] | select(.text == "an old question") | has("files")')"
check_eq "the entry matches the contract" "" "$(fr status --json --repo "$F_REPO" | jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def view -f "$PLUGIN/tests/view-schema.jq" 2>&1)"

echo "== file refs: session.sh add --list needs --person access --file =="
fr session add --list needs --person access --title "Look" --text "Look at the scenes" --file "rain | $A/rain.png" --file "$A" >/dev/null
check "the need keeps them in the same form" "[{\"path\":\"$A/rain.png\",\"kind\":\"file\",\"label\":\"rain\"},{\"path\":\"$A\",\"kind\":\"folder\"}]" "$(fr session show --json | jq -c '.needs[0].files')"
fr session add --list needs --person access --text "old" >/dev/null
check "a need without references is as before" "false" "$(fr session show --json | jq '.needs[1] | has("files")')"
fr session add --list notes --text "n" --file "$A" >/dev/null; rc=$?
check_rc "--file is only for needs" 2 "$rc"
fr session add --list needs --person access --text "n" --file "$A/gone.png" >/dev/null; rc=$?
check_rc "a missing file is refused there too" 2 "$rc"

echo "== file refs: the live ask of an agent =="
fclaim() { bash -c '. "$1/scripts/src/result.sh"; '"$1"' investigate "$2"' _ "$PLUGIN" "$2"; }
F_NEED="NEED DECISION: Do you approve these two scenes, or should I adjust the colours?"
m="The scenes are ready.

$F_NEED
FILE: rain | $A/rain.png
FILE: $A/b dir/a b;\$(touch x).png

NODE investigate RESULT: question $F_TMP/report.md"
out="$(fclaim message_claim "$m")"
check "a final message: the NEED line is the ask, without the FILE lines" "$F_NEED" "$(jq -r .ask <<<"$out")"
check "and its FILE lines are the files" "rain:$A/rain.png, :$A/b dir/a b;\$(touch x).png" "$(jq -r '.files | map("\(.label // ""):\(.path)") | join(", ")' <<<"$out")"
out="$(fclaim screen_claim "⏺ $F_NEED

  FILE: rain | $A/rai
  n.png
  FILE: https://example.com/x.png

  NODE investigate RESULT: question $F_TMP/report.md")"
check "a screen: a path the terminal wrapped is joined again" "$A/rain.png" "$(jq -r '.files | map(.path) | join(",")' <<<"$out")"
out="$(fclaim screen_claim "⏺ Which one?
  FILE: $A/sun.png")"
check "no RESULT line: the question and its file" "Which one? $A/sun.png" "$(jq -r '"\(.ref) \(.files[0].path)"' <<<"$out")"
check "no FILE line, no files" "false" "$(fclaim message_claim "Keep it?" | jq 'has("files")')"
check "a template is no file" "false" "$(fclaim message_claim "Keep it?
FILE: <label> | <path>" | jq 'has("files")')"
# the words of the agent stay: a FILE line counts as absent, and only the rest of a wrapped path goes with it
out="$(fclaim message_claim "NEED DECISION: Which one?
FILE: option A | $A/rain.png
Option B deletes the old data.
NODE investigate RESULT: question $F_TMP/report.md")"
check_eq "a message: a sentence under a FILE line stays in the ask" "NEED DECISION: Which one? Option B deletes the old data. $A/rain.png" "$(jq -r '"\(.ask) \(.files[0].path)"' <<<"$out")"
out="$(fclaim screen_claim "⏺ NEED DECISION: Which one?
  FILE: option A | $A/rain.png
  Option B deletes the old data.
  NODE investigate RESULT: question $F_TMP/report.md")"
check_eq "a screen: the same" "NEED DECISION: Which one? Option B deletes the old data. $A/rain.png" "$(jq -r '"\(.ask) \(.files[0].path)"' <<<"$out")"
out="$(fclaim screen_claim "⏺ NEED DECISION: Which one?
  FILE: option A | $A/rai
  n.png
  Option B deletes the old data.")"
check_eq "a screen: the rest of a wrapped path goes, the sentence under it stays" "NEED DECISION: Which one? Option B deletes the old data. $A/rain.png" "$(jq -r '"\(.ref) \(.files[0].path)"' <<<"$out")"
out="$(fclaim screen_claim "⏺ NEED DECISION: Which one?
  FILE: $A/no-such-fol
  der/gone.png")"
check_eq "a screen: the rest of a wrapped path that is gone is no word of the ask" "NEED DECISION: Which one? $A/no-such-folder/gone.png" "$(jq -r '"\(.ref) \(.files[0].path)"' <<<"$out")"
out="$(fclaim message_claim "NEED DECISION: Which one?
FILE: $A/gone.png
Option B deletes the old data.")"
check_eq "a message: a missing file is kept, and so is the sentence" "NEED DECISION: Which one? Option B deletes the old data. $A/gone.png" "$(jq -r '"\(.ref) \(.files[0].path)"' <<<"$out")"
# the symptom: the agent prints its NEED line, reports its report path, and ends
printf '# report\n' >"$F_TMP/report.md"
fr lane node --repo "$F_REPO" --lane f --node investigate --status running --agent claude-f >/dev/null
printf '%s' "⏺ The scenes are ready.

⏺ $F_NEED

  FILE: rain | $A/rain.png

⏺ Bash(bash report.sh --lane f --node investigate --result question
      --ref $F_TMP/report.md)
  ⎿  Running…" | jq -Rs --slurpfile s "$F_TMP/state.json" '. as $t | $s[0] | .agents.a.screen = $t' >"$F_TMP/state2.json" && mv "$F_TMP/state2.json" "$F_TMP/state.json"
fr report --repo "$F_REPO" --lane f --node investigate --result question --ref "$F_TMP/report.md" >/dev/null
check "report.sh without --ask reads the NEED line from the agent's screen" "$F_NEED" "$(fv '.asks[0].text')"
check "and its files" "rain $A/rain.png" "$(fv '.asks[0].files[0] | "\(.label) \(.path)"')"
run="$(fl .nodes.investigate.run)"
printf '%s' '{"last_assistant_message":"NODE investigate RESULT: question '"$F_TMP"'/report.md"}' | HERDR_PANE_ID=w1:p2 fr hook stop >/dev/null
check "the Stop hook after it keeps both in its claim" "stop-hook $F_NEED rain" "$(jq -r '"\(.source) \(.ask) \(.files[0].label)"' "$F_DIR/claims/f/investigate.json")"
fr report --repo "$F_REPO" --lane f --node investigate --result question --run "$run" --ref "$F_TMP/report.md" --ask "NEED DECISION: Option A or option B?" --file "option A | $A/rain.png" --file "option B | $A/sun.png" >/dev/null
check "report.sh --ask and --file say it themselves" "NEED DECISION: Option A or option B? option A, option B" "$(fv '.asks[0] | "\(.text) \(.files | map(.label) | join(", "))"')"
check_eq "a live ask with files matches the contract" "" "$(fr status --json --repo "$F_REPO" | jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def view -f "$PLUGIN/tests/view-schema.jq" 2>&1)"
# the final message after report.sh --file: the same ask without FILE lines keeps the files, another ask does not
fstop() { jq -cn --arg m "$1" '{last_assistant_message: $m}' | HERDR_PANE_ID=w1:p2 fr hook stop >/dev/null; jq -r '"\(.source) \(.ask) \((.files // []) | map(.path) | join(","))"' "$F_DIR/claims/f/investigate.json"; }
fkeep() { fr report --repo "$F_REPO" --lane f --node investigate --result question --ref "$F_TMP/report.md" --ask "NEED DECISION: Keep it?" --file "draft | $A/notes.md" >/dev/null; }
F_END="NODE investigate RESULT: question $F_TMP/report.md"
fkeep
check_eq "the Stop hook: a message that repeats the ask keeps the files of report.sh" "stop-hook NEED DECISION: Keep it? $A/notes.md" "$(fstop "NEED DECISION: Keep it?

$F_END")"
check_eq "a second Stop keeps them too" "stop-hook NEED DECISION: Keep it? $A/notes.md" "$(fstop "**NEED DECISION:**  Keep it?

$F_END")"
jq '.agents.a.agent_status = "idle"' "$F_TMP/state.json" >"$F_TMP/state2.json" && mv "$F_TMP/state2.json" "$F_TMP/state.json"
check_eq "and the view of the settled agent has the ask and its file" "NEED DECISION: Keep it? draft $A/notes.md" "$(fv '.asks[0] | "\(.text) \(.files[0].label) \(.files[0].path)"')"
fkeep
check_eq "the same ask without a RESULT line keeps them" "stop-hook NEED DECISION: Keep it? $A/notes.md" "$(fstop "NEED DECISION: Keep it?")"
fkeep
check_eq "FILE lines of the message win" "stop-hook NEED DECISION: Keep it? $A/sun.png" "$(fstop "NEED DECISION: Keep it?
FILE: $A/sun.png

$F_END")"
fkeep
check_eq "another ask takes no files of the old one" "stop-hook NEED DECISION: Drop it? " "$(fstop "NEED DECISION: Drop it?

$F_END")"
jq '.agents.a.agent_status = "working"' "$F_TMP/state.json" >"$F_TMP/state2.json" && mv "$F_TMP/state2.json" "$F_TMP/state.json"
out="$(fr report --repo "$F_REPO" --lane f --node investigate --result question --ref "$F_TMP/report.md" --ask "NEED DECISION: x?" --file "$A/gone.png")"
check "a missing file never loses the agent's question" "NEED DECISION: x?" "$(fv '.asks[0].text')"
check "but the agent is told" "NO SUCH FILE: $A/gone.png" "$out"
check "and the reference is kept, as file-refs.md says" "$A/gone.png" "$(fv '.asks[0].files[0].path')"
check "file-refs.md: kept, never dropped" "keep the reference and the question" "$(cat "$PLUGIN/references/file-refs.md")"
fr report --repo "$F_REPO" --lane f --node investigate --result question --ref "$F_TMP/report.md" --ask "NEED DECISION: y?" --file "y | $A/b dir" >/dev/null
check "drift.sh's lane.sh ask line carries the files" "--file 'y | $A/b dir'" "$(fr drift --repo "$F_REPO")"

echo "== open-files: the right program per system =="
F_BIN="$F_TMP/bin"; mkdir -p "$F_BIN"
for b in explorer.exe notepad.exe xdg-open open ed; do
    # shellcheck disable=SC2016  # the stub's own variables
    printf '#!/usr/bin/env bash\nprintf "%%s" "${0##*/}" >>"%s"; for a in "$@"; do printf " [%%s]" "$a" >>"%s"; done; echo >>"%s"\n' "$F_LOG" "$F_LOG" "$F_LOG" >"$F_BIN/$b"
done
# explorer.exe ends with 1 also when it opened the file
printf 'exit 1\n' >>"$F_BIN/explorer.exe"
# shellcheck disable=SC2016  # the stub's own variables
printf '#!/usr/bin/env bash\n[ "$1" = -w ] && shift; printf "%%s\\n" "\\\\\\\\wsl.localhost\\\\Test${1//\\//\\\\}"\n' >"$F_BIN/wslpath"
chmod +x "$F_BIN"/*
# as for the user: the guard is on, so the state folder is outside the temporary folder, and each call starts
# with no earlier one for the limit
mkdir -p "$F_TMP/tmp"
fo() { local os="$1"; shift; : >"$F_LOG"; rm -f "${XDG_STATE_HOME:?}/herdr-graph/opens.log"; (cd "$F_REPO" && env -u HERDR_GRAPH_TEST_RUN -u HERDR_GRAPH_OPEN_CMD TMPDIR="$F_TMP/tmp" PATH="$F_BIN:$PATH" HERDR_GRAPH_SYSTEM="$os" ${F_ED:+HERDR_GRAPH_EDITOR="$F_ED"} bash "$PLUGIN/scripts/open-files.sh" "$@" 2>&1); }
win() { printf '\\\\wsl.localhost\\Test%s' "${1//\//\\}"; }
out="$(fo wsl open "$A/rain.png")"
check "wsl: an image opens by its Windows path" "explorer.exe [$(win "$A/rain.png")]" "$(cat "$F_LOG")"
check "and says so, explorer.exe's exit 1 is no failure" "OPENED $A/rain.png" "$out"
fo wsl open "$A/notes.md" >/dev/null
check "wsl: text opens in the text editor" "notepad.exe [$(win "$A/notes.md")]" "$(cat "$F_LOG")"
fo wsl open "$A/code.js" >/dev/null
check "wsl: code never goes to the default program, which could run it" "notepad.exe [$(win "$A/code.js")]" "$(cat "$F_LOG")"
fo wsl open "$A" >/dev/null
check "wsl: a folder opens in the file manager" "explorer.exe [$(win "$A")]" "$(cat "$F_LOG")"
fo linux open "$A/rain.png" "$A/notes.md" "$A" >/dev/null
check_eq "linux: xdg-open for each" "xdg-open [$A/rain.png]
xdg-open [$A/notes.md]
xdg-open [$A]" "$(cat "$F_LOG")"
fo macos open "$A/page.html" "$A/notes.md" "$A" >/dev/null
check_eq "macos: open, its text editor for text, and Finder for a folder" "open [$A/page.html]
open [-t] [$A/notes.md]
open [-a] [Finder] [$A]" "$(cat "$F_LOG")"
mkdir -p "$A/demo.xcodeproj" "$A/plain/Contents"
fo macos open "$A/demo.xcodeproj" "$A/plain" >/dev/null
check_eq "macos: a folder that may be a package is shown in Finder, its application never starts" "open [-R] [$A/demo.xcodeproj]
open [-R] [$A/plain]" "$(cat "$F_LOG")"
F_ED='ed' fo linux open "$A/notes.md" "$A/rain.png" >/dev/null
check_eq "HERDR_GRAPH_EDITOR opens text, never an image" "ed [$A/notes.md]
xdg-open [$A/rain.png]" "$(cat "$F_LOG")"
fo linux open "$A/b dir/a b;\$(touch x).png" >/dev/null
check "a name with shell characters stays one argument" "xdg-open [$A/b dir/a b;\$(touch x).png]" "$(cat "$F_LOG")"
check "and ran nothing" "none" "$([ -e "$F_REPO/x" ] && echo ran || echo none)"
fo linux open --folder "$A/rain.png" >/dev/null
check "--folder opens the folder of a file" "xdg-open [$A]" "$(cat "$F_LOG")"

echo "== open-files: what it refuses =="
mkdir -p "$A/x.saver" "$A/x.kext" "$A/x.plugin"
for n in x.saver x.kext x.plugin run.sh tool fake.png link.png a.desktop a.lnk a.bat A.BAT a.exe a.ps1 blob.bin pipe.png "My App.app"; do
    out="$(fo macos open "$A/$n")"; rc=$?
    check_rc "$n is refused" 1 "$rc"
    check "$n: the line says why" "NOT OPENED $A/$n: " "$out"
    check_eq "$n: no program started" "" "$(cat "$F_LOG")"
done
check "a refused file offers its folder" "open its folder instead" "$(fo linux open "$A/run.sh")"
check "a missing file says so" "NOT OPENED $A/gone.png: no such file or folder" "$(fo linux open "$A/gone.png")"
check "a URL says so" "NOT OPENED https://example.com: not a path" "$(fo linux open https://example.com)"
check "one refused file does not stop the next" "OPENED $A/sun.png" "$(fo linux open "$A/run.sh" "$A/sun.png")"
check "nothing ran" "none" "$([ -e "$F_TMP/ran" ] && echo ran || echo none)"
printf '#!/bin/sh\necho no display >&2\nexit 3\n' >"$F_BIN/xdg-open"
out="$(fo linux open "$A/rain.png")"; rc=$?
check_rc "a failed opener is a failure" 1 "$rc"
check "with its exit code and words" "NOT OPENED $A/rain.png: xdg-open failed (exit 3): no display" "$out"
rm -f "$F_BIN/xdg-open"
out="$(cd "$F_REPO" && env HERDR_GRAPH_SYSTEM=linux bash "$PLUGIN/scripts/open-files.sh" open "$A/rain.png" 2>&1)"
check "under the tests the real opener is refused" "no real opener under the tests" "$out"
: >"$HERDR_GRAPH_REAL_OPENER_LOG"

echo "== open-files show: the orchestrator shows the files before it asks =="
: >"$F_LOG"
check "on by default" "AUTOOPENFILES on (default)" "$(fr session setting auto-open-files status --session graph)"
out="$(fr open-files show --repo "$F_REPO" --lane f --id 2)"
check "it names each path for the question text" "FILE - $A/sun.png" "$out"
check "and opens it" "OPENED $A/sun.png" "$out"
check "once" "1" "$(fopened)"
: >"$F_LOG"
out="$(fr open-files show --repo "$F_REPO" --lane f --id 3)"
check "a refused file: its folder opens" "OPENED $A" "$out"
check "a live ask by its node" "FILE y $A/b dir" "$(fr open-files show --repo "$F_REPO" --lane f --node investigate)"
check "a session need" "FILE rain $A/rain.png" "$(fr open-files show --session graph --id 1)"
check "an item without files" "NO FILES" "$(fr open-files show --repo "$F_REPO" --lane f --id 4)"
check_rc "an item that is gone" 6 "$(fr open-files show --repo "$F_REPO" --lane f --id 99 >/dev/null; echo $?)"
fr lane ask --person access --repo "$F_REPO" --lane f --text "many" --file "$A/rain.png" --file "$A/sun.png" --file "$A/fog.png" --file "$A/snow.png" --file "$A/wind.png" >/dev/null
: >"$F_LOG"
out="$(fr open-files show --repo "$F_REPO" --lane f --id 5)"
check "more than 4 files are offered, not opened" "OFFER 5 files" "$out"
check "nothing opened" "0" "$(fopened)"
fr open-files show --repo "$F_REPO" --lane f --id 5 --yes >/dev/null
check "--yes (the user's word) opens them" "5" "$(fopened)"
: >"$F_LOG"
fr session setting auto-open-files off --repo "$F_REPO" --session graph >/dev/null
check "off for the repository" "AUTOOPENFILES off (repository)" "$(fr session setting auto-open-files status --repo "$F_REPO" --session graph)"
check "off: offered" "OFFER 1 file" "$(fr open-files show --repo "$F_REPO" --lane f --id 2)"
fr session setting auto-open-files on --repo "$F_REPO" --lane f --session graph >/dev/null
check "the lane on wins" "OPENED $A/sun.png" "$(fr open-files show --repo "$F_REPO" --lane f --id 2)"
: >"$F_LOG"
fr session afk on --session graph >/dev/null
check "AFK on: nothing opens" "NOT SHOWN: AFK is on" "$(fr open-files show --repo "$F_REPO" --lane f --id 2 --yes)"
check_absent "AFK on: it names no waiting item" "NEEDS YOU" "$(fr open-files show --repo "$F_REPO" --lane f --id 2 --yes)"
check "no program started" "0" "$(fopened)"
fr session afk off --session graph >/dev/null
check "HERDR_GRAPH_AUTO_OPEN_FILES=off turns the default off" "AUTOOPENFILES off (user)" "$(HERDR_GRAPH_AUTO_OPEN_FILES=off fr session setting auto-open-files status --session graph)"
check "the session-start SETTINGS lines show it" "AUTOOPENFILES" "$(fr resume --settings --session graph)"

echo "== file refs: the instructions =="
F_WORDS="$(awk '/^<!-- ask-files -->$/{f=1; next} /^<!-- \/ask-files -->$/{f=0} f' "$PLUGIN/references/file-refs.md")"
check "the shared wording names the FILE line" "FILE: <label> | <absolute path>" "$F_WORDS"
for r in "$PLUGIN"/roles/*.md "$PLUGIN/references/review-brief.md"; do
    check "${r##*/}: asks with its files, in the shared wording" "$F_WORDS" "$(cat "$r")"
done
check "the brief format says it" "file-refs.md" "$(cat "$PLUGIN/references/brief-format.md")"
for d in skills/orchestrate/SKILL.md references/auto-ask.md references/start-item.md; do
    check "$d: the files are shown before the dialog" "open-files.sh\" show" "$(cat "$PLUGIN/$d")"
    check "$d: never judge a file that was not shown" "Never ask the user to judge a file that was not shown" "$(cat "$PLUGIN/$d")"
done
for n in auto-ask auto-open-files close-on-merge prune; do
    check "the list of settings that are on by default names $n" "\`$n\`" "$(grep -F 'off by default**, except' "$PLUGIN/skills/settings/SKILL.md")"
done
check "the settings table holds the setting" "| \`auto-open-files\` |" "$(cat "$PLUGIN/skills/settings/SKILL.md")"
check "the README lists it" "\`auto-open-files\`" "$(cat "$PLUGIN/README.md")"
check "its alias skill runs the settings skill" "settings" "$(cat "$PLUGIN/skills/auto-open-files/SKILL.md")"

export XDG_STATE_HOME="$F_STATE_OLD"
rm -rf "${F_TMP:?}"
unset -f fr fl fv fopened fclaim fo win
