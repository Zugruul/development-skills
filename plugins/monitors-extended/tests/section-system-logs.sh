#!/usr/bin/env bash
# section-system-logs.sh -- sourced by run-tests.sh; do not run standalone.
# The monitor-system-logs preset: one reader per OS (journald, else syslog files, on Linux; the
# unified log on macOS; Get-WinEvent of the Windows host on WSL and Windows), the filters (level,
# channel, provider, event id, text) in each reader, the default of error and critical events, the
# window since the last check, the investigate window (since, to) and the n/a reads. Hermetic: stub
# journalctl, log and powershell.exe in the only folder where tools are found
# (HERDR_PRESET_TOOL_PATH), fixture syslog files under HERDR_PRESET_ROOT, and TZ=UTC.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/monitors-extended/tests/run-tests.sh" >&2; exit 2; }
echo "== presets: monitor-system-logs =="

SL=monitor-system-logs
SL_TMP="$(mktemp -d)"
SL_REPO="$SL_TMP/repo"
git_repo "$SL_REPO"
SL_TOOLS="$SL_TMP/tools" SL_NOJ="$SL_TMP/noj" SL_NONE="$SL_TMP/none" SL_ROOT="$SL_TMP/root" SL_EMPTY="$SL_TMP/empty"
mkdir -p "$SL_TOOLS" "$SL_NOJ" "$SL_NONE" "$SL_ROOT/var/log" "$SL_EMPTY" "$SL_TMP/home" "$SL_TMP/config"
# 2026-12-01T00:00:00Z, and 15:00 that day
SL_NOW=1796083200 SL_NOW15=1796137200

# stub tools: each prints a fixed answer of the real tool, and journalctl, log and powershell.exe
# write their arguments to a file
sl_stub() { printf '#!/bin/sh\n%s\n' "$2" >"$1" && chmod +x "$1"; }
cat >"$SL_TMP/journal.json" <<'EOF'
{"__REALTIME_TIMESTAMP":"1796137500000000","PRIORITY":"2","_SYSTEMD_UNIT":"app.service","SYSLOG_IDENTIFIER":"app","MESSAGE":"app crashed: segfault at 0 password=hunter22","MESSAGE_ID":"fc2e22bc6ee647b6b90729ab34a250b1"}
{"__REALTIME_TIMESTAMP":"1796137560000000","PRIORITY":"3","_SYSTEMD_UNIT":"ssh.service","SYSLOG_IDENTIFIER":"sshd","MESSAGE":"error: connection reset"}
{"__REALTIME_TIMESTAMP":"1796137620000000","PRIORITY":"3","SYSLOG_IDENTIFIER":"kernel","MESSAGE":[1,2,3]}
not json
EOF
sl_stub "$SL_TOOLS/journalctl" "printf '%s\n' \"\$*\" >\"$SL_TMP/journalctl.args\"; cat '$SL_TMP/journal.json'"
cat >"$SL_TMP/unified.ndjson" <<'EOF'
{"timestamp":"2026-12-01 14:05:00.000000+0000","messageType":"Fault","subsystem":"com.example.app","processImagePath":"/Applications/App.app/Contents/MacOS/App","category":"crash","eventMessage":"App quit unexpectedly"}
{"timestamp":"2026-12-01 14:05:10.000000+0000","messageType":"Error","subsystem":"","processImagePath":"/usr/libexec/backupd","category":"","eventMessage":"backup failed"}
EOF
sl_stub "$SL_TOOLS/log" "printf '%s\n' \"\$*\" >\"$SL_TMP/log.args\"; cat '$SL_TMP/unified.ndjson'"
cat >"$SL_TMP/winevent.json" <<'EOF'
{"time":"2026-12-01T14:05:00.0000000Z","level":1,"src":"Microsoft-Windows-Kernel-Power","id":41,"channel":"System","msg":"The system has rebooted without cleanly shutting down first."}
{"time":"2026-12-01T14:05:30.0000000Z","level":2,"src":"Application Error","id":1000,"channel":"Application","msg":"Faulting application name: app.exe"}
EOF
sl_stub "$SL_TOOLS/powershell.exe" "printf '%s\n' \"\$*\" >\"$SL_TMP/ps.args\"; sed 's/\$/\r/' '$SL_TMP/winevent.json'"
# the same tools without journalctl: the syslog fallback
for t in log powershell.exe; do cp "$SL_TOOLS/$t" "$SL_NOJ/$t"; done
printf 'Dec  1 14:05:00 host app[42]: fatal error: out of memory\nDec  1 14:05:01 host cron[7]: job done\nDec  1 14:05:02 host sshd[9]: error: auth failed\n' >"$SL_ROOT/var/log/syslog"

