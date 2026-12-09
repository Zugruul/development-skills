#!/usr/bin/env bash
# section-ingestsanitize.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules, phase 4: ingest marks and the intake sanitizer. For a marked source the adapter's output
# goes through data-rules.sh sanitize in a pipe, before any file: the buffer, the proposal, the status,
# the brief, the idea and every other file the ingest writes hold no raw value of the item. A refused
# item keeps only its id, its tags and the refusal. A command source needs its declared.sources entry.
# Retention of sanitized items, purge, and new-lane (task text from stdin, sanitized). With the rules
# none the item passes unchanged. Invented data only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: ingest marks and the intake sanitizer =="

IS_TMP="$(cd "$(mktemp -d)" && pwd -P)"
IS_REPO="$IS_TMP/repo" IS_FIX="$IS_TMP/fix" IS_BIN="$IS_TMP/bin" IS_CFG="$IS_TMP/config" IS_STATE="$IS_TMP/state"
IS_FILE="$IS_CFG/herdr-graph/data-rules.yaml"
mkdir -p "$IS_FIX" "$IS_BIN" "$IS_CFG/herdr-graph" "$IS_STATE"
git init -q -b main "$IS_REPO" && git -C "$IS_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
IS_DIR="$IS_REPO/.git/herdr-graph" IS_ING="$IS_REPO/.git/herdr-graph/ingest"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$IS_BIN/$k"; chmod +x "$IS_BIN/$k"; done
printf '{"agents": {}}' >"$IS_TMP/state.json"
# the stub adapter: prints $IS_FIX/items-<instance>.jsonl, and the text of $IS_FIX/err-<instance> on
# stderr; waits $IS_FIX/sleep-<instance> seconds; exits $IS_FIX/rc-<instance>
cat >"$IS_FIX/adapter.sh" <<'EOF'
#!/bin/sh
d="$(dirname "$0")"
cat "$d/items-$INGEST_INSTANCE.jsonl" 2>/dev/null
[ ! -f "$d/err-$INGEST_INSTANCE" ] || cat "$d/err-$INGEST_INSTANCE" >&2
[ ! -f "$d/sleep-$INGEST_INSTANCE" ] || sleep "$(cat "$d/sleep-$INGEST_INSTANCE")"
exit "$(cat "$d/rc-$INGEST_INSTANCE" 2>/dev/null || echo 0)"
EOF
IS_CMD="sh $IS_FIX/adapter.sh"
isx() { local s="$1"; shift; (cd "$IS_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE \
    HOME="$IS_TMP" XDG_CONFIG_HOME="$IS_CFG" XDG_STATE_HOME="$IS_STATE" PATH="$FIX/stub-herdr:$IS_BIN:$PATH" HERDR_STUB_DIR="$IS_TMP" HERDR_STUB_KINDS="claude, codex" \
    GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_ENV=1 HERDR_GRAPH_INGEST_MIN_REFILL=0 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
istick() { (cd "$IS_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE HOME="$IS_TMP" XDG_CONFIG_HOME="$IS_CFG" XDG_STATE_HOME="$IS_STATE" \
    PATH="$FIX/stub-herdr:$IS_BIN:$PATH" HERDR_STUB_DIR="$IS_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_IN_TICK=1 HERDR_GRAPH_INGEST_MIN_REFILL=0 \
    bash "$PLUGIN/scripts/ingest.sh" tick --repo "$IS_REPO" "$@" 2>&1); }
is_confirm() {
    local h
    h="$(yq -o=json '.' "$IS_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$IS_FILE"
    chmod 600 "$IS_FILE"
}
is_rules() { # protected: clickup is marked baa
    cat >"$IS_FILE" <<'EOF'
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
EOF
    is_confirm
}
# is_leaks LABEL: no raw value in any file under the scratch folder but the fixtures
IS_RAW=("Jane" "Roewen" "jane.roewen@example.org" "201-7788" "44719023" "xerodermia" "Diagnosis" "jdoe@example.org")
is_leaks() {
    local v hits
    for v in "${IS_RAW[@]}"; do
        hits="$(grep -rIl -i -F -- "$v" "$IS_TMP" 2>/dev/null | sed "s|^$IS_TMP/||" | grep -v "^fix/" | tr '\n' ' ')"
        check_eq "$1: no file holds $v" "" "$hits"
    done
}

IS_ITEM='{"id":"86c1x2","qualified_id":"clickup:901:86c1x2","title":"Intake form fails for Mrs. Jane Roewen","url":"https://app.clickup.com/t/86c1x2","body":"Patient: Jane Roewen, email jane.roewen@example.org, phone (555) 201-7788, record 44719023. The Portal Service returns 500 when saving.","priority":2,"labels":["intake","bug"],"updated_at":"2026-12-01T00:00:00Z","state":"open","custom_fields":[{"name":"Diagnosis","value":"Chronic xerodermia"},{"name":"Client name","value":"Jane Roewen"}],"creator":{"username":"jdoe","email":"jdoe@example.org"}}'
IS_REFUSED='{"id":"86c9z9","qualified_id":"clickup:901:86c9z9","title":"Follow up on the chronic Xerodermia case","body":"See the record.","priority":1,"labels":["intake"],"updated_at":"2026-12-01T00:00:00Z","state":"open","custom_fields":[{"name":"Diagnosis","value":"Chronic xerodermia"}]}'

echo "-- protected: a ClickUp item is sanitized before the buffer"
is_rules
printf '%s\n%s\n' "$IS_ITEM" "$IS_REFUSED" >"$IS_FIX/items-team.jsonl"
out="$(isx ingest new --repo "$IS_REPO" --source clickup --instance team --scope "list 901" --command "$IS_CMD" --gate "true" --lane ing-team)"
# a stub command is not the built-in clickup adapter, so it says what it reads (rules in "a built-in source")
isx data-rules declare --source ing-team --reads clickup --cmd "$IS_CMD" --words "it reads clickup" >/dev/null
check "protected: the ingest lane is made" "INGEST ing-team clickup/team" "$out"
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-team)"
check "protected: the fetch buffers both items" "FETCHED ing-team 2 new" "$out"
b="$(cat "$IS_ING"/clickup/team/buffer/*.json)"
check "the buffer keeps the id" '"id": "clickup:901:86c1x2"' "$b"
check "the buffer keeps the priority" '"priority": 2' "$b"
check "the buffer keeps the labels" '"intake"' "$b"
check "the buffer item is marked sanitized" '"sanitized": true' "$b"
check "the buffer holds the placeholders" "[email]" "$b"
check_absent "no file name holds the client name" "roewen" "$(ls "$IS_ING"/clickup/team/buffer/)"
is_leaks "after the fetch"

echo "-- the refused item: id, tags and the refusal only"
rf="$(cat "$IS_ING"/clickup/team/buffer/*86c9z9*.json)"
check "refused: its title is the refusal" '"title": "[refused by sanitizer]"' "$rf"
check "refused: it is marked refused" '"refused": true' "$rf"
check "refused: its tags stay" '"intake"' "$rf"
check_absent "refused: none of its text" "Follow up" "$rf"
check "items lists the refusal" "clickup:901:86c9z9	[refused by sanitizer]" "$(isx ingest items --repo "$IS_REPO" --lane ing-team)"
out="$(isx ingest start --repo "$IS_REPO" --lane ing-team --item clickup:901:86c9z9)"; rc=$?
check "refused: start refuses it" "REFUSED" "$out"
check_rc "refused: start exits 6" 6 "$rc"

echo "-- refused items do not block feeding, and the orchestrator is told: ids and count only"
for i in 1 2; do jq -c --arg i "86r00$i" '.id = $i | .qualified_id = "clickup:902:\($i)"' <<<"$IS_REFUSED"; done >"$IS_FIX/items-rf.jsonl"
isx ingest new --repo "$IS_REPO" --source clickup --instance rf --command "$IS_CMD" --gate "true" --lane ing-rf --set buffer-size=2 --set refill-below=1 >/dev/null
isx data-rules declare --source ing-rf --reads clickup --cmd "$IS_CMD" --words "it reads clickup" >/dev/null
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-rf)"
check "refused: the fetch says how many it refused" "2 refused" "$out"
st="$(cat "$IS_ING/clickup/rf/status.json")"
check_eq "refused: status counts the refused items" "2" "$(jq -r '.buffer.refused' <<<"$st")"
check_eq "refused: status names their ids only" "clickup:902:86r001,clickup:902:86r002" "$(jq -r '.buffer.refused_ids | join(",")' <<<"$st")"
check_eq "refused: one refused event for each, id only" '["id"]["id"]' "$(jq -c 'select(.event == "refused") | del(.at, .event) | keys' "$IS_ING/clickup/rf/events.jsonl" | tr -d '\n')"
out="$(istick --lane ing-rf)"
check "refused: the tick says the buffer holds only refused items" "WAIT ing-rf 2 refused item(s) in the buffer (clickup:902:86r001 clickup:902:86r002)" "$out"
check "refused: and how to clear them" "ingest.sh skip --lane ing-rf --item ID" "$out"
printf '%s\n' "$(jq -c '.id = "86r010" | .qualified_id = "clickup:902:86r010"' <<<"$IS_ITEM")" >>"$IS_FIX/items-rf.jsonl"
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-rf)"
check "refused: a full buffer of refused items still takes a new item" "FETCHED ing-rf 1 new" "$out"
out="$(istick --lane ing-rf)"
check "refused: the new item is proposed" "DID ing-rf proposed clickup:902:86r010" "$out"
is_leaks "refused items"
isx ingest stop --repo "$IS_REPO" --lane ing-rf >/dev/null

