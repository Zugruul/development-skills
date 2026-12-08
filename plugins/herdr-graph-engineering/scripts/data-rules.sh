#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# shellcheck disable=SC2016  # single quotes: jq programs
# data-rules.sh -- the data rules of this computer: which agent profiles may handle PHI, PII or
# BAA-only data, and which sources and vendors hold it (references/data-rules.md). Read only: this
# release never writes the rule file (setup and the typed confirmation come in a later phase).
# Usage:
#   data-rules.sh status [--json]
#       the state of this computer's rules: missing | unconfirmed | none | protected, the file, the
#       reason, the profiles, the marks in force, the declarations and warnings. Exit 0 for none and
#       protected, 3 for missing and unconfirmed.
#   data-rules.sh profiles [--detect]
#       the profiles of the rule file (exit 3 when the file is missing or invalid); with --detect,
#       the agent profiles found on this computer, one line each:
#       PROFILE <name> | <kind> | <what selects it> | <account or provider>
#       never a token; emails masked.
#   data-rules.sh check --profile P --tags T
#       ALLOWED P: ... (exit 0) when P may handle every tag of T (phi, pii, baa; "none" or "" for
#       work with no mark), else DENIED P: <reason> (exit 6)
#   data-rules.sh check --source NAME | --vendor NAME
#       MARK source|vendor NAME <tags|none>: the mark in force. A name adds the marks of every name
#       it is under (a/b/c: a, a/b and a/b/c), for sources and vendors. One question per check: a
#       repeated flag or the flags of two questions exit 2.
#   data-rules.sh check --declared sources|probes|releases --key K --read TEXT
#       DECLARED <kind> K ... (exit 0) when the confirmed rule file has an entry K whose content hash
#       is the hash of TEXT (the command or read it was confirmed for), else UNDECLARED SOURCE|PROBE|
#       RELEASE K: <reason> (exit 6)
#   data-rules.sh hash --read TEXT
#       the hex sha256 of TEXT, as a declaration stores it. No command prints the hash of the rule
#       file: confirmed.hash is written only by the setup of a later phase (dr_content_hash).
# The rule file is ${XDG_CONFIG_HOME:-~/.config}/herdr-graph/data-rules.yaml (mode 600), per user and
# per computer, never in a repository. The rule file follows XDG_CONFIG_HOME, and HOME when
# XDG_CONFIG_HOME is not set, as for the other user files of the plugin; there is no other path and
# no other variable. A client started with another XDG_CONFIG_HOME, or another HOME, reads another
# rule file.
# Exit codes: 0 ok, 2 usage, 3 rules missing or unconfirmed (status, profiles), 6 denied or
# undeclared (check).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/proc.sh
. "$HERE/src/proc.sh"

USAGE="data-rules.sh status [--json] | profiles [--detect] | check --profile P --tags T | check --source NAME | check --vendor NAME | check --declared sources|probes|releases --key K --read TEXT | hash --read TEXT"
require_tools jq yq

# The tags a mark and a profile's may_handle use, in the order they print.
DR_TAGS='["phi","pii","baa"]'
# The verify checks a profile may name (the started agent runs it, phase 3). A profile with any
# other check is never allowed for a mark.
DR_CHECKS='["claude-auth","claude-bedrock","claude-vertex","codex-login","opencode-provider"]'
# BUILTIN_VENDORS: the systems the setup offers. While the rules are missing or unconfirmed, each one
# counts as marked with every tag, as a source and as a vendor. Changed only by a plugin PR.
BUILTIN_VENDORS='{
  "datadog": {"hosts": ["datadoghq.com", "datadoghq.eu", "ddog-gov.com"], "mcp": ["datadog"], "commands": ["datadog-ci", "dog"]},
  "sentry":  {"hosts": ["sentry.io"], "mcp": ["sentry"], "commands": ["sentry-cli"]},
  "clickup": {"hosts": ["api.clickup.com", "app.clickup.com"], "mcp": ["clickup"], "commands": []},
  "jira":    {"hosts": ["atlassian.net", "atlassian.com"], "mcp": ["atlassian", "jira"], "commands": ["jira", "acli"]}
}'

