#!/usr/bin/env bash
# section-networking.sh -- sourced by run-tests.sh; do not run standalone.
# The monitor-networking preset: the schema check and the list (with its alias), the render per OS,
# the gateway found at render time (ip, route, Get-NetRoute fixtures; no default route is refused),
# ipv6=auto from the IPv6 default route, one ping feeder a target (each: over a names option), the
# DNS reads per resolver (requires: fallbacks), the parse of each read on fixtures, and the traffic
# budget. Hermetic: HERDR_PRESET_TOOL_PATH names the only folder where tools are found, the stub
# tools print fixture files, and no read is run against the network.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/monitors-extended/tests/run-tests.sh" >&2; exit 2; }
echo "== presets: monitor-networking =="

NM=monitor-networking
NM_TMP="$(mktemp -d)"
NM_REPO="$NM_TMP/repo"
NM_FIX="$FIX/networking"
git_repo "$NM_REPO"
mkdir -p "$NM_TMP/home" "$NM_TMP/config" "$NM_TMP/none"

# nm_tools DIR TOOL...: a folder of stub tools. ip prints the route fixtures named by NM_IP4 and
# NM_IP6 (empty: no route); route the macOS fixture; powershell.exe the Get-NetRoute answers of
# NM_PS4 and NM_PS6; ping the fixture NM_PING with the exit code NM_PING_RC; resolvectl and dig
# their fixtures (NM_RESOLVECTL, NM_DIG) and exit codes.
# shellcheck disable=SC2016  # the stubs expand their variables when they run
nm_tools() {
    local d="$1" t
    shift
    mkdir -p "$d"
    for t in "$@"; do
        case "$t" in
            ip) printf '#!/bin/sh\ncase "$*" in *-6*) f="${NM_IP6-%s}" ;; *) f="${NM_IP4-%s}" ;; esac\n[ -z "$f" ] || cat "$f"\n' "$NM_FIX/ip-route6.txt" "$NM_FIX/ip-route4.txt" >"$d/ip" ;;
            route) printf '#!/bin/sh\ncase "$*" in *inet6*) [ -z "${NM_ROUTE6-x}" ] || printf "    gateway: fe80::1%%%%en0\\n" ;; *) cat "${NM_ROUTE-%s}" ;; esac\n' "$NM_FIX/route-macos.txt" >"$d/route" ;;
            powershell.exe) printf '#!/bin/sh\ncrlf() { awk '"'"'{printf "%%s\\r\\n", $0}'"'"' "$@"; }\ncase "$*" in *Resolve-DnsName*) printf "%%s\\r\\n" "${NM_PSDNS-21}" ;; *Get-NetAdapter*) crlf "${NM_PSAD-%s}" ;; *netsh*) crlf "${NM_NETSH-%s}" "${NM_NETSHN-%s}" ;; *::/0*) printf "%%s\\r\\n" "${NM_PS6-1}" ;; *0.0.0.0/0*) printf "%%s\\r\\n" "${NM_PS4-192.0.2.100}" ;; esac\n' "$NM_FIX/ps-adapters.txt" "$NM_FIX/netsh-interfaces.txt" "$NM_FIX/netsh-networks.txt" >"$d/powershell.exe" ;;
            netsh.exe) printf '#!/bin/sh\nawk '"'"'{printf "%%s\\r\\n", $0}'"'"' "${NM_NETSH-%s}"\n' "$NM_FIX/netsh-interfaces.txt" >"$d/netsh.exe" ;;
            tracert.exe) printf '#!/bin/sh\nawk '"'"'{printf "%%s\\r\\n", $0}'"'"' "${NM_TRACERT-%s}"\n' "$NM_FIX/tracert.txt" >"$d/tracert.exe" ;;
            pathping.exe) printf '#!/bin/sh\nawk '"'"'{printf "%%s\\r\\n", $0}'"'"' "${NM_PATHPING-%s}"\n' "$NM_FIX/pathping.txt" >"$d/pathping.exe" ;;
            mtr) printf '#!/bin/sh\ncat "${NM_MTR-%s}"\n' "$NM_FIX/mtr.txt" >"$d/mtr" ;;
            tracepath) printf '#!/bin/sh\ncat "${NM_TRACEPATH-%s}"\n' "$NM_FIX/tracepath.txt" >"$d/tracepath" ;;
            ping.exe) printf '#!/bin/sh\nawk '"'"'{printf "%%s\\r\\n", $0}'"'"' "$NM_PINGX"\nexit "${NM_PINGX_RC:-0}"\n' >"$d/ping.exe" ;;
            ping6) printf '#!/bin/sh\ncat "$NM_PING"\nexit "${NM_PING_RC:-0}"\n' >"$d/ping6" ;;
            system_profiler) printf '#!/bin/sh\ncat "${NM_SP-%s}"\n' "$NM_FIX/system-profiler-wifi.txt" >"$d/system_profiler" ;;
            netstat) printf '#!/bin/sh\ncat "${NM_NETSTAT-%s}"\n' "$NM_FIX/netstat-ib-macos.txt" >"$d/netstat" ;;
            netstat.exe) printf '#!/bin/sh\nprintf "Interface Statistics\\r\\n"\n' >"$d/netstat.exe" ;;
            traceroute) printf '#!/bin/sh\ncat "${NM_TRACEROUTE-%s}"\n' "$NM_FIX/traceroute-macos.txt" >"$d/traceroute" ;;
            nmcli) printf '#!/bin/sh\ncat "${NM_NMCLI-%s}"\n' "$NM_FIX/nmcli-wifi.txt" >"$d/nmcli" ;;
            ping) printf '#!/bin/sh\ncat "$NM_PING"\nexit "${NM_PING_RC:-0}"\n' >"$d/ping" ;;
            resolvectl) printf '#!/bin/sh\ncat "${NM_RESOLVECTL-%s}"\nexit "${NM_RESOLVECTL_RC:-0}"\n' "$NM_FIX/resolvectl.txt" >"$d/resolvectl" ;;
            dig) printf '#!/bin/sh\ncat "${NM_DIG-%s}"\nexit "${NM_DIG_RC:-0}"\n' "$NM_FIX/dig.txt" >"$d/dig" ;;
        esac
        chmod +x "$d/$t"
    done
}
NM_ALL="$NM_TMP/all"
nm_tools "$NM_ALL" ip route powershell.exe ping resolvectl dig nmcli mtr tracepath
# NM_WIN: the tools of NM_ALL and those of a Windows host (WSL interop, Git Bash)
NM_WIN="$NM_TMP/win"
nm_tools "$NM_WIN" ip route powershell.exe ping resolvectl dig netsh.exe tracert.exe pathping.exe ping.exe netstat.exe
# NM_MAC: the tools of a Mac (no mtr: the per-hop read falls back to traceroute)
NM_MAC="$NM_TMP/mac"
nm_tools "$NM_MAC" route ping ping6 dig system_profiler netstat traceroute
NM_NODIG="$NM_TMP/nodig"
nm_tools "$NM_NODIG" ip resolvectl
NM_IPONLY="$NM_TMP/iponly"
nm_tools "$NM_IPONLY" ip
NM_TP="$NM_TMP/tracepath"
nm_tools "$NM_TP" ip tracepath
NM_TR="$NM_TMP/traceroute"
nm_tools "$NM_TR" ip traceroute
# NM_WINL: a WSL host with the Windows tools and the Linux path tools
NM_WINL="$NM_TMP/winl"
nm_tools "$NM_WINL" ip route powershell.exe ping resolvectl dig netsh.exe tracert.exe pathping.exe tracepath mtr

# nm TOOLPATH ARGS...: preset.sh with the tools of TOOLPATH only
nm() {
    local tp="$1"
    shift
    (cd "$NM_REPO" && env HOME="$NM_TMP/home" XDG_CONFIG_HOME="$NM_TMP/config" HERDR_PRESET_NOW=1796083200 \
        HERDR_PRESET_TOOL_PATH="$tp" HERDR_PRESET_ROOT="${NM_ROOT_DIR:-$NM_TMP/none}" PATH="$tp:$PATH" bash "$PLUGIN/scripts/preset.sh" "$@")
}
nm_probes() { jq -r '.probes' <<<"$1" | yq -o=json -I=0 '.probes'; }
nm_read() { nm_probes "$1" | jq -r --arg n "$2" '.[] | select(.name == $n) | .read'; }
nm_names() { nm_probes "$1" | jq -c '[.[].name]'; }
nm_feeder() { jq -c --arg s "$2" '.feeders[] | select(.stream == $s)' <<<"$1"; }
nm_ondemand() { jq -r --arg n "$2" '.on_demand[]? | select(.name == $n) | .read' <<<"$1"; }
nm_fstreams() { jq -c '[.feeders[].stream | select(startswith("ping"))]' <<<"$1"; }
nm_feeders() { jq -c '[.feeders[].stream]' <<<"$1"; }
# nm_run READ: the read (without cmd:) with the stub tools of NM_ALL first on PATH
nm_run() { PATH="$NM_ALL:$PATH" bash -c "${1#cmd: }" 2>&1; }
nm_runw() { PATH="$NM_WIN:$PATH" bash -c "${1#cmd: }" 2>&1; }
nm_runm() { PATH="$NM_MAC:$PATH" bash -c "${1#cmd: }" 2>&1; }

