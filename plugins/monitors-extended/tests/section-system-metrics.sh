#!/usr/bin/env bash
# section-system-metrics.sh -- sourced by run-tests.sh; do not run standalone.
# The monitor-system-metrics preset: one variant per OS (linux, macos, wsl, windows), the render-time
# tool check (requires: a missing tool renders an n/a read, never an error), the render-time file
# globs (files:), the reads that need an approval (approve:), and the reads themselves on stub
# tools and fixture files. Hermetic: HERDR_PRESET_TOOL_PATH names the only folder where tools are
# found, and HERDR_PRESET_ROOT is the root for the file globs and the WSL check.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/monitors-extended/tests/run-tests.sh" >&2; exit 2; }
echo "== presets: monitor-system-metrics =="

SM=monitor-system-metrics
SM_TMP="$(mktemp -d)"
SM_REPO="$SM_TMP/repo"
git_repo "$SM_REPO"
SM_TOOLS="$SM_TMP/tools" SM_NONE="$SM_TMP/none" SM_ROOT="$SM_TMP/root" SM_EMPTY="$SM_TMP/empty"
mkdir -p "$SM_TOOLS" "$SM_NONE" "$SM_ROOT" "$SM_EMPTY" "$SM_TMP/home" "$SM_TMP/config"

# stub tools: each prints a fixed answer of the real tool
stub() { printf '#!/bin/sh\n%s\n' "$2" >"$SM_TOOLS/$1" && chmod +x "$SM_TOOLS/$1"; }
stub sensors 'printf "coretemp-isa-0000\nPackage id 0:  +52.0°C  (high = +80.0°C)\nCore 0:        +49.0°C\nfan1: 1200 RPM\n"'
stub vm_stat 'printf "Mach Virtual Memory Statistics: (page size of 16384 bytes)\nPages free:      100.\nPages active:      300.\nPages inactive:      200.\nPages speculative:      0.\nPages wired down:      200.\nPages occupied by compressor:      200.\n"'
stub pmset 'printf "Note: No thermal warning level has been recorded\nNote: No performance warning level has been recorded\n"'
stub powershell.exe 'case "$*" in *"Get-Command nvidia-smi.exe"*) printf "tz-tztz0=87.1 gpu0=55.78\r\n" ;; *LastBootUpTime*) printf "boot 2026-12-01 08:00 up 8d 2h\r\nreboot pending: yes (WindowsUpdate)\r\n" ;; *PerfOS_Processor*) printf "17.7\r\n" ;; *Win32_OperatingSystem*) printf "61.2\r\n" ;; *Win32_LogicalDisk*) printf "C: used=40.1%% size=476.3GB\r\nD: used=10%% size=931.5GB\r\n" ;; *ThermalZoneInformation*) printf "\\_TZ.TZ0 90.1C\r\n" ;; *MSAcpi*) printf "n/a: MSAcpi_ThermalZoneTemperature did not answer\r\n" ;; *Win32_PageFileUsage*) printf "37.5\r\n" ;; *Get-PhysicalDisk*) printf "Samsung SSD 980 health=Healthy op=OK temp=41C wear=3%%\r\nWDC WD20 health=Warning op=Degraded\r\n" ;; esac'
stub nvidia-smi 'printf "0, NVIDIA GeForce RTX 3080, 12, 2048, 10240, 47, 85.50\n"'
stub nvidia-smi.exe 'printf "0, NVIDIA GeForce RTX 4070, 95, 9000, 12000, 88, 120.00\r\n"'
stub smartctl 'printf "smartctl 7.4\n=== START OF READ SMART DATA SECTION ===\nSMART overall-health self-assessment test result: PASSED\n"'
stub sysctl 'printf "vm.swapusage: total = 2048.00M  used = 512.00M  free = 1536.00M  (encrypted)\n"'
# empty tools: each prints nothing (a tool with no device or no data)
SM_ETOOLS="$SM_TMP/etools" && mkdir -p "$SM_ETOOLS"
for k in nvidia-smi nvidia-smi.exe smartctl sysctl; do printf '#!/bin/sh\nexit 0\n' >"$SM_ETOOLS/$k" && chmod +x "$SM_ETOOLS/$k"; done
stub df 'printf "Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/sdb 1000 420 580 42%% /\ntmpfs 100 1 99 1%% /run\nC:\\\\ 2000 1500 500 75%% /mnt/c\n"'

# fixture files: /proc and /sys of a Linux host
mkdir -p "$SM_ROOT/proc/sys/kernel" "$SM_ROOT/sys/class/thermal/thermal_zone0" "$SM_ROOT/sys/class/hwmon/hwmon0"
printf 'cpu  100 0 50 800 50 0 0 0 0 0\ncpu0 100 0 50 800 50 0 0 0 0 0\n' >"$SM_ROOT/proc/stat"
printf 'MemTotal:       16000 kB\nMemFree:         2000 kB\nMemAvailable:    4000 kB\nSwapTotal:       8000 kB\nSwapFree:        6000 kB\n' >"$SM_ROOT/proc/meminfo"
printf '694861.25 1200000.00\n' >"$SM_ROOT/proc/uptime"
mkdir -p "$SM_ROOT/dev" && printf 'x' >"$SM_ROOT/dev/sda"
printf '1.50 1.40 1.30 2/300 4000\n' >"$SM_ROOT/proc/loadavg"
printf '6.6.87.2-microsoft-standard-WSL2\n' >"$SM_ROOT/proc/sys/kernel/osrelease"
printf 'x86_pkg_temp\n' >"$SM_ROOT/sys/class/thermal/thermal_zone0/type"
printf '45000\n' >"$SM_ROOT/sys/class/thermal/thermal_zone0/temp"
printf 'coretemp\n' >"$SM_ROOT/sys/class/hwmon/hwmon0/name"
printf '50000\n' >"$SM_ROOT/sys/class/hwmon/hwmon0/temp1_input"

