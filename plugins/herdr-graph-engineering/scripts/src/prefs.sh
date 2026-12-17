#!/usr/bin/env bash
# src/prefs.sh -- sourced by the scripts one level up after common.sh and src/afk.sh; not run by itself.
# The preferred-agents setting: directives that say which agent kinds run which scenario.
# session.sh writes it (setting preferred-agents); kind.sh obeys it for every pick.
#
# Grammar (a sentence; case and extra spaces do not matter):
#   directives := directive ( ";" directive )*
#   directive  := [scenario (":" | "=")] kinds [except scenario...]  |  scenario "only" kinds
#   kinds      := kind ("," kind)* ["only"]  |  "any"  |  "any other"
# A "," also starts a new directive when the next part names a scenario ("claude, review=codex").
# "X except S" is "X; S: any other". With no scenario the kinds are the default for every role.
#   claude only                      every role claude
#   claude except review             every role claude; a review any other installed kind
#   claude; review: codex            every role claude; a review only codex
#   claude, review only codex        the same
#   claude; second-opinion: any other
#   claude; hotfix lanes: codex      the agents of a hotfix lane codex
# Scenarios: a role group (impl, review, plan, investigate, monitor), second-opinion (the AFK
# second opinion), a role's exact name (pr-reviewer), or "<lane type> lanes". Precedence for one
# pick: the exact role, then its group, then its lane type, then the default; a second opinion
# (kind.sh --scenario) only its own entry, its lane type, then the default.
# Stored per scope as {text, spec}: spec = {default: V, scenarios: {name: V}}, V = "any",
# "other" or [kinds]. The narrowest scope that holds one wins whole: lane > repository > session.
# shellcheck disable=SC2016

# role -> its group, for the precedence above
PREFS_GROUPS_JQ='def pgroup: {"implementer": "impl", "fast-implementer": "impl", "hotfix-implementer": "impl",
    "atomic-implementer": "impl", "step-agent": "impl", "reviewer": "review", "task-checker": "review", "task-surveyor": "plan", "pr-reviewer": "review", "planner": "plan",
    "investigator": "investigate", "monitor": "monitor"}[.] // null;'

