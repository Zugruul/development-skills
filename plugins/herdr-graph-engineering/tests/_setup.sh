#!/usr/bin/env bash
# _setup.sh -- sourced by the section-setup*.sh files; not run by itself.
# A session whose chat is pane w1:p1, a definition of an invented site, a check program, stand-ins for the
# browser and the clipboard, and the screen of a guided set-up in a real pseudo terminal. No value is real.
# shellcheck disable=SC2034,SC2016

G_TMP="$(cd "$(mktemp -d)" && pwd -P)"
G_ID=123456789012345678 G_SECRET=invented_secret-AbCdEf0123456789 G_ROOM=998877665544332211
data_rules_none "$G_TMP/config"
mkdir -p "$G_TMP/bin" "$G_TMP/home" "$G_TMP/work"
G_REPO="$G_TMP/repo"
git init -q -b main "$G_REPO" && git -C "$G_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '.env*\n' >"$G_REPO/.gitignore"
for p in xdg-open open wslview explorer.exe; do printf '#!/bin/sh\necho "%s $*" >>"%s/opened"\n' "$p" "$G_TMP" >"$G_TMP/bin/$p"; done
for p in clip.exe pbcopy wl-copy xclip; do printf '#!/bin/sh\ncat >"%s/copied"\n' "$G_TMP" >"$G_TMP/bin/$p"; done
# the check: what it got goes to its own files; the file "answer" is its answer
cat >"$G_TMP/work/check-example" <<STUB
#!/usr/bin/env bash
echo "\$*" >>"$G_TMP/check.args"
cat >"$G_TMP/check.in"
env >"$G_TMP/check.env"
echo "a line for the log"
if [ -s "$G_TMP/answer" ]; then cat "$G_TMP/answer"; else echo '{"ok": true, "say": "Example Chat knows it."}'; fi
STUB
chmod +x "$G_TMP/bin/"* "$G_TMP/work/check-example"
G_DEF="$G_TMP/work/setup.yaml"
g_def() { cat >"$G_DEF" <<YAML
id: example-chat
title: Example Chat set-up
steps:
  - name: Application
    why: People see this name.
    do:
      - text: Open the applications and press New Application.
        open: {label: the applications, url: "https://chat.example.test/apps"}
      - text: Give it this name.
        copy: {label: the name, text: Example Shop}
    field: {id: app_id, label: Application ID, secret: false, env: EXAMPLE_APP_ID, pattern: "^[0-9]{15,20}\$", form: It has 15 to 20 digits, example: "$G_ID"}
  - name: Sign-in
    why: The site needs its secret.
    do:
      - text: Press Reset Secret, then Copy.
    field: {id: app_secret, label: Client Secret, secret: true, env: EXAMPLE_APP_SECRET, pattern: "^[A-Za-z0-9_-]{32}\$", form: "It has 32 letters, digits, - and _", example: invented_example-AbCdEf012345678}
    check: {run: [./check-example, secret], uses: [app_id, app_secret], busy: Example Chat is asked}
  - name: Room
    why: Members see the room.
    do:
      - text: Right-click the room and press Copy ID.
    field: {id: room_id, label: Room ID, secret: false, env: EXAMPLE_ROOM_ID, pattern: "^[0-9]{15,20}\$", form: It has 15 to 20 digits, example: "$G_ROOM"}
    check: {run: [./check-example, room], uses: [app_secret, room_id]}
YAML
}
g_def
# CI=true: Ink then draws nothing by itself, and the screen must show all the same
G_ENV=(env -u HERDR_PLUGIN_ID -u HERDR_TAB_ID -u HERDR_GRAPH_LANE_AGENT -u HERDR_PANE_ID "PATH=$G_TMP/bin:$FIX/stub-herdr:$PATH" "HERDR_STUB_DIR=$G_TMP" HERDR_ENV=1 HERDR_WORKSPACE_ID=w1 TERM=xterm-256color
    CI=true "HOME=$G_TMP/home" "HERDR_GRAPH_OPEN_CMD=$G_TMP/bin/xdg-open" HERDR_GRAPH_NO_SIGNAL=1 "XDG_STATE_HOME=$G_TMP/state" "XDG_CONFIG_HOME=$G_TMP/config")
