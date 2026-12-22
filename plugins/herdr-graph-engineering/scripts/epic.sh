#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# epic.sh -- the only writer of initiatives and epics (README.md, "Epics").
#
# An initiative explains why several epics exist. An epic is one result that two or more lanes make, with a
# "done when" sentence. A lane (the user's word: task) has at most one epic, an epic at most one initiative.
# The state of the work and the counts are computed from the lanes, never typed. The file is
# <state>/herdr-graph/epics/epics.yaml; a lane names its epic itself (lane.sh new --input epic=E,
# lane.sh set --lane L --key epic --value E).
#
# Usage (E: an id or a name, of an epic or an initiative):
#   epic.sh make epic --name N --done TEXT [--initiative I] [--link ID]   prints EPIC <id> · <initiative> ·
#                                  done when <TEXT>. ID: the item in another tool, github:owner/repo#905,
#                                  never a URL. An epic in a closed initiative opens it
#   epic.sh make initiative --name N
#   epic.sh set E [--name N] [--done TEXT] [--initiative I] [--link ID]   change a field; --initiative "" and
#                                  --link "" take it away
#   epic.sh rename E --name N      the id stays, so no lane changes
#   epic.sh merge A --into B       the lanes of A count for B; no lane file changes
#   epic.sh order E --first        E is first in every list
#   epic.sh park E                 (or pause) below the open epics; its queued lanes are paused with the text
#                                  "epic E is parked", its running lanes finish
#   epic.sh open E                 (or resume) open again, also after a close; lifts only the pauses of the park.
#                                  An epic in a closed initiative opens it. Refused (6) while another open
#                                  row has the name
#   epic.sh close E [--proof TEXT] with open lanes it changes nothing, names them and exits 6. --proof: what
#                                  shows that "done when" is true (kept in the history)
#   epic.sh undo                   the last change goes back (an epic, or the epic of a lane); again: the one
#                                  before. When a value is no longer what that change wrote, it changes
#                                  nothing, names the difference and exits 6. When it stops after it moved a
#                                  lane, it puts the lane back; NOT PUT BACK names one that it cannot (exit 1)
#   epic.sh restore --at TIME      epics.yaml as it was at TIME (2026-01-31T12:00:00Z, or a day: its start),
#                                  from the history. It moves no lane: it prints the lanes whose epic changed
#                                  after TIME. The file it replaces is kept as epics.yaml.before-restore. A lost
#                                  or broken file first gets the last list of the history; that list stays when
#                                  the restore then fails
#   epic.sh show [E] [--all] [--json]   the epics with their lanes of every repository, added up from each
#                                  view-epics.json. Closed epics of the last 14 days and those with an open lane;
#                                  --all: every one.
#                                  --json: the object $defs/epicsShow (references/view-contract.md), always whole
#   epic.sh find --ticket T        the epic of the newest lane with that ticket; NO EPIC when none
#   epic.sh count KIND             the week of use: one more type (a lane type question), list (an answer to the
#                                  list of an epic), epic (an epic sentence of the user), correction (a wrong or
#                                  missed epic), question (any other question) or missed (a lane that the user
#                                  says belongs to an epic)
#   epic.sh week [--since DAY] [--json]   those counts per day, and the lanes started since then with no epic
# Exit codes: 0 ok, 1 error (also LOCKED: another writer held the file for 10 s), 2 usage, 6 refused.
# jq programs are single-quoted on purpose: $names in them are jq variables.
# shellcheck disable=SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/epics.sh
. "$HERE/src/epics.sh"
# shellcheck source=src/lists.sh
. "$HERE/src/lists.sh"
epoch_guard
require_tools jq yq git

USAGE="epic.sh make|set|rename|merge|order|park|open|close|undo|restore|show|find|count|week [options] (see the header of epic.sh)"
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
case "$cmd" in pause) cmd=park ;; resume) cmd=open ;; esac
what="" name="" done_="" initiative="" link="" into="" at="" ticket="" proof="" since="" first=0 as_json=0 all=0
name_set=0 done_set=0 init_set=0 link_set=0
while [ $# -gt 0 ]; do
    case "$1" in
        --name) need_value "$1" $#; name="$2" name_set=1; shift 2 ;;
        --done) need_value "$1" $#; done_="$2" done_set=1; shift 2 ;;
        --initiative) need_value "$1" $#; initiative="$2" init_set=1; shift 2 ;;
        --link) need_value "$1" $#; link="$2" link_set=1; shift 2 ;;
        --into) need_value "$1" $#; into="$2"; shift 2 ;;
        --at) need_value "$1" $#; at="$2"; shift 2 ;;
        --ticket) need_value "$1" $#; ticket="$2"; shift 2 ;;
        --proof) need_value "$1" $#; proof="$2"; shift 2 ;;
        --since) need_value "$1" $#; since="$2"; shift 2 ;;
        --first) first=1; shift ;;
        --json) as_json=1; shift ;;
        --all) all=1; shift ;;
        --*) usage "$USAGE" ;;
        *) [ -z "$what" ] || usage "$USAGE"; what="$1"; shift ;;
    esac
done

D="$(epics_dir)"
# CHANGED: 1 once a change of the epics is saved; exit_hook then writes Herdr's lists (herdr-lists.sh)
CHANGED=0
trap 'unlock; exit_hook' EXIT

