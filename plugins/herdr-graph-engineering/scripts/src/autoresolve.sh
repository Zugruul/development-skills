#!/usr/bin/env bash
# shellcheck disable=SC2016  # the backticks are Markdown text in the brief
# src/autoresolve.sh -- sourced by src/afk.sh; not run by itself.
# auto-resolve-conflicts (docs/settings.md, Auto-resolve conflicts): off by default. While it is on
# for a lane whose open pull request conflicts with its base, the engine sends the lane's implementer
# (the agent that owns the pull request) one brief: fetch, merge (or rebase) origin/<base>, resolve,
# run the lane's gate, push, end with a RESULT line (engine.sh autoresolve_step). Once per head and
# base commit. While it is off, the engine only says the merge-base DO line, as before.
# Scopes, the narrowest first: lane > lane type (pattern) > repository > session > default (off).
# Stored in the session file: .autoresolve = {session: V, repos: {root: V}, patterns: {type: V},
# lanes: {"root|lane": V}}, V = {state: on|off, method: merge|rebase, text}: text is the user's extra
# instructions, one line. The method defaults to merge (a merge commit, a plain push); rebase rewrites
# the branch and needs a push with --force-with-lease, so it runs only where the user set it.
# Needs: session_json (src/afk.sh), gp_cut (src/gatepolicy.sh).

# ar_resolve SESSION-JSON ROOT TYPE LANE -> "state<TAB>source<TAB>method<TAB>text";
# "off<TAB>default<TAB>merge<TAB>" when nothing set applies
ar_resolve() {
    jq -r --arg r "$2" --arg t "$3" --arg l "$4" '(.autoresolve // {}) as $a
        | if $l != "" and $r != "" and ($a.lanes[$r + "|" + $l] // null) != null then [$a.lanes[$r + "|" + $l], "lane"]
          elif $t != "" and ($a.patterns[$t] // null) != null then [$a.patterns[$t], "lane type"]
          elif $r != "" and ($a.repos[$r] // null) != null then [$a.repos[$r], "repository"]
          elif ($a.session // null) != null then [$a.session, "session"]
          else [{state: "off"}, "default"] end
        | "\(.[0].state)\t\(.[1])\t\(.[0].method // "merge")\t\(.[0].text // "")"' <<<"$1" 2>/dev/null || printf 'off\tdefault\tmerge\t\n'
}

# ar_status SESSION ROOT: the AUTO-RESOLVE-CONFLICTS block: the session and each set scope, with
# its method and text
ar_status() {
    local sj res state src method text
    sj="$(session_json "$1")"
    res="$(ar_resolve "$sj" "$2" "" "")"
    IFS=$'\t' read -r state src method text <<<"$res"
    echo "AUTO-RESOLVE-CONFLICTS $state ($src), method $method (lane > lane type > repository > session > default)"
    jq -r --arg r "$2" '(.autoresolve // {}) as $a
        | (if ($a.session // null) != null then ["session", $a.session] else empty end),
          (($a.repos // {}) | to_entries[] | select($r == "" or .key == $r) | ["repository \(.key)", .value]),
          (($a.patterns // {}) | to_entries[] | ["lane type \(.key)", .value]),
          (($a.lanes // {}) | to_entries[] | select($r == "" or (.key | startswith($r + "|"))) | ["lane \(.key | split("|") | .[1])", .value])
        | "\(.[0])\t\(.[1].state)\t\(.[1].method // "merge")\t\(.[1].text // "")"' <<<"$sj" 2>/dev/null |
        while IFS=$'\t' read -r src state method text; do
            [ -n "$src" ] || continue
            printf '  %-40s %s, method %s\n' "$(gp_cut 40 "$src")" "$state" "$method"
            [ -z "$text" ] || { gp_cut 78 "    extra: $text"; echo; }
        done
}

# ar_brief METHOD BASE PR-URL GATE TEXT SOURCE NODE: the brief the implementer gets
ar_brief() {
    local m="$1" b="$2" url="$3" gate="$4" text="$5" src="$6" node="$7"
    printf '## Pull request conflict\n'
    printf 'The auto-resolve-conflicts setting is on (%s). Your pull request %s conflicts with its base, %s, because the base moved. Bring the latest origin/%s into your branch, in your own checkout, on your own branch.\n\n' "$src" "$url" "$b" "$b"
    printf '1. `git %s origin %s`.\n' fetch "$b"  # the verb as an argument: brief text, not a git call for the gitlimit guard
    if [ "$m" = rebase ]; then
        printf '2. `git rebase origin/%s`. The user chose the rebase method for this scope: it rewrites the branch.\n' "$b"
    else
        printf '2. `git merge --no-edit origin/%s`: one merge commit. Do not rebase.\n' "$b"
    fi
    printf '3. Resolve each conflict so that both sides keep their intent: the change of your branch and the change on %s. Never drop a side to make the conflict go away.\n' "$b"
    if [ -n "$gate" ]; then printf '4. Run the lane'"'"'s gate: `%s`. It must pass.\n' "$gate"
    else printf '4. Run the focused tests of the files the conflicts touched. They must pass.\n'; fi
    if [ "$m" = rebase ]; then printf '5. Push with `git push --force-with-lease`. Never a plain `--force`.\n'
    else printf '5. Push with a plain `git push`. Never force.\n'; fi
    [ -z "$text" ] || printf -- '- The user'"'"'s extra instructions: %s\n' "$text"
    printf '\nWhen you cannot resolve a conflict without a decision (both sides cannot keep their intent, or a test fails for a reason outside your change), abort (`git merge --abort` or `git rebase --abort`), push nothing, write the ask on a line that starts `NEED DECISION:` and end with `NODE %s RESULT: question <what is unclear>`.\n' "$node"
    printf 'Else end with this line alone: `NODE %s RESULT: pass <the commit id you pushed>`.\n' "$node"
}