# --- test 1: the schema check, the list and the alias ---
check "check: the plugin preset $NM passes the schema" "PRESET OK $NM" "$(nm "$NM_ALL" check "$PLUGIN/presets/$NM.yaml" 2>&1)"
out="$(nm "$NM_ALL" list 2>&1)"
check "list: names $NM from the plugin" "$NM	plugin	" "$out"
check "list: shows the alias monitor-net" "(also: monitor-net)" "$(grep "^$NM	" <<<"$out")"
check "render: the alias monitor-net renders the preset" '"monitor-networking"' "$(nm "$NM_ALL" render monitor-net --os linux 2>&1 | jq -c '.lane')"

# --- test 2: the render per OS ---
for os in linux wsl macos windows; do
    j="$(nm "$NM_ALL" render "$NM" --os "$os" 2>&1)"
    check_rc "render ($os): one JSON object" 0 "$(jq -e 'type == "object"' <<<"$j" >/dev/null 2>&1; echo $?)"
    all="$(jq -r '[.inputs.targets, .probes, .idea, (.feeders | tostring), (.streams | tostring)] | join("\n")' <<<"$j")"
    left="$(grep -oE '\{[a-z_]+\}' <<<"$all" | sort -u | tr '\n' ' ')"
    check_eq "render ($os): no placeholder is left" "" "$left"
    case "$os" in macos) tg="netstat -i -n -b" ;; windows) tg="netstat.exe -e" ;; *) tg="cat '/proc/net/dev'" ;; esac
    check "render ($os): the target reads the interface counters (no ping in the lane targets)" "$tg" "$(jq -r '.inputs.targets' <<<"$j")"
    check_eq "render ($os): one target" "1" "$(jq -r '.inputs.targets' <<<"$j" | awk -F'; ' '{print NF}')"
    check_absent "render ($os): the target pings nothing" "ping" "$(jq -r '.inputs.targets' <<<"$j")"
    check "render ($os): until defaults to 24 h from the start" "time 2026-12-02T00:00:00Z" "$(jq -r '.inputs.until' <<<"$j")"
done
jl="$(nm "$NM_ALL" render "$NM" --os linux)"
jw="$(nm "$NM_WIN" render "$NM" --os wsl)"
jm="$(nm "$NM_MAC" render "$NM" --os macos)"
jx="$(nm "$NM_WIN" render "$NM" --os windows)"
for p in "linux:$jl" "wsl:$jw"; do
    os="${p%%:*}" j="${p#*:}"
    check_eq "render ($os): a feeder for the gateway, each internet target and each IPv6 target" '["ping-gw","ping-t1","ping-t2","ping-t3","ping6-t1","ping6-t2"]' "$(nm_fstreams "$j")"
    check "render ($os): the gateway probe reads the default route" "ip route show default" "$(nm_read "$j" gateway)"
    check "render ($os): the system resolver is asked without its cache" "resolvectl query --cache=no github.com" "$(nm_read "$j" dns-system)"
    check "render ($os): each resolver server is asked with dig" "dig +tries=1 +time=2 @1.1.1.1 github.com" "$(nm_read "$j" dns-1)"
    check "render ($os): the second resolver server" "@8.8.8.8" "$(nm_read "$j" dns-2)"
    check_absent "render ($os): no getent (it reads a cache)" "getent" "$(nm_probes "$j")"
done
check "render (linux): the gateway feeder pings the gateway found at render time" "ping -n -c 5 -i 0.5 -W 2 192.0.2.1" "$(nm_feeder "$jl" ping-gw | jq -r '.read')"
check "render (linux): t1 pings the first internet target" "ping -n -c 5 -i 0.5 -W 2 1.1.1.1" "$(nm_feeder "$jl" ping-t1 | jq -r '.read')"
check "render (linux): t3 pings the third internet target" "ping -n -c 5 -i 0.5 -W 2 9.9.9.9" "$(nm_feeder "$jl" ping-t3 | jq -r '.read')"
check "render (linux): the IPv6 feeder pings with -6" "ping -6 -n -c 5 -i 0.5 -W 2 2606:4700:4700::1111" "$(nm_feeder "$jl" ping6-t1 | jq -r '.read')"
check_eq "render (linux): a ping feeder runs every 30 s" "30" "$(nm_feeder "$jl" ping-t1 | jq -r '.every')"
check_eq "render (linux): every is a number" "number" "$(nm_feeder "$jl" ping-t1 | jq -r '.every | type')"
check_eq "render (linux): an IPv6 feeder runs every 60 s" "60" "$(nm_feeder "$jl" ping6-t1 | jq -r '.every')"
check_eq "render (linux): a ping feeder pushes name=value lines" "lines" "$(nm_feeder "$jl" ping-t1 | jq -r '.as')"
check "render (linux): the stream of t2 names its target" "8.8.8.8" "$(jq -c '.streams[] | select(.id == "ping-t2")' <<<"$jl")"
check_eq "render (linux): the per-target streams are fed by their feeder" "feeder" "$(jq -r '.streams[] | select(.id == "ping-t1") | .mode' <<<"$jl")"
check_eq "render (linux): the ping stream is the agent's (loss and RTT per target at each check)" "agent" "$(jq -r '.streams[] | select(.id == "ping") | .mode' <<<"$jl")"
check "render (linux): every ping read needs the user's approval once" "ping -n -c 5 -i 0.5 -W 2 192.0.2.1" "$(jq -r '.approvals | join("\n")' <<<"$jl")"
check "render (linux): the resolvectl read needs the user's approval once" "resolvectl query --cache=no github.com" "$(jq -r '.approvals | join("\n")' <<<"$jl")"
check "render (linux): the checks name the gateway" "192.0.2.1" "$(jq -r '.idea' <<<"$jl")"
# --- step 5: macOS and Windows (Git Bash) ---
check_eq "render (macos): a feeder for the gateway, each internet target and each IPv6 target" '["ping-gw","ping-t1","ping-t2","ping-t3","ping6-t1","ping6-t2"]' "$(nm_fstreams "$jm")"
check_eq "render (windows): a feeder for the gateway, each internet target and each IPv6 target" '["ping-gw","ping-t1","ping-t2","ping-t3","ping6-t1","ping6-t2"]' "$(nm_fstreams "$jx")"
check "render (macos): ping -W is in ms" "ping -n -c 5 -i 0.5 -W 2000 192.0.2.254" "$(nm_feeder "$jm" ping-gw | jq -r '.read')"
check "render (macos): IPv6 with ping6" "ping6 -n -c 5 -i 1 2606:4700:4700::1111" "$(nm_feeder "$jm" ping6-t1 | jq -r '.read')"
# finding 2: macOS ping6 refuses an interval under 1 s to a non-root user
rd6="$(nm_feeder "$jm" ping6-t1 | jq -r '.read')"
check_eq "render (macos): ping6 takes no -i under 1 s" "ok" "$(grep -oE ' -i [0-9.]+' <<<"$rd6" | awk '{print ($2 + 0 >= 1) ? "ok" : "under 1 s: " $2}')"
check_eq "render (macos): a ping6 sample with no reply (4 s + 10 s wait) fits the limit" "20" "$(nm_feeder "$jm" ping6-t1 | jq -r '.limit')"
idm="$(jq -r '.idea' <<<"$jm")"
check "checks (finding 6): on macOS the agent pushes the wifi stream" "On macOS no feeder runs: push one point a check to the wifi stream" "$idm"
check "checks (finding 6): no BSSID on macOS, a roam is a channel change" "a roam there is a channel change only" "$idm"
check "streams (finding 6): the wifi stream names the macOS source" "system_profiler" "$(jq -c '.streams[] | select(.id == "wifi")' <<<"$jm")"
check "checks (finding 7): on macOS an mtu probe in state error is the MTU fact" "an mtu probe in state error is the same MTU fact" "$idm"
check "checks: isp-hop and path-N only when rendered" "when path-N is rendered" "$idm"
check "render (windows): ping.exe, -w in ms" "ping.exe -n 5 -w 2000 192.0.2.100" "$(nm_feeder "$jx" ping-gw | jq -r '.read')"
check "render (windows): IPv6 with ping.exe -6" "ping.exe -6 -n 5 -w 2000 2606:4700:4700::1111" "$(nm_feeder "$jx" ping6-t1 | jq -r '.read')"
check "render (windows): every ping.exe read needs the user's approval once" "ping.exe -n 5 -w 2000 1.1.1.1" "$(jq -r '.approvals | join("\n")' <<<"$jx")"
check "render (macos): the target read needs the user's approval once" "netstat -i -n -b" "$(jq -r '.approvals | join("\n")' <<<"$jm")"
check "render (windows): the target read needs the user's approval once" "netstat.exe -e" "$(jq -r '.approvals | join("\n")' <<<"$jx")"
check_absent "render (linux): no macOS or Windows target approval" "netstat" "$(jq -r '.approvals | join("\n")' <<<"$jl")"
for p in "macos:$jm" "windows:$jx"; do
    os="${p%%:*}" j="${p#*:}"
    check_eq "render ($os): no platform n/a probe" "" "$(nm_read "$j" platform)"
    check_absent "render ($os): no resolvectl read" "resolvectl" "$(nm_probes "$j")"
    check_absent "render ($os): no Linux ping (-W 2 in s)" "-W 2 " "$(jq -r '.feeders | tostring' <<<"$j")"
    check_absent "render ($os): no /proc or /sys read" "/proc/net/wireless" "$(jq -r '.probes, (.feeders | tostring)' <<<"$j")"