# sm TOOLPATH ROOT ARGS...: preset.sh with the tools of TOOLPATH and the files of ROOT
sm() {
    local tp="$1" root="$2"
    shift 2
    (cd "$SM_REPO" && env HOME="$SM_TMP/home" XDG_CONFIG_HOME="$SM_TMP/config" HERDR_PRESET_NOW=1796083200 \
        HERDR_PRESET_TOOL_PATH="$tp" HERDR_PRESET_ROOT="$root" bash "$PLUGIN/scripts/preset.sh" "$@")
}
sm_probes() { jq -r '.probes' <<<"$1" | yq -o=json -I=0 '.probes'; }
sm_read() { sm_probes "$1" | jq -r --arg n "$2" '.[] | select(.name == $n) | .read'; }
sm_names() { sm_probes "$1" | jq -c '[.[].name]'; }
# sm_run READ: the read (without cmd:) with the stub tools first on PATH and /proc from the fixtures
sm_run() {
    local r="${1#cmd: }" q="'"
    # the quote through a variable: bash 3.2 keeps the backslash of \' in the replacement
    r="${r//${q}\/proc\//${q}$SM_ROOT/proc/}"
    PATH="$SM_TOOLS:$FIX/stub-ps:$PATH" PS_STUB_FILE="$SM_TMP/ps.tsv" bash -c "$r" 2>&1
}
printf '1\t0\tS\t01:00\t30.0\t0.1\t100\tinit\n2\t1\tS\t01:00\t50.0\t0.1\t100\tnode x\n' >"$SM_TMP/ps.tsv"
# sm_run_with TOOLS READ: sm_run with another stub tool folder first on PATH
sm_run_with() { local t="$1"; shift; (SM_TOOLS="$t" sm_run "$@"); }

out="$(sm "$SM_TOOLS" "$SM_ROOT" list 2>&1)"
check "list: names $SM from the plugin" "$SM	plugin	" "$out"
check "check: the plugin preset $SM passes the schema" "PRESET OK $SM" "$(sm "$SM_TOOLS" "$SM_ROOT" check "$PLUGIN/presets/$SM.yaml" 2>&1)"

# --- every variant, with every tool and with none ---
for tp in "$SM_TOOLS" "$SM_NONE"; do
    tl=tools && [ "$tp" = "$SM_NONE" ] && tl="no tools"
    for os in linux macos wsl windows; do
        j="$(sm "$tp" "$SM_ROOT" render "$SM" --os "$os" 2>&1)"
        l="$os, $tl"
        check_rc "render ($l): one JSON object" 0 "$(jq -e 'type == "object"' <<<"$j" >/dev/null 2>&1; echo $?)"
        check "render ($l): the default lane name has one monitor- prefix" '"monitor-system-metrics"' "$(jq -c '.lane' <<<"$j")"
        all="$(jq -r '[.inputs.targets, .probes, .idea] | join("\n")' <<<"$j")"
        left="$(grep -oE '\{[a-z_]+\}' <<<"$all" | sort -u | tr '\n' ' ')"
        check_rc "render ($l): no placeholder is left ($left)" 0 "${#left}"
        # shellcheck disable=SC2016  # the literal text ${, not an expansion
        check_absent "render ($l): no shell variable is left" '${' "$(jq -r '.inputs.targets' <<<"$j")"
        n="$(sm_probes "$j" | jq 'length')"
        check_rc "render ($l): probe names are unique" "$n" "$(sm_probes "$j" | jq '[.[].name] | unique | length')"
        check_rc "render ($l): no os, when, requires, files or approve key reaches the probes file" 0 \
            "$(sm_probes "$j" | jq '[.[] | keys[] | select(. == "os" or . == "when" or . == "requires" or . == "files" or . == "approve" or . == "unless")] | length')"
        check_absent "render ($l): P3 no judge" "judge" "$(sm_probes "$j" | jq -c '[.[].parse]')"
        while IFS= read -r r; do
            ok=1
            if [[ "$r" =~ \|\ head\ -n\ ([0-9]+)(\ \|\ cut\ -c1-300)?$ ]]; then [ "${BASH_REMATCH[1]}" -le 20 ] && ok=0
            elif [[ "$r" =~ ^cmd:\ awk\ \'BEGIN\ \{print\ \"n/a:\ [^\"]*\"\}\'$ ]]; then ok=0 # one line
            elif [[ "$r" =~ ^cmd:\ head\ -n\ 1\ \' ]]; then ok=0
            fi
            check_rc "render ($l): P5 fits in its probe line: ${r:0:60}" 0 "$ok"
        done < <(sm_probes "$j" | jq -r '.[] | select((.parse // "") == "") | .read')
        s="$(jq -c '.streams' <<<"$j")"
        check_rc "render ($l): at most 10 streams" 0 "$(jq 'length > 10 | if . then 1 else 0 end' <<<"$s")"
        for id in cpu mem disk load temps gpu health log alerts; do check "render ($l): a $id stream" "\"$id\"" "$(jq -c '[.[].id]' <<<"$s")"; done
        check "render ($l): disk is a table" '"table"' "$(jq -c '.[] | select(.id == "disk") | .kind' <<<"$s")"
        check "render ($l): temps is a table" '"table"' "$(jq -c '.[] | select(.id == "temps") | .kind' <<<"$s")"
        check "render ($l): gpu is a table" '"table"' "$(jq -c '.[] | select(.id == "gpu") | .kind' <<<"$s")"
        check "render ($l): health is a table" '"table"' "$(jq -c '.[] | select(.id == "health") | .kind' <<<"$s")"
        check "render ($l): log is a log" '"log"' "$(jq -c '.[] | select(.id == "log") | .kind' <<<"$s")"
        names="$(sm_probes "$j" | jq -r '.[].name')"
        while IFS=$'\t' read -r id from; do
            ok=1
            case "$from" in *finding*) ok=0 ;; esac
            while IFS= read -r pn; do case " $from " in *"$pn"*) ok=0 ;; esac; done <<<"$names"
            check_rc "render ($l): stream $id comes from a rendered probe" 0 "$ok"
        done < <(jq -r '.streams[] | [.id, .from] | @tsv' <<<"$j")
        check "render ($l): the brief says n/a never fails the check" "n/a: " "$(jq -r '.idea' <<<"$j")"
        # every n/a read has no parse and no test
        check_rc "render ($l): an n/a read has no parse and no test" 0 \
            "$(sm_probes "$j" | jq '[.[] | select((.read | startswith("cmd: awk \u0027BEGIN {print \"n/a: ")) and (.parse != null or .test != null))] | length')"
        # every approval is the exact read of a rendered probe
        while IFS= read -r a; do
            [ -n "$a" ] || continue
            check "render ($l): the approval is a rendered probe or feeder read: ${a:0:50}" "cmd: $a" "$(sm_probes "$j" | jq -r '.[].read'; jq -r '.feeders[].read' <<<"$j")"
        done < <(jq -r '.approvals[]' <<<"$j")
    done