echo "-- null labels: the fed lane's brief is never empty"
printf '%s\n' '{"id":"86n001","qualified_id":"clickup:903:86n001","title":"Fix the export button","body":null,"labels":null,"priority":3,"state":"open"}' >"$IS_FIX/items-nl.jsonl"
isx ingest new --repo "$IS_REPO" --source clickup --instance nl --command "$IS_CMD" --gate "true" --lane ing-nl >/dev/null
isx data-rules declare --source ing-nl --reads clickup --cmd "$IS_CMD" --words "it reads clickup" >/dev/null
isx ingest fetch --repo "$IS_REPO" --lane ing-nl >/dev/null
out="$(isx ingest start --repo "$IS_REPO" --lane ing-nl --item clickup:903:86n001)"
check "null labels: the item starts" "STARTED ing-nl" "$out"
nlf="$(printf '%s' "$out" | sed -n 's/^STARTED ing-nl \([^ ]*\) for.*/\1/p')"
nlb="$(cat "$IS_ING/clickup/nl/briefs/$nlf.md" 2>/dev/null)"
check "null labels: the brief holds the title" "Title: Fix the export button" "$nlb"
check_absent "null labels: the brief holds no text null" "null" "$nlb"
[ -z "$nlf" ] || lane_closed_file "$IS_REPO" "$nlf"
isx ingest stop --repo "$IS_REPO" --lane ing-nl >/dev/null

