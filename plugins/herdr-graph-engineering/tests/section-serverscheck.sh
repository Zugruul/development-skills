#!/usr/bin/env bash
# section-serverscheck.sh -- sourced by run-tests.sh; do not run standalone.
# servers.sh check: the state of a server (up, down, unknown), found with a port check or a stub curl,
# only for this computer and the permitted hosts, with no engine loop.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SC_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SC_STATE="$SC_TMP/state/herdr-graph"
mkdir -p "$SC_TMP/plain" "$SC_TMP/bin"
# the stub curl: the last argument is the URL; its host names the answer. Each call is a line of curl.log
cat >"$SC_TMP/bin/curl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SC_LOG"
for u in "$@"; do :; done
h="${u#*://}"; h="${h%%[/:?]*}"
say() { printf '\n%s %s' "$1" "${2:-}"; exit "${3:-0}"; }
case "$h" in
    c[0-9][0-9][0-9].*) say "${h:1:3}" ;;
    same.*) say 302 "http://same.example.test/login" ;;
    other.*) say 302 "https://sign-in.example.test/" ;;
    refused.*) echo "* connect to 192.0.2.1 port 80 failed: Connection refused" >&2; say 000 "" 7 ;;
    noroute.*) echo "* connect to 192.0.2.1 port 80 failed: No route to host" >&2; say 000 "" 7 ;;
    slow.*) say 000 "" 28 ;;
    stream.*) say 200 "" 28 ;;
    noname.*) say 000 "" 6 ;;
    tls.*) say 000 "" 60 ;;
    new.*) if [ ! -e "$SC_LOG.new" ]; then : >"$SC_LOG.new"; HERDR_GRAPH_SERVERS_CHECK=off bash "$SC_SCRIPT" add --type t --id late --link http://c200.example.test/late >/dev/null; fi; say 200 ;;
esac
STUB
chmod +x "$SC_TMP/bin/curl"
export SC_LOG="$SC_TMP/curl.log" SC_SCRIPT="$PLUGIN/scripts/servers.sh"
SC_CHECK=off
sc() { (cd "$SC_TMP/plain" && env XDG_STATE_HOME="$SC_TMP/state" PATH="$SC_TMP/bin:$PATH" HERDR_GRAPH_SERVERS_CHECK="$SC_CHECK" NO_COLOR=1 bash "$SC_SCRIPT" "$@" 2>&1); }
sc_states() { sc list --json | jq -r '.servers[] | "\(.id) \(.state)"'; }
sc_state() { sc list --json | jq -r --arg i "$1" '.servers[] | select(.id == $i) | "\(.state): \(.why)"'; }

# a port that answers and one that refuses, both on this computer
perl -MIO::Socket::INET -e '$s = IO::Socket::INET->new(Listen => 20, LocalAddr => "127.0.0.1") or die; $c = IO::Socket::INET->new(Listen => 1, LocalAddr => "127.0.0.1") or die; $p = $c->sockport; close $c;
    open F, ">", "$ARGV[0].tmp"; print F $s->sockport, " $p\n"; close F; rename "$ARGV[0].tmp", $ARGV[0]; alarm 300; while ($a = $s->accept) { close $a }' "$SC_TMP/ports" &
SC_PERL=$!
for _ in $(seq 100); do [ ! -s "$SC_TMP/ports" ] || break; sleep 0.1; done
read -r SC_OPEN SC_SHUT <"$SC_TMP/ports"

echo "== servers check: each state =="
mkdir -p "$SC_STATE"
for h in c200 c204 c401 c403 c404 c407 c500 c503 same other refused noroute slow stream noname tls; do printf '%s.example.test\n' "$h"; done >"$SC_STATE/servers-allow"
jq -n --arg open "$SC_OPEN" --arg shut "$SC_SHUT" '{servers: ([
    {type: "local", id: "open", links: [{label: "app", url: "http://127.0.0.1:\($open)/x"}]},
    {type: "local", id: "shut", links: [{label: "app", url: "http://127.0.0.1:\($shut)"}]},
    {type: "local", id: "name", links: [{label: "app", url: "http://localhost:\($open)"}]},
    {type: "local", id: "lan", links: [{label: "app", url: "http://192.0.2.10:3000"}]},
    {type: "ephemeral", id: "nolink"},
    {type: "ephemeral", id: "denied", links: [{label: "app", url: "https://no.example.test"}]},
    {type: "ephemeral", id: "gate-down", links: [{label: "app", url: "https://c503.example.test"}, {label: "pull request", url: "https://c200.example.test/12"}]},
    {type: "ephemeral", id: "gate-named", links: [{label: "app", url: "https://c503.example.test"}, {label: "health", url: "https://c200.example.test/ok", check: true}]}]
    + ["c200", "c204", "c401", "c403", "c404", "c407", "c500", "same", "other", "refused", "noroute", "slow", "stream", "noname", "tls"]
      | map(if type == "string" then {type: "ephemeral", id: ., links: [{label: "app", url: "http://\(.).example.test"}]} else . end))}' >"$SC_TMP/in.json"