# sl TOOLPATH ROOT ARGS...: preset.sh with the tools of TOOLPATH and the files of ROOT
sl() {
    local tp="$1" root="$2"
    shift 2
    (cd "$SL_REPO" && env TZ=UTC HOME="$SL_TMP/home" XDG_CONFIG_HOME="$SL_TMP/config" HERDR_PRESET_NOW="${SL_AT:-$SL_NOW}" \
        HERDR_PRESET_TOOL_PATH="$tp" HERDR_PRESET_ROOT="$root" bash "$PLUGIN/scripts/preset.sh" "$@")
}
sl_probes() { jq -r '.probes' <<<"$1" | yq -o=json -I=0 '.probes'; }
sl_probe() { sl_probes "$1" | jq -c --arg n "$2" '.[] | select(.name == $n)'; }
sl_read() { sl_probes "$1" | jq -r --arg n "$2" '.[] | select(.name == $n) | .read'; }
sl_names() { sl_probes "$1" | jq -c '[.[].name]'; }
# sl_run READ: the read (without cmd:) with the stub tools first on PATH and /var/log from the fixtures
sl_run() {
    local r="${1#cmd: }"
    r="${r//\'\/var\/log\//\'$SL_ROOT/var/log/}"
    PATH="$SL_TOOLS:$PATH" bash -c "$r" 2>&1
}

out="$(sl "$SL_TOOLS" "$SL_ROOT" list 2>&1)"
check "list: names $SL from the plugin" "$SL	plugin	" "$out"
check "check: the plugin preset $SL passes the schema" "PRESET OK $SL" "$(sl "$SL_TOOLS" "$SL_ROOT" check "$PLUGIN/presets/$SL.yaml" 2>&1)"

