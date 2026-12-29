#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# lifecycle.sh -- a person's own lifecycle of a task, from its start to production
# (references/lifecycle.md, the lifecycle skill). A lifecycle is a file of the user's,
# ${XDG_CONFIG_HOME:-~/.config}/herdr-graph/lifecycles/NAME.yaml, never in a repository or the plugin:
# its stages, in order, each with what moves a lane into it (on), the tracker status it sets on the
# lane's task (status), who acts (by: plugin or me), and what happens to the lane (lane: done, its agents
# go and it stays open; lane: closed, the end). The repositories that use it are its repos list.
# Usage:
#   lifecycle.sh list                              each lifecycle: NAME, its stage count, its repositories
#   lifecycle.sh show NAME|FILE [--json]           its stages, one line each
#   lifecycle.sh check NAME|FILE [--repo R]        the file is well formed (exit 2: BAD LIFECYCLE lines);
#                                                  with --repo, each status is on the board of an ingest lane of
#                                                  the tracker in R (exit 1: UNKNOWN STATUS lines). LIFECYCLE OK NAME
#   lifecycle.sh new NAME                          a starting file to edit (exit 6: EXISTS)
#   lifecycle.sh use NAME --repo R                 R uses NAME (no other lifecycle lists it any more), and the
#                                                  repository settings NAME names are set for R
#   lifecycle.sh unuse --repo R                    R uses no lifecycle
#   lifecycle.sh for --repo R                      the name of R's lifecycle (exit 1: none)
#   lifecycle.sh export NAME [--out FILE]          the file without its repositories, to share
#   lifecycle.sh import FILE [--name NAME] [--force]   a shared file into the lifecycles folder
#   lifecycle.sh writes NAME [--source S] [--sha]  the tracker writes NAME may make, as JSON; --sha: their hash,
#                                                  what an allow of the data rules holds (allow-lifecycle)
#   lifecycle.sh items --repo R --lane L           the tracker tasks lane L works on: SOURCE<TAB>ID per line (the
#                                                  item an ingest lane fed it, and the links of ingest.sh link)
#   lifecycle.sh stage --repo R --lane L [--json]  where the lane is, and what it waits for
#   lifecycle.sh step --repo R --lane L            the engine's step: moves the lane through every stage whose
#                                                  condition holds, with each stage's effects
#   lifecycle.sh mark --repo R --lane L --event E  the user's step: E is the next stage's on (validated,
#                                                  deployed, ...), or problem (the stage's problem status)
# Stage conditions (on): lane-started, review-started, pr-opened, pr-merged, check (the stage's check
# command, read-only, exit 0 = holds; an ask: question first), any other word: the user's mark.
# A lane joins its repository's lifecycle while it is planning, working, reviewing or landable; a lane
# already reviewing or landable catches up without writes or labels. A done or merged lane never joins.
# State: <lane folder>/lifecycle/<lane>.json. Exit codes: 0 ok, 1 none / not met, 2 usage or bad file,
# 6 refused.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/gh.sh
. "$HERE/src/gh.sh"
epoch_guard

USAGE="lifecycle.sh list|show|check|new|use|unuse|for|export|import|writes|items|stage|step|mark [NAME|FILE] [--repo R] [--lane L] [--event E] [--json] [--out FILE] [--name NAME] [--source S] [--sha] [--force] (see the header of lifecycle.sh)"
cmd="${1:-}"; [ $# -eq 0 ] || shift
repo="" lane="" event="" json=0 out="" newname="" source="" sha=0 force=0
pos=()
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --event) need_value "$1" $#; event="$2"; shift 2 ;;
        --json) json=1; shift ;;
        --out) need_value "$1" $#; out="$2"; shift 2 ;;
        --name) need_value "$1" $#; newname="$2"; shift 2 ;;
        --source) need_value "$1" $#; source="$2"; shift 2 ;;
        --sha) sha=1; shift ;;
        --force) force=1; shift ;;
        -h | --help) sed -n '3,/^set -uo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
        -*) usage "$USAGE" ;;
        *) pos+=("$1"); shift ;;
    esac
done
arg="${pos[0]:-}"

LC_AUTO=" lane-started review-started pr-opened pr-merged check "
LC_NAME_RE='^[a-z0-9][a-z0-9_-]{0,47}$'

