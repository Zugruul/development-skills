#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031  # each runner sets PATH for its own subshell only
# section-standupsummary.sh -- sourced by run-tests.sh; do not run standalone.
# The standup summary (src/standup.sh su_summary; lane.sh standup summary; the engine's
# view-standup.json): every lane, open, CLOSED and cleared, since the oldest started change (at most
# STANDUP_SUMMARY_DAYS back), cut into "Still going" and one block per day of finished changes. The
# human name of an item (a title in words, else the PR title without its type(scope): prefix, else the
# idea), the lane's own pull requests (facts.own_prs, never a mentioned one), one started and one done
# entry per own pull request at the pull request's own times, and the title entry type.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SS_TMP="$(mktemp -d)"
SS_REPO="$SS_TMP/repo"
git init -q -b main "$SS_REPO" && git -C "$SS_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
SS_DIR="$SS_REPO/.git/herdr-graph"
printf '{}' >"$SS_TMP/state.json"
# no tick: only lane.sh writes (HERDR_GRAPH_IN_TICK=1); a fixed clock (--now) and UTC days
ss() { (cd "$SS_REPO" && export PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SS_TMP" HERDR_GRAPH_IN_TICK=1 NO_COLOR=1 TZ=UTC && bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$SS_REPO" 2>&1); }
ssl() { yq -o=json '.' "$SS_DIR/$1.yaml" | jq -c "$2"; }
SS_NOW="2026-12-09T15:00:00Z"
# ssnew LANE WHERE PATCH: a lane file, then its record set (open, closed or cleared folder)
ssnew() {
    ss new --lane "$1" --pattern solo --idea "make the thing" --gate true --branch "feat/$1" >/dev/null
    jq -c '.' <<<"$3" >"$SS_TMP/$1.patch.json"
    yq -i -o=yaml ". *= load(\"$SS_TMP/$1.patch.json\")" "$SS_DIR/$1.yaml"
    case "$2" in
    closed) mkdir -p "$SS_DIR/closed"; mv "$SS_DIR/$1.yaml" "$SS_DIR/closed/$1.yaml" ;;
    cleared) mkdir -p "$SS_DIR/closed/cleared"; mv "$SS_DIR/$1.yaml" "$SS_DIR/closed/cleared/$1.yaml" ;;
    esac
}
sssum() { ss standup summary --json --now "$SS_NOW"; }
ssq() { sssum | jq -c "$1"; }
pr() { # number state title [mergedAt] [createdAt]
    jq -cn --argjson n "$1" --arg s "$2" --arg t "$3" --arg m "${4:-}" --arg c "${5:-}" \
        '{number: $n, url: "https://github.com/o/r/pull/\($n)", title: $t, state: $s} + (if $m != "" then {mergedAt: $m} else {} end) + (if $c != "" then {createdAt: $c} else {} end)'; }
ent() { # id type at text [ref]
    jq -cn --argjson i "$1" --arg ty "$2" --arg at "$3" --arg t "$4" --arg r "${5:-}" '{id: $i, type: $ty, at: $at, text: $t, by: "engine"} + (if $r != "" then {ref: $r} else {} end)'; }

echo "== standup summary: su_name, the PR title without its prefix =="
nm() { jq -rn --arg t "$1" "$STANDUP_JQ"' $t | su_name(null)'; }
# shellcheck source=/dev/null
. "$PLUGIN/scripts/src/standup.sh"
check_eq "feat(scope): x gives X" "Standup timeline, the standup tab" "$(nm "feat(herdr-graph-engineering): standup timeline, the standup tab")"
check_eq "fix!: y gives Y" "Y is fixed" "$(nm "fix!: y is fixed")"
check_eq "no prefix: the words, first letter upper case" "Plain words" "$(nm "plain words")"
check_eq "a ticket key is left out" "Pay faster" "$(jq -rn "$STANDUP_JQ"' "feat: PAY-12 pay faster" | su_name("PAY-12")')"
check_eq "a long title with no clause boundary stays whole, no …" "true" "$(nm "feat: $(printf 'word %.0s' $(seq 1 40))" | jq -R 'endswith("…") | not' )"
check_eq "a long title with no clause boundary keeps every word" "40" "$(nm "feat: $(printf 'word %.0s' $(seq 1 40))" | wc -w | tr -d ' ')"
SS_LONG="adjust standup language to be concise, coherent and good for standups; keep the PR column aligned; wrap long lines under the text"
check_eq "a long text ends at its last clause boundary within 100 characters" "Adjust standup language to be concise, coherent and good for standups; keep the PR column aligned" "$(nm "$SS_LONG")"
check_eq "a long text before a dash ends at the dash" "Complete the system health monitor (monitors-extended) with the GPU, swap, disk and temperatures" "$(nm "complete the system health monitor (monitors-extended) with the GPU, swap, disk and temperatures - alias monitor-system-health for the old name")"

