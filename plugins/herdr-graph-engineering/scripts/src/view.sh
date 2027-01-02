#!/usr/bin/env bash
# src/view.sh -- sourced by engine.sh (after src/common.sh, src/afk.sh, src/goals.sh, src/gatefile.sh, src/startwhen.sh, src/uiasks.sh,
# src/state.sh and src/queue.sh); not run by itself.
# view_build: the picture of every lane of the repositories in $repos (one primary checkout per
# line), as one JSON array on stdout, one object per lane, open or closed. engine.sh writes it to
# each repository's view.json; status.sh, resume.sh and the events only read that file, the panel its slim
# form view-panel.json (view_slim, at the end of this file).
# Each lane's "section" is the engine's shown state (src/state.sh: closed > done > merged > needs >
# paused > state); a question its agent asks or a blocked node shows needs too. Nothing here moves
# a lane: the facts (agents, gate heartbeats, hook claims, drift.sh's reads) only explain it.
# The facts it reads: `herdr agent list` once, each lane file (its .facts: the engine's PR reads), live.json, busy.json,
# gates/ and claims/, merge.sh's last verdicts and the session events.
# A ready gate node of an open lane with no gate pane (lane.sh set --key gate_pane) gets a line in
# "attention" too, until the tick opened its gate tab (or said in a DO line why it could not).
# A node recorded running whose agent is blocked, gone or finished gets a line in "attention"; a
# running gate carries its heartbeat as "gate" and a "progress" line; an agent idle with work of its
# own in the background is working (background true). "goal" is one small summary (src/goals.sh).
# An open lane that went back to its implementer HERDR_GRAPH_STUCK_ROUNDS times (3), or is
# HERDR_GRAPH_STUCK_AGE seconds old (7200) without landing, has "stuck".
# A lane in its repository's merge queue (src/queue.sh) shows its place: "queue 2/5".
# A queued lane (state queued) has "start": its condition, the condition as words, its brief and a failed start.
# The panel's time view and stats read complete numbers counted here over the whole lane file, never
# over a bounded list: "stats_window" (local midnight and the hour, epoch seconds), each node's last
# 10 "runs" (newest first, for drawing) with "runs_total", "runs_hourly" (runs started in each of the
# last 12 hours), "answer_stats" (today's answers by author, withdrawn, the user's waits) and
# "entered_today" (the end states entered today, from the history).
# The panel's lane flow (map and time view) reads, also counted over the whole lane file: each run's
# number "n" and "cause"; each node's "role", "plan" mark and "loops" (per retry edge: the retries
# lane.sh retry recorded, a pending retry, a limit stop); "lane_file"; "flow" (the lane-state spans,
# the last 20 with their total, and the steps after the pull request: the pull request, the "post"
# lines lane.sh facts writes, the checks of its head commit with their times, its reviews and review
# threads from the facts cache, ready, queue, bump, merge, and a deploy slot that is null); "why"
# (src/state.sh why_text: the line engine.sh why prints) and "next_step" (src/state.sh next_step_of).
# shellcheck disable=SC2016,SC2154  # $repos is set by the caller

# One lane's entry of the view, from its lane file $l plus the repository's facts: its pull requests
# (its own and the ones it mentions, each once), the drift.sh caches, its gates and hook claims, and
# the record's merge check, branch head, user limits and closed flag.
VIEW_LANE_JQ='map(.l as $l | .cf as $cf | .mc as $mc | .bh as $bh | .ht as $ht | $l + {prs: (def k: .url | ascii_downcase | sub("^http:"; "https:");
    [($l.facts.mentioned // [])[] | select(.url != null)] as $men
    # a recorded PR of another repository is read as a mentioned one (engine.sh mentioned): its facts win
    | [$l.facts.pr // empty | select(.url != null) | (k) as $ok | select(any($men[]; k == $ok) | not)] as $own
    | ($men | reduce .[] as $p ([];
        ($p | k) as $pk | if any(.[]; k == $pk) or any($own[]; k == $pk) then . else . + [$p] end)) + $own), livecache: $v, busycache: $bg, gates: ($gt[$l.lane] // {}), claims: ($cl[$l.lane] // {}), mergecheck: $mc, branch_head: $bh, limits: $ht, root: $r, closed_file: ($cf == 1), lane_file: (.f // "")})'

# view_lane_facts FILE LANE-JSON: sets mc (merge.sh's last verdict, or null), bh (the branch head that
# verdict is about), ht (the decision classes that the user reserved, src/person.sh) and cf (1 for closed/)
# shellcheck disable=SC2034  # mc bh ht cf are read by the caller
view_lane_facts() {
    local f="$1" lj="$2" n b
    # merge.sh's last verdict on the lane, and the branch head to tell whether it is current
    mc=null bh=""
    n="${f##*/}"; n="${n%.yaml}"
    if [ "${f%/*}" = "$d" ] && [ -f "$d/merge/$n.json" ] && mc="$(jq -ce 'objects' "$d/merge/$n.json" 2>/dev/null)"; then
        b="$(jq -r '.branch // ""' <<<"$lj")"
        [ -z "$b" ] || bh="$(git -C "$r" rev-parse --verify -q "refs/heads/$b")"
    else mc=null; fi
    # the classes that the user reserved for this lane; only a lane with an open question reads them
    ht="[]"
    [ "${f%/*}" != "$d" ] || ! case "$lj" in *'"answer": null'* | *'"answer":null'*) true ;; *) false ;; esac ||
        ht="$(person_limits "$(lane_session "" "$(lane_fields "$lj"; printf '%s' "$LF_OWNER")")" "$r" "$n")"
    cf=0; [ "${f%/*}" = "$d" ] || cf=1
}

# view_files: the lane files view_build builds for folder $d: every open one, then the closed ones the
# closed-lane cache does not hold (VC_FRESH, view_cache_plan)
view_files() {
    local f
    for f in "$d"/*.yaml; do [ -f "$f" ] && printf '%s\n' "$f"; done
    [ -z "$VC_FRESH" ] || printf '%s' "$VC_FRESH"
}

# view_maps: the folder maps VIEW_LANE_JQ reads ($p prs, $v live, $bg busy, $gt gates, $cl claims) as one
# JSON object on stdout, for jq --slurpfile m: a map can pass the 128 KiB limit of one argument (a folder
# of many claim files did), and then jq does not start and the whole folder's view is lost
view_maps() { printf '{"p":%s,"v":%s,"bg":%s,"gt":%s,"cl":%s}\n' "$prs" "$live" "$bg" "$gates" "$claims"; }
VIEW_MAPS_JQ='$m[0] as {p: $p, v: $v, bg: $bg, gt: $gt, cl: $cl} | '

# view_records: one JSON record {cf, mc, bh, ht, l} per readable lane file of folder $d (repository
# $r) that view_files names, open ones first, for VIEW_LANE_JQ
view_records() {
    local f lj mc bh ht cf
    while IFS= read -r f; do
        [ -f "$f" ] || continue
        lj="$(read_json "$f" 2>/dev/null)" && [ -n "$lj" ] || continue
        view_lane_facts "$f" "$lj"
        printf '{"cf":%s,"f":%s,"mc":%s,"bh":"%s","ht":%s,"l":%s}\n' "$cf" "$(json_text "$f")" "${mc:-null}" "$bh" "${ht:-[]}" "$lj"
    done < <(view_files)
}

# view_lanes_one_by_one: the same entries as one JSON array, one jq per lane (a lane file jq cannot
# read in a stream)
view_lanes_one_by_one() {
    local f lj mc bh ht cf acc="[]"
    while IFS= read -r f; do
        [ -f "$f" ] || continue
        # a whole lane can be larger than one argument may be: it goes through a file
        lj="$(read_json "$f" 2>/dev/null)" && [ -n "$lj" ] || continue
        view_lane_facts "$f" "$lj"
        acc="$(jq -c --argjson cf "$cf" --argjson mc "$mc" --arg bh "$bh" --argjson ht "$ht" --slurpfile lf <(printf '%s' "$lj") --slurpfile m <(view_maps) --arg r "$r" \
            --arg f "$f" "$VIEW_MAPS_JQ"'. + ([{cf: $cf, f: $f, mc: $mc, bh: $bh, ht: $ht, l: $lf[0]}] | '"$VIEW_LANE_JQ"')' <<<"$acc")"
    done < <(view_files)
    printf '%s\n' "$acc"
}

# The closed-lane cache. A lane folder holds many closed lanes; each one's entry costs as much to build
# as an open one's, yet it changes only when the lane closes. view_build builds the open lanes and only
# the closed lanes the cache does not hold, and keeps the closed entries it built; engine.sh write_view
# adds the cached entries to view.json and view-panel.json (view_cache_assemble). So a tick, lane-scoped
# or full, costs about what its open lanes cost. Three files in the lane folder, written by view_cache_save:
#   view-closed.json        {lane file: its view.json entry, without orchestrators and closed_keep}
#   view-closed-slim.json   {lane file: its view-panel.json entry, without the same two}
#   view-closed.idx         one line per cached lane: lane file, key, active, day_start, hour_start, code,
#                           spaces
# key: the inode, mtime and size of the lane file and of its cost file (costs/<lane>.json); active: the
# newest time in its history (an epic line is no activity) and questions (epoch seconds); day_start and
# hour_start: the stats window it was built in; code: a checksum of the scripts that build an entry
# (VIEW_CODE_FILES). spaces: the workspaces it recorded
# (SPACES_JQ), for the sweep of open workspaces. An entry is used while its key and code
# hold, and its window is the current one or the lane is quiet in both windows (active before the first
# hour and the day of each): its counts of the window are then zero in both, and write_view gives it the
# current stats_window, orchestrators and closed_keep. Only a lane in closed/ with state closed and no
# node running, blocked or starting is cached; every other lane is built on each tick. Its decisions and
# action items are the ones of its last build: a closed lane gets them at its close.
# shellcheck disable=SC2034  # VC_* are read by view_build and view_files
VIEW_WINDOW_JQ='def offset_at: floor as $t | ($t | localtime | .[5] |= floor | mktime) - $t;
    def stats_win($clock): ($clock | localtime | .[5] |= floor) as $lt
        | ([$lt[0], $lt[1], $lt[2], 0, 0, 0, 0, 0] | mktime) as $g
        | ($g - ($clock | offset_at)) as $c1 | ($g - ($c1 | offset_at)) as $c2
        | ([$c1, $c2] | map(select(localtime | .[0:5] == ($lt[0:3] + [0, 0]) and (.[5] | floor) == 0))
           | if length > 0 then min else ([$c1, $c2] | max) end) as $midnight
        | {day_start: $midnight, hour_start: ($clock - ($lt[4] * 60 + $lt[5])), hours: 12};'

# SPACES_JQ: the workspaces a lane file recorded (its workspace and worktree entries, owned or released),
# each once: engine.sh closed_spaces reads them, and the cache index keeps them for a cached lane
SPACES_JQ='[(.owned // [])[] | select((.kind == "workspace" or .kind == "worktree") and (.status == "owned" or .status == "released")) | .workspace // ""] | unique | .[]'

# KEPT_JQ: the worktree entries of a closed lane's file that its close kept: not released, and the graph's own
# (no adopted lane, no adopted entry). engine.sh dispose-worktree goes through them, and the view counts them
# (kept_worktrees), so the panel offers only what that command acts on
KEPT_JQ='(if .adopted == true then [] else [(.owned // [])[] | select(.kind == "worktree" and (.path // "") != "" and (.adopted // false | not) and (.status | IN("owned", "transferred")))] end)'

# VIEW_CODE_FILES: the scripts in src/ whose code shapes a closed lane's entry. An update that changes
# none of them keeps the cache. When view_build comes to use a jq program or a function of another file
# for a closed lane, that file goes here (tests/section-viewcache.sh checks the jq programs)
VIEW_CODE_FILES="afk ci common done gatefile gatepolicy goals person queue startwhen state uiasks view askwords"

# view_cache_code: the checksum of the VIEW_CODE_FILES. It covers the rules by which engine.sh skips a
# cached lane too (MIGRATE_JQ in src/common.sh); engine.sh itself is not in it, so a rule a cached lane
# skips belongs in one of these files
view_cache_code() {
    local n files=()
    for n in $VIEW_CODE_FILES; do files+=("${BASH_SOURCE[0]%/*}/$n.sh"); done
    cat ${files[@]+"${files[@]}"} 2>/dev/null | cksum | tr ' ' .
}

# view_cache_drop DIR: the three cache files removed (a cache that cannot be read or kept)
view_cache_drop() { rm -f "$1/view-closed.json" "$1/view-closed-slim.json" "$1/view-closed.idx"; }

# view_cache_stats: "<key>\t<lane file>" for each closed lane file of folder $d; the key is the inode,
# mtime and size of the file, then "+" the same of its cost file when it has one. One stat for them all
view_cache_stats() {
    local files=()
    # the globs alone, no test per file (each is a stat, slow on a Windows drive under WSL): a
    # pattern that matched nothing stays as it is, and stat drops it with no line
    files=("$d"/closed/*.yaml "$d"/costs/*.json)
    case "${files[*]}" in "$d/closed/*.yaml $d/costs/*.json") return 0 ;; esac
    # GNU stat, else BSD stat (macOS); the folders reach awk through the environment (awk -v would
    # read their backslashes as escapes)
    { if stat -c %i "$d" >/dev/null 2>&1; then stat -c '%i.%Y.%s %n' ${files[@]+"${files[@]}"}
      else stat -f '%i.%m.%z %N' ${files[@]+"${files[@]}"}; fi; } 2>/dev/null | C="$d/costs/" L="$d/closed/" awk '
        { k = $1; p = substr($0, length($1) + 2) }
        index(p, ENVIRON["C"]) == 1 { n = substr(p, length(ENVIRON["C"]) + 1); sub(/\.json$/, "", n); cost[n] = k; next }
        index(p, ENVIRON["L"]) == 1 { n = substr(p, length(ENVIRON["L"]) + 1); sub(/\.yaml$/, "", n); key[n] = k; path[n] = p; order[++m] = n }
        END { for (i = 1; i <= m; i++) { n = order[i]; printf "%s%s\t%s\n", key[n], ((n in cost) ? "+" cost[n] : ""), path[n] } }'
}

# view_cache_plan: for folder $d, VC_FRESH (the closed lane files to build, one per line), VC_KEEP (the
# ones whose cached entry holds), VC_STATS (view_cache_stats) and VC_LANES ("|lane|lane|": the lanes
# built, open and fresh closed). With VC_ON 0 (no window, no code) every closed lane is fresh and the
# cache is dropped
view_cache_plan() {
    local f n out
    VC_FRESH="" VC_KEEP="" VC_STATS="" VC_LANES="|"
    for f in "$d"/*.yaml; do
        [ -f "$f" ] || continue
        n="${f##*/}"; VC_LANES="$VC_LANES${n%.yaml}|"
    done
    if [ "$VC_ON" -ne 1 ]; then
        view_cache_drop "$d"
        for f in "$d"/closed/*.yaml; do [ -f "$f" ] && VC_FRESH="$VC_FRESH$f"$'\n'; done
    else
        VC_STATS="$(view_cache_stats)"
        # K (its cached entry holds) or F (build it), from the index (view-closed.idx)
        out="$(printf '%s\n' "$VC_STATS" | IDX="$d/view-closed.idx" CODE="$VC_CODE" DAY="$VC_DAY" HOUR="$VC_HOUR" awk -F'\t' '
            BEGIN {
                day = ENVIRON["DAY"] + 0; hour = ENVIRON["HOUR"] + 0
                while ((getline line < ENVIRON["IDX"]) > 0) {
                    if (split(line, a, "\t") < 6) continue
                    k[a[1]] = a[2]; act[a[1]] = a[3] + 0; d0[a[1]] = a[4] + 0; h0[a[1]] = a[5] + 0; cd[a[1]] = a[6]
                }
            }
            NF >= 2 {
                p = $2; ok = (p in k) && k[p] == $1 && cd[p] == ENVIRON["CODE"]
                # another window: only a lane quiet in both (no history in their 12 hours, none in their day)
                if (ok && !(d0[p] == day && h0[p] == hour)) {
                    m = d0[p]
                    if (h0[p] - 39600 < m) m = h0[p] - 39600
                    if (day < m) m = day
                    if (hour - 39600 < m) m = hour - 39600
                    ok = act[p] < m
                }
                print (ok ? "K" : "F") "\t" p
            }')"
        VC_KEEP="$(printf '%s\n' "$out" | awk '/^K\t/ { print substr($0, 3) }')"
        VC_FRESH="$(printf '%s\n' "$out" | awk '/^F\t/ { print substr($0, 3) }')"
        [ -z "$VC_KEEP" ] || VC_KEEP="$VC_KEEP"$'\n'
        [ -z "$VC_FRESH" ] || VC_FRESH="$VC_FRESH"$'\n'
    fi
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        n="${f##*/}"; VC_LANES="$VC_LANES${n%.yaml}|"
    done <<<"$VC_FRESH"
    return 0
}

# view_cache_same DIR [spaces]: the closed lane files of DIR whose cached entry still holds for their
# file (its key and the engine code), one per line, after a first empty line (for a match with a newline
# on both sides). Each one is in closed/ with state closed and needs no migration, so the tick's migrate
# step and its closed-lane step skip it (engine.sh migrate_dir, closed_unsettled). With spaces: no first
# line, and each file followed by a tab and the workspaces it recorded, joined by commas (engine.sh
# closed_spaces)
view_cache_same() {
    local d="$1"
    [ -s "$d/view-closed.idx" ] || return 0
    [ "${2:-}" = spaces ] || printf '\n'
    view_cache_stats | IDX="$d/view-closed.idx" CODE="$(view_cache_code)" MODE="${2:-}" awk -F'\t' '
        BEGIN { while ((getline line < ENVIRON["IDX"]) > 0) if (split(line, a, "\t") >= 6) { k[a[1]] = a[2]; cd[a[1]] = a[6]; sp[a[1]] = a[7] } }
        NF >= 2 && ($2 in k) && k[$2] == $1 && cd[$2] == ENVIRON["CODE"] { if (ENVIRON["MODE"] == "spaces") print $2 "\t" sp[$2]; else print $2 }'
}

