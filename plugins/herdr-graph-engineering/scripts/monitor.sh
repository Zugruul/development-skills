#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# shellcheck disable=SC2016  # jq programs in single quotes
# monitor.sh -- the facts a monitor lane (patterns/monitor.yaml, roles/monitor.md) reads, and its
# few writes: its findings, its watched set and its report prompts. Read commands never take the
# tick lock and never run a tick: they read the lane files, view.json (the last tick's picture),
# gh-facts.json (the facts cache) and Herdr.
#
# Usage (every command takes --repo DIR, default: the current directory):
#   monitor.sh check [--monitor M] [--lane L]... [--pr URL]... [--cmd CMD]... [--limit SEC]
#       one block per target: state, nodes, who works now, last history lines, the engine's why,
#       each agent's status and last pane lines, gate progress, PR facts and CI per check, the panel
#       line. --monitor M: the targets of monitor lane M (its current watched set). The whole run
#       stops at --limit seconds (default 60): TIMEOUT, exit 124; the last block printed may be cut.
#   monitor.sh sweep [--monitor M]
#       every open lane of the repository with a panel symptom (stopped without a RESULT line, a gone
#       agent or gate, manual intervention, stuck), outside M's watched set: OUTSIDE <lane> ...
#   monitor.sh until --monitor M [--set COND]
#       per target MET or OPEN with its condition; exit 0 when every target met its until, else 1.
#       until input: one COND for all, or TARGET=COND pairs separated by ";". COND: merged, closed,
#       merged-or-closed (the default; a done lane counts), "node NAME passed", "time ISO-8601".
#       --set replaces it (lane.sh set --key until); on a DONE lane it restarts the lane (restart)
#   monitor.sh targets --monitor M [--set LIST]
#       the watched set, one line each (lane, pr or cmd); --set replaces it (lane.sh set --key targets);
#       on a DONE lane it restarts the lane with the new set (restart)
#   monitor.sh probe [--monitor M] [--name N] [--read R --parse P --test T --stage S --every SEC]
#                    [--limit SEC] [--observed FILE] [--value V] [--evidence E] [--production-ok WORDS] [--save]
#       runs probes, one JSON line each {probe, read, value, state, evidence, time[, stage, test,
#       cached]}; state ok, fail, error, refused or needs-approval. --monitor M without --read: the
#       probes of M's probes file (input probes, else <lane folder>/reports/M-probes.yaml), each
#       recorded in M's status file. A probe = read (cmd:, http: [GET|HEAD], file:, lane:, pr:, mcp:,
#       page:, panel: the graph panel's screen, its pane found at read time, graph: health the
#       engine's health as one stable JSON object, version 1: references/monitor.md), parse (exit, regex:RE, jq:PATH, json:PATH, text:STR, judge; default the output, the
#       HTTP status, the lane or PR state), test (== != < > <= >= contains matches exists, count OP N).
#       Every read passes the read-only guard first (src/probe.sh); a production target (production:
#       true, or a host on browser-forbid) needs production_ok, the user's words. Each probe stops at
#       --limit (default and most 60 s); a probe it ran itself runs again only after its interval
#       (every, default 30 s, never under HERDR_GRAPH_PROBE_MIN, 10 s). mcp:, page: and judge carry
#       what the agent saw (--observed FILE, --value with --evidence). Output masked. save: true
#       (--save, with --monitor M) writes the whole masked read, after the guard, to
#       <lane folder>/reads/M/<name>.txt (the one before it kept as <name>.1.txt; a file at most
#       256 KiB, its top kept; the folder at most 4 MiB, the oldest files go first); the line then
#       carries saved {path, bytes, sha256[, cut, read_bytes]} and the evidence only names the file.
#       With no parse the value of a cmd:, file: or panel: read is the sha256; http:, lane:, pr: and graph:
#       keep their own value (status, state, the health object). <name> is the probe name as a slug, with the checksum of the name
#       added when the name is not its own slug. Exit 0 every probe ok, 1 one failed or erred, 6 one
#       refused or needs approval.
#   monitor.sh guard --cmd CMD      the read-only guard's verdict on a command, never run: ALLOWED
#                                   (exit 0), REFUSED (6), NEEDS APPROVAL (7)
#   monitor.sh allow --cmd CMD --words WORDS
#       the user approved that exact command (NEEDS APPROVAL only, never a refused one): a
#       monitor_allow rule in <checkout>/.herdr-graph/settings.yaml. --cmd "panel:" approves reading
#       the graph panel for every pane id (an older rule "herdr pane read <id>" counts as it)
#   monitor.sh mask                 stdin to stdout with secrets masked
#   monitor.sh push --monitor M --stream S [--kind K] [--title T] [--unit U] [--format json|lines]
#                   [--level L] [--value V [--series ID]] [--retention-age Nh|Nd] [--from-read READ]
#       one batch of records (stdin, one a line; --value: one point, no stdin) into data stream S of
#       monitor lane M, for the data pane (src/stream.sh, references/monitor.md "Data streams"):
#       checked, cleaned of escape sequences, masked and capped; the lane's folder evicted to its
#       budget first, never refused for bytes. PUSHED n DROPPED m EVICTED k [(why: n, ...)] stream S,
#       lane <bytes> of <budget> bytes. Exit 0 all written, 3 some dropped, 2 usage, 4 a lock stays
#       busy (nothing written), 6 refused (no monitor lane, closed, bad stream id, stream cap with no
#       idle stream, lane limit). No lane file, no tick lock, no tick.
#       A marked lane (data rules, phase 5): with a declared.releases entry for M/S and --from-read READ (the
#       feeder's read, as declared), only numbers and the entry's labels pass (else PROTECTED TEXT, exit 6),
#       and the stream is released; else every text goes through the placeholders and the stream is
#       protected. Its class is in the stream's class.json.
#   monitor.sh streams --monitor M [--json]          id kind title records bytes updated dropped evicted;
#       a locked stream has "protected (<tags>)" in place of its kind and title (--json: locked, tags)
#   monitor.sh streams --monitor M --show S [--tail N]   meta, state and the last N records (50);
#       a locked stream is refused (exit 6), with the words of the data pane and none of its text
#   monitor.sh streams --monitor M --drop S          delete stream S (the monitor's own data)
#   monitor.sh finding raise --monitor M --id ID --symptom S --evidence E --action A --tier safe|user
#                            --confidence low|medium|high --undo U
#       one finding: an event monitor-finding (notify.sh) that wakes the orchestrator, never a NEEDS
#       YOU question; recorded in M's status file and appended to the findings file
#       <lane folder>/reports/M-findings.md. ALREADY while it waits for its route; raised again
#       after a route or an ack (the action did not work): a new round, a new event
#   monitor.sh finding route --monitor M --id ID --to act|user|dismiss --note TEXT [--class C] [--person REASON]
#                            [--second-opinion FILE --opinion agrees|disagrees]
#       the orchestrator's route. user: the NEEDS YOU question in the orchestrator's words (lane.sh
#       ask --kind finding), only with a --person reason (a digest line under AFK). act: recorded with decide.sh
#       (--class; a finding of tier user needs it), with AFK on and off; dismiss: the note. The monitor reads the route in its inbox.
#   monitor.sh finding ack --monitor M --id ID --did TEXT
#       the orchestrator says what it did; the monitor tests at its next check whether it worked
#   monitor.sh finding clear --monitor M --id ID --reason WHY
#       the monitor ends its own finding (it no longer holds), with the reason; an open question of
#       it is withdrawn. A finding only in the findings file (an older monitor) clears there too
#   monitor.sh tell --monitor M --text TEXT [--now]
#       a message from the orchestrator to the monitor; --now: report-now after it
#   monitor.sh inbox --monitor M    the unread messages (tell, route, ack), then marked read
#   monitor.sh status --monitor M   M's status file: each probe and stage, open findings and routes
#   monitor.sh report-now --monitor M [--final]
#       asks M's agent for a report at once (brief.sh send --steer); --final: for its final report
#       (the engine, once every target met its until or the user stopped it; once per run, never while
#       the agent works). On a DONE lane it restarts the lane: the new run's first check is the report
#   monitor.sh findings --monitor M --count
#       the open findings (findings_open_count in src/common.sh): each id of the findings file whose
#       last RAISED line has no CLEARED line, no ROUTED ... to dismiss line and no answered or
#       withdrawn finding question since. The one count of the panel, status.sh and view.json
#       (monitor.findings_open and monitor.open_findings)
#   monitor.sh stop --monitor M
#       the user's STOP of a MONITORING lane: .stop (lane.sh set --key stop, NOT WATCHING on any other
#       state), then the final report prompt; the engine moves the lane to DONE once the report is
#       recorded. With no live agent it writes the final report itself and records the node pass.
#       Open user questions stay open (under NEEDS YOU); a stuck question is withdrawn at DONE
#   monitor.sh restart --monitor M [--targets LIST] [--until COND]
#       a DONE lane back to MONITORING (lane.sh restart, one locked update), then a tick starts a new
#       run. UNTIL MET when every target still meets its until: it reports once and is DONE again
#   monitor.sh close --monitor M --yes
#       the user's CLOSE, from MONITORING or DONE. From MONITORING: a final report written by this
#       script when the agent wrote none (the check output and a copy of the findings file), then
#       lane.sh stop-close (DONE in one locked update); then engine.sh close --yes, which withdraws the
#       open questions. The findings file stays. Without --prepare it runs engine.sh close --yes, which
#       checks the pause first and runs this script with --prepare: a refused close restarts the
#       monitor, so it never stops it. --prepare (engine.sh close only): no close, only the move
# targets: lane names, pull request URLs, or "cmd: <read command>", separated by ";" or ",".
# The status file <lane folder>/M-status.json: {monitor, updated, probes: {N: {value, state, time,
# epoch, stage, evidence}}, findings: {ID: {state, round, tier, ..., route, note, did}}, inbox: [...]}.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/state.sh
. "$HERE/src/state.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

# shellcheck source=src/probe.sh
. "$HERE/src/probe.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/person.sh
. "$HERE/src/person.sh"
# shellcheck source=src/stream.sh
. "$HERE/src/stream.sh"
# shellcheck source=src/health.sh
. "$HERE/src/health.sh"