# text_ok FLAG VALUE MAX: one line, not blank, at most MAX characters, no credential
text_ok() {
    case "$2" in *[[:cntrl:]]*) die "$1 must be one line of text" 2 ;; esac
    [ -n "${2//[[:space:]]/}" ] || die "$1 must not be blank" 2
    [ "${#2}" -le "$3" ] || die "$1 must be at most $3 characters" 2
    ! looks_secret "$2" || die "SECRET: that looks like a token, key or password; it is never stored" 2
}
link_ok() {
    text_ok --link "$1" 200
    case "$1" in *://* | *[[:space:]]*) die "--link is the id of the item, such as github:owner/repo#905, never a URL" 2 ;; esac
    case "$1" in ?*:?*) ;; *) die "--link names the tool too, such as github:owner/repo#905" 2 ;; esac
}

# take: the lock, then the file read again under it. A lost or broken file is never written over
take() {
    lock_in "$D"
    epics_load
    case "$EPICS_STATE" in lost | broken) die "NOT CHANGED: $(epics_warning)" 6 ;; esac
}
# put OP TEXT JQ [jq args]...: the JQ program makes the new file of the present one; one history line; unlock
put() {
    local op="$1" text="$2" prog="$3" new
    shift 3
    new="$(jq -c "$@" "$EPICS_JQ$prog" <<<"$EPICS_JSON")" || die "could not change the epics"
    epics_commit "$op" "$text" "$new" || die "could not write $D"
    CHANGED=1
    unlock
}
# row E [epic|initiative]: sets ID, KIND (epic or initiative), NAME and STATE of the row E names; dies (6) for none
row() {
    local out
    # one list for both kinds: an id is the id of one row, also when a row of the other kind has that name
    out="$(jq -r --arg q "$1" --arg k "${2:-}" "$EPICS_JQ"' [(.epics[] | . + {kind: "epic"}), (.initiatives[] | . + {kind: "initiative"}) | select($k == "" or .kind == $k)] as $rows
        | find_id($rows; $q) as $i
        | if $i == "?" then $i else ($rows[] | select(.id == $i) | [.kind, .id, .name, .state, (.into // "")] | join("\u001f")) end' <<<"$EPICS_JSON")"
    [ "$out" != "?" ] || die "$(epics_two "$1")" 6
    if [ -z "$out" ]; then
        case "${2:-}" in initiative) die "NO INITIATIVE: $1 (epic.sh show --all lists them)" 6 ;; *) die "NO EPIC: $1 (epic.sh show --all lists them)" 6 ;; esac
    fi
    IFS=$'\x1f' read -r KIND ID NAME STATE INTO <<<"$out"
}
KIND="" ID="" NAME="" STATE="" INTO=""
not_merged() { [ -z "$INTO" ] || die "MERGED: $ID is part of $INTO; undo the merge first, or name $INTO" 6; }
# show_row: the one line of the epic or initiative ID as the chat shows it
show_row() {
    jq -r --arg id "$ID" '. as $s | ([.epics[] | select(.id == $id)][0]) as $e
        | if $e == null then ($s.initiatives[] | select(.id == $id) | "INITIATIVE \(.id) · \(.name)")
          else ([$s.initiatives[] | select(.id == ($e.initiative // "")) | .name][0]) as $i
              | "EPIC \($e.id)" + (if $i != null then " · \($i)" else "" end) + " · done when \($e.done // "?")" end' <<<"$EPICS_JSON"
}
# new_id NAME: a free id of the name, at most 24 characters
new_id() {
    local base id n=2
    base="$(slug "$1")"
    [ -n "$base" ] || die "the name needs a letter or a digit (a-z, 0-9)" 2
    id="$base"
    while jq -e --arg id "$id" 'any(.epics[], .initiatives[]; .id == $id)' >/dev/null <<<"$EPICS_JSON"; do
        id="${base:0:21}"; id="${id%-}-$n" n=$((n + 1))
    done
    printf '%s\n' "$id"
}
# free_name NAME [ID]: no other open or parked row has the name
free_name() {
    local x
    x="$(jq -r --arg n "$1" --arg id "${2:-}" '[(.epics[], .initiatives[]) | select(.id != $id and .state != "closed" and (.into // "") == "" and (.name | ascii_downcase) == ($n | ascii_downcase)) | .id][0] // ""' <<<"$EPICS_JSON")"
    [ -z "$x" ] || die "EPIC EXISTS: $x has the name $1" 6
}
# reopen_ok: the row of the last row() may open again: when it is closed, no open row has its name
reopen_ok() { [ "$STATE" != closed ] || free_name "$NAME" "$ID"; }

# epic_open_lanes ID: "lane" per line, every open lane (a queued one too) that counts for the epic ID
epic_open_lanes() {
    epics_scan | jq -r --argjson s "$EPICS_JSON" --arg id "$1" "$EPICS_JQ"' select(.place == "open" and final($s.epics; .epic) == $id) | .lane'
}

# replay TIME: the {initiatives, epics} that the history gives at TIME ("" for now)
replay() {
    epics_history | jq -c --arg t "$1" '
        def put_row($id; $new): if $new == null then map(select(.id != $id)) elif any(.[]; .id == $id) then map(if .id == $id then $new else . end) else . + [$new] end;
        reduce (.[] | select($t == "" or .at <= $t) | (.changes // [])[]) as $c ({initiatives: [], epics: []};
            if $c.kind == "epic" then .epics |= put_row($c.id; $c.new)
            elif $c.kind == "initiative" then .initiatives |= put_row($c.id; $c.new)
            elif $c.kind == "order" then (if $c.of == "epic" then "epics" else "initiatives" end) as $k
                | .[$k] |= (. as $r | [$c.new[] as $i | $r[] | select(.id == $i)] + map(select(.id | IN($c.new[]) | not)))
            else . end)'
}

# lane_now REPO LANE: sets NOW_EPIC ("?" when the file cannot be read) and NOW_CLOSED (1: in closed/) of a
# lane; 1 when the repository is not there, 2 when the lane is cleared or gone
NOW_EPIC="" NOW_CLOSED=0
lane_now() {
    local d f
    d="$(lane_dir "$1" 2>/dev/null)" || return 1
    if [ -f "$d/$2.yaml" ]; then f="$d/$2.yaml" NOW_CLOSED=0
    elif [ -f "$d/closed/$2.yaml" ]; then f="$d/closed/$2.yaml" NOW_CLOSED=1
    else return 2; fi
    NOW_EPIC="$(read_json "$f" | jq -r '.inputs.epic // ""')" || NOW_EPIC="?"
}
# lane_to REPO LANE EPIC: undo writes the epic of the lane of the last lane_now; prints the error of lane.sh
lane_to() {
    local args=(--repo "$1" --lane "$2" --key epic --value "$3")
    [ "$NOW_CLOSED" -eq 0 ] || args+=(--closed)
    HERDR_GRAPH_EPIC_UNDO=1 bash "$HERE/lane.sh" set ${args[@]+"${args[@]}"} 2>&1
}
# MOVED: the lanes that undo moved and has no history line for yet, "repo lane old new" of the change that
# it undoes; WAS: the epics at that time. exit_hook puts them back. It runs at each exit, so also when take()
# ends the script on a busy lock, and after the trap of lock_in gave the epics lock back: no lane lock is
# taken under it. A lane that another writer changed since then stays as it is.
# Last it writes Herdr's lists, after a saved change only, or after lanes were put back: an event of Herdr
# can have shown them where the undo had moved them (the ticks of the undo itself write no lists)
MOVED=() WAS=""
# shellcheck disable=SC2329  # common.sh calls it at the exit
exit_hook() {
    local x r l o n why bad=0
    [ "${#MOVED[@]}" -eq 0 ] || CHANGED=1
    for x in ${MOVED[@]+"${MOVED[@]}"}; do
        IFS=$'\x1f' read -r r l o n <<<"$x"
        if ! lane_now "$r" "$l"; then why="it is cleared or gone"
        elif [ "$NOW_EPIC" = "$n" ]; then continue
        elif [ "$NOW_EPIC" != "$o" ]; then why="its epic is ${NOW_EPIC:-none} now"
        elif why="$(lane_to "$r" "$l" "$n")"; then
            printf 'lane %s is back in %s\n' "$l" "${n:+epic }${n:-no epic}" >&2
            # what another writer did to the epics meanwhile did not see this lane: a close, a park
            epics_load
            if [ "$EPICS_JSON" = "$WAS" ]; then :
            elif [ -n "$n" ]; then epic_lane_changed "$r" "$l" "$n" "$n"
            else epics_sync_parks "$r" "$o"; fi
            continue
        fi
        bad=1
        printf 'NOT PUT BACK: lane %s was in %s: %s\n' "$l" "${n:+epic }${n:-no epic}" "$why" >&2
    done
    [ "$CHANGED" -eq 0 ] || ! lists_on || bash "$HERE/herdr-lists.sh" write </dev/null >/dev/null 2>&1
    [ "$bad" -eq 0 ] || exit 1
}

# show_json: the object of epic.sh show --json ($defs/epicsShow), from the epics file and the view-epics.json of
# every repository; a repository with lanes and no such file is in .missing
show_json() {
    local r d seen="" files="" missing="" warn root abbrevs="{}" kv
    epics_load
    warn="$(epics_warning)"
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        d="$(lane_dir "$r" 2>/dev/null)" || continue
        case "$seen" in *"|$d|"*) continue ;; esac
        seen="$seen|$d|"
        kv="$(prabbrev_state "$r")"
        [ -z "$kv" ] || abbrevs="$(jq -c --arg k "$(prabbrev_name "$r")" --arg v "${kv%%$'\t'*}" '. + {($k): $v}' <<<"$abbrevs")"
        if [ -f "$d/view-epics.json" ]; then files="$files$d/view-epics.json"$'\n'
        elif compgen -G "$d/*.yaml" >/dev/null || compgen -G "$d/closed/*.yaml" >/dev/null; then missing="$missing$r"$'\n'; fi
    done < <(lane_repos)
    printf '%s' "$files" | while IFS= read -r r; do cat "$r"; done 2>/dev/null |
        jq -cs --argjson s "$EPICS_JSON" --arg warn "$warn" --arg missing "$missing" --argjson abbrevs "$abbrevs" "$EPICS_JQ$EPICS_WORK_JQ"'
        ($s.epics) as $all
        | [.[] | objects | . as $f | (.epics // [])[] | . as $g | {id: final($all; .id), g: ., root: $f.root, repo: $f.repo,
              lanes: [$g.lanes[] | . + {root: $f.root, repo: $f.repo}]}] as $parts
        | def add_up($p; $epic): (reduce ($p[].g.open | to_entries[]) as $x ({needs: 0, working: 0, landable: 0, queued: 0, quiet: 0}; .[$x.key] += $x.value)) as $o
              | ($p | map(.g.total) | add // 0) as $t | ($o | group_work($t; $epic)) as $w
              | {work: $w, work_text: ($w | work_text), total: $t, closed: ($p | map(.g.closed) | add // 0), open: $o,
                 since: ([$p[].g.since | select(. != "")] | min // ""), last_closed: ([$p[].g.last_closed | select(. != "")] | max // ""),
                 repos: ([$p[] | select(.g.total > 0) | {root, repo}] | unique_by(.root)), lanes: [$p[].lanes[]]};
        [$all[] | select((.into // "") == "") | . as $e | [$parts[] | select(.id == $e.id)] as $p
            | {id, name, done: (.done // ""), initiative: (.initiative // ""), state, link: (.link // ""), closed_at: (.closed_at // ""), known: true,
               merged: [$all[] | select((.into // "") != "" and final($all; .id) == $e.id) | .id]} + add_up($p; $e.state != "closed")] as $known
        | ([$parts[].id | select(. != "" and (IN($all[].id) | not))] | unique | map(. as $id
            | {id: $id, name: $id, done: "", initiative: "", state: "open", link: "", closed_at: "", known: false, merged: []} + add_up([$parts[] | select(.id == $id)]; false))) as $unknown
        # the order of the user; parked epics below the open ones, closed ones last
        | (($known + $unknown) | to_entries | sort_by([({open: 0, parked: 1, closed: 2}[.value.state] // 0), .key]) | map(.value)) as $epics
        | {view_version: 1, warning: $warn, missing: ($missing | split("\n") | map(select(. != ""))), pr_abbrevs: $abbrevs,
           initiatives: [$s.initiatives[] | . as $i | [$epics[] | select(.initiative == $i.id)] as $m
               | (reduce ($m[].open | to_entries[]) as $x ({needs: 0, working: 0, landable: 0, queued: 0, quiet: 0}; .[$x.key] += $x.value)) as $o
               | ($m | map(.total) | add // 0) as $t
               | ($o | group_work($t; any($m[]; .work == "close"))) as $w
               | {id, name, state, closed_at: (.closed_at // ""), work: $w, work_text: ($w | work_text), total: $t, closed: ($m | map(.closed) | add // 0), open: $o, epics: [$m[].id]}],
           epics: $epics, none: ({id: "", name: "No epic"} + add_up([$parts[] | select(.id == "")]; false))}'
}

# with_cost: the object of show_json on stdin, each epic with .cost {usd, unknown}: the estimated cost of its
# lanes (costs.sh), null when none of them has one
with_cost() {
    local j f list="" root lane last="" dir="" map="" one
    local -a files=()
    j="$(cat)"
    while IFS=$'\x1f' read -r root lane; do
        [ -n "$lane" ] || continue
        if [ "$root" != "$last" ]; then dir="$(lane_dir "$root" 2>/dev/null)" || dir=""; last="$root"; fi
        f="$dir/costs/$lane.json"
        if [ -n "$dir" ] && [ -f "$f" ]; then files+=("$f"); map="$map$f"$'\x1f'"$root"$'\x1f'"$lane"$'\n'; fi
    done < <(jq -r '.epics[].lanes[] | [.root, .lane] | join("\u001f")' <<<"$j" | LC_ALL=C sort -u)
    # one jq reads every file: one jq per lane took seconds with some hundred lanes
    one='{usd: (.total.cost // 0), unknown: (.total.unknown // false)}'
    if [ "${#files[@]}" -gt 0 ] && ! list="$(jq -cn --rawfile m <(printf '%s' "$map") "(reduce inputs as \$x ({}; .[input_filename] = (\$x | $one))) as \$c
            | \$m | split(\"\\n\")[] | select(. != \"\") | split(\"\\u001f\") as [\$f, \$r, \$l] | \$c[\$f] | select(. != null) | {r: \$r, l: \$l} + ." ${files[@]+"${files[@]}"} 2>/dev/null)"; then
        # a file that cannot be read stops that jq: then each file alone, and only the bad one counts for nothing
        list="$(while IFS=$'\x1f' read -r f root lane; do jq -c --arg r "$root" --arg l "$lane" "{r: \$r, l: \$l} + $one" "$f" 2>/dev/null; done <<<"$map")"
    fi
    jq -c --slurpfile c <(printf '%s' "$list") '.epics |= map(. as $e
        | [$c[] | . as $x | select(any($e.lanes[]; .root == $x.r and .lane == $x.l))] as $m
        | .cost = (if ($m | length) == 0 then null else {usd: (($m | map(.usd) | add) * 100 | round / 100), unknown: any($m[]; .unknown)} end))' <<<"$j"
}

case "$cmd" in
make)
    [ "$name_set" -eq 1 ] || usage "epic.sh make epic --name N --done TEXT [--initiative I] [--link ID] | make initiative --name N"
    text_ok --name "$name" 80
    case "$what" in
    epic)
        [ "$done_set" -eq 1 ] || die "an epic needs --done TEXT: one sentence that says when it is finished" 2
        text_ok --done "$done_" 300
        [ -z "$link" ] || link_ok "$link"
        take
        free_name "$name"
        ini=""
        if [ -n "$initiative" ]; then row "$initiative" initiative; reopen_ok; ini="$ID"; fi
        ID="$(new_id "$name")" || exit 2
        put make "made the epic $name" ' .epics += [{id: $id, name: $n, done: $d} + (if $i != "" then {initiative: $i} else {} end) + {state: "open"} + (if $l != "" then {link: $l} else {} end)]
            | open_init($i)' --arg id "$ID" --arg n "$name" --arg d "$done_" --arg i "$ini" --arg l "$link" ;;
    initiative)
        [ "$done_set$init_set$link_set" = 000 ] || die "an initiative has only a name" 2
        take
        free_name "$name"
        ID="$(new_id "$name")" || exit 2
        put make "made the initiative $name" ' .initiatives += [{id: $id, name: $n, state: "open"}]' --arg id "$ID" --arg n "$name" ;;
    *) usage "epic.sh make epic|initiative --name N ..." ;;
    esac
    show_row ;;
set | rename)
    [ -n "$what" ] && [ "$name_set$done_set$init_set$link_set" != 0000 ] || usage "epic.sh $cmd E --name N$([ "$cmd" = rename ] || echo ' | --done TEXT | --initiative I | --link ID')"
    [ "$name_set" -eq 0 ] || text_ok --name "$name" 80
    [ "$done_set" -eq 0 ] || text_ok --done "$done_" 300
    [ -z "$link" ] || link_ok "$link"
    take
    ini=""
    if [ -n "$initiative" ]; then row "$initiative" initiative; reopen_ok; ini="$ID"; fi
    row "$what"; not_merged
    if [ "$KIND" = initiative ] && [ "$done_set$init_set$link_set" != 000 ]; then die "an initiative has only a name" 2; fi
    [ "$name_set" -eq 0 ] || free_name "$name" "$ID"
    old="$NAME"
    put "$cmd" "$(if [ "$name_set" -eq 1 ]; then echo "renamed $old to $name"; else echo "changed $old"; fi)" '
        def ch: if .id != $id then . else
            (if $ns == "1" then .name = $n else . end) | (if $ds == "1" then .done = $d else . end)
            | (if $is == "1" then (if $i == "" then del(.initiative) else .initiative = $i end) else . end)
            | (if $ls == "1" then (if $l == "" then del(.link) else .link = $l end) else . end) end;
        .epics |= map(ch) | .initiatives |= map(ch) | open_init($i)' \
        --arg id "$ID" --arg n "$name" --arg d "$done_" --arg i "$ini" --arg l "$link" --arg ns "$name_set" --arg ds "$done_set" --arg is "$init_set" --arg ls "$link_set"
    show_row ;;
merge)
    [ -n "$what" ] && [ -n "$into" ] || usage "epic.sh merge A --into B"
    take
    row "$into" epic; b="$ID" bn="$NAME" bs="$STATE" bi="$INTO"
    row "$what" epic; not_merged
    if [ "$b" = "$ID" ] || jq -e --arg a "$ID" --arg b "$b" "$EPICS_JQ"' final(.epics; $b) == $a' >/dev/null <<<"$EPICS_JSON"; then
        die "NOT MERGED: $b is part of $ID already" 6
    fi
    [ -z "$bi" ] || die "MERGED: $b is part of $bi; merge into $bi" 6
    [ "$bs" != closed ] || die "CLOSED: $b is closed; open it first (epic.sh open $b)" 6
    put merge "merged $NAME into $bn" ' .epics |= map(if .id == $a then .into = $b else . end)' --arg a "$ID" --arg b "$b"
    epics_sync_parks "" "$ID" "$b"
    printf 'EPIC %s is part of %s · %s\n' "$ID" "$b" "$bn" ;;
order)
    [ -n "$what" ] && [ "$first" -eq 1 ] || usage "epic.sh order E --first"
    take
    row "$what"; not_merged
    put order "$NAME first" ' def top: map(select(.id == $id)) + map(select(.id != $id)); .epics |= top | .initiatives |= top' --arg id "$ID"
    printf 'FIRST %s · %s\n' "$ID" "$NAME" ;;
park | open)
    [ -n "$what" ] || usage "epic.sh $cmd E"
    take
    row "$what"; not_merged
    if [ "$cmd" = park ]; then
        [ "$KIND" = epic ] || die "only an epic is parked; $ID is an initiative" 6
        [ "$STATE" != closed ] || die "CLOSED: $ID is closed" 6
        put park "parked $NAME" ' .epics |= map(if .id == $id then .state = "parked" else . end)' --arg id "$ID"
        epics_sync_parks "" "$ID"
        printf 'PARKED %s · %s · its queued tasks wait, its running tasks finish\n' "$ID" "$NAME"
    else
        reopen_ok
        # the initiative that opens with it
        ini="$(jq -r --arg id "$ID" '[.epics[] | select(.id == $id) | .initiative // ""][0] as $i | .initiatives[] | select(.id == $i) | .id' <<<"$EPICS_JSON")"
        if [ -n "$ini" ]; then e="$ID"; row "$ini" initiative; reopen_ok; row "$e"; fi
        put open "opened $NAME" ' def o: if .id == $id then .state = "open" | del(.closed_at) else . end;
            .epics |= map(o) | .initiatives |= map(o) | open_init([.epics[] | select(.id == $id) | .initiative // ""][0] // "")' --arg id "$ID"
        [ "$KIND" = initiative ] || epics_sync_parks "" "$ID"
        printf 'OPEN %s · %s\n' "$ID" "$NAME"
    fi ;;
close)
    [ -n "$what" ] || usage "epic.sh close E [--proof TEXT]"
    [ -z "$proof" ] || text_ok --proof "$proof" 500
    take
    row "$what"; not_merged
    [ "$STATE" != closed ] || die "CLOSED: $ID is closed already" 6
    if [ "$KIND" = initiative ]; then
        open="$(jq -r --arg id "$ID" '[.epics[] | select(.initiative == $id and .state != "closed" and (.into // "") == "") | .id] | join(", ")' <<<"$EPICS_JSON")"
        [ -z "$open" ] || die "NOT CLOSED: $ID has open epics: $open" 6
        put close "closed $NAME" ' .initiatives |= map(if .id == $id then .state = "closed" | .closed_at = $t else . end)' --arg id "$ID" --arg t "$(now)"
        printf 'INITIATIVE DONE %s\n' "$NAME"
        exit 0
    fi
    # read under the lock of the epics: a lane that gets this epic later waits for the lock, then opens it again
    open="$(epic_open_lanes "$ID" | awk 'NF { s = s (s == "" ? "" : ", ") $0 } END { print s }')"
    [ -z "$open" ] || die "NOT CLOSED: $ID has open tasks: $open" 6
    k="$(epics_scan | jq -s --argjson s "$EPICS_JSON" --arg id "$ID" "$EPICS_JQ"' [.[] | select(final($s.epics; .epic) == $id)] | length')"
    put close "closed $NAME${proof:+: $proof}" ' .epics |= map(if .id == $id then .state = "closed" | .closed_at = $t else . end)' --arg id "$ID" --arg t "$(now)"
    printf 'EPIC DONE %s · %s task%s\n  say "resume epic" to open it again\n' "$NAME" "${k:-0}" "$([ "${k:-0}" = 1 ] || echo s)" ;;
undo)
    take
    last="$(epics_history | jq -c '. as $h | [$h[] | select(.op == "undo") | .of] as $gone
        | [$h[] | select(.op != "undo" and (.n | IN($gone[]) | not))][-1] // empty')"
    [ -n "$last" ] || die "NOTHING TO UNDO" 6
    text="$(jq -r .text <<<"$last")"
    # the present values must be what that change wrote: the epics here, each lane in its file
    diff="$(jq -r --argjson c "$last" '. as $s
        | def part($o): if $o == null then "gone" else ($o | tojson) end;
        $c.changes[] | . as $x
        | if .kind == "order" then ([$s[if .of == "epic" then "epics" else "initiatives" end][].id | select(IN($x.new[]))]) as $p
              | select($p != .new) | "the order is \($p | join(", ")), not \(.new | join(", "))"
          elif .kind == "lane" then empty
          else ([$s[if .kind == "epic" then "epics" else "initiatives" end][] | select(.id == $x.id)][0]) as $p
              | select($p != .new) | "\(.kind) \(.id) is \(part($p)), not \(part(.new))" end' <<<"$EPICS_JSON")"
    [ -z "$diff" ] || die "NOT UNDONE: $text: $(head -n 1 <<<"$diff"). Nothing changed" 6
    unlock
    moves=()
    while IFS=$'\x1f' read -r r l o n; do
        [ -n "$l" ] || continue
        lane_now "$r" "$l"
        case $? in
            1) die "NOT UNDONE: $text: the repository $r is not there. Nothing changed" 6 ;;
            2) die "NOT UNDONE: $text: lane $l is cleared or gone. Nothing changed" 6 ;;
        esac
        [ "$NOW_EPIC" = "$n" ] || die "NOT UNDONE: $text: the epic of lane $l is ${NOW_EPIC:-none}, not ${n:-none}. Nothing changed" 6
        moves+=("$r"$'\x1f'"$l"$'\x1f'"$o"$'\x1f'"$n")
    done < <(jq -r '.changes[] | select(.kind == "lane") | [.repo, .lane, .old, .new] | join("\u001f")' <<<"$last")
    WAS="$EPICS_JSON"
    for x in ${moves[@]+"${moves[@]}"}; do
        IFS=$'\x1f' read -r r l o n <<<"$x"
        lane_now "$r" "$l" || die "NOT UNDONE: $text: lane $l is cleared or gone" 6
        MOVED+=("$x")
        out="$(lane_to "$r" "$l" "$o")" || die "NOT UNDONE: $text: lane $l: $out" 1
    done
    take
    [ "$EPICS_JSON" = "$WAS" ] || die "NOT UNDONE: $text: another writer changed the epics at this moment; that change is the last one now" 6
    new="$(jq -c --argjson c "$last" '
        def back($k; $x): if $x.old == null then .[$k] |= map(select(.id != $x.id))
            elif any(.[$k][]; .id == $x.id) then .[$k] |= map(if .id == $x.id then $x.old else . end) else .[$k] += [$x.old] end;
        # the rows first: an order can name a row that the change removed
        reduce ($c.changes | (map(select(.kind != "order")) | reverse[]), (.[] | select(.kind == "order"))) as $x (.;
            if $x.kind == "epic" then back("epics"; $x) elif $x.kind == "initiative" then back("initiatives"; $x)
            elif $x.kind == "order" then (if $x.of == "epic" then "epics" else "initiatives" end) as $k
                | .[$k] |= (. as $r | [$x.old[] as $i | $r[] | select(.id == $i)] + map(select(.id | IN($x.old[]) | not)))
            else . end)' <<<"$EPICS_JSON")" || die "could not undo"
    back="$(jq -c '[.changes[] | select(.kind == "lane") | {kind, repo, lane, old: .new, new: .old}]' <<<"$last")"
    epics_commit undo "undid: $text" "$new" "$back" "$(jq -c '{of: .n}' <<<"$last")" || die "NOT UNDONE: $text: could not write $D"
    MOVED=() CHANGED=1
    unlock
    ids=()
    while IFS= read -r x; do [ -z "$x" ] || ids+=("$x"); done < <(jq -r '.changes[] | if .kind == "epic" then .id elif .kind == "lane" then (.old, .new) else empty end' <<<"$last")
    [ "${#ids[@]}" -eq 0 ] || epics_sync_parks "" ${ids[@]+"${ids[@]}"}
    printf 'UNDONE %s\n' "$text" ;;
restore)
    case "$at" in
        [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) at="${at}T00:00:00Z" ;;
        [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) ;;
        *) usage "epic.sh restore --at TIME (2026-01-31T12:00:00Z, or the day 2026-01-31)" ;;
    esac
    lock_in "$D"
    epics_load
    [ "$EPICS_STATE" != new ] || die "NOTHING TO RESTORE: no epic was ever made" 6
    new="$(replay "$at")" || die "could not read $D/history.jsonl"
    [ ! -f "$D/epics.yaml" ] || cp -f "$D/epics.yaml" "$D/epics.yaml.before-restore" || die "could not keep the present file"
    moved="$(epics_history | jq -r --arg t "$at" '.[] | select(.at > $t) | .at as $a | .changes[] | select(.kind == "lane")
        | "  \(.lane) (\(.repo | split("/")[-1])): \(if .old == "" then "no epic" else .old end) -> \(if .new == "" then "no epic" else .new end), \($a)"')"
    # a file that is gone or broken first gets the last state that the history knows. When the history line
    # of the restore then fails, that state stays: the list is good again, and it agrees with the history
    stays=""
    if [ "$EPICS_STATE" != ok ]; then
        EPICS_JSON="$(replay "")" && [ -n "$EPICS_JSON" ] || die "could not read $D/history.jsonl"
        epics_write "$EPICS_JSON" || die "could not write $D"
        CHANGED=1
        stays=". The list of epics was $EPICS_STATE; the list is now as the history has it last, not as at $at"
    fi
    # the epics of before too: an epic that the restore removes has no park any more
    ids=()
    while IFS= read -r x; do [ -z "$x" ] || ids+=("$x"); done < <(printf '%s\n' "$EPICS_JSON" "$new" | jq -rs '[.[].epics[].id] | unique[]')
    epics_commit restore "restored the epics of $at" "$new" || die "could not write $D$stays"
    CHANGED=1
    unlock
    [ "${#ids[@]}" -eq 0 ] || epics_sync_parks "" ${ids[@]+"${ids[@]}"}
    printf 'RESTORED the epics of %s\n' "$at"
    [ -z "$moved" ] || printf 'These tasks changed their epic after that time; they keep it. Move one with lane.sh set --key epic:\n%s\n' "$moved" ;;
show)
    js="$(show_json | with_cost)" && [ -n "$js" ] || die "could not read the epics"
    if [ "$as_json" -eq 1 ]; then printf '%s\n' "$js"; exit 0; fi
    if [ -n "$what" ]; then
        if [ "$EPICS_STATE" = "" ]; then epics_load; fi
        ID="$(jq -r --arg q "$what" "$EPICS_JQ"' . as $s | find_id(.epics + .initiatives; $q) | final($s.epics; .)' <<<"$EPICS_JSON")"
        [ "$ID" != "?" ] || die "$(epics_two "$what")" 6
        [ -n "$ID" ] || ID="$(jq -r --arg q "$what" '[.epics[] | select(.id == $q) | .id][0] // ""' <<<"$js")"
        [ -n "$ID" ] || die "NO EPIC: $what (epic.sh show --all lists them)" 6
    fi
    jq -r --arg id "$ID" --argjson all "$all" --arg cut "$(jq -rn 'now - 14 * 86400 | todate')" '. as $s
        | def count_: "\(.closed)/\(.total) done";
        # a closed row of any age is there while it has open work
        def shown: $all == 1 or .state != "closed" or .closed_at >= $cut or ([.open[]] | add) > 0;
        def lanes_($in): (.lanes[] | select(.place == "open" or $id != "") | "\($in)\(.work | . + "        "[:(8 - length)]) \(.lane) (\(.repo))");
        def epic_($in): "\($in)EPIC \(.id) · \(.name) · \(if .state == "open" then .work_text else .state end) · \(count_)"
                + (if (.repos | length) > 1 then " · \(.repos | length) repositories" else "" end)
                + (if (.known | not) then " · not in the list of epics" else "" end)
                + (if .state == "closed" then " · closed \(.closed_at[:10])" else "" end),
            (if $id != "" then "\($in)  done when \(if .done == "" then "?" else .done end)",
                (if .since != "" then "\($in)  since \(.since[:10])" + (if .cost != null then " · cost \(if .cost.unknown then "at least " else "" end)$\(.cost.usd)" else "" end) + (if .link != "" then " · \(.link)" else "" end) else empty end)
             else empty end), lanes_($in + "  ");
        def init_: . as $i | "INITIATIVE \(.id) · \(.name) · \(if .state == "open" then .work_text else .state end) · \(count_)",
            ($s.epics[] | select(.initiative == $i.id) | select($id != "" or shown) | epic_("  "));
        (if .warning != "" then "WARNING: \(.warning)" else empty end),
        (if (.missing | length) > 0 then "NO COUNTS YET: \(.missing | map(split("/")[-1]) | join(", ")); the next pass of the engine writes them" else empty end),
        if $id != "" then (.initiatives[] | select(.id == $id) | init_), (.epics[] | select(.id == $id) | epic_(""))
        else
            (if (.epics | length) == 0 and (.initiatives | length) == 0 then "No epics. Make one: epic.sh make epic --name N --done TEXT" else empty end),
            (.initiatives[] | . as $i | select(shown or any($s.epics[]; .initiative == $i.id and shown)) | init_),
            ([.initiatives[].id] as $ids | .epics[] | select(.initiative | IN($ids[]) | not) | select(shown) | epic_("")),
            (.none | select(.total > 0) | "No epic · \(count_)", lanes_("  ")) end' <<<"$js" ;;
find)
    [ -n "$ticket" ] || usage "epic.sh find --ticket T"
    e="$(epics_scan | jq -rs --arg t "$ticket" '[.[] | select(.ticket == $t and .epic != "")] | sort_by(.created)[-1].epic // ""')"
    if [ -z "$e" ]; then printf 'NO EPIC for ticket %s\n' "$ticket"; exit 0; fi
    epic_id "$e"
    printf 'EPIC %s · %s\n' "$EPIC_ID" "$EPIC_NAME" ;;
count)
    case "$what" in type | list | epic | correction | question | missed) ;; *) die "count needs type, list, epic, correction, question or missed" 2 ;; esac
    mkdir -p "$D" || die "could not make $D"
    # one short line in one write: no lock is needed
    printf '{"at":"%s","day":"%s","kind":"%s"}\n' "$(now)" "$(date +%Y-%m-%d)" "$what" >>"$D/week.jsonl" || die "could not write $D/week.jsonl"
    printf 'COUNTED %s\n' "$what" ;;
week)
    case "$since" in '' | [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) usage "epic.sh week [--since YYYY-MM-DD] [--json]" ;; esac
    counts="$(jq -cRn --arg s "$since" '[inputs | fromjson? | objects | select(.day >= $s)]' "$D/week.jsonl" 2>/dev/null)" || counts='[]'
    [ -n "$since" ] || since="$(jq -r '[.[].day] | min // ""' <<<"$counts")"
    [ -n "$since" ] || die "NO COUNTS: the week has not started (epic.sh count KIND)" 6
    # every lane started since then, with and without an epic; a monitor or ingest lane has no end
    lanes="$(lane_repos | while IFS= read -r r; do
        d="$(lane_dir "$r" 2>/dev/null)" && [ -d "$d" ] || continue
        for f in "$d"/*.yaml "$d"/closed/*.yaml "$d"/closed/cleared/*.yaml; do
            [ -f "$f" ] || continue
            awk -v s="$since" '/^created:/ { c = $2; gsub(/["\047]/, "", c) } END { exit !(substr(c, 1, 10) >= s) }' "$f" || continue
            j="$(read_json "$f" 2>/dev/null)" && [ -n "$j" ] || continue
            printf '{"root":%s,"j":%s}\n' "$(json_text "$r")" "$j"
        done
    done | jq -cs '[.[] | select((.j | type) == "object" and ((.j.pattern // "") | IN("monitor", "ingest") | not))
        | {root, lane: .j.lane, idea: ((.j.idea // "") | split("\n")[0] | .[0:100]), created: (.j.created // ""), epic: ((.j.inputs.epic // "") | tostring)}] | sort_by(.created)')"
    js="$(jq -cn --argjson c "$counts" --slurpfile lf <(printf '%s' "${lanes:-[]}") --arg since "$since" --arg today "$(date +%Y-%m-%d)" '
        ($lf[0] // []) as $l |
        def kinds: ["type", "list", "epic", "correction", "question", "missed"];
        def per: . as $m | kinds | map(. as $k | {key: $k, value: ([$m[] | select(.kind == $k)] | length)}) | from_entries;
        ([$c | group_by(.day)[] | {day: .[0].day} + per]) as $days | ($c | per) as $t
        | {since: $since, days: $days, total: $t, lanes: ($l | length), no_epic: [$l[] | select(.epic == "") | del(.epic)],
           # every calendar day counts, also one with no line
           corrections_per_day: (((($today + "T00:00:00Z" | fromdate) - ($since + "T00:00:00Z" | fromdate)) / 86400 + 1) as $n | $t.correction / ([$n, 1] | max) * 10 | round / 10)}')" || die "could not count the week"
    if [ "$as_json" -eq 1 ]; then printf '%s\n' "$js"; exit 0; fi
    jq -r '"The week since \(.since):",
        (.days[] | "  \(.day): \(.type) lane type questions, \(.list) lists, \(.epic) epic sentences, \(.correction) corrections, \(.question) other questions"),
        "corrections per day: \(.corrections_per_day) (keep the model at 1 or less)",
        "missed lanes: \(.total.missed) of \(.lanes) (keep the model at 1 of 10 or less)",
        (if (.no_epic | length) > 0 then "Tasks with no epic. Which of them belong to one?", (.no_epic[] | "  \(.lane) (\(.root | split("/")[-1])): \(.idea)") else empty end)' <<<"$js" ;;
*) usage "$USAGE" ;;
esac