done
# ping parse: macOS
rd="$(nm_feeder "$jm" ping-gw | jq -r '.read')"
check_eq "ping parse (macos): 0% loss with RTT" "loss=0 min=1.620 avg=2.100 max=3.010" "$(NM_PING="$NM_FIX/ping-macos-0.txt" nm_runm "$rd")"
check_eq "ping parse (macos): 20.0% loss is loss=20" "loss=20 min=17.600 avg=116.800 max=345.800" "$(NM_PING="$NM_FIX/ping-macos-20.txt" nm_runm "$rd")"
check_eq "ping parse (macos): 100% loss (ping exits 2) is loss=100" "loss=100" "$(NM_PING="$NM_FIX/ping-macos-100.txt" NM_PING_RC=2 nm_runm "$rd")"
check_eq "ping6 parse (macos): the same form" "loss=0 min=18.100 avg=19.200 max=21.000" "$(NM_PING="$NM_FIX/ping6-macos-0.txt" nm_runm "$(nm_feeder "$jm" ping6-t1 | jq -r '.read')")"
check "checks: macOS ping exits 2 on no reply (the exit-2 rule counts it as loss)" "macOS ping exits 2 when no reply comes" "$(jq -r '.idea' <<<"$jm")"
# ping parse: Windows ping.exe (reply lines with a time; Destination host unreachable is lost)
rd="$(nm_feeder "$jx" ping-gw | jq -r '.read')"
check_eq "ping parse (windows): 0% loss with RTT" "loss=0 min=17 avg=19.0 max=21" "$(NM_PINGX="$NM_FIX/ping-windows-0.txt" nm_runw "$rd")"
check_eq "ping parse (windows): 20% loss, time<1ms counts as 1" "loss=20 min=1 avg=2.0 max=3" "$(NM_PINGX="$NM_FIX/ping-windows-20.txt" nm_runw "$rd")"
check_eq "ping parse (windows): all lost (exit 1) is loss=100" "loss=100" "$(NM_PINGX="$NM_FIX/ping-windows-lost.txt" NM_PINGX_RC=1 nm_runw "$rd")"
check_eq "ping parse (windows): Destination host unreachable counts as lost, not as Received" "loss=100" "$(NM_PINGX="$NM_FIX/ping-windows-unreachable.txt" nm_runw "$rd")"
check_eq "ping parse (windows): another display language with replies" "loss=20 min=18 avg=20.0 max=22" "$(NM_PINGX="$NM_FIX/ping-windows-de.txt" nm_runw "$rd")"
check_eq "ping parse (windows): another display language, all lost, gives n/a" "n/a: ping.exe output not understood (display language)" "$(NM_PINGX="$NM_FIX/ping-windows-de-lost.txt" NM_PINGX_RC=1 nm_runw "$rd")"
check_eq "ping6 parse (windows): IPv6 replies have no TTL" "loss=0 min=18 avg=19.4 max=21" "$(NM_PINGX="$NM_FIX/ping6-windows-0.txt" nm_runw "$(nm_feeder "$jx" ping6-t1 | jq -r '.read')")"
# gateway and DNS
check "gateway (macos): route -n get default" "route -n get default" "$(nm_read "$jm" gateway)"
check "gateway (macos) parse: the gateway and the interface" "gateway: 192.0.2.254" "$(nm_runm "$(nm_read "$jm" gateway)")"
check "gateway (windows): Get-NetRoute" "Get-NetRoute -DestinationPrefix 0.0.0.0/0" "$(nm_read "$jx" gateway)"
check "gateway (windows) parse" "192.0.2.100" "$(nm_runw "$(nm_read "$jx" gateway)")"
check "gateway6 (windows): Get-NetRoute ::/0" "Get-NetRoute -DestinationPrefix ::/0" "$(nm_read "$jx" gateway6)"
check "dns (macos): the system resolver with dig" "dig +tries=1 +time=2 github.com" "$(nm_read "$jm" dns-system)"
check_eq "dns parse (macos): the query time in ms" "18" "$(nm_runm "$(nm_read "$jm" dns-system)")"
check "dns (macos): a server with dig" "dig +tries=1 +time=2 @1.1.1.1 github.com" "$(nm_read "$jm" dns-1)"
check "dns (windows): Resolve-DnsName to the server, no hosts file, no cache" "Resolve-DnsName -Name github.com -Server 1.1.1.1 -Type A -DnsOnly -NoHostsFile -QuickTimeout" "$(nm_read "$jx" dns-1)"
check "dns (windows): the system resolver is the first DNS server of the host, asked directly" "Get-DnsClientServerAddress" "$(nm_read "$jx" dns-system)"
check_eq "dns parse (windows): the query time in ms" "21" "$(nm_runw "$(nm_read "$jx" dns-1)")"
check "dns (windows): the query time is tested against dns_ms" '"test":"< 500"' "$(nm_probes "$jx" | jq -c '.[] | select(.name == "dns-1")')"
check_eq "dns (windows, windows_host=false): no PowerShell DNS read" "" "$(nm_read "$(nm "$NM_WIN" render "$NM" --os windows --set windows_host=false)" dns-1)"
# Wi-Fi, neighbours and adapters
check "wifi (macos): system_profiler" "system_profiler SPAirPortDataType" "$(nm_read "$jm" wifi)"
check_eq "wifi parse (macos): the current network" "state=connected signal=-58 noise=-92 channel=36 band=5 width=80 tx=576 phy=802.11ax" "$(nm_runm "$(nm_read "$jm" wifi)")"
check_eq "wifi parse (macos): Wi-Fi off" "state=off" "$(NM_SP="$NM_FIX/system-profiler-wifi-off.txt" nm_runm "$(nm_read "$jm" wifi)")"
check_eq "neighbours parse (macos): the same form, the strongest in dBm" "channel=36 same=1 overlap=1 others=3 strongest=-49 dBm channel 36" "$(nm_runm "$(nm_read "$jm" wifi-neighbours)")"
check "neighbours (macos): every 30 min (system_profiler is slow)" '"every":1800' "$(nm_probes "$jm" | jq -c '.[] | select(.name == "wifi-neighbours")')"
check_eq "wifi (macos): no feeder (the agent pushes the wifi stream)" "agent" "$(jq -r '.streams[] | select(.id == "wifi") | .mode' <<<"$jm")"
check "wifi (windows): the netsh feeder" "netsh.exe wlan show interfaces" "$(nm_feeder "$jx" wifi | jq -r '.read')"
check "wifi (windows): the netsh probe" "netsh.exe wlan show interfaces" "$(nm_read "$jx" wifi)"
check "adapters (windows): Get-NetAdapter" "Get-NetAdapter" "$(nm_read "$jx" win-adapters)"
check_eq "adapters parse (macos): the error counters of the link row, lo0 left out" "en0 ierrs=3 oerrs=0
utun0 ierrs=0 oerrs=0" "$(nm_runm "$(nm_read "$jm" adapters)")"
# path: the ISP hop, the per-hop read and MTU
check "isp-hop (macos): traceroute, 4 hops, one query" "traceroute -n -m 4 -q 1 -w 1 8.8.8.8" "$(nm_read "$jm" isp-hop)"
check_eq "traceroute parse (macos): the ISP hop" "isp_hop=100.64.0.1 hop=3" "$(nm_runm "$(nm_read "$jm" isp-hop)")"
check "isp-hop (windows): tracert.exe" "tracert.exe -d -h 4" "$(nm_read "$jx" isp-hop)"
check "path (macos, no mtr): traceroute, 3 queries a hop" "traceroute -n -m 12 -q 3 -w 1 1.1.1.1" "$(nm_ondemand "$jm" path-1)"
check_eq "path (macos, no mtr): one read a target" '["path-1","path-2","path-3"]' "$(jq -c '[.on_demand[].name]' <<<"$jm")"
check_eq "traceroute path parse (macos): the loss per hop from the * answers" "loss from hop 3 203.0.113.5 33% to the end (last hop 33%)
hop=1 loss=0 addr=192.168.50.1
hop=2 loss=0 addr=100.64.0.1
hop=3 loss=33 addr=203.0.113.5
hop=4 loss=33 addr=8.8.8.8" "$(NM_TRACEROUTE="$NM_FIX/traceroute-macos-path.txt" nm_runm "$(nm_ondemand "$jm" path-1)")"
check "path (macos, mtr installed): mtr" "mtr -r -w -n -c 10 -i 1 1.1.1.1" "$(nm_ondemand "$(nm "$NM_ALL" render "$NM" --os macos)" path-1)"
check "path (windows): pathping.exe" "pathping.exe -n -h 12" "$(nm_ondemand "$jx" path-1)"
jxm="$(nm "$NM_WIN" render "$NM" --os windows --set mtu_check=true)"
check "mtu (windows): ping.exe -f -l 1472" "ping.exe -f -l 1472 -n 2 -w 2000 1.1.1.1" "$(nm_read "$jxm" mtu)"
check_eq "mtu parse (windows): fragmentation needed is fail" "fail: 1500-byte packets do not pass with DF set (fragmentation needed: an MTU under 1500 on the path)" "$(NM_PINGX="$NM_FIX/ping-windows-mtu.txt" NM_PINGX_RC=1 nm_runw "$(nm_read "$jxm" mtu)")"
check_eq "mtu parse (windows): replies are ok" "ok: 1500-byte packets pass" "$(NM_PINGX="$NM_FIX/ping-windows-0.txt" nm_runw "$(nm_read "$jxm" mtu)")"
jmm="$(nm "$NM_MAC" render "$NM" --os macos --set mtu_check=true)"
check "mtu (macos): ping -D" "ping -D -s 1472 -c 2 -W 2000 1.1.1.1" "$(nm_read "$jmm" mtu)"
check_eq "mtu parse (macos): replies are ok" "ok: 1500-byte packets pass" "$(NM_PING="$NM_FIX/ping-macos-0.txt" nm_runm "$(nm_read "$jmm" mtu)")"
check_eq "mtu: one mtu probe a platform" '["mtu"]' "$(nm_names "$jmm" | jq -c '[.[] | select(. == "mtu")]')"
check_eq "mtu: one mtu probe on wsl (the Linux read)" '["mtu"]' "$(nm_names "$(nm "$NM_WIN" render "$NM" --os wsl --set mtu_check=true)" | jq -c '[.[] | select(. == "mtu")]')"
# budget on macOS and Windows: the same packet rate
for p in "macos:$jm" "windows:$jx"; do
    os="${p%%:*}" j="${p#*:}"
    reads="$(jq -r '[.feeders[].read, (.probes | tostring)] | join("\n")' <<<"$j")"
    for w in ' -f ' speedtest iperf curl wget ' -s 1472' ' -l '; do
        check_absent "budget ($os): no read holds $w" "$w" "$reads"
    done
