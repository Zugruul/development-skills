#!/usr/bin/env bash
# src/herdr.sh -- sourced by the scripts one level up; not run by itself.
# Runs the herdr CLI and reads its JSON with jq. Helpers set variables instead
# of printing, so a failure can stop the calling script:
#   herdr_call ARGS...   -> HC_RC (exit code), HC_OUT (text), HC_JSON (1 when a JSON object)
#   agents_load          -> AGENTS_JSON (array of live agents)
#   agent_get TARGET     -> AGENT_JSON; returns 1 when the target hosts no agent
#   screen TARGET SOURCE LINES -> SCREEN_TEXT
#   herdr_bin            -> HERDR_BIN_FOUND (the binary, found once per process)
# Works with bash 3.2 (macOS), Linux, WSL and Git Bash on Windows. Needs jq.
# The variables are read by the scripts that source this file.
# shellcheck disable=SC2034

# shellcheck source-path=SCRIPTDIR source=testguard.sh
. "${BASH_SOURCE[0]%/*}/testguard.sh"
INTERVAL="${HERDR_CTL_INTERVAL:-2}"
HC_RC=0
HC_OUT=""
HC_JSON=0
AGENTS_JSON="[]"
AGENT_JSON="{}"
SCREEN_TEXT=""

die() { # message [exit code]
    printf '%s\n' "$1" >&2
    exit "${2:-1}"
}

usage() { # usage line
    printf 'usage: %s\n' "$1" >&2
    exit 2
}

need_value() { # flag, number of arguments left
    [ "$2" -ge 2 ] || die "$1 needs a value" 2
}

# herdr_bin -> HERDR_BIN_FOUND: the herdr binary, found once per process (the one place that looks
# for it; returns 1 with HERDR_BIN_ERROR when there is none). Order:
#   1. HERDR_BIN        set by the user; when it is not an executable file, stop (no other herdr)
#   2. PATH             herdr, then herdr.exe (Windows, Git Bash)
#   3. HERDR_BIN_PATH   the binary Herdr passes to its panes and plugin commands: the server's own,
#                       so it comes before the install folders, which may hold another version
#   4. install folders  ~/.local/bin; on Windows %LOCALAPPDATA%\Programs\Herdr\bin (the TUI
#                       installer's stable alias), then the newest release folder under
#                       %USERPROFILE%\.herdr\packages\standalone\releases
# A Windows path (C:\x) in these variables is converted with cygpath, else wslpath, else to /c/x.
HERDR_BIN_FOUND=""
HERDR_BIN_ERROR=""

herdr_posix_path() { # path: a Windows path in the form this shell opens; any other path unchanged
    local p="${1%$'\r'}" d
    case "$p" in
        [A-Za-z]:[\\/]*) ;;
        *) printf '%s\n' "$p"; return 0 ;;
    esac
    if command -v cygpath >/dev/null 2>&1 && cygpath -u "$p" 2>/dev/null; then return 0; fi
    if command -v wslpath >/dev/null 2>&1 && wslpath -u "$p" 2>/dev/null; then return 0; fi
    d="$(printf '%s' "${p%%:*}" | tr '[:upper:]' '[:lower:]')"
    p="${p#?:}"
    printf '/%s%s\n' "$d" "${p//\\//}"
}

herdr_exe() { # path: true when it is an executable file
    [ -n "$1" ] && [ -f "$1" ] && [ -x "$1" ]
}

