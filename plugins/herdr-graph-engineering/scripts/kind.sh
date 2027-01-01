#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# kind.sh -- which agent kinds can run a role on this machine, and the arguments a kind needs.
# Usage: kind.sh --role R [--repo DIR] [--not KIND] [--without KIND]... [--access read|write]
#                [--session FILE] [--list | --kind KIND | --remember KIND]
#                [--lane L] [--scenario S] [--graph-session NAME] [--same-kind-ok] [--data TAGS]
# --session FILE is the plain kinds file, <scratch>/graph-kinds (<role> <kind> lines; resume.sh prints
# it under STANDING KINDS), never the session YAML file: a file with any other line is refused
# (NOT A KINDS FILE, exit 2) and not touched.
# Installed kinds = the kinds `herdr agent start --help` supports whose executable is on PATH
# (only the role's own kinds when herdr does not list them). The recommended kind is the first
# installed kind of the role's `kind:` list that is not --not (so a reviewer differs from the
# implementer), else another installed kind that is not --not, else --not itself (same-model).
# --without leaves a kind out entirely (one that failed to start or work).
#   --list           CANDIDATE <kind> [recommended|same-kind]: <why>, recommended first, and the
#                    session's standing choice for the role: STANDING or STANDING-UNAVAILABLE.
#   --remember KIND  record KIND as the session's standing choice for the role, in --session.
#   --kind KIND      the user's choice; otherwise the standing choice, otherwise the recommended.
# Without --list or --remember it prints KIND, ARGS (for herdr agent start after --), ROLE and,
# for read access, GUARD; SAME-KIND when the kind is the --not kind.
# The preferred-agents setting (session.sh setting preferred-agents, src/prefs.sh) limits every pick:
# the candidates, --kind, --remember and the standing kind. It is read from the orchestrator
# session (--graph-session, else HERDR_GRAPH_SESSION, else the lane owner's, else this chat's) for
# the repository and --lane (whose lane type it also reads); --scenario names the scenario instead of
# the role (second-opinion: --not does not count for it). It prints PREFERRED <kinds> (<scope>, <entry>) when it applies, a
# WARNING for a listed kind that is not installed (ignored), and DIVERSITY-OFF when it leaves the
# --not kind as the only one: a fresh agent of that kind runs it, and the lane notes it.
# --kind equal to --not is refused (SAME KIND, exit 6) while another allowed kind is installed: a
# review is never by the implementer's kind then. --same-kind-ok accepts it: only for the user's own
# pick of the same-kind candidate the list offered (the engine never passes it).
# --data TAGS (phi, pii, baa; with --lane the lane's mark, .data.tags, is added): the data rules
# (data-rules.sh pick) limit every pick to the kinds that have a profile that may handle the tags.
# It prints PROFILE <name>, one ENV KEY=VALUE line for each env value of the profile, and adds the
# profile's args to ARGS. No such kind: NO ALLOWED PROFILE (exit 6). When the data rules leave the
# --not kind as the only one, it prints DIVERSITY-OFF (a fresh agent of that kind runs it). Work with
# no mark gets the kind's default profile (PROFILE only) when the rule file has one.
# agy (src/agy.sh): model, effort, mode, extra folders and session rules. It is no candidate while it
# has no login that this plugin can see (WARNING in the list; NOT SIGNED IN, exit 6, for a chosen
# one): an agy without a login opens the browser. The user signs in.
# agy runs only when the user names it: in preferred-agents, in a role file of their own, as a standing
# choice or with --kind. The list shows it as on-request, and no pick falls back to it. For a review (the
# role group review, a role whose name holds "review", a pick with --not, or a second opinion) it stays behind every other allowed kind, the implementer's
# too: there it runs by --kind, a standing choice, or a preference or a role file that names only agy.
# A lane's input add_dirs gives its agents more folders (--add-dir: claude, codex, agy).
# A registered command (src/agentcmd.sh) is a name of the user's own for a command that follows the CLI
# schema of claude, codex or opencode. Every place that takes a kind takes the name:
#   kind.sh register NAME --schema claude|codex|opencode [--command C]   C: an executable name or an
#                    absolute path (default NAME); the same NAME again replaces it
#   kind.sh unregister NAME
#   kind.sh commands           COMMAND <name> schema <kind> runs <command> [(not installed)]
# A pick of one prints KIND <its schema>, COMMAND <name> <path> and the schema's ARGS. Like agy it runs
# only when the user names it (on-request in the list). For a review it counts as its schema's kind. No
# data-rules profile covers it, so it never runs work with a data mark.
# --model M (the engine: the lane's input model.<node>, else model) wins over the role's model:.
# Read access: agy itself refuses a write in the lane's checkout (GUARD agy: a deny rule in its
# session settings). The role monitor also gets allow rules for its own commands there (docs/agy.md).
# No other kind gets a CLI read-only mode. Each kind's mode either blocks writing the
# report or draft outside the checkout, or blocks running tests (claude --disallowedTools Write,
# opencode --agent plan, codex --sandbox read-only), which the read roles require. The kind runs
# in its normal mode; the read-only rules are in the role's brief and the orchestrator's check
# that the checkout is unchanged is the guard (GUARD brief).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/afk.sh
. "$HERE/src/afk.sh"
# shellcheck source=src/prefs.sh
. "$HERE/src/prefs.sh"
# shellcheck source=src/agy.sh
. "$HERE/src/agy.sh"
# shellcheck source=src/agentcmd.sh
. "$HERE/src/agentcmd.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