lc_dir() { printf '%s/herdr-graph/lifecycles\n' "${XDG_CONFIG_HOME:-$HOME/.config}"; }
lc_path() { # NAME|FILE -> the file
    case "$1" in */* | *.yaml | *.yml) printf '%s\n' "$1" ;; *) printf '%s/%s.yaml\n' "$(lc_dir)" "$1" ;; esac
}
lc_open() { # NAME|FILE -> LC_FILE, LC (JSON), LC_NAME
    [ -n "$1" ] || usage "$USAGE"
    LC_FILE="$(lc_path "$1")"
    [ -f "$LC_FILE" ] || die "NO LIFECYCLE $1 (a file, or a name in $(lc_dir)/)" 6
    LC="$(yq -o=json '.' "$LC_FILE" 2>/dev/null)" || die "BAD LIFECYCLE $1: not YAML" 2
    LC_NAME="$(jq -r '.name // ""' <<<"$LC")"
    [ -n "$LC_NAME" ] || LC_NAME="$(path_base "$LC_FILE" .yaml)"
}
# shellcheck disable=SC2088  # the ~ is written into the file, for a person to read
lc_tilde() { case "$1" in "$HOME"/*) printf '~/%s\n' "${1#"$HOME"/}" ;; *) printf '%s\n' "$1" ;; esac; }
# shellcheck disable=SC2088  # a literal ~ of the file
lc_untilde() { case "$1" in "~/"*) printf '%s/%s\n' "$HOME" "${1#\~/}" ;; "~") printf '%s\n' "$HOME" ;; *) printf '%s\n' "$1" ;; esac; }
lc_real() { (cd "$(lc_untilde "$1")" 2>/dev/null && pwd -P) || printf '%s\n' "$1"; }

# lc_problems JSON -> one line per problem of the file
lc_problems() {
    jq -r --arg auto "$LC_AUTO" '
        def stages: (.stages // []);
        (if (stages | type) != "array" or (stages | length) == 0 then "no stages: a list of stages, each with id and on" else empty end),
        (stages | to_entries[] | .key as $i | .value as $s
            | (if ($s | type) != "object" then "stage \($i + 1): not a map" else
                (if (($s.id // "") | test("^[a-z0-9][a-z0-9_-]*$")) | not then "stage \($i + 1): id \($s.id // "missing") (lower-case letters, digits, - and _)" else empty end),
                (if (($s.on // "") | test("^[a-z][a-z0-9-]*$")) | not then "stage \($s.id // ($i + 1)): on \($s.on // "missing") (a lane event, check, or a word for your mark)" else empty end),
                (if $s.on == "check" and (($s.check // "") == "") then "stage \($s.id): on check needs check: COMMAND" else empty end),
                (if (($s.by // "plugin") | IN("plugin", "me")) | not then "stage \($s.id): by \($s.by) (plugin or me)" else empty end),
                (if $s.lane != null and (($s.lane | tostring) | IN("done", "closed") | not) then "stage \($s.id): lane \($s.lane) (done or closed)" else empty end),
                (if $s.status != null and ($s.status | type) != "string" then "stage \($s.id): status is not text" else empty end),
                (if $s.problem != null and ($s.problem | type) != "string" then "stage \($s.id): problem is not text" else empty end),
                (if ($s.on // "") == "problem" then "stage \($s.id): on problem is kept for your problem mark" else empty end),
                (($s["pr-labels"].ask // [])[] | select((.label // "") == "" or ((.paths // []) | length) == 0) | "stage \($s.id): each pr-labels ask needs label and paths")
              end)),
        ([stages[] | objects | .id // empty] | group_by(.) | map(select(length > 1) | .[0])[] | "stage id \(.) twice"),
        (if ([stages[] | objects | select(.lane == "closed")] | length) > 1 then "lane: closed on more than one stage" else empty end),
        (if (.repos // []) | type != "array" then "repos is not a list" else empty end)' <<<"$1"
}

lc_stage_by() { jq -r --arg auto "$LC_AUTO" '.by // (if ($auto | contains(" \(.on) ")) then "plugin" else "me" end)' <<<"$1"; }

# lc_writes JSON SOURCE -> the status writes, in stage order: each stage's status, then its problem
lc_writes() {
    jq -c --arg s "$2" 'if $s != "" and $s != (.tracker // "") then [] else
        [(.stages // [])[] | (.status // empty), (.problem // empty)] | map({kind: "status", value: .}) end' <<<"$1"
}
lc_sha() { # JSON SOURCE -> the hash of what the lifecycle writes to SOURCE
    local h=(sha256sum)
    command -v sha256sum >/dev/null 2>&1 || h=(shasum -a 256)
    jq -cS -n --arg n "$LC_NAME" --arg t "$(jq -r '.tracker // ""' <<<"$1")" --argjson w "$(lc_writes "$1" "$2")" '{name: $n, tracker: $t, writes: $w}' | ${h[@]+"${h[@]}"} | cut -d' ' -f1
}

lc_for() { # REPO -> the lifecycle name that lists it
    local want f r
    want="$(lc_real "$1")"
    for f in "$(lc_dir)"/*.yaml; do
        [ -f "$f" ] || continue
        while IFS= read -r r; do
            [ -n "$r" ] || continue
            [ "$(lc_real "$r")" != "$want" ] || { path_base "$f" .yaml; return 0; }
        done < <(yq -r '(.repos // [])[]' "$f" 2>/dev/null)
    done
    return 1
}

lc_state_file() { printf '%s/lifecycle/%s.json\n' "$(lane_dir "$1")" "$2"; }

# lc_items REPO LANE -> SOURCE<TAB>ID lines: the item an ingest lane fed the lane, and the hand links
lc_items() {
    local root d src
    root="$(lane_dir "$1")/ingest"
    [ -d "$root" ] || return 0
    for d in "$root"/*/*/; do
        [ -d "$d" ] || continue
        # an ingest lane with writeback none: its tasks are read only
        [ "$(yq -r '.settings.writeback // ""' "$d/lane.yaml" 2>/dev/null)" != none ] || continue
        src="$(path_base "$(dirname "$d")")"
        { cat "$d"consumed/*.json 2>/dev/null | jq -r --arg l "$2" 'select(.lane == $l) | .id // empty'
          [ ! -f "$d/links.json" ] || jq -r --arg l "$2" 'to_entries[] | select(.value | index($l)) | .key' "$d/links.json"
        } | while IFS= read -r i; do [ -z "$i" ] || printf '%s\t%s\n' "$src" "$i"; done
    done | awk '!seen[$0]++'
}

# ---- the lane's state ----
LJ="" LS="" LSF="" LC=""
lc_lane_open() { # REPO LANE -> LJ (lane JSON); LSF (state file); LS (state JSON or "")
    repo="$(repo_or_home "${1:-$(pwd)}")"
    [ -n "$2" ] || usage "$USAGE"
    local f
    f="$(lane_file "$repo" "$2")"
    [ -f "$f" ] || die "NO LANE $2" 6
    LJ="$(read_json "$f")" || die "lane $2: its file is unreadable" 1
    LSF="$(lc_state_file "$repo" "$2")"
    LS=""; [ ! -f "$LSF" ] || LS="$(cat "$LSF")"
}
lc_save() { # the lane's state, through a temporary file, with .view: what the panel shows (lc_stage_json)
    [ -z "${LC:-}" ] || LS="$(jq -c --argjson v "$(lc_stage_json)" '.view = ($v | del(.history, .writes))' <<<"$LS")"
    mkdir -p "$(dirname "$LSF")" && jq . <<<"$LS" >"$LSF.tmp.$$" && mv -f "$LSF.tmp.$$" "$LSF"
}
lc_index() { jq -r --arg s "$(jq -r '.stage // ""' <<<"$LS")" '[(.stages // [])[] | .id] | index($s) // -1' <<<"$LC"; }

lc_say() { printf '%s\n' "$*"; }

# lc_write STAGE VALUE: the value on each tracker task of the lane, through the protected write path
lc_write() {
    local st="$1" v="$2" tr src id o res
    tr="$(jq -r '.tracker // ""' <<<"$LC")"
    [ -n "$tr" ] && [ -n "$v" ] || return 0
    while IFS=$'\t' read -r src id; do
        [ "$src" = "$tr" ] || continue
        o="$(bash "$HERE/data-rules.sh" protected-request --repo "$repo" --source "$tr" --lifecycle "$LC_NAME" --lane "$lane" \
            --action status --item "$id" --value "$v" --why "lifecycle $LC_NAME: lane $lane at stage $st" 2>&1)"
        case "$o" in
            "DATA DIRECT"*) res=direct ;;
            *"allowed by the lifecycle rule"*) res=allowed ;;
            *"allowed by the standing rule"*) res=allowed ;;
            *asked*) res=asked ;;
            *) res="refused: $(head -1 <<<"$o")" ;;
        esac
        LS="$(jq -c --arg s "$st" --arg i "$id" --arg v "$v" --arg r "$res" --arg at "$(now)" \
            '.writes = ((.writes // []) + [{stage: $s, item: $i, value: $v, result: $r, at: $at}])' <<<"$LS")"
        lc_say "WRITE $lane $id $v $res"
        [ "$res" != direct ] || lc_say "DO $lane tracker-write: set $tr task $id to \"$v\" (lifecycle $LC_NAME, stage $st; no data rules hold $tr)"
    done < <(lc_items "$repo" "$lane")
}

lc_pr_url() { jq -r '.facts.pr.url // ""' <<<"$LJ"; }
lc_gh() { gh_call "$@"; }

# lc_labels STAGE-JSON quiet: the stage's always labels on the PR; the asked ones as questions
lc_labels() {
    local s="$1" url l files lab pat p hit
    url="$(lc_pr_url)"
    [ -n "$url" ] || return 0
    while IFS= read -r l; do
        [ -n "$l" ] || continue
        if lc_gh pr edit "$url" --add-label "$l" >/dev/null 2>&1; then lc_say "LABEL $lane $l"; else lc_say "DO $lane add the label \"$l\" to $url (gh pr edit failed)"; fi
    done < <(jq -r '(.["pr-labels"].always // [])[]' <<<"$s")
    [ "$(jq -r '(.["pr-labels"].ask // []) | length' <<<"$s")" != 0 ] || return 0
    files="$(lc_gh pr view "$url" --json files 2>/dev/null | jq -r '(.files // [])[].path' 2>/dev/null)"
    while IFS= read -r lab; do
        [ -n "$lab" ] || continue
        hit=""
        while IFS= read -r pat; do
            pat="${pat//\*\*/*}"
            while IFS= read -r p; do
                [ -n "$p" ] || continue
                # shellcheck disable=SC2053
                if [[ "$p" == $pat ]]; then hit="$p"; break; fi
            done <<<"$files"
            [ -z "$hit" ] || break
        done < <(jq -r --arg l "$lab" '(.["pr-labels"].ask // [])[] | select(.label == $l) | .paths[]' <<<"$s")
        [ -n "$hit" ] || continue
        bash "$HERE/lane.sh" ask --repo "$repo" --lane "$lane" --person limit --kind lifecycle --source "label:$(jq -r .id <<<"$s"):$lab" \
            --title "Add the label $lab?" --text "Add the label \"$lab\" to $url? It changes $hit (lifecycle $LC_NAME). Yes adds it; no leaves it off." \
            --option "Yes, add it" --option "No" >/dev/null 2>&1 &&
            lc_say "ASK $lane label $lab"
    done < <(jq -r '(.["pr-labels"].ask // [])[].label' <<<"$s")
}

