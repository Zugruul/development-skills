#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031  # each runner sets PATH for its own subshell only
# section-standupsince.sh -- sourced by run-tests.sh; do not run standalone.
# The standup since the start (lane.sh standup summary --since start, lane.sh standup settings;
# src/standup.sh su_summary_opts): every lane file whatever its age, from the day the oldest CLOSED lane
# was made, with the archived days; the projects standup-settings.json excludes left out; the item names
# (no "User DATE:" idea text, the PR title from the main branch log); the bookkeeping lanes left out.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SS_TMP="$(mktemp -d)"
SS_REPO="$SS_TMP/repo"
git init -q -b main "$SS_REPO"
mkdir -p "$SS_REPO/plugins/alpha" "$SS_REPO/plugins/herdr" "$SS_REPO/archived/old-tool"
echo a >"$SS_REPO/plugins/alpha/a" && echo h >"$SS_REPO/plugins/herdr/a" && echo o >"$SS_REPO/archived/old-tool/a"
git -C "$SS_REPO" add -A && git -C "$SS_REPO" -c user.name=t -c user.email=t@t commit -q -m init
# a squash merge on main names its PR: the title of an old own PR the lane file kept without it
git -C "$SS_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "feat(alpha): the old parser (#7)"
SS_DIR="$SS_REPO/.git/herdr-graph"
ss() { (cd "$SS_REPO" && export PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SS_TMP" HERDR_GRAPH_IN_TICK=1 NO_COLOR=1 TZ=UTC && bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$SS_REPO" 2>&1); }
SS_NOW="2026-12-09T15:00:00Z"
ssnew() { # LANE WHERE PATCH [PATTERN]
    ss new --lane "$1" --pattern "${4:-solo}" --idea "make the thing" --gate true --branch "feat/$1" >/dev/null
    jq -c '.' <<<"$3" >"$SS_TMP/$1.patch.json"
    yq -i -o=yaml ". *= load(\"$SS_TMP/$1.patch.json\")" "$SS_DIR/$1.yaml"
    case "$2" in closed) mkdir -p "$SS_DIR/closed"; mv "$SS_DIR/$1.yaml" "$SS_DIR/closed/$1.yaml" ;; esac
}
pr() { # number state title [mergedAt] [createdAt]
    jq -cn --argjson n "$1" --arg s "$2" --arg t "$3" --arg m "${4:-}" --arg c "${5:-}" \
        '{number: $n, url: "https://github.com/o/repo/pull/\($n)", state: $s} + (if $t != "" then {title: $t} else {} end) + (if $m != "" then {mergedAt: $m} else {} end) + (if $c != "" then {createdAt: $c} else {} end)'; }
ent() { jq -cn --argjson i "$1" --arg ty "$2" --arg at "$3" --arg t "$4" '{id: $i, type: $ty, at: $at, text: $t, by: "engine"}'; }