USAGE="kind.sh --role R [--repo DIR] [--not KIND] [--without KIND]... [--access read|write] [--session FILE] [--list | --kind KIND | --remember KIND] [--lane L] [--scenario S] [--graph-session NAME] [--same-kind-ok] [--data TAGS] [--model M] | register NAME --schema claude|codex|opencode [--command C] | unregister NAME | commands"
# The kinds herdr supports, from `herdr agent start --help` ("[possible values: a, b, c]").
supported_kinds() {
    ! herdr_bin || hx agent start --help 2>/dev/null | sed -n 's/.*possible values: \([^]]*\)].*/\1/p' | head -1 | tr -d ' ' | tr ',' ' '
}
case "${1:-}" in
    register)
        require_tools jq
        [ $# -ge 2 ] || usage "$USAGE"
        name="$2" schema="" cmd="$2"; shift 2
        while [ $# -gt 0 ]; do
            case "$1" in
                --schema) need_value "$1" $#; schema="$2"; shift 2 ;;
                --command) need_value "$1" $#; cmd="$2"; shift 2 ;;
                *) usage "$USAGE" ;;
            esac
        done
        [[ "$name" =~ ^[a-z][a-z0-9-]{0,31}$ ]] || die "NOT REGISTERED: a name is lower-case letters, digits and -, at most 32, and starts with a letter" 2
        case " $AGENTCMD_SCHEMAS agy $(supported_kinds) " in *" $name "*) die "NOT REGISTERED: $name is a built-in agent kind; take another name" 2 ;; esac
        # a word of the preferred-agents grammar (review, any, only) could never be named there
        [ "$(prefs_parse "$name" 2>/dev/null | jq -c .default)" = "[\"$name\"]" ] || die "NOT REGISTERED: $name is a word of the preferred-agents setting; take another name" 2
        case " $AGENTCMD_SCHEMAS " in *" ${schema:-none} "*) ;; *) die "NOT REGISTERED: --schema must be one of: $AGENTCMD_SCHEMAS" 2 ;; esac
        agentcmd_ok "$cmd" || die "NOT REGISTERED: --command must be an executable name or an absolute path, with no arguments and no shell characters" 2
        # shellcheck disable=SC2016  # jq variables
        agentcmd_save '. + {($n): {schema: $s, command: $c}}' --arg n "$name" --arg s "$schema" --arg c "$cmd" || exit 1
        printf 'REGISTERED %s schema %s runs %s\n' "$name" "$schema" "$cmd"
        agentcmd_run "$name" >/dev/null || printf 'NOTE %s\n' "$(agentcmd_missing "$name")"
        exit 0 ;;
    unregister)
        require_tools jq
        [ $# -eq 2 ] || usage "$USAGE"
        [ -n "$(agentcmd_get "$2" schema)" ] || die "NOT REGISTERED: $2 (kind.sh commands lists them)" 6
        # shellcheck disable=SC2016  # jq variables
        agentcmd_save 'del(.[$n])' --arg n "$2" || exit 1
        printf 'UNREGISTERED %s: a setting or lane that still names it treats it as a kind that is not installed\n' "$2"
        exit 0 ;;
    commands)
        require_tools jq
        [ $# -eq 1 ] || usage "$USAGE"
        agentcmd_json >/dev/null || die "$(agentcmd_file) is not a valid file of agent commands"
        for name in $(agentcmd_names); do
            printf 'COMMAND %s schema %s runs %s%s\n' "$name" "$(agentcmd_get "$name" schema)" "$(agentcmd_get "$name" command)" "$(agentcmd_run "$name" >/dev/null || printf ' (not installed)')"
        done
        exit 0 ;;
esac
role="" repo="" not="" access="" without=" " session="" mode=pick choice="" lane="" scenario="" gsession="" sameok=0 data="" model_over=""
while [ $# -gt 0 ]; do
    case "$1" in
        --role) need_value "$1" $#; role="$2"; shift 2 ;;
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        --not) need_value "$1" $#; not="$2"; shift 2 ;;
        --without) need_value "$1" $#; without="$without$2 "; shift 2 ;;
        --access) need_value "$1" $#; access="$2"; shift 2 ;;
        --session) need_value "$1" $#; session="$2"; shift 2 ;;
        --lane) need_value "$1" $#; lane="$2"; shift 2 ;;
        --scenario) need_value "$1" $#; scenario="$2"; shift 2 ;;
        --graph-session) need_value "$1" $#; gsession="$2"; shift 2 ;;
        --same-kind-ok) sameok=1; shift ;;
        --data) need_value "$1" $#; data="$data,$2"; shift 2 ;;
        --model) need_value "$1" $#; model_over="$2"; shift 2 ;;
        --list) mode=list; shift ;;
        --kind) need_value "$1" $#; choice="$2"; shift 2 ;;
        --remember) need_value "$1" $#; mode=remember; choice="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
