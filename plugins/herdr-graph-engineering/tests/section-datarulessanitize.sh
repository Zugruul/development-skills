#!/usr/bin/env bash
# section-datarulessanitize.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules, phase 4: the intake sanitizer (data-rules.sh sanitize). For a source marked phi, pii
# or baa it keeps only the fields of the source's allow-list (sources.<name>.keep in the rule file,
# or the built-in default), replaces PII shapes in the free text with typed placeholders, and refuses
# an item whose sanitized form still holds a value of a dropped field. With the rules none it passes
# every line as it is. A change of keep that keeps more fields is a weakening change. Invented data.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: the intake sanitizer =="

SZ_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SZ_XDG="$SZ_TMP/config" SZ_FILE="$SZ_TMP/config/herdr-graph/data-rules.yaml"
mkdir -p "$SZ_XDG/herdr-graph" "$SZ_TMP/state"
szr() { env -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE HOME="$SZ_TMP" XDG_CONFIG_HOME="$SZ_XDG" XDG_STATE_HOME="$SZ_TMP/state" \
    bash "$PLUGIN/scripts/data-rules.sh" "$@" 2>&1; }
szo() { env -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE HOME="$SZ_TMP" XDG_CONFIG_HOME="$SZ_XDG" XDG_STATE_HOME="$SZ_TMP/state" \
    bash "$PLUGIN/scripts/data-rules.sh" "$@" 2>/dev/null; } # stdout only
sz_confirm() {
    local h
    h="$(yq -o=json '.' "$SZ_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$SZ_FILE"
    chmod 600 "$SZ_FILE"
}
sz_rules() { # protected rules: clickup marked baa, jira/acme phi and pii; github has no mark
    cat >"$SZ_FILE" <<'EOF'
version: 1
answer: protected
orchestrator: blind
profiles:
  claude-enterprise:
    kind: claude
    env: {CLAUDE_CONFIG_DIR: "~/.claude-enterprise"}
    verify: {check: claude-auth, org_id: org-ent}
    may_handle: [phi, pii, baa]
marks:
  sources:
    clickup: [baa]
    jira/acme: [phi, pii]
EOF
    sz_confirm
}

# a ClickUp-like item: a client name, an email, a phone, a record number and a custom field with a diagnosis
SZ_ITEM='{"id":"86c1x2","qualified_id":"clickup:901:86c1x2","title":"Intake form fails for Mrs. Jane Roewen","url":"https://app.clickup.com/t/86c1x2","body":"Patient: Jane Roewen, email jane.roewen@example.org, phone (555) 201-7788, record 44719023. The Portal Service returns 500 when saving.","priority":2,"labels":["intake","bug"],"updated_at":"2026-12-01T00:00:00Z","state":"open","custom_fields":[{"name":"Diagnosis","value":"Chronic xerodermia"},{"name":"Client name","value":"Jane Roewen"}],"creator":{"username":"jdoe","email":"jdoe@example.org"}}'
SZ_RAW=("Jane" "Roewen" "jane.roewen@example.org" "201-7788" "44719023" "xerodermia" "Diagnosis" "jdoe@example.org")

echo "-- rules none: a pass-through"
data_rules_none "$SZ_XDG"
out="$(printf '%s\n' "$SZ_ITEM" | szr sanitize --source clickup/team)"; rc=$?
check_rc "none: sanitize exits 0" 0 "$rc"
check_eq "none: the item passes unchanged" "$SZ_ITEM" "$out"
out="$(printf 'Mail jane.roewen@example.org now\n' | szr sanitize --text --source clickup/team)"
check_eq "none: the text passes unchanged" "Mail jane.roewen@example.org now" "$out"

echo "-- protected: a marked source is sanitized"
sz_rules
out="$(printf '%s\n' "$SZ_ITEM" | szr sanitize --source clickup/team)"; rc=$?
check_rc "protected: sanitize exits 0" 0 "$rc"
for v in "${SZ_RAW[@]}"; do check_absent "protected: the sanitized item holds no $v" "$v" "$out"; done
check_eq "the id stays" "86c1x2" "$(jq -r .id <<<"$out")"
check_eq "the qualified id stays" "clickup:901:86c1x2" "$(jq -r .qualified_id <<<"$out")"
check_eq "the state stays" "open" "$(jq -r .state <<<"$out")"
check_eq "the priority stays" "2" "$(jq -r .priority <<<"$out")"
check_eq "the labels stay" "intake,bug" "$(jq -r '.labels | join(",")' <<<"$out")"
check_eq "the link stays" "https://app.clickup.com/t/86c1x2" "$(jq -r .url <<<"$out")"
check_eq "a field outside the allow-list is dropped" "null null" "$(jq -r '"\(.custom_fields) \(.creator)"' <<<"$out")"
check_eq "the item is marked sanitized" "true" "$(jq -r .sanitized <<<"$out")"
check "the title keeps its words, the person is a placeholder" "Intake form fails for [person]" "$(jq -r .title <<<"$out")"
body="$(jq -r .body <<<"$out")"
for p in "Patient: [person]" "[email]" "[phone]" "[number]" "The Portal Service returns 500 when saving."; do
    check "the body holds $p" "$p" "$body"
