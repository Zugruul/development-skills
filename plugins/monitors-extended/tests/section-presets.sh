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
pr() { (cd "$ME_REPO" && env HOME="$ME_TMP/home" XDG_CONFIG_HOME="$ME_TMP/config" HERDR_PRESET_NOW=1796083200 PATH="$ME_BIN:$PATH" bash "$PLUGIN/scripts/preset.sh" "$@"); }
# probes_of JSON: the rendered probes as one JSON array
probes_of() { jq -r '.probes' <<<"$1" | yq -o=json -I=0 '.probes'; }
# read_of JSON NAME: the read of one rendered probe
read_of() { probes_of "$1" | jq -r --arg n "$2" '.[] | select(.name == $n) | .read'; }

# --- list, show, check ---
out="$(pr list 2>&1)"
for p in health panel-truth perf; do
    check "list: names $p from the plugin" "$p	plugin	" "$out"
    check "check: the plugin preset $p passes the schema" "PRESET OK $p" "$(pr check "$PLUGIN/presets/$p.yaml" 2>&1)"
done
out="$(pr show perf 2>&1)"
check "show: says where the preset comes from" "SOURCE plugin $PLUGIN/presets/perf.yaml" "$out"
check "show: prints the file" "name: perf" "$out"
pr show nope >/dev/null 2>&1
check_rc "show: an unknown preset is exit 3" 3 $?

# --- render: defaults ---
for os in linux macos; do
    for p in health panel-truth perf; do
        j="$(pr render "$p" --os "$os" 2>&1)"
        check_rc "render $p ($os): one JSON object" 0 "$(jq -e 'type == "object"' <<<"$j" >/dev/null 2>&1; echo $?)"
        check "render $p ($os): the default lane name" "\"monitor-$p\"" "$(jq -c '.lane' <<<"$j")"
        check "render $p ($os): the probes text is YAML with a probes list" "true" "$(jq -r '.probes' <<<"$j" | yq '.probes | length > 0' 2>&1)"
        all="$(jq -r '[.inputs.targets, .probes, .idea] | join("\n")' <<<"$j")"
        left="$(grep -oE '\{[a-z_]+\}' <<<"$all" | sort -u | tr '\n' ' ')"
        check_rc "render $p ($os): no placeholder is left ($left)" 0 "${#left}"
        check_absent "render $p ($os): no shell variable is left" '${' "$all"
        check_absent "render $p ($os): no path of the test machine's home" "$REAL_HOME/" "$all"
        check_absent "render $p ($os): no pane id" "pane read" "$all"
        check "render $p ($os): until is a time 7 days from the start" "time 2026-12-08T00:00:00Z" "$(jq -r '.inputs.until' <<<"$j")"
        check "render $p ($os): the default probes file" "$ME_TOP/.git/herdr-graph/reports/monitor-$p-probes.yaml" "$(jq -r '.probes_file' <<<"$j")"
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
            elif [ "$r" = "panel:" ]; then ok=0 # panel-top: the last 20 rows on purpose
            fi
            check_rc "render $p ($os): P5 fits in its probe line: ${r:0:60}" 0 "$ok"
        done < <(probes_of "$j" | jq -r '.[] | select((.parse // "") == "") | .read')
        check_rc "render $p ($os): P5 every panel: probe but panel-top has a regex: or text: parse" 0 \
            "$(probes_of "$j" | jq '[.[] | select(.read == "panel:" and .name != "panel-top" and ((.parse // "") | test("^(regex|text):") | not))] | length')"
        s="$(jq -c '.streams' <<<"$j")"
        check_rc "render $p ($os): at most 7 streams" 0 "$(jq 'length > 7 | if . then 1 else 0 end' <<<"$s")"
        check_rc "render $p ($os): stream ids and kinds the data streams accept" 0 \
            "$(jq '[.[] | select((.id | test("^[a-z0-9][a-z0-9_-]{0,63}$") | not) or ((.kind as $k | ["line","bar","spark","scatter","heatmap","gauge","log","trace","table","kv","md","progress","alert","frame"] | index($k)) == null))] | length' <<<"$s")"
        check "render $p ($os): an alerts stream" '"alerts"' "$s"
    done
done