USAGE="monitor.sh check|sweep|until|targets|probe|guard|allow|mask|push|streams|finding raise|route|ack|clear|tell|inbox|status|report-now|findings|stop|restart|close [--repo DIR] [--monitor M] ..."
cmd="${1:-}"
[ -n "$cmd" ] || usage "$USAGE"
shift
sub=""
if [ "$cmd" = finding ]; then sub="${1:-}"; shift || true; fi
# the secret mask needs nothing else: stdin to stdout
if [ "$cmd" = mask ]; then probe_mask; exit 0; fi
repo="$(pwd)" mon="" limit="" set_to="" id="" text="" reason="" final=0 count=0 yes=0 prepare=0 new_targets="" new_until=""
psave=0 name="" pread="" pparse="" ptest="" pstage="" pevery="" observed="" pvalue="" pevidence="" prodok="" uwords=""
symptom="" action="" tier="" confidence="" undo="" to="" note="" did="" class="" opinion="" says="" person="" now_too=0
sid="" sfrom="" skind="" stitle="" sunit="" sfmt=json slevel=info sseries="" sage="" sshow="" stail=50 sdrop="" sjson=0
lanes=() prs=() cmds=()
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --monitor) need_value "$1" $#; mon="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lanes+=("$2"); shift 2 ;;
        --pr) need_value "$1" $#; prs+=("$2"); shift 2 ;;
        --cmd) need_value "$1" $#; cmds+=("$2"); shift 2 ;;
        --limit) need_value "$1" $#; limit="$2"; shift 2 ;;
        --set) need_value "$1" $#; set_to="$2"; shift 2 ;;
        --id) need_value "$1" $#; id="$2"; shift 2 ;;
        --text) need_value "$1" $#; text="$2"; shift 2 ;;
        --reason) need_value "$1" $#; reason="$2"; shift 2 ;;
        --final) final=1; shift ;;
        --count) count=1; shift ;;
        --yes) yes=1; shift ;;
        --prepare) prepare=1; shift ;;
        --targets) need_value "$1" $#; new_targets="$2"; shift 2 ;;
        --until) need_value "$1" $#; new_until="$2"; shift 2 ;;
        --name) need_value "$1" $#; name="$2"; shift 2 ;;
        --read) need_value "$1" $#; pread="$2"; shift 2 ;;
        --save) psave=1; shift ;;
        --parse) need_value "$1" $#; pparse="$2"; shift 2 ;;
        --test) need_value "$1" $#; ptest="$2"; shift 2 ;;
        --stage) need_value "$1" $#; pstage="$2"; shift 2 ;;
        --every) need_value "$1" $#; pevery="$2"; shift 2 ;;
        --observed) need_value "$1" $#; observed="$2"; shift 2 ;;
        --value) need_value "$1" $#; pvalue="$2"; shift 2 ;;
        --evidence) need_value "$1" $#; pevidence="$2"; shift 2 ;;
        --production-ok) need_value "$1" $#; prodok="$2"; shift 2 ;;
        --words) need_value "$1" $#; uwords="$2"; shift 2 ;;
        --symptom) need_value "$1" $#; symptom="$2"; shift 2 ;;
        --action) need_value "$1" $#; action="$2"; shift 2 ;;
        --tier) need_value "$1" $#; tier="$2"; shift 2 ;;
        --confidence) need_value "$1" $#; confidence="$2"; shift 2 ;;
        --undo) need_value "$1" $#; undo="$2"; shift 2 ;;
        --to) need_value "$1" $#; to="$2"; shift 2 ;;
        --note) need_value "$1" $#; note="$2"; shift 2 ;;
        --did) need_value "$1" $#; did="$2"; shift 2 ;;
        --class) need_value "$1" $#; class="$2"; shift 2 ;;
        --second-opinion) need_value "$1" $#; opinion="$2"; shift 2 ;;
        --opinion) need_value "$1" $#; says="$2"; shift 2 ;;
        --person) need_value "$1" $#; person="$2"; shift 2 ;;
        --now) now_too=1; shift ;;
        --stream) need_value "$1" $#; sid="$2"; shift 2 ;;
        --kind) need_value "$1" $#; skind="$2"; shift 2 ;;
        --title) need_value "$1" $#; stitle="$2"; shift 2 ;;
        --unit) need_value "$1" $#; sunit="$2"; shift 2 ;;
        --format) need_value "$1" $#; sfmt="$2"; shift 2 ;;
        --level) need_value "$1" $#; slevel="$2"; shift 2 ;;
        --series) need_value "$1" $#; sseries="$2"; shift 2 ;;
        --from-read) need_value "$1" $#; sfrom="$2"; shift 2 ;;
        --retention-age) need_value "$1" $#; sage="$2"; shift 2 ;;
        --show) need_value "$1" $#; sshow="$2"; shift 2 ;;
        --tail) need_value "$1" $#; stail="$2"; shift 2 ;;
        --drop) need_value "$1" $#; sdrop="$2"; shift 2 ;;
        --json) sjson=1; shift ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq yq git
if [ "$cmd" = probe ]; then
    case "$limit" in '') limit=60 ;; *[!0-9]* | 0) die "--limit must be a number of seconds" 2 ;; esac
    [ "$limit" -le 60 ] || die "--limit: a probe stops at 60 s at most" 2
fi
limit="${limit:-60}"
case "$limit" in '' | *[!0-9]* | 0) die "--limit must be a number of seconds" 2 ;; esac
repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2
dir="$(lane_dir "$repo")" || die "not a git repository: $repo" 2