done
out="$(printf '%s\n' "$SZ_ITEM" | szr sanitize --source clickup)"
check_eq "a source name alone is sanitized too" "true" "$(jq -r .sanitized <<<"$out")"

echo "-- protected: an item that still holds a dropped value is refused"
refused="$(jq -c '.title = "Intake form for the chronic Xerodermia case"' <<<"$SZ_ITEM")"
out="$(printf '%s\n' "$refused" | szr sanitize --source clickup/team)"
check_eq "refused: the item is marked refused" "true" "$(jq -r .refused <<<"$out")"
check_eq "refused: the title says why, no text" "[refused by sanitizer]" "$(jq -r .title <<<"$out")"
check_eq "refused: no body" "" "$(jq -r '.body // ""' <<<"$out")"
check_eq "refused: the id and the tags stay" "86c1x2 intake,bug" "$(jq -r '"\(.id) \(.labels | join(","))"' <<<"$out")"
check_eq "refused: only the id, the tags and the refusal" '["body","id","labels","qualified_id","refused","sanitized","state","title"]' "$(jq -c 'keys' <<<"$out")"
for v in "${SZ_RAW[@]}" "Intake form"; do check_absent "refused: no $v" "$v" "$out"; done
out="$(printf '%s\n' "$(jq -c '.labels = ["intake", "jane roewen"]' <<<"$SZ_ITEM")" | szr sanitize --source clickup/team)"
check_absent "a kept label with a dropped value is refused too" "roewen" "$(printf '%s' "$out" | tr '[:upper:]' '[:lower:]')"
check_eq "that item is refused" "true" "$(jq -r .refused <<<"$out")"

echo "-- protected: children, lines that are no item, an unmarked source"
epic="$(jq -cn --argjson c "$SZ_ITEM" '{id: "E-1", title: "Epic for Dr. Amos Kettle", children: [$c]}')"
out="$(printf '%s\n' "$epic" | szr sanitize --source jira/acme)"
check_absent "a child is sanitized" "Roewen" "$out"
check_absent "the epic title is sanitized" "Kettle" "$out"
check_eq "the child keeps its id" "86c1x2" "$(jq -r '.children[0].id' <<<"$out")"
out="$(printf 'not json jane.roewen@example.org\n%s\n' "$SZ_ITEM" | szo sanitize --source clickup/team)"
check_absent "a line that is no JSON item is dropped, never passed" "not json" "$out"
check_eq "the item after it is kept" "1" "$(printf '%s\n' "$out" | grep -c .)"
out="$(printf 'not json jane.roewen@example.org\n%s\n' "$SZ_ITEM" | szr sanitize --source clickup/team)"
check "a dropped line is counted on stderr" "DROPPED: 1 of 2 line(s)" "$out"
check_absent "the count holds no raw value" "jane.roewen" "$out"
out="$(printf '[%s]\n' "$SZ_ITEM" | szr sanitize --source clickup/team)"; rc=$?
check_rc "a JSON array (no item line) fails the sanitizer" 1 "$rc"
check "it says no line held a JSON object" "NO ITEM LINE: 1 line(s)" "$out"
check_absent "it prints no item and no raw value" "Roewen" "$out"
out="$(printf '{\n  "id": "86c1x2",\n  "title": "Mrs. Jane Roewen"\n}\n' | szr sanitize --source clickup/team)"; rc=$?
check_rc "pretty-printed JSON fails the sanitizer too" 1 "$rc"
check "it counts the lines" "NO ITEM LINE: 4 line(s)" "$out"
out="$(printf '' | szo sanitize --source clickup/team)"; rc=$?
check_rc "no input at all is no failure" 0 "$rc"
out="$(printf '%s\n' "$SZ_ITEM" | szr sanitize --source github/devskills)"
check_eq "protected: an unmarked source passes unchanged" "$SZ_ITEM" "$out"
out="$(printf '%s\n' "$SZ_ITEM" | szr sanitize --source cmd-tickets --reads clickup)"
check_eq "protected: a command source that reads a marked system is sanitized" "true" "$(jq -r .sanitized <<<"$out")"
out="$(printf '%s\n' "$SZ_ITEM" | szr sanitize --source jira/acme/team)"
check_eq "protected: an instance under a marked name is sanitized" "true" "$(jq -r .sanitized <<<"$out")"

