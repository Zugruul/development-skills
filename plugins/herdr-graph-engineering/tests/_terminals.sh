#!/usr/bin/env bash
# _terminals.sh -- sourced by section-terminalsrun.sh and section-terminalskeys.sh; not run by itself.
# A scratch repository, a stub sudo and the program of a prepared terminal in a real pseudo terminal.
# shellcheck disable=SC2034

E_TMP="$(mktemp -d)"
E_REPO="$E_TMP/repo"
git init -q -b main "$E_REPO" && git -C "$E_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
data_rules_none "$E_TMP/config"
mkdir -p "$E_TMP/bin"
cat >"$E_TMP/bin/sudo" <<'STUB'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$HERDR_STUB_DIR/did"
[ "$1" = -k ] || "$@"
STUB
chmod +x "$E_TMP/bin/sudo"
E_FILE="$E_TMP/state/herdr-graph/terminals.json"
: >"$E_TMP/did"
E_ENV=(env -u HERDR_PLUGIN_ID -u HERDR_TAB_ID -u HERDR_GRAPH_LANE_AGENT -u HERDR_PANE_ID "PATH=$E_TMP/bin:$FIX/stub-herdr:$PATH" "HERDR_STUB_DIR=$E_TMP" HERDR_ENV=1 HERDR_WORKSPACE_ID=w1 NO_COLOR=1 TERM=xterm
    HERDR_GRAPH_NO_SIGNAL=1 "XDG_STATE_HOME=$E_TMP/state" "XDG_CONFIG_HOME=$E_TMP/config")
# 7: the keys of the open terminal (eopen); no other program may hold them open
ex() { local s="$1"; shift; (cd "$E_REPO" && "${E_ENV[@]}" bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1 7>&-); }
ef() { jq -r "$1" "$E_FILE" 2>/dev/null; }
printf '%s' '{"agents": {"o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working"}}}' >"$E_TMP/state.json"
ex session set --key pane --value w1:p1 >/dev/null
ex session set --key orchestrator --value graph >/dev/null

if script -qec true /dev/null >/dev/null 2>&1 </dev/null; then E_TTY=linux
elif script -q /dev/null true >/dev/null 2>&1 </dev/null; then E_TTY=bsd
else E_TTY=""; fi
# eopen ID: the program of terminal ID in a pseudo terminal; ekey TEXT types into it; its screen is $E_TMP/scr
eopen() {
    local cmd
    rm -f "${E_TMP:?}/in" "${E_TMP:?}/scr"
    mkfifo "$E_TMP/in"
    cmd="exec bash $(printf '%q' "$PLUGIN/scripts/terminal.sh") exec --id $1"
    case "$E_TTY" in
        # through a pipe: the BSD script takes no named pipe as its input
        linux) (cd "$E_REPO" && cat "$E_TMP/in" | "${E_ENV[@]}" script -qec "$cmd" /dev/null >"$E_TMP/scr" 2>&1) & ;;
        bsd) (cd "$E_REPO" && cat "$E_TMP/in" | "${E_ENV[@]}" script -q /dev/null bash -c "$cmd" >"$E_TMP/scr" 2>&1) & ;;
    esac
    E_PID=$!
    exec 7>"$E_TMP/in"
}
ekey() { printf '%b' "$1" >&7; }
eclose() { exec 7>&-; wait "$E_PID" 2>/dev/null; }
# euntil COMMAND...: waits, 30 s at most, until the command holds
euntil() { local i=0; while [ "$i" -lt 150 ]; do "$@" >/dev/null 2>&1 && return 0; sleep 0.2; i=$((i + 1)); done; return 1; }
eshows() { grep -qaF -- "$1" "$E_TMP/scr"; }
estate() { [ "$(ef "[.terminals[] | select(.id == $1)][0].state")" = "$2" ]; }
eadd() { ex terminal add --title "$1" --why "The test needs it" --cwd "$E_REPO" --cmd "$2" ${3:+--watch "$3"} >/dev/null; }
eev() { ex notify list --session graph | grep -qF -- "$1"; }
# enoted TEXT: a notification starts with it; enotes TEXT: how many do
enoted() { grep -qF -- "notification show $1" "$E_TMP/calls.log"; }
enotes() { grep -cF -- "notification show $1" "$E_TMP/calls.log"; }
enone() { [ "$(ex session show --session graph --json | jq '.needs | length')" = 0 ]; }