# --- every variant, with every tool, without journalctl and with none, plain and investigating ---
for tp in "$SL_TOOLS" "$SL_NOJ" "$SL_NONE"; do
    case "$tp" in "$SL_NOJ") tl="no journalctl" ;; "$SL_NONE") tl="no tools" ;; *) tl=tools ;; esac
    for os in linux macos wsl windows; do
        for inv in "" "since=2026-11-30T13:50:00Z"; do
            l="$os, $tl${inv:+, $inv}"
            j="$(sl "$tp" "$SL_ROOT" render "$SL" --os "$os" ${inv:+--set "$inv"} 2>&1)"
            check_rc "render ($l): one JSON object" 0 "$(jq -e 'type == "object"' <<<"$j" >/dev/null 2>&1; echo $?)"
            check "render ($l): the default lane name" '"monitor-system-logs"' "$(jq -c '.lane' <<<"$j")"
            all="$(jq -r '[.inputs.targets, .probes, .idea] | join("\n")' <<<"$j")"
            left="$(grep -oE '\{[a-z_]+\}' <<<"$all" | sort -u | tr '\n' ' ')"
            check_rc "render ($l): no placeholder is left ($left)" 0 "${#left}"
            n="$(sl_probes "$j" | jq 'length')"
            check_rc "render ($l): probe names are unique" "$n" "$(sl_probes "$j" | jq '[.[].name] | unique | length')"
            check_rc "render ($l): no preset-only key reaches the probes file" 0 \
                "$(sl_probes "$j" | jq '[.[] | keys[] | select(IN("os", "when", "unless", "requires", "absent", "files", "approve"))] | length')"
            check_absent "render ($l): P3 no judge" "judge" "$(sl_probes "$j" | jq -c '[.[].parse]')"
            check_rc "render ($l): every reader saves its whole read (save: true) or prints one n/a line (journal-access: a count)" 0 \
                "$(sl_probes "$j" | jq '[.[] | select(.name != "journal-access" and .save != true and ((.read | startswith("cmd: awk \u0027BEGIN {print \"n/a: ")) | not))] | length')"
            check_rc "render ($l): an n/a read does not save" 0 \
                "$(sl_probes "$j" | jq '[.[] | select((.read | startswith("cmd: awk \u0027BEGIN {print \"n/a: ")) and .save == true)] | length')"
            s="$(jq -c '.streams' <<<"$j")"
            check "render ($l): a log stream of kind log" '"log"' "$(jq -c '.[] | select(.id == "log") | .kind' <<<"$s")"
            check "render ($l): a counts stream of kind table" '"table"' "$(jq -c '.[] | select(.id == "counts") | .kind' <<<"$s")"
            check "render ($l): an events stream of kind line" '"line"' "$(jq -c '.[] | select(.id == "events") | .kind' <<<"$s")"
            check "render ($l): an alerts stream" '"alert"' "$(jq -c '.[] | select(.id == "alerts") | .kind' <<<"$s")"
            check "render ($l): the log stream names level, src, msg, channel and id" "channel" "$(jq -r '.[] | select(.id == "log") | .from' <<<"$s")"
            while IFS= read -r a; do
                [ -n "$a" ] || continue
                check "render ($l): the approval is a rendered read: ${a:0:50}" "cmd: $a" "$(sl_probes "$j" | jq -r '.[].read')"
            done < <(jq -r '.approvals[]' <<<"$j")
            check_rc "render ($l): every reader that runs a tool needs an approval" 0 \
                "$(sl_probes "$j" | jq -r '.[] | select(.read | test("^cmd: (journalctl|log|powershell[.]exe) ")) | .read | sub("^cmd: "; "")' | while IFS= read -r r; do grep -qxF -- "$r" <<<"$(jq -r '.approvals[]' <<<"$j")" || echo x; done | wc -l | tr -d ' ')"
            check "render ($l): the brief says n/a never fails the check" "n/a: " "$(jq -r '.idea' <<<"$j")"
            check "render ($l): the brief says the reads are read-only" "read-only" "$(jq -r '.idea' <<<"$j")"
        done
    done
done

# --- linux: journald ---
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux)"
check "linux: one reader, journald, and its access check" '["journal","journal-access"]' "$(sl_names "$j")"
r="$(sl_read "$j" journal)"
check "linux: journalctl reads JSON" "journalctl --no-pager -q -o json" "$r"
check "default: error and critical on journald (-p err)" " -p err " "$r"
check "window: journald reads the interval since the last check plus 60 s" "--since -360s" "$r"
check "linux: journald needs an approval" "${r#cmd: }" "$(jq -r '.approvals[]' <<<"$j")"
check_absent "linux: no syslog read beside journald" '"syslog"' "$(sl_names "$j")"
check_absent "linux: no Windows host read" "powershell" "$(jq -r '.probes' <<<"$j")"
out="$(sl_run "$r")"
check "linux: journald gives one JSON record per event" '"level":"critical","src":"app.service"' "$out"
check "linux: the record holds the message" '"msg":"app crashed: segfault at 0 password=hunter22"' "$out"
check "linux: and its channel and id" '"channel":"journal","id":"fc2e22bc6ee647b6b90729ab34a250b1"' "$out"
check "linux: the time is ISO-8601 UTC" '"time":"2026-12-01T15:05:00.000000Z"' "$out"
check "linux: a binary message is named, not dropped" '"msg":"(binary message)"' "$out"
check_absent "linux: a line that is no JSON is dropped" "not json" "$out"
check_rc "linux: three events" 3 "$(grep -c '^{' <<<"$out")"
check "linux: the journalctl arguments" "-p err --since -360s" "$(cat "$SL_TMP/journalctl.args")"
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux --set provider=ssh.service --set 'text=reset|refused' --set level=warning --set interval=15m)"
r="$(sl_read "$j" journal)"
check "filters: level warning on journald (-p warning)" " -p warning " "$r"
check "filters: the provider reaches journald's filter" "--arg p 'ssh.service'" "$r"
check "filters: the text reaches journald's filter" "--arg t 'reset|refused'" "$r"
check "filters: the window follows the interval" "--since -960s" "$r"
out="$(sl_run "$r")"
check "filters: journald keeps the provider's events" '"src":"ssh.service"' "$out"
check_absent "filters: journald drops other providers" '"src":"app.service"' "$out"
check "filters: a syslog identifier is a provider too" '"src":"ssh.service"' "$(sl_run "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux --set provider=sshd)" journal)")"
check_rc "filters: the text match drops the rest" 1 "$(grep -c '^{' <<<"$(sl_run "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux --set text=SEGFAULT)" journal)")")"
check "filters: level critical on journald (-p crit)" " -p crit " "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux --set level=critical)" journal)"
check "filters: level debug on journald" " -p debug " "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux --set level=debug)" journal)"
check "max_events caps the read" "tail -n 50" "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux --set max_events=50)" journal)"