echo "-- protected: null and wrong types, per field"
out="$(printf '%s\n' '{"id":"2","title":"Fix it","body":null,"description":null,"comments":null,"labels":null}' | szo sanitize --source clickup/team)"
check_eq "null text fields are left out, never the text null" "false false false" "$(jq -r '"\(has("body")) \(has("description")) \(has("comments"))"' <<<"$out")"
check_eq "null labels are an empty list" "[]" "$(jq -c .labels <<<"$out")"
out="$(printf '%s\n' '{"id":"3","title":null,"body":"b"}' | szo sanitize --source clickup/team)"
check_eq "a null title is left out" "false" "$(jq -r 'has("title")' <<<"$out")"
out="$(printf '%s\n' '{"id":"4","title":"t","labels":"bug","tags":"ops"}' | szo sanitize --source clickup/team)"
check_eq "a single string label is a list of one" '["bug"] ["ops"]' "$(jq -c '.labels, .tags' <<<"$out" | tr '\n' ' ' | sed 's/ $//')"
out="$(printf '%s\n' '{"id":"5","title":"t","labels":["bug",null,{"name":"ui"},{"color":"red"}]}' | szo sanitize --source clickup/team)"
check_eq "null and nameless labels are left out" '["bug","ui"]' "$(jq -c .labels <<<"$out")"
out="$(printf '%s\n' '{"id":"6","title":"t","comments":["one",null,{"body":"two"}]}' | szo sanitize --source clickup/team)"
check_eq "null comments are left out" '["one","two"]' "$(jq -c .comments <<<"$out")"

echo "-- protected: kept fields that are no free text get the PII check or a shape rule"
out="$(printf '%s\n' '{"id":"7","title":"Help desk ticket","url":"https://help.example.com/t/7?email=jane@example.org","state":"open"}' | szo sanitize --source clickup/team)"
check_eq "a link with an email refuses the item" "true" "$(jq -r .refused <<<"$out")"
check_absent "the refused item holds no email" "jane@example.org" "$out"
out="$(printf '%s\n' '{"id":"8","title":"t","url":"https://help.example.com/t/8?phone=555-201-7788"}' | szo sanitize --source clickup/team)"
check_eq "a link with a phone number refuses the item" "true" "$(jq -r .refused <<<"$out")"
out="$(printf '%s\n' '{"id":"86c1x2","title":"t","url":"https://app.clickup.com/t/9012345678/86c1x2","list_id":"901234567","custom_id":"OPS-1234567"}' | szo sanitize --source clickup/team)"
check_eq "long numbers in a link path and in id fields stay" "null https://app.clickup.com/t/9012345678/86c1x2 901234567 OPS-1234567" "$(jq -r '"\(.refused) \(.url) \(.list_id) \(.custom_id)"' <<<"$out")"
out="$(printf '%s\n' '{"id":"9","title":"t","status":{"status":"waiting on Mrs. Jane Roewen","color":"red"}}' | szo sanitize --source clickup/team)"
check_eq "a kept object with a person in it refuses the item" "true" "$(jq -r .refused <<<"$out")"
check_absent "that refusal holds no name" "Roewen" "$out"
out="$(printf '%s\n' '{"id":"9b","title":"t","status":{"jane.roewen@example.org":{"color":"red"}}}' | szo sanitize --source clickup/team)"
check_eq "a kept object with a person in a key refuses the item" "true" "$(jq -r .refused <<<"$out")"
check_absent "that refusal holds no key" "jane.roewen" "$out"
out="$(printf '%s\n' '{"id":"10","title":"t","assignees":[{"id":7,"username":"Jane Roewen","email":"jr@example.org"},{"id":8,"username":"jdoe2"}],"assignee":"Jane Roewen"}' | szo sanitize --source clickup/team)"
check_absent "a display name in username is dropped" "Roewen" "$out"
check_eq "a handle-shaped username stays" '[{"id":7},{"id":8,"username":"jdoe2"}]' "$(jq -c .assignees <<<"$out")"
check_eq "a string assignee that is no handle is dropped" "null" "$(jq -c .assignee <<<"$out")"
out="$(printf '%s\n' '{"id":"11","title":"t","assignee":"jdoe2"}' | szo sanitize --source clickup/team)"
check_eq "a handle-shaped string assignee stays" '"jdoe2"' "$(jq -c .assignee <<<"$out")"
out="$(printf '%s\n' '{"id":"jane@example.org","title":"t"}' | szr sanitize --source clickup/team)"; rc=$?
check_rc "an id that is no id shape is dropped, so a lone such item fails" 1 "$rc"
check_absent "the dropped id is never shown" "jane@example.org" "$out"