j="$(pr render health --os linux)"
check "health: the loop test" '"test":"== 1"' "$(probes_of "$j" | jq -c '.[] | select(.name == "engine-loops")')"
check "health: the tick read filters this repository" "index(\$0 \" \", \"--repo $ME_TOP \")" "$(read_of "$j" engine-ticks)"
check "health: the tick lock read on Linux" "ls -la --time-style=+%s $ME_TOP/.git/herdr-graph | grep -E ' \\.tick\$'" "$(read_of "$j" tick-lock)"
check "health: the reads use this user's processes" "ps -u $(id -un) " "$(read_of "$j" engine-loops)"
check "health: the brief names the checks" "engine-ticks: top-level ticks of this repository and of the engine loop (a tick with no --repo), at most 3." "$(jq -r '.idea' <<<"$j")"
check "health: the brief names the re-raise bar" "plus 50 MB" "$(jq -r '.idea' <<<"$j")"
check "health: no approval on Linux" "[]" "$(jq -c '.approvals' <<<"$j")"
j="$(pr render health --os macos)"
check "health: the tick lock read on macOS" "ls -laT $ME_TOP/.git/herdr-graph | grep -E ' \\.tick\$'" "$(read_of "$j" tick-lock)"
check "health: load from uptime on macOS" "cmd: uptime" "$(read_of "$j" load1)"
j="$(pr render panel-truth --os linux)"
check "panel-truth: the panel: approval" '["panel:"]' "$(jq -c '.approvals' <<<"$j")"
check "panel-truth: the brief gives the per-lane ad-hoc probe with its own name" '--name panel-lane-LANE --read "panel:" --parse "regex:(LANE[^[:cntrl:]]*)"' "$(jq -r '.idea' <<<"$j")"
j="$(pr render perf --os macos)"
check_absent "perf: no vm_stat on macOS without macos_mem" "vm_stat" "$(jq -c '[.probes, .approvals]' <<<"$j")"
j="$(pr render perf --os macos --set macos_mem=true)"
check "perf: vm_stat with macos_mem=true" "cmd: vm_stat" "$(read_of "$j" mem)"
check "perf: and its approval" '["vm_stat"]' "$(jq -c '.approvals' <<<"$j")"
check "perf: the brief says the own-line filter hides a bash -c process" "starts with bash -c is hidden" "$(jq -r '.idea' <<<"$j")"

# --- options ---
j="$(pr render health --os linux --set ticks_max=5 --set interval=10m)"
check "--set: an int option reaches the test" '"test":"<= 5"' "$(probes_of "$j" | jq -c '.[] | select(.name == "engine-ticks")')"
check "--set: the interval input" '"10m"' "$(jq -c '.inputs.interval' <<<"$j")"
check "--set: until as a date" "time 2027-01-01T00:00:00Z" "$(pr render health --os linux --set until=2027-01-01T00:00:00Z | jq -r '.inputs.until')"
check "--set: until as days from the start" "time 2026-12-03T00:00:00Z" "$(pr render health --os linux --set until=2d | jq -r '.inputs.until')"
out="$(pr render health --os linux --set nope=1 2>&1)"; rc=$?
check_rc "refused: an unknown key is exit 2" 2 "$rc"
check "refused: the message names the key" "nope" "$out"
out="$(pr render health --os linux --set ticks_max=abc 2>&1)"; rc=$?
check_rc "refused: a wrong type is exit 2" 2 "$rc"
check "refused: the message names the key and the type" "ticks_max" "$out"
check "refused: the message names the type" "int" "$out"
for bad in "true1" ""; do
    pr render perf --os linux --set "all_users=$bad" >/dev/null 2>&1
    check_rc "refused: bool all_users=$bad" 2 $?
done
pr render health --os linux --set interval=5x >/dev/null 2>&1
check_rc "refused: a bad duration" 2 $?
out="$(pr render perf --os linux --set "process_regex=it's" 2>&1)"; rc=$?
check_rc "refused: a single quote in a text value" 2 "$rc"
check "refused: the message says why" "single quote" "$out"
pr render perf --os linux --set "process_regex=a
b" >/dev/null 2>&1
check_rc "refused: a newline in a text value" 2 $?
pr render perf --os linux --set "process_regex=a$(printf '\001')b" >/dev/null 2>&1
check_rc "refused: a control character in a text value" 2 $?
j="$(pr render perf --os linux --set 'process_regex=a\b"c')"
check "edge: a backslash and a double quote stay inside the quotes" "grep -E 'a\\b\"c'" "$(read_of "$j" procs-cpu)"
# R1
pr render health --os linux --set interval=45m >/dev/null 2>&1
check_rc "R1: interval=45m passes" 0 $?
out="$(pr render health --os linux --set interval=46m 2>&1)"; rc=$?
check_rc "R1: interval=46m is refused" 2 "$rc"
check "R1: the message names the 60 min stuck limit" "60 min" "$out"
pr render health --os linux --set interval=1h >/dev/null 2>&1
check_rc "R1: interval=1h is refused" 2 $?
# lane name
check "--lane: renders that name" '"monitor-perf-2"' "$(pr render perf --os linux --lane monitor-perf-2 | jq -c '.lane')"
check "--lane: the probes file follows the name" "monitor-perf-2-probes.yaml" "$(pr render perf --os linux --lane monitor-perf-2 | jq -r '.probes_file')"
for bad in Monitor-X monitor_x -x x- a--b abcdefghijklmnopqrstuvwxy; do
    out="$(pr render perf --os linux --lane "$bad" 2>&1)"; rc=$?
    check_rc "--lane: refused '$bad'" 2 "$rc"