[ -n "$role" ] || usage "$USAGE"
# An AFK second opinion is a fresh agent that has not seen the orchestrator's reasoning: it may be
# of the orchestrator's own kind, so --not does not count for it. Another kind runs it only when
# preferred-agents says so (second-opinion: any other, or a list).
[ "$scenario" != second-opinion ] || not=""
[ "$mode" != remember ] || [ -n "$session" ] || die "--remember needs --session FILE" 2
# --session is the plain kinds file (<role> <kind> lines), never the session YAML file: any other
# line refuses it, before any read or write, and the file is not touched (exit 2).
if [ -n "$session" ] && [ -f "$session" ]; then
    bad="$(awk '/^[[:space:]]*(#|$)/ {next} !/^[[:space:]]*[A-Za-z0-9_.-]+[[:space:]]+[A-Za-z0-9_.-]+[[:space:]]*$/ {print NR; exit}' "$session")"
    [ -z "$bad" ] || die "NOT A KINDS FILE: $session line $bad is not \"<role> <kind>\" (a session YAML file?); it is not touched. --session takes the kinds file, <scratch>/graph-kinds: the file resume.sh names in \"STANDING KINDS (role kind, from <file>)\"" 2
fi
require_tools jq yq
found="$(resolve roles "$role" "$repo")" || die "NO ROLE: $role" 6
rfile="${found%%	*}"
front="$(awk 'NR==1 && /^---$/ {f=1; next} f && /^---$/ {exit} f' "$rfile" | yq -o=json '.')" || die "ROLE: $rfile has no valid frontmatter" 6
# --model M: the lane or node model (lane.sh --input model[.<node>]=M) wins over the role's model:
# one word, the same for every kind (claude --model, codex and opencode -m, agy --model)
if [ -n "$model_over" ]; then
    case "$model_over" in *[!]A-Za-z0-9._:/@+[-]*) die "--model must be one word of letters, digits and . _ : / @ + - [ ] (got: $model_over)" 2 ;; esac
    front="$(jq -c --arg m "$model_over" '.model = $m' <<<"$front")"