dr_file() { printf '%s/herdr-graph/data-rules.yaml\n' "${XDG_CONFIG_HOME:-$HOME/.config}"; }
# shellcheck disable=SC2088  # the ~ is printed as text, never expanded
dr_tilde() { # path -> the path with ~ for the home folder
    case "$1" in "$HOME"/*) printf '~/%s\n' "${1#"$HOME"/}" ;; *) printf '%s\n' "$1" ;; esac
}
dr_sha() { # stdin -> its sha256 in hex
    local h
    if command -v sha256sum >/dev/null 2>&1; then h="$(sha256sum)"; else h="$(shasum -a 256)"; fi
    printf '%s\n' "${h%% *}"
}

# The problems of the rule file (its JSON on stdin), one line each; nothing when it is valid.
DR_VALIDATE_JQ='
def tagsok($w): if type != "array" then "\($w): the tags are a list"
    else .[] | select((type != "string") or ((. as $t | $tags | index($t)) == null)) | "\($w): unknown tag \(.)" end;
def textlist($w): if type != "array" or any(.[]; type != "string") then "\($w) is a list of text" else empty end;
def namesok($w): keys[] | select(test("^[a-z0-9][a-z0-9._-]*(/[a-z0-9][a-z0-9._-]*)*$") | not) | "\($w) name \(.) is not lower-case letters, digits and . _ - in parts split by /, each part starting with a letter or digit";
if type != "object" then "the file is not a map of keys"
elif .version != 1 then "unknown version \(.version)"
else
  (if (.answer | IN("none", "protected")) | not then "answer must be none or protected" else empty end),
  (if has("orchestrator") and ((.orchestrator | IN("blind", "strict")) | not) then "orchestrator must be blind or strict" else empty end),
  (if has("confirmed") and (.confirmed | type) != "object" then "confirmed is a map" else empty end),
  ((.profiles // {}) | if type != "object" then "profiles is a map" else
    (keys[] | select(test("^[a-z0-9][a-z0-9-]*$") | not) | "profile name \(.) is not lower-case letters, digits and -"),
    (to_entries[] | .key as $n | .value |
      if type != "object" then "profile \($n) is a map" else
        (if (.kind | IN("claude", "codex", "opencode")) | not then "profile \($n): kind must be claude, codex or opencode" else empty end),
        (if ((.env // {}) | type) != "object" or any((.env // {})[]; type != "string") then "profile \($n): env is a map of text values" else empty end),
        ((.args // []) | textlist("profile \($n): args")),
        (if (.verify | type) != "object" or ((.verify.check // null) | type) != "string" then "profile \($n): verify needs a check" else empty end),
        ((.may_handle // []) | tagsok("profile \($n): may_handle"))
      end) end),
  ((.marks // {}) | if type != "object" then "marks is a map" else
    ((.sources // {}) | if type != "object" then "marks.sources is a map" else
      namesok("source"), (to_entries[] | .key as $n | .value | tagsok("source \($n)")) end),
    ((.vendors // {}) | if type != "object" then "marks.vendors is a map" else
      namesok("vendor"),
      (to_entries[] | .key as $n | .value |
        if type != "object" then "vendor \($n) is a map with tags and match" else
          ((.tags // null) | tagsok("vendor \($n)")),
          ((.match // {}) | if type != "object" then "vendor \($n): match is a map" else
            ((.hosts // []) | textlist("vendor \($n): match.hosts")), ((.mcp // []) | textlist("vendor \($n): match.mcp")),
            ((.commands // []) | textlist("vendor \($n): match.commands")) end)
        end) end)
  end),
  ((.declared // {}) | if type != "object" then "declared is a map" else
    (to_entries[] | select((.key | IN("sources", "probes", "releases")) | not) | "declared.\(.key) is not sources, probes or releases"),
    (to_entries[] | select(.value != null and (.value | type) != "object") | "declared.\(.key) is a map") end)
end'

# The status JSON of the rule file: jq with $state $reason $code $file $builtin $tags $checks, and the file
# as input (null when it is missing or invalid).
DR_STATUS_JQ='
def order($t): [$tags[] | select(. as $x | $t | index($x))];
def okhash($k): (.[$k] // "") | type == "string" and test("^[0-9a-f]{64}$");
(if $state == "missing" then null else . end) as $d
| (($state == "missing") or ($state == "unconfirmed")) as $unset
| ($d.marks.sources // {}) as $fs | ($d.marks.vendors // {} | map_values(.tags // [])) as $fv
| {
    state: $state, file: $file, reason: (if $reason == "" then null else $reason end),
    reason_code: (if $code == "" then null else $code end),
    answer: $d.answer, orchestrator: (if $d then ($d.orchestrator // "blind") else null end),
    confirmed: (if $d.confirmed then {at: $d.confirmed.at, via: $d.confirmed.via} else null end),
    profiles: [($d.profiles // {}) | to_entries[] | {name: .key, kind: .value.kind,
        may_handle: order(.value.may_handle // []), check: .value.verify.check,
        check_known: (.value.verify.check as $c | $checks | index($c) != null)}
        | .allowed = ($state == "protected" and .check_known)],
    builtin: $unset,
    builtin_names: (if $unset then ($builtin | keys) else [] end),
    marks: {
      sources: ((if $unset then ($builtin | map_values($tags)) else {} end) as $b
        | reduce (($b | to_entries[]), ($fs | to_entries[])) as $e ({}; .[$e.key] = order((.[$e.key] // []) + $e.value))),
      vendors: ((if $unset then ($builtin | map_values($tags)) else {} end) as $b
        | reduce (($b | to_entries[]), ($fv | to_entries[])) as $e ({}; .[$e.key] = order((.[$e.key] // []) + $e.value)))
    },
    declared: [($d.declared // {}) | to_entries[] | .key as $k | (.value // {}) | to_entries[]
        | {kind: $k, key: .key, entry: .value,
           ok: (if $k == "releases" then (.value | type) == "object" and (.value | okhash("read_sha256")) and ((.value.vendor // null) | type) == "string" and ((.value.labels // null) | type) == "array"
                else (.value | type) == "object" and (.value | okhash("cmd_sha256")) and ((.value.reads // null) | type) == "string" end)}
        | .allowed = (.ok and ($state == "none" or $state == "protected"))],
  }
| .warnings = [.declared[] | select(.ok | not)
    | (if .kind == "releases" then "read_sha256" else "cmd_sha256" end) as $h
    | if ((.entry | type) == "object" and (.entry[$h] != null)) then "declared \(.kind) \(.key) is incomplete (\(if .kind == "releases" then "vendor, labels" else "reads" end) and a 64-digit \($h)): it never applies"
      else "declared \(.kind) \(.key) has no \($h): it never applies" end]'

# dr_content_hash JSON -> sha256:<hex> of the canonical content (sorted keys, no confirmed block).
# For the setup of a later phase, which writes confirmed.hash after the typed line; no command prints it.
dr_content_hash() { printf "sha256:%s\n" "$(jq -S -c "del(.confirmed)" <<<"$1" | dr_sha)"; }

# dr_load: sets DR_STATE, DR_REASON, DR_DOC (the file as JSON, "null" when missing or invalid),
# DR_HASH (the canonical content hash, "" when missing or invalid), DR_MODE (ls mode letters) and
# DR_REASON_CODE (in unconfirmed: never = no confirmed.hash, changed = a hash of other content; else "")
dr_load() {
    local f problems stored
    f="$(dr_file)"
    DR_DOC=null DR_HASH="" DR_MODE="" DR_REASON="" DR_REASON_CODE=""
    if [ ! -f "$f" ]; then DR_STATE=missing DR_REASON="no rule file"; return 0; fi
    # shellcheck disable=SC2012  # the mode letters of one file; find has no portable form for them
    DR_MODE="$(ls -ln "$f" 2>/dev/null | cut -c1-10)"
    if ! DR_DOC="$(yq -o=json -I0 '.' "$f" 2>/dev/null)" || [ -z "$DR_DOC" ]; then
        DR_DOC=null DR_STATE=missing DR_REASON="the file does not parse as YAML"; return 0
    fi
    problems="$(jq -r --argjson tags "$DR_TAGS" "$DR_VALIDATE_JQ" <<<"$DR_DOC" 2>/dev/null)" || problems="the file could not be read"
    if [ -n "$problems" ]; then
        DR_DOC=null DR_STATE=missing DR_REASON="invalid: $(head -1 <<<"$problems")"; return 0
    fi
    DR_HASH="$(dr_content_hash "$DR_DOC")"
    stored="$(jq -r '.confirmed.hash // ""' <<<"$DR_DOC")"
    if [ -z "$stored" ]; then DR_STATE=unconfirmed DR_REASON_CODE=never DR_REASON="the rules were never confirmed"
    elif [ "$stored" != "$DR_HASH" ]; then DR_STATE=unconfirmed DR_REASON_CODE=changed DR_REASON="the content is not the content that was confirmed"
    else DR_STATE="$(jq -r '.answer' <<<"$DR_DOC")"
    fi
}

dr_status_json() {
    jq -c --arg state "$DR_STATE" --arg reason "$DR_REASON" --arg code "$DR_REASON_CODE" --arg file "$(dr_tilde "$(dr_file)")" \
        --argjson builtin "$BUILTIN_VENDORS" --argjson tags "$DR_TAGS" --argjson checks "$DR_CHECKS" \
        "$DR_STATUS_JQ" <<<"$DR_DOC"
}

# the PROFILE lines of a status JSON on stdin
DR_PROFILE_LINES_JQ='.profiles[] | "PROFILE \(.name) \(.kind) "
    + if .check_known | not then "verify \(.check) unknown: never allowed"
      elif $state == "missing" or $state == "unconfirmed" then "may handle \(if (.may_handle | length) == 0 then "nothing" else .may_handle | join(",") end) in the file: not allowed until the rules are confirmed"
      elif $state == "none" then "may handle nothing (answer none)"
      elif (.may_handle | length) == 0 then "may handle nothing"
      else "may handle \(.may_handle | join(","))" end'

cmd_status() {
    local json=0 j
    while [ $# -gt 0 ]; do
        case "$1" in --json) json=1; shift ;; *) usage "$USAGE" ;; esac
    done
    dr_load
    j="$(dr_status_json)" || die "could not build the status" 1
    case "$DR_MODE" in '' | -rw-------) ;; *) j="$(jq -c --arg m "$DR_MODE" '.warnings += ["the file mode is \($m), not -rw------- (600): other users may read it"]' <<<"$j")" ;; esac
    if [ "$json" = 1 ]; then
        printf '%s\n' "$j"
    else
        jq -r --arg state "$DR_STATE" '
            "STATE \(.state)", "FILE \(.file)",
            (.reason // empty | "REASON \(.)"),
            (if .state == "unconfirmed" then " (in the file: not in force until the rules are confirmed)" else "" end) as $nf
            | (.answer // empty | "ANSWER \(.)\($nf)"), (.orchestrator // empty | "ORCHESTRATOR \(.)\($nf)"),
            .reason_code as $rc
            | (.confirmed // empty | "CONFIRMED \(.at // "?") via \(.via // "?")\(if $rc == "never" then " (not confirmed: the file has no confirmed.hash)" elif $rc == "changed" then " (for other content: the rules changed since)" else "" end)"),
            ('"$DR_PROFILE_LINES_JQ"'),
            (.builtin_names as $bn | .marks | (.sources | to_entries[] | "MARK source \(.key) \(.value | join(","))\(if (.key as $k | $bn | index($k)) then " (built-in, until the rules are set)" else "" end)"),
                (.vendors | to_entries[] | "MARK vendor \(.key) \(.value | join(","))\(if (.key as $k | $bn | index($k)) then " (built-in, until the rules are set)" else "" end)")),
            (.declared[] | select(.ok) | (if .kind == "releases" then "DECLARED releases \(.key) vendor \(.entry.vendor) labels \(.entry.labels | join(","))"
                else "DECLARED \(.kind) \(.key) reads \(.entry.reads)" end) + (if .allowed then "" else " (not in force until the rules are confirmed)" end)),
            (.warnings[] | "WARNING \(.)"),
            (if .state == "missing" then "NEXT Set the data rules for this computer. Until then, no ingest lane and no read of an outside vendor starts (references/data-rules.md)."
             elif .reason_code == "never" then "NEXT The data rules were never confirmed. Confirm them."
             elif .state == "unconfirmed" then "NEXT The data rules changed. Confirm them again." else empty end)' <<<"$j"
    fi
    case "$DR_STATE" in none | protected) return 0 ;; *) return 3 ;; esac
}

dr_parse_tags() { # text -> the tags as a JSON list; exit 2 on an unknown tag or a list with no tag
    local t out="[]"
    case "$1" in '' | none) printf '[]\n'; return 0 ;; esac
    for t in $(printf '%s' "$1" | tr ',' ' '); do
        case "$t" in phi | pii | baa) out="$(jq -c --arg t "$t" '. + [$t] | unique' <<<"$out")" ;; *) usage "$USAGE (unknown tag $t: the tags are phi, pii and baa)" ;; esac
    done
    [ "$out" != "[]" ] || usage "$USAGE (the tag list '$1' gives no tag: give phi, pii, baa, or none)"
    printf '%s\n' "$out"
}

cmd_check() {
    local profile="" tags="" tagsset=0 source="" vendor="" dkind="" key="" read="" readset=0 j
    local seen=" " modes=" " mode
    while [ $# -gt 0 ]; do
        # one question per call: a repeated flag, or the flags of two modes, is a usage error (an
        # answer to one question would drop the other with no word)
        case "$1" in
            --profile | --tags) mode=profile ;; --source) mode=source ;; --vendor) mode=vendor ;;
            --declared | --key | --read) mode=declared ;; *) usage "$USAGE" ;;
        esac
        case "$seen" in *" $1 "*) usage "$USAGE (one question per check: $1 is given twice)" ;; esac
        seen="$seen$1 "
        case "$modes" in *" $mode "*) ;; *) modes="$modes$mode " ;; esac
        case "$1" in
            --profile) need_value "$1" $#; profile="$2"; shift 2 ;;
            --tags) need_value "$1" $#; tags="$2"; tagsset=1; shift 2 ;;
            --source) need_value "$1" $#; source="$2"; shift 2 ;;
            --vendor) need_value "$1" $#; vendor="$2"; shift 2 ;;
            --declared) need_value "$1" $#; dkind="$2"; shift 2 ;;
            --key) need_value "$1" $#; key="$2"; shift 2 ;;
            --read) need_value "$1" $#; read="$2"; readset=1; shift 2 ;;
            *) usage "$USAGE" ;;
        esac
    done
    case "$modes" in " " | " profile " | " source " | " vendor " | " declared ") ;;
        *) usage "$USAGE (one question per check: --profile/--tags, --source, --vendor or --declared/--key/--read)" ;; esac
    case "$seen" in *" --tags "*) case "$seen" in *" --profile "*) ;; *) usage "$USAGE" ;; esac ;; esac
    case "$modes" in " declared ") case "$seen" in *" --declared "*) ;; *) usage "$USAGE" ;; esac ;; esac
    dr_load
    j="$(dr_status_json)" || die "could not build the status" 1
    if [ "$modes" = " profile " ]; then
        [ -n "$profile" ] && [ "$tagsset" = 1 ] || usage "$USAGE"
        tags="$(dr_parse_tags "$tags")" || exit 2
        jq -r --arg p "$profile" --argjson want "$tags" '
            def need: ($want - (.profiles[] | select(.name == $p) | .may_handle));
            if ($want | length) == 0 then "ALLOWED \($p): the work has no mark"
            elif .state == "missing" or .state == "unconfirmed" then "DENIED \($p): the data rules are not set (state \(.state)), so no profile may handle \($want | join(","))"
            elif .state == "none" then "DENIED \($p): answer none: no profile on this computer may handle protected data"
            elif ([.profiles[] | select(.name == $p)] | length) == 0 then "DENIED \($p): no such profile in the data rules"
            elif (.profiles[] | select(.name == $p) | .check_known | not) then "DENIED \($p): its verify check \(.profiles[] | select(.name == $p) | .check) is unknown"
            elif (need | length) > 0 then "DENIED \($p): it may not handle \(need | join(","))"
            else "ALLOWED \($p): it may handle \($want | join(","))" end' <<<"$j" |
            ( IFS= read -r line; printf '%s\n' "$line"; case "$line" in ALLOWED*) exit 0 ;; *) exit 6 ;; esac )
        return
    fi
    if [ "$modes" = " source " ] || [ "$modes" = " vendor " ]; then
        # a name not in the form of the file's names would get no mark: the open answer, so a usage error
        local n re='^[a-z0-9][a-z0-9._-]*(/[a-z0-9][a-z0-9._-]*)*$'
        local kind=source
        n="$source"; [ "$modes" = " source " ] || { kind=vendor n="$vendor"; }
        [[ "$n" =~ $re ]] || usage "$USAGE (the name '$n' is not lower-case letters, digits and . _ - in parts split by /, each part starting with a letter or digit)"
        # a name adds the marks of every name it is under: for a/b/c, the marks of a, a/b and a/b/c
        jq -r --arg k "$kind" --arg n "$n" --argjson tags "$DR_TAGS" '(.marks[$k + "s"]) as $m
            | ($n | split("/")) as $p
            | ([range(1; ($p | length) + 1) as $i | $p[:$i] | join("/") | $m[.] // []] | add // []) as $all
            | [$tags[] | select(. as $x | $all | index($x))] as $t
            | "MARK \($k) \($n) \(if ($t | length) == 0 then "none" else $t | join(",") end)"' <<<"$j"
        return 0
    fi
    if [ "$modes" = " declared " ]; then
        case "$dkind" in sources | probes | releases) ;; *) usage "$USAGE" ;; esac
        [ -n "$key" ] && [ "$readset" = 1 ] || usage "$USAGE"
        local word h
        case "$dkind" in sources) word=SOURCE ;; probes) word=PROBE ;; releases) word=RELEASE ;; esac
        h="$(printf '%s' "$read" | dr_sha)"
        jq -r --arg k "$dkind" --arg key "$key" --arg h "$h" --arg w "$word" '
            ([.declared[] | select(.kind == $k and .key == $key)] | first) as $e
            | if .state != "none" and .state != "protected" then "UNDECLARED \($w) \($key): the data rules are not set (state \(.state)), so no declaration applies"
              elif $e == null then "UNDECLARED \($w) \($key): no entry under declared.\($k) in the confirmed data rules"
              elif ($e.ok | not) then "UNDECLARED \($w) \($key): its entry has no content hash, so it never applies"
              elif (if $k == "releases" then $e.entry.read_sha256 else $e.entry.cmd_sha256 end) != $h then "UNDECLARED \($w) \($key): the read is not the command it was confirmed for; confirm it again"
              elif $k == "releases" then "DECLARED releases \($key) vendor \($e.entry.vendor) labels \($e.entry.labels | join(","))"
              else "DECLARED \($k) \($key) reads \($e.entry.reads)" end' <<<"$j" |
            ( IFS= read -r line; printf '%s\n' "$line"; case "$line" in DECLARED*) exit 0 ;; *) exit 6 ;; esac )
        return
    fi
    usage "$USAGE"
}

cmd_hash() { # hash --read TEXT only: a bare `hash` would print the value confirmed.hash must hold
    [ $# -eq 2 ] && [ "$1" = --read ] || usage "$USAGE"
    printf "%s" "$2" | dr_sha
}

# ---- profile detection ----

dr_mask() { # text -> emails masked (a***@host) and API keys cut (sk-***)
    sed -E -e 's/([A-Za-z0-9])[A-Za-z0-9._%+-]*@([A-Za-z0-9.-]+)/\1***@\2/g' -e 's/(sk-)[A-Za-z0-9_-]+/\1***/g'
}