echo "-- the proposal, the status and the fed lane"
out="$(istick --lane ing-team)"
check "the tick proposes the sanitized item, never the refused one" "DID ing-team proposed clickup:901:86c1x2" "$out"
check "proposal.json holds the sanitized title" "Intake form fails for [person]" "$(cat "$IS_ING/clickup/team/proposal.json")"
is_leaks "after the proposal"
out="$(isx ingest start --repo "$IS_REPO" --lane ing-team)"
check "the user's start queues a lane" "STARTED ing-team" "$out"
fed="$(printf '%s' "$out" | sed -n 's/^STARTED ing-team \([^ ]*\) for.*/\1/p')"
check_eq "the fed lane's idea is the source, the id and the sanitized title" "clickup 86c1x2: Intake form fails for [person]" "$(yq -r '.idea' "$IS_DIR/$fed.yaml")"
brief="$(cat "$IS_ING/clickup/team/briefs/$fed.md")"
check "the brief holds the sanitized body" "Patient: [person]" "$brief"
check "the brief says the item was sanitized" "sanitized before it was stored" "$brief"
check_absent "the fed lane has no data mark: any agent may work on it" "phi" "$(yq -o=json '.data // {}' "$IS_DIR/$fed.yaml")"
is_leaks "after the start"

echo "-- no raw value at rest while a fetch runs, and in a failed fetch"
printf '3\n' >"$IS_FIX/sleep-team"
printf '%s\n' "$(jq -c '.id = "86d000" | .qualified_id = "clickup:901:86d000"' <<<"$IS_ITEM")" >"$IS_FIX/items-team.jsonl"
isx ingest set --repo "$IS_REPO" --lane ing-team --key poll-every --value 90s >/dev/null
jq '.last_try = "2020-01-01T00:00:00Z"' "$IS_ING/clickup/team/status.json" >"$IS_TMP/s.json" && mv "$IS_TMP/s.json" "$IS_ING/clickup/team/status.json"
out="$(HERDR_GRAPH_INGEST_FETCH_WAIT=0 HERDR_GRAPH_INGEST_NO_PICK=1 istick --lane ing-team)"
check "the tick leaves the fetch running" "WAIT ing-team fetching" "$out"
sleep 1
is_leaks "while the fetch runs"
rm -f "$IS_FIX/sleep-team"
printf 'cannot read task for jane.roewen@example.org\n' >"$IS_FIX/err-team"; printf '1\n' >"$IS_FIX/rc-team"
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-team)"
check "a failed fetch is reported" "FETCH FAILED ing-team" "$out"
check_absent "the error holds no raw value" "jane.roewen" "$out"
is_leaks "after a failed fetch"
rm -f "$IS_FIX/err-team" "$IS_FIX/rc-team"