# lc_answered_labels: an asked label answered yes, not added yet: added now
lc_answered_labels() {
    local url q src l
    url="$(lc_pr_url)"
    [ -n "$url" ] || return 0
    while IFS=$'\t' read -r q src; do
        [ -n "$q" ] || continue
        l="${src#label:*:}"
        jq -e --arg s "$src" '(.labels_done // []) | index($s)' >/dev/null <<<"$LS" && continue
        if lc_gh pr edit "$url" --add-label "$l" >/dev/null 2>&1; then
            lc_say "LABEL $lane $l"
            LS="$(jq -c --arg s "$src" '.labels_done = ((.labels_done // []) + [$s])' <<<"$LS")"
        fi
    done < <(jq -r '(.questions // [])[] | select(.kind == "lifecycle" and ((.source // "") | startswith("label:")) and .answer != null
        and ((.answer | tostring) | test("^\\s*(yes|y|ok|sure|add)"; "i"))) | "\(.id)\t\(.source)"' <<<"$LJ")
}

# lc_enter STAGE-JSON BY QUIET: the lane enters the stage; QUIET (a catch-up): no writes, no labels
lc_enter() {
    local s="$1" by="$2" quiet="${3:-0}" id st
    id="$(jq -r .id <<<"$s")" st="$(jq -r '.status // ""' <<<"$s")"
    LS="$(jq -c --arg id "$id" --arg by "$by" --arg at "$(now)" --argjson q "$quiet" \
        '.stage = $id | .problem = null | .history = ((.history // []) + [{stage: $id, at: $at, by: (if $q == 1 then "catch-up" else $by end)}])' <<<"$LS")"
    lc_say "STAGE $lane $id${st:+ $st}"
    [ "$quiet" = 0 ] || return 0
    [ -z "$st" ] || lc_write "$id" "$st"
    lc_labels "$s"
}

