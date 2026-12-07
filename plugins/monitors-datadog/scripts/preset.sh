#!/usr/bin/env bash
# preset.sh -- the monitor presets of monitors-datadog: ready-made Datadog monitor lanes for the
# monitor pattern of herdr-graph-engineering. It never starts a lane: render prints a start request
# that the orchestrator (herdr-graph-engineering:orchestrate) starts with its own scripts.
#
# Usage:
#   preset.sh list [--repo DIR]                  NAME<TAB>SOURCE<TAB>SUMMARY, one preset a line;
#                                                SOURCE is repo, user or plugin
#   preset.sh show NAME [--repo DIR]             SOURCE <source> <path>, then the file
#   preset.sh check FILE                         PRESET OK <name>, or PRESET BAD lines (exit 2)
#   preset.sh render NAME [--repo DIR] [--lane L] [--os linux|macos|wsl|windows] [--set KEY=VALUE ...]
#                                                one JSON object: lane, idea, inputs (targets,
#                                                interval, until, source), probes (YAML text),
#                                                probes_file, streams, approvals, source
#
# Lookup order:
#   1. <repo>/.herdr-graph/monitor-presets/NAME.yaml           the team's presets, committed
#   2. ${XDG_CONFIG_HOME:-~/.config}/herdr-graph/monitor-presets/NAME.yaml   the user's presets
#   3. <this plugin>/presets/NAME.yaml
#
# render refuses (exit 2), with a message that names the key and the rule: an unknown key, a value
# of the wrong type or outside its min/max, a value with a single quote, a newline or another control
# character (probe reads keep option values inside single quotes), a --lane that is no lowercase slug
# of at most 24 characters, and an interval over 45m (the monitor stuck rule pings at 60 min without
# a check line). Option types: duration, time, int (with an optional min and max), bool, text,
# host, tag-key, id-list and match (a regular expression both grep -E and jq accept, or empty).
# A probe's requires: lists tools; when one is not installed at render time the probe renders as a
# read that prints "n/a: TOOL is not installed" (no parse, no test, no approval). approve: true adds
# the probe's read to approvals. --os is accepted for compatibility with the other preset plugins;
# this plugin's probes are the same on every OS.
#
# Exit codes: 0 done, 2 usage or refused, 3 no such preset.
# Environment: HERDR_PRESET_NOW (epoch seconds) fixes the clock for until. HERDR_PRESET_TOOL_PATH
# (default PATH) is where requires: looks for tools.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"

die() { printf '%s\n' "$1" >&2; exit "${2:-1}"; }
for t in jq yq git; do command -v "$t" >/dev/null 2>&1 || die "MISSING TOOL: $t (preset.sh needs jq, yq and git)" 2; done

cmd="${1:-}"
[ "$#" -gt 0 ] && shift
repo="" lane="" os="" sets=() file="" name=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --repo) repo="${2:-}"; shift 2 ;;
        --lane) lane="${2-}"; [ "$#" -ge 2 ] || die "--lane needs a value" 2; shift 2 ;;
        --os) os="${2:-}"; shift 2 ;;
        --set) [ "$#" -ge 2 ] || die "--set needs KEY=VALUE" 2; sets+=("$2"); shift 2 ;;
        -h | --help) sed -n '2,/^set -uo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
        -*) die "unknown option: $1" 2 ;;
        *) if [ "$cmd" = check ]; then file="$1"; else name="$1"; fi; shift ;;
    esac
done
case "$os" in "" | linux | macos | wsl | windows) ;; *) die "--os is linux, macos, wsl or windows (got: $os)" 2 ;; esac

