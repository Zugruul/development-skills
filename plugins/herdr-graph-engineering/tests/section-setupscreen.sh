#!/usr/bin/env bash
# section-setupscreen.sh -- sourced by run-tests.sh; do not run standalone.
# The screen of a guided set-up (setup.sh run) in a real pseudo terminal, with stand-ins for the browser, the
# clipboard and the site: the actions, a refusal, a paste in parts, Ctrl+C, and a pane that is closed.
# shellcheck disable=SC2012,SC2016
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=SCRIPTDIR/_setup.sh
. "$HERE/_setup.sh"
if [ -z "$G_TTY" ] || ! node -e 'process.exit(+process.versions.node.split(".")[0] >= 20 ? 0 : 1)' 2>/dev/null; then
    check "SKIP: the screen needs script(1) and Node 20" "" ""
    echo "SKIP the screen of a guided set-up: no script(1) or no Node 20"
else
echo "== the screen: the first half =="
gx setup open --file "$G_DEF" >/dev/null
# what the program had when the focus came: the record says that it runs, so no shell reads the keys
printf '#!/usr/bin/env bash\ncase "$1 $2" in "pane focus" | "tab focus") jq -r .state "%s/run.json" >>"%s/focus-saw" ;; esac\nexec "%s/stub-herdr/herdr" "$@"\n' "$G_DIR" "$G_TMP" "$FIX" >"$G_TMP/bin/herdr"
chmod +x "$G_TMP/bin/herdr"
G_TEXT='text for the chat\r' gopen 40 100
check_eq "the program takes the focus, one time" "pane focus --pane w1:p1 --direction down" "$(grep " focus " "$G_TMP/calls.log")"
check_eq "it has the pane by then: no shell reads a key" running "$(cat "$G_TMP/focus-saw")"
check "a text that was typed for the chat until then is no value" "Nothing pasted yet" "$(gtext | tail -30)"
rm -f "${G_TMP:?}/bin/herdr"
check "it shows each step" "3 Room" "$(gtext)"
check "it shows the keys" "Ctrl+U empty the field" "$(gtext)"
# the choice starts at the field
gkey '\033[A'; gkey '\033[A'; gkey '\r'
guntil test -s "$G_TMP/opened"
check "Enter opens the address" "https://chat.example.test/apps" "$(cat "$G_TMP/opened" 2>/dev/null)"
gkey '\033[B'; gkey '\r'
guntil test -s "$G_TMP/copied"
check_eq "Enter copies the text" "Example Shop" "$(cat "$G_TMP/copied" 2>/dev/null)"
gpaste 'wrong value'
gkey '\r'
check "a wrong value is refused at once" "Not accepted: 11 characters" "$(gtext)"
# in two parts, with spaces and a line end around it
printf '\033[200~  %s' "${G_ID:0:9}" >&7; printf '%s\n\033[201~' "${G_ID:9}" >&7; sleep 0.6
check "a paste in parts is one value, and replaces the refused one" "18 characters pasted" "$(gtext)"
gkey '\r'
guntil test -s "$G_DIR/values.json"
check_eq "the value is saved whole" "$G_ID" "$(jq -r .values.app_id "$G_DIR/values.json")"
check_eq "only the user can read it" "-rw-------" "$(ls -l "$G_DIR/values.json" | cut -c1-10)"
gkey '\003'
gclose
check_eq "Ctrl+C: stopped" stopped "$(gj .state)"
check "the result says where" "STOPPED AT step 2 (Sign-in)" "$(gx setup result --id example-chat)"
check "one event" "setup-stopped" "$(gx notify list --session graph)"

echo "== the pane is closed in the middle =="
# an old lock, whose number belongs to another program now, does not stop the set-up
sleep 60 &
G_OTHER=$!
echo "$G_OTHER" >"$G_DIR/screen.lock"
gx setup open --file "$G_DEF" >/dev/null
gopen 30 100
check_absent "an old lock: the set-up opens" "open in another pane" "$(gtext)"
check_eq "an old lock: the new screen has it now" yes "$([ "$(cat "$G_DIR/screen.lock" 2>/dev/null)" != "$G_OTHER" ] && echo yes)"
kill "$G_OTHER" 2>/dev/null
wait "$G_OTHER" 2>/dev/null
check "it goes on at the first open step" "Client Secret" "$(gtext)"
gstopped() { [ "$(gj .state)" = stopped ]; }
ghup
gclose
guntil gstopped
# the event comes after the record
gtold() { gx notify list --session graph | grep setup-stopped | grep -qv acknowledged; }
guntil gtold
check_eq "closed: stopped" stopped "$(gj .state)"
check_eq "closed: the event comes" 1 "$(gx notify list --session graph | grep setup-stopped | grep -vc acknowledged)"
check_eq "closed: what was saved stays" "$G_ID" "$(jq -r .values.app_id "$G_DIR/values.json")"
fi
exec 7>&- 2>/dev/null
rm -rf "${G_TMP:?}"
