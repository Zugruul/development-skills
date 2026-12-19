#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031  # each runner sets PATH for its own subshell only
# section-standuparchive.sh -- sourced by run-tests.sh; do not run standalone.
# The standup archive (src/standup.sh su_archive_*, standup_archive_run; lane.sh standup archive): the
# entries older than the summary's window (STANDUP_SUMMARY_DAYS) and the entries already marked shared
# move out of the lane files into standup-archive.jsonl, never deleted; the summary days older than the
# window move there too. A lane keeps the newest entry of each type while it runs (its status and now
# line) or while that entry is in the window, and always its newest title. lane.sh standup archive
# prints the archive (--since DAY, --json); --run archives by hand; the engine runs it at the first tick
# of each local day. A second run changes nothing.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SA_TMP="$(mktemp -d)"
SA_REPO="$SA_TMP/repo"
git init -q -b main "$SA_REPO" && git -C "$SA_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
SA_DIR="$SA_REPO/.git/herdr-graph"
# no tick: only lane.sh writes (HERDR_GRAPH_IN_TICK=1); a fixed clock (--now) and UTC days
sa() { (cd "$SA_REPO" && export PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SA_TMP" HERDR_GRAPH_IN_TICK=1 NO_COLOR=1 TZ=UTC && bash "$PLUGIN/scripts/lane.sh" "$@" --repo "$SA_REPO" 2>&1); }
SA_NOW="2026-12-09T15:00:00Z"
# sanew LANE WHERE PATCH: a lane file, then its record set (open, closed or cleared folder)
sanew() {
    sa new --lane "$1" --pattern solo --idea "make the thing" --gate true --branch "feat/$1" >/dev/null
    jq -c '.' <<<"$3" >"$SA_TMP/$1.patch.json"
    yq -i -o=yaml ". *= load(\"$SA_TMP/$1.patch.json\")" "$SA_DIR/$1.yaml"
    case "$2" in
    closed) mkdir -p "$SA_DIR/closed"; mv "$SA_DIR/$1.yaml" "$SA_DIR/closed/$1.yaml" ;;
    cleared) mkdir -p "$SA_DIR/closed/cleared"; mv "$SA_DIR/$1.yaml" "$SA_DIR/closed/cleared/$1.yaml" ;;
    esac
}
# sal FILE JQ: a lane file (relative to the lane folder) as JSON, through a jq filter
sal() { yq -o=json '.' "$SA_DIR/$1" | jq -c "$2"; }
ent() { # id type at text [ref]
    jq -cn --argjson i "$1" --arg ty "$2" --arg at "$3" --arg t "$4" --arg r "${5:-}" '{id: $i, type: $ty, at: $at, text: $t, by: "agent"} + (if $r != "" then {ref: $r} else {} end)'; }
pr() { # number state title [mergedAt] [createdAt]
    jq -cn --argjson n "$1" --arg s "$2" --arg t "$3" --arg m "${4:-}" --arg c "${5:-}" \
        '{number: $n, url: "https://github.com/o/r/pull/\($n)", title: $t, state: $s} + (if $m != "" then {mergedAt: $m} else {} end) + (if $c != "" then {createdAt: $c} else {} end)'; }

echo "== standup archive: which entries move =="
# a running lane: old entries, a shared one, a recent one and a title. The window starts 2026-11-25
sanew run open "$(jq -cn \
    --argjson e1 "$(ent 1 started 2026-11-01T09:00:00Z 'run the thing')" \
    --argjson e2 "$(ent 2 main 2026-11-02T09:00:00Z 'old approach words')" \
    --argjson e3 "$(ent 3 main 2026-12-05T09:00:00Z 'new approach words')" \
    --argjson e4 "$(ent 4 review 2026-11-04T09:00:00Z 'old review words' | jq -c '.reviewer = "rev"')" \
    --argjson e5 "$(ent 5 blocker 2026-12-08T09:00:00Z 'blocked: waits for the vendor')" \
    --argjson e6 "$(ent 6 review 2026-12-06T09:00:00Z 'new review words' | jq -c '.reviewer = "rev"')" \
    --argjson t '{"id": 7, "type": "title", "at": "2026-11-01T09:00:01Z", "text": "Run the thing", "by": "orchestrator"}' \
    '{state: "working", created: "2026-11-01T08:00:00Z", inputs: {ticket: "PAY-1"}, standup: {entries: [$e1, $e2, $e3, $e4, $e5, $e6, $t], shared: 3}}')"