fi
[ -n "$access" ] || access="$(printf '%s' "$front" | jq -r '.access // "write"')"
case "$access" in read | write) ;; *) die "--access must be read or write" 2 ;; esac
model="$(printf '%s' "$front" | jq -r '.model // empty')"
effort="$(printf '%s' "$front" | jq -r '.effort // empty')"
case "$effort" in *[!abcdefghijklmnopqrstuvwxyz]*) die "ROLE: effort of $rfile must be one word (low, medium, high)" 6 ;; esac
kinds="$(printf '%s' "$front" | jq -r '(.kind // ["claude"]) | if type == "array" then .[] else . end')"

supported="$(supported_kinds)"
# the registered commands: base NAME is the built-in kind behind a name (a built-in kind: itself)
regs="$(agentcmd_names | tr '\n' ' ')"
[ -z "$regs" ] || regs=" $regs"
is_reg() { case "$regs" in *" $1 "*) ;; *) return 1 ;; esac; }
base() { if is_reg "$1"; then agentcmd_get "$1" schema; else printf '%s\n' "$1"; fi; }
[ -z "$not" ] || not="$(base "$not")"
note=""
[ -n "$supported" ] || note="NOTE herdr did not list its supported kinds; only the role's kinds ($(printf '%s' "$kinds" | tr '\n' ' ' | sed 's/ $//')) were checked"

present() { # kind -> 0 when herdr supports it (or herdr gave no list) and it is on PATH
    case "$without" in *" $1 "*) return 1 ;; esac
    if is_reg "$1"; then
        [ -z "$supported" ] || case " $supported " in *" $(base "$1") "*) ;; *) return 1 ;; esac
        agentcmd_run "$1" >/dev/null; return
    fi
    if [ -n "$supported" ]; then
        case " $supported " in *" $1 "*) ;; *) return 1 ;; esac
    fi
    [ "$1" != agy ] || [ -z "$nologin" ] || return 1
    command -v "$1" >/dev/null 2>&1
}
# agy is installed but has no login: never started (it would open the browser), the user is asked
nologin=""
if command -v agy >/dev/null 2>&1 && ! agy_signed_in; then nologin="$(agy_no_login)"; fi
[ -z "$nologin" ] || [ "$choice" != agy ] || die "$nologin" 6

# The preferred-agents setting: allowed = the kinds it allows for this pick ("" = every kind).
root="" pattern="" lfile=""
if [ -n "$repo" ]; then e="$(repo_entry "$repo" 2>/dev/null)" && root="${e#*$'\t'}"; fi
[ -z "$lane" ] || [ -z "$root" ] || { lfile="$(lane_file "$root" "$lane")"; [ -f "$lfile" ] || lfile=""; }
[ -z "$lfile" ] || pattern="$(yq -r '.pattern // ""' "$lfile" 2>/dev/null)"
psess="${gsession:-${HERDR_GRAPH_SESSION:-}}"
if [ -z "$psess" ]; then
    if [ -n "$lfile" ]; then psess="$(lane_session "" "$(yq -r '.owner // ""' "$lfile" 2>/dev/null)")"; else psess="$(default_session)"; fi
fi
pstate="$(prefs_state "$psess" "$root" "$lane")"
ppick="$(prefs_pick "$pstate" "$role" "$scenario" "$pattern")"
pscope="$(jq -r '.scope' <<<"$pstate")" pkey="$(jq -r '.key' <<<"$ppick")"
pval="$(jq -r '.val | if type == "array" then "list" else . end' <<<"$ppick")"
allowed="" pnotes=""
case "$pval" in
    list)
        for k in $(jq -r '.val[]' <<<"$ppick"); do
            if present "$k"; then allowed="$allowed $k"
            elif [ "$k" != agy ] || [ -z "$nologin" ]; then pnotes="$pnotes${pnotes:+$'\n'}WARNING $k is not installed; ignored (preferred-agents, $pscope)"; fi
        done
        [ -n "$allowed" ] || [ -z "$nologin" ] || ! jq -e '.val | index("agy")' <<<"$ppick" >/dev/null || die "$nologin" 6
        [ -n "$allowed" ] || die "NO KIND: preferred-agents ($pscope: $(jq -r '.text' <<<"$pstate")) allows only $(jq -r '.val | join(", ")' <<<"$ppick") for $pkey, and none of them is installed" 6 ;;
    other)
        # any installed kind outside the default list; none: the default list itself
        defs=" $(jq -r '.default | if type == "array" then join(" ") else "" end' <<<"$ppick") "
        for k in $kinds $supported; do
            # agy is no "any other" kind: the user names it
            [ "$k" != agy ] || [ "$choice" = agy ] || continue
            case "$defs$allowed " in *" $k "*) continue ;; esac
            present "$k" && allowed="$allowed $k"
        done
        if [ -z "$allowed" ]; then
            for k in $defs; do present "$k" && allowed="$allowed $k"; done
            pnotes="NOTE preferred-agents: no kind outside the default list is installed for $pkey; the default list runs it"
        fi ;;