done
check "--lane: the message names the rule" "lowercase slug of at most 24 characters" "$out"
# all users
j="$(pr render perf --os linux --set all_users=true)"
check "all_users=true: ps -e in procs-cpu" "cmd: ps -e -o pid=" "$(read_of "$j" procs-cpu)"
check "all_users=true: ps -e in proc-counts" "cmd: ps -e -o args=" "$(read_of "$j" proc-counts)"
check "all_users=true: zombies stay this user's" "ps -u $(id -un) -o stat=" "$(read_of "$j" zombies)"
check "all_users=false: ps -u in procs-cpu" "cmd: ps -u $(id -un) -o pid=" "$(read_of "$(pr render perf --os linux)" procs-cpu)"

# --- auto defaults ---
printf '#!/bin/sh\necho 7\n' >"$ME_BIN/nproc" && chmod +x "$ME_BIN/nproc"
check "auto: cpus from nproc" '"test":"< 7"' "$(probes_of "$(pr render health --os linux)" | jq -c '.[] | select(.name == "load1")')"
printf '#!/bin/sh\necho Darwin\n' >"$ME_BIN/uname" && chmod +x "$ME_BIN/uname"
check "auto: the OS from uname (Darwin is macos)" "cmd: uptime" "$(read_of "$(pr render health)" load1)"
rm -f "$ME_BIN/uname"
check "auto: the OS from uname (Linux)" "cmd: cat /proc/loadavg" "$(read_of "$(pr render health)" load1)"
check "--set cpus overrides auto" '"test":"< 3"' "$(probes_of "$(pr render health --os linux --set cpus=3)" | jq -c '.[] | select(.name == "load1")')"
j="$(pr render perf --os linux)"
check_absent "auto: no disk probe without herdr's plugin folder" "disk-" "$(probes_of "$j" | jq -c '[.[].name]')"
mkdir -p "$ME_TMP/config/herdr/plugins"
j="$(pr render perf --os linux)"
check "auto: herdr's plugin folder as disk-1" "cmd: du -sk '$ME_TMP/config/herdr/plugins' | cut -f1" "$(read_of "$j" disk-1)"
mkdir -p "$ME_TMP/a b" "$ME_TMP/c"
j="$(pr render perf --os linux --set "disk_paths=$ME_TMP/a b:$ME_TMP/missing:$ME_TMP/c")"
check "path-list: a path with a space in single quotes" "du -sk '$ME_TMP/a b' | cut -f1" "$(read_of "$j" disk-1)"
check "path-list: a missing path is dropped" "du -sk '$ME_TMP/c' | cut -f1" "$(read_of "$j" disk-2)"
check_absent "path-list: no probe for the missing path" "missing" "$(jq -r '.probes' <<<"$j")"

# --- lookup order: repo > user > plugin ---
mkdir -p "$ME_TMP/config/herdr-graph/monitor-presets" "$ME_REPO/.herdr-graph/monitor-presets"
sed 's/^summary: .*/summary: the user copy/' "$PLUGIN/presets/perf.yaml" >"$ME_TMP/config/herdr-graph/monitor-presets/perf.yaml"
out="$(pr list)"
check "lookup: a user preset overrides the plugin's" "perf	user	the user copy (overrides plugin)" "$out"
check "lookup: show names the user file" "SOURCE user $ME_TMP/config/herdr-graph/monitor-presets/perf.yaml" "$(pr show perf)"
sed 's/^summary: .*/summary: the team copy/' "$PLUGIN/presets/perf.yaml" >"$ME_REPO/.herdr-graph/monitor-presets/perf.yaml"
check "lookup: a repository preset overrides the user's" "perf	repo	the team copy (overrides plugin)" "$(pr list)"
check "lookup: render takes the repository preset" "the team copy" "$(pr render perf --os linux | jq -r '.idea')"
sed -e 's/^name: .*/name: mine/' -e 's/^lane: .*/lane: monitor-mine/' "$PLUGIN/presets/health.yaml" >"$ME_TMP/config/herdr-graph/monitor-presets/mine.yaml"
check "lookup: a new user preset is listed" "mine	user	" "$(pr list)"
check "lookup: a new user preset renders" '"monitor-mine"' "$(pr render mine --os linux | jq -c '.lane')"
rm -rf "${ME_TMP:?}/config/herdr-graph" "${ME_REPO:?}/.herdr-graph"

