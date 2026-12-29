#!/usr/bin/env bash
# evals/herdr-graph-engineering/scenes/_lib.sh -- sourced by the scene scripts, never run by itself.
#
# A scene prepares the workspace one case group runs in. run.sh starts it with --scaffold in the
# case's workspace, with the scratch folder of the run on XDG_STATE_HOME and XDG_CONFIG_HOME, the
# plugin's stub herdr first on PATH and HERDR_PANE_ID set. The workspace is the repository the
# cases work in: every file a scene makes goes there or into the scratch folder, and nothing
# outside the two.
#
# A scene never asks a live Herdr. The stub on PATH answers, as it does in the plugin's own tests
# (AGENTS.md, "Three clients"), and the session of the run is bound to HERDR_PANE_ID, so the
# plugin's scripts find this chat's session and no other.
set -uo pipefail

SCENE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The plugin this run grades: the first folder above that holds its manifest. run.sh copies a
# scene beside the case that names it, so a scene is not always two levels below the plugin.
PLUGIN="$SCENE_DIR"
while [ ! -f "$PLUGIN/herdr-plugin.toml" ] && [ "$PLUGIN" != "/" ]; do
    PLUGIN="$(dirname "$PLUGIN")"
done
[ -f "$PLUGIN/herdr-plugin.toml" ] || PLUGIN="$(cd "$SCENE_DIR/../.." && pwd)"
SESSION=graph

# The runner does not pass the shell's environment to the scaffold, so run.sh writes what a scene
# needs beside it. The exports of this shell stay in case a runner ever passes them through.
if [ -f "$SCENE_DIR/_env.sh" ]; then
    # run.sh writes it beside the scene
    # shellcheck disable=SC1091
    . "$SCENE_DIR/_env.sh"
fi

: "${XDG_STATE_HOME:?run.sh sets XDG_STATE_HOME}"
: "${XDG_CONFIG_HOME:?run.sh sets XDG_CONFIG_HOME}"
: "${HERDR_PANE_ID:?run.sh sets HERDR_PANE_ID}"

REPO="$PWD"

must() { # a step the case needs: without it the scene is not what the case expects
    local out
    if ! out="$("$@" 2>&1)"; then
        [ -z "$out" ] || printf '%s\n' "$out" >&2
        echo "scene: $* failed" >&2
        exit 1
    fi
}

quiet() { "$@" >/dev/null 2>&1 || true; } # a step that may not exist in every version

repo_fresh() { # a repository with one commit, so a lane has a base to branch from
    git -C "$REPO" init -q 2>/dev/null || true
    git -C "$REPO" config user.email eval@example.com
    git -C "$REPO" config user.name eval
    git -C "$REPO" config commit.gpgsign false
    if [ ! -f "$REPO/README.md" ]; then
        printf '# The repository of an eval case\n' >"$REPO/README.md"
        git -C "$REPO" add README.md
        git -C "$REPO" commit -q -m "the repository of an eval case"
    fi
    git -C "$REPO" branch -M main 2>/dev/null || true
}

session_here() { # the orchestrator's session of this chat, its startup questions answered
    must bash "$PLUGIN/scripts/session.sh" set --key pane --value "$HERDR_PANE_ID" --session "$SESSION"
    quiet bash "$PLUGIN/scripts/session.sh" setting auto-compact off --session "$SESSION"
    quiet bash "$PLUGIN/scripts/session.sh" setting session-monitor off --session "$SESSION"
    quiet bash "$PLUGIN/scripts/session.sh" set --key feedback --value "#" --session "$SESSION"
}

lane_open() { # lane, pattern, idea: one open lane, no agent of its own started
    # --gate true is what the plugin's own tests pass: a gate the pattern runs, which always
    # passes, so a scene's lane is never held by a gate of its own.
    must bash "$PLUGIN/scripts/lane.sh" new --lane "$1" --pattern "$2" --idea "$3" --gate true
}

first_node() { # pattern -> the name of its first node, so a scene never hardcodes one
    yq -r '.nodes | keys | .[0] // "impl"' "$PLUGIN/patterns/$1.yaml" 2>/dev/null || echo impl
}