# lc_cond STAGE-JSON -> "yes", or "wait TEXT"
lc_cond() {
    local s="$1" on state q ask src o rc chk last every
    on="$(jq -r .on <<<"$s")" state="$(jq -r '.state // ""' <<<"$LJ")"
    case "$on" in
        lane-started) case "$state" in queued | "") echo "wait the lane has not started" ;; *) echo yes ;; esac ;;
        review-started)
            if [[ " reviewing landable merged done " == *" $state "* ]] ||
                jq -e '. as $l | any((.graph // {}) | keys[]; test("review") and (($l.nodes[.].status // "") | IN("running", "done")))' >/dev/null <<<"$LJ"; then
                echo yes; else echo "wait review has not started"; fi ;;
        pr-opened) if [ -n "$(lc_pr_url)" ]; then echo yes; else echo "wait no pull request yet"; fi ;;
        pr-merged)
            if [ "$state" = merged ] || { [ "$state" = "done" ] && [ "$(jq -r '.facts.pr.state // ""' <<<"$LJ")" = MERGED ]; }; then echo yes
            else echo "wait the pull request is not merged (your merge)"; fi ;;
        check)
            ask="$(jq -r '.ask // ""' <<<"$s")"
            if [ -n "$ask" ]; then
                src="ask:$(jq -r .id <<<"$s")"
                q="$(jq -r --arg s "$src" '[(.questions // [])[] | select(.kind == "lifecycle" and .source == $s)][0] // {} | if .id == null then "none" elif .answer == null then "open" else "answered" end' <<<"$LJ")"
                case "$q" in
                    none) bash "$HERE/lane.sh" ask --repo "$repo" --lane "$lane" --person limit --kind lifecycle --source "$src" --title "Lifecycle $LC_NAME: $(jq -r .id <<<"$s")" \
                              --text "$ask" --option "Done" >/dev/null 2>&1
                          echo "wait asks you: $ask"; return 0 ;;
                    open) echo "wait asks you: $ask"; return 0 ;;
                esac
            fi
            every="${HERDR_GRAPH_LIFECYCLE_CHECK_EVERY:-120}"
            last="$(jq -r '.checked_at // 0' <<<"$LS")"
            if [ "${HERDR_GRAPH_IN_TICK:-}" = 1 ] && [ $(( $(date +%s) - last )) -lt "$every" ]; then
                echo "wait check: $(jq -r '.check_said // "not run yet"' <<<"$LS")"; return 0
            fi
            chk="$(lc_untilde "$(jq -r .check <<<"$s")")"
            o="$(cd "$repo" && HERDR_GRAPH_LANE="$lane" HERDR_GRAPH_REPO="$repo" HERDR_GRAPH_BRANCH="$(jq -r '.branch // ""' <<<"$LJ")" \
                HERDR_GRAPH_PR_URL="$(lc_pr_url)" HERDR_GRAPH_PR_NUMBER="$(jq -r '.facts.pr.number // ""' <<<"$LJ")" \
                HERDR_GRAPH_WORKTREE="$(jq -r '.worktree // ""' <<<"$LJ")" run_limited "${HERDR_GRAPH_LIFECYCLE_CHECK_TIMEOUT:-120}" sh -c "$chk" 2>&1)"; rc=$?
            o="$(head -1 <<<"$o" | cut -c1-200)"
            LS="$(jq -c --arg o "$o" --argjson t "$(date +%s)" '.checked_at = $t | .check_said = $o' <<<"$LS")"
            if [ "$rc" = 0 ]; then echo yes; else echo "wait check: ${o:-exit $rc}"; fi ;;
        *) echo "wait $on (you): lifecycle.sh mark --lane $lane --event $on" ;;
    esac
}
run_limited() { # SECONDS CMD...: CMD, stopped after SECONDS
    local t="$1"; shift
    if command -v timeout >/dev/null 2>&1; then timeout "$t" "$@"; elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$t" "$@"; else "$@"; fi
}