done

# --- linux ---
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os linux)"
for n in cpu-stat mem-used load1 disk temps sensors; do check "linux: a $n probe" "\"$n\"" "$(sm_names "$j")"; done
check_absent "linux: no Windows host read" "win-" "$(sm_names "$j")"
check_absent "linux: no powershell" "powershell" "$(jq -r '.probes' <<<"$j")"
check "linux: cpu-stat reads the first line of /proc/stat" "cpu  100 0 50 800 50" "$(sm_run "$(sm_read "$j" cpu-stat)")"
check "linux: mem-used is (MemTotal - MemAvailable) / MemTotal" "75.0" "$(sm_run "$(sm_read "$j" mem-used)")"
check "linux: load1 reads /proc/loadavg" "1.50" "$(sm_run "$(sm_read "$j" load1)")"
out="$(sm_run "$(sm_read "$j" disk)")"
check "linux: disk lists a mount with its used share" "/ 42%" "$out"
check "linux: disk lists the Windows drive in WSL" "/mnt/c 75%" "$out"
check_absent "linux: disk skips tmpfs" "/run" "$out"
check "linux: temps reads the render-time thermal zone files" "'$SM_ROOT/sys/class/thermal/thermal_zone0/temp'" "$(sm_read "$j" temps)"
out="$(sm_run "$(sm_read "$j" temps)")"
check "linux: temps gives a thermal zone in degrees C" "thermal_zone0 x86_pkg_temp temp=45" "$out"
check "linux: temps gives a hwmon sensor in degrees C" "hwmon0 coretemp temp1_input=50" "$out"
check "linux: sensors lists the temperature lines" "Package id 0:  +52.0" "$(sm_run "$(sm_read "$j" sensors)")"
check_absent "linux: sensors drops lines with no temperature" "RPM" "$(sm_run "$(sm_read "$j" sensors)")"
check "linux: sensors needs the user's approval" "sensors -A" "$(jq -r '.approvals[]' <<<"$j")"
check_rc "linux: three approvals (sensors, nvidia-smi, smartctl on the readable device)" 3 "$(jq '.approvals | length' <<<"$j")"
check "linux: load1 has the load test" '"test":"< ' "$(sm_probes "$j" | jq -c '.[] | select(.name == "load1")')"
check "linux: mem-used has the memory test" '"test":"< 90"' "$(sm_probes "$j" | jq -c '.[] | select(.name == "mem-used")')"
check "linux: an option reaches a test" '"test":"< 70"' "$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os linux --set mem_pct=70 | jq -r '.probes' | yq -o=json -I=0 '.probes[] | select(.name == "mem-used")')"

# --- a missing tool or file gives n/a, never a failure ---
j="$(sm "$SM_NONE" "$SM_EMPTY" render "$SM" --os linux)"
r="$(sm_read "$j" sensors)"
check "missing tool: sensors renders an n/a read" "cmd: awk 'BEGIN {print \"n/a: sensors is not installed (install it, then start the monitor again)\"}'" "$r"
check "missing tool: the n/a read prints n/a and exits 0" "n/a: sensors is not installed (install it, then start the monitor again)|0" "$(sm_run "$r")|$?"
check "missing tool: no approval for a tool that is not there" "[]" "$(jq -c '.approvals' <<<"$j")"
SM_NOTEMP="$SM_TMP/notemp" && mkdir -p "$SM_NOTEMP/sys/class/hwmon/hwmon0" && printf 'AC1\n' >"$SM_NOTEMP/sys/class/hwmon/hwmon0/name"
check "no temperature: a chip with a name and no temperature file gives n/a" "n/a: the thermal files hold no temperature" "$(sm_run "$(sm_read "$(sm "$SM_NONE" "$SM_NOTEMP" render "$SM" --os linux)" temps)")"
r="$(sm_read "$j" temps)"
check "no file: temps renders an n/a read" "n/a: no file matches" "$r"
check "no file: the n/a read runs" "n/a: no file matches" "$(sm_run "$r")"
check "missing tool: the linux reads that need no tool stay" "head -n 1 '/proc/stat'" "$(sm_read "$j" cpu-stat)"
j="$(sm "$SM_NONE" "$SM_ROOT" render "$SM" --os wsl)"
for n in win-cpu win-mem win-disk win-temps; do
    check "missing tool: wsl $n renders n/a when powershell.exe is not there" "n/a: powershell.exe is not installed" "$(sm_read "$j" "$n")"
done
check "missing tool: wsl has no approval without powershell.exe" "[]" "$(jq -c '.approvals' <<<"$j")"
j="$(sm "$SM_NONE" "$SM_ROOT" render "$SM" --os macos)"
check "missing tool: macos mem-used is n/a without vm_stat" "n/a: vm_stat is not installed" "$(sm_read "$j" mem-used)"
check "missing tool: macos therm is n/a without pmset" "n/a: pmset is not installed" "$(sm_read "$j" therm)"

