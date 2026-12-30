#!/usr/bin/env bash
# src/layouts.sh -- sourced by agents-sidebar-layout.sh; not run by itself.
# The layouts of Herdr's agents list: the one table. A new layout is one new line here:
#   name | rows of [ui.sidebar.agents] (JSON on one line, which is TOML too) | one sentence for the user
# The question, the status, the checks and the previews read it. A preview is drawn from the rows, with
# the tokens state_icon, machine, workspace, tab, agent, $task_step (the type) and $task_cli.
# "default" is no text in the file: its rows are those of Herdr itself, for its preview.
layouts_table() {
    cat <<'TABLE'
default|[["state_icon","machine","workspace","tab"],["agent"]]|Herdr's own two lines: the space and the tab, then the agent's name.
type|[["state_icon","machine","workspace","$task_step"]]|One line: the space and what the agent does, the orchestrator first.
type-cli|[["state_icon","machine","workspace","$task_step","$task_cli"]]|One line: the space, what the agent does and the program it runs, the orchestrator first.
TABLE
}
layout_names() { layouts_table | cut -d'|' -f1; }
layout_field() { layouts_table | awk -F'|' -v n="$1" -v f="$2" '$1 == n { print $f }'; } # NAME 2 (rows) | 3 (sentence)