lane_path() { # lane -> its file, open or closed, or nothing
    if [ -f "$dir/$1.yaml" ]; then printf '%s' "$dir/$1.yaml"
    elif [ -f "$dir/closed/$1.yaml" ]; then printf '%s' "$dir/closed/$1.yaml"; fi
}
# mon_file: mf, the monitor's lane file, and MON_UNTIL and MON_TARGETS, its inputs (a line break in
# one read as ";", which both readers split on), from one yq; this script never writes them
MON_MF="" MON_UNTIL="" MON_TARGETS=""
mon_file() {
    local pat=""
    [ -n "$mon" ] || usage "monitor.sh $cmd --monitor M [--repo DIR]"
    mf="$(lane_path "$mon")"
    [ -n "$mf" ] || die "NO LANE: $mon" 6
    [ "$MON_MF" != "$mf" ] || return 0
    { IFS= read -r pat; IFS= read -r MON_UNTIL; IFS= read -r MON_TARGETS; } < <(yq -r '(.pattern // "" | tostring | sub("\n"; " ")),
        (.inputs.until // "" | tostring | sub("\n"; ";")), (.inputs.targets // "" | tostring | sub("\n"; ";"))' "$mf" 2>/dev/null)
    [ "$pat" = monitor ] || die "NOT A MONITOR: lane $mon is no monitor lane" 6
    MON_MF="$mf"
}

# targets_of LIST: one "kind<TAB>value" line per target (lane, pr, cmd)
targets_of() {
    local piece p
    printf '%s\n' "$1" | tr ';' '\n' | while IFS= read -r piece; do
        piece="$(printf '%s' "$piece" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
        [ -n "$piece" ] || continue
        case "$piece" in
            cmd:*) printf 'cmd\t%s\n' "$(printf '%s' "${piece#cmd:}" | sed 's/^[[:space:]]*//')" ;;
            *) for p in $(printf '%s' "$piece" | tr ',' ' '); do
                   case "$p" in http://* | https://*) printf 'pr\t%s\n' "$p" ;; *) printf 'lane\t%s\n' "$p" ;; esac
               done ;;
        esac
    done
}
mon_targets() { mon_file; targets_of "$MON_TARGETS"; }

# the facts cache entry of a pull request URL (this repository's by number, another's by URL)
cache_pr() {
    jq -c --arg u "$1" '($u | capture("github\\.com/(?<o>[^/]+/[^/]+)/pull/(?<k>[0-9]+)")) as $m
        | (if ($m.o | ascii_downcase) == ((.repo // "") | ascii_downcase) then (.prs // {})[$m.k] else (.foreign // {})[$u] end) // empty' \
        "$dir/gh-facts.json" 2>/dev/null
}
checks_line() { # PR json -> "name: result, ..."
    jq -r '[(.statusCheckRollup // [])[] | "\(.name // .context // "?"): \((.conclusion // "") | if . == "" then null else . end // .state // .status // "?")"]
        | if length == 0 then "none known" else join(", ") end' <<<"$1" 2>/dev/null
}

AGENTS="[]"
agents_load() {
    herdr_bin || return 0
    AGENTS="$(agent_list_memo 2>/dev/null | jq -c '[(.result.agents // [])[]? | {name: (.name // ""), status: (.agent_status // "?"), pane: (.pane_id // "")}]' 2>/dev/null)" || AGENTS="[]"
    [ -n "$AGENTS" ] || AGENTS="[]"
}

lane_block() { # lane
    local l="$1" f lj v a st pane
    f="$(lane_path "$l")"
    printf '== lane %s ==\n' "$l"
    [ -n "$f" ] || { printf 'no lane file (open or closed)\n\n'; return 0; }
    lj="$(read_json "$f" 2>/dev/null)" || { printf 'lane file unreadable: %s\n\n' "$f"; return 0; }
    v="$(jq -c --arg l "$l" '[.[]? | select(.lane == $l)][0] // {}' "$dir/view.json" 2>/dev/null)" || v="{}"
    [ -n "$v" ] || v="{}"
    jq -r --argjson v "$v" --argjson ag "$AGENTS" '
        "pattern: \(.pattern // "?")  state: \(.state // "?") since \(.state_since // "?"): \(.state_reason // "")",
        "nodes: " + ([. as $l | (.graph // {}) | keys_unsorted[] | . as $n
            | "\($n) \($l.nodes[$n].status // "waiting")\(if ($l.nodes[$n].result // "") != "" then "/" + $l.nodes[$n].result else "" end)\(if ($l.nodes[$n].agent // "") != "" then " (" + $l.nodes[$n].agent + ")" else "" end)"] | join(", ")),
        # who works now: a running gate, a working agent, else nobody
        ([($v.nodes // [])[] | select(.status == "running")] as $run
         | [$run[] | select(.gate != null and ((.gate.finished // false) | not)) | "gate \(.node) (\(.progress // "running"))"]
           + [$run[] | (.agent // "") as $a | select($a != "") | ([$ag[] | select(.name == $a)][0].status // .live // "?") as $s
              | select($s == "working") | "agent \($a) (\(.node))"]
         | "works now: " + (if length == 0 then "nobody" else join("; ") end)),
        ([($v.nodes // [])[] | select((.progress // "") != "") | "\(.node): \(.progress)"] | if length > 0 then "progress: " + join("; ") else empty end),
        "history:", ((.history // [])[-5:][] | "  " + .),
        "panel: \($v.section // "?")" + (if ($v.question // "") != "" then " · asks: \($v.question)" else "" end)
            + (if ($v.stuck // "") != "" then " · stuck: \($v.stuck)" else "" end),
        (($v.attention // [])[] | "  ! " + .)' <<<"$lj"
    printf 'why: %s\n' "$(bash "$HERE/engine.sh" why --lane "$l" --repo "$repo" 2>&1 | tr '\n' ' ')"
    # each agent of the lane: its Herdr status and its last pane lines
    while IFS= read -r a; do
        [ -n "$a" ] || continue
        st="$(jq -r --arg a "$a" '[.[] | select(.name == $a)][0].status // "not in herdr agent list"' <<<"$AGENTS")"
        pane="$(jq -r --arg a "$a" '[.[] | select(.name == $a)][0].pane // ""' <<<"$AGENTS")"
        printf 'agent %s: %s%s\n' "$a" "$st" "${pane:+ (pane $pane)}"
        [ -z "$pane" ] || hx pane read "$pane" --source recent --lines 6 2>/dev/null | sed 's/^/  | /'
    done < <(jq -r '[(.nodes // {})[] | .agent // empty | select(. != "")] | unique[]' <<<"$lj")
    if [ -n "$(jq -r '.facts.pr.url // .pr // ""' <<<"$lj")" ]; then pr_line "$(jq -r '.facts.pr.url // .pr' <<<"$lj")" "$(jq -c '.facts.pr // {}' <<<"$lj")"; fi
    printf '\n'
}
pr_line() { # url [lane facts json]
    local c
    c="$(cache_pr "$1")"
    [ -n "$c" ] || c="${2:-}"
    if [ -z "$c" ] || [ "$c" = "{}" ]; then printf 'pr %s: no facts cached\n' "$1"; return 0; fi
    printf 'pr %s: %s%s mergeable %s; checks: %s\n' "$1" "$(jq -r '.state // "?"' <<<"$c")" \
        "$(jq -r 'if .isDraft == true then " draft" else "" end' <<<"$c")" "$(jq -r '.mergeable // "?"' <<<"$c")" "$(checks_line "$c")"
}

do_check() {
    local k v out tf
    agents_load
    while IFS=$'\t' read -r k v; do
        case "$k" in
            lane) lane_block "$v" ;;
            pr) printf '== pr %s ==\n' "$v"; pr_line "$v"; printf '\n' ;;
            cmd)
                # a cmd target is a probe: the read-only guard first, the per-probe limit, masked
                printf '== cmd %s ==\n' "$(mask_text "$v")"
                if ! out="$(probe_reach "cmd: $v")"; then printf '  | %s\n' "$out"
                elif out="$(probe_guard "$v" "$repo")"; then
                    tf="$(mktemp "${TMPDIR:-/tmp}/monitor-cmd.XXXXXX")" || continue
                    probe_limited 60 "$tf" bash -c "$v"
                    [ $? -ne 124 ] || printf 'TIMEOUT after 60s\n' >>"$tf"
                    probe_mask <"$tf" | tail -n 20 | sed 's/^/  | /'
                    rm -f "$tf"
                else printf '  | %s\n' "$out"; fi
                printf '\n' ;;
        esac
    done < <(
        [ -z "$mon" ] || mon_targets
        for v in ${lanes[@]+"${lanes[@]}"}; do printf 'lane\t%s\n' "$v"; done
        for v in ${prs[@]+"${prs[@]}"}; do printf 'pr\t%s\n' "$v"; done
        for v in ${cmds[@]+"${cmds[@]}"}; do printf 'cmd\t%s\n' "$v"; done)
    # the probes of the monitor lane, each through the guard (monitor.sh probe)
    if [ -n "$mon" ] && [ -f "$(probes_file)" ]; then printf "== probes ==\n"; do_probe; printf "\n"; fi
    return 0
}

# run_limited SECONDS FUNCTION: the function in the background, stopped (with its children) at the limit
run_limited() {
    local lim="$1" fn="$2" pid w rc
    "$fn" &
    pid=$!
    # the marker is written before the kill: written after it, the caller (woken by the kill) could
    # stop this watchdog between the two, and a run stopped at its limit looked like one that ended
    ( sleep "$lim" & s=$!; trap 'kill "$s" 2>/dev/null; exit 0' TERM; wait "$s"
      : >"$TMPF"; pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null ) &
    w=$!
    wait "$pid"; rc=$?
    kill -TERM "$w" 2>/dev/null; wait "$w" 2>/dev/null
    return "$rc"
}

until_cond() { # target -> its condition
    local u="$1" t="$2" def="merged-or-closed" piece k c
    case "$u" in '' | none) printf '%s' "$def"; return ;; esac
    while IFS= read -r piece; do
        piece="$(printf '%s' "$piece" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
        [ -n "$piece" ] || continue
        case "$piece" in
            *=*) k="${piece%%=*}" c="${piece#*=}"
                 k="$(printf '%s' "$k" | sed 's/[[:space:]]*$//')"
                 [ "$k" != "$t" ] || { printf '%s' "$(printf '%s' "$c" | sed 's/^[[:space:]]*//')"; return; } ;;
            *) def="$piece" ;;
        esac
    done < <(printf '%s\n' "$u" | tr ';' '\n')
    printf '%s' "$def"
}

do_until() {
    local u k v c f lj st prs node all=0 any=0 ev met
    mon_file
    u="$MON_UNTIL"
    while IFS=$'\t' read -r k v; do
        [ -n "$k" ] || continue
        any=1 met=0 ev=""
        c="$(until_cond "$u" "$v")"
        case "$c" in
            time\ *)
                if jq -en --arg t "${c#time }" 'now >= ($t | fromdate)' >/dev/null 2>&1; then met=1 ev="it is past ${c#time }"; else ev="not yet ${c#time }"; fi ;;
            *)
                case "$k" in
                    lane)
                        f="$(lane_path "$v")"
                        if [ -z "$f" ]; then ev="no lane file"
                        else
                            lj="$(read_json "$f" 2>/dev/null)" || lj="{}"
                            st="$(jq -r '.state // ""' <<<"$lj")" prs="$(jq -r '.facts.pr.state // ""' <<<"$lj")"
                            case "$f" in */closed/*) st=closed ;; esac
                            ev="state $st${prs:+, PR $prs}"
                            case "$c" in
                                merged) { [ "$prs" = MERGED ] || [ "$st" = merged ]; } && met=1 ;;
                                closed) { [ "$st" = closed ] || [ "$prs" = CLOSED ]; } && met=1 ;;
                                merged-or-closed) case "$st:$prs" in merged:* | done:* | closed:* | *:MERGED | *:CLOSED) met=1 ;; esac ;;
                                node\ *\ passed)
                                    node="${c#node }" node="${node% passed}"
                                    jq -e --arg n "$node" '(.nodes[$n].status // "") == "skipped" or ((.nodes[$n].status // "") == "done" and (.nodes[$n].result // "") == "pass")' >/dev/null <<<"$lj" && met=1
                                    ev="$ev, node $node $(jq -r --arg n "$node" '"\(.nodes[$n].status // "absent")/\(.nodes[$n].result // "")"' <<<"$lj")" ;;
                                *) ev="unknown condition" ;;
                            esac
                        fi ;;
                    pr)
                        prs="$(cache_pr "$v" | jq -r '.state // ""' 2>/dev/null)"
                        ev="PR ${prs:-facts not cached}"
                        case "$c:$prs" in merged:MERGED | closed:CLOSED | merged-or-closed:MERGED | merged-or-closed:CLOSED) met=1 ;; esac ;;
                    cmd) ev="a cmd target ends only by time" ;;
                esac ;;
        esac
        if [ "$met" -eq 1 ]; then printf 'MET %s %s: %s\n' "$v" "$c" "$ev"; else printf 'OPEN %s %s: %s\n' "$v" "$c" "$ev"; all=1; fi
    done < <(mon_targets)
    [ "$any" -eq 1 ] && [ "$all" -eq 0 ]
}

do_sweep() {
    local watched="" k v
    if [ -n "$mon" ]; then
        watched=" $mon "
        while IFS=$'\t' read -r k v; do [ "$k" != lane ] || watched="$watched$v "; done < <(mon_targets)
    fi
    [ -f "$dir/view.json" ] || { printf 'SWEEP no view.json yet (no tick has run)\n'; return 0; }
    jq -r --arg w "$watched" '[.[]? | select((.status // "open") == "open" and ((.section // "") | IN("done", "closed") | not))] as $open
        | [$open[] | .lane as $n | select(($w | contains(" \($n) ")) | not)
            | ([(.attention // [])[] | select(test("stopped without a RESULT line|is gone|gate process|no gate output|needs manual intervention|‼ orchestrator:"))]
               + (if (.stuck // "") != "" then ["stuck: \(.stuck)"] else [] end)) as $s
            | select(($s | length) > 0) | "OUTSIDE \(.lane) (\(.section // "?")): \($s | join("; "))"] as $hits
        | if ($hits | length) == 0 then "SWEEP clean (\($open | length) open lanes)" else $hits[] end' "$dir/view.json"
}

findings_file() { printf '%s' "$dir/reports/$mon-findings.md"; }
# finding_question FINDING-JSON ID ROUND NOTE: the user-facing text of a finding question, in plain
# sections: what is wrong, why it matters, numbered options (recommended first), short details and
# a pointer to the full record. The raw fields stay in the status file and the findings file.
finding_question() {
    jq -r --arg id "$2" --arg r "$3" --arg n "$4" --arg mon "$mon" --arg ff "$(findings_file)" '
        def cut($k): if length > $k then .[0:$k - 1] + "…" else . end;
        def none: (. // "" | ascii_downcase | gsub("^\\s+|[\\s.]+$"; "")) as $x | ($x == "" or $x == "none" or $x == "-");
        (.action // "") as $a
        | ([(.evidence // "") | splits("\n| \\| |; ")] | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0))) as $ev
        | (if ($a | none) then ["start a fix lane: a lane finds and fixes the cause", "dismiss: close the finding, nothing changes"]
           else ["fix it (recommended): \($a | cut(200))", "watch it longer: the monitor raises it again if it still holds", "dismiss: close the finding, nothing changes"] end) as $o
        | "Finding \($id) needs your decision (monitor \($mon), round \($r)).",
          "",
          "What is wrong: \(.symptom // "" | cut(300))",
          "Why it matters: \(if .tier == "user" then "only you can decide this, because the fix changes something outside the lanes." else "the work it watches may stall or go wrong until someone acts." end)",
          "",
          "What we can do (answer with the number or the option text):",
          ($o | to_entries[] | "\(.key + 1). \(.value)"),
          "",
          "Details:",
          ($ev[0:2][] | "- \(cut(120))"),
          "- confidence \(.confidence // "unknown"), tier \(.tier // "unknown"), undo: \(.undo // "none" | cut(80))\(if $n != "" then "; note: \($n | gsub("\n"; " ") | cut(160))" else "" end)",
          "Full evidence: \($ff) (finding \($id), round \($r))."' <<<"$1"
}
# finding_options FINDING-JSON: the --option arguments of the question, one label a line (lane.sh ask)
finding_options() {
    jq -r '(.action // "" | ascii_downcase | gsub("^\\s+|[\\s.]+$"; "")) as $x
        | if ($x == "" or $x == "none" or $x == "-") then "start a fix lane", "dismiss" else "fix it (recommended)", "watch it longer", "dismiss" end' <<<"$1"
}
finding_append() { # line
    local ff
    ff="$(findings_file)"
    mkdir -p "$dir/reports"
    [ -f "$ff" ] || printf '# Findings of monitor lane %s\n\nAppend-only. Each finding: symptom | evidence | proposed action (tier, confidence) | undo, then its route and what was done. A fix lane may take this file as its brief.\n\n' "$mon" >"$ff"
    printf '%s\n' "$1" >>"$ff"
}

# --- the status file: <lane folder>/M-status.json, written under a lock (the monitor and the
# orchestrator both write it) ---
status_file() { printf '%s' "$dir/$mon-status.json"; }
status_read() { jq -c 'objects' "$(status_file)" 2>/dev/null || printf '{}'; }
status_lock() {
    local l n=0
    l="$(status_file).lock"
    until lock_mkdir "$l"; do
        # a lock older than 30 s is left by a stopped writer
        if [ -n "$(find "$l" -maxdepth 0 -mmin +0.5 2>/dev/null)" ]; then rm -rf "${l:?}"; continue; fi
        n=$((n + 1))
        [ "$n" -lt 100 ] || die "BUSY: the status file of $mon stays locked ($l)" 1
        sleep 0.1
    done
}
status_unlock() { rm -rf "$(status_file).lock"; }
# status_update JQ [ARGS...]: one change of the status file
status_update() {
    local prog="$1" sf cur new
    shift
    sf="$(status_file)"
    status_lock
    cur="$(status_read)"
    [ -n "$cur" ] || cur='{}'
    new="$(jq -c --arg mon "$mon" --arg now "$(now)" "$@" ". + {monitor: \$mon, updated: \$now} | $prog" <<<"$cur")" || { status_unlock; die "the status file of $mon could not be written" 1; }
    printf '%s\n' "$new" >"$sf.tmp" && mv "$sf.tmp" "$sf"
    status_unlock
}
mask_text() { printf '%s' "$1" | probe_mask; }

# --- probes ---
probes_file() { # the probes file of the monitor lane: its input probes, else the default
    local p top
    p="$(yq -r '.inputs.probes // ""' "$mf")"
    if [ -z "$p" ] || [ "$p" = none ]; then printf '%s' "$dir/reports/$mon-probes.yaml"; return; fi
    case "$p" in /*) printf '%s' "$p" ;; *) top="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)"; printf '%s/%s' "${top:-$repo}" "$p" ;; esac
}

# probe_line SPEC-JSON VALUE STATE EVIDENCE: the JSON line of one probe; every field masked (the name,
# the read and the test too: they reach stdout and the status file)
probe_line() {
    local ms k
    ms="$1"
    for k in name read test stage; do
        ms="$(jq -c --arg k "$k" --arg m "$(jq -r --arg k "$k" '.[$k] // "" | tostring' <<<"$1" | probe_mask)" 'if (.[$k] // "") != "" then .[$k] = $m else . end' <<<"$ms")"
    done
    jq -cn --argjson s "$ms" --arg v "$(mask_text "$2")" --arg st "$3" --arg e "$(mask_text "$4" | tail -n 20 | cut -c1-400)" --arg t "$(now)" --argjson ep "$(date +%s)" --arg sv "${PROBE_SAVED:-}" \
        '{probe: $s.name, read: $s.read, value: $v, state: $st, evidence: $e, time: $t, epoch: $ep}
         + (if ($s.stage // "") != "" then {stage: $s.stage} else {} end)
         + (if ($s.test // "") != "" then {test: $s.test} else {} end)
         + (if $sv != "" then {saved: ($sv | fromjson)} else {} end)'
}

url_of() { printf '%s' "$1" | grep -Eo 'https?://[^[:space:]"'"'"']+' | head -1; }

# probe_save NAME TEXT: the whole masked read to <lane folder>/reads/<monitor>/<slug>.txt (the slug of
# the masked name, plus its checksum when the name is not its own slug), the file
# before it kept as <name>.1.txt; the file capped at PROBE_SAVE_FILE_MAX bytes (its top kept), the
# folder at PROBE_SAVE_DIR_MAX (the oldest files go first, never the new one). Never through a link:
# a reads folder that is a link is refused, a link at a file's place is replaced. Sets PROBE_SAVED
# (the JSON {path, bytes, sha256[, cut, read_bytes]}) and PROBE_SAVED_EV (the short evidence); 1 with
# PROBE_SAVED_EV the reason when it cannot save.
PROBE_SAVE_FILE_MAX=262144 PROBE_SAVE_DIR_MAX=4194304
[ -z "${HERDR_GRAPH_TEST_RUN:-}" ] || {
    PROBE_SAVE_FILE_MAX="${HERDR_GRAPH_PROBE_SAVE_FILE_MAX:-$PROBE_SAVE_FILE_MAX}"
    PROBE_SAVE_DIR_MAX="${HERDR_GRAPH_PROBE_SAVE_DIR_MAX:-$PROBE_SAVE_DIR_MAX}"
}
sha256_of() { # file -> its sha256 in hex, or "unknown"
    local h=""
    if command -v sha256sum >/dev/null 2>&1; then h="$(sha256sum "$1" 2>/dev/null | cut -d' ' -f1)"
    elif command -v shasum >/dev/null 2>&1; then h="$(shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1)"; fi
    printf '%s' "${h:-unknown}"
}
probe_save() {
    local nm mn rd="$dir/reads" ld f tmp all bytes sha total old x
    PROBE_SAVED="" PROBE_SAVED_EV=""
    [[ "$mon" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] && [[ "$mon" != *..* ]] || { PROBE_SAVED_EV="no reads folder for the lane name $mon"; return 1; }
    mn="$(printf '%s' "$1" | probe_mask)"
    nm="$(printf '%s' "$mn" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sed -e 's/[^a-z0-9_-][^a-z0-9_-]*/-/g' -e 's/^[-_]*//' | cut -c1-64 | LC_ALL=C sed -e 's/-*$//')"
    nm="${nm:-read}"
    # a name that is not its own slug gets the checksum of the name: two names never share a file
    [ "$nm" = "$mn" ] || nm="$nm-$(printf '%s' "$mn" | cksum | cut -d' ' -f1)"
    ld="$rd/$mon"
    for x in "$rd" "$ld"; do
        if [ -L "$x" ]; then PROBE_SAVED_EV="$x is a link: a read is never written through it"; return 1; fi
        [ -d "$x" ] || mkdir "$x" 2>/dev/null || { PROBE_SAVED_EV="the reads folder $x could not be made"; return 1; }
        [ ! -L "$x" ] || { PROBE_SAVED_EV="$x is a link: a read is never written through it"; return 1; }
    done
    f="$ld/$nm.txt"
    tmp="$(mktemp "$ld/.$nm.tmp.XXXXXX")" || { PROBE_SAVED_EV="no temporary file in $ld"; return 1; }
    printf '%s\n' "$2" | probe_mask >"$tmp" || { rm -f "$tmp"; PROBE_SAVED_EV="the read could not be written to $ld"; return 1; }
    all="$(wc -c <"$tmp" | tr -d ' ')"
    if [ "$all" -gt "$PROBE_SAVE_FILE_MAX" ]; then
        if ! { head -c "$PROBE_SAVE_FILE_MAX" "$tmp" >"$tmp.cut" && mv -f "$tmp.cut" "$tmp"; }; then
            rm -f "$tmp" "$tmp.cut"; PROBE_SAVED_EV="the read could not be cut in $ld"; return 1
        fi
    fi
    # one older copy; a link at either place is replaced, never followed
    if [ -L "$f" ]; then rm -f "$f"
    elif [ -f "$f" ]; then mv -f "$f" "$ld/$nm.1.txt"; fi
    mv -f "$tmp" "$f" || { rm -f "$tmp"; PROBE_SAVED_EV="the read could not be moved to $f"; return 1; }
    # the folder cap: the oldest regular files go first, hidden ones too (a temporary file a killed
    # run left behind), never the new one
    total="$(find "$ld" -type f -exec wc -c {} + 2>/dev/null | awk '$2 != "total" {s += $1} END {printf "%d", s}')"
    while [ "${total:-0}" -gt "$PROBE_SAVE_DIR_MAX" ]; do
        old=""
        while IFS= read -r x; do
            [ -f "$ld/$x" ] && [ ! -L "$ld/$x" ] && [ "$ld/$x" != "$f" ] || continue
            old="$ld/$x"; break
        done < <(ls -1Atr "$ld" 2>/dev/null)
        [ -n "$old" ] || break
        total=$((total - $(wc -c <"$old" | tr -d ' ')))
        rm -f "$old"
    done
    bytes="$(wc -c <"$f" | tr -d ' ')" sha="$(sha256_of "$f")"
    PROBE_SAVED="$(jq -cn --arg p "$f" --argjson b "$bytes" --arg h "$sha" --argjson a "$all" \
        '{path: $p, bytes: $b, sha256: $h} + (if $a > $b then {cut: true, read_bytes: $a} else {} end)')"
    PROBE_SAVED_EV="saved $f: $bytes bytes, sha256 $sha"
    [ "$all" -le "$bytes" ] || PROBE_SAVED_EV="$PROBE_SAVED_EV (cut at $PROBE_SAVE_FILE_MAX of $all bytes)"
}

# probe_one SPEC-JSON: run one probe; prints its JSON line
probe_one() {
    local s="$1" pname pr kind arg parse test lim every prod pok url why out rc txt val cnt ec tmp last mustrun=1 v failed="" save ev
    PROBE_SAVED=""
    pname="$(jq -r '.name // ""' <<<"$s")" pr="$(jq -r '.read // ""' <<<"$s")"
    parse="$(jq -r '.parse // ""' <<<"$s")" test="$(jq -r '.test // ""' <<<"$s")"
    lim="$(jq -r '.limit // 60' <<<"$s")" every="$(jq -r '.every // 30' <<<"$s")"
    prod="$(jq -r '.production // false' <<<"$s")" pok="$(jq -r '.production_ok // ""' <<<"$s")"
    save="$(jq -r 'if has("save") then .save | tostring else "false" end' <<<"$s")"
    case "$save" in true | false) ;; *) probe_line "$s" "" error "save is true or false, never a path: the read goes to the monitor lane's reads folder"; return ;; esac
    [ "$save" = false ] || [ -n "$mon" ] || { probe_line "$s" "" error "save needs a monitor lane (--monitor M): the read goes to its reads folder"; return; }
    case "$lim" in '' | *[!0-9]* | 0) lim=60 ;; esac
    [ "$lim" -le 60 ] || lim=60
    case "$every" in '' | *[!0-9]*) every=30 ;; esac
    [ "$every" -ge "${HERDR_GRAPH_PROBE_MIN:-10}" ] || every="${HERDR_GRAPH_PROBE_MIN:-10}"
    kind="${pr%%:*}" arg="$(printf '%s' "${pr#*:}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    [ "$kind" != "$pr" ] || { probe_line "$s" "" error "no read kind: write cmd:, http:, file:, lane:, pr:, mcp:, page:, panel: or graph: health"; return; }
    # a production target needs the user's words (production: true, or a host on browser-forbid)
    url="$(url_of "$arg")"
    why=""
    if [ "$prod" = true ]; then why="a production target"
    elif [ -n "$url" ] && why="$(url_forbidden "$url" "$repo")"; then why="a production target ($why)"
    else why=""; fi
    if [ -n "$why" ] && [ -z "$pok" ]; then probe_line "$s" "" refused "$why: it needs the user's words (production_ok, or --production-ok)"; return; fi
    # the data rules: before setup, no read of an outside system (src/probe.sh probe_reach)
    case "$kind" in cmd | http | mcp | page) out="$(probe_reach "$kind: $arg")" || { probe_line "$s" "" refused "$out"; return; } ;; esac
    # the data rules, phase 5: a read that reaches a marked system marks the lane before it runs, and
    # runs only on a profile that may handle the mark (src/probe.sh probe_mark)
    PROBE_TAGS=""
    case "$kind" in cmd | http | mcp | page) probe_mark "$kind: $arg" "$mon/$pname" "$mon" "$repo" || { probe_line "$s" "" refused "$PROBE_MARK_WHY"; return; } ;; esac
    # what the agent saw: mcp:, page: and judge take it, never a read of monitor.sh's own
    case "$kind" in mcp | page) mustrun=0 ;; esac
    [ "$parse" != judge ] || mustrun=0
    if [ "$mustrun" -eq 1 ] && [ -n "$mon" ] && [ -n "$pname" ]; then
        # the status file keys each probe by its name (do_probe): the cached record gets it back
        last="$(status_read | jq -c --arg n "$(mask_text "$pname")" '.probes[$n] // empty | {probe: $n} + .')"
        if [ -n "$last" ] && [ $(( $(date +%s) - $(jq -r '.epoch // 0' <<<"$last") )) -lt "$every" ]; then
            jq -c '. + {cached: true}' <<<"$last"; return
        fi
    fi
    tmp="$(mktemp "${TMPDIR:-/tmp}/monitor-probe.XXXXXX")" || die "no temporary file"
    rc=0 txt="" val="" cnt=""
    case "$kind" in
        cmd)
            out="$(probe_guard "$arg" "$repo")"; ec=$?
            case "$ec" in
                6) rm -f "$tmp"; probe_line "$s" "" refused "$out"; return ;;
                7) rm -f "$tmp"; probe_line "$s" "" needs-approval "$out"; return ;;
            esac
            probe_run_cmd "$lim" "$tmp" "$arg"; rc="$PROBE_RC" failed="$PROBE_FAILED"
            txt="$(cat "$tmp")" ;;
        http)
            local method=GET
            case "$arg" in GET\ * | HEAD\ * | POST\ * | PUT\ * | PATCH\ * | DELETE\ * | OPTIONS\ * | get\ * | head\ * | post\ * | put\ * | patch\ * | delete\ *)
                method="$(printf '%s' "${arg%% *}" | tr '[:lower:]' '[:upper:]')"; arg="$(printf '%s' "${arg#* }" | sed 's/^[[:space:]]*//')" ;; esac
            case "$method" in GET | HEAD) ;; *) rm -f "$tmp"; probe_line "$s" "" refused "http $method: GET or HEAD only"; return ;; esac
            [[ "$arg" =~ ^https?://[^[:space:]]+$ ]] || { rm -f "$tmp"; probe_line "$s" "" error "not an http(s) URL: $arg"; return; }
            if [ "$method" = HEAD ]; then probe_limited "$lim" "$tmp" curl -sS -I -m "$lim" -w '\n__HTTP_STATUS__%{http_code}' "$arg"; rc=$?
            else probe_limited "$lim" "$tmp" curl -sS -X GET -m "$lim" -w '\n__HTTP_STATUS__%{http_code}' "$arg"; rc=$?; fi
            txt="$(sed 's/__HTTP_STATUS__[0-9]*$//' "$tmp")"
            val="$(grep -o '__HTTP_STATUS__[0-9]*' "$tmp" | tail -1 | sed 's/__HTTP_STATUS__//')" ;;
        file)
            local fp="$arg" top
            case "$fp" in /*) ;; *) top="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)"; fp="${top:-$repo}/$fp" ;; esac
            if probe_secret_path "$arg" || { [ -e "$fp" ] && probe_secret_path "$(probe_resolve "$fp")"; }; then rm -f "$tmp"; probe_line "$s" "" refused "$arg looks like a secret or credential file (by name or by link): never read"; return; fi
            [ -f "$fp" ] || { rm -f "$tmp"; probe_line "$s" "" error "no such file: $arg"; return; }
            txt="$(head -c 1000000 "$fp")" ;;
        lane)
            local lf
            lf="$(lane_path "$arg")"
            [ -n "$lf" ] || { rm -f "$tmp"; probe_line "$s" "" error "no lane $arg"; return; }
            txt="$(read_json "$lf" 2>/dev/null)" || txt="{}"
            val="$(jq -r '.state // ""' <<<"$txt")"
            case "$lf" in */closed/*) val=closed ;; esac ;;
        pr)
            txt="$(cache_pr "$arg")"
            [ -n "$txt" ] || { rm -f "$tmp"; probe_line "$s" "" error "no facts cached for $arg"; return; }
            val="$(jq -r '.state // ""' <<<"$txt")" ;;
        mcp)
            probe_mcp_verdict "$arg"
            if [ "$PROBE_V" = approve ]; then
                local rule ok=0
                while IFS= read -r rule; do [ "$rule" != "mcp: $arg" ] || ok=1; done < <(probe_allow_rules "$repo")
                [ "$ok" -eq 1 ] || { rm -f "$tmp"; probe_line "$s" "" needs-approval "NEEDS APPROVAL mcp: $arg: $PROBE_WHY; the user approves it once (monitor.sh allow --cmd \"mcp: $arg\")"; return; }
            elif [ "$PROBE_V" = refuse ]; then rm -f "$tmp"; probe_line "$s" "" refused "$PROBE_WHY"; return; fi ;;
        page)
            [[ "$arg" =~ ^https?://[^[:space:]]+$ ]] || { rm -f "$tmp"; probe_line "$s" "" error "not an http(s) URL: $arg"; return; } ;;
        panel)
            # the graph panel's screen: its pane found now in herdr pane list (a restart gives it a
            # new id), read with herdr pane read; one approval (panel:) for every pane id
            local pl pid
            probe_panel_kind "$arg" || { rm -f "$tmp"; probe_line "$s" "" refused "REFUSED $pr: $PROBE_WHY"; return; }
            # the data rules, phase 5: while the panel reveals a protected stream, its screen is not read
            probe_revealed && { rm -f "$tmp"; probe_line "$s" "" refused "REFUSED $pr: the panel shows a revealed protected stream now (data-reveal); read it again after the reveal ends"; return; }
            probe_panel_approved "$repo" || { rm -f "$tmp"; probe_line "$s" "" needs-approval "NEEDS APPROVAL $pr: reading the graph panel's screen; the user approves it once, for every pane id (monitor.sh allow --cmd \"panel:\")"; return; }
            pl="$(hx pane list 2>&1)" || { rm -f "$tmp"; probe_line "$s" "" error "herdr pane list failed: $(printf '%s' "$pl" | head -c 300)"; return; }
            pid="$(printf '%s' "$pl" | probe_panel_pane)"
            [ -n "$pid" ] || { rm -f "$tmp"; probe_line "$s" "" error "no graph panel runs: herdr pane list has no pane titled $PROBE_PANEL_TITLE in this plugin's folder"; return; }
            # the whole screen: a bare herdr pane read gives only the last part of a tall pane
            probe_limited "$lim" "$tmp" hx pane read "$pid" --lines "$(printf '%s' "$pl" | probe_panel_rows "$pid")"; rc=$?
            txt="$(cat "$tmp")"
            [ "$rc" -eq 0 ] || [ "$rc" -eq 124 ] || { rm -f "$tmp"; probe_line "$s" "" error "herdr pane read $pid failed (exit $rc): $(printf '%s' "$txt" | tail -n 3)"; return; } ;;
        graph)
            # the engine's health as one stable JSON object (src/health.sh): no path, no command
            probe_graph_kind "$arg" || { rm -f "$tmp"; probe_line "$s" "" refused "REFUSED $pr: $PROBE_WHY"; return; }
            txt="$(graph_health_json "$repo")" || { rm -f "$tmp"; probe_line "$s" "" error "graph: health could not be read for $repo"; return; }
            val="$txt" ;;
        *) rm -f "$tmp"; probe_line "$s" "" error "unknown read kind $kind: write cmd:, http:, file:, lane:, pr:, mcp:, page:, panel: or graph: health"; return ;;
    esac
    if [ "$mustrun" -eq 0 ]; then
        if [ -n "$observed" ]; then txt="$(head -c 1000000 "$observed" 2>/dev/null)" || { rm -f "$tmp"; die "no such file: --observed $observed" 2; }; fi
        [ "$parse" != judge ] || [ -n "$pvalue" ] || { rm -f "$tmp"; die "judge needs --value, the agent's verdict, with --evidence or --observed" 2; }
        [ "$parse" != judge ] || [ -n "$pevidence" ] || [ -n "$observed" ] || { rm -f "$tmp"; die "judge needs evidence: --evidence TEXT or --observed FILE" 2; }
        [ -n "$txt" ] || [ -n "$pvalue" ] || { rm -f "$tmp"; die "$kind: needs what the agent saw: --observed FILE or --value V" 2; }
        [ -n "$txt" ] || txt="$pevidence"
    fi
    rm -f "$tmp"
    if [ "$rc" -eq 124 ]; then
        if [ -n "$PROBE_TAGS" ]; then probe_line "$s" "" error "TIMEOUT after ${lim}s; protected ($PROBE_TAGS): the read is not kept"
        else probe_line "$s" "" error "TIMEOUT after ${lim}s; $(printf '%s' "$txt" | tail -n 5)"; fi
        return
    fi
    # save: the whole masked read to a file; the line keeps only its path, size and hash
    ev="$txt"
    # a marked read: the saved file holds the read through the placeholders, and the line only a pointer
    if [ -n "$PROBE_TAGS" ]; then
        local stxt
        stxt="$(printf '%s' "$txt" | probe_scrub)" || { probe_line "$s" "" error "the scrub of a protected read failed: nothing is kept"; return; }
        ev="protected ($PROBE_TAGS): the read is not kept in the line"
        if [ "$save" = true ]; then
            probe_save "$pname" "$stxt" || { probe_line "$s" "" error "save: $PROBE_SAVED_EV"; return; }
            ev="protected ($PROBE_TAGS): see reads/$mon/$(basename "$(jq -r .path <<<"$PROBE_SAVED")")"
        fi
        failed="${failed:+$(printf '%s' "$failed" | probe_scrub)}"
    elif [ "$save" = true ]; then
        probe_save "$pname" "$txt" || { probe_line "$s" "" error "save: $PROBE_SAVED_EV"; return; }
        ev="$PROBE_SAVED_EV"
    fi
    # parse: a value (and a count for count tests) from the text
    case "$parse" in
        exit) val="$rc" cnt=1 ;;
        regex:*)
            local re="${parse#regex:}"
            if [[ "$txt" =~ $re ]]; then val="${BASH_REMATCH[1]:-${BASH_REMATCH[0]}}"; else val=""; fi
            cnt="$(printf '%s\n' "$txt" | grep -cE -- "$re")" ;;
        jq:* | json:*)
            local path="${parse#*:}"
            case "$parse" in json:*) path="${path#\$}"; case "$path" in .*) ;; *) path=".$path" ;; esac ;; esac
            v="$(jq -r "$path | if type == \"string\" then . else tojson end" <<<"$txt" 2>&1)" || { probe_line "$s" "" error "parse $parse failed: $(head -1 <<<"$v")"; return; }
            val="$v"
            cnt="$(jq "[$path] | if length == 1 and (.[0] | type) == \"array\" then .[0] | length else length end" <<<"$txt" 2>/dev/null)" ;;
        text:*)
            local needle="${parse#text:}"
            case "$txt" in *"$needle"*) val=true ;; *) val=false ;; esac
            cnt="$(printf '%s\n' "$txt" | grep -cF -- "$needle")" ;;
        judge) val="$pvalue" cnt=1; txt="${pevidence:+$pevidence
}$txt" ;;
        '' | raw)
            if [ -n "$pvalue" ]; then val="$pvalue"
            elif [ -z "$val" ] && [ -n "$PROBE_SAVED" ]; then val="$(jq -r .sha256 <<<"$PROBE_SAVED")"
            elif [ -z "$val" ]; then
                # without the blanks around it: BSD wc -l (macOS) prints "       3"
                val="$(printf '%s' "$txt" | sed -e 's/[[:space:]]*$//' | tail -c 500)"
                val="${val#"${val%%[![:space:]]*}"}"
            fi
            cnt="$(printf '%s\n' "$txt" | grep -c .)" ;;
        *) probe_line "$s" "" error "unknown parse $parse: exit, regex:, jq:, json:, text: or judge"; return ;;
    esac
    # a marked read: the value goes through the placeholders too (a number stays a number)
    [ -z "$PROBE_TAGS" ] || val="$(printf '%s' "$val" | probe_scrub)"
    # a command that failed is an error, with a test too, unless parse exit makes its exit code the value
    if [ "$kind" = cmd ] && [ -n "$failed" ] && [ "$parse" != exit ]; then probe_line "$s" "$val" error "$failed; $ev"; return; fi
    if [ "$kind" = http ] && [ "$rc" -ne 0 ]; then probe_line "$s" "$val" error "curl exit $rc; $ev"; return; fi
    if [ -z "$test" ]; then probe_line "$s" "$val" ok "$ev"; return; fi
    probe_test "$test" "$val" "${cnt:-0}"
    case "$?" in
        0) probe_line "$s" "$val" ok "$ev" ;;
        1) probe_line "$s" "$val" fail "$ev" ;;
        *) probe_line "$s" "$val" error "the test \"$test\" cannot be read (== != < > <= >= contains matches exists, count OP N), or the value is no number; $ev" ;;
    esac
}

do_probe() {
    local specs line worst=0 st n=0 pf
    [ -z "$mon" ] || mon_file
    [ "$psave" -eq 0 ] || [ -n "$mon" ] || usage "monitor.sh probe --save needs --monitor M: the read goes to the monitor lane's reads folder"
    if [ -n "$pread" ]; then
        specs="$(jq -cn --arg n "$name" --arg r "$pread" --arg mr "$(mask_text "$pread")" --arg p "$pparse" --arg t "$ptest" --arg st "$pstage" --arg e "$pevery" --arg l "$limit" --arg ok "$prodok" --argjson sv "$psave" \
            '[{name: (if $n != "" then $n else ($mr | gsub("[^A-Za-z0-9]+"; "-") | .[0:40] | sub("^-|-$"; "")) end), read: $r}
              + (if $p != "" then {parse: $p} else {} end) + (if $t != "" then {test: $t} else {} end)
              + (if $st != "" then {stage: $st} else {} end) + (if $e != "" then {every: ($e | tonumber? // 30)} else {} end)
              + {limit: ($l | tonumber)} + (if $ok != "" then {production_ok: $ok} else {} end)
              + (if $sv == 1 then {save: true} else {} end)]')"
    else
        [ -n "$mon" ] || usage "monitor.sh probe --monitor M [--name N] | --read R [--parse P] [--test T] [--repo DIR]"
        pf="$(probes_file)"
        [ -f "$pf" ] || die "NO PROBES: $pf does not exist (the orchestrator writes it; lane input probes names another)" 6
        specs="$(yq -o=json -I=0 '(.probes // .) | if type == "!!seq" then . else [] end' "$pf" 2>/dev/null)" || die "PROBES UNREADABLE: $pf" 6
        jq -e 'type == "array"' >/dev/null 2>&1 <<<"$specs" || die "PROBES UNREADABLE: $pf (a list under probes:)" 6
        specs="$(jq -c --arg n "$name" --arg l "$limit" --arg ok "$prodok" --argjson sv "$psave" '[.[] | select($n == "" or .name == $n)
            | .limit = ([(.limit // 60), ($l | tonumber)] | min) | if $ok != "" then .production_ok = $ok else . end
            | if $sv == 1 then .save = true else . end]' <<<"$specs")"
        [ "$(jq length <<<"$specs")" -gt 0 ] || die "NO PROBE${name:+ $name} in $pf" 6
    fi
    while IFS= read -r line; do
        line="$(probe_one "$line")" || { st=$?; [ "$st" -ne 2 ] || exit 2; }
        [ -n "$line" ] || continue
        printf '%s\n' "$line"
        n=$((n + 1))
        st="$(jq -r .state <<<"$line")"
        case "$st" in
            refused | needs-approval) worst=6 ;;
            fail | error) [ "$worst" -eq 6 ] || worst=1 ;;
        esac
        if [ -n "$mon" ] && [ "$(jq -r '.cached // false' <<<"$line")" != true ]; then
            status_update '.probes[$p.probe] = ($p | del(.probe))' --argjson p "$line"
        fi
    done < <(jq -c '.[]' <<<"$specs")
    return "$worst"
}

do_guard() {
    [ "${#cmds[@]}" -eq 1 ] || usage "monitor.sh guard --cmd CMD [--repo DIR]"
    case "${cmds[0]}" in
        graph:*)
            local g
            g="$(printf '%s' "${cmds[0]#graph:}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
            if probe_graph_kind "$g"; then printf 'ALLOWED graph: %s\n' "$g"; return 0; fi
            printf 'REFUSED %s: %s\n' "$(mask_text "${cmds[0]}")" "$PROBE_WHY"; return 6 ;;
    esac
    probe_guard "${cmds[0]}" "$repo"
}

do_allow() {
    local c top f out ec
    [ "${#cmds[@]}" -eq 1 ] || usage "monitor.sh allow --cmd CMD --words \"<the user's words>\" [--repo DIR]"
    [ -n "$uwords" ] || usage "monitor.sh allow --cmd CMD --words \"<the user's words>\" [--repo DIR]"
    c="${cmds[0]}"
    case "$c" in
        mcp:*)
            probe_mcp_verdict "$(printf '%s' "${c#mcp:}" | sed 's/^[[:space:]]*//')"
            [ "$PROBE_V" != refuse ] || die "$(mask_text "REFUSED $c: $PROBE_WHY"); never approved" 6
            c="mcp: $(printf '%s' "${c#mcp:}" | sed 's/^[[:space:]]*//')" ;;
        panel:*)
            probe_panel_kind "$(printf '%s' "${c#panel:}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')" || die "$(mask_text "REFUSED $c: $PROBE_WHY"); never approved" 6
            c="panel:" ;;
        graph:*)
            c="$(printf '%s' "${c#graph:}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
            probe_graph_kind "$c" || die "$(mask_text "REFUSED graph: $c: $PROBE_WHY"); never approved" 6
            printf 'ALLOWED graph: %s: a read of the engine health needs no rule\n' "$c"; return 0 ;;
        *)
            out="$(probe_guard "$c" "$repo" no-approvals)"; ec=$?
            [ "$ec" -ne 6 ] || die "$out; a refused command is never approved" 6
            [ "$ec" -ne 0 ] || { printf 'ALLOWED %s: a read command of a known tool needs no rule\n' "$(mask_text "$c")"; return 0; } ;;
    esac
    top="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)" || die "not a git repository: $repo" 2
    f="$top/.herdr-graph/settings.yaml"
    mkdir -p "$top/.herdr-graph"
    [ -f "$f" ] || : >"$f"
    C="$c" yq -i '.monitor_allow = ((.monitor_allow // []) + [strenv(C)] | unique)' "$f" || die "could not write $f" 1
    printf 'ALLOWED RULE %s (monitor_allow in %s; the user said: %s)\n' "$(mask_text "$c")" ".herdr-graph/settings.yaml" "$(mask_text "$uwords" | tr '\n' ' ')"
}

# --- findings, routes, acks and messages ---
finding_get() { status_read | jq -c --arg i "$id" '.findings[$i] // empty'; }
notify_finding() { # round [close note]: the event that wakes the orchestrator, or its end
    bash "$HERE/notify.sh" monitor-finding --repo "$repo" --lane "$mon" --id "$id" --round "$1" ${2:+--close} ${3:+--note "$3"} >/dev/null 2>&1 || true
}

do_finding() {
    local f round st q out qtext src rc
    mon_file
    case "$id" in '' | *[!A-Za-z0-9_-]*) die "--id must be a short id (letters, digits, - or _)" 2 ;; esac
    f="$(finding_get)"
    case "$sub" in
    raise)
        if [ -z "$symptom" ] || [ -z "$pevidence" ] || [ -z "$action" ] || [ -z "$tier" ] || [ -z "$confidence" ] || [ -z "$undo" ]; then
            usage "monitor.sh finding raise --monitor M --id ID --symptom S --evidence E --action A --tier safe|user --confidence low|medium|high --undo U"
        fi
        case "$tier" in safe | user) ;; *) die "--tier must be safe or user" 2 ;; esac
        case "$confidence" in low | medium | high) ;; *) die "--confidence must be low, medium or high" 2 ;; esac
        st="$(jq -r '.state // ""' <<<"${f:-$def}")"
        if [ "$st" = open ]; then printf 'ALREADY %s round %s: it waits for the orchestrator'"'"'s route\n' "$id" "$(jq -r .round <<<"$f")"; return 0; fi
        round=$(( $(jq -r '.round // 0' <<<"${f:-$def}") + 1 ))
        # a marked lane (data rules, phase 5): the evidence is a pointer to its reads, the other text
        # goes through the placeholders, so the orchestrator and the findings file get no raw text
        local mtags
        mtags="$(yq -r '(.data.tags // []) | join(",")' "$mf" 2>/dev/null)"
        if [ -n "$mtags" ]; then
            pevidence="protected ($mtags): see reads/$mon"
            symptom="$(printf '%s' "$symptom" | probe_scrub)" action="$(printf '%s' "$action" | probe_scrub)" undo="$(printf '%s' "$undo" | probe_scrub)"
        fi
        status_update '.findings[$i] = {state: "open", round: $r, symptom: $s, evidence: $e, action: $a, tier: $t, confidence: $c, undo: $u, raised: $now, route: null, note: null, did: null}' \
            --arg i "$id" --argjson r "$round" --arg s "$(mask_text "$symptom")" --arg e "$(mask_text "$pevidence")" --arg a "$(mask_text "$action")" \
            --arg t "$tier" --arg c "$confidence" --arg u "$(mask_text "$undo")"
        finding_append "- $(now) RAISED $id round $round: $(mask_text "$symptom | $pevidence | proposed: $action ($tier, $confidence) | undo: $undo" | tr '\n' ' ')"
        notify_finding "$round"
        printf '%s %s round %s: event monitor-finding for the orchestrator %s\n' "$([ "$round" -gt 1 ] && echo RERAISED || echo RAISED)" "$id" "$round" "$(findings_file)" ;;
    route)
        [ -n "$f" ] || die "NO FINDING: $id was never raised in lane $mon" 6
        [ -n "$note" ] || usage "monitor.sh finding route --monitor M --id ID --to act|user|dismiss --note TEXT [--class C] [--person REASON]"
        st="$(jq -r .state <<<"$f")" round="$(jq -r .round <<<"$f")"
        [ "$st" != cleared ] || die "CLEARED: finding $id no longer holds (the monitor cleared it)" 6
        case "$to" in
            user)
                person_ok "$person" || { person_refusal >&2; exit 6; }
                src="$id"
                [ "$round" -le 1 ] || src="$id-r$round"
                qtext="$(finding_question "$f" "$id" "$round" "$note")"
                local qopts=() o
                while IFS= read -r o; do qopts+=(--option "$o"); done < <(finding_options "$f")
                out="$(bash "$HERE/lane.sh" ask --repo "$repo" --lane "$mon" --person "$person" --kind finding --source "$src" --title "finding $id" --text "$qtext" ${qopts[@]+"${qopts[@]}"} 2>&1)" || die "$out" 6
                q="$(sed -n 's/^QUESTION \([0-9]*\).*/\1/p' <<<"$out" | head -1)" ;;
            act)
                [ "$(jq -r .tier <<<"$f")" != user ] || [ -n "$class" ] || die "USER TIER: finding $id says that it is for the user. Decide it: --to act --class CLASS; or --to user --person REASON (references/needs-person.md)" 6
                # recorded in the same way with AFK on and off
                    out="$(bash "$HERE/decide.sh" add --repo "$repo" --class "${class:-choice}" --lane "$mon" \
                        --what "finding $id: $(jq -r .action <<<"$f")" --why "$note" --source "monitor $mon finding $id round $round" \
                        --reversible "$(jq -r 'if (.undo // "none") != "none" then "yes" elif .tier == "safe" then "partly" else "no" end' <<<"$f")" --undo "$(jq -r '.undo // "none"' <<<"$f")" \
                        ${opinion:+--second-opinion "$opinion" --opinion "$says"} 2>&1)"; rc=$?
                    [ "$rc" -eq 0 ] || die "NOT ROUTED: $out" "$rc"
                    q="$(sed -n 's/^DECIDED \([0-9]*\).*/\1/p' <<<"$out")"
                ;;
            dismiss) ;;
            *) usage "monitor.sh finding route --monitor M --id ID --to act|user|dismiss --note TEXT" ;;
        esac
        status_update '.findings[$i] += {state: (if $to == "dismiss" then "dismissed" else "routed" end), route: $to, note: $n, routed: $now, question: ($q | tonumber? // null)}
            | .inbox = ((.inbox // []) + [{kind: "route", id: $i, to: $to, text: $n, time: $now, read: false}])' \
            --arg i "$id" --arg to "$to" --arg n "$(mask_text "$note")" --arg q "${q:-}"
        finding_append "- $(now) ROUTED $id round $round to $to: $(mask_text "$note" | tr '\n' ' ')${q:+ ($([ "$to" = user ] && echo question || echo decision) $q)}"
        notify_finding "$round" close "routed $to"
        case "$to" in
            user) if [ -n "$q" ]; then printf 'ROUTED %s to user: question %s under NEEDS YOU\n' "$id" "$q"; else printf 'ROUTED %s to user: a digest line\n' "$id"; fi ;;
            act) printf 'ROUTED %s to act: decision %s (decide.sh)\n' "$id" "$q" ;;
            dismiss) printf 'ROUTED %s to dismiss: the monitor reads the note\n' "$id" ;;
        esac ;;
    ack)
        [ -n "$f" ] || die "NO FINDING: $id was never raised in lane $mon" 6
        [ -n "$did" ] || usage "monitor.sh finding ack --monitor M --id ID --did TEXT"
        status_update '.findings[$i] += {state: "acked", did: $d, acked: $now} | .inbox = ((.inbox // []) + [{kind: "ack", id: $i, text: $d, time: $now, read: false}])' \
            --arg i "$id" --arg d "$(mask_text "$did")"
        finding_append "- $(now) ACKED $id: $(mask_text "$did" | tr '\n' ' ')"
        notify_finding "$(jq -r .round <<<"$f")" close "acked"
        printf 'ACKED %s: the monitor tests at its next check whether it worked\n' "$id" ;;
    clear)
        [ -n "$reason" ] || usage "monitor.sh finding clear --monitor M --id ID --reason WHY"
        # an older monitor's finding is only in the findings file: it clears there
        round="$(file_round "$id")"
        if [ -z "$f" ]; then
            [ -n "$round" ] || die "NOT OPEN: finding $id was never raised in lane $mon" 6
        else
            [ "$(jq -r .state <<<"$f")" != cleared ] || die "NOT OPEN: finding $id is cleared already" 6
            round="$(jq -r .round <<<"$f")"
        fi
        # an open question of it (routed to the user) is withdrawn: it no longer holds
        while IFS= read -r q; do
            [ -n "$q" ] || continue
            bash "$HERE/lane.sh" withdraw --repo "$repo" --lane "$mon" --id "$q" --reason "cleared by the monitor: $reason" >/dev/null 2>&1 || true
        done < <(read_json "$mf" | jq -r --arg s "$id" '(.questions // [])[] | select(.kind == "finding" and (.source == $s or (.source | startswith($s + "-r"))) and .answer == null) | .id')
        [ -z "$f" ] || status_update '.findings[$i] += {state: "cleared", cleared: $now, reason: $r}' --arg i "$id" --arg r "$(mask_text "$reason")"
        finding_append "- $(now) CLEARED $id: $(mask_text "$reason" | tr '\n' ' ')"
        notify_finding "$round" close "cleared"
        printf 'CLEARED %s\n' "$id" ;;
    *) usage "monitor.sh finding raise|route|ack|clear --monitor M --id ID ..." ;;
    esac
}