# --- wsl: the Linux reads of the VM and the CIM reads of the Windows host ---
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os wsl)"
for n in cpu-stat mem-used load1 disk temps win-cpu win-mem win-disk win-temps; do check "wsl: a $n probe" "\"$n\"" "$(sm_names "$j")"; done
check "wsl: win-cpu reads the processor performance counter _Total" "Win32_PerfFormattedData_PerfOS_Processor" "$(sm_read "$j" win-cpu)"
check "wsl: win-cpu reads PercentProcessorTime" "PercentProcessorTime" "$(sm_read "$j" win-cpu)"
check_absent "wsl: win-cpu does not use LoadPercentage (it reads far above the real total)" "LoadPercentage" "$(sm_read "$j" win-cpu)"
check "wsl: win-cpu prints only the number" "17.7" "$(sm_run "$(sm_read "$j" win-cpu)")"
check_absent "wsl: win-cpu prints no carriage return" $'\r' "$(sm_run "$(sm_read "$j" win-cpu)")"
check "wsl: win-mem reads Win32_OperatingSystem" "Win32_OperatingSystem" "$(sm_read "$j" win-mem)"
check "wsl: win-mem gives the host memory" "61.2" "$(sm_run "$(sm_read "$j" win-mem)")"
check "wsl: win-disk reads Win32_LogicalDisk" "Win32_LogicalDisk" "$(sm_read "$j" win-disk)"
check "wsl: win-disk lists each drive" "D: used=10% size=931.5GB" "$(sm_run "$(sm_read "$j" win-disk)")"
check "wsl: win-temps reads MSAcpi_ThermalZoneTemperature" "MSAcpi_ThermalZoneTemperature" "$(sm_read "$j" win-temps)"
check "wsl: win-temps gives the thermal zone counter in degrees C" "_TZ.TZ0 90.1C" "$(sm_run "$(sm_read "$j" win-temps)")"
check "wsl: a CIM read prints n/a itself on an error" 'catch { "n/a: ' "$(sm_read "$j" win-cpu)"
check_rc "wsl: each of the 7 powershell reads and the temp-history feeder need an approval, sensors, nvidia-smi and smartctl too" 11 "$(jq '.approvals | length' <<<"$j")"
check_absent "wsl: no double quote reaches the shell outside single quotes" '-Command "' "$(sm_read "$j" win-cpu)"
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os wsl --set windows_host=false)"
check_absent "wsl: windows_host=false drops the host reads" "win-" "$(sm_names "$j")"
check_absent "wsl: and their approvals" "powershell" "$(jq -c '.approvals' <<<"$j")"
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os wsl)"
check "wsl: a /mnt/X mount and the win-disk drive X: are one drive in the checks" "a /mnt/X mount and the win-disk drive X: are one drive" "$(jq -r '.idea' <<<"$j")"
check "wsl: and in the finding rule" "one finding for a /mnt/X mount and its win-disk drive X:" "$(jq -r '.idea' <<<"$j" | sed -n '/^Findings/,/^Re-raise/p')"
check "wsl: and in the disk stream" "one row for a /mnt/X mount and its win-disk drive X:" "$(jq -c '.streams[] | select(.id == "disk") | .from' <<<"$j")"

# --- windows (Git Bash): the same CIM reads, no load average ---
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os windows)"
for n in win-cpu win-mem win-disk win-temps load1; do check "windows: a $n probe" "\"$n\"" "$(sm_names "$j")"; done
check_absent "windows: no /proc read" "/proc/" "$(jq -r '.probes' <<<"$j")"
check "windows: load1 is n/a" "n/a: Windows has no load average" "$(sm_run "$(sm_read "$j" load1)")"
check_absent "windows: no df disk probe beside win-disk (one read a drive)" '"disk"' "$(sm_names "$j")"
# windows_host=false: every metric still has a probe; the host ones print n/a, disk comes from df
for tp in "$SM_TOOLS" "$SM_NONE"; do
    j="$(sm "$tp" "$SM_ROOT" render "$SM" --os windows --set windows_host=false)"
    for n in win-cpu win-mem disk load1 win-temps; do check "windows, windows_host=false: a $n probe" "\"$n\"" "$(sm_names "$j")"; done
    for n in win-cpu win-mem win-temps; do
        check "windows, windows_host=false: $n prints n/a" "n/a: windows_host=false: the Windows host is not read" "$(sm_run "$(sm_read "$j" "$n")")"
    done
    check_absent "windows, windows_host=false: no win-disk" '"win-disk"' "$(sm_names "$j")"
    check_absent "windows, windows_host=false: no powershell read" "powershell" "$(jq -r '.probes' <<<"$j")"
    check_absent "windows, windows_host=false: no powershell approval" "powershell" "$(jq -c '.approvals' <<<"$j")"
    check_rc "windows, windows_host=false: at most the nvidia-smi.exe approval (Git Bash runs it, no host read)" 0 "$(jq '[.approvals[] | select(startswith("nvidia-smi.exe ") | not)] | length' <<<"$j")"
done
check "windows, windows_host=false: disk lists the Git Bash mounts with df" "/ 42%" "$(sm_run "$(sm_read "$j" disk)")"

# --- macos ---
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os macos --set cpus=4)"
for n in cpu-busy mem-used load1 disk therm; do check "macos: a $n probe" "\"$n\"" "$(sm_names "$j")"; done
check_absent "macos: no /proc read" "/proc/" "$(jq -r '.probes' <<<"$j")"
check "macos: cpu-busy is the CPU sum of all processes over the CPU count" "20.0" "$(sm_run "$(sm_read "$j" cpu-busy)")"
check "macos: mem-used from vm_stat (active + wired + compressed)" "70.0" "$(sm_run "$(sm_read "$j" mem-used)")"
check "macos: therm reads pmset -g therm" "pmset -g therm" "$(sm_read "$j" therm)"
check "macos: load1 from uptime" "cmd: uptime" "$(sm_read "$j" load1)"
check "macos: vm_stat needs an approval" "vm_stat" "$(jq -r '.approvals[]' <<<"$j")"
check "macos: pmset needs an approval" "pmset -g therm" "$(jq -r '.approvals[]' <<<"$j")"
check_absent "macos: no powermetrics (it needs sudo)" "powermetrics" "$(jq -r '.probes' <<<"$j")"
check "macos: the brief says powermetrics is skipped" "powermetrics" "$(jq -r '.idea' <<<"$j")"

