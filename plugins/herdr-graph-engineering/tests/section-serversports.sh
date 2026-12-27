#!/usr/bin/env bash
# section-serversports.sh -- sourced by run-tests.sh; do not run standalone.
# servers.sh with a server that is not a web page: a port with its protocol (4000/udp), its state from the
# listening sockets of this computer (Linux, Windows beside WSL, macOS), and run, --pid and end: an entry that
# ends with its server.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SP_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SP_STATE="$SP_TMP/state/herdr-graph"
mkdir -p "$SP_TMP/plain" "$SP_TMP/bin" "$SP_TMP/net" "$SP_STATE"
# the stub of the Windows netstat: win.txt, else it fails. Each call is a line of win.log
cat >"$SP_TMP/bin/netstat.exe" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$SP_TMP/win.log"
[ -f "$SP_TMP/win.txt" ] || exit 1
sed 's/$/\r/' "$SP_TMP/win.txt"
STUB
cat >"$SP_TMP/bin/netstat" <<'STUB'
#!/usr/bin/env bash
cat "$SP_TMP/mac.txt"
STUB
chmod +x "$SP_TMP/bin/netstat.exe" "$SP_TMP/bin/netstat"
cp "$SP_TMP/bin/netstat" "$SP_TMP/mac.sh"
export SP_TMP
SP_SYSTEM="" SP_NET="" SP_DIR="$SP_TMP/plain"
sp() { (cd "$SP_DIR" && env XDG_STATE_HOME="$SP_TMP/state" PATH="$SP_TMP/bin:$PATH" HERDR_GRAPH_SYSTEM="$SP_SYSTEM" HERDR_GRAPH_TEST_NET="$SP_NET" HERDR_GRAPH_SERVERS_CHECK=off NO_COLOR=1 bash "$PLUGIN/scripts/servers.sh" "$@" 2>&1); }
spj() { jq -c "$1" "$SP_STATE/servers.json"; }
sp_state() { sp list --json | jq -r --arg i "$1" '.servers[] | select(.id == $i) | "\(.state): \(.why)"'; }
sp_reset() { rm -f "${SP_STATE:?}/servers.json" "${SP_STATE:?}/servers-state.json" "${SP_TMP:?}/win.log"; }
sp_wait() { for _ in $(seq 100); do [ ! -s "$1" ] || return 0; sleep 0.1; done; return 1; }

echo "== servers ports: a server that is not a web page =="
out="$(sp add --type local --id game --port game=4000/udp)"
check_eq "add --port: stored" "ADDED local - game" "$out"
check_eq "a port with its label, host and protocol; no link" '[[{"label":"game","host":"127.0.0.1","port":4000,"proto":"udp"}],[]]' "$(spj '.servers[0] | [.ports, .links]')"
out="$(sp list)"
check "list: the port and its protocol" "local - game  :4000 udp  unknown" "$out"
check "list: host:port, no URL" "  game  127.0.0.1:4000 udp" "$out"
check_absent "nothing that a browser opens" "://" "$out"
check_eq "the same add again changes nothing" "UNCHANGED local - game" "$(sp add --type local --id game --port game=4000/udp)"
sp add --type local --id game --port game=4001/UDP --port admin=0.0.0.0:4002/tcp --link stats=http://localhost:4300 --check admin >/dev/null
check_eq "a known label gets the new port; 0.0.0.0 is stored as this computer; --check names a port" '[["game",4001,"udp",null],["admin",4002,"tcp",true]]' "$(spj '[.servers[0].ports[] | [.label, .port, .proto, .check]]')"
check "list: the ports of the links first" "local - game  :4300 :4001 udp :4002 tcp  " "$(sp list)"
check_eq "servers.json validates against \$defs/serversFile" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def serversFile -f "$PLUGIN/tests/view-schema.jq" "$SP_STATE/servers.json" 2>&1)"
sp port del --type local --id game --label admin >/dev/null
check_eq "port del" '["game"]' "$(spj '[.servers[0].ports[].label]')"
sp port del --type local --id game --label admin >/dev/null
check_rc "port del: no such label exits 6" 6 $?
for p in 4000 4000/icmp 0/udp 70000/udp x/udp "a b:4000/udp" "http://localhost:4000" ":4000/udp"; do
    out="$(sp add --type local --id bad --port "$p")"; rc=$?
    check_rc "refused: --port $p" 2 "$rc"