done
# requires: fallbacks
jn="$(nm "$NM_NODIG" render "$NM" --os linux)"
check "render (no dig): a resolver server says n/a: dig is not installed" "n/a: dig is not installed" "$(nm_read "$jn" dns-1)"
check "render (no dig): the system resolver still uses resolvectl" "resolvectl query --cache=no" "$(nm_read "$jn" dns-system)"
check_absent "render (no dig): no dig read needs an approval" "dig " "$(jq -r '.approvals | join("\n")' <<<"$jn")"
ji="$(nm "$NM_IPONLY" render "$NM" --os linux)"
check "render (no resolvectl): the system resolver says n/a: resolvectl is not installed" "n/a: resolvectl is not installed" "$(nm_read "$ji" dns-system)"
check "render (no ping): the ping feeders still render (ping is checked at run time by the feeder)" "ping-t1" "$(nm_fstreams "$ji")"
jd="$(nm "$NM_ALL" render "$NM" --os linux --set dns_system=false --set dns_servers=)"
check_eq "render (dns_system=false, no servers): no DNS probe" "[]" "$(nm_names "$jd" | jq -c '[.[] | select(startswith("dns"))]')"
j1="$(nm "$NM_ALL" render "$NM" --os linux --set internet=1.0.0.1 --set ipv6=false)"
check_eq "render (internet=one host): one internet feeder" '["ping-gw","ping-t1"]' "$(nm_fstreams "$j1")"
check_eq "render (internet=one host): the streams follow the feeders" '["ping-gw","ping-t1"]' "$(jq -c '[.streams[].id | select(startswith("ping-") or startswith("ping6-"))]' <<<"$j1")"
jh="$(nm "$NM_ALL" render "$NM" --os linux --set isp_hop=198.51.100.1 --set ipv6=false)"
check "render (isp_hop set): a feeder pings the ISP hop" "ping -n -c 5 -i 0.5 -W 2 198.51.100.1" "$(nm_feeder "$jh" ping-isp | jq -r '.read')"
check_eq "render (isp_hop empty, the default): no ISP hop feeder" "" "$(nm_feeder "$jl" ping-isp)"

# --- test 3: the gateway found at render time ---
check "gateway=auto (macos): from route -n get default" "192.0.2.254" "$(jq -r '.idea' <<<"$jm")"
check "gateway=auto (windows): from Get-NetRoute" "192.0.2.100" "$(jq -r '.idea' <<<"$jx")"
out="$(NM_IP4="" nm "$NM_ALL" render "$NM" --os linux 2>&1)"; rc=$?
check_rc "gateway=auto, no IPv4 default route: refused" 2 "$rc"
check "gateway=auto, no IPv4 default route: says why and what to set" "REFUSED gateway=auto: no IPv4 default route" "$out"
check "gateway=auto, no IPv4 default route: names the option to set" "gateway=ADDRESS" "$out"
out="$(NM_IP4="" nm "$NM_ALL" render "$NM" --os linux --set gateway=192.0.2.9 2>&1)"
check "gateway set: used as it is, with no default route" "ping -n -c 5 -i 0.5 -W 2 192.0.2.9" "$(nm_feeder "$out" ping-gw | jq -r '.read')"
out="$(nm "$NM_TMP/none" render "$NM" --os linux 2>&1)"; rc=$?
check_rc "gateway=auto, no ip tool: refused" 2 "$rc"
check "gateway=auto, no ip tool: says the tool is missing" "ip is not installed" "$out"
out="$(NM_ROUTE=/dev/null nm "$NM_ALL" render "$NM" --os macos 2>&1)"; rc=$?
check_rc "gateway=auto (macos), no default route: refused" 2 "$rc"
out="$(NM_PS4="" nm "$NM_ALL" render "$NM" --os windows 2>&1)"; rc=$?
check_rc "gateway=auto (windows), no default route: refused" 2 "$rc"
out="$(nm "$NM_ALL" render "$NM" --os linux --set 'gateway=192.0.2.1,192.0.2.2' 2>&1)"; rc=$?
check_rc "gateway: one address only" 2 "$rc"
check "gateway: one address only, says the limit" "at most 1" "$out"

# --- test 4: ipv6=auto ---
out="$(NM_IP6="" nm "$NM_ALL" render "$NM" --os linux 2>&1)"
check_eq "ipv6=auto, no IPv6 default route: no IPv6 feeder" '["ping-gw","ping-t1","ping-t2","ping-t3"]' "$(nm_fstreams "$out")"
check_eq "ipv6=auto, no IPv6 default route: no ping6 stream" "" "$(jq -r '.streams[].id | select(startswith("ping6"))' <<<"$out")"
out="$(NM_IP6="" nm "$NM_ALL" render "$NM" --os linux --set ipv6=true 2>&1)"
check "ipv6=true: IPv6 feeders with no IPv6 default route" "ping6-t1" "$(nm_fstreams "$out")"
check_eq "ipv6=false: no IPv6 feeder with an IPv6 default route" '["ping-gw","ping-t1","ping-t2","ping-t3"]' "$(nm_fstreams "$(nm "$NM_ALL" render "$NM" --os linux --set ipv6=false)")"
check "ipv6=auto (macos): from route -n get -inet6 default" "IPv6 at render time: ipv6=true" "$(jq -r '.idea' <<<"$jm")"
out="$(NM_ROUTE6="" nm "$NM_ALL" render "$NM" --os macos 2>&1)"
check "ipv6=auto (macos), no IPv6 route: off" "IPv6 at render time: ipv6=false" "$(jq -r '.idea' <<<"$out")"
out="$(NM_PS6=0 nm "$NM_ALL" render "$NM" --os windows 2>&1)"
check "ipv6=auto (windows), no ::/0 route: off" "IPv6 at render time: ipv6=false" "$(jq -r '.idea' <<<"$out")"
check "ipv6=auto (windows), a ::/0 route: on" "IPv6 at render time: ipv6=true" "$(jq -r '.idea' <<<"$jx")"
out="$(nm "$NM_ALL" render "$NM" --os linux --set ipv6=maybe 2>&1)"; rc=$?
check_rc "ipv6: true, false or auto" 2 "$rc"