# the account text of a `claude auth status --json` answer on stdin
DR_CLAUDE_ACCOUNT_JQ='
if .loggedIn != true then "not logged in"
elif (.apiProvider // "firstParty") != "firstParty" then "provider \(.apiProvider)"
else ([(.orgName // .organizationName // null), (.subscriptionType // null | if . then "(\(.))" else null end)] | map(select(.)) | join(" ")) as $o
  | ([(if $o == "" then "logged in (\(.authMethod // "unknown"))" else $o end), (.email // empty)] | join(", ")) end'

dr_claude_account() { # env assignments... -> the account text of that Claude login
    local out
    out="$(env -u CLAUDE_CONFIG_DIR -u CLAUDE_CODE_USE_BEDROCK -u CLAUDE_CODE_USE_VERTEX "$@" claude auth status --json 2>/dev/null </dev/null)"
    jq -r "$DR_CLAUDE_ACCOUNT_JQ" <<<"$out" 2>/dev/null | head -1 | grep . || echo "status unknown"
}

dr_codex_account() { # codex home -> the login text, never a key
    local out
    out="$(CODEX_HOME="$1" codex login status 2>&1 </dev/null | grep -v '^WARNING' | head -3)"
    case "$out" in
        *"Not logged in"*) echo "not logged in" ;;
        *ChatGPT*) echo "ChatGPT login" ;;
        *"API key"*) echo "API key" ;;
        '') echo "status unknown" ;;
        *) head -1 <<<"$out" | dr_mask ;;
    esac
}

# DR_SEEN: the profile names printed so far. A name printed before gets -2, -3, ... so that each
# name tells one profile apart (setup writes the profile the user picks by name).
DR_SEEN=" "
dr_row() { # name kind selector account
    local n="$1" i=2
    while case "$DR_SEEN" in *" $n "*) true ;; *) false ;; esac; do n="$1-$i"; i=$((i + 1)); done
    DR_SEEN="$DR_SEEN$n "
    printf "PROFILE %s | %s | %s | %s\n" "$n" "$2" "$3" "$(printf "%s" "$4" | dr_mask)"
}

