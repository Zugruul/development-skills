#!/usr/bin/env bash
# src/gatepolicy.sh -- sourced by src/afk.sh; not run by itself.
# gate-policy (references/gate-policy.md): two parts. "local" is what must pass before a lane's agent
# pushes and reports done; "remote" is what must hold on GitHub before merge.sh calls the lane
# landable. A value is a preset (hotfix, fast, strict, ci-browser, ci-only, none) or free text (custom, --text).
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
#     unless ci-local has an explicit value (gp_new_preset);
#   - ci-browser: the lane lands only when CI passed (gp_ci_required, src/ci.sh): no check at all, only
#     skipped checks and a job that GitHub never started are no pass.
# Every set policy also reaches the agents: gp_brief is the "## Tests here and on GitHub" section of a
# brief (engine.sh node_brief) and of a follow-up (brief.sh), gp_unaware names the lanes whose agent
# works with an older one, and gp_gate_warning says when a gate command looks as if it breaks it.
# Needs: session_json, lane_session, setting_state (src/afk.sh), repo_entry, repo_setting, repo_registry,
# state_root, lane_file (src/common.sh).

GP_PRESETS="hotfix fast strict ci-browser ci-only none custom"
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
        ci-browser) printf 'no browser tests\tCI incl. browser\n' ;;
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
    case " $GP_PRESETS " in *" $1 "*) ;; *) die "gate-policy takes hotfix, fast, strict, ci-browser, ci-only, none or custom (--text \"...\"), status or clear" 2 ;; esac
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

# gp_ci_required SESSION REPO LANE -> 0 when the set policy is ci-browser: the lane lands only when CI passed
gp_ci_required() {
    local root res
    root="$(gp_root "$2")"
    [ -n "$root" ] && [ -n "$3" ] || return 1
    res="$(gp_resolve "$(session_json "$1")" "$root" "$(gp_lane_type "$root" "$3")" "$3")"
    [ "${res%%$'\t'*}" = ci-browser ]
}

# ---- the policy in the briefs ----------------------------------------------------------------------
GP_SECTION="## Tests here and on GitHub"

# gp_role ROLE: 0 for a role that can run tests. Named are the roles that run none, so a role of the
# user's own and an agent with no recorded role get the section
gp_role() {
    case "$1" in
        monitor | poster | fetcher | task-reporter | ui-options-designer | ui-reporter | ui-researcher | ui-taste) return 1 ;;
    esac
    return 0
}

# gp_brief SESSION REPO TYPE LANE ROLE: the section of a brief, read from the settings now, or nothing:
# no policy is set for the lane and ignore-ci is off, or the role runs no tests. A free text goes in word
# for word. With ignore-ci on for the lane, the last line says not to wait for CI, whatever the policy says.
gp_brief() {
    local res preset text here="" remote="" ign
    gp_role "$5" || return 0
    res="$(gp_resolve "$(session_json "$1")" "$(gp_root "$2")" "$3" "$4")"
    preset="${res%%$'\t'*}" text="${res#*$'\t'}"
    text="${text#*$'\t'}"
    ign="$(setting_state ignore-ci "$1" "$2" "$4" 2>/dev/null)"
    case "$ign" in on*) ;; *) ign="" ;; esac
    case "$preset" in
        hotfix) here="no gate and no suite. Review your own diff once."
            remote="nobody waits for a CI that still runs." ;;
        fast) here="only the focused tests of the changed parts, and shellcheck."
            remote="a CI result does not hold this lane." ;;
        strict) here="the full suite and shellcheck must pass. When the lane has a gate node, that node runs the full suite, not you."
            remote="CI and a code review must pass before the merge." ;;
        ci-browser) here="the lint, the types and the unit tests of the changed parts. Run no browser or end-to-end test on this computer, also not a single one."
            remote="CI runs the rest, browser tests included. The lane can merge only when CI passed, unless the user set ignore-ci. Read a browser failure in the CI log." ;;
        ci-only) here="no test has to pass before you push. Run no suite."
            remote="CI is the gate." ;;
        none) here="no gate and no review. Run no suite."
            remote="nobody waits for CI." ;;
        custom) ;;
        *) [ -n "$ign" ] || return 0 ;;
    esac
    if [ -n "$ign" ]; then
        remote="ignore-ci is $ign. Do not wait for GitHub Actions CI: no wait for a check or a runner, no workflow run started to wait for it, and no question to the user about a runner. The local gate is the gate; end your work without CI, and say in your output what CI did not check. This wins over every other line about CI in this brief."
        [ "$preset" != strict ] || remote="a code review must pass before the merge; $remote"
    fi
    if [ "$preset" = default ]; then printf '\n%s\n- On GitHub: %s\n' "$GP_SECTION" "$remote"; return 0; fi
    printf '\n%s\nThe user set this gate policy (%s). Where another text of this brief says something else about which tests run here, this section wins.\n' "$GP_SECTION" "$preset"
    if [ "$preset" = custom ]; then printf -- '- Here and on GitHub, in the user'"'"'s words: %s\n' "$text"
    else printf -- '- Here: %s\n' "$here"; fi
    case "$5" in browser-*) printf -- '- Your look at the running app is not a test suite: do it as your role says.\n' ;; esac
    [ -z "$remote" ] || printf -- '- On GitHub: %s\n' "$remote"
}