# --- the reads on fixtures (no network) ---
rd="$(nm_feeder "$jl" ping-gw | jq -r '.read')"
check_eq "ping parse: 0% loss with RTT" "loss=0 min=1.620 avg=2.100 max=3.010" "$(NM_PING="$NM_FIX/ping-linux-0.txt" nm_run "$rd")"
check_eq "ping parse: 20% loss with RTT" "loss=20 min=17.600 avg=91.800 max=345.800" "$(NM_PING="$NM_FIX/ping-linux-20.txt" nm_run "$rd")"
check_eq "ping parse: 100% loss (ping exits 1) is loss=100, not an error" "loss=100" "$(NM_PING="$NM_FIX/ping-linux-100.txt" NM_PING_RC=1 nm_run "$rd")"
check_eq "ping parse: unreachable with errors is loss=100" "loss=100" "$(NM_PING="$NM_FIX/ping-linux-unreachable.txt" NM_PING_RC=1 nm_run "$rd")"
check_eq "ping parse: no summary gives n/a" "n/a: ping gave no summary line" "$(NM_PING=/dev/null NM_PING_RC=2 nm_run "$rd")"
check_eq "ping6 parse: the same form" "loss=0 min=18.100 avg=19.200 max=21.000" "$(NM_PING="$NM_FIX/ping6-linux-0.txt" nm_run "$(nm_feeder "$jl" ping6-t1 | jq -r '.read')")"
check_eq "dns parse: resolvectl gives the query time in ms" "23.4" "$(nm_run "$(nm_read "$jl" dns-system)")"
check_eq "dns parse: a failed resolvectl query is fail" "fail: no answer" "$(NM_RESOLVECTL="$NM_FIX/resolvectl-fail.txt" NM_RESOLVECTL_RC=1 nm_run "$(nm_read "$jl" dns-system)")"
check_eq "dns parse: dig gives the query time in ms" "18" "$(nm_run "$(nm_read "$jl" dns-1)")"
check_eq "dns parse: a dig timeout is fail" "fail: no answer" "$(NM_DIG="$NM_FIX/dig-timeout.txt" NM_DIG_RC=9 nm_run "$(nm_read "$jl" dns-1)")"
check_eq "dns parse: a dig SERVFAIL answer is fail, not its query time" "fail: SERVFAIL" "$(NM_DIG="$NM_FIX/dig-servfail.txt" nm_run "$(nm_read "$jl" dns-1)")"
check_eq "dns parse: a dig NXDOMAIN answer is fail, not its query time" "fail: NXDOMAIN" "$(NM_DIG="$NM_FIX/dig-nxdomain.txt" nm_run "$(nm_read "$jl" dns-1)")"
check_eq "dns parse: a dig NOERROR answer with no record is fail" "fail: no answer" "$(NM_DIG="$NM_FIX/dig-nodata.txt" nm_run "$(nm_read "$jl" dns-1)")"
pr="$(nm_probes "$jl" | jq -c '.[] | select(.name == "dns-system")')"
check "dns: the query time is tested against dns_ms" '"test":"< 500"' "$pr"
check "dns: the ms value is parsed" '"parse":"regex:^([0-9.]+)' "$pr"