do_tell() {
    mon_file
    [ -n "$text" ] || usage "monitor.sh tell --monitor M --text TEXT [--now]"
    status_update '.inbox = ((.inbox // []) + [{kind: "tell", text: $t, time: $now, read: false}])' --arg t "$(mask_text "$text")"
    printf 'TOLD %s: it reads it at its next check%s\n' "$mon" "$(if [ "$now_too" -eq 1 ]; then echo ", and now"; fi)"
    [ "$now_too" -eq 0 ] || do_report_now
}

# inbox_take: the unread messages, one line each, then marked read
inbox_take() {
    local msgs
    msgs="$(status_read | jq -r '(.inbox // [])[] | select(.read != true)
        | if .kind == "tell" then "TELL \(.time): \(.text)"
          elif .kind == "ack" then "ACK \(.id) \(.time): \(.text)"
          else "ROUTE \(.id) \(.to) \(.time): \(.text)" end')"
    if [ -z "$msgs" ]; then printf 'NO MESSAGES\n'; return 0; fi
    printf '%s\n' "$msgs"
    status_update '.inbox |= map(.read = true)'
}

do_report_now() {
    local lj node agent run pane tf out note rc
    mon_file
    lj="$(read_json "$mf")"
    # a DONE lane: report now restarts it; the new run's first check is the report
    if [ "$final" -eq 0 ] && [ "$(jq -r '.state // ""' <<<"$lj")" = "done" ]; then
        do_restart "report asked now (monitor.sh report-now)"
        return $?
    fi
    node="$(jq -r '. as $l | [(.graph // {}) | to_entries[] | select(.value.agent == "monitor" and ($l.nodes[.key].status // "") == "running") | .key][0] // ""' <<<"$lj")"
    [ -n "$node" ] || die "NOT WATCHING: lane $mon has no running monitor node" 6
    agent="$(jq -r --arg n "$node" '.nodes[$n].agent // ""' <<<"$lj")" run="$(jq -r --arg n "$node" '.nodes[$n].run // ""' <<<"$lj")"
    [ -n "$agent" ] || die "NO AGENT: node $node of lane $mon has no agent" 6
    note="final report asked $node run $run"
    if [ "$final" -eq 1 ] && jq -e --arg t "$note" 'any((.notes // [])[]; .text == $t)' >/dev/null <<<"$lj"; then
        printf 'ALREADY %s\n' "$note"; return 0
    fi
    agents_load
    pane="$(jq -r --arg a "$agent" '[.[] | select(.name == $a)][0].pane // ""' <<<"$AGENTS")"
    [ -n "$pane" ] || die "NO AGENT: $agent is not in herdr agent list" 6
    mkdir -p "$dir/reports"
    tf="$dir/reports/$mon-report-now-$(date +%s).txt"
    if [ "$final" -eq 1 ] && [ "$(jq -r '.stop // null' <<<"$lj")" != null ]; then
        # the user's STOP: sent at once, also while the agent works (it watches)
        { printf 'The user stopped this monitor. Its targets now:\n'; do_until 2>/dev/null
          printf '\nWrite your final report to your output file now: what happened to each target. Then end as your brief says: report.sh, then the RESULT line.\n'; } >"$tf"
        out="$(bash "$HERE/brief.sh" send --agent "$agent" --pane "$pane" --file "$tf" --steer 2>&1)"; rc=$?
    elif [ "$final" -eq 1 ]; then
        { printf 'Every target of this monitor lane met its until:\n'; do_until 2>/dev/null
          printf '\nWrite your final report to your output file now: what happened to each target. Then end as your brief says: report.sh, then the RESULT line.\n'; } >"$tf"
        # asked again at each tick until it is sent, so no long wait for the input box of agy
        out="$(HERDR_GRAPH_AGY_READY=1 bash "$HERE/brief.sh" send --agent "$agent" --pane "$pane" --file "$tf" 2>&1)"; rc=$?
    else
        printf 'Report now: run one check at once (monitor.sh check), write it to your output file, then go on watching.\n' >"$tf"
        out="$(bash "$HERE/brief.sh" send --agent "$agent" --pane "$pane" --file "$tf" --steer 2>&1)"; rc=$?
    fi
    [ "$rc" -eq 0 ] || die "NOT SENT to $agent: $(head -1 <<<"$out")" 1
    if [ "$final" -eq 1 ]; then bash "$HERE/lane.sh" note --repo "$repo" --lane "$mon" --node "$node" --text "$note" >/dev/null 2>&1
    else bash "$HERE/lane.sh" note --repo "$repo" --lane "$mon" --node "$node" --text "report asked now" >/dev/null 2>&1; fi
    printf 'ASKED %s %s\n' "$agent" "$([ "$final" -eq 1 ] && echo "for the final report" || echo "for a report now")"
}

