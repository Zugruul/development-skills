#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# browser-cmd.sh -- prints the command that opens a page in the user's web browser, one argument per
# line (src/browser.sh browser_command); it opens nothing. The panel runs it for an HTML file: a bare
# path would open in the program of its file type, which can be a code editor.
# Usage: browser-cmd.sh TARGET     TARGET: a URL, or a local file (it goes as a file URL)
# Exit codes: 0 printed, 1 no browser found (why on stderr), 2 usage.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/browser.sh
. "$HERE/src/browser.sh"
[ "$#" -eq 1 ] && [ -n "$1" ] || { echo "usage: browser-cmd.sh TARGET" >&2; exit 2; }
browser_command "$1"
