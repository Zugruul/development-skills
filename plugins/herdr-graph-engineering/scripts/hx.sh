#!/usr/bin/env bash
# hx.sh ARGS... -- the command form of hx (src/herdr.sh) for the Ink panel, which is not bash: the
# panel runs every Herdr call as "bash hx.sh agent focus A" or "bash hx.sh agent prompt A TEXT",
# never herdr itself. It checks the storage epoch at the moment of the call (epoch_guard: a later
# epoch exits 9 with PLUGIN TOO OLD and runs nothing), so a panel that was open before the epoch
# changed acts on nothing. Then hx picks the one endpoint (HERDR_GRAPH_SOCKET, else the pane's
# socket) and runs herdr. The output, the error output and the exit code are herdr's own.
# bash 3.2 (macOS), Linux and WSL.
set -u
# shellcheck source-path=SCRIPTDIR source=src/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/src/common.sh"
epoch_guard
[ $# -gt 0 ] || usage "hx.sh HERDR-ARGS..."
hx "$@"
