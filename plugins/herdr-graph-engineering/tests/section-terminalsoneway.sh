#!/usr/bin/env bash
# section-terminalsoneway.sh -- sourced by run-tests.sh; do not run standalone.
# A pane for a step of the user opens only with terminal.sh add or setup.sh open. This section reads every script and
# text of the plugins and fails when one brings a second way back: a script that splits or types into a pane, or a text
# that tells someone to do it. A new place that is a different case (a tab of a lane, a side pane, the panel, the pane of
# an agent) says so there, and gets a line in O_KNOWN.
# shellcheck disable=SC2016
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
O_TMP="$(mktemp -d)"
O_ROOT="$(cd "$PLUGIN/../.." && pwd)"
O_WAY='pane +(split|run)([^a-z-]|$)|["'\''`]pane["'\''`], *["'\''`](split|run)["'\''`]|(list|to) needs.*--pane|(open|make|create)s? (a|another|one|its own) (new )?pane|pane (that you make )?by hand|sibling of your own pane'
# file | words of the line | why it is no second way
cat >"$O_TMP/known" <<'LIST'
plugins/herdr/skills/agent/SKILL.md|make a sibling of your own pane|the pane of another agent
plugins/herdr/skills/agent/SKILL.md|herdr pane split --current --direction right|the pane of another agent
plugins/herdr-graph-engineering/README.md|the orchestrator opens a pane directly below the chat|the one way
plugins/herdr-graph-engineering/README.md|does not open a pane by default|a long program: a side pane
plugins/herdr-graph-engineering/README.md|cannot make such a pane by hand|what is refused
plugins/herdr-graph-engineering/docs/clients.md|`terminal.sh side` opens a pane|a side pane
plugins/herdr-graph-engineering/docs/clients.md|`terminal.sh` or `setup.sh` opens a pane|the one way
plugins/herdr-graph-engineering/docs/engine.md|`herdr pane split` below the chat's own pane;|what the hook denies
plugins/herdr-graph-engineering/docs/engine.md|a split at the right of it with `herdr pane run`|what the hook denies
plugins/herdr-graph-engineering/docs/engine.md|`herdr pane run` or `send-text` to a shell|what the hook denies
plugins/herdr-graph-engineering/docs/engine.md|--pane` is the wall|what session.sh refuses
plugins/herdr-graph-engineering/references/orchestrator-needs.md|--pane` refuses each pane|what session.sh refuses
plugins/herdr-graph-engineering/references/prepared-terminals.md|refused. `add` is the only way|what is refused
plugins/herdr-graph-engineering/scripts/src/userpane.sh|hx pane split --pane "$1" --direction down|the one way: terminal.sh and setup.sh
plugins/herdr-graph-engineering/scripts/src/userpane.sh|hx pane split --pane "$at"|a side pane
plugins/herdr-graph-engineering/scripts/terminal.sh|exec --id|the one way
plugins/herdr-graph-engineering/scripts/setup.sh|run --id $id|the one way
plugins/herdr-graph-engineering/scripts/gate.sh|--exec --repo|the tab of a gate
plugins/herdr-graph-engineering/scripts/gate.sh|herdr pane run failed|the tab of a gate
plugins/herdr-graph-engineering/scripts/src/agentcmd.sh|hx pane run "$1" "alias $schema=$run|the pane of an agent: its command, right before its start
LIST
# o_scan ROOT: each line that shows a way to a pane: file, number, text. A comment of a script is no way
o_scan() {
    (cd "$1" && find AGENTS.md README.md install-skills.sh .github plugins \
        -type d \( -name node_modules -o -name dist -o -name tests -o -name test \) -prune -o \
        -type f \( -name '*.md' -o -name '*.sh' -o -name '*.js' -o -name '*.ts' -o -name '*.tsx' -o -name '*.json' -o -name '*.yaml' -o -name '*.yml' -o -name '*.toml' -o -name '*.awk' -o -name '*.html' \) \
        -exec grep -nHE -- "$O_WAY" {} + 2>/dev/null) |
        grep -vE '^[^:]+\.(sh|awk|yaml|yml|toml):[0-9]+: *#' | grep -vE '^[^:]+\.(ts|tsx|js):[0-9]+: *(//|\*|/\*)'
}
# o_new: the lines of stdin that the list does not explain
o_new() {
    awk 'NR == FNR { split($0, p, "|"); n++; file[n] = p[1]; words[n] = p[2]; next }
        { f = $0; sub(/:.*/, "", f); for (i = 1; i <= n; i++) if (file[i] == f && index($0, words[i])) next; print substr($0, 1, 200) }' "$O_TMP/known" -
}

echo "== one way: no script and no text of the plugins shows a second way to a pane of the user =="
if [ ! -f "$O_ROOT/AGENTS.md" ]; then
    echo "SKIP: this copy is not in its repository"
else
    o_scan "$O_ROOT" >"$O_TMP/hits"
    check_eq "each place is the one way, or a different case that the list explains" "" "$(o_new <"$O_TMP/hits")"
    # a line of the list that explains nothing any more could hide a later second way
    check_eq "the list has no old line" "" "$(while IFS='|' read -r f w _; do grep -F -- "$f:" "$O_TMP/hits" | grep -qF -- "$w" || echo "$f: $w"; done <"$O_TMP/known")"
fi

echo "== one way: the search finds a second way =="
mkdir -p "$O_TMP/r/plugins/x/skills/y" "$O_TMP/r/plugins/x/scripts"
o_finds() { # name, file, text
    printf '%s\n' "$3" >"$O_TMP/r/plugins/x/$2"
    check "$1" "plugins/x/$2:1:" "$(o_scan "$O_TMP/r" | o_new)"
    rm -f "${O_TMP:?}/r/plugins/x/$2"
}
o_finds "a text with the command" skills/y/SKILL.md 'Split the chat: `herdr pane split --current --direction down`'
o_finds "a text in words" skills/y/SKILL.md "Then open a pane below the chat and let the user type YES"
o_finds "an item with a pane" skills/y/SKILL.md 'session.sh add --list needs --title "Say YES" --pane w1:p2'
o_finds "a script that types a command" scripts/a.sh 'herdr pane run "$P" ./release.sh'
o_finds "a script that splits" scripts/a.sh '  hx pane split --pane "$1" --direction down'
o_finds "a program in TypeScript" scripts/a.ts "await herdr(['pane', 'split', '--current']);"
printf '# herdr pane run only queues text\necho ok\n' >"$O_TMP/r/plugins/x/scripts/a.sh"
check_eq "a comment is no way" "" "$(o_scan "$O_TMP/r" | o_new)"

rm -rf "${O_TMP:?}"