# lc_advance: every next stage whose condition holds, in order
lc_advance() {
    local i n s c quiet="${1:-0}"
    while :; do
        i="$(lc_index)"; n="$(jq -r '(.stages // []) | length' <<<"$LC")"
        [ $((i + 1)) -lt "$n" ] || return 0
        s="$(jq -c --argjson i "$((i + 1))" '.stages[$i]' <<<"$LC")"
        c="$(lc_cond "$s")"
        case "$c" in
            yes) lc_enter "$s" "$(lc_stage_by "$s")" "$quiet" ;;
            *) [ "$quiet" = 1 ] || lc_say "WAIT $lane $(jq -r .id <<<"$s"): ${c#wait }"; return 0 ;;
        esac
    done
}

lc_lane_joins() { # -> 0 when the lane takes part (its pattern makes work, not a watch)
    case "$(jq -r '.pattern // ""' <<<"$LJ")" in ingest | monitor | protected | review | review-stack | investigate | plan) return 1 ;; esac
    return 0
}

lc_load_for_lane() { # -> 0 with LC loaded (the lane's own lifecycle, else its repository's)
    local name=""
    [ -z "$LS" ] || name="$(jq -r '.name // ""' <<<"$LS")"
    [ -n "$name" ] || name="$(lc_for "$repo")" || return 1
    [ -f "$(lc_path "$name")" ] || { lc_say "WAIT $lane lifecycle $name: its file is gone ($(lc_path "$name"))"; return 1; }
    lc_open "$name"
}

