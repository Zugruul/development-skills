# monitors-extended

Ready-made monitor lanes for the `monitor` pattern of `herdr-graph-engineering`. A **preset** holds a monitor lane's targets, interval, until, probes, checks, finding rules and data streams. The presets:

| Preset | Watches | Default interval |
| --- | --- | --- |
| `plugin-health` | the herdr-graph engine of this repository: one loop, top-level ticks, the tick lock, the run time of each tick and the median of the last 15 min, the last tick's phases, the view age, load, orphans, zombies, the graph panel's memory, and the command time percentiles (p50 p75 p95 p99 per command kind) | 15m |
| `plugin-panel-truth` | the graph panel's screen against `view.json`: every open lane once, in the right group, true counts, a fresh view | 30m |
| `plugin-perf` | host and process performance of the processes you name: CPU, RSS, process counts, load, memory, zombies, disk growth | 5m |
| `monitor-system-metrics` (alias `monitor-system-health`) | host metrics and health on Linux, macOS, WSL (the Linux VM and its Windows host) and Windows (Git Bash): CPU, memory, swap or page file, disk per mount, disk health, load, temperatures, GPU, uptime and pending reboot; n/a where a platform has no such metric | 5m |
| `monitor-system-logs` | system logs on Linux (journald, else the syslog files), macOS (the unified log), WSL (journald of the VM and the Windows Event Log of its host) and Windows (Git Bash: the Windows Event Log): errors and critical events by default, any filter (level, channel, provider, event id, text), and an investigate window; n/a where a log cannot be read | 5m |
| `monitor-networking` (alias `monitor-net`) | packet loss and RTT on Linux, WSL, macOS and Windows (Git Bash): background pings every 30 s to the gateway and to internet hosts on different networks (IPv4, and IPv6 when an IPv6 default route exists), the DNS query time of each resolver, the Wi-Fi state and its neighbour networks on the same channel, adapter state and error counters (VPN, Hyper-V, link speed), the ISP hop, and a per-hop path read at the start of an episode (at most 2 an hour); MTU opt-in; loss grouped into episodes, each with a class (local, Wi-Fi, WAN, ISP path, one provider, DNS, IPv4-only or IPv6-only) and one finding with every fact you need to act. No speed test, under 1 packet/s | 5m |

The default lane name is `monitor-NAME`, with 4 exceptions: `plugin-panel-truth` starts `monitor-plugin-panel` (a lane name has at most 24 characters), `monitor-system-metrics` starts `monitor-system-metrics`, `monitor-system-logs` starts `monitor-system-logs` and `monitor-networking` starts `monitor-networking`.

The plugin never copies the monitor pattern, its role or `monitor.sh`, and never calls a script of herdr-graph-engineering by path. Its skill renders a preset into a start request, and the orchestrator (`herdr-graph-engineering:orchestrate`) starts the lane with its own scripts. Every read still passes the read-only guard of `monitor.sh`.

Needs: `herdr-graph-engineering`, `bash`, `jq`, `yq`, `git`.

The presets `plugin-health` and `plugin-panel-truth` read the tick lock, the last tick run time and its phases, the view age and the load through the read kind `graph: health` of herdr-graph-engineering (one stable JSON object, version 1), never through its file layout. One read is the exception: the tick time (the `tick-seconds` stream and the `tick-p50` probe) reads the engine's tick log, `<git common dir>/herdr-graph/ticktime.jsonl` (one JSON record a tick run, documented as "Tick timings" in herdr-graph-engineering), because a sample of the last tick misses ticks and repeats others. An older herdr-graph-engineering without that read kind gives those probes an `error` (unknown read kind): update it.

### Command times (`plugin-health`, stream `op-times`)

The `op-times` stream holds the time the engine's commands take, against the target of 5 s for one operation. Every 5 min a feeder reads the last 20,000 lines of herdr-graph-engineering's operation time log, `${XDG_STATE_HOME:-~/.local/state}/herdr-graph/optime.jsonl` (one line per timed command, of every repository: `{"ts", "op", "ms", "dir"}`; herdr-graph-engineering `references/monitor.md`, "The operation time log"). It pushes one `pctl` record:

```jsonc
{"t":"pctl","wins":{
  "1h": {"full-tick":{"p50":2100,"p75":2900,"p95":4800,"p99":6100,"n":60}, "lane-write":{"p50":180,"p75":240,"p95":900,"p99":1400,"n":310}},
  "all":{"full-tick":{"p50":1900,"p75":2600,"p95":4100,"p99":5600,"n":980}}}}
```

- `wins.1h`: the samples of the last hour. `wins.all`: the samples since the monitor's start (`{start_epoch}`, the render time), as far as the log keeps them (its last 20,000 lines).
- Per kind: `p50`, `p75`, `p95`, `p99` in ms, nearest rank (the value at place `ceil(p / 100 × n)` of the sorted samples), and `n`, the sample count. At most 32 kinds a window.
- The kinds with a timing source: `full-tick` and `lane-tick` (each tick run), `hook:<name>` (each event hook run), `lane-write` (each `lane.sh` command that takes the lane lock), `resume`, `close` (`engine.sh close`), `notify` (`notify.sh reconcile`) and `brief-send`.
- No source yet: the panel refresh. `panel-action.sh refresh` only asks the engine loop for facts and a tick and returns at once; the tick that follows is a `full-tick`.
- A line that is no JSON (one cut by a writer) is skipped.

The data pane draws it as a table, one row per kind: p50, p75, p95, p99 and n, each value with a small bar on one shared scale and the 5 s target as a marked line. Over 5 s is red and marked `!`; from 2.5 s to 5 s amber and `^`; with n under 20, p95 and p99 are dim and `~`. Under it, a sparkline of p50 and p95 of the selected row over the checks, with the 5 s line. `J` and `K` move the row, `h` switches the window. At 100 columns:

