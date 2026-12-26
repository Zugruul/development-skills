#!/usr/bin/env bash
# section-setupscreenredo.sh -- sourced by run-tests.sh; do not run standalone.
# The screen of a guided set-up in a low and narrow pseudo terminal: a check that names another step, back and redo,
# the env file, the end, and no value anywhere that an agent reads.
# shellcheck disable=SC2012,SC2016
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=SCRIPTDIR/_setup.sh
. "$HERE/_setup.sh"
if [ -z "$G_TTY" ] || ! node -e 'process.exit(+process.versions.node.split(".")[0] >= 20 ? 0 : 1)' 2>/dev/null; then
    check "SKIP: the screen needs script(1) and Node 20" "" ""
    echo "SKIP the screen of a guided set-up: no script(1) or no Node 20"
else
printf 'OLD=1' >"$G_REPO/.env.production"
{ echo "env_file: $G_REPO/.env.production"; cat "$G_DEF"; } >"$G_DEF.new" && mv "$G_DEF.new" "$G_DEF"

echo "== the screen: a check names another step =="
gx setup open --file "$G_DEF" >/dev/null
gopen 20 60
gpaste "$G_ID"; gkey '\r'
guntil gvalue app_id "$G_ID"
gkey '\r'
guntil gshows "Client Secret"
echo '{"ok": false, "say": "Example Chat does not know this application.", "step": "Application"}' >"$G_TMP/answer"
gpaste "$G_SECRET"
check "the size at once" "32 characters pasted" "$(gtext)"
gkey '\r'
guntil gshows "Go to step 1"
check "a check names another step" "Go to step 1" "$(gtext)"
check "the values come by the standard input" "$G_SECRET" "$(cat "$G_TMP/check.in")"
check_absent "not by the arguments" "$G_SECRET" "$(cat "$G_TMP/check.args")"
check_absent "not by the environment" "$G_SECRET" "$(cat "$G_TMP/check.env")"

echo "== the screen: back, redo, on to the end =="
: >"$G_TMP/answer"
gkey '\r'; gpaste 876543210987654321; gkey '\r'
guntil gvalue app_id 876543210987654321
check_eq "the new value is saved" 876543210987654321 "$(jq -r .values.app_id "$G_DIR/values.json")"
# next; then Enter keeps the saved secret, and the check runs again
gkey '\r'; gkey '\r'
guntil gstep 2 "done"
check_eq "step 2 is done again with its saved value" "done $G_SECRET" "$(jq -r '.steps[1].state' "$G_DIR/result.json") $(jq -r .values.app_secret "$G_DIR/values.json")"
gkey '\r'; gpaste "$G_ROOM"; gkey '\r'
guntil gstep 3 "done"
check_eq "step 3 is done" "done" "$(jq -r '.steps[2].state' "$G_DIR/result.json")"
gkey '\r'; gkey '\r'
check "it asks before it writes, with the whole path" "$G_REPO/.env.production" "$(gtext | tr -d ' \n')"
check_eq "nothing is written yet" "OLD=1" "$(cat "$G_REPO/.env.production")"
# the choice starts at no
gkey '\033[B'; gkey '\r'
guntil grep -q EXAMPLE_ROOM_ID "$G_REPO/.env.production"
check_eq "the env file: the old line stays, the new ones are under it" "OLD=1
# Example Chat set-up, DAY
EXAMPLE_APP_ID=876543210987654321
EXAMPLE_APP_SECRET=$G_SECRET
EXAMPLE_ROOM_ID=$G_ROOM" "$(sed 's/, 20[0-9-]*$/, DAY/' "$G_REPO/.env.production")"
gkey '\r'
gclose
check_eq "the end: done" "done" "$(gj .state)"
out="$(gx setup result --id example-chat)"
check "the result: the names of the variables" "EXAMPLE_APP_ID, EXAMPLE_APP_SECRET, EXAMPLE_ROOM_ID" "$out"
check "one event" "setup-done" "$(gx notify list --session graph)"
gx notify ack --session graph --lane session --note "told the user" >/dev/null
check "the event can be acknowledged" "told the user" "$(gx notify list --session graph)"

echo "== no value where an agent or a log can see it =="
for v in "$G_ID" 876543210987654321 "$G_SECRET" "$G_ROOM"; do
    # the definition holds the invented examples: two of the values are the same as those, so it is left out
    check_eq "not in a file of the state: ${v:0:4}..." "" "$(grep -rlF -- "$v" "$G_TMP/state" "$G_TMP/calls.log" "$G_TMP/state.json" 2>/dev/null | grep -v '/setups/example-chat/\(values\|definition\)\.json$')"
done
check_absent "the secret was never on the screen" "$G_SECRET" "$(gtext)"
check "the scrollback stays free: a screen of its own" $'\x1b[?1049h' "$(head -c 400 "$G_TMP/scr")"

fi
exec 7>&- 2>/dev/null
rm -rf "${G_TMP:?}"