# findings_open: the one open-findings count (findings_open_count in src/common.sh)
findings_open() { findings_open_count "$(findings_file)" "$(read_json "$mf" 2>/dev/null)"; }

# file_round ID: the round of ID's last RAISED line in the findings file, empty when that line is
# not still open there (no RAISED line, or a CLEARED line after it)
file_round() {
    local ff
    ff="$(findings_file)"
    [ -f "$ff" ] || return 0
    awk -v id="$1" '$1 == "-" && ($3 == "RAISED" || $3 == "CLEARED") { k = $4; sub(/:$/, "", k); if (k != id) next
             last = $3; r = 1; if ($5 == "round") { r = $6; sub(/:$/, "", r) } }
         END { if (last == "RAISED") print r }' "$ff"
}

# tick_lane: one engine tick for the monitor lane, as a user's write requests it
tick_lane() { env -u HERDR_GRAPH_IN_TICK bash "$HERE/engine.sh" tick --lane "$mon" --repo "$repo" --no-gh --wait >/dev/null 2>&1 || true; }

# do_restart WHY: a DONE lane back to MONITORING in one locked update (lane.sh restart), then a tick
do_restart() {
    local out
    out="$(HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" restart --repo "$repo" --lane "$mon" --reason "$1" \
        ${new_targets:+--targets "$new_targets"} ${new_until:+--until "$new_until"} 2>&1)" || die "$out" 6
    printf '%s\n' "$out"
    if do_until >/dev/null 2>&1; then
        printf 'UNTIL MET: every target of %s still meets its until; the monitor reports once and is DONE again; give --targets or --until\n' "$mon"
    fi
    tick_lane
}