herdr_bin() {
    local c n la up rel searched
    [ -z "$HERDR_BIN_FOUND" ] || return 0
    HERDR_BIN_ERROR=""
    if [ -n "${HERDR_BIN:-}" ]; then
        c="$(herdr_posix_path "$HERDR_BIN")"
        herdr_exe "$c" && { HERDR_BIN_FOUND="$c"; return 0; }
        HERDR_BIN_ERROR="HERDR UNAVAILABLE: HERDR_BIN=$HERDR_BIN is not an executable file. Set HERDR_BIN to the herdr binary, or unset it."
        return 1
    fi
    for n in herdr herdr.exe; do
        c="$(type -P "$n" 2>/dev/null)" && herdr_exe "$c" && { HERDR_BIN_FOUND="$c"; return 0; }
    done
    if [ -n "${HERDR_BIN_PATH:-}" ]; then
        c="$(herdr_posix_path "$HERDR_BIN_PATH")"
        herdr_exe "$c" && { HERDR_BIN_FOUND="$c"; return 0; }
    fi
    la="" up=""
    [ -z "${LOCALAPPDATA:-}" ] || la="$(herdr_posix_path "$LOCALAPPDATA")"
    [ -z "${USERPROFILE:-}" ] || up="$(herdr_posix_path "$USERPROFILE")"
    rel=""
    if [ -n "$up" ]; then # the newest release folder, by the time of its herdr.exe
        for c in "$up"/.herdr/packages/standalone/releases/*/herdr.exe "$up"/.herdr/packages/standalone/releases/*/bin/herdr.exe; do
            herdr_exe "$c" && { [ -z "$rel" ] || [ "$c" -nt "$rel" ]; } && rel="$c"
        done
    fi
    for c in "$HOME/.local/bin/herdr" "$HOME/.local/bin/herdr.exe" \
        ${la:+"$la/Programs/Herdr/bin/herdr.exe"} ${la:+"$la/Programs/Herdr/bin/herdr"} \
        ${rel:+"$rel"} ${up:+"$up/.local/bin/herdr.exe"}; do
        herdr_exe "$c" && { HERDR_BIN_FOUND="$c"; return 0; }
    done
    searched="HERDR_BIN (unset); PATH (herdr, herdr.exe); HERDR_BIN_PATH (${HERDR_BIN_PATH:-unset}); $HOME/.local/bin"
    searched="$searched; %LOCALAPPDATA%\\Programs\\Herdr\\bin (${la:-LOCALAPPDATA unset})"
    searched="$searched; %USERPROFILE%\\.herdr\\packages\\standalone\\releases (${up:-USERPROFILE unset})"
    HERDR_BIN_ERROR="HERDR UNAVAILABLE: no herdr binary found. Searched: $searched.
Fix, one of:
- Linux, macOS, WSL: install the Herdr TUI: curl -fsSL https://herdr.dev/install.sh | sh
- Windows: install the Herdr TUI from PowerShell: powershell -ExecutionPolicy Bypass -c \"irm https://herdr.dev/install.ps1 | iex\"
- Or point HERDR_BIN at the binary. bash, Git Bash: export HERDR_BIN=\"/c/Users/<you>/AppData/Local/Programs/Herdr/bin/herdr.exe\". PowerShell: \$env:HERDR_BIN = \"\$env:LOCALAPPDATA\\Programs\\Herdr\\bin\\herdr.exe\"
Then start the client in a pane of the Herdr TUI. The Herdr desktop app (herdr-app, on herdr-core) is a separate product with no herdr CLI, agents or worktrees: these plugins do not run in it yet."
    return 1
}