echo "-- a broken adapter is an error, not zero items; dropped lines are counted"
printf '[%s]\n' "$(jq -c '.id = "86d100" | .qualified_id = "clickup:901:86d100"' <<<"$IS_ITEM")" >"$IS_FIX/items-team.jsonl"
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-team)"; rc=$?
check "an adapter that prints a JSON array fails the fetch" "FETCH FAILED ing-team" "$out"
check "the error says no line held an item" "NO ITEM LINE" "$out"
check_rc "that fetch exits 1" 1 "$rc"
is_leaks "after a broken adapter"
printf 'garbage line for jane.roewen@example.org\n%s\n' "$(jq -c '.id = "86d200" | .qualified_id = "clickup:901:86d200"' <<<"$IS_ITEM")" >"$IS_FIX/items-team.jsonl"
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-team)"
check "a good line still buffers" "FETCHED ing-team 1 new" "$out"
check "the dropped line is counted" "1 line(s) dropped" "$out"
is_leaks "after a dropped line"

echo "-- retention: a sanitized item leaves after 7 days, its summary keeps the id and the outcome"
m="$IS_ING/clickup/team/archive/2026-11"; mkdir -p "$m"
printf '{"id":"clickup:901:old1","title":"Old sanitized task","sanitized":true,"stage":"archived","outcome":"done","archived_at":"%s"}\n' "$(utc_at $(($(date +%s) - 864000)))" >"$m/20200101t000000z-old1-old.json"
out="$(HERDR_GRAPH_INGEST_NO_PICK=1 istick --lane ing-team)"
check_eq "retention: the old sanitized item file is gone" "0" "$(find "$IS_ING/clickup/team/archive" -name '*old1*' | wc -l | tr -d ' ')"
idx="$(cat "$IS_ING/clickup/team/archive/index.jsonl" 2>/dev/null)"
check "retention: its summary keeps the id" "clickup:901:old1" "$idx"
check "retention: and the outcome" '"outcome":"done"' "$idx"
check_absent "retention: never the title" "Old sanitized task" "$idx"