echo "== standup since: the idea as a name (su_idea_name) =="
# shellcheck source=/dev/null
. "$PLUGIN/scripts/src/standup.sh"
q="'"
nm() { jq -rn --arg t "$1" "$STANDUP_JQ"' $t | su_idea_name'; }
check_eq "no User DATE: prefix, no quotes" "Don${q}t ask again" "$(nm "User 2026-12-10: ${q}Don${q}t ask again${q}")"
check_eq "no new lane instruction" "Migrate the engine to rust" "$(nm "User 2026-12-09: ${q}new lane investigate ONLY: migrate the engine to rust. More words")"
check_eq "no Hotfix (user ...) label" "Close the panes" "$(nm "Hotfix (user 2026-12-01): close the panes")"
check_eq "a plain idea stays" "Plan the release" "$(nm "Plan the release.")"
check_eq "reopen lane X: X, then its words" "Herdr-gui: works one PR for everything" "$(nm "User 2026-12-10: ${q}reopen lane herdr-gui, it works one PR for everything. single lane${q}")"
check_eq "no note for the orchestrator in brackets" "Finish the GUI front end, phase by phase" "$(nm "Finish the GUI front end, phase by phase (G2 now; later phases after the user${q}s decisions) (user 2026-12-09)")"
check_eq "no (user ..., need N) note" "Show the cost" "$(nm "Show the cost (user 2026-12-09, need 397)")"
check_eq "only the part before a semicolon: the rest is instructions" "Adjust the standup language" "$(nm "User 2026-12-10: adjust the standup language; keep technical terms natural")"
pn() { jq -rn --arg t "$1" "$STANDUP_JQ"' $t | su_name(null)'; }
check_eq "a PR title: no lint code, \$? in words" "Rewrite the tick check without the exit status after a condition" "$(pn "fix(x): rewrite the tick check without \$? after a condition (SC2319)")"
check_eq "a PR title: a [label] in quotes, no backticks, no (#N)" "\"address all\" in lower case, left of collapse" "$(pn "feat(x): [address all] in lower case, left of \`collapse\` (#911)")"
check_eq "a PR title: its own quotes and brackets stay" "Facts read ${q}no pull request yet${q}, not ${q}#null null${q} (macOS, Linux)" "$(pn "fix(x): facts read ${q}no pull request yet${q}, not ${q}#null null${q} (macOS, Linux)")"
echo "== standup since: the summary on top (su_brief) =="
br() { jq -rn --argjson g "$4" "$STANDUP_JQ"" su_brief($1; $2; $3; \$g)"; }
check_eq "brief: done, today, going named, no blockers" "3 changes finished since Mon Dec 7, 1 of them today. Still going: A (in review). No blockers." "$(br '"Mon Dec 7"' 3 1 '[{"name":"A","status":"in_review"}]')"
check_eq "brief: a blocker with what it waits for" "Nothing finished. Still going: B (blocked). Blocked: B: the security review." "$(br null 0 null '[{"name":"B","status":"blocked","now":"blocked: the security review"}]')"
check_eq "brief: more than 3 going are counted by status" "1 change finished. 4 changes still going: 1 in review and 3 in progress. No blockers." "$(br null 1 null '[{"name":"a","status":"in_progress"},{"name":"b","status":"in_progress"},{"name":"c","status":"in_review"},{"name":"d","status":"in_progress"}]')"
check_eq "brief: nothing at all still says so" "Nothing finished. Nothing is in progress. No blockers." "$(br null 0 null '[]')"

echo "== standup since: the lanes =="
# the oldest lane, CLOSED, made Nov 20, with no entries left (archived): only its day counts
ssnew old closed '{"state": "closed", "created": "2026-11-20T08:00:00Z", "history": ["2026-11-20T12:00:00Z lane closed"]}'
# merged Nov 21, PR title only in the main branch log
ssnew p7 closed "$(jq -cn --argjson p "$(pr 7 MERGED '' 2026-11-21T10:00:00Z 2026-11-21T09:00:00Z)" --argjson e1 "$(ent 1 started 2026-11-21T09:00:00Z x)" --arg i "User 2026-11-21: ${q}fix the parser${q}" \
    '{state: "closed", created: "2026-11-21T08:00:00Z", idea: $i, history: ["2026-11-21T11:00:00Z lane closed"], facts: {pr: $p, own_prs: [$p]}, standup: {entries: [$e1]}}')"
# a killed project: its scope, and an idea that names its folder
ssnew k1 closed "$(jq -cn --argjson p "$(pr 8 MERGED 'feat(old-tool): more' 2026-12-08T10:00:00Z 2026-12-08T09:00:00Z)" --argjson e1 "$(ent 1 started 2026-12-08T09:00:00Z x)" \
    '{state: "closed", created: "2026-12-08T08:00:00Z", history: ["2026-12-08T11:00:00Z lane closed"], facts: {pr: $p, own_prs: [$p]}, standup: {entries: [$e1]}}')"
ssnew k2 open "$(jq -cn --argjson e1 "$(ent 1 started 2026-12-09T09:00:00Z x)" \
    '{state: "working", created: "2026-12-09T08:00:00Z", idea: "Fix the old-tool installer", standup: {entries: [$e1]}}')"
# an idea that names a project folder: under that project; a plain word (herdr) alone names none
ssnew h1 open "$(jq -cn --argjson e1 "$(ent 1 started 2026-12-09T09:00:00Z x)" --arg i "User 2026-12-09: ${q}make plugins/herdr faster${q}" \
    '{state: "working", created: "2026-12-09T08:00:00Z", idea: $i, standup: {entries: [$e1]}}')"
ssnew h2 open "$(jq -cn --argjson e1 "$(ent 1 started 2026-12-09T09:00:00Z x)" \
    '{state: "working", created: "2026-12-09T08:00:00Z", idea: "Make the herdr tabs nicer", standup: {entries: [$e1]}}')"
# bookkeeping: the action items of another lane (no PR), a finished investigate lane (no PR)
ssnew ai open "$(jq -cn --argjson e1 "$(ent 1 started 2026-12-09T09:00:00Z x)" \
    '{state: "working", created: "2026-12-09T08:00:00Z", idea: "action items of lane h1", standup: {entries: [$e1]}}')"
ssnew inv closed "$(jq -cn --argjson e1 "$(ent 1 started 2026-12-08T09:00:00Z x)" --arg i "User 2026-12-08: ${q}new lane investigate ONLY: why${q}" \
    '{state: "closed", pattern: "investigate", created: "2026-12-08T08:00:00Z", idea: $i, history: ["2026-12-08T11:00:00Z lane closed"], standup: {entries: [$e1]}}')"
# bookkeeping: a lane of no ticket and no PR, closed while it was working, with no work of its own
ssnew reo closed "$(jq -cn --argjson e1 "$(ent 1 started 2026-12-08T09:00:00Z x)" --arg i "User 2026-12-08: ${q}reopen lane h2, one PR${q}" \
    '{state: "closed", created: "2026-12-08T08:00:00Z", idea: $i, history: ["2026-12-08T10:00:00Z state working -> closed: the lane file is closed"], standup: {entries: [$e1]}}')"
# an archived day older than every lane entry: one line no lane gives, one the lane p7 gives again
printf '%s\n' '{"kind":"day","day":"2026-11-20","archived_at":"2026-12-01T00:00:00Z","done":[{"key":"k9","name":"Archived thing","name_from":"pr","pr":null,"lanes":[],"at":"2026-11-20T10:00:00Z"}]}' \
    '{"kind":"day","day":"2026-11-21","archived_at":"2026-12-01T00:00:00Z","done":[{"key":"https://github.com/o/repo/pull/7","name":"Old parser","name_from":"pr","pr":{"n":7,"url":"https://github.com/o/repo/pull/7"},"lanes":[],"at":"2026-11-21T10:00:00Z"}]}' >"$SS_DIR/standup-archive.jsonl"

echo "== standup since: every jq version compiles the program (jq 1.7.1 rejects \"f? .x\") =="
check_eq "STANDUP_JQ compiles with $(jq --version 2>&1)" "" "$(jq -n "$STANDUP_JQ"' null' 2>&1 >/dev/null)"
check_eq "a blocked history line gives its words (su_backfill)" '"blocked: waits for the vendor list"|"blocked"' \
    "$(jq -c "$STANDUP_JQ"' [su_backfill({}).add[] | select(.type == "blocker") | .text] | "\(.[0] | tojson)|\(.[1] | tojson)"' -r \
        <<<'{"state": "working", "created": "2026-12-09T08:00:00Z", "history": ["2026-12-09T09:00:00Z impl blocked - waits for the vendor list", "2026-12-09T10:00:00Z review blocked"]}')"
# blocked and ongoing history on open and CLOSED lanes, with PRs: the summary since the start must build
ssnew b1 open "$(jq -cn --argjson p "$(pr 9 OPEN 'fix(alpha): the vendor list' '' 2026-12-09T09:00:00Z)" --argjson e1 "$(ent 1 started 2026-12-09T09:00:00Z x)" \
    '{state: "working", created: "2026-12-09T08:00:00Z", history: ["2026-12-09T08:30:00Z state queued -> working", "2026-12-09T10:00:00Z impl blocked - waits for the vendor list"],
      facts: {pr: $p, own_prs: [$p]}, standup: {entries: [$e1]}}')"
ssnew b2 closed "$(jq -cn --argjson p "$(pr 10 MERGED 'fix(alpha): the retry' 2026-12-08T12:00:00Z 2026-12-08T09:00:00Z)" --argjson e1 "$(ent 1 started 2026-12-08T09:00:00Z x)" \
    '{state: "closed", created: "2026-12-08T08:00:00Z", history: ["2026-12-08T10:00:00Z impl blocked - waits for CI", "2026-12-08T11:00:00Z post ready", "2026-12-08T13:00:00Z lane closed"],
      facts: {pr: $p, own_prs: [$p]}, standup: {entries: [$e1]}}')"

echo "== standup since: the window and the start =="
win="$(ss standup summary --json --now "$SS_NOW")"
check_eq "window: a closed lane older than the files window is not read" "false" "$(jq -c '[.days[].day] | index("2026-11-21") != null' <<<"$win")"
out="$(ss standup summary --json --since start --now "$SS_NOW")"
check_eq "start: since the day the oldest CLOSED lane was made" '"2026-11-20"' "$(jq -c '.since' <<<"$out")"
check_eq "start: an old PR named by the main branch log, under its scope" '{"name":"The old parser","project":"alpha"}' \
    "$(jq -c '[.days[] | select(.day == "2026-11-21") | .done[]][0] | {name, project}' <<<"$out")"
check_eq "start: an archived day line no lane gives is shown, a line a lane gives is not twice" '["Archived thing"]|1' \
    "$(jq -c '[.days[] | select(.day == "2026-11-20") | .done[].name]' <<<"$out")|$(jq -c '[.days[].done[] | select(.pr.n == 7)] | length' <<<"$out")"
check_eq "start: matches the contract" "" \
    "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def standupSummary -f "$PLUGIN/tests/view-schema.jq" <<<"$out" 2>&1)"
check_eq "a bad --since is refused" "2" "$(ss standup summary --since yesterday >/dev/null; echo $?)"
check_eq "--since DAY: from that day on" '"2026-11-21"|["2026-11-21"]' "$(ss standup summary --json --since 2026-11-21 --now "$SS_NOW" | jq -r '"\(.since | tojson)|\([.days[].day | select(. < "2026-12-01")] | tojson)"')"

echo "== standup since: names and bookkeeping =="
names="$(jq -c '[.still_going[].name, .days[].done[].name]' <<<"$out")"
check_eq "no User DATE: name, no action items lane, no finished investigate lane, no lane closed with no work" "0" \
    "$(jq '[.[] | select(test("^User [0-9]|action items|investigate ONLY|^Why$|^H2"; "i"))] | length' <<<"$names")"
check_eq "an idea that names plugins/herdr goes under herdr" '"herdr"' "$(jq -c '[.still_going[] | select(.name == "Make plugins/herdr faster" or .name == "Make faster")][0].project' <<<"$out")"
check_eq "the plain word herdr names no project" 'null' "$(jq -c '[.still_going[] | select(.name == "Make the herdr tabs nicer")][0].project' <<<"$out")"
check_eq "summary: the plain summary is in the object" "true" "$(jq '.summary | test("^[0-9]+ changes? finished since .*[.]$")' <<<"$out")"
txt="$(ss standup summary --since start --now "$SS_NOW")"
check_eq "summary: the text says it on its third line" "$(jq -r .summary <<<"$out")" "$(sed -n 3p <<<"$txt")"
check_eq "summary: the note says it under its title" "$(jq -r .summary <<<"$out")" "$(ss standup summary --note --since start --now "$SS_NOW" | sed -n 3p)"

echo "== standup since: the settings =="
check_eq "before: the killed project shows" "2" "$(jq -c '[.still_going[], .days[].done[] | select(.project == "old-tool")] | length' <<<"$out")"
check "settings: drop a project and since start" 'STANDUP SETTINGS {"since":"start","exclude_projects":["old-tool"]}' "$(ss standup settings --since start --drop-project old-tool)"
out="$(ss standup summary --json --now "$SS_NOW")"
check_eq "settings: since start is the default of the summary" '"2026-11-20"' "$(jq -c '.since' <<<"$out")"
check_eq "settings: the dropped project is left out (scope and folder named in the idea)" "0" "$(jq -c '[.still_going[], .days[].done[] | select(.project == "old-tool")] | length' <<<"$out")"
check_eq "settings: --since window still gives the window" "true" "$(ss standup summary --json --since window --now "$SS_NOW" | jq '.since > "2026-11-21"')"
check_eq "settings: keep the project and back to the window" 'STANDUP SETTINGS {}' "$(ss standup settings --since window --keep-project old-tool)"
check_eq "settings: a bad project name is refused" "2" "$(ss standup settings --drop-project 'a b' >/dev/null; echo $?)"
check_eq "the lane files and the archive are untouched" "11|2" "$(find "$SS_DIR" -name '*.yaml' | wc -l | tr -d ' ')|$(grep -c . "$SS_DIR/standup-archive.jsonl")"

rm -rf "${SS_TMP:?}"