```
window last hour · 30 checks
  kind                        p50                 p75                 p95                 p99   n
> full-tick    █████·┃····   3.5s^ ██████┃····   4.8s^ ██████┃█···   6.1s! ██████┃███·   6.9s! 60
  lane-tick    █·····┃····  800ms  ██····┃····   1.1s  ██····┃····   1.5s  ███···┃····   2.3s  40
  hook:standup ······┃····  300ms  ████··┃····   3.3s^ ██████┃██··  ~6.2s! ██████┃███·  ~7.0s!  7
scale 0-8.0s · ┃ 5s target · ! over 5s · ^ over 2.5s · ~ n under 20
full-tick over the checks
 7.0s │
   5s ┤────────▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒
      │▒▒▒▒▒▒▒▒▒▒▒▒▒█████████████████
    0 │██████████████████████████████
       █ p50 3.5s^  ▒ p95 6.1s!  ─ 5s
```

`plugin-health` defaults fit the engine as it is now. The median full tick bar (`tick_p50_max_s`) is 30 s, about 2 times the normal median of about 15 s. The median one-lane tick (`lane-tick-p50`, `engine.sh tick --lane L`) has the orchestrator's target for one operation, `op_max_s`, 5 s. A panel crash entry `restart_grace_s` (60 s) or less from the last self-update is its panel restart (`self_update_epoch` of `graph: health`): no finding. `engine-loops` counts the live loops of `graph: health`: a test run's loop (`HERDR_GRAPH_TEST_RUN` in its environment, or its own `XDG_STATE_HOME`) does not count. `plugin-perf` counts no test run's processes as live load.

Every preset with more than one probe tells its agent to run the probes in parallel, one `monitor.sh probe --name` each, so a check ends inside its 60 s limit.

`plugin-panel-truth` compares the panel's `CLOSED (N)` with the closed lanes of every repository the panel shows, not only this one. At render, `preset.sh` reads the repository registry of herdr-graph-engineering (`${XDG_STATE_HOME:-~/.local/state}/herdr-graph/repos`, one primary checkout per line); the probe `view-closed-all` sums the `view.json` of this repository and of each registered one that has a view. The probe `panel-repos` reads the registry at each check, so a repository registered after the start is noticed and counted with an ad-hoc probe.

## Use

`/monitors-extended:monitors list`, `show NAME`, or `start NAME [--lane L] [KEY=VALUE ...]`. For example `start plugin-perf process_regex=node cpu_pct=80`. The skill checks the options, proposes a free lane name (`monitor-plugin-perf-2` when `monitor-plugin-perf` is open), shows everything once to confirm, and hands the start to the orchestrator in the same chat. Outside the orchestrator chat it writes a request file for it.

Nothing is tied to one machine: paths, the user name, the OS and the CPU count are filled in at render time, the panel is found at read time (`panel:`), and every threshold is an option.

A running preset shows as one line in the MONITORING group of the graph panel. Its data streams show in the data pane (`D` on its row). Here, the `plugin-perf` preset: host load, the graph panel's memory, the top processes and its log. More screens are in the herdr-graph-engineering README, under What it looks like.

![The data pane on the tab of the plugin-perf monitor](docs/images/data-monitor-tab.png)

## Options

