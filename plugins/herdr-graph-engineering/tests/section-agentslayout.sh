#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2030,SC2031  # jq programs, TOML and token names in single quotes; the runner sets its own subshell
# section-agentslayout.sh -- sourced by run-tests.sh; do not run standalone.
# The layouts of Herdr's agents list (agents-sidebar-layout.sh, src/layouts.sh): what each writes in a
# temporary Herdr configuration and what stays, the refusals, the reload, the previews, and the texts
# of the agents (type and cli) that herdr-lists.sh gives. Never the user's configuration or server.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

AL_TMP="$(cd "$(mktemp -d)" && pwd -P)"
AL_CFG="$AL_TMP/config/herdr/config.toml"
AL_STATE="$AL_TMP/state/herdr-graph"
AL_REPO="$AL_TMP/shop"
mkdir -p "$AL_TMP/config/herdr" "$AL_TMP/config/herdr-graph" "$AL_STATE/panes" "$AL_STATE/sessions"
git init -q -b main "$AL_REPO" && git -C "$AL_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
al_sh() { local s="$1"; shift; (cd "$AL_REPO" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$AL_TMP" HERDR_CONFIG_PATH="$AL_CFG" HERDR_SOCKET_PATH="$AL_TMP/none.sock" \
    XDG_STATE_HOME="$AL_TMP/state" XDG_CONFIG_HOME="$AL_TMP/config" HERDR_GRAPH_JSON_CACHE="$AL_TMP/jcache" HERDR_GRAPH_IN_TICK=1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_NO_LOOP_ENSURE=1 \
    NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
al() { al_sh agents-sidebar-layout "$@"; }
al_state() { printf '%s' "$1" >"$AL_TMP/state.json"; : >"$AL_TMP/calls.log"; }
al_rows() { yq -p=toml -o=json '.' "$AL_CFG" | jq -c '.ui.sidebar.agents.rows'; }
al_reloads() { grep -c 'server reload-config' "$AL_TMP/calls.log" || :; }
al_same() { cmp "$AL_CFG" "$AL_TMP/was" 2>&1; } # nothing when the file is as it was
# shellcheck disable=SC2059  # the argument is the text of the file, with its \n
al_put() { printf "$1" >"$AL_CFG"; cp "$AL_CFG" "$AL_TMP/was"; : >"$AL_TMP/calls.log"; }
AL_TYPE='[["state_icon","machine","workspace","$task_step"]]'
AL_CLI='[["state_icon","machine","workspace","$task_step","$task_cli"]]'
AL_NAMES="$(bash -c '. "$1/scripts/src/layouts.sh"; layout_names' _ "$PLUGIN")"
al_state '{}'

echo "== agents layout: the table =="
check_eq "the layouts" "default type type-cli" "$(tr '\n' ' ' <<<"$AL_NAMES" | sed 's/ $//')"
AL_SKILL="$(cat "$PLUGIN/skills/agents-sidebar-layout/SKILL.md")" AL_DOC="$(cat "$PLUGIN/docs/herdr-lists.md")"
out="$(al show)"
for n in $AL_NAMES; do
    check "$n is named in the skill" "\`$n\`" "$AL_SKILL"
    check "$n is named in the docs" "\`$n\`" "$AL_DOC"
    check "$n has a preview with an orchestrator, an impl and a review" "3" "$(al show "$n" | grep -cE '^ [●○] ' | sed 's/^[3-9]$/3/')"
    check "$n is in the question" "LAYOUT $n" "$out"
done
check "the current layout is marked" "LAYOUT default (current)" "$out"
check "an example row of type" "● pay-button · impl" "$(al show type)"
check "an example row of type-cli" "● cart-total · impl · claude-unsloth" "$(al show type-cli)"
check_eq "the text of herdr-lists.sh config has the rows of type" "$AL_TYPE" "$(al_sh herdr-lists config | sed -n '/^\[ui\.sidebar\.agents\]/,/^# end/p' | yq -p=toml -o=json '.' | jq -c .ui.sidebar.agents.rows)"
check_eq "show writes nothing" "no" "$([ -e "$AL_CFG" ] && echo yes || echo no)"
al nonsense >/dev/null; check_rc "an unknown command: exit 2" 2 $?
al apply nope >/dev/null; check_rc "an unknown layout: exit 2" 2 $?

echo "== agents layout: each layout on each file, and back =="
for pair in "type|$AL_TYPE" "type-cli|$AL_CLI"; do
    n="${pair%%|*}" want="${pair#*|}"
    rm -f "$AL_CFG"; : >"$AL_TMP/calls.log"
    out="$(al apply "$n")"; check_rc "$n, no file: exit 0" 0 $?
    check_eq "$n, no file: the rows" "$want" "$(al_rows)"
    check "$n, no file: says so" "APPLIED $n" "$out"
    check "$n: its preview is in the answer" " · impl" "$out"
    check_eq "$n: one reload" 1 "$(al_reloads)"
    check "$n: status" "CURRENT $n" "$(al status)"
    cp "$AL_CFG" "$AL_TMP/was"; : >"$AL_TMP/calls.log"
    check "$n twice: unchanged" "UNCHANGED" "$(al apply "$n")"
    check_eq "$n twice: same bytes, no reload" " 0" "$(al_same) $(al_reloads)"
    al apply default >/dev/null
    check_eq "$n, no file, then default: no file" "no" "$([ -e "$AL_CFG" ] && echo yes || echo no)"
    # an empty file, comments and other tables, a last line with no end, CRLF, a table with only row_gap
    # (first, last, and at the end with no line end)
    i=0; al_state '{"reload":"down"}' # no server: only the file counts here
    for text in '' '# mine\n[ui]\nsidebar_width = 30 # wide\n\n[ui.sidebar.spaces]\nrows = [["workspace"]] # "[ui.sidebar.agents]"\n[keys]\nprefix = "ctrl+b"\n' \
        '[keys]\nprefix = "a"' '[ui]\r\nsidebar_width = 30\r\n' '[ui.sidebar.agents]\n# gap\nrow_gap = 1\n\n[[keys.command]]\nkey = "x"\n' '[ui]\n[ui.sidebar.agents]' \
        'x = """\n[ui.sidebar.agents]\nrows = 1\n"""\n'; do
        i=$((i + 1)); al_put "$text"
        al apply "$n" >/dev/null
        check_eq "$n, file $i: the rows" "$want" "$(al_rows)"
        check_eq "$n, file $i: one table" 1 "$(grep -v '^rows' "$AL_CFG" | tr -d '\r' | sed '/"""/,/"""/d' | grep -c '^\[ui\.sidebar\.agents\]')"
        check_eq "$n, file $i: every other line stays" "" "$(diff "$AL_TMP/was" "$AL_CFG" | grep '^<' | grep -vE 'prefix = "a"$|agents\]$')"
        al apply default >/dev/null
        check_eq "$n, file $i, then default: the same bytes" "" "$(al_same)"
    done
    al_state '{}'
done
al_put '[ui]\n'; al apply type >/dev/null; al apply type-cli >/dev/null
check_eq "from one layout to the other" "$AL_CLI 1" "$(al_rows) $(grep -c '^rows' "$AL_CFG")"
al apply default >/dev/null; check_eq "and back: the same bytes" "" "$(al_same)"

echo "== agents layout: rows of the user =="
AL_OWN='[ui.sidebar.agents]\nrow_gap = 1\nrows = [ # my rows ]\n  ["agent", "tab"], # two\n]\n# after\n[keys]\nprefix = "a"\n'
al_put "$AL_OWN"
for n in $AL_NAMES; do
    out="$(al apply "$n")"; check_rc "own rows, $n: refused" 6 $?
    check "own rows, $n: it says to ask" "OWN ROWS" "$out"
done
check_eq "nothing changed, no reload" " 0" "$(al_same) $(al_reloads)"
check "status" "CURRENT own rows" "$(al status)"
al apply type --replace >/dev/null
check_eq "after a yes: replaced" "$AL_TYPE" "$(al_rows)"
check_eq "after a yes: the rest stays" "$(printf '[ui.sidebar.agents]\nrow_gap = 1\nrows = X\n# after\n[keys]\nprefix = "a"')" "$(sed 's/^rows = .*/rows = X/' "$AL_CFG")"
check_eq "the backup is the old file" "1" "$(for f in "$AL_STATE"/agents-sidebar-layout/*.toml; do cmp -s "$f" "$AL_TMP/was" && echo 1; done | head -1)"
al_put '[ui.sidebar.agents]\nrow_gap = 1\n[ui.sidebar.agents.rows_by_agent]\nclaude = [["agent"]]\n# kept\n[keys]\nprefix = "a"\n'
out="$(al apply type)"; check_rc "rows_by_agent: refused" 6 $?
check "rows_by_agent: named" "rows_by_agent" "$out"
check_eq "rows_by_agent: nothing changed" "" "$(al_same)"
al apply type --replace >/dev/null
check_eq "rows_by_agent after a yes: gone, the rest stays" '{"keys":{"prefix":"a"},"ui":{"sidebar":{"agents":{"row_gap":1,"rows":[["state_icon","machine","workspace","$task_step"]]}}}} 1' \
    "$(yq -p=toml -o=json '.' "$AL_CFG" | jq -cS .) $(grep -c '^# kept' "$AL_CFG")"

echo "== agents layout: files it does not touch =="
al_put 'this is [not toml\n'
out="$(al apply type)"; check_rc "a file that does not parse: exit 1" 1 $?
check "it says so" "DOES NOT PARSE" "$out"
check_eq "nothing changed, no reload" " 0" "$(al_same) $(al_reloads)"
for text in '[ui]\nsidebar = { agents = { row_gap = 1 } }\n' '[ui]\nsidebar = { width = 3 }\n' '[ui.sidebar]\nagents.row_gap = 1\n' '[ui.sidebar.agents]\nrow_gap = 1\n[ui.sidebar.agents]\n'; do
    al_put "$text"
    out="$(al apply type)"; check_rc "a form it cannot change safely: exit 1" 1 $?
    check "it says so" "NOT CHANGED" "$out"
    check_eq "nothing changed" "" "$(al_same)"
done

echo "== agents layout: a symlink, the mode, the reload =="
al_put '[ui]\n'; chmod 640 "$AL_CFG"; mkdir -p "$AL_TMP/dot"; mv "$AL_CFG" "$AL_TMP/dot/real.toml"; ln -s ../../dot/real.toml "$AL_CFG"
al apply type >/dev/null
check_eq "a symlink stays one, and its file has the rows" "../../dot/real.toml $AL_TYPE" "$(readlink "$AL_CFG") $(al_rows)"
check_eq "the mode stays" "$AL_TMP/dot/real.toml" "$(find "$AL_TMP/dot/real.toml" -perm 640)"
check_eq "no temporary file is left" "real.toml" "$(ls -A "$AL_TMP/dot")"
rm -f "$AL_CFG"
al_state '{"reload":"refuse_once"}'; al_put '[ui]\n'
out="$(al apply type)"; check_rc "a refused reload: exit 1" 1 $?
check "it says what Herdr said" "invalid ui config: stub" "$out"
check_eq "the old file is back, and loaded again" " 2" "$(al_same) $(al_reloads)"
al_state '{"reload":"refuse_once"}'; rm -f "$AL_CFG"; al apply type >/dev/null
check_eq "refused with no file before: no file" "no" "$([ -e "$AL_CFG" ] && echo yes || echo no)"
al_state '{"reload":"partial","reload_why":"unknown config key keys.x"}'; al_put '[ui]\n'
out="$(al apply type)"; check_rc "a warning about another part: applied" 0 $?
check "the warning is shown" "NOTE Herdr says: unknown config key keys.x" "$out"
al_state '{"reload":"partial"}'; al_put '[ui]\n'; al apply type >/dev/null
check_eq "a warning about the ui part: the old file is back" "" "$(al_same)"
al_state '{"reload":"down"}'; al_put '[ui]\n'
check "no server: it applies at the next start" "at the next start" "$(al apply type)"
check_eq "and the file is written" "$AL_TYPE" "$(al_rows)"

echo "== agents layout: the type and the cli of each agent =="
printf '{"version":1,"commands":{"claude-unsloth":{"schema":"claude","command":"claude"}}}\n' >"$AL_TMP/config/herdr-graph/agent-commands.json"
al_sh lane new --repo "$AL_REPO" --lane unsloth-pay --pattern solo --idea x --gate true >/dev/null
al_sh lane own --repo "$AL_REPO" --lane unsloth-pay --kind agent --id worker --pane w2:p1 --agent-command claude-unsloth >/dev/null
AL_AGENTS='{"workspaces":[{"workspace_id":"w1","label":"shop"},{"workspace_id":"w2","label":"unsloth-pay"}],
 "tabs":{"w1:t2":{"tab_id":"w1:t2","workspace_id":"w1","label":"browser-trial"}},"agents":{
 "o":{"name":"graph","pane_id":"w1:p1","workspace_id":"w1","agent":"codex","agent_status":"idle"},
 "f":{"name":"free","pane_id":"w1:p2","tab_id":"w1:t2","workspace_id":"w1","agent":"agy","agent_status":"idle"},
 "n":{"name":"claude-unsloth-2","pane_id":"w1:p3","workspace_id":"w1","agent":"claude","agent_status":"idle"},
 "i":{"name":"worker","pane_id":"w2:p1","workspace_id":"w2","agent":"claude","agent_status":"working"},
 "r":{"name":"claude-unsloth-pay-review","pane_id":"w2:p2","workspace_id":"w2","agent":"claude","agent_status":"working"}}}'
printf '{"session":"graph","orchestrator":"graph","pane":"w1:p1"}\n' >"$AL_STATE/sessions/graph.json"; : >"$AL_STATE/sessions/graph.yaml"
printf '{"repo":"%s","lane":"unsloth-pay","node":"impl","agent":"worker"}\n' "$AL_REPO" >"$AL_STATE/panes/w2_p1.lane"
printf '{"repo":"%s","lane":"unsloth-pay","node":"review","agent":"claude-unsloth-pay-review"}\n' "$AL_REPO" >"$AL_STATE/panes/w2_p2.lane"
al_tok() { jq -r --arg a "$1" '.agents[$a].tokens | "\(.task_step // "-") \(.task_cli // "-")"' "$AL_TMP/state.json"; }
al_state "$AL_AGENTS"; rm -f "$AL_CFG"
out="$(al show type-cli)"
check "the preview has the real orchestrator" "○ shop · orchestrator · codex" "$out"
check "the preview has a registered name" "● unsloth-pay · impl · claude-unsloth" "$out"
check_eq "the orchestrator is first" " ○ shop · orchestrator · codex" "$(grep -m1 '^ [●○]' <<<"$out")"
check_eq "show writes nothing to Herdr" 0 "$(grep -c 'report-metadata' "$AL_TMP/calls.log")"
al apply type-cli >/dev/null
check_eq "an orchestrator" "orchestrator codex" "$(al_tok o)"
check_eq "an impl with a registered command" "impl claude-unsloth" "$(al_tok i)"
check_eq "a review whose lane name looks like a registered command" "review claude" "$(al_tok r)"
check_eq "an agent of no lane: the label of its tab" "browser-trial agy" "$(al_tok f)"
check_eq "one with no tab label: only the cli, by its registered name" "- claude-unsloth" "$(al_tok n)"
al apply type >/dev/null
check_eq "type: the cli is taken back" "impl -" "$(al_tok i)"

rm -rf "${AL_TMP:?}"