# --- tests 6 and 7: Wi-Fi and adapters (netsh, /proc/net/wireless, nmcli, /sys/class/net, Get-NetAdapter) ---
# The run 1 defect: a loop that kept only the last line of the netsh output lost RSSI, channel and
# rate. Each read parses the whole netsh output (CRLF, as Windows prints it).
# finding 1: the Linux feeder reads /proc/net/wireless only where the file exists at render time
# (an Ethernet-only host, a server or a container has none: awk on a missing file exits 2, a failed read)
NM_WROOT="$NM_TMP/wroot"
mkdir -p "$NM_WROOT/proc/net" && cp "$NM_FIX/proc-net-wireless.txt" "$NM_WROOT/proc/net/wireless"
jwr="$(NM_ROOT_DIR="$NM_WROOT" nm "$NM_ALL" render "$NM" --os linux)"
check "wifi (linux, /proc/net/wireless exists): a feeder reads it" "$NM_WROOT/proc/net/wireless" "$(nm_feeder "$jwr" wifi | jq -r '.read')"
check_eq "wifi (linux, no /proc/net/wireless): no Wi-Fi feeder (the agent keeps the stream)" "" "$(nm_feeder "$jl" wifi)"
check_eq "wifi (linux): the Wi-Fi feeder runs every 60 s" "60" "$(nm_feeder "$jwr" wifi | jq -r '.every')"
check_absent "wifi (linux): /proc/net/wireless needs no approval" "/proc/net/wireless" "$(jq -r '.approvals | join("\n")' <<<"$jwr")"
check "wifi (wsl): the Wi-Fi feeder reads netsh.exe wlan show interfaces" "netsh.exe wlan show interfaces" "$(nm_feeder "$jw" wifi | jq -r '.read')"
check_eq "wifi (wsl): one Wi-Fi feeder (the /proc/net/wireless one is dropped where netsh.exe is)" "1" "$(jq '[.feeders[] | select(.stream == "wifi")] | length' <<<"$jw")"
check "wifi (wsl): the netsh read needs the user's approval once" "netsh.exe wlan show interfaces" "$(jq -r '.approvals | join("\n")' <<<"$jw")"
jww="$(nm "$NM_WIN" render "$NM" --os wsl --set windows_host=false)"
check_eq "wifi (wsl, windows_host=false): no Wi-Fi feeder" '[]' "$(jq -c '[.feeders[] | select(.stream == "wifi")]' <<<"$jww")"
check_absent "wifi (wsl, windows_host=false): no netsh or powershell read" "netsh.exe" "$(jq -r '.probes, (.feeders | tostring)' <<<"$jww")"
check_absent "wifi (wsl, windows_host=false): no Get-NetAdapter read" "Get-NetAdapter" "$(jq -r '.probes' <<<"$jww")"
jnw="$(nm "$NM_ALL" render "$NM" --os linux --set wifi=false)"
check_eq "wifi=false: no Wi-Fi feeder" '[]' "$(jq -c '[.feeders[] | select(.stream == "wifi")]' <<<"$jnw")"
check_eq "wifi=false: no Wi-Fi probe" '[]' "$(nm_names "$jnw" | jq -c '[.[] | select(startswith("wifi"))]')"
check_eq "wifi=false: no wifi stream" "" "$(jq -r '.streams[].id | select(. == "wifi")' <<<"$jnw")"
# test 6: netsh wlan show interfaces in full
rd="$(nm_feeder "$jw" wifi | jq -r '.read')"
check_eq "netsh parse (feeder): every field of the full output" "connected=1 signal=83 rssi=-58 channel=36 band=5 rx=351 tx=650" "$(nm_runw "$rd")"
check_eq "netsh parse (feeder): disconnected" "connected=0" "$(NM_NETSH="$NM_FIX/netsh-interfaces-disconnected.txt" nm_runw "$rd")"
check_eq "netsh parse (feeder): two adapters, the connected one (an older netsh: no Rssi, no Band)" "connected=1 signal=54 channel=6 rx=144.4 tx=130" "$(NM_NETSH="$NM_FIX/netsh-interfaces-two.txt" nm_runw "$rd")"
check "netsh parse (feeder): no Wi-Fi interface gives n/a" "n/a: netsh found no Wi-Fi interface" "$(NM_NETSH="$NM_FIX/netsh-interfaces-none.txt" nm_runw "$rd")"
rd="$(nm_read "$jw" wifi)"
check_eq "netsh parse (probe): every field, with the BSSID for a roam" "Wi-Fi state=connected signal=83 rssi=-58 channel=36 band=5 radio=802.11ax rx=351 tx=650 bssid=02:00:00:00:00:01" "$(nm_runw "$rd")"
check_eq "netsh parse (probe): one line an adapter" "Wi-Fi_2 state=disconnected
Wi-Fi state=connected signal=54 channel=6 radio=802.11ac rx=144.4 tx=130 bssid=02:00:00:00:00:02" "$(NM_NETSH="$NM_FIX/netsh-interfaces-two.txt" nm_runw "$rd")"
check_eq "netsh parse (probe): disconnected" "Wi-Fi state=disconnected" "$(NM_NETSH="$NM_FIX/netsh-interfaces-disconnected.txt" nm_runw "$rd")"
check "netsh parse (probe): no Wi-Fi interface gives n/a" "n/a: netsh found no Wi-Fi interface" "$(NM_NETSH="$NM_FIX/netsh-interfaces-none.txt" nm_runw "$rd")"
rd="$(nm_feeder "$jl" wifi | jq -r '.read')"
rd="$(nm_feeder "$jwr" wifi | jq -r '.read')"
check_eq "proc parse: link quality and level" "connected=1 link=52 level=-58" "$(nm_run "$rd")"
check "proc parse: no Wi-Fi interface gives n/a" "n/a: no Wi-Fi interface in " "$(nm_run "${rd//$NM_WROOT\/proc\/net\/wireless/$NM_FIX/proc-net-wireless-empty.txt}")"
check_eq "nmcli parse (linux probe): the network in use" "state=connected signal=83 channel=36 rate=540 bssid=02:00:00:00:00:01" "$(nm_run "$(nm_read "$jl" wifi)")"
check_eq "nmcli parse (linux probe): none in use" "state=disconnected" "$(printf ':36:5180 MHz:270 Mbit/s:91:02:00:00:00:00:21\n' >"$NM_TMP/nmcli-none.txt"; NM_NMCLI="$NM_TMP/nmcli-none.txt" nm_run "$(nm_read "$jl" wifi)")"
check "nmcli: missing gives n/a" "n/a: nmcli is not installed" "$(nm_read "$jn" wifi)"
# test 7: the neighbour networks on the same and on overlapping channels
rd="$(nm_read "$jw" wifi-neighbours)"
check "neighbours (wsl): one powershell.exe call reads the interface and the networks" "netsh wlan show interfaces; netsh wlan show networks mode=bssid" "$rd"
check_eq "neighbours parse (netsh): the own channel, the same, the overlapping, the strongest; the own BSSID is left out" "channel=36 same=1 overlap=1 others=5 strongest=91% channel 36" "$(nm_runw "$rd")"
check "neighbours parse (netsh): disconnected gives n/a" "n/a: no connected Wi-Fi interface" "$(NM_NETSH="$NM_FIX/netsh-interfaces-disconnected.txt" nm_runw "$rd")"
NM_N24="$NM_TMP/n24.txt"
sed -e 's/Channel                : 36/Channel                : 3/' -e 's/Band                   : 5 GHz/Band                   : 2.4 GHz/' "$NM_FIX/netsh-interfaces.txt" >"$NM_N24"
check_eq "neighbours parse (netsh): 2.4 GHz channels within 4 overlap" "channel=3 same=0 overlap=1 others=5 strongest=91% channel 36" "$(NM_NETSH="$NM_N24" nm_runw "$rd")"
check_eq "neighbours parse (nmcli): the same form" "channel=36 same=1 overlap=1 others=4 strongest=91% channel 36" "$(nm_run "$(nm_read "$jl" wifi-neighbours)")"
# finding 3: neighbours are counted within one band (6 GHz channels 1-233 share numbers with 2.4 and 5 GHz)
printf '*:5:5975 MHz:1200 Mbit/s:80:02:00:00:00:00:01\n:1:2412 MHz:130 Mbit/s:40:02:00:00:00:00:11\n:6:2437 MHz:130 Mbit/s:45:02:00:00:00:00:12\n:5:2432 MHz:130 Mbit/s:70:02:00:00:00:00:13\n:9:6015 MHz:1200 Mbit/s:50:02:00:00:00:00:14\n' >"$NM_TMP/nmcli-6g.txt"
check_eq "neighbours parse (nmcli, 6 GHz): only 6 GHz networks are same or overlapping" "channel=5 same=0 overlap=1 others=4 strongest=70% channel 5" "$(NM_NMCLI="$NM_TMP/nmcli-6g.txt" nm_run "$(nm_read "$jl" wifi-neighbours)")"
sed -e 's/Band                   : 5 GHz/Band                   : 6 GHz/' -e 's/Channel                : 36/Channel                : 5/' "$NM_FIX/netsh-interfaces.txt" >"$NM_TMP/netsh-6g.txt"
check_eq "neighbours parse (netsh, 6 GHz): no 2.4 or 5 GHz network counts as same or overlapping" "channel=5 same=0 overlap=0 others=5 strongest=91% channel 36" "$(NM_NETSH="$NM_TMP/netsh-6g.txt" nm_runw "$(nm_read "$jw" wifi-neighbours)")"
awk '!d && /Channel: 36 \(5GHz, 80MHz\)/ {sub(/36 \(5GHz, 80MHz\)/, "5 (6GHz, 160MHz)"); d = 1} {print}' "$NM_FIX/system-profiler-wifi.txt" >"$NM_TMP/sp-6g.txt"
check_eq "neighbours parse (macos, 6 GHz): the band of the Channel line" "channel=5 same=0 overlap=0 others=3 strongest=-49 dBm channel 36" "$(NM_SP="$NM_TMP/sp-6g.txt" nm_runm "$(nm_read "$jm" wifi-neighbours)")"
check "neighbours: every 15 min" '"every":900' "$(nm_probes "$jw" | jq -c '.[] | select(.name == "wifi-neighbours")')"
# adapters: /sys/class/net (no approval), Get-NetAdapter on WSL and Windows
NM_ROOT="$NM_TMP/root"
for i in eth0 lo wlan0; do mkdir -p "$NM_ROOT/sys/class/net/$i/statistics"; done
printf 'up\n' >"$NM_ROOT/sys/class/net/eth0/operstate"
printf 'unknown\n' >"$NM_ROOT/sys/class/net/lo/operstate"
printf 'down\n' >"$NM_ROOT/sys/class/net/wlan0/operstate"
for i in eth0 lo wlan0; do for c in rx_errors rx_dropped tx_errors; do printf '0\n' >"$NM_ROOT/sys/class/net/$i/statistics/$c"; done; done
printf '12\n' >"$NM_ROOT/sys/class/net/eth0/statistics/rx_dropped"
ja="$(NM_ROOT_DIR="$NM_ROOT" nm "$NM_ALL" render "$NM" --os linux)"
rd="$(nm_read "$ja" adapters)"
check_absent "adapters (linux): the /sys/class/net read needs no approval" "/sys/class/net" "$(jq -r '.approvals | join("\n")' <<<"$ja")"
check_eq "adapters parse (linux): state and error counters per interface, lo left out" "eth0 operstate=up rx_errors=0 rx_dropped=12 tx_errors=0
wlan0 operstate=down rx_errors=0 rx_dropped=0 tx_errors=0" "$(nm_run "$rd")"
check "adapters (linux): no /sys/class/net gives n/a" "n/a: no file matches" "$(nm_read "$jl" adapters)"
rd="$(nm_read "$jw" win-adapters)"
check "adapters (wsl): Get-NetAdapter and Get-NetAdapterStatistics in one call" "Get-NetAdapterStatistics" "$rd"
check_eq "adapters parse (Get-NetAdapter): state, kind (VPN, Hyper-V), link speed and errors" "Wi-Fi status=Up kind=physical speed=866.7Mbps rx_errors=0 rx_discards=0 tx_errors=0
Ethernet status=Disconnected kind=physical speed=0bps rx_errors=0 rx_discards=0 tx_errors=0
vEthernet_(WSL) status=Up kind=hyper-v speed=10Gbps rx_errors=0 rx_discards=0 tx_errors=0
Example_VPN status=Up kind=vpn speed=100Mbps rx_errors=3 rx_discards=12 tx_errors=0" "$(nm_runw "$rd")"
check "adapters parse (Get-NetAdapter): none gives n/a" "n/a: Get-NetAdapter listed no adapter" "$(NM_PSAD=/dev/null nm_runw "$rd")"
check "adapters: Get-NetAdapter every 15 min" '"every":900' "$(nm_probes "$jw" | jq -c '.[] | select(.name == "win-adapters")')"
check "streams: an adapters table" '"id":"adapters"' "$(jq -c '.streams[]' <<<"$jw")"
check_eq "streams: the wifi stream is fed by the feeder" "feeder" "$(jq -r '.streams[] | select(.id == "wifi") | .mode' <<<"$jw")"
idea="$(jq -r '.idea' <<<"$jw")"
check "checks: the class wifi is in the agent rules" "\`wifi\`" "$idea"
check "checks: the Wi-Fi signal bar" "signal under 60" "$idea"
check "checks: a BSSID or channel change is a roam" "roam" "$idea"
check "checks: neighbours at an episode start" "wifi-neighbours" "$idea"
check "checks: adapter events (a VPN, a Hyper-V switch) and error deltas" "error counter grows" "$idea"
check "findings: the episode evidence holds Wi-Fi and adapters" "Wi-Fi at the start" "$idea"

# --- test 8 and the path: the ISP hop at the first check, the per-hop read only at an episode start ---
check "isp-hop (wsl): tracert.exe, 4 hops, no names" "tracert.exe -d -h 4 -w 1000 8.8.8.8" "$(nm_read "$jw" isp-hop)"
check "isp-hop (wsl): every 6 h" '"every":21600' "$(nm_probes "$jw" | jq -c '.[] | select(.name == "isp-hop")')"
check "isp-hop (wsl): the tracert read needs the user's approval once" "tracert.exe -d -h 4" "$(jq -r '.approvals | join("\n")' <<<"$jw")"
check "isp-hop (linux): tracepath, 4 hops" "tracepath -n -m 4 8.8.8.8" "$(nm_read "$jl" isp-hop)"
# finding 5: Linux isp-hop falls back to traceroute, then n/a
check "isp-hop (linux, no tracepath, no traceroute): n/a" "n/a: traceroute is not installed" "$(nm_read "$jn" isp-hop)"
jtr="$(nm "$NM_TR" render "$NM" --os linux)"
check "isp-hop (linux, only traceroute): traceroute, 4 hops, one query" "traceroute -n -m 4 -q 1 -w 1 8.8.8.8" "$(nm_read "$jtr" isp-hop)"
check_eq "traceroute parse (linux): the ISP hop" "isp_hop=100.64.0.1 hop=3" "$(PATH="$NM_TR:$PATH" bash -c "$(nm_read "$jtr" isp-hop | sed 's/^cmd: //')" 2>&1)"
# finding 4: WSL with windows_host=false reads the ISP hop and the path with the Linux tools of the VM
jwl="$(nm "$NM_WINL" render "$NM" --os wsl --set windows_host=false)"
check "isp-hop (wsl, windows_host=false, tracepath in the VM): tracepath" "tracepath -n -m 4 8.8.8.8" "$(nm_read "$jwl" isp-hop)"
check "path (wsl, windows_host=false, mtr in the VM): mtr" "mtr -r -w -n -c 10 -i 1 1.1.1.1" "$(nm_ondemand "$jwl" path-1)"
check "isp-hop (wsl, windows_host=true): tracert.exe" "tracert.exe" "$(nm_read "$(nm "$NM_WINL" render "$NM" --os wsl)" isp-hop)"
# the class of finding 4: a fallback chain renders one probe of a name, never two, on every OS and tool set
for p in "linux:$NM_ALL:" "linux:$NM_NODIG:" "linux:$NM_TR:" "linux:$NM_TP:" "wsl:$NM_ALL:" "wsl:$NM_WIN:" "wsl:$NM_WINL:" "wsl:$NM_WINL:windows_host=false" "wsl:$NM_NODIG:" "windows:$NM_WIN:" "windows:$NM_WIN:windows_host=false" "macos:$NM_MAC:" "macos:$NM_ALL:"; do
    IFS=: read -r os tp set <<<"$p"
    j="$(nm "$tp" render "$NM" --os "$os" --set gateway=192.0.2.1 --set mtu_check=true ${set:+--set "$set"})"
    check_eq "names ($os, ${tp##*/}${set:+, $set}): no probe name twice" "" "$(nm_probes "$j" | jq -r '[.[].name] | group_by(.) | map(select(length > 1) | .[0]) | join(" ")')"
    check_eq "names ($os, ${tp##*/}${set:+, $set}): no on-demand name twice" "" "$(jq -r '[.on_demand[]?.name] | group_by(.) | map(select(length > 1) | .[0]) | join(" ")' <<<"$j")"
    check_eq "feeders ($os, ${tp##*/}${set:+, $set}): one feeder a stream" "" "$(jq -r '[.feeders[].stream] | group_by(.) | map(select(length > 1) | .[0]) | join(" ")' <<<"$j")"
done
check_eq "isp-hop: isp_hop_find=false, no probe" "" "$(nm_read "$(nm "$NM_ALL" render "$NM" --os linux --set isp_hop_find=false)" isp-hop)"
rd="$(nm_read "$jw" isp-hop)"
check_eq "tracert parse: a CGNAT 100.64.x.x hop is the ISP hop" "isp_hop=100.64.0.1 hop=3" "$(nm_runw "$rd")"
check_eq "tracert parse: the first hop that is not RFC 1918" "isp_hop=203.0.113.9 hop=4" "$(NM_TRACERT="$NM_FIX/tracert-public.txt" nm_runw "$rd")"
check "tracert parse: every hop * gives n/a" "n/a: no public hop in the first 4 hops" "$(NM_TRACERT="$NM_FIX/tracert-none.txt" nm_runw "$rd")"
check_eq "tracepath parse: the same rule" "isp_hop=100.64.0.1 hop=3" "$(nm_run "$(nm_read "$jl" isp-hop)")"
# the per-hop read: on demand (never in the probes file, so a check never runs it by itself), one for
# each internet target, its read approved once
check_eq "path: never in the probes file" "[]" "$(nm_names "$jw" | jq -c '[.[] | select(startswith("path"))]')"
check_eq "path (wsl): one on-demand read for each internet target" '["path-1","path-2","path-3"]' "$(jq -c '[.on_demand[].name]' <<<"$jw")"
check "path (wsl): pathping.exe, 12 hops, 10 queries 250 ms apart" "pathping.exe -n -h 12 -q 10 -p 250 8.8.8.8" "$(nm_ondemand "$jw" path-2)"
check "path (wsl): the pathping read needs the user's approval once" "pathping.exe -n -h 12 -q 10 -p 250 1.1.1.1" "$(jq -r '.approvals | join("\n")' <<<"$jw")"
check_eq "path (wsl): the read stops at 60 s" "60" "$(jq -r '.on_demand[] | select(.name == "path-1") | .limit' <<<"$jw")"
check "path (linux, mtr installed): mtr" "mtr -r -w -n -c 10 -i 1 1.1.1.1" "$(nm_ondemand "$jl" path-1)"
check_eq "path (linux, mtr installed): one read a target (no tracepath copy)" '["path-1","path-2","path-3"]' "$(jq -c '[.on_demand[].name]' <<<"$jl")"
jt="$(nm "$NM_TP" render "$NM" --os linux)"
check "path (linux, no mtr): tracepath" "tracepath -n -m 12 1.1.1.1" "$(nm_ondemand "$jt" path-1)"
check_eq "path (linux, no mtr): one read a target" '["path-1","path-2","path-3"]' "$(jq -c '[.on_demand[].name]' <<<"$jt")"
check "path (linux, no mtr, no tracepath): n/a" "n/a: no mtr or tracepath" "$(nm_ondemand "$jn" path-1)"
check_eq "path (linux, no mtr, no tracepath): one read a target" '["path-1","path-2","path-3"]' "$(jq -c '[.on_demand[].name]' <<<"$jn")"
check_eq "path: path_on_burst=false, no read" '[]' "$(jq -c '[.on_demand[]?]' <<<"$(nm "$NM_ALL" render "$NM" --os linux --set path_on_burst=false)")"
rd="$(nm_ondemand "$jw" path-1)"
check_eq "pathping parse: the hop where the loss starts and goes on to the end, then each hop" "loss from hop 3 203.0.113.5 30% to the end (last hop 30%)
hop=1 loss=0 addr=192.168.50.1
hop=2 loss=0 addr=100.64.0.1
hop=3 loss=30 addr=203.0.113.5
hop=4 loss=30 addr=8.8.8.8" "$(nm_runw "$rd")"
check "pathping parse: loss at a middle hop only (100% glued to =) is ICMP rate limiting" "no loss at the last hop" "$(NM_PATHPING="$NM_FIX/pathping-icmp.txt" nm_runw "$rd")"
check "pathping parse: the glued 100% is read" "hop=2 loss=100 addr=100.64.0.1" "$(NM_PATHPING="$NM_FIX/pathping-icmp.txt" nm_runw "$rd")"
check "pathping parse: no statistics gives n/a" "n/a: " "$(NM_PATHPING=/dev/null nm_runw "$rd")"
check_eq "mtr parse: the same form" "loss from hop 3 203.0.113.5 20% to the end (last hop 20%)
hop=1 loss=0 addr=192.168.50.1
hop=2 loss=0 addr=100.64.0.1
hop=3 loss=20 addr=203.0.113.5
hop=4 loss=20 addr=8.8.8.8" "$(nm_run "$(nm_ondemand "$jl" path-1)")"
check "tracepath path parse: the hops, and no per-hop loss" "tracepath: no per-hop loss (install mtr for it); last answering hop 4 203.0.113.9" "$(nm_run "$(nm_ondemand "$jt" path-1)")"
idea="$(jq -r '.idea' <<<"$jw")"
check "checks: the per-hop read only at an episode start" "only at an episode start" "$idea"
check "checks: at most 2 per-hop reads an hour" "at most 2 per-hop reads an hour" "$idea"
check "checks: the ISP hop found is offered as isp_hop" "isp_hop=ADDRESS" "$idea"
check "idea: the on-demand reads, with the command to run one" "On-demand reads" "$idea"
check "idea: the on-demand read of path-1" "- path-1: cmd: pathping.exe" "$idea"
check "findings: the episode evidence holds the path" "Path (the hop where the loss starts" "$idea"
check "streams: a path log" '"id":"path"' "$(jq -c '.streams[]' <<<"$jw")"
# MTU: opt-in, at the first check and every 6 h
check_eq "mtu: off by default" "" "$(nm_read "$jl" mtu)"
jmt="$(nm "$NM_ALL" render "$NM" --os linux --set mtu_check=true)"
check "mtu (linux): a 1500-byte ping with DF set" "ping -M do -s 1472 -c 2 -W 2 1.1.1.1" "$(nm_read "$jmt" mtu)"
check "mtu: every 6 h" '"every":21600' "$(nm_probes "$jmt" | jq -c '.[] | select(.name == "mtu")')"
check_eq "mtu parse: fragmentation needed is fail" "fail: 1500-byte packets do not pass with DF set (fragmentation needed: an MTU under 1500 on the path)" "$(NM_PING="$NM_FIX/ping-linux-mtu.txt" NM_PING_RC=1 nm_run "$(nm_read "$jmt" mtu)")"
check_eq "mtu parse: replies are ok" "ok: 1500-byte packets pass" "$(NM_PING="$NM_FIX/ping-linux-mtu-ok.txt" nm_run "$(nm_read "$jmt" mtu)")"
check "mtu parse: no reply is no MTU fact" "n/a: no reply" "$(NM_PING="$NM_FIX/ping-linux-100.txt" NM_PING_RC=1 nm_run "$(nm_read "$jmt" mtu)")"
check "mtu: mtu_host" "ping -M do -s 1472 -c 2 -W 2 9.9.9.9" "$(nm_read "$(nm "$NM_ALL" render "$NM" --os linux --set mtu_check=true --set mtu_host=9.9.9.9)" mtu)"
check "findings: an MTU problem is tier user" "MTU" "$(jq -r '.idea' <<<"$jmt")"

# --- the traffic budget: no speed test, no load test, no flood; under 1 packet/s ---
reads="$(jq -r '[.feeders[].read, (.probes | tostring)] | join("\n")' <<<"$jl")"
for w in ' -f ' speedtest iperf curl wget ' -s 1472' ' -l '; do
    check_absent "budget: no read holds $w" "$w" "$reads"
done
pps="$(jq -r '[.feeders[] | select(.read | test("ping ")) | (.read | capture("-c (?<c>[0-9]+)").c | tonumber) / .every] | add' <<<"$jl")"
check "budget: the defaults with IPv6 send under 1 packet/s (got $pps)" "under" "$(awk -v p="$pps" 'BEGIN {if (p < 1) print "under"; else print "over"}')"
check_absent "budget: no ping interval under 0.2 s" "-i 0.1" "$reads"
out="$(nm "$NM_ALL" render "$NM" --os linux --set sample_every=10 2>&1)"; rc=$?
check_rc "budget: sample_every under 20 refused" 2 "$rc"
check "budget: sample_every under 20 says the bar" "at least 20" "$out"
out="$(nm "$NM_ALL" render "$NM" --os linux --set pings=11 2>&1)"; rc=$?
check_rc "budget: pings over 10 refused" 2 "$rc"
check "budget: pings over 10 says the bar" "at most 10" "$out"
out="$(nm "$NM_ALL" render "$NM" --os linux --set internet=1.0.0.1,1.1.1.1,8.8.4.4,8.8.8.8,9.9.9.9,149.112.112.112,208.67.222.222,208.67.220.220,4.2.2.1 2>&1)"; rc=$?
check_rc "budget: more than 8 internet targets refused" 2 "$rc"

# --- the guard of herdr-graph-engineering refuses an awk program with system, getline or @load in its
# text (a message word too): every rendered read, on every OS, with every option on ---
for os in linux wsl macos windows; do
    j="$(nm "$NM_WIN" render "$NM" --os "$os" --set mtu_check=true --set isp_hop=198.51.100.1)"
    reads="$(jq -r '[.feeders[].read, (.on_demand[]?.read), (.probes | tostring)] | join("\n")' <<<"$j")"
    check_eq "guard lint ($os): no awk program holds system, getline or @load" "" "$(grep -oE "awk (-F[^ ]+ )?'[^']*(system|getline|@load|@include)" <<<"$reads" | head -n 1)"