# hx [-u NAME]... [NAME=VALUE]... VERB ARGS...: the one way to run the herdr CLI (multi-server plan,
# phase P1). Every Herdr call of the plugin goes through it; tests/section-hx.sh fails on a bare one.
# The call goes to exactly one endpoint, chosen here and nowhere else:
#   HERDR_GRAPH_SOCKET   the pinned endpoint of a scope (an absolute socket path; set by the scope
#                        code of later phases, unset today)
#   HERDR_SOCKET_PATH    else the pane's own socket (Herdr sets it in every pane)
#   HERDR_SESSION        else the session name, when that is the only selector
#   none                 else the default socket, as a bare herdr call would use
# With a socket chosen, HERDR_SESSION is removed (herdr ignores it beside a socket path, so this
# changes nothing today). HC_SOCKET and HC_SESSION (herdr-core, the Herdr app) never reach herdr.
# Refused with exit 2 and "HX REFUSED", before anything runs: --session or --remote (or their =
# forms) in any argument before a "--", --machine before the verb, a selector variable in -u or
# NAME=VALUE, and a pinned endpoint that is not an absolute path. herdr 0.9.5 reads --session and
# --remote anywhere in its arguments, also in a text position ("herdr agent prompt T --session=foo"
# goes to session foo), so a prompt or pane text that is only such a selector is refused too: it
# would reach another server. herdr reads --machine only before the verb; later it is plain text.
# -u and NAME=VALUE work as in env (env -u X herdr ...).
# The binary is herdr_bin's; without one, hx prints HERDR_BIN_ERROR and returns 127.
# The output, the error output and the exit code are herdr's own.
hx() {
    local a envs=() sock="" sel
    while [ $# -gt 0 ]; do
        case "$1" in
            -u)
                [ $# -ge 2 ] || { printf 'HX REFUSED: -u needs a name\n' >&2; return 2; }
                sel="$2" envs+=(-u "$2"); shift 2 ;;
            [A-Za-z_]*=*)
                sel="${1%%=*}"
                case "$sel" in *[!A-Za-z0-9_]*) break ;; esac
                envs+=("$1"); shift ;;
            *) break ;;
        esac
        case "$sel" in
            HERDR_SOCKET_PATH | HERDR_SESSION | HC_SOCKET | HC_SESSION | HERDR_GRAPH_SOCKET)
                printf 'HX REFUSED: selector variable %s (hx chooses the endpoint)\n' "$sel" >&2
                return 2 ;;
        esac
    done
    case "${1:-}" in
        --machine | --machine=*)
            printf 'HX REFUSED: selector argument %s (hx chooses the endpoint)\n' "$1" >&2
            return 2 ;;
    esac
    for a in "$@"; do
        [ "$a" != -- ] || break
        case "$a" in
            --session | --session=* | --remote | --remote=*)
                printf 'HX REFUSED: selector argument %s (hx chooses the endpoint)\n' "$a" >&2
                return 2 ;;
        esac
    done
    if [ -n "${HERDR_GRAPH_SOCKET:-}" ]; then
        case "$HERDR_GRAPH_SOCKET" in
            /*) sock="$HERDR_GRAPH_SOCKET" ;;
            *) printf 'HX REFUSED: endpoint %s is not an absolute socket path\n' "$HERDR_GRAPH_SOCKET" >&2; return 2 ;;
        esac
    else
        sock="${HERDR_SOCKET_PATH:-}"
    fi
    herdr_bin || { printf '%s\n' "$HERDR_BIN_ERROR" >&2; return 127; }
    # a call that may change the agents drops the tick's agent list (agent_list_memo)
    [ -z "${HERDR_GRAPH_AGENT_LIST_MEMO:-}" ] || herdr_read_verb "${1:-}" "${2:-}" || [ ! -f "$HERDR_GRAPH_AGENT_LIST_MEMO" ] || : 2>/dev/null >"$HERDR_GRAPH_AGENT_LIST_MEMO"
    case "${1:-} ${2:-}" in
        "agent prompt") send_mark "${3:-}" "${4:-}" ;;
        "agent send" | "agent send-keys") send_mark "${3:-}" ;;
    esac
    if [ -n "$sock" ]; then
        env -u HERDR_SESSION -u HC_SOCKET -u HC_SESSION ${envs[@]+"${envs[@]}"} HERDR_SOCKET_PATH="$sock" "$HERDR_BIN_FOUND" "$@"
    else
        env -u HC_SOCKET -u HC_SESSION ${envs[@]+"${envs[@]}"} "$HERDR_BIN_FOUND" "$@"
    fi
}

# The last text or keys the plugin or a graph agent sent to an agent, so that its client's hook knows
# that message from one of the user's (hook.sh from_user): <state>/herdr-graph/panes/<target>.sent
# {at, sum}. sum: a checksum of the start of the text, "" for keys or an unknown text; never the text.
sent_file() { printf '%s/herdr-graph/panes/%s.sent\n' "${XDG_STATE_HOME:-$HOME/.local/state}" "${1//[^A-Za-z0-9_-]/_}"; }
# text_sum TEXT: without white space and the tags a client puts around a pasted text
text_sum() { printf '%s' "$1" | jq -Rrs 'gsub("</?pasted_content[^>]*>"; "") | gsub("\\s+"; "") | .[0:200]' 2>/dev/null | cksum | tr ' ' -; }
send_mark() { # target [text]
    local f sum=""
    f="$(sent_file "$1")"
    [ -z "${2:-}" ] || sum="$(text_sum "$2")"
    mkdir -p "${f%/*}" 2>/dev/null && printf '{"at":%s,"sum":"%s"}\n' "$(date +%s)" "$sum" 2>/dev/null >"$f.$$" && mv -f "$f.$$" "$f" 2>/dev/null
    return 0
}

# hx_sock -> HX_SOCK: the socket of hx's endpoint as a path; "" when only a session name is known
HX_SOCK=""
hx_sock() {
    HX_SOCK="${HERDR_GRAPH_SOCKET:-${HERDR_SOCKET_PATH:-}}"
    [ -n "$HX_SOCK" ] || [ -n "${HERDR_SESSION:-}" ] || HX_SOCK="${XDG_CONFIG_HOME:-$HOME/.config}/herdr/herdr.sock"
}

# hx_socket REQUEST: one request (one JSON line) to the socket of hx's endpoint, for the methods that the
# herdr CLI does not have; prints the answer. 1: no socket, no perl and no node, no answer in 5 s, or an
# error of Herdr. The client runs in the folder of the socket: a socket path has at most 103 bytes
hx_socket() {
    local out="" d n
    hx_sock
    [ -n "$HX_SOCK" ] && [ -S "$HX_SOCK" ] || return 1
    d="${HX_SOCK%/*}" n="${HX_SOCK##*/}"
    # shellcheck disable=SC2016  # perl and JavaScript
    if command -v perl >/dev/null 2>&1; then
        out="$(cd "$d" 2>/dev/null && perl -MIO::Socket::UNIX -e 'alarm 5; my $s = IO::Socket::UNIX->new(Peer => $ARGV[0]) or exit 1;
            print $s "$ARGV[1]\n"; $s->flush; my $a = <$s>; print $a if defined $a' "$n" "$1" 2>/dev/null)"
    elif command -v node >/dev/null 2>&1; then
        out="$(cd "$d" 2>/dev/null && node -e 'const [n, q] = process.argv.slice(1); let a = ""; const s = require("net").connect("./" + n, () => s.write(q + "\n"));
            s.on("data", (b) => { a += b; if (a.includes("\n")) { process.stdout.write(a); s.destroy(); } }); s.on("error", () => process.exit(1)); setTimeout(() => process.exit(1), 5000).unref()' "$n" "$1" 2>/dev/null)"
    fi
    case "$out" in '' | *'"error":{'*) return 1 ;; esac
    printf '%s\n' "$out"
}

