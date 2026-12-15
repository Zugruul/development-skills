#!/usr/bin/env bash
# src/files.sh -- sourced by src/result.sh and the scripts one level up; not run by itself.
# The files a question is about (references/file-refs.md): one format everywhere,
#     LABEL | PATH      or      PATH
# (the first " | " ends the label; a path that holds " | " needs a label), kept as JSON
#     {path, kind: file|folder|blocked, label?}
# kind blocked: a file that could run something, never opened; its folder is offered.
# The paths come from agents: they are data. Each goes to a program as one argument, never through a
# shell, only when it exists, and never to a program that could run it.

FILES_MAX=40    # the most references of one question
# shellcheck disable=SC2034  # open-files.sh reads it
FILES_SHOW=4    # open-files.sh show opens this many by itself; more are offered (panel: FILES_FEW)
# shellcheck disable=SC2034  # open-files.sh reads it
FILES_ALL=12    # the most files one [open all], or show --yes, opens (panel: FILES_ALL)

# file_system: linux, macos, wsl or windows (Git Bash, MSYS, Cygwin). HERDR_GRAPH_SYSTEM overrides it.
file_system() {
    case "${HERDR_GRAPH_SYSTEM:-}" in linux | macos | wsl | windows) printf '%s\n' "$HERDR_GRAPH_SYSTEM"; return 0 ;; esac
    case "$(uname -s 2>/dev/null)" in
        Darwin) echo macos ;;
        MINGW* | MSYS* | CYGWIN*) echo windows ;;
        *) if [ -n "${WSL_DISTRO_NAME:-}" ] || grep -qi microsoft /proc/version 2>/dev/null; then echo wsl; else echo linux; fi ;;
    esac
}

# file_real PATH: the path with every link of its last part followed and its folder resolved, so a
# link's name never hides what it points to. Nothing when its folder is gone.
file_real() {
    local p="$1" n=0 l d
    while [ -L "$p" ] && [ "$n" -lt 40 ]; do
        l="$(readlink "$p")" || return 1
        case "$l" in /*) p="$l" ;; *) p="${p%/*}/$l" ;; esac
        n=$((n + 1))
    done
    if [ -d "$p" ]; then (cd -P "$p" 2>/dev/null && pwd -P); return; fi
    d="$(cd -P "${p%/*}/" 2>/dev/null && pwd -P)" || return 1
    printf '%s/%s\n' "${d%/}" "${p##*/}"
}