# --- macOS: real output shapes (BSD tools), in English and with the decimal comma of some locales ---
SM_MAC="$SM_TMP/mac" SM_MACC="$SM_TMP/mac-comma" && mkdir -p "$SM_MAC" "$SM_MACC"
mstub() { printf '#!/bin/sh\n%s\n' "$3" >"$1/$2" && chmod +x "$1/$2"; }
mstub "$SM_MAC" uptime 'printf "18:01  up 3 days,  2:04, 2 users, load averages: 2.31 1.97 1.80\n"'
mstub "$SM_MAC" ps 'printf "  30.0\n  50.0\n   0.0\n"'
mstub "$SM_MAC" vm_stat 'printf "Mach Virtual Memory Statistics: (page size of 16384 bytes)\nPages free:                               10000.\nPages active:                             30000.\nPages inactive:                           20000.\nPages speculative:                            0.\nPages throttled:                              0.\nPages wired down:                         20000.\nPages purgeable:                           1234.\n\"Translation faults\":                 123456789.\nFile-backed pages:                        15000.\nAnonymous pages:                          35000.\nPages stored in compressor:               90000.\nPages occupied by compressor:             20000.\n"'
mstub "$SM_MAC" sysctl 'printf "vm.swapusage: total = 4096.00M  used = 1024.00M  free = 3072.00M  (encrypted)\n"'
mstub "$SM_MAC" ioreg 'printf "+-o AppleSmartBattery  <class AppleSmartBattery>\n    {\n      \"VirtualTemperature\" = 3100\n      \"Temperature\" = 3012\n    }\n"'
mstub "$SM_MAC" diskutil 'printf "   Device Identifier:         disk0\n   Solid State:               Yes\n   SMART Status:              Verified\n"'
mstub "$SM_MAC" pmset 'printf "Note: No thermal warning level has been recorded\nNote: No performance warning level has been recorded\nNote: No CPU power status has been recorded\n"'
mstub "$SM_MAC" df 'printf "Filesystem     1024-blocks      Used Available Capacity  Mounted on\n/dev/disk3s1s1   971350180  10234567 500000000     3%%    /\ndevfs                  219       219         0   100%%    /dev\n/dev/disk3s5     971350180 400000000 500000000    45%%    /System/Volumes/Data\nmap auto_home            0         0         0   100%%    /System/Volumes/Data/home\n"'
mstub "$SM_MACC" uptime 'printf "18:01  up 3 days,  2:04, 2 users, load averages: 2,31 1,97 1,80\n"'
mstub "$SM_MACC" ps 'printf "  30,0\n  50,0\n   0,0\n"'
mstub "$SM_MACC" sysctl 'printf "vm.swapusage: total = 4096,00M  used = 1024,00M  free = 3072,00M  (encrypted)\n"'
mstub "$SM_MACC" ioreg 'printf "+-o IOResources\n"'
mstub "$SM_MACC" diskutil 'printf "   Device Identifier:         disk0\n"'
j="$(sm "$SM_MAC" "$SM_EMPTY" render "$SM" --os macos --set cpus=4)"
for n in cpu-busy mem-used swap load1 disk therm soc-temp battery-temp smart-disk0 gpu uptime; do check "macos audit: a $n probe" "\"$n\"" "$(sm_names "$j")"; done
check "macos audit: cpu-busy from ps" "20.0" "$(sm_run_with "$SM_MAC" "$(sm_read "$j" cpu-busy)")"
check "macos audit: cpu-busy with the decimal comma" "20.0" "$(sm_run_with "$SM_MACC" "$(sm_read "$j" cpu-busy)")"
check "macos audit: mem-used from vm_stat (active + wired + compressor over all)" "70.0" "$(sm_run_with "$SM_MAC" "$(sm_read "$j" mem-used)")"
check "macos audit: swap from sysctl vm.swapusage" "25.0" "$(sm_run_with "$SM_MAC" "$(sm_read "$j" swap)")"
check "macos audit: swap with the decimal comma" "25.0" "$(sm_run_with "$SM_MACC" "$(sm_read "$j" swap)")"
check_eq "macos audit: load1 from uptime" "2.31" "$(sm_run_with "$SM_MAC" "$(sm_read "$j" load1)")"
check_eq "macos audit: load1 with the decimal comma" "2.31" "$(sm_run_with "$SM_MACC" "$(sm_read "$j" load1)")"
out="$(sm_run_with "$SM_MAC" "$(sm_read "$j" disk)")"
check "macos audit: disk lists the APFS data volume" "/System/Volumes/Data 45%" "$out"
check_absent "macos audit: disk skips devfs" "/dev 100%" "$out"
check_absent "macos audit: disk skips the automounter map" "home 100%" "$out"
check "macos audit: battery temperature from ioreg, no sudo" "battery 30.1C" "$(sm_run_with "$SM_MAC" "$(sm_read "$j" battery-temp)")"
check_rc "macos audit: one battery line (VirtualTemperature is not read)" 1 "$(sm_run_with "$SM_MAC" "$(sm_read "$j" battery-temp)" | grep -c battery)"
check "macos audit: a desktop Mac has no battery temperature" "n/a: no battery temperature (a desktop Mac" "$(sm_run_with "$SM_MACC" "$(sm_read "$j" battery-temp)")"
check "macos audit: SMART status from diskutil, no sudo" "disk0 SMART Verified" "$(sm_run_with "$SM_MAC" "$(sm_read "$j" smart-disk0)")"
check "macos audit: no SMART status is n/a" "n/a: diskutil gave no SMART status" "$(sm_run_with "$SM_MACC" "$(sm_read "$j" smart-disk0)")"
check "macos audit: no CPU or SoC temperature without root, with the reason" "n/a: macOS gives no CPU or SoC temperature without root" "$(sm_run "$(sm_read "$j" soc-temp)")"
check "macos audit: therm from pmset" "thermal warning level" "$(sm_run_with "$SM_MAC" "$(sm_read "$j" therm)")"
check "macos audit: uptime" "up 3 days" "$(sm_run_with "$SM_MAC" "$(sm_read "$j" uptime)")"
for k in ioreg diskutil; do check "macos audit: $k needs an approval" "$k " "$(jq -r '.approvals[]' <<<"$j")"; done
f="$(jq -r '.feeders[] | select(.stream == "load") | .read' <<<"$j")"
check "macos audit: the load feeder with the decimal comma" "load1=2.31 cpus=4" "$(sm_run_with "$SM_MACC" "$f")"
j="$(sm "$SM_NONE" "$SM_EMPTY" render "$SM" --os macos)"
check "macos audit: no ioreg tells what to do" "n/a: ioreg is not installed (install it, then start the monitor again)" "$(sm_read "$j" battery-temp)"

# --- the alias monitor-system-health: the same preset under a second name ---
SH=monitor-system-health
out="$(sm "$SM_TOOLS" "$SM_ROOT" list 2>&1)"
check "alias: list shows both names on one row" "$SM	plugin	" "$(grep -F "$SH" <<<"$out")"
check_rc "alias: list has one row for the preset" 1 "$(grep -c -F "$SH" <<<"$out")"
check "alias: show finds the preset by its alias" "SOURCE plugin $PLUGIN/presets/$SM.yaml" "$(sm "$SM_TOOLS" "$SM_ROOT" show "$SH" 2>&1)"
for os in linux macos wsl windows; do
    a="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SH" --os "$os" 2>&1 | jq -S -c '.' 2>&1)"
    b="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os "$os" 2>&1 | jq -S -c '.' 2>&1)"
    check_eq "alias ($os): render by the alias is the same start request" "$b" "$a"
