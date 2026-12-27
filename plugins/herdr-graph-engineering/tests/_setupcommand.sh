#!/usr/bin/env bash
# _setupcommand.sh -- sourced by the sections of a command step, after _setup.sh: a definition with one, a stub of sudo that
# asks for a password, and helpers.
# shellcheck disable=SC2034,SC2016
cat >"$G_TMP/bin/sudo" <<'STUB'
#!/usr/bin/env bash
[ "$1" != -k ] || exit 0
read -rs -p "[sudo] password: " p </dev/tty; echo
"$@"
STUB
chmod +x "$G_TMP/bin/sudo"
C_FILE="$G_TMP/state/herdr-graph/terminals.json"
cf() { jq -r "$1" "$C_FILE" 2>/dev/null; }
# c_def COMMAND-WORDS: Application, Driver (a command), Room
c_def() { cat >"$G_DEF" <<YAML
id: example-chat
title: Example Chat set-up
steps:
  - name: Application
    why: People see this name.
    field: {id: app_id, label: Application ID, secret: false, pattern: "^[0-9]{15,20}\$", form: It has 15 to 20 digits, example: "$G_ID"}
  - name: Driver
    why: Only root can install it.
    command: {$1}
  - name: Room
    field: {id: room_id, label: Room ID, secret: false, pattern: "^[0-9]{15,20}\$", form: It has 15 to 20 digits, example: "$G_ROOM"}
YAML
}
C_GOOD="cmd: \"sudo bash -c 'umask >>$G_TMP/did; exit \$(cat $G_TMP/code)'\", does: The driver is installed, types: your password, cwd: $G_TMP/work"
P_IS() { [ "$(gj .state)" = "$1" ]; }
c_state() { [ "$(cf '.terminals[-1].state')" = "$1" ]; }
c_guard() { jq -cn --arg c "$1" --arg d "$G_TMP/work" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | gx data-rules guard >/dev/null; echo $?; }
gclear() { : >"$G_TMP/scr"; }
