---
name: monitors
description: Ready-made monitor lanes for herdr-graph-engineering - plugin-health (the engine), plugin-panel-truth (the graph panel against its state), plugin-perf (host and process performance), monitor-system-metrics, alias monitor-system-health (host CPU, memory, swap, disk, disk health, load, temperatures, GPU and uptime on Linux, macOS, WSL and Windows), monitor-system-logs (system log errors and critical events on Linux, macOS, WSL and Windows, with any filter and an investigate window) and monitor-networking, alias monitor-net (packet loss and latency to the gateway and internet hosts, DNS time per resolver, Wi-Fi and neighbour networks, adapters and a per-hop path read at an outage, on Linux, macOS, WSL and Windows; loss episodes classed local, Wi-Fi, ISP or one provider). Lists the presets, shows one, and starts one with options. Use for '/monitors-extended:monitors', 'list the monitor presets', 'start the plugin-perf monitor', 'watch engine health', 'check the panel against the state', 'watch the system metrics', 'watch the system health', 'watch the system logs', 'the app crashed around 14:05, look at the logs', 'watch the network', 'packet loss', 'is it the ISP or the Wi-Fi', 'where does the packet loss start'. Requires herdr-graph-engineering, jq, yq and git.
---

# Monitor presets

A preset is a ready-made monitor lane: its targets, interval, until, probes, checks, finding rules and data streams. This skill never starts a lane itself. It renders a preset into a start request, and the orchestrator skill `herdr-graph-engineering:orchestrate` starts the lane with its own scripts. OpenCode names a skill without its plugin: there the orchestrator skill is `orchestrate`.

Paths: `../../` is this plugin's folder. If this skill folder is a symlink (`install-skills.sh` links it), take `../../` from the real folder of the link, not from the link.

## The argument

The argument is `list`, `show NAME` or `start NAME [--lane L] [KEY=VALUE ...]`. Claude Code puts it in `$ARGUMENTS`. A client other than Claude Code leaves that placeholder as it is: then read the argument from the user's message. No argument: run `list`.

## list and show

```bash
bash "../../scripts/preset.sh" list --repo "$(git rev-parse --show-toplevel)"
bash "../../scripts/preset.sh" show NAME --repo "$(git rev-parse --show-toplevel)"
```

`list` prints one preset a line: name, source (`repo`, `user` or `plugin`) and summary. `show` prints where the file comes from and the file, with its options and their defaults. Both work without herdr-graph-engineering.

## start

1. **Dependencies.** Check `jq`, `yq` and `git`. Check that the orchestrator skill is in your skill list (`herdr-graph-engineering:orchestrate`; OpenCode: `orchestrate`). Look at the skill list, never at a folder path. When it is missing, print the install command and stop:
   - Claude Code: `claude plugin install herdr-graph-engineering@development-skills` (it is installed with this plugin; a missing one means the install failed).
   - Codex: `codex plugin add herdr-graph-engineering@development-skills`, then start a new chat.
   - OpenCode: `./install-skills.sh opencode` in the marketplace checkout.
2. **Render.** Pass each option as `--set KEY=VALUE`:

   ```bash
   bash "../../scripts/preset.sh" render NAME --repo "$(git rev-parse --show-toplevel)" [--lane L] [--set KEY=VALUE ...]
   ```

   It prints one JSON object: `lane`, `idea`, `inputs` (`targets`, `interval`, `until`, `source`: the preset file), `probes` (the probes file text), `probes_file`, `streams` and `approvals`. A `REFUSED` line names the key and the rule (exit 2): show it to the user and ask for a new value. An interval is at most 45m.
3. **The lane name.** Ask the orchestrator for its lane list (in the orchestrator chat: its lane list command; never run its scripts by path from here). When a lane that is not CLOSED has the name, propose the next free name `monitor-NAME-2`, `monitor-NAME-3`, ..., and let the user choose it or their own. Render again with `--lane` and the chosen name.
4. **Health and the session monitor.** For `plugin-health`, when the session monitor of herdr-graph-engineering is on, warn the user: it reads the loop count, the lock age and the load too. Go on when the user wants both.
5. **Confirm.** Show the user the lane name, targets, interval, until, every probe, the finding rules, the streams and the approvals. Ask once to confirm. Use AskUserQuestion in Claude Code, `request_user_input` in Codex where offered, `question` in OpenCode. Without a question tool, ask in plain text and wait for the answer.
6. **Hand off.** First write the `probes` text to `probes_file`, the default probes file of the lane, so the probes exist before the first check. A path into this plugin's versioned folder breaks after an update. Then use `herdr-graph-engineering:orchestrate` (OpenCode: `orchestrate`) in this chat to start a monitor lane with `--pattern monitor` itself, never a pattern of its own (the engine knows a monitor lane only by the pattern monitor): the rendered `lane`, `idea` as the idea, and the inputs `targets`, `interval`, `until` and `source` (the graph panel shows it as the monitor's "from:" file).
7. **Not the orchestrator chat.** Write the rendered JSON to a request file in the system temporary folder (`${TMPDIR:-/tmp}/monitor-preset-LANE.json`). Tell the user to start the orchestrator (`/herdr-graph-engineering:orchestrate`) and to give it that request file.
8. **Approvals.** The orchestrator asks the user for each command in `approvals` and stores the user's words with `monitor.sh allow --cmd "COMMAND" --words "THEIR WORDS"` (for example `panel:`). This plugin never stores an approval itself. An unapproved probe has state `needs-approval` and does not stop the other probes.