# --- linux without journalctl: the syslog files ---
j="$(sl "$SL_NOJ" "$SL_ROOT" render "$SL" --os linux)"
check "no journalctl: a syslog probe" '"syslog"' "$(sl_names "$j")"
check "no journalctl: the journal probe is n/a" "n/a: journalctl is not installed" "$(sl_run "$(sl_read "$j" journal)")"
r="$(sl_read "$j" syslog)"
check "syslog: reads the files found at render time" "'$SL_ROOT/var/log/syslog'" "$r"
out="$(PATH="$SL_TOOLS:$PATH" bash -c "${r#cmd: }" 2>&1)"
check "syslog: keeps the error lines" "fatal error: out of memory" "$out"
check "syslog: a line becomes a JSON record with its program as src" '"src":"app","channel":"syslog"' "$out"
check "syslog: the record keeps the line's time" '"time":"Dec  1 14:05:00"' "$out"
check "syslog: the level comes from the words" '"level":"critical"' "$out"
check "syslog: an error line is error" '"level":"error","src":"sshd"' "$out"
check_absent "syslog: drops the lines below error" "job done" "$out"
out="$(PATH="$SL_TOOLS:$PATH" bash -c "$(sl_read "$(sl "$SL_NOJ" "$SL_ROOT" render "$SL" --os linux --set provider=sshd)" syslog | sed 's/^cmd: //')" 2>&1)"
check "syslog: the provider filter keeps its program" "auth failed" "$out"
check_absent "syslog: and drops the others" "out of memory" "$out"
check_rc "syslog: a read of plain files needs no approval" 0 "$(jq '.approvals | length' <<<"$j")"
j="$(sl "$SL_NOJ" "$SL_EMPTY" render "$SL" --os linux)"
check "no journalctl, no syslog file: syslog is n/a" "n/a: no file matches" "$(sl_run "$(sl_read "$j" syslog)")"

# --- macOS: the unified log ---
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os macos)"
check "macos: one reader, the unified log" '["unified-log"]' "$(sl_names "$j")"
r="$(sl_read "$j" unified-log)"
check "macos: log show in ndjson" "log show --style ndjson" "$r"
check "macos: no log stream (each check reads the window)" "log show" "$r"
check_absent "macos: no log stream" "log stream" "$r"
check "default: error and critical on macOS (error and fault)" "--predicate 'messageType >= 16'" "$r"
check "window: macOS reads the interval plus 60 s, in minutes" "--last 6m" "$r"
out="$(sl_run "$r")"
check "macos: a fault is critical" '"level":"critical","src":"com.example.app"' "$out"
check "macos: the process names the source with no subsystem" '"src":"backupd"' "$out"
check "macos: the category is the channel" '"channel":"crash"' "$out"
check "macos: the approval" "${r#cmd: }" "$(jq -r '.approvals[]' <<<"$j")"
check "macos: level critical is fault" "messageType == 17" "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os macos --set level=critical)" unified-log)"
check "macos: level info adds --info" "--info" "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os macos --set level=info)" unified-log)"
check "macos: level debug adds --debug" "--debug" "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os macos --set level=debug)" unified-log)"
out="$(sl_run "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os macos --set provider=backupd)" unified-log)")"
check "macos: the provider filter keeps a process" "backup failed" "$out"
check_absent "macos: and drops the others" "App quit" "$out"
check "macos: no log tool gives n/a" "n/a: log is not installed" "$(sl_read "$(sl "$SL_NONE" "$SL_ROOT" render "$SL" --os macos)" unified-log)"