G_DIR="$G_TMP/state/herdr-graph/setups/example-chat"
gx() { local s="$1"; shift; (cd "$G_TMP/work" && "${G_ENV[@]}" HERDR_PANE_ID="${G_PANE-w1:p1}" bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1 7>&-); }
gj() { jq -r "$1" "$G_DIR/run.json"; }
gset() { jq -c "$1" "$G_DIR/run.json" >"$G_TMP/r" && mv "$G_TMP/r" "$G_DIR/run.json"; }
gstub() { jq -c "$1" "$G_TMP/state.json" >"$G_TMP/s" && mv "$G_TMP/s" "$G_TMP/state.json"; }
: >"$G_TMP/calls.log"
printf '%s' '{"chat_rows": 60, "agents": {"o": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working"}}}' >"$G_TMP/state.json"
gx session set --key pane --value w1:p1 >/dev/null
gx session set --key orchestrator --value graph >/dev/null

if script -qec true /dev/null >/dev/null 2>&1 </dev/null; then G_TTY=linux
elif script -q /dev/null true >/dev/null 2>&1 </dev/null; then G_TTY=bsd
else G_TTY=""; fi
# gopen ROWS COLUMNS: the program of the open set-up in a pseudo terminal (G_TEXT: typed at once); gkey TEXT types; its output is $G_TMP/scr
gopen() {
    local cmd
    rm -f "${G_TMP:?}/in" "${G_TMP:?}/scr"
    mkfifo "$G_TMP/in"
    cmd="stty rows $1 cols $2; exec bash $(printf '%q' "$PLUGIN/scripts/setup.sh") run --id example-chat"
    case "$G_TTY" in
        linux) (cat "$G_TMP/in" | "${G_ENV[@]}" "HERDR_PANE_ID=$(gj .pane)" script -qec "$cmd" /dev/null >"$G_TMP/scr" 2>&1) & ;;
        bsd) (cat "$G_TMP/in" | "${G_ENV[@]}" "HERDR_PANE_ID=$(gj .pane)" script -q /dev/null bash -c "$cmd" >"$G_TMP/scr" 2>&1) & ;;
    esac
    G_PID=$!
    exec 7>"$G_TMP/in"
    [ -z "${G_TEXT:-}" ] || printf '%b' "$G_TEXT" >&7
    guntil gshows "Ctrl+C"
    sleep 1.2
}
gkey() { printf '%b' "$1" >&7; sleep 0.4; }
gpaste() { gkey "\\033[200~$1\\033[201~"; }
# guntil COMMAND...: waits, 6 s at most, until the command holds
guntil() { local i=0; while [ "$i" -lt 30 ]; do "$@" >/dev/null 2>&1 && return 0; sleep 0.2; i=$((i + 1)); done; return 1; }
# the output with no colours and moves of the cursor
gtext() { sed $'s/\x1b\\[[0-9;?]*[a-zA-Z]//g' "$G_TMP/scr" | tr -d '\r'; }
gshows() { gtext | grep -qF -- "$1"; }
# ghup: the pane is closed: its terminal is gone
ghup() { local p; p="$(ps -o ppid= -p "$(gj .pid)" | tr -d ' ')"; case "$(ps -o args= -p "$p")" in script*example-chat*) kill -KILL "$p" ;; esac; }
gvalue() { [ "$(jq -r ".values.$1" "$G_DIR/values.json" 2>/dev/null)" = "$2" ]; }
gstep() { jq -e --argjson n "$1" --arg s "$2" '.steps[$n - 1].state == $s' "$G_DIR/result.json"; }
# gclose: the keys end; a program that does not end in 5 s is stopped, so a test never waits for ever
gclose() {
    local i=0
    exec 7>&-
    while kill -0 "$G_PID" 2>/dev/null; do
        i=$((i + 1))
        [ "$i" -ne 25 ] || ghup
        [ "$i" -lt 50 ] || return 1
        sleep 0.2
    done
    wait "$G_PID" 2>/dev/null
}
