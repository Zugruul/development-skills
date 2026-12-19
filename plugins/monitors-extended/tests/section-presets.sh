#!/usr/bin/env bash
# section-presets.sh -- sourced by run-tests.sh; do not run standalone.
# preset.sh: list, show, check and render. The preset schema, option checks, the interval rule R1,
# the lane name rule, OS variants, auto defaults, the lookup order repo > user > plugin, and the
# probe rules P1 (a process read counts each real process once), P3 (no judge on a read monitor.sh
# runs) and P5 (a read fits in its probe line).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/monitors-extended/tests/run-tests.sh" >&2; exit 2; }
echo "== presets: list, show, check, render =="

ME_TMP="$(mktemp -d)"
ME_REPO="$ME_TMP/repo"
git_repo "$ME_REPO"
ME_TOP="$(git -C "$ME_REPO" rev-parse --show-toplevel)"
ME_BIN="$ME_TMP/bin" && mkdir -p "$ME_BIN" "$ME_TMP/home" "$ME_TMP/config"
REAL_HOME="$HOME"
# pr ARGS...: preset.sh in the scratch repository, with a scratch HOME and XDG config folder and a
# fixed clock (2026-12-01T00:00:00Z)
pr() { (cd "$ME_REPO" && env HOME="$ME_TMP/home" XDG_CONFIG_HOME="$ME_TMP/config" XDG_STATE_HOME="$ME_TMP/state" HERDR_PRESET_NOW=1796083200 PATH="$ME_BIN:$PATH" bash "$PLUGIN/scripts/preset.sh" "$@"); }
# probes_of JSON: the rendered probes as one JSON array
probes_of() { jq -r '.probes' <<<"$1" | yq -o=json -I=0 '.probes'; }
# read_of JSON NAME: the read of one rendered probe
read_of() { probes_of "$1" | jq -r --arg n "$2" '.[] | select(.name == $n) | .read'; }

# --- list, show, check ---
out="$(pr list 2>&1)"
for p in plugin-health plugin-panel-truth plugin-perf; do
    check "list: names $p from the plugin" "$p	plugin	" "$out"
    check "check: the plugin preset $p passes the schema" "PRESET OK $p" "$(pr check "$PLUGIN/presets/$p.yaml" 2>&1)"
done
out="$(pr show plugin-perf 2>&1)"
check "show: says where the preset comes from" "SOURCE plugin $PLUGIN/presets/plugin-perf.yaml" "$out"
check "show: prints the file" "name: plugin-perf" "$out"
pr show nope >/dev/null 2>&1
check_rc "show: an unknown preset is exit 3" 3 $?