sc apply <"$SC_TMP/in.json" >/dev/null
check "before a check: unknown" "unknown: not checked yet" "$(sc_state c200)"
sc check >/dev/null
sc_all="$(sc list --json | jq -r '.servers[] | "\(.id)=\(.state): \(.why)"')"
for w in open=up shut=down name=up lan=unknown nolink=unknown denied=unknown gate-down=down gate-named=up c200=up c204=up c401=unknown c403=unknown c404=unknown c407=unknown \
    c500=down same=up other=unknown refused=down noroute=unknown slow=unknown stream=up noname=unknown tls=unknown; do
    check "state of ${w%%=*}: ${w#*=}" "$w:" "$sc_all"
done
check "a host that waits for the user's word is named, with the command" "servers.sh allow no.example.test" "$sc_all"
check_absent "a host that is not permitted is never called" "no.example.test" "$(cat "$SC_LOG")"
check_absent "nor another computer of the network" "192.0.2.10" "$(cat "$SC_LOG")"
check "curl reads no .curlrc (-q first), follows no redirect and has 2 s" "-q " "$(head -1 "$SC_LOG" | cut -c1-3)"
check "... --max-time 2" "--max-time 2" "$(head -1 "$SC_LOG")"
check_absent "... never -L" " -L" "$(cat "$SC_LOG")"

echo "== servers check: when an address is due =="
n="$(wc -l <"$SC_LOG")"
sc check >/dev/null
check_eq "a check within 60 s asks nothing again" "$n" "$(wc -l <"$SC_LOG")"
sc add --type ephemeral --id second --link http://c200.example.test/second >/dev/null
sc check >/dev/null
check_eq "a new address is due at once, alone" "$((n + 1))" "$(wc -l <"$SC_LOG")"
sc add --type ephemeral --id c200 --link http://c500.example.test/changed >/dev/null
check "a changed address does not use the old result" "unknown: not checked yet" "$(sc_state c200)"
sc check >/dev/null
check "and it is due at once" "down" "$(sc_state c200)"
sc allow no.example.test >/dev/null
sc check >/dev/null
check "a host that is permitted now is due at once" "no.example.test" "$(cat "$SC_LOG")"
sc allow --del no.example.test >/dev/null
sc check >/dev/null
check "a host that is not permitted any more is unknown" "not permitted" "$(sc_state denied)"
n="$(wc -l <"$SC_LOG")"
sc check --now >/dev/null
check_eq "--now asks each address again, once" "true" "$([ "$(wc -l <"$SC_LOG")" -ge $((n + 14)) ] && [ "$(wc -l <"$SC_LOG")" -le $((n + 20)) ] && echo true)"
later="$(($(date +%s) + 400))"
check "a result older than 5 min is unknown, with its age" "unknown: last check 6 min ago" "$(HERDR_GRAPH_CLOCK=$later sc_state c500)"

echo "== servers check: an address that is added during a check =="
check_eq "servers-state.json validates against \$defs/serversState" "" "$(jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def serversState -f "$PLUGIN/tests/view-schema.jq" "$SC_STATE/servers-state.json" 2>&1)"
rm -f "${SC_STATE:?}/servers.json" "$SC_LOG" "$SC_LOG.new"
printf 'new.example.test\nc200.example.test\n' >"$SC_STATE/servers-allow"
sc add --type t --id first --link http://new.example.test/ >/dev/null
sc check >/dev/null
check_eq "it is checked by the same command" "first up
late up" "$(sc_states)"