# monitor_node LANE-JSON: the monitor node of the lane (the first agent: monitor node)
monitor_node() { jq -r '[(.graph // {}) | to_entries[] | select(.value.agent == "monitor") | .key][0] // ""' <<<"$1"; }

# write_final_report BY: the final report this script writes when the agent wrote none: the check
# output and a copy of the findings file. Prints its path
write_final_report() {
    local rf ff
    mkdir -p "$dir/reports"
    rf="$dir/reports/$mon-final-$1-$(date +%s).md"
    ff="$(findings_file)"
    { printf '# Final report of monitor lane %s\n\nfinal report written by monitor.sh %s: the agent wrote none.\n\n## Check\n\n```\n' "$mon" "$1"
      bash "$HERE/monitor.sh" check --repo "$repo" --monitor "$mon" --limit 20 2>&1 | tail -n 200
      printf '```\n\n## Findings\n\n'
      if [ -f "$ff" ]; then cat "$ff"; else printf 'none\n'; fi; } >"$rf"
    printf '%s' "$rf"
}

do_stop() {
    local lj node agent st out rf qn live=0
    mon_file
    lj="$(read_json "$mf")"
    st="$(jq -r '.state // ""' <<<"$lj")"
    [ "$st" = monitoring ] || die "NOT WATCHING: lane $mon is $st, not monitoring" 6
    out="$(HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" set --repo "$repo" --lane "$mon" --key stop --value "" 2>&1)" || die "$out" 6
    lj="$(read_json "$mf")"
    node="$(monitor_node "$lj")"
    agent="$(jq -r --arg n "$node" 'if (.nodes[$n].status // "") == "running" then .nodes[$n].agent // "" else "" end' <<<"$lj")"
    if [ -n "$agent" ]; then
        agents_load
        [ -z "$(jq -r --arg a "$agent" '[.[] | select(.name == $a)][0].pane // ""' <<<"$AGENTS")" ] || live=1
    fi
    if [ "$live" -eq 1 ]; then
        final=1
        out="$(do_report_now 2>&1)" || printf 'WARNING: the final report prompt failed: %s\n' "$(head -1 <<<"$out")" >&2
    else
        # no live agent: this script writes the final report and records the node pass
        rf="$(write_final_report stop)"
        [ -z "$node" ] || HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" node --repo "$repo" --lane "$mon" --node "$node" --status "done" --result pass --ref "$rf" >/dev/null 2>&1 ||
            die "NOT RECORDED: the final report $rf of lane $mon" 1
    fi
    # the questions that stay: every open user question but a stuck one (withdrawn at DONE)
    qn="$(jq -r "$STATE_JQ"' [open_user_qs[] | select((.kind // "") != "stuck")] | length' <<<"$lj")"
    printf 'STOPPED %s (%s open questions stay under NEEDS YOU)\n' "$mon" "$qn"
    tick_lane
}