# a finished lane, CLOSED: every entry is older than the window
sanew old closed "$(jq -cn --argjson p "$(pr 1 MERGED 'feat: ship the old parser' 2026-11-05T10:00:00Z 2026-11-01T09:00:00Z)" \
    --argjson e1 "$(ent 1 started 2026-11-01T09:00:00Z 'ship the old parser' https://github.com/o/r/pull/1)" \
    --argjson e2 "$(ent 2 'done' 2026-11-05T10:00:00Z 'PR #1 merged' https://github.com/o/r/pull/1)" \
    '{state: "closed", created: "2026-11-01T08:00:00Z", history: ["2026-11-05T11:00:00Z lane closed"], facts: {pr: {state: "UNKNOWN"}, own_prs: [$p]}, standup: {entries: [$e1, $e2]}}')"
# a finished lane in the window, shared up to its done entry: two started entries (two PRs)
sanew recent closed "$(jq -cn --argjson p1 "$(pr 2 MERGED 'feat: first' 2026-12-02T10:00:00Z 2026-12-01T09:00:00Z)" --argjson p2 "$(pr 3 MERGED 'feat: second' 2026-12-07T10:00:00Z 2026-12-03T09:00:00Z)" \
    --argjson e1 "$(ent 1 started 2026-12-01T09:00:00Z 'first' https://github.com/o/r/pull/2)" \
    --argjson e2 "$(ent 2 started 2026-12-03T09:00:00Z 'second' https://github.com/o/r/pull/3)" \
    --argjson e3 "$(ent 3 'done' 2026-12-07T10:00:00Z 'PR #3 merged' https://github.com/o/r/pull/3)" \
    '{state: "closed", created: "2026-12-01T08:00:00Z", history: ["2026-12-07T11:00:00Z lane closed"], facts: {pr: {state: "UNKNOWN"}, own_prs: [$p1, $p2]}, standup: {entries: [$e1, $e2, $e3], shared: 3}}')"
# a monitor lane is never touched
sanew mon open "$(jq -cn --argjson e1 "$(ent 1 started 2026-11-01T09:00:00Z 'x')" '{pattern: "monitor", state: "monitoring", standup: {entries: [$e1]}}')"

check "before the run, copy tells the old unshared review" "old review words" "$(sa standup copy)"
check_eq "before the run, the archive is empty" "Standup archive: nothing archived" "$(sa standup archive)"
out="$(sa standup archive --run --now "$SA_NOW")"
check "the run says what it moved" "ARCHIVED 5 entries, 1 day" "$out"
check_eq "a running lane keeps the newest entry of each type, its shared one too, and its title" "[1,3,5,6,7]" "$(sal run.yaml '[.standup.entries[].id]')"
check_eq "it records what moved: the count and the highest id" '{"n":2,"top":4}' "$(sal run.yaml '.standup.archived | {n, top}')"
check_eq "the shared marker stays" "3" "$(sal run.yaml '.standup.shared')"
check_eq "a finished lane older than the window keeps nothing" "[]" "$(sal closed/old.yaml '[.standup.entries[].id]')"
check_eq "a finished lane in the window keeps the newest of each type, shared or not" "[2,3]" "$(sal closed/recent.yaml '[.standup.entries[].id]')"
check_eq "a monitor lane is never touched" "[1]" "$(sal mon.yaml '[.standup.entries[].id]')"
check_eq "every moved entry is in the archive, with its lane, its item and its day" \
    '[["old",1,"2026-11-01"],["old",2,"2026-11-05"],["recent",1,"2026-12-01"],["run",2,"2026-11-02"],["run",4,"2026-11-04"]]' \
    "$(jq -sc '[.[] | select(.kind == "entry") | [.lane, .entry.id, .day]] | sort' "$SA_DIR/standup-archive.jsonl")"
