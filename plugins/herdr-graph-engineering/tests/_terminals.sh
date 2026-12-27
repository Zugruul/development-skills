#!/usr/bin/env bash
# _terminals.sh -- sourced by the section-terminals*.sh files; not run by itself.
# A scratch repository, a session whose chat is pane w1:p1, a stub sudo, a stub ssh, and the program of a
# terminal (terminal.sh exec) in a real pseudo terminal.
# shellcheck disable=SC2034,SC2016

E_TMP="$(cd "$(mktemp -d)" && pwd -P)"
E_REPO="$E_TMP/repo"
git init -q -b main "$E_REPO" && git -C "$E_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
data_rules_none "$E_TMP/config"
mkdir -p "$E_TMP/bin"
cat >"$E_TMP/bin/sudo" <<'STUB'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$HERDR_STUB_DIR/did"
[ "$1" != -k ] || exit 0
[ ! -e "$HERDR_STUB_DIR/ask" ] || { read -rs -p "[sudo] password: " _ </dev/tty; echo; }
"$@"
STUB
# ssh -G HOST gives the user and the address in $HERDR_STUB_DIR/sshto; else the command runs here
cat >"$E_TMP/bin/ssh" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = -G ]; then set -- $(cat "$HERDR_STUB_DIR/sshto"); printf 'user %s\nhostname %s\n' "$1" "$2"; exit 0; fi
printf 'ssh %s %s\n' "$1" "$2" >>"$HERDR_STUB_DIR/did"
exec sh -c "$3"
STUB
# with the file slow: the setting just before a command starts waits (Ctrl+C ends the wait), and it writes the file early first
cat >"$E_TMP/bin/stty" <<STUB
#!/usr/bin/env bash
if [ "\$1 \${2:-}" = "susp undef" ] && [ -e "\$HERDR_STUB_DIR/slow" ]; then : >"\$HERDR_STUB_DIR/early"; sleep 10; fi
exec $(command -v stty) "\$@"
STUB
chmod +x "$E_TMP/bin/sudo" "$E_TMP/bin/ssh" "$E_TMP/bin/stty"
echo "deploy build-01.example.test" >"$E_TMP/sshto"
E_FILE="$E_TMP/state/herdr-graph/terminals.json"
: >"$E_TMP/did"
: >"$E_TMP/calls.log"
E_ENV=(env -u HERDR_PLUGIN_ID -u HERDR_TAB_ID -u HERDR_GRAPH_LANE_AGENT -u HERDR_PANE_ID -u HERDR_GRAPH_AUTO_ASK "PATH=$E_TMP/bin:$FIX/stub-herdr:$PATH" "HERDR_STUB_DIR=$E_TMP" HERDR_ENV=1 HERDR_WORKSPACE_ID=w1 NO_COLOR=1 TERM=xterm
    HERDR_GRAPH_NO_SIGNAL=1 "XDG_STATE_HOME=$E_TMP/state" "XDG_CONFIG_HOME=$E_TMP/config")
# ex SCRIPT ARGS: from the pane of the chat (E_PANE: another one). 7: the keys of the open terminal (eopen);
# no other program may hold them open
ex() { local s="$1"; shift; (cd "$E_REPO" && "${E_ENV[@]}" HERDR_PANE_ID="${E_PANE-w1:p1}" ${E_CLOCK:+"HERDR_GRAPH_CLOCK=$E_CLOCK"} bash "${E_PLUG:-$PLUGIN}/scripts/$s.sh" "$@" 2>&1 7>&-); }
ef() { jq -r "$1" "$E_FILE" 2>/dev/null; }                                # a value of terminals.json
eset() { jq -c "$1" "$E_FILE" >"$E_FILE.t" && mv "$E_FILE.t" "$E_FILE"; } # a fixture: the state the program writes
estub() { jq -c "$1" "$E_TMP/state.json" >"$E_TMP/s" && mv "$E_TMP/s" "$E_TMP/state.json"; }
ecalls() { cat "$E_TMP/calls.log"; }
eneeds() { ex session show --session graph --json | jq -c '.needs // []'; }
printf '%s' '{"chat_rows": 60, "agents": {"o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working"}}}' >"$E_TMP/state.json"
ex session set --key pane --value w1:p1 >/dev/null
ex session set --key orchestrator --value graph >/dev/null
# eadd TITLE COMMAND [OPTION...]
eadd() { local t="$1" c="$2"; shift 2; ex terminal add --title "$t" --why "The test needs it" --does "One test step runs" --types "your password" --cwd "$E_REPO" --cmd "$c" "$@"; }