done
check "alias: start (render) keeps the lane name" '"monitor-system-metrics"' "$(sm "$SM_TOOLS" "$SM_ROOT" render "$SH" --os linux | jq -c '.lane')"
yq '.aliases = ["Bad Name"]' "$PLUGIN/presets/$SM.yaml" >"$SM_TMP/bad-alias.yaml"
sm "$SM_TOOLS" "$SM_ROOT" check "$SM_TMP/bad-alias.yaml" >/dev/null 2>&1
check_rc "alias: schema refuses an alias that is no slug" 2 $?
sm "$SM_TOOLS" "$SM_ROOT" render monitor-system-nothing >/dev/null 2>&1
check_rc "alias: an unknown name is still no preset" 3 $?


# --- GPU: nvidia-smi on Linux (WSL too), nvidia-smi.exe on Windows and on WSL as the fallback ---
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os linux)"
check "gpu: linux reads nvidia-smi --query-gpu" "nvidia-smi --query-gpu=" "$(sm_read "$j" gpu)"
check "gpu: the read uses csv with no header" "--format=csv,noheader" "$(sm_read "$j" gpu)"
out="$(sm_run "$(sm_read "$j" gpu)")"
check "gpu: use, memory and temperature" "gpu0 NVIDIA GeForce RTX 3080 use=12% mem=20.0% temp=47C power=85.50W" "$out"
check "gpu: empty output gives n/a" "n/a: nvidia-smi listed no GPU" "$(sm_run_with "$SM_ETOOLS" "$(sm_read "$j" gpu)")"
check "gpu: nvidia-smi needs an approval" "nvidia-smi --query-gpu" "$(jq -r '.approvals[]' <<<"$j")"
j="$(sm "$SM_NONE" "$SM_EMPTY" render "$SM" --os linux)"
check "gpu: no nvidia-smi gives n/a" "n/a: nvidia-smi is not installed" "$(sm_read "$j" gpu)"
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os windows)"
check "gpu: windows reads nvidia-smi.exe" "nvidia-smi.exe --query-gpu=" "$(sm_read "$j" gpu)"
out="$(sm_run "$(sm_read "$j" gpu)")"
check "gpu: windows drops the carriage return" "gpu0 NVIDIA GeForce RTX 4070 use=95% mem=75.0% temp=88C power=120.00W" "$out"
check_absent "gpu: windows prints no carriage return" $'\r' "$out"
check "gpu: nvidia-smi.exe needs an approval" "nvidia-smi.exe --query-gpu" "$(jq -r '.approvals[]' <<<"$j")"
check "gpu: windows with no nvidia-smi.exe gives n/a" "n/a: nvidia-smi.exe is not installed" "$(sm_read "$(sm "$SM_NONE" "$SM_EMPTY" render "$SM" --os windows)" gpu)"
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os wsl)"
check "gpu: wsl reads nvidia-smi in the VM" "nvidia-smi --query-gpu=" "$(sm_read "$j" gpu)"
check_absent "gpu: wsl with nvidia-smi drops the nvidia-smi.exe read" '"win-gpu"' "$(sm_names "$j")"
SM_EXEONLY="$SM_TMP/exeonly" && mkdir -p "$SM_EXEONLY" && cp "$SM_TOOLS/nvidia-smi.exe" "$SM_TOOLS/powershell.exe" "$SM_EXEONLY/"
j="$(sm "$SM_EXEONLY" "$SM_ROOT" render "$SM" --os wsl)"
check "gpu: wsl with only nvidia-smi.exe reads the Windows host" "nvidia-smi.exe --query-gpu=" "$(sm_read "$j" win-gpu)"
check "gpu: and the VM read is n/a" "n/a: nvidia-smi is not installed" "$(sm_read "$j" gpu)"
check_absent "gpu: wsl with windows_host=false reads no nvidia-smi.exe" "nvidia-smi.exe" "$(sm "$SM_EXEONLY" "$SM_ROOT" render "$SM" --os wsl --set windows_host=false | jq -r '.probes')"
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os macos)"
check "gpu: macos is n/a" "n/a: macOS gives no GPU use without root" "$(sm_run "$(sm_read "$j" gpu)")"
for k in gpu_pct gpu_mem_pct gpu_temp_c swap_pct; do
    check "options: $k" "\"$k\"" "$(yq -o=json -I=0 '[.options[].key]' "$PLUGIN/presets/$SM.yaml")"
done
check "options: gpu_temp_c reaches the brief" "above 70 C" "$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os linux --set gpu_temp_c=70 | jq -r '.idea')"

# --- swap and the Windows page file ---
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os linux)"
check "swap: linux is (SwapTotal - SwapFree) / SwapTotal" "25.0" "$(sm_run "$(sm_read "$j" swap)")"
check "swap: linux has the swap test" '"test":"< 80"' "$(sm_probes "$j" | jq -c '.[] | select(.name == "swap")')"
check "swap: swap_pct reaches the test" '"test":"< 40"' "$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os linux --set swap_pct=40 | jq -r '.probes' | yq -o=json -I=0 '.probes[] | select(.name == "swap")')"
SM_NOSWAP="$SM_TMP/noswap" && mkdir -p "$SM_NOSWAP/proc"
printf 'MemTotal: 16000 kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\n' >"$SM_NOSWAP/proc/meminfo"
r="$(sm_read "$j" swap)" q="'"
r="${r//${q}\/proc\//${q}$SM_NOSWAP/proc/}"
check "swap: no swap gives n/a" "n/a: no swap" "$(bash -c "${r#cmd: }" 2>&1)"
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os macos)"
check "swap: macos reads sysctl vm.swapusage" "sysctl vm.swapusage" "$(sm_read "$j" swap)"
check "swap: macos used share" "25.0" "$(sm_run "$(sm_read "$j" swap)")"
check "swap: macos empty output gives n/a" "n/a: " "$(sm_run_with "$SM_ETOOLS" "$(sm_read "$j" swap)")"
check "swap: sysctl needs an approval" "sysctl vm.swapusage" "$(jq -r '.approvals[]' <<<"$j")"
check "swap: macos with no sysctl gives n/a" "n/a: sysctl is not installed" "$(sm_read "$(sm "$SM_NONE" "$SM_EMPTY" render "$SM" --os macos)" swap)"
for os in wsl windows; do
    j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os "$os")"
    check "swap ($os): win-swap reads Win32_PageFileUsage" "Win32_PageFileUsage" "$(sm_read "$j" win-swap)"
    check "swap ($os): win-swap gives the page file share" "37.5" "$(sm_run "$(sm_read "$j" win-swap)")"
    check "swap ($os): no page file is n/a" '"n/a: no page file' "$(sm_read "$j" win-swap)"
