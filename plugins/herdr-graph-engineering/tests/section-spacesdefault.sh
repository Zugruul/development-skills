#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2030,SC2031  # jq programs, TOML and token names in single quotes; the runner sets its own subshell
# section-spacesdefault.sh -- sourced by run-tests.sh; do not run standalone.
# Herdr's spaces list is Herdr's own: the plugin writes no text and no order there (herdr-lists.sh). An older
# release had rows with epics for it: spaces-default.sh takes them out of a temporary Herdr configuration and
# leaves each other byte; until then no space is blank. Never the user's configuration or server.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SD_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SD_CFG="$SD_TMP/config/herdr/config.toml"
mkdir -p "$SD_TMP/config/herdr" "$SD_TMP/state/herdr-graph/panes"
sd_sh() { local s="$1"; shift; (cd "$SD_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SD_TMP" HERDR_CONFIG_PATH="$SD_CFG" HERDR_SOCKET_PATH="$SD_TMP/none.sock" \
    XDG_STATE_HOME="$SD_TMP/state" XDG_CONFIG_HOME="$SD_TMP/config" HERDR_GRAPH_IN_TICK=1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 \
    NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
sd() { sd_sh spaces-default "$@"; }
# shellcheck disable=SC2059  # the argument is the text of the file, with its \n
sd_put() { printf "$1" >"$SD_CFG"; cp "$SD_CFG" "$SD_TMP/was"; : >"$SD_TMP/calls.log"; }
sd_same() { cmp "$SD_CFG" "$SD_TMP/was" 2>&1; } # nothing when the file is as it was
sd_calls() { grep -c -- "$1" "$SD_TMP/calls.log" || :; }
sd_tokens() { jq -c '[.workspaces[] | .tokens // {} | [.epic_head, .epic_row]]' "$SD_TMP/state.json"; }
# sd_world TOKENS [EXTRA]: a repository, its task and another space, each with TOKENS; EXTRA: more of the stub's state
sd_world() {
    jq -cn --argjson t "$1" --argjson x "${2:-"{}"}" '{workspaces: [{workspace_id: "w1", label: "shop"}, {workspace_id: "w2", label: "pay-button"}, {workspace_id: "w3", label: "notes"}] | map(. + {agent_status: "idle", tokens: $t})}
        | .agents = {a: {name: "helper", pane_id: "w2:p1", workspace_id: "w2", agent: "claude", agent_status: "idle"}} | . + $x' >"$SD_TMP/state.json"
    : >"$SD_TMP/calls.log"
}
printf '{"repo":"%s","lane":"pay-button","node":"impl","agent":"helper"}\n' "$SD_TMP" >"$SD_TMP/state/herdr-graph/panes/w2_p1.lane"
SD_NONE='[[null,null],[null,null],[null,null]]'
SD_STALE='{"epic_head":"▾ Quick checkout","epic_row":"○ pay-button"}'
# the text that an older release told the user to add
SD_SPACES='[ui.sidebar.spaces]\nrows = [\n  [{ token = "$epic_head", bold = true, rules = [{ contains = " !", fg = "#e5534b" }] }],\n  [{ token = "$epic_row", rules = [{ contains = "●!", fg = "#e5534b" }, { contains = "○ ", dim = true }] }],\n]\n'
SD_AGENTS='[ui.sidebar.agents]\nrows = [["state_icon", "machine", "workspace", "$task_step"]]\n'
SD_END='# end of the text of herdr-graph-engineering\n'
SD_MINE='# mine\n[keys]\nprefix = "ctrl+b"\n\n[ui]\nsidebar_width = 36 # wide\n'

echo "== spaces default: the plugin leaves the spaces list alone =="
sd_put "$SD_MINE\n$SD_AGENTS"; sd_world '{}'
sd_sh herdr-lists startup; sd_sh herdr-lists event; sd_sh herdr-lists write
check "the agents list is written" "pane report-metadata" "$(cat "$SD_TMP/calls.log")"
check_eq "no text of a space" "0" "$(sd_calls 'workspace report-metadata')"
sd_world "$SD_STALE"; sd_sh herdr-lists write
check_eq "the texts of an older release are taken back" "$SD_NONE" "$(sd_tokens)"
check_absent "the text to add has no spaces table" "[ui.sidebar.spaces]" "$(sd_sh herdr-lists config)"
check_absent "the state has no line for the spaces list" "SPACES-LIST" "$(sd_sh herdr-lists status)"

echo "== spaces default: the old rows are still in the configuration =="
sd_put "$SD_MINE\n$SD_SPACES\n$SD_AGENTS$SD_END"; sd_world "$SD_STALE"
sd_sh herdr-lists write
check_eq "each space has only its name: no epic, no blank row" '[[null,"shop"],[null,"pay-button"],[null,"notes"]]' "$(sd_tokens)"
: >"$SD_TMP/calls.log"; sd_sh herdr-lists write
check_eq "nothing changed: no text is written" "0" "$(sd_calls 'workspace report-metadata')"
sd_put "$SD_SPACES"; sd_world '{}'; sd_sh herdr-lists startup
check_eq "the same without the agents rows, after a start of Herdr" '[[null,"shop"],[null,"pay-button"],[null,"notes"]]' "$(sd_tokens)"
check "the state names the old rows and the command" "SPACES-LIST old epic rows (Herdr's config; take them out: /herdr-graph-engineering:settings spaces-list default)" "$(sd_sh herdr-lists status)"
check "the settings print it" "  SPACES-LIST old epic rows (" "$(sd_sh resume --settings)"
check "config names them too" "OLD ROWS: [ui.sidebar.spaces]" "$(sd_sh herdr-lists config)"
check_eq "and all of these only read the file" "" "$(sd_same)"

echo "== spaces default: the old rows go away, the rest stays =="
sd_case() { # NAME BEFORE AFTER
    local out rc
    sd_put "$2"; sd_world "$SD_STALE"
    out="$(sd)"; rc=$?
    check_rc "$1: exit 0" 0 "$rc"
    check "$1: it says so" "APPLIED" "$out"
    # shellcheck disable=SC2059
    check_eq "$1: the file" "$(printf "$3"; echo .)" "$(cat "$SD_CFG"; echo .)"
    check_eq "$1: one reload, and the texts are gone" "1 $SD_NONE" "$(sd_calls 'server reload-config') $(sd_tokens)"
}
sd_case "the whole old text" "$SD_MINE\n$SD_SPACES\n$SD_AGENTS$SD_END" "$SD_MINE\n$SD_AGENTS$SD_END"
check_eq "the backup is the old file" "1" "$(for f in "$SD_TMP"/state/herdr-graph/spaces-default/*.toml; do cmp -s "$f" "$SD_TMP/was" && echo 1; done | head -1)"
cp "$SD_CFG" "$SD_TMP/was"; : >"$SD_TMP/calls.log"
out="$(sd)"; check_rc "again: exit 0" 0 $?
check "again: unchanged" "UNCHANGED" "$out"
check_eq "again: the same bytes, no reload" " 0" "$(sd_same) $(sd_calls 'server reload-config')"
sd_case "only the spaces table, at the end" "$SD_MINE\n$SD_SPACES$SD_END" "$SD_MINE"
sd_case "only the spaces table, nothing else" "$SD_SPACES$SD_END" ""
sd_case "no blank lines around it" "$SD_MINE$SD_SPACES$SD_AGENTS" "$SD_MINE$SD_AGENTS"
sd_case "settings of the user in the table stay" "[ui.sidebar.spaces]\nrow_gap = 1 # air\nrows = [[\"\$epic_head\"], ['\$epic_row']]\n# note\n[keys]\nprefix = \"a\"\n" '[ui.sidebar.spaces]\nrow_gap = 1 # air\n# note\n[keys]\nprefix = "a"\n'
sd_case "CRLF" '[ui]\r\nsidebar_width = 30\r\n\r\n[ui.sidebar.spaces]\r\nrows = [["$epic_head"], ["$epic_row"]]\r\n\r\n[keys]\r\nprefix = "a"\r\n' '[ui]\r\nsidebar_width = 30\r\n\r\n[keys]\r\nprefix = "a"\r\n'

echo "== spaces default: rows and files it does not touch =="
sd_put '[ui.sidebar.spaces]\nrows = [["state_icon", "workspace"]]\n'; sd_world "$SD_STALE"
out="$(sd)"; check_rc "rows of the user: exit 0" 0 $?
check "rows of the user: unchanged" "UNCHANGED" "$out"
check_eq "rows of the user: the same bytes, and the old texts are gone" " $SD_NONE" "$(sd_same) $(sd_tokens)"
sd_put '[ui.sidebar.spaces]\nrows = [["$epic_head"], ["$epic_row"], ["branch"]]\n[keys]\nprefix = "a"\n'
out="$(sd)"; check_rc "old rows with a part of the user: refused" 6 $?
check "it shows the rows and says to ask" 'rows = [["$epic_head"],["$epic_row"],["branch"]]' "$out"
check_eq "nothing changed" "" "$(sd_same)"
sd --replace >/dev/null; check_rc "after a yes: exit 0" 0 $?
check_eq "after a yes: the rows are gone, the rest stays" '{"keys":{"prefix":"a"}}' "$(yq -p=toml -o=json '.' "$SD_CFG" | jq -c .)"
sd_put 'this is [not toml\n'
out="$(sd)"; check_rc "a file that does not parse: exit 1" 1 $?
check "it says so" "DOES NOT PARSE" "$out"
check_eq "it stays" "" "$(sd_same)"
sd_put '[ui]\nsidebar = { spaces = { rows = [["$epic_head"], ["$epic_row"]] } }\n'
out="$(sd)"; check_rc "an inline table: exit 1" 1 $?
check "it says what to do" "Make it one [ui.sidebar.spaces] table first" "$out"
check_eq "it stays too" "" "$(sd_same)"
sd_put "$SD_SPACES"; sd_world "$SD_STALE" '{"reload":"refuse_once"}'
out="$(sd)"; check_rc "Herdr refuses the file: exit 1" 1 $?
check "it says what Herdr said" "REFUSED" "$out"
check_eq "the old file is back, with its texts" " ▾ Quick checkout" "$(sd_same) $(jq -r '.workspaces[0].tokens.epic_head' "$SD_TMP/state.json")"
rm -f "$SD_CFG"; sd_world '{}'
check "no configuration file: unchanged" "UNCHANGED" "$(sd)"
check_eq "and none is made" "no" "$([ -e "$SD_CFG" ] && echo yes || echo no)"
sd nonsense >/dev/null; check_rc "an unknown argument: exit 2" 2 $?
check "the settings skill runs it" "scripts/spaces-default.sh" "$(cat "$PLUGIN/skills/settings/SKILL.md")"

rm -rf "${SD_TMP:?}"
