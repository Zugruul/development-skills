#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# agents-sidebar-layout.sh -- the layout of the agents list in Herdr's sidebar (src/layouts.sh has the table).
#
# Usage:
#   agents-sidebar-layout.sh show [LAYOUT]              each layout with its sentence and its preview, the current one
#                                                       marked. Built from the real agents, else from examples. Read-only
#   agents-sidebar-layout.sh status                     CURRENT <layout> | own rows. Read-only
#   agents-sidebar-layout.sh apply LAYOUT [--replace]   writes the rows and loads them. Exit 6 (OWN ROWS) when the user
#                                                       wrote other rows: --replace only after the user's yes
#
# This is the one place where the plugin writes Herdr's configuration, on the user's command. It changes only
# the rows of [ui.sidebar.agents] (with --replace also rows_by_agent, which would win over them): each other byte
# stays. A backup goes to ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/agents-sidebar-layout/ first; when Herdr
# refuses the new file, the old one comes back. Exit 1: nothing changed. Needs jq and yq. bash 3.2.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/lists.sh
. "$HERE/src/lists.sh"
# shellcheck source=src/layouts.sh
. "$HERE/src/layouts.sh"
layout_usage() {
    printf 'usage: agents-sidebar-layout.sh show [LAYOUT] | status | apply LAYOUT [--replace]\nlayouts: %s\n' "$(layout_names | tr '\n' ' ')" >&2
    exit 2
}
cmd="${1:-}" name="${2:-}" replace=0
case "$cmd:$#" in
    show:1 | status:1 | show:2 | apply:2) ;;
    apply:3) [ "$3" = --replace ] || layout_usage; replace=1 ;;
    *) layout_usage ;;