herdr_call() {
    local errfile err
    herdr_bin || { HC_RC=127; HC_OUT="$HERDR_BIN_ERROR"; HC_JSON=0; return 0; }
    errfile="$(mktemp "${TMPDIR:-/tmp}/herdr-call.XXXXXX")" || die "could not create a temporary file"
    HC_OUT="$(hx "$@" 2>"$errfile")"
    HC_RC=$?
    if [ "$HC_RC" -ne 0 ]; then
        err="$(cat "$errfile")"
        [ -n "$err" ] && HC_OUT="$err"
    fi
    rm -f "$errfile"
    HC_OUT="${HC_OUT//$'\r'/}" # a Windows herdr may end its lines with CRLF
    if printf '%s' "$HC_OUT" | jq -e 'type == "object"' >/dev/null 2>&1; then
        HC_JSON=1
    else
        HC_JSON=0
    fi
}

hj() { # jq arguments, applied to the last herdr answer
    printf '%s' "$HC_OUT" | jq "$@"
}

err_code() {
    [ "$HC_JSON" -eq 1 ] || return 0
    hj -r '(.error | objects | .code) // ""'
}

# herdr_read_verb VERB SUB: 0 for a call that only reads (it changes no agent, pane or workspace)
herdr_read_verb() {
    case "$1 $2" in
        "agent list" | "agent get" | "agent read" | "api snapshot" | "pane list" | "pane get" | "pane read" | "workspace list" | "workspace get" | "tab list" | "tab get" | "plugin list" | "--version "* | "--help "*) return 0 ;;
    esac
    return 1
}

