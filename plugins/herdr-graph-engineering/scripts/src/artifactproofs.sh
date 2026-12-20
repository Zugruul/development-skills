#!/usr/bin/env bash
# shellcheck disable=SC2016  # the backticks are Markdown text in the brief
# src/artifactproofs.sh -- sourced by src/afk.sh; not run by itself.
# artifact-proofs (docs/settings.md, Artifact proofs): off by default. While it is on for a lane, the
# brief of an agent that makes proof (an implementer, a browser check, a review) gets one
# "## Artifact proofs" section: attach that proof to the lane's pull request as GitHub pull request
# artifacts, with the gh extension gh-pr-artifact. While it is off, the brief is as before, byte for byte.
# Scopes, the narrowest first: lane > lane type (pattern) > repository > session > default (off).
# Stored in the session file: .artifactproofs = {session: V, repos: {root: V}, patterns: {type: V},
# lanes: {"root|lane": V}}, V = {state: on|off, text}: text is the user's extra instructions, one line.
# Needs: session_json (src/afk.sh), gp_cut, GP_TYPES (src/gatepolicy.sh).
# shellcheck source-path=SCRIPTDIR source=gh.sh
. "${BASH_SOURCE[0]%/*}/gh.sh"

AP_INSTALL="gh extension install github/gh-pr-artifact"

# ap_preview: the one place that names the GitHub feature preview. When Pull Request Artifacts is
# general, remove this text and its callers print nothing more.
ap_preview() {
    echo 'Pull Request Artifacts is a GitHub feature preview: turn it on in GitHub, avatar menu > Feature preview > "Pull Request Artifacts". This plugin never changes your GitHub settings.'
}

# ap_resolve SESSION-JSON ROOT TYPE LANE -> "state<TAB>source<TAB>text"; "off<TAB>default<TAB>"
# when nothing set applies
ap_resolve() {
    jq -r --arg r "$2" --arg t "$3" --arg l "$4" '(.artifactproofs // {}) as $a
        | if $l != "" and $r != "" and ($a.lanes[$r + "|" + $l] // null) != null then [$a.lanes[$r + "|" + $l], "lane"]
          elif $t != "" and ($a.patterns[$t] // null) != null then [$a.patterns[$t], "lane type"]
          elif $r != "" and ($a.repos[$r] // null) != null then [$a.repos[$r], "repository"]
          elif ($a.session // null) != null then [$a.session, "session"]
          else [{state: "off", text: ""}, "default"] end
        | "\(.[0].state)\t\(.[1])\t\(.[0].text // "")"' <<<"$1" 2>/dev/null || printf 'off\tdefault\t\n'
}

# ap_ext: 0 when the gh extension gh-pr-artifact is installed (a local read, no network)
ap_ext() {
    gh_installed || return 1
    gh_local extension list 2>/dev/null | grep -q 'gh-pr-artifact'
}

# ap_setup_line: one line on the extension, with the install command when it is missing
ap_setup_line() {
    if ap_ext; then echo "  setup: gh-pr-artifact installed (artifact-proofs.sh setup checks an upload)"
    else echo "  setup: gh-pr-artifact not installed; install it: $AP_INSTALL"; fi
}

# ap_status SESSION ROOT: the ARTIFACT-PROOFS block: the session and each set scope, each text,
# then, when it is on anywhere, the setup line and the preview line
ap_status() {
    local sj res state src text
    sj="$(session_json "$1")"
    res="$(ap_resolve "$sj" "$2" "" "")"
    IFS=$'\t' read -r state src text <<<"$res"
    echo "ARTIFACT-PROOFS $state ($src) (lane > lane type > repository > session > default)"
    jq -r --arg r "$2" '(.artifactproofs // {}) as $a
        | (if ($a.session // null) != null then ["session", $a.session] else empty end),
          (($a.repos // {}) | to_entries[] | select($r == "" or .key == $r) | ["repository \(.key)", .value]),
          (($a.patterns // {}) | to_entries[] | ["lane type \(.key)", .value]),
          (($a.lanes // {}) | to_entries[] | select($r == "" or (.key | startswith($r + "|"))) | ["lane \(.key | split("|") | .[1])", .value])
        | "\(.[0])\t\(.[1].state)\t\(.[1].text // "")"' <<<"$sj" 2>/dev/null |
        while IFS=$'\t' read -r src state text; do
            [ -n "$src" ] || continue
            printf '  %-40s %s\n' "$(gp_cut 40 "$src")" "$state"
            [ -z "$text" ] || { gp_cut 78 "    extra: $text"; echo; }
        done
    if jq -e '[(.artifactproofs // {}) | .session, (.repos // {})[], (.patterns // {})[], (.lanes // {})[] | select(. != null) | .state] | index("on") != null' <<<"$sj" >/dev/null 2>&1; then
        ap_setup_line
        echo "  preview: $(ap_preview)"
    fi
}

# ap_role ROLE: 0 for a role that makes proof of the change
ap_role() {
    case "$1" in
        implementer | fast-implementer | hotfix-implementer | atomic-implementer | browser-checker | browser-validator | reviewer | pr-reviewer) return 0 ;;
    esac
    return 1
}

# ap_brief SESSION ROOT TYPE LANE ROLE SCRIPTS: the "## Artifact proofs" section of a brief, or
# nothing: the setting is off for the lane, or the role makes no proof
ap_brief() {
    local res state src text
    ap_role "$5" || return 0
    res="$(ap_resolve "$(session_json "$1")" "$2" "$3" "$4")"
    IFS=$'\t' read -r state src text <<<"$res"
    [ "$state" = on ] || return 0
    printf '\n## Artifact proofs\n'
    printf 'The artifact-proofs setting is on (%s). Attach the proof that this change produced to its pull request, as GitHub pull request artifacts.\n' "$src"
    printf -- '- Proof: a screenshot of a UI change, a browser-check capture, a benchmark output, a test log or a coverage report. Only proof that this change produced.\n'
    printf -- '- Never upload secrets, `.env*` files, tokens, keys, private data or full logs that may hold credentials: cut a log to the lines that prove the result.\n'
    [ -z "$text" ] || printf -- '- The user'"'"'s extra instructions: %s\n' "$text"
    printf '1. Check the extension once: `gh pr-artifact --help`. When it is missing, do not install it: write `ARTIFACTS SKIPPED: gh-pr-artifact not installed` in your report and go on.\n'
    printf '2. Upload only when the pull request is open. A Markdown or HTML file: `gh pr-artifact publish <pr-url> <file.md>`. Images or videos: `gh pr-artifact publish <pr-url> --name <name> --body '"'"'<one line>'"'"' --attach <file.png>` (`--attach` again for each file; images up to 10 MB, videos up to 100 MB).\n'
    printf '3. Each upload prints `created` or `updated` and the artifact number: its link is `<pr-url>/artifacts/<number>`.\n'
    printf '4. No pull request yet, or an upload fails (the feature preview is off, no access): write `ARTIFACTS SKIPPED: <reason>` in your report and go on. An upload never fails this node.\n'
    printf '5. List each uploaded artifact in your report under `## Artifacts`, one link per line, and add `--artifact <link>` for each to your `%s/report.sh` command.\n' "$6"
}