`bash scripts/preset.sh show NAME` prints every option with its type, default and help. Types: `duration` (`30s`, `15m`, `2h`), `int`, `mb`, `regex` (an extended regular expression), `path-list` (paths separated by `:`), `time` (ISO-8601 UTC such as `YYYY-MM-DDTHH:MM:SSZ`, or `7d`, `12h` from the start), `bool`, `names` (names separated by commas, of letters, digits, spaces and `. _ / : @ ( ) + -`; no quote, dollar sign or backtick, so a name is safe inside a PowerShell string; the spaces around a comma and at both ends are dropped, and an empty name between two commas is refused; empty is no filter), `ids` (whole numbers separated by commas, the spaces around a comma dropped, or empty), `match` (a regular expression that both `grep -E` and `jq` accept, or empty: the readers match it with `jq` (Oniguruma), so write `\b` for a word edge; `\<` and `\>` are refused, as `jq` reads them as a literal `<` and `>`), `choice` (one of the option's `choices`) and `stamp` (a time in the past: ISO-8601 UTC, `-30m`, `-2h`, `-1d` before the start, today's local `HH:MM` (a time later than now is yesterday), or empty; an ISO time later than the start is refused. A stamp with `after:` is the end of a window: it may be later than now, and its `HH:MM` stays today, so `since=13:50 to=14:20` asked at 14:10 is today's window). A default `auto` is found at render time: the CPU count, 7 days from the start, herdr's plugin folder, and for an option with `find:` the IPv4 default gateway (`find: gateway`) or whether an IPv6 default route exists (`find: route6`). An option may have `min:` and `max:` (an int bound; for `names`, the most names).

`render` refuses, with a message that names the key and the rule:

- an unknown key, or a value of the wrong type;
- a value with a single quote, a newline or another control character (probe reads keep option values inside single quotes);
- a `--lane` that is no lowercase slug of at most 24 characters;
- an int under its `min:` or over its `max:`, or more names than the `max:` of a `names` option;
- `auto` for an option with `find: gateway` when no IPv4 default route is found (set the address);
- an interval over 45m: the monitor stuck rule pings a monitor whose last check line is older than 60 min.

`plugin-perf` notes: `all_users=true` reads every user's processes (`ps -e`); the default is the user who runs the lane. The own-line filter (`grep -v -e grep -e 'bash -c'`) also hides a watched process whose own command line starts with `bash -c`. On macOS the memory probe reads `vm_stat` only with `macos_mem=true` and the user's approval.

`monitor-system-metrics` notes: the OS variant is found at render time (`--os linux|macos|wsl|windows` sets it). A metric that cannot be read gives `n/a: <why>` and never fails the check: a tool that is not installed renders its probe as a read that prints that line, and so do temperature files that do not exist. Render again after you install a tool. The reads that need your approval once: `sensors` (Linux), `vm_stat` and `pmset -g therm` (macOS), and the `powershell.exe` CIM reads of the Windows host (WSL and Windows). `windows_host=false` drops them: on WSL the Linux reads stay; on Windows CPU, memory and temperatures give `n/a: windows_host=false: ...`, and `df` gives the disks. On WSL a `/mnt/X` mount and the `win-disk` drive `X:` are one drive: one row and at most one finding. CPU on Linux is the change of `/proc/stat` since the last check, so the first check gives `n/a: first sample`. macOS gives no CPU or SoC temperature without root: `powermetrics` needs sudo and is skipped (`soc-temp` says n/a), `pmset -g therm` gives the thermal warning levels, and `ioreg` gives the battery temperature of a MacBook (`battery-temp`). `diskutil info disk0` gives the SMART status (`smart-disk0`). The macOS reads that need your approval once: `vm_stat`, `sysctl vm.swapusage`, `pmset`, `ioreg` and `diskutil`; until you approve them, memory, swap, the thermal level, the battery temperature and the SMART status show no data. CPU (`ps`), load (`uptime`), disk (`df`) and uptime need no approval. `ps` and `uptime` print a decimal comma in some locales (12,5): the reads turn it into a point. Windows CPU is the performance counter `Win32_PerfFormattedData_PerfOS_Processor` `_Total`: `Win32_Processor` `LoadPercentage` reads far above the real total. `win-temps` reads `Win32_PerfFormattedData_Counters_ThermalZoneInformation` (`HighPrecisionTemperature`) first: it answers without an administrator on Windows 11. `MSAcpi_ThermalZoneTemperature` is the fallback when the counter gives nothing: it answers on most hosts only to an administrator, and often has no data on desktop boards. When all sources are empty, it gives `n/a: no thermal zone answered`. The preset never installs a driver or a tool.

Temperatures without an administrator on Windows 11:

| Source | Without admin | What it gives |
| --- | --- | --- |
| `Win32_PerfFormattedData_Counters_ThermalZoneInformation` | yes | the ACPI thermal zones (on a laptop often next to the CPU); not the CPU package sensor |
| `nvidia-smi` / `nvidia-smi.exe` | yes | the GPU temperature, use, memory and power draw |
| `MSAcpi_ThermalZoneTemperature` | no (access denied) | the ACPI thermal zones |
| `root/LibreHardwareMonitor` WMI `Sensor` | yes, while that app runs | CPU package and core temperatures |

Windows has no built-in read of the CPU package temperature for a user that is not an administrator: it needs a kernel driver. The smallest safe option: install LibreHardwareMonitor yourself, from its official release, and run it (it asks for an administrator once, to load its driver). The preset never installs it. While it runs, `win-temps` and the `temp-history` feeder read its WMI sensors (`lhm-*` series) with no administrator.

The `temp-history` stream (a line chart in C, one series a sensor, kept 24 h) keeps the temperatures just before a power loss. On WSL a feeder pushes it every 30 s: the thermal zone counter (`tz-*`), the GPU (`gpuN`) and the LibreHardwareMonitor sensors when that app runs (`lhm-*`). The feeder read needs your approval once. On Windows (Git Bash) the agent pushes it at each check. `wmic` is not used: current Windows releases remove it.

`monitor-system-health` is a second name of `monitor-system-metrics`, not a copy: `start monitor-system-health` starts the same lane, `monitor-system-metrics`. The health reads:

- **Swap**: Linux `/proc/meminfo` (`SwapTotal`, `SwapFree`; no swap gives n/a), macOS `sysctl vm.swapusage`, Windows `Win32_PageFileUsage` (`win-swap`). Option `swap_pct` (default 80).
- **GPU**: `nvidia-smi --query-gpu=... --format=csv,noheader,nounits` on Linux and WSL, `nvidia-smi.exe` on Windows, and on WSL when the VM has no `nvidia-smi` (`win-gpu`). It gives use %, memory used %, the temperature and the power draw of each GPU. No NVIDIA GPU or no tool gives n/a. macOS gives n/a. Options `gpu_pct` (90), `gpu_mem_pct` (90), `gpu_temp_c` (85).
- **Disk health**: Windows `Get-PhysicalDisk` (`HealthStatus`, `OperationalStatus`), with temperature and wear from `Get-StorageReliabilityCounter` when it is readable without an administrator (`win-diskhealth`). Linux `smartctl -H` on `/dev/sda` and `/dev/nvme0n1`, only when `smartctl` is installed and this user can read the device without sudo; else n/a. A disk that is not Healthy, or a SMART result that is not PASSED or OK, is a finding.
- **Uptime and pending reboot**: one line each, information only, never a finding. Linux `/proc/uptime`, macOS `uptime`, Windows the boot time from `Win32_OperatingSystem` and a pending reboot line from a read-only registry query (`Test-Path` of the `RebootPending` and `RebootRequired` keys; `win-uptime`).

Each new read that needs your approval once: `nvidia-smi`, `nvidia-smi.exe`, `smartctl`, `sysctl vm.swapusage`, and the `powershell.exe` reads `win-swap`, `win-diskhealth` and `win-uptime`. The `gpu` stream (a table) holds the GPU lines, and the `health` stream (a table) holds swap, disk health, uptime and the pending reboot.

`monitor-system-logs` notes: every read is read-only and needs your approval once (`journalctl`, `log` and `powershell.exe` are no known read tools of the guard), except the syslog files. The readers:

| OS | Reader | Filters in the reader |
| --- | --- | --- |
| Linux | `journalctl -o json -p LEVEL --since -Ns` | level; provider (systemd unit or syslog identifier) and text in `jq` |
| Linux, no `journalctl` | `tail` of `/var/log/syslog` or `/var/log/messages` (found at render time) | the level from its words (plain lines have no level field); provider (the program before `[pid]` or `:`) and text in `jq` |
| macOS | `log show --style ndjson --last Nm --predicate 'messageType ...'` (`log stream` is not used: each check reads the window since the last check) | level in the predicate; provider (subsystem or process) and text in `jq` |
| WSL | `journalctl` of the Linux VM, and `powershell.exe Get-WinEvent -FilterHashtable` of the Windows host | channel (`LogName`), level, provider (`ProviderName`), event id (`Id`) and the window (`StartTime`, `EndTime`) in the hashtable; text in `jq`, outside PowerShell |
| Windows (Git Bash) | `powershell.exe Get-WinEvent -FilterHashtable` | the same |

Each reader writes one JSON record a line (`time`, `level`, `src`, `channel`, `id`, `msg`; the level is `critical`, `error`, `warning`, `info` or `debug` on every OS; journald times keep their microseconds, so two events of one second stay apart). The syslog reader is the exception for time: it reads the last lines of the files, not a window, and its `time` is the line's own local time (no year in the classic format): the agent keeps the records of the window and saves its whole masked read (`save: true`): the agent reads the file once a check and pushes the log stream (one record per event), the counts table (by provider and level) and the events line (new events per check). Secrets in messages are masked by `monitor.sh` before the file is written. The default `level=error` reads error and critical events; `level=warning`, `info` or `debug` read more; on Windows `info` and `debug` also read level 0 (LogAlways), which Event Viewer shows as Information. A check reads the interval plus 60 s, and the agent drops records it pushed already. A reader that is not installed renders as `n/a: TOOL is not installed`; a log that is not readable gives `n/a: <why>` (a failed `Get-WinEvent` prints `n/a: Get-WinEvent: <message>` itself; journald off in WSL, or a user who may not read the system journal, makes `journalctl` print nothing and exit 0, so the probe `journal-access` counts the system journal's own entries (PID 1): 0 is `n/a: journal: the system journal is not readable ...` for the journal reads, never a quiet log). `windows_host=false` drops the Windows host read. Linux and macOS have no event id and one log each: `event_id` and `channel` filter only the Windows Event Log.

