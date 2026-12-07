#!/usr/bin/env bash
# section-shortcut.sh -- sourced by run-tests.sh; do not run standalone.
# The panel shortcuts (install-keys.sh prints, and with --write appends, PREFIX then Alt+G bound
# to the toggle action and PREFIX then Alt+D bound to the data-toggle action) and a robust toggle: the panel is found by the pane the plugin opened,
# not only by its terminal title, a pane closed outside the plugin is forgotten, a tab never
# gets a second panel, and a failed open is shown to the user.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

K_TMP="$(mktemp -d)"
SC="$PLUGIN/scripts"
# kg: run a script against the stub herdr, with its own plugin state folder and config path.
kg() { local s="$1"; shift; (cd "$K_TMP" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID ${K_TAB:+HERDR_TAB_ID=$K_TAB} PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$K_TMP" HERDR_PLUGIN_STATE_DIR="$K_TMP/state" HERDR_CONFIG_PATH="$K_TMP/herdr/config.toml" HERDR_GRAPH_LOCK_TRIES=3 bash "$SC/$s.sh" "$@"); }
kst() { printf '%s' "$1" >"$K_TMP/state.json"; : >"$K_TMP/calls.log"; }
ksj() { jq -c "$1" "$K_TMP/state.json"; }
ORCH='"agents":{"g":{"name":"graph","pane_id":"w1:p1","tab_id":"w1:t1","workspace_id":"w1","agent":"claude","agent_status":"idle"}}'

echo "== shortcut: toggle finds the panel the plugin opened =="
kst "{$ORCH,\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"}]}"
check "toggle opens the panel" "PANEL OPEN" "$(K_TAB=w1:t1 kg panel-action toggle)"
# The new pane has no "herdr-graph-panel" title yet (or lost it): it is still the panel.
out="$(K_TAB=w1:t1 kg panel-action toggle)"
check "toggle closes an untitled panel it opened" "PANEL CLOSED" "$out"
check "the pane it opened is the one closed" '["w9:p9"]' "$(ksj .closed)"
check "toggle opens it again after closing" "PANEL OPEN" "$(K_TAB=w1:t1 kg panel-action toggle)"
check "each opening toggle opened exactly one panel" "2" "$(ksj '[.opened[] | select(.entrypoint == "panel")] | length')"

echo "== shortcut: a panel closed outside the plugin =="
kst "{$ORCH,\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"}]}"
K_TAB=w1:t1 kg panel-action toggle >/dev/null
# The user closes the pane by hand: it leaves pane_list, the plugin is not told.
jq -c '.pane_list |= map(select(.pane_id != "w9:p9"))' "$K_TMP/state.json" >"$K_TMP/s" && mv "$K_TMP/s" "$K_TMP/state.json"
out="$(K_TAB=w1:t1 kg panel-action toggle)"
check "toggle reopens a panel closed by hand" "PANEL OPEN" "$out"
check "it opened a new panel" "2" "$(ksj '[.opened[] | select(.entrypoint == "panel")] | length')"
check_absent "it closes nothing that is gone" "w9:p9" "$(ksj '.closed // []')"

echo "== shortcut: never a second panel in a tab =="
kst "{$ORCH,\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"}]}"
K_TAB=w1:t1 kg panel-action toggle >/dev/null
: >"$K_TMP/calls.log"
kg panel-action restore >/dev/null
check "restore leaves an untitled panel it opened alone" "1" "$(ksj '[.opened[] | select(.entrypoint == "panel")] | length')"
mkdir -p "$K_TMP/state/toggle.lock" && echo $$ >"$K_TMP/state/toggle.lock/pid"
kst "{$ORCH,\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"}]}"
K_TAB=w1:t1 kg panel-action toggle >/dev/null 2>&1
check_rc "a toggle while another runs gives up" 1 "$?"
check "and opens nothing" "0" "$(ksj '[(.opened // [])[] | select(.entrypoint == "panel")] | length')"
echo 999999 >"$K_TMP/state/toggle.lock/pid"
check "a stale toggle lock is taken over" "PANEL OPEN" "$(K_TAB=w1:t1 kg panel-action toggle 2>&1)"
check "the lock is released afterwards" "no" "$([ -d "$K_TMP/state/toggle.lock" ] && echo yes || echo no)"