done

# --- the checks and findings text (the agent rules) ---
idea="$(jq -r '.idea' <<<"$jl")"
for c in local wan isp-path one-provider isp-hop-only dns v4-only v6-only; do
    check "checks: the class $c is in the agent rules" "\`$c\`" "$idea"
done
for w in "coverage gap" "baseline step" "one finding per episode" "Episode start" "Episode end" "feeder.sh check"; do
    check "checks: $w" "$w" "$idea"
done
check "findings: the episode finding format names its fields in order" "id and class; time" "$idea"
check "checks: a ping that exits 2 (no route) is loss, not a coverage gap" "last error is exit 2 from ping, count each missed sample as loss=100" "$idea"
check_absent "checks: a feeder pushes no n/a line (a line stream drops it)" "or n/a: why" "$idea"
check "checks: a changed gateway stops local episodes from ping-gw" "do not class an episode \`local\` from them" "$idea"
check "checks: a changed gateway asks for a new render" "the gateway changed from 192.0.2.1" "$idea"
check "checks: the coverage-gap bar of a ping stream is 3 x sample_every" "3 x 30 s for ping-gw, ping-isp and each ping-tN" "$idea"
check "checks: the coverage-gap bar of an IPv6 stream is 3 x sample6_every" "3 x 120 s for each ping6-tN" "$(jq -r '.idea' <<<"$(nm "$NM_ALL" render "$NM" --os linux --set sample6_every=120)")"