dr_detect_claude() {
    local d n sel
    command -v claude >/dev/null 2>&1 || return 0
    if [ -f "$HOME/.claude.json" ] || [ -d "$HOME/.claude" ]; then
        dr_row claude-default claude "normal login (~/.claude.json)" "$(run_limit 20 dr_claude_account)"
    fi
    for d in "$HOME"/.claude-*; do
        [ -f "$d/.claude.json" ] || continue
        n="${d##*/.claude-}"
        case "$n" in '' | *[!A-Za-z0-9_-]*) continue ;; esac
        n="$(printf '%s' "$n" | tr 'A-Z_' 'a-z-')"
        # the names of the normal login and the shell's env rows stay theirs: the folder gets claude-dir-
        case "$n" in default | env | bedrock | vertex) n="dir-$n" ;; esac
        dr_row "claude-$n" claude "CLAUDE_CONFIG_DIR=$(dr_tilde "$d")" "$(run_limit 20 dr_claude_account CLAUDE_CONFIG_DIR="$d")"
    done
    if [ -n "${CLAUDE_CONFIG_DIR:-}" ] && [ -d "$CLAUDE_CONFIG_DIR" ]; then
        case "$CLAUDE_CONFIG_DIR" in "$HOME"/.claude-* | "$HOME/.claude") ;; *)
            dr_row claude-env claude "CLAUDE_CONFIG_DIR=$(dr_tilde "$CLAUDE_CONFIG_DIR")" "$(run_limit 20 dr_claude_account CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR")" ;;
        esac
    fi
    if [ "${CLAUDE_CODE_USE_BEDROCK:-}" = 1 ]; then
        sel="CLAUDE_CODE_USE_BEDROCK=1${AWS_PROFILE:+ AWS_PROFILE=$AWS_PROFILE}${AWS_REGION:+ AWS_REGION=$AWS_REGION}"
        dr_row claude-bedrock claude "$sel" "$(run_limit 20 dr_claude_account CLAUDE_CODE_USE_BEDROCK=1)"
    fi
    if [ "${CLAUDE_CODE_USE_VERTEX:-}" = 1 ]; then
        sel="CLAUDE_CODE_USE_VERTEX=1${ANTHROPIC_VERTEX_PROJECT_ID:+ ANTHROPIC_VERTEX_PROJECT_ID=$ANTHROPIC_VERTEX_PROJECT_ID}${CLOUD_ML_REGION:+ CLOUD_ML_REGION=$CLOUD_ML_REGION}"
        dr_row claude-vertex claude "$sel" "$(run_limit 20 dr_claude_account CLAUDE_CODE_USE_VERTEX=1)"
    fi
}