esac
allowed="${allowed# }"
not_installed() { # kind -> the refusal for a kind that is not there
    if is_reg "$1" && ! agentcmd_run "$1" >/dev/null; then die "$(agentcmd_missing "$1")" 6; fi
    die "NOT INSTALLED: $1 is not an installed kind herdr supports, nor a registered command (kind.sh commands)" 6
}
installed() { # kind -> 0 when it is present and the preference allows it
    present "$1" || return 1
    [ -z "$allowed" ] || case " $allowed " in *" $1 "*) ;; *) return 1 ;; esac
}
not_preferred() { # kind -> the refusal for a present kind the preference leaves out
    die "NOT PREFERRED: $1 is outside preferred-agents ($pscope: $(jq -r '.text' <<<"$pstate")); it allows $allowed for $pkey" 6
}

# Candidates, recommended first: role kinds that differ from --not, then other installed kinds
# that differ from --not, then --not itself. Each line: kind<TAB>tag<TAB>why.
# agy_last: agy is behind every other kind (a review, also by a role of the user's own whose name says
# so, as engine.sh reads it; an implementer is named; nobody named agy). agy_only: the user's own words
# allow only agy here. Other kinds that they listed and that are missing or failed do not make it so.
agy_named=0 agy_last=1 agy_only=0
if jq -e '.val | type == "array" and index("agy") != null' <<<"$ppick" >/dev/null || grep -qx agy <<<"$kinds"; then agy_named=1; fi
[ "$agy_named" = 0 ] || [ -n "$not" ] || [ -n "$scenario" ] || [[ "$role" == *review* ]] || [ "$(jq -rn --arg r "$role" "$PREFS_GROUPS_JQ"' $r | pgroup')" = review ] || agy_last=0
if [ "$pval" = list ]; then ! jq -e '.val == ["agy"]' <<<"$ppick" >/dev/null || agy_only=1
elif [ "$kinds" = agy ] && [ -z "$allowed" ]; then agy_only=1; fi
candidates() {
    local k seen=" " rec=""
    add() { # kind tag why
        case "$seen" in *" $1 "*) return ;; esac
        if [ "$1" = agy ] && [ "$agy_last" = 1 ] && [ "$2" != on-request ] && [ "$2" != same-kind ]; then return; fi
        seen="$seen$1 "
        local tag="$2"
        if [ -z "$rec" ] && [ "$tag" != same-kind ] && { [ "$tag" != on-request ] || [ "$agy_only" = 1 ]; }; then rec="$1"; tag="recommended"; fi
        printf '%s\t%s\t%s\n' "$1" "$tag" "$3"
    }
    if [ "$agy_only" = 1 ] && [ "$not" != agy ] && installed agy; then add agy on-request "the only kind that the user names here"; fi
    for k in $(jq -r '.val | if type == "array" then .[] else empty end' <<<"$ppick"); do
        [ "$(base "$k")" != "$not" ] && installed "$k" && add "$k" "" "first in preferred-agents ($pscope)${not:+, differs from the implementer ($not)}"
    done
    for k in $kinds; do
        [ "$(base "$k")" != "$not" ] && installed "$k" && add "$k" "" "in the role's kind list${not:+, differs from the implementer ($not)}"
    done
    for k in $supported; do
        [ "$k" != "$not" ] && installed "$k" && add "$k" "" "installed, not in the role's kind list${not:+, differs from the implementer ($not)}"
    done
    # a registered command that the user names (the setting, a role file) and that is the --not kind by its schema
    for k in $(jq -r '.val | if type == "array" then .[] else empty end' <<<"$ppick") $kinds; do
        if [ -n "$not" ] && is_reg "$k" && [ "$(base "$k")" = "$not" ] && installed "$k"; then
            add "$k" same-kind "a registered command of the implementer's kind ($not); the review would be same-model"
        fi
    done
    if [ -n "$not" ] && installed "$not" && { [ "$not" != agy ] || [ "$agy_last" = 0 ]; }; then
        if [ -z "$rec" ]; then
            add "$not" same-kind "the implementer's kind and the only one left; the review would be same-model"
        else
            add "$not" same-kind "the implementer's kind; the review would be same-model"
        fi
    fi
    if [ "$agy_last" = 1 ] && installed agy; then add agy on-request "never picked by itself here; it runs when the user chooses it"; fi
    for k in $regs; do
        if installed "$k"; then add "$k" on-request "a registered command (schema $(base "$k")); it runs when the user chooses it"; fi
    done
}