# view_cache_built LANE: 0 when view_build builds the lane this run (VC_LANES): only those need their
# gate heartbeats, hook claims and cost files read
view_cache_built() { case "$VC_LANES" in *"|$1|"*) return 0 ;; esac; return 1; }

# view_cache_save PLAN: folder .d's cache (PLAN: {d, keep, keys}, view_cache_plan) after a build: the
# kept entries and the closed entries just built in $view that may be cached. Writes nothing when
# nothing changed; the index goes last, so a cache cut short only builds a lane again
view_cache_save() {
    local plan="$1" d new t idxn keepn
    d="$(jq -r '.d' <<<"$plan")" || return 0
    new="$(jq -c --arg c "$d/closed/" --slurpfile pp <(printf "%s\n" "$plan") '$pp[0] as $p | map(select((.lane_file // "") | startswith($c))
        | select(.section == "closed" and $p.keys[.lane_file] != null and ._mig == false
            and all(.nodes[]?; (.status // "") | IN("running", "blocked", "starting") | not)))' <<<"$view" 2>/dev/null)" || new="[]"
    idxn="$(wc -l <"$d/view-closed.idx" 2>/dev/null | tr -d ' ')" keepn="$(jq -r '.keep | length' <<<"$plan")"
    [ "$new" != "[]" ] || [ "${idxn:-0}" != "$keepn" ] || return 0
    t="$(mktemp "$d/view-closed.json.XXXXXX")" || return 0
    if ! jq -c --slurpfile pp <(printf "%s\n" "$plan") --slurpfile n <(printf "%s\n" "$new") --slurpfile old <(cat "$d/view-closed.json" 2>/dev/null || echo "{}") -n '
        $pp[0] as $p | ($p.keep | map({key: ., value: true}) | from_entries) as $k
        | (($old[0] // {}) | objects | with_entries(select($k[.key]))) + ($n[0] | map({key: .lane_file, value: del(._active, ._mig, ._spaces, .orchestrators, .closed_keep)}) | from_entries)' >"$t" 2>/dev/null ||
        ! mv "$t" "$d/view-closed.json"; then
        rm -f "$t"; view_cache_drop "$d"; return 0
    fi
    t="$(mktemp "$d/view-closed-slim.json.XXXXXX")" || { view_cache_drop "$d"; return 0; }
    if ! jq -c --slurpfile pp <(printf "%s\n" "$plan") --slurpfile n <(printf "%s\n" "$new") --slurpfile old <(cat "$d/view-closed-slim.json" 2>/dev/null || echo "{}") -n '
        $pp[0] as $p | ($p.keep | map({key: ., value: true}) | from_entries) as $k
        | (($old[0] // {}) | objects | with_entries(select($k[.key])))
          + ($n[0] | map(del(._active, ._mig, ._spaces)) | '"$VIEW_SLIM_JQ"' | map({key: .lane_file, value: del(.orchestrators, .closed_keep)}) | from_entries)' >"$t" 2>/dev/null ||
        ! mv "$t" "$d/view-closed-slim.json"; then
        rm -f "$t"; view_cache_drop "$d"; return 0
    fi
    t="$(mktemp "$d/view-closed.idx.XXXXXX")" || { view_cache_drop "$d"; return 0; }
    if ! { [ "$keepn" -eq 0 ] || awk -F'\t' 'NR == FNR { k[$0] = 1; next } ($1 in k)' <(jq -r '.keep[]' <<<"$plan") "$d/view-closed.idx" 2>/dev/null
           jq -r --slurpfile pp <(printf "%s\n" "$plan") --arg day "$VC_DAY" --arg hour "$VC_HOUR" --arg code "$VC_CODE" \
               '$pp[0] as $p | .[] | [.lane_file, $p.keys[.lane_file], (._active // 0 | floor | tostring), $day, $hour, $code, ((._spaces // []) | map(select(. != "")) | join(","))] | join("\t")' <<<"$new"; } >"$t" ||
        ! mv "$t" "$d/view-closed.idx"; then
        rm -f "$t"; view_cache_drop "$d"
    fi
    return 0
}

# view_put NEW FILE: the text of NEW (a file in the temporary folder) to FILE, atomically. When FILE has
# that text already, nothing is written: only its time moves, which says that the view is current (the
# panel's "view" time and its choice of file, health.sh view_age_s)
view_put() {
    local t
    if cmp -s "$1" "$2"; then touch "$2"; return 0; fi
    t="$(mktemp "$2.XXXXXX")" || return 0
    if cat "$1" >"$t"; then mv "$t" "$2"; else rm -f "$t"; fi
}

# view_cache_assemble DIR full|slim: the built entries on stdin (view_build's $VIEW, then the
# "not migrated" entries) with the cached closed entries of DIR (VIEW_REPOS and VIEW_WIN from build) as
# view.json (full) or view-panel.json (slim).
# Mode lines: the full entries as the lines of VIEW_D_JQ (view_d_json makes view.json of them).
# Open entries first in their order, then the closed ones by lane file. A cache jq cannot read is
# dropped and the built entries are written alone
view_cache_assemble() {
    local d="$1" mode="$2" in c out
    in="$(cat)"
    c="$d/view-closed.json"; [ "$mode" != slim ] || c="$d/view-closed-slim.json"
    [ -f "$c" ] || c=/dev/null
    # shellcheck disable=SC2016
    out="$(printf '%s\n' "$in" | jq -crs --argjson vr "${VIEW_REPOS:-null}" --argjson w "${VIEW_WIN:-null}" --arg mode "$mode" --slurpfile c "$c" \
        '(.[0] + .[1:]) as $built
        | (if $mode == "slim" then $built | '"$VIEW_SLIM_JQ"' else $built end) as $b
        | (($vr.repos // []) | map({key: .root, value: .closed_keep}) | from_entries) as $k
        | ([$built[] | .lane_file // empty] | map({key: ., value: true}) | from_entries) as $fresh
        | [($c[0] // {}) | objects | to_entries[] | select($fresh[.key] | not) | .value
            + {closed_keep: ($k[.value.root] // {value: "all", from: "default"}), orchestrators: ($vr.orchestrators // [])}
            + (if $w != null then {stats_window: $w} else {} end)] as $cached
        | ($b | map(select(.section != "closed"))) + (($b | map(select(.section == "closed"))) + $cached | sort_by(.lane_file // ""))
        | if $mode == "lines" then ('"$VIEW_D_JQ"') else . end' 2>/dev/null)" && [ -n "$out" ] && {
        printf '%s\n' "$out"
        return 0
    }
    [ "$c" = /dev/null ] && return 1
    # a cache jq cannot read: dropped, so the next tick builds every closed lane again
    view_cache_drop "$d"
    printf '%s\n' "$in" | view_cache_assemble "$d" "$mode"
}

# The per-lane view files: a front end that reads at most 1 MiB a file (a Herdr
# app mod) reads one lane at a time, and only the lanes that changed. Beside view.json:
#   view.d/<file>.json   one lane's view.json entry, one line. <file> is the lane's name with each
#                        character outside A-Z a-z 0-9 . _ - made "_"; a name already taken (case
#                        ignored, "index" too) gets "~2", "~3", ... in view.json order
#   view.d/index.json    {view_version, seq, lanes: [{file, lane, lane_file, root, section, hash,
#                        size}]} in view.json order; hash is the file's cksum, size its bytes
#   view.seq             one number, raised each time index.json is written: one small file to watch
# The write rule: a lane file is written only when its text differs from the file there; the files of
# lanes that left the view are removed; index.json goes last, then view.seq. A tick with no change
# writes nothing. So retention follows view.json: a closed lane keeps its file while the closed-keep
# keeps it in the view (the closed-lane cache serves its entry). HERDR_GRAPH_VIEW_D=0 writes none.
# Costs: no jq over view.json of its own. view_cache_assemble (mode lines) gives the entries one per
# line with their file names, in the same jq that builds view.json; then one awk, one small jq, one
# cksum and one mv for the changed files.
# VIEW_D_JQ: on the view.json array, line 1 the index without hashes, then "<file>\t<entry>" per lane
VIEW_D_JQ='def vd_key: ascii_downcase;
    def vd_base: (.lane // "lane" | tostring | gsub("[^A-Za-z0-9._-]"; "_") | sub("^\\."; "_")) as $b | if $b == "" then "lane" else $b end;
    reduce .[] as $e ({seen: {index: true}, out: []};
        ($e | vd_base) as $b
        | .seen as $s
        | (if $s[$b | vd_key] | not then $b else first(range(2; infinite) as $n | "\($b)~\($n)" | select($s[vd_key] | not)) end) as $n
        | .seen[$n | vd_key] = true | .out += [{n: "\($n).json", e: $e}])
    | .out
    | ({lanes: map({file: .n, lane: (.e.lane // null), lane_file: (.e.lane_file // null), root: (.e.root // null), section: (.e.section // null)})} | tojson),
      (.[] | "\(.n)\t\(.e | tojson)")'

# view_d_on: 0 when the per-lane view files are written (HERDR_GRAPH_VIEW_D is not 0)
view_d_on() { [ "${HERDR_GRAPH_VIEW_D:-1}" != 0 ]; }

# view_d_json LINES-FILE: view.json's text from the lines of view_cache_assemble (mode lines): the
# same bytes jq -c gives for the array
view_d_json() { awk 'NR > 1 { sub(/^[^\t]*\t/, ""); printf "%s%s", (NR > 2 ? "," : "["), $0 } END { print (NR > 1 ? "]" : "[]") }' "$1"; }

# view_d_write DIR LINES-FILE: the per-lane view files of lane folder DIR (above), from the lines of
# view_cache_assemble (mode lines) that view.json was written from. One writer at a time: the tick
# and engine.sh merged (no tick lock) both write the view. The lock folder view.d/.lock holds the
# writer's pid; a dead holder's lock is taken over (src/lockid.sh lock_reap). After
# HERDR_GRAPH_VIEW_D_WAIT tenths of a second (50) of a live holder, this write is left out: the next
# write compares every lane file with its lines again, so it catches up
view_d_write() {
    local d="$1" lines="$2" vd="$1/view.d" tries=0 wait="${HERDR_GRAPH_VIEW_D_WAIT:-50}"
    view_d_on && [ -s "$lines" ] || return 0
    mkdir -p "$vd" 2>/dev/null || return 0
    case "$wait" in '' | *[!0-9]*) wait=50 ;; esac
    while ! lock_mkdir "$vd/.lock"; do
        lock_reap "$vd/.lock" && continue
        tries=$((tries + 1))
        [ "$tries" -lt "$wait" ] || return 0
        sleep 0.1
    done
    lock_pid_write "$vd/.lock"
    view_d_locked "$d" "$lines" "$vd"
    rm -rf "${vd:?}/.lock"
    return 0
}

# view_d_locked DIR LINES-FILE VIEW-D: view_d_write's work, under its lock: the seq, the files and the
# index read and written by one writer
view_d_locked() {
    local d="$1" lines="$2" vd="$3" w out name seq=0 ix t miss
    local paths=() rm_list=() f keep=$'\n'
    # a work folder an interrupted write left: under the lock, no other write is using one
    find "$vd" -maxdepth 1 -name '.w.*' -exec rm -rf {} + 2>/dev/null
    w="$(mktemp -d "$vd/.w.XXXXXX")" || return 0
    ix="$vd/index.json"; [ -f "$ix" ] || ix=/dev/null
    # each lane's file name, after W when its entry was written to the work folder (its text differs
    # from the file there, or there is none); line 1 (the index without hashes) goes to .skel
    out="$(VD="$vd" W="$w" awk -F'\t' '
        NR == 1 { s = ENVIRON["W"] "/.skel"; print > s; close(s); next }
        {
            n = $1; j = substr($0, length($1) + 2)
            f = ENVIRON["VD"] "/" n; cur = ""; more = 0
            r = (getline cur < f); if (r > 0 && (getline x < f) > 0) more = 1; close(f)
            if (r > 0 && !more && cur == j) { print n; next }
            o = ENVIRON["W"] "/" n; print j > o; close(o); print "W\t" n
        }' "$lines")" && [ -s "$w/.skel" ] || { rm -rf "${w:?}"; return 0; }
    while IFS= read -r name; do
        [ -n "$name" ] || continue
        case "$name" in W$'\t'*) name="${name#W?}"; paths+=("$w/$name") ;; esac
        keep="$keep$name"$'\n'
    done <<<"$out"
    # the hash and size of each file written: one cksum; an unchanged file keeps its hash in the index
    t=""
    # by bare names from inside the work folder: a lane folder path may hold a space, a file name never
    [ ${#paths[@]} -eq 0 ] || t="$(cd "$w" && cksum "${paths[@]##*/}" | awk '{ print $3 "\t" $1 "\t" $2 }')"
    if [ -f "$d/view.seq" ]; then read -r seq <"$d/view.seq" 2>/dev/null || seq=0; fi
    case "$seq" in '' | *[!0-9]*) seq=0 ;; esac
    # the index: written only when it changed (seq aside). A file the old index has no hash for (an
    # index lost or written by hand) is hashed, once, and the index built again
    for miss in 1 2; do
        out="$(printf '%s\n' "$t" | jq -cRn --slurpfile s "$w/.skel" --slurpfile o "$ix" --argjson seq "$((seq + 1))" '
            (([inputs | select(. != "") | split("\t") | {key: .[0], value: {hash: .[1], size: (.[2] | tonumber)}}] | from_entries)) as $h
            | ((($o[0] // {}).lanes // []) | map({key: .file, value: {hash, size}}) | from_entries) as $old
            | ($s[0].lanes | map(. + ($h[.file] // $old[.file] // {}))) as $l
            | if any($l[]; .hash == null) then {missing: [$l[] | select(.hash == null) | .file]}
              elif (($o[0] // {}) | del(.seq)) == {view_version: 1, lanes: $l} then empty
              else {view_version: 1, lanes: $l, seq: $seq} end' 2>/dev/null)" || { rm -rf "${w:?}"; return 0; }
        case "$out" in '{"missing":'*) ;; *) break ;; esac
        [ "$miss" = 1 ] || { rm -rf "${w:?}"; return 0; }
        t="$t"$'\n'"$(cd "$vd" && jq -r '.missing[]' <<<"$out" | tr '\n' '\0' | xargs -0 cksum | awk '{ print $3 "\t" $1 "\t" $2 }')"
    done
    # the changed files in, the files of lanes that left the view out, then the index, then view.seq
    [ ${#paths[@]} -eq 0 ] || mv -f ${paths[@]+"${paths[@]}"} "$vd"/ 2>/dev/null
    for f in "$vd"/*.json; do
        [ -f "$f" ] || continue
        case "$keep" in *$'\n'"${f##*/}"$'\n'*) continue ;; esac
        [ "${f##*/}" = index.json ] || rm_list+=("$f")
    done
    [ ${#rm_list[@]} -eq 0 ] || rm -f ${rm_list[@]+"${rm_list[@]}"}
    if [ -n "$out" ]; then
        printf '%s\n' "$out" >"$w/.index" && mv -f "$w/.index" "$vd/index.json"
        printf '%s\n' "$((seq + 1))" >"$w/.seq" && mv -f "$w/.seq" "$d/view.seq"
    fi
    rm -rf "${w:?}"
    return 0
}

# view_automerge: the auto-merge toggle (toggle_state automerge, by the lane owner's session) of each
# open lane with a pull request in the lane entries on stdin, as JSON members "root|lane":"on (lane)",
# each followed by a comma; the merge queue (src/queue.sh queue_json) reads the same map
view_automerge() {
    local root lane owner
    while IFS=$'\t' read -r root lane owner; do
        [ -n "$lane" ] || continue
        printf '%s:%s,' "$(json_text "$root|$lane")" "$(json_text "$(automerge_state "$(lane_session "" "${owner#=}")" "$root" "$lane")")"
    done < <(jq -r '.[] | select(.closed_file != true and (.state // "") != "closed") | ('"$PR_JQ"') as $u | select($u != "")
        | [.root, .lane, "=\(.owner // "")"] | @tsv' 2>/dev/null)
}

# view_ci_ignored: the open lanes with a pull request, of the lane entries on stdin, whose failed or running CI
# checks do not block their merge (src/ci.sh ci_ignored), as JSON members "root|lane":true, each followed by a comma
view_ci_ignored() {
    local root lane owner
    declare -F ci_ignored >/dev/null || return 0
    while IFS=$'\t' read -r root lane owner; do
        [ -n "$lane" ] && [ -n "$(ci_ignored "$(lane_session "" "${owner#=}")" "$root" "$lane")" ] || continue
        printf '%s:true,' "$(json_text "$root|$lane")"
    done < <(jq -r '.[] | select(.closed_file != true and ((.state // "") | IN("closed", "merged", "done") | not)) | ('"$PR_JQ"') as $u | select($u != "")
        | [.root, .lane, "=\(.owner // "")"] | @tsv' 2>/dev/null)
}

# view_finish: who finishes each open merged or done lane of the lane entries on stdin (finish_owner,
# by the lane owner's session), as JSON members "root|lane":{"by":"engine","why":"..."}, each followed
# by a comma; the panel's next move card hides the engine's
view_finish() {
    local rl root lane owner out
    rl="$(cat)"
    while IFS=$'\t' read -r root lane owner; do
        [ -n "$lane" ] || continue
        out="$(finish_owner "$(lane_session "" "${owner#=}")" "$root" "$lane" "$(jq -c --arg r "$root" --arg l "$lane" 'first(.[] | select(.root == $r and .lane == $l))' <<<"$rl")")"
        [ -n "$out" ] || continue
        printf '%s:{"by":%s,"why":%s},' "$(json_text "$root|$lane")" "$(json_text "${out%% *}")" "$(json_text "${out#* }")"
    done < <(jq -r '.[] | select(.closed_file != true and ((.state // "") | IN("merged", "done"))) | [.root, .lane, "=\(.owner // "")"] | @tsv' <<<"$rl" 2>/dev/null)
}

# view_decisions SESSION-FILE: its decide.sh records with a lane, as one JSON array (the panel's
# audit), the archived ones (decisions_archive) first; from the cache while the checksum of the
# file and its archive is the one the cache holds
view_decisions() {
    local f="$1" c k key="" out n="${1##*/}" a
    a="$(decisions_archive "$f")"
    c="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/view-cache/decisions-${n%.yaml}.json"
    k="$({ cat "$f" && { cat "$a" 2>/dev/null || :; }; } | cksum | tr ' ' .)" || k=""
    if [ -n "$k" ] && [ -f "$c" ]; then
        { read -r key && [ "$key" = "$k" ] && read -r out && printf '%s\n' "$out"; } <"$c" && return 0
    fi
    out="$(yq -o=json -I=0 '.decisions // []' "$f" 2>/dev/null | jq -c --slurpfile ar <(cat "$a" 2>/dev/null) '[($ar + .)[] | select(.lane != null) | {"id": .id, "at": (.at // ""), "tier": ((.tier // "") | tostring), "class": (.class // ""), "lane": .lane, "repo": (.repo // ""), "node": (.node // ""), "what": (.what // ""), "why": (.why // ""), "source": (.source // "")}]' 2>/dev/null)" || return 0
    printf '%s\n' "$out"
    [ -n "$k" ] && [ -n "$out" ] || return 0
    mkdir -p "${c%/*}" 2>/dev/null && printf '%s\n%s\n' "$k" "$out" >"$c.$$" 2>/dev/null && mv -f "$c.$$" "$c" 2>/dev/null
    rm -f "$c.$$" 2>/dev/null
    return 0
}

# names_back: a client that the user closes and resumes (Ctrl+C, then claude --resume ID) comes back in
# Herdr without its name, and the engine finds agents by name. Here each running, blocked or done node of
# an open lane whose agent has no live name gives its recorded name back to one unnamed live agent. The
# evidence, the best first; a worse one counts only when the better one finds nothing:
#   1. the recorded kind and session id (.agents, lane.sh record_agents). When Herdr shows no session id,
#      or the lane recorded none, the pane the lane owns with the recorded folder is enough; not for a
#      Claude Code agent whose id the lane knows (it reports its id at each start, so the next tick has it)
#   2. the tab the node recorded, in the workspace of the lane (and in its checkout, when Herdr shows it)
#   3. a folder in the checkout of the lane's workspace, never the repository's own checkout: any chat runs there
# 2 and 3 name an agent only when the lane recorded no session id for it, never one the engine released or
# whose tab it closed, never the pane of an orchestrator or one that another agent owns, and never when two
# lanes could take it. An agent whose session id another name recorded, an agent two names could take, a
# name two agents could take, and an agent that has a name are left alone.
# NAMES_NODES_JQ names_nodes: the nodes of a lane that may get a name back; .over: only 1 counts for it
NAMES_NODES_JQ='def names_nodes: . as $l | select(.closed_file | not) | (.nodes // {})[] | select((.agent // "") != "") | .agent as $name
    | (.tab_closed == true or $l.disposed != null or $l.state == "closed"
        or ([($l.owned // [])[] | select(.kind == "agent" and .name == $name) | .status] | length > 0 and all(.[]; . != "owned"))) as $over
    | select(.status == "running" or .status == "blocked" or (.status == "done" and ($over | not))) | . + {over: $over}; '
# stdin: the lanes; $al[0]: the agent list, $ws[0]: the workspace list, $orch: the panes of the sessions.
# One "pane<TAB>name<TAB>root<TAB>lane" line for each agent to name; root and lane are empty for evidence 1
NAMES_BACK_JQ="$NAMES_NODES_JQ"'def in_dir($d): (. // "") as $c | $d != "" and ($c == $d or ($c | startswith($d + "/")));
    ($al[0].result.agents) as $live
    | [.[] | (.agents // {}) | to_entries[] | {name: .key, session: (.value.session // "")} | select(.session != "")] as $known
    | [.[] | select(.closed_file | not) | (.owned // [])[] | select(.kind == "agent" and .status == "owned") | {name, pane}] as $owns
    | [.[] | . as $l | names_nodes | . as $n | .agent as $name
        | select(all($live[]; .name != $name))
        | ($l.agents[$name] // {}) as $r
        | ([($l.owned // [])[] | select(.kind == "agent" and .status == "owned" and .name == $name) | .pane // empty] | last // "") as $pane
        | (if ($r.kind // "") == "" then [] else [$live[] | select(.agent == $r.kind) | (.agent_session.value // "") as $s
            | select(if $s != "" and ($r.session // "") != "" then $s == $r.session
                else $pane != "" and .pane_id == $pane and (.cwd // "") == ($r.cwd // "")
                    and ($s != "" or ($r.session // "") == "" or $r.kind != "claude")
                    and all($known[]; .session != $s or .name == $name) end)] end) as $sure
        | (if ($sure | length) > 0 then {tier: 1, hits: $sure, ok: true}
           elif $n.over or ($l.workspace // "") == "" then empty
           else ([($ws[0].result.workspaces // [])[] | select(.workspace_id == $l.workspace)][0] // {}) as $w
             | ($w.worktree.checkout_path // $w.checkout_path // "" | rtrimstr("/")) as $co
             | [$live[] | select((.name // "") == "" and (.pane_id // "") != "") | .pane_id as $p | (.agent_session.value // "") as $s
                 | select(($r.kind // $n.kind // "") as $k | $k == "" or .agent == $k)
                 | select($s == "" or ($r.session // "") == "")
                 | select(all($known[]; .session != $s or .name == $name))
                 | select((IN($p; $orch[]) or any($owns[]; .pane == $p and .name != $name)) | not)] as $free
             | [$free[] | select(.tab_id == $n.tab and .workspace_id == $l.workspace and ($co == "" or (.cwd | in_dir($co))))] as $tab
             # a recorded session id that Herdr does not show yet: this agent may be the one, so no other name takes it
             | {ok: (($r.session // "") == "")} + (if ($n.tab // "") != "" and ($tab | length) > 0 then {tier: 2, hits: $tab}
                 else {tier: 3, hits: [$free[] | select($co != "" and $co != ($l.root // "") and $co != ($w.worktree.repo_root // "") and (.cwd | in_dir($co)))]} end) end)
        | select(.hits | length == 1) | {tier, ok, pane: .hits[0].pane_id, named: ((.hits[0].name // "") != ""), name: $name, root: ($l.root // ""), lane: ($l.lane // "")}
        | select((.named | not) and (.pane // "") != "")]
    | [group_by(.pane)[] | (map(.tier) | min) as $best | select($best == 1 or (map([.root, .lane]) | unique | length) == 1)
        | map(select(.tier == $best)) | select((map(.name) | unique | length) == 1 and all(.[]; .ok)) | .[0]]
    | group_by(.name)[] | (map(.tier) | min) as $best | map(select(.tier == $best)) | select(length == 1) | .[0]
    | [.pane, .name] + (if .tier == 1 then ["", ""] else [.root, .lane] end) | join("\u001f")'
names_back() { # agent list JSON, JSON array of the sessions' panes; the lanes on stdin -> 0 when an agent got its name back
    local pane name root lane ws rc=1
    ws="$(hx workspace list </dev/null 2>/dev/null)" && jq -e '.result | objects' >/dev/null 2>&1 <<<"$ws" || ws='{}'
    while IFS=$'\x1f' read -r pane name root lane; do
        if [ -z "$pane" ] || [ -z "$name" ] || ! hx agent rename "$pane" "$name" </dev/null >/dev/null 2>&1; then continue; fi
        rc=0
        # found by its place: its kind and session id are recorded now, for the next time and for its tokens (costs.sh)
        [ -z "$lane" ] || HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" agents --repo "$root" --lane "$lane" </dev/null >/dev/null 2>&1 || :
    done < <(jq -r --slurpfile al <(printf '%s' "$1") --slurpfile ws <(printf '%s' "$ws") --argjson orch "${2:-[]}" "$NAMES_BACK_JQ" 2>/dev/null)
    return "$rc"
}

# orch_names_back: an orchestrator whose name Herdr dropped (a restart, or a manual resume in a
# client without a SessionStart hook, such as agy) gets its session's orchestrator name back when
# an unnamed live agent sits in its recorded pane and no live agent already holds that name. When
# multiple sessions mention the same pane, panes/<pane>.orch (written by session.sh set --key pane)
# names the active session; without it, an ambiguous pane or an already-named agent is left alone.
ORCH_NAMES_BACK_JQ='($al[0].result.agents // []) as $live
    | (.panes // [])
    | group_by(.pane)
    | map((.[0].pane | gsub("[^A-Za-z0-9]"; "_")) as $pk
        | ($om[$pk] // "") as $os
        | if $os != "" then ([.[] | select(.session == $os)] | if length == 1 then .[0] else empty end)
          elif (map(.name) | unique | length) == 1 then .[0]
          else empty end)
    | group_by(.name) | map(select(length == 1) | .[0])
    | .[] | . as $s
    | select(all($live[]; .name != $s.name))
    | [$live[] | select(.pane_id == $s.pane and (.name // "") == "")]
    | select(length == 1) | .[0]
    | "\(.pane_id)\t\($s.name)"'
orch_names_back() { # agent list JSON, smap JSON -> 0 when an orchestrator got its name back
    local pane name rc=1 pdir omap='{}' f k v
    pdir="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/panes"
    for f in "$pdir"/*.orch; do
        [ -f "$f" ] || continue
        k="$(path_base "$f" .orch)"
        v="$(tr -d '\r\n' <"$f" 2>/dev/null)"
        [ -n "$v" ] && omap="$(jq -c --arg k "$k" --arg v "$v" '.[$k] = $v' <<<"$omap")"
    done
    while IFS=$'\t' read -r pane name; do
        [ -n "$pane" ] && [ -n "$name" ] && hx agent rename "$pane" "$name" </dev/null >/dev/null 2>&1 && rc=0
    done < <(jq -r --slurpfile al <(printf '%s' "$1") --argjson om "$omap" "$ORCH_NAMES_BACK_JQ" <<<"$2" 2>/dev/null)
    return "$rc"
}

# open_terminals_json: the steps of the user that wait or run (terminal.sh), as an array
open_terminals_json() {
    local f out=""
    f="$(state_root)/terminals.json"
    [ ! -e "$f" ] || out="$(jq -c '[.terminals[]? | select(.state | IN("waiting", "running")) | {id, repo, lane, node}]' "$f" 2>/dev/null)"
    printf '%s' "${out:-[]}"
}

# view_agents: sets a (the agent list), agents (its short form) and have_agents (1 when Herdr gave it)
# shellcheck disable=SC2034  # they are locals of view_build
view_agents() {
    agents="[]" have_agents=0
    a="$(agent_list_memo 2>/dev/null)" &&
        agents="$(printf '%s' "$a" | jq -ce '[.result.agents[] | {name: (.name // ""), status: (.agent_status // "unknown"), pane: (.pane_id // ""), seq: (.state_change_seq // null)}]' 2>/dev/null)" &&
        have_agents=1 || agents="[]"
}

view_build() {
    local names="" uia cards kv keeps orchs smap agents have_agents a stall stuck_rounds stuck_age lanes seen r d prs live bg gates g gf pid claims cj rl recs view manual places acts amap fmap imap gxs reviews l n p decs v2 costs="" mstat="" istat="" lcst="" mons mfails lf ff fo mt m out clock plan vc_plans="" files=() built=()
    # one clock for the stats window of every entry and of the closed-lane cache (view_cache_plan)
    clock="${HERDR_GRAPH_CLOCK:-$(date +%s)}"
    VC_ON=0 VC_CODE="$(view_cache_code)" VC_DAY="" VC_HOUR="" VIEW_WIN=""
    if out="$(jq -rn --argjson clock "$clock" "$VIEW_WINDOW_JQ"'stats_win($clock) | "\(.day_start)\t\(.hour_start)\t\(tojson)"' 2>/dev/null)" && [ -n "$out" ] && [ -n "$VC_CODE" ]; then
        IFS=$'\t' read -r VC_DAY VC_HOUR VIEW_WIN <<<"$out" && [ -n "$VIEW_WIN" ] && VC_ON=1
    fi
    agents="[]" have_agents=0
    ! herdr_bin || view_agents
    # the live orchestrators (the rule of panel-action.sh: an agent named graph or graph-N), by name,
    # each with the session whose file names it as its orchestrator (else its own name): the panel
    # sends a CLOSED request to one of them. afk: that session's AFK is on (the rule of src/afk.sh afk_json):
    # the panel's AFK card shows while one is
    orchs="[]"
    if [ "$have_agents" -eq 1 ]; then
        smap="$(for f in "$(session_dir)"/*.yaml; do
                [ -f "$f" ] || continue
                read_json "$f" 2>/dev/null | jq -c --arg s "$(path_base "$f" .yaml)" --arg now "$(now)" 'objects
                    | (.afk // {}) as $a | {names: (if (.orchestrator // "") != "" then {(.orchestrator): $s} else {} end),
                      panes: (if (.pane // "") != "" then [{pane: .pane, name: (if (.orchestrator // "") != "" then .orchestrator else $s end), session: $s}] else [] end),
                      afk: {($s): ($a.state == "on" and (($a.until // "") == "" or $now < $a.until))},
                      digest: {($s): ([(.decisions // [])[] | select(.class == "needs-person" and .seen != true)] | length)}}' 2>/dev/null
            done | jq -cs '{names: (map(.names) | add // {}), panes: (map(.panes) | add // []), afk: (map(.afk) | add // {}), digest: (map(.digest) | add // {})}' 2>/dev/null)" || smap=""
        [ -n "$smap" ] || smap='{"names":{},"panes":[],"afk":{},"digest":{}}'
        case "$agents" in *'"name":""'*)
            orch_names_back "$a" "$smap" && view_agents ;;
        esac
        orchs="$(printf '%s' "$a" | jq -c --argjson m "$smap" '[.result.agents[]? | select((.name // "") | test("^graph(-[0-9]+)?$"))
            | ($m.names[.name] // .name) as $s
            | {name, session: $s, status: (.agent_status // "unknown"), pane: (.pane_id // ""), tab: (.tab_id // ""), afk: ($m.afk[$s] // false), digest: ($m.digest[$s] // 0)}] | sort_by(.name)' 2>/dev/null)" || orchs="[]"
        [ -n "$orchs" ] || orchs="[]"
    fi

    stall="${HERDR_GRAPH_GATE_STALL:-10}"
    case "$stall" in '' | *[!0-9]*) stall=10 ;; esac
    stuck_rounds="${HERDR_GRAPH_STUCK_ROUNDS:-3}" stuck_age="${HERDR_GRAPH_STUCK_AGE:-7200}"
    case "$stuck_rounds" in '' | *[!0-9]*) stuck_rounds=3 ;; esac
    case "$stuck_age" in '' | *[!0-9]*) stuck_age=7200 ;; esac

    # one JSON object per lane, open or closed, each repository's lane folder read once
    lanes="[]" seen="" amap="" fmap="" imap="" gxs="" keeps="{}"
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        case "$seen" in *"|$d|"*) continue ;; esac
        seen="$seen|$d|"
        # the repository's closed-keep (src/afk.sh closedkeep_state): the panel's "keep N" hint
        kv="$(closedkeep_state "$r")"
        keeps="$(jq -c --arg r "$r" --arg v "${kv%%$'\t'*}" --arg f "${kv#*$'\t'}" '.[$r] = {value: $v, from: $f}' <<<"$keeps")"
        # the closed lanes to build, the ones the closed-lane cache holds (VC_FRESH, VC_KEEP), and the plan
        # view_cache_save keeps for the folder
        view_cache_plan
        if [ "$VC_ON" -eq 1 ]; then
            plan="$( { printf '%s\n' "$VC_STATS" | awk 'NF { print "S\t" $0 }'; printf '%s' "$VC_KEEP" | awk 'NF { print "K\t" $0 }'; } |
                jq -Rcn --arg d "$d" '[inputs | select(. != "") | split("\t")] | {d: $d, keep: [.[] | select(.[0] == "K") | .[1]],
                    keys: ([.[] | select(.[0] == "S") | {key: .[2], value: .[1]}] | from_entries)}' 2>/dev/null)" && vc_plans="$vc_plans$plan"$'\n'
        fi
        # the lanes built this run (VC_LANES): only their cost, gate and claim files are read. A glob
        # over every lane's files reads each lane's folder, slow on a Windows drive under WSL
        built=()
        while IFS= read -r n; do [ -z "$n" ] || built+=("$n"); done <<<"${VC_LANES//|/$'\n'}"
        # the cost caches of the lanes built (costs.sh), one jq for the folder
        files=()
        for n in ${built[@]+"${built[@]}"}; do
            [ ! -f "$d/costs/$n.json" ] || files+=("$d/costs/$n.json")
        done
        [ ${#files[@]} -eq 0 ] || costs="$costs$(jq -c --arg r "$r" '{root: $r, c: .}' ${files[@]+"${files[@]}"} 2>/dev/null)"$'\n'
        prs="{}"
        # what drift.sh last read from each finished agent's screen
        live="$(jq -c '.agents // {}' "$d/live.json" 2>/dev/null)" || live="{}"
        [ -n "$live" ] || live="{}"
        # drift.sh's verdicts on finished agents with background work
        bg="$(jq -c 'objects' "$d/busy.json" 2>/dev/null)" || bg="{}"
        [ -n "$bg" ] || bg="{}"
        # each gate run's heartbeat with its live facts (src/gatefile.sh), by lane and node
        # (one record per gate file, one jq for them all at the end)
        gates="{}" recs=""
        files=()
        for n in ${built[@]+"${built[@]}"}; do
            for g in "$d/gates/$n"/*.json; do [ ! -f "$g" ] || files+=("$g"); done
        done
        for g in ${files[@]+"${files[@]}"}; do
            gf="$(gate_facts "$g")" || continue
            # a log that went quiet: the CPU says whether the run still works (src/gatefile.sh);
            # only a live run can be one (gate_facts writes "alive":true for it)
            pid=""
            case "$gf" in *'"alive":true'*) pid="$(jq -r --argjson s "$((stall * 60))" 'select(.alive == true and (.quiet // 0) >= $s) | .pid' <<<"$gf")" ;; esac
            if [ -n "$pid" ] && gate_busy "$pid"; then gf="$(jq -c '.busy = true' <<<"$gf")"; fi
            recs="$recs{\"l\":$(json_text "$(path_dir_name "$g")"),\"n\":$(json_text "$(path_base "$g" .json)"),\"f\":$gf}"$'\n'
        done
        [ -z "$recs" ] || gates="$(printf '%s' "$recs" | jq -cn 'reduce inputs as $x ({}; .[$x.l][$x.n] = $x.f)')" || gates="{}"
        # what each running node's agent claimed through its hooks (scripts/hook.sh), by lane and node:
        # one jq for every claim file; a file jq cannot read, or one with more than one value, takes
        # the old way, one file at a time
        claims="{}"
        files=()
        for n in ${built[@]+"${built[@]}"}; do
            for g in "$d/claims/$n"/*.json; do [ ! -f "$g" ] || files+=("$g"); done
        done
        if [ ${#files[@]} -gt 0 ]; then
            claims="$(jq -cn 'reduce inputs as $c ({s: {}, c: {}}; input_filename as $fn
                | if .s[$fn] then error("two values in \($fn)") else .s[$fn] = true end
                | if ($c | type) == "object" then ($fn | split("/")) as $p | .c[$p[-2]][$p[-1] | sub("\\.json$"; "")] = $c else . end) | .c' \
                ${files[@]+"${files[@]}"} 2>/dev/null)" && [ -n "$claims" ] || {
                claims="{}"
                for g in ${files[@]+"${files[@]}"}; do
                    cj="$(jq -ce 'objects' "$g" 2>/dev/null)" || continue
                    claims="$(jq -c --arg l "$(path_dir_name "$g")" --arg n "$(path_base "$g" .json)" --argjson c "$cj" '.[$l][$n] = $c' <<<"$claims")"
                done
            }
        fi
        # the repository's lanes: one record per lane file (src/view.sh view_records), and one jq that
        # adds the repository's facts to them all; a jq per lane that re-read every lane before it
        # was quadratic in a folder of many closed lanes. A stream jq cannot read (a lane file of two
        # YAML documents) takes the old way, one lane at a time
        rl="$(view_records | jq -cs --slurpfile m <(view_maps) --arg r "$r" "$VIEW_MAPS_JQ$VIEW_LANE_JQ" 2>/dev/null)" &&
            [ -n "$rl" ] || rl="$(view_lanes_one_by_one)"
        case "$rl" in *'"starting"'*) rl="$(starts_live_json <<<"$rl")" ;; esac
        # each ingest lane's status file (ingest.sh, <lane folder>/ingest/<source>/<instance>/status.json), applied below
        if compgen -G "$d/ingest/*/*/status.json" >/dev/null; then
            istat="$istat$(jq -c --arg r "$r" 'objects | select((.lane // "") != "") | {root: $r, s: .}' "$d"/ingest/*/*/status.json 2>/dev/null)"$'\n'
        fi
        # each lane's lifecycle (lifecycle.sh, <lane folder>/lifecycle/<lane>.json): its .view, applied below
        if compgen -G "$d/lifecycle/*.json" >/dev/null; then
            for lf in "$d"/lifecycle/*.json; do
                lcst="$lcst$(jq -c --arg r "$r" --arg l "$(path_base "$lf" .json)" 'select(.view != null) | {root: $r, lane: $l, v: .view}' "$lf" 2>/dev/null)"$'\n'
            done
        fi
        # each monitor lane's status file (monitor.sh, <lane folder>/<monitor>-status.json), applied below
        # (only the lanes built: monitor.sh names the file after its monitor, the lane, and a closed
        # monitor's file can be megabytes)
        files=()
        for n in ${built[@]+"${built[@]}"}; do
            [ ! -f "$d/$n-status.json" ] || files+=("$d/$n-status.json")
        done
        if [ ${#files[@]} -gt 0 ]; then
            mstat="$mstat$(jq -c --arg r "$r" 'objects | select((.monitor // "") != "") | {root: $r, s: .}' ${files[@]+"${files[@]}"} 2>/dev/null)"$'\n'
        fi
        # a second line: the agent names of the nodes that may get one back (names_back)
        out="$(printf '%s\n%s\n' "$lanes" "${rl:-[]}" | jq -rcs "$NAMES_NODES_JQ"'add | ., ([.[] | names_nodes | .agent] | unique | join(" "))')"
        { IFS= read -r lanes; IFS= read -r names; } <<<"$out" || :
        # the auto-merge toggle of each open lane with a pull request (the why line, the merge step,
        # the merge queue), and the pull request facts the lane file does not keep (its opened
        # time, reviews and their total, review threads), by URL, from the repository's facts cache
        amap="$amap$(view_automerge <<<"${rl:-[]}")"
        fmap="$fmap$(view_finish <<<"${rl:-[]}")"
        imap="$imap$(view_ci_ignored <<<"${rl:-[]}")"
        [ ! -f "$d/gh-facts.json" ] || gxs="$gxs$(jq -c '[(.prs // {})[] | objects | select(.url != null)
            | {key: (.url | ascii_downcase), value: {createdAt, reviews, reviewsTotal, threads}}] | from_entries' "$d/gh-facts.json" 2>/dev/null)"$'\n'
    done < <(printf '%s\n' "$repos")
    # a resumed agent has no name: only when a node's agent has no live name and an agent without one is there
    case "$agents" in *'"name":""'*)
        for n in $names; do
            case "$agents" in *"\"name\":\"$n\""*) continue ;; esac
            names_back "$a" "$(jq -c '[(.panes // [])[].pane]' <<<"$smap")" <<<"$lanes" && view_agents
            break
        done ;;
    esac
    amap="{${amap%,}}" fmap="{${fmap%,}}" imap="{${imap%,}}"
    # each lane's place in its repository's merge queue (the next step and the queue badge)
    places="$(queue_json "" "" "$amap" <<<"$lanes")"

    # the open question events (src/events.sh) and the stuck limits (as engine.sh stuck_lim): overdue
    local qev qlim
    qev="$(cat "$(session_dir)"/*.events.json 2>/dev/null | jq -cs '[.[] | .open? // {} | .[] | select(.reason == "question" and .drift == true)
        | {repo, lane, node, run: (.run // ""), ref: (.ref // ""), stamp: (.stamp // ""), first_seen, acked: (.acked == true)}]' 2>/dev/null)" || qev='[]'
    qlim="$(jq -cn --arg e "${HERDR_GRAPH_STUCK:-}" '{planning: 3600, working: 3600, reviewing: 2700, monitoring: 3600}
        + ($e | split(",") | map(select(contains("=")) | split("=") | {(.[0]): (.[1] | tonumber)}) | add // {})
        | {planning, working, reviewing, monitoring}' 2>/dev/null)" || qlim=""
    [ -n "$qlim" ] || qlim='{}'
    # agents, amap and places go through a file: each can pass the 128 KiB limit of one argument
    view="$(jq -c --slurpfile vm <(printf '{"agents":%s,"amap":%s,"fmap":%s,"imap":%s,"places":%s,"hidden":%s,"terms":%s,"qev":%s,"qlim":%s}\n' "$agents" "$amap" "$fmap" "$imap" "${places:-[]}" "$(live_dismissed_json)" "$(open_terminals_json)" "${qev:-[]}" "$qlim") --argjson have "$have_agents" --argjson stall "$((stall * 60))" --argjson clock "$clock" --argjson stuck_rounds "$stuck_rounds" --argjson stuck_age "$stuck_age" \
        --slurpfile gx <(printf '{}\n%s' "$gxs") \
        '$vm[0] as {agents: $agents, amap: $amap, fmap: $fmap, imap: $imap, places: $places, hidden: $hidden, terms: $terms, qev: $qev, qlim: $qlim} | '"$STATE_JQ$CLOSED_AT_JQ$LSTATUS_JQ$LANE_TYPE_JQ$HUMAN_JQ$PERSON_JQ$GOAL_READ_JQ$GOAL_VIEW_JQ$TITLE_JQ${START_TEXT_JQ:-def start_text: .;}$DONE_JQ$WHY_JQ$VIEW_WINDOW_JQ$MIGRATE_JQ$ASK_WORDS_JQ"'
        def pad2: tostring | if length < 2 then "0" + . else . end;
        def dur: floor | if . < 60 then "\(.)s" elif . < 3600 then "\(. / 60 | floor)m \(. % 60 | pad2)s"
                 else "\(. / 3600 | floor)h \(. % 3600 / 60 | floor | pad2)m" end;
        # false for a live ask the user dismissed in the panel (src/uiasks.sh): this node, agent and generation only
        def ask_shown($l): ([$l.root, $l.lane, .node, (.agent // ""), ask_gen(.drift.ask // .drift.ref // ""; .run; .seq)] | join("\t")) as $k
            | any($hidden[]; . == $k) | not;
        # a node whose agent waits in its own pane (.blocks): the kind and the generation of that item
        def block_kind: if .drift.kind == "refused" then "refused" elif (.drift.source // "") == "permission-hook" then "permission" else "dialog" end;
        def block_gen: "\(block_kind):\(.run):\(if (.drift.stamp // "") != "" then .drift.stamp else .seq // "" end)";
        # true for such a node whose item the user dismissed: this node, agent and generation only
        def block_hidden($l): ((.drift.kind // "") | IN("refused", "blocked"))
            and (([$l.root, $l.lane, .node, (.agent // ""), block_gen] | join("\t")) as $k | any($hidden[]; . == $k));
        # an observation (a hook claim, a result file or a screen line) as the mismatch it means
        def drift_of:
            . as $o | (.kind // (if (.result // "") != "" then "result" else "none" end)) as $k
            | (if $k == "result" then {kind: (if .result | IN("blocked", "skipped") then "result-\(.result)" else .result end), ref: (.ref // "")} + (if (.ask // "") != "" then {ask: .ask} else {} end) + (if .result == "question" and ((.files // []) | length) > 0 then {files} else {} end)
               elif $k == "question" then {kind: "question", ref: (.ref // "")} + (if ((.files // []) | length) > 0 then {files} else {} end)
               elif $k == "failure" then {kind: "agent-failed", ref: (.ref // "")}
               elif $k == "busy" then null
               elif $k == "step" and .result != "pass" then
                   {kind: "step-\(.result)", ref: ([.name, .result, .ref] | map(select((. // "") != "")) | join(" ")), name: .name, result: .result, stepref: (.ref // "")}
               else {kind: "stopped"} end)
            | if . == null then null else . + {source: ($o.source // "screen"), at: ($o.seen_at // $o.at // "")} end;
        # the files of an ask (ask_words, src/askwords.sh, has its words): those the agent names, and its report
        def ask_files: (.files // []) as $f | (.ref // "") as $r
            | $f + (if ($r | test("^/\\S+$")) and (any($f[]; .path == $r) | not) then [{path: $r, kind: "file"}] else [] end);
        # an agent that asks with no words at all is no item of the user: the orchestrator writes its question
        def wordless: .drift.kind == "question" and (.drift | ask_words) == "";
        # an agent ended with a question, and the stuck limit of the lane state passed with no answer, no ack of the
        # orchestrator and no recorded question for it: it waits for the user now, whatever reason it names
        def overdue($l): . as $x | ($qlim[$l.state // "working"]) as $lim
            | [$qev[] | select(.repo == $l.root and .lane == $l.lane and .node == $x.node and .run == $x.run and .ref == ($x.drift.ref // ""))] as $e
            | (($x.drift.stamp // "" | tonumber? // fromdateiso8601?) // ([$e[].first_seen | numbers] | min) // ($x.drift.at // "" | fromdateiso8601?)) as $from
            | .drift.kind == "question" and $lim != null and $from != null and $clock - $from > $lim and ($l.paused // null) == null
              and (wordless | not) and (any($e[]; .acked and .stamp == ($x.drift.stamp // "")) | not)
              and (any(($l.questions // [])[]; .answer == null and .node == $x.node and ((.kind // "") | IN("close", "advice") | not)) | not)
              and (((.drift.ask // "") | startswith("NEED DATA:")) and any(($l.data_requests // [])[]; .node == $x.node) | not);
        # how often a lane went back to node $n (run again after it ended), and the last reason
        # its history gives: a failure, a review asking for changes, or the note of the new run
        def rounds($n):
            reduce ((.history // [])[] | sub("^\\S+ "; "")) as $h ({back: 0, ended: false, cause: ""};
                if ($h | test("^\($n) running( |$)")) then
                    if .ended then .back += 1 | .ended = false
                        | ([$h | capture(" - (?<t>.+)$").t][0]) as $note
                        | if $note != null then .cause = $note else . end
                    else . end
                else
                    (if ($h | test("^[^ :]+ (failed|done changes)( |$)|^[^ :]+ claim rejected: ")) then .cause = $h else . end)
                    | if ($h | test("^\($n) (done|failed)( |$)|^[^ :]+ (failed|asked for changes), retry \($n) ")) then .ended = true else . end
                end);
        # $nodes: the shown nodes of the lane; the time limit counts only while none of them works
        def stuck($l; $nodes):
            [ $l.graph | to_entries[] | (select((.value.agent // "") | IN("implementer", "fast-implementer")) | .key), (.value.retry.to // empty) ] | unique
            | [ .[] | . as $n | ($l | rounds($n)) as $r | {node: $n, back: ([$r.back, ($l.nodes[$n].retries // 0)] | max), cause: $r.cause} ]
            | (max_by(.back) // {node: "", back: 0, cause: ""}) as $worst
            # a reviewer that keeps sending the node back finds one instance per round: a full sweep ends it
            | ([$l.graph | to_entries[] | select((.value.agent // "") | IN("reviewer", "pr-reviewer"))
                | select((.value.retry.to // "") == $worst.node and $worst.node != "") | .key][0]) as $rev
            # the clock starts at the creation of the lane or its last move out of queued, whichever is later
            | ([($l.created // "" | fromdateiso8601?),
                (($l.history // [])[] | strings | select(test("^\\S+ state queued -> ")) | split(" ")[0] | fromdateiso8601?)] | max) as $made
            | (if $made == null then 0 else $clock - $made end) as $age
            # works: a live agent that is working, background work a screen showed, or a gate that runs
            # and is not stalled or lost
            | [$nodes[] | select(.status == "running" and (.live == "working" or .background
                or (.gate != null and (.gate.finished | not) and ((.drift.kind // "") | IN("gate-stalled", "gate-lost") | not))))] as $working
            | [$nodes[] | select(.status == "running" or .status == "blocked")
                | "\(.node)" + (if .agent != "" then " (\(.agent), \(if .live == "" then "not live" else .live end))" elif .gate != null then (if (.mode // "") == "command" then " (command)" else " (gate)" end) else "" end)] as $waits
            | if $worst.back < $stuck_rounds and ($age < $stuck_age or ($working | length) > 0) then ""
              else "stuck: \($worst.back) round\(if $worst.back == 1 then "" else "s" end)"
                   + (if $age >= $stuck_age then ", \($age | dur) in flight" else "" end)
                   + "; last cause: \(if $worst.cause == "" then "none recorded" else $worst.cause | .[0:160] end)"
                   + (if $worst.back < $stuck_rounds then "; waits on: \(if ($waits | length) == 0 then "no node runs" else $waits | join(", ") end)" else "" end)
                   + (if $rev == null or $worst.back < $stuck_rounds then "" else "; do: ask \($rev) for one full sweep (every instance of the class of each finding, and the classes found clean), then send \($worst.node) back to fix each class" end) end;
        # the stats window (the panel time view and stats): local midnight and the start of the hour, as
        # the engine'"'"'s clock gives them, so the panel and the engine count over the same boundaries
        # midnight takes the offset that held at midnight (a clock change during the day moves it):
        # the local date at 00:00 read as UTC, less the offset now, then less the offset at that
        # instant; the candidate that reads 00:00 today wins, else (no 00:00 that day) the later one
        # is the first instant of the day. The hour is the one the clock shows now: its 3600 s
        # buckets keep the offset of now, also in the 30 minutes after a change of 30 minutes.
        # (VIEW_WINDOW_JQ stats_win, which the closed-lane cache reads too)
        stats_win($clock) as $win
        | ($win.hour_start - 11 * 3600) as $h0
        | def epoch: (tostring | fromdateiso8601?) // null;
        ($agents | map({(.name): .}) | add // {}) as $live
        | ($gx | add) as $ghx
        | map(. as $l
          | ($l.graph | keys_unsorted) as $order
          # open questions with no reason that needs a person: the orchestrator decides them, they wait for nobody
          | [($l.questions // [])[] | select(.answer == null and ((.kind // "") | IN("close", "advice", "cleanup", "merged-early") | not)) | . as $q
              | select(($l | question_person($q; $l.limits)) == "")] as $afk
          | [$afk[].id] as $afkids
          | [$afk[].node // empty] as $afknodes
          # the run times of each node, from the history: the last "<node> running" line, and the end line after it
          # every status line of a node of the graph; a "running" line starts a run only when the node
          # was not running already (as lane.sh counts .runs): gate.sh start records running again for
          # the run the orchestrator recorded with its tab. A run that stopped has a status line that
          # says so: a settled question that returned its stopped node to waiting writes "<node>
          # waiting" (lane.sh settle_question). A question alone proves no stop (its agent may have
          # stayed live), so an older history without that line keeps one run
          | (reduce ([($l.history // [])[] | strings
                | capture("^(?<t>\\S+) (?<n>\\S+) (?<v>running|done|failed|skipped|waiting|blocked|starting)(?<x>( .*)?)$")?
                | select($l.graph[.n] != null)
                # r: the word after the status (a result); x: the rest of the line (a cause)
                | .x |= ltrimstr(" ") | .r = (.x | split(" ")[0] // null)][]) as $r ({last: {}, out: []};
                .out += [$r + {new: ($r.v == "running" and .last[$r.n] != "running")}] | .last[$r.n] = $r.v)
             | .out) as $runs
          # the runs started in each of the last 12 hours, over the whole history
          | ([$runs[] | select(.new) | (.t | epoch) | select(. != null and . >= $h0 and . < $win.hour_start + 3600)
              | ((. - $h0) / 3600 | floor)]) as $starts
          | [range(0; 12) as $i | [$starts[] | select(. == $i)] | length] as $hourly
          | [($l.history // [])[] | strings] as $hist
          # what a reader sees of the history: the repeated advice notes of an older release are one line
          | [($l.history // [])[] | select(repeats_advice | not)] as $shown_history
          # the history lines of the retry edges, in order: a retry lane.sh retry recorded, a limit
          # stop, and the result lines of a node (the loops of the nodes, below)
          | [$hist[] | (capture("^(?<t>\\S+) (?<src>\\S+) (failed|asked for changes), retry (?<to>\\S+) [0-9]+(/[0-9]+)?$")? | . + {ev: "retry"})
                // (capture("^(?<t>\\S+) (?<src>\\S+) failed, retry limit (?<max>[0-9]+) reached for (?<to>\\S+)$")? | . + {ev: "limit"})
                // (capture("^(?<t>\\S+) (?<src>\\S+) (?<r>failed|done changes|done|running)( |$)")? | . + {ev: "result"})] as $edgeev
          | [ $order[] as $n | $l.nodes[$n] as $s | $l.graph[$n] as $g
              | (reduce ($runs[] | select(.n == $n)) as $r ({s: null, e: null};
                    if $r.new then {s: $r.t, e: null} elif ($r.v | IN("done", "failed", "skipped")) then .e = $r.t else . end)) as $times
              # every run of the node: its first "<node> running" line and the end line after it; a run a
              # new one replaced, or reset to waiting or starting, with no end line is "unknown". Each run
              # has its number n in the whole history and its cause: the rest of a failed end line (the
              # failure ref), or of a "done changes" line (the note of the review), at most 160 characters
              | (reduce ($runs[] | select(.n == $n)) as $r ([];
                    (length > 0 and .[-1].e == null and .[-1].result == "running") as $open
                    | if $r.new then (if $open then .[-1].result = "unknown" else . end) + [{s: $r.t, e: null, result: "running", cause: ""}]
                      elif ($r.v | IN("running", "blocked")) or ($open | not) then .
                      elif ($r.v | IN("waiting", "starting")) then .[-1].result = "unknown"
                      else .[-1].e = $r.t
                          | .[-1].result = (if $r.v != "done" then $r.v elif ($r.r // "") | IN("pass", "fail", "changes") then $r.r else "done" end)
                          | .[-1].cause = (if $r.v == "failed" then $r.x
                                           elif $r.v == "done" and $r.r == "changes" then ($r.x | ltrimstr("changes") | ltrimstr(" "))
                                           else "" end | .[0:160]) end)
                 | if length > 0 and .[-1].result == "running" and (($s.status // "") | IN("running", "blocked", "starting") | not)
                   then .[-1].result = "unknown" else . end
                 | to_entries | map({n: (.key + 1)} + .value)) as $allruns
              # the loop of the retry edge of this node: only the retries lane.sh retry recorded
              # ("<node> failed|asked for changes, retry <to> <k>[/<max>]"), never a result line or a
              # limit stop; pending: a result that asks for the retry, none recorded after it; stopped:
              # the last limit stop after the last retry, while its retry-limit question is open
              | (if ($g.retry.to // null) == null then [] else
                    $g.retry.to as $to | ($g.retry.on // "") as $on
                    | (reduce ($edgeev[] | select(.src == $n and (.ev == "result" or .to == $to))) as $e ({taken: 0, last_at: null, pend: false, stop: null};
                          if $e.ev == "retry" then .taken += 1 | .last_at = $e.t | .pend = false | .stop = null
                          elif $e.ev == "limit" then .pend = false | .stop = {at: $e.t, max: ($e.max | tonumber)}
                          elif ($e.r == "failed" and ($on | IN("", "fail"))) or ($e.r == "done changes" and ($on | IN("", "changes"))) then .pend = true
                          else .pend = false end)) as $lp
                    | [{to: $to, on: $on, taken: $lp.taken, last_at: $lp.last_at,
                        pending: ($lp.pend and (($s.status // "") == "failed" or (($s.status // "") == "done" and ($s.result // "") == "changes"))),
                        stopped: (if $lp.stop != null and any(($l.questions // [])[]; .answer == null and .kind == "retry-limit" and (.node // "") == $n)
                                  then $lp.stop else null end)}] end) as $loops
              | ($s.agent // "") as $ag | $live[$ag] as $a | ($l.livecache[$ag] // null) as $c
              # a gate run started by gate.sh (a gate node, or a command step that gate.sh runs the same
              # way): its heartbeat, while the node is recorded running
              | (if (($g.gate // "") != "" or ($g.run // "") == "command") and $s.status == "running" then ($l.gates[$n] // null) else null end) as $gt
              | (if $s.agent and ($a.status // "") == "blocked" then "blocked"
                 elif IN($n; $afknodes[]) then "running"
                 # its agent exists and has no brief yet: a stopped start that goes on (engine.sh start_node)
                 elif $s.status == "waiting" and ($s.start.agent // "") != "" then "starting" else $s.status end) as $st
              # a hook claim counts only for the run it was made in
              | (($l.claims[$n] // null) | if . != null and ($s.run // "") != "" and (.run // "") == $s.run then . else null end) as $cl
              # what drift.sh read, while the agent is still in the state it was read in
              | (if $c != null and $c.status == ($a.status // "") and $c.seq == ($a.seq // null) and ($c.run // "") == ($s.run // "") then $c else null end) as $read
              # a gate whose log says it waits for a lock (rpg tools) is waiting, not stalled
              | ($gt != null and (($gt.last // "") | test("shared target: waiting for "))) as $locked
              # a running node whose agent is out of step with the lane file
              | (if $gt != null then
                     (if $gt.finished then (if ($gt.recorded // false) then null else {kind: "gate-unrecorded", ref: "EXIT=\($gt.exit)"} end)
                      elif $gt.alive == false then {kind: "gate-lost", ref: "\($gt.pid)"}
                      elif ($gt.quiet // 0) >= $stall and ($gt.busy != true) and ($locked | not) then {kind: "gate-stalled", ref: "\($gt.quiet | dur) (last: \($gt.last))"}
                      else null end)
                 elif $s.status != "running" or $ag == "" or $have != 1 then null
                 # the agent reported its result itself (report.sh): it counts at once, also while it works
                 elif ($cl.source // "") == "report" and ($cl.kind // "") == "result" then ($cl | drift_of)
                 # a list with no agent at all is no evidence that this one is gone: the orchestrator, who
                 # would read that event, is an agent too
                 elif $a == null then (if ($cl.kind // "") == "result" then ($cl | drift_of) elif ($live | length) == 0 then null else {kind: "gone"} end)
                 elif $a.status == "blocked" then
                     (if ($cl.kind // "") == "question" then ($cl | drift_of)
                      elif ($cl.kind // "") == "permission" then {kind: "blocked", ref: ($cl.ref // ""), action: ($cl.action // $cl.ref // ""), source: $cl.source}
                      else {kind: "blocked"} end)
                 elif ($a.status == "idle" or $a.status == "done") then
                     (if $cl != null and (($cl.kind // "") | IN("none", "permission") | not) then ($cl | drift_of)
                      elif $read != null then ($read | drift_of)
                      elif $cl != null then ($cl + {kind: "none"} | drift_of)
                      else null end)
                 else null end) as $found
              # when its evidence was written (a result file, a hook claim) or the gate run: "" for a screen
              | (if $found == null then "" elif $gt != null then ($gt.run // "" | tostring)
                 elif $found.source == "result-file" then ($read.stamp // "")
                 elif (($found.source // "") | endswith("-hook") or . == "report") then ($cl.at // "")
                 else "" end) as $stamp
              | ([($s.rejected // [])[].ref]) as $rejected
              # a question already answered after this evidence was written is not asked again
              | (if ($found.kind // "") != "question" or $stamp == "" then false
                 else (($stamp | tonumber?) // ($stamp | fromdateiso8601?) // null) as $asked_at
                   | $asked_at != null and any(($l.questions // [])[]; .answer != null and .node == $n
                         and ((($found.ref // "") != "" and (.text | contains($found.ref))) or (($found.ask // "") != "" and (.text | contains($found.ask))))
                         and ((.answered_at // "" | fromdateiso8601?) // 0) >= $asked_at)
                 end) as $answered
              | (if $found == null or $answered then null
                 elif ($found.ref // "") != "" and ($rejected | index($found.ref)) != null then null
                 else $found + {stamp: $stamp} + (if ($rejected | length) > 0 then {rejected: ($rejected | length)} else {} end) end) as $said
              # finished while work of its own runs in the background (drift.sh judge_busy): a RESULT line
              # (pass, fail, changes) is said all the same, so it is recorded; a stopped is not yet
              | (($a.status // "") | IN("idle", "done")) as $settled
              # an action that the check of the client refused in the turn that ended (hook.sh denied, a file of its
              # own beside the claim): the agent waits for the user, so its stop is "refused". A new turn ends it
              | (($l.claims["\($n).refused"] // null) | if . != null and ($s.run // "") != "" and .run == $s.run then . else null end) as $rfs
              # a turn that reported a step (a check of a monitor) is no such stop
              | (if $rfs.open == true and ((if $cl != null then $cl.kind else $read.kind end) // "") != "step" then $rfs else null end) as $rf
              # the user answered after a refusal, and Herdr does not show the agent at work yet (60 s at most):
              # not a stop, else a nudge would land on the words of the user
              | ($rfs != null and $rfs.open != true and $cl == null
                 and ($clock - (($rfs.over_at // "" | fromdateiso8601?) // 0)) < 60) as $resumed
              | (if ($said.kind // "" | IN("pass", "fail", "changes", "result-blocked", "result-skipped", "stopped")) and $settled
                 then "\($ag)|\($a.seq)|\($s.run // "")|\($said.ref // "")" else "" end) as $bgkey
              | (if $bgkey == "" then null else $l.busycache[$bgkey] end) as $verdict
              # the step of the user that this node waits for (terminal.sh): its agent did not stop
              | ([$terms[] | select(.repo == $l.root and .lane == $l.lane and .node == $n) | .id][0]) as $term
              # a "stopped" nobody judged yet is not said either: its screen may show a background shell
              | (if $term != null and ($said.kind // "") == "stopped" then null
                 elif $bgkey != "" and $said.kind == "stopped" and (($verdict.busy // false) or $verdict == null)
                 then null
                 elif ($said.kind // "") == "stopped" and $resumed then null
                 elif ($said.kind // "") == "stopped" and $rf != null then
                     {kind: "refused", ref: ($rf.action // ""), reason: ($rf.reason // ""), judged: ($rf.judged != false), count: ($rf.count // 1), source: $rf.source, at: $rf.at, stamp: "\($rf.at)#\($rf.total // 1)"}
                 # a monitor lane between checks: its agent waits, it did not stop (watching)
                 elif ($said.kind // "") == "stopped" and ($l.pattern // "") == "monitor" then null else $said end) as $drift
              # seen: a screen did show the work (a failed read alone holds, but claims nothing); a RESULT
              # line that is said wins: the node finished
              | ($s.status == "running" and $settled and $drift == null and (($cl.kind // "") == "busy"
                 or (($verdict.busy // false) and ($verdict.seen // false)))) as $background
              | (($s.steps // []) | last) as $step
              | {node: $n, status: $st, result: ($s.result // ""), retries: ($s.retries // 0),
                 needs: ($g.needs // []), when: ($g.when // ""), retry: ($g.retry // null),
                 agent: $ag, live: ($a.status // ""), seq: ($a.seq // null), drift: $drift, bgkey: $bgkey, background: $background,
                 run: ($s.run // ""), rev: ($s.rev // 0), output: ($s.output // ""), claim: $cl, terminal: $term,
                 max: ([$l.graph[] | select(.retry.to == $n) | .retry.max] | if any(. == null) then 0 else (max // 0) end),
                 # a gate that runs points at its own run'"'"'s log, never at the last finished run'"'"'s
                 human: ($g.human // null), ref: (if $gt != null and ($gt.finished | not) and ($gt.log // "") != "" then $gt.log else ($s.ref // "") end), summary: ($s.summary // ""), gate: $gt,
                 # since when its start runs (the claim of engine.sh start_launch), else null
                 starting_at: (if $s.status == "starting" then $s.claim.at // null else null end),
                 started_at: $times.s, ended_at: (if ($s.status // "") | IN("done", "failed", "skipped") then $times.e else null end),
                 # the last 10 runs, newest first, for the time view bars only; runs_total counts every run
                 runs: ($allruns | reverse | .[0:10]), runs_total: ($allruns | length), loops: $loops,
                 # the graph role (an agent role, gate, human or "step <mode>") and the plan mark (src/state.sh isplan)
                 role: (if ($g.agent // "") != "" then $g.agent elif ($g.gate // "") != "" then "gate" elif ($g.human // null) != null then "human"
                        elif ($g.run // "") != "" then "step \($g.run)" else "" end),
                 # the run mode of a step node (agent, command, wait, user; references/steps.md), else null
                 mode: ($g.run // null),
                 plan: ($l | isplan($n)),
                 progress: (if $gt != null and ($gt.finished | not) then
                                "running \($gt.elapsed | dur) · \($gt.ok) ok · \($gt.fail) FAIL"
                                + (if ($gt.last // "") != "" then " · last: \($gt.last)" else "" end)
                                + (if $locked then " · waiting for a lock" else "" end)
                                + (if $gt.busy == true then " · quiet \($gt.quiet | dur), using the CPU" else "" end)
                            elif $background then "working: background shell"
                            elif $s.status == "starting" and $s.claim != null then "its start runs; waits for its brief"
                            elif $st == "starting" then "waits for its brief"
                            elif $s.status == "running" and ($l.pattern // "") == "monitor" and ($g.agent // "") == "monitor" then
                                "watching: \($l.inputs.targets // "")"
                            elif $s.status == "running" and $step != null then
                                "step \($step.name) \($step.result)" + (if ($step.ref // "") != "" then " \($step.ref)" else "" end)
                            else "" end)} ] as $nodes
          # the close question and the retry-clock advice are not shown as the question of the lane
          | [($l.questions // [])[] | select(.answer == null and ((.kind // "") | IN("close", "advice")))] as $quiet
          # a recorded question shows its first line: the lines after it are its detail (TL;DR first)
          # ("" | split gives [], so an empty question stays "", never null)
          | (if ($afk | length) == 0 and ($quiet | length) == 0 and (($l.questions // []) | length) == 0 then (($l.question // "") | split("\n")[0]) // ""
             else [($l.questions // [])[] | select(.answer == null and (IN(.id; $afkids[]) | not) and ((.kind // "") | IN("close", "advice") | not)) | (.text // "" | tostring | split("\n")[0] // "")] | join(" | ") end) as $q
          # a NEED DATA ask with a recorded data request is no live ask: the request (and its question) holds it
          | [$nodes[] | select(.drift.kind == "question" and ((.drift.ask // "" | startswith("NEED DATA:")) and (.node as $dn | any(($l.data_requests // [])[]; .node == $dn)) | not) and ask_shown($l) and (wordless | not)) | "\(.node) (\(.agent)) asks: \(.drift | ask_words)"] as $asks
          # the lane'"'"'s own merged pull request (src/merged.sh)
          # the lane'"'"'s own pull request, as engine.sh last verified it (E.1): merged is final
          | (if (($l.facts.pr.state // "") == "MERGED") then $l.facts.pr else null end) as $own
          | ([$nodes[] | select(.status != "done" and .status != "skipped") | .node]) as $unfinished
          | $own as $merged
          | ($merged != null) as $is_merged
          | ([$nodes[] | select((.drift.kind != "question" or ask_shown($l)) and (block_hidden($l) | not)) | .node as $n | .agent as $ag | .drift | select(. != null) |
               if .kind == "question" and ask_words == "" then "\($n): \($ag) asks, and the orchestrator writes its question in words"
               elif .kind == "question" then (if $q != "" then "\($n) (\($ag)) asks: \(ask_words)" else empty end)
               elif .kind == "pass" or .kind == "fail" or .kind == "changes" then "\($n) finished: \(.kind) \(.ref) (\($ag)); check and record"
               elif .kind == "refused" then "\($n): \($ag): an action was refused (\(.ref)); the engine tells it to leave that out"
               elif .kind == "blocked" then "\($n): \($ag) is blocked, " + (if (.ref // "") != "" then "waiting for approval (\(.ref))" else "waiting for an answer on its screen" end)
               elif .kind == "agent-failed" then "\($n): \($ag) failed: \(.ref)"
               elif (.kind | startswith("step-")) then "\($n): step \(.ref) (\($ag))"
               elif .kind == "gone" then "\($n): agent \($ag) is gone"
               elif .kind == "gate-unrecorded" then "\($n) finished \(.ref) but was never recorded: gate.sh --collect"
               elif .kind == "gate-lost" then "\($n): gate process \(.ref) is gone without an EXIT line"
               elif .kind == "gate-stalled" then "\($n): no gate output for \(.ref)"
               else "\($n): \($ag) stopped without a RESULT line" end]
             ) as $real
          # the agents that wait for the user in their own pane: a refused action, an open permission prompt, or
          # another open dialog. A dialog whose node has an open question is that question
          | [if $l.closed_file or ($l.state // "") == "closed" then empty else $nodes[] end
             | select(((.drift.kind // "") | IN("refused", "blocked")) and (block_hidden($l) | not)) | . as $x
             | block_kind as $k
             | select($k != "dialog" or (any(($l.questions // [])[]; .answer == null and .node == $x.node and waits_for_user($afkids)) | not))
             | {node, agent, kind: $k, action: (if $k == "refused" then .drift.ref else .drift.action // "" end), reason: (.drift.reason // ""),
                judged: (.drift.judged != false), at: (if $k == "dialog" then "" else .drift.at // .claim.at // "" end), count: (.drift.count // 1),
                gen: block_gen}] as $blocks
          # merged with every node done, but an extra done criterion is unmet: not done yet
          | (($l | lstatus) == "open" and $merged != null and ($unfinished | length) == 0
              and any(($l.done_extra // [])[]; .met != true and .superseded == null)) as $held
          # the same, as the event for its owner says it: the open criteria ("" when not held). Also
          # after an answered early merge, which keeps $held false
          | (if ($l | lstatus) == "open" and $own != null and ($unfinished | length) == 0
             then [($l.done_extra // [])[] | select(.met != true and .superseded == null) | .text] | join("; ") else "" end) as $held_for
          | (($l | lstatus) == "done" or (($l | lstatus) == "open" and $merged != null and ($unfinished | length) == 0 and ($held | not))) as $finished
          # DONE only once the agent is disposed of: recorded (dispose.sh), or none of the lane is live
          | ([$l.nodes[]?.agent // empty | select(. != "")]) as $mine
          | (($l.adopted // false) or ($l.disposed // null) != null or ($mine | length) == 0 or ($have == 1 and all($mine[]; $live[.] == null))) as $disposed
          | (if $held_for != "" then ["PR #\($own.number) merged, follow-up: \($held_for)"]
             elif $merged == null then []
             elif ($l.state // "") == "merged" then ["PR #\($merged.number) merged; the engine releases its agents, then the lane is done"]
             else [] end
             # an open after-merge criterion in a state the line above does not cover (done, re-opened work)
             + (if $held_for == "" and (($l.state // "") | IN("merged", "closed", "") | not) and (($l.settled // null) != null or ($l.state // "") == "done")
                then [$l | after_merge_open[] | "planned after the merge: \(.text)"] else [] end)) as $merge_att
          # a queued or paused lane runs nothing by design, and a landable or merged lane, or one with every
          # node finished, has nothing left to run: never stuck
          | (if ($l | lstatus) == "open" and ($is_merged | not) and ($finished | not) and (($l.pattern // "") | IN("monitor", "ingest") | not)
                and (($l.state // "") | IN("queued", "paused", "landable", "merged", "done", "closed") | not) and ($l.paused // null) == null
                and any($l.nodes[]?; (.status // "waiting") | IN("done", "skipped") | not)
             then stuck($l; $nodes) else "" end) as $stuck
          # a ready gate with no gate pane: the tick opens its tab, and says in a DO line when it cannot
          | (if ($l | lstatus) != "open" or ($l.paused // null) != null or $q != "" or ($l.gate_pane // "") != ""
                or any($l.nodes[]; .status == "failed" or (.status == "done" and .result == "changes")) then []
             else [ $order[] as $n | $l.graph[$n] as $g
                    | select(($g.gate // "") != "" and $l.nodes[$n].status == "waiting")
                    | select(all(($g.needs // [])[]; $l.nodes[.].status == "done"))
                    | select(($g.when // null) as $w | $w == null or all(($g.needs // [])[]; $l.nodes[.].result == $w))
                    | "gate \($n) ready but not started: the next engine.sh tick opens its gate tab; when it cannot (its DO line says why), open one (lane.sh set --key gate_pane --value PANE)" ] end) as $gate_att
          | (if ($l | lstatus) == "open" and ($is_merged | not) and ($l | conflicting)
             then ["PR #\($l.facts.pr.number) conflicts with \($l.facts.pr.baseRefName // "main"): merge origin/\($l.facts.pr.baseRefName // "main") into the lane branch, push"] else [] end) as $conflict_att
          | [ $order[] as $n | select(($l | lstatus) == "open" and ($l.state // "") == "landable" and (($l.graph[$n].gate // null) | type) == "string"
                and (($l.graph[$n].gate | gsub("^\\s+|\\s+$"; "")) | IN("true", ":")) and (($l.nodes[$n].status // "") != "skipped"))
              | "\($n): gate true runs no check; the lane can land with no local check (pass a real gate: lane.sh set --key gate)" ] as $true_att
          # a gate the engine skipped while the gates setting is off (session.sh setting gates)
          | [ $order[] as $n | select(($l | lstatus) == "open" and ($l.nodes[$n].status // "") == "skipped" and ($l.nodes[$n].by // "") == "setting")
              | "\($n): \(if ($l.graph[$n].gate // "") != "" then "gate " else "" end)skipped (\($l.nodes[$n].words // "gates off"))" ] as $gates_att
          # a gate that runs on an older head than the pull request head (engine.sh gate_stale marks it)
          | [ $order[] as $n | ($l.gates[$n] // null) as $gt
              | select(($l | lstatus) == "open" and $gt != null and ($gt.finished | not) and ($gt.stale // "") != "" and ($l.nodes[$n].status // "") == "running")
              | "\($n): the gate runs on \(($gt.head // "")[0:7]), an older head than the pull request head \($gt.stale[0:7]): run it again when it ends" ] as $stale_att
          | ($real + $gate_att + $merge_att + [$stuck | select(. != "")] + $conflict_att + $true_att + $gates_att + $stale_att
             + [$afk[] | "\(if (.node // "") != "" then .node else "a question" end): the orchestrator decides it; nothing waits for you"]) as $att
          # an open question that waits for the user (waits_for_user, src/state.sh: the same rule as the panel)
          | (if ($l | has("questions")) then
                 any($l.questions[]; waits_for_user($afkids))
             else $q != "" and ($q | startswith("Cleanup ") | not) end) as $asked
          | (([$l.pr // empty | select(. != "")] + [$l.nodes[]?.ref // empty | select(test("^https?://[^ ]+/pull/[0-9]+$"))])[0] // "") as $pr
          # a live question of an agent that names a reason (NEED ACCESS: ...; src/person.sh); each other one is answered
          # by the orchestrator, as is a refused action (the engine tells the agent to leave it out), until it is overdue
          | any($nodes[]; .drift.kind == "question" and ask_shown($l) and (((.drift.ask // "") | test("(^[^A-Za-z]*|\\([0-9]+\\) )NEED (ACCESS|CALL|MONEY|SECRET|FINAL|LIMIT|DATA)\\b")) or overdue($l))) as $user_ask
          # the shown state: the stored state, with needs over an open state (src/state.sh); a live
          # question for the user, a permission prompt or a blocked node needs the user too
          # a file in closed/ is closed whatever its state; else closed > done > merged > needs >
          # paused > state, where needs is an open question for the user that AFK does not decide,
          # such a question of its agent, or a blocked node
          | ($l.state // "working") as $st
          | (if $l.closed_file or $st == "closed" then "closed"
             # a done monitor lane with an open user request shows under NEEDS YOU (src/state.sh shown)
             elif $st == "done" and (($l.pattern // "") | IN("monitor", "ingest")) and ($asked or $user_ask) then "needs"
             # a done lane whose open pull request waits for the user'"'"'s merge does not look finished
             elif $st == "done" and ($l | merge_asked or person_asked != null) then "needs"
             elif $st == "done" or $st == "merged" then $st
             # a start that does not end is no work (src/state.sh start_late)
             elif $asked or $user_ask or any($blocks[]; .kind != "refused") or any($nodes[]; .status == "blocked" and (block_hidden($l) | not)) or ($l | start_late) != null then "needs"
             elif ($l.paused // null) != null then "paused" else $st end) as $sec
          # the section without needs: where the lane goes once the user has answered (the panel
          # moves an addressed lane there before the next tick)
          | (if $l.closed_file or $st == "closed" then "closed" elif $st == "done" or $st == "merged" then $st
             elif ($l.paused // null) != null then "paused" else $st end) as $base_sec
          # nothing is left but the merge: the reason is merge.sh'"'"'s own (its last check)
          | (if ($l | lstatus) != "closed" and $sec != "needs" and ($is_merged | not) and $pr != "" and ($nodes | length) > 0
                 and all($nodes[]; .status == "skipped" or .status == "done" and (.result == "" or .result == "pass"))
                 and ($l | lane_type) != "review" and $l.pattern != "review" and (($l.branch // "") | startswith("look/pr-") | not)
                 and all($l.prs[]?; .url != $pr or .state == "OPEN")
             then $l.mergecheck as $m
                 | if $m == null then "not checked yet (merge.sh check)"
                   elif ($m.head // "") != $l.branch_head then "new commits since the last check (merge.sh check)"
                   else $m.reason end
             else "" end) as $waits
          # the gates merge.sh found ready at this head, while they still wait
          | (if ($l | lstatus) != "open" or $sec == "needs" or $is_merged or ($l.mergecheck.head // "") != $l.branch_head then ""
             else [($l.mergecheck.start // [])[] | select($l.nodes[.].status == "waiting") | "start gate \(.) (gate.sh --detach)"] | join(", ") end) as $next
          # the answers of today, over every question of the lane file (one question counts once, by its
          # last answer): by the user, by AFK, with no author (before lane.sh answer --by), withdrawn;
          # and every wait of the user'"'"'s answers, sorted (at most 500, with wait_total when more)
          | ([($l.questions // [])[] | select(.answer != null) | . + {_at: (.answered_at | epoch)}
              | select(._at != null and ._at >= $win.day_start)]) as $today
          | ([$today[] | select(.withdrawn == true or ((.answer | tostring) | startswith("(withdrawn")))] | length) as $wd
          | ([$today[] | select((.withdrawn == true or ((.answer | tostring) | startswith("(withdrawn"))) | not)]) as $ans
          | ([$ans[] | select(.answered_by == "user")]) as $au
          | ([$au[] | ((.asked_at // .at) | epoch) as $from | select($from != null) | {a: ._at, w: ([._at - $from, 0] | max)}] | sort_by(.a) | map(.w)) as $user_waits
          | ({answered_user: ($au | length), answered_afk: ([$ans[] | select(.answered_by | IN("afk", "orchestrator"))] | length),
              answered_unknown: ([$ans[] | select((.answered_by // "") | IN("user", "afk", "orchestrator") | not)] | length), withdrawn: $wd,
              wait_s_user: ($user_waits | .[-500:] | sort)}
             + (if ($user_waits | length) > 500 or ($user_waits | length) < ($au | length) then {wait_total: ($au | length)} else {} end)) as $astats
          # the end states the lane entered today, from its history: "state <from> -> <to>: ..." and "lane closed";
          # lane close writes both a "lane closed" and a "state ... -> closed" line: one entry
          | ([($l.history // [])[] | strings
              | ((capture("^(?<t>\\S+) state \\S+ -> (?<to>done|merged|closed)(:|$)")?) // (capture("^(?<t>\\S+) lane closed( |$)")? | . + {to: "closed"}))
              | select(((.t | epoch) // 0) >= $win.day_start) | {to, at: .t}]
             | reduce .[] as $e ([]; if length > 0 and .[-1].to == $e.to then . else . + [$e] end)) as $entered
          # the lane flow (the map of the panel and time view): the lane-state spans from "state <from> ->
          # <to>" lines (the first from the first line of the lane), the last 20 with their total, and the
          # steps after the pull request, from the facts of the lane and the facts cache
          | ($amap["\($l.root)|\($l.lane)"] // "off") as $am
          | ([$places[] | select(.root == $l.root and .lane == $l.lane and $sec != "closed") | {pos, of}][0] // null) as $qp
          | ([$hist[] | capture("^(?<t>\\S+) state (?<from>[a-z]+) -> (?<to>[a-z]+)(:|$)")?]) as $tr
          | (($hist[0] // "") | split(" ")[0] | if . == "" then null else . end) as $born
          | (if ($tr | length) == 0 then [{state: ($l.state // "working"), since: $born, until: null}]
             else [{state: $tr[0].from, since: $born, until: $tr[0].t}]
                  + [range(0; $tr | length) as $i | {state: $tr[$i].to, since: $tr[$i].t, until: ($tr[$i + 1].t // null)}] end) as $spans
          | ([$hist[] | capture("^(?<t>\\S+) post (?<kind>\\S+)(?: (?<d>.*))?$")? | {kind, at: .t, detail: (.d // ""), seen: true}]) as $posts
          | ($l.facts.pr // null) as $fp
          | ($ghx[($fp.url // "") | ascii_downcase] // {}) as $gp
          # the review list of the facts cache; null when not read (no cache entry, an older cache)
          | (($gp.reviews // null) | if type == "array" then . else null end) as $rv
          | {states: ($spans | .[-20:]), states_total: ($spans | length),
             post: {
                 pr: (if ($fp.number // null) != null then {number: $fp.number, url: ($fp.url // null), draft: ($fp.isDraft // null), state: ($fp.state // null),
                         opened_at: ($gp.createdAt // null), merged_at: ($fp.mergedAt // null),
                         conflict: (($l | lstatus) == "open" and ($fp | pr_conflict))} else null end),
                 error: ($fp.error // null),
                 events: ($posts | .[-20:]), events_total: ($posts | length),
                 checks: ([($fp.checks // []) | if type == "array" then .[] else empty end | objects
                     | if .__typename == "StatusContext" or has("context") then
                           {name: (.context // null), state: (.state // null), conclusion: null, url: (.targetUrl // null), started_at: null, completed_at: null, created_at: (.createdAt // null)}
                       else {name: (.name // null), state: (.status // .state // null), conclusion: (.conclusion // null), url: (.detailsUrl // null),
                           started_at: (.startedAt // null), completed_at: (.completedAt // null), created_at: null} end] | .[0:30]),
                 checks_total: ($fp.checksTotal // null),
                 # the commit rollup over every check (the list above is bounded): null when not read
                 ci_state: (($fp.checkState // "") | if . == "" then null else . end),
                 reviews: {decision: ($fp.reviewDecision // ""),
                     by: (($rv // []) | group_by(.login) | map(max_by(.submittedAt // "")) | sort_by(.submittedAt // "") | reverse | .[0:10] | map({login, state, at: (.submittedAt // null)})),
                     # every fetched review for the time view, oldest first, the last 30 (by keeps the latest of each reviewer)
                     events: (($rv // []) | sort_by(.submittedAt // "") | .[-30:] | map({login, state, at: (.submittedAt // null)})),
                     reviewers_total: (if $rv == null then null else ($rv | map(.login) | unique | length) end),
                     reviews_fetched: (if $rv == null then null else ($rv | length) end), reviews_total: ($gp.reviewsTotal // null)},
                 threads: ($gp.threads // null),
                 ready: {draft: ($fp.isDraft // null),
                     waits: (if ($fp.isDraft // false) != true or ($l | def_end | IN("ready", "merged") | not) then "none"
                             elif ($l.definition_from // "") == "team" and ($am | startswith("on") | not) then "user" else "engine" end)},
                 queue: $qp,
                 # the merge check names an unset version: the bump waits (merge.sh run sets it); its level
                 # is decided at merge time (bump-at-merge.sh), not recorded before
                 bump: (if (($l.mergecheck.reason // "") | test("the version is not set|version bump")) then {state: "pending", level: null} else {state: "n/a", level: null} end),
                 merge: {auto: ($am | startswith("on")), waits: $waits},
                 deploy: null}} as $flow
          | ($l | why_text($sec; $am) | .[0:400]) as $why
          | ($imap["\($l.root)|\($l.lane)"] // false) as $ci_ignored
          | ($l | next_step_of($sec; $am; $waits; $qp; $ci_ignored)) as $next_step
          | {view_version: 1, lane: $l.lane, pattern: ($l | lane_type), pattern_name: $l.pattern, repo: $l.repo,
             # the reason of the lane type and the words of the user that name it ("" in an older lane file)
             type_why: ($l | type_why), type_words: ($l | type_words),
             question: (if $q != "" then $q elif ($asks | length) > 0 then ($asks | join("; ")) else ($l | start_late_text) end),
             question_live: ($q == "" and ($asks | length) > 0), attention: $att, stuck: $stuck,
             pr_merged: (if $merged then {number: $merged.number, url: $merged.url} else null end),
             workspace: ($l.workspace // ""), owner: ($l.owner // ""), idea: ($l.idea // ""), cleanup: ($l.cleanup // ""), data: (if (($l.data.tags // []) | length) > 0 then {tags: $l.data.tags} else null end),
             data_requests: [($l.data_requests // [])[] | {id, node, source, state}],
             branch: ($l.branch // ""), gate: ($l.gate // ""), gate_pane: ($l.gate_pane // ""), recent: ($shown_history[-10:]),
             # conflict: the mark after its number (pr_conflict, src/prconflict.sh); none in a closed lane
             # merge_status: the colour of its number (pr_status). The facts of a closed lane are not read again:
             # of an open pull request in it nobody knows whether it can be merged now
             prs: [($l.prs // [])[] | (pr_status | if ($l | lstatus) == "closed" and IN("ready", "blocked") then null else . end) as $ms
                 | .conflict = (($l | lstatus) == "open" and pr_conflict) | .merge_status = $ms],
             root: $l.root, status: (($l | lstatus) // ""), history: ($l.history // [] | length),
             # who finishes a merged or done lane (finish_owner): the card hides the engine lanes
             finish: ($fmap["\($l.root)|\($l.lane)"] // null),
             # the panel audit: the last 200 history lines, in order, without repeated advice notes (history holds the total)
             audit: [$shown_history[-200:][] | strings],
             # the model override (lane.sh --input model[.<node>]=M): "lane M · <node> M"; "" when none
             model: (($l.inputs // {}) | [(if (.model // "") != "" then "lane \(.model)" else empty end),
                 (to_entries[] | select((.key | startswith("model.")) and (.value // "") != "") | "\(.key | ltrimstr("model.")) \(.value)")] | join(" · ")),
             ci_ignored: $ci_ignored, stuck_after: $stuck_age, recorded_pr: $pr, waiting_merge: $waits, next: $next,
             stats_window: $win, runs_hourly: $hourly, answer_stats: $astats, entered_today: $entered,
             questions: [($l.questions // [])[] | select(.answer == null) | {id, node: (.node // ""), kind: (.kind // ""), at: (.at // null), asked_at: (.asked_at // null),
                 title: short_title(.title; .text), text: (.text // ""), person: (. as $q | $l | question_person($q; $l.limits)), afk: IN(.id; $afkids[]),
                 # a stuck question of a merged or done lane waits for feedback or auto-done, not for the user
                 waits: (waits_for_user($afkids) and ((.kind == "stuck" and (($l.state // "") | IN("merged", "done"))) | not))}
                 # the plan approval question (lane.sh ask --purpose plan-approval): its plan file and answer options;
                 # approval_ok while its node is still a plan approval node (a pattern change can end it);
                 # a waiting plan (lane.sh plan, .plan) is approval_ok with or without its node
                 + (if .purpose != null then {purpose, approval_ok: ((.node // "") as $qn | .purpose == "plan-approval" and (.plan == true or ($qn != "" and ($l | plan_approval_node($qn)))))} else {} end)
                 + (if .ref != null then {ref} else {} end) + (if .options != null then {options} else {} end)
                 # the files it is about (lane.sh ask --file, references/file-refs.md)
                 + (if ((.files // []) | length) > 0 then {files} else {} end)],
             # each live ask of an agent (its screen or its Stop hook): a reason of its own, beside the recorded questions
             asks: [$nodes[] | select(.drift.kind == "question" and ((.drift.ask // "" | startswith("NEED DATA:")) and (.node as $dn | any(($l.data_requests // [])[]; .node == $dn)) | not) and ask_shown($l) and (wordless | not)) | (.drift.ask // .drift.ref // "") as $t | (.drift | ask_files) as $f
                 | {node, agent: (.agent // ""), text: (.drift | ask_words), gen: ask_gen($t; .run; .seq)} + (if ($f | length) > 0 then {files: $f} else {} end)],
             # each agent that waits for the user in its own pane: only [focus], nothing the panel or the orchestrator sends
             blocks: $blocks,
             open_criteria: [($l.done_extra // [])[] | select(.met != true and .superseded == null) | .text | select($finished or $held or ($l | lstatus) == "closed")],
             # when it closed (src/common.sh closed_at, the rule lane.sh clear-closed sorts by) and the id of
             # that close (the CLOSED snapshot hash of the panel)
             closed: ($l | closed_at), close_id: ($l.close_id // ""),
             kept_worktrees: (if ($l | lstatus) == "closed" then ($l | '"$KEPT_JQ"' | length) else 0 end),
             # the last event of the lane: a standup bookkeeping line (lane.sh standup, also the
             # sync of the engine after a pause) only echoes an event already in the history
             nodes: $nodes, last: ([$shown_history[] | select((type == "string" and test("^[^ ]+ standup: ")) | not)][-1] // $l.history[-1] // ""),
             held: $held_for,
             # the own open pull request of the lane conflicts with its base (src/state.sh conflicting): one event
             conflict: (($l | lstatus) == "open" and ($is_merged | not) and ($l | conflicting)),
             finished: $finished, disposed: ($disposed and ($finished or ($l | lstatus) == "closed")),
             state: ($l.state // ""), state_since: ($l.state_since // ""), state_reason: ($l.state_reason // ""),
             paused: ($l.paused // null), own_merged: (if $own != null then {number: $own.number, url: $own.url} else null end),
             start: (if ($l.state // "") == "queued" then {after: ($l.queue.after // "user"), text: ((($l.queue.after // "user") | start_text) + ($l | never_text)),
                 brief: ($l.queue.brief // ""), error: ($l.queue.error // "")} else null end),
             section: $sec, base_section: $base_sec, epic: (($l.inputs.epic // "") | tostring), created: ($l.created // ""), priority: ($l.priority // ""),
             lane_file: ($l.lane_file // ""), flow: $flow, why: $why, next_step: $next_step,
             # the standup timeline (src/standup.sh): the entries, In progress, the shared marker and the
             # count after it (B), or of every entry when never shared (A)
             standup: (($l.standup // {}) as $su | ($su.shared // null) as $m | [($su.entries // [])[] | select(.type != "title")] as $es
                 | {entries: $es, in_progress: ($su.in_progress // null), shared: $m,
                    unshared: ([$es[] | select((.excluded // false) != true) | select($m == null or .id > $m)] | length)}),
             # the newest time in its history and questions (epoch seconds): the closed-lane cache keeps a
             # quiet lane past a move of the stats window (view_cache_save drops it from the entry). A line of
             # lane.sh set --key epic is no activity: no number of the window counts it, and one change of
             # the epics writes it to many closed lanes
             _active: ([$hist[] | select(test("^\\S+ epic (= |cleared \\(was )") | not) | split(" ")[0] | epoch] + [($l.questions // [])[] | (.answered_at, .asked_at, .at) | epoch]
                 | map(select(. != null)) | max // 0),
             # true when engine.sh migrate_dir would migrate the lane file or closed_unsettled would
             # settle it (MIGRATE_JQ, the same rules): such a lane is never cached
             _mig: ($l | (needs_migrate(0) or (settled | not))),
             # the workspaces it recorded (SPACES_JQ): the cache index keeps them for engine.sh closed_spaces
             _spaces: [$l | '"$SPACES_JQ"']}
          # only a small summary of one goal: the history stays in the lane file
          # a merged lane runs no node again: only a current goal (an after_merge node), never the
          # last goal of a node the merge stopped or skipped
          | .goal = (if .section == "done" or .section == "closed" then null
                     else ($l | goal_summary) as $g
                       | if .section == "merged" and ($g.state // "") != "current" then null else $g end end))' <<<"$lanes")"
    # The steps below read data that grows (session files, review summaries): each goes to jq through
    # a file (--slurpfile), never one argument (128 KiB at most on Linux: jq would not start), and a
    # step that fails keeps the view as it is, so no lane drops out of it (and out of its events).
    # what was left unhandled after both reminders (notify.sh's events), with who acts: an event the
    # orchestrator gets (deliver) is its own, an awaiting-user one the user's. The user's marks its
    # lane and puts it under NEEDS YOU (base_section stays); the orchestrator's only adds an
    # "‼ orchestrator:" attention line, the lane stays in its own section and out of the NEEDS YOU
    # count. An acked event is handled: it marks nothing
    manual="$(cat "$(session_dir)"/*.events.json 2>/dev/null |
        jq -cs '[.[] | .open? // {} | .[] | select(.manual and (.acked != true) and ((.reason // "") | startswith("cleanup-") | not))
            | {repo, lane, orch: (.deliver != false), what: "\(if .node != "" then .node + " " else "" end)\(.reason)"}] | unique' 2>/dev/null)" || manual='[]'
    if [ "${manual:-[]}" != '[]' ] && v2="$(jq -c --slurpfile mf <(printf '%s' "$manual") '$mf[0] as $m | map(. as $l | [$m[] | select(.repo == $l.root and .lane == $l.lane)] as $e
        | [$e[] | select(.orch | not)] as $u | [$e[] | select(.orch)] as $o
        | if ($e | length) == 0 or $l.section == "closed" then .
          else (if ($u | length) == 0 then . else .manual = true | .section = "needs"
                    | .attention += ["‼ needs manual intervention: \([$u[].what] | unique | join(", ")) unhandled after two reminders; you act"] end)
               | (if ($o | length) == 0 then . else .attention += ["‼ orchestrator: \([$o[].what] | unique | join(", ")) unhandled after two reminders; the orchestrator acts"] end) end)' <<<"$view")"; then view="$v2"; fi

    # each ui-design hub decision an agent of an open lane waits on (src/uiasks.sh): .ui_asks, and the lane
    # under NEEDS YOU while one is open; it clears when the pick is sent back, the card is withdrawn or the lane closes
    uia="$(ui_asks_collect "$view" 2>/dev/null)" || uia='[]'
    if [ "${uia:-[]}" != '[]' ] && v2="$(jq -c --slurpfile uf <(printf '%s' "$uia") "$UI_ASKS_JQ" <<<"$view")"; then view="$v2"; fi

    # the lane cards the user dismissed in the panel (ui-asks.sh dismiss-card): .dismissed_cards; nothing else changes
    cards="$(card_dismissed_json)"
    if [ "$cards" != '[]' ] && v2="$(jq -c --slurpfile cf <(printf '%s' "$cards") "$CARDS_DISMISSED_JQ" <<<"$view")"; then view="$v2"; fi

    # the decide.sh records of each lane (the session files: AFK decisions, and the merge, close,
    # record and dispose records of merge.sh, engine.sh and dispose.sh), for the panel's audit:
    # the last 50 by time, with the total
    # A session file holds hundreds of records: its parse is kept in
    # <state>/herdr-graph/view-cache/decisions-<session>.json (line 1: the file's checksum), so a
    # build parses only a file that changed since the last one
    decs="$(for f in "$(session_dir)"/*.yaml; do
        [ -f "$f" ] && view_decisions "$f"
    done | jq -cs 'add // []' 2>/dev/null)" || decs='[]'
    if v2="$(jq -c --slurpfile df <(printf '%s' "${decs:-[]}") '$df[0] as $d | map(. as $l | ([$d[] | select(.lane == $l.lane and (.repo == "" or .repo == $l.root))] | sort_by(.at)) as $m
        | .decisions = $m[-50:] | .decisions_total = ($m | length))' <<<"$view")"; then view="$v2"; fi

    # the estimated cost and tokens of each lane (costs.sh writes them; the panel's costs sub-tab)
    if [ -n "$costs" ] && v2="$(jq -c --slurpfile cf <(printf '%s' "$costs") 'map(. as $l | ([$cf[] | select(.root == $l.root and (.c | type) == "object" and .c.lane == $l.lane) | .c][0]) as $c
        | if $c == null then . else .costs = $c end)' <<<"$view")"; then view="$v2"; fi

    # a monitor lane's status: its probes by state and stage and its open findings, in .monitor and on
    # its watching line (the panel shows that line)
    if [ -n "$mstat" ] && v2="$(jq -c --slurpfile mf <(printf '%s' "$mstat") "$MONITOR_STATUS_JQ" <<<"$view")"; then view="$v2"; fi

    # an ingest lane's status in .ingest (the INGESTION rows: source, scope, buffer fill, today, the
    # lanes it fed, the open proposal, the last fetch, the error), and on each lane it fed
    # .ingest_from {lane, id} (references/ingest.md, "The view")
    if [ -n "$istat" ] && v2="$(jq -c --slurpfile isf <(printf '%s' "$istat") "$INGEST_STATUS_JQ" <<<"$view")"; then view="$v2"; fi
    # a lane's lifecycle (references/lifecycle.md): .lifecycle {name, stage, status, lane, next, problem,
    # deploy_window}; the panel shows the stage and the user's next step
    if [ -n "$lcst" ] && v2="$(jq -c --slurpfile lc <(printf '%s' "$lcst") 'map(. as $l | ([$lc[] | select(.root == $l.root and .lane == $l.lane) | .v][0]) as $v
        | if $v == null then . else .lifecycle = $v end)' <<<"$view")"; then view="$v2"; fi

    # the action items of a lane's report the user has not resolved yet: the session needs the engine
    # added for it (engine.sh action_items: --lane, --ref a report of the lane). A DONE lane says
    # "N action items open" until all are resolved; a grouped need (--group) counts its prompts
    acts="$(for f in "$(session_dir)"/*.yaml; do
        [ -f "$f" ] && yq -o=json -I=0 '[.needs // [] | .[] | select(.lane != null and .ref != null) | {"lane": .lane, "repo": (.repo // ""), "ref": .ref, "group": (.group // false), "p": ((.prompts // []) | length)}]' "$f" 2>/dev/null
    done | jq -cs 'add // []' 2>/dev/null)" || acts='[]'
    if v2="$(jq -c --slurpfile af <(printf '%s' "${acts:-[]}") '$af[0] as $a | map(. as $l | [$l.nodes[]?.ref | select(. != "")] as $refs
        | ([$a[] | select(.lane == $l.lane and (.repo == "" or .repo == $l.root) and (.ref | IN($refs[]))) | if .group == true then .p else 1 end] | add // 0) as $k
        | .action_items = $k
        | if $k > 0 and $l.section == "done" then .attention += ["\($k) action item\(if $k == 1 then "" else "s" end) open"] else . end)' <<<"$view")"; then view="$v2"; fi

    # a session need linked to a lane (session.sh add --list needs --lane L --repo R) waits while the
    # lane is not settled: an agent of it works, or a node or gate runs (a human node, or an agent
    # blocked on the user, does not count). It is then not under NEEDS YOU: the lane's waiting_needs
    # names it, and its attention line says "waiting for the lane: <title>"; once the lane settles it
    # is back under NEEDS YOU, with no new write. The item of a prepared terminal (terminal.sh) is never
    # held: the lane can wait for exactly that Enter
    linked="$(for f in "$(session_dir)"/*.yaml; do
        [ -f "$f" ] || continue
        # the session name comes from yq itself (strenv): no jq a session file
        NEED_SESSION="$(path_base "$f" .yaml)" yq -o=json -I=0 '[.needs // [] | .[] | select((.lane // "") != "" and (.terminal // 0) == 0) | {"id": .id, "lane": .lane, "repo": (.repo // ""), "title": (.title // ""), "text": (.text // ""), "person": ((.person // "") != ""), "stays": (.stays // false), "session": strenv(NEED_SESSION)}]' "$f" 2>/dev/null
    done | jq -cs 'add // []' 2>/dev/null)" || linked='[]'
    if v2="$(jq -c --slurpfile nf <(printf '%s' "${linked:-[]}") "$WAITING_NEEDS_JQ" <<<"$view")"; then view="$v2"; fi

    # each lane's repository closed-keep, {value, from} (a missing field: all), and the live orchestrators
    if v2="$(jq -c --argjson k "$keeps" --argjson o "$orchs" 'map(. + {closed_keep: ($k[.root] // {value: "all", from: "default"}), orchestrators: $o})' <<<"$view")"; then view="$v2"; fi

    # each lane's place in its repository's merge queue (computed above)
    view="$(jq -c --argjson q "${places:-[]}" 'map(. as $l | . + {queue: ([$q[] | select(.root == $l.root and .lane == $l.lane and $l.section != "closed")
            | "queue \(.pos)/\(.of)"][0] // "")})' <<<"$view")"

    # each open monitor lane's row facts (the MONITORING group of the panel, status.sh --text, the
    # display skill): its targets, its last check (the newest of its run's start, its output file
    # written and its step times), its open findings (the findings file: RAISED minus CLEARED, as
    # monitor.sh findings --count), its until (the words, the earliest "time" end, seconds left) and
    # whether the user stopped it. They are added to the status summary above (its probes, routed
    # findings), never in its place
    mons="$(jq -r '.[] | select(.pattern_name == "monitor" and .section != "closed" and (.lane_file // "") != "") | [.root, .lane, .lane_file] | @tsv' <<<"$view" 2>/dev/null |
        while IFS=$'\t' read -r r l lf; do
            [ -f "$lf" ] || continue
            ff="$(dirname "$lf")/reports/$l-findings.md" fo=0 mt=0
            # its streams (src/stream.sh stream_list: the one rule of every stream count), for the "▤ N streams" of the row
            sn=0
            ! declare -F stream_list >/dev/null || sn="$(stream_list "$(dirname "$lf")/streams/lanes/$l" | wc -l | tr -d ' ')"
            fo="$(findings_open_count "$ff" "$(read_json "$lf" 2>/dev/null)")"
            read_json "$lf" 2>/dev/null | jq -c --arg r "$r" --arg l "$l" --argjson fo "${fo:-0}" --argjson sn "${sn:-0}" --argjson now "${HERDR_GRAPH_CLOCK:-$(date +%s)}" '
                . as $f | [(.graph // {}) | to_entries[] | select(.value.agent == "monitor") | .key][0] as $n
                | {r: $r, l: $l, out: (.nodes[$n].output // ""), run: (.nodes[$n].run // ""),
                   steps: [(.nodes[$n].steps // [])[] | .at // "" | (try fromdate catch empty)],
                   targets: (.inputs.targets // ""), until: (if (.inputs.until // "") | IN("", "none") then "merged-or-closed" else .inputs.until end),
                   stopped: ((.stop // null) != null), fo: $fo, sn: $sn, now: $now, src: (.inputs.source // ""), pf: (.pattern_from // "")}' 2>/dev/null
        done | while IFS= read -r m; do
            out="$(jq -r '.out' <<<"$m")" mt=0
            # the file it is based on (monitor_source) and, on WSL, its Windows form, for the "from:" line of the panel
            IFS=$'\037' read -r mr ml msrc mpf < <(jq -r '[.r, .l, .src, .pf] | join("\u001f")' <<<"$m")
            src="$(monitor_source "$mr" "$ml" "$msrc" "$mpf")" srcw=""
            [ -z "$src" ] || srcw="$(win_path "$src")"
            [ -z "$out" ] || [ ! -f "$out" ] || mt="$(stat -c %Y "$out" 2>/dev/null || stat -f %m "$out" 2>/dev/null || echo 0)"
            jq -c --argjson mt "${mt:-0}" --arg src "$src" --arg srcw "$srcw" "$MONITOR_ROW_JQ" <<<"$m" 2>/dev/null
        done | jq -cs '.' 2>/dev/null)" || mons='[]'
    if [ "${mons:-[]}" != '[]' ] && v2="$(jq -c --slurpfile mf <(printf '%s' "$mons") '$mf[0] as $m | map(. as $l
        | ([$m[] | select(.root == $l.root and .lane == $l.lane) | .m][0]) as $x | if $x == null then . else .monitor = ((.monitor // {}) + $x) | .monitor.open_findings = $x.findings_open
            | .nodes |= map(if ((.progress // "") | startswith("watching: ")) then
                .progress = (.progress | sub(" · [0-9]+ open findings?"; ""))
                  + (if $x.findings_open > 0 then " · \($x.findings_open) open finding" + (if $x.findings_open > 1 then "s" else "" end) else "" end)
                else . end) end)' <<<"$view")"; then view="$v2"; fi

    # a monitor lane whose agent printed a failed check (NODE <n> STEP: <check> fail <report>): .monitor.check_failed,
    # one item for the panel's card and status.sh --text (references/monitor.md, "A failed check"), in place of
    # its loose attention line. summary: the report's last "check <n>: <ok|warn|fail>, ..." line; fails: its
    # fail lines in a row at the end; tier needs only at HERDR_GRAPH_MONITOR_FAIL_NEEDS (3) fails in a row with
    # no open finding, else next; fix: route the newest open finding to the orchestrator, else re-run the check.
    # It clears itself: a later passing step ends the drift, and the item with it
    mfails="$(jq -r '.[] | select(.section != "closed" and .monitor != null) | .root as $r | .lane as $l
        | ([.nodes[]? | select((.drift.kind // "") == "step-fail")][0] // empty) | [$r, $l, (.drift.stepref // "")] | @tsv' <<<"$view" 2>/dev/null \
        | while IFS=$'\t' read -r r l ref; do
            sum="" fails=0
            if [ -n "$ref" ] && [ -f "$ref" ]; then
                checks="$(grep -oE 'check [0-9]+: (ok|warn|fail)\b.*' "$ref" 2>/dev/null | sed -E 's/ · report: .*$//' | tail -50)"
                sum="$(tail -1 <<<"$checks" | cut -c1-400)"
                fails="$(sed -E 's/^check [0-9]+: ([a-z]+).*/\1/' <<<"$checks" | awk '{a[NR]=$0} END {n=0; for (i=NR; i>0 && a[i]=="fail"; i--) n++; print n}')"
            fi
            jq -cn --arg r "$r" --arg l "$l" --arg s "$sum" --argjson f "${fails:-0}" '{root: $r, lane: $l, summary: $s, fails: $f}'
          done | jq -cs '.' 2>/dev/null)" || mfails='[]'
    if [ "${mfails:-[]}" != '[]' ] && v2="$(jq -c --slurpfile mx <(printf '%s' "$mfails") --slurpfile mf <(printf '%s' "$mstat") \
        --argjson needs "${HERDR_GRAPH_MONITOR_FAIL_NEEDS:-3}" 'map(. as $l | ([$mx[0][] | select(.root == $l.root and .lane == $l.lane)][0]) as $x
        | if $x == null then . else
            ([$l.nodes[] | select((.drift.kind // "") == "step-fail")][0]) as $n
            | ([$mf[] | select(.root == $l.root and .s.monitor == $l.lane) | (.s.findings // {}) | to_entries[]
                | select(.value.state == "open" or .value.state == "acked")] | sort_by(.value.raised // 0) | last | .key // "") as $fid
            | .attention -= ["\($n.node): step \($n.drift.ref) (\($n.agent))"]
            | .monitor.check_failed = {node: $n.node, agent: ($n.agent // ""), check: ($n.drift.name // ""), ref: ($n.drift.stepref // ""), at: ($n.drift.at // ""),
                summary: $x.summary, fails: $x.fails, finding: $fid,
                tier: (if $x.fails >= $needs and $fid == "" then "needs" else "next" end),
                fix: (if $fid != "" then {kind: "route", text: "Fix monitor finding \($fid) of lane \($l.lane)"}
                      else {kind: "rerun", text: "Re-run the check of monitor lane \($l.lane): monitor.sh report-now --monitor \($l.lane) --repo \($l.root)"} end)} end)' <<<"$view")"; then view="$v2"; fi

    # each open lane's newest review summary (<report>.summary.json, references/review-brief.md
    # "Summary table") as "review", for the panel's "Last review": every finding and earlier row, and
    # the summary's counts (else counted from all findings). A node's output and its ref both count,
    # but while the node runs only its ref: a retry's new run names a new output (and may write its
    # summary) before its result is recorded, while ref still names the finished report
    reviews="$(jq -r '.[] | select(.section != "closed") | .root as $r | .lane as $l | .nodes[]? | . as $nd
        | ((if ($nd.status // "") | IN("running", "starting", "blocked") then [$nd.ref // ""]
            else [$nd.output // "", $nd.ref // ""] end) | unique[]) as $p
        | select($p | startswith("/")) | [$r, $l, $nd.node, $p] | @tsv' <<<"$view" 2>/dev/null |
        while IFS=$'\t' read -r r l n p; do
            [ -f "$p.summary.json" ] || continue
            jq -c --arg r "$r" --arg l "$l" --arg n "$n" --argjson t "$(stat -c %Y "$p.summary.json" 2>/dev/null || stat -f %m "$p.summary.json" 2>/dev/null || echo 0)" '
                objects | ([(.findings // [])[] | objects | (.severity // "" | tostring | ascii_downcase)]) as $sev
                | {root: $r, lane: $l, t: $t, s: {node: (.node // $n), round: (.round // null), verdict: (.verdict // ""),
                    pr: (.target.pr // ""), file: (.target.file // ""), head: (.target.head // ""),
                    counts: ((.counts | objects) // {critical: ([$sev[] | select(. == "critical")] | length),
                        major: ([$sev[] | select(. == "major")] | length), minor: ([$sev[] | select(. == "minor")] | length)}),
                    findings: [(.findings // [])[] | {n: (.n // null), severity: (.severity // ""), title: (.title // "")}],
                    earlier: [(.earlier // [])[] | {n: (.n // null), title: (.title // ""), verdict: (.verdict // "")}]}}' "$p.summary.json" 2>/dev/null
        done | jq -cs 'group_by([.root, .lane]) | map(max_by(.t))' 2>/dev/null)" || reviews='[]'
    if [ "${reviews:-[]}" != '[]' ] && v2="$(jq -c --slurpfile rf <(printf '%s' "$reviews") '$rf[0] as $rv | map(. as $l
        | .review = ([$rv[] | select(.root == $l.root and .lane == $l.lane) | .s][0] // null))' <<<"$view")"; then view="$v2"; fi

    # each folder's closed-lane cache: the closed entries just built that may be cached (view_cache_save)
    while IFS= read -r plan; do
        [ -z "$plan" ] || view_cache_save "$plan"
    done <<<"$vc_plans"
    if v2="$(jq -c 'map(del(._active, ._mig, ._spaces))' <<<"$view")"; then view="$v2"; fi

    printf '%s\n' "$view"
    # line 2: the repository facts apart from the lanes (engine.sh write_view: view-repos.json), so a
    # repository with no lane file keeps its closed-keep and the panel still has its orchestrators
    jq -cn --argjson k "$keeps" --argjson o "$orchs" '{view_version: 1, orchestrators: $o,
        repos: [$k | to_entries[] | {root: .key, closed_keep: .value}] | sort_by(.root)}'
    # line 3: the stats window of the entries (write_view gives it to the cached closed entries)
    printf '%s\n' "${VIEW_WIN:-null}"
}

# INGEST_STATUS_JQ: the ingest status files ($isf, {root, s}) on the view: .ingest on the ingest lane,
# .ingest_from on each lane it fed
INGEST_STATUS_JQ='map(. as $l
    | ([$isf[] | select(.root == $l.root and .s.lane == $l.lane) | .s][0]) as $st
    | ([$isf[] | select(.root == $l.root) | .s as $s | ($s.fed // [])[] | select(.lane == $l.lane) | {lane: $s.lane, id}][0]) as $from
    | (if $st != null and (($l.pattern_name // $l.pattern // "") == "ingest")
       then .ingest = ($st | {source, preset, instance, scope, query, mode, stopped, buffer, today, fed, proposal, board: (.board // null), writes: (.writes // null),
                              last_fetch: (.last_fetch // null), next_fetch: (.next_fetch // null), error: (.error // null)})
       else . end)
    | (if $from != null then .ingest_from = $from else . end))'

# the scripts folder of this plugin, for monitor_source (view.sh is sourced from more than one script)
VIEW_SCRIPTS="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)"

# monitor_source ROOT LANE SOURCE PATTERN_FROM: the file a monitor lane is based on, as an absolute
# path, for the panel's "from:" line; nothing when no base is known. In order: its recorded source
# input (preset.sh render, session-monitor.sh), when the file exists; for a lane started before that
# input: the session monitor (monitor-session-*) gives session-monitor.sh, a lane monitor-NAME[-N]
# the preset NAME (the preset.sh folders: the repository's, the user's, then monitors-extended
# beside this plugin, in a checkout or a versioned plugin cache); else the plugin's monitor pattern.
monitor_source() {
    local r="$1" l="$2" s="$3" pf="$4" n d f hit=""
    if [ -n "$s" ] && [ "$s" != none ] && [ -f "$s" ]; then printf '%s' "$s"; return 0; fi
    # a plugin file by its stable name (preset.sh render, session-monitor.sh): the file of the copy
    # that runs, as the name of its lane gives it below
    case "$s" in
    plugin:herdr-graph-engineering/scripts/session-monitor.sh) l="monitor-session-" ;;
    plugin:monitors-extended/presets/?*.yaml) l="${s##*/}" l="monitor-${l%.yaml}" ;;
    esac
    case "$l" in
    monitor-session-* | session-monitor-*)
        [ ! -f "$VIEW_SCRIPTS/session-monitor.sh" ] || { printf '%s' "$VIEW_SCRIPTS/session-monitor.sh"; return 0; } ;;
    monitor-?*)
        n="${l#monitor-}"
        [[ ! "$n" =~ ^(.+)-[0-9]+$ ]] || n="${BASH_REMATCH[1]}"
        for d in "$r/.herdr-graph/monitor-presets" "${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph/monitor-presets" \
            "$VIEW_SCRIPTS/../../monitors-extended/presets" "$VIEW_SCRIPTS"/../../../monitors-extended/*/presets; do
            [ -f "$d/$n.yaml" ] || continue
            hit="$(cd "$d" && pwd -P)/$n.yaml"
            case "$d" in */monitors-extended/*/presets) ;; *) break ;; esac
        done
        [ -z "$hit" ] || { printf '%s' "$hit"; return 0; } ;;
    esac
    f="$VIEW_SCRIPTS/../patterns/monitor.yaml"
    [ "$pf" != plugin ] || [ ! -f "$f" ] || printf '%s' "$(cd "$(dirname "$f")" && pwd -P)/monitor.yaml"
}

# win_path PATH: on WSL, the Windows form of PATH (wslpath -w), so the user can open it from Windows;
# elsewhere (Linux, macOS) nothing
win_path() {
    [ -n "${WSL_DISTRO_NAME:-}" ] || grep -qi microsoft /proc/version 2>/dev/null || return 0
    command -v wslpath >/dev/null 2>&1 || return 0
    wslpath -w "$1" 2>/dev/null
}

# one monitor lane's row facts (the monitor block of view_build), from its lane facts on stdin
# {r, l, run, steps, until, stopped, fo, sn, now} and --argjson mt (its output file's mtime, 0 when
# none), --arg src, --arg srcw: {root, lane, m: {targets, findings_open, stopped, streams, last_check,
# until, source?, source_win?}}. The value of m is in parentheses: jq 1.7 rejects `key: {...} + (...)`
# in an object (jq 1.8 takes it), and a failed program leaves every MONITORING row at 0 and "-"
# shellcheck disable=SC2016
MONITOR_ROW_JQ='([(.run | split("-")[0] | tonumber? // empty), (if $mt > 0 then $mt else empty end), .steps[]] | max) as $last
    | ([.until | split(";")[] | sub("^\\s+"; "") | sub("\\s+$"; "") | (if test("=") then sub("^[^=]*=\\s*"; "") else . end)
        | select(startswith("time ")) | ltrimstr("time ") | (try fromdate catch empty)] | min) as $end
    | {root: .r, lane: .l, m: ({targets: .targets, findings_open: .fo, stopped: .stopped, streams: .sn,
        last_check: (if $last == null then null else ($last | todate) end),
        until: {text: .until, ends_at: (if $end == null then null else ($end | todate) end),
                left_s: (if $end == null then null else ([$end - .now, 0] | max) end)}}
        + (if $src != "" then {source: $src} else {} end) + (if $srcw != "" then {source_win: $srcw} else {} end))}'

# the session needs linked to each open lane ($nf[0], view_build) while the lane is not settled: an
# agent of it works, or a node or gate runs that is not a human node or an agent blocked on the user.
# .waiting_needs [{session, id, title}] and one attention line per need; an empty list when none
# shellcheck disable=SC2016
WAITING_NEEDS_JQ='$nf[0] as $n | map(. as $l
    | (($l.section // "") != "closed" and any(($l.nodes // [])[]; .live == "working" or (.status == "running" and .human == null and .live != "blocked"))) as $busy
    | [if $busy then $n[] | select(.lane == $l.lane and (.repo == "" or .repo == $l.root))
        | {session, id, title: (if .title != "" then .title else (.text | split("\n") | .[0] | .[0:60]) end)} else empty end] as $w
    | .waiting_needs = $w
    # a settled lane that is not at its end waits for the user: it says for what
    | [if $busy or (($l.section // "") | IN("closed", "done", "merged")) then empty else $n[] | select(.lane == $l.lane and (.repo == "" or .repo == $l.root) and .person and .stays != true)
        | if .title != "" then .title else (.text | split("\n") | .[0] | .[0:60]) end end] as $u
    | .attention = ((.attention // []) + [$w[] | "waiting for the lane: \(.title)"] + [$u[] | "waits for you: \(.)"]))'

# the summary of a monitor lane's status file in view.json (view_build): .monitor {ok, fail, error,
# stages, open_findings, routed, updated}, and the watching line's probe and finding counts. The monitor
# block of view_build sets open_findings and the finding count of that line to findings_open_count (src/common.sh)
# shellcheck disable=SC2016
MONITOR_STATUS_JQ='map(. as $l | ([$mf[] | select(.root == $l.root and .s.monitor == $l.lane) | .s][0]) as $st
    | if $st == null or (($l.pattern_name // $l.pattern // "") != "monitor") then . else
        ([($st.probes // {})[] | .state] as $s
          | {ok: ([$s[] | select(. == "ok")] | length), fail: ([$s[] | select(. == "fail")] | length),
             error: ([$s[] | select(. != "ok" and . != "fail")] | length),
             stages: (reduce (($st.probes // {})[] | select((.stage // "") != "")) as $p ({};
                 .[$p.stage] = (if (.[$p.stage] // "ok") == "ok" then $p.state else .[$p.stage] end))),
             open_findings: ([($st.findings // {})[] | select(.state == "open" or .state == "acked")] | length),
             routed: ([($st.findings // {})[] | select(.state == "routed")] | length),
             updated: ($st.updated // "")}) as $sum
        | .monitor = $sum
        | .nodes |= map(if ((.progress // "") | startswith("watching: ")) then
            .progress += " · probes \($sum.ok) ok, \($sum.fail) fail"
              + (if $sum.error > 0 then ", \($sum.error) not run" else "" end)
              + (if $sum.open_findings > 0 then " · \($sum.open_findings) open finding" + (if $sum.open_findings > 1 then "s" else "" end) else "" end)
            else . end)
      end)'

# The panel's slim view (engine.sh write_view writes it to view-panel.json beside view.json): every
# lane, an open one as view.json has it, a CLOSED one as a summary marked "slim": true. The summary
# holds the lane's data mark (the data pane locks its streams by it) and what the CLOSED row, the
# panel's counts and stats and the slow-node mark read: name, pattern,
# repository, state, closed time, branch, lane file, the pull requests with only the checks the stats
# popup counts (a roll-up string as it is; of a list, the checks that do not pass, each with name,
# context, status, conclusion and state), a short idea and reason (200 characters), the last recent
# line, the questions still open, the close id, the count of kept worktrees, the live orchestrators and closed-keep (the CLOSED header's
# request and its snapshot hash), the run times of each node's newest 10 runs (as the panel keeps from
# view.json, for the slow mark), the stats fields and the cost totals. Its audit lines, decisions, flow, history and node
# details stay in view.json: the panel reads them from there only while the user has the lane open.
# Every script reads view.json, never this file.
# shellcheck disable=SC2016
VIEW_SLIM_JQ='def cut: if type == "string" then .[0:200] else . end;
  # a check that adds nothing to the failed or pending count (panel/src/model/stats.ts checkVerdict)
  def up: (. // "") | ascii_upcase;
  def pass: if has("status") or has("conclusion") then (.status | up) == "COMPLETED" and ((.conclusion | up) | IN("SUCCESS", "NEUTRAL", "SKIPPED"))
    else (.state | up) == "SUCCESS" end;
  map(if .section != "closed" then . else
    {view_version, slim: true, lane, repo, root, pattern, pattern_name, section, base_section, state, status, branch, owner, data,
     idea: (.idea | cut), why: (.why | cut), question: (.question | cut), question_live,
     questions: [(.questions // [])[] | select(.answer == null)], asks, attention,
     recent: ((.recent // [])[-1:]), closed, close_id, kept_worktrees, epic, created, priority, orchestrators, closed_keep, state_since, finished, manual, queue, lane_file, waiting_merge, next_step,
     prs: [(.prs // [])[] | {number, url, state, isDraft, reviewDecision, mergedAt} + (if .error then {error} else {} end)
       + (if (.checks | type) == "string" then {checks}
          elif (.checks | type) == "array" then {checks: [.checks[] | select(type == "object" and (pass | not))
            | {name, context, status, conclusion, state} | with_entries(select(.value != null))]}
          else {} end)],
     nodes: [(.nodes // [])[] | {node, status, runs_total, runs: [(.runs // [])[0:10][] | select(.s != null and .e != null) | {s, e, result}]}],
     stats_window, runs_hourly, answer_stats, entered_today,
     costs: (if (.costs | type) == "object" then .costs | {schema, at, until, total} else null end)}
    | with_entries(select(.value != null)) end)'

# view_slim FILE: the slim view of the view.json FILE on stdout; fails (1) when FILE is not a JSON array
view_slim() {
    jq -ce 'if type == "array" then . else error("not an array") end | '"$VIEW_SLIM_JQ" "$1" 2>/dev/null || return 1
}