do_close() {
    local lj st node ref out
    mon_file
    [ "$yes" -eq 1 ] || die "NOT CLOSED: closing monitor lane $mon needs the user's yes: monitor.sh close --monitor $mon --yes" 6
    case "$mf" in */closed/*) die "NOT OPEN: lane $mon is closed already" 6 ;; esac
    lj="$(read_json "$mf")"
    st="$(jq -r '.state // ""' <<<"$lj")"
    if [ "$st" = monitoring ] && [ "$prepare" -eq 0 ]; then
        # engine.sh close prepares it (--prepare), after its checks, and restarts it when it refuses
        :
    elif [ "$st" = monitoring ]; then
        node="$(monitor_node "$lj")"
        ref="$(jq -r --arg n "$node" 'if (.nodes[$n].status // "") == "done" then .nodes[$n].ref // "" else "" end' <<<"$lj")"
        [ -n "$ref" ] && [ -f "$ref" ] || ref="$(write_final_report close)"
        out="$(HERDR_GRAPH_IN_TICK=1 bash "$HERE/lane.sh" stop-close --repo "$repo" --lane "$mon" --ref "$ref" 2>&1)" || die "$out" 6
        printf '%s\n' "$out"
    elif [ "$st" != "done" ]; then
        die "NOT CLOSED: lane $mon is $st; a monitor lane closes from monitoring or done" 6
    fi
    # its stream feeders end with the watch (feeder.sh; a feeder also ends itself within one interval)
    [ ! -d "$dir/feeders/$mon" ] || bash "$HERE/feeder.sh" stop --repo "$repo" --monitor "$mon" >/dev/null 2>&1 || true
    [ "$prepare" -eq 0 ] || return 0
    env -u HERDR_GRAPH_IN_TICK bash "$HERE/engine.sh" close --repo "$repo" --lane "$mon" --yes
}

# monitor.sh streams: the lane's data streams, from the files
do_streams() {
    local ld sd rc why n lk txt
    mf="$(lane_path "$mon")"
    # a lane file that cannot be read names no pattern: its streams are still listed, all locked
    if [ -n "$sdrop" ] || [ -z "$mf" ] || yq -e 'has("lane")' "$mf" >/dev/null 2>&1; then mon_file; fi
    ld="$(stream_root "$dir")/lanes/$mon"
    if [ -n "$sdrop" ]; then
        stream_id_ok "$sdrop" || die "REFUSED: stream id '$sdrop' must match $STREAM_ID_RE" 6
        [ -d "$ld/s/$sdrop" ] || die "NO STREAM: $sdrop in lane $mon" 6
        stream_lane_take "$ld"; rc=$?
        [ "$rc" -ne 4 ] || die "BUSY: the lane lock of $mon stays busy; try again" 4
        [ "$rc" -eq 0 ] || die "NO STREAM: the streams folder of $mon went away" 6
        trap 'stream_drop_all' EXIT
        why="$(stream_lane_check "$dir" "$mon")" || { stream_lane_drop; die "REFUSED: $why ($mon)" 6; }
        [ ! -e "$ld/.closed" ] || { stream_lane_drop; die "REFUSED: lane closed ($mon): its streams are read only" 6; }
        [ -d "$ld/s/$sdrop" ] || { stream_lane_drop; die "NO STREAM: $sdrop in lane $mon" 6; }
        rm -rf "${ld:?}/s/$sdrop"
        STREAM_EVICTED=""
        stream_counts "$ld" "" 0 0
        stream_lane_drop
        printf 'DROPPED stream %s of lane %s\n' "$sdrop" "$mon"
        return 0
    fi
    if [ -n "$sshow" ]; then
        stream_id_ok "$sshow" || die "REFUSED: stream id '$sshow' must match $STREAM_ID_RE" 6
        sd="$ld/s/$sshow"
        [ -d "$sd" ] || die "NO STREAM: $sshow in lane $mon" 6
        case "$stail" in '' | *[!0-9]*) die "--tail must be a number of records" 2 ;; esac
        # the text first, then the lock: a push writes the lock before its text
        n="$(cat "$sd/old.jsonl" "$sd/active.jsonl" 2>/dev/null | wc -l | tr -d ' ')"
        txt="$(printf '== meta ==\n%s\n== state ==\n%s\n== records (last %s of %s) ==\n' \
            "$(head -c "$STREAM_LINE_MAX" "$sd/meta.json" 2>/dev/null)" "$(head -c "$STREAM_LINE_MAX" "$sd/state.json" 2>/dev/null)" \
            "$(( stail < n ? stail : n ))" "$n"
            cat "$sd/old.jsonl" "$sd/active.jsonl" 2>/dev/null | tail -n "$stail")"
        lk="$(stream_lock_of "$sd" "$(stream_name_lanes "$dir" "$mon")")"
        [ "$(jq -r .locked <<<"$lk")" = false ] ||
            die "REFUSED: stream $sshow of lane $mon: $(jq -r "$STREAM_LOCK_WORDS_JQ" <<<"$lk") · r reveals it for 5 minutes (in the data pane); its text is not printed here" 6
        printf '%s\n' "$txt"
        return 0
    fi
    if [ ! -d "$ld" ]; then [ "$sjson" -eq 1 ] && printf '[]\n'; return 0; fi
    stream_show_list "$ld" "$sjson" "$(stream_name_lanes "$dir" "$mon")"
}

case "$cmd" in
push) mon_file; [ -n "$sid" ] || usage "monitor.sh push --monitor M --stream S [--kind K] [--title T] [--unit U] [--format json|lines] [--level L] [--value V [--series ID]] [--retention-age Nh|Nd] [--from-read READ] [--repo DIR]"; stream_push ;;
streams) do_streams ;;
check)
    [ -n "$mon" ] || [ "${#lanes[@]}" -gt 0 ] || [ "${#prs[@]}" -gt 0 ] || [ "${#cmds[@]}" -gt 0 ] ||
        usage "monitor.sh check [--monitor M] [--lane L]... [--pr URL]... [--cmd CMD]... [--limit SEC] [--repo DIR]"
    [ -z "$mon" ] || mon_file
    # the orchestrator's messages first: the monitor reads them at each check
    if [ -n "$mon" ]; then printf '== inbox ==\n'; inbox_take; printf '\n'; fi
    TMPF="$(mktemp "${TMPDIR:-/tmp}/monitor-check.XXXXXX")" || die "no temporary file"
    rm -f "$TMPF"
    run_limited "$limit" do_check
    if [ -e "$TMPF" ]; then
        rm -f "$TMPF"
        printf 'TIMEOUT: monitor.sh check stopped after %ss; the last block above may be cut\n' "$limit"
        exit 124
    fi ;;
sweep) do_sweep ;;
until)
    if [ -n "$set_to" ]; then
        mon_file
        if [ "$(yq -r '.state // ""' "$mf")" = "done" ]; then new_until="$set_to" new_targets=""; do_restart "until = $set_to (monitor.sh until --set)"; printf 'UNTIL %s %s\n' "$mon" "$set_to"; exit $?; fi
        bash "$HERE/lane.sh" set --repo "$repo" --lane "$mon" --key until --value "$set_to"; exit $?
    fi
    do_until ;;
targets)
    mon_file
    if [ -n "$set_to" ]; then
        if [ "$(yq -r '.state // ""' "$mf")" = "done" ]; then new_targets="$set_to" new_until=""; do_restart "targets = $set_to (monitor.sh targets --set)"; exit $?; fi
        bash "$HERE/lane.sh" set --repo "$repo" --lane "$mon" --key targets --value "$set_to"; exit $?
    fi
    mon_targets | sed 's/\t/ /' ;;
findings)
    mon_file
    [ "$count" -eq 1 ] || usage "monitor.sh findings --monitor M --count [--repo DIR]"
    findings_open ;;
stop) do_stop ;;
restart) mon_file; do_restart "restarted by the user (monitor.sh restart)" ;;
close) do_close ;;
finding) do_finding ;;
probe) do_probe ;;
guard) do_guard ;;
allow) do_allow ;;
tell) do_tell ;;
inbox) mon_file; inbox_take ;;
status) mon_file; status_read | jq . ;;
report-now) do_report_now ;;
*) usage "$USAGE" ;;
esac
