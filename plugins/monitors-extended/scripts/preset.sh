#!/usr/bin/env bash
# preset.sh -- the monitor presets of monitors-extended: ready-made monitor lanes for the monitor
# pattern of herdr-graph-engineering. It never starts a lane: render prints a start request that
# the orchestrator (herdr-graph-engineering:orchestrate) starts with its own scripts.
#
# Usage:
#   preset.sh list [--repo DIR]                  NAME<TAB>SOURCE<TAB>SUMMARY, one preset a line;
#                                                SOURCE is repo, user or plugin
#   preset.sh show NAME [--repo DIR]             SOURCE <source> <path>, then the file
#   preset.sh check FILE                         PRESET OK <name>, or PRESET BAD lines (exit 2)
#   preset.sh render NAME [--repo DIR] [--lane L] [--os linux|macos|wsl|windows] [--set KEY=VALUE ...]
#                                                one JSON object: lane, idea, inputs (targets,
#                                                interval, until, source: the preset file), probes (YAML text), probes_file,
#                                                streams (each with its mode, feeder or agent, and
#                                                its writeback), feeders, approvals, source
#   preset.sh ingest-list [--repo DIR]           the ingest presets: NAME<TAB>SOURCE<TAB>SUMMARY
#   preset.sh ingest-show NAME [--repo DIR]      SOURCE <source> <path>, then the file
#   preset.sh ingest-render NAME --scope S [--query Q] [--source SLUG] [--instance I] [--lane L]
#             [--command CMD] [--set KEY=VALUE ...]
#                                                one JSON object: preset, source, scope, query,
#                                                command, requires, env, file, and new: the
#                                                arguments of ingest.sh new of herdr-graph-engineering
#                                                (the orchestrator adds --repo and the approved --gate)
#
# Ingest presets feed an ingest lane (herdr-graph-engineering references/ingest.md). Their lookup is
# the same, with ingest-presets/ folders: <repo>/.herdr-graph/ingest-presets, then the user's
# ${XDG_CONFIG_HOME:-~/.config}/herdr-graph/ingest-presets, then <this plugin>/ingest-presets. The
# rendered command holds no value of the user: it reads INGEST_SCOPE, INGEST_QUERY and INGEST_LIMIT,
# and the credentials (JIRA_API_TOKEN, CLICKUP_TOKEN, gh's own login) from the environment at run
# time. ingest-render refuses (exit 2) a scope that does not match the preset, a value that looks
# like a token, key or password, writeback other than off, and a bad --lane or --instance slug.
#
# Lookup order (the same order herdr-graph-engineering uses for patterns):
#   1. <repo>/.herdr-graph/monitor-presets/NAME.yaml           the team's presets, committed
#   2. ${XDG_CONFIG_HOME:-~/.config}/herdr-graph/monitor-presets/NAME.yaml   the user's presets
#   3. <this plugin>/presets/NAME.yaml
# In each folder, when NAME.yaml is not there, a preset whose aliases: list holds NAME is the match:
# an alias is a second name of the same preset (show, render and start accept it; list shows it in
# the summary of the preset's row as "(also: ALIAS)").
#
# render refuses (exit 2), with a message that names the key and the rule: an unknown key, a value
# of the wrong type, a value with a single quote, a newline or another control character (probe
# reads keep option values inside single quotes), a --lane that is no lowercase slug of at most 24
# characters, and an interval over 45m (the monitor stuck rule pings at 60 min without a check line).
#
# The OS: --os, else found here: Darwin is macos; MINGW, MSYS and CYGWIN are windows (Git Bash);
# Linux whose kernel release names microsoft is wsl; else linux. A probe with os: linux is kept on
# wsl too (WSL is Linux); os may be one name or a list.
# when: BOOL-OPTION keeps a probe only when the option is true, unless: BOOL-OPTION only when it is false.
# A probe's requires: lists tools; when one is not installed at render time, the probe renders as a
# read that prints "n/a: TOOL is not installed (install it, then start the monitor again)" (no parse, no test, no approval). A probe's files:
# holds globs found at render time; the readable files fill {files}, single-quoted, and with none
# the probe renders as "n/a: no file matches ...". approve: true adds the probe's read to approvals.
# A feeder takes requires: (dropped when a tool is not installed: its stream stays with the agent),
# absent: (dropped when one of its tools is installed: a fallback reader), files: (globs found at
# render time fill {files}; with no readable file the feeder is dropped, as it would fail at each read)
# and approve: true (its read joins approvals), as a probe does.
# when: may be a list, and may name any option (a bool holds when true, another when not empty).
# absent: lists tools; the probe is kept only when none of them is installed (a fallback reader).
# present: lists tools; the probe is kept only when every one is installed (else dropped, never n/a:
# the first reader of a fallback chain). on_demand: true keeps a probe out of the probes file, so a
# check never runs it by itself: render lists it under on_demand (name, read, limit) and in the idea,
# and its read joins approvals with approve: true; the agent runs it with monitor.sh probe --read.
# A target is a cmd: read, or {read: "cmd: ...", os: OS or a list}: kept only on that OS, as a probe.
# Option types beyond the first seven: names, ids and match (each may be empty: no filter), choice
# (with choices: VALUE -> {FIELD: TEXT}, filling {KEY_FIELD}) and stamp (a past time; fills
# {KEY_epoch} and {KEY_utc}; after: OTHER makes it later than OTHER, a day past the start when
# empty). {window_s} and {window_m} are the interval plus 60 s. {graph_state} is herdr-graph-engineering's state
# folder; {start_epoch} is the render time (epoch seconds).
# Exit codes: 0 done, 2 usage or refused, 3 no such preset.
# Environment: HERDR_PRESET_NOW (epoch seconds) fixes the clock for until. HERDR_PRESET_TOOL_PATH
# (default PATH) is where requires: looks for tools, and HERDR_PRESET_ROOT (default /) is the root
# of the files: globs and of the WSL check: tests set both.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"

die() { printf '%s\n' "$1" >&2; exit "${2:-1}"; }
for t in jq yq git; do command -v "$t" >/dev/null 2>&1 || die "MISSING TOOL: $t (preset.sh needs jq, yq and git)" 2; done

cmd="${1:-}"
[ "$#" -gt 0 ] && shift
repo="" lane="" os="" sets=() scope="" query="" isource="" instance="" icommand="" has_scope=0
file=""
name=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --repo) repo="${2:-}"; shift 2 ;;
        --lane) lane="${2-}"; [ "$#" -ge 2 ] || die "--lane needs a value" 2; shift 2 ;;
        --os) os="${2:-}"; shift 2 ;;
        --set) [ "$#" -ge 2 ] || die "--set needs KEY=VALUE" 2; sets+=("$2"); shift 2 ;;
        --scope) [ "$#" -ge 2 ] || die "--scope needs a value" 2; scope="$2"; has_scope=1; shift 2 ;;
        --query) [ "$#" -ge 2 ] || die "--query needs a value" 2; query="$2"; shift 2 ;;
        --source) [ "$#" -ge 2 ] || die "--source needs a value" 2; isource="$2"; shift 2 ;;
        --instance) [ "$#" -ge 2 ] || die "--instance needs a value" 2; instance="$2"; shift 2 ;;
        --command) [ "$#" -ge 2 ] || die "--command needs a value" 2; icommand="$2"; shift 2 ;;
        -h | --help) sed -n '2,/^set -uo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
        -*) die "unknown option: $1" 2 ;;
        *) if [ "$cmd" = check ]; then file="$1"; else name="$1"; fi; shift ;;
    esac
done