echo "== standup summary: done, still going, names, own PRs =="
P1='https://github.com/o/r/pull/1'
# done today: one own PR merged, the lane CLOSED, a title-less lane: its name from the PR title
ssnew one closed "$(jq -cn --argjson p "$(pr 1 MERGED 'feat(x): ship the parser' 2026-12-09T10:00:00Z 2026-12-08T09:00:00Z)" \
    --argjson e1 "$(ent 1 started 2026-12-08T09:00:00Z 'ship the parser' "$P1")" --argjson e2 "$(ent 2 'done' 2026-12-09T10:00:00Z 'PR #1 merged' "$P1")" \
    '{state: "closed", created: "2026-12-08T08:00:00Z", history: ["2026-12-09T11:00:00Z lane closed"], facts: {pr: {state: "UNKNOWN"}, own_prs: [$p]}, standup: {entries: [$e1, $e2]}}')"
# still going, blocked, with a title in words and an idea that mentions a foreign merged PR
ssnew two open "$(jq -cn --argjson e1 "$(ent 1 started 2026-12-06T09:00:00Z 'data rules')" --argjson e2 "$(ent 2 blocker 2026-12-09T09:00:00Z 'blocked: waits for your choice on the vendor list')" \
    --argjson t '{"id": 3, "type": "title", "at": "2026-12-06T09:00:01Z", "text": "Data rules phase 7", "by": "orchestrator"}' \
    '{state: "working", created: "2026-12-06T08:00:00Z", idea: "build it like https://github.com/o/r/pull/77 did", paused: {until: "x"},
      facts: {mentioned: [{number: 77, url: "https://github.com/o/r/pull/77", state: "MERGED", mergedAt: "2026-12-09T08:00:00Z"}]},
      standup: {entries: [$e1, $e2, $t]}}')"
# still going, in review: a finished lane (done) whose own PR is still open
ssnew three open "$(jq -cn --argjson p "$(pr 3 OPEN 'fix(y): opencode profiles' '' 2026-12-07T12:00:00Z)" --argjson e1 "$(ent 1 started 2026-12-07T12:00:00Z 'x')" \
    --argjson e2 "$(ent 2 in_review 2026-12-08T12:00:00Z 'in review: waiting on CI or human review (PR #3)' https://github.com/o/r/pull/3)" \
    '{state: "done", state_since: "2026-12-08T13:00:00Z", created: "2026-12-07T11:00:00Z", facts: {pr: $p, own_prs: [$p]}, standup: {entries: [$e1, $e2]}}')"
# a lane in state done, its one own PR merged, still in the open folder: done, placed by mergedAt (no done entry)
ssnew four open "$(jq -cn --argjson p "$(pr 4 MERGED 'feat: four' 2026-12-08T16:00:00Z 2026-12-08T09:00:00Z)" --argjson e1 "$(ent 1 started 2026-12-08T09:00:00Z 'x')" \
    '{state: "done", state_since: "2026-12-08T17:00:00Z", created: "2026-12-08T08:00:00Z", facts: {pr: $p, own_prs: [$p]}, standup: {entries: [$e1]}}')"
# a plan lane with no PR, finished (done): done on its state_since day
ssnew five open "$(jq -cn --argjson e1 "$(ent 1 started 2026-12-07T09:00:00Z 'x')" \
    '{state: "done", state_since: "2026-12-07T18:00:00Z", created: "2026-12-07T08:00:00Z", idea: "Plan the cache. More words here.", standup: {entries: [$e1]}}')"
# landable: first own PR merged, a second one open: still going, and a ✓ line for the first
ssnew six open "$(jq -cn --argjson p1 "$(pr 61 MERGED 'feat: first half' 2026-12-08T10:00:00Z 2026-12-07T10:00:00Z)" --argjson p2 "$(pr 62 OPEN 'feat: second half' '' 2026-12-08T11:00:00Z)" \
    --argjson e1 "$(ent 1 started 2026-12-07T10:00:00Z 'x')" \
    '{state: "landable", created: "2026-12-07T09:00:00Z", facts: {pr: $p2, own_prs: [$p1, $p2]}, standup: {entries: [$e1], in_progress: {at: "2026-12-09T10:00:00Z", text: "fixing the second half"}}}')"