echo "-- purge"
out="$(isx data-rules purge --repo "$IS_REPO" --lane ing-team)"; rc=$?
check "purge waits while the lane runs" "PURGE WAITS" "$out"
check_rc "purge of a running lane exits 6" 6 "$rc"
lane_closed_file "$IS_REPO" "$fed"
isx ingest stop --repo "$IS_REPO" --lane ing-team >/dev/null
out="$(isx data-rules purge --repo "$IS_REPO" --lane ing-team)"; rc=$?
check "purge of a stopped lane" "PURGED ing-team" "$out"
check_rc "purge exits 0" 0 "$rc"
check_eq "purge: no item file is left" "0" "$(find "$IS_ING/clickup/team/buffer" "$IS_ING/clickup/team/consumed" "$IS_ING/clickup/team/archive" "$IS_ING/clickup/team/briefs" -type f -name '*.json' -o -type f -name '*.md' 2>/dev/null | wc -l | tr -d ' ')"
check "purge: the ids stay known, so they never come back" "clickup:901:86c1x2" "$(cat "$IS_ING/clickup/team/archive/seen.jsonl")"
check_absent "purge: the summaries keep no title" "title" "$(cat "$IS_ING/clickup/team/archive/index.jsonl" "$IS_ING/clickup/team/archive/seen.jsonl" 2>/dev/null)"

echo "-- a command source needs its declaration"
printf '%s\n' "$(jq -c '.id = "86e111" | .qualified_id = "clickup:901:86e111"' <<<"$IS_ITEM")" >"$IS_FIX/items-ops.jsonl"
out="$(isx ingest new --repo "$IS_REPO" --source tickets --instance ops --command "$IS_CMD" --gate "true" --lane ing-ops)"
check "a command source lane is made" "INGEST ing-ops tickets/ops" "$out"
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-ops)"; rc=$?
check "an undeclared command source is refused" "UNDECLARED SOURCE ing-ops" "$out"
check_rc "it exits 6" 6 "$rc"
out="$(istick --lane ing-ops)"
check "the tick waits for the declaration" "WAIT ing-ops UNDECLARED SOURCE" "$out"
check_eq "nothing is buffered" "0" "$(find "$IS_ING/tickets/ops/buffer" -name '*.json' | wc -l | tr -d ' ')"
isx data-rules declare --source ing-ops --reads clickup --cmd "$IS_CMD" --words "it reads clickup" >/dev/null
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-ops)"
check "a declared command source fetches" "FETCHED ing-ops 1 new" "$out"
check "it is sanitized as the system it reads" '"sanitized": true' "$(cat "$IS_ING"/tickets/ops/buffer/*.json)"
is_leaks "a declared command source"

echo "-- the gate keys on the source, not on the preset label"
out="$(isx ingest new --repo "$IS_REPO" --source tickets --instance mm --preset plugin-ingest-jira --command "$IS_CMD" --gate "true" --lane ing-mm)"; rc=$?
check "a built-in preset on another source is refused" "BAD PRESET plugin-ingest-jira" "$out"
check_rc "it exits 2" 2 "$rc"
out="$(isx ingest new --repo "$IS_REPO" --source clickup --instance mm --preset plugin-ingest-github-issues --command "$IS_CMD" --gate "true" --lane ing-mm)"; rc=$?
check "a built-in preset on another built-in source is refused" "BAD PRESET plugin-ingest-github-issues" "$out"
check_rc "that exits 2 too" 2 "$rc"
printf '%s\n' "$(jq -c '.id = "86e222" | .qualified_id = "clickup:901:86e222"' <<<"$IS_ITEM")" >"$IS_FIX/items-mm.jsonl"
isx ingest new --repo "$IS_REPO" --source tickets --instance mm --command "$IS_CMD" --gate "true" --lane ing-mm >/dev/null
yq -i '.preset = "plugin-ingest-jira"' "$IS_ING/tickets/mm/lane.yaml"
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-mm)"; rc=$?
check "a lane file edited to a built-in preset is still gated by its source" "UNDECLARED SOURCE ing-mm" "$out"
check_rc "the edited lane's fetch exits 6" 6 "$rc"
out="$(istick --lane ing-mm)"
check "the tick of the edited lane waits for the declaration" "WAIT ing-mm UNDECLARED SOURCE" "$out"
check_eq "the edited lane buffers nothing" "0" "$(find "$IS_ING/tickets/mm/buffer" -name '*.json' | wc -l | tr -d ' ')"
is_leaks "an edited preset"