done
check "... and it says how to write one" "4000/udp" "$out"
sp add --type ephemeral --id here --port 4000/udp >/dev/null
check_rc "ephemeral with a port of this computer only is refused" 2 $?
sp apply <<<'{"servers":[{"type":"local","id":"many","ports":[{"port":4000,"proto":"udp"},{"label":"b","host":"[::1]","port":4001,"proto":"tcp"}]}]}' >/dev/null
check_eq "apply takes ports" '[["port","127.0.0.1",4000],["b","[::1]",4001]]' "$(spj '[.servers[] | select(.id == "many").ports[] | [.label, .host, .port]]')"

echo "== servers ports: the state with a real socket =="
sp_reset
perl -MIO::Socket::INET -e '$u = IO::Socket::INET->new(Proto => "udp", LocalAddr => "127.0.0.1") or die; $t = IO::Socket::INET->new(Listen => 5, LocalAddr => "127.0.0.1") or die; $c = IO::Socket::INET->new(Proto => "udp", LocalAddr => "127.0.0.1") or die; $p = $c->sockport; close $c;
    open F, ">", "$ARGV[0].tmp"; print F join(" ", $u->sockport, $t->sockport, $p), "\n"; close F; rename "$ARGV[0].tmp", $ARGV[0];
    alarm 120; $u->recv($b, 9); open F, ">", "$ARGV[0].got"; print F "a packet\n"; close F; sleep 100' "$SP_TMP/ports" &
SP_PERL=$!
sp_wait "$SP_TMP/ports"
read -r SP_UDP SP_TCP SP_SHUT <"$SP_TMP/ports"
printf '  Proto  Local Address  Foreign Address  State\n  UDP    0.0.0.0:123    *:*\n' >"$SP_TMP/win.txt"
printf 'udp4 0 0 *.123 *.*\n' >"$SP_TMP/mac.txt"
[ "$(uname -s)" != Darwin ] || rm -f "${SP_TMP:?}/bin/netstat"
sp add --type local --id udp --port "$SP_UDP/udp" >/dev/null
sp add --type local --id tcp --port "localhost:$SP_TCP/tcp" >/dev/null
sp add --type local --id shut --port "$SP_SHUT/udp" >/dev/null
sp add --type local --id cross --port "$SP_TCP/udp" >/dev/null
sp check >/dev/null
check "an open UDP socket: up" "up: a program listens on udp port $SP_UDP" "$(sp_state udp)"
check "an open TCP socket: up" "up: " "$(sp_state tcp)"
check "no socket: down" "down: no program listens on udp port $SP_SHUT" "$(sp_state shut)"
check "a TCP socket is no UDP socket" "down: " "$(sp_state cross)"
check_eq "no packet went to the server" "false" "$([ -e "$SP_TMP/ports.got" ] && echo true || echo false)"
check_eq "servers-state.json validates against \$defs/serversState" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def serversState -f "$PLUGIN/tests/view-schema.jq" "$SP_STATE/servers-state.json" 2>&1)"
kill "$SP_PERL" 2>/dev/null; wait "$SP_PERL" 2>/dev/null
sp check --now >/dev/null
check "after the server ended: down" "down: " "$(sp_state udp)"