# --- the generic preset.sh features this preset uses (find, min, max, each, every from an option) ---
mkdir -p "$NM_REPO/.herdr-graph/monitor-presets"
bad="$NM_REPO/.herdr-graph/monitor-presets/bad.yaml"
cat >"$bad" <<'EOF'
name: bad
summary: x
lane: bad
options:
  - {key: g, default: auto, type: names, find: nowhere}
  - {key: f, default: "true", type: bool}
  - {key: s, default: "5", type: int, min: "x"}
targets: ["cmd: date"]
probes:
  - {name: p, read: "cmd: date {name}", each: f, present: ["a b"], on_demand: "yes"}
streams:
  - {id: "s{n}", kind: line, title: x, each: f}
feeders:
  - {stream: "s{n}", read: "cmd: date", every: "{f}", each: f, absent: ["a b"], files: 7}
EOF
out="$(nm "$NM_ALL" check "$bad" 2>&1)"
check "schema: find is gateway or route6" "find is gateway or route6" "$out"
check "schema: min and max are whole numbers" "min and max are whole numbers" "$out"
check "schema: each on a probe names a path-list or names option" "probes: p: each names no path-list or names option" "$out"
check "schema: each on a stream names a names option" "streams: s{n}: each names no names option" "$out"
check "schema: each on a feeder names a names option" "each names no names option" "$out"
check "schema: every from an option names an int option" "every is a number of seconds, 5 to 3600, or {KEY} of an int option" "$out"
check "schema: absent on a feeder lists tool names" "feeders: s{n}: absent lists tool names" "$out"
check "schema: files on a feeder is a string of globs, and the read holds {files}" "feeders: s{n}: files is a string of globs, and the read holds {files}" "$out"
check "schema: present on a probe lists tool names" "probes: p: present lists tool names" "$out"
check "schema: on_demand is true or false" "probes: p: on_demand is true or false" "$out"

rm -rf "${NM_TMP:?}"