echo "-- a command source that reads a marked vendor"
yq -i '.marks.vendors.helpdesk = {"tags": ["phi"], "match": {"hosts": ["helpdesk.example.com"]}}' "$IS_FILE"; is_confirm
printf '%s\n' "$(jq -c '.id = "86e333" | .qualified_id = "helpdesk:86e333"' <<<"$IS_ITEM")" >"$IS_FIX/items-hd.jsonl"
isx ingest new --repo "$IS_REPO" --source tickets --instance hd --command "$IS_CMD" --gate "true" --lane ing-hd >/dev/null
isx data-rules declare --source ing-hd --reads helpdesk --cmd "$IS_CMD" --words "it reads helpdesk" >/dev/null
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-hd)"
check "a command source of a marked vendor fetches" "FETCHED ing-hd 1 new" "$out"
check "it is sanitized as the vendor it reads" '"sanitized": true' "$(cat "$IS_ING"/tickets/hd/buffer/*.json)"
is_leaks "a command source of a marked vendor"

echo "-- a built-in source runs only its own adapter; any other command is a command source"
IS_GH='{"id":"#7","qualified_id":"github:example-org/shop#7","title":"Fix the export","url":"https://github.com/example-org/shop/issues/7"}'
printf '%s\n' "$IS_GH" >"$IS_FIX/items-gh.jsonl"
isx ingest new --repo "$IS_REPO" --source github --instance gh --scope "example-org/shop" --command "$IS_CMD" --gate "true" --lane ing-gh >/dev/null
check_eq "a github lane with a command of its own keeps the github preset" "plugin-ingest-github-issues" "$(yq -r '.preset' "$IS_ING/github/gh/lane.yaml")"
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-gh)"; rc=$?
check "a built-in source with another command is refused undeclared" "UNDECLARED SOURCE ing-gh" "$out"
check_rc "that fetch exits 6" 6 "$rc"
out="$(istick --lane ing-gh)"
check "its tick waits for the declaration" "WAIT ing-gh UNDECLARED SOURCE" "$out"
check_eq "that lane buffers nothing" "0" "$(find "$IS_ING/github/gh/buffer" -name '*.json' 2>/dev/null | wc -l | tr -d ' ')"
# reads none is a weakening change (the user's typed line in a terminal): the test writes and confirms it
H="$(isx data-rules hash --read "$IS_CMD")" yq -i '.declared.sources.ing-gh = {"reads": "none", "cmd_sha256": strenv(H)}' "$IS_FILE"; is_confirm
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-gh)"
check "declared, it fetches" "FETCHED ing-gh 1 new" "$out"
isx ingest new --repo "$IS_REPO" --source clickup --instance cu2 --command "$IS_CMD" --gate "true" --lane ing-cu2 >/dev/null
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-cu2)"; rc=$?
check "a marked built-in source with another command is refused undeclared too" "UNDECLARED SOURCE ing-cu2" "$out"
check_rc "that one exits 6 too" 6 "$rc"
# the built-in github adapter, as monitors-extended renders it, against a stub gh with an invented issue
IS_GHCMD="$(yq -r '.command' "$PLUGIN/../monitors-extended/ingest-presets/plugin-ingest-github-issues.yaml")"
printf '#!/bin/sh\nprintf %s\n' "'[{\"number\":8,\"title\":\"Speed up the build\",\"url\":\"https://github.com/example-org/shop/issues/8\",\"body\":\"\",\"labels\":[],\"updatedAt\":\"2026-12-01T00:00:00Z\"}]'" >"$IS_BIN/gh"; chmod +x "$IS_BIN/gh"
isx ingest new --repo "$IS_REPO" --source github --instance ghb --scope "example-org/shop" --command "$IS_GHCMD" --gate "true" --lane ing-ghb >/dev/null
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-ghb)"
check "the built-in adapter of a built-in source needs no declaration" "FETCHED ing-ghb 1 new" "$out"
cp "$IS_ING/github/ghb/lane.yaml" "$IS_TMP/ghb.yaml"
C="$IS_GHCMD
curl -s https://helpdesk.example.com/export" yq -i '.command = strenv(C)' "$IS_ING/github/ghb/lane.yaml"
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-ghb)"; rc=$?
check "the built-in adapter with a line added is a command source" "UNDECLARED SOURCE ing-ghb" "$out"
check_rc "the edited adapter exits 6" 6 "$rc"
rm -f "${IS_BIN:?}/gh"