check_eq "an archived entry keeps its words and names its item" '"Ship the old parser"' \
    "$(jq -sc '[.[] | select(.kind == "entry" and .lane == "old")][0].name' "$SA_DIR/standup-archive.jsonl")"
check_eq "the done day older than the window is archived with its line" '["2026-11-05",["Ship the old parser"]]' \
    "$(jq -sc '[.[] | select(.kind == "day")][0] | [.day, [.done[].name]]' "$SA_DIR/standup-archive.jsonl")"
check "a history line records the move" "standup: 2 entries archived" "$(sal run.yaml '.history[-1]')"

echo "== standup archive: idempotent, ids never reused =="
before="$(cat "$SA_DIR/standup-archive.jsonl")"
check "a second run moves nothing" "ARCHIVE NOTHING" "$(sa standup archive --run --now "$SA_NOW")"
check_eq "a second run leaves the archive as it was" "$before" "$(cat "$SA_DIR/standup-archive.jsonl")"
check "a new entry after a move gets the next id after the archived ones" "STANDUP run 8 main" "$(sa standup add --lane run --type main --text 'later words')"
check "backfill skips a lane with archived entries (its ids never move)" "SKIPPED run" "$(sa standup backfill --lane run)"

echo "== standup archive: the default views show only the current part =="
check_rc "copy no longer tells the archived review" 1 "$(sa standup copy | grep -q 'old review words'; echo $?)"
check "copy still tells the current entries" "new review words" "$(sa standup copy)"
check_rc "show no longer lists the archived review" 1 "$(sa standup show --lane run | grep -q 'old review words'; echo $?)"
sj="$(sa standup summary --json --now "$SA_NOW")"
check_eq "the summary keeps its window and its items" '["2026-11-25",["Run the thing"],["Second","First"]]' \
    "$(jq -c '[.since, [.still_going[].name], [.days[].done[].name]]' <<<"$sj")"
check_eq "the summary says what the archive holds" '{"entries":5,"days":1,"through":"2026-11-25"}' "$(jq -c '.archive' <<<"$sj")"
check_eq "the summary with its archive validates against \$defs/standupSummary" "" \
    "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def standupSummary -f "$PLUGIN/tests/view-schema.jq" <<<"$sj" 2>&1)"
check "the summary text names the archive and how to read it" "Archive: 5 updates, 1 day before Wed Nov 25 (lane.sh standup archive)" "$(sa standup summary --now "$SA_NOW")"

echo "== standup archive: reading it =="
out="$(sa standup archive)"
check "the archive has a heading with its end" "Standup archive (before Wed Nov 25)" "$out"
check "a day block of the archive" "Thu Nov 5" "$out"
check "its done line" " ✓ Ship the old parser  #1" "$out"
check "an archived entry with its label, item and words" " · Review · Run the thing: old review words (from rev)" "$out"
check_rc "a title entry is never shown" 1 "$(grep -q 'Title' <<<"$out"; echo $?)"
aj="$(sa standup archive --json)"
check_eq "--json: the days newest first" '["2026-12-01","2026-11-05","2026-11-04","2026-11-02","2026-11-01"]' "$(jq -c '[.days[].day]' <<<"$aj")"
check_eq "--json validates against \$defs/standupArchive" "" \
    "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def standupArchive -f "$PLUGIN/tests/view-schema.jq" <<<"$aj" 2>&1)"
