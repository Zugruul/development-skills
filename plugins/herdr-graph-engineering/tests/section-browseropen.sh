#!/usr/bin/env bash
# section-browseropen.sh -- sourced by run-tests.sh; do not run standalone.
# The browser command of a page (src/browser.sh, browser-cmd.sh): per system, a local file goes to the web
# browser as a file URL, never as a bare path to the program of its file type (an editor). Stub programs
# only, and a PATH of the stubs and a few core tools: browser-cmd.sh prints the command and runs nothing.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

B_TMP="$(mktemp -d)"; B_BIN="$B_TMP/bin"; B_CORE="$B_TMP/core"
mkdir -p "$B_BIN/win" "$B_CORE" "$B_TMP/a b"
B_PAGE="$B_TMP/a b/plan.html"; printf '<p>plan</p>\n' >"$B_PAGE"
for t in bash sed tr head dirname cat; do ln -s "$(command -v "$t")" "$B_CORE/$t"; done
for b in gtk-launch x-www-browser xdg-open open wslview explorer.exe code win/b.exe; do printf '#!/bin/sh\nexit 0\n' >"$B_BIN/$b"; done
printf '#!/bin/sh\necho test-browser.desktop\n' >"$B_BIN/xdg-settings"
# shellcheck disable=SC2016  # the stubs' own variables
{
    # wslpath -w: the Windows path of a WSL file; -u: the WSL path of the browser of the association
    printf '#!/usr/bin/env bash\nif [ "$1" = -w ]; then p="${2//\\//\\\\}"; printf "%%s\\n" "\\\\\\\\wsl.localhost\\\\Test$p"; else echo "%s/win/b.exe"; fi\n' "$B_BIN" >"$B_BIN/wslpath"
    printf '#!/usr/bin/env bash\nif [ "$1" = -w ]; then p="${2//\\//\\\\}"; printf "%%s\\n" "C:$p"; else echo "%s/win/b.exe"; fi\n' "$B_BIN" >"$B_BIN/cygpath"
    # reg.exe: the https association names TestHTML, whose open command is b.exe; none when noreg exists
    printf '#!/usr/bin/env bash\n[ ! -e "%s/noreg" ] || exit 1\ncase "$2" in\n  *UserChoice) printf "    ProgId    REG_SZ    TestHTML\\r\\n" ;;\n  *TestHTML*) printf "    (Default)    REG_SZ    \\"C:\\\\Program Files\\\\B\\\\b.exe\\" --single-argument %%%%1\\r\\n" ;;\n  *) exit 1 ;;\nesac\n' "$B_TMP" >"$B_BIN/reg.exe"
}
chmod +x "$B_BIN"/* "$B_BIN/win/b.exe"
# bc SYSTEM [VAR=value...] TARGET: the command browser-cmd.sh prints, with only the stubs on PATH
bc() {
    local sys="$1"; shift
    local vars=()
    while [[ "${1:-}" =~ ^[A-Z_]+= ]]; do vars+=("$1"); shift; done
    env -u HERDR_GRAPH_BROWSER PATH="$B_BIN:$B_CORE" HERDR_GRAPH_SYSTEM="$sys" EDITOR=code VISUAL=code ${vars[@]+"${vars[@]}"} \
        "$B_CORE/bash" "$PLUGIN/scripts/browser-cmd.sh" "$@" 2>&1
}
B_URL="file://${B_TMP// /%20}/a%20b/plan.html"
B_WSL="file://wsl.localhost/Test${B_TMP// /%20}/a%20b/plan.html"
B_WIN="file:///C:${B_TMP// /%20}/a%20b/plan.html"

echo "== browser: a page opens in the web browser, as a URL, never in an editor =="
check_eq "linux: the default web browser (xdg-settings), with the file URL" "gtk-launch
test-browser.desktop
$B_URL" "$(bc linux "$B_PAGE")"
rm -f "$B_BIN/gtk-launch"
check_eq "linux: else the x-www-browser alternative" "x-www-browser
$B_URL" "$(bc linux "$B_PAGE")"
rm -f "$B_BIN/x-www-browser"
check_eq "linux: else xdg-open, still with the URL" "xdg-open
$B_URL" "$(bc linux "$B_PAGE")"
rm -f "$B_BIN/xdg-open"
check "linux: no browser says so" "no browser found" "$(bc linux "$B_PAGE")"
check_absent "and never falls back to EDITOR or VISUAL" "code" "$(bc linux "$B_PAGE")"
check_eq "macos: open, with the file URL" "open
$B_URL" "$(bc macos "$B_PAGE")"
check_eq "wsl: the program of the Windows https association, with the URL of the Windows path" "$B_BIN/win/b.exe
$B_WSL" "$(bc wsl "$B_PAGE")"
check_eq "windows: the same association, with the URL of the Windows path" "$B_BIN/win/b.exe
$B_WIN" "$(bc windows "$B_PAGE")"
touch "$B_TMP/noreg"
check_eq "wsl: no association: wslview, with the URL" "wslview
$B_WSL" "$(bc wsl "$B_PAGE")"
check_eq "windows: no association: explorer.exe, with the URL" "$B_BIN/explorer.exe
$B_WIN" "$(bc windows "$B_PAGE")"
check_eq "HERDR_GRAPH_BROWSER wins, its words split" "firefox
--new-window
$B_URL" "$(bc linux HERDR_GRAPH_BROWSER='firefox --new-window' "$B_PAGE")"
check_eq "on WSL a Windows browser of HERDR_GRAPH_BROWSER gets the Windows URL" "b.exe
$B_WSL" "$(bc wsl HERDR_GRAPH_BROWSER=b.exe "$B_PAGE")"
check_eq "a web URL goes as it is" "open
https://example.com/a?b=1&c=2" "$(bc macos 'https://example.com/a?b=1&c=2')"

echo "== browser: the scripts' opener passes the URL =="
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >"%s/opened"\n' "$B_TMP" >"$B_BIN/rec"; chmod +x "$B_BIN/rec"
(HERDR_GRAPH_SYSTEM=linux HERDR_GRAPH_BROWSER="$B_BIN/rec" bash -c '. "$1/scripts/src/common.sh"; open_in_browser "$2"' _ "$PLUGIN" "$B_PAGE")
bash "$PLUGIN/scripts/wait.sh" --timeout 10 --file "$B_TMP/opened" >/dev/null 2>&1
check_eq "open_in_browser: HERDR_GRAPH_BROWSER gets the file URL, not the path" "$B_URL" "$(cat "$B_TMP/opened" 2>/dev/null)"
rm -rf "${B_TMP:?}"