echo "== servers check: more addresses than one argument can hold =="
rm -f "${SC_STATE:?}/servers.json" "${SC_STATE:?}/servers-state.json" "${SC_STATE:?}/servers-allow" "$SC_LOG"
jq -cn '{servers: [range(80) | {type: "t", id: "s\(.)", links: [{label: "app", url: "https://no.example.test/\(.)/\("x" * 1900)"}]}]}' >"$SC_TMP/large.json"
sc apply <"$SC_TMP/large.json" >/dev/null
sc check >/dev/null
check_eq "each address has a result" "80" "$(jq '.results | length' "$SC_STATE/servers-state.json" 2>/dev/null)"
sc check --now >/dev/null
check_eq "also when there are as many old results" "80" "$(jq '.results | length' "$SC_STATE/servers-state.json" 2>/dev/null)"
check_eq "list reads them all" "80" "$(sc list --json | jq '[.servers[] | select(.why | contains("not permitted"))] | length')"
check_eq "nothing was asked" "false" "$([ -e "$SC_LOG" ] && echo true || echo false)"

echo "== servers check: no curl =="
rm -f "${SC_STATE:?}/servers.json" "${SC_STATE:?}/servers-state.json"
echo c200.example.test >"$SC_STATE/servers-allow"
# the PATH of this section with every program but curl
mkdir -p "$SC_TMP/nocurl"
# shellcheck disable=SC2016  # $1 and $@ are of the inner sh
while IFS= read -r d; do
    for f in "$d"/*; do [ ! -x "$f" ] || [ "${f##*/}" = curl ] || [ -e "$SC_TMP/nocurl/${f##*/}" ] || printf '%s\0' "$f"; done
done < <(printf '%s\n' "$PATH" | tr ':' '\n') | xargs -0 sh -c 'd="$1"; shift; ln -sf "$@" "$d/"' _ "$SC_TMP/nocurl"
sc add --type ephemeral --id one --link http://c200.example.test/ >/dev/null
(cd "$SC_TMP/plain" && env XDG_STATE_HOME="$SC_TMP/state" PATH="$SC_TMP/nocurl" bash "$SC_SCRIPT" check >/dev/null 2>&1)
check_eq "the state names the missing program" "unknown: curl is not installed" "$(sc_state one)"
check "the README names it" "\`curl\`" "$(sed -n '/^## What you need/,/^## Clients/p' "$PLUGIN/README.md")"

echo "== servers check: with no engine loop, the commands start it =="
rm -f "${SC_STATE:?}/servers.json" "${SC_STATE:?}/servers-state.json" "${SC_STATE:?}/servers-allow"
SC_CHECK="wait"
sc add --type ephemeral --id zero --link http://c200.example.test/0 >/dev/null
check "add on a computer with no permitted host yet: a state" "servers.sh allow c200.example.test" "$(sc_state zero)"
sc allow c200.example.test >/dev/null
sc add --type ephemeral --id one --link http://c200.example.test/1 >/dev/null
sc link add --type ephemeral --id one --label health --url http://c500.example.test/ --check >/dev/null
check "add, then link add: a state (its host is not permitted yet)" "not permitted" "$(sc_state one)"
sc allow c500.example.test >/dev/null
check "allow: a state" "down" "$(sc_state one)"
sc apply <<<'{"servers":[{"type":"ephemeral","id":"two","links":[{"label":"app","url":"http://c200.example.test/2"}]}]}' >/dev/null
check "apply: a state" "up" "$(sc_state two)"
SC_CHECK=""
sc add --type ephemeral --id three --link http://c200.example.test/3 >/dev/null
for _ in $(seq 150); do [ "$(sc_state three)" = "unknown: not checked yet" ] || break; sleep 0.2; done
check "in the background, as in use: a state" "up" "$(sc_state three)"
for _ in $(seq 50); do [ -d "$SC_STATE/servers-check/.lock" ] || break; sleep 0.1; done
SC_CHECK=off
mkdir -p "$SC_STATE/servers-check/.lock"; echo $$ >"$SC_STATE/servers-check/.lock/pid"
n="$(wc -l <"$SC_LOG")"
sc check --now >/dev/null
check_eq "a second check at the same time ends at once" "$n" "$(wc -l <"$SC_LOG")"
kill "$SC_PERL" 2>/dev/null; wait "$SC_PERL" 2>/dev/null
rm -rf "${SC_TMP:?}"