# gp_section < TEXT: the section in a brief, or nothing
gp_section() {
    awk -v h="$GP_SECTION" '$0 == h && !seen {on = seen = 1; print; next} on && /^## / {on = 0} on && NF'
}

# the section an agent got last: <state>/herdr-graph/gatepolicy/<agent>.md
gp_known_file() { printf '%s/gatepolicy/%s.md\n' "$(state_root)" "$1"; }

# gp_known_write AGENT < TEXT: records the section of a text that was sent. A whole brief without one
# drops the record; a follow-up without one keeps it: the agent still has the older section
gp_known_write() {
    local t s f
    t="$(cat)" f="$(gp_known_file "${1:?}")"
    s="$(gp_section <<<"$t")"
    if [ -n "$s" ]; then mkdir -p "${f%/*}" && printf '%s\n' "$s" >"$f"
    elif grep -qx '## Brief' <<<"$t"; then rm -f "$f"; fi
}

# gp_lane_files: "root<TAB>lane file" for each open lane of the registered repositories
gp_lane_files() {
    local root d f
    while IFS= read -r root; do
        [ -d "$root" ] || continue
        d="$(lane_dir "$root" 2>/dev/null)" || continue
        for f in "$d"/*.yaml; do [ ! -f "$f" ] || printf '%s\t%s\n' "$root" "$f"; done
    done < <(cat "$(repo_registry)" 2>/dev/null)
}

# gp_agent_brief AGENT: the section for a follow-up to a lane's agent; nothing for another agent
gp_agent_brief() {
    local root f lj role type lane owner
    while IFS=$'\t' read -r root f; do
        grep -qF -- "$1" "$f" 2>/dev/null || continue
        lj="$(read_json "$f" 2>/dev/null)" || continue
        IFS=$'\x1f' read -r lane type owner role < <(jq -r --arg a "$1" '. as $l
            | ([(.nodes // {}) | to_entries[] | select(.value.agent == $a or .value.start.agent == $a) | .key][0]) as $n
            | select($n != null or any((.owned // [])[]; .kind == "agent" and .status == "owned" and .name == $a))
            | [.lane, .pattern // "", .owner // "",
               (if $n != null then $l.graph[$n].agent // "" elif any((.data_requests // [])[]; .agent == $a) then "fetcher" else "" end)]
            | join("\u001f")' <<<"$lj" 2>/dev/null) || continue
        gp_brief "$(lane_session "" "$owner")" "$root" "$type" "$lane" "$role"
        return 0
    done < <(gp_lane_files)
}

# gp_unaware SESSION ROOT TYPE LANE [WHAT]: after a change of the scope that the arguments name (all "": the
# session; WHAT changed: "policy", or the setting's name), one line with the open lanes that have an agent at work with another section than the lane's
# policy gives now. At work: its node runs or is blocked, its brief is on the way, or a follow-up round
# goes on. Nothing is sent to them.
gp_unaware() {
    local root f lj lane type owner node agent role ended at now names="" fd
    fd="$(state_root)/followups"
    while IFS=$'\t' read -r root f; do
        [ -z "$2" ] || [ "$root" = "$2" ] || continue
        [ -z "$4" ] || [ "$(path_base "$f" .yaml)" = "$4" ] || continue
        lj="$(read_json "$f" 2>/dev/null)" || continue
        while IFS=$'\x1f' read -r lane type owner node agent role ended; do
            [ -n "$agent" ] || continue
            [ -z "$3" ] || [ "$type" = "$3" ] || break
            [ "$(lane_session "" "$owner")" = "$1" ] || break
            gp_role "$role" || continue
            # a node that ended: only while a later round of its agent goes on
            if [ "$ended" != - ]; then
                at="$(jq -r '.at // 0' "$fd/$agent.json" 2>/dev/null)"
                [ "${at:-0}" -gt "$ended" ] || continue
            fi
            now="$(gp_brief "$1" "$root" "$type" "$lane" "$role" | gp_section)"
            [ "$now" != "$(cat "$(gp_known_file "$agent")" 2>/dev/null)" ] || continue
            names="$names${names:+, }$lane ($node)"
        done < <(jq -r '. as $l | (.nodes // {}) | to_entries[] | .key as $n | .value as $v
            | ($v.agent // $v.start.agent // "") as $a | select($a != "" and ($l.graph[$n].agent // "") != "")
            | (if ($v.status | IN("running", "blocked")) or ($v.status == "starting" and (($v.start.step // "") | IN("brief", "sending", "sent", "unsure"))) then "-"
               elif ($v.status | IN("done", "failed", "skipped")) then
                   ([($l.goals // [])[] | select(.node == $n and .ended != null) | .ended | try fromdateiso8601 catch 0] | max // 0 | tostring)
               else empty end) as $e
            | [$l.lane, ($l.pattern // ""), ($l.owner // ""), $n, $a, $l.graph[$n].agent, $e] | join("\u001f")' <<<"$lj" 2>/dev/null)
    done < <(gp_lane_files)
    [ -z "$names" ] || printf 'NOTE open lanes with an agent at work that does not know this %s yet: %s. Nothing was sent to them: each gets it with its next brief or follow-up\n' "${5:-policy}" "$names"
}

# ---- a gate command against the policy ---------------------------------------------------------------
# gp_no_browser PRESET TEXT: 0 when the policy says that browser tests do not run on this computer: the
# preset ci-browser, or a free text with a clause that forbids them here, or puts them on GitHub only
gp_no_browser() {
    [ "$1" != ci-browser ] || return 0
    [ "$1" = custom ] || return 1
    # shellcheck disable=SC2016  # a jq program
    jq -en --arg t "$2" '$t | ascii_downcase | [splits("[;,.]| but ")]
        | any(.[]; test("\\b(browsers?|playwright|cypress|selenium|puppeteer|e2e|end[- ]to[- ]end)\\b")
            and (test("\\b(not|never) (on|in) (the )?(github|ci)\\b") | not)
            and (test("\\b(here|local|locally|this (computer|machine|host))\\b") as $here
                | test("\\b(github|ci|remote|remotely|pipeline)\\b") as $there
                | if $there and ($here | not) then test("\\b(no|without)\\b") | not
                  else test("\\b(no|not|never|without|skip|avoid|except|exclude|don.?t)\\b") end))' >/dev/null 2>&1
}

# gp_browser_run COMMAND: 0 when a part of the command names a browser test runner or an e2e run. An
# excluded path, a lint of such a file and an install are none
gp_browser_run() {
    # shellcheck disable=SC2016  # a jq program
    jq -en --arg c "$1" '$c | ascii_downcase | [splits("&&|\\|\\||[;|\n]")]
        | any(.[]; gsub("--?[a-z-]*(exclude|ignore|skip|invert)[a-z-]*[= ]+(\"[^\"]*\"|\u0027[^\u0027]*\u0027|[^ ]+)"; " ")
            | gsub("\\bnot [a-z0-9_@-]+|![^ ]+|--no-browser|--browser[= ](false|none)"; " ")
            | (test("^\\s*(([a-z_][a-z0-9_]*=[^ ]*|npx|bunx|npm|pnpm|yarn|bun|exec|dlx|run|--)\\s+)*(eslint|prettier|stylelint|biome|shellcheck|tsc|echo|grep|rg|git|ls)\\b") | not)
              and (test("\\b(playwright|cypress) (install|verify|--version)") | not)
              and (test("(^|[^a-z0-9])(playwright|cypress|puppeteer|selenium|testcafe|nightwatch|webdriverio|wdio|protractor|e2e|end-to-end)([^a-z0-9]|$)")
                   or test("(^|[^a-z0-9])(browser[-_:/. ]?tests?|tests?[-_:/. ]browser)([^a-z0-9]|$)") or test("\\s--browser\\b")))' >/dev/null 2>&1
}

# gp_gate_warning SESSION REPO TYPE LANE COMMAND: one WARNING line when the command looks as if it breaks
# the lane's set policy. It never refuses and never changes the command.
gp_gate_warning() {
    local res text
    [ -n "$5" ] || return 0
    res="$(gp_resolve "$(session_json "$1")" "$(gp_root "$2")" "$3" "$4")"
    text="${res#*$'\t'}"
    gp_no_browser "${res%%$'\t'*}" "${text#*$'\t'}" && gp_browser_run "$5" || return 0
    printf 'WARNING: GATE AGAINST POLICY: the gate policy of %s (%s) runs no browser tests on this computer, and the gate looks as if it runs them: %s\n' \
        "$4" "${res%%$'\t'*}" "${5//$'\n'/ ; }" >&2
}

# gp_unchecked SESSION REPO TYPE LANE: one line when ci-browser is set and ignore-ci is on for the lane
gp_unchecked() {
    local res ign
    res="$(gp_resolve "$(session_json "$1")" "$(gp_root "$2")" "$3" "$4")"
    [ "${res%%$'\t'*}" = ci-browser ] || return 0
    ign="$(setting_state ignore-ci "$1" "$2" "$4" 2>/dev/null)"
    case "$ign" in on*) printf 'WARNING: CI IGNORED: %s has the gate policy ci-browser and ignore-ci is %s: nothing checks the browser tests before the merge\n' "$4" "$ign" >&2 ;; esac
}
