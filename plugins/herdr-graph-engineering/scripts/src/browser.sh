#!/usr/bin/env bash
# src/browser.sh -- sourced by src/common.sh and browser-cmd.sh; not run by itself.
# browser_command TARGET: the command that opens TARGET (a URL, or a local file such as an HTML plan) in
# the user's web browser, one argument per line on stdout. 1, and why on stderr, when there is none.
# A local file goes as a file URL, never as a bare path: a path opens in the program of its file type,
# which can be a code editor; a URL goes to the browser.
#   HERDR_GRAPH_BROWSER   the user's browser command (words split): it wins. On WSL a *.exe program, and
#                         on Windows any program, gets the file URL of the Windows path.
#   linux    gtk-launch with the desktop file of xdg-settings get default-web-browser, else x-www-browser,
#            else xdg-open; never $EDITOR or $VISUAL
#   macos    open
#   wsl      the program of the Windows https URL association (reg.exe), with the file URL of the
#            Windows path (wslpath -w); else wslview, else explorer.exe
#   windows  the same association (cygpath), else explorer.exe
# shellcheck source-path=SCRIPTDIR source=files.sh
[ "$(type -t file_system)" = function ] || . "${BASH_SOURCE[0]%/*}/files.sh"

# browser_url PATH: the file URL of an absolute path, a Windows one (C:\x, \\host\share\x) included
browser_url() {
    local LC_ALL=C p="$1" out="" c i
    case "$p" in
        \\\\*) p="${p#\\\\}"; p="${p//\\//}" ;;
        [A-Za-z]:*) p="/${p//\\//}" ;;
    esac
    for ((i = 0; i < ${#p}; i++)); do
        c="${p:i:1}"
        case "$c" in [-A-Za-z0-9/._~:\$]) out+="$c" ;; *) out+="$(printf '%%%02X' "'$c")" ;; esac
    done
    printf 'file://%s\n' "$out"
}

# browser_win_tool NAME: a Windows program by name, also when WSL does not add the Windows folders to PATH
browser_win_tool() {
    local d
    command -v "$1" 2>/dev/null && return 0
    for d in /mnt/c/Windows/System32 /mnt/c/Windows /c/Windows/System32 /c/Windows; do
        [ ! -x "$d/$1" ] || { printf '%s\n' "$d/$1"; return 0; }
    done
    return 1
}

# browser_windows_handler: the Windows path of the program of the https URL association, or 1
browser_windows_handler() {
    local reg prog cmd
    reg="$(browser_win_tool reg.exe)" || return 1
    prog="$(MSYS_NO_PATHCONV=1 "$reg" query 'HKCU\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice' /v ProgId 2>/dev/null |
        tr -d '\r' | sed -n 's/.*REG_SZ[[:space:]]*//p' | head -1)"
    [ -n "$prog" ] || return 1
    cmd="$(MSYS_NO_PATHCONV=1 "$reg" query "HKCR\\$prog\\shell\\open\\command" /ve 2>/dev/null |
        tr -d '\r' | sed -n 's/.*REG_SZ[[:space:]]*//p' | head -1)"
    case "$cmd" in \"*) cmd="${cmd#\"}"; cmd="${cmd%%\"*}" ;; *) cmd="${cmd%% *}" ;; esac
    [ -n "$cmd" ] && printf '%s\n' "$cmd"
}

browser_command() {
    local t="$1" sys url="" winurl="" exe desktop w
    local -a user
    sys="$(file_system)"
    case "$t" in *$'\n'*) echo "a target with a line break" >&2; return 1 ;; esac
    # a URL as it is; a Windows path (C:\x) is no URL
    case "$t" in [A-Za-z]:[/\\]*) ;; *) [[ ! "$t" =~ ^[A-Za-z][A-Za-z0-9+.-]*: ]] || { url="$t"; winurl="$t"; } ;; esac
    if [ -z "$url" ]; then
        case "$t" in /* | [A-Za-z]:[/\\]* | \\\\*) ;; *) t="$PWD/$t" ;; esac
        url="$(browser_url "$t")"
        case "$sys" in
            wsl) w="$(wslpath -w "$t" 2>/dev/null)" ;;
            windows) w="$(cygpath -w "$t" 2>/dev/null)" ;;
            *) w="" ;;
        esac
        [ -z "$w" ] || winurl="$(browser_url "$w")"
    fi
    if [ -n "${HERDR_GRAPH_BROWSER:-}" ]; then
        read -r -a user <<<"$HERDR_GRAPH_BROWSER"
        printf '%s\n' ${user[@]+"${user[@]}"}
        case "$sys:${user[0]}" in wsl:*.exe | windows:*) printf '%s\n' "${winurl:-$url}" ;; *) printf '%s\n' "$url" ;; esac
        return 0
    fi
    case "$sys" in
        macos) printf '%s\n' open "$url" ;;
        linux)
            desktop="$(xdg-settings get default-web-browser 2>/dev/null | tr -d '\r')"
            if [ -n "$desktop" ] && command -v gtk-launch >/dev/null 2>&1; then printf '%s\n' gtk-launch "$desktop" "$url"
            elif command -v x-www-browser >/dev/null 2>&1; then printf '%s\n' x-www-browser "$url"
            elif command -v xdg-open >/dev/null 2>&1; then printf '%s\n' xdg-open "$url"
            else echo "no browser found (xdg-settings, x-www-browser, xdg-open); set HERDR_GRAPH_BROWSER" >&2; return 1; fi ;;
        wsl | windows)
            [ -n "$winurl" ] || { echo "no Windows path for $t" >&2; return 1; }
            if w="$(browser_windows_handler)"; then
                if [ "$sys" = wsl ]; then exe="$(wslpath -u "$w" 2>/dev/null)"; else exe="$(cygpath -u "$w" 2>/dev/null)"; fi
                [ -z "$exe" ] || [ ! -e "$exe" ] || { printf '%s\n' "$exe" "$winurl"; return 0; }
            fi
            if [ "$sys" = wsl ] && command -v wslview >/dev/null 2>&1; then printf '%s\n' wslview "$winurl"
            elif exe="$(browser_win_tool explorer.exe)"; then printf '%s\n' "$exe" "$winurl"
            else echo "no browser found (the Windows https association, wslview, explorer.exe); set HERDR_GRAPH_BROWSER" >&2; return 1; fi ;;
    esac
}
