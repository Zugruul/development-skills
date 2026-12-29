#!/usr/bin/env bash
# section-closedremove.sh -- sourced by run-tests.sh; do not run standalone.
# The CLOSED group's remove and keep tools: the close id (lane.sh close, restore, migrate and the
# engine's migration), the shared close time (closed_at), lane.sh clear-closed (selectors, the
# snapshot hash, the locks), the closed-keep setting and its engine run, and the view fields the
# panel reads (close_id, orchestrators, closed_keep).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

K_TMP="$(mktemp -d)"
SC="$PLUGIN/scripts"
KA="$K_TMP/repo-a" KB="$K_TMP/repo-b"
for r in "$KA" "$KB"; do
    git init -q -b main "$r" && git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
done
kg() { local s="$1"; shift; (cd "$KA" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$K_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$K_TMP/config" XDG_STATE_HOME="$K_TMP/state" bash "$SC/$s.sh" "$@"); }
kdir() { printf '%s/herdr-graph' "$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)"; }
KDA="$(kdir "$KA")"
# shellcheck disable=SC2034  # used by the clear-closed tests
KDB="$(kdir "$KB")"
KWS="{\"agents\":{\"g\":{\"name\":\"graph\",\"pane_id\":\"w1:p1\",\"agent_status\":\"idle\"},\"h\":{\"name\":\"graph-2\",\"pane_id\":\"w1:p4\",\"agent_status\":\"working\"},\"x\":{\"name\":\"claude-other\",\"pane_id\":\"w1:p5\",\"agent_status\":\"idle\"}},\"workspaces\":[{\"workspace_id\":\"w1\",\"worktree\":{\"repo_root\":\"$KA\"}},{\"workspace_id\":\"w2\",\"worktree\":{\"repo_root\":\"$KB\"}}]}"
printf '%s' "$KWS" >"$K_TMP/state.json"
# kclose REPO LANE [TIME]: a closed lane, its close line at TIME when given (the order of the tests)
kclose() {
    kg lane new --repo "$1" --lane "$2" --pattern investigate --idea "$2" >/dev/null
    lane_close_fixture kg "$1" "$2" >/dev/null
    [ -z "${3:-}" ] || yq -i "(.history[] | select(test(\" lane closed\"))) |= sub(\"^[^ ]+\"; \"$3\")" "$(kdir "$1")/closed/$2.yaml"
}
kid() { yq -r '.close_id // ""' "$(kdir "$1")/closed/$2.yaml"; }

echo "== closedremove: the close id =="
kclose "$KA" one
id1="$(kid "$KA" one)"
check "lane.sh close writes a close id" "ok" "$(printf '%s' "$id1" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z-[0-9a-f]{16}$' && echo ok || echo "got '$id1'")"
kg lane restore --repo "$KA" --lane one >/dev/null
check "restore deletes it" "none" "$(yq -r '.close_id // "none"' "$KDA/one.yaml")"
lane_close_fixture kg "$KA" one >/dev/null
id2="$(kid "$KA" one)"
check "a second close writes a new one" "new" "$([ -n "$id2" ] && [ "$id2" != "$id1" ] && echo new || echo "same '$id1' '$id2'")"
kg lane clear --repo "$KA" --lane one >/dev/null
check "clear keeps it in the cleared file" "$id2" "$(yq -r '.close_id // ""' "$KDA/closed/cleared/one.yaml")"

echo "== closedremove: lane.sh migrate gives a closed lane its id once =="
kclose "$KA" mig
yq -i 'del(.close_id)' "$KDA/closed/mig.yaml"
out="$(kg lane migrate --repo "$KA" --lane mig --closed)"
check "migrate --closed adds a missing id" "MIGRATED mig" "$out"
mid="$(kid "$KA" mig)"
check "the id is set" "ok" "$([ -n "$mid" ] && echo ok || echo none)"
check "with a history line" "migrated: close id given" "$(yq -r '.history[-1]' "$KDA/closed/mig.yaml")"
check "a second run changes nothing" "MIGRATED NOTHING mig" "$(kg lane migrate --repo "$KA" --lane mig --closed)"
check "and keeps the id" "$mid" "$(kid "$KA" mig)"
# a file with old keys: its early exit comes after the id
yq -i 'del(.close_id) | .recorded_done = true' "$KDA/closed/mig.yaml"
kg lane migrate --repo "$KA" --lane mig --closed >/dev/null
check "a file with old keys gets its id too" "ok" "$([ -n "$(kid "$KA" mig)" ] && echo ok || echo none)"
check "and loses its old keys" "false" "$(yq -r 'has("recorded_done")' "$KDA/closed/mig.yaml")"
# a file with no .state: the old branch sets the id in its own update
yq -i 'del(.close_id) | del(.state)' "$KDA/closed/mig.yaml"
kg lane migrate --repo "$KA" --lane mig --closed >/dev/null
check "a file with no state gets its id" "ok" "$([ -n "$(kid "$KA" mig)" ] && echo ok || echo none)"
check "and its state" "closed" "$(yq -r '.state' "$KDA/closed/mig.yaml")"

echo "== closedremove: the engine gives each closed lane an id =="
kclose "$KA" eng
yq -i 'del(.close_id)' "$KDA/closed/eng.yaml"
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
eid="$(kid "$KA" eng)"
check "one tick gives a current closed lane its id" "ok" "$([ -n "$eid" ] && echo ok || echo none)"
check "the view of that tick exports it" "$eid" "$(jq -r '.[] | select(.lane == "eng") | .close_id' "$KDA/view.json")"
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check "a second tick keeps it" "$eid" "$(kid "$KA" eng)"
check "one history line only" "1" "$(yq -r '[.history[] | select(test("close id given"))] | length' "$KDA/closed/eng.yaml")"
# a file of two YAML documents beside it: the per-file fallback filter judges each file
kclose "$KA" eng2
yq -i 'del(.close_id)' "$KDA/closed/eng2.yaml"
printf 'lane: two\n---\nlane: docs\n' >"$KDA/closed/two.yaml"
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check "the per-file fallback filter marks it too" "ok" "$([ -n "$(kid "$KA" eng2)" ] && echo ok || echo none)"
rm -f "$KDA/closed/two.yaml"

echo "== closedremove: one close time =="
kclose "$KA" when 2026-11-02T10:00:00Z
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check "a close line with a permission still gives the close time" "2026-11-02T10:00:00Z" "$(jq -r '.[] | select(.lane == "when") | .closed' "$KDA/view.json")"
kg lane restore --repo "$KA" --lane when >/dev/null
lane_close_fixture kg "$KA" when >/dev/null
yq -i '(.history[] | select(test(" lane closed")) | select(test("^2026-11-02") | not)) |= sub("^[^ ]+"; "2026-11-05T10:00:00Z")' "$KDA/closed/when.yaml"
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check "restored and closed again: the last close" "2026-11-05T10:00:00Z" "$(jq -r '.[] | select(.lane == "when") | .closed' "$KDA/view.json")"
yq -i '.history |= map(select(test(" lane closed") | not))' "$KDA/closed/when.yaml"
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check "no close line: an empty close time" '""' "$(jq -c '.[] | select(.lane == "when") | .closed' "$KDA/view.json")"

echo "== closedremove: the snapshot hash =="
SNAP="$FIX/closed-snapshot"
khash() { bash -c '. "$1/src/common.sh"; snapshot_hash' _ "$SC"; }
check_eq "the shared fixture gives its hash" "$(cat "$SNAP/hash.txt")" "$(khash <"$SNAP/lines.txt")"
check_eq "the lines are sorted bytewise first" "$(cat "$SNAP/hash.txt")" "$(LC_ALL=C sort -r "$SNAP/lines.txt" | khash)"
check_eq "the empty set has the hash of the empty string" "$(cat "$SNAP/empty.txt")" "$(khash </dev/null)"

echo "== closedremove: lane.sh clear-closed =="
# a fresh pair of repositories: repo A c1 (oldest) c2 c3, repo B d1, and an open lane in A
for r in "$KA" "$KB"; do rm -rf "${r:?}/.git/herdr-graph"; done
kclose "$KA" c2 2026-11-02T10:00:00Z
kclose "$KA" c1 2026-11-01T10:00:00Z
kclose "$KA" c3 2026-11-03T10:00:00Z
kclose "$KB" d1 2026-11-01T12:00:00Z
kg lane new --repo "$KA" --lane live --pattern investigate --idea open >/dev/null
klines() { # the canonical lines of the closed lanes named: repo:lane ...
    local x
    for x in "$@"; do printf '%s\t%s\t%s\n' "${x%%:*}" "${x#*:}" "$(kid "${x%%:*}" "${x#*:}")"; done
}
kcc() { kg lane clear-closed "$@"; }
kcount() { find "$KDA/closed" "$KDB/closed" -maxdepth 1 -name '*.yaml' 2>/dev/null | wc -l | tr -d ' '; }
knames() { find "$1/closed" -maxdepth 1 -name '*.yaml' -exec basename {} .yaml \; | sort | tr '\n' ' ' | sed 's/ $//'; }
out="$(kcc --every-repo --list)"
check_eq "--list: every closed lane, oldest first, with its close id" \
    "$(printf '2026-11-01T10:00:00Z\t%s\tc1\t%s\tinvestigate\t\n2026-11-01T12:00:00Z\t%s\td1\t%s\tinvestigate\t\n2026-11-02T10:00:00Z\t%s\tc2\t%s\tinvestigate\t\n2026-11-03T10:00:00Z\t%s\tc3\t%s\tinvestigate\t' "$KA" "$(kid "$KA" c1)" "$KB" "$(kid "$KB" d1)" "$KA" "$(kid "$KA" c2)" "$KA" "$(kid "$KA" c3)")" "$out"
check_absent "--list never names an open lane" "live" "$out"
hall="$(klines "$KA:c1" "$KA:c2" "$KA:c3" "$KB:d1" | khash)"
out="$(kcc --every-repo --all --dry-run)"
check "a dry run names each lane" "WOULD CLEAR $KA c1" "$out"
check "per repository" "REPO $KA 3" "$out"
check "and the other one" "REPO $KB 1" "$out"
check "the total and the hash of the selection" "TOTAL 4 SNAPSHOT $hall" "$out"
check "a dry run moves nothing" "4" "$(kcount)"
out="$(kcc --every-repo --oldest 2 --dry-run)"
check "--oldest N: one list over all repositories" "TOTAL 2 SNAPSHOT $(klines "$KA:c1" "$KB:d1" | khash)" "$out"
out="$(kcc --every-repo --keep 1 --dry-run)"
check "--keep N: per repository, all but its N newest" "TOTAL 2 SNAPSHOT $(klines "$KA:c1" "$KA:c2" | khash)" "$out"
check "--keep: a repository at the limit loses none" "REPO $KB 0" "$out"
out="$(kcc --repo "$KA" --oldest 1 --dry-run)"
check "--repo R --oldest N: of that repository" "TOTAL 1 SNAPSHOT $(klines "$KA:c1" | khash)" "$out"
yq -i '(.history[] | select(test(" lane closed"))) |= sub("^[^ ]+"; "'"$(date -u +%Y-%m-%dT%H:%M:%SZ)"'")' "$KDA/closed/c3.yaml"
out="$(kcc --every-repo --older-than 7 --dry-run)"
check "--older-than DAYS: by the close time" "TOTAL 3 SNAPSHOT $(klines "$KA:c1" "$KA:c2" "$KB:d1" | khash)" "$out"
out="$(kcc --repo "$KA" --lanes c2,live,nope --dry-run)"
check "--lanes: a lane that is not closed is skipped" "SKIP live not closed" "$out"
check "and one that does not exist" "SKIP nope not closed" "$out"
check "the closed one is selected" "TOTAL 1 SNAPSHOT $(klines "$KA:c2" | khash)" "$out"
check_rc "--lanes needs --repo" 2 "$(kcc --every-repo --lanes c2 --dry-run >/dev/null 2>&1; echo $?)"
check_rc "a selector is needed" 2 "$(kcc --every-repo --dry-run >/dev/null 2>&1; echo $?)"
check_rc "--repo or --every-repo is needed" 2 "$(kcc --all --dry-run >/dev/null 2>&1; echo $?)"
check_rc "a count must be a number" 2 "$(kcc --every-repo --oldest x --dry-run >/dev/null 2>&1; echo $?)"

# a wrong hash: nothing moves, the counts now are printed
out="$(kcc --every-repo --all --expect-snapshot 0000 2>&1)"; rc=$?
check_rc "another hash: exit 6" 6 "$rc"
check "it says so, with the counts now" "SNAPSHOT DIFFERS" "$out"
check "and the total now" "TOTAL 4 SNAPSHOT $hall" "$out"
check "nothing was cleared" "4" "$(kcount)"
check "no lock is left" "none" "$(ls -d "$KDA/.lock" "$KDB/.lock" 2>/dev/null || echo none)"
# a lane with no close id: a hash cannot bind it
yq -i 'del(.close_id)' "$KDB/closed/d1.yaml"
out="$(kcc --every-repo --all --dry-run)"
check "a dry run says the hash cannot be built" "SNAPSHOT none (1 lanes have no close id)" "$out"
out="$(kcc --every-repo --all --expect-snapshot "$hall" 2>&1)"; rc=$?
check_rc "--expect-snapshot with a lane with no close id: exit 6" 6 "$rc"
check "it names the lane" "NO CLOSE ID $KB d1" "$out"
check "nothing was cleared" "4" "$(kcount)"
out="$(kcc --repo "$KB" --keep 5 --dry-run)"
check "a run with no hash (the engine's keep) needs no id" "TOTAL 0" "$out"
kg lane migrate --repo "$KB" --lane d1 --closed >/dev/null
hall="$(klines "$KA:c1" "$KA:c2" "$KA:c3" "$KB:d1" | khash)"

# a lane replaced by a file of the same name and the same close second: a new close id, another hash
cp "$KDA/closed/c2.yaml" "$K_TMP/c2.keep"
yq -i '.close_id = "2026-11-02T10:00:00Z-ffffffffffffffff"' "$KDA/closed/c2.yaml"
check_rc "a replaced lane with the same close time: another hash" 6 "$(kcc --every-repo --all --expect-snapshot "$hall" >/dev/null 2>&1; echo $?)"
yq -i '.history |= map(select(test(" lane closed") | not))' "$KDA/closed/c2.yaml"
check_rc "and with an empty close time" 6 "$(kcc --every-repo --all --expect-snapshot "$hall" >/dev/null 2>&1; echo $?)"
cp "$K_TMP/c2.keep" "$KDA/closed/c2.yaml"
# equal counts, other lanes: A loses c3, B gains d2
kg lane clear --repo "$KA" --lane c3 >/dev/null
kclose "$KB" d2 2026-11-04T10:00:00Z
out="$(kcc --every-repo --all --expect-snapshot "$hall" 2>&1)"; rc=$?
check_rc "equal counts, other lanes: exit 6" 6 "$rc"
check "the total is the same, the hash is not" "TOTAL 4 SNAPSHOT $(klines "$KA:c1" "$KA:c2" "$KB:d1" "$KB:d2" | khash)" "$out"
check "nothing was cleared" "4" "$(kcount)"

# a lock that is busy: nothing cleared, every lock taken is given back
hnow="$(klines "$KA:c1" "$KA:c2" "$KB:d1" "$KB:d2" | khash)"
sleep 60 & kholder=$!
mkdir "$KDB/.lock" && printf '%s\n' "$kholder" >"$KDB/.lock/pid"
first="$(printf '%s\n%s\n' "$KDA" "$KDB" | LC_ALL=C sort | head -1)"
out="$(HERDR_GRAPH_CLEAR_LOCK_WAIT=1 kcc --every-repo --all --expect-snapshot "$hnow" 2>&1)"; rc=$?
check_rc "a lock held past the wait: exit 6" 6 "$rc"
check "it names the repository" "LOCK BUSY $KB" "$out"
check "nothing was cleared" "4" "$(kcount)"
[ "$first" = "$KDA" ] && check "the lock it took is given back" "none" "$(ls -d "$KDA/.lock" 2>/dev/null || echo none)"
kill "$kholder" 2>/dev/null; wait "$kholder" 2>/dev/null
rm -rf "${KDB:?}/.lock"

# the same hash: exactly those lanes are cleared
out="$(kcc --every-repo --all --expect-snapshot "$hnow")"; rc=$?
check_rc "the same hash: exit 0" 0 "$rc"
check "each lane is cleared" "CLEARED $KB d2 $KDB/closed/cleared/d2.yaml" "$out"
check "the total" "TOTAL 4 SNAPSHOT $hnow" "$out"
check "closed/ is empty" "0" "$(kcount)"
check "a cleared file says how" "cleared by clear-closed" "$(yq -r '.history[-1]' "$KDB/closed/cleared/d2.yaml")"
check "and keeps its close id" "ok" "$([ -n "$(yq -r '.close_id // ""' "$KDB/closed/cleared/d2.yaml")" ] && echo ok || echo none)"
check "the open lane stays" "1" "$([ -f "$KDA/live.yaml" ] && echo 1 || echo 0)"
check "a name cleared before gets the next number" "1" "$(find "$KDA/closed/cleared" -maxdepth 1 -name 'c3*.yaml' | wc -l | tr -d ' ')"

# two runs at once on the same repositories: both finish, one after the other
kclose "$KA" e1 2026-11-01T10:00:00Z; kclose "$KA" e2 2026-11-02T10:00:00Z; kclose "$KA" e3 2026-11-03T10:00:00Z
kclose "$KB" f1 2026-11-01T10:00:00Z; kclose "$KB" f2 2026-11-02T10:00:00Z
kcc --every-repo --keep 1 >"$K_TMP/run1" 2>&1 & k1=$!
kcc --every-repo --keep 1 >"$K_TMP/run2" 2>&1 & k2=$!
wait "$k1"; r1=$?; wait "$k2"; r2=$?
check "two runs at once both finish" "0 0" "$r1 $r2"
check "each repository keeps its newest" "e3 f2" "$(knames "$KDA") $(knames "$KDB")"
check "three lanes were cleared in all" "3" "$(cat "$K_TMP/run1" "$K_TMP/run2" | grep -c '^CLEARED')"

# the counts of one list over all repositories and of a limit per repository
for r in "$KA" "$KB"; do rm -rf "${r:?}/.git/herdr-graph/closed"; done
kclose "$KA" tpl 2026-01-01T00:00:00Z
kclose "$KB" b1 2026-06-01T00:00:00Z
for i in $(seq 1 201); do
    t="$(printf '2026-0%d-%02dT00:00:%02dZ' $((i / 60 % 5 + 1)) $((i % 28 + 1)) $((i % 60)))"
    yq ".lane = \"m$i\" | .close_id = \"$t-$(printf '%016x' "$i")\" | (.history[] | select(test(\" lane closed\"))) |= sub(\"^[^ ]+\"; \"$t\")" "$KDA/closed/tpl.yaml" >"$KDA/closed/m$i.yaml"
done
rm -f "$KDA/closed/tpl.yaml"
out="$(kcc --every-repo --oldest 177 --dry-run)"
check "201 and 1: the oldest 177 of all" "TOTAL 177 " "$out"
check "all from A" "REPO $KA 177" "$out"
check "none from B" "REPO $KB 0" "$out"
out="$(kcc --every-repo --keep 25 --dry-run)"
check "201 and 1: keep 25 per repository" "TOTAL 176 " "$out"
dry="$(printf '%s\n' "$out" | grep -E '^(REPO|TOTAL)')"
out="$(kcc --every-repo --keep 25)"
check_eq "the real clear prints the dry run's counts" "$dry" "$(printf '%s\n' "$out" | grep -E '^(REPO|TOTAL)')"
check "26 stay" "26" "$(kcount)"

echo "== closedremove: the closed-keep setting =="
for r in "$KA" "$KB"; do rm -rf "${r:?}/.git/herdr-graph"; done
ks() { kg session setting closed-keep "$@"; }
check "the default keeps every lane" "$KA all (default)" "$(ks status --repo "$KA")"
out="$(ks 50 --repo "$KA")"
check "a value for one repository" "CLOSED-KEEP 50 for $KA" "$out"
check "is kept in the lane folder" "50" "$(cat "$KDA/closed-keep")"
out="$(ks 100)"
check "a user default" "CLOSED-KEEP 100 as the user default" "$out"
check "is kept in the user's state folder" "100" "$(cat "$K_TMP/state/herdr-graph/closed-keep")"
out="$(ks status)"
check "status: the repository value wins" "$KA 50 (repository)" "$out"
check "status: the user default for the other" "$KB 100 (user default)" "$out"
check "status names the user default" "user default 100" "$out"
for v in 0 10001 x -3 ""; do
    check_rc "closed-keep '$v' is refused" 2 "$(ks "$v" --repo "$KA" >/dev/null 2>&1; echo $?)"
done
check "a refused value changes nothing" "50" "$(cat "$KDA/closed-keep")"
out="$(ks all --repo "$KB")"
check "all is a value too" "CLOSED-KEEP all for $KB" "$out"
check "and wins over the user default" "$KB all (repository)" "$(ks status --repo "$KB")"
ks clear --repo "$KB" >/dev/null
check "clear --repo: the user default again" "$KB 100 (user default)" "$(ks status --repo "$KB")"
ks clear >/dev/null
check "clear: the default again" "$KB all (default)" "$(ks status --repo "$KB")"
check "no temporary file is left" "" "$(find "$KDA" "$K_TMP/state/herdr-graph" -maxdepth 1 -name 'closed-keep.*')"

echo "== closedremove: the engine keeps at most closed-keep closed lanes =="
for i in 1 2 3 4 5; do kclose "$KA" "k$i" "2026-11-0${i}T10:00:00Z"; done
ks all --repo "$KA" >/dev/null
out="$(kg engine tick --repo "$KA" --no-gh 2>&1)"
check "all: the engine clears nothing" "5" "$(find "$KDA/closed" -maxdepth 1 -name '*.yaml' | wc -l | tr -d ' ')"
check "the view says all, from where" '{"value":"all","from":"repository"}' "$(jq -c '[.[] | select(.lane == "k1")][0].closed_keep' "$KDA/view.json")"
ks 2 --repo "$KA" >/dev/null
# a held lock: the engine warns and goes on
sleep 60 & kholder=$!
mkdir "$KDA/.lock" && printf '%s\n' "$kholder" >"$KDA/.lock/pid"
out="$(HERDR_GRAPH_CLEAR_LOCK_WAIT=1 HERDR_GRAPH_TICK_WAIT=1 kg engine tick --repo "$KA" --no-gh 2>&1)"
kill "$kholder" 2>/dev/null; wait "$kholder" 2>/dev/null
rm -rf "${KDA:?}/.lock"
check "a failed run warns" "WARN closed-keep:" "$out"
check "and clears nothing" "5" "$(find "$KDA/closed" -maxdepth 1 -name '*.yaml' | wc -l | tr -d ' ')"
out="$(kg engine tick --repo "$KA" --no-gh 2>&1)"
check_eq "2 with 5 closed: the 3 oldest go" "k4 k5" "$(knames "$KDA")"
check "the tick says which and why" "CLEARED k1 (closed-keep 2, from repository)" "$out"
check "the cleared file says why" "cleared by closed-keep 2 (from repository)" "$(yq -r '.history[-1]' "$KDA/closed/cleared/k1.yaml")"
check_eq "the view of that tick has the lanes that stay" "k4 k5" "$(jq -r '[.[] | select(.section == "closed") | .lane] | sort | join(" ")' "$KDA/view.json")"
check "and the limit" '{"value":"2","from":"repository"}' "$(jq -c '[.[] | select(.lane == "k4")][0].closed_keep' "$KDA/view.json")"
# the limit stays: clearing a lane never changes it, and a tick of another session reads the same files
kg lane clear --repo "$KA" --lane k5 >/dev/null
check "clearing a lane keeps the limit" "$KA 2 (repository)" "$(ks status --repo "$KA")"
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check_eq "the next tick keeps the same lanes (no session takes part)" "k4" "$(knames "$KDA")"

echo "== closedremove: the live orchestrators in the view =="
kg session set --key orchestrator --value graph-2 --session two >/dev/null
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check_eq "only graph and graph-N agents, by name, with their session" \
    '[{"name":"graph","session":"graph","status":"idle","pane":"w1:p1","tab":"","afk":false,"digest":0},{"name":"graph-2","session":"two","status":"working","pane":"w1:p4","tab":"","afk":false,"digest":0}]' \
    "$(jq -c '[.[] | select(.lane == "k4")][0].orchestrators' "$KDA/view.json")"
check "every lane entry carries the same list" "1" "$(jq '[.[] | .orchestrators] | unique | length' "$KDA/view.json")"
# afk: the session's AFK is on (src/afk.sh afk_json); the panel's AFK card shows while one is
kg session afk on --session two >/dev/null
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check_eq "AFK on in a session: its orchestrator has afk true" "graph=false graph-2=true" \
    "$(jq -r '[.[] | select(.lane == "k4")][0].orchestrators | map("\(.name)=\(.afk)") | join(" ")' "$KDA/view.json")"
check_eq "view-repos.json has the same afk" "graph=false graph-2=true" "$(jq -r '.orchestrators | map("\(.name)=\(.afk)") | join(" ")' "$KDA/view-repos.json" 2>&1)"
kg session afk on --session two --until 2000-01-01T00:00:00Z >/dev/null
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check_eq "AFK past its until: afk false" "graph=false graph-2=false" \
    "$(jq -r '[.[] | select(.lane == "k4")][0].orchestrators | map("\(.name)=\(.afk)") | join(" ")' "$KDA/view.json")"
kg session afk off --session two >/dev/null
printf '%s' '{"agents":{},"workspaces":[]}' >"$K_TMP/state.json"
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
check_eq "no live orchestrator: an empty list" "[]" "$(jq -c '[.[] | select(.lane == "k4")][0].orchestrators' "$KDA/view.json")"
printf '%s' "$KWS" >"$K_TMP/state.json"

echo "== closedremove: the view's snapshot binds clear-closed =="
ks clear --repo "$KA" >/dev/null
kclose "$KA" v1 2026-11-06T10:00:00Z
kclose "$KB" v2 2026-11-06T11:00:00Z
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
kg engine tick --repo "$KB" --no-gh >/dev/null 2>&1
# the panel's lines: every CLOSED lane of the views, root, lane and close id as view.json gives them
vhash="$(jq -r '.[] | select(.section == "closed") | [.root, .lane, .close_id] | join("\t")' "$KDA/view.json" "$KDB/view.json" | khash)"
check "the view's hash is the script's hash" "TOTAL $(jq -s '[.[][] | select(.section == "closed")] | length' "$KDA/view.json" "$KDB/view.json") SNAPSHOT $vhash" "$(kcc --every-repo --all --dry-run)"
# a lane that closes after the view, in the same second: not in the panel's hash
kclose "$KB" v3 2026-11-06T11:00:00Z
out="$(kcc --every-repo --all --expect-snapshot "$vhash" 2>&1)"; rc=$?
check_rc "a lane closed after the view: exit 6" 6 "$rc"
check "SNAPSHOT DIFFERS" "SNAPSHOT DIFFERS" "$out"
kg engine tick --repo "$KB" --no-gh >/dev/null 2>&1
vhash="$(jq -r '.[] | select(.section == "closed") | [.root, .lane, .close_id] | join("\t")' "$KDA/view.json" "$KDB/view.json" | khash)"
out="$(kcc --every-repo --all --expect-snapshot "$vhash" 2>&1)"; rc=$?
check_rc "the view of now: the request clears" 0 "$rc"
check "every CLOSED lane is cleared" "0" "$(kcount)"

echo "== closedremove: the panel's slim view keeps what the CLOSED header reads =="
kclose "$KA" sl1 2026-11-07T10:00:00Z
kg engine tick --repo "$KA" --no-gh >/dev/null 2>&1
pick='[.[] | select(.section == "closed") | {lane, close_id, orchestrators, closed_keep}] | sort_by(.lane)'
check_eq "a slim CLOSED entry keeps close_id, orchestrators and closed_keep" \
    "$(jq -c "$pick" "$KDA/view.json")" "$(jq -c "$pick" "$KDA/view-panel.json" 2>&1)"
check_eq "and its close id is set" "0" "$(jq '[.[] | select(.section == "closed" and ((.close_id // "") == ""))] | length' "$KDA/view-panel.json" 2>&1)"

echo "== closedremove: a repository path with a space: its real lane folder is locked =="
KS="$K_TMP/repo space"
git init -q -b main "$KS" && git -C "$KS" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
KDS="$(kdir "$KS")"
kclose "$KS" sp1 2026-11-08T10:00:00Z
kclose "$KS" sp2 2026-11-08T11:00:00Z
kg session setting closed-keep 1 --repo "$KS" >/dev/null
sleep 60 & kholder=$!
mkdir "$KDS/.lock" && printf '%s\n' "$kholder" >"$KDS/.lock/pid"
out="$(HERDR_GRAPH_CLEAR_LOCK_WAIT=1 kcc --repo "$KS" --all 2>&1)"; rc=$?
check_rc "the held lock of a folder with a space: exit 6" 6 "$rc"
check "it names the repository" "LOCK BUSY $KS" "$out"
check_eq "nothing is cleared" "sp1 sp2" "$(knames "$KDS")"
check_eq "no folder is made from a part of the path" "absent" "$([ -e "$K_TMP/repo" ] || [ -e "$PWD/space" ] || [ -e "$KA/space" ] && echo made || echo absent)"
HERDR_GRAPH_CLEAR_LOCK_WAIT=1 kg engine tick --repo "$KS" --no-gh >/dev/null 2>&1
check_eq "the engine's closed-keep run waits for the same lock: nothing is cleared" "sp1 sp2" "$(knames "$KDS")"
kill "$kholder" 2>/dev/null; wait "$kholder" 2>/dev/null
rm -rf "${KDS:?}/.lock"
out="$(kcc --repo "$KS" --keep 1 2>&1)"; rc=$?
check_rc "the lock free: the clear runs" 0 "$rc"
check_eq "the oldest is cleared" "sp2" "$(knames "$KDS")"
kg session setting closed-keep all --repo "$KS" >/dev/null
kclose "$KS" sp3 2026-11-08T12:00:00Z
kg session setting closed-keep 1 --repo "$KS" >/dev/null
out="$(kg engine tick --repo "$KS" --no-gh 2>&1)"
check "the tick names the lane, not a part of the path" "CLEARED sp2 (closed-keep 1, from repository)" "$out"
kg session setting closed-keep clear --repo "$KS" >/dev/null

echo "== closedremove: a repository with a keep number and no lane file: view-repos.json =="
KE="$K_TMP/repo-empty"
git init -q -b main "$KE" && git -C "$KE" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
KDE="$(kdir "$KE")"
kg session setting closed-keep 25 --repo "$KE" >/dev/null
kg engine tick --repo "$KE" --no-gh >/dev/null 2>&1
check_eq "the view has no lane" "0" "$(jq 'length' "$KDE/view.json" 2>&1)"
check_eq "view-repos.json keeps the repository's number" '{"value":"25","from":"repository"}' \
    "$(jq -c --arg r "$KE" '.repos[] | select(.root == $r) | .closed_keep' "$KDE/view-repos.json" 2>&1)"
check_eq "and the live orchestrators" "graph graph-2" "$(jq -r '[.orchestrators[].name] | join(" ")' "$KDE/view-repos.json" 2>&1)"
check_eq "with the view version" "1" "$(jq '.view_version' "$KDE/view-repos.json" 2>&1)"

echo "== closedremove: a repository path with a backslash: the real root, the real file =="
KBS="$K_TMP/repo\\back"
git init -q -b main "$KBS" && git -C "$KBS" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
KDBS="$(kdir "$KBS")"
kclose "$KBS" b1 2026-11-09T10:00:00Z
check_eq "--list prints the real root" "$KBS" "$(kcc --repo "$KBS" --list 2>&1 | cut -f2)"
bline="$(printf '%s\t%s\t%s' "$KBS" b1 "$(kid "$KBS" b1)")"
check "--dry-run's snapshot is the hash of the real line" "TOTAL 1 SNAPSHOT $(printf '%s\n' "$bline" | khash)" "$(kcc --repo "$KBS" --all --dry-run 2>&1)"
check "and it counts the lane in its repository" "REPO $KBS 1" "$(kcc --repo "$KBS" --all --dry-run 2>&1)"
sleep 60 & kholder=$!
mkdir "$KDBS/.lock" && printf '%s\n' "$kholder" >"$KDBS/.lock/pid"
out="$(HERDR_GRAPH_CLEAR_LOCK_WAIT=1 kcc --repo "$KBS" --all 2>&1)"; rc=$?
kill "$kholder" 2>/dev/null; wait "$kholder" 2>/dev/null
rm -rf "${KDBS:?}/.lock"
check_rc "a held lock: exit 6" 6 "$rc"
check_eq "LOCK BUSY names the real root" "LOCK BUSY $KBS" "$out"
out="$(kcc --repo "$KBS" --all --expect-snapshot "$(printf '%s\n' "$bline" | khash)" 2>&1)"; rc=$?
check_rc "the panel's hash of the real root clears" 0 "$rc"
check_eq "the file moved" "" "$(knames "$KDBS")"
check "into cleared/" "CLEARED $KBS b1 $KDBS/closed/cleared/b1.yaml" "$out"
check "with its reason" "cleared by clear-closed" "$(yq -r '.history[-1]' "$KDBS/closed/cleared/b1.yaml")"
check "counted in its repository" "REPO $KBS 1" "$out"
check_absent "no warning" "WARN" "$out"
kg session setting closed-keep all --repo "$KBS" >/dev/null
kclose "$KBS" b2 2026-11-09T11:00:00Z
kclose "$KBS" b3 2026-11-09T12:00:00Z
kg session setting closed-keep 1 --repo "$KBS" >/dev/null
out="$(kg engine tick --repo "$KBS" --no-gh 2>&1)"
check "the engine's closed-keep line names the lane" "CLEARED b2 (closed-keep 1, from repository)" "$out"
check_eq "and the oldest moved" "b3" "$(knames "$KDBS")"
kg session setting closed-keep clear --repo "$KBS" >/dev/null

echo "== closedremove: a move that fails is not reported as cleared =="
kclose "$KBS" b4 2026-11-09T13:00:00Z
chmod a-w "$KDBS/closed/cleared"
out="$(kcc --repo "$KBS" --lanes b4 2>&1)"; rc=$?
chmod u+w "$KDBS/closed/cleared"
check "a failed move: a nonzero exit" "nonzero" "$([ "$rc" -ne 0 ] && echo nonzero || echo "exit $rc")"
check_eq "no CLEARED line" "0" "$(printf '%s\n' "$out" | grep -c '^CLEARED ')"
check "NOT CLEARED with the reason" "NOT CLEARED $KBS b4: " "$out"
check_eq "the file stays in closed/" "b3 b4" "$(knames "$KDBS")"
# lane.sh clear (the panel's [x] on a CLOSED lane) has the same rule
chmod a-w "$KDBS/closed/cleared"
out="$(kg lane clear --repo "$KBS" --lane b4 2>&1)"; rc=$?
chmod u+w "$KDBS/closed/cleared"
check "lane.sh clear, a failed move: a nonzero exit" "nonzero" "$([ "$rc" -ne 0 ] && echo nonzero || echo "exit $rc")"
check_eq "and no CLEARED line" "0" "$(printf '%s\n' "$out" | grep -c '^CLEARED ')"
check_eq "the file stays" "b3 b4" "$(knames "$KDBS")"
check "the lock is let go" "absent" "$([ -e "$KDBS/.lock" ] && echo held || echo absent)"
out="$(kg lane clear --repo "$KBS" --lane b4 2>&1)"; rc=$?
check_rc "then a clear with the folder writable works" 0 "$rc"
check "CLEARED" "CLEARED b4 " "$out"