# --- render: defaults ---
# lane_of PRESET: the default lane name (the panel preset is shorter: a lane name has at most 24 characters)
lane_of() { case "$1" in plugin-panel-truth) echo monitor-plugin-panel ;; *) echo "monitor-$1" ;; esac; }
for os in linux macos; do
    for p in plugin-health plugin-panel-truth plugin-perf; do
        j="$(pr render "$p" --os "$os" 2>&1)"
        check_rc "render $p ($os): one JSON object" 0 "$(jq -e 'type == "object"' <<<"$j" >/dev/null 2>&1; echo $?)"
        check "render $p ($os): the default lane name" "\"$(lane_of "$p")\"" "$(jq -c '.lane' <<<"$j")"
        check "render $p ($os): the probes text is YAML with a probes list" "true" "$(jq -r '.probes' <<<"$j" | yq '.probes | length > 0' 2>&1)"
        all="$(jq -r '[.inputs.targets, .probes, .idea] | join("\n")' <<<"$j")"
        left="$(grep -oE '\{[a-z_]+\}' <<<"$all" | sort -u | tr '\n' ' ')"
        check_rc "render $p ($os): no placeholder is left ($left)" 0 "${#left}"
        # shellcheck disable=SC2016  # a literal ${
        check_absent "render $p ($os): no shell variable is left" '${' "$all"
        check_absent "render $p ($os): no path of the test machine's home" "$REAL_HOME/" "$all"
        check_absent "render $p ($os): no pane id" "pane read" "$all"
        check "render $p ($os): until is a time 7 days from the start" "time 2026-12-08T00:00:00Z" "$(jq -r '.inputs.until' <<<"$j")"
        check "render $p ($os): the default probes file" "$ME_TOP/.git/herdr-graph/reports/$(lane_of "$p")-probes.yaml" "$(jq -r '.probes_file' <<<"$j")"
        t="$(jq -r '.inputs.targets' <<<"$j")"
        check "render $p ($os): targets are cmd: reads" "cmd: " "$t"
        check_absent "render $p ($os): a target holds no ; (monitor.sh splits targets on it)" ";" "$t"
        n="$(probes_of "$j" | jq '[.[].name] | length')"
        u="$(probes_of "$j" | jq '[.[].name] | unique | length')"
        check_rc "render $p ($os): probe names are unique" "$n" "$u"
        check_absent "render $p ($os): no os or when key reaches the probes file" '"os"' "$(probes_of "$j" | jq -c '[.[] | keys[]] | unique')"
        # P3: no judge, and a numeric test only on a read that prints one number or lines to count
        check_absent "render $p ($os): P3 no judge" "judge" "$(probes_of "$j" | jq -c '[.[].parse]')"
        # P5: a read with no parse ends in head -n N (N at most 20) or is a short form
        while IFS= read -r r; do
            ok=1
            if [[ "$r" =~ \|\ head\ -n\ ([0-9]+)(\ \|\ cut\ -c1-300)?$ ]]; then [ "${BASH_REMATCH[1]}" -le 20 ] && ok=0
            elif [[ "$r" =~ (wc\ -l|cat\ /proc/loadavg|free\ -m|vm_stat|uptime|cut\ -f1|print\ n\+0\}\'|grep\ -c\ \'\^Z\'|grep\ -E\ \'\ [^\']*\$\')$ ]]; then ok=0
            elif [[ "$r" =~ ^cmd:\ jq\ -r\ \'\[\.\[\]\.state\] ]]; then ok=0 # one line a state, at most 12
            elif [[ "$r" =~ ^cmd:\ stat\ -f\ \'%m\ %N\'\ \'[^\']*\'$ ]]; then ok=0 # one line: one file
            fi
            check_rc "render $p ($os): P5 fits in its probe line: ${r:0:60}" 0 "$ok"
        done < <(probes_of "$j" | jq -r '.[] | select((.parse // "") == "" and .save != true) | .read')
        check_rc "render $p ($os): P5 every panel: probe saves its whole read or has a regex: or text: parse" 0 \
            "$(probes_of "$j" | jq '[.[] | select(.read == "panel:" and .save != true and ((.parse // "") | test("^(regex|text):") | not))] | length')"
        check "render $p ($os): save stays a boolean in the probes file" "[]" \
            "$(probes_of "$j" | jq -c '[.[] | select(has("save") and (.save | type) != "boolean") | .name]')"
        s="$(jq -c '.streams' <<<"$j")"
        check_rc "render $p ($os): at most 8 streams" 0 "$(jq 'length > 8 | if . then 1 else 0 end' <<<"$s")"
        # the count in a variable first: bash 3.2 brace-expands the "{0,63}" of the program inside a
        # "$( )" that is a command's argument
        bad="$(jq '[.[] | select((.id | test("^[a-z0-9][a-z0-9_-]{0,63}$") | not) or ((.kind as $k | ["line","bar","spark","scatter","heatmap","gauge","log","trace","table","kv","md","progress","alert","frame","pctl"] | index($k)) == null))] | length' <<<"$s")"
        check_rc "render $p ($os): stream ids and kinds the data streams accept" 0 \
            "$bad"
        check "render $p ($os): an alerts stream" '"alerts"' "$s"
    done
done

j="$(pr render plugin-health --os linux)"
check "plugin-health: the loop test" '"test":"== 1"' "$(probes_of "$j" | jq -c '.[] | select(.name == "engine-loops")')"
check "plugin-health: the tick read filters this repository" "index(\$0 \" \", \"--repo $ME_TOP \")" "$(read_of "$j" engine-ticks)"
check "plugin-health: the tick lock from graph: health" "graph: health" "$(read_of "$j" tick-lock)"
check "plugin-health: the lock age with 0 when free, and its bar" '"parse":"jq:.lock_age_s // 0","test":"<= 120"' "$(probes_of "$j" | jq -c '.[] | select(.name == "tick-lock") | {parse, test}')"
check_absent "plugin-health: no probe judges the last tick alone" '"name":"tick-time"' "$(probes_of "$j" | jq -c '.[]')"
check "plugin-health: the median tick probe reads ticktime.jsonl" "/herdr-graph/ticktime.jsonl' | jq -s" "$(read_of "$j" tick-p50)"
check "plugin-health: the median tick bar in s (about 2 times the normal median)" '{"parse":"jq:.","test":"<= 30"}' "$(probes_of "$j" | jq -c '.[] | select(.name == "tick-p50") | {parse, test}')"
check "plugin-health: the one-lane tick median against the 5 s operation target" '"test":"<= 5"' "$(probes_of "$j" | jq -c '.[] | select(.name == "lane-tick-p50")')"
lt="$(read_of "$j" lane-tick-p50 | sed "s/^cmd: tail -n 500 '[^']*' | jq -s '//; s/'\$//")"
now_s="$(date +%s)"
lt_in="$(printf '{"scope":"lane","ts":%s,"total_ms":%s}\n' "$now_s" 3000 "$now_s" 7000 "$now_s" 8000 "$now_s" 90000)
{\"scope\":\"full\",\"ts\":$now_s,\"total_ms\":15000}"
check_eq "plugin-health: the one-lane median reads only lane ticks" "8" "$(jq -s "$lt" <<<"$lt_in")"
check "plugin-health: engine-loops reads the live loops of graph: health" '{"read":"graph: health","parse":"jq:.live_loops // .loops","test":"== 1"}' "$(probes_of "$j" | jq -c '.[] | select(.name == "engine-loops") | {read, parse, test}')"
check "plugin-health: a test run's loop is no finding" "a test run's loop (HERDR_GRAPH_TEST_RUN in its environment, or its own XDG_STATE_HOME) is no live loop" "$(jq -r '.idea' <<<"$j")"
pc="$(probes_of "$j" | jq -r '.[] | select(.name == "panel-crash") | .parse | sub("^jq:"; "")')"
check_eq "plugin-health: no crash entry is none" "none" "$(jq -r "$pc" <<<'{"panel_crash":null,"panel_crash_epoch":null,"self_update_epoch":1000}')"
check_eq "plugin-health: a panel restart 1 s after a self-update is no crash" "self-update restart" "$(jq -r "$pc" <<<'{"panel_crash":"=== x","panel_crash_epoch":1001,"self_update_epoch":1000}')"
check_eq "plugin-health: a crash entry just before the self-update marker is its restart too" "self-update restart" "$(jq -r "$pc" <<<'{"panel_crash":"=== x","panel_crash_epoch":995,"self_update_epoch":1000}')"
check_eq "plugin-health: a crash 61 s after a self-update is a crash" "=== x" "$(jq -r "$pc" <<<'{"panel_crash":"=== x","panel_crash_epoch":1061,"self_update_epoch":1000}')"
check_eq "plugin-health: a crash with no self-update is a crash" "=== x" "$(jq -r "$pc" <<<'{"panel_crash":"=== x","panel_crash_epoch":1061,"self_update_epoch":null}')"
check "plugin-health: the restart grace is in the brief" "60 s or less from the last self-update" "$(jq -r '.idea' <<<"$j")"
check "plugin-perf: a test run's processes are no finding" "Processes of a test run (a run-tests.sh parent, HERDR_GRAPH_TEST_RUN" "$(pr render plugin-perf --os linux | jq -r .idea)"
for p in plugin-health plugin-panel-truth plugin-perf monitor-system-metrics monitor-system-logs monitor-networking; do
    check "$p: the check runs its probes in parallel inside its limit" "run the probes in parallel, so the check ends inside its 60 s limit" "$(pr render "$p" --os linux 2>/dev/null | jq -r '.idea')"
done

check "plugin-health: the last tick run phases from graph: health" '{"read":"graph: health","parse":"jq:.tick_phases // {}"}' "$(probes_of "$j" | jq -c '.[] | select(.name == "tick-phases") | {read, parse}')"
check "plugin-health: tick run time and phases streams" '["tick-seconds","tick-phases"]' "$(jq -c '[.streams[].id | select(startswith("tick-") and . != "tick-lock")]' <<<"$j")"
check "plugin-health: the view age from graph: health" '{"read":"graph: health","parse":"jq:.view_age_s"}' "$(probes_of "$j" | jq -c '.[] | select(.name == "view-age") | {read, parse}')"
check "plugin-health: load1 from graph: health" '{"read":"graph: health","parse":"jq:.load1"}' "$(probes_of "$j" | jq -c '.[] | select(.name == "load1") | {read, parse}')"
check "plugin-health: the panel crash record from graph: health" '"read":"graph: health"' "$(probes_of "$j" | jq -c '.[] | select(.name == "panel-crash") | {read, parse}')"
check "plugin-health: a panel crash is a finding with its record" "The graph panel crashed" "$(jq -r '.idea' <<<"$j")"
check_absent "plugin-health: no tick lock or view path in a probe" "herdr-graph'" "$(probes_of "$j")"
check "plugin-health: the reads use this user's processes" "ps -u $(id -un) " "$(read_of "$j" engine-loop-lines)"
check "plugin-health: the brief names the checks" "engine-ticks: top-level ticks of this repository and of the engine loop (a tick with no --repo), at most 3." "$(jq -r '.idea' <<<"$j")"
check "plugin-health: the brief names the re-raise bar" "plus 50 MB" "$(jq -r '.idea' <<<"$j")"
check "plugin-health: no approval on Linux" "[]" "$(jq -c '.approvals' <<<"$j")"
j="$(pr render plugin-health --os macos)"
check "plugin-health: the same tick lock read on macOS" "graph: health" "$(read_of "$j" tick-lock)"
check "plugin-health: the same load read on macOS" "graph: health" "$(read_of "$j" load1)"
check_absent "plugin-health: no ls or stat on macOS" "stat -f" "$(probes_of "$j")"
j="$(pr render plugin-panel-truth --os linux)"
check "plugin-panel-truth: the panel: approval" '["panel:"]' "$(jq -c '.approvals' <<<"$j")"
check "plugin-panel-truth: one full-screen panel: read a check" "1" "$(probes_of "$j" | jq '[.[] | select(.read == "panel:")] | length')"
check "plugin-panel-truth: it saves the whole screen" "true" "$(probes_of "$j" | jq -r '.[] | select(.read == "panel:") | .save')"
check "plugin-panel-truth: the brief reads the saved screen file" "saved.path" "$(jq -r '.idea' <<<"$j")"
check_absent "plugin-panel-truth: no ad-hoc probe per lane" "panel-lane-LANE" "$(jq -r '.idea' <<<"$j")"
check_absent "plugin-panel-truth: no ad-hoc probe per group" "panel-group-GROUP" "$(jq -r '.idea' <<<"$j")"
j="$(pr render plugin-perf --os macos)"
check_absent "plugin-perf: no vm_stat on macOS without macos_mem" "vm_stat" "$(jq -c '[.probes, .approvals]' <<<"$j")"
j="$(pr render plugin-perf --os macos --set macos_mem=true)"
check "plugin-perf: vm_stat with macos_mem=true" "cmd: vm_stat" "$(read_of "$j" mem)"
check "plugin-perf: and its approval" '["vm_stat"]' "$(jq -c '.approvals' <<<"$j")"
check "plugin-perf: the brief says the own-line filter hides a bash -c process" "starts with bash -c is hidden" "$(jq -r '.idea' <<<"$j")"
check "plugin-perf: the check's log line gives the key numbers, findings and report path" "gives its state, then the top process RSS (MB) and CPU (%), load1/" "$(jq -r '.idea' <<<"$j")"

# --- options ---
j="$(pr render plugin-health --os linux --set ticks_max=5 --set interval=10m)"
check "--set: an int option reaches the test" '"test":"<= 5"' "$(probes_of "$j" | jq -c '.[] | select(.name == "engine-ticks")')"
check "--set: the interval input" '"10m"' "$(jq -c '.inputs.interval' <<<"$j")"
check "render: the source input is the preset file (the panel's from:)" "/presets/plugin-health.yaml" "$(jq -r '.inputs.source' <<<"$j")"
check "--set: until as a date" "time 2027-01-01T00:00:00Z" "$(pr render plugin-health --os linux --set until=2027-01-01T00:00:00Z | jq -r '.inputs.until')"
check "--set: until as days from the start" "time 2026-12-03T00:00:00Z" "$(pr render plugin-health --os linux --set until=2d | jq -r '.inputs.until')"
out="$(pr render plugin-health --os linux --set nope=1 2>&1)"; rc=$?
check_rc "refused: an unknown key is exit 2" 2 "$rc"
check "refused: the message names the key" "nope" "$out"
out="$(pr render plugin-health --os linux --set ticks_max=abc 2>&1)"; rc=$?
check_rc "refused: a wrong type is exit 2" 2 "$rc"
check "refused: the message names the key and the type" "ticks_max" "$out"
check "refused: the message names the type" "int" "$out"
for bad in "true1" ""; do
    pr render plugin-perf --os linux --set "all_users=$bad" >/dev/null 2>&1
    check_rc "refused: bool all_users=$bad" 2 $?
done
pr render plugin-health --os linux --set interval=5x >/dev/null 2>&1
check_rc "refused: a bad duration" 2 $?
out="$(pr render plugin-perf --os linux --set "process_regex=it's" 2>&1)"; rc=$?
check_rc "refused: a single quote in a text value" 2 "$rc"
check "refused: the message says why" "single quote" "$out"
pr render plugin-perf --os linux --set "process_regex=a
b" >/dev/null 2>&1
check_rc "refused: a newline in a text value" 2 $?
pr render plugin-perf --os linux --set "process_regex=a$(printf '\001')b" >/dev/null 2>&1
check_rc "refused: a control character in a text value" 2 $?
j="$(pr render plugin-perf --os linux --set 'process_regex=a\b"c')"
check "edge: a backslash and a double quote stay inside the quotes" "grep -E -e 'a\\b\"c'" "$(read_of "$j" procs-cpu)"
# R1
pr render plugin-health --os linux --set interval=45m >/dev/null 2>&1
check_rc "R1: interval=45m passes" 0 $?
out="$(pr render plugin-health --os linux --set interval=46m 2>&1)"; rc=$?
check_rc "R1: interval=46m is refused" 2 "$rc"
check "R1: the message names the 60 min stuck limit" "60 min" "$out"
pr render plugin-health --os linux --set interval=1h >/dev/null 2>&1
check_rc "R1: interval=1h is refused" 2 $?
# lane name
check "--lane: renders that name" '"monitor-plugin-perf-2"' "$(pr render plugin-perf --os linux --lane monitor-plugin-perf-2 | jq -c '.lane')"
check "--lane: the probes file follows the name" "monitor-plugin-perf-2-probes.yaml" "$(pr render plugin-perf --os linux --lane monitor-plugin-perf-2 | jq -r '.probes_file')"
for bad in Monitor-X monitor_x -x x- a--b abcdefghijklmnopqrstuvwxy; do
    out="$(pr render plugin-perf --os linux --lane "$bad" 2>&1)"; rc=$?
    check_rc "--lane: refused '$bad'" 2 "$rc"
done
check "--lane: the message names the rule" "lowercase slug of at most 24 characters" "$out"
# all users
j="$(pr render plugin-perf --os linux --set all_users=true)"
check "all_users=true: ps -e in procs-cpu" "cmd: ps -e -o pid=" "$(read_of "$j" procs-cpu)"
check "all_users=true: ps -e in proc-counts" "cmd: ps -e -o args=" "$(read_of "$j" proc-counts)"
check "all_users=true: zombies stay this user's" "ps -u $(id -un) -o stat=" "$(read_of "$j" zombies)"
check "all_users=false: ps -u in procs-cpu" "cmd: ps -u $(id -un) -o pid=" "$(read_of "$(pr render plugin-perf --os linux)" procs-cpu)"

# --- auto defaults ---
printf '#!/bin/sh\necho 7\n' >"$ME_BIN/nproc" && chmod +x "$ME_BIN/nproc"
check "auto: cpus from nproc" '"test":"< 7"' "$(probes_of "$(pr render plugin-health --os linux)" | jq -c '.[] | select(.name == "load1")')"
printf '#!/bin/sh\necho Darwin\n' >"$ME_BIN/uname" && chmod +x "$ME_BIN/uname"
check "auto: the OS from uname (Darwin is macos)" "cmd: uptime" "$(read_of "$(pr render plugin-perf)" load1)"
printf '#!/bin/sh\necho Linux\n' >"$ME_BIN/uname" && chmod +x "$ME_BIN/uname"
check "auto: the OS from uname (Linux)" "cmd: cat /proc/loadavg" "$(read_of "$(pr render plugin-perf)" load1)"
rm -f "$ME_BIN/uname"
check "--set cpus overrides auto" '"test":"< 3"' "$(probes_of "$(pr render plugin-health --os linux --set cpus=3)" | jq -c '.[] | select(.name == "load1")')"
j="$(pr render plugin-perf --os linux)"
check_absent "auto: no disk probe without herdr's plugin folder" "disk-" "$(probes_of "$j" | jq -c '[.[].name]')"
mkdir -p "$ME_TMP/config/herdr/plugins"
j="$(pr render plugin-perf --os linux)"
check "auto: herdr's plugin folder as disk-1" "cmd: du -sk '$ME_TMP/config/herdr/plugins' | cut -f1" "$(read_of "$j" disk-1)"
mkdir -p "$ME_TMP/a b" "$ME_TMP/c"
j="$(pr render plugin-perf --os linux --set "disk_paths=$ME_TMP/a b:$ME_TMP/missing:$ME_TMP/c")"
check "path-list: a path with a space in single quotes" "du -sk '$ME_TMP/a b' | cut -f1" "$(read_of "$j" disk-1)"
check "path-list: a missing path is dropped" "du -sk '$ME_TMP/c' | cut -f1" "$(read_of "$j" disk-2)"
check_absent "path-list: no probe for the missing path" "missing" "$(jq -r '.probes' <<<"$j")"

# --- lookup order: repo > user > plugin ---
mkdir -p "$ME_TMP/config/herdr-graph/monitor-presets" "$ME_REPO/.herdr-graph/monitor-presets"
sed 's/^summary: .*/summary: the user copy/' "$PLUGIN/presets/plugin-perf.yaml" >"$ME_TMP/config/herdr-graph/monitor-presets/plugin-perf.yaml"
out="$(pr list)"
check "lookup: a user preset overrides the plugin's" "plugin-perf	user	the user copy (overrides plugin)" "$out"
check "lookup: show names the user file" "SOURCE user $ME_TMP/config/herdr-graph/monitor-presets/plugin-perf.yaml" "$(pr show plugin-perf)"
sed 's/^summary: .*/summary: the team copy/' "$PLUGIN/presets/plugin-perf.yaml" >"$ME_REPO/.herdr-graph/monitor-presets/plugin-perf.yaml"
check "lookup: a repository preset overrides the user's" "plugin-perf	repo	the team copy (overrides plugin)" "$(pr list)"
check "lookup: render takes the repository preset" "the team copy" "$(pr render plugin-perf --os linux | jq -r '.idea')"
sed -e 's/^name: .*/name: mine/' -e 's/^lane: .*/lane: monitor-mine/' "$PLUGIN/presets/plugin-health.yaml" >"$ME_TMP/config/herdr-graph/monitor-presets/mine.yaml"
check "lookup: a new user preset is listed" "mine	user	" "$(pr list)"
check "lookup: a new user preset renders" '"monitor-mine"' "$(pr render mine --os linux | jq -c '.lane')"
rm -rf "${ME_TMP:?}/config/herdr-graph" "${ME_REPO:?}/.herdr-graph"

# --- schema: P3 and the required fields ---
bad="$ME_TMP/bad.yaml"
yq '.probes[0].parse = "judge"' "$PLUGIN/presets/plugin-health.yaml" >"$bad"
out="$(pr check "$bad" 2>&1)"; rc=$?
check_rc "P3: judge on a cmd: read is refused" 2 "$rc"
check "P3: the message names the probe" "engine-loops" "$out"
yq '.probes[0].read = "panel:" | .probes[0].parse = "judge"' "$PLUGIN/presets/plugin-health.yaml" >"$bad"
pr check "$bad" >/dev/null 2>&1
check_rc "P3: judge on a panel: read is refused" 2 $?
yq '.probes[0].read = "file: /x" | .probes[0].parse = "judge"' "$PLUGIN/presets/plugin-health.yaml" >"$bad"
pr check "$bad" >/dev/null 2>&1
check_rc "P3: judge on a file: read is refused" 2 $?
yq '.probes[0].read = "mcp: s.get_x" | .probes[0].parse = "judge" | del(.probes[0].test)' "$PLUGIN/presets/plugin-health.yaml" >"$bad"
check "P3: judge on an mcp: read passes" "PRESET OK" "$(pr check "$bad" 2>&1)"
yq '.probes[0].save = "/tmp/x"' "$PLUGIN/presets/plugin-health.yaml" >"$bad"
out="$(pr check "$bad" 2>&1)"; rc=$?
check_rc "save: a path is refused" 2 "$rc"
check "save: the message says true or false" "save is true or false" "$out"
yq '.probes[0].save = true' "$PLUGIN/presets/plugin-health.yaml" >"$bad"
check "save: true passes" "PRESET OK" "$(pr check "$bad" 2>&1)"
yq 'del(.targets)' "$PLUGIN/presets/plugin-health.yaml" >"$bad"
out="$(pr check "$bad" 2>&1)"; rc=$?
check_rc "schema: no targets is refused" 2 "$rc"
check "schema: the message names targets" "targets" "$out"
yq '.targets = ["engine-x"]' "$PLUGIN/presets/plugin-health.yaml" >"$bad"
pr check "$bad" >/dev/null 2>&1
check_rc "schema: a target that is no cmd: read is refused" 2 $?
yq '.targets = ["cmd: echo a; echo b"]' "$PLUGIN/presets/plugin-health.yaml" >"$bad"
pr check "$bad" >/dev/null 2>&1
check_rc "schema: a target with ; is refused" 2 $?
yq '.probes[0].read = "ps -e"' "$PLUGIN/presets/plugin-health.yaml" >"$bad"
pr check "$bad" >/dev/null 2>&1
check_rc "schema: a read with no read kind is refused" 2 $?
yq '.streams[0].kind = "pie"' "$PLUGIN/presets/plugin-health.yaml" >"$bad"
pr check "$bad" >/dev/null 2>&1
check_rc "schema: an unknown stream kind is refused" 2 $?
yq '.options[0].type = "colour"' "$PLUGIN/presets/plugin-health.yaml" >"$bad"
pr check "$bad" >/dev/null 2>&1
check_rc "schema: an unknown option type is refused" 2 $?

# --- P1: a process read counts each real process once ---
# a process table with real processes, forked children (same args, ppid the parent) and, per read,
# the read's own bash -c line and one line for each pipe segment
ENG=/opt/p/herdr-graph-engineering/scripts/engine.sh
ps_table() { # READ -> the stub ps file
    local r="$1" seg f="$ME_TMP/ps.tsv"
    {
        printf '100\t1\tS\t01:00\t1.0\t0.1\t1000\tbash %s loop\n' "$ENG"
        printf '101\t100\tS\t00:10\t0.0\t0.1\t900\tbash %s loop\n' "$ENG"
        printf '200\t1\tS\t00:05\t60.0\t0.2\t2000\tbash %s tick --repo %s --no-gh\n' "$ENG" "$ME_TOP"
        printf '201\t200\tS\t00:01\t0.0\t0.1\t800\tbash %s tick --repo %s --no-gh\n' "$ENG" "$ME_TOP"
        printf '300\t1\tS\t00:02\t2.0\t0.1\t700\tbash %s tick --repo /tmp/other\n' "$ENG"
        printf '600\t1\tS\t00:01\t0.5\t0.1\t600\tbash %s tick --act\n' "$ENG"
        printf '700\t1\tS\t00:01\t0.5\t0.1\t600\tbash %s tick --repo %s2\n' "$ENG" "$ME_TOP"
        printf '400\t1\tS\t02:00\t5.0\t1.0\t163016\tnode /opt/p/herdr-graph-engineering/panel/dist/panel.mjs\n'
        printf '401\t400\tS\t02:00\t0.0\t0.5\t9000\tnode /opt/p/herdr-graph-engineering/panel/dist/panel.mjs\n'
        printf '800\t200\tS\t00:01\t0.5\t0.1\t600\tbash /opt/p/herdr-graph-engineering/scripts/gate.sh --exec --repo /r --lane a --node tests\n'
        printf '810\t4242\tS\t03:00\t0.5\t0.1\t600\tbash /opt/p/herdr-graph-engineering/scripts/gate.sh --repo /r --lane gone --node tests --detach\n'
        printf '520\t1\tS\t04:00\t0.0\t0.1\t500\t-zsh\n'
        printf '521\t520\tS\t00:01\t0.5\t0.1\t600\tbash %s close --lane x --yes\n' "$ENG"
        printf '522\t520\tS\t00:01\t0.5\t0.1\t600\tbash %s loop --ensure\n' "$ENG"
        printf '500\t100\tZ\t00:00\t0.0\t0.0\t0\t[sleep] <defunct>\n'
        printf '900\t899\tS\t00:00\t0.0\t0.0\t100\tbash -c %s\n' "$r"
        # shellcheck disable=SC2001  # sed puts a newline in
        while IFS= read -r seg; do printf '%s\t900\tS\t00:00\t0.0\t0.0\t100\t%s\n' "$((RANDOM + 1000))" "$seg"; done < <(sed 's/ | /\n/g' <<<"$r")
    } >"$f"
    printf '%s' "$f"
}
run_read() { # READ (without cmd:) -> its output on the stub table
    PS_STUB_FILE="$(ps_table "$1")" PATH="$FIX/stub-ps:$PATH" bash -c "$1"
}
jh="$(pr render plugin-health --os linux)"
jp="$(pr render plugin-perf --os linux)"
t="$(jq -r '.inputs.targets' <<<"$jh")"
check "P1: the health target counts one loop" "1" "$(run_read "${t#cmd: }")"
r="$(read_of "$jh" engine-ticks)"
check "P1: engine-ticks counts the tick of this repository and the loop tick with no --repo, not a repository whose path only starts the same" "2" "$(run_read "${r#cmd: }")"
for n in engine-loop-lines orphans panel-rss; do
    out="$(run_read "$(read_of "$jh" "$n" | sed 's/^cmd: //')")"
    check_absent "P1: $n lists no own bash -c line" "bash -c" "$out"
    check_absent "P1: $n lists no own grep line" "grep -" "$out"
    check_absent "P1: $n lists no own awk line" "awk '" "$out"
done
o="$(run_read "$(read_of "$jh" orphans | sed "s/^cmd: //")")"
check_rc "orphans: the healthy loop at ppid 1 is no orphan" 0 "$(grep -c " loop$" <<<"$o")"
check_absent "orphans: a top-level tick is no orphan" " tick " "$o"
check_absent "orphans: a gate under a tick is no orphan" "--lane a " "$o"
check "orphans: a gate whose parent is no engine process is listed" "--lane gone --node tests --detach" "$o"
check_absent "orphans: an engine command an agent shell runs is no orphan (close)" "close --lane x" "$o"
check_absent "orphans: an engine command an agent shell runs is no orphan (loop --ensure)" "loop --ensure" "$o"
check "orphans: the checks text raises only after two checks in a row" "two checks in a row" "$(jq -r .idea <<<"$jh")"
check_rc "orphans: no test on the probe" 0 "$(probes_of "$jh" | jq '[.[] | select(.name == "orphans" and .test != null)] | length')"
check "P1: panel-rss lists the panel" "163016" "$(run_read "$(read_of "$jh" panel-rss | sed 's/^cmd: //')")"
check "P1: zombies counts the zombie" "1" "$(run_read "$(read_of "$jh" zombies | sed 's/^cmd: //')")"
for n in procs-cpu procs-rss proc-counts; do
    out="$(run_read "$(read_of "$jp" "$n" | sed 's/^cmd: //')")"
    check_absent "P1: $n lists no own bash -c line" "bash -c" "$out"
    check_absent "P1: $n lists no own grep line" "grep -" "$out"
done
check "P1: procs-cpu sorts by CPU" "200 1 00:05 60.0" "$(run_read "$(read_of "$jp" procs-cpu | sed 's/^cmd: //')" | head -n 1)"
check "P1: procs-rss sorts by RSS" "400 1 02:00 5.0 1.0 163016" "$(run_read "$(read_of "$jp" procs-rss | sed 's/^cmd: //')" | head -n 1)"
check "P1: proc-counts counts by script name" "9 engine.sh" "$(run_read "$(read_of "$jp" proc-counts | sed 's/^cmd: //')")"

echo "== presets: paths, values, broken files, OS reads, the repository name, streams =="
# a repository path with a space: every path placeholder is single-quoted, and the reads run
SP="$ME_TMP/my repo"
git_repo "$SP"
SP_TOP="$(git -C "$SP" rev-parse --show-toplevel)"
mkdir -p "$SP_TOP/.git/herdr-graph" && printf '[]' >"$SP_TOP/.git/herdr-graph/view.json"
prs() { (cd "$SP" && env HOME="$ME_TMP/home" XDG_CONFIG_HOME="$ME_TMP/config" XDG_STATE_HOME="$ME_TMP/state" HERDR_PRESET_NOW=1796083200 PATH="$ME_BIN:$PATH" bash "$PLUGIN/scripts/preset.sh" "$@"); }
for os in linux macos; do
    for p in plugin-health plugin-panel-truth; do
        j="$(prs render "$p" --os "$os")"
        all="$(jq -r '[.inputs.targets, .probes] | join("\n")' <<<"$j")"
        bare="$(grep -F "$SP_TOP/.git" <<<"$all" | grep -vF "'$SP_TOP/.git" | head -n 1)"
        check_rc "space in the path: every gcd path of $p ($os) is single-quoted ${bare:0:40}" 0 "${#bare}"
    done
done
j="$(prs render plugin-panel-truth --os linux)"
t="$(jq -r '.inputs.targets' <<<"$j")"
check "space in the path: the panel-truth target runs" "0" "$(bash -c "${t#cmd: }" 2>&1)"
for bad in "it's" 'a"b' 'a\b'; do
    git_repo "$ME_TMP/$bad"
    out="$( (cd "$ME_TMP/$bad" && env HOME="$ME_TMP/home" XDG_CONFIG_HOME="$ME_TMP/config" bash "$PLUGIN/scripts/preset.sh" render plugin-health --os linux) 2>&1)"; rc=$?
    check_rc "refused: a repository path with $bad" 2 "$rc"
    check "refused: the message names the path" "REFUSED" "$out"
done
mkdir -p "$ME_TMP/it's/herdr/plugins"
(cd "$ME_REPO" && env HOME="$ME_TMP/home" XDG_CONFIG_HOME="$ME_TMP/it's" bash "$PLUGIN/scripts/preset.sh" render plugin-perf --os linux >/dev/null 2>&1)
check_rc "refused: an auto path with a single quote is checked too" 2 $?

# option values: leading zeros, dates, regexes
for kv in interval=08m until=09d ticks_max=07; do
    out="$(pr render plugin-health --os linux --set "$kv" 2>&1)"; rc=$?
    check_rc "refused: a leading zero, $kv" 2 "$rc"
    check "refused: the message names the key of $kv" "REFUSED ${kv%%=*}" "$out"
done
check "a zero alone is a value" '"test":"<= 0"' "$(probes_of "$(pr render plugin-health --os linux --set ticks_max=0)" | jq -c '.[] | select(.name == "engine-ticks")')"
out="$(pr render plugin-health --os linux --set until=2027-13-45T99:00:00Z 2>&1)"; rc=$?
check_rc "refused: a date that is no date" 2 "$rc"
check "refused: the message names until" "REFUSED until" "$out"
out="$(pr render plugin-perf --os linux --set 'process_regex=(' 2>&1)"; rc=$?
check_rc "refused: a regex grep -E rejects" 2 "$rc"
check "refused: the message names process_regex" "REFUSED process_regex" "$out"
j="$(pr render plugin-perf --os linux --set 'process_regex=-x')"
check "a regex that starts with - is no option: grep -E -e" "grep -E -e '-x'" "$(read_of "$j" procs-cpu)"

# a broken preset file
printf 'name: [unclosed\n' >"$ME_TMP/broken.yaml"
out="$(pr check "$ME_TMP/broken.yaml" 2>&1)"; rc=$?
check_rc "check: a file that is not YAML is exit 2" 2 "$rc"
check_absent "check: no PRESET OK for it" "PRESET OK" "$out"
printf 'just text\n' >"$ME_TMP/scalar.yaml"
pr check "$ME_TMP/scalar.yaml" >/dev/null 2>&1
check_rc "check: a YAML file that is no object is exit 2" 2 $?
mkdir -p "$ME_REPO/.herdr-graph/monitor-presets" && cp "$ME_TMP/broken.yaml" "$ME_REPO/.herdr-graph/monitor-presets/plugin-perf.yaml"
out="$(pr render plugin-perf --os linux 2>&1)"; rc=$?
check_rc "render: a broken repository override is exit 2" 2 "$rc"
check "render: it says PRESET BAD" "PRESET BAD" "$out"
rm -rf "${ME_REPO:?}/.herdr-graph"

# panel-truth: the view age from graph: health on both systems, no path
for os in linux macos; do
    check "$os: panel-truth view-age from graph: health" '{"read":"graph: health","parse":"jq:.view_age_s"}' "$(probes_of "$(pr render plugin-panel-truth --os $os)" | jq -c '.[] | select(.name == "view-age") | {read, parse}')"
done
check_absent "macOS: the checks text needs no date conversion" "date -j -f" "$(jq -r '.idea' <<<"$(pr render plugin-health --os macos)")"

# the repository is named by its primary checkout, as herdr-graph-engineering names it
git -C "$ME_REPO" worktree add -q "$ME_TMP/wt" -b wt-branch 2>/dev/null
j="$( (cd "$ME_TMP/wt" && env HOME="$ME_TMP/home" XDG_CONFIG_HOME="$ME_TMP/config" bash "$PLUGIN/scripts/preset.sh" render plugin-health --os linux) )"
check "worktree: engine-ticks filters the primary checkout" "\"--repo $ME_TOP \"" "$(read_of "$j" engine-ticks)"

# every finding rule and stream has a probe that gives its data
jh="$(pr render plugin-health --os linux)"
check_absent "plugin-health: no rule on events (no probe reads them)" "Events for lanes" "$(jq -r '.idea' <<<"$jh")"
check_absent "plugin-perf: no orphan rule (no orphan probe)" "orphans" "$(jq -r '.idea' <<<"$(pr render plugin-perf --os linux)" | sed -n '/^Findings/,/^Re-raise/p')"
jt="$(pr render plugin-panel-truth --os linux)"
for n in view-nodes view-prs view-monitors; do
    check "plugin-panel-truth: a $n probe" "\"$n\"" "$(probes_of "$jt" | jq -c '[.[].name]')"
done
check_absent "plugin-panel-truth: no queue rule (no probe reads it)" "queue N/M" "$(jq -r '.idea' <<<"$jt")"
# the data rules: a lane with a data mark (view.json .data.tags) is protected; no row read prints it
for n in view-lanes view-nodes view-prs view-monitors; do
    check "plugin-panel-truth: $n skips marked lanes" ".data.tags" "$(probes_of "$jt" | jq -r --arg n "$n" '.[] | select(.name == $n) | .read')"
done
check "plugin-panel-truth: the brief says why marked lanes are missing" "marked lane" "$(jq -r '.idea' <<<"$jt")"
check_absent "plugin-perf (macOS, no macos_mem): no mem stream" '"mem"' "$(pr render plugin-perf --os macos | jq -c '[.streams[].id]')"
check "perf (macOS, macos_mem): the mem stream" '"mem"' "$(pr render plugin-perf --os macos --set macos_mem=true | jq -c '[.streams[].id]')"
check_absent "plugin-perf (no disk path): no disk stream" '"disk"' "$(pr render plugin-perf --os linux --set "disk_paths=$ME_TMP/none" | jq -c '[.streams[].id]')"
for os in linux macos; do
    for p in plugin-health plugin-panel-truth plugin-perf; do
        j="$(pr render "$p" --os "$os")"
        names="$(probes_of "$j" | jq -r '.[].name | sub("-[0-9]+$"; "-N")')"
        while IFS=$'\t' read -r id from mode; do
            ok=1
            case "$from" in *finding*) ok=0 ;; esac
            # a feeder stream comes from its feeder (herdr-graph-engineering feeder.sh)
            [ "$mode" != feeder ] || ok=0
            while IFS= read -r n; do case " $from " in *"$n"*) ok=0 ;; esac; done <<<"$names"
            check_rc "$p ($os): stream $id comes from a rendered probe" 0 "$ok"
        done < <(jq -r '.streams[] | [.id, .from, .mode] | @tsv' <<<"$j")
        check_absent "$p ($os): no needs key reaches the streams" '"needs"' "$(jq -c '.streams' <<<"$j")"
    done
done

# view-lanes: open lanes only, attention joined
VJ="$ME_TMP/vj/herdr-graph" && mkdir -p "$VJ"
printf '%s' '[{"lane":"a","state":"working","status":"open","section":"working","attention":["PR #1 conflicts","stale"],"stuck":""},
 {"lane":"b","state":"done","status":"done","section":"done","attention":[]},
 {"lane":"c","state":"closed","status":"closed","section":"closed","attention":[]}]' >"$VJ/view.json"
r="$(read_of "$jt" view-lanes | sed 's/^cmd: //')"
r="${r//$ME_TOP\/.git/$ME_TMP/vj}"
out="$(bash -c "$r" 2>&1)"
check "view-lanes: an open lane with its attention joined" "a working stuck= PR #1 conflicts; stale" "$out"
check_absent "view-lanes: no done lane" "b done" "$out"
check_absent "view-lanes: no JSON array" "[" "$out"

# panel-truth CLOSED: the panel shows every repository herdr-graph-engineering finds (its registry,
# one primary checkout per line), so the CLOSED count is the sum over each one's view.json
ME_RA="$ME_TMP/repo-a" ME_RB="$ME_TMP/repo b" ME_RN="$ME_TMP/repo-noview"
git_repo "$ME_RA"; git_repo "$ME_RB"; git_repo "$ME_RN"
mkdir -p "$ME_REPO/.git/herdr-graph" "$ME_RA/.git/herdr-graph" "$ME_RB/.git/herdr-graph" "$ME_TMP/state/herdr-graph"
printf '%s' '[{"lane":"m1","section":"closed"},{"lane":"m2","section":"working"}]' >"$ME_REPO/.git/herdr-graph/view.json"
printf '%s' '[{"lane":"a1","section":"closed"},{"lane":"a2","section":"closed"},{"lane":"a3","section":"closed"}]' >"$ME_RA/.git/herdr-graph/view.json"
printf '%s' '[{"lane":"b1","section":"closed"},{"lane":"b2","section":"monitoring"}]' >"$ME_RB/.git/herdr-graph/view.json"
printf '%s\n' "$ME_TOP" "$ME_RA" "$ME_RB" "$ME_RN" "$ME_TMP/gone" >"$ME_TMP/state/herdr-graph/repos"
jc="$(pr render plugin-panel-truth --os linux)"
r="$(read_of "$jc" view-closed-all)"
check "view-closed-all: a probe of panel-truth" "cmd: jq" "$r"
check "view-closed-all: CLOSED summed over every registered repository's view (1 + 3 + 1)" "5" "$(bash -c "${r#cmd: }" 2>&1)"
check_absent "view-closed-all: a repository without a view is left out" "repo-noview" "$r"
check_absent "view-closed-all: a gone path is left out" "/gone" "$r"
check "panel-repos: the registry is read at each check" "$ME_TMP/state/herdr-graph/repos" "$(read_of "$jc" panel-repos)"
check "panel-truth: CLOSED is compared with the sum over every repository" "view-closed-all" "$(jq -r '.idea' <<<"$jc" | grep -F 'CLOSED')"
rm -f "$ME_TMP/state/herdr-graph/repos"
r="$(read_of "$(pr render plugin-panel-truth --os linux)" view-closed-all)"
check "view-closed-all: no registry: this repository's view alone" "1" "$(bash -c "${r#cmd: }" 2>&1)"
# --- feeders: background reads for cheap numeric streams (herdr-graph-engineering feeder.sh) ---
feeders_of() { jq -r '.probes' <<<"$1" | yq -o=json -I=0 '.feeders // []'; }
feeder_read() { feeders_of "$1" | jq -r --arg s "$2" '.[] | select(.stream == $s) | .read'; }
mode_of() { jq -r --arg s "$2" '.streams[] | select(.id == $s) | "\(.mode) \(.writeback)"' <<<"$1"; }
jp="$(pr render plugin-perf --os linux)"
check "feeders: plugin-perf feeds rss, cpu, load, mem and top-procs (linux)" '["rss","cpu","load","mem","top-procs"]' "$(feeders_of "$jp" | jq -c '[.[].stream]')"
check "feeders: the JSON lists the same feeders" '["rss","cpu","load","mem","top-procs"]' "$(jq -c '[.feeders[].stream]' <<<"$jp")"
check "feeders: a feeder takes the kind and unit of its stream" '{"kind":"line","unit":"MB"}' "$(feeders_of "$jp" | jq -c '.[] | select(.stream == "rss") | {kind, unit}')"
check_eq "feeders: rss is a feeder stream with no write-back" "feeder none" "$(mode_of "$jp" rss)"
check_eq "feeders: disk stays with the agent (a costly read), a summary" "agent summary" "$(mode_of "$jp" disk)"
check_eq "feeders: alerts stay with the agent, a finding" "agent finding" "$(mode_of "$jp" alerts)"
check "feeders: the idea names the feeder check" "feeder.sh check --monitor monitor-plugin-perf" "$(jq -r .idea <<<"$jp")"
check "feeders: the idea names each stream's mode" "mode feeder, every 10 s, write-back none" "$(jq -r .idea <<<"$jp")"
check "feeders: the idea says a quiet check writes no narrative" "no narrative" "$(jq -r .idea <<<"$jp")"
check_absent "feeders: no placeholder is left in a feeder" "{" "$(feeders_of "$jp" | jq -r '.[].stream')"
check_absent "feeders: no option placeholder is left in a read" "{process_regex}" "$(feeders_of "$jp" | jq -r '.[].read')"
jm="$(pr render plugin-perf --os macos)"
check "feeders: macOS has no mem feeder (vm_stat needs approval)" '["rss","cpu","load","top-procs"]' "$(feeders_of "$jm" | jq -c '[.[].stream]')"
check "feeders: macOS load reads uptime" "cmd: uptime" "$(feeder_read "$jm" load)"
o="$(run_read "$(feeder_read "$jp" rss | sed 's/^cmd: //')")"
check "feeders: rss sums the panel's processes per script name, in MB" "panel.mjs=168.0" "$o"
check "feeders: rss gives the engine its own series" "engine.sh=" "$o"
check_absent "feeders: rss counts no own bash -c line" "bash-c" "$o"
o="$(run_read "$(feeder_read "$jp" top-procs | sed 's/^cmd: //')")"
check "feeders: top-procs is one table record" '"t":"table"' "$o"
check "feeders: top-procs gives rss in MB" '"159"' "$o"
jh="$(pr render plugin-health --os linux)"
check "feeders: plugin-health feeds its numeric streams from graph: health" '["engine-rss","load","engine-procs","tick-lock","tick-seconds","tick-phases","op-times"]' "$(feeders_of "$jh" | jq -c '[.[].stream]')"
check "feeders: the tick lock gauge carries the lock bar" "max: 120" "$(feeders_of "$jh" | jq -r '.[] | select(.stream == "tick-lock") | .parse')"
check "feeders: the load feeder carries the CPU count" "cpus: " "$(feeders_of "$jh" | jq -r '.[] | select(.stream == "load") | .parse')"
# the tick time: each full tick of ticktime.jsonl once, at its own time, with its slowest phase
ME_GCD="$(cd "$ME_REPO" && cd -P "$(git rev-parse --git-common-dir)" && pwd -P)"
tf="$(feeders_of "$jh" | jq -c '.[] | select(.stream == "tick-seconds")')"
check_eq "feeders: the tick time reads the last ticktime.jsonl records" "cmd: tail -n 50 '$ME_GCD/herdr-graph/ticktime.jsonl'" "$(jq -r .read <<<"$tf")"
check_eq "feeders: the tick time pushes each record once (after .ts, as json)" '{"as":"json","after":".ts"}' "$(jq -c '{as, after}' <<<"$tf")"
check_eq "feeders: the tick time stream is in s" '{"kind":"line","unit":"s"}' "$(jq -c '{kind, unit}' <<<"$tf")"
tt="$ME_TMP/ticktime.jsonl"
printf '%s\n' '{"ts":1796674597,"scope":"full","total_ms":18486,"phases":{"sweep":2227,"lanes":6334,"build":2856}}' \
    '{"ts":1796674600,"scope":"lane","total_ms":900,"phases":{"lanes":800}}' \
    '{"ts":1796674614,"scope":"full","total_ms":61250,"phases":{"streams":40100,"lanes":5529}}' >"$tt"
o="$(jq -c "$(jq -r '.parse | sub("^jq:"; "")' <<<"$tf")" "$tt")"
check_eq "feeders: one pts record per full tick, in s, with its slowest phase, at the tick's time" \
    '{"t":"pts","ts":1796674597000,"y":{"tick":18.5,"slowest-lanes":6.3}}
{"t":"pts","ts":1796674614000,"y":{"tick":61.3,"slowest-streams":40.1}}' "$o"
# the median probe on a ticktime.jsonl of recent ticks
r="$(read_of "$jh" tick-p50)"; r="${r#cmd: }"; r="${r//$ME_GCD\/herdr-graph\/ticktime.jsonl/$tt}"
nw="$(date +%s)"
tp50() { # total_ms...: the median probe's value on full ticks that ended in the last minutes
    local i=0 t
    : >"$tt"
    for t in "$@"; do i=$((i + 1)); printf '{"ts":%s,"scope":"full","total_ms":%s}\n' "$((nw - 60 * i))" "$t" >>"$tt"; done
    printf '{"ts":%s,"scope":"full","total_ms":99000}\n' "$((nw - 3600))" >>"$tt"
    printf '{"ts":%s,"scope":"lane","total_ms":99000}\n' "$((nw - 5))" >>"$tt"
    bash -c "$r"
}
check_eq "tick-p50: the median of the window's full ticks, in whole s" "20" "$(tp50 18000 20500 63000)"
check_eq "tick-p50: one slow tick does not move it" "19" "$(tp50 18000 19000 63000)"
check_eq "tick-p50: slow ticks that stay give a value over the bar" "50" "$(tp50 48000 50000 52000 19000)"
check_eq "tick-p50: fewer than 2 ticks in the window give 0" "0" "$(tp50 70000)"
# the command time percentiles: one pctl record from the operation time log of herdr-graph-engineering
of="$(feeders_of "$jh" | jq -c '.[] | select(.stream == "op-times")')"
check_eq "op-times: a pctl stream in ms, every 5 min, as json" '{"kind":"pctl","unit":"ms","as":"json","every":300}' "$(jq -c '{kind, unit, as, every}' <<<"$of")"
check "op-times: it reads the state folder's optime.jsonl" "cmd: tail -n 20000 '$ME_TMP/state/herdr-graph/optime.jsonl' | jq -cRs" "$(jq -r .read <<<"$of")"
check "op-times: since the start is from the render time ({start_epoch})" "win(.ts >= 1796083200)" "$(jq -r .read <<<"$of")"
ot="$ME_TMP/optime.jsonl"
r="$(jq -r .read <<<"$of")"; r="${r#cmd: }"; r="${r//$ME_TMP\/state\/herdr-graph\/optime.jsonl/$ot}"
{
    for i in $(seq 1 100); do printf '{"ts":%s,"op":"full-tick","ms":%s,"dir":null}\n' "$((nw - 60))" "$i"; done
    printf '{"ts":%s,"op":"hook:standup","ms":%s,"dir":null}\n' "$((nw - 7200))" 300 "$((nw - 7200))" 6200 "$((nw - 7200))" 900
    printf '{"ts":%s,"op":"resume","ms":9000,"dir":null}\n' 1796000000
    printf '%s\n' 'not json' '{"ts":1,"op":"x"}'
} >"$ot"
o="$(bash -c "$r" 2>&1)"
check_eq "op-times: nearest-rank p50 p75 p95 p99 and n per kind, the last hour" '{"full-tick":{"p50":50,"p75":75,"p95":95,"p99":99,"n":100}}' "$(jq -c '.wins["1h"]' <<<"$o" 2>&1)"
check_eq "op-times: since the start holds the older samples too, never one before the start" '{"full-tick":{"p50":50,"p75":75,"p95":95,"p99":99,"n":100},"hook:standup":{"p50":900,"p75":6200,"p95":6200,"p99":6200,"n":3}}' "$(jq -c '.wins.all' <<<"$o" 2>&1)"
check_eq "op-times: a pctl record" "pctl" "$(jq -r .t <<<"$o" 2>&1)"
check "plugin-health: a finding only when the median stays over the bar" "median full tick" "$(jq -r '.idea' <<<"$jh")"
check_absent "plugin-health: no finding for one slow tick" "The last tick run took more than" "$(jq -r '.idea' <<<"$jh")"
check "plugin-health: the tick lock gauge says it is a sampled age" '"title":"Tick lock age (sampled)"' "$(jq -c '.streams[] | select(.id == "tick-lock")' <<<"$jh")"
jt="$(pr render plugin-panel-truth --os linux)"
check_eq "feeders: plugin-panel-truth has no feeder (a comparison)" "0" "$(jq '.feeders | length' <<<"$jt")"
check_absent "feeders: no feeders key in its probes file" "feeders" "$(jq -r .probes <<<"$jt")"
check_eq "feeders: its mismatches are a summary" "agent summary" "$(mode_of "$jt" mismatches)"
jl="$(pr render monitor-system-logs --os linux)"
check_eq "feeders: system logs stay with the agent" "0" "$(jq '.feeders | length' <<<"$jl")"
js="$(pr render monitor-system-metrics --os linux)"
check "feeders: system metrics feeds load and mem on linux" '["load","mem"]' "$(feeders_of "$js" | jq -c '[.[].stream]')"
check_eq "feeders: its cpu stays with the agent (a change between two reads)" "agent summary" "$(mode_of "$js" cpu)"
jx="$(pr render monitor-system-metrics --os wsl)"
check_eq "feeders: on WSL mem is mixed (the feeder and the agent), a summary" "mixed summary" "$(mode_of "$jx" mem)"
check "feeders: on WSL the idea says which series the feeder pushes" "mode mixed: a feeder pushes series mem-used every 10 s; you push series win-mem" "$(jq -r .idea <<<"$jx")"
check_eq "feeders: on WSL the stream keeps its agent series" '["win-mem"]' "$(jq -c '.streams[] | select(.id == "mem") | .agent_series' <<<"$jx")"
check_eq "feeders: on Linux mem is the feeder's only (no win-mem probe)" "feeder none" "$(mode_of "$js" mem)"
check_absent "feeders: on Linux no agent series is left on mem" "agent_series" "$(jq -c '.streams[] | select(.id == "mem")' <<<"$js")"
jw="$(pr render monitor-system-metrics --os windows)"
check_eq "feeders: no feeder on Windows" "0" "$(jq '.feeders | length' <<<"$jw")"
check_eq "feeders: mem is the agent's on Windows, a summary" "agent summary" "$(mode_of "$jw" mem)"
check_absent "feeders: on Windows (no feeder) mem names no mixed mode" "mode mixed" "$(jq -r .idea <<<"$jw")"
fbad="$ME_TMP/feeder-bad.yaml"
yq '.feeders[0].stream = "nope"' "$PLUGIN/presets/plugin-perf.yaml" >"$fbad"
out="$(pr check "$fbad" 2>&1)"; rc=$?
check_rc "schema: a feeder of no stream is refused" 2 "$rc"
check "schema: it says why" "feeders: nope: no stream of that id" "$out"
yq '.feeders[0].read = "http: https://example.org/"' "$PLUGIN/presets/plugin-perf.yaml" >"$fbad"
pr check "$fbad" >/dev/null 2>&1
check_rc "schema: a feeder with an http read is refused" 2 $?
yq '.feeders[0].every = 2' "$PLUGIN/presets/plugin-perf.yaml" >"$fbad"
pr check "$fbad" >/dev/null 2>&1
check_rc "schema: a feeder under 5 s is refused" 2 $?
yq '.feeders[0].after = ".ts"' "$PLUGIN/presets/plugin-perf.yaml" >"$fbad"
out="$(pr check "$fbad" 2>&1)"; rc=$?
check_rc "schema: after on a feeder that is not as: json is refused" 2 "$rc"
check "schema: it says after needs as: json" "after needs as: json" "$out"
yq '.feeders[0].after = "ts | halt" | .feeders[0].as = "json"' "$PLUGIN/presets/plugin-perf.yaml" >"$fbad"
out="$(pr check "$fbad" 2>&1)"; rc=$?
check_rc "schema: an after that is no jq path is refused" 2 "$rc"
check "schema: it says after is a jq path" "after is a jq path" "$out"
yq '.streams[0].writeback = "often"' "$PLUGIN/presets/plugin-perf.yaml" >"$fbad"
pr check "$fbad" >/dev/null 2>&1
check_rc "schema: an unknown writeback is refused" 2 $?
yq '.streams[0].agent_series = "x"' "$PLUGIN/presets/plugin-perf.yaml" >"$fbad"
pr check "$fbad" >/dev/null 2>&1
check_rc "schema: agent_series that is no list of series ids is refused" 2 $?
rm -rf "${ME_TMP:?}"