done

# --- temperatures: the next read-only source when MSAcpi_ThermalZoneTemperature gives nothing ---
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os windows)"
r="$(sm_read "$j" win-temps)"
check "temps: win-temps reads MSAcpi_ThermalZoneTemperature as the fallback" "MSAcpi_ThermalZoneTemperature" "$r"
ck="${r%%Win32_PerfFormattedData_Counters_ThermalZoneInformation*}" cm="${r%%MSAcpi_ThermalZoneTemperature*}"
ok=1 && [ "${#ck}" -lt "${#cm}" ] && ok=0
check_rc "temps: the thermal zone counter is the first Windows source, MSAcpi after it" 0 "$ok"
check "temps: the thermal zone performance counter" "Win32_PerfFormattedData_Counters_ThermalZoneInformation" "$r"
check "temps: n/a with the reason when every source is empty" '"n/a: no thermal zone answered' "$r"
check_absent "temps: no driver or tool is installed" "Install-" "$r"
check "temps: the counter in tenths of degrees K" "HighPrecisionTemperature / 10 - 273.15" "$r"
check "temps: the LibreHardwareMonitor sensors when that app runs" "root/LibreHardwareMonitor" "$r"
check "temps: the brief says the counter answers without an administrator" "answers without an administrator" "$(jq -r '.idea' <<<"$j")"

# --- temperature history: kept so a power loss shows the values just before it ---
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os wsl)"
f="$(jq -c '.feeders[] | select(.stream == "temp-history")' <<<"$j")"
check "temp history (wsl): a feeder" '"stream":"temp-history"' "$f"
check "temp history (wsl): every 30 s" '"every":30' "$f"
check "temp history (wsl): as name=C lines" '"as":"lines"' "$f"
check_absent "temp history (wsl): no requires or approve key reaches the feeder" '"approve"' "$f"
check_absent "temp history (wsl): and no requires" '"requires"' "$f"
fr="$(jq -r '.read' <<<"$f")"
check "temp history (wsl): the feeder read needs an approval" "${fr#cmd: }" "$(jq -r '.approvals[]' <<<"$j")"
check "temp history (wsl): the counter, without an administrator" "Win32_PerfFormattedData_Counters_ThermalZoneInformation" "$fr"
check "temp history (wsl): the GPU through nvidia-smi.exe" "nvidia-smi.exe" "$fr"
check_absent "temp history (wsl): no MSAcpi read (it needs an administrator)" "MSAcpi" "$fr"
check "temp history (wsl): the feeder pushes name=C pairs" "tz-tztz0=87.1 gpu0=55.78" "$(sm_run "$fr")"
check_absent "temp history (wsl): no carriage return" $'\r' "$(sm_run "$fr")"
check "temp history (wsl): the stream is fed by the feeder" '"feeder"' "$(jq -c '.streams[] | select(.id == "temp-history") | .mode' <<<"$j")"
check "temp history (wsl): a line chart in C" '"line"' "$(jq -c '.streams[] | select(.id == "temp-history") | .kind' <<<"$j")"
j="$(sm "$SM_NONE" "$SM_ROOT" render "$SM" --os wsl)"
check_absent "temp history (wsl, no powershell.exe): no feeder" "temp-history" "$(jq -c '.feeders' <<<"$j")"
check_absent "temp history (wsl, no powershell.exe): no feeder approval" "Get-Command" "$(jq -c '.approvals' <<<"$j")"
check_absent "temp history (wsl, windows_host=false): no stream" '"temp-history"' "$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os wsl --set windows_host=false | jq -c '[.streams[].id]')"
check "temp history (windows): the agent pushes it" '"agent"' "$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os windows | jq -c '.streams[] | select(.id == "temp-history") | .mode')"
check_absent "temp history (linux): no stream" '"temp-history"' "$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os linux | jq -c '[.streams[].id]')"
yq '.feeders[0].approve = "yes"' "$PLUGIN/presets/$SM.yaml" >"$SM_TMP/bad-feeder.yaml"
sm "$SM_TOOLS" "$SM_ROOT" check "$SM_TMP/bad-feeder.yaml" >/dev/null 2>&1
check_rc "schema: a feeder approve is a bool" 2 $?
yq '.feeders[0].requires = ["a b"]' "$PLUGIN/presets/$SM.yaml" >"$SM_TMP/bad-feeder.yaml"
sm "$SM_TOOLS" "$SM_ROOT" check "$SM_TMP/bad-feeder.yaml" >/dev/null 2>&1
check_rc "schema: a feeder requires lists tool names" 2 $?

# --- disk health ---
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os windows)"
r="$(sm_read "$j" win-diskhealth)"
check "disk health: Get-PhysicalDisk HealthStatus" "HealthStatus" "$r"
check "disk health: OperationalStatus" "OperationalStatus" "$r"
check "disk health: the reliability counter when readable" "Get-StorageReliabilityCounter" "$r"
out="$(sm_run "$r")"
check "disk health: a disk with its health" "Samsung SSD 980 health=Healthy op=OK temp=41C wear=3%" "$out"
check "disk health: a disk that is not Healthy" "WDC WD20 health=Warning" "$out"
check "disk health: no disk is n/a" '"n/a: Get-PhysicalDisk listed no disk"' "$r"
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os linux)"
r="$(sm_read "$j" smart-sda)"
check "disk health: linux smartctl -H on a readable device" "smartctl -H '$SM_ROOT/dev/sda'" "$r"
check "disk health: smartctl health line" "PASSED" "$(sm_run "$r")"
check "disk health: smartctl empty output gives n/a" "n/a: smartctl gave no health line" "$(sm_run_with "$SM_ETOOLS" "$r")"
check "disk health: smartctl needs an approval" "smartctl -H" "$(jq -r '.approvals[]' <<<"$j")"
check "disk health: a device that is missing or not readable without sudo is n/a" "n/a: no file matches /dev/nvme0n1" "$(sm_read "$j" smart-nvme0)"
check "disk health: no smartctl is n/a" "n/a: smartctl is not installed" "$(sm_read "$(sm "$SM_NONE" "$SM_ROOT" render "$SM" --os linux)" smart-sda)"
check_absent "disk health: never sudo" "sudo" "$(jq -r '.probes' <<<"$j")"

