#!/usr/bin/env bash
# src/defn.sh -- sourced by lane.sh and done.sh; not run by itself.
# The definition of done, its levels and its fill (plan F.1, F.2; rules R1-R6):
#   lane     lane.sh new --definition FILE|none (none: the pattern's own done, no level is read)
#   session  <session folder>/<session>.done.yaml (this orchestrator session, every repository; a
#            lane copies it at start, so the session's end changes no running lane)
#   repo     <git common dir>/herdr-graph/done.yaml (private: never committed)
#   team     <checkout>/.herdr-graph/done.yaml (the user commits it; the plugin only reads it)
#   user     ${XDG_CONFIG_HOME:-~/.config}/herdr-graph/done/default.yaml
#   pattern  the pattern's own done list, when no level above exists
# The first level whose file exists wins, whole. A file that exists but cannot be read, is not
# valid YAML or fails validation stops lane creation (PROBLEM <level> <path>: <reason>); it never
# falls through. A definition applies only to a pattern whose done has draft-pr, and only when that
# done list holds nothing but draft-pr and gates (else PROBLEM: no pattern check is ever dropped).
# Format: a list; exactly one {pr: draft|ready|merged} (base: B only with merged); optional
# {adversarial-review-clean: {rounds: 1-10, kind: other|<kind>}}, {bot-approved: {bot: login}} (one
# per bot), {custom: {text: T, before-merge: bool}}. Stored normalized in the lane at start:
# definition {pr, base, review, bots, custom} and definition_from; never read again (R2).
# shellcheck disable=SC2016,SC2034

defn_path() { # level repo -> the file of that level
    local common top
    case "$1" in
        repo) common="$(git -C "$2" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
            printf '%s/herdr-graph/done.yaml\n' "$(cd "$common" && pwd -P)" ;;
        team) top="$(git -C "$2" rev-parse --show-toplevel 2>/dev/null)" || return 1
            printf '%s/.herdr-graph/done.yaml\n' "$top" ;;
        user) printf '%s/herdr-graph/done/default.yaml\n' "${XDG_CONFIG_HOME:-$HOME/.config}" ;;
        session) printf '%s/%s.done.yaml\n' "$(session_dir)" "${HERDR_GRAPH_SESSION:-graph}" ;;
        *) return 1 ;;
    esac
}

