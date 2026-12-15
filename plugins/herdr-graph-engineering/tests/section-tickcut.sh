#!/usr/bin/env bash
# section-tickcut.sh -- sourced by run-tests.sh; do not run standalone.
# The process cost of a tick and of an event pass stays bounded, and the work stays the same:
# - lane_repos keeps its answer across processes (the cwd to repository map, keyed by the folders it
#   reads: the workspaces, the panes, the registry, the current folder), so the next process asks git
#   nothing; a new folder in the registry is seen at once;
# - a tick asks Herdr for the agent list once (agent_list_memo), not once per lane step; a herdr call
#   that changes something drops the memo; its lane steps read the lane's scalar fields from one jq, so a
#   full tick starts fewer jq; the sessions with a pane come from one yq, not one a session file; so do
#   a monitor's fields in monitor.sh and the owners of the lanes in one event list;
# - await.sh does not scan while another scan holds the scan lock (that holder scans again itself);
# - a new standup jq program (a cache version change) rebuilds the lane parts without git: the git
#   facts of a lane part (its repository name, its project folder) are kept per lane file;
# - an event tick runs under a time limit (run_limit), so a hung git never holds the tick lock; so
#   does engine.sh view (drift.sh's view rebuild), which takes the tick lock too;
# - session-monitor.sh health says the host's process spawn rate, with a warning past a threshold.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

