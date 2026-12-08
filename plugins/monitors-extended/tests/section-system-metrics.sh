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
stub powershell.exe 'case "$*" in *Win32_Processor*) printf "12.5\r\n" ;; *Win32_OperatingSystem*) printf "61.2\r\n" ;; *Win32_LogicalDisk*) printf "C: used=40.1%% size=476.3GB\r\nD: used=10%% size=931.5GB\r\n" ;; *MSAcpi*) printf "n/a: MSAcpi_ThermalZoneTemperature did not answer\r\n" ;; esac'
stub df 'printf "Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/sdb 1000 420 580 42%% /\ntmpfs 100 1 99 1%% /run\nC:\\\\ 2000 1500 500 75%% /mnt/c\n"'

# fixture files: /proc and /sys of a Linux host
mkdir -p "$SM_ROOT/proc/sys/kernel" "$SM_ROOT/sys/class/thermal/thermal_zone0" "$SM_ROOT/sys/class/hwmon/hwmon0"
printf 'cpu  100 0 50 800 50 0 0 0 0 0\ncpu0 100 0 50 800 50 0 0 0 0 0\n' >"$SM_ROOT/proc/stat"
printf 'MemTotal:       16000 kB\nMemFree:         2000 kB\nMemAvailable:    4000 kB\n' >"$SM_ROOT/proc/meminfo"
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
        check_rc "render ($l): at most 7 streams" 0 "$(jq 'length > 7 | if . then 1 else 0 end' <<<"$s")"
        for id in cpu mem disk load temps log alerts; do check "render ($l): a $id stream" "\"$id\"" "$(jq -c '[.[].id]' <<<"$s")"; done
        check "render ($l): disk is a table" '"table"' "$(jq -c '.[] | select(.id == "disk") | .kind' <<<"$s")"
        check "render ($l): temps is a table" '"table"' "$(jq -c '.[] | select(.id == "temps") | .kind' <<<"$s")"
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
            check "render ($l): the approval is a rendered read: ${a:0:50}" "cmd: $a" "$(sm_probes "$j" | jq -r '.[].read')"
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
check_rc "linux: one approval" 1 "$(jq '.approvals | length' <<<"$j")"
check "linux: load1 has the load test" '"test":"< ' "$(sm_probes "$j" | jq -c '.[] | select(.name == "load1")')"
check "linux: mem-used has the memory test" '"test":"< 90"' "$(sm_probes "$j" | jq -c '.[] | select(.name == "mem-used")')"
check "linux: an option reaches a test" '"test":"< 70"' "$(sm "$SM_TOOLS" "$SM_ROOT" render "$SM" --os linux --set mem_pct=70 | jq -r '.probes' | yq -o=json -I=0 '.probes[] | select(.name == "mem-used")')"

# --- a missing tool or file gives n/a, never a failure ---
j="$(sm "$SM_NONE" "$SM_EMPTY" render "$SM" --os linux)"
r="$(sm_read "$j" sensors)"
check "missing tool: sensors renders an n/a read" "cmd: awk 'BEGIN {print \"n/a: sensors is not installed\"}'" "$r"
check "missing tool: the n/a read prints n/a and exits 0" "n/a: sensors is not installed|0" "$(sm_run "$r")|$?"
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
check "wsl: win-cpu reads Win32_Processor LoadPercentage" "LoadPercentage" "$(sm_read "$j" win-cpu)"
check "wsl: win-cpu prints only the number" "12.5" "$(sm_run "$(sm_read "$j" win-cpu)")"
check_absent "wsl: win-cpu prints no carriage return" $'\r' "$(sm_run "$(sm_read "$j" win-cpu)")"
check "wsl: win-mem reads Win32_OperatingSystem" "Win32_OperatingSystem" "$(sm_read "$j" win-mem)"
check "wsl: win-mem gives the host memory" "61.2" "$(sm_run "$(sm_read "$j" win-mem)")"
check "wsl: win-disk reads Win32_LogicalDisk" "Win32_LogicalDisk" "$(sm_read "$j" win-disk)"
check "wsl: win-disk lists each drive" "D: used=10% size=931.5GB" "$(sm_run "$(sm_read "$j" win-disk)")"
check "wsl: win-temps reads MSAcpi_ThermalZoneTemperature" "MSAcpi_ThermalZoneTemperature" "$(sm_read "$j" win-temps)"
check "wsl: win-temps prints n/a when the class does not answer" "n/a: MSAcpi_ThermalZoneTemperature did not answer" "$(sm_run "$(sm_read "$j" win-temps)")"
check "wsl: a CIM read prints n/a itself on an error" 'catch { "n/a: ' "$(sm_read "$j" win-cpu)"
check_rc "wsl: each powershell read needs an approval, sensors too" 5 "$(jq '.approvals | length' <<<"$j")"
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
    check "windows, windows_host=false: no approval" "[]" "$(jq -c '.approvals' <<<"$j")"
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