lc_stage_json() {
    local i items='[]'
    i="$(lc_index)"
    if [ -n "${lane:-}" ] && [ -n "${repo:-}" ]; then items="$(lc_items "$repo" "$lane" | cut -f2 | jq -R . | jq -sc .)"; fi
    jq -c --argjson i "$i" --argjson ls "${LS:-null}" --arg auto "$LC_AUTO" --arg n "$LC_NAME" --arg file "${LC_FILE:-}" \
        --argjson items "${items:-[]}" '
        def by: .by // (if ($auto | contains(" \(.on) ")) then "plugin" else "me" end);
        (.stages // []) as $st
        | (($ls.history // []) | map({key: .stage, value: .}) | from_entries) as $h
        | {name: $n, file: $file, items: ($items // []), index: $i, count: ($st | length),
           since: ($h[($ls.stage // "")].at // null),
           stages: [$st | to_entries[] | .key as $k | .value | {id, on, by: by, status: (.status // null), manual: (.manual // false), lane: (.lane // null),
                    done: ($k <= $i), at: ($h[.id].at // null), who: ($h[.id].by // null)}],
           stage: ($ls.stage // null), status: (if $i >= 0 then $st[$i].status // null else null end),
           lane: ([$st[0:($i + 1)][] | .lane // empty] | last // null),
           next: (if ($i + 1) < ($st | length) then ($st[$i + 1] | {id, on, by: by, status: (.status // null), manual: (.manual // false)}) else null end),
           problem: ($ls.problem // null), history: ($ls.history // []), writes: ($ls.writes // []),
           deploy_window: (.["deploy-window"] // null)}' <<<"$LC"
}

case "$cmd" in
list)
    found=0
    for f in "$(lc_dir)"/*.yaml; do
        [ -f "$f" ] || continue
        found=1
        yq -o=json '.' "$f" | jq -r --arg n "$(path_base "$f" .yaml)" '"\($n)\t\((.stages // []) | length) stages\t\(.tracker // "no tracker")\t\(((.repos // []) | join(", ")) | if . == "" then "no repositories" else . end)"'
    done
    [ "$found" = 1 ] || { printf 'NO LIFECYCLES in %s (lifecycle.sh new NAME)\n' "$(lc_dir)"; exit 1; } ;;
show)
    lc_open "$arg"
    if [ "$json" = 1 ]; then printf '%s\n' "$LC"; exit 0; fi
    jq -r --arg auto "$LC_AUTO" --arg n "$LC_NAME" '
        "lifecycle \($n)\(if .tracker then " · tracker \(.tracker)" else "" end)\(if .["deploy-window"] then " · deploy window \(.["deploy-window"])" else "" end)",
        ((.stages // [])[] | "  \(.id)\t on \(.on)\t \(.status // "-")\t by \(.by // (if ($auto | contains(" \(.on) ")) then "plugin" else "me" end))\(if .manual then " (manual)" else "" end)\(if .lane then " · lane \(.lane)" else "" end)\(if .problem then " · problem: \(.problem)" else "" end)"),
        (if (.repos // []) != [] then "used by: \(.repos | join(", "))" else "used by no repository (lifecycle.sh use \($n) --repo R)" end)' <<<"$LC" ;;
check)
    lc_open "$arg"
    probs="$(lc_problems "$LC")"
    if [ -n "$probs" ]; then printf '%s\n' "$probs" | sed "s/^/BAD LIFECYCLE $LC_NAME: /"; exit 2; fi
    if [ -n "$repo" ]; then
        tr="$(jq -r '.tracker // ""' <<<"$LC")"
        [ -n "$tr" ] || { printf 'NO TRACKER: lifecycle %s names no tracker, so no status is checked\n' "$LC_NAME"; exit 1; }
        known="$(cat "$(lane_dir "$(repo_or_home "$repo")")/ingest/$tr"/*/board.json 2>/dev/null | jq -r '(.discovered // [])[].name | ascii_downcase' | sort -u)"
        [ -n "$known" ] || { printf 'NO BOARD: no ingest lane of %s in %s has fetched its statuses yet\n' "$tr" "$repo"; exit 1; }
        bad=0
        while IFS= read -r s; do
            [ -n "$s" ] || continue
            if ! grep -qxF "$(tr '[:upper:]' '[:lower:]' <<<"$s")" <<<"$known"; then printf 'UNKNOWN STATUS %s: not a status of %s (its board has: %s)\n' "$s" "$tr" "$(paste -sd, - <<<"$known" | sed 's/,/, /g')"; bad=1; fi
        done < <(jq -r '(.stages // [])[] | (.status // empty), (.problem // empty)' <<<"$LC" | awk '!seen[$0]++')
        [ "$bad" = 0 ] || exit 1
    fi
    printf 'LIFECYCLE OK %s (%s stages)\n' "$LC_NAME" "$(jq -r '(.stages // []) | length' <<<"$LC")" ;;
new)
    [[ "$arg" =~ $LC_NAME_RE ]] || usage "lifecycle.sh new NAME (lower-case letters, digits, - and _)"
    f="$(lc_path "$arg")"
    [ ! -f "$f" ] || die "EXISTS: lifecycle $arg ($f); edit it, or pick another name" 6
    mkdir -p "$(lc_dir)"
    cat >"$f" <<EOF
# Lifecycle $arg: how a task goes from its start to production, your way.
# Yours alone (never in a repository or the plugin). Edit the stages, then:
#   lifecycle.sh check $arg --repo <repository>    (statuses against the tracker's board)
#   lifecycle.sh use $arg --repo <repository>
name: $arg
tracker: ""            # the ingest source of your tasks (clickup, jira, github, ...); "" writes nothing
stages:
  - id: started
    on: lane-started   # lane-started, review-started, pr-opened, pr-merged, check, or a word you mark
    status: ""         # the tracker status this stage sets ("" sets none)
    by: plugin
  - id: review
    on: review-started
    by: plugin
  - id: merged
    on: pr-merged
    manual: true       # you merge; the plugin only follows
    lane: done         # the lane's agents go; it stays open for the stages after
  - id: released
    on: validated      # your mark: the panel's [validated], or lifecycle.sh mark --event validated
    by: me
    lane: closed       # the end: the lane closes
settings:              # repository settings this lifecycle needs (set by lifecycle.sh use)
  close-on-merge: off
EOF
    printf 'LIFECYCLE NEW %s %s\n' "$arg" "$(lc_tilde "$f")" ;;
use | unuse)
    [ -n "$repo" ] || usage "lifecycle.sh $cmd ${arg:+$arg }--repo R"
    [ -d "$repo" ] || die "NO REPOSITORY $repo" 6
    rr="$(lc_real "$repo")"
    if [ "$cmd" = use ]; then
        lc_open "$arg"
        probs="$(lc_problems "$LC")"
        [ -z "$probs" ] || { printf '%s\n' "$probs" | sed "s/^/BAD LIFECYCLE $LC_NAME: /"; exit 2; }
    fi
    for f in "$(lc_dir)"/*.yaml; do
        [ -f "$f" ] || continue
        [ "$cmd" = unuse ] || [ "$f" != "$LC_FILE" ] || continue
        keep="$(yq -r '(.repos // [])[]' "$f" 2>/dev/null | while IFS= read -r r; do [ "$(lc_real "$r")" = "$rr" ] || printf '%s\n' "$r"; done | jq -R . | jq -sc .)"
        [ "$keep" = "$(yq -o=json -I0 '(.repos // [])' "$f")" ] || K="$keep" yq -i '.repos = env(K)' "$f"
    done
    if [ "$cmd" = unuse ]; then printf 'USING NO LIFECYCLE %s\n' "$rr"; exit 0; fi
    have="$(yq -r '(.repos // [])[]' "$LC_FILE" | while IFS= read -r r; do [ "$(lc_real "$r")" != "$rr" ] || echo y; done)"
    [ -n "$have" ] || R="$(lc_tilde "$rr")" yq -i '.repos = ((.repos // []) + [strenv(R)])' "$LC_FILE"
    printf 'USING %s %s\n' "$LC_NAME" "$rr"
    while IFS=$'\t' read -r k v; do
        [ -n "$k" ] || continue
        o="$(cd "$rr" && bash "$HERE/session.sh" setting "$k" "$v" --repo "$rr" 2>&1)" &&
            printf 'SETTING %s %s for %s\n' "$k" "$v" "$rr" || printf 'SETTING FAILED %s %s: %s\n' "$k" "$v" "$(head -1 <<<"$o")"
    done < <(jq -r '(.settings // {}) | to_entries[] | "\(.key)\t\(.value | if type == "boolean" then (if . then "on" else "off" end) else tostring end)"' <<<"$LC") ;;
for)
    [ -n "$repo" ] || usage "lifecycle.sh for --repo R"
    lc_for "$repo" || exit 1 ;;
export)
    lc_open "$arg"
    o="$(yq 'del(.repos)' "$LC_FILE")"
    if [ -n "$out" ]; then printf '%s\n' "$o" >"$out" && printf 'EXPORTED %s %s\n' "$LC_NAME" "$out"; else printf '%s\n' "$o"; fi ;;
import)
    [ -f "$arg" ] || usage "lifecycle.sh import FILE [--name NAME] [--force]"
    LC="$(yq -o=json '.' "$arg" 2>/dev/null)" || die "BAD LIFECYCLE $arg: not YAML" 2
    n="${newname:-$(jq -r '.name // ""' <<<"$LC")}"
    [ -n "$n" ] || n="$(path_base "$arg" .yaml)"
    [[ "$n" =~ $LC_NAME_RE ]] || usage "lifecycle.sh import FILE --name NAME (lower-case letters, digits, - and _)"
    probs="$(lc_problems "$LC")"
    [ -z "$probs" ] || { printf '%s\n' "$probs" | sed "s/^/BAD LIFECYCLE $n: /"; exit 2; }
    f="$(lc_path "$n")"
    [ ! -f "$f" ] || [ "$force" = 1 ] || die "EXISTS: lifecycle $n ($f); --force replaces it (its repositories are kept)" 6
    keep="[]"; [ ! -f "$f" ] || keep="$(yq -o=json -I0 '(.repos // [])' "$f")"
    mkdir -p "$(lc_dir)"
    N="$n" K="$keep" yq '.name = strenv(N) | del(.repos) | (select(env(K) != []) | .repos = env(K)) // .' "$arg" >"$f.tmp" && mv "$f.tmp" "$f"
    printf 'LIFECYCLE IMPORTED %s %s\n' "$n" "$(lc_tilde "$f")" ;;
writes)
    lc_open "$arg"
    if [ "$sha" = 1 ]; then lc_sha "$LC" "$source"; else lc_writes "$LC" "$source"; fi ;;
items)
    [ -n "$lane" ] || usage "lifecycle.sh items --repo R --lane L"
    lc_items "$(repo_or_home "${repo:-$(pwd)}")" "$lane" ;;
stage)
    lc_lane_open "$repo" "$lane"
    [ -n "$LS" ] || { printf 'NO LIFECYCLE for lane %s\n' "$lane"; exit 1; }
    lc_load_for_lane || exit 1
    sj="$(lc_stage_json)"
    if [ "$json" = 1 ]; then printf '%s\n' "$sj"; exit 0; fi
    jq -r --arg l "$lane" '"\($l): lifecycle \(.name) · stage \(.stage // "none")\(if .status then " (\(.status))" else "" end)\(if .problem then " · PROBLEM at \(.problem.stage)" else "" end) · next: \(if .next then "\(.next.id), on \(.next.on) (\(if .next.by == "me" then "you" else "the plugin" end))" else "nothing: the end" end)\(if .lane then " · lane \(.lane)" else "" end)\(if .deploy_window then " · deploy window \(.deploy_window)" else "" end)"' <<<"$sj" ;;
step)
    lc_lane_open "$repo" "$lane"
    lc_lane_joins || exit 0
    if [ -z "$LS" ]; then
        case "$(jq -r '.state // ""' <<<"$LJ")" in planning | working | reviewing | landable) ;; *) exit 0 ;; esac
        name="$(lc_for "$repo")" || exit 0
        LS="$(jq -cn --arg n "$name" '{name: $n, stage: null, history: []}')"
        lc_load_for_lane || exit 0
        # a lane that is past its start when it joins catches up without writes or labels
        case "$(jq -r '.state' <<<"$LJ")" in reviewing | landable) lc_advance 1 ;; esac
    else
        lc_load_for_lane || exit 0
    fi
    lc_answered_labels
    lc_advance 0
    lc_save ;;
mark)
    [ -n "$event" ] || usage "lifecycle.sh mark --repo R --lane L --event E"
    lc_lane_open "$repo" "$lane"
    [ -n "$LS" ] || die "NO LIFECYCLE for lane $lane: it has not joined one" 6
    lc_load_for_lane || exit 6
    i="$(lc_index)"
    if [ "$event" = problem ]; then
        [ "$i" -ge 0 ] || die "NOT EXPECTED: lane $lane has no stage yet" 6
        cur="$(jq -r --argjson i "$i" '.stages[$i].id' <<<"$LC")"
        ps="$(jq -r --argjson i "$i" '[.stages[0:($i + 1)][] | .problem // empty] | last // ""' <<<"$LC")"
        LS="$(jq -c --arg s "$cur" --arg at "$(now)" '.problem = {stage: $s, at: $at, by: "user"}' <<<"$LS")"
        lc_say "PROBLEM $lane $cur"
        [ -z "$ps" ] || lc_write "$cur" "$ps"
        lc_say "DO $lane problem at stage $cur (lifecycle $LC_NAME): find what is wrong with the user and send the work back (references/rework.md); a mark of the next stage moves it on"
        lc_save; exit 0
    fi
    n="$(jq -r '(.stages // []) | length' <<<"$LC")"
    [ $((i + 1)) -lt "$n" ] || die "NOT EXPECTED: lane $lane is at its last stage" 6
    s="$(jq -c --argjson i "$((i + 1))" '.stages[$i]' <<<"$LC")"
    [ "$(jq -r .on <<<"$s")" = "$event" ] || die "NOT EXPECTED: lane $lane waits for $(jq -r .on <<<"$s") (stage $(jq -r .id <<<"$s")), not $event" 6
    lc_enter "$s" me 0
    lc_advance 0
    lc_save ;;
*) usage "$USAGE" ;;
esac