# abandoned: lane closed, its one own PR closed unmerged: left out
ssnew seven closed "$(jq -cn --argjson p "$(pr 7 CLOSED 'feat: seven')" --argjson e1 "$(ent 1 started 2026-12-08T09:00:00Z 'x')" \
    '{state: "closed", history: ["2026-12-08T12:00:00Z lane closed"], facts: {pr: {state: "UNKNOWN"}, own_prs: [$p]}, standup: {entries: [$e1]}}')"
# excluded done entry: the item is not shown
ssnew eight closed "$(jq -cn --argjson p "$(pr 8 MERGED 'feat: eight' 2026-12-09T09:00:00Z)" --argjson e1 "$(ent 1 started 2026-12-08T09:00:00Z 'x')" \
    --argjson e2 "$(ent 2 'done' 2026-12-09T09:00:00Z 'PR #8 merged' https://github.com/o/r/pull/8 | jq -c '.excluded = true')" \
    '{state: "closed", history: ["2026-12-09T09:30:00Z lane closed"], facts: {pr: {state: "UNKNOWN"}, own_prs: [$p]}, standup: {entries: [$e1, $e2]}}')"
# cleared lane, merged yesterday; a monitor lane never counts
ssnew nine cleared "$(jq -cn --argjson p "$(pr 9 MERGED 'chore: nine' 2026-12-08T09:00:00Z)" --argjson e1 "$(ent 1 started 2026-12-08T08:00:00Z 'x')" \
    '{state: "closed", history: ["2026-12-08T10:00:00Z lane closed"], facts: {pr: {state: "UNKNOWN"}, own_prs: [$p]}, standup: {entries: [$e1]}}')"
ssnew mon open '{"pattern": "monitor", "state": "monitoring", "standup": {"entries": [{"id": 1, "type": "started", "at": "2026-12-09T01:00:00Z", "text": "x"}]}}'
# old lane, no own_prs record: facts.pr counts
ssnew old open "$(jq -cn --argjson p "$(pr 10 MERGED 'feat: old one' 2026-12-09T07:00:00Z)" --argjson e1 "$(ent 1 started 2026-12-08T07:00:00Z 'x')" \
    '{state: "merged", created: "2026-12-08T06:00:00Z", facts: {pr: $p}, standup: {entries: [$e1]}}')"

out="$(sssum)"
check_eq "the file shape" '[1,"2026-12-09"]' "$(jq -c '[.view_version, .today]' <<<"$out")"
check_eq "since: the oldest started change" '"2026-12-06"' "$(jq -c '.since' <<<"$out")"
check_eq "still going: newest start first" '["three","six","two"]' "$(jq -c '[.still_going[] | .lanes[0].lane]' <<<"$out")"
check_eq "a title in words wins" '["Data rules phase 7","title"]' "$(jq -c '.still_going[] | select(.lanes[0].lane == "two") | [.name, .name_from]' <<<"$out")"
check_eq "blocked: status and its words" '["blocked","waits for your choice on the vendor list",3]' "$(jq -c '.still_going[] | select(.lanes[0].lane == "two") | [.status, .now, .age_days]' <<<"$out")"
check_eq "a finished lane with an open own PR is in review; (PR #N) left out" '["in_review","in review: waiting on CI or human review",3,"Opencode profiles"]' \
    "$(jq -c '.still_going[] | select(.lanes[0].lane == "three") | [.status, .now, .pr.n, .name]' <<<"$out")"
check_eq "landable: in review, the pinned line, the open PR" '["in_review","fixing the second half",62]' "$(jq -c '.still_going[] | select(.lanes[0].lane == "six") | [.status, .now, .pr.n]' <<<"$out")"
check_eq "the days, newest first" '["2026-12-09","2026-12-08","2026-12-07"]' "$(jq -c '[.days[].day]' <<<"$out")"
check_eq "today: the CLOSED lane's merge and the merged lane in the open folder" '[["Ship the parser","pr",1],["Old one","pr",10]]' \
    "$(jq -c '[.days[0].done[] | [.name, .name_from, .pr.n]]' <<<"$out")"