**Investigate.** When you have a problem, give its window and a focus: `start monitor-system-logs since=13:50 to=14:20 provider=app.service text=crash` (the app crashed around 14:05). The first check reads that window with the same filters (the `-investigate` probes, at most once an hour) and pushes it: the events to the log stream and a counts table by provider and level, with a short summary. Then the lane goes on with the focused filter. `since` takes ISO-8601 UTC, `-2h` or today's local `HH:MM`; an empty `to` reads up to a day after the start. On Windows: `start monitor-system-logs since=-1h provider="Application Error" event_id=1000`.

`monitor-networking` notes: it tells you whether a network problem is local (the Wi-Fi, the router) or past the router (the WAN, the ISP, one provider), with the times to give your ISP. Background feeders take the samples, so a short outage between two agent checks is not missed. The agent checks every 5 min, reads the samples since its last check and judges them.

| Feeder (stream) | OS | Read | Every | Line it pushes |
| --- | --- | --- | --- | --- |
| `ping-gw` | Linux, WSL | `ping -n -c 5 -i 0.5 -W 2 GATEWAY` (the gateway found at render time, or `gateway=ADDRESS`) | `sample_every` (30 s) | `loss=0 min=1.6 avg=2.1 max=3.0` |
| `ping-gw` | macOS | `ping -n -c 5 -i 0.5 -W 2000 GATEWAY` (`-W` is in ms) | `sample_every` (30 s) | the same form |
| `ping-gw` | Windows (Git Bash) | `ping.exe -n 5 -w 2000 GATEWAY`: a reply is a line with a time (`=18ms`, `<1ms`), so `Destination host unreachable` counts as lost | `sample_every` (30 s) | `loss=0 min=17 avg=19.0 max=21` |
| `ping-tN` | every OS | the same, one feeder for each host of `internet` (`1.1.1.1,8.8.8.8,9.9.9.9`) | `sample_every` (30 s) | the same form |
| `ping-isp` | every OS, when `isp_hop` is set | the same, to the first hop past the gateway | `sample_every` (30 s) | the same form |
| `ping6-tN` | every OS, when `ipv6` is true | `ping -6 ...` (Linux, WSL), `ping6 -i 1 ...` (macOS: `ping6` takes no interval under 1 s from a user that is not root; limit 20 s), `ping.exe -6 ...` (Windows), one feeder for each host of `internet6` | `sample6_every` (60 s) | the same form |
| `wifi` | WSL, Windows, when `wifi` and `windows_host` are true | `netsh.exe wlan show interfaces`: the first connected interface, every field of the whole output | 60 s | `connected=1 signal=83 rssi=-58 channel=36 band=5 rx=351 tx=650`, or `connected=0` |
| `wifi` | Linux, when `wifi` is true, `netsh.exe` is not installed and `/proc/net/wireless` exists at render time (else no feeder: no read fails on a host with no Wi-Fi) | `/proc/net/wireless` (no approval) | 60 s | `connected=1 link=52 level=-58` |