echo "== servers ports: Linux and Windows beside it (WSL) =="
sp_reset
SP_NET="$SP_TMP/net"
H='  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode'
R='00000000:00000000 00:00000000 00000000  1000        0 1 2'
# udp: 4000 on every address, 4001 on 192.168.1.5 only, 4002 a client that is connected
{ echo "$H"; echo " 1: 00000000:0FA0 00000000:0000 07 $R"; echo " 2: 0501A8C0:0FA1 00000000:0000 07 $R"; echo " 3: 0100007F:0FA2 0100007F:0035 01 $R"; } >"$SP_NET/udp"
{ echo "$H"; echo " 1: 00000000000000000000000001000000:0FA8 00000000000000000000000000000000:0000 07 $R"; echo " 2: 0000000000000000FFFF00000100007F:0FA9 00000000000000000000000000000000:0000 07 $R"; } >"$SP_NET/udp6"
# tcp: 4010 listens, 4011 is a connection
{ echo "$H"; echo " 1: 0100007F:0FAA 00000000:0000 0A $R"; echo " 2: 0100007F:0FAB 0100007F:0050 01 $R"; } >"$SP_NET/tcp"
# Windows, with the words of another language: the columns count, not the state
printf '\nAktive Verbindungen\n\n  Proto  Lokale Adresse  Remoteadresse  Status\n  TCP    0.0.0.0:5001  0.0.0.0:0  ABH\303\226REN\n  TCP    127.0.0.1:5002  127.0.0.1:80  HERGESTELLT\n  TCP    [::1]:5005  [::]:0  ABH\303\226REN\n  UDP    0.0.0.0:5003  *:*\n  UDP    [::]:5004  *:*\n' >"$SP_TMP/win.txt"
for p in 4000 4001 4002 4009 4100; do sp add --type local --id "u$p" --port "$p/udp" >/dev/null; done
for p in 4010 4011 5001 5002 5005; do sp add --type local --id "t$p" --port "localhost:$p/tcp" >/dev/null; done
sp add --type local --id u4008 --port localhost:4008/udp >/dev/null
sp add --type local --id v4008 --port 4008/udp >/dev/null
for p in 5003 5004; do sp add --type local --id "u$p" --port "$p/udp" >/dev/null; done
sp add --type local --id lan --port 192.168.1.5:4001/udp >/dev/null
sp add --type local --id lan-other --port 192.168.1.6:4000/udp >/dev/null
sp add --type staging --id far --port game.example.test:4000/udp >/dev/null
SP_SYSTEM=wsl
sp check >/dev/null
for w in u4000=up u4001=unknown u4002=down u4008=up v4008=unknown u4009=up u4100=down t4010=up t4011=down t5001=up t5002=down t5005=up u5003=up u5004=up lan=up lan-other=unknown far=unknown; do
    check "WSL: ${w%%=*} is ${w#*=}" "${w#*=}: " "$(sp_state "${w%%=*}")"