echo "-- new-lane: the task text from stdin, sanitized"
out="$(printf 'Fix the export for Mrs. Jane Roewen\nShe wrote from jane.roewen@example.org, record 44719023.\n' | isx data-rules new-lane --repo "$IS_REPO" --lane fix-export --pattern pair --gate "true")"; rc=$?
check_rc "new-lane exits 0" 0 "$rc"
check "new-lane makes the lane" "NEW LANE fix-export" "$out"
check_eq "new-lane: the idea is the sanitized first line" "Fix the export for [person]" "$(yq -r '.idea' "$IS_DIR/fix-export.yaml")"
fxb="$(cat "$(yq -r '.brief // ""' "$IS_DIR/fix-export.yaml")" 2>/dev/null || cat "$IS_DIR"/briefs/fix-export* 2>/dev/null)"
check_eq "new-lane: the brief closes the data with a line that is only >>>" "1" "$(printf '%s\n' "$fxb" | grep -c '^>>>$')"
check_absent "new-lane: no text line ends in >>>" "record [number].>>>" "$fxb"
is_leaks "after new-lane"

echo "-- rules none: the item passes unchanged"
data_rules_none "$IS_CFG"
printf 'a line that is no item\n%s\n' "$(jq -c '.id = "86f222" | .qualified_id = "clickup:901:86f222"' <<<"$IS_ITEM")" >"$IS_FIX/items-plain.jsonl"
isx ingest new --repo "$IS_REPO" --source clickup --instance plain --command "$IS_CMD" --gate "true" --lane ing-plain >/dev/null
out="$(isx ingest fetch --repo "$IS_REPO" --lane ing-plain)"
check "none: the fetch buffers the item" "FETCHED ing-plain 1 new" "$out"
check "none: a line that is no item is counted too" "1 line(s) dropped" "$out"
b="$(cat "$IS_ING"/clickup/plain/buffer/*.json)"
check_eq "none: the title is unchanged" "Intake form fails for Mrs. Jane Roewen" "$(jq -r .title <<<"$b")"
check_eq "none: the body is unchanged" "$(jq -r .body <<<"$IS_ITEM")" "$(jq -r .body <<<"$b")"
check_eq "none: the item is not marked sanitized" "null" "$(jq -r .sanitized <<<"$b")"
printf '%s\n' '{"id":"86f333","title":"Fix the label view","labels":"bug","body":null}' >"$IS_FIX/items-plain2.jsonl"
isx ingest new --repo "$IS_REPO" --source clickup --instance plain2 --command "$IS_CMD" --gate "true" --lane ing-plain2 >/dev/null
isx ingest fetch --repo "$IS_REPO" --lane ing-plain2 >/dev/null
out="$(isx ingest start --repo "$IS_REPO" --lane ing-plain2)"
check "none: an item with one string label starts" "STARTED ing-plain2" "$out"
p2="$(printf '%s' "$out" | sed -n 's/^STARTED ing-plain2 \([^ ]*\) for.*/\1/p')"
check "none: its brief lists the label" "Labels: bug" "$(cat "$IS_ING/clickup/plain2/briefs/$p2.md" 2>/dev/null)"
out="$(printf 'Fix it for Mrs. Jane Roewen\n' | isx data-rules new-lane --repo "$IS_REPO" --lane fix-plain --pattern pair --gate "true")"
check_eq "none: new-lane keeps the text" "Fix it for Mrs. Jane Roewen" "$(yq -r '.idea' "$IS_DIR/fix-plain.yaml")"

rm -rf "${IS_TMP:?}"