# the canonical text of a spec (it parses back to the same spec)
PREFS_TEXT_JQ='def vtext: if . == "any" then "any" elif . == "other" then "any other" else join(", ") end;
    def ptext: (if .default == null then "any" elif (.default | type) == "array" then (.default | vtext) + " only" else .default | vtext end)
        + ((.scenarios // {}) | to_entries | map("; \(.key): \(.value | vtext)") | join(""));'

prefs_names() { # kind (roles|patterns) -> the names this plugin and the user's folder ship, as a JSON array
    local d f ext=yaml
    [ "$1" = roles ] && ext=md
    for d in "$PLUGIN_ROOT/$1" "${XDG_CONFIG_HOME:-$HOME/.config}/herdr-graph/$1"; do
        for f in "$d"/*."$ext"; do [ -f "$f" ] && f="${f##*/}" && printf '%s\n' "${f%."$ext"}"; done
    done | jq -R . | jq -sc 'unique'
}

# prefs_parse TEXT -> the spec as JSON; a message and exit 2 when it does not parse
prefs_parse() {
    local out
    out="$(jq -nc --arg t "$1" --argjson roles "$(prefs_names roles)" --argjson patterns "$(prefs_names patterns)" '
        def trim: sub("^\\s+"; "") | sub("\\s+$"; "");
        def alias: {"impl": "impl", "implement": "impl", "implementation": "impl", "implementers": "impl",
            "review": "review", "reviews": "review", "reviewing": "review", "reviewers": "review",
            "plan": "plan", "plans": "plan", "planning": "plan",
            "investigate": "investigate", "investigation": "investigate", "investigations": "investigate",
            "monitor": "monitor", "monitors": "monitor", "monitoring": "monitor",
            "second-opinion": "second-opinion", "second-opinions": "second-opinion"};
        def scen: trim as $w | (alias[$w] // (if ($roles | index($w)) != null then $w
            elif ($w | test("^[a-z0-9-]+ lanes?$")) and (($patterns | index($w | sub(" lanes?$"; ""))) != null) then ($w | sub(" lanes?$"; "")) + " lanes"
            else null end));
        def words: split(" ") | map(select(. != ""));
        def bad($w): error("\($w) is not a scenario: write a role group (impl, review, plan, investigate, monitor), second-opinion, a role (\($roles | join(", "))) or <lane type> lanes (\($patterns | join(", ")))");
        def phrase:
            (if test("(^| )except( |$)") then (split("except") | {l: .[0], r: (.[1:] | join(" "))}) else {l: ., r: ""} end) as $p
            | ($p.r | gsub(" and "; " ") | words | map(. as $w | scen // bad($w))) as $ex
            | ($p.l | words) as $all
            | ($all | map(select(IN("only", "use", "agents", "agent", "the", "just", "kinds", "kind", "everything", "all") | not))) as $w
            | (if ($w | length) == 0 then (if $all == ["all"] then "any" else null end)
               elif $w == ["any", "other"] or $w == ["other"] then "other"
               elif $w == ["any"] then "any"
               else $w | map(. as $k
                   | if ($k | scen) != null then error("\($k) is a scenario, not an agent kind: write \"\($k): <kinds>\"")
                     elif IN("any", "other") or ($k | test("^[a-z][a-z0-9_-]*$") | not) then error("\($k) is not an agent kind (a kind is a name such as claude, codex, opencode or agy; or any, any other)")
                     else $k end) end) as $val
            | {val: $val, except: $ex};
        def seg($cur):
            if test("^[^:=]+[:=]") then capture("^(?<s>[^:=]+?)\\s*[:=]\\s*(?<r>.*)$") as $c
                | ($c.s | scen) as $sc | if $sc == null then bad($c.s | trim) else {t: $sc, p: ($c.r | phrase)} end
            elif test("^\\S+( lanes?)? only .") and ((capture("^(?<s>\\S+( lanes?)?) only ").s | scen) != null) then
                capture("^(?<s>\\S+( lanes?)?) only (?<r>.+)$") | {t: (.s | scen), p: (.r | phrase)}
            else {t: $cur, p: phrase} end;
        def merge($old; $new): if ($old | type) == "array" and ($new | type) == "array" then ($old + $new | reduce .[] as $k ([]; if index($k) then . else . + [$k] end)) else $new end;
        ($t | ascii_downcase | gsub("second[ -]opinions?"; "second-opinion") | gsub("\\s+"; " ") | trim) as $s
        | if $s == "" then error("no directive: give kinds, for example \"claude only\"") else . end
        | reduce ($s | split(";") | map(trim) | map(select(. != "")))[] as $d ({default: null, scenarios: {}};
            reduce ($d | split(",") | map(trim) | map(select(. != "")))[] as $g ({spec: ., cur: null, ex: false};
                # "claude except review, plan": a part of only scenarios after an except continues it
                ($g | words) as $gw
                | if .ex and ($gw | length) > 0 and all($gw[]; scen != null) then reduce $gw[] as $e (.; .spec.scenarios[$e | scen] = "other") else
                .cur as $cur | ($g | seg($cur)) as $r
                | .cur = $r.t | .ex = (($r.p.except | length) > 0)
                | if $r.p.val == null then .
                  elif $r.t == null then .spec.default = merge(.spec.default; $r.p.val)
                  else .spec.scenarios[$r.t] = merge(.spec.scenarios[$r.t]; $r.p.val) end
                | reduce $r.p.except[] as $e (.; .spec.scenarios[$e] = "other") end) | .spec)
        | if .default == null and (.scenarios | length) == 0 then error("no agent kind given: for example \"claude only\"") else . end' 2>&1)" ||
        { printf 'PREFERRED-AGENTS NOT SET: %s\n' "$(sed -e 's/^jq: error ([^)]*): //' -e 's/^jq: error: //' <<<"$out" | head -1)" >&2; return 2; }
    printf '%s\n' "$out"
}

prefs_text() { # spec JSON -> its canonical text
    jq -r "$PREFS_TEXT_JQ"' ptext' <<<"$1"
}

# prefs_state SESSION ROOT LANE -> {scope, text, spec} of the narrowest scope that holds one,
# else {scope: "default"}
prefs_state() {
    session_json "$1" | jq -c --arg r "$2" --arg l "$3" '(.preferredagents // {}) as $p
        | if $l != "" and $r != "" and ($p.lanes[$r + "|" + $l] // null) != null then $p.lanes[$r + "|" + $l] + {scope: "lane"}
          elif $r != "" and ($p.repos[$r] // null) != null then $p.repos[$r] + {scope: "repository"}
          elif ($p.session // null) != null then $p.session + {scope: "session"}
          else {scope: "default"} end'
}

# prefs_pick STATE ROLE SCENARIO PATTERN -> {key, val, default}: the entry that rules this pick
prefs_pick() {
    jq -c --arg role "$2" --arg sc "$3" --arg pat "$4" "$PREFS_GROUPS_JQ"'
        (.spec // {}) as $s
        | (if $sc != "" then [$sc] else [$role, ($role | pgroup)] end + (if $pat != "" then [$pat + " lanes"] else [] end)
           | map(select(. != null and . != ""))) as $keys
        | ([$keys[] as $k | select(($s.scenarios // {})[$k] != null) | {key: $k, val: $s.scenarios[$k]}][0]
           // (if $s.default != null then {key: "default", val: $s.default} else {key: "none", val: "any"} end))
        + {default: ($s.default // "any")}' <<<"$1"
}