standing() { # -> the session's standing kind for the role, or nothing
    [ -n "$session" ] && [ -f "$session" ] || return 0
    awk -v r="$role" '$1 == r {k = $2} END {if (k != "") print k}' "$session"
}

list="$(candidates)"
lj='{}' held=0
[ -z "$lfile" ] || lj="$(read_json "$lfile")" || lj='{}'
extra_dirs "$lj"
agy_for_role() { # the arguments of agy for this role and lane (AGY_ARGS, AGY_HELD, AGY_GIT)
    local ld=""
    [ -z "$root" ] || ld="$(lane_dir "$root" 2>/dev/null)"
    agy_args "$access" "$(lane_checkout "$lj")" "$ld" "$model" "$effort" "$role" "$lane" ${EXTRA_DIRS[@]+"${EXTRA_DIRS[@]}"}
}
# a read role where git does not work for agy would stop on a question: another allowed kind goes
# first (never the implementer's); agy stays in the list, for the user's own choice
if [ "$access" = read ] && [ "$(head -1 <<<"$list" | cut -f1)" = agy ] &&
    [ -n "$(awk -F '\t' 'NR > 1 && $2 == ""' <<<"$list")" ]; then
    agy_for_role
    if [ -n "$AGY_GIT" ]; then
        list="$(awk -F '\t' -v OFS='\t' 'NR == 1 {$2 = ""; last = $0; next} NR == 2 {$2 = "recommended"} $2 == "same-kind" && last != "" {print last; last = ""} {print} END {if (last != "") print last}' <<<"$list")"
        pnotes="$pnotes${pnotes:+$'\n'}WARNING agy is not picked by itself for this read role: $AGY_GIT, so its sandbox cannot read the Git folder of the lane, and it would stop on a question at the first git command"
    fi
fi
diversity="" ddiv=""
# the data rules: the lane's mark and --data; with a mark, only kinds with an allowed profile
[ -z "$lfile" ] || data="$data,$(yq -r '(.data.tags // []) | join(",")' "$lfile" 2>/dev/null)"
dtags="$(printf '%s' "$data" | tr ' ' ',' | tr ',' '\n' | grep -E '^(phi|pii|baa)$' | sort -u | paste -sd, -)"
bad="$(printf '%s' "$data" | tr ' ' ',' | tr ',' '\n' | grep -vE '^(phi|pii|baa|none)?$' | head -1)"
[ -z "$bad" ] || die "--data: unknown tag $bad (the tags are phi, pii and baa)" 2
dr_rules="${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph/data-rules.yaml"
dkinds="" dwhy=""
if [ -n "$dtags" ] && [ -n "$list" ]; then
    # shellcheck disable=SC2013  # kind names are single words
    for k in $(cut -f1 <<<"$list"); do
        if is_reg "$k"; then dwhy="$dwhy${dwhy:+; }no profile covers the registered command $k"
        elif o="$(bash "$HERE/data-rules.sh" pick --kind "$k" --tags "$dtags" 2>&1)"; then dkinds="$dkinds $k"
        else dwhy="$dwhy${dwhy:+; }$(head -1 <<<"$o")"; fi
    done
    [ -n "$dkinds" ] || die "NO ALLOWED PROFILE: no installed kind has a profile that may handle $dtags ($dwhy)" 6
    list="$(awk -F '\t' -v ok="$dkinds " 'index(" " ok, " " $1 " ")' <<<"$list")"
    if [ -n "$not" ] && [ "$(cut -f1 <<<"$list")" = "$not" ]; then
        ddiv=1 diversity="DIVERSITY-OFF: the data rules allow only $not profiles for $dtags; a fresh $not agent runs this $role, so kind diversity is off"
    fi