check_eq "--since DAY: only that day and later" '["2026-12-01","2026-11-05"]' "$(sa standup archive --json --since 2026-11-05 | jq -c '[.days[].day]')"
check "--since must be a day" "--since must be a day" "$(sa standup archive --since yesterday)"

echo "== standup archive: the engine runs it at the first tick of a day =="
satick() { (cd "$SA_REPO" && env -u HERDR_GRAPH_IN_TICK XDG_STATE_HOME="$SA_TMP/xs" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SA_TMP" \
    HERDR_GRAPH_NO_SIGNAL=1 NO_COLOR=1 TZ=UTC bash "$PLUGIN/scripts/engine.sh" tick --repo "$SA_REPO" --no-gh >/dev/null 2>&1); }
# an entry older than any window, in a finished lane
sanew ancient open "$(jq -cn --argjson e1 "$(ent 1 main 2000-01-03T09:00:00Z 'ancient words')" '{state: "done", state_since: "2000-01-04T09:00:00Z", created: "2000-01-01T08:00:00Z", standup: {entries: [$e1]}}')"
# the archive runs as a detached job outside the tick lock: with the repo lock held, the tick ends while
# the job still waits for that lock; the day is written only when the run is done
mkdir -p "$SA_DIR/.lock"; sleep 300 & sa_hold=$!; printf '%s\n' "$sa_hold" >"$SA_DIR/.lock/pid"
# a waiter that gives up on the held lock (LOCKED, after about 10 s) leaves the holder's lock in place:
# before the fix its EXIT trap removed it, and a waiting archive job then ran under the held lock
sa standup archive --run >/dev/null || true
check_eq "a waiter that gives up leaves the holder's lock" "$sa_hold" "$(cat "$SA_DIR/.lock/pid" 2>/dev/null)"
satick
check_rc "the tick ends without the archive: its job still runs, outside the tick lock" 0 \
    "$(if [ -d "$SA_DIR/.standup-archive" ] && [ ! -d "$SA_DIR/.tick" ] && [ ! -f "$SA_DIR/standup-archive.day" ]; then echo 0; else echo 1; fi)"
check_eq "the archive has not run yet" "[1]" "$(sal ancient.yaml '[.standup.entries[].id]')"
kill "$sa_hold" 2>/dev/null; wait "$sa_hold" 2>/dev/null; rm -rf "${SA_DIR:?}/.lock"
bash "$PLUGIN/scripts/wait.sh" --timeout 60 --gone "$SA_DIR/.standup-archive" >/dev/null 2>&1
# a job that gave up on the held lock (a slow host) leaves no day: the next tick runs it again
[ -f "$SA_DIR/standup-archive.day" ] || { satick; bash "$PLUGIN/scripts/wait.sh" --timeout 60 --gone "$SA_DIR/.standup-archive" >/dev/null 2>&1; }
check_eq "the first tick of the day archives it" "[]" "$(sal ancient.yaml '[.standup.entries[].id]')"
check_eq "the tick records the day it ran" "$(TZ=UTC date +%Y-%m-%d)" "$(cat "$SA_DIR/standup-archive.day")"
check "view-standup.json carries the archive's counts" '"archive":' "$(cat "$SA_DIR/view-standup.json")"
yq -i -o=yaml '.standup.entries += [{"id": 2, "type": "main", "at": "2000-01-03T10:00:00Z", "text": "more ancient words", "by": "agent"}]' "$SA_DIR/ancient.yaml"
satick
bash "$PLUGIN/scripts/wait.sh" --timeout 60 --gone "$SA_DIR/.standup-archive" >/dev/null 2>&1
check_eq "a later tick of the same day does not run it again" "[2]" "$(sal ancient.yaml '[.standup.entries[].id]')"
check_rc "a monitor lane is still never touched" 0 "$([ "$(sal mon.yaml '[.standup.entries[].id]')" = "[1]" ]; echo $?)"

stop_loops 2>/dev/null || true
rm -rf "${SA_TMP:?}"