# agent_list_memo: `hx agent list`, read at most once while HERDR_GRAPH_AGENT_LIST_MEMO names a file
# that exists (engine.sh tick makes it empty at its start and removes it at its end, and its lane
# steps, the processes it starts included, read the one list). An empty file is no memo; a failed
# read is not kept; hx empties it on any call that may change the agents. A loop that waits for an
# agent's state calls hx itself, never this.
agent_list_memo() {
    local m="${HERDR_GRAPH_AGENT_LIST_MEMO:-}" out
    if [ -n "$m" ] && [ -s "$m" ]; then cat "$m" 2>/dev/null && return 0; fi
    out="$(hx agent list)" || return $?
    if [ -n "$m" ] && [ -f "$m" ]; then printf '%s\n' "$out" >"$m.$$" 2>/dev/null && mv -f "$m.$$" "$m" 2>/dev/null; rm -f "$m.$$" 2>/dev/null; fi
    printf '%s\n' "$out"
}

err_text() {
    if [ "$HC_JSON" -eq 1 ] && hj -e '.error | type == "object"' >/dev/null 2>&1; then
        hj -r '.error | "\(.code // "error"): \(.message // "")"'
    elif [ -n "$HC_OUT" ]; then
        printf '%s\n' "$HC_OUT"
    else
        printf 'no output\n'
    fi
}

agents_load() {
    herdr_call agent list
    [ "$HC_RC" -eq 0 ] || die "herdr agent list failed: $(err_text)"
    AGENTS_JSON="[]"
    [ "$HC_JSON" -eq 1 ] && AGENTS_JSON="$(hj -c '[.result | objects | .agents | arrays | .[] | objects]')"
    return 0
}


agent_get() { # target
    AGENT_JSON="{}"
    herdr_call agent get "$1"
    if [ "$HC_RC" -ne 0 ]; then
        [ "$(err_code)" = "agent_not_found" ] && return 1
        die "herdr agent get $1 failed: $(err_text)"
    fi
    [ "$HC_JSON" -eq 1 ] || return 1
    AGENT_JSON="$(hj -c '.result | objects | .agent | objects')"
    [ -n "$AGENT_JSON" ] && return 0
    AGENT_JSON="{}"
    return 1
}

af() { # field of AGENT_JSON, empty when absent
    printf '%s' "$AGENT_JSON" | jq -r --arg k "$1" '.[$k] // "" | tostring'
}


screen() { # target source lines
    local text
    herdr_call agent read "$1" --source "$2" --lines "$3"
    if [ "$HC_RC" -ne 0 ]; then
        SCREEN_TEXT="(could not read $2: $(err_text))"
        return 0
    fi
    # shellcheck disable=SC2016  # $r is a jq variable
    if [ "$HC_JSON" -eq 1 ] && text="$(hj -er '((.result | objects) // {}) as $r | [$r.text, $r.content, $r.output, ($r.read | objects | .text)] | map(strings) | .[0] // empty')"; then
        SCREEN_TEXT="$text"
    else
        SCREEN_TEXT="$HC_OUT"
    fi
    return 0
}