dr_detect_codex() {
    local home acct f n names=" "
    command -v codex >/dev/null 2>&1 || return 0
    home="${CODEX_HOME:-$HOME/.codex}"
    [ -d "$home" ] || return 0
    acct="$(run_limit 20 dr_codex_account "$home")"
    dr_row codex codex "CODEX_HOME=$(dr_tilde "$home")" "$acct"
    # --profile NAME: $CODEX_HOME/NAME.config.toml (the current Codex), [profiles.NAME] in config.toml (older)
    for f in "$home"/*.config.toml; do
        [ -f "$f" ] || continue
        n="${f##*/}"; n="${n%.config.toml}"
        names="$names$n "
    done
    if [ -f "$home/config.toml" ]; then
        while IFS= read -r n; do names="$names$n "; done < <(sed -n -E 's/^[[:space:]]*\[profiles\.("?)([A-Za-z0-9_-]+)\1\][[:space:]]*$/\2/p' "$home/config.toml")
    fi
    for n in $(tr ' ' '\n' <<<"$names" | sort -u); do
        case "$n" in '' | *[!A-Za-z0-9_-]*) continue ;; esac
        dr_row "codex-$(printf '%s' "$n" | tr 'A-Z_' 'a-z-')" codex "CODEX_HOME=$(dr_tilde "$home") --profile $n" "$acct"
    done
}