if script -qec true /dev/null >/dev/null 2>&1 </dev/null; then E_TTY=linux
elif script -q /dev/null true >/dev/null 2>&1 </dev/null; then E_TTY=bsd
else E_TTY=""; fi
# eopen ID: the program of terminal ID in a pseudo terminal (E_SIZE: "rows R cols C", E_IN: its pane, E_TEXT: typed at once); ekey TEXT types into it; its screen is $E_TMP/scr
eopen() {
    local cmd
    rm -f "${E_TMP:?}/in" "${E_TMP:?}/scr"
    mkfifo "$E_TMP/in"
    cmd="exec bash $(printf '%q' "$PLUGIN/scripts/terminal.sh") exec --id $1"
    [ -z "${E_SIZE:-}" ] || cmd="stty $E_SIZE; $cmd"
    [ -z "${E_IN:-}" ] || cmd="export HERDR_PANE_ID=$E_IN; $cmd"
    case "$E_TTY" in
        # trap: bash 5.3 starts a job in the background with SIGINT ignored, and then no Ctrl+C reaches the program; the
        # shell of a real pane does not. Through a pipe: the BSD script takes no named pipe as its input
        linux) (trap - INT; cd "$E_REPO" && cat "$E_TMP/in" | "${E_ENV[@]}" script -qec "$cmd" /dev/null >"$E_TMP/scr" 2>&1) & ;;
        bsd) (trap - INT; cd "$E_REPO" && cat "$E_TMP/in" | "${E_ENV[@]}" script -q /dev/null bash -c "$cmd" >"$E_TMP/scr" 2>&1) & ;;
    esac
    E_PID=$!
    exec 7>"$E_TMP/in"
    [ -z "${E_TEXT:-}" ] || printf '%b' "$E_TEXT" >&7
    euntil grep -qaE "${E_WAIT:-q (decline it|back to the set-up)}|NOT RUN" "$E_TMP/scr"
    sleep 1
}
ekey() { printf '%b' "$1" >&7; sleep 0.4; }
# ekeys TEXT: key by key, as a person types
ekeys() { local i; for ((i = 0; i < ${#1}; i++)); do ekey "${1:i:1}"; done; }
# eclose: the keys end; a program that does not end in 10 s is hung up, so a test never waits for ever
eclose() {
    local i=0 p
    exec 7>&-
    while kill -0 "$E_PID" 2>/dev/null; do
        i=$((i + 1))
        [ "$i" -ne 50 ] || for p in $(ef '.terminals[].pid'); do ehup "$p"; done
        [ "$i" -lt 100 ] || break
        sleep 0.2
    done
    [ "$i" -ge 100 ] || wait "$E_PID" 2>/dev/null
}
# eend: the program shows the end of its step; Enter closes it. The first 0.7 s of keys never count
eend() { euntil eshows "Enter close this pane"; sleep 1.2; ekey '\r'; eclose; }
# euntil COMMAND...: waits, 20 s at most, until the command holds
euntil() { local i=0; while [ "$i" -lt 100 ]; do "$@" >/dev/null 2>&1 && return 0; sleep 0.2; i=$((i + 1)); done; return 1; }
eshows() { grep -qaF -- "$1" "$E_TMP/scr"; }
estate() { [ "$(ef "[.terminals[] | select(.id == $1)][0].state")" = "$2" ]; }
eev() { ex notify list --session graph | grep -qF -- "$1"; }
# enoted TEXT: a notification starts with it; enotes TEXT: how many do
enoted() { grep -qF -- "notification show $1" "$E_TMP/calls.log"; }
enotes() { grep -cF -- "notification show $1" "$E_TMP/calls.log"; }
enone() { [ "$(eneeds | jq length)" = 0 ]; }
# eours PID: PID is the program of this test's own terminal (its command line names this plugin's script);
# ehup PID: hangs it up, as Herdr does when the pane is closed; any other process is left alone
eours() { case "$1" in '' | 0 | 1 | *[!0-9]*) return 1 ;; esac; ps -o args= -p "$1" 2>/dev/null | grep -qF "$PLUGIN/scripts/terminal.sh exec --id"; }
ehup() { ! eours "$1" || kill -HUP "$1"; }
