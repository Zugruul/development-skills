#!/usr/bin/env bash
# src/gatepolicy.sh -- sourced by src/afk.sh; not run by itself.
# gate-policy (references/gate-policy.md): two parts. "local" is what must pass before a lane's agent
# pushes and reports done; "remote" is what must hold on GitHub before merge.sh calls the lane
# landable. A value is a preset (hotfix, fast, strict, ci-only, none) or free text (custom, --text).
# Scopes, the narrowest first: lane > lane type (pattern) > repository (session file, then the
# committed .herdr-graph/settings.yaml) > session > the default of the lane type. A lane type
# with no pull request (investigate, plan, review, adopt, task) keeps its default unless its lane type
# or the lane itself is set.
# Stored in the session file: .gatepolicy = {session: V, repos: {root: V}, patterns: {type: V},
# lanes: {"root|lane": V}}, V = {preset, text}.
# The engine reads only a policy that was set, never a default: a default is the gate that the
# orchestrator proposes, and what lane.sh new names when no gate is given (gp_focused_default):
#   - remote ignores CI (hotfix, fast): ci_verdict skips a failed check as "(gate-policy)", unless
#     ignore-ci has an explicit value for the lane (src/ci.sh, gp_ci_ignored);
#   - none: no gate and no review: the engine skips gate, review and post nodes (gp_none);
#   - local is the full suite (strict): lane.sh new takes the repository's gate as ci-local does,
#     unless ci-local has an explicit value (gp_new_preset).
# Needs: session_json (src/afk.sh), repo_entry, repo_setting, lane_file (src/common.sh).

GP_PRESETS="hotfix fast strict ci-only none custom"
# the lane types, in the order the status table shows them
GP_TYPES="hotfix fast solo pair preview atomic improve investigate plan review adopt task"

gp_nogate() { # lane type -> 0 when it opens no pull request
    case "$1" in investigate | plan | review | adopt | task) return 0 ;; esac
    return 1
}

gp_preset_values() { # preset -> "local<TAB>remote", the short words of the status table
    case "$1" in
        hotfix) printf 'none + self-review\tno CI wait\n' ;;
        fast) printf 'focused+shellcheck\tCI ignored\n' ;;
        strict) printf 'full + shellcheck\tCI + code review\n' ;;
        ci-only) printf 'none\tCI is the gate\n' ;;
        none) printf 'none, no review\tno CI wait\n' ;;
        *) printf 'custom, see below\tcustom\n' ;;
    esac
}

gp_default_values() { # lane type -> "local<TAB>remote" used when nothing is set
    case "$1" in
        hotfix) printf 'none + self-review\tno CI wait\n' ;;
        fast | solo) printf 'focused+shellcheck\tCI per ignore-ci\n' ;;
        pair | preview | atomic | improve) printf 'full + shellcheck\tCI + code review\n' ;;
        investigate | plan | review | adopt | task) printf 'no gate\tno PR\n' ;;
        *) printf 'full + shellcheck\tCI per ignore-ci\n' ;;
    esac
}

gp_root() { # dir or "" -> the repository root, or nothing
    local entry
    [ -n "$1" ] || return 0
    entry="$(repo_entry "$1" 2>/dev/null)" || return 0
    printf '%s\n' "${entry#*$'\t'}"
}

