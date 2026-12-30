#!/usr/bin/env bash
# section-monitors-extended.sh -- sourced by run-tests.sh; do not run standalone.
# The monitors-extended presets against the real monitor of herdr-graph-engineering. This lives at
# repository level because a plugin's own tests never reach into another plugin.
# P2: every rendered read, feeder read and target passes monitor.sh guard (ALLOWED), or is listed in the preset's
# approvals (NEEDS APPROVAL), with the default values and the edge values of each option type.
# P4: each rendered probes file runs whole through monitor.sh probe on a scratch monitor lane: one
# line per probe, no error, a free tick lock is ok, an unapproved panel: probe needs approval and
# does not stop the probes after it, and an approved one reads the whole screen with regex:.
echo "== monitors-extended: presets against monitor.sh =="
# P0: each monitor preset has its rows in the stream table and in the write-back table of the
# monitor reference: a stream row has 5 columns, a write-back row 3. Those tables are in one section
# file of references/monitor/, so the whole folder is read and a renamed section cannot break this.
for x_f in "$REPO"/plugins/monitors-extended/presets/*.yaml; do
    x_n="$(basename "$x_f" .yaml)"
    x_rows="$(awk -F'|' -v n="$x_n" '{c = $2; gsub(/^ +| +$/, "", c)} c == n {print NF - 2}' "$REPO"/plugins/herdr-graph-engineering/references/monitor/*.md | sort -u | tr '\n' ' ')"
    check "P0 $x_n: the monitor reference has its stream rows" "5" "$x_rows"
    check "P0 $x_n: the monitor reference has its write-back row" "3" "$x_rows"
done
X_TMP="$(mktemp -d)"
X_REPO="$X_TMP/repo"
git init -q -b main "$X_REPO" && git -C "$X_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
X_HG="$REPO/plugins/herdr-graph-engineering"
X_ME="$REPO/plugins/monitors-extended"
X_BIN="$X_TMP/bin" && mkdir -p "$X_BIN" "$X_TMP/home" "$X_TMP/config" "$X_TMP/a b"
data_rules_none "$X_TMP/config"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$X_BIN/$k"; chmod +x "$X_BIN/$k"; done
printf '#!/bin/sh\necho "              total        used        free"\necho "Mem:          15000        6000        9000"\n' >"$X_BIN/free"
printf '#!/bin/sh\necho "10:00  up 1 day, load averages: 1.50 1.40 1.30"\n' >"$X_BIN/uptime"
chmod +x "$X_BIN/free" "$X_BIN/uptime"
# the tools the monitor-system-metrics reads need, found only here (HERDR_PRESET_TOOL_PATH), and the
# files of its temperature glob (HERDR_PRESET_ROOT)
mkdir -p "$X_TMP/tools" "$X_TMP/root/sys/class/thermal/thermal_zone0"
for k in sensors vm_stat pmset powershell.exe journalctl log nvidia-smi nvidia-smi.exe smartctl sysctl ioreg diskutil ip route resolvectl dig nmcli netsh.exe tracert.exe pathping.exe mtr tracepath traceroute system_profiler netstat; do printf '#!/bin/sh\necho 1\n' >"$X_TMP/tools/$k"; chmod +x "$X_TMP/tools/$k"; done
printf 'acpitz\n' >"$X_TMP/root/sys/class/thermal/thermal_zone0/type"
printf '42000\n' >"$X_TMP/root/sys/class/thermal/thermal_zone0/temp"
X_ENV=(env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK HOME="$X_TMP/home" XDG_CONFIG_HOME="$X_TMP/config"
    XDG_STATE_HOME="$X_TMP/state" XDG_CACHE_HOME="$X_TMP/cache" PATH="$X_BIN:$X_HG/tests/fixtures/stub-herdr:$PATH"
    HERDR_STUB_DIR="$X_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_PRESET_NOW=1796083200
    HERDR_PRESET_TOOL_PATH="$X_TMP/tools" HERDR_PRESET_ROOT="$X_TMP/root")
xp() { (cd "$X_REPO" && "${X_ENV[@]}" bash "$X_ME/scripts/preset.sh" "$@"); }
xh() { local s="$1"; shift; (cd "$X_REPO" && "${X_ENV[@]}" PS_STUB_FILE="$X_TMP/ps.tsv" bash "$X_HG/scripts/$s.sh" "$@"); }
printf '{"agents": {}}' >"$X_TMP/state.json"

# P2: the guard on every read and target
x_guard() { # LABEL RENDER-JSON
    local j="$2" r v approvals
    approvals="$(jq -r '.approvals[]' <<<"$j")"
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        r="${r#cmd: }"
        v="$(xh monitor guard --cmd "$r" 2>&1)"
        case "$v" in
            ALLOWED*) check "P2 $1: allowed: ${r:0:70}" "ALLOWED" "$v" ;;
            "NEEDS APPROVAL"*) check "P2 $1: needs approval only when listed: ${r:0:50}" "$r" "$approvals" ;;
            *) check "P2 $1: allowed: ${r:0:70}" "ALLOWED" "$v" ;;
        esac
    done < <(jq -r '.inputs.targets' <<<"$j"; jq -r '.probes' <<<"$j" | yq -r '.probes[].read'
        # the cmd: reads of the feeders pass the same guard (a graph: health read runs no command)
        jq -r '.probes' <<<"$j" | yq -r '(.feeders // [])[] | .read | select(test("^cmd:"))'
        # the on-demand reads (on_demand: true), which the agent runs with monitor.sh probe --read
        jq -r '.on_demand[]?.read' <<<"$j")
}
for os in linux macos; do
    for p in plugin-health plugin-panel-truth plugin-perf; do x_guard "$p ($os)" "$(xp render "$p" --os "$os")"; done
    x_guard "plugin-perf ($os, edges)" "$(xp render plugin-perf --os "$os" --set 'process_regex=a\b"c|x y' --set all_users=true --set interval=45m --set macos_mem=true --set "disk_paths=$X_TMP/a b")"
    x_guard "plugin-perf ($os, a regex that starts with -)" "$(xp render plugin-perf --os "$os" --set 'process_regex=-x')"
done
for os in linux macos wsl windows; do
    x_guard "monitor-system-metrics ($os)" "$(xp render monitor-system-metrics --os "$os")"
    x_guard "monitor-system-metrics ($os, edges)" "$(xp render monitor-system-metrics --os "$os" --set 'skip_fs=a\b"c|x y' --set interval=45m)"
    x_guard "monitor-system-metrics ($os, windows_host=false)" "$(xp render monitor-system-metrics --os "$os" --set windows_host=false)"
done
for os in linux macos wsl windows; do
    x_guard "monitor-system-logs ($os)" "$(xp render monitor-system-logs --os "$os")"
    x_guard "monitor-system-logs ($os, edges)" "$(xp render monitor-system-logs --os "$os" --set 'text=a\b"c|x y' --set 'provider=Application Error,.NET Runtime' --set event_id=1000,41 --set level=debug --set interval=45m)"
    x_guard "monitor-system-logs ($os, investigate)" "$(xp render monitor-system-logs --os "$os" --set since=-2h --set to=-1h --set provider=app.service)"
done
# monitor-networking: no read of its probes file runs here (they reach the network); the guard on
# every read, and feeder.sh list on its feeders (one feeder per stream on every OS)
x_nm=(--set gateway=192.0.2.1 --set ipv6=true)
for os in linux macos wsl windows; do
    x_guard "monitor-networking ($os)" "$(xp render monitor-networking --os "$os" "${x_nm[@]}")"
    x_guard "monitor-networking ($os, every option on)" "$(xp render monitor-networking --os "$os" "${x_nm[@]}" --set isp_hop=198.51.100.1 --set mtu_check=true --set interval=45m)"
    x_guard "monitor-networking ($os, windows_host=false)" "$(xp render monitor-networking --os "$os" "${x_nm[@]}" --set windows_host=false)"
    j="$(xp render monitor-networking --os "$os" "${x_nm[@]}" --set isp_hop=198.51.100.1 --lane "nm-$os")"
    pf="$(jq -r '.probes_file' <<<"$j")"
    mkdir -p "$(dirname "$pf")" && jq -r '.probes' <<<"$j" >"$pf"
    xh lane new --repo "$X_REPO" --lane "nm-$os" --pattern monitor --idea "$(jq -r '.idea' <<<"$j")" --owner graph \
        --input targets="$(jq -r '.inputs.targets' <<<"$j")" --input interval=5m --input until="$(jq -r '.inputs.until' <<<"$j")" >/dev/null 2>&1
    fl="$(xh feeder list --monitor "nm-$os" --repo "$X_REPO" 2>&1)"; frc=$?
    check_rc "monitor-networking ($os): feeder.sh list accepts every rendered feeder" 0 "$frc"
    check_rc "monitor-networking ($os): one line per rendered feeder" "$(jq '.feeders | length' <<<"$j")" "$(grep -c '^{' <<<"$fl")"
done

# P4: each rendered probes file, whole, through monitor.sh probe on a scratch monitor lane, in a
# repository and in one whose path holds a space; on a healthy process table no probe with a test fails
ENG=/opt/p/herdr-graph-engineering/scripts/engine.sh
cp "$REPO/plugins/monitors-extended/tests/fixtures/stub-ps/ps" "$X_BIN/ps" && chmod +x "$X_BIN/ps"
x_p4() { # REPO PRESET...
    local r="$1" top p j lane pf out rc n o args
    shift
    top="$(git -C "$r" rev-parse --show-toplevel)"
    {
        printf '100\t1\tS\t01:00\t1.0\t0.1\t1000\tbash %s loop\n' "$ENG"
        printf '101\t100\tS\t00:10\t0.0\t0.1\t900\tbash %s loop\n' "$ENG"
        printf '200\t1\tS\t00:05\t3.0\t0.2\t2000\tbash %s tick --repo %s\n' "$ENG" "$top"
        printf '400\t1\tS\t02:00\t5.0\t1.0\t163016\tnode /opt/p/herdr-graph-engineering/panel/dist/panel.mjs\n'
    } >"$X_TMP/ps.tsv"
    mkdir -p "$top/.git/herdr-graph" && printf '[{"lane": "a", "state": "monitoring", "status": "open", "attention": []}]' >"$top/.git/herdr-graph/view.json"
    # the ticks of a busy host: a minute each. Their time is the host's load, not the health this checks
    jq -cn '(now | floor) as $t | range(20) | {scope: ("lane", "full"), ts: $t, total_ms: 60000}' >"$top/.git/herdr-graph/ticktime.jsonl"
    for p in "$@"; do
        case "$p" in
            plugin-health) args=(--set cpus=1000 --set tick_p50_max_s=1000 --set op_max_s=1000) ;;
            plugin-perf) args=(--set cpus=1000 --set "disk_paths=$X_TMP/a b") ;;
            monitor-system-metrics) args=(--set cpus=1000 --set mem_pct=101) ;;
            *) args=() ;;
        esac
        j="$( (cd "$r" && "${X_ENV[@]}" bash "$X_ME/scripts/preset.sh" render "$p" --os linux ${args[@]+"${args[@]}"}) )"
        lane="$(jq -r '.lane' <<<"$j")"
        pf="$(jq -r '.probes_file' <<<"$j")"
        check "P4 $p ($r): the probes file is the lane's default" "$top/.git/herdr-graph/reports/$lane-probes.yaml" "$pf"
        mkdir -p "$(dirname "$pf")" && jq -r '.probes' <<<"$j" >"$pf"
        xh lane new --repo "$r" --lane "$lane" --pattern monitor --idea "$(jq -r '.idea' <<<"$j")" --owner graph \
            --input targets="$(jq -r '.inputs.targets' <<<"$j")" --input interval="$(jq -r '.inputs.interval' <<<"$j")" \
            --input until="$(jq -r '.inputs.until' <<<"$j")" >/dev/null 2>&1
        check "P4 $p ($r): the monitor lane exists" "monitor" "$(yq -r '.pattern' "$top/.git/herdr-graph/$lane.yaml" 2>&1)"
        out="$(xh monitor probe --monitor "$lane" --repo "$r" 2>&1)"; rc=$?
        n="$(jq -r '.probes' <<<"$j" | yq '.probes | length')"
        check_rc "P4 $p ($r): one line per probe ($n)" "$n" "$(grep -c '^{' <<<"$out")"
        check_absent "P4 $p ($r): no probe in state error" '"state":"error"' "$out"
        check_rc "P4 $p ($r): no probe with a test fails on a healthy host" 0 "$(grep '"test"' <<<"$out" | grep -c '"state":"fail"')"
        [ "$rc" = 2 ] && check_rc "P4 $p ($r): no exit 2" 0 "$rc"
        # the rendered feeders: feeder.sh accepts each declaration (none starts here)
        fl="$(xh feeder list --monitor "$lane" --repo "$r" 2>&1)"; frc=$?
        check_rc "P4 $p ($r): feeder.sh list accepts every rendered feeder" 0 "$frc"
        check_rc "P4 $p ($r): one line per rendered feeder" "$(jq '.feeders | length' <<<"$j")" "$(grep -c '^{' <<<"$fl")"
        case "$p" in
            plugin-health)
                check "P4 plugin-health: a free tick lock is ok and empty" '"state":"ok"' "$(grep '"probe":"tick-lock"' <<<"$out")"
                check "P4 plugin-health: one top-level loop" '"value":"1"' "$(grep '"probe":"engine-loops"' <<<"$out")"
                check "P4 plugin-health: one tick of this repository" '"value":"1"' "$(grep '"probe":"engine-ticks"' <<<"$out")"
                check "P4 plugin-health: the healthy loop is no orphan" '"value":""' "$(grep '"probe":"orphans"' <<<"$out")"
                printf '810\t4242\tS\t03:00\t0.5\t0.1\t600\tbash /opt/p/herdr-graph-engineering/scripts/gate.sh --repo /r --lane gone --node tests --detach\n' >>"$X_TMP/ps.tsv"
                o="$(xh monitor probe --monitor "$lane" --repo "$r" --name orphans-adhoc --read "$(jq -r .probes <<<"$j" | yq -r '.probes[] | select(.name == "orphans") | .read')" 2>&1)"
                check "P4 plugin-health: a gate whose parent is no engine process is listed" "--lane gone" "$o" ;;
            plugin-panel-truth)
                check "P4 plugin-panel-truth: an unapproved panel: probe needs approval" '"state":"needs-approval"' "$(grep '"probe":"panel-screen"' <<<"$out")"
                check "P4 plugin-panel-truth: the probes after it still run" '"probe":"view-age"' "$out"
                check "P4 plugin-panel-truth: view-lanes lists an open lane with its stuck mark" 'monitor-plugin-health monitoring stuck=' "$(grep '"probe":"view-lanes"' <<<"$out")"
                [ "$r" = "$X_REPO" ] || continue
                # approved: the whole screen of a tall panel, saved to the lane's reads folder in one read
                jq -cn '{agents: {}, pane_list: [{pane_id: "w8:p6", tab_id: "w8:t1", cwd: "/x/plugins/herdr-graph-engineering", terminal_title_stripped: "herdr-graph-panel", viewport_rows: 88}],
                    panes: {"w8:p6": {bare_lines: 79, lines: (["view 10:05 · facts 2m", "MONITORING 3"] + [range(3; 89) | "row \(.)"])}}}' >"$X_TMP/state.json"
                xh monitor allow --repo "$r" --cmd "panel:" --words "yes, read the graph panel" >/dev/null 2>&1
                # the preset's own probe under another name: the unapproved run above holds a cached line for its interval
                check "P4 plugin-panel-truth: the preset's panel-screen saves" "true" "$(jq -r .probes <<<"$j" | yq -r '.probes[] | select(.name == "panel-screen") | .save')"
                out="$(xh monitor probe --monitor "$lane" --repo "$r" --name panel-screen-2 --read "panel:" --save 2>&1)"
                check "P4 plugin-panel-truth: approved, panel-screen is ok" '"state":"ok"' "$out"
                sf="$(jq -r '.saved.path // ""' <<<"$out")"
                check "P4 plugin-panel-truth: the saved screen holds the top row of a tall panel" "view 10:05 · facts 2m" "$(cat "$sf" 2>/dev/null)"
                check "P4 plugin-panel-truth: and a group header" "MONITORING 3" "$(cat "$sf" 2>/dev/null)"
                check "P4 plugin-panel-truth: and the last row" "row 88" "$(cat "$sf" 2>/dev/null)"
                check_absent "P4 plugin-panel-truth: the probe line holds no screen row" "row 88" "$out" ;;
            plugin-perf)
                check "P4 plugin-perf: the disk probe runs" '"probe":"disk-1"' "$out"
                check "P4 plugin-perf: procs-cpu lists the processes" "panel.mjs" "$(grep '"probe":"procs-cpu"' <<<"$out")" ;;
            monitor-system-metrics)
                check "P4 monitor-system-metrics: temps reads the thermal zone" "thermal_zone0 acpitz temp=42" "$(grep '"probe":"temps"' <<<"$out")"
                check "P4 monitor-system-metrics: sensors waits for its approval" '"state":"needs-approval"' "$(grep '"probe":"sensors"' <<<"$out")"
                check "P4 monitor-system-metrics: disk lists a mount with its used share" ' KB used of ' "$(grep '"probe":"disk"' <<<"$out")" ;;
            monitor-system-logs)
                check "P4 monitor-system-logs: journald waits for its approval" '"state":"needs-approval"' "$(grep '"probe":"journal"' <<<"$out")"
                [ "$r" = "$X_REPO" ] || continue
                # approved: a message with secrets is masked in the saved read
                jr="$(jq -r .probes <<<"$j" | yq -r '.probes[] | select(.name == "journal") | .read')"
                check "P4 monitor-system-logs: the journal read saves" "true" "$(jq -r .probes <<<"$j" | yq -r '.probes[] | select(.name == "journal") | .save')"
                cat >"$X_BIN/journalctl" <<'EOF'
#!/bin/sh
echo '{"__REALTIME_TIMESTAMP":"1796137500000000","PRIORITY":"2","_SYSTEMD_UNIT":"app.service","MESSAGE":"login failed password=hunter22 token ghp_abcdefghijklmnopqrstuvwx"}'
EOF
                chmod +x "$X_BIN/journalctl"
                xh monitor allow --repo "$r" --cmd "${jr#cmd: }" --words "yes, read the journal" >/dev/null 2>&1
                out="$(xh monitor probe --monitor "$lane" --repo "$r" --name journal-2 --read "$jr" --save 2>&1)"
                check "P4 monitor-system-logs: approved, the journal read is ok" '"state":"ok"' "$out"
                sf="$(jq -r '.saved.path // ""' <<<"$out")"
                check "P4 monitor-system-logs: the saved read holds the event" '"src":"app.service"' "$(cat "$sf" 2>/dev/null)"
                check_absent "P4 monitor-system-logs: a password in a message is masked" "hunter22" "$(cat "$sf" 2>/dev/null)"
                check_absent "P4 monitor-system-logs: a token in a message is masked" "ghp_abcdefghijklmnopqrstuvwx" "$(cat "$sf" 2>/dev/null)"
                check_absent "P4 monitor-system-logs: the probe line holds no secret" "hunter22" "$out" ;;
        esac
    done
}
if [ "$(uname -s)" = Linux ]; then
    x_p4 "$X_REPO" plugin-health plugin-panel-truth plugin-perf monitor-system-metrics monitor-system-logs
    X_SP="$X_TMP/my repo"
    git init -q -b main "$X_SP" && git -C "$X_SP" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
    x_p4 "$X_SP" plugin-health plugin-panel-truth
else
    echo "skip P4 whole-file runs: they read /proc and GNU ls (Linux only)"
fi

# the ingest presets against the real ingest.sh: a rendered GitHub preset starts an ingest lane
# (its command passes the secret check), and its fetch through a stub gh buffers the issues
echo "== monitors-extended: ingest presets against ingest.sh =="
printf '#!/bin/sh\necho "[{\\"number\\":7,\\"title\\":\\"Fix the wrap\\",\\"url\\":\\"u\\",\\"body\\":\\"b\\",\\"labels\\":[{\\"name\\":\\"P2\\"}],\\"updatedAt\\":\\"2026-12-04T10:00:00Z\\"}]"\n' >"$X_BIN/gh"
chmod +x "$X_BIN/gh"
x_ing="$(xp ingest-render plugin-ingest-github-issues --scope Example-Org/Store --query "label:ready" --instance store --set lane-pattern=investigate 2>&1)"
x_new=()
while IFS= read -r -d '' a; do x_new+=("$a"); done < <(jq -j '.new[] | ., "\u0000"' <<<"$x_ing")
out="$(xh ingest new --repo "$X_REPO" "${x_new[@]}" 2>&1)"
check "ingest presets: the rendered arguments start an ingest lane" "INGEST ingest-store github/store" "$out"
out="$(xh ingest fetch --repo "$X_REPO" --lane ingest-store 2>&1)"
check "ingest presets: the fetch through gh buffers the issue" "FETCHED ingest-store 1 new" "$out"
x_item="$(cat "$X_REPO"/.git/herdr-graph/ingest/github/store/buffer/*.json 2>/dev/null)"
check "ingest presets: the item holds the lowercase qualified id" '"github:example-org/store#7"' "$x_item"
check "ingest presets: the label P2 is priority 2" '"priority": 2' "$x_item"
for x_p in plugin-ingest-jira plugin-ingest-clickup; do
    case "$x_p" in *jira) x_s="project PAY" ;; *) x_s="list 901" ;; esac
    x_ing="$(xp ingest-render "$x_p" --scope "$x_s" --instance "${x_p#plugin-ingest-}-t" --set lane-pattern=investigate 2>&1)"
    x_new=()
    while IFS= read -r -d '' a; do x_new+=("$a"); done < <(jq -j '.new[] | ., "\u0000"' <<<"$x_ing")
    check "ingest presets: $x_p passes the checks of ingest.sh new" "INGEST " "$(xh ingest new --repo "$X_REPO" "${x_new[@]}" 2>&1)"
done
rm -rf "${X_TMP:?}"