| Probe | OS | Read | Every |
| --- | --- | --- | --- |
| `gateway`, `gateway6` | all | `ip route` (Linux, WSL), `route -n get` (macOS), `Get-NetRoute` (Windows) | each check |
| `dns-system`, `dns-N` | all | `resolvectl` and `dig` (Linux, WSL), `dig` (macOS), `Resolve-DnsName` asked directly, with no hosts file and no cache (Windows) | each check |
| `wifi` | all, when `wifi` is true | `nmcli` (Linux), `netsh.exe` (WSL, Windows), `system_profiler SPAirPortDataType` (macOS): each adapter's state with its BSSID (a roam) | each check |
| `wifi-neighbours` | all, when `wifi` is true | `nmcli` (Linux), one `powershell.exe` call of `netsh wlan show interfaces` and `netsh wlan show networks mode=bssid` (WSL, Windows), `system_profiler` (macOS): the own channel, the other networks on it, those on overlapping channels of the same band (2.4, 5 or 6 GHz) and the strongest | 15 min (macOS 30 min) |
| `adapters` | Linux, WSL, macOS | `/sys/class/net` state and error counters (no approval), `netstat -i -n -b` (macOS) | each check |
| `win-adapters` | WSL, Windows, when `windows_host` is true | `Get-NetAdapter` and `Get-NetAdapterStatistics`: status, kind (physical, vpn, hyper-v, virtual), link speed, errors | 15 min |
| `isp-hop` | all, when `isp_hop_find` is true | `tracert.exe -d -h 4` (WSL, Windows), `tracepath -n -m 4`, else `traceroute -n -m 4 -q 1` (Linux; WSL with `windows_host=false`), `traceroute -n -m 4` (macOS) | 6 h |
| `mtu` | all, when `mtu_check` is true | a 1500-byte ping with DF set to `mtu_host`: `ping -M do` (Linux, WSL), `ping -D` (macOS), `ping.exe -f -l` (Windows) | 6 h |
| `path-N` (on demand) | all, when `path_on_burst` is true | `pathping.exe -n -h 12 -q 10 -p 250` (WSL, Windows), `mtr -r -w -n -c 10` (Linux, macOS), else `tracepath -n` (Linux) or `traceroute -n -q 3` (macOS), else `n/a`; WSL with `windows_host=false` uses the Linux chain | only at an episode start, at most 2 an hour |

- **No reply is a value.** `ping` exits 1 when no reply comes: the feeder pushes `loss=100`, never an error (this needs herdr-graph-engineering 0.125.2 or later). A failed ping read (exit 2 or more, for example no route, or a timeout) pushes no sample; its last error shows in `feeder.sh check`. When the host was awake and a ping feeder's last error is `exit 2 from ping`, the agent counts each missed sample as `loss=100` for that target (a silent gateway feeder is class `local`); only a host that slept, or a check line older than 3 intervals, is a coverage gap. macOS `ping` exits 2 when no reply comes, so a total outage on macOS shows this way.
- **Traffic.** No speed test, no load test, no flood. With the defaults the feeders send 0.83 packets/s (4 IPv4 targets x 5 pings / 30 s, 2 IPv6 targets x 5 pings / 60 s), 84 bytes each. `render` refuses `sample_every` or `sample6_every` under 20, `pings` over 10, more than 8 `internet` hosts and more than 4 `internet6` hosts. The per-hop read sends about 130 packets and runs only at an episode start; the ISP hop trace and the MTU read run every 6 h.
- **Render time.** `gateway=auto` reads the IPv4 default route (`ip -4 route show default`; `route -n get default` on macOS; `Get-NetRoute` on Windows). With no default route, `render` refuses and tells you to set `gateway=ADDRESS`. `ipv6=auto` is true when an IPv6 default route exists. Render again after a change of network: until then the checks raise one finding (tier user) and do not class an episode `local` from the old gateway's pings.
- **DNS.** `dns-system` asks the host's resolver with `resolvectl query --cache=no` (`getent` reads a cache and says ok during an outage); on macOS `dig` without a server, and on Windows `Resolve-DnsName` to the host's first DNS server. Each `dns-N` asks one server of `dns_servers` with `dig +tries=1 +time=2` (Linux, WSL, macOS) or `Resolve-DnsName -Server` (Windows). Each gives the query time in ms, tested against `dns_ms` (500). A `dig` answer whose status is not `NOERROR` (`SERVFAIL`, `REFUSED`, `NXDOMAIN`) is `fail: STATUS`, and an answer with no record is `fail: no answer`: never a query time. A tool that is not installed gives `n/a: TOOL is not installed`.
- **Wi-Fi.** `wifi` (on by default) reads the signal, RSSI, channel, band and rates every 60 s, and each check reads the state with the BSSID: a BSSID or channel change is a roam. `wifi-neighbours` counts the other networks on the own channel and on overlapping channels (2.4 GHz channels 4 or fewer apart; 5 GHz and 6 GHz channels in the same 80 MHz block). Only networks of the own band count: the band comes from the frequency (`nmcli`), the `Band` line (`netsh`) or the `Channel` line (`system_profiler`), else from the channel number. A local episode with a Wi-Fi cause (the signal under `wifi_signal_pct`, 60%, a roam, or an rx rate under half its median with a gateway RTT rise) is class `wifi`. `netsh` reads the cached state and changes no setting. Its keys are English: another display language gives `n/a`. On Linux the Wi-Fi state needs NetworkManager (`nmcli`), and `/proc/net/wireless` gives no rate; with no `/proc/net/wireless` at render time (no Wi-Fi) no feeder runs. On macOS `system_profiler` takes about 3 s, so no feeder runs: the agent pushes one point a check to the `wifi` stream from the `wifi` probe (signal and noise in dBm, channel, band, tx). macOS shows no BSSID, so a roam there is a channel change only.
- **Adapters.** The agent compares each read with the last: an adapter that goes up or down (a VPN, a Hyper-V switch), a changed link speed or a growing error counter is an event, tied to an episode that starts within 2 min. `/sys/class/net` is found at render time: an adapter added later needs a new render.
- **ISP hop and path.** `isp-hop` finds the first hop past the gateway that is no private address (`100.64.0.0/10`, CGNAT, counts as the ISP); when `isp_hop` is empty, the check tells you to render the lane again with `isp_hop=ADDRESS`. The per-hop read `path-N` is no probe of the probes file, so a check never runs it by itself: at an episode start the agent runs the one of the target that lost (`monitor.sh probe --read`, approved once), at most 2 an hour. Its first line names the hop where the loss starts and goes on to the end; loss at a middle hop only is that hop's ICMP rate limit. `mtu_check=true` adds an MTU read (`fail:` is a finding, tier user). macOS `ping` exits 2 when no reply comes, so there an `mtu` probe in state error is the same fact: with clean pings at that time it is the MTU finding, with loss it is loss.
- **Approvals.** Each `ping`, `ping.exe`, `ip route`, `route`, `resolvectl`, `dig`, `nmcli`, `netsh.exe`, `powershell.exe`, `tracert.exe`, `tracepath`, `traceroute`, `pathping.exe`, `mtr`, `system_profiler` and `netstat` read needs your approval once (they are no known read tools of the guard). The Linux lane target (`cat '/proc/net/dev'`), `/proc/net/wireless` and `/sys/class/net` need none, and no target pings.
- **Platforms.** Linux, WSL, macOS and Windows (Git Bash). On WSL the Linux `ping` runs in the VM (in mirrored networking mode it goes out through the Windows interfaces, so the gateway is the router), and the Wi-Fi, the adapters, the ISP hop and the path are read on the Windows host (`netsh.exe`, `powershell.exe`, `tracert.exe`, `pathping.exe`). `windows_host=false` drops those Windows reads: on WSL the ISP hop and the path then use the Linux tools of the VM (`tracepath`, `traceroute`, `mtr`), and the VM has no Wi-Fi of its own, so no Wi-Fi is read. On WSL without the Windows tools the Linux reads take their place, one probe a name. The macOS reads follow the documented output of `ping`, `ping6`, `system_profiler`, `netstat` and `traceroute`; they are tested on fixtures, not yet on a Mac.