## Investigate with monitor-system-logs

When the user has a problem (an app or the system crashed, a service failed), `start monitor-system-logs` takes the problem window and a focus:

- `since` and `to`: the window. ISO-8601 UTC, a time before now (`-2h`), or today's local `HH:MM`. Turn the user's words into these: "the app crashed around 14:05" gives `since=13:50 to=14:20`. A `to` given as `HH:MM` stays today, also when it is later than now; `since` is always in the past (an ISO `since` later than now is refused). An empty `to` reads up to a day after the start.
- The focus: `provider` (a systemd unit or syslog identifier on Linux, a subsystem or process on macOS, a Windows provider), `text` (a regex the message matches, case ignored), `event_id` (Windows), `channel` (Windows log names), `level` (default `error`: error and critical).

For example: `start monitor-system-logs since=13:50 to=14:20 provider=app.service text=crash`. On Windows or WSL: `start monitor-system-logs since=-1h provider="Application Error" event_id=1000`. The first check reads that window once (the `-investigate` probes) and pushes it: the events to the log stream and a counts table by provider and level, with a short summary. Then the lane keeps monitoring with the same focused filter. Without `since` the lane only monitors, with the default of error and critical events. Each reader needs the user's approval once (step 8); a log that cannot be read gives `n/a: <why>`.

## The presets

| Preset | Watches | Main options |
| --- | --- | --- |
| `plugin-health` | the herdr-graph engine of this repository: one loop, top-level ticks, the tick lock, the view age, load, orphans, zombies, the panel's memory | `interval` 15m, `ticks_max`, `lock_max_s`, `panel_rss_mb`, `panel_rise_mb` |
| `plugin-panel-truth` | the graph panel's screen against `view.json`: every open lane once, in the right group, true counts, a fresh view | `interval` 30m, `view_max_min`; approval `panel:` |
| `plugin-perf` | host and process performance of the processes you name: CPU, RSS, counts, load, memory, disk growth | `interval` 5m, `process_regex`, `all_users`, `cpu_pct`, `rss_mb`, `disk_paths` |
| `monitor-system-metrics` (alias `monitor-system-health`) | host metrics and health on Linux, macOS, WSL (with its Windows host) and Windows: CPU, memory, swap or page file, disk per mount, disk health, load, temperatures, GPU, uptime and pending reboot; n/a where a platform has no such metric | `interval` 5m, `cpu_pct`, `mem_pct`, `swap_pct`, `disk_pct`, `temp_c`, `gpu_pct`, `gpu_mem_pct`, `gpu_temp_c`, `windows_host`; approvals for `sensors`, `vm_stat`, `pmset`, `sysctl`, `ioreg`, `diskutil`, `nvidia-smi`, `smartctl` and the `powershell.exe` reads, only for the tools that are installed |
| `monitor-system-logs` | system logs: journald or syslog (Linux), the unified log (macOS), the Windows Event Log (WSL host, Windows); errors and critical events by default; an investigate window | `interval` 5m, `level`, `channel`, `provider`, `event_id`, `text`, `since`, `to`, `max_events`, `windows_host`; approvals for `journalctl`, `log` and the `powershell.exe` reads |
| `monitor-networking` (alias `monitor-net`) | packet loss and RTT on Linux, WSL, macOS and Windows (Git Bash): background pings every 30 s to the gateway and internet hosts (IPv4, and IPv6 when an IPv6 default route exists), DNS query time per resolver, the Wi-Fi state and neighbour networks on the same channel, adapters (VPN, Hyper-V, link speed, error counters), the ISP hop, a per-hop path read only at an episode start (at most 2 an hour), MTU opt-in; loss episodes classed local, Wi-Fi, WAN, ISP path, one provider, DNS, IPv4-only or IPv6-only, one finding each; no speed test, under 1 packet/s | `interval` 5m, `sample_every` 30, `pings` 5, `gateway` (auto: the default route), `internet`, `isp_hop`, `ipv6` (auto), `internet6`, `dns_name`, `dns_system`, `dns_servers`, `dns_ms`, `rtt_ms`, `rtt_rise_x`, `rtt_checks`, `episode_quiet`, `wifi`, `wifi_signal_pct`, `windows_host`, `isp_hop_find`, `path_on_burst`, `mtu_check`, `mtu_host`; approvals for each `ping`, `ping.exe`, `ip route`, `route`, `resolvectl`, `dig`, `nmcli`, `netsh.exe`, `powershell.exe`, `tracert.exe`, `tracepath`, `traceroute`, `pathping.exe`, `mtr`, `system_profiler` and `netstat` read |

## Ingest presets

This plugin also holds ingest presets for the ingest lanes of herdr-graph-engineering: `plugin-ingest-github-issues`, `plugin-ingest-jira`, `plugin-ingest-clickup`, `plugin-ingest-clickup-connector` and `plugin-ingest-command` (`bash "../../scripts/preset.sh" ingest-list`). They start through `herdr-graph-engineering:ingest` (OpenCode: `ingest`), never through `start` here: that skill renders one with `preset.sh ingest-render` and asks the user once.

Every option, its type and its default: `preset.sh show NAME`. A user adds a preset with a file in `<repo>/.herdr-graph/monitor-presets/` (the team's) or `${XDG_CONFIG_HOME:-~/.config}/herdr-graph/monitor-presets/` (their own); the README of this plugin gives the schema.