dr_detect_opencode() {
    local out name slug found=0 esc
    command -v opencode >/dev/null 2>&1 || return 0
    esc="$(printf '\033')"
    out="$(run_limit 30 opencode providers list 2>/dev/null </dev/null)"
    while IFS= read -r name; do
        [ -n "$name" ] || continue
        slug="$(printf '%s' "$name" | tr 'A-Z ' 'a-z-' | tr -cd 'a-z0-9-')"
        [ -n "$slug" ] || continue
        dr_row "opencode-$slug" opencode "provider $name" "logged in"
        found=1
    done < <(printf '%s\n' "$out" | grep -F '●' | sed -e "s/${esc}\[90m.*\$//" -e "s/${esc}\[[0-9;]*m//g" -e 's/^.*●[[:space:]]*//' -e 's/[[:space:]]*$//')
    [ "$found" = 1 ] || dr_row opencode opencode "no provider" "not logged in"
}

cmd_profiles() {
    local j
    case "${1:-}" in
        --detect)
            [ $# -eq 1 ] || usage "$USAGE"
            dr_detect_claude; dr_detect_codex; dr_detect_opencode
            return 0 ;;
        '') ;;
        *) usage "$USAGE" ;;
    esac
    dr_load
    [ "$DR_DOC" != null ] || { printf 'NO PROFILES: %s (state %s)\n' "$DR_REASON" "$DR_STATE"; return 3; }
    j="$(dr_status_json)" || die "could not build the status" 1
    jq -r --arg state "$DR_STATE" "$DR_PROFILE_LINES_JQ" <<<"$j"
}

case "${1:-}" in
    status) shift; cmd_status "$@" ;;
    profiles) shift; cmd_profiles "$@" ;;
    check) shift; cmd_check "$@" ;;
    hash) shift; cmd_hash "$@" ;;
    *) usage "$USAGE" ;;
esac