echo "== shortcut: a failed open is visible =="
kst "{$ORCH,\"pane_list\":[{\"pane_id\":\"w1:p1\",\"tab_id\":\"w1:t1\"}],\"plugin_open\":\"fail\"}"
out="$(K_TAB=w1:t1 kg panel-action toggle 2>&1)"
check_rc "toggle fails when the panel does not open" 1 "$?"
check "it says so" "could not open the graph panel" "$out"
check "the user gets a notification" "Graph panel did not open" "$(ksj '.notified // []')"

echo "== shortcut: install-keys.sh =="
CFG="$K_TMP/herdr/config.toml"
kst '{}'
out="$(kg install-keys 2>&1)"
check "it prints the binding" 'key = "prefix+alt+g"' "$out"
check "bound to the toggle action" 'command = "herdr-graph-engineering.graph.toggle"' "$out"
check "as a plugin action" 'type = "plugin_action"' "$out"
check "it names the config file" "$CFG" "$out"
check "it says how to write it" "--write" "$out"
check "without --write nothing is written" "no" "$([ -e "$CFG" ] && echo yes || echo no)"
mj="$(yq -p=toml -o=json '.' "$PLUGIN/herdr-plugin.toml")"
check "the bound command is the manifest's toggle action" "herdr-graph-engineering.graph.toggle" "$(jq -r '.id + "." + ([.actions[] | select(.id == "toggle")][0].id)' <<<"$mj")"

out="$(kg install-keys --write 2>&1)"
check "--write writes a new config" "KEYS WRITTEN" "$out"
check "the config holds the binding" "herdr-graph-engineering.graph.toggle" "$(yq -p=toml -o=json '.keys.command[] | select(.key == "prefix+alt+g") | .command' "$CFG" 2>&1)"
check "it validates with herdr config check" "config check" "$(cat "$K_TMP/calls.log")"
check "it says how to load it" "herdr server reload-config" "$out"

rm -rf "$K_TMP/herdr" && mkdir -p "$K_TMP/herdr"
printf '[keys]\nprefix = "ctrl+b"\n\n[ui]\nmouse_capture = true\n' >"$CFG"
cp "$CFG" "$K_TMP/orig.toml"
kst '{}'
kg install-keys --write >/dev/null 2>&1
check "the existing settings are kept" '"ctrl+b" true' "$(yq -p=toml -o=json '.' "$CFG" | jq -r '"\(.keys.prefix | tojson) \(.ui.mouse_capture)"')"
check "the binding is added" "prefix+alt+g" "$(yq -p=toml -o=json '.keys.command[0].key' "$CFG" 2>&1)"
bak="$(find "$K_TMP/herdr" -name 'config.toml.bak.*' | head -1)"
check "a backup is made first" "same" "$([ -n "$bak" ] && cmp -s "$bak" "$K_TMP/orig.toml" && echo same || echo differs)"
cp "$CFG" "$K_TMP/once.toml"
out="$(kg install-keys --write 2>&1)"
check "a second --write changes nothing" "ALREADY BOUND prefix+alt+g" "$out"
check "the file is unchanged" "same" "$(cmp -s "$CFG" "$K_TMP/once.toml" && echo same || echo differs)"
check "no second backup" "1" "$(find "$K_TMP/herdr" -name 'config.toml.bak.*' | wc -l | tr -d ' ')"

printf '[[keys.command]]\nkey = "prefix+t"\ntype = "plugin_action"\ncommand = "herdr-graph-engineering.graph.toggle"\ndescription = "my panel"\n' >"$CFG"
cp "$CFG" "$K_TMP/orig.toml"
out="$(kg install-keys --write 2>&1)"
check "a toggle already bound to another key is reported" "ALREADY BOUND prefix+t" "$out"
check "and left alone" "prefix+t my panel 1" "$(yq -p=toml -o=json '.' "$CFG" | jq -r '"\(.keys.command[0].key) \(.keys.command[0].description) \([.keys.command[] | select(.command == "herdr-graph-engineering.graph.toggle")] | length)"')"

printf '[keys]\ngoto = "prefix+alt+g"\n' >"$CFG"
cp "$CFG" "$K_TMP/orig.toml"
out="$(kg install-keys --write 2>&1)"
check_rc "a key taken by something else is refused" 1 "$?"
check "it names the clash" "prefix+alt+g is already used" "$out"
check "the clashing key is not bound to the toggle" "goto prefix+alt+g, toggle 0" "$(yq -p=toml -o=json '.' "$CFG" | jq -r '"goto \(.keys.goto), toggle \([.keys.command[]? | select(.command == "herdr-graph-engineering.graph.toggle")] | length)"')"