top="$(git -C "${repo:-.}" rev-parse --show-toplevel 2>/dev/null)" || top=""
user_dir="${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph/monitor-presets"
is_slug() { [ "${#1}" -le 24 ] && printf '%s' "$1" | LC_ALL=C grep -Eq '^[a-z0-9]+(-[a-z0-9]+)*$'; }
dirs() { # SOURCE<TAB>DIR, in lookup order
    [ -n "$top" ] && printf 'repo\t%s\n' "$top/.herdr-graph/monitor-presets"
    printf 'user\t%s\n' "$user_dir"
    printf 'plugin\t%s\n' "$PLUGIN/presets"
}
find_preset() { # NAME -> SOURCE<TAB>PATH of the first match
    local src d
    while IFS=$'\t' read -r src d; do
        [ -f "$d/$1.yaml" ] && { printf '%s\t%s\n' "$src" "$d/$1.yaml"; return 0; }
    done < <(dirs)
    return 1
}
preset_json() { # FILE -> the preset as one JSON object
    local pj
    pj="$(yq -o=json -I=0 '.' "$1" 2>/dev/null)" || return 1
    jq -e 'type == "object"' >/dev/null 2>&1 <<<"$pj" || return 1
    printf '%s' "$pj"
}
check_json() { # JSON: the schema errors of one preset, one a line; none when it passes
    jq -r '
      def slug: type == "string" and test("^[a-z0-9]+(-[a-z0-9]+)*$") and length <= 24;
      def kind: (.read // "") | (capture("^(?<k>[a-z]+):") .k) // "";
      def among($l): . as $x | any($l[]; . == $x);
      def number: type == "number";
      (.options // []) as $o
      | [
          (if (.name | slug) then empty else "name: a lowercase slug of at most 24 characters" end),
          (if ((.summary // "") | length) > 0 then empty else "summary: missing" end),
          (if (.lane | slug) then empty else "lane: a lowercase slug of at most 24 characters" end),
          ($o | if type == "array" then empty else "options: a list" end),
          ($o[]? | select((.key // "" | tostring | test("^[a-z][a-z0-9_]*$")) | not) | "options: a bad key: \(.key)"),
          ($o[]? | select(.type | among(["duration","time","int","bool","text","host","tag-key","id-list","match"]) | not) | "options: \(.key): an unknown type \(.type)"),
          ($o[]? | select(.default == null) | "options: \(.key): no default"),
          ($o[]? | select(.min != null and (.min | number | not)) | "options: \(.key): min is a number"),
          ($o[]? | select(.max != null and (.max | number | not)) | "options: \(.key): max is a number"),
          ($o[]? | select(.min != null and .max != null and (.min > .max)) | "options: \(.key): min is at most max"),
          (if ((.targets // []) | type == "array" and length > 0) then empty else "targets: one or more cmd: reads are required (the monitor pattern needs targets)" end),
          ((.targets // [])[]? | select((type == "string" and startswith("cmd: ")) | not) | "targets: not a cmd: read: \(.)"),
          ((.targets // [])[]? | select(type == "string" and contains(";")) | "targets: a ; splits a target (monitor.sh splits targets on it): \(.)"),
          (if ((.probes // []) | type == "array" and length > 0) then empty else "probes: a list of one or more probes" end),
          ((.probes // [])[]? | select(((.name // "") | length) == 0) | "probes: a probe with no name"),
          ((.probes // [])[]? | select(kind | among(["cmd","http","file","lane","pr","mcp","page","panel","graph"]) | not) | "probes: \(.name): the read needs a read kind (cmd:, file:, panel:, ...)"),
          ((.probes // [])[]? | select((.parse // "") == "judge" and (kind | among(["cmd","file","panel","graph"]))) | "probes: \(.name): judge on a \(kind): read (monitor.sh runs that read and never gives it to the agent: use no parse and no test)"),
          ((.probes // [])[]? | select(.requires != null and ([.requires] | flatten | any(.[]; type != "string" or (test("^[A-Za-z0-9._+-]+$") | not)))) | "probes: \(.name): requires lists tool names"),
          ((.probes // [])[]? | select(.approve != null and (.approve | type) != "boolean") | "probes: \(.name): approve is true or false"),
          ((.probes // [])[]? | select(has("save") and (.save | type) != "boolean") | "probes: \(.name): save is true or false (monitor.sh writes the read to the reads folder of the lane, never to a path)"),
          ((.streams // []) | if length > 32 then "streams: at most 32" else empty end),
          ((.streams // [])[]? | select((.id // "" | test("^[a-z0-9][a-z0-9_-]{0,63}$")) | not) | "streams: a bad id: \(.id)"),
          ((.streams // [])[]? | select(.kind | among(["line","bar","spark","scatter","heatmap","gauge","log","trace","table","kv","md","progress","alert","frame"]) | not) | "streams: \(.id): an unknown kind \(.kind)"),
          ((.approvals // [])[]? | select((type == "string") or (type == "object" and .cmd != null) | not) | "approvals: a command, or an object with cmd")
        ] | .[]' <<<"$1"
}
# unsafe TEXT: why TEXT cannot go into a probe read (a single quote, a newline, a control character)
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
            if pj="$(preset_json "$f")"; then s="$(jq -r '.summary // ""' <<<"$pj")"; else s="PRESET BAD: not a YAML object"; fi
            if [ "$src" != plugin ] && [ -f "$PLUGIN/presets/$n.yaml" ]; then s="$s (overrides plugin)"; fi
            printf '%s\t%s\t%s\n' "$n" "$src" "$s"
        done
    done < <(dirs)
    ;;
show)
    [ -n "$name" ] || die "usage: preset.sh show NAME" 2
    hit="$(find_preset "$name")" || die "NO PRESET: $name (preset.sh list shows the presets)" 3
    printf 'SOURCE %s %s\n' "${hit%%$'\t'*}" "${hit#*$'\t'}"
    cat "${hit#*$'\t'}"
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
    [ -n "$name" ] || die "usage: preset.sh render NAME [--repo DIR] [--lane L] [--set KEY=VALUE ...]" 2
    hit="$(find_preset "$name")" || die "NO PRESET: $name (preset.sh list shows the presets)" 3
    src="${hit%%$'\t'*}" path="${hit#*$'\t'}"
    j="$(preset_json "$path")" || die "PRESET BAD: $path: not YAML, or no YAML object" 2
    errs="$(check_json "$j")"
    [ -z "$errs" ] || die "PRESET BAD: $path: $(printf '%s' "$errs" | head -n 1)" 2
    [ -n "$top" ] || die "NOT A REPOSITORY: ${repo:-$(pwd)} (a preset reads this repository's herdr-graph folder)" 2
    gcd="$(cd "$top" && cd -P "$(git rev-parse --git-common-dir)" && pwd -P)" || die "no git common dir in $top" 2
    case "$gcd" in */.git) primary="${gcd%/.git}" ;; *) primary="$top" ;; esac
    for pth in "$top" "$gcd" "$primary"; do
        why="$(unsafe "$pth")"
        # shellcheck disable=SC1003  # the pattern is one backslash
        case "$pth" in *'"'* | *'\'*) why="${why:-a double quote or a backslash}" ;; esac
        [ -z "$why" ] || die "REFUSED the repository path $pth: $why (probe reads keep paths inside quotes)" 2
    done
    if [ -n "$lane" ]; then
        is_slug "$lane" || die "REFUSED --lane $lane: a lane name is a lowercase slug of at most 24 characters (letters, digits, single dashes)" 2
    else
        lane="$(jq -r '.lane' <<<"$j")"
    fi

    vals="$(jq -c '[.options[] | {(.key): (.default | tostring)}] | add // {}' <<<"$j")"
    for kv in ${sets[@]+"${sets[@]}"}; do
        case "$kv" in *=*) ;; *) die "REFUSED --set $kv: KEY=VALUE" 2 ;; esac
        k="${kv%%=*}" v="${kv#*=}"
        [ "$(jq -r --arg k "$k" 'has($k)' <<<"$vals")" = true ] ||
            die "REFUSED $k: no such option of $name (options: $(jq -r 'keys | join(", ")' <<<"$vals"))" 2
        vals="$(jq -c --arg k "$k" --arg v "$v" '.[$k] = $v' <<<"$vals")"
    done

    now="${HERDR_PRESET_NOW:-$(date -u +%s)}"
    while IFS=$'\t' read -r k type def mn mx; do
        v="$(jq -r --arg k "$k" '.[$k]' <<<"$vals")"
        why="$(unsafe "$v")"
        [ -z "$why" ] || die "REFUSED $k: $why in the value (probe reads keep values inside single quotes)" 2
        bad=""
        if [ "$v" = auto ]; then
            [ "$def" = auto ] || bad="auto is not a value of $k"
            case "$type" in time) v="+$((now + 7 * 86400))" ;; esac
        else
            case "$type" in
                duration) printf '%s' "$v" | grep -Eq '^(0|[1-9][0-9]*)[smhd]$' || bad="a duration such as 30s, 15m, 2h" ;;
                int)
                    printf '%s' "$v" | grep -Eq '^(0|[1-9][0-9]*)$' || bad="an int, a whole number with no leading zero" ;;
                bool) case "$v" in true | false) ;; *) bad="a bool, true or false" ;; esac ;;
                text) [ "${#v}" -le 300 ] || bad="at most 300 characters" ;;
                host) printf '%s' "$v" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$' || bad="a host name such as datadoghq.com" ;;
                tag-key) printf '%s' "$v" | grep -Eq '^[A-Za-z0-9_.-]+$' || bad="a tag key of letters, digits, dots, underscores and dashes" ;;
                id-list)
                    v="$(printf '%s' "$v" | sed -E 's/ *, */,/g; s/^ +//; s/ +$//')"
                    [ -z "$v" ] || printf '%s' "$v" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9_.-]*(,[A-Za-z0-9][A-Za-z0-9_.-]*)*$' ||
                        bad="ids separated by commas, of letters, digits, dots, underscores and dashes, or empty" ;;
                match)
                    if [ -n "$v" ]; then
                        grep -E -e "$v" </dev/null >/dev/null 2>&1; [ "$?" -ne 2 ] || bad="a regex that grep -E accepts, or empty"
                        [ -n "$bad" ] || jq -en --arg t "$v" '"" | test($t; "i") | true' >/dev/null 2>&1 || bad="a regex that both grep -E and jq accept (the readers match it with jq), or empty"
                        case "$v" in *'\<'* | *'\>'*) bad="a regex with no \\< or \\> (write \\b), or empty" ;; esac
                    fi ;;
                time)
                    v="${v#time }"
                    if printf '%s' "$v" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'; then
                        jq -en --arg t "$v" '($t | fromdate | todate) == $t' >/dev/null 2>&1 || bad="a time that is a real date and time"
                    elif printf '%s' "$v" | grep -Eq '^(0|[1-9][0-9]*)[dh]$'; then
                        case "$v" in *d) v="+$((now + ${v%d} * 86400))" ;; *h) v="+$((now + ${v%h} * 3600))" ;; esac
                    else bad="a time: ISO-8601 UTC (2027-01-31T00:00:00Z) or days or hours from the start (7d, 12h)"; fi ;;
            esac
        fi
        if [ -z "$bad" ] && [ "$type" = int ]; then
            if [ -n "$mn" ] && [ "$v" -lt "$mn" ]; then bad="at least $mn"; fi
            if [ -z "$bad" ] && [ -n "$mx" ] && [ "$v" -gt "$mx" ]; then bad="at most $mx"; fi
        fi
        [ -z "$bad" ] || die "REFUSED $k=$v: $type: $bad" 2
        if [ "$k" = tags ]; then
            v="$(printf '%s' "$v" | sed -E 's/ *, */,/g; s/^ +//; s/ +$//')"
        fi
        if [ "$k" = interval ]; then
            n="${v%?}"
            case "$v" in *s) s=$n ;; *m) s=$((n * 60)) ;; *h) s=$((n * 3600)) ;; *d) s=$((n * 86400)) ;; esac
            [ "$s" -le 2700 ] || die "REFUSED interval=$v: at most 45m. The monitor stuck rule pings a monitor with no check line for 60 min, and the next line comes after the interval plus the check's own time" 2
        fi
        vals="$(jq -c --arg k "$k" --arg v "$v" '.[$k] = $v' <<<"$vals")"
    done < <(jq -r '.options[] | [.key, .type, (.default | tostring), (.min // ""), (.max // "")] | @tsv' <<<"$j")

    der="$(jq -c --argjson v "$vals" '((.options // []) | [.[] | select(.type == "match") | .key as $k | {($k + "_jq"): $v[$k]}]) | add // {}' <<<"$j")"
    iv="$(jq -r '.interval // ""' <<<"$vals")"
    if [ -n "$iv" ]; then
        n="${iv%?}"
        case "$iv" in *s) s=$n ;; *m) s=$((n * 60)) ;; *h) s=$((n * 3600)) ;; *d) s=$((n * 86400)) ;; esac
        der="$(jq -c --arg ws "$((s + 60))" --arg wm "$(((s + 60 + 59) / 60))" '. + {window_s: $ws, window_m: $wm}' <<<"$der")"
    fi

    tool_path="${HERDR_PRESET_TOOL_PATH-$PATH}"
    has_tool() {
        local d rest="$tool_path:"
        while [ -n "$rest" ]; do
            d="${rest%%:*}" rest="${rest#*:}"
            [ -n "$d" ] && [ -f "$d/$1" ] && [ -x "$d/$1" ] && return 0
        done
        return 1
    }
    na_read() { jq -rn --arg w "$1" '"cmd: awk '\''BEGIN {print \"n/a: \($w)\"}'\''"'; }
    pre="{}"
    while IFS=$'\037' read -r i reqs; do
        na=""
        for t in $reqs; do has_tool "$t" || { na="$t is not installed"; break; }; done
        [ -z "$na" ] || pre="$(jq -c --arg i "$i" --arg r "$(na_read "$na")" '.[$i] = {na: $r}' <<<"$pre")"
    done < <(jq -r '.probes | to_entries[] | [(.key | tostring), ([.value.requires // empty] | flatten | join(" "))] | join("\u001f")' <<<"$j")

    # the runtime helper of the Datadog preset: rendered into the lane's reports folder, with the
    # plugin version in its name so a changed helper gets a new approval. The skill writes it.
    runtime_file="" runtime_text=""
    if [ -f "$PLUGIN/scripts/pup-gate.sh" ]; then
        runtime_ver="$(jq -r '.version // "0"' "$PLUGIN/.claude-plugin/plugin.json" 2>/dev/null)"
        runtime_file="$gcd/herdr-graph/reports/$lane-pup-gate-$runtime_ver.sh"
        runtime_text="$(cat "$PLUGIN/scripts/pup-gate.sh")"
        case "$runtime_file" in *';'*) die "REFUSED the runtime path $runtime_file: a ; splits a target" 2 ;; esac
    fi
    out="$(jq -c --argjson v "$vals" --arg lane "$lane" --arg user "$(id -un)" --arg gcd "$gcd" \
        --arg repo "$primary" --arg src "$src" --arg path "$path" --arg runtime "$runtime_file" \
        --arg runtime_text "$runtime_text" --argjson pre "$pre" --argjson der "$der" '
      def fill($m): reduce ($m | to_entries[]) as $e (.; gsub("\\{" + $e.key + "\\}"; $e.value));
      def timeval: if startswith("+") then (.[1:] | tonumber | todate) else . end;
      ($v + $der + {user: $user, gcd: $gcd, repo: $repo, runtime: $runtime} | .until |= (if . then timeval else . end)) as $m
      | [ .probes | to_entries[] | ($pre[.key | tostring] // {}) as $x | .value
          | if $x.na then (.read = $x.na | del(.parse, .test, .approve, .requires, .save)) else . end
          | ._ap = (.approve == true)
          | del(.requires, .approve)
          | with_entries(if (.value | type) == "string" then .value |= fill($m) else . end) ] as $all
      | [ $all[] | del(._ap) ] as $probes
      | ([ (.approvals // [])[] | if type == "string" then {cmd: .} else . end | .cmd | fill($m) ]
          + [ $all[] | select(._ap) | .read | sub("^cmd: "; "") ]
          | reduce .[] as $a ([]; if any(.[]; . == $a) then . else . + [$a] end)) as $approvals
      | [ (.streams // [])[] | with_entries(.value |= (tostring | fill($m))) ] as $streams
      | ((.checks // "") | fill($m)) as $checks
      | ((.findings // "") | fill($m)) as $findings
      | {
          lane: $lane,
          source: ($src + " " + $path),
          inputs: {
            targets: ([.targets[] | fill($m)] | join("; ")),
            interval: $m.interval,
            until: ("time " + $m.until),
            source: $path
          },
          probes_file: ($gcd + "/herdr-graph/reports/" + $lane + "-probes.yaml"),
          runtime_file: $runtime,
          runtime: $runtime_text,
          probes: {probes: $probes},
          streams: $streams,
          approvals: $approvals,
          idea: ("Monitor preset \(.name) (monitors-datadog): \(.summary)\n\n"
            + "Each check:\n\($checks)\n"
            + "Findings (each with the symptom, the evidence: ids, names, states, times from date -u, numbers; the suspected cause, the action, the tier, the confidence and the undo):\n\($findings)\n"
            + "Re-raise: a routed finding is raised again only when its value passes the last raised value plus its bar, never for small rises. A TELL from the orchestrator that says do not re-raise holds until the condition it names changes.\n\n"
            + "Data streams (monitor.sh push --monitor \($lane) --stream ID --kind KIND); push one alert record to the alerts stream for each raised finding:\n"
            + ([$streams[] | "- \(.id) (\(.kind)\(if (.unit // "") != "" then ", " + .unit else "" end)): \(.title), from \(.from)"] | join("\n"))
            + (if ($approvals | length) > 0 then "\n\nApprovals the user gives once: " + ($approvals | join(", ")) else "" end))
        }' <<<"$j")" || die "render failed for $path" 1
    probes_yaml="$(jq '.probes' <<<"$out" | yq -P '.' -)" || die "render failed: the probes YAML" 1
    jq -c --arg y "$probes_yaml" '.probes = $y' <<<"$out"
    ;;
*) die "usage: preset.sh list | show NAME | check FILE | render NAME [--lane L] [--os linux|macos] [--set KEY=VALUE ...]" 2 ;;
esac