# file_class PATH: how the path may be opened, one word and, for blocked and none, why:
#   folder          the file manager
#   view            the default viewer (images, PDF, HTML, audio, video, office documents without macros)
#   text            the text editor: any other file that holds text
#   blocked WHY     it could run something, or nothing says what it is: never opened
#   none WHY        not there, or no regular file
file_class() {
    local p ext base head
    [ -e "$1" ] || { echo "none no such file or folder"; return 0; }
    p="$(file_real "$1")" && [ -n "$p" ] || { echo "none its folder cannot be read"; return 0; }
    base="${p##*/}" ext=""
    case "$base" in *.*) ext="$(printf '%s' "${base##*.}" | LC_ALL=C tr '[:upper:]' '[:lower:]')" ;; esac
    # what a system runs, or treats as an application or an installer, whatever it holds
    case "$ext" in
        app | action | workflow | bundle | pkg | mpkg | dmg | prefpane | scptd | scpt | applescript | command | tool | terminal | inetloc | fileloc | webloc | \
        desktop | appimage | run | deb | rpm | flatpakref | snap | sh | bash | zsh | fish | ksh | csh | tcsh | \
        exe | com | bat | cmd | msi | msp | msix | appx | scr | pif | cpl | dll | sys | hta | vbs | vbe | jse | ws | wsf | wsh | wsc | sct | \
        ps1 | ps1xml | psm1 | psd1 | lnk | url | reg | inf | scf | msc | gadget | application | appref-ms | settingcontent-ms | library-ms | search-ms | chm | hlp | \
        jar | jnlp | docm | dotm | xlsm | xltm | xlam | pptm | potm | ppam | ppsm | sldm | iso | img | vhd | vhdx)
            echo "blocked a .$ext can run something"; return 0 ;;
    esac
    if [ -d "$p" ]; then
        # a folder that macOS loads or runs as code; a file of such a name is judged by what it holds
        case "$ext" in
            saver | kext | dext | systemextension | plugin | framework | component | appex | xpc | qlgenerator | mdimporter | osax | wdgt | service | colorpicker | vst | vst3)
                echo "blocked a .$ext folder holds a program" ;;
            *) echo folder ;;
        esac
        return 0
    fi
    [ -f "$p" ] || { echo "none not a regular file"; return 0; }
    [ -r "$p" ] || { echo "none it cannot be read"; return 0; }
    # a program or a script under another name
    head="$(LC_ALL=C od -An -tx1 -N4 <"$p" 2>/dev/null | LC_ALL=C tr -d ' \n')"
    case "$head" in
        2321*) echo "blocked it is a script"; return 0 ;;
        4d5a* | 7f454c46 | cafebabe | feedface | feedfacf | cefaedfe | cffaedfe) echo "blocked it is a program"; return 0 ;;
    esac
    case "$ext" in
        png | jpg | jpeg | gif | webp | bmp | tif | tiff | ico | avif | heic | heif | svg | pdf | html | htm | \
        mp4 | m4v | mov | webm | mkv | mp3 | m4a | wav | ogg | flac | docx | xlsx | pptx | odt | ods | odp)
            echo view; return 0 ;;
    esac
    # an executable bit says it is a program; a Windows drive in WSL sets it on every file
    if [ -x "$p" ]; then
        case "$(file_system):$p" in wsl:/mnt/[a-z]/* | windows:*) ;; *) echo "blocked it is executable"; return 0 ;; esac
    fi
    if [ ! -s "$p" ] || LC_ALL=C grep -Iq . "$p" 2>/dev/null; then echo text; else echo "blocked its type is not known"; fi
}

# file_ref VALUE [CWD]: the JSON of one reference; a relative path is joined to CWD (default: here).
# 0 ok; 2 not a path (the reason on stderr, no JSON); 3 nothing is there (said on stderr, the JSON all
# the same: a question is never lost for a file that is gone)
file_ref() {
    local v="$1" label="" path kind rc=0 strip=' '
    if [[ "$v" == *" | "* ]]; then label="${v%%" | "*}" path="${v#*" | "}"; else path="$v"; fi
    while [ "${path#"$strip"}" != "$path" ]; do path="${path#"$strip"}"; done
    while [ "${path%"$strip"}" != "$path" ]; do path="${path%"$strip"}"; done
    # shellcheck disable=SC2088  # the user's home, written as ~/
    case "$path" in
        '') printf 'NOT A PATH: the path is empty\n' >&2; return 2 ;;
        *[[:cntrl:]]*) printf 'NOT A PATH: it holds a control character\n' >&2; return 2 ;;
        '<'*) printf 'NOT A PATH: %s\n' "$path" >&2; return 2 ;;
        "~/"*) path="$HOME/${path#"~/"}" ;;
    esac
    [[ ! "$path" =~ ^[A-Za-z][A-Za-z0-9+.-]+: ]] || { printf 'NOT A PATH: %s is a URL; give the path of a file or a folder\n' "$path" >&2; return 2; }
    [ "${#path}" -le 1024 ] || { printf 'NOT A PATH: longer than 1024 characters\n' >&2; return 2; }
    case "$path" in /* | [A-Za-z]:[/\\]*) ;; *) path="${2:-$(pwd)}/${path#./}" ;; esac
    [ "$path" = / ] || path="${path%/}"
    kind='file'
    case "$(file_class "$path")" in
        folder) kind=folder ;;
        blocked*) kind=blocked ;;
        none*) [ -e "$path" ] || { printf 'NO SUCH FILE: %s\n' "$path" >&2; rc=3; } ;;
    esac
    # the label: no control or direction character, no bracket (it stands in a button), 24 characters
    jq -cn --arg p "$path" --arg k "$kind" --arg l "$label" '
        ($l | gsub("[\\p{Cc}\\p{Cf}\\[\\]]"; "") | gsub("\\s+"; " ") | sub("^ "; "") | .[0:24] | sub(" $"; "")) as $l
        | {path: $p, kind: $k} + (if $l != "" then {label: $l} else {} end)'
    return "$rc"
}

# file_marks TEXT WRAPPED: the FILE: lines of an agent's text (src/result.sh file_lines), [{at: its line,
# n: the lines under it that belong to its path, file: the reference or null}]. WRAPPED true: a screen, where
# the terminal may have cut a path. The first reading that exists wins, the longest first; else the line with
# what can only be the rest of its path. A line that is no absolute path, or looks like a secret, has no file.
# The last FILES_MAX lines count: those of the newest turn. Prints a JSON list, never fails.
file_marks() {
    local lines k one text n ref out='[]'
    case "$1" in *FILE:*) ;; *) printf '[]\n'; return 0 ;; esac
    lines="$(printf '%s' "$1" | jq -Rsc --argjson w "$2" "$CLAIM_JQ$ASK_JQ"'split("\n") | file_lines($w)' 2>/dev/null)" || lines='[]'
    while IFS= read -r k; do
        [ -n "$k" ] || continue
        ref="" n=""
        while IFS=$'\t' read -r one text; do
            file_absolute "$text" || continue
            if ref="$(file_ref "$text" 2>/dev/null)"; then n="$one"; break; fi
            ref=""
        done < <(jq -r '.raw[] | "\(.n)\t\(.text)"' <<<"$k")
        if [ -z "$n" ]; then
            n="$(jq -r .miss <<<"$k")"
            text="$(jq -r '.miss as $n | first(.raw[] | select(.n == $n) | .text)' <<<"$k")"
            ! file_absolute "$text" || ref="$(file_ref "$text" 2>/dev/null)"
        fi
        out="$(jq -c --argjson at "$(jq .at <<<"$k")" --argjson n "$n" --argjson f "${ref:-null}" '. + [{at: $at, n: $n, file: $f}]' <<<"$out")"
    done < <(jq -c --argjson m "$FILES_MAX" '.[-$m:][]' <<<"$lines")
    # lines before the last FILES_MAX are still no words of the ask
    jq -cn --argjson l "$lines" --argjson o "$out" --argjson m "$FILES_MAX" '[$l[:-$m][]? | {at, n: 0, file: null}] + $o'
}

# file_absolute VALUE: the value of a FILE: line holds an absolute path, and nothing secret
file_absolute() {
    # shellcheck disable=SC2088  # the text ~/ as the agent wrote it
    case "${1#*" | "}" in /* | "~/"* | [A-Za-z]:[/\\]*) ;; *) return 1 ;; esac
    ! declare -F looks_secret >/dev/null || ! looks_secret "$1"
}