# The problems of a definition (JSON list) as lines; nothing when it is valid.
DEFN_CHECK_JQ='
    if type != "array" then ["the definition is a list of conditions, one per line, such as: - pr: merged"] else
    . as $d
    | [ ([.[] | select(type == "object" and has("pr"))] | length) as $n
        | if $n != 1 then (if $n == 0 then "exactly one pr entry is needed" else "two pr entries" end) else empty end,
        (.[] | if type != "object" or length < 1 then "unknown condition \(tostring)"
               else (keys - ["base"])[0] as $k
                 | if $k == "pr" then (if (.pr | IN("draft", "ready", "merged")) | not then "pr must be draft, ready or merged"
                                       elif has("base") and .pr != "merged" then "base goes only with pr: merged" else empty end)
                   elif has("base") then "base goes only with pr: merged"
                   elif $k == "adversarial-review-clean" then (.[$k].rounds // 3) as $r
                       | if ($r | type) != "number" or $r < 1 or $r > 10 or ($r | floor) != $r then "rounds must be 1 to 10" else empty end
                   elif $k == "bot-approved" then (if ((.[$k].bot // "") | test("^[A-Za-z0-9-]+$")) | not then "bot login must be letters, digits and -" else empty end)
                   elif $k == "custom" then (if ((.[$k].text // "") | length) == 0 then "custom needs a text" else empty end)
                   else "unknown condition \($k)" end end),
        ([.[] | select(type == "object") | .["bot-approved"].bot // empty] | group_by(.) | map(select(length > 1) | .[0])[] | "duplicate bot \(.)") ]
    end | .[]'
defn_check() { # definition-json -> problem lines (and SECRET for a secret-looking text)
    local t
    jq -r "$DEFN_CHECK_JQ" <<<"$1" 2>/dev/null || echo "the definition could not be read"
    while IFS= read -r t; do
        [ -z "$t" ] || ! looks_secret "$t" || echo "SECRET: a custom text looks like a token, key or password"
    done < <(jq -r '.[]? | objects | .custom.text // empty' <<<"$1" 2>/dev/null)
}

# defn_read LEVEL FILE: the definition JSON of one file, or PROBLEM on stdout and return 1
defn_read() {
    local j p
    [ -r "$2" ] || { printf 'PROBLEM %s %s: cannot be read\n' "$1" "$2"; return 1; }
    j="$(yq -o=json '.' "$2" 2>/dev/null)" || { printf 'PROBLEM %s %s: not valid YAML\n' "$1" "$2"; return 1; }
    p="$(defn_check "$j")"
    [ -z "$p" ] || { printf 'PROBLEM %s %s: %s\n' "$1" "$2" "$(paste -sd ';' <<<"$p" | sed 's/;/; /g')"; return 1; }
    jq -c . <<<"$j"
}

# defn_level REPO: "<level> <path>" of the first level whose file exists, else "pattern -"
defn_level() {
    local lv p
    for lv in session repo team user; do
        p="$(defn_path "$lv" "$1")" || continue
        [ -e "$p" ] && { printf '%s %s\n' "$lv" "$p"; return 0; }
    done
    echo "pattern -"
}

# defn_resolve REPO LANE-SPEC PATTERN-JSON -> {definition, from} on stdout, or PROBLEM ... and 1.
#   LANE-SPEC: a file (the lane level), "none", or "" (read the levels)
defn_resolve() {
    local repo="$1" spec="$2" p="$3" lv path d pdone other
    pdone="$(jq -c '.done // []' <<<"$p")"
    if [ "$spec" = none ]; then jq -cn '{definition: null, from: "pattern"}'; return 0; fi
    if [ -n "$spec" ]; then lv=lane path="$spec"
    else
        git -C "$repo" rev-parse --git-common-dir >/dev/null 2>&1 || { printf 'PROBLEM repo %s: not a git repository\n' "$repo"; return 1; }
        read -r lv path <<<"$(defn_level "$repo")"
    fi
    [ "$lv" != pattern ] || { jq -cn '{definition: null, from: "pattern"}'; return 0; }
    d="$(defn_read "$lv" "$path")" || { printf '%s\n' "$d"; return 1; }
    if ! jq -e 'index("draft-pr") != null' >/dev/null <<<"$pdone"; then
        jq -cn --arg lv "$lv" --argjson pd "$pdone" '{definition: null, from: "pattern (definition not used: pattern done is \($pd | map(tostring) | join(", ")))"}'
        return 0
    fi
    other="$(jq -r '[.[] | select(. != "draft-pr" and ((type == "object" and has("gate")) | not))][0] // empty | tostring' <<<"$pdone")"
    [ -z "$other" ] || { printf 'PROBLEM %s %s: pattern has done check %s; a definition cannot keep it (choose another pattern, or the pattern'"'"'s own done for this lane)\n' "$lv" "$path" "$other"; return 1; }
    jq -cn --argjson d "$d" --arg lv "$lv" --arg base "$(defn_default_base "$repo")" '
        ($d | map(select(has("pr")))[0]) as $pr
        | {definition: {pr: $pr.pr,
                        base: (if $pr.pr == "merged" then ($pr.base // $base) else "" end),
                        review: ($d | map(select(has("adversarial-review-clean")))[0]["adversarial-review-clean"] // null
                                 | if . == null then null else {rounds: (.rounds // 3), kind: (.kind // "other")} end),
                        bots: [$d[] | .["bot-approved"].bot // empty],
                        custom: [$d[] | .custom // empty | {text, before_merge: (.["before-merge"] // false)}]},
           from: $lv}'
}

# the repository's default branch (origin/HEAD), else nothing: then no base is checked
defn_default_base() { git -C "$1" symbolic-ref --short -q refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||'; }

# DEFN_FILL_JQ: applied to a new lane with $r = defn_resolve's object: stores the definition, adds
# its done-review node (R5: never reuses or edits the graph's own review nodes) and its custom
# criteria as extra done criteria (before_merge flagged; merge.sh and src/done.sh read it).
DEFN_FILL_JQ='
    . + {definition: $r.definition, definition_from: $r.from}
    | if ($r.definition.review // null) == null then . else
        . as $L | ($L.graph | keys_unsorted) as $order
        | ([$order[] | select(($L.graph[.].access // "") == "write")] | last) as $impl
        | def reaches($n; $t): ($n == $t) or any(($L.graph[$n].needs // [])[]; reaches(.; $t));
        ([$order[] | select(($L.graph[.].gate // "") != "" and ($impl != null) and reaches(.; $impl))] | last) as $gate
        | (["done-review"] + [range(2; 20) | "done-review-\(.)"] | map(select(. as $n | $order | index($n) | not))[0]) as $name
        | .graph[$name] = ({agent: "reviewer", access: "read", needs: [($gate // $impl)], when: "pass",
              brief: "Adversarial review of this lane'"'"'s change. Report every problem; pass only when none remains. The change was meant to: \(.idea)",
              kind_rule: $r.definition.review.kind}
              + (if $impl != null then {retry: {to: $impl, max: $r.definition.review.rounds, on: "changes"}} else {} end))
        | .nodes[$name] = {status: "waiting", retries: 0}
        | .definition.review.node = $name end
    | .done_extra = ((.done_extra // []) + [($r.definition.custom // [])[] | {text, met: false, at: $now, before_merge, from: "definition"}])'