printf '[ui]\nmouse_capture = true\n' >"$CFG"
cp "$CFG" "$K_TMP/orig.toml"
kst '{"config_check":"fail"}'
out="$(kg install-keys --write 2>&1)"
check_rc "a config that fails herdr config check is rolled back" 1 "$?"
check "it says it restored the backup" "restored" "$out"
check "the config is back as it was" "same" "$(cmp -s "$CFG" "$K_TMP/orig.toml" && echo same || echo differs)"

printf 'broken = = \n' >"$CFG"
kst '{}'
kg install-keys --write >/dev/null 2>&1
check_rc "an unreadable config is not touched" 1 "$?"
check "README documents the shortcut" "install-keys.sh" "$(plugin_docs)"

echo "== shortcut: --check, and the label Herdr lists =="
rm -rf "$K_TMP/herdr" && mkdir -p "$K_TMP/herdr"
kst '{}'
out="$(kg install-keys --check 2>&1)"
check_rc "--check fails without a config" 1 "$?"
check "it reports a missing binding" "KEYS MISSING" "$out"
check "and gives the command that adds it" "install-keys.sh --write" "$out"
check "--check writes nothing" "no" "$([ -e "$CFG" ] && echo yes || echo no)"
kg install-keys --write >/dev/null 2>&1
check "the written binding carries the label Herdr lists" "Graph: toggle panel" "$(yq -p=toml -o=json '.' "$CFG" | jq -r '.keys.command[0].description')"
out="$(kg install-keys --check 2>&1)"
check_rc "--check passes on a labeled binding" 0 "$?"
check "it names the key" "KEYS OK prefix+alt+g" "$out"

printf '[[keys.command]]\nkey = "prefix+t"\ntype = "plugin_action"\ncommand = "herdr-graph-engineering.graph.toggle"\n\n[ui]\nmouse_capture = true\n' >"$CFG"
cp "$CFG" "$K_TMP/orig.toml"
out="$(kg install-keys --check 2>&1)"
check_rc "--check fails on an unlabeled binding" 1 "$?"
check "it reports it" "KEYS UNLABELED prefix+t" "$out"
check "--check leaves it alone" "same" "$(cmp -s "$CFG" "$K_TMP/orig.toml" && echo same || echo differs)"
check "without --write the label is only proposed" "KEYS UNLABELED" "$(kg install-keys 2>&1)"
out="$(kg install-keys --write 2>&1)"
check "--write labels it" "KEYS LABELED prefix+t" "$out"
check "the label is on the binding, the key is kept" "prefix+t Graph: toggle panel true" "$(yq -p=toml -o=json '.' "$CFG" | jq -r '"\(.keys.command[0].key) \(.keys.command[0].description) \(.ui.mouse_capture)"')"
check "then --check passes" "KEYS OK prefix+t" "$(kg install-keys --check 2>&1)"

cp "$K_TMP/orig.toml" "$CFG"
kst '{"config_check":"fail"}'
out="$(kg install-keys --write 2>&1)"
check_rc "a label that fails herdr config check is rolled back" 1 "$?"
check "the unlabeled config is back" "same" "$(cmp -s "$CFG" "$K_TMP/orig.toml" && echo same || echo differs)"

printf '[[keys.command]]\nkey = "prefix+t"\ntype = "plugin_action"\ncommand = "herdr-graph-engineering.graph.toggle"\ndescription = ""\n' >"$CFG"
cp "$CFG" "$K_TMP/orig.toml"
kst '{}'
out="$(kg install-keys --write 2>&1)"
check_rc "an empty description is not doubled" 1 "$?"
check "it says to edit it by hand" "by hand" "$out"
check "and changes nothing" "same" "$(cmp -s "$CFG" "$K_TMP/orig.toml" && echo same || echo differs)"