done
check "it names the side" "(Windows)" "$(sp_state u5003)"
check "down names both sides" "(Linux and Windows)" "$(sp_state u4100)"
check "an address that is not the one given is named" "192.168.1.5" "$(sp_state u4001)"
check_eq "Windows is read once for all of them" "1" "$(wc -l <"$SP_TMP/win.log" | tr -d ' ')"
rm -f "${SP_TMP:?}/win.txt"
sp check --now >/dev/null
check "Windows cannot be read: a port that Linux has not is unknown, and why" "unknown: the sockets of Windows cannot be read" "$(sp_state u4100)"
check "... one that Linux has stays up" "up: " "$(sp_state u4000)"
sp_reset
sp add --type local --id u4000 --port 4000/udp >/dev/null
sp check >/dev/null
check "all found in Linux: up" "up: " "$(sp_state u4000)"
check_eq "... and Windows is not read" "false" "$([ -e "$SP_TMP/win.log" ] && echo true || echo false)"
SP_SYSTEM=linux
printf 'Inter-| Receive\n face |bytes\n    lo: 1 2 3\n' >"$SP_NET/dev"
sp check --now >/dev/null
check "a sandbox with a network of its own: unknown, never up or down" "unknown: the sockets of Linux cannot be read" "$(sp_state u4000)"
rm -f "${SP_NET:?}"/*
sp check --now >/dev/null
check "no socket list: unknown" "unknown: the sockets of Linux cannot be read" "$(sp_state u4000)"

echo "== servers ports: macOS =="
cp "$SP_TMP/mac.sh" "$SP_TMP/bin/netstat"
sp_reset
SP_SYSTEM=macos
cat >"$SP_TMP/mac.txt" <<'TXT'
Active Internet connections (including servers)
Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)
tcp4       0      0  127.0.0.1.4010         *.*                    LISTEN
tcp4       0      0  127.0.0.1.4011         127.0.0.1.80           ESTABLISHED
udp46      0      0  *.4000                 *.*
udp4       0      0  127.0.0.1.4002         127.0.0.1.53
udp6       0      0  ::1.4008               *.*
TXT
for p in 4000/udp 4002/udp 4008/udp 4010/tcp 4011/tcp; do sp add --type local --id "m${p%/*}" --port "localhost:$p" >/dev/null; done
sp check >/dev/null
for w in m4000=up m4002=down m4008=up m4010=up m4011=down; do check "macOS: ${w%%=*} is ${w#*=}" "${w#*=}: " "$(sp_state "${w%%=*}")"; done
SP_SYSTEM="" SP_NET=""
rm -f "${SP_TMP:?}/bin/netstat"
printf '  UDP    0.0.0.0:123    *:*\n' >"$SP_TMP/win.txt"

echo "== servers ports: a server registered before stays as it is =="
sp_reset
old='{"v":1,"servers":[{"type":"local","id":"old","project":"","repo":"","worktree":"","lane":"","version":"v1","until":"","next_item":1,"links":[{"label":"app","url":"http://127.0.0.1:1"}],"items":[]},{"type":"local","id":"bare","project":"","repo":"","worktree":"","lane":"","version":"","until":"","next_item":1,"links":[],"items":[]}]}'
printf '%s\n' "$old" >"$SP_STATE/servers.json"
sp check >/dev/null
check_eq "the file is the same after a check" "$old" "$(cat "$SP_STATE/servers.json")"
check "its state comes from its link" "down: the port refuses the connection" "$(sp_state old)"
check "one with no link and no port" "unknown: no link" "$(sp_state bare)"

echo "== servers ports: run, --pid and end =="
sp_reset
SP_REPO="$SP_TMP/shop"
git init -q -b main "$SP_REPO" && git -C "$SP_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$SP_REPO" worktree add -q "$SP_TMP/wt" -b feat/game
mkdir -p "$SP_REPO/.git/herdr-graph"
printf 'lane: game-lane\nrepo: %s\nstate: working\nbranch: feat/game\n' "$SP_REPO" >"$SP_REPO/.git/herdr-graph/game-lane.yaml"
SP_DIR="$SP_TMP/wt"
cat >"$SP_TMP/server.pl" <<'PERL'
use IO::Socket::INET;
my $u = IO::Socket::INET->new(Proto => "udp", LocalAddr => "127.0.0.1") or die;
$SIG{TERM} = sub { exit 7 };
printf "umask %03o\n", umask; $| = 1;
open F, ">", "$ARGV[0].tmp"; print F $u->sockport, " $$\n"; close F; rename "$ARGV[0].tmp", $ARGV[0];
alarm 60; sleep 60;
PERL
# the port is known only when the server runs, so the entry gets a port that nobody has, then the real one
(umask 022; cd "$SP_DIR" && exec env XDG_STATE_HOME="$SP_TMP/state" PATH="$SP_TMP/bin:$PATH" HERDR_GRAPH_SERVERS_CHECK=off bash "$PLUGIN/scripts/servers.sh" run --id game --port "$SP_SHUT/udp" -- perl "$SP_TMP/server.pl" "$SP_TMP/run" >"$SP_TMP/run.out" 2>"$SP_TMP/run.err") &
SP_RUN=$!
sp_wait "$SP_TMP/run"
read -r SP_UDP SP_PID <"$SP_TMP/run"
check "run: registered before the program starts" "ADDED local - game" "$(cat "$SP_TMP/run.err")"
check_eq "run: the program has its own output, and the umask of the caller" "umask 022" "$(cat "$SP_TMP/run.out")"
check_eq "run: the program is the process that the entry names, with the lane of its checkout" "[$SP_PID,\"game-lane\",\"\"]" "$(spj '.servers[0] | [.pid, .lane, .until]')"
sp check --now >/dev/null
check "its program runs, its port is not open: unknown, never down" "unknown: its program runs, but no program listens on udp port $SP_SHUT" "$(sp_state game)"
sp add --type local --id game --port "$SP_UDP/udp" >/dev/null
sp check >/dev/null
check "its port is open: up" "up: " "$(sp_state game)"
check_eq "servers.json with a pid validates" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def serversFile -f "$PLUGIN/tests/view-schema.jq" "$SP_STATE/servers.json" 2>&1)"
sp item add --type local --id game --text "Two players join" >/dev/null
kill "$SP_PID"; wait "$SP_RUN"; rc=$?
check_rc "run: the exit code of the program" 7 "$rc"
for _ in $(seq 100); do case "$(sp_state game)" in ended*) break ;; esac; sleep 0.1; done
check "the server ended: its entry ended, with no command" "ended: " "$(sp_state game)"
check_eq "... it keeps its checks, and names no process" '[1,null]' "$(spj '.servers[0] | [(.items | length), .pid]')"
perl -e 'alarm 60; sleep 60' & SP_PERL=$!
sp add --type local --id game --pid "$SP_PERL" >/dev/null
check "add --pid: the same server started again, and the old result counts no more" "unknown: not checked yet" "$(sp_state game)"
kill "$SP_PERL"; wait "$SP_PERL" 2>/dev/null
out="$(sp check)"
check "a check ends the entry of a process that is gone" "ENDED local - game" "$out"
sp add --type local --id game >/dev/null
check "a plain add of a local server that ended starts it again" "unknown: not checked yet" "$(sp_state game)"
check_eq "end" "ENDED local - game" "$(sp end --id game)"
check "end: the state" "ended: " "$(sp_state game)"
sp end --id nobody >/dev/null
check_rc "end: no such server exits 6" 6 $?
sp add --type local --id game --pid 99999999 >/dev/null
check_rc "add --pid: no such process is refused" 2 $?
out="$(sp run --id x --port 4000/udp -- no-such-program-here)"; rc=$?
check_rc "run: no such program is refused" 2 "$rc"
check_eq "... and nothing is registered" "0" "$(spj '[.servers[] | select(.id == "x")] | length')"
sp run --id x --port 4000 -- true >/dev/null
check_rc "run: a wrong port starts nothing" 2 $?
sp run --id x --port 4000/udp >/dev/null
check_rc "run: no program is a usage error" 2 $?
printf 'broken' >"$SP_STATE/servers.json"
out="$(sp run --id x --port 4000/udp -- echo started)"
check "run: a list that cannot be written does not stop the program" "started" "$out"
check "... and a line says it" "NOT REGISTERED" "$out"

echo "== servers ports: a report that names a server with its protocol =="
sp_reset
perl -MIO::Socket::INET -e '$u = IO::Socket::INET->new(Proto => "udp", LocalAddr => "127.0.0.1") or die; open F, ">", "$ARGV[0].tmp"; print F $u->sockport, "\n"; close F; rename "$ARGV[0].tmp", $ARGV[0]; alarm 60; sleep 60' "$SP_TMP/rep" &
SP_PERL=$!
sp_wait "$SP_TMP/rep"; read -r SP_UDP <"$SP_TMP/rep"
out="$(printf 'Join 127.0.0.1:%s/udp, not localhost:%s/udp or udp://127.0.0.1:%s\n' "$SP_UDP" "$SP_SHUT" "$SP_UDP" | sp lane-report --repo "$SP_REPO" --lane game-lane)"
check "it is added when its socket is open" "SERVER ADDED local - game-lane  127.0.0.1:$SP_UDP udp" "$out"
check_eq "once" '[["game-lane","udp"]]' "$(spj '[.servers[] | [.lane, .ports[0].proto]]')"
kill "$SP_PERL" 2>/dev/null; wait "$SP_PERL" 2>/dev/null
# the watcher of run ends within 2 s of its program
sleep 2.5
rm -rf "${SP_TMP:?}"
