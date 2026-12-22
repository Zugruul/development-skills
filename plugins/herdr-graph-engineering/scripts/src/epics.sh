#!/usr/bin/env bash
# src/epics.sh -- sourced by epic.sh, lane.sh and engine.sh, after src/common.sh; not run by itself.
# Initiatives and epics (README.md, "Epics"; the files: references/view-contract.md, "Epics").
#   <state>/herdr-graph/epics/epics.yaml     the initiatives and epics, in the user's order (epics.json
#                                            beside it is its mirror, write_mirror)
#   <state>/herdr-graph/epics/history.jsonl  one line per change, with the old and the new value
#   <lane dir>/view-epics.json               the counts per epic of one repository (the engine writes it)
# A lane names its epic in .inputs.epic. Grouping never stops a lane: a lost or broken file, or an
# unknown id, is a warning. No code holds the lock of the epics folder and a lane lock together.
# bash 3.2 (macOS), Linux and WSL. jq programs are single-quoted on purpose.
# shellcheck disable=SC2016,SC2034  # EPIC_KNOWN, EPIC_NAME and EPIC_TWO are for the scripts that source this file

epics_dir() { printf '%s/herdr-graph/epics\n' "${XDG_STATE_HOME:-$HOME/.local/state}"; }

# EPICS_JQ: an epic or initiative by id or name, and the epic a merged one stands for (.into)
EPICS_JQ='
    def rows_ok: (. // []) | type == "array" and all(.[]; type == "object" and (.id | type) == "string" and .id != "" and (.name | type) == "string" and (.state | type) == "string");
    def epics_ok: type == "object" and (.initiatives | rows_ok) and (.epics | rows_ok);
    def epics_norm: {initiatives: (.initiatives // []), epics: (.epics // [])};
    def final_($all; $id; $n): ([$all[] | select(.id == $id)][0]) as $e
        | if $n == 0 or $e == null or ($e.into // "") == "" then $id else final_($all; $e.into; $n - 1) end;
    # final($all; $id): the id that the epic $id counts for, after every merge
    def final($all; $id): final_($all; $id; 20);
    # open_init($i): the closed initiative $i is open again
    def open_init($i): .initiatives |= map(if .id == $i and .state == "closed" then .state = "open" | del(.closed_at) else . end);
    # find_id($rows; $q): the id of the row that $q names: its id, else its name (case ignored; a
    # closed or merged row only when no open one has the name); "" for none, "?" for two
    def find_id($rows; $q): ($q | ascii_downcase) as $l
        | if any($rows[]; .id == $q) then $q else
            [$rows[] | select((.name | ascii_downcase) == $l)] as $all
            | [$all[] | select(.state != "closed" and (.into // "") == "")] as $open
            | (if ($open | length) > 0 then $open else $all end) as $hit
            | if ($hit | length) == 0 then "" elif ($hit | length) == 1 then $hit[0].id else "?" end end;
'

# epics_load: EPICS_JSON ({initiatives, epics}) and EPICS_STATE: ok; new (no epic was ever made); lost (the
# file is gone, its history is there); broken (it cannot be read). Not ok: EPICS_JSON is empty lists
EPICS_JSON="" EPICS_STATE=""
epics_load() {
    local d f j
    d="$(epics_dir)" f="$d/epics.yaml"
    EPICS_JSON='{"initiatives":[],"epics":[]}' EPICS_STATE=new
    if [ ! -s "$f" ]; then
        if grep -qE '"kind":"(epic|initiative)"' "$d/history.jsonl" 2>/dev/null; then EPICS_STATE=lost; fi
        return 0
    fi
    if j="$(read_json "$f" 2>/dev/null)" && j="$(jq -ce "$EPICS_JQ"' if epics_ok then epics_norm else empty end' <<<"$j" 2>/dev/null)"; then
        EPICS_JSON="$j" EPICS_STATE=ok
    else EPICS_STATE=broken; fi
    return 0
}

# epics_warning: what the user reads once when the epics file is lost or broken; else nothing
epics_warning() {
    case "$EPICS_STATE" in
        lost) printf 'the list of epics is gone; the lanes run on and show the id of their epic. To get it back: epic.sh restore --at %s' "$(now)" ;;
        broken) printf 'the list of epics cannot be read; the lanes run on and show the id of their epic. To get the last good one back: epic.sh restore --at %s' "$(now)" ;;
    esac
}

# epics_history: the readable lines of history.jsonl as one JSON array
epics_history() {
    jq -cRn '[inputs | fromjson? | objects]' "$(epics_dir)/history.jsonl" 2>/dev/null || echo '[]'
}

# epics_write JSON: epics.yaml, then its mirror; 1 when the YAML was not written (both are then as before)
epics_write() {
    local f
    f="$(epics_dir)/epics.yaml"
    # write_yaml ends only its side of the pipe; its result is the result of the pipe
    printf '%s' "$1" | write_yaml "$f" || return 1
    write_mirror "$f" "$1"
    return 0
}

# epics_commit OP TEXT NEW [LANE-CHANGES [EXTRA]]: NEW ({initiatives, epics}) becomes the file, and one
# history line gets the difference to EPICS_JSON (after the lane changes, {kind: "lane", ...}); EXTRA is
# an object of more fields. The caller holds the lock and called epics_load. A NEW with no difference
# and no lane change writes nothing. With a lost or broken file only the lane changes
# are recorded. 1: epics.yaml and its mirror are as before, and the history has no line
epics_commit() {
    local op="$1" text="$2" new="$3" lanes="${4:-[]}" extra="${5:-}" d line n=1 x wrote=0
    d="$(epics_dir)"
    [ -n "$extra" ] || extra="{}"
    [ ! -f "$d/history.jsonl" ] || n=$(($(wc -l <"$d/history.jsonl" | tr -d ' ') + 1))
    line="$(jq -cn --argjson o "$EPICS_JSON" --argjson w "$new" --argjson l "$lanes" --argjson x "$extra" --argjson n "$n" \
        --arg at "$(now)" --arg op "$op" --arg text "$text" '
        def rows($k; $list): ($o[$list]) as $a | ($w[$list]) as $b
            | (($a + $b) | map(.id) | unique[]) as $id
            | ([$a[] | select(.id == $id)][0]) as $old | ([$b[] | select(.id == $id)][0]) as $new
            | select($old != $new) | {kind: $k, id: $id, old: $old, new: $new};
        # the rows alone give an order: each row that comes goes to the end, in the sequence of rows() (an
        # undo: the reverse). When that is not the real order, both complete lists are recorded
        def order($k; $list): [$o[$list][].id] as $a | [$w[$list][].id] as $b | ($a + $b | unique) as $ids
            | ([$a[] | select(IN($b[]))] + [$ids[] | select(IN($a[]) | not)]) as $redo
            | ([$b[] | select(IN($a[]))] + [$ids | reverse[] | select(IN($b[]) | not)]) as $undo
            | select($redo != $b or $undo != $a) | {kind: "order", of: $k, old: $a, new: $b};
        ($l + [rows("initiative"; "initiatives"), rows("epic"; "epics"), order("initiative"; "initiatives"), order("epic"; "epics")]) as $c
        | if ($c | length) == 0 then empty else {n: $n, at: $at, op: $op, text: $text, changes: $c} + $x end')" || return 1
    [ -n "$line" ] || return 0
    mkdir -p "$d" || return 1
    if [ "$new" != "$EPICS_JSON" ]; then
        # copies made before the write: a full disk does not stop the way back
        for x in yaml json; do
            rm -f "$d/epics.$x.old"
            [ ! -f "$d/epics.$x" ] || cp -p "$d/epics.$x" "$d/epics.$x.old" || { rm -f "$d/epics.yaml.old" "$d/epics.json.old"; return 1; }
        done
        epics_write "$new" || { rm -f "$d/epics.yaml.old" "$d/epics.json.old"; return 1; }
        wrote=1
    fi
    if ! printf '%s\n' "$line" >>"$d/history.jsonl"; then
        [ "$wrote" -eq 1 ] || return 1
        for x in yaml json; do
            if [ -f "$d/epics.$x.old" ]; then mv -f "$d/epics.$x.old" "$d/epics.$x"; else rm -f "$d/epics.$x"; fi
        done
        return 1
    fi
    [ "$wrote" -eq 0 ] || rm -f "$d/epics.yaml.old" "$d/epics.json.old"
    EPICS_JSON="$new"
}

# epic_id TEXT: sets EPIC_ID and EPIC_NAME for the epic a lane is put in: an id or a name, and the target
# of a merged epic. EPIC_KNOWN: 1 known; 0 not in the list (EPIC_ID is then TEXT as a slug, EPIC_NAME the
# same). Two epics of that name: not known, EPIC_ID and EPIC_NAME empty, and EPIC_TWO is the text for the
# user (epics_two). Calls epics_load
EPIC_ID="" EPIC_NAME="" EPIC_KNOWN=0 EPIC_TWO=""
epics_two() { printf 'TWO OF THAT NAME: %s; use the id (epic.sh show --all)' "$1"; }
epic_id() {
    local out
    epics_load
    EPIC_KNOWN=0 EPIC_TWO="" EPIC_ID="$(slug "$1")"
    EPIC_NAME="$EPIC_ID"
    out="$(jq -r --arg q "$1" "$EPICS_JQ"' . as $s | find_id($s.epics; $q) as $i | select($i != "")
        | if $i == "?" then $i else final($s.epics; $i) as $f | $s.epics[] | select(.id == $f) | "\(.id)\t\(.name)" end' <<<"$EPICS_JSON" 2>/dev/null)"
    [ -n "$out" ] || return 0
    if [ "$out" = "?" ]; then EPIC_ID="" EPIC_NAME="" EPIC_TWO="$(epics_two "$1")"; return 0; fi
    EPIC_KNOWN=1 EPIC_ID="${out%%$'\t'*}" EPIC_NAME="${out#*$'\t'}"
}

# epic_lane_changed REPO LANE OLD NEW: after lane.sh wrote the epic of a lane and gave its lane lock back
# (also for a new or restored lane; OLD and NEW may be the same): one history line, a closed epic that
# got an open lane opens again with its closed initiative (in the same line, so one undo takes all of it
# back), and a queued lane follows the park of its epic. Nothing here fails the lane. Not under HERDR_GRAPH_EPIC_UNDO
# (epic.sh undo records it)
epic_lane_changed() {
    local r="$1" l="$2" old="$3" new="$4" root
    [ -z "${HERDR_GRAPH_EPIC_UNDO:-}" ] || return 0
    [ -n "$old$new" ] || return 0
    root="$(repo_entry "$r")" && root="${root#*$'\t'}" || root="$r"
    (
        # shellcheck disable=SC2329  # common.sh calls it at the exit
        exit_hook() { :; }
        lock_in "$(epics_dir)"
        epics_load
        after="$EPICS_JSON" lanes='[]'
        [ "$old" = "$new" ] || lanes="$(jq -cn --arg r "$root" --arg l "$l" --arg o "$old" --arg w "$new" '[{kind: "lane", repo: $r, lane: $l, old: $o, new: $w}]')"
        if [ -n "$new" ] && [ -f "$(lane_file "$r" "$l")" ]; then
            after="$(jq -c --arg id "$new" "$EPICS_JQ"' final(.epics; $id) as $f
                | ([.epics[] | select(.id == $f and .state == "closed") | .initiative // ""][0] // "") as $i
                | .epics |= map(if .id == $f and .state == "closed" then .state = "open" | del(.closed_at) else . end) | open_init($i)' <<<"$after")" || after="$EPICS_JSON"
        fi
        epics_commit lane "$(if [ -z "$new" ]; then echo "lane $l out of epic $old"; else echo "lane $l in epic $new"; fi)" "$after" "$lanes" || exit 1
        unlock
    ) || printf 'WARNING: the epic of lane %s is not in the history (undo does not know this change)\n' "$l" >&2
    epics_sync_parks "$root" "$old" "$new"
}

# epics_scan REPO...: one JSON line per lane file that names an epic (or holds the pause of a park), open,
# closed and cleared: {root, place, lane, epic, state, ticket, created, pause, pattern}. grep first, so a
# repository with no such lane reads no file. No REPO: every known repository (lane_repos)
epics_scan() {
    local r d f j p
    if [ $# -gt 0 ]; then printf '%s\n' "$@"; else lane_repos; fi | while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        for p in open closed cleared; do
            case "$p" in open) f="$d" ;; closed) f="$d/closed" ;; *) f="$d/closed/cleared" ;; esac
            [ -d "$f" ] || continue
            find "$f" -maxdepth 1 -name '*.yaml' -exec grep -lE 'epic"?:|epic [^ ]+ is parked' {} + 2>/dev/null | LC_ALL=C sort |
                while IFS= read -r f; do
                    j="$(read_json "$f" 2>/dev/null)" && [ -n "$j" ] || continue
                    printf '{"root":%s,"place":"%s","j":%s}\n' "$(json_text "$r")" "$p" "$j"
                done
        done
    done | jq -c 'select(.j | type == "object") | {root, place, lane: (.j.lane // ""), epic: ((.j.inputs.epic // "") | tostring), state: (.j.state // ""),
        ticket: ((.j.inputs.ticket // "") | tostring), created: (.j.created // ""), pause: (.j.paused.text // null), pattern: (.j.pattern // "")}'
}

# epics_sync_parks REPO|"" ID...: the queued lanes of the epics ID follow their park: a parked epic pauses
# each queued lane that is not paused ("epic E is parked"), and a pause with that text goes away when the
# epic of the lane is not parked. A pause of the user has another text and stays
epics_sync_parks() {
    local r="$1" ids act root l id HERE_="${BASH_SOURCE[0]%/*}/.."
    shift
    ids="$(jq -cn '$ARGS.positional | map(select(. != ""))' --args "$@")"
    [ "$ids" != '[]' ] || return 0
    epics_load
    [ "$EPICS_STATE" = ok ] || return 0
    epics_scan ${r:+"$r"} | jq -r --argjson s "$EPICS_JSON" --argjson ids "$ids" "$EPICS_JQ"'
        ($s.epics) as $all | [$ids[] | ., final($all; .)] as $want
        | select(.place == "open") | final($all; .epic) as $f
        | ((.pause // "") | [capture("^epic (?<e>[^ ]+) is parked$").e][0] // "") as $p
        | select(($f | IN($want[])) or (.epic | IN($want[])) or ($p != "" and ($p | IN($want[]))))
        | (any($all[]; .id == $f and .state == "parked")) as $parked
        | if $parked and .state == "queued" and .pause == null then ["pause", .root, .lane, $f]
          elif ($parked | not) and $p != "" then ["resume", .root, .lane, $f] else empty end | join("\u001f")' |
        while IFS=$'\x1f' read -r act root l id; do
            if [ "$act" = pause ]; then
                # no tick of its own: the next pass sees the pause
                HERDR_GRAPH_IN_TICK=1 bash "$HERE_/lane.sh" pause --repo "$root" --lane "$l" --value pause --by epic --text "epic $id is parked" </dev/null >/dev/null 2>&1 ||
                    printf 'WARNING: lane %s is not paused: it can start while epic %s is parked\n' "$l" "$id" >&2
            else
                bash "$HERE_/lane.sh" pause --repo "$root" --lane "$l" --value resume </dev/null >/dev/null 2>&1 ||
                    printf 'WARNING: lane %s is still paused; lift it: lane.sh pause --lane %s --value resume\n' "$l" "$l" >&2
            fi
        done
}

# EPICS_WORK_JQ: the work state of a lane from its view section, and of a group from the counts of its
# open lanes ({needs, working, landable, queued, quiet}): the first that is not 0
EPICS_WORK_JQ='
    def lane_work: if . == "needs" or . == "landable" or . == "queued" then . elif IN("planning", "working", "reviewing") then "working" else "quiet" end;
    def works: ["needs", "working", "landable", "queued", "quiet"];
    def count_work: . as $l | works | map(. as $w | {key: $w, value: ([$l[] | select(.work == $w)] | length)}) | from_entries;
    # group_work($total; $epic): $epic: the group is an epic that can close
    def group_work($total; $epic): . as $o | ([works[] | select($o[.] > 0)][0]) // (if $epic and $total > 0 then "close" else "quiet" end);
    def work_text: {needs: "needs you", working: "working", landable: "ready to land", queued: "queued", quiet: "quiet", close: "closeable"}[.];
'

# epics_cleared DIR: DIR/view-epics.cleared, the cleared lanes of the folder as one JSON object {none: the
# count of those with no epic, lanes: [{lane, epic, created, closed}]}. One awk finds the files with an
# epic; only they are parsed (read_json), so a folder of old lanes costs one process
epics_cleared() {
    local d="$1" list f j
    list="$(find "$d/closed/cleared" -maxdepth 1 -name '*.yaml' -exec awk '
        function out() { if (f != "") print (e ? "e" : (m ? "m" : "n")) "\t" f }
        FNR == 1 { out(); f = FILENAME; e = 0; m = 0 }
        /epic"?:/ { e = 1 }
        /^pattern: *"?(monitor|ingest)"? *$/ { m = 1 }
        END { out() }' {} + 2>/dev/null | LC_ALL=C sort)"
    { printf '%s\n' "$list" | awk -F '\t' '$1 == "n" { n++ } END { print n + 0 }'
      printf '%s\n' "$list" | while IFS=$'\t' read -r j f; do
          [ "$j" = e ] && j="$(read_json "$f" 2>/dev/null)" && [ -n "$j" ] && printf '%s\n' "$j"
      done; } | jq -cs "$CLOSED_AT_JQ"' {none: .[0], lanes: [.[1:][] | objects | {lane: (.lane // ""), epic: ((.inputs.epic // "") | tostring),
        created: (.created // ""), closed: closed_at, pattern: (.pattern // "")}]}'
}

# epics_view_write DIR ROOT KEY: DIR/view-epics.json ($defs/viewEpics), from the view-panel.json just written
# (open and closed lanes) and the cleared lanes, only when it changes. KEY: a checksum of the view the
# engine built (skip_key_view), "" when there is none. The same KEY, with no change of closed/cleared and
# of the closed-lane cache, starts no process: only builtins read view-epics.key. A file of the same
# second counts as changed (bash 3.2 compares whole seconds). EPICS_VIEW_SAME is then 1, else 0
EPICS_VIEW_SAME=0
epics_view_write() {
    EPICS_VIEW_SAME=0
    local d="$1" root="$2" key="$3" k="$1/view-epics.key" c="$1/view-epics.cleared" have="" out="" old="" tmp
    if [ -n "$key" ] && [ -f "$d/view-epics.json" ] && [ -f "$k" ]; then
        IFS= read -r have <"$k"
        if [ "$have" = "$key" ] && { [ ! -d "$d/closed/cleared" ] || [ "$k" -nt "$d/closed/cleared" ]; } &&
            { [ ! -f "$d/view-closed.idx" ] || [ "$k" -nt "$d/view-closed.idx" ]; }; then EPICS_VIEW_SAME=1; return 0; fi
    fi
    if [ -d "$d/closed/cleared" ] && ! { [ -s "$c" ] && [ "$c" -nt "$d/closed/cleared" ]; }; then
        out="$(epics_cleared "$d")"
        [ -z "$out" ] || printf '%s\n' "$out" >"$c.$$" 2>/dev/null && mv -f "$c.$$" "$c" 2>/dev/null
        rm -f "$c.$$"
    fi
    out="$(jq -c --arg root "$root" --arg repo "${root##*/}" --slurpfile cl <(cat "$c" 2>/dev/null) "$EPICS_WORK_JQ"'
        ($cl[0] // {none: 0, lanes: []}) as $cl
        | ([.[] | select(type == "object") | {lane, epic: (.epic // ""), pattern: (.pattern_name // .pattern // ""), created: (.created // ""), closed: (.closed // "")}
                + (if .section == "closed" then {place: "closed", work: "closed", section}
                   else {place: "open", work: ((.section // "") | lane_work), section, workspace: (.workspace // "")} end)]
            + [$cl.lanes[] | . + {place: "cleared", work: "closed", section: "closed"}]
            # a monitor or ingest lane has no end: with no epic it is in no group
            | map(select(.epic != "" or (.pattern | IN("monitor", "ingest") | not)) | del(.pattern))) as $l
        | {view_version: 1, root: $root, repo: $repo,
           epics: [(($l | map(.epic) | unique | map(select(. != ""))) + [""])[] as $e
               | [$l[] | select(.epic == $e)] as $m | [$m[] | select(.place == "open")] as $o
               | ($o | count_work) as $c | (($m | length) + (if $e == "" then $cl.none else 0 end)) as $t
               | {id: $e, work: ($c | group_work($t; $e != "")), total: $t, closed: ($t - ($o | length)), open: $c,
                  since: ([$m[].created | select(. != "")] | min // ""), last_closed: ([$m[].closed | select(. != "")] | max // ""),
                  lanes: ((if $e == "" then $o else $m end) | map(del(.epic)))}]}' "$d/view-panel.json" 2>/dev/null)"
    [ -n "$out" ] || return 0
    # its own text, read by the shell: the same counts write no file
    { IFS= read -r old <"$d/view-epics.json"; } 2>/dev/null || :
    if [ "$old" != "$out" ]; then
        tmp="$(mktemp "$d/view-epics.json.XXXXXX")" || return 0
        if printf '%s\n' "$out" >"$tmp"; then mv "$tmp" "$d/view-epics.json"; else rm -f "$tmp"; return 0; fi
    fi
    printf '%s\n' "$key" >"$k" 2>/dev/null
    return 0
}

# epics_fit TEXT: for a new lane that names no epic. EPICS_OPEN: the open epics, one "epic <id> · <name>"
# line each. EPIC_FIT_ID, EPIC_FIT_NAME and EPIC_FIT_WHY: the one that fits TEXT (the idea, lane name and
# branch) best, when it is clear: each word of 4 or more letters shared with its name counts 2, with its
# "done when" 1; it needs 2 or more and no tie. Reads only the epics file and never fails: a lane is never
# stopped or slowed by its epic
EPICS_OPEN="" EPIC_FIT_ID="" EPIC_FIT_NAME="" EPIC_FIT_WHY=""
epics_fit() {
    local out
    EPICS_OPEN="" EPIC_FIT_ID="" EPIC_FIT_NAME="" EPIC_FIT_WHY=""
    epics_load
    [ "$EPICS_STATE" = ok ] || return 0
    out="$(jq -r --arg text "$1" '
        def words: ascii_downcase | [scan("[a-z0-9]+") | select(length >= 4)]
            | map(select(IN("with", "from", "that", "this", "when", "into", "each", "have", "none", "lane", "epic", "work", "task") | not)) | unique;
        ($text | words) as $t
        | [.epics[] | select(.state == "open" and (.into // "") == "")
            | (.name | words) as $nw | ((.done // "") | words) as $dw
            | ($nw - ($nw - $t)) as $n | ($dw - ($dw - $t) - $n) as $k
            | {id, name, why: ($n + $k), score: (2 * ($n | length) + ($k | length))}] as $c
        | ($c | length) > 0 | select(.) | ($c | map(.score) | max) as $b | [$c[] | select(.score == $b)] as $top
        | (if $b >= 2 and ($top | length) == 1 then "FIT\t\($top[0].id)\t\($top[0].name)\t\($top[0].why | join(", "))" else "NONE" end),
          ($c[] | "epic \(.id) · \(.name)")' <<<"$EPICS_JSON" 2>/dev/null)" || return 0
    [ -n "$out" ] || return 0
    EPICS_OPEN="$(sed 1d <<<"$out")"
    case "$out" in FIT$'\t'*)
        out="${out%%$'\n'*}" out="${out#FIT$'\t'}"
        EPIC_FIT_ID="${out%%$'\t'*}" out="${out#*$'\t'}"
        EPIC_FIT_NAME="${out%%$'\t'*}" EPIC_FIT_WHY="${out#*$'\t'}" ;;
    esac
    return 0
}