## Add your own preset

Put a file `NAME.yaml` in one of these folders. The first match wins:

1. `<repo>/.herdr-graph/monitor-presets/` (the team's presets, committed)
2. `${XDG_CONFIG_HOME:-~/.config}/herdr-graph/monitor-presets/` (your own)
3. this plugin's `presets/`

`preset.sh list` marks a preset that overrides a plugin preset. `preset.sh check FILE` checks the schema.

| Field | What it holds |
| --- | --- |
| `name`, `lane` | the preset id and the default lane name (`monitor-NAME`), lowercase slugs |
| `aliases` | optional: second names of the preset, lowercase slugs; `show`, `render` and `start` accept each one, and `list` shows them on the preset's row as `(also: ALIAS)`. A file `ALIAS.yaml` in the same folder wins over the alias |
| `summary` | one line for `list` |
| `options` | `key`, `default`, `type`, `help`; a `choice` has `choices`, a map of each value to its fields (each field fills `{KEY_FIELD}`); a `stamp` may name `after: OTHER-STAMP` (it needs that option, is later than it, and is a day past the start when empty); `min:` and `max:` bound an int (for `names`, `max:` is the most names); `find: gateway` or `find: route6` fills a default `auto` from this host at render time |
| `targets` | one or more `cmd:` reads, with no `;` (the monitor splits targets on it); an entry may be `{read: "cmd: ...", os: OS}` (or a list of OS names), kept only on that OS, as a probe |
| `probes` | the monitor probe format (`name`, `read`, `parse`, `test`, `stage`, `every`, `limit`), plus `os` for a variant (`linux`, `macos`, `wsl`, `windows`, or a list; `linux` is kept on `wsl` too), `when: OPTION` or a list of them (kept when every one holds: a bool is true, another option is not empty), `unless: BOOL-OPTION` (kept when it is false), `each: OPTION` (one copy per path of a `path-list` option, with `{n}` and `{path}`, or per name of a `names` option, with `{n}` and `{name}`; an empty option gives no copy), `requires: [TOOL, ...]` (a tool that is not installed renders the probe as `n/a: TOOL is not installed`), `absent: [TOOL, ...]` (kept only when none of these tools is installed: a fallback reader), `present: [TOOL, ...]` (kept only when every one of these tools is installed, else dropped, never `n/a`: the first reader of a fallback chain), `on_demand: true` (kept out of the probes file, so a check never runs it by itself: `render` lists it under `on_demand` and in the idea, and the agent runs it with `monitor.sh probe --read` when a check rule says so), `files: "GLOB ..."` (the readable files found at render time fill `{files}`, single-quoted; none gives `n/a: no file matches ...`) and `approve: true` (the rendered read joins `approvals`) |
| `checks`, `findings` | the text the monitor agent follows at each check, and the finding rules in general words |
| `streams` | `id`, `kind`, `title`, `unit`, `from`: the data streams (`monitor.sh push`), and `writeback`: what the agent's check writes for the stream, `none` (a feeder stream), `summary` or `finding`; when it is left out, `none` for a feeder stream and `summary` for any other; and `agent_series`: the series the agent pushes to a stream a feeder also feeds (kept when their probe is rendered; the stream is then `mixed`, its write-back `summary`); and `each: NAMES-OPTION`, one stream per name (`{n}` in the id, `{name}` in the text) |
| `feeders` | background reads that push one stream each, every few seconds (herdr-graph-engineering `feeder.sh`): `stream` (an id of `streams`), `read` (`cmd:`, `file:` or `graph: health`), `parse` (`jq:` or `regex:`), `as` (`value`, `lines` or `json`), `every` (5 to 3600 s, or `{KEY}` of an `int` option), `limit`, `stale`, `changes`, `series`, and `os`, `when`, `unless`, `requires` (a tool that is not installed drops the feeder: its stream stays with the agent), `absent` (a tool that is installed drops the feeder: a fallback reader), `files` (globs found at render time fill `{files}`, single-quoted; with no readable file the feeder is dropped, as its read would fail each time), `each: NAMES-OPTION` (one feeder per name, for the stream of the same name) and `approve: true` (the read joins `approvals`) as for probes. The feeder takes the kind, title and unit of its stream |
| `approvals` | reads that need the user's approval once, as exact commands (a string, or `cmd` with `os` and `when`) |

Placeholders in braces are filled at render time: `{user}`, `{gcd}` (the git common dir), `{repo}`, `{ps}` (`-u USER`, or `-e` with `all_users=true`), `{files}` (with `files:`), every option key, `{KEY_FIELD}` for each field of the chosen value of a `choice`, `{KEY_epoch}` and `{KEY_utc}` (`YYYY-MM-DD HH:MM:SS+0000`) of a `stamp` (empty when it is), and `{window_s}` and `{window_m}`: the interval plus 60 s, in seconds and in whole minutes, for a read of the window since the last check. `{graph_state}` is the state folder of herdr-graph-engineering (`${XDG_STATE_HOME:-~/.local/state}/herdr-graph`), and `{start_epoch}` the render time in epoch seconds, for a window since the start. Write a path placeholder inside single quotes (`'{gcd}/herdr-graph'`), so a path with a space stays one word. render refuses a repository path with a quote, a backslash or a control character.

```yaml
name: disk
summary: The size of the build folder.
lane: monitor-disk
options:
  - {key: interval, default: 15m, type: duration, help: wait between checks}
  - {key: until, default: auto, type: time, help: end time}
targets:
  - "cmd: du -sk '{repo}/build' | cut -f1"
probes:
  - {name: build-size, read: "cmd: du -sk '{repo}/build' | cut -f1", stage: disk}
checks: |
  - build-size: the size in KB; growth of more than 1 GB a day is a finding.
findings: |
  - The build folder grows more than 1 GB a day (tier user).
streams:
  - {id: size, kind: line, title: Build folder, unit: KB, from: build-size}
  - {id: alerts, kind: alert, title: Findings, unit: "", from: one alert for each finding}
approvals: []
```

### Feeders: which streams move in real time

A stream has one of two feed modes, or both (**mixed**: a feeder pushes its series and the agent the series named in `agent_series`). **Feeder**: a background process runs one cheap read every few seconds and pushes its points, so the chart moves in real time and keeps moving when the agent stops. **Agent**: the monitor agent pushes the stream at each check. The rule: a cheap, numeric, read-only reading with no judgement is a feeder stream (memory, load, process counts, the tick lock, a `ps` snapshot); anything that compares, interprets or raises findings stays with the agent (the panel against the state, a check's log line, alerts). The agent's probes still judge every value on its own cadence: a feeder only draws it.

| Preset | Feeder streams | Agent streams |
| --- | --- | --- |
| `plugin-health` | engine-rss, load, engine-procs (10 s), tick-lock (5 s, a sampled lock age for a stuck lock), tick-phases (30 s, on change), all from `graph: health`; tick-seconds (10 s, each new full tick of `ticktime.jsonl` once, with `after: .ts`, at its own time, with its slowest phase); op-times (300 s, the command time percentiles of `optime.jsonl`) | alerts |
| `plugin-panel-truth` | none | panel-diff, mismatches, alerts |
| `plugin-perf` | rss, cpu, load (10 s), mem (30 s, Linux), top-procs (30 s) | disk (`du` is costly), alerts; mem on macOS |
| `monitor-system-metrics` | load (10 s, Linux and macOS), mem (10 s, Linux; on WSL mixed: the agent pushes the Windows host series win-mem), temp-history (30 s, WSL: the Windows host temperatures) | cpu (a change between two reads), disk, temps, gpu, health, log, alerts; every stream on Windows |
| `monitor-system-logs` | none | log, events, counts, alerts |
| `monitor-networking` | ping-gw, ping-isp, ping-tN (`sample_every`, 30 s), ping6-tN (`sample6_every`, 60 s), wifi (60 s: Linux where `/proc/net/wireless` exists, WSL and Windows) | ping (the loss and RTT per target at each check), wifi on macOS, adapters, dns, path, episodes, log, alerts |

`preset.sh render` writes the feeders into the probes file, next to the probes, and names each stream's mode and write-back in the idea. The engine starts the feeders while the lane watches and stops them at DONE or CLOSE; at each check the agent runs `feeder.sh check --restart`, and a dead or silent feeder is a finding. Each feeder read passes the same guard as a probe (P2). The full table, with the reasons and what the agent writes back per monitor, is in herdr-graph-engineering's `references/monitor.md`, "Which streams are fed, and what the agent writes back".

### Probe rules

- **P1. A process read counts each real process once.** A `cmd:` read runs as `bash -c "<read>"`, so the `bash -c` line and each `grep` or `awk` of the pipe hold the read's own text. Use a field test in `awk` on the `args` fields, or `grep -v -e grep -e 'bash -c'`. A bash script forks subshells with its own `args`: a count keeps only top-level processes (in `awk`, keep `p[pid] = ppid` and count each pid whose ppid is not in `p`).
- **P2. Every read passes the guard** (`monitor.sh guard --cmd "..."` prints `ALLOWED`), or is listed in `approvals`. A feeder's `cmd:` read too: inside `awk`, write `(a ~ /x/) + (a ~ /y/)` for "x or y", never a `|` (the guard reads it as a pipe), and never the words `system`, `getline`, `@load` or `@include`, also not in a message text (the guard refuses the read).
- **P3. No `judge` on a read that `monitor.sh` runs** (`cmd:`, `file:`, `panel:`): it never runs such a read and stops the probes after it. An age, a difference or a growth that the agent computes uses a probe with no `parse` and no `test`. A test never does time arithmetic.
- **P4. A read that may find nothing is no error.** Read the parent folder of a path that may be missing and filter it.
- **P5. A read fits in its probe line**: 20 lines of evidence, 400 characters a line, 500 bytes of value. End a long read in `head -n N` (N at most 20), sorted first when the order matters, and `cut -c1-300`. A read that needs the whole text (the panel screen) sets `save: true`: `monitor.sh` writes the whole masked read to the lane's reads folder and the probe line gives only its path, size and sha256; the agent reads the file once a check. `save` is `true` or `false`, never a path. A `regex:` or `text:` parse also sees the whole text, for one fact. `save` needs a herdr-graph-engineering release with `monitor.sh probe --save`.

Re-raise bars: a routed finding is raised again only when its value passes the last raised value plus the preset's bar, never for small rises.

## Ingest presets

Ingest presets feed an ingest lane of herdr-graph-engineering (its `references/ingest.md` and its skill `herdr-graph-engineering:ingest`): a persistent lane that keeps a buffer of upcoming items from one source and feeds the orchestrator a regular lane for the next item when ongoing work runs out.

| Preset | Source | Scope | Query | Environment |
| --- | --- | --- | --- | --- |
| `plugin-ingest-github-issues` | open GitHub issues through `gh issue list` | `OWNER/REPO` | a gh search, like `is:open label:bug` | `gh auth login` |
| `plugin-ingest-jira` | open Jira Cloud issues through the REST search; an epic prints one line with its children | `project KEY` or `epic KEY-N` | JQL added with AND | `JIRA_SITE`, `JIRA_EMAIL`, `JIRA_API_TOKEN` |
| `plugin-ingest-clickup` | open ClickUp tasks of one list | `list ID` | extra list API parameters, like `tags[]=agent` | `CLICKUP_TOKEN` |
| `plugin-ingest-clickup-connector` | open ClickUp tasks of one list, through the ClickUp connector of the allowed Claude profile (`claude -p`, read tools only), each with a de-identified summary; it sets `profile=claude`, `poll-every=1h`, `fetch-timeout=600s` | `list ID` | which tasks, in words, like `tagged agent` | none: the connector of the profile; `CLICKUP_MCP_SERVER` when its server is not `claude_ai_ClickUp` |
| `plugin-ingest-command` | any command that prints one JSON item a line | free text | free text | what the command needs |

`bash scripts/preset.sh ingest-render NAME --scope S [--query Q] [--instance I] [--lane L] [--set KEY=VALUE]...` prints one JSON object. Its `new` array holds the arguments of `ingest.sh new`; the orchestrator adds `--repo` and the approved `--gate`. Its `env` names the variables the adapter reads, and `requires` the tools.

- The rendered command holds no value of the user: it reads `INGEST_SCOPE`, `INGEST_QUERY` and `INGEST_LIMIT` at run time, so no value is ever run as code.
- Credentials come from the environment or a connector, never from a file. A value that looks like a token, key or password is refused.
- `plugin-ingest-clickup-connector` runs a model on the allowed account: its prompt gives it only the connector's read tools and asks for de-identified text, jq keeps only the item fields, and the data rules' sanitizer still runs on every line. The model's summary is the main control for free text; the sanitizer's placeholders and its refusal check come after it. It works only in Claude Code (claude.ai connectors); elsewhere use `plugin-ingest-clickup`.
- Each item carries its `status` name and its `status_group` (`not-started`, `active`, `done`, `closed`: the ClickUp status type, the Jira status category), and, where the source gives handles, its `assignees` (ClickUp usernames). The connector preset also prints the list's workflow line (`{"_meta": {me, statuses}}`) and keeps finished tasks of the last `INGEST_DONE_DAYS` days, for the ingest lane's board (herdr-graph-engineering `references/ingest.md`, "The board").
- Ids are qualified and lowercase where the source ignores case: `github:owner/repo#905`, `jira:<site>:PAY-131`, `clickup:<list>:<task>`.
- Priority is a number, lowest first: a GitHub label `P1` or `priority:1`, the Jira priority id, the ClickUp priority (1 urgent to 4 low).
- `writeback` stays off: nothing is posted upstream.
- Your own ingest presets go in `<repo>/.herdr-graph/ingest-presets/` or `${XDG_CONFIG_HOME:-~/.config}/herdr-graph/ingest-presets/`: `name`, `summary`, `source`, `scope`, `scope_pattern` (an extended regular expression), `query`, `requires`, `env`, `settings` (a list of `KEY=VALUE` lane settings, each passed as `--set` unless the user sets that key) and `command`.

## Clients

| | Claude Code | Codex | OpenCode |
| --- | --- | --- | --- |
| Install | `claude plugin install monitors-extended@development-skills`; it installs herdr-graph-engineering with it | `codex plugin add herdr-graph-engineering@development-skills`, then `codex plugin add monitors-extended@development-skills`: Codex does not install dependencies | a clone, then `./install-skills.sh opencode --global` (it links every plugin) |
| Skill name | `monitors-extended:monitors` | `monitors-extended:monitors` | `monitors` |
| Orchestrator skill | `herdr-graph-engineering:orchestrate` | the same | `orchestrate` |
| Argument | `$ARGUMENTS` | read from the user's message | the same as Codex |
| Question | AskUserQuestion | `request_user_input` where offered, else plain text | `question` |

The plugin has no hooks, so it has no OpenCode plugin. When herdr-graph-engineering is missing, `list` and `show` still work; `start` prints the install command and stops.

**Tested**: `tests/run-tests.sh` (hermetic: scratch HOME and XDG folders, a stub `ps`, stub tools and fixture `/proc` and `/sys` files for `monitor-system-metrics`, stub `journalctl`, `log` and `powershell.exe` and fixture syslog files for `monitor-system-logs`; stub `ip`, `route`, `ping`, `ping6`, `ping.exe`, `resolvectl`, `dig`, `nmcli`, `netsh.exe`, `powershell.exe`, `tracert.exe`, `pathping.exe`, `mtr`, `tracepath`, `traceroute`, `system_profiler` and `netstat` that print full fixture outputs (CRLF for the Windows tools) for `monitor-networking`; stub `gh` and `curl` for the ingest adapters, no network; `HERDR_PRESET_TOOL_PATH` and `HERDR_PRESET_ROOT` point its tool and file lookups at them) and the repository's `.github/tests` section, which runs every rendered read and feeder read through `monitor.sh guard`, each probes file whole through `monitor.sh probe` and its feeders through `feeder.sh list` on a scratch monitor lane with a stub `herdr`. Not run: a real start from Claude Code, Codex or OpenCode.

## Scripts

| Script | What it does |
| --- | --- |
| `scripts/preset.sh list\|show\|check\|render` | Finds presets (repo, user, plugin), checks the schema, checks the options and renders the start request as JSON. Bash 3.2, `jq`, `yq`, `git`. |
| `scripts/preset.sh ingest-list\|ingest-show\|ingest-render` | The same for the ingest presets: renders the arguments of `ingest.sh new`. |