TK_TMP="$(cd "$(mktemp -d)" && pwd -P)"
TK_REPO="$TK_TMP/repo"
git init -q -b main "$TK_REPO" && git -C "$TK_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p "$TK_TMP/shim"
# a git that counts its starts (and sleeps while the slow mark is there, for the watchdog)
cat >"$TK_TMP/shim/git" <<EOF
#!/usr/bin/env bash
echo "\$*" >>"$TK_TMP/git.count"
[ ! -e "$TK_TMP/git.slow" ] || sleep 300
# the slow-arg mark: sleep only for a call whose arguments hold its text
if [ -s "$TK_TMP/git.slowarg" ]; then case "\$*" in *"\$(cat "$TK_TMP/git.slowarg")"*) sleep 300 ;; esac; fi
exec "$(command -v git)" "\$@"
EOF
chmod +x "$TK_TMP/shim/git"
# a jq that counts its starts
printf '#!/usr/bin/env bash\necho x >>"%s/jq.count"\nexec "%s" "$@"\n' "$TK_TMP" "$(command -v jq)" >"$TK_TMP/shim/jq"
chmod +x "$TK_TMP/shim/jq"
tk() { local s="$1"; shift; (cd "$TK_TMP" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_TICK_LIMITED PATH="${TK_SHIM:+$TK_TMP/shim:}$FIX/stub-herdr:$FIX/stub-gh:$PATH" \
    HERDR_STUB_DIR="$TK_TMP" GH_STUB_DIR="$TK_TMP" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_PUSH_GRACE=0 HERDR_GRAPH_NO_LOOP_ENSURE=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
gits() { if [ -f "$TK_TMP/git.count" ]; then grep -c . "$TK_TMP/git.count"; else echo 0; fi; }
lists() { local n; n="$(grep -c '^agent list' "$TK_TMP/calls.log" 2>/dev/null)"; echo "${n:-0}"; }
TK_DIR="$TK_REPO/.git/herdr-graph"
# 30 panes in the one repository, as a busy host has
jq -cn --arg c "$TK_REPO" '{agents: {}, pane_list: [range(0; 30) | {pane_id: "w1:p\(.)", cwd: $c}]}' >"$TK_TMP/state.json"
tk session set --key pane --value w1:p1 >/dev/null
tk session set --key orchestrator --value graph >/dev/null

echo "== tickcut: lane_repos keeps its answer across processes =="
lr() { (cd "$TK_TMP" && PATH="$TK_TMP/shim:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$TK_TMP" bash -c '. "$1/scripts/src/common.sh"; lane_repos' _ "$PLUGIN"); }
rm -f "$TK_TMP/git.count"
first="$(lr)"
check_eq "the first call finds the repository" "$TK_REPO" "$first"
rm -f "$TK_TMP/git.count"
second="$(lr)"
check_eq "a second process gives the same answer" "$first" "$second"
check_eq "and asks git nothing (21 rev-parse a call on a busy host before)" "0" "$(gits)"
# a repository added to the registry is seen at once
git init -q -b main "$TK_TMP/other"
mkdir -p "$XDG_STATE_HOME/herdr-graph" && printf '%s\n' "$TK_TMP/other" >>"$XDG_STATE_HOME/herdr-graph/repos"
check "a new registry line: the new repository is listed" "$TK_TMP/other" "$(lr)"
# a repository that is gone is not listed from the cache
rm -rf "${TK_TMP:?}/other"
check_absent "a repository gone since: not listed" "$TK_TMP/other" "$(lr)"

echo "== tickcut: one agent list per tick =="
for l in a b c d e; do
    tk lane new --repo "$TK_REPO" --lane "$l" --pattern solo --idea x --owner graph --gate true >/dev/null 2>&1
    yq -i '.owned = [{"n": 1, "kind": "agent", "status": "owned", "name": "claude-'"$l"'", "pane": "w-'"$l"':p1", "at": "2026-01-01T00:00:00Z"}]' "$TK_DIR/$l.yaml"
    jq --arg l "$l" '.agents[$l] = {name: "claude-\($l)", pane_id: "w-\($l):p1", agent: "claude", agent_status: "working", state_change_seq: 3, screen: "x"}' "$TK_TMP/state.json" >"$TK_TMP/s.json" && mv "$TK_TMP/s.json" "$TK_TMP/state.json"
done
tk engine tick --repo "$TK_REPO" --no-gh >/dev/null 2>&1
: >"$TK_TMP/calls.log"
rm -f "$TK_TMP/jq.count"
out1="$(HERDR_GRAPH_TICK_SKIP_MAX=0 TK_SHIM=1 tk engine tick --repo "$TK_REPO" --no-gh 2>&1)"
TK_JQ="$(grep -c . "$TK_TMP/jq.count" 2>/dev/null)"
check_eq "a full tick of 5 lanes with agents: one agent list" "1" "$(lists)"
check_eq "a line for every lane" "5" "$(awk '$2 ~ /^[a-e]$/ { print $2 }' <<<"$out1" | sort -u | grep -c .)"
check "a full tick of 5 lanes: at most 275 jq starts (${TK_JQ:-0}; 288 before)" "few" "$([ "${TK_JQ:-0}" -le 275 ] && echo few || echo "${TK_JQ:-0} jq")"
# the same tick from a copy of the plugin in a plain checkout and from one in a linked worktree (a
# lane's checkout): the same number of jq starts, so the limit above holds in both
git init -q -b main "$TK_TMP/plain" && git -C "$TK_TMP/plain" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$TK_TMP/plain" worktree add -q -b lane "$TK_TMP/linked" 2>/dev/null
tkcopy() { # checkout: the jq starts of a full tick by the plugin copy in it, with no other copy known
    local p="$TK_TMP/$1/plugins/herdr-graph-engineering"
    mkdir -p "$p" && cp -R "$PLUGIN/scripts" "$PLUGIN/patterns" "$PLUGIN/roles" "$PLUGIN/references" "$PLUGIN/.claude-plugin" "$p/"
    rm -f "$XDG_STATE_HOME/herdr-graph/copies" "$TK_DIR/live-scripts"
    PLUGIN="$p" tk engine tick --repo "$TK_REPO" --no-gh >/dev/null 2>&1
    rm -f "$TK_TMP/jq.count"
    HERDR_GRAPH_TICK_SKIP_MAX=0 TK_SHIM=1 PLUGIN="$p" tk engine tick --repo "$TK_REPO" --no-gh >/dev/null 2>&1
    grep -c . "$TK_TMP/jq.count" 2>/dev/null
    rm -f "$XDG_STATE_HOME/herdr-graph/copies" "$TK_DIR/live-scripts"
}
check "the second copy is in a linked worktree" "/worktrees/" "$(cat "$TK_TMP/linked/.git")"
n="$(tkcopy plain)"
check "a full tick of the copy in a plain checkout counts its jq starts ($n)" "some" "$([ "${n:-0}" -gt 100 ] && echo some || echo "${n:-0} jq")"
check_eq "a full tick from a linked worktree starts as many jq as from a plain checkout (4 more before)" "$n" "$(tkcopy linked)"
check_eq "no agent list memo is left in the lane folder" "" "$(find "$TK_DIR" -maxdepth 1 -name '.tick-out*')"
memo() { (cd "$TK_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$TK_TMP" HERDR_GRAPH_AGENT_LIST_MEMO="$TK_TMP/memo" bash -c '
    . "$1/scripts/src/common.sh"; shift; : >"$HERDR_GRAPH_AGENT_LIST_MEMO"
    agent_list_memo >/dev/null; agent_list_memo >/dev/null; hx "$@" >/dev/null 2>&1; agent_list_memo >/dev/null' _ "$PLUGIN" "$@"); }
: >"$TK_TMP/calls.log"
memo pane list
check_eq "the memo: a read verb keeps it (one agent list for three reads)" "1" "$(lists)"
: >"$TK_TMP/calls.log"
memo agent rename claude-a claude-a2
check_eq "a herdr call that changes something drops it (the next read asks again)" "2" "$(lists)"

echo "== tickcut: the sessions with a pane, from one yq =="
printf '#!/usr/bin/env bash\necho x >>"%s/yq.count"\nexec "%s" "$@"\n' "$TK_TMP" "$(command -v yq)" >"$TK_TMP/shim/yq"
chmod +x "$TK_TMP/shim/yq"
for s in s1 s2 s3 s4 s5 s6 s7; do tk session set --session "$s" --key pane --value "w9:$s" >/dev/null; done
tk session set --session nopane --key orchestrator --value x >/dev/null
rm -f "$TK_TMP/yq.count"
got="$(cd "$TK_TMP" && PATH="$TK_TMP/shim:$PATH" bash -c '. "$1/scripts/src/common.sh"; . "$1/scripts/src/afk.sh"; . "$1/scripts/src/panes.sh"; . "$1/scripts/src/events.sh"; sessions' _ "$PLUGIN" | sort | paste -sd ' ' -)"
check_eq "every session with a pane, none without" "graph s1 s2 s3 s4 s5 s6 s7" "$got"
check_eq "one yq for 9 session files (one a file before)" "1" "$(grep -c . "$TK_TMP/yq.count" 2>/dev/null)"
for s in s1 s2 s3 s4 s5 s6 s7 nopane; do rm -f "$XDG_STATE_HOME/herdr-graph/sessions/$s.yaml"; done

echo "== tickcut: a monitor's fields and the event owners, each from one yq =="
tk lane new --repo "$TK_REPO" --lane tkmon --pattern monitor --idea x --owner graph --input targets="cmd: echo up;a" --input until="time 2000-01-01T00:00:00Z" >/dev/null 2>&1
rm -f "$TK_TMP/yq.count"
got="$(TK_SHIM=1 tk monitor until --repo "$TK_REPO" --monitor tkmon 2>&1)"
check "monitor.sh until still answers" "MET echo up time 2000-01-01T00:00:00Z" "$(printf '%s\n' "$got" | head -1)"
check_eq "monitor.sh until: one yq (4 before)" "1" "$(grep -c . "$TK_TMP/yq.count" 2>/dev/null)"
rm -f "$TK_TMP/yq.count"
# the owners of 3 lanes for one event list (do_events): one yq, the same owners
got="$(cd "$TK_TMP" && PATH="$TK_TMP/shim:$PATH" bash -c '. "$1/scripts/src/common.sh"; . "$1/scripts/src/afk.sh"; . "$1/scripts/src/panes.sh"; . "$1/scripts/src/events.sh"
    lane_owners "$2" a b tkmon nolane' _ "$PLUGIN" "$TK_REPO")"
check_eq "the owners of 3 lanes and a missing one" '{"a":"graph","b":"graph","tkmon":"graph","nolane":""}' "$got"
check_eq "the owners of 3 lanes: one yq (one a lane before)" "1" "$(grep -c . "$TK_TMP/yq.count" 2>/dev/null)"

echo "== tickcut: await.sh does not scan while another scan holds the scan lock =="
sleep 60 &
TK_HOLDER=$!
sd="$XDG_STATE_HOME/herdr-graph/sessions"
mkdir -p "$sd/default.scan" && printf '%s\n' "$TK_HOLDER" >"$sd/default.scan/pid"
(cd "$TK_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$TK_TMP" HERDR_GRAPH_TICK=1 HERDR_GRAPH_WAIT_MAX=6 \
    HERDR_GRAPH_NO_SIGNAL=1 timeout 20 bash "$PLUGIN/scripts/await.sh" --session default >/dev/null 2>&1) &
TK_AWAIT=$!
i=0; while [ ! -e "$sd/default.beat" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
sleep 1
# the first look found the lock held and left the rescan request; from now on nothing touches it
touch -d '2020-01-01' "$sd/default.rescan" 2>/dev/null || touch -t 202001010000 "$sd/default.rescan"
sleep 3
check_eq "the rescan request stays untouched while the lock is held (await looks again every tick before)" "2020" \
    "$(date -r "$sd/default.rescan" +%Y 2>/dev/null || stat -f %Sm -t %Y "$sd/default.rescan")"
kill "$TK_AWAIT" 2>/dev/null; wait "$TK_AWAIT" 2>/dev/null
kill "$TK_HOLDER" 2>/dev/null; wait "$TK_HOLDER" 2>/dev/null
rm -rf "${sd:?}/default.scan" "$sd/default.rescan"

echo "== tickcut: a new standup jq program rebuilds the lane parts without git =="
mkdir -p "$TK_DIR/closed"
for i in $(seq 1 40); do
    sed -e "s/^lane: a$/lane: z$i/" "$TK_DIR/a.yaml" >"$TK_DIR/closed/z$i.yaml"
    yq -i '.state = "closed" | .branch = "feat/z'"$i"'" | .owned = [] | .repo = "'"$TK_REPO"'"' "$TK_DIR/closed/z$i.yaml"
done
tk engine tick --repo "$TK_REPO" --no-gh >/dev/null 2>&1
tk engine tick --repo "$TK_REPO" --no-gh >/dev/null 2>&1
check "the standup cache holds the closed lanes" "z40" "$(cat "$TK_DIR/view-standup.lanes")"
# another version of the jq program: every part is built again
sed -i '1s/.*/v0/' "$TK_DIR/view-standup.lanes"
rm -f "$TK_DIR/view-standup.key"
before="$(jq -c '.' "$TK_DIR/view-standup.json")"
rm -f "$TK_TMP/git.count"
TK_SHIM=1 tk engine tick --repo "$TK_REPO" --no-gh >/dev/null 2>&1
n="$(grep -c 'feat/z\|diff --name-only' "$TK_TMP/git.count" 2>/dev/null)"; n="${n:-0}"
check_eq "no git call for the 40 lane parts (2 to 6 a lane before)" "0" "$n"
check_eq "the standup view is the same" "$before" "$(jq -c '.' "$TK_DIR/view-standup.json")"
rm -f "$TK_DIR"/closed/z*.yaml

echo "== tickcut: an event tick runs under a time limit =="
tk engine tick --repo "$TK_REPO" --no-gh >/dev/null 2>&1
: >"$TK_TMP/git.slow"
t0="$(date +%s)"
(export HERDR_GRAPH_EVENT=1; HERDR_GRAPH_LOOP_TICK_LIMIT=3 TK_SHIM=1 tk engine tick --repo "$TK_REPO" --no-gh >/dev/null 2>&1)
rc=$?
secs=$(($(date +%s) - t0))
rm -f "$TK_TMP/git.slow"
check "a hung git: the event tick ends within the limit ($secs s)" "fast" "$([ "$secs" -le 15 ] && echo fast || echo "slow: $secs s")"
check_eq "it ends as timeout(1) does" "124" "$rc"
holder="$(cat "$TK_DIR/.tick/pid" 2>/dev/null)"
check_eq "no live process holds the tick lock" "free" "$([ -z "$holder" ] || ! kill -0 "$holder" 2>/dev/null && echo free || echo "held by $holder")"
check "the next tick runs" "OK a" "$(tk engine tick --repo "$TK_REPO" --no-gh 2>&1)"

echo "== tickcut: engine.sh view runs under a time limit =="
# lane a with a merge verdict: the view reads its branch head from git under the tick lock
yq -i '.branch = "feat-a"' "$TK_DIR/a.yaml"
mkdir -p "$TK_DIR/merge" && printf '{"verdict":"wait"}\n' >"$TK_DIR/merge/a.json"
printf 'refs/heads/feat-a' >"$TK_TMP/git.slowarg"
t0="$(date +%s)"
# shellcheck disable=SC2016  # the inner bash expands its own arguments
(HERDR_GRAPH_LOOP_TICK_LIMIT=3 TK_SHIM=1 timeout 25 bash -c 'cd "$1" && shift && "$@"' _ "$TK_TMP" env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK -u HERDR_GRAPH_TICK_LIMITED \
    PATH="$TK_TMP/shim:$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$TK_TMP" GH_STUB_DIR="$TK_TMP" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 \
    bash "$PLUGIN/scripts/engine.sh" view --repo "$TK_REPO" >/dev/null 2>&1)
rc=$?
secs=$(($(date +%s) - t0))
rm -f "$TK_TMP/git.slowarg"
check "a hung git: engine.sh view ends within the limit ($secs s)" "fast" "$([ "$secs" -le 15 ] && echo fast || echo "slow: $secs s")"
check_eq "it ends as timeout(1) does" "124" "$rc"
holder="$(cat "$TK_DIR/.tick/pid" 2>/dev/null)"
check_eq "no live process holds the tick lock after the view" "free" "$([ -z "$holder" ] || ! kill -0 "$holder" 2>/dev/null && echo free || echo "held by $holder")"
check "the next tick runs after the view" "OK a" "$(tk engine tick --repo "$TK_REPO" --no-gh 2>&1)"
rm -f "$TK_DIR/merge/a.json"

echo "== tickcut: health says the spawn rate =="
printf 'cpu 1 2 3\nprocesses 1000\n' >"$TK_TMP/stat"
( sleep 0.3; printf 'cpu 1 2 3\nprocesses 1900\n' >"$TK_TMP/stat.new" && mv "$TK_TMP/stat.new" "$TK_TMP/stat" ) &
TK_W=$!
out="$(HERDR_GRAPH_SM_PROC_STAT="$TK_TMP/stat" HERDR_GRAPH_SM_SPAWN_WINDOW=1 HERDR_GRAPH_SM_SPAWN_MAX=300 tk session-monitor health --repo "$TK_REPO" 2>&1)"
wait "$TK_W" 2>/dev/null
check "900 spawns in 1 s: a warning" "spawn rate: 900/s (WARN: over 300/s)" "$out"
check "and the first line says it" "HEALTH WARN" "$(head -1 <<<"$out")"
printf 'cpu 1 2 3\nprocesses 1000\n' >"$TK_TMP/stat"
( sleep 0.3; printf 'cpu 1 2 3\nprocesses 1050\n' >"$TK_TMP/stat.new" && mv "$TK_TMP/stat.new" "$TK_TMP/stat" ) &
TK_W=$!
out="$(HERDR_GRAPH_SM_PROC_STAT="$TK_TMP/stat" HERDR_GRAPH_SM_SPAWN_WINDOW=1 HERDR_GRAPH_SM_SPAWN_MAX=300 tk session-monitor health --repo "$TK_REPO" 2>&1)"
wait "$TK_W" 2>/dev/null
check "50 spawns in 1 s: ok" "spawn rate: 50/s (ok)" "$out"
out="$(HERDR_GRAPH_SM_PROC_STAT="$TK_TMP/none" HERDR_GRAPH_SM_SPAWN_WINDOW=1 tk session-monitor health --repo "$TK_REPO" 2>&1)"
check "no process counter: unknown" "spawn rate: unknown" "$out"

stop_loops
rm -rf "${TK_TMP:?}"
unset -f tk gits lists lr memo tkcopy