fi
data_ok() { # kind -> 0 when the data rules let it run this pick
    [ -z "$dtags" ] || case "$dkinds " in *" $1 "*) ;; *) return 1 ;; esac
}
only_not() { # 0 when every allowed kind is the --not kind, itself or by the schema of a registered command
    local k
    for k in $allowed; do [ "$(base "$k")" = "$not" ] || return 1; done
}
if [ -z "$diversity" ] && [ -n "$not" ] && [ -n "$allowed" ] && only_not; then
    diversity="DIVERSITY-OFF: preferred-agents ($pscope: $(jq -r '.text' <<<"$pstate")) allows only $allowed for $pkey; a fresh $not agent runs this $role, so kind diversity is off"
fi
prefs_lines() {
    [ "$pkey" = none ] || printf 'PREFERRED %s (%s, %s)\n' "${allowed:-any}" "$pscope" "$pkey"
    [ -z "$pnotes" ] || printf '%s\n' "$pnotes"
    [ -z "$diversity" ] || printf '%s\n' "$diversity"
    [ -z "$nologin" ] || { [ "$agy_named" = 0 ] && [ "$mode" != list ]; } || printf 'WARNING agy is not signed in, so it is left out: %s\n' "${nologin#NOT SIGNED IN: }"
}
if [ -z "$list" ]; then
    [ -z "$nologin" ] || [ "$agy_named" = 0 ] || die "$nologin" 6
    others="" left=""
    [ -z "$supported" ] || others=" nor any other kind herdr supports"
    [ "$without" = " " ] || left=" (left out:${without% })"
    die "NO KIND: none of the role's kinds ($(printf '%s' "$kinds" | tr '\n' ' ' | sed 's/ $//'))$others is installed$left" 6
fi

case "$mode" in
    list)
        printf '%s\n' "$list" | awk -F '\t' '{printf "CANDIDATE %s%s: %s\n", $1, ($2 == "" ? "" : " " $2), $3}'
        s="$(standing)"
        if [ -n "$s" ]; then
            if present "$s" && ! installed "$s"; then
                echo "STANDING-UNAVAILABLE $s: outside preferred-agents ($pscope); ask again"
            elif ! installed "$s"; then
                echo "STANDING-UNAVAILABLE $s: not installed or left out; ask again"
            elif [ "$(base "$s")" = "$not" ]; then
                echo "STANDING-UNAVAILABLE $s: the implementer's kind; ask again"
            else
                echo "STANDING $s"
            fi
        fi
        [ -z "$note" ] || echo "$note"
        prefs_lines
        exit 0 ;;
    remember)
        ! present "$choice" || installed "$choice" || not_preferred "$choice"
        installed "$choice" || not_installed "$choice"
        mkdir -p "$(dirname "$session")"
        tmp="$(mktemp "$session.XXXXXX")" || die "could not write next to $session"
        { [ -f "$session" ] && awk -v r="$role" '$1 != r' "$session"; printf '%s %s\n' "$role" "$choice"; } >"$tmp" && mv "$tmp" "$session"
        printf 'STANDING %s %s\n' "$role" "$choice"
        exit 0 ;;
esac

if [ -n "$choice" ]; then
    ! present "$choice" || installed "$choice" || not_preferred "$choice"
    installed "$choice" || not_installed "$choice"
    data_ok "$choice" || die "NO ALLOWED PROFILE: $choice has no profile that may handle $dtags ($dwhy)" 6
    if [ -n "$not" ] && [ "$(base "$choice")" = "$not" ] && [ "$sameok" -eq 0 ]; then
        other="$(printf '%s\n' "$list" | awk -F '\t' '$2 != "same-kind" && $2 != "on-request" {print $1; exit}')"
        [ -z "$other" ] || die "SAME KIND: $choice is the implementer's kind and $other is allowed; a review is never by the implementer's kind while another kind is allowed (pick another kind; the user's own same-model pick: --same-kind-ok)" 6
    fi
    pick="$choice"