# --- WSL: journald of the VM and Get-WinEvent of the Windows host ---
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os wsl)"
check "wsl: journald of the VM" '"journal"' "$(sl_names "$j")"
check "wsl: the Windows host" '"winevent"' "$(sl_names "$j")"
r="$(sl_read "$j" winevent)"
check "wsl: Get-WinEvent with a filter hashtable" "Get-WinEvent -FilterHashtable" "$r"
check "default: error and critical on Windows (Level = 1,2)" "Level = 1,2;" "$r"
check "windows: the default channels" '"System,Application".Split(",")' "$r"
check "window: Windows reads the interval plus 60 s" "AddSeconds(-360)" "$r"
check "windows: a failed read prints n/a itself" '"n/a: Get-WinEvent: "' "$r"
check "windows: no matching event is no n/a" "NoMatchingEventsFound" "$r"
check_absent "windows: no double quote reaches the shell outside single quotes" '-Command "' "$r"
out="$(sl_run "$r")"
check "windows: level 1 is critical" '"level":"critical","src":"Microsoft-Windows-Kernel-Power"' "$out"
check "windows: the channel and the event id" '"channel":"System","id":"41"' "$out"
check_absent "windows: no carriage return" $'\r' "$out"
check_rc "wsl: an approval for journald, its access check and the host" 3 "$(jq '.approvals | length' <<<"$j")"
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os wsl --set 'provider=Application Error,.NET Runtime' --set event_id=1000,1026 --set 'channel=Application' --set level=warning --set text=app.exe)"
r="$(sl_read "$j" winevent)"
check "filters: the provider reaches Get-WinEvent" '"Application Error,.NET Runtime".Split(",")' "$r"
check "filters: the event id reaches Get-WinEvent" '[int[]]"1000,1026".Split(",")' "$r"
check "filters: the channel reaches Get-WinEvent" '"Application".Split(",")' "$r"
check "filters: level warning on Windows" "Level = 1,2,3;" "$r"
check "filters: the text match runs outside PowerShell" "--arg t 'app.exe'" "$r"
out="$(sl_run "$r")"
check "filters: the text match keeps the event" '"src":"Application Error"' "$out"
check_absent "filters: and drops the others" "Kernel-Power" "$out"
check "level critical on Windows" "Level = 1;" "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os wsl --set level=critical)" winevent)"
check "level info on Windows reads level 0 (LogAlways) too" "Level = 0,1,2,3,4;" "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os wsl --set level=info)" winevent)"
check "level debug on Windows reads level 0 too" "Level = 0,1,2,3,4,5;" "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os wsl --set level=debug)" winevent)"
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os wsl --set 'provider= Application Error , .NET Runtime ' --set 'channel=System, Application')"
check "names: the spaces around commas and at the ends are dropped" '"Application Error,.NET Runtime".Split(",")' "$(sl_read "$j" winevent)"
check "names: the same for the channel" '"System,Application".Split(",")' "$(sl_read "$j" winevent)"
check "ids: the spaces around commas are dropped too" '[int[]]"1000,1026".Split(",")' "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os wsl --set 'event_id= 1000, 1026 ')" winevent)"
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os wsl --set windows_host=false)"
check_absent "wsl: windows_host=false drops the host read" "winevent" "$(sl_names "$j")"
check_absent "wsl: and its approval" "powershell" "$(jq -c '.approvals' <<<"$j")"
check "wsl: no powershell.exe gives n/a" "n/a: powershell.exe is not installed" "$(sl_read "$(sl "$SL_NONE" "$SL_ROOT" render "$SL" --os wsl)" winevent)"
printf '#!/bin/sh\nprintf "n/a: Get-WinEvent: Attempted to perform an unauthorized operation.\\r\\n"\n' >"$SL_TMP/ps-denied" && chmod +x "$SL_TMP/ps-denied"
out="$(mkdir -p "$SL_TMP/den" && cp "$SL_TMP/ps-denied" "$SL_TMP/den/powershell.exe" && PATH="$SL_TMP/den:$PATH" bash -c "$(sl_read "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os wsl)" winevent | sed 's/^cmd: //')" 2>&1)"
check "windows: a log that is not readable prints its n/a line through the filter" "n/a: Get-WinEvent: Attempted to perform an unauthorized operation." "$out"
# an empty window: Windows PowerShell 5.1 exits 1 after a caught NoMatchingEventsFound unless the
# script ends with an explicit exit 0; a real failure (no access, a bad channel) keeps exit 1 and n/a
mkdir -p "$SL_TMP/ps-empty" "$SL_TMP/ps-bad"
sl_stub "$SL_TMP/ps-empty/powershell.exe" "case \"\$*\" in *'NoMatchingEventsFound'*'}; exit 0') exit 0 ;; *) exit 1 ;; esac"
sl_stub "$SL_TMP/ps-bad/powershell.exe" "printf 'n/a: Get-WinEvent: There is not an event log on the localhost computer that matches \"Nope\".\r\n'; exit 1"
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os wsl --set since=-1h)"
for n in winevent winevent-investigate; do
    r="$(sl_read "$j" "$n" | sed 's/^cmd: //')"
    check "$n: a real failure exits 1 after its n/a line" '.Message; exit 1 } }; exit 0' "$r"
    out="$(PATH="$SL_TMP/ps-empty:$PATH" bash -c "set -o pipefail; $r" 2>&1)"
    check_rc "$n: an empty window exits 0 (ok, 0 events)" 0 $?
    check_rc "$n: an empty window prints no line (no log or n/a record)" 0 "${#out}"
    out="$(PATH="$SL_TMP/ps-bad:$PATH" bash -c "set -o pipefail; $r" 2>&1)"
    check_rc "$n: a bad channel exits non-zero" 1 $?
    check "$n: a bad channel is n/a with its reason" 'n/a: Get-WinEvent: There is not an event log on the localhost computer that matches "Nope".' "$out"