# gp_resolve SESSION-JSON ROOT TYPE LANE -> "preset<TAB>source<TAB>text"; preset "default" and
# source "default" when nothing set applies
gp_resolve() {
    local sj="$1" root="$2" type="$3" lane="$4" hit rf
    hit="$(jq -r --arg r "$root" --arg t "$type" --arg l "$lane" '(.gatepolicy // {}) as $g
        | if $l != "" and $r != "" and ($g.lanes[$r + "|" + $l] // null) != null then [$g.lanes[$r + "|" + $l], "lane"]
          elif $t != "" and ($g.patterns[$t] // null) != null then [$g.patterns[$t], "lane type"]
          else empty end
        | "\(.[0].preset)\t\(.[1])\t\(.[0].text // "")"' <<<"$sj" 2>/dev/null)"
    [ -z "$hit" ] || { printf '%s\n' "$hit"; return 0; }
    if [ -n "$type" ] && gp_nogate "$type"; then printf 'default\tdefault\t\n'; return 0; fi
    hit="$(jq -r --arg r "$root" '(.gatepolicy // {}) as $g
        | if $r != "" and ($g.repos[$r] // null) != null then [$g.repos[$r], "repository"] else empty end
        | "\(.[0].preset)\t\(.[1])\t\(.[0].text // "")"' <<<"$sj" 2>/dev/null)"
    [ -z "$hit" ] || { printf '%s\n' "$hit"; return 0; }
    if [ -n "$root" ]; then
        rf="$(repo_setting gate-policy "$root" 2>/dev/null)"
        if [ -n "$rf" ]; then
            case " $GP_PRESETS " in
                *" $rf "*) [ "$rf" = custom ] || { printf '%s\trepo file\t\n' "$rf"; return 0; } ;;
            esac
            printf 'custom\trepo file\t%s\n' "$(printf '%s' "$rf" | tr '\t\n' '  ')"
            return 0
        fi
    fi
    hit="$(jq -r '(.gatepolicy.session // null) | if . != null then "\(.preset)\tsession\t\(.text // "")" else empty end' <<<"$sj" 2>/dev/null)"
    [ -z "$hit" ] || { printf '%s\n' "$hit"; return 0; }
    printf 'default\tdefault\t\n'
}

gp_cut() { # width text -> the text, shortened with "..." to fit the width
    if [ "${#2}" -le "$1" ]; then printf '%s' "$2"; else printf '%s...' "${2:0:$(($1 - 3))}"; fi
}

# gp_row NAME PRESET SOURCE TYPE: one aligned line of the status table, 78 columns at most (80
# inside the settings block, which indents it by two)
gp_row() {
    local vals
    if [ "$2" = default ]; then vals="$(gp_default_values "$4")"; else vals="$(gp_preset_values "$2")"; fi
    printf '  %-12s%s %-18s  %s %-16s (%s)\n' "${1:0:11}" "local:" "${vals%%$'\t'*}" "remote:" "${vals#*$'\t'}" "$3"
}

# gp_status SESSION ROOT: the GATE-POLICY block of the settings: one row per lane type, then one
# per lane with its own policy (of ROOT, or of every repository without one), then each free text
gp_status() {
    local sj root="$2" t res preset src text texts="" extra lane key label dirof="" ldir=""
    sj="$(session_json "$1")"
    echo "GATE-POLICY (lane > lane type > repository > session > default)"
    extra="$(jq -r --arg l " $GP_TYPES " '(.gatepolicy.patterns // {}) | keys[] | select(. as $k | $l | contains(" \($k) ") | not)' <<<"$sj" 2>/dev/null)"
    for t in $GP_TYPES $extra; do
        res="$(gp_resolve "$sj" "$root" "$t" "")"
        IFS=$'\t' read -r preset src text <<<"$res"
        gp_row "$t" "$preset" "$src" "$t"
        if [ "$preset" = custom ]; then
            label="$src"
            [ "$src" != "lane type" ] || label="lane type $t"
            texts="$texts$label"$'\t'"$text"$'\n'
        fi
    done
    while IFS=$'\t' read -r key preset text; do
        [ -n "$key" ] || continue
        [ -z "$root" ] || [ "${key%|*}" = "$root" ] || continue
        lane="${key##*|}"
        # a closed lane keeps its policy (a restore needs it) but has no row
        [ "${key%|*}" = "$dirof" ] || { dirof="${key%|*}"; ldir="$(lane_dir "$dirof" 2>/dev/null)" || ldir=""; }
        [ -z "$ldir" ] || [ -f "$ldir/$lane.yaml" ] || [ ! -f "$ldir/closed/$lane.yaml" ] || continue
        gp_row "$lane" "$preset" lane ""
        [ "$preset" != custom ] || texts="${texts}lane $lane"$'\t'"$text"$'\n'
    done < <(jq -r '(.gatepolicy.lanes // {}) | to_entries[] | "\(.key)\t\(.value.preset)\t\(.value.text // "")"' <<<"$sj" 2>/dev/null)
    # one line per distinct free text, shortened to the width of a row
    printf '%s' "$texts" | awk -F'\t' '!seen[$0]++' | while IFS=$'\t' read -r src text; do
        [ -n "$src" ] || continue
        gp_cut 78 "  custom ($src): $text"; echo
    done
}

# session.sh writes the value (it owns the lock); this checks it first
gp_check_value() { # preset text -> dies with a usage error when the value is not one
    case " $GP_PRESETS " in *" $1 "*) ;; *) die "gate-policy takes hotfix, fast, strict, ci-only, none or custom (--text \"...\"), status or clear" 2 ;; esac
    [ "$1" != custom ] || [ -n "$2" ] || die "gate-policy custom needs --text \"<what must pass locally and on GitHub>\"" 2
    case "$2" in *[[:cntrl:]]*) die "--text must be one line of text" 2 ;; esac
}

gp_lane_type() { # root lane -> the lane's pattern, from its lane file
    yq -r '.pattern // ""' "$(lane_file "$1" "$2")" 2>/dev/null
}

# gp_ci_ignored SESSION REPO LANE -> 0 when a set policy (never a default) does not wait for CI
gp_ci_ignored() {
    local root res
    root="$(gp_root "$2")"
    [ -n "$root" ] && [ -n "$3" ] || return 1
    res="$(gp_resolve "$(session_json "$1")" "$root" "$(gp_lane_type "$root" "$3")" "$3")"
    case "${res%%$'\t'*}" in hotfix | fast | none) return 0 ;; esac
    return 1
}

# gp_none SESSION REPO LANE -> 0 when a set policy is none: the engine skips the lane's gate and
# review nodes (and a review's post step) when they would start, with the reason "gate-policy none"
gp_none() {
    local root res
    root="$(gp_root "$2")"
    [ -n "$root" ] && [ -n "$3" ] || return 1
    res="$(gp_resolve "$(session_json "$1")" "$root" "$(gp_lane_type "$root" "$3")" "$3")"
    [ "${res%%$'\t'*}" = none ]
}

# gp_new_preset SESSION REPO TYPE GIVEN -> the preset of a lane that lane.sh new makes: its own one
# (--gate-policy) when given, else what the scopes give; "default" when nothing is set
gp_new_preset() {
    local root res
    [ -z "$4" ] || { printf '%s\n' "$4"; return 0; }
    root="$(gp_root "$2")"
    res="$(gp_resolve "$(session_json "$1")" "$root" "$3" "")"
    printf '%s\n' "${res%%$'\t'*}"
}

# gp_focused_default PRESET TYPE -> 0 when no policy is set and the lane type has the focused local gate
gp_focused_default() {
    [ "$1" = default ] || return 1
    case "$(gp_default_values "$2")" in focused*) return 0 ;; esac
    return 1
}
