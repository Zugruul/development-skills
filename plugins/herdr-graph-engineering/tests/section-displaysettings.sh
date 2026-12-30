#!/usr/bin/env bash
# shellcheck disable=SC2016  # the names of Herdr tokens and Markdown in single quotes
# section-displaysettings.sh -- sourced by run-tests.sh; do not run standalone.
# The optional display settings of the display skill (Herdr's agents list, spaces list and tab bar) in the
# settings: herdr-lists.sh status gives the state of each from a temporary Herdr configuration,
# resume.sh --settings prints it, and the settings skill names every one that the display skill offers.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

DS_TMP="$(cd "$(mktemp -d)" && pwd -P)"
DS_CFG="$DS_TMP/herdr.toml"
printf '{"agents":{}}\n' >"$DS_TMP/state.json"
# ds SCRIPT ARG...: a script with the stub herdr and the temporary configuration
ds() { local s="$1"; shift; (cd "$DS_TMP" && env -u HERDR_PANE_ID PATH="${DS_PATH:-$FIX/stub-herdr:$PATH}" HERDR_STUB_DIR="$DS_TMP" HERDR_CONFIG_PATH="$DS_CFG" \
    XDG_STATE_HOME="$DS_TMP/state" HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
ds_is() { check_eq "$1" "$2" "$(ds herdr-lists status | grep -v '^AGENTS-SIDEBAR-LAYOUT')"; } # NAME LINES, without the layout
ds_layout() { check_eq "$1" "AGENTS-SIDEBAR-LAYOUT $2 (change: /herdr-graph-engineering:agents-sidebar-layout)" "$(ds herdr-lists status | grep '^AGENTS-SIDEBAR-LAYOUT')"; } # NAME LAYOUT
ds_text() { ds herdr-lists config | sed -n '/^\[ui\.sidebar\.spaces\]/,/^# end/p'; }
DS_BAR='[[ui.tab_bar_right]]
type = "command"
command = "bash /p/scripts/status.sh --line"
interval_seconds = 5'

echo "== display settings: the state of each =="
rm -f "$DS_CFG"
out="$(ds herdr-lists status)"; rc=$?
check_rc "no configuration file: exit 0" 0 "$rc"
check_eq "no configuration file: one line, off" "AGENTS-LIST, SPACES-LIST, TAB-BAR off (no Herdr config)" "$(head -1 <<<"$out")"
check_eq "and no file is made" "no" "$([ -e "$DS_CFG" ] && echo yes || echo no)"
DS_OFF="AGENTS-LIST off (Herdr's config)
SPACES-LIST off (Herdr's config)
TAB-BAR off (Herdr's config)"
: >"$DS_CFG"
ds_is "an empty file: off" "$DS_OFF"
printf '# rows = [["$task_step"], ["$epic_head"]]\n[ui]\nsidebar_width = 36\n' >"$DS_CFG"
ds_is "a comment with the text is off" "$DS_OFF"
{ ds_text; printf '%s\n' "$DS_BAR"; } >"$DS_TMP/on.toml"
cp "$DS_TMP/on.toml" "$DS_CFG"
DS_ON="AGENTS-LIST on (by priority; Herdr's config)
SPACES-LIST on (Herdr's config)
TAB-BAR on (Herdr's config)"
ds_is "the text of the plugin: on" "$DS_ON"
check_eq "the file stays as it is" "" "$(cmp "$DS_CFG" "$DS_TMP/on.toml" 2>&1)"
printf '%s\n' '[ui.sidebar.agents]' 'rows = [["state_icon", "workspace", "tab"], ["agent", "$node", "$step"]]' >"$DS_CFG"
ds_is "the other rows of the display skill: on, and which" "AGENTS-LIST on (node and step; Herdr's config)
SPACES-LIST off (Herdr's config)
TAB-BAR off (Herdr's config)"
printf '%s\n' '[ui.sidebar.agents]' 'rows = [["agent"]]' '[ui.sidebar.spaces]' 'rows = [["workspace"]]' '[[ui.tab_bar_right]]' 'type = "command"' 'command = "date"' >"$DS_CFG"
DS_OWN="AGENTS-LIST own rows (Herdr's config)
SPACES-LIST own rows (Herdr's config)
TAB-BAR own rows (Herdr's config)"
ds_is "rows of the user: own rows" "$DS_OWN"
printf '%s\n' "$DS_BAR" >>"$DS_CFG"
check "the summary beside an entry of the user: on" "TAB-BAR on (" "$(ds herdr-lists status)"
{ ds_text; printf '[ui.sidebar.agents.rows_by_agent]\nclaude = [["agent"]]\ncodex = [["$task_step"]]\n'; } >"$DS_CFG"
check "rows for one agent kind win: it names the kind" "AGENTS-LIST on (by priority; own rows for claude; Herdr's config)" "$(ds herdr-lists status)"
printf 'this is [not toml\n' >"$DS_CFG"
out="$(ds herdr-lists status)"; rc=$?
check_rc "not valid TOML: exit 0" 0 "$rc"
DS_BAD="AGENTS-LIST, SPACES-LIST, TAB-BAR cannot read Herdr's config as TOML"
check_eq "not valid TOML: one line, cannot read" "$DS_BAD" "$(head -1 <<<"$out")"
printf 'ui = "x"\n' >"$DS_CFG"
ds_is "valid TOML that is no Herdr configuration: cannot read" "$DS_BAD"

echo "== display settings: the layout of the agents list =="
ds_layout "valid TOML that is no Herdr configuration" "cannot read"
printf 'this is [not toml\n' >"$DS_CFG"
ds_layout "not valid TOML" "cannot read"
rm -f "$DS_CFG"
ds_layout "no configuration file" default
printf '[ui.sidebar.agents]\nrows = [["agent"]]\n' >"$DS_CFG"
ds_layout "rows of the user" "own rows"
# shellcheck source=/dev/null
DS_LAYOUTS="$(. "$PLUGIN/scripts/src/layouts.sh"; layouts_table)"
while IFS='|' read -r n rows _; do
    [ "$n" != default ] || continue
    printf '[ui.sidebar.agents]\nrows = %s\n' "$rows" >"$DS_CFG"
    ds_layout "the rows of $n" "$n"
    check "and the agents list is on with them" "AGENTS-LIST on (by priority; " "$(ds herdr-lists status)"
done <<<"$DS_LAYOUTS"
printf '[ui.sidebar.agents]\nrows = [["workspace", "$task_cli"]]\n' >"$DS_CFG"
check "the program alone turns the agents list on too" "AGENTS-LIST on (by priority; " "$(ds herdr-lists status)"

echo "== display settings: the SETTINGS block =="
cp "$DS_TMP/on.toml" "$DS_CFG"
out="$(ds resume --settings)"
while IFS= read -r l; do check "resume.sh --settings prints: $l" "  $l" "$out"; done <<<"$DS_ON"
check "and the layout with the command that changes it" "  AGENTS-SIDEBAR-LAYOUT type (change: /herdr-graph-engineering:agents-sidebar-layout)" "$out"
check "after the other settings, which stay" "  FEEDBACK off" "$out"
printf 'this is [not toml\n' >"$DS_CFG"
out="$(ds resume --settings)"; rc=$?
check_rc "a configuration that is not valid TOML: exit 0" 0 "$rc"
check "and the one line" "  $DS_BAD" "$out"
# no herdr on this computer: a PATH with every other tool
mkdir -p "$DS_TMP/bin"
for t in bash jq yq git; do ln -s "$(type -P "$t")" "$DS_TMP/bin/$t"; done
out="$(DS_PATH="$DS_TMP/bin:/usr/bin:/bin" ds resume --settings)"; rc=$?
check_rc "no herdr: exit 0" 0 "$rc"
check_absent "no herdr: no display line" "TAB-BAR" "$out"
check_absent "no herdr: no layout line" "AGENTS-SIDEBAR-LAYOUT" "$out"
check "no herdr: the other settings are there" "  FEEDBACK off" "$out"
check_absent "and no error" "No such file" "$out"

echo "== display settings: the skills name every one =="
st="$(cat "$PLUGIN/skills/settings/SKILL.md")"
di="$(cat "$PLUGIN/skills/display/SKILL.md")"
# every table of Herdr's configuration that the display skill offers, itself or through herdr-lists.sh config
rm -f "$DS_CFG"
tables="$({ printf '%s\n' "$di"; ds herdr-lists config; } | grep -oE '^\[+ui\.[a-z_.]+\]+' | LC_ALL=C sort -u)"
check_eq "the display skill offers these" "[[ui.tab_bar_right]]
[ui.sidebar.agents]
[ui.sidebar.spaces]" "$tables"
: >"$DS_CFG"
state="$(ds herdr-lists status)"
while IFS= read -r t; do
    row="$(grep -F "\`$t\`" <<<"$st" | grep '^| `' | head -1)"
    check "the settings table has a row for $t" "this computer: Herdr's config" "$row"
    n="$(sed -n 's/^| `\([a-z-]*\)`.*/\1/p' <<<"$row")"
    check "herdr-lists.sh status reports it" "$(tr '[:lower:]' '[:upper:]' <<<"${n:-no name}") off" "$state"
done <<<"$tables"
check_absent "the settings skill holds no second copy of the text" "\$epic_head" "$st"
check "the settings table has a row for the layout" "this computer: Herdr's config" "$(grep '^| `agents-sidebar-layout` |' <<<"$st")"
check "it points to the display skill" "../display/SKILL.md" "$st"
check "the display skill says where the state is" "herdr-graph-engineering:settings" "$di"

rm -rf "${DS_TMP:?}"