done
check "checks: a quiet window is only a last-status note" "winevent ok, 0 events, last read at TIME" "$(jq -r '.idea' <<<"$j")"

# --- Windows (Git Bash): the same Get-WinEvent ---
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os windows)"
check "windows: one reader, Get-WinEvent" '["winevent"]' "$(sl_names "$j")"
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os windows --set windows_host=false)"
check "windows, windows_host=false: winevent is n/a" "n/a: windows_host=false" "$(sl_run "$(sl_read "$j" winevent)")"
check "windows, windows_host=false: no approval" "[]" "$(jq -c '.approvals' <<<"$j")"

# --- investigate: a problem window, read once at the first check, then the focused filter ---
SL_AT=$SL_NOW15
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os wsl --set since=2026-12-01T13:50:00Z --set to=2026-12-01T14:20:00Z --set provider=app.service)"
for n in journal journal-investigate winevent winevent-investigate; do check "investigate: a $n probe" "\"$n\"" "$(sl_names "$j")"; done
r="$(sl_read "$j" journal-investigate)"
check "investigate: journald reads the window in epoch seconds" "--since @1796133000 --until @1796134800" "$r"
check "investigate: with the focused filter" "--arg p 'app.service'" "$r"
check "investigate: the focused filter stays on the monitor read" "--arg p 'app.service'" "$(sl_read "$j" journal)"
check "investigate: the read saves" '"save":true' "$(sl_probe "$j" journal-investigate)"
check "investigate: the read runs at most once an hour" '"every":3600' "$(sl_probe "$j" journal-investigate)"
check "investigate: the read needs an approval" "${r#cmd: }" "$(jq -r '.approvals[]' <<<"$j")"
r="$(sl_read "$j" winevent-investigate)"
check "investigate: Get-WinEvent reads the window" "StartTime = [DateTimeOffset]::FromUnixTimeSeconds(1796133000).LocalDateTime; EndTime = [DateTimeOffset]::FromUnixTimeSeconds(1796134800).LocalDateTime" "$r"
check "investigate: the idea pushes the window once with counts by provider and level" "counts by provider and level" "$(jq -r '.idea' <<<"$j")"
check "investigate: the idea names the window" "2026-12-01T13:50:00Z" "$(jq -r '.idea' <<<"$j")"
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os macos --set since=2026-12-01T13:50:00Z --set to=2026-12-01T14:20:00Z)"
check "investigate: macOS reads the window" "--start '2026-12-01 13:50:00+0000' --end '2026-12-01 14:20:00+0000'" "$(sl_read "$j" unified-log-investigate)"
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux --set since=13:50)"
check "investigate: since HH:MM is today, local time" "--since @1796133000" "$(sl_read "$j" journal-investigate)"
check "investigate: an empty to reads up to a day past the start" "--until @1796223600" "$(sl_read "$j" journal-investigate)"
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux --set since=-2h --set to=-1h)"
check "investigate: a time before the start (-2h, -1h)" "--since @1796130000 --until @1796133600" "$(sl_read "$j" journal-investigate)"
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux --set since=16:00)"
check "investigate: an HH:MM later than now is yesterday" "--since @1796054400" "$(sl_read "$j" journal-investigate)"
j="$(sl "$SL_NOJ" "$SL_ROOT" render "$SL" --os linux --set since=-1h)"
check "investigate: the syslog fallback has an investigate read" '"syslog-investigate"' "$(sl_names "$j")"
# the skill's own example, asked at 14:10: a to later than now stays today
SL_AT=1796134200
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux --set since=13:50 --set to=14:20 2>&1)"
check "investigate: since=13:50 to=14:20 asked at 14:10 renders" "--since @1796133000 --until @1796134800" "$(sl_read "$j" journal-investigate)"
SL_AT=$SL_NOW
check_absent "no window: no investigate probe" "investigate" "$(sl_names "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os wsl)")"