top="$(git -C "${repo:-.}" rev-parse --show-toplevel 2>/dev/null)" || top=""
user_dir="${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph/monitor-presets"
kind="monitor"
case "$cmd" in ingest-*) kind="ingest" ;; esac
dirs() { # SOURCE<TAB>DIR, in lookup order
    if [ "$kind" = ingest ]; then
        [ -n "$top" ] && printf 'repo\t%s\n' "$top/.herdr-graph/ingest-presets"
        printf 'user\t%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph/ingest-presets"
        printf 'plugin\t%s\n' "$PLUGIN/ingest-presets"
        return 0
    fi
    [ -n "$top" ] && printf 'repo\t%s\n' "$top/.herdr-graph/monitor-presets"
    printf 'user\t%s\n' "$user_dir"
    printf 'plugin\t%s\n' "$PLUGIN/presets"
}
# looks_secret TEXT: 0 when it looks like a token, key or password (the same rule as ingest.sh)
looks_secret() {
    printf '%s' "$1" | grep -qiE 'gh[pousr]_[A-Za-z0-9]{16,}|github_pat_|(^|[^a-z])sk-[A-Za-z0-9_-]{16,}|xox[abprs]-|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY|bearer [A-Za-z0-9._~+/=-]{16,}|(password|passwd|secret|token|api[_-]?key)[[:space:]]*[=:][[:space:]]*[^[:space:]]+'
}
is_islug() { [ "${#1}" -le 48 ] && printf '%s' "$1" | LC_ALL=C grep -Eq '^[a-z0-9]+(-[a-z0-9]+)*$'; }
is_slug() { [ "${#1}" -le 24 ] && printf '%s' "$1" | LC_ALL=C grep -Eq '^[a-z0-9]+(-[a-z0-9]+)*$'; }
find_preset() { # NAME -> SOURCE<TAB>PATH of the first match: the file NAME.yaml, else a monitor
    # preset of that folder whose aliases: list holds NAME (a second name for the same preset)
    local src d f
    while IFS=$'\t' read -r src d; do
        [ -f "$d/$1.yaml" ] && { printf '%s\t%s\n' "$src" "$d/$1.yaml"; return 0; }
        [ "$kind" = monitor ] || continue
        for f in "$d"/*.yaml; do
            [ -f "$f" ] || continue
            grep -qF -e "$1" "$f" 2>/dev/null || continue
            yq -r '(.aliases // [])[]' "$f" 2>/dev/null | grep -qxF -e "$1" || continue
            printf '%s\t%s\n' "$src" "$f"
            return 0
        done
    done < <(dirs)
    return 1
}

# check_json JSON: the schema errors of one preset, one a line; none when it passes
check_json() {
    jq -r '
      def slug: type == "string" and test("^[a-z0-9]+(-[a-z0-9]+)*$") and length <= 24;
      def kind: (.read // "") | (capture("^(?<k>[a-z]+):") .k) // "";
      def among($l): . as $x | any($l[]; . == $x);
      (.options // []) as $o
      | ($o | map({(.key | tostring): (.type // "")}) | add // {}) as $types
      | [(.streams // [])[]? | .id] as $sids
      | [
          (if (.name | slug) then empty else "name: a lowercase slug of at most 24 characters" end),
          (if ((.summary // "") | length) > 0 then empty else "summary: missing" end),
          (if (.lane | slug) then empty else "lane: a lowercase slug of at most 24 characters" end),
          (if .aliases == null or ((.aliases | type) == "array" and all(.aliases[]; slug)) then empty else "aliases: a list of lowercase slugs of at most 24 characters (second names of the preset)" end),
          ($o | if type == "array" then empty else "options: a list" end),
          ($o[]? | select((.key // "" | tostring | test("^[a-z][a-z0-9_]*$")) | not) | "options: a bad key: \(.key)"),
          ($o[]? | select(.type | among(["duration","int","mb","regex","path-list","time","bool","names","ids","match","choice","stamp"]) | not) | "options: \(.key): an unknown type \(.type)"),
          ($o[]? | select(.default == null) | "options: \(.key): no default"),
          ($o[]? | select(.find != null and (.find | among(["gateway","route6"]) | not)) | "options: \(.key): find is gateway or route6 (the IPv4 default gateway, or true when an IPv6 default route exists)"),
          ($o[]? | select((.min != null and ((.min | tostring) | test("^[0-9]+$") | not)) or (.max != null and ((.max | tostring) | test("^[0-9]+$") | not))) | "options: \(.key): min and max are whole numbers (an int bound, or the most names of a names option)"),
          ($o[]? | select(.type == "choice" and ((.choices | type) != "object" or (.choices | length) == 0)) | "options: \(.key): a choice needs choices, a map of each value to its fields"),
          ($o[]? | select(.type == "choice" and (.choices | type) == "object" and ((.default | tostring) as $d | .choices | has($d) | not)) | "options: \(.key): the default is one of its choices"),
          ($o[]? | select(.type == "choice" and (.choices | type) == "object") | .key as $k | .choices | to_entries[] | select((.value | type) != "object" or any(.value | to_entries[]; (.key | test("^[a-z][a-z0-9_]*$") | not) or ((.value | type) != "string"))) | "options: \($k): choice \(.key): a map of field names to strings"),
          ($o[]? | select(.after != null and (.type != "stamp" or ($types[.after] != "stamp"))) | "options: \(.key): after names another stamp option, on a stamp option"),
          (if ((.targets // []) | type == "array" and length > 0) then empty else "targets: one or more cmd: reads are required (the monitor pattern needs targets)" end),
          ((.targets // [])[]? | select(((type == "string" and startswith("cmd: ")) or (type == "object" and ((.read // "") | type == "string" and startswith("cmd: ")))) | not) | "targets: not a cmd: read, or {read: cmd: ..., os: ...}: \(.)"),
          ((.targets // [])[]? | select(type == "object" and .os != null and ([.os] | flatten | length == 0 or any(.[]; among(["linux","macos","wsl","windows"]) | not))) | "targets: \(.read): os is linux, macos, wsl or windows, or a list of them"),
          ((.targets // [])[]? | (if type == "object" then .read else . end) | select(type == "string" and contains(";")) | "targets: a ; splits a target (monitor.sh splits targets on it): \(.)"),
          (if ((.probes // []) | type == "array" and length > 0) then empty else "probes: a list of one or more probes" end),
          ((.probes // [])[]? | select(((.name // "") | length) == 0) | "probes: a probe with no name"),
          ((.probes // [])[]? | select(kind | among(["cmd","http","file","lane","pr","mcp","page","panel","graph"]) | not) | "probes: \(.name): the read needs a read kind (cmd:, file:, panel:, ...)"),
          ((.probes // [])[]? | select((.parse // "") == "judge" and (kind | among(["cmd","file","panel","graph"]))) | "probes: \(.name): judge on a \(kind): read (monitor.sh runs that read and never gives it to the agent: use no parse and no test)"),
          ((.probes // [])[]? | select(.os != null and ([.os] | flatten | length == 0 or any(.[]; among(["linux","macos","wsl","windows"]) | not))) | "probes: \(.name): os is linux, macos, wsl or windows, or a list of them"),
          ((.probes // [])[]? | select(.requires != null and ([.requires] | flatten | any(.[]; type != "string" or (test("^[A-Za-z0-9._+-]+$") | not)))) | "probes: \(.name): requires lists tool names"),
          ((.probes // [])[]? | select(.files != null and ((.files | type) != "string" or ((.read // "") | contains("{files}") | not))) | "probes: \(.name): files is a string of globs, and the read holds {files}"),
          ((.probes // [])[]? | select(.files != null and (.files | type) == "string" and (.files | contains("\u0027") or test("[\"\\\\]"))) | "probes: \(.name): files holds no quote or backslash"),
          ((.probes // [])[]? | select(.approve != null and (.approve | type) != "boolean") | "probes: \(.name): approve is true or false"),
          ((.probes // [])[]? | select(.each != null and ($types[.each] | among(["path-list","names"]) | not)) | "probes: \(.name): each names no path-list or names option"),
          ((.probes // [])[]? | select(.when != null and ([.when] | flatten | length == 0 or any(.[]; type != "string" or ($types[.] == null)))) | "probes: \(.name): when names an option, or a list of options (a bool is kept when true, another option when it is not empty)"),
          ((.probes // [])[]? | select(.absent != null and ([.absent] | flatten | any(.[]; type != "string" or (test("^[A-Za-z0-9._+-]+$") | not)))) | "probes: \(.name): absent lists tool names"),
          ((.probes // [])[]? | select(.present != null and ([.present] | flatten | any(.[]; type != "string" or (test("^[A-Za-z0-9._+-]+$") | not)))) | "probes: \(.name): present lists tool names"),
          ((.probes // [])[]? | select(has("on_demand") and (.on_demand | type) != "boolean") | "probes: \(.name): on_demand is true or false"),
          ((.probes // [])[]? | select(.unless != null and $types[.unless] != "bool") | "probes: \(.name): unless names no bool option"),
          ((.probes // [])[]? | select(has("save") and (.save | type) != "boolean") | "probes: \(.name): save is true or false (monitor.sh writes the read to the reads folder of the lane, never to a path)"),
          ((.streams // []) | if length > 32 then "streams: at most 32" else empty end),
          ((.streams // [])[]? | . as $e | select((.id // "" | if $e.each then gsub("\\{n\\}"; "1") else . end | test("^[a-z0-9][a-z0-9_-]{0,63}$")) | not) | "streams: a bad id: \(.id)"),
          ((.streams // [])[]? | select(.kind | among(["line","bar","spark","scatter","heatmap","gauge","log","trace","table","kv","md","progress","alert","frame","pctl"]) | not) | "streams: \(.id): an unknown kind \(.kind)"),
          ((.streams // [])[]? | select(.writeback != null and (.writeback | among(["none","summary","finding"]) | not)) | "streams: \(.id): writeback is none, summary or finding"),
          ((.streams // [])[]? | select(.agent_series != null and ((.agent_series | type) != "array" or any(.agent_series[]; type != "string" or (test("^[A-Za-z0-9_.-]+$") | not)))) | "streams: \(.id): agent_series is a list of series ids (the probes whose series the agent pushes)"),
          ((.streams // [])[]? | select(.each != null and $types[.each] != "names") | "streams: \(.id): each names no names option"),
          ((.feeders // []) | if type == "array" then empty else "feeders: a list" end),
          ((.feeders // [])[]? | select(.each != null and $types[.each] != "names") | "feeders: \(.stream): each names no names option"),
          ((.feeders // [])[]? | select((.stream // "") as $s | any($sids[]; . == $s) | not) | "feeders: \(.stream): no stream of that id (a feeder feeds one stream of streams:)"),
          ((.feeders // [])[]? | select((.read // "") | (test("^(cmd|file): ") or test("^graph: health$")) | not) | "feeders: \(.stream): read is cmd:, file: or graph: health"),
          ((.feeders // [])[]? | select((.parse // "") | (. == "" or startswith("jq:") or startswith("regex:")) | not) | "feeders: \(.stream): parse is jq:PATH or regex:RE"),
          ((.feeders // [])[]? | select((.as // "value") | among(["value","lines","json"]) | not) | "feeders: \(.stream): as is value, lines or json"),
          ((.feeders // [])[]? | select(.after != null and (.as // "value") != "json") | "feeders: \(.stream): after needs as: json (it keeps the key of the last pushed record)"),
          ((.feeders // [])[]? | select(.after != null and ((.after | tostring | test("^(\\.[A-Za-z_][A-Za-z0-9_]*)+$")) | not)) | "feeders: \(.stream): after is a jq path (.key or .a.b)"),
          ((.feeders // [])[]? | select((.every // 10) as $ev | if ($ev | type) == "number" then ($ev < 5 or $ev > 3600) else ([$ev | tostring | capture("^\\{(?<k>[a-z][a-z0-9_]*)\\}$") .k] | if length == 0 then true else ($types[.[0]] != "int") end) end) | "feeders: \(.stream): every is a number of seconds, 5 to 3600, or {KEY} of an int option"),
          ((.feeders // [])[]? | select(.os != null and ([.os] | flatten | length == 0 or any(.[]; among(["linux","macos","wsl","windows"]) | not))) | "feeders: \(.stream): os is linux, macos, wsl or windows, or a list of them"),
          ((.feeders // [])[]? | select(.when != null and ([.when] | flatten | length == 0 or any(.[]; type != "string" or ($types[.] == null)))) | "feeders: \(.stream): when names an option, or a list of options"),
          ((.feeders // [])[]? | select(.unless != null and $types[.unless] != "bool") | "feeders: \(.stream): unless names no bool option"),
          ((.feeders // [])[]? | select(.requires != null and ([.requires] | flatten | any(.[]; type != "string" or (test("^[A-Za-z0-9._+-]+$") | not)))) | "feeders: \(.stream): requires lists tool names"),
          ((.feeders // [])[]? | select(.absent != null and ([.absent] | flatten | any(.[]; type != "string" or (test("^[A-Za-z0-9._+-]+$") | not)))) | "feeders: \(.stream): absent lists tool names"),
          ((.feeders // [])[]? | select(.files != null and ((.files | type) != "string" or ((.read // "") | contains("{files}") | not))) | "feeders: \(.stream): files is a string of globs, and the read holds {files}"),
          ((.feeders // [])[]? | select(.files != null and (.files | type) == "string" and (.files | contains("\u0027") or test("[\"\\\\]"))) | "feeders: \(.stream): files holds no quote or backslash"),
          ((.feeders // [])[]? | select(.approve != null and (.approve | type) != "boolean") | "feeders: \(.stream): approve is true or false"),
          ((.approvals // [])[]? | select((type == "string") or (type == "object" and .cmd != null) | not) | "approvals: a command, or an object with cmd")
        ] | .[]' <<<"$1"
}
# preset_json FILE: the preset as one JSON object; fails (no output) when it is no YAML object
preset_json() {
    local pj
    pj="$(yq -o=json -I=0 '.' "$1" 2>/dev/null)" || return 1
    jq -e 'type == "object"' >/dev/null 2>&1 <<<"$pj" || return 1
    printf '%s' "$pj"
}
# unsafe TEXT: why TEXT cannot go into a probe read (a single quote, a newline, a control character),
# else nothing
unsafe() {
    case "$1" in *"'"*) printf 'a single quote'; return ;; esac
    case "$1" in *$'\n'*) printf 'a newline'; return ;; esac
    if printf '%s' "$1" | LC_ALL=C grep -q '[[:cntrl:]]'; then printf 'a control character'; fi
}

case "$cmd" in
list)
    seen=" "
    while IFS=$'\t' read -r src d; do
        [ -d "$d" ] || continue
        for f in "$d"/*.yaml; do
            [ -f "$f" ] || continue
            n="$(basename "$f" .yaml)"
            case "$seen" in *" $n "*) continue ;; esac
            seen="$seen$n "
            if pj="$(preset_json "$f")"; then s="$(jq -r '.summary // ""' <<<"$pj")"
                a="$(jq -r 'if (.aliases | type) == "array" then .aliases | join(", ") else "" end' <<<"$pj")"
                [ -z "$a" ] || s="$s (also: $a)"
            else s="PRESET BAD: not a YAML object"; fi
            if [ "$src" != plugin ] && [ -f "$PLUGIN/presets/$n.yaml" ]; then s="$s (overrides plugin)"; fi
            printf '%s\t%s\t%s\n' "$n" "$src" "$s"
        done
    done < <(dirs)
    ;;
show)
    [ -n "$name" ] || die "usage: preset.sh show NAME" 2
    hit="$(find_preset "$name")" || die "NO PRESET: $name (preset.sh list shows the presets)" 3
    printf 'SOURCE %s %s\n' "${hit%%	*}" "${hit#*	}"
    cat "${hit#*	}"
    ;;
check)
    [ -n "$file" ] && [ -f "$file" ] || die "usage: preset.sh check FILE" 2
    j="$(preset_json "$file")" || die "PRESET BAD: $file: not YAML, or no YAML object" 2
    errs="$(check_json "$j")" || die "PRESET BAD: $file: the schema check failed" 2
    if [ -n "$errs" ]; then
        printf '%s\n' "$errs" | sed "s#^#PRESET BAD: $file: #" >&2
        exit 2
    fi
    printf 'PRESET OK %s\n' "$(jq -r '.name' <<<"$j")"
    ;;
render)
    [ -n "$name" ] || die "usage: preset.sh render NAME [--repo DIR] [--lane L] [--os linux|macos] [--set KEY=VALUE ...]" 2
    hit="$(find_preset "$name")" || die "NO PRESET: $name (preset.sh list shows the presets)" 3
    src="${hit%%	*}" path="${hit#*	}"
    j="$(preset_json "$path")" || die "PRESET BAD: $path: not YAML, or no YAML object" 2
    errs="$(check_json "$j")"
    [ -z "$errs" ] || die "PRESET BAD: $path: $(printf '%s' "$errs" | head -n 1)" 2
    [ -n "$top" ] || die "NOT A REPOSITORY: ${repo:-$(pwd)} (a preset reads this repository's herdr-graph folder)" 2
    gcd="$(cd "$top" && cd -P "$(git rev-parse --git-common-dir)" && pwd -P)" || die "no git common dir in $top" 2
    # the repository's name in herdr-graph-engineering: its primary checkout (the common dir without
    # /.git), as the engine passes it to --repo, also when this is a linked worktree
    case "$gcd" in */.git) primary="${gcd%/.git}" ;; *) primary="$top" ;; esac
    for pth in "$top" "$gcd" "$primary"; do
        why="$(unsafe "$pth")"
        # shellcheck disable=SC1003  # the pattern is one backslash
        case "$pth" in *'"'* | *'\'*) why="${why:-a double quote or a backslash}" ;; esac
        [ -z "$why" ] || die "REFUSED the repository path $pth: $why (probe reads keep paths inside quotes)" 2
    done
    me="$(id -un)"
    root="${HERDR_PRESET_ROOT:-}"
    case "$os" in
        "")
            case "$(uname -s)" in
                Darwin) os=macos ;;
                MINGW* | MSYS* | CYGWIN*) os=windows ;;
                *) if grep -qi microsoft "$root/proc/sys/kernel/osrelease" 2>/dev/null; then os=wsl; else os=linux; fi ;;
            esac ;;
        linux | macos | wsl | windows) ;;
        *) die "--os is linux, macos, wsl or windows (got: $os)" 2 ;;
    esac
    if [ -n "$lane" ]; then
        is_slug "$lane" || die "REFUSED --lane $lane: a lane name is a lowercase slug of at most 24 characters (letters, digits, single dashes)" 2
    else
        lane="$(jq -r '.lane' <<<"$j")"
    fi

    # the values: defaults, then --set
    vals="$(jq -c '[.options[] | {(.key): (.default | tostring)}] | add // {}' <<<"$j")"
    for kv in ${sets[@]+"${sets[@]}"}; do
        case "$kv" in *=*) ;; *) die "REFUSED --set $kv: KEY=VALUE" 2 ;; esac
        k="${kv%%=*}" v="${kv#*=}"
        [ "$(jq -r --arg k "$k" 'has($k)' <<<"$vals")" = true ] ||
            die "REFUSED $k: no such option of $name (options: $(jq -r 'keys | join(", ")' <<<"$vals"))" 2
        vals="$(jq -c --arg k "$k" --arg v "$v" '.[$k] = $v' <<<"$vals")"
    done

    now="${HERDR_PRESET_NOW:-$(date -u +%s)}"
    # requires:, absent: and find: look for tools in HERDR_PRESET_TOOL_PATH (default PATH)
    tool_path="${HERDR_PRESET_TOOL_PATH-$PATH}"
    tool_at() { # TOOL -> its path in tool_path, or status 1
        local d rest="$tool_path:"
        while [ -n "$rest" ]; do
            d="${rest%%:*}" rest="${rest#*:}"
            [ -n "$d" ] && [ -f "$d/$1" ] && [ -x "$d/$1" ] && { printf '%s' "$d/$1"; return 0; }
        done
        return 1
    }
    has_tool() { tool_at "$1" >/dev/null; }
    # find_auto KIND KEY: the value of an option with find: KIND whose value is auto, read from this
    # host at render time; dies (exit 2) with the reason when there is none
    #   gateway  the IPv4 default gateway: ip -4 route (linux, wsl), route -n get default (macos),
    #            Get-NetRoute 0.0.0.0/0 (windows)
    #   route6   true when an IPv6 default route exists, else false (no tool: false)
    find_auto() {
        local kind="$1" key="$2" tool out=""
        case "$os" in linux | wsl) tool=ip ;; macos) tool=route ;; *) tool=powershell.exe ;; esac
        local tp
        if ! tp="$(tool_at "$tool")"; then
            [ "$kind" = route6 ] && { printf 'false'; return 0; }
            die "REFUSED $key=auto: $tool is not installed, so no default route can be read: set $key=ADDRESS" 2
        fi
        case "$kind:$os" in
            gateway:linux | gateway:wsl) out="$("$tp" -4 route show default 2>/dev/null | awk '$1 == "default" && $2 == "via" {print $3; exit}')" ;;
            gateway:macos) out="$("$tp" -n get default 2>/dev/null | awk '$1 == "gateway:" {print $2; exit}')" ;;
            gateway:windows) out="$("$tp" -NoProfile -NonInteractive -Command '(Get-NetRoute -DestinationPrefix 0.0.0.0/0 -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1).NextHop' 2>/dev/null | tr -d '\r' | awk 'NF {print $1; exit}')" ;;
            route6:linux | route6:wsl) out="$("$tp" -6 route show default 2>/dev/null | awk '$1 == "default" {print "true"; exit}')" ;;
            route6:macos) out="$("$tp" -n get -inet6 default 2>/dev/null | awk '$1 == "gateway:" {print "true"; exit}')" ;;
            route6:windows) out="$("$tp" -NoProfile -NonInteractive -Command '@(Get-NetRoute -DestinationPrefix ::/0 -ErrorAction SilentlyContinue).Count' 2>/dev/null | tr -d '\r' | awk '$1 + 0 > 0 {print "true"; exit}')" ;;
        esac
        if [ "$kind" = route6 ]; then printf '%s' "${out:-false}"; return 0; fi
        printf '%s' "$out" | LC_ALL=C grep -Eq '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' ||
            die "REFUSED $key=auto: no IPv4 default route ($tool printed none on $os): set $key=ADDRESS, the address of your router" 2
        printf '%s' "$out"
    }
    paths="[]" stamps="{}"
    while IFS=$'\t' read -r k type fnd lo hi def; do
        v="$(jq -r --arg k "$k" '.[$k]' <<<"$vals")"
        why="$(unsafe "$v")"
        [ -z "$why" ] || die "REFUSED $k: $why in the value (probe reads keep values inside single quotes)" 2
        bad=""
        if [ "$v" = auto ]; then
            [ "$def" = auto ] || bad="auto is not a value of $k"
            [ -n "$bad" ] || [ "$fnd" = - ] || { v="$(find_auto "$fnd" "$k")" || exit 2; }
            case "$fnd:$type" in -:*) ;; *) type="found" ;; esac
            case "$type" in
                int) v="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)"; v="$(printf '%s' "$v" | tr -dc '0-9')"; v="${v:-1}" ;;
                time) v="+$((now + 7 * 86400))" ;;
                path-list) d="${XDG_CONFIG_HOME:-$HOME/.config}/herdr/plugins"; if [ -d "$d" ]; then v="$d"; else v=""; fi ;;
            esac
        else
            case "$type" in
                duration) printf '%s' "$v" | grep -Eq '^(0|[1-9][0-9]*)[smhd]$' || bad="a duration such as 30s, 15m, 2h" ;;
                int | mb) printf '%s' "$v" | grep -Eq '^(0|[1-9][0-9]*)$' || bad="an int, a whole number with no leading zero" ;;
                bool) case "$v" in true | false) ;; *) bad="a bool, true or false" ;; esac ;;
                regex)
                    if [ -z "$v" ]; then bad="a regex, not empty"
                    else grep -E -e "$v" </dev/null >/dev/null 2>&1; [ "$?" -ne 2 ] || bad="a regex that grep -E accepts"; fi ;;
                path-list) [ -n "$v" ] || bad="a path-list, paths separated by a colon" ;;
                time)
                    v="${v#time }"
                    if printf '%s' "$v" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'; then
                        jq -en --arg t "$v" '($t | fromdate | todate) == $t' >/dev/null 2>&1 || bad="a time that is a real date and time"
                    elif printf '%s' "$v" | grep -Eq '^(0|[1-9][0-9]*)[dh]$'; then
                        case "$v" in *d) v="+$((now + ${v%d} * 86400))" ;; *h) v="+$((now + ${v%h} * 3600))" ;; esac
                    else bad="a time: ISO-8601 UTC (2027-01-31T00:00:00Z) or days or hours from the start (7d, 12h)"; fi ;;
                names)
                    if [ -n "$v" ]; then
                        if printf '%s' "$v" | LC_ALL=C grep -Eq '^[A-Za-z0-9 ,._/:@()+-]*$'; then
                            # the spaces around a comma and at both ends are no part of a name
                            v="$(printf '%s' "$v" | sed -E 's/ *, */,/g; s/^ +//; s/ +$//')"
                            case ",$v," in *,,*) bad="names with no empty name between two commas, or at either end" ;; esac
                        else bad="names separated by commas, of letters, digits, spaces and . _ / : @ ( ) + - (no quote, dollar sign or backtick), or empty"; fi
                    fi ;;
                ids)
                    v="$(printf '%s' "$v" | sed -E 's/ *, */,/g; s/^ +//; s/ +$//')"
                    [ -z "$v" ] || printf '%s' "$v" | grep -Eq '^([0-9]+(,[0-9]+)*)?$' || bad="ids, whole numbers separated by commas, or empty" ;;
                match)
                    if [ -n "$v" ]; then
                        grep -E -e "$v" </dev/null >/dev/null 2>&1; [ "$?" -ne 2 ] || bad="a regex that grep -E accepts, or empty"
                        # the readers match it with jq (Oniguruma), a different dialect
                        [ -n "$bad" ] || jq -en --arg t "$v" '"" | test($t; "i") | true' >/dev/null 2>&1 || bad="a regex that both grep -E and jq accept (the readers match it with jq), or empty"
                        case "$v" in *'\<'* | *'\>'*) bad="a regex with no \\< or \\> (grep word marks that jq reads as a literal < or >: write \\b), or empty" ;; esac
                    fi ;;
                choice)
                    jq -e --arg k "$k" --arg v "$v" '.options[] | select(.key == $k) | .choices | has($v)' >/dev/null <<<"$j" ||
                        bad="one of $(jq -r --arg k "$k" '[.options[] | select(.key == $k) | .choices | keys_unsorted[]] | if length > 1 then (.[:-1] | join(", ")) + " or " + .[-1] else .[0] end' <<<"$j")" ;;
                stamp)
                    e="" aft="$(jq -r --arg k "$k" '.options[] | select(.key == $k) | .after // empty' <<<"$j")"
                    if [ -z "$v" ]; then :
                    elif printf '%s' "$v" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'; then
                        jq -en --arg t "$v" '($t | fromdate | todate) == $t' >/dev/null 2>&1 && e="$(jq -rn --arg t "$v" '$t | fromdate')"
                    elif printf '%s' "$v" | grep -Eq '^-(0|[1-9][0-9]*)[mhd]$'; then
                        n="${v#-}" n="${n%?}"
                        case "$v" in *m) e=$((now - n * 60)) ;; *h) e=$((now - n * 3600)) ;; *d) e=$((now - n * 86400)) ;; esac
                    elif printf '%s' "$v" | grep -Eq '^([01][0-9]|2[0-3]):[0-5][0-9]$'; then
                        # today at HH:MM, local time; a time later than now is yesterday, except for the end
                        # of a window (after:), which may be later than now
                        sod="$(date -d "@$now" +%H:%M:%S 2>/dev/null || date -r "$now" +%H:%M:%S 2>/dev/null)"
                        IFS=: read -r hh mm ss <<<"$sod"
                        hm="${v%%:*}" mn="${v#*:}"
                        e=$((now - 10#$hh * 3600 - 10#$mm * 60 - 10#$ss + 10#$hm * 3600 + 10#$mn * 60))
                        [ "$e" -le "$now" ] || [ -n "$aft" ] || e=$((e - 86400))
                    fi
                    if [ -n "$e" ] && [ "$e" -gt "$now" ] && [ -z "$aft" ]; then
                        bad="a stamp in the past (it is later than the start)" e=""
                    fi
                    if [ -n "$bad" ]; then :
                    elif [ -n "$v" ] && [ -z "$e" ]; then
                        bad="a stamp: ISO-8601 UTC (2027-01-31T13:50:00Z), a time before the start (-30m, -2h, -1d), today's local HH:MM (13:50), or empty"
                    elif [ -n "$e" ]; then
                        v="$(jq -rn --argjson e "$e" '$e | todate')"
                        stamps="$(jq -c --arg k "$k" --argjson e "$e" '.[$k] = $e' <<<"$stamps")"
                    fi ;;
            esac
        fi
        [ -z "$bad" ] || die "REFUSED $k=$v: $type: $bad" 2
        # min: and max: an int bound, or the most names of a names option
        if [ "$type" = int ] && [ "$lo" != - ] && [ "$v" -lt "$lo" ]; then die "REFUSED $k=$v: int: at least $lo" 2; fi
        if [ "$type" = int ] && [ "$hi" != - ] && [ "$v" -gt "$hi" ]; then die "REFUSED $k=$v: int: at most $hi" 2; fi
        if [ "$type" = names ] && [ "$hi" != - ] && [ -n "$v" ]; then
            cnt="$(printf "%s" "$v" | tr "," "\n" | grep -c .)"
            [ "$cnt" -le "$hi" ] || die "REFUSED $k=$v: names: at most $hi (got $cnt)" 2
        fi
        why="$(unsafe "$v")"
        [ -z "$why" ] || die "REFUSED $k=$v: $why in the value found for auto" 2
        if [ "$k" = interval ]; then
            n="${v%?}"
            case "$v" in *s) s=$n ;; *m) s=$((n * 60)) ;; *h) s=$((n * 3600)) ;; *d) s=$((n * 86400)) ;; esac
            [ "$s" -le 2700 ] || die "REFUSED interval=$v: at most 45m. The monitor stuck rule pings a monitor with no check line for 60 min, and the next line comes after the interval plus the check's own time" 2
        fi
        if [ "$type" = path-list ]; then
            paths="$(printf '%s\n' "$v" | tr ':' '\n' | while IFS= read -r p; do [ -n "$p" ] && [ -e "$p" ] && printf '%s\n' "$p"; done | jq -R . | jq -sc .)"
            v="$(jq -r 'join(":")' <<<"$paths")"
        fi
        vals="$(jq -c --arg k "$k" --arg v "$v" '.[$k] = $v' <<<"$vals")"
    done < <(jq -r '.options[] | [.key, .type, (.find // "-"), ((.min // "-") | tostring), ((.max // "-") | tostring), (.default | tostring)] | @tsv' <<<"$j")

    # a stamp with after: OTHER needs OTHER, is later than it, and is a day past the start when empty
    while IFS=$'\t' read -r k after; do
        e="$(jq -r --arg k "$k" '.[$k] // ""' <<<"$stamps")" o="$(jq -r --arg k "$after" '.[$k] // ""' <<<"$stamps")"
        if [ -n "$e" ] && [ -z "$o" ]; then die "REFUSED $k: $k needs $after" 2; fi
        if [ -n "$e" ] && [ "$e" -le "$o" ]; then die "REFUSED $k: $k must be after $after" 2; fi
        if [ -z "$e" ] && [ -n "$o" ] && [ "$((now + 86400))" -le "$o" ]; then die "REFUSED $k: $after is a day or more after the start, so the end of the window is not after it" 2; fi
        if [ -z "$e" ] && [ -n "$o" ]; then
            stamps="$(jq -c --arg k "$k" --argjson e "$((now + 86400))" '.[$k] = $e' <<<"$stamps")"
            vals="$(jq -c --arg k "$k" --argjson e "$((now + 86400))" '.[$k] = ($e | todate)' <<<"$vals")"
        fi
    done < <(jq -r '.options[] | select(.after != null) | [.key, .after] | @tsv' <<<"$j")
    # derived placeholders: {KEY_FIELD} of a choice, {KEY_epoch} and {KEY_utc} of a stamp (empty when
    # the stamp is), and {window_s} {window_m}: the interval plus 60 s, for a read of the window
    # since the last check
    der="$(jq -c --argjson s "$stamps" --argjson v "$vals" '
        [ (.options[] | select(.type == "choice") | .key as $k | .choices[$v[$k]] | to_entries[] | {("\($k)_\(.key)"): .value}),
          (.options[] | select(.type == "stamp") | .key as $k | $s[$k] as $e
            | {("\($k)_epoch"): (if $e then ($e | tostring) else "" end), ("\($k)_utc"): (if $e then ($e | strftime("%Y-%m-%d %H:%M:%S+0000")) else "" end)}) ]
        | add // {}' <<<"$j")" || die "render failed: the derived placeholders" 1
    iv="$(jq -r '.interval // ""' <<<"$vals")"
    if [ -n "$iv" ]; then
        n="${iv%?}"
        case "$iv" in *s) s=$n ;; *m) s=$((n * 60)) ;; *h) s=$((n * 3600)) ;; *d) s=$((n * 86400)) ;; esac
        der="$(jq -c --arg ws "$((s + 60))" --arg wm "$(((s + 60 + 59) / 60))" '. + {window_s: $ws, window_m: $wm}' <<<"$der")"
    fi
    # {panel_views}: the view.json of every repository the graph panel shows, single-quoted: this one
    # and each primary checkout of herdr-graph-engineering's repository registry ({panel_registry},
    # one per line), those with a view at render time; a gone path or one with no view is left out
    reg="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/repos"
    views="" seen_v=$'\n'
    while IFS= read -r r; do
        [ -n "$r" ] && [ -d "$r" ] || continue
        g="$(cd "$r" 2>/dev/null && cd -P "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P)" || continue
        f="$g/herdr-graph/view.json"
        [ -f "$f" ] && [ -z "$(unsafe "$f")" ] || continue
        case "$f" in *'"'* | *\\*) continue ;; esac
        case "$seen_v" in *$'\n'"$f"$'\n'*) continue ;; esac
        seen_v="$seen_v$f"$'\n' views="${views:+$views }'$f'"
    done < <(printf '%s\n' "$primary"; cat "$reg" 2>/dev/null)
    [ -n "$views" ] || views="'$gcd/herdr-graph/view.json'"
    [ -z "$(unsafe "$reg")" ] || reg=""
    der="$(jq -c --arg v "$views" --arg r "$reg" '. + {panel_views: $v, panel_registry: $r}' <<<"$der")"
    # {graph_state}: herdr-graph-engineering's state folder (its operation time log, optime.jsonl);
    # {start_epoch}: the render time in epoch seconds, the start of a since-the-start window
    der="$(jq -c --arg g "${reg%/repos}" --arg n "$now" '. + {graph_state: $g, start_epoch: $n}' <<<"$der")"

    # files_of GLOBS: the readable files (at most 40) the globs match under the root, single-quoted
    # and joined by spaces; a file with an unsafe name, a quote or a backslash is left out
    files_of() {
        local n=0 out="" pat f
        local -a pats
        read -r -a pats <<<"$1"
        for pat in "${pats[@]}"; do
            while IFS= read -r f; do
                if ! { [ -f "$f" ] && [ -r "$f" ] && head -c 1 "$f" >/dev/null 2>&1; }; then continue; fi
                [ -z "$(unsafe "$f")" ] || continue
                case "$f" in *'"'* | *\\*) continue ;; esac
                [ "$n" -lt 40 ] || break
                out="${out:+$out }'$f'" n=$((n + 1))
            done < <(compgen -G "$root$pat" 2>/dev/null)
        done
        printf '%s' "$out"
    }
    # requires: and files:, per probe index: {na: the n/a read} or {files: the quoted file list}
    na_read() { jq -rn --arg w "$1" '"cmd: awk '\''BEGIN {print \"n/a: \($w)\"}'\''"'; }
    pre="{}"
    while IFS=$'\037' read -r i reqs globs abs pres; do
        na="" list=""
        # absent: the probe is kept only when none of its tools is installed (a fallback reader)
        for t in $abs; do has_tool "$t" && { pre="$(jq -c --arg i "$i" '.[$i] = {drop: true}' <<<"$pre")"; continue 2; }; done
        # present: the probe is kept only when every one of its tools is installed (else dropped)
        for t in $pres; do has_tool "$t" || { pre="$(jq -c --arg i "$i" '.[$i] = {drop: true}' <<<"$pre")"; continue 2; }; done
        for t in $reqs; do has_tool "$t" || { na="$t is not installed (install it, then start the monitor again)"; break; }; done
        if [ -z "$na" ] && [ -n "$globs" ]; then
            list="$(files_of "$globs")"
            [ -n "$list" ] || na="no file matches $globs (the files are missing, or this user cannot read them)"
        fi
        if [ -n "$na" ]; then
            pre="$(jq -c --arg i "$i" --arg r "$(na_read "$na")" '.[$i] = {na: $r}' <<<"$pre")"
        elif [ -n "$list" ]; then
            pre="$(jq -c --arg i "$i" --arg l "$list" '.[$i] = {files: $l}' <<<"$pre")"
        fi
    done < <(jq -r '.probes | to_entries[] | [(.key | tostring), ([.value.requires // empty] | flatten | join(" ")), (.value.files // ""), ([.value.absent // empty] | flatten | join(" ")), ([.value.present // empty] | flatten | join(" "))] | join("\u001f")' <<<"$j")
    # feeders with requires:, absent: and files: the index of each one whose tool is not installed, whose
    # absent: tool is (a fallback reader, as for a probe), or whose files: globs match no readable file
    # (the feeder would fail at each read); the files found fill {files} of the others
    fdrop="[]"
    ffiles="{}"
    while IFS=$'\037' read -r i reqs abs globs; do
        for t in $abs; do has_tool "$t" && { fdrop="$(jq -c --arg i "$i" '. + [$i]' <<<"$fdrop")"; continue 2; }; done
        for t in $reqs; do has_tool "$t" || { fdrop="$(jq -c --arg i "$i" '. + [$i]' <<<"$fdrop")"; continue 2; }; done
        if [ -n "$globs" ]; then
            list="$(files_of "$globs")"
            if [ -z "$list" ]; then fdrop="$(jq -c --arg i "$i" '. + [$i]' <<<"$fdrop")"; continue; fi
            ffiles="$(jq -c --arg i "$i" --arg l "$list" '.[$i] = $l' <<<"$ffiles")"
        fi
    done < <(jq -r '(.feeders // []) | to_entries[] | [(.key | tostring), ([.value.requires // empty] | flatten | join(" ")), ([.value.absent // empty] | flatten | join(" ")), (.value.files // "")] | join("\u001f")' <<<"$j")

    ps_scope="-u $me"
    [ "$(jq -r '.all_users // "false"' <<<"$vals")" = true ] && ps_scope="-e"
    # a plugin preset is recorded by a stable name, never by the path of this versioned install folder,
    # which names old code, or nothing, after an update (herdr-graph-engineering src/view.sh monitor_source)
    rpath="$path"
    [ "$src" != plugin ] || rpath="plugin:monitors-extended/presets/${path##*/}"
    out="$(jq -c --argjson v "$vals" --argjson paths "$paths" --arg os "$os" --arg lane "$lane" \
        --arg user "$me" --arg gcd "$gcd" --arg repo "$primary" --arg ps "$ps_scope" --arg src "$src" --arg path "$rpath" --argjson pre "$pre" --argjson der "$der" --argjson fdrop "$fdrop" --argjson ffiles "$ffiles" '
      def fill($m): reduce ($m | to_entries[]) as $e (.; gsub("\\{" + $e.key + "\\}"; $e.value));
      def timeval: if startswith("+") then (.[1:] | tonumber | todate) else . end;
      ($v + $der + {user: $user, gcd: $gcd, repo: $repo, ps: $ps} | .until |= (if . then timeval else . end)) as $m
      | ((.options // []) | map({(.key): .type}) | add // {}) as $ty
      # each: one copy per path of a path-list option ({n}, {path}) or per name of a names option
      # ({n}, {name}); an empty option gives no copy
      | def items($k): if $ty[$k] == "path-list" then [$paths | to_entries[] | {n: (.key + 1 | tostring), path: .value}]
          else [($m[$k] // "") | split(",") | map(select(. != "")) | to_entries[] | {n: (.key + 1 | tostring), name: .value}] end;
      def expand: if .each then (. as $p | items($p.each)[] as $e | $p | del(.each)
          | with_entries(if (.value | type) == "string" then .value |= fill($e) else . end)) else . end;
      def osok: if .os == null then true else ([.os] | flatten | any(.[]; . == $os or (. == "linux" and $os == "wsl"))) end;
      def keep: osok and (if .when then ([.when] | flatten | all(.[]; ($m[.] // "") as $w | $w != "" and $w != "false")) else true end) and (if .unless then $m[.unless] != "true" else true end);
      [ .probes | to_entries[] | ($pre[.key | tostring] // {}) as $x | select($x.drop | not) | .value | select(keep)
        | if $x.na then (.read = $x.na | del(.parse, .test, .approve, .files, .save, .every)) else . end
        | ._ap = (.approve == true)
        | expand
        | del(.os, .when, .unless, .requires, .absent, .present, .approve)
        | with_entries(if (.value | type) == "string" then .value |= fill($m) else . end)
        | if .files then (.read |= fill({files: $x.files}) | del(.files)) else . end ] as $all
      | [ $all[] | select(.on_demand | not) | del(._ap, .on_demand) ] as $probes
      | [ $all[] | select(.on_demand) | del(._ap, .on_demand) ] as $ondemand
      | ([ (.approvals // [])[] | if type == "string" then {cmd: .} else . end | select(keep) | .cmd ]
         + [ $all[] | select(._ap) | .read | sub("^cmd: "; "") ]
         | reduce .[] as $a ([]; if any(.[]; . == $a) then . else . + [$a] end)) as $approvals
      | [ (.streams // [])[] | select(keep) | expand
          | select(if .needs then (.needs as $n | any($probes[]; .name == $n)) else true end)
          # agent_series: the series the agent pushes to a stream a feeder also feeds, kept only when
          # their probe is rendered (win-mem exists on WSL and Windows)
          | (if .agent_series then .agent_series |= [.[] | . as $a | select(any($probes[]; .name == $a))] else . end)
          | (if (.agent_series // []) == [] then del(.agent_series) else . end)
          | del(.os, .when, .unless, .needs) | with_entries(if .key == "agent_series" then . else .value |= (tostring | fill($m)) end) ] as $streams0
      # feeders (herdr-graph-engineering feeder.sh): a background read for one kept stream; the
      # kind, title and unit of the stream fill what the feeder leaves out
      # requires: a feeder whose tool is not installed is dropped (its stream stays with the agent);
      # approve: true adds the feeder read to approvals
      # files: the files found at render time fill {files} (a feeder with none is dropped above)
      | [ (.feeders // []) | to_entries[] | select((.key | tostring) as $k | $fdrop | index($k) | not)
          | (.key | tostring) as $k | .value
          | (if .files then (.read |= fill({files: $ffiles[$k]})) else . end)
          | select(keep) | expand | ._ap = (.approve == true) | del(.os, .when, .unless, .requires, .absent, .approve, .files)
          | with_entries(if (.value | type) == "string" then .value |= fill($m) else . end)
          # every: {KEY} of an int option becomes its number
          | (if (.every | type) == "string" then .every |= tonumber else . end)
          | .stream as $s | ([$streams0[] | select(.id == $s)][0]) as $st | select($st != null)
          | ({kind: $st.kind, title: $st.title} + (if ($st.unit // "") != "" then {unit: $st.unit} else {} end)) + . ] as $feeders0
      | [ $feeders0[] | del(._ap) ] as $feeders
      | ($approvals + [ $feeders0[] | select(._ap) | .read | sub("^cmd: "; "") ]
         | reduce .[] as $a ([]; if any(.[]; . == $a) then . else . + [$a] end)) as $approvals
      # mode: feeder (a feeder pushes every series), mixed (a feeder and the agent: agent_series), agent
      | [ $streams0[] | .id as $id
          | (if any($feeders[]; .stream == $id) then (if .agent_series then "mixed" else "feeder" end) else "agent" end) as $mode
          | (if $mode == "agent" then del(.agent_series) else . end)
          | .mode = $mode | .writeback = (if $mode == "mixed" then "summary" else (.writeback // (if $mode == "feeder" then "none" else "summary" end)) end) ] as $streams
      | ((.checks // "") | fill($m)) as $checks
      | ((.findings // "") | fill($m)) as $findings
      | {
          lane: $lane,
          source: ($src + " " + $path),
          inputs: {
            targets: ([.targets[] | if type == "object" then (select(keep) | .read) else . end | fill($m)] | join("; ")),
            interval: $m.interval,
            until: ("time " + $m.until),
            source: $path
          },
          probes_file: ($gcd + "/herdr-graph/reports/" + $lane + "-probes.yaml"),
          probes: ({probes: $probes} + (if ($feeders | length) > 0 then {feeders: $feeders} else {} end)),
          streams: $streams,
          feeders: $feeders,
          on_demand: $ondemand,
          approvals: $approvals,
          idea: ("Monitor preset \(.name) (monitors-extended): \(.summary)\n\n"
            + (if ($probes | length) > 1 then "Probe time: run the probes in parallel, so the check ends inside its 60 s limit: one monitor.sh probe --monitor \($lane) --repo REPO --name NAME for each probe, all started at once (&, then wait), never one after the other.\n\n" else "" end)
            + "Each check:\n\($checks)\n"
            + "Findings (each with the symptom, the evidence: ps lines, times from date -u, numbers; the suspected cause, the action, the tier, the confidence and the undo):\n\($findings)\n"
            + "Re-raise: a routed finding is raised again only when its value passes the last raised value plus its bar, never for small rises. A TELL from the orchestrator that says do not re-raise holds until the condition it names changes.\n\n"
            + "Data streams (monitor.sh push --monitor \($lane) --stream ID --kind KIND); push one alert record to the alerts stream for each raised finding. Each stream names its mode (feeder: a background feeder pushes its series, never push them yourself; mixed: a feeder pushes the series it names, you push only the series named for you; agent: you push it at each check) and its write-back (none, summary, finding):\n"
            + ([$streams[] | . as $x | ([$feeders[] | select(.stream == $x.id)][0]) as $f
                | "- \(.id) (\(.kind)\(if (.unit // "") != "" then ", " + .unit else "" end)): \(.title), from \(.from); "
                  + (if $x.mode == "mixed" then "mode mixed: a feeder pushes series \($f.series // "its series") every \($f.every // 10) s; you push series \($x.agent_series | join(", "))"
                     elif $f != null then "mode feeder, every \($f.every // 10) s" else "mode agent" end) + ", write-back \(.writeback)"] | join("\n"))
            + (if ($feeders | length) > 0 then "\n\nFeeders: the engine starts them while the lane watches. At each check run feeder.sh check --monitor \($lane) --repo REPO --restart first: a dead, silent or refused feeder is a finding (tier safe); while every feeder is ok, write nothing about the feeder streams. A check where every feeder is ok, no probe failed and no finding is new writes its one summary line and no narrative." else "" end)
            + (if ($ondemand | length) > 0 then "\n\nOn-demand reads: they are not in the probes file, so a check never runs them by itself. Run one only when a check rule says so: monitor.sh probe --monitor \($lane) --repo REPO --read READ --limit LIMIT, with READ the whole text after the name as one argument (it is approved once):\n" + ([$ondemand[] | "- \(.name): \(.read) (limit \(.limit // 60) s)"] | join("\n")) else "" end)
            + (if ($approvals | length) > 0 then "\n\nApprovals the user gives once: " + ($approvals | join(", ")) else "" end))
        }' <<<"$j")" || die "render failed for $path" 1
    probes_yaml="$(jq '.probes' <<<"$out" | yq -P '.' -)" || die "render failed: the probes YAML" 1
    jq -c --arg y "$probes_yaml" '.probes = $y' <<<"$out"
    ;;
ingest-list)
    seen=" "
    while IFS=$'\t' read -r src d; do
        for f in "$d"/*.yaml; do
            [ -f "$f" ] || continue
            n="$(basename "$f" .yaml)"
            case "$seen" in *" $n "*) continue ;; esac
            seen="$seen$n "
            printf '%s\t%s\t%s\n' "$n" "$src" "$(yq -r '.summary // ""' "$f" 2>/dev/null)"
        done
    done < <(dirs)
    ;;
ingest-show)
    [ -n "$name" ] || die "usage: preset.sh ingest-show NAME" 2
    hit="$(find_preset "$name")" || die "NO INGEST PRESET: $name (preset.sh ingest-list names them)" 3
    printf 'SOURCE %s %s\n' "${hit%%$'\t'*}" "${hit#*$'\t'}"
    cat "${hit#*$'\t'}"
    ;;
ingest-render)
    [ -n "$name" ] || die "usage: preset.sh ingest-render NAME --scope S [--query Q] [--source SLUG] [--instance I] [--lane L] [--command CMD] [--set KEY=VALUE ...]" 2
    hit="$(find_preset "$name")" || die "NO INGEST PRESET: $name (preset.sh ingest-list names them)" 3
    path="${hit#*$'\t'}"
    j="$(yq -o=json -I=0 '.' "$path" 2>/dev/null)" || die "BAD PRESET: $path is no YAML object" 2
    [ "$has_scope" -eq 1 ] || [ "$(jq -r '.scope_pattern // "."' <<<"$j")" != "." ] || die "REFUSED: --scope is required: $(jq -r '.scope' <<<"$j")" 2
    pat="$(jq -r '.scope_pattern // "."' <<<"$j")"
    [ "$has_scope" -eq 1 ] || printf '' | LC_ALL=C grep -Eq "$pat" || die "REFUSED: --scope is required: $(jq -r '.scope' <<<"$j")" 2
    printf '%s' "$scope" | LC_ALL=C grep -Eq "$pat" || die "REFUSED: --scope '$scope' does not match the preset: $(jq -r '.scope' <<<"$j")" 2
    src="${isource:-$(jq -r '.source // ""' <<<"$j")}"
    [ -n "$src" ] || die "REFUSED: --source SLUG is required for $name (a name such as sentry-errors)" 2
    is_islug "$src" || die "REFUSED: --source '$src': a lowercase slug of at most 48 characters" 2
    [ -z "$instance" ] || is_islug "$instance" || die "REFUSED: --instance '$instance': a lowercase slug of at most 48 characters" 2
    [ -z "$lane" ] || is_slug "$lane" || die "REFUSED: --lane '$lane': a lowercase slug of at most 24 characters" 2
    command_text="$(jq -r '.command // ""' <<<"$j")"
    if [ -z "$command_text" ]; then
        [ -n "$icommand" ] || die "REFUSED: $name needs --command CMD, a command that prints one JSON item a line" 2
        command_text="$icommand"
    elif [ -n "$icommand" ]; then
        die "REFUSED: $name renders its own command; use plugin-ingest-command for a command of your own" 2
    fi
    for v in "$scope" "$query" "$command_text" ${sets[@]+"${sets[@]}"}; do
        ! looks_secret "$v" || die "REFUSED: that looks like a token, key or password; credentials come from the environment or a connector, never from a preset or a lane file" 2
    done
    new=(--source "$src" --preset "$name" --scope "$scope")
    [ -z "$query" ] || new+=(--query "$query")
    new+=(--command "$command_text")
    [ -z "$instance" ] || new+=(--instance "$instance")
    [ -z "$lane" ] || new+=(--lane "$lane")
    # the preset's own settings (settings: [KEY=VALUE]), each unless the user set that key
    while IFS= read -r kv; do
        [ -n "$kv" ] || continue
        case "$kv" in *=*) ;; *) die "BAD PRESET: $path: settings holds $kv, not KEY=VALUE" 2 ;; esac
        case " ${sets[*]-} " in *" ${kv%%=*}="*) continue ;; esac
        new+=(--set "$kv")
    done < <(jq -r '(.settings // [])[] | tostring' <<<"$j")
    for kv in ${sets[@]+"${sets[@]}"}; do
        case "$kv" in *=*) ;; *) die "REFUSED: --set needs KEY=VALUE: $kv" 2 ;; esac
        case "$kv" in writeback=*) [ "${kv#*=}" = off ] || die "REFUSED: writeback stays off: posting upstream is not built" 2 ;; esac
        new+=(--set "$kv")
    done
    args_json="$(printf '%s\0' "${new[@]}" | jq -Rsc 'split("\u0000") | .[:-1]')"
    jq -cn --arg preset "$name" --arg source "$src" --arg scope "$scope" --arg query "$query" --arg command "$command_text" \
        --arg file "$path" --argjson p "$j" --argjson new "$args_json" '{preset: $preset, source: $source, scope: $scope, query: $query,
          command: $command, requires: ($p.requires // []), env: ($p.env // []), file: $file, new: $new}'
    ;;
*) die "usage: preset.sh list | show NAME | check FILE | render NAME [--lane L] [--os linux|macos] [--set KEY=VALUE ...] | ingest-list | ingest-show NAME | ingest-render NAME --scope S ..." 2 ;;
esac