# --- schema: P3 and the required fields ---
bad="$ME_TMP/bad.yaml"
yq '.probes[0].parse = "judge"' "$PLUGIN/presets/health.yaml" >"$bad"
out="$(pr check "$bad" 2>&1)"; rc=$?
check_rc "P3: judge on a cmd: read is refused" 2 "$rc"
check "P3: the message names the probe" "engine-loops" "$out"
yq '.probes[0].read = "panel:" | .probes[0].parse = "judge"' "$PLUGIN/presets/health.yaml" >"$bad"
pr check "$bad" >/dev/null 2>&1
check_rc "P3: judge on a panel: read is refused" 2 $?
yq '.probes[0].read = "file: /x" | .probes[0].parse = "judge"' "$PLUGIN/presets/health.yaml" >"$bad"
pr check "$bad" >/dev/null 2>&1
check_rc "P3: judge on a file: read is refused" 2 $?
yq '.probes[0].read = "mcp: s.get_x" | .probes[0].parse = "judge" | del(.probes[0].test)' "$PLUGIN/presets/health.yaml" >"$bad"
check "P3: judge on an mcp: read passes" "PRESET OK" "$(pr check "$bad" 2>&1)"
yq 'del(.targets)' "$PLUGIN/presets/health.yaml" >"$bad"
out="$(pr check "$bad" 2>&1)"; rc=$?
check_rc "schema: no targets is refused" 2 "$rc"
check "schema: the message names targets" "targets" "$out"
yq '.targets = ["engine-x"]' "$PLUGIN/presets/health.yaml" >"$bad"
pr check "$bad" >/dev/null 2>&1
check_rc "schema: a target that is no cmd: read is refused" 2 $?
yq '.targets = ["cmd: echo a; echo b"]' "$PLUGIN/presets/health.yaml" >"$bad"
pr check "$bad" >/dev/null 2>&1
check_rc "schema: a target with ; is refused" 2 $?
yq '.probes[0].read = "ps -e"' "$PLUGIN/presets/health.yaml" >"$bad"
pr check "$bad" >/dev/null 2>&1
check_rc "schema: a read with no read kind is refused" 2 $?
yq '.streams[0].kind = "pie"' "$PLUGIN/presets/health.yaml" >"$bad"
pr check "$bad" >/dev/null 2>&1
check_rc "schema: an unknown stream kind is refused" 2 $?
yq '.options[0].type = "colour"' "$PLUGIN/presets/health.yaml" >"$bad"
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
        printf '500\t100\tZ\t00:00\t0.0\t0.0\t0\t[sleep] <defunct>\n'
        printf '900\t899\tS\t00:00\t0.0\t0.0\t100\tbash -c %s\n' "$r"
        while IFS= read -r seg; do printf '%s\t900\tS\t00:00\t0.0\t0.0\t100\t%s\n' "$((RANDOM + 1000))" "$seg"; done < <(sed 's/ | /\n/g' <<<"$r")
    } >"$f"
    printf '%s' "$f"
}
run_read() { # READ (without cmd:) -> its output on the stub table
    PS_STUB_FILE="$(ps_table "$1")" PATH="$FIX/stub-ps:$PATH" bash -c "$1"
}
jh="$(pr render health --os linux)"
jp="$(pr render perf --os linux)"
r="$(read_of "$jh" engine-loops)"
check "P1: engine-loops counts one loop (a child and own lines folded)" "1" "$(run_read "${r#cmd: }")"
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
check "P1: orphans lists the ppid-1 engine processes" "tick --repo /tmp/other" "$(run_read "$(read_of "$jh" orphans | sed 's/^cmd: //')")"
check "P1: panel-rss lists the panel" "163016" "$(run_read "$(read_of "$jh" panel-rss | sed 's/^cmd: //')")"
check "P1: zombies counts the zombie" "1" "$(run_read "$(read_of "$jh" zombies | sed 's/^cmd: //')")"
for n in procs-cpu procs-rss proc-counts; do
    out="$(run_read "$(read_of "$jp" "$n" | sed 's/^cmd: //')")"
    check_absent "P1: $n lists no own bash -c line" "bash -c" "$out"
    check_absent "P1: $n lists no own grep line" "grep -" "$out"
done
check "P1: procs-cpu sorts by CPU" "200 1 00:05 60.0" "$(run_read "$(read_of "$jp" procs-cpu | sed 's/^cmd: //')" | head -n 1)"
check "P1: procs-rss sorts by RSS" "400 1 02:00 5.0 1.0 163016" "$(run_read "$(read_of "$jp" procs-rss | sed 's/^cmd: //')" | head -n 1)"
check "P1: proc-counts counts by script name" "7 engine.sh" "$(run_read "$(read_of "$jp" proc-counts | sed 's/^cmd: //')")"

rm -rf "${ME_TMP:?}"