# Whether the client's input box on this screen (with its styles) is recognisably empty: the last
# prompt glyph has nothing after it but dim placeholder text. Claude's box sits under a rule;
# agy's sits between two rules at the bottom, above at most two footer lines. While tasks run, agy lists
# them ("● [20:41:45] ... running") and one more rule between the box and that footer.
# Anything else (a draft, a dialog, an unknown screen) is not: unsure means no push.
box_empty() { # screen text with ANSI styles, client kind
    printf '%s' "$1" | jq -Rse --arg kind "$2" '
        def plain: gsub("\u001b\\[[0-9;?]*[A-Za-z]"; "") | gsub("\u001b\\][^\u0007\u001b]*(\u0007|\u001b\\\\)"; "") | gsub("\r"; "");
        def undim: gsub("\u001b\\[2m.*?(\u001b\\[(0|22)?m|$)"; "");
        # the lines below the box of agy without its task list: only task lines, a rule, then a footer
        def untask: (map(test("^[ \\t]*(●|○) \\[[0-9]{2}:[0-9]{2}:[0-9]{2}\\] ")) | index(false)) as $n
            | if ($n // 0) > 0 and length > $n + 1 and (.[$n] | test("^──────────")) then .[($n + 1):] else . end;
        [split("\n")[]] as $lines
        | if $kind == "agy" then
              ([range(0; $lines | length) as $i | select(($lines[$i] | plain | test("^[>❯]( |$)"))
                  and $i > 0 and ($lines[$i - 1] | plain | test("^──────────"))) | $i] | last) as $at
              | $at != null
                and ($lines[$at] | undim | plain | test("^[>❯][\\s\u00a0]*$"))
                and (($lines[$at + 1] // "") | plain | test("^──────────"))
                and (([$lines[($at + 2):][] | plain | select(test("\\S"))] | untask) as $foot
                     | ($foot | length) <= 2
                       and all($foot[]; (test("^──────────") or test("^[ \\t]*([0-9]+[.)]|>|❯|›|●|○)")) | not))
          else
              ([range(0; $lines | length) as $i | select($lines[$i] | plain | test("^\\s*[❯›]")) | $i] | last) as $at
              | $at != null
                and ($lines[$at] | undim | plain | test("^\\s*[❯›][\\s ]*$"))
                and ($kind != "claude" or ($at > 0 and ($lines[$at - 1] | plain | test("^[\\s╭─]*───"))
                     and (($lines[$at + 1] // "───") | plain | test("^[\\s╰─]*───"))))
          end' >/dev/null 2>&1
}
# box_text: whether the box on this screen holds text: a prompt glyph is there, and it is not recognisably
# empty. A screen with no prompt glyph (still drawing, an unknown client) shows no text.
box_text() { # screen text with ANSI styles, client kind
    if [ "${2:-}" = agy ]; then
        local p
        p="$(sed $'s/\x1b\\[[0-9;?]*[A-Za-z]//g; s/\r//g' <<<"$1")"
        awk '
            { l = ($0 ~ /^──────────/) }
            r && /^[>❯]( |$)/ { at = "draft"; r = 0; next }
            at == "draft" { if (l) { at = "footer"; n = t = 0 } else if (NF && !/^  /) at = ""; r = l; next }
            at == "footer" && !n && t < 2 && /^[ \t]*(●|○) \[[0-9][0-9]:[0-9][0-9]:[0-9][0-9]\] / { t = 1; r = 0; next }
            at == "footer" && t == 1 && l { t = 2; r = 1; next }
            at == "footer" && NF { if (l || t == 1 || ++n > 2 || /^[ \t]*([0-9]+[.)]|>|❯|›|●|○)/) at = "" }
            { r = l }
            END { exit (at != "footer" || (t && !n)) }' <<<"$p" && ! box_empty "$1" agy
        return
    fi
    # shellcheck disable=SC2001  # a pattern with a class and a repeat
    grep -qE '^[^[:alnum:]]*[❯›]' <<<"$(sed $'s/\x1b\\[[0-9;?]*[A-Za-z]//g' <<<"$1")" && ! box_empty "$1" "$2"
}
agent_screen_ansi() { # agent name -> its visible screen, with styles
    local text
    text="$(hx agent read "$1" --source visible --lines 40 --ansi 2>/dev/null)" || text=""
    if jq -e 'type == "object"' >/dev/null 2>&1 <<<"$text"; then
        text="$(jq -r '((.result | objects) // {}) as $r | [$r.text, $r.content, $r.output] | map(strings) | .[0] // ""' <<<"$text")"
    fi
    printf '%s' "$text"
}
