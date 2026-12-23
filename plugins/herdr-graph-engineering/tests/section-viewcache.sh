#!/usr/bin/env bash
# section-viewcache.sh -- sourced by run-tests.sh; do not run standalone.
# The closed-lane cache of the view (src/view.sh, engine.sh write_view): a tick builds only the open
# lanes and the closed lanes whose entry changed; every other closed lane's entry comes from
# <lane folder>/view-closed.json (and its slim form from view-closed-slim.json), so a folder of many
# closed lanes does not make each tick, lane-scoped or full, rebuild them all. A closed lane is built
# again when its lane file or its cost file changes, when it closes or is removed, when the engine
# code changes, and when the stats window moves past a lane with history in it.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

VC_TMP="$(mktemp -d)"
SC="$PLUGIN/scripts"
VR="$VC_TMP/repo"
git init -q -b main "$VR" && git -C "$VR" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
VC_CLOCK="$(date +%s)"
vc() { local s="$1"; shift; (cd "$VR" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$VC_TMP" HERDR_ENV=1 NO_COLOR=1 \
    XDG_CONFIG_HOME="$VC_TMP/config" XDG_STATE_HOME="$VC_TMP/state" HERDR_GRAPH_CLOCK="${VC_AT:-$VC_CLOCK}" bash "$SC/$s.sh" "$@"); }
printf '{"agents":{},"workspaces":[{"workspace_id":"w1","worktree":{"repo_root":"%s"}}]}' "$VR" >"$VC_TMP/state.json"
VD="$(git -C "$VR" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
# vc_set LANE FIELD VALUE: the cached entry of a closed lane, in both cache files, changed by hand: a
# value only the cache holds shows whether the next tick took the entry from it
vc_set() {
    local f="$VD/closed/$1.yaml" x
    for x in view-closed.json view-closed-slim.json; do
        jq -c --arg f "$f" --arg k "$2" --arg v "$3" 'if has($f) then .[$f][$k] = $v else error("no entry for \($f)") end' "$VD/$x" >"$VD/$x.t" && mv "$VD/$x.t" "$VD/$x"
    done
}
vc_field() { jq -r --arg l "$1" --arg k "$2" '[.[] | select(.lane == $l) | .[$k]] | if length == 1 then .[0] else "entries: \(length)" end' "$3" 2>&1; }

echo "== viewcache: a tick caches the closed lanes =="
vc lane new --repo "$VR" --lane live-one --pattern investigate --idea "open one" >/dev/null
for x in a b c; do
    vc lane new --repo "$VR" --lane "old-$x" --pattern investigate --idea "closed $x" >/dev/null
    lane_close_fixture vc "$VR" "old-$x" >/dev/null
done
vc engine tick --repo "$VR" >/dev/null 2>&1
check_eq "the cache holds the 3 closed lanes, no open one" "old-a old-b old-c" \
    "$(jq -r '[keys[] | sub(".*/"; "") | sub("\\.yaml$"; "")] | join(" ")' "$VD/view-closed.json" 2>&1)"
check_eq "the slim cache holds the same 3, as slim entries" "3 true" \
    "$(jq -r '"\(length) \([.[] | .slim == true] | all)"' "$VD/view-closed-slim.json" 2>&1)"
check_eq "its index: one line per cached lane" "3" "$(wc -l <"$VD/view-closed.idx" | tr -d ' ')"
check_eq "view.json has all 4 lanes" "live-one old-a old-b old-c" "$(jq -r '[.[].lane] | sort | join(" ")' "$VD/view.json" 2>&1)"

echo "== viewcache: the cache changes nothing in view.json or view-panel.json =="
vc engine tick --repo "$VR" >/dev/null 2>&1
cached_v="$(jq -cS 'sort_by(.lane)' "$VD/view.json" 2>&1)" cached_p="$(jq -cS 'sort_by(.lane)' "$VD/view-panel.json" 2>&1)"
rm -f "$VD/view-closed.json" "$VD/view-closed-slim.json" "$VD/view-closed.idx"
vc engine tick --repo "$VR" >/dev/null 2>&1
check_eq "view.json from the cache is the one built in full" "$(jq -cS 'sort_by(.lane)' "$VD/view.json" 2>&1)" "$cached_v"
check_eq "view-panel.json from the cache is the one built in full" "$(jq -cS 'sort_by(.lane)' "$VD/view-panel.json" 2>&1)" "$cached_p"
check_eq "a cached closed entry has the live orchestrators and closed-keep of a fresh one" "true true" \
    "$(jq -r '.[] | select(.lane == "old-a") | "\(has("orchestrators")) \(has("closed_keep"))"' "$VD/view.json" 2>&1)"

echo "== viewcache: an unchanged closed lane comes from the cache =="
vc_set old-a idea "from the cache"
vc engine tick --repo "$VR" >/dev/null 2>&1
check_eq "a full tick takes it from the cache (view.json)" "from the cache" "$(vc_field old-a idea "$VD/view.json")"
check_eq "a full tick takes it from the cache (view-panel.json)" "from the cache" "$(vc_field old-a idea "$VD/view-panel.json")"
vc engine tick --repo "$VR" --lane live-one >/dev/null 2>&1
check_eq "a lane-scoped tick takes it from the cache too" "from the cache" "$(vc_field old-a idea "$VD/view.json")"
check_eq "a lane-scoped tick keeps every lane in view.json" "live-one old-a old-b old-c" "$(jq -r '[.[].lane] | sort | join(" ")' "$VD/view.json" 2>&1)"
check_eq "a lane-scoped tick keeps every lane in view-panel.json" "live-one old-a old-b old-c" "$(jq -r '[.[].lane] | sort | join(" ")' "$VD/view-panel.json" 2>&1)"
check_eq "the open lane is built in full, never cached" "open one" "$(vc_field live-one idea "$VD/view.json")"

echo "== viewcache: what builds a closed lane again =="
yq -i '.idea = "changed in its file"' "$VD/closed/old-a.yaml"
vc engine tick --repo "$VR" --lane live-one >/dev/null 2>&1
check_eq "a changed lane file builds it again" "changed in its file" "$(vc_field old-a idea "$VD/view.json")"
check_eq "the slim cache has the new entry too" "changed in its file" "$(vc_field old-a idea "$VD/view-panel.json")"
vc_set old-b idea "from the cache"
mkdir -p "$VD/costs" && printf '{"schema":1,"lane":"old-b","at":"2026-12-01T00:00:00Z","until":null,"total":{"cost":2}}\n' >"$VD/costs/old-b.json"
vc engine tick --repo "$VR" >/dev/null 2>&1
check_eq "a new cost file builds it again" "closed b 2" "$(jq -r '.[] | select(.lane == "old-b") | "\(.idea) \(.costs.total.cost)"' "$VD/view.json" 2>&1)"
vc_set old-c idea "from the cache"
awk -F'\t' -v OFS='\t' '{ $6 = "an-older-engine"; print }' "$VD/view-closed.idx" >"$VD/idx.t" && mv "$VD/idx.t" "$VD/view-closed.idx"
vc engine tick --repo "$VR" >/dev/null 2>&1
check_eq "a cache an older engine wrote is built again" "closed c" "$(vc_field old-c idea "$VD/view.json")"
lane_close_fixture vc "$VR" live-one >/dev/null
vc engine tick --repo "$VR" --lane live-one >/dev/null 2>&1
check_eq "a lane that closes is closed in view.json" "closed" "$(vc_field live-one section "$VD/view.json")"
check_eq "and enters the cache" "4" "$(jq -r 'length' "$VD/view-closed.json" 2>&1)"
rm -f "$VD/closed/old-b.yaml"
vc engine tick --repo "$VR" >/dev/null 2>&1
check_eq "a removed closed lane leaves view.json" "live-one old-a old-c" "$(jq -r '[.[].lane] | sort | join(" ")' "$VD/view.json" 2>&1)"
check_eq "and the cache" "false" "$(jq -r --arg f "$VD/closed/old-b.yaml" 'has($f)' "$VD/view-closed.json" 2>&1)"
check_eq "and view-panel.json" "live-one old-a old-c" "$(jq -r '[.[].lane] | sort | join(" ")' "$VD/view-panel.json" 2>&1)"

echo "== viewcache: the stats window =="
# the next hour: old-a's history is inside the 12-hour window, so its entry is built again
vc_set old-a idea "from the cache"
VC_AT=$((VC_CLOCK + 3600)) vc engine tick --repo "$VR" >/dev/null 2>&1
check_eq "a lane with history in the window is built again when the hour moves" "changed in its file" "$(vc_field old-a idea "$VD/view.json")"
# two days later every lane is quiet (no history in the window, none today): the next hour keeps them
VC_AT=$((VC_CLOCK + 172800)) vc engine tick --repo "$VR" >/dev/null 2>&1
vc_set old-a idea "from the cache"
VC_AT=$((VC_CLOCK + 172800 + 3600)) vc engine tick --repo "$VR" >/dev/null 2>&1
check_eq "a quiet lane stays cached when the hour moves" "from the cache" "$(vc_field old-a idea "$VD/view.json")"
check_eq "its stats window is the new hour's" "true" \
    "$(jq -r --argjson t $((VC_CLOCK + 172800 + 3600)) '.[] | select(.lane == "old-a") | .stats_window | .hour_start <= $t and $t - .hour_start < 3600 and .hours == 12' "$VD/view.json" 2>&1)"
check_eq "its stats window in view-panel.json is the new one too" "$(jq -c '.[] | select(.lane == "old-c") | .stats_window' "$VD/view.json" 2>&1)" \
    "$(jq -c '.[] | select(.lane == "old-a") | .stats_window' "$VD/view-panel.json" 2>&1)"

echo "== viewcache: the workspaces closed lanes left open =="
# the sweep of empty workspaces (engine.sh sweep_spaces) reads a cached lane's workspaces from the index
yq -i '.owned = [{"kind": "workspace", "workspace": "w-c", "status": "owned"}]' "$VD/closed/old-c.yaml"
vc engine tick --repo "$VR" >/dev/null 2>&1
check_eq "the index keeps the workspaces a cached lane recorded" "w-c" \
    "$(F="$VD/closed/old-c.yaml" awk -F'\t' '$1 == ENVIRON["F"] { print $7 }' "$VD/view-closed.idx" 2>&1)"
# the index, not the lane file, names the workspace now: the tick reads no cached lane file for it
F="$VD/closed/old-c.yaml" awk -F'\t' -v OFS='\t' '$1 == ENVIRON["F"] { $7 = "w-cache" } { print }' "$VD/view-closed.idx" >"$VD/idx.t" && mv "$VD/idx.t" "$VD/view-closed.idx"
printf '{"agents":{},"workspaces":[{"workspace_id":"w1","worktree":{"repo_root":"%s"}},{"workspace_id":"w-cache"}]}' "$VR" >"$VC_TMP/state.json"
: >"$VC_TMP/calls.log"
out="$(vc engine tick --repo "$VR" 2>&1)"
check "the sweep closes the workspace the index names" "workspace close w-cache" "$(cat "$VC_TMP/calls.log" 2>&1)"
check "and says so" "DID old-c closed workspace w-cache left open by the closed lane" "$out"

echo "== viewcache: the rules a cached lane skips live in the checksummed scripts =="
# migrate_dir and closed_unsettled skip a cached lane; their verdicts (needs_migrate, settled) have one
# home, MIGRATE_JQ in src/common.sh, which view_cache_code covers: a change to them builds every lane again
check_eq "MIGRATE_JQ is defined in src/common.sh" "1" "$(grep -c '^MIGRATE_JQ=' "$SC/src/common.sh" 2>&1)"
check_eq "engine.sh keeps no own copy of the migrate rule" "0" "$(grep -c 'close_id // \\"\\"' "$SC/engine.sh" 2>&1)"
check_eq "migrate_dir uses needs_migrate in both jq calls" "2" "$(sed -n '/^migrate_dir()/,/^}/p' "$SC/engine.sh" | grep -c 'needs_migrate(')"
check_eq "closed_unsettled uses settled" "1" "$(sed -n '/^closed_unsettled()/,/^}/p' "$SC/engine.sh" | grep -c 'settled | not')"
check_eq "view.sh caches only by the same rules" "1" "$(grep -c "_mig: (\\\$l | (needs_migrate(0) or (settled | not)))" "$SC/src/view.sh" 2>&1)"
VC_CP="$VC_TMP/code" && mkdir -p "$VC_CP" && cp -R "$SC" "$VC_CP/"
vc_code() { bash -c 'source "$1/scripts/src/view.sh" >/dev/null 2>&1; view_cache_code' _ "$VC_CP"; }
code_a="$(vc_code)"
sed "s/^MIGRATE_JQ=.def needs_migrate(\\\$open): /&false or /" "$VC_CP/scripts/src/common.sh" >"$VC_CP/c.t" && mv "$VC_CP/c.t" "$VC_CP/scripts/src/common.sh"
check_eq "a change of the migrate rule changes view_cache_code" "changed" "$([ -n "$code_a" ] && [ "$code_a" != "$(vc_code)" ] && echo changed || echo same)"
check_eq "the test edit hit the rule" "1" "$(grep -c "needs_migrate(\\\$open): false or " "$VC_CP/scripts/src/common.sh" 2>&1)"


echo "== viewcache: only the scripts that build the view are in the checksum =="
code_a="$(vc_code)"
echo '# a comment' | tee -a "$VC_CP/scripts/src/standup.sh" "$VC_CP/scripts/src/copies.sh" >>"$VC_CP/scripts/src/events.sh"
check_eq "an update of other scripts keeps the cache" "$code_a" "$(vc_code)"
echo '# a comment' >>"$VC_CP/scripts/src/state.sh"
check_eq "an update of src/state.sh does not" "changed" "$([ "$code_a" != "$(vc_code)" ] && echo changed || echo same)"
vc_files="$(bash -c 'source "$1/src/view.sh"; printf "%s" "$VIEW_CODE_FILES"' _ "$SC")"
check_eq "each file of the checksum exists" "" "$(for n in $vc_files; do [ -f "$SC/src/$n.sh" ] || echo "$n"; done)"
# each jq program view.sh takes from another script ('"$X_JQ"' or "$X_JQ"): its file is in the checksum
check_eq "each jq program view.sh uses is from a file of the checksum" "" \
    "$(grep -oE '\$[A-Z_]+_JQ' "$SC/src/view.sh" | sort -u | tr -d '$' | while read -r v; do
        f="$(grep -lE "^$v=" "$SC"/src/*.sh | head -1)"; n="${f##*/}"
        case " $vc_files " in (*" ${n%.sh} "*) ;; (*) echo "$v in ${n:-no file}" ;; esac
    done)"

echo "== viewcache: an epic line in the history is no activity =="
# quiet since two days; then an epic change writes a line of now to the closed lane
VC_T2=$((VC_CLOCK + 172800))
vc_iso() { jq -rn --argjson t "$1" '$t | todate'; }
T="$(vc_iso "$VC_T2")" yq -i '.inputs.epic = "beds" | .history += [strenv(T) + " epic = beds", strenv(T) + " epic cleared (was beds)"]' "$VD/closed/old-a.yaml"
T="$(vc_iso "$VC_T2")" yq -i '.history += [strenv(T) + " note about the epic = beds"]' "$VD/closed/old-c.yaml"
VC_AT=$VC_T2 vc engine tick --repo "$VR" >/dev/null 2>&1
vc_set old-a idea "from the cache"
vc_set old-c idea "from the cache"
VC_AT=$((VC_T2 + 3600)) vc engine tick --repo "$VR" >/dev/null 2>&1
check_eq "a lane with only epic lines in the window stays cached when the hour moves" "from the cache" "$(vc_field old-a idea "$VD/view.json")"
check_eq "a lane with another line in the window is built again" "closed c" "$(vc_field old-c idea "$VD/view.json")"

echo "== viewcache: a GitHub read that changes no lane writes view-repos.json only =="
# a write gives a file a new inode (a rename); a touch does not
vc_gh() { jq -cn --arg t "$1" '{schema: 1, repo: "o/r", fetched_at: $t, ok_at: $t, stale_since: null, backoff_until: null, error: null, prs: {}, branches: {}, foreign: {}}' >"$VD/gh-facts.json"; }
# shellcheck disable=SC2012  # the lane files are slugs: ls -i gives "inode file" on GNU and BSD alike
vc_inodes() { (cd "$VD" && ls -i view.json view-panel.json view.seq view.d/*.json); }
vc_gh "$(vc_iso "$VC_CLOCK")"
vc engine tick --repo "$VR" --no-gh >/dev/null 2>&1
vc engine tick --repo "$VR" --no-gh >/dev/null 2>&1
ino_a="$(vc_inodes)" rep_a="$(ls -i "$VD/view-repos.json")"
check "the lane files are in the list" "view.d/old-a.json" "$ino_a"
touch -t 202601010000 "$VD/view.json" "$VD/view-panel.json"
touch "$VC_TMP/mark"
sleep 1
vc_gh "$(vc_iso $((VC_CLOCK + 60)))"
vc engine tick --repo "$VR" --no-gh >/dev/null 2>&1
check_eq "no view file and no lane file is written" "$ino_a" "$(vc_inodes)"
check_eq "view-repos.json is written, with the new time" "new $(vc_iso $((VC_CLOCK + 60)))" \
    "$([ "$rep_a" != "$(ls -i "$VD/view-repos.json")" ] && echo new || echo same) $(jq -r .gh.fetched_at "$VD/view-repos.json" 2>&1)"
check_eq "no entry of view.json or view-panel.json has the time" "0 0" \
    "$(jq '[.[] | select(has("gh"))] | length' "$VD/view.json" 2>&1) $(jq '[.[] | select(has("gh"))] | length' "$VD/view-panel.json" 2>&1)"
check_eq "the times of view.json and view-panel.json move: the view is current" "2" \
    "$(find "$VD/view.json" "$VD/view-panel.json" -newer "$VC_TMP/mark" | wc -l | tr -d ' ')"
check_eq "view-repos.json matches the contract (viewRepos)" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def viewRepos -f "$HERE/view-schema.jq" "$VD/view-repos.json" 2>&1)"
rep_a="$(ls -i "$VD/view-repos.json")"
vc engine tick --repo "$VR" --no-gh >/dev/null 2>&1
check_eq "a tick with no change does not write view-repos.json" "$rep_a" "$(ls -i "$VD/view-repos.json")"
check_eq "no temporary file of a view write is left in the lane folder" "" "$(find "$VD" -maxdepth 1 -name 'view*.json.*' 2>&1)"
rm -f "$VD/gh-facts.json"

echo "== viewcache: the tick's skip check =="
# skip_init: a new cache file written after the stamp is the tick's own output, not a change
check_eq "skip_init: a new closed-lane cache alone is no change" "1" \
    "$( (cd "$VR" && XDG_STATE_HOME="$VC_TMP/state" XDG_CONFIG_HOME="$VC_TMP/config" bash -c 'source "$1"; skip_init "$2"; sleep 1; touch "$2/view-closed.json" "$2/view-closed-slim.json" "$2/view-closed.idx"; skip_init "$2"; printf %s "$SKIP_SAME"' _ "$SC/src/tickskip.sh" "$VD") 2>&1)"
# vc_same PATH...: SKIP_SAME after these files (relative to the git common dir, or state:/ for the
# state folder) are written between two skip_init. The real ticks never skipped (0 of 3,733 lane
# steps): each tick or its helpers wrote one of these files, so the next tick always saw a change.
vc_same() {
    (cd "$VR" && XDG_STATE_HOME="$VC_TMP/state" XDG_CONFIG_HOME="$VC_TMP/config" bash -c '
        source "$1"; d="$2" st="$3"; shift 3
        mkdir -p "$st/herdr-graph"; skip_init "$d"; sleep 1
        for p in "$@"; do
            case "$p" in state:/*) f="$st/herdr-graph/${p#state:/}" ;; *) f="${d%/*}/$p" ;; esac
            mkdir -p "${f%/*}" && echo x >>"$f"
        done
        skip_init "$d"; printf %s "$SKIP_SAME"' _ "$SC/src/tickskip.sh" "$VD" "$VC_TMP/state" "$@") 2>&1
}
check_eq "skip_init: the standup view the tick writes (view-standup.*) is no change" "1" \
    "$(vc_same herdr-graph/view-standup.json herdr-graph/view-standup.key herdr-graph/view-standup.lanes)"
check_eq "skip_init: the agent reads drift.sh writes (live.json, busy.json; the view holds them) are no change" "1" \
    "$(vc_same herdr-graph/live.json herdr-graph/busy.json)"
check_eq "skip_init: a monitor's data streams (feeders write them all the time) are no change" "1" \
    "$(vc_same herdr-graph/streams/lanes/m/s/load/active.jsonl herdr-graph/streams/lanes/m/counts.json)"
check_eq "skip_init: the hooks' pane index (rewritten by every event tick) is no change" "1" \
    "$(vc_same state:/panes/w1_p1.lane)"
check_eq "skip_init: git's reflogs and ORIG_HEAD/FETCH_HEAD are no change" "1" \
    "$(vc_same logs/HEAD logs/refs/heads/x worktrees/w/logs/HEAD worktrees/w/ORIG_HEAD FETCH_HEAD ORIG_HEAD)"
check_eq "skip_init: a branch is still a change" "0" "$(vc_same refs/heads/x)"
check_eq "skip_init: a branch named logs/... is still a change" "0" "$(vc_same refs/heads/logs/x)"
check_eq "skip_init: a checkout's HEAD is still a change" "0" "$(vc_same worktrees/w/HEAD)"
check_eq "skip_init: a session file is still a change" "0" "$(vc_same state:/sessions/graph.yaml)"
# only the files of an open lane count there (section-ticksweep.sh)
printf 'lane: l\nstate: open\n' >"$VD/l.yaml"
check_eq "skip_init: a claim is still a change" "0" "$(vc_same herdr-graph/claims/l/impl.json)"
# the files a live lane's own tick writes on every tick (each agent's call clock, a monitor's feeder
# cursor), and the cost caches only the view reads: on a real host one of them changed on every tick,
# so no lane was ever skipped (0 of the last 300 full ticks)
check_eq "skip_init: the call clocks, the feeder cursors and the cost caches are no change" "1" \
    "$(vc_same herdr-graph/calls/claude-l-impl.json herdr-graph/feeders/m/tick-seconds.cursor herdr-graph/costs/l.json herdr-graph/costs/usage/claude-1.jsonl)"
check_eq "skip_init: a file of the lane folder is still a change" "0" "$(vc_same herdr-graph/late/l.json)"
check_eq "skip_init: a gate heartbeat in a deep folder is still a change" "0" "$(vc_same herdr-graph/gates/l/impl/x.json)"
rm -f "$VD/l.yaml"
check_eq "skip_init: a file at the top of the lane folder is still a change" "0" "$(vc_same herdr-graph/top.txt)"
check_eq "skip_init: a user pattern in the config folder is still a change" "0" \
    "$( (cd "$VR" && XDG_STATE_HOME="$VC_TMP/state" XDG_CONFIG_HOME="$VC_TMP/config" bash -c 'source "$1"; mkdir -p "$3/herdr-graph/patterns"; skip_init "$2"; sleep 1; echo x >"$3/herdr-graph/patterns/p.yaml"; skip_init "$2"; printf %s "$SKIP_SAME"' _ "$SC/src/tickskip.sh" "$VD" "$VC_TMP/config") 2>&1)"

echo "== viewcache: folder maps past the 128 KiB argument limit =="
# a folder's claims map past 128 KiB (one argument's limit) stopped jq from starting: view.json was []
vc lane new --repo "$VR" --lane big-claim --pattern investigate --idea "open, big claim" >/dev/null
mkdir -p "$VD/claims/big-claim"
# written without jq: a 140 KB jq argument fails the same way
{ printf '{"node":"impl","state":"working","pad":"'; head -c 140000 /dev/zero | tr '\0' x; printf '"}\n'; } >"$VD/claims/big-claim/impl.json"
check_eq "the claim file is past 128 KiB and valid JSON" "true" "$(jq -r '.pad | length > 131072' "$VD/claims/big-claim/impl.json" 2>&1)"
# no view yet, so the empty-view guard cannot keep an old one
rm -f "$VD/view.json" "$VD/view-panel.json"
vc engine tick --repo "$VR" >/dev/null 2>&1
check_eq "a claims map past 128 KiB still gives the open lane its entry" "1" "$(jq -r '[.[] | select(.lane == "big-claim")] | length' "$VD/view.json" 2>&1)"
check_eq "the build passes the folder maps as a file, never as arguments" "0" "$(grep -cE -- '--argjson (cl|gt|p|v|bg|agents|amap|places) ' "$SC/src/view.sh" 2>&1)"
rm -rf "${VD:?}/claims"

echo "== viewcache: a failed build never empties a non-empty view =="
# a copy whose view_build fails: build sets VIEW to "[]", as a read error did (view.json written as [])
VC_BAD="$VC_TMP/bad" && mkdir -p "$VC_BAD" && cp -R "$SC" "$VC_BAD/"
printf '\nview_build() { return 1; }\n' >>"$VC_BAD/scripts/src/view.sh"
# no closed lane in the cache, so the failed build is the whole view
rm -f "$VD/view-closed.json" "$VD/view-closed-slim.json" "$VD/view-closed.idx" "$VD/view-guard.log"
vc engine tick --repo "$VR" >/dev/null 2>&1
rm -f "$VD/view-closed.json" "$VD/view-closed-slim.json" "$VD/view-closed.idx"
vc_before="$(cat "$VD/view.json" "$VD/view-panel.json" 2>&1 | cksum)"
(cd "$VR" && SC="$VC_BAD/scripts" vc engine tick --repo "$VR") >/dev/null 2>&1
check_eq "view.json and view-panel.json are kept, not written as []" "$vc_before" "$(cat "$VD/view.json" "$VD/view-panel.json" 2>&1 | cksum)"
check_eq "view.json still has entries" "true" "$(jq -r 'length > 0' "$VD/view.json" 2>&1)"
check_eq "the refusal logs the writer's pid, copy and cwd" "1" \
    "$(grep -c "refused an empty view .*: pid [0-9][0-9]* copy $VC_BAD/scripts cwd .*; build errors: " "$VD/view-guard.log" 2>&1)"
# the lane files really gone: the empty view is written
rm -f "$VD"/*.yaml "$VD"/closed/*.yaml
(cd "$VR" && SC="$VC_BAD/scripts" vc engine tick --repo "$VR") >/dev/null 2>&1
check_eq "with no lane file left, the empty view is written" "[]" "$(jq -c . "$VD/view.json" 2>&1)"

rm -rf "${VC_TMP:?}"