# --- refusals ---
sl_refused() { # LABEL KEY=VALUE TEXT
    local out rc
    out="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux --set "$2" 2>&1)"; rc=$?
    check_rc "refused: $1" 2 "$rc"
    check "refused: $1 names the rule" "$3" "$out"
}
sl_refused "an unknown level" level=loud "critical, error, warning, info or debug"
sl_refused "a provider with a double quote" 'provider=a"b' "names"
# shellcheck disable=SC2016  # the literal text $env:x, a PowerShell variable the names type refuses
sl_refused "a provider with a dollar sign" 'provider=$env:x' "names"
sl_refused "a channel with a backtick" 'channel=a`b' "names"
sl_refused "an event id that is no number" event_id=12a "ids"
sl_refused "a text that is no regex" 'text=a(' "a regex"
sl_refused "a since that is no time" since=yesterday "since"
sl_refused "a since in the future" since=2030-01-01T00:00:00Z "in the past"
sl_refused "a text that jq does not accept" 'text=*crash' "text"
sl_refused "a text with a grep word mark that jq reads as a literal" 'text=\<crash\>' "text"
sl_refused "an empty name between two commas" 'provider=a,,b' "provider"
sl_refused "a name list that ends in a comma" 'provider=a,' "provider"
sl_refused "a to without since" "to=2026-11-30T00:00:00Z" "to needs since"
out="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux --set since=2026-11-30T13:50:00Z --set to=2026-11-30T13:00:00Z 2>&1)"
check_rc "refused: to before since" 2 $?
check "refused: to before since names the rule" "after since" "$out"
check_rc "an empty filter is no filter" 0 "$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux --set provider= --set text= --set event_id= >/dev/null 2>&1; echo $?)"