check_eq "yesterday: by mergedAt, the merged first PR of a still going item, the cleared lane" '[4,61,9]' "$(jq -c '[.days[1].done[] | .pr.n]' <<<"$out")"
check_eq "the cleared lane says where it is" '"cleared"' "$(jq -c '.days[1].done[] | select(.pr.n == 9) | .lanes[0].where' <<<"$out")"
check_eq "a merged PR of a still going item: its own name" '"First half"' "$(jq -c '.days[1].done[] | select(.pr.n == 61) | .name' <<<"$out")"
check_eq "a plan lane with no PR: done on its state_since day, named from the idea" '[["Plan the cache","idea",null]]' "$(jq -c '[.days[2].done[] | [.name, .name_from, .pr]]' <<<"$out")"
check_absent "a foreign mentioned PR never counts" '"n":77' "$out"
check_absent "abandoned work is left out" '"n":7,' "$out"
check_absent "an excluded done entry hides the item" '"n":8,' "$out"
check_absent "a monitor lane never counts" '"mon"' "$out"

echo "== standup summary: the 14-day cut, days with a UTC offset, the lanes order =="
ssnew ancient closed "$(jq -cn --argjson p "$(pr 20 MERGED 'feat: ancient' 2026-11-01T09:00:00Z)" --argjson e1 "$(ent 1 started 2026-10-30T09:00:00Z 'x')" \
    '{state: "closed", history: ["2026-11-01T10:00:00Z lane closed"], facts: {pr: {state: "UNKNOWN"}, own_prs: [$p]}, standup: {entries: [$e1]}}')"
check_eq "since: at most 14 days back" '"2026-11-25"' "$(ssq '.since')"
check_absent "a change done before the cut is left out" '"n":20' "$(sssum)"
out="$(cd "$SS_REPO" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SS_TMP" HERDR_GRAPH_IN_TICK=1 TZ=Asia/Tokyo bash "$PLUGIN/scripts/lane.sh" standup summary --json --now 2026-12-09T15:30:00Z --repo "$SS_REPO" 2>&1)"
check_eq "days are local days: +09:00 moves today to Dec 10" '"2026-12-10"' "$(jq -c '.today' <<<"$out")"
check_eq "and the merge at 10:00Z lands on Dec 9 local" 'true' "$(jq -c 'any(.days[]; .day == "2026-12-09" and any(.done[]; .pr.n == 1))' <<<"$out")"
# two lanes with one ticket: one item; lanes open first, then closed
ssnew tka open "$(jq -cn --argjson e1 "$(ent 1 started 2026-12-09T08:00:00Z 'x')" '{state: "working", created: "2026-12-09T07:00:00Z", inputs: {ticket: "ABC-1"}, standup: {entries: [$e1]}}')"
ssnew tkb closed "$(jq -cn --argjson e1 "$(ent 1 started 2026-12-08T08:00:00Z 'x')" '{state: "closed", created: "2026-12-08T07:00:00Z", inputs: {ticket: "ABC-1"}, history: ["2026-12-08T09:00:00Z lane closed"], standup: {entries: [$e1]}}')"
check_eq "one item per ticket, open lanes first" '[[{"lane":"tka","where":"open"},{"lane":"tkb","where":"closed"}]]' "$(ssq '[.still_going[] | select(.key == "ABC-1") | .lanes]')"

echo "== standup summary: text and note =="
out="$(ss standup summary --now "$SS_NOW")"
check "text: since the first day" "since Wed Nov 25" "$out"
check "text: still going first" "Still going" "$out"
check "text: a blocked item says so" "blocked: waits for your choice on the vendor list" "$out"
check "text: today's block" "Today · Wed Dec 9" "$out"
check "text: yesterday's block" "Yesterday · Tue Dec 8" "$out"
check "text: a done line" "✓ Ship the parser" "$out"
out="$(ss standup summary --note --now "$SS_NOW")"
check "note: Done with the PR link" "- **Ship the parser**: [#1](https://github.com/o/r/pull/1)" "$out"
check "note: a CLOSED lane's merge, also when its entry was shared" "Old one" "$out"
check "note: Working with one bold status line" "  - **Blocked:** waits for your choice on the vendor list" "$out"
cp -r "$SS_DIR" "$SS_TMP/before"
ss standup summary --now "$SS_NOW" >/dev/null
check_eq "summary writes nothing" "same" "$(diff -r "$SS_DIR" "$SS_TMP/before" >/dev/null && echo same || echo changed)"