echo "== shortcut: the data pane key (PREFIX then Alt+D) =="
DACT="herdr-graph-engineering.graph.data-toggle"
check "the data key is the manifest's data-toggle action" "$DACT" "$(jq -r '.id + "." + ([.actions[] | select(.id == "data-toggle")][0].id)' <<<"$mj")"
# both keys missing
rm -rf "$K_TMP/herdr" && mkdir -p "$K_TMP/herdr"
kst '{}'
out="$(kg install-keys 2>&1)"
check "it prints the data binding" 'key = "prefix+alt+d"' "$out"
check "bound to the data-toggle action" "command = \"$DACT\"" "$out"
check "with the label Herdr lists" 'description = "Graph: toggle data pane"' "$out"
out="$(kg install-keys --check 2>&1)"
check_rc "--check fails with both keys missing" 1 "$?"
check "it reports the panel key missing" "KEYS MISSING prefix+alt+g" "$out"
check "it reports the data key missing" "KEYS MISSING prefix+alt+d -> $DACT" "$out"
check "one KEYS line per binding" "2" "$(grep -c '^KEYS ' <<<"$out")"
check "and gives the command that adds them" "install-keys.sh --write" "$out"
out="$(kg install-keys --write 2>&1)"
check "--write writes the data binding" "KEYS WRITTEN prefix+alt+d" "$out"
check "and the panel binding" "KEYS WRITTEN prefix+alt+g" "$out"
check "the data binding carries its label" "prefix+alt+d Graph: toggle data pane" "$(yq -p=toml -o=json '.' "$CFG" | jq -r --arg a "$DACT" '.keys.command[] | select(.command == $a) | "\(.key) \(.description)"')"
out="$(kg install-keys --check 2>&1)"
check_rc "--check passes with both written" 0 "$?"
check "KEYS OK for the data key" "KEYS OK prefix+alt+d -> $DACT" "$out"
check "KEYS OK for the panel key" "KEYS OK prefix+alt+g" "$out"

# one present: the panel key bound and labeled, the data key missing
printf '[[keys.command]]\nkey = "prefix+alt+g"\ntype = "plugin_action"\ncommand = "herdr-graph-engineering.graph.toggle"\ndescription = "Graph: toggle panel"\n' >"$CFG"
out="$(kg install-keys --check 2>&1)"
check_rc "--check fails with the data key missing" 1 "$?"
check "the panel key is OK" "KEYS OK prefix+alt+g" "$out"
check "the data key is missing" "KEYS MISSING prefix+alt+d" "$out"
out="$(kg install-keys --write 2>&1)"
check "--write keeps the panel binding" "ALREADY BOUND prefix+alt+g" "$out"
check "and adds the data binding" "KEYS WRITTEN prefix+alt+d" "$out"
check "the panel binding is not doubled" "1 1" "$(yq -p=toml -o=json '.' "$CFG" | jq -r --arg a "$DACT" '"\([.keys.command[] | select(.command == "herdr-graph-engineering.graph.toggle")] | length) \([.keys.command[] | select(.command == $a)] | length)"')"

# both present (as a config with the data key added by hand)
rm -rf "$K_TMP/herdr" && mkdir -p "$K_TMP/herdr"
printf '[keys]\nprefix = "ctrl+b"\n\n[[keys.command]]\nkey = "prefix+alt+g"\ntype = "plugin_action"\ncommand = "herdr-graph-engineering.graph.toggle"\ndescription = "Graph: toggle panel"\n\n[[keys.command]]\nkey = "prefix+alt+d"\ntype = "plugin_action"\ncommand = "%s"\ndescription = "my data"\n' "$DACT" >"$CFG"
cp "$CFG" "$K_TMP/orig.toml"
out="$(kg install-keys --check 2>&1)"
check_rc "--check passes with both keys present" 0 "$?"
check "KEYS OK for the hand-made data binding" "KEYS OK prefix+alt+d" "$out"
out="$(kg install-keys --write 2>&1)"
check "--write reports the data key bound" "ALREADY BOUND prefix+alt+d" "$out"
check "and changes nothing" "same" "$(cmp -s "$CFG" "$K_TMP/orig.toml" && echo same || echo differs)"
check "no backup" "0" "$(find "$K_TMP/herdr" -name 'config.toml.bak.*' | wc -l | tr -d ' ')"

# the data key used by another action
printf '[[keys.command]]\nkey = "prefix+alt+g"\ntype = "plugin_action"\ncommand = "herdr-graph-engineering.graph.toggle"\ndescription = "Graph: toggle panel"\n\n[[keys.command]]\nkey = "prefix+alt+d"\ntype = "plugin_action"\ncommand = "other.thing"\ndescription = "other"\n' >"$CFG"
cp "$CFG" "$K_TMP/orig.toml"
out="$(kg install-keys --check 2>&1)"
check_rc "--check fails when the data key is used by another action" 1 "$?"
check "the data key is missing" "KEYS MISSING prefix+alt+d" "$out"
check "the Fix line names the clash" "prefix+alt+d is already used (by keys.command other.thing)" "$out"
out="$(kg install-keys --write 2>&1)"
check_rc "--write refuses the data key used by another action" 1 "$?"
check "it names the clash" "prefix+alt+d is already used" "$out"
check "the config is untouched" "same" "$(cmp -s "$CFG" "$K_TMP/orig.toml" && echo same || echo differs)"