echo "-- protected: a command source that reads a marked vendor is sanitized"
yq -i '.marks.vendors.helpdesk = {"tags": ["phi"], "match": {"hosts": ["helpdesk.example.com"]}}' "$SZ_FILE"; sz_confirm
out="$(printf '%s\n' "$SZ_ITEM" | szr sanitize --source cmd-x --reads helpdesk)"
check_eq "vendor: the item is sanitized" "true" "$(jq -r .sanitized <<<"$out")"
for v in "${SZ_RAW[@]}"; do check_absent "vendor: the item holds no $v" "$v" "$out"; done
out="$(printf 'Mail jane.roewen@example.org now\n' | szr sanitize --text --source cmd-x --reads helpdesk)"
check_eq "vendor: the text is sanitized" "Mail [email] now" "$out"
out="$(printf '%s\n' "$SZ_ITEM" | szr sanitize --source helpdesk)"
check_eq "vendor: a source of the vendor's name alone stays a source lookup" "$SZ_ITEM" "$out"
sz_rules

echo "-- the free-text step"
txt="Call 555-201-7788 or +44 20 7946 0958. SSN 123-45-6789, DOB: 04/12/1961. Lives at 42 Elm Street. Mr. John Okafor wrote from okafor@example.net. Card 4111 1111 1111 1111. Ticket 86c1x2 for Acme Billing."
out="$(printf '%s\n' "$txt" | szr sanitize --text --source clickup/team)"
for v in "201-7788" "7946" "123-45-6789" "1961" "Elm Street" "Okafor" "okafor@example.net" "4111"; do check_absent "text: no $v" "$v" "$out"; done
for p in "[phone]" "[ssn]" "DOB: [dob]" "[address]" "[person]" "[email]" "[number]" "Ticket 86c1x2 for Acme Billing."; do check "text: $p" "$p" "$out"; done
out="$(printf 'Item 44719023 and 55555555\n' | szr sanitize --text --source clickup/team --own 44719023)"
check_eq "text: the item's own id stays, another long number does not" "Item 44719023 and [number]" "$out"
out="$(printf 'Due 2026-12-01, version 1.2.3\n' | szr sanitize --text --source clickup/team)"
check_eq "text: a plain date and a version stay" "Due 2026-12-01, version 1.2.3" "$out"

echo "-- missing rules: sanitize fails closed"
rm -f "$SZ_FILE"
out="$(printf '%s\n' "$SZ_ITEM" | szr sanitize --source custom-thing)"
check_eq "missing: every source is sanitized" "true" "$(jq -r .sanitized <<<"$out")"
check_absent "missing: no email" "jane.roewen@example.org" "$out"