echo "== standup title: the item's name, never an entry =="
out="$(ss standup title --lane tka --text "Pay the vendor faster")"
check "title: says so" "STANDUP tka title" "$out"
check_eq "title: kept as a title entry by the orchestrator" '["title","Pay the vendor faster","orchestrator"]' "$(ssl tka '.standup.entries[-1] | [.type, .text, .by]')"
check_eq "title: the name of the item" '"Pay the vendor faster"' "$(ssq '.still_going[] | select(.key == "ABC-1") | .name')"
check_absent "title: not in show" "Pay the vendor faster" "$(ss standup show --lane tka)"
check_absent "title: not in copy" "title" "$(ss standup copy --lane tka)"
check_eq "title: not in the unshared count" '1' "$(yq -o=json '.' "$SS_DIR/tka.yaml" | jq -c "$STANDUP_JQ"' su_unshared | length')"
ss standup title --lane tka --text "" >/dev/null; check_rc "title: empty words are refused" 2 $?
ss standup add --lane tka --type title --text x >/dev/null; check_rc "title: only through standup title" 2 $?

echo "== per-PR entries: one started and one done for each own PR, at its own times =="
due() { yq -o=json '.' "$SS_DIR/$1.yaml" | jq -c "$STANDUP_JQ"' su_due("")'; }
ssnew pp open "$(jq -cn --argjson p1 "$(pr 31 MERGED 'feat: one' 2026-12-07T10:00:00Z 2026-12-06T10:00:00Z)" --argjson p2 "$(pr 32 MERGED 'feat: two' 2026-12-08T10:00:00Z 2026-12-07T11:00:00Z)" \
    '{state: "merged", paused: null, nodes: {}, facts: {pr: $p2, own_prs: [$p1, $p2]}, standup: {entries: [], auto: {keys: ["started", "done"]}}}')"
out="$(due pp)"
check_eq "the old keys count for the first own PR" '["started:https://github.com/o/r/pull/32","done:https://github.com/o/r/pull/32"]' "$(jq -c '[.add[].key]' <<<"$out")"
check_eq "a late done gets the PR's mergedAt, started its createdAt" '[["started","2026-12-07T11:00:00Z"],["done","2026-12-08T10:00:00Z"]]' "$(jq -c '[.add[] | [.type, .at]]' <<<"$out")"
check_eq "the started text is that PR's title" '"feat: two"' "$(jq -c '.add[0].text' <<<"$out")"
ssnew pq open "$(jq -cn --argjson p1 "$(pr 41 MERGED 'feat: one' 2026-12-07T10:00:00Z)" \
    '{state: "merged", facts: {pr: $p1, own_prs: [$p1]}, standup: {entries: [], auto: {keys: ["done:https://github.com/o/r/pull/41"]}}}')"
check_eq "a per-PR key already seen adds nothing more" '[]' "$(due pq | jq -c '[.add[] | select(.type == "done")]')"
ssnew pf open "$(jq -cn --argjson p1 "$(pr 51 MERGED 'feat: mine' 2026-12-07T10:00:00Z)" \
    '{state: "merged", idea: "like https://github.com/o/r/pull/99", facts: {pr: $p1, own_prs: [$p1], mentioned: [{number: 99, url: "https://github.com/o/r/pull/99", state: "MERGED"}]}, standup: {entries: [], auto: {keys: ["started", "done"]}}}')"
check_eq "a mentioned PR gets no entry" '[]' "$(due pf | jq -c '[.add[].key]')"
ss standup auto --lane pp >/dev/null
check_eq "lane.sh standup auto keeps each entry's own time" '[["started","2026-12-07T11:00:00Z"],["done","2026-12-08T10:00:00Z"]]' \
    "$(ssl pp '[.standup.entries[] | [.type, .at]]')"

bfd() { yq -o=json '.' "$SS_DIR/$1.yaml" | jq -c "$STANDUP_JQ"' su_backfill({}) | [.add[] | [.type, .at, (.ref // "")]]'; }
ssnew pb open "$(jq -cn --argjson p1 "$(pr 81 MERGED 'feat: one' 2026-12-07T10:00:00Z 2026-12-06T10:00:00Z)" --argjson p2 "$(pr 82 MERGED 'feat: two' 2026-12-08T10:00:00Z 2026-12-07T11:00:00Z)" \
    '{state: "merged", history: ["2026-12-06T09:00:00Z lane created", "2026-12-07T10:00:00Z state landable -> merged: PR #81 merged"], facts: {pr: $p2, own_prs: [$p1, $p2]}, standup: {entries: [], auto: {keys: []}}}')"