esac
[ $# -lt 2 ] || [ -n "$(layout_field "$name" 2)" ] || layout_usage
for t in jq yq; do command -v "$t" >/dev/null 2>&1 || { echo "agents-sidebar-layout.sh needs $t" >&2; exit 1; }; done

lists_config
CFG="$LISTS_CFG"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/agents-sidebar-layout"
to_json() { if grep -q '[^[:space:]]' "$1" 2>/dev/null; then yq -p=toml -o=json '. // {}' "$1" 2>/dev/null; else echo '{}'; fi; }
JS='{}'
if [ -e "$CFG" ] && { [ ! -r "$CFG" ] || ! JS="$(to_json "$CFG")" || ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$JS"; }; then
    printf 'DOES NOT PARSE: %s is not readable as TOML. Nothing changed. Correct it first (herdr config check).\n' "$CFG"
    exit 1
fi

# CURRENT: the layout whose rows are in the file, or "own rows"
CURRENT="own rows"
now="$(jq -c '.ui.sidebar.agents // {} | if ((.rows_by_agent // {}) | length) > 0 then "own" else .rows // "none" end' <<<"$JS")" || exit 1
[ "$now" != '"none"' ] || CURRENT=default
while IFS='|' read -r n rows _; do [ "$now" != "$rows" ] || CURRENT="$n"; done < <(layouts_table)

# agents_load: AGENTS, the agents of the previews, one JSON object on each line: at most four real ones (the
# orchestrator, an impl, a review, then others), else examples
AGENTS=""
agents_load() {
    AGENTS="$(bash "$HERE/herdr-lists.sh" agents 2>/dev/null | jq -cs 'sort_by(.rank, .i) | (map(select(.type == "orchestrator"))[:1]) as $o | map(select(.lane)) as $l
        | if ($o + $l) == [] then empty else ($o + [($l | map(select(.type == "impl"))[0]), ($l | map(select(.type == "review"))[0]) | values]) as $a
            | ($a + [($l[], .[]) | select(.i as $i | any($a[]; .i == $i) | not)] | reduce .[] as $x ([]; if any(.[]; .i == $x.i) then . else . + [$x] end))[:4] | sort_by(.rank, .i)[] end' 2>/dev/null)"
    [ -n "$AGENTS" ] || AGENTS='{"i":0,"icon":"○","space":"shop","tab":"chat","agent":"graph","type":"orchestrator","cli":"claude"}
{"i":1,"icon":"●","space":"pay-button","tab":"impl","agent":"codex-pay-button-impl","type":"impl","cli":"codex"}
{"i":2,"icon":"●","space":"pay-button","tab":"review","agent":"claude-pay-button-review","type":"review","cli":"claude"}
{"i":3,"icon":"●","space":"cart-total","tab":"impl","agent":"claude-unsloth-cart-total-impl","type":"impl","cli":"claude-unsloth"}'
}
# preview LAYOUT: its rows as Herdr draws them, before it cuts them to the width of the sidebar
preview() {
    # shellcheck disable=SC2016  # a jq program
    jq -rs --argjson rows "$(layout_field "$1" 2)" --arg name "$1" '(if $name == "default" then sort_by(.i) else . end)[]
        | {state_icon: .icon, workspace: .space, tab, agent, "$task_step": .type, "$task_cli": .cli} as $v
        | $rows | to_entries[] | .key as $k | [.value[] | $v[.] // "" | select(. != "")] | select(length > 0)
        | if $k == 0 then " " + .[0] + " " + (.[1:] | join(" · ")) else "   " + join(" · ") end' <<<"$AGENTS"
}
show_one() {
    # shellcheck disable=SC2016  # Markdown
    printf 'LAYOUT %s%s\n%s\n```text\n%s\n```\n' "$1" "$([ "$1" != "$CURRENT" ] || echo ' (current)')" "$(layout_field "$1" 3)" "$(preview "$1")"
}

case "$cmd" in
    status) printf 'CURRENT %s (%s)\n' "$CURRENT" "$CFG"; exit 0 ;;
    show)
        agents_load
        [ "$CURRENT" != "own rows" ] || printf 'CURRENT own rows\n'
        for n in ${name:-$(layout_names)}; do show_one "$n"; done
        exit 0 ;;
esac

# --- apply ---
epoch_guard
agents_load
if [ "$CURRENT" = "$name" ]; then printf 'UNCHANGED: %s is the layout already.\n' "$name"; show_one "$name"; exit 0; fi
if [ "$CURRENT" = "own rows" ] && [ "$replace" = 0 ]; then
    printf 'OWN ROWS: %s has rows of the user in [ui.sidebar.agents]. Nothing changed. Ask the user; after a yes: apply %s --replace\n' "$CFG" "$name"
    jq -r '.ui.sidebar.agents | (select(.rows != null) | "rows = \(.rows | tojson)"), ((.rows_by_agent // {}) | to_entries[] | "rows_by_agent.\(.key) = \(.value | tojson)")' <<<"$JS"
    exit 6
fi

# the file itself: a symlink stays one
FILE="$CFG" i=0
while [ -L "$FILE" ] && [ "$i" -lt 20 ]; do
    l="$(readlink "$FILE")" i=$((i + 1))
    case "$l" in /*) FILE="$l" ;; *) FILE="$(dirname "$FILE")/$l" ;; esac
done
had=0; [ ! -e "$FILE" ] || had=1
rows=""; [ "$name" = default ] || rows="$(layout_field "$name" 2)"
MARK="# added by agents-sidebar-layout"
MARK_FILE="$MARK, with this file"

# EDIT_AWK: the file to the file with other rows. It walks the statements of the TOML text, so a string or a
# comment that looks like a table is none. rows "": they go away, and with them a table that this file added.
# Exit 3: a form that it does not change (the table twice, or written as an inline table or with dotted keys)
# shellcheck disable=SC2016
EDIT_AWK='
    function ch(p) { return substr(t, p, 1) }
    # the first place after the string that starts at p
    function str(p,   q, q3) {
        q = ch(p); q3 = q q q
        if (substr(t, p, 3) == q3) {
            p += 3
            while (p <= n && substr(t, p, 3) != q3) p += (q == "\"" && ch(p) == "\\") ? 2 : 1
            p += 3
            while (ch(p) == q) p++
            return p
        }
        p++
        while (p <= n && ch(p) != q && ch(p) != "\n") p += (q == "\"" && ch(p) == "\\") ? 2 : 1
        return p + 1
    }
    function eol(p) { while (p <= n && ch(p) != "\n") p++; return (p <= n) ? p + 1 : p }
    function plain(k) { gsub(/[ \t"\047]/, "", k); return k }
    function chop() { sub(/\r?\n$/, "", out) }
    # the text up to s stays, the text from s to e becomes r
    function edit(s, e, r) { out = out substr(t, done, s - done) r; done = e }
    function drop(k) { edit(S[k], E[k], ""); if (E[k] > n && ch(n) != "\n") chop() }
    { t = $0 }
    END {
        n = length(t) - 1; t = substr(t, 1, n) # without the sentinel
        nl = (t ~ /\r\n/) ? "\r\n" : "\n"
        p = 1; c = 0; table = ""; head = 0; at = 0; ours = 0
        while (p <= n) {
            if (ch(p) ~ /[ \t\r\n]/) { p++; continue }
            if (ch(p) == "#") { p = eol(p); continue }
            c++; S[c] = p; q = p
            if (ch(p) == "[") {
                while (p <= n && ch(p) != "]" && ch(p) != "\n") { if (ch(p) ~ /["\047]/) p = str(p); else p++ }
                H[c] = 1; table = plain(substr(t, q + 1, p - q - 1)); K[c] = table; E[c] = eol(p)
                if (table == "ui.sidebar.agents") { if (head) exit 3; head = c }
                p = E[c]; continue
            }
            while (p <= n && ch(p) != "=" && ch(p) != "\n") { if (ch(p) ~ /["\047]/) p = str(p); else p++ }
            k = plain(substr(t, q, p - q)); T[c] = table; K[c] = k; full = (table == "" ? "" : table ".") k
            if (full == "ui" || full == "ui.sidebar" || (table !~ /^ui\.sidebar\.agents/ && (full ".") ~ /^ui\.sidebar\.agents\./)) exit 3
            p++; while (ch(p) ~ /[ \t]/) p++
            VS[c] = p; VE[c] = p; d = 0
            while (p <= n) {
                x = ch(p)
                if (x ~ /["\047]/) { p = str(p); VE[c] = p; continue }
                if (x == "#") { if (d == 0) break; p = eol(p); continue }
                if (x == "\n" && d <= 0) break
                if (x == "[" || x == "{") d++
                if (x == "]" || x == "}") d--
                p++
                if (x !~ /[ \t\r\n]/) VE[c] = p
            }
            E[c] = eol(p); p = E[c]
            if (table == "ui.sidebar.agents" && k == "rows") { if (at) exit 3; at = c }
        }
        # a table that this file added, with nothing in it but the rows, goes away with them
        if (rows == "" && head && index(substr(t, S[head], E[head] - S[head]), mark)) {
            last = head; if (at == head + 1) last = at
            stop = (last < c) ? S[last + 1] : n + 1
            rest = at ? substr(t, E[head], S[at] - E[head]) substr(t, E[at], stop - E[at]) : substr(t, E[head], stop - E[head])
            ours = (last == c || H[last + 1]) && rest !~ /[^ \t\r\n]/
        }
        out = ""; done = 1
        for (k = 1; k <= c; k++) {
            if (k == head) {
                if (ours) { edit(S[k], E[k], ""); chop() }
                else if (rows != "" && !at) edit(E[k], E[k], ch(E[k] - 1) == "\n" ? "rows = " rows nl : nl "rows = " rows)
            } else if (k == at) { if (rows == "") drop(k); else edit(VS[k], VE[k], rows) }
            else if (purge && ((H[k] ? K[k] : T[k] "." K[k]) ".") ~ /^ui\.sidebar\.agents\.rows_by_agent\./) drop(k)
        }
        out = out substr(t, done)
        if (rows != "" && !head) out = out (n ? nl : "") "[ui.sidebar.agents] " newmark nl "rows = " rows nl
        printf "%s", out
    }'

mkdir -p "$(dirname "$FILE")" "$STATE_DIR" || exit 1
B="$(umask 077 && mktemp "$STATE_DIR/config-$(date +%Y%m%d-%H%M%S)-XXXXXX")" && mv "$B" "$B.toml" && B="$B.toml" || exit 1
TMP="$(mktemp "$(dirname "$FILE")/.agents-sidebar-layout.XXXXXX")" || { rm -f "$B"; exit 1; }
trap 'rm -f "$TMP"' EXIT
not_changed() { rm -f "$B"; printf 'NOT CHANGED: %s\n' "$1"; exit 1; }
[ "$had" = 0 ] || { cat "$FILE" >"$B" && cp -p "$FILE" "$TMP"; } || not_changed "no backup of $FILE could be made."
newmark="$MARK"; [ "$had" = 1 ] || newmark="$MARK_FILE"
{ cat "$B"; printf x; } | LC_ALL=C awk -v RS='\001' -v rows="$rows" -v purge="$replace" -v mark="$MARK" -v newmark="$newmark" "$EDIT_AWK" >"$TMP" ||
    not_changed "$CFG writes the table ui.sidebar.agents twice, or as an inline table or with dotted keys. Make it one [ui.sidebar.agents] table first."
# the new text parses, and it differs from the old one only in the rows
# shellcheck disable=SC2016  # a jq program
{ new="$(to_json "$TMP")" && jq -en --argjson o "$JS" --argjson n "$new" --argjson r "${rows:-null}" --argjson p "$replace" '
    def tidy: if .ui.sidebar.agents == {} then del(.ui.sidebar.agents) else . end | if .ui.sidebar == {} then del(.ui.sidebar) else . end | if .ui == {} then del(.ui) else . end;
    ($o | if $r != null then .ui.sidebar.agents.rows = $r elif .ui.sidebar.agents.rows? then del(.ui.sidebar.agents.rows) else . end
        | if $p == 1 and .ui.sidebar.agents.rows_by_agent? then del(.ui.sidebar.agents.rows_by_agent) else . end | tidy) == ($n | tidy)' >/dev/null 2>&1; } ||
    not_changed "the rows could not be written into $CFG without another change. Write them by hand: rows = ${rows:-(none)}"
if [ "$had" = 1 ]; then cmp -s "$FILE" "$B"; else [ ! -e "$FILE" ]; fi || not_changed "$CFG changed meanwhile. Run it again."
if [ ! -s "$TMP" ] && grep -qF "$MARK_FILE" "$B"; then rm -f "$FILE"; else mv -f "$TMP" "$FILE"; fi || not_changed "$FILE cannot be written."

# back: the file as it was
back() {
    if [ "$had" = 0 ]; then rm -f "$FILE"; return; fi
    [ ! -e "$FILE" ] || cp -p "$FILE" "$TMP"
    cat "$B" >"$TMP" && mv -f "$TMP" "$FILE"
}
# reload: RELOAD is applied, down (no server) or refused; WHY is what Herdr said
reload() {
    local out
    RELOAD=down WHY=""
    herdr_bin || return 0
    if ! out="$(hx server reload-config 2>&1)"; then
        case "$out" in *server_not_running*) return 0 ;; esac
        RELOAD=refused WHY="$(jq -r '.error.message // empty' 2>/dev/null <<<"$out")"
        WHY="${WHY:-$out}"
        return 0
    fi
    WHY="$(jq -r '.result.diagnostics // [] | join("; ")' 2>/dev/null <<<"$out")"
    # partial: Herdr skipped a part of the file, or only warns. The part of the sidebar is "ui"
    case "$(jq -r '.result.status // "applied"' 2>/dev/null <<<"$out"):$WHY" in
        failed:* | partial:*"ui config"* | partial:*sidebar*) RELOAD=refused ;;
        *) RELOAD=applied ;;
    esac
}
reload
if [ "$RELOAD" = refused ]; then
    said="$WHY"
    back || { printf 'NOT RESTORED: Herdr refused the new file (%s), and the old one could not be put back. It is in %s\n' "$said" "$B"; exit 1; }
    reload
    if [ "$RELOAD" = applied ]; then after="and loaded"; else after="but Herdr did not load it: ${WHY:-it is not running}"; fi
    printf 'REFUSED: Herdr did not take the new rows: %s\nThe old file is back, %s\n' "$said" "$after"
    exit 1
fi
printf 'APPLIED %s in %s\n' "$name" "$CFG"
if [ "$had" = 1 ]; then printf 'BACKUP %s\n' "$B"; else rm -f "$B"; fi
if [ "$RELOAD" = down ]; then printf 'Herdr is not running: the layout shows at the next start.\n'
else
    [ -z "$WHY" ] || printf 'NOTE Herdr says: %s\n' "$WHY"
    bash "$HERE/herdr-lists.sh" write </dev/null >/dev/null 2>&1 # the texts of the rows, at once
    if [ -n "$rows" ] && p="$(hx plugin list --json 2>/dev/null)" &&
        jq -e '.result.plugins | type == "array" and (any(.[]; .plugin_id == "herdr-graph-engineering.graph" and .enabled != false) | not)' >/dev/null 2>&1 <<<"$p"; then
        printf 'NOTE the Herdr plugin of herdr-graph-engineering is missing or disabled, so later changes do not show. Install it: herdr plugin install Zugruul/development-skills/plugins/herdr-graph-engineering\n'
    fi
fi
CURRENT="$name"
show_one "$name"