# --- the schema of the new option types and probe keys ---
bad="$SL_TMP/bad.yaml"
yq '.options += [{"key": "x", "type": "choice", "default": "a"}]' "$PLUGIN/presets/$SL.yaml" >"$bad"
sl "$SL_TOOLS" "$SL_ROOT" check "$bad" >/dev/null 2>&1
check_rc "schema: a choice needs choices" 2 $?
yq '(.options[] | select(.key == "level")).default = "loud"' "$PLUGIN/presets/$SL.yaml" >"$bad"
sl "$SL_TOOLS" "$SL_ROOT" check "$bad" >/dev/null 2>&1
check_rc "schema: a choice's default is one of its choices" 2 $?
yq '.probes[0].absent = ["a b"]' "$PLUGIN/presets/$SL.yaml" >"$bad"
sl "$SL_TOOLS" "$SL_ROOT" check "$bad" >/dev/null 2>&1
check_rc "schema: an absent that is no tool name is refused" 2 $?
yq '.probes[0].when = ["windows_host", "nope"]' "$PLUGIN/presets/$SL.yaml" >"$bad"
sl "$SL_TOOLS" "$SL_ROOT" check "$bad" >/dev/null 2>&1
check_rc "schema: when names options" 2 $?

# --- the docs: the investigate use with an example ---
check "README: the investigate use" "**Investigate.**" "$(cat "$PLUGIN/README.md")"
check "README: the example" "the app crashed around 14:05" "$(cat "$PLUGIN/README.md")"
check "SKILL.md: the investigate use" "## Investigate with monitor-system-logs" "$(cat "$PLUGIN/skills/monitors/SKILL.md")"
check "SKILL.md: the example" "the app crashed around 14:05" "$(cat "$PLUGIN/skills/monitors/SKILL.md")"
check "SKILL.md: the preset in the table" "| \`monitor-system-logs\` |" "$(cat "$PLUGIN/skills/monitors/SKILL.md")"

# --- a journal that holds no system events (no systemd in WSL, or no access): n/a, not 0 events ---
j="$(sl "$SL_TOOLS" "$SL_ROOT" render "$SL" --os linux)"
r="$(sl_read "$j" journal-access)"
check "journal-access: counts the system journal's own entries (PID 1)" "_PID=1" "$r"
check "journal-access: the count is 1 or more" '"test":">= 1"' "$(sl_probe "$j" journal-access)"
check "journal-access: needs an approval" "${r#cmd: }" "$(jq -r '.approvals[]' <<<"$j")"
mkdir -p "$SL_TMP/emptyj" && printf '#!/bin/sh\nexit 0\n' >"$SL_TMP/emptyj/journalctl" && chmod +x "$SL_TMP/emptyj/journalctl"
check "journal-access: a journal with no system entries reads 0" "0" "$(PATH="$SL_TMP/emptyj:$PATH" bash -c "${r#cmd: }" 2>&1 | tr -d ' ')"
check "journal-access: the brief names the n/a for 0" "n/a: journal: the system journal is not readable" "$(jq -r '.idea' <<<"$j")"
check_absent "journal-access: the brief no longer says journald off is a probe error" "is then an error" "$(jq -r '.idea' <<<"$j")"
check "journal-access: no access check without journalctl" "n/a: journalctl is not installed" "$(sl_read "$(sl "$SL_NOJ" "$SL_ROOT" render "$SL" --os linux)" journal-access)"

# --- the brief: syslog windows, dedupe within one second ---
idea="$(jq -r '.idea' <<<"$(sl "$SL_NOJ" "$SL_ROOT" render "$SL" --os linux --set since=-1h)")"
check "brief: syslog records carry the line's local time and the agent keeps the window" "syslog-investigate keeps only the records from" "$idea"
check "brief: a record at the newest pushed time is dropped only when it equals a pushed record" "same time, src and msg" "$idea"

# --- the lists of presets ---
check "codex: the short description names the system logs" "system logs" "$(jq -r '.interface.shortDescription' "$PLUGIN/.codex-plugin/plugin.json")"
check "codex: a default prompt for the logs" "system logs" "$(jq -r '.interface.defaultPrompt[]' "$PLUGIN/.codex-plugin/plugin.json")"

unset SL_AT
rm -rf "${SL_TMP:?}"