# the panel key used by another action, the data key free: the free key is still written
printf '[[keys.command]]\nkey = "prefix+alt+g"\ntype = "plugin_action"\ncommand = "x.y"\ndescription = "other"\n' >"$CFG"
out="$(kg install-keys --write 2>&1)"
check_rc "--write exits 1 when one key is refused" 1 "$?"
check "it writes the free data key" "KEYS WRITTEN prefix+alt+d" "$out"
check "it refuses the panel key" "REFUSED: prefix+alt+g" "$out"
check "the config holds the data binding" "prefix+alt+d" "$(yq -p=toml -o=json '.' "$CFG" | jq -r --arg a "$DACT" '.keys.command[] | select(.command == $a) | .key')"
check "the other action keeps prefix+alt+g" "x.y" "$(yq -p=toml -o=json '.' "$CFG" | jq -r '.keys.command[] | select(.key == "prefix+alt+g") | .command')"

# both actions bound without a description: one run labels both
printf '[[keys.command]]\nkey = "prefix+t"\ntype = "plugin_action"\ncommand = "herdr-graph-engineering.graph.toggle"\n\n[[keys.command]]\nkey = "prefix+u"\ntype = "plugin_action"\ncommand = "%s"\n' "$DACT" >"$CFG"
out="$(kg install-keys --write 2>&1)"
check "--write labels the panel binding" "KEYS LABELED prefix+t" "$out"
check "and the data binding" "KEYS LABELED prefix+u" "$out"
check "each with its own label" "Graph: toggle panel|Graph: toggle data pane" "$(yq -p=toml -o=json '.' "$CFG" | jq -r '[.keys.command[].description] | join("|")')"
kg install-keys --check >/dev/null 2>&1
check_rc "then --check passes with both labeled" 0 "$?"

# the panel binding unlabeled, the data key missing: label, then append
printf '[[keys.command]]\nkey = "prefix+t"\ntype = "plugin_action"\ncommand = "herdr-graph-engineering.graph.toggle"\n' >"$CFG"
out="$(kg install-keys --write 2>&1)"
check "--write labels the panel binding first" "KEYS LABELED prefix+t" "$out"
check "then writes the data binding" "KEYS WRITTEN prefix+alt+d" "$out"
kg install-keys --check >/dev/null 2>&1
check_rc "then --check passes after label and append" 0 "$?"

# an unlabeled data binding
printf '[[keys.command]]\nkey = "prefix+alt+g"\ntype = "plugin_action"\ncommand = "herdr-graph-engineering.graph.toggle"\ndescription = "my panel"\n\n[[keys.command]]\nkey = "prefix+alt+d"\ntype = "plugin_action"\ncommand = "%s"\n' "$DACT" >"$CFG"
out="$(kg install-keys --check 2>&1)"
check_rc "--check fails on an unlabeled data binding" 1 "$?"
check "it reports it" "KEYS UNLABELED prefix+alt+d" "$out"
check "the panel key stays OK" "KEYS OK prefix+alt+g" "$out"
out="$(kg install-keys --write 2>&1)"
check "--write labels the data binding" "KEYS LABELED prefix+alt+d" "$out"
check "with its own label, the panel label kept" "my panel|Graph: toggle data pane" "$(yq -p=toml -o=json '.' "$CFG" | jq -r '[.keys.command[].description] | join("|")')"
check "then --check passes" "KEYS OK prefix+alt+d" "$(kg install-keys --check 2>&1)"

echo "== shortcut: the docs =="
check "README documents --check" "install-keys.sh --check" "$(plugin_docs)"
check "the orchestrate start check runs it" 'install-keys.sh" --check' "$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN"/references/*.md)"
check "README documents the data pane key" "PREFIX then Alt+D" "$(cat "$PLUGIN/README.md")"
check "the panel README lists the data pane key" "PREFIX then Alt+D" "$(cat "$PLUGIN/panel/README.md")"
check "the panel README lists the panel key" "PREFIX then Alt+G" "$(cat "$PLUGIN/panel/README.md")"
check "the orchestrate start check covers both keys" "Alt+D" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "$PLUGIN/references/running.md")"
check_absent "running.md does not promise that --write adds both keys" "adds or labels both keys" "$(cat "$PLUGIN/references/running.md")"
check "running.md says a used key is never written" "a key that something else already uses is never written" "$(cat "$PLUGIN/references/running.md")"
rm -rf "$K_TMP"
