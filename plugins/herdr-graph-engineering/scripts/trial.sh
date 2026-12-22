#!/usr/bin/env bash
# trial.sh -- runs a program for a trial (a measurement, a capture, a check by hand) that can open
# nothing on the user's screen and does not change the clipboard. For the graph panel, and for any program that can open a browser.
# Usage: trial.sh DIR COMMAND [ARG...]
#   DIR       a folder of the trial (T="$(mktemp -d)"); DIR/opened gets one line for each call of an opener
#   COMMAND   for example: node panel/dist/panel.mjs --view-dir DIR/view --width 120 --height 40
# The stub openers come first in PATH and are the openers of the scripts and of the panel. The state folder
# is DIR/state, and the command gets no pane and no socket of the user's Herdr. For a Herdr session of
# your own, put its variables in the command: trial.sh DIR env HERDR_SOCKET_PATH=... COMMAND.
# The engine's scripts act only on a repository in the temp folder or in DIR (trial_repos, src/common.sh),
# so a trial started in a real checkout never ticks its lanes.
# A program that starts a browser by its full path is not covered: give it no real links.
# The exit code is the command's own; 2 usage.
set -u
[ $# -ge 2 ] || { printf 'usage: trial.sh DIR COMMAND [ARG...]\n' >&2; exit 2; }
mkdir -p "$1/bin" "$1/state" || exit 2
t="$(cd "$1" && pwd)"
shift
for o in xdg-open wslview open explorer.exe cmd.exe rundll32.exe notepad.exe sensible-browser x-www-browser; do
    # shellcheck disable=SC2016  # the stub's own variables
    printf '#!/bin/sh\nprintf "%%s\\n" "${0##*/} $*" >>"${0%%/bin/*}/opened"\n' >"$t/bin/$o"
    chmod +x "$t/bin/$o"
done
# the clipboard programs (a copy in the panel): the text goes to DIR/clipboard, never to the user's clipboard
for o in clip.exe pbcopy wl-copy xclip; do
    # shellcheck disable=SC2016  # the stub's own variables
    printf '#!/bin/sh\ncat >"${0%%/bin/*}/clipboard"\n' >"$t/bin/$o"
    chmod +x "$t/bin/$o"
done
s="$t/bin/xdg-open"
exec env -u HERDR_ENV -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_SESSION -u HERDR_GRAPH_SOCKET \
    -u HERDR_GRAPH_PANEL_PID -u HERDR_PLUGIN_ENTRYPOINT_ID HERDR_SOCKET_PATH="$t/no-herdr.sock" XDG_STATE_HOME="$t/state" \
    HERDR_GRAPH_TEST_RUN="$t" BROWSER="$s" GRAPH_BROWSER="$s" HERDR_GRAPH_OPEN_CMD="$s" HERDR_GRAPH_OPENER="$s" \
    PATH="$t/bin:$PATH" "$@"