else
    s="$(standing)"
    if [ -n "$s" ] && [ "$(base "$s")" != "$not" ] && installed "$s" && data_ok "$s"; then
        pick="$s"
    else
        pick="$(printf '%s\n' "$list" | awk -F '\t' '$2 != "on-request" {print $1; exit}')"
        [ -n "$pick" ] || die "NO KIND: only $(cut -f1 <<<"$list" | paste -sd' ' -) is left for $role, and it runs only when the user names it (preferred-agents, their own role file, or --kind $(head -1 <<<"$list" | cut -f1))" 6
    fi
fi
prefs_lines
# from here on the pick is a built-in kind: a registered command runs as its schema
pcmd=""
! is_reg "$pick" || { pcmd="$pick"; pick="$(base "$pick")"; }
# the data rules' DIVERSITY-OFF (the only allowed kind) replaces SAME-KIND; a same-model pick on
# marked work that another allowed kind could run keeps it
[ -z "$not" ] || [ "$pick" != "$not" ] || [ -n "$ddiv" ] || echo "SAME-KIND: $pick is also the implementer's kind; the report must say this review was same-model"

args=""
# claude: the lane settings (no idle compaction, no autocompact override; see src/common.sh).
# Codex and OpenCode have no idle compaction and get no override from here: their arguments stay.
[ "$pick" != claude ] || args="--settings $LANE_CLAUDE_SETTINGS"
if [ -n "$model" ]; then
    case "$pick" in
        claude) args="$args --model $model" ;;
        opencode | codex) args="-m $model" ;;
    esac
fi
case "$pick" in
    agy)
        agy_for_role
        args="$AGY_ARGS" held="$AGY_HELD"
        agy_warnings "$access" ;;
    claude | codex) for d in ${EXTRA_DIRS[@]+"${EXTRA_DIRS[@]}"}; do args="${args:+$args }--add-dir $d"; done ;;
    *) [ "${#EXTRA_DIRS[@]}" -eq 0 ] || EXTRA_WARN="$EXTRA_WARN${EXTRA_WARN:+$'\n'}WARNING add_dirs: $pick has no option for more folders; left out" ;;
esac
[ -z "$effort" ] || [ "$pick" = agy ] || echo "NOTE effort $effort of the role reaches only agy; $pick runs with its own"
[ -z "$EXTRA_WARN" ] || printf '%s\n' "$EXTRA_WARN"
# the profile: with a mark, the allowed one of this kind; with none, the kind's default (when the
# rule file has one). Its args join ARGS; its env goes to herdr tab create --env (engine.sh start)
plines=""
if [ -n "$dtags" ]; then
    plines="$(bash "$HERE/data-rules.sh" pick --kind "$pick" --tags "$dtags" 2>&1)" || die "NO ALLOWED PROFILE: $(head -1 <<<"$plines")" 6
elif [ -f "$dr_rules" ] && [ -z "$pcmd" ]; then
    plines="$(bash "$HERE/data-rules.sh" pick --kind "$pick" --tags none 2>/dev/null | grep '^PROFILE ')" || plines=""
fi
pargs="$(sed -n 's/^ARG //p' <<<"$plines" | paste -sd' ' -)"
[ -z "$pargs" ] || args="${args:+$args }$pargs"
printf 'KIND %s\nARGS %s\nROLE %s (%s)\n' "$pick" "$args" "$rfile" "${found##*	}"
[ -z "$pcmd" ] || printf 'COMMAND %s %s\n' "$pcmd" "$(agentcmd_run "$pcmd")"
[ -z "$plines" ] || grep -E '^(PROFILE|ENV) ' <<<"$plines"
if [ "$access" = read ] && [ "$held" = 1 ]; then
    echo "GUARD agy: agy refuses a write in the checkout to its file tools, and its sandbox refuses it to a command; a command that runs outside the sandbox is not held, so the checkout must still be unchanged after the node"
    exit 0
fi
[ "$access" != read ] || echo "GUARD brief: $pick runs in its normal mode; the role's read-only rules are in its brief, and the checkout must be unchanged after the node"