check_eq "backfill: a later own PR gets its started and done at its own times" \
    '[["started","2026-12-06T09:00:00Z","https://github.com/o/r/pull/81"],["started","2026-12-07T11:00:00Z","https://github.com/o/r/pull/82"],["done","2026-12-08T10:00:00Z","https://github.com/o/r/pull/82"],["done","2026-12-07T10:00:00Z","https://github.com/o/r/pull/81"]]' "$(bfd pb)"
yq -i '.standup.auto.keys = ["started:https://github.com/o/r/pull/81", "done:https://github.com/o/r/pull/81"]' "$SS_DIR/pb.yaml"
check_eq "backfill: the per-PR keys of the first own PR count as started and done" '[["started","2026-12-07T11:00:00Z"],["done","2026-12-08T10:00:00Z"]]' "$(bfd pb | jq -c 'map(.[0:2])')"

echo "== standup summary: the schema of view-standup.json =="
out="$(sssum)"
check_eq "the summary validates against \$defs/standupSummary" "" \
    "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def standupSummary -f "$PLUGIN/tests/view-schema.jq" <<<"$out" 2>&1)"

echo "== view-standup.json: the engine writes it, only when it changes =="
sstick() { (cd "$SS_REPO" && env -u HERDR_GRAPH_IN_TICK XDG_STATE_HOME="$SS_TMP/xs" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SS_TMP" \
    HERDR_GRAPH_NO_SIGNAL=1 NO_COLOR=1 TZ=UTC bash "$PLUGIN/scripts/engine.sh" tick --repo "$SS_REPO" --no-gh >/dev/null 2>&1); }
# the tick reads the real clock, so these two CLOSED lanes have dates that count from today: a merge
# inside the period of 14 days, and one outside it
ssago() { date -u -d "$1 days ago" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v"-$1d" +%Y-%m-%dT%H:%M:%SZ; }
ssmerged() { # lane number days-ago
    local m s; m="$(ssago "$3")" s="$(ssago "$(($3 + 1))")"
    ssnew "$1" closed "$(jq -cn --argjson p "$(pr "$2" MERGED "feat: closed $1" "$m" "$s")" --argjson e1 "$(ent 1 started "$s" 'x')" --argjson e2 "$(ent 2 'done' "$m" "PR #$2 merged" "https://github.com/o/r/pull/$2")" --arg m "$m" --arg s "$s" \
        '{state: "closed", created: $s, history: ["\($m) lane closed"], facts: {pr: {state: "UNKNOWN"}, own_prs: [$p]}, standup: {entries: [$e1, $e2]}}')"
}
ssmerged inside 501 1; ssmerged outside 502 20
sstick
check_rc "the tick writes view-standup.json beside view.json" 0 "$([ -f "$SS_DIR/view-standup.json" ] && echo 0 || echo 1)"
check_eq "it validates against \$defs/standupSummary" "" \
    "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def standupSummary -f "$PLUGIN/tests/view-schema.jq" "$SS_DIR/view-standup.json" 2>&1)"
check "it holds a CLOSED lane's merge" '"n":501,' "$(cat "$SS_DIR/view-standup.json")"
check_eq "a CLOSED lane's merge outside the period is read and left out" "read|0" \
    "$(grep -q '/outside.yaml' "$SS_DIR/view-standup.lanes" && echo read)|$(grep -c '"n":502,' "$SS_DIR/view-standup.json")"
check_eq "view.json: a title entry is not in the lane's entries (tab 6) nor in its unshared count" '[[],1]' \
    "$(jq -c '.[] | select(.lane == "tka") | .standup | [[.entries[] | select(.type == "title")], .unshared]' "$SS_DIR/view.json")"
sstick
touch -t 200001010000 "$SS_DIR/view-standup.json"
sstick
check_eq "a tick with no change does not write it again" "2000" "$(date -r "$SS_DIR/view-standup.json" +%Y 2>/dev/null || stat -f %Sm -t %Y "$SS_DIR/view-standup.json")"
echo "== view-standup.json: built incrementally, by each lane file's stamp (review round 1) =="
check_rc "the engine keeps each lane's part in view-standup.lanes" 0 "$(grep -q "/tka.yaml" "$SS_DIR/view-standup.lanes"; echo $?)"
# an unchanged lane's part is not built again: mark its cached part, change other lanes, tick
sed -i.bak '/\/tka\.yaml/!{/"has":true/{s/"name":"[^"]*"/"name":"CACHED PART KEPT"/;};}' "$SS_DIR/view-standup.lanes" && rm -f "$SS_DIR/view-standup.lanes.bak"
ss standup title --lane tka --text "Renamed change for the summary" >/dev/null
# a CLOSED lane file older than the period (14 days and one) is never read
ssnew oldclosed closed '{"state":"closed","facts":{"pr":{"number":77,"url":"https://github.com/o/r/pull/77","state":"MERGED","mergedAt":"2026-11-01T10:00:00Z"}}}'
# a first tick records its standup entries (a write); then it stays as it is, 20 days old
sstick
touch -t "$(date -d '20 days ago' +%Y%m%d%H%M 2>/dev/null || date -v-20d +%Y%m%d%H%M)" "$SS_DIR/closed/oldclosed.yaml"
sstick
check_rc "the old CLOSED lane file stays 20 days old through the tick" 0 "$(find "$SS_DIR/closed" -name oldclosed.yaml -mtime +15 | grep -q . ; echo $?)"
check "a changed lane file is built again" "Renamed change for the summary" "$(cat "$SS_DIR/view-standup.json")"
check "an unchanged lane file's part comes from the cache" "CACHED PART KEPT" "$(cat "$SS_DIR/view-standup.json")"
check_rc "a CLOSED lane file older than the period is not read" 1 "$(grep -q "oldclosed" "$SS_DIR/view-standup.lanes"; echo $?)"

echo "== view-standup.lanes: each stamp belongs to its own file (review round 2) =="
SSI="$SS_TMP/ids"
mkdir -p "$SSI/closed"
printf 'a\n' >"$SSI/a.yaml"; printf 'c\n' >"$SSI/closed/c.yaml"; printf 'd\n' >"$SSI/closed/d.yaml"
# ssids: standup_summary_ids over a list with a file that moved away between the listing and the stat
# shellcheck source=/dev/null
ssids() { ( . "$PLUGIN/scripts/src/standup.sh"
    # shellcheck disable=SC2329  # replaces the sourced function, called by standup_summary_ids
    standup_summary_files() { printf 'open\t%s\n' "$SSI/a.yaml" "$SSI/gone.yaml"; printf 'closed\t%s\n' "$SSI/closed/c.yaml" "$SSI/closed/d.yaml"; }
    standup_summary_ids "$SSI" 2>&1 ); }
out="$(ssids)"
check_eq "a vanished file is left out; every other file keeps its own place (open or closed)" \
    "open $SSI/a.yaml|closed $SSI/closed/c.yaml|closed $SSI/closed/d.yaml" \
    "$(printf '%s\n' "$out" | awk '{ w = $1; $1 = ""; $2 = ""; sub(/^  /, ""); print w " " $0 }' | paste -sd '|' -)"
id1="$(ssids | grep '/a.yaml$')"
# the same size in the same second, written as lane.sh writes (a new file moved over the old one)
printf 'b\n' >"$SSI/a.new" && mv "$SSI/a.new" "$SSI/a.yaml"
check_rc "a rewrite of the same size in the same second gives a new stamp" 1 "$([ "$(ssids | grep '/a.yaml$')" = "$id1" ] && echo 0 || echo 1)"

echo "== view-standup.stamps: a tick with no cleared lane change stats no cleared file =="
# since "start" the key holds every cleared lane file: hundreds of stats each tick on a slow drive.
# The cleared lines come from the cache while the cleared folder keeps its stamp
SSC="$SS_TMP/stampcache"
mkdir -p "$SSC/closed/cleared"
printf 'o\n' >"$SSC/o.yaml"; printf 'c\n' >"$SSC/closed/c.yaml"
for n in 1 2 3; do printf 'x%s\n' "$n" >"$SSC/closed/cleared/x$n.yaml"; done
# ssc [CACHE]: the ids since the start; the paths standup_stamps was asked to stat go to $SSC.paths
# shellcheck source=/dev/null
ssc() { ( . "$PLUGIN/scripts/src/standup.sh"
    eval "orig_$(declare -f standup_stamps)"
    # shellcheck disable=SC2329  # replaces the sourced function, called by standup_summary_ids
    standup_stamps() { tee -a "$SSC.paths" | orig_standup_stamps; }
    STANDUP_SUMMARY_ALL=1 standup_summary_ids "$SSC" ${1:+"$1"} 2>&1 ); }
plain="$(ssc)"
first="$(ssc "$SSC.stamps")"
check_eq "the first run with the cache gives the same lines" "$plain" "$first"
: >"$SSC.paths"
second="$(ssc "$SSC.stamps")"
check_eq "the next run gives the same lines" "$plain" "$second"
check_eq "and stats no cleared lane file, only their folder" "0|1" \
    "$(tr '\0' '\n' <"$SSC.paths" | grep -c '/cleared/x')|$(tr '\0' '\n' <"$SSC.paths" | grep -c '/cleared$')"
# a cleared lane file written as lane.sh writes it (a new file moved over the old one)
printf 'y2\n' >"$SSC/closed/cleared/x2.new" && mv "$SSC/closed/cleared/x2.new" "$SSC/closed/cleared/x2.yaml"
check_eq "a cleared lane file rewritten: its new stamp, the same lines as without the cache" "$(ssc)" "$(ssc "$SSC.stamps")"
check_rc "the rewritten file's stamp changed" 1 "$([ "$(ssc | grep '/x2.yaml$')" = "$(printf '%s\n' "$plain" | grep '/x2.yaml$')" ] && echo 0 || echo 1)"
printf 'x4\n' >"$SSC/closed/cleared/x4.yaml"
check "a new cleared lane file is listed" "/closed/cleared/x4.yaml" "$(ssc "$SSC.stamps")"
rm -f "$SSC.stamps"
# shellcheck disable=SC1091  # sourced at run time
check_eq "within the period (no STANDUP_SUMMARY_ALL) no cache is written" "absent" \
    "$( ( . "$PLUGIN/scripts/src/standup.sh"; standup_summary_ids "$SSC" "$SSC.stamps" >/dev/null ); [ -f "$SSC.stamps" ] && echo present || echo absent)"

echo "== view-standup.json: a failed build says why, never \"needs a newer engine\" =="
# a jq program the jq on PATH cannot compile (the jq 1.7.1 case): one stderr line with the jq error,
# the reason in view-standup.error for the panel, the last good summary kept; a good build removes it
SF_DIR="$SS_TMP/failfolder"
mkdir -p "$SF_DIR" && cp "$SS_DIR"/*.yaml "$SF_DIR/" && printf '{"kept":1}\n' >"$SF_DIR/view-standup.json"
# shellcheck source=/dev/null
sfwrite() { (cd "$SS_REPO" && export TZ=UTC && . "$PLUGIN/scripts/src/common.sh" && . "$PLUGIN/scripts/src/standup.sh" && STANDUP_JQ="${1:-$STANDUP_JQ}" && rm -f "$SF_DIR/view-standup.key" && standup_view_write "$SF_DIR"); }
sferr="$(sfwrite 'def broken: capture("x")? .w; ' 2>&1 >/dev/null)"
check "the engine prints one line with the jq error" "standup summary failed: jq: error" "$sferr"
check_eq "one line only" "1" "$(printf '%s\n' "$sferr" | grep -c .)"
check "the reason is kept for the panel" "jq: error" "$(cat "$SF_DIR/view-standup.error" 2>/dev/null)"
check_eq "the last good summary is kept" '{"kept":1}' "$(cat "$SF_DIR/view-standup.json")"
check_eq "the same reason again prints nothing" "" "$(sfwrite 'def broken: capture("x")? .w; ' 2>&1 >/dev/null)"
check_eq "a good build removes the reason and writes the summary" "absent|true" \
    "$(sfwrite 2>/dev/null; [ -f "$SF_DIR/view-standup.error" ] && echo present || echo absent)|$(jq -c 'has("still_going")' "$SF_DIR/view-standup.json")"
check_eq "no temporary file left" "" "$(find "$SF_DIR" -name 'view-standup.err.*' -o -name 'view-standup.error.*' -o -name 'view-standup.json.*')"

stop_loops 2>/dev/null || true

rm -rf "${SS_TMP:?}"