echo "-- the allow-list in the rule file: keep"
sz_rules
out="$(szr keep --source clickup --fields "id,qualified_id,state,labels,custom_fields" --words "keep custom fields")"; rc=$?
check_rc "keep: more fields through --words is refused" 6 "$rc"
check "keep: it is a weakening change" "WEAKENING source clickup keeps more fields: custom_fields" "$out"
check_eq "keep: nothing is saved" "null" "$(yq -r '.sources.clickup.keep // "null"' "$SZ_FILE")"
out="$(szr weakening --new "$(yq -o=json -I0 '.sources.clickup.keep = ["id", "creator"]' "$SZ_FILE")")"
check "weakening: a keep with a field more is listed" "source clickup keeps more fields: creator" "$out"
out="$(szr weakening --new "$(yq -o=json -I0 '.sources.clickup.keep = ["id", "state"]' "$SZ_FILE")")"
check_eq "weakening: a narrower keep is not" "" "$out"
out="$(szr keep --source clickup --fields "id,qualified_id,state,labels" --words "keep fewer fields")"; rc=$?
check_rc "keep: fewer fields through --words is saved" 0 "$rc"
check_eq "keep: the list is in the rule file" "id,qualified_id,state,labels" "$(yq -r '.sources.clickup.keep | join(",")' "$SZ_FILE")"
check_eq "keep: the rules stay confirmed" "protected" "$(szr status --json | jq -r .state)"
check "status shows the allow-list" "KEEP source clickup id,qualified_id,state,labels" "$(szr status)"
out="$(printf '%s\n' "$SZ_ITEM" | szr sanitize --source clickup/team)"
check_eq "the narrower allow-list applies" "null null" "$(jq -r '"\(.url) \(.priority)"' <<<"$out")"
out="$(szr keep --source clickup --reset --words "back to the default")"; rc=$?
check_rc "keep --reset to a wider default is refused through --words" 6 "$rc"
check "keep --reset: weakening" "WEAKENING source clickup keeps more fields" "$out"
yq -i '.sources.clickup.keep = ["id", "bad field"]' "$SZ_FILE"; sz_confirm
check_eq "a keep field that is no field name makes the file invalid" "missing" "$(szr status --json | jq -r .state)"
sz_rules
out="$(szr keep --source clickup --fields "id,title" --words "x")"; rc=$?
check_rc "keep: a free-text field is no keep field" 2 "$rc"

# the typed line in a terminal, when script(1) can give one
SZ_TTY=0
if script -qec true /dev/null >/dev/null 2>&1 </dev/null; then SZ_TTY=linux
elif script -q /dev/null true >/dev/null 2>&1 </dev/null; then SZ_TTY=bsd; fi
if [ "$SZ_TTY" != 0 ]; then
    sz_tty() {
        local input="$1" cmd a
        shift
        cmd="bash $(printf '%q' "$PLUGIN/scripts/data-rules.sh")"
        for a in "$@"; do cmd="$cmd $(printf '%q' "$a")"; done
        case "$SZ_TTY" in
            linux) printf '%b' "$input" | env HOME="$SZ_TMP" XDG_CONFIG_HOME="$SZ_XDG" XDG_STATE_HOME="$SZ_TMP/state" script -qec "$cmd" /dev/null 2>&1 | tr -d '\r' ;;
            bsd) printf '%b' "$input" | env HOME="$SZ_TMP" XDG_CONFIG_HOME="$SZ_XDG" XDG_STATE_HOME="$SZ_TMP/state" script -q /dev/null bash -c "$cmd" 2>&1 | tr -d '\r' ;;
        esac
    }
    out="$(sz_tty 'wrong\n' keep --source clickup --fields "id,custom_fields")"
    check "keep in a terminal: the typed line is asked" "I confirm: source clickup keeps the fields id, custom_fields." "$out"
    check "keep in a terminal: a wrong line saves nothing" "Nothing is saved" "$out"
    out="$(sz_tty 'I confirm: source clickup keeps the fields id, custom_fields.\n' keep --source clickup --fields "id,custom_fields")"
    check "keep in a terminal: the right line saves" "Saved." "$out"
    check_eq "keep in a terminal: the list is in the rule file" "id,custom_fields" "$(yq -r '.sources.clickup.keep | join(",")' "$SZ_FILE")"
else
    echo "SKIP keep in a terminal: no script(1) here gives a terminal"
fi

echo "-- the docs of the intake sanitizer"
SZ_DR="$(cat "$PLUGIN"/references/data-rules/*.md)" SZ_IN="$(cat "$PLUGIN/references/ingest.md")"
for t in "## The intake sanitizer" "sources.<name>.keep" "data-rules.sh keep --source NAME" "data-rules.sh sanitize --source NAME" "[email]" "[phone]" "[person]" "[refused by sanitizer]" \
    "The free-text step is a heuristic" "The allow-list is the main control" "data-rules.sh purge --repo DIR --lane L" "data-rules.sh new-lane --lane NAME" "keeps more fields"; do
    check "data-rules.md: $t" "$t" "$SZ_DR"
done
check_absent "data-rules.md: phase 4 keeps no raw item store" "no item title outside it" "$SZ_DR"
for t in "data-rules.sh sanitize" "[refused by sanitizer]" "UNDECLARED SOURCE" "ingest.sh purge --lane L" "sanitized" "7 days" "never written raw"; do
    check "ingest.md: $t" "$t" "$SZ_IN"
done

rm -rf "${SZ_TMP:?}"
