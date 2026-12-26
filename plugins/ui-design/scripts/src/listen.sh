#!/usr/bin/env bash
# listen.sh -- sourced helper: start the TCP listener of the hub or the index.
# socat listens on 127.0.0.1 and runs the handler once per connection. When
# socat is missing, a small server in node, else in python3, does the same:
# 127.0.0.1 only, one `eval $UI_HUB_EXEC` through /bin/sh per connection, the
# connection on its stdin and stdout, closed when it exits.
# $UI_HUB_SOCAT, $UI_HUB_NODE and $UI_HUB_PYTHON name other binaries.

read -r -d '' UI_DESIGN_NODE_SERVER <<'JS'
const net = require('net'), { spawn } = require('child_process');
const server = net.createServer((c) => {
  const p = spawn('/bin/sh', ['-c', 'eval "$UI_HUB_EXEC"'], { stdio: ['pipe', 'pipe', 'inherit'] });
  c.on('error', () => p.kill());
  p.stdin.on('error', () => {});
  p.on('error', () => c.destroy());
  c.pipe(p.stdin);
  p.stdout.pipe(c);
});
server.on('error', (e) => { console.error('hub server: ' + e.message); process.exit(1); });
server.listen(Number(process.env.UI_HUB_LISTEN_PORT), '127.0.0.1');
process.on('SIGTERM', () => process.exit(0));
JS
read -r -d '' UI_DESIGN_PYTHON_SERVER <<'PY'
import os, socketserver, subprocess
class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        fd = self.request.fileno()
        subprocess.call(['/bin/sh', '-c', 'eval "$UI_HUB_EXEC"'], stdin=fd, stdout=fd)
class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True
Server(('127.0.0.1', int(os.environ['UI_HUB_LISTEN_PORT'])), Handler).serve_forever()
PY

# ui_design_server_kind -- socat | node | python3, or nothing (exit 1).
ui_design_server_kind() {
    if command -v "${UI_HUB_SOCAT:-socat}" >/dev/null 2>&1; then echo socat
    elif command -v "${UI_HUB_NODE:-node}" >/dev/null 2>&1; then echo node
    elif command -v "${UI_HUB_PYTHON:-python3}" >/dev/null 2>&1; then echo python3
    else return 1
    fi
}

# ui_design_is_listener <pid> -- 0 when that process is a listener this file started. A
# pid file outlives a restart of the computer, and its number may be another program then.
ui_design_is_listener() {
    local args
    args="$(ps -o args= -p "$1" 2>/dev/null)" || return 1
    [[ "$args" == *TCP-LISTEN:* || "$args" == *UI_HUB_EXEC* || "$args" == *UI_HUB_LISTEN_PORT* ]]
}

# ui_design_detach -- the word that starts a command in a session of its own (nothing
# without setsid, as on macOS): the server then outlives the terminal or the agent that
# started it, whose end stops every process of its group.
ui_design_detach() { command -v setsid >/dev/null 2>&1 && echo setsid; }

# ui_design_listen <kind> <port> <handler> <log> -- start the listener in the
# background, print its SERVER line and set UI_DESIGN_LISTEN_PID. The caller
# exports the handler's state variable first. The handler path is %q-quoted
# inside UI_HUB_EXEC, so a plugin path with spaces survives socat's parsing.
ui_design_listen() {
    local kind="$1" port="$2" handler="$3" log="$4" own
    own="$(ui_design_detach)"
    UI_HUB_EXEC="exec bash $(printf '%q' "$handler")"
    UI_HUB_LISTEN_PORT="$port"
    export UI_HUB_EXEC UI_HUB_LISTEN_PORT
    # shellcheck disable=SC2086  # $own is one word or nothing
    case "$kind" in
        socat)
            echo "SERVER socat"
            # shellcheck disable=SC2016  # $UI_HUB_EXEC is expanded by the listener's /bin/sh, not here
            nohup $own "${UI_HUB_SOCAT:-socat}" "TCP-LISTEN:$port,bind=127.0.0.1,reuseaddr,fork" 'SYSTEM:eval $UI_HUB_EXEC' \
                >>"$log" 2>&1 </dev/null & ;;
        node)
            echo "SERVER node (socat is not installed)"
            nohup $own "${UI_HUB_NODE:-node}" -e "$UI_DESIGN_NODE_SERVER" >>"$log" 2>&1 </dev/null & ;;
        python3)
            echo "SERVER python3 (socat is not installed)"
            nohup $own "${UI_HUB_PYTHON:-python3}" -c "$UI_DESIGN_PYTHON_SERVER" >>"$log" 2>&1 </dev/null & ;;
    esac
    # shellcheck disable=SC2034  # read by the caller (ui-hub.sh, ui-index.sh)
    UI_DESIGN_LISTEN_PID=$!
}