# --- uptime and pending reboot: information only ---
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os linux)"
check "uptime: linux from /proc/uptime" "up 8d 1h 1m" "$(sm_run "$(sm_read "$j" uptime)")"
check_absent "uptime: no test (never a finding)" '"test"' "$(sm_probes "$j" | jq -c '.[] | select(.name == "uptime")')"
check "uptime: macos from uptime" "cmd: uptime" "$(sm_read "$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os macos)" uptime)"
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os windows)"
r="$(sm_read "$j" win-uptime)"
check "uptime: windows boot time from LastBootUpTime" "LastBootUpTime" "$r"
check "uptime: pending reboot from a registry read" 'Test-Path "HKLM:' "$r"
check_absent "uptime: no registry write" "Set-ItemProperty" "$r"
out="$(sm_run "$r")"
check "uptime: one line for the boot time" "boot 2026-12-01 08:00 up 8d 2h" "$out"
check "uptime: one line for the pending reboot" "reboot pending: yes (WindowsUpdate)" "$out"
idea="$(jq -r '.idea' <<<"$j")"
check "uptime: the brief says uptime and reboot are never a finding" "never a finding" "$(grep -i 'reboot' <<<"$idea")"

# --- the bars become findings ---
findings="$(jq -r '.idea' <<<"$j" | sed -n '/^Findings/,/^Re-raise/p')"
check "findings: GPU use" "GPU use above 90 %" "$findings"
check "findings: GPU memory" "GPU memory used above 90 %" "$findings"
check "findings: GPU temperature" "GPU temperature above 85 C" "$findings"
check "findings: swap" "Swap or page file used above 80 %" "$findings"
check "findings: a disk that is not Healthy" "not Healthy" "$findings"
check_absent "findings: no uptime finding" "uptime" "$findings"

# --- approvals: each new Windows command once ---
j="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os windows)"
for n in gpu win-swap win-diskhealth win-uptime win-temps; do
    check "approvals (windows): $n" "$(sm_read "$j" "$n" | sed 's/^cmd: //')" "$(jq -r '.approvals[]' <<<"$j")"
done
for tp in "$SM_TOOLS" "$SM_NONE"; do
    j="$(sm "$tp" "$SM_ROOT" render "$SM" --os windows --set windows_host=false)"
    for n in win-swap win-diskhealth win-uptime; do
        check "windows, windows_host=false: $n prints n/a" "n/a: windows_host=false: the Windows host is not read" "$(sm_run "$(sm_read "$j" "$n")")"
    done
done

# --- the OS found at render time ---
SM_UN="$SM_TMP/uname" && mkdir -p "$SM_UN"
smu() { # UNAME-S ROOT -> the rendered probe names, with uname stubbed
    printf '#!/bin/sh\necho %s\n' "$1" >"$SM_UN/uname" && chmod +x "$SM_UN/uname"
    (cd "$SM_REPO" && env HOME="$SM_TMP/home" XDG_CONFIG_HOME="$SM_TMP/config" PATH="$SM_UN:$PATH" \
        HERDR_PRESET_TOOL_PATH="$SM_TOOLS" HERDR_PRESET_ROOT="$2" bash "$PLUGIN/scripts/preset.sh" render "$SM") | jq -r '.probes' | yq -o=json -I=0 '[.probes[].name]'
}
check "auto: Linux with a microsoft kernel is wsl" '"win-cpu"' "$(smu Linux "$SM_ROOT")"
check "auto: and keeps the Linux reads" '"cpu-stat"' "$(smu Linux "$SM_ROOT")"
check_absent "auto: Linux with another kernel is linux" '"win-cpu"' "$(smu Linux "$SM_EMPTY")"
check "auto: MINGW64 is windows" '"win-cpu"' "$(smu MINGW64_NT-10.0-19045 "$SM_EMPTY")"
check_absent "auto: windows has no cpu-stat" '"cpu-stat"' "$(smu MINGW64_NT-10.0-19045 "$SM_EMPTY")"
check "auto: Darwin is macos" '"cpu-busy"' "$(smu Darwin "$SM_EMPTY")"
out="$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os beos 2>&1)"; rc=$?
check_rc "--os: an unknown OS is refused" 2 "$rc"
check "--os: the message names the four" "linux, macos, wsl or windows" "$out"

# --- a preset with Linux variants keeps its Linux reads in WSL ---
check "plugin-perf (wsl): keeps the Linux load read" "cmd: cat /proc/loadavg" "$(sm "$SM_TOOLS" "$SM_ROOT" render plugin-perf --os wsl | jq -r '.probes')"

# --- the schema of the new probe keys ---
bad="$SM_TMP/bad.yaml"
yq '.probes[0].os = "beos"' "$PLUGIN/presets/$SM.yaml" >"$bad"
sm "$SM_TOOLS" "$SM_ROOT" check "$bad" >/dev/null 2>&1
check_rc "schema: an unknown os is refused" 2 $?
yq '.probes[0].os = ["linux", "beos"]' "$PLUGIN/presets/$SM.yaml" >"$bad"
sm "$SM_TOOLS" "$SM_ROOT" check "$bad" >/dev/null 2>&1
check_rc "schema: an unknown os in a list is refused" 2 $?
yq '.probes[0].requires = ["a b"]' "$PLUGIN/presets/$SM.yaml" >"$bad"
sm "$SM_TOOLS" "$SM_ROOT" check "$bad" >/dev/null 2>&1
check_rc "schema: a requires that is no tool name is refused" 2 $?
yq '.probes[0].files = "/x/*"' "$PLUGIN/presets/$SM.yaml" >"$bad"
out="$(sm "$SM_TOOLS" "$SM_ROOT" check "$bad" 2>&1)"; rc=$?
check_rc "schema: files with no {files} in the read is refused" 2 "$rc"
check "schema: the message names files" "files" "$out"
yq '.probes[0].approve = "yes"' "$PLUGIN/presets/$SM.yaml" >"$bad"
sm "$SM_TOOLS" "$SM_ROOT" check "$bad" >/dev/null 2>&1
check_rc "schema: approve is a bool" 2 $?
yq '.probes[0].unless = "cpus"' "$PLUGIN/presets/$SM.yaml" >"$bad"
sm "$SM_TOOLS" "$SM_ROOT" check "$bad" >/dev/null 2>&1
check_rc "schema: unless names a bool option" 2 $?

rm -rf "${SM_TMP:?}"
