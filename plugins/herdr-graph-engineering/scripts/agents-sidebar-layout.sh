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
# It writes Herdr's configuration (src/herdrcfg.sh) only on the user's command. It changes only
# the rows of [ui.sidebar.agents] (with --replace also rows_by_agent, which would win over them): each other byte
# stays. A backup goes to ${XDG_STATE_HOME:-~/.local/state}/herdr-graph/agents-sidebar-layout/ first; when Herdr
# refuses the new file, the old one comes back. Exit 1: nothing changed. Needs jq and yq. bash 3.2.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# shellcheck source=src/lists.sh
. "$HERE/src/lists.sh"
# shellcheck source=src/herdrcfg.sh
. "$HERE/src/herdrcfg.sh"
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

herdrcfg_load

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

rows=""; [ "$name" = default ] || rows="$(layout_field "$name" 2)"
herdrcfg_rows agents agents-sidebar-layout "$rows" "$replace" 0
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
