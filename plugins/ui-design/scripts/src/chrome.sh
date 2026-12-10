#!/usr/bin/env bash
# chrome.sh -- sourced helper: find a headless Chrome and run it with a time limit.
# Used by ui-gate.sh (the gate and the screenshots) and design-registry.sh
# (screenshots of the final pick). Not runnable standalone.
#
# Discovery order:
#   1. $UI_GATE_CHROME (must be executable, else an error);
#   2. a name on PATH: $UI_GATE_CHROME_NAMES (space-separated; default
#      google-chrome-stable google-chrome chromium chromium-browser chrome msedge);
#   3. a fixed path: $UI_GATE_CHROME_PATHS (colon-separated; default the macOS
#      apps, then chrome.exe and msedge.exe under /mnt/c for WSL).
# A Windows chrome.exe (WSL) gets Windows paths through wslpath.

UI_DESIGN_CHROME_NAMES_DEFAULT="google-chrome-stable google-chrome chromium chromium-browser chrome msedge"
UI_DESIGN_CHROME_PATHS_DEFAULT="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome:/Applications/Chromium.app/Contents/MacOS/Chromium:/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge:/mnt/c/Program Files/Google/Chrome/Application/chrome.exe:/mnt/c/Program Files (x86)/Google/Chrome/Application/chrome.exe:/mnt/c/Program Files (x86)/Microsoft/Edge/Application/msedge.exe"

# ui_design_find_chrome -- prints the Chrome binary, or explains on stderr and returns 1.
ui_design_find_chrome() {
    local n p names paths
    if [[ -n "${UI_GATE_CHROME:-}" ]]; then
        if [[ -x "$UI_GATE_CHROME" && ! -d "$UI_GATE_CHROME" ]]; then echo "$UI_GATE_CHROME"; return 0; fi
        echo "UI_GATE_CHROME=$UI_GATE_CHROME is not an executable file" >&2
        return 1
    fi
    names="${UI_GATE_CHROME_NAMES-$UI_DESIGN_CHROME_NAMES_DEFAULT}"
    paths="${UI_GATE_CHROME_PATHS-$UI_DESIGN_CHROME_PATHS_DEFAULT}"
    for n in $names; do
        p="$(command -v "$n" 2>/dev/null)" && [[ -n "$p" ]] && { echo "$p"; return 0; }
    done
    local IFS=:
    for p in $paths; do
        [[ -n "$p" && -x "$p" && ! -d "$p" ]] && { echo "$p"; return 0; }
    done
    echo "no Chrome found: tried PATH names [$names] and the fixed paths [$paths]; install Chrome or Chromium, or set UI_GATE_CHROME to its binary" >&2
    return 1
}

# ui_design_win_chrome <chrome> -- true for a Windows binary run from WSL.
ui_design_win_chrome() { [[ "$1" == *.exe ]]; }

# ui_design_native_path <chrome> <path> -- the path as that Chrome must see it.
ui_design_native_path() {
    if ui_design_win_chrome "$1"; then wslpath -w "$2"; else printf '%s\n' "$2"; fi
}

# ui_design_file_url <chrome> <absolute path> -- a file:// URL for that Chrome.
ui_design_file_url() {
    local p
    p="$(ui_design_native_path "$1" "$2")"
    if ui_design_win_chrome "$1"; then
        p="${p//\\//}"
        if [[ "$p" == //* ]]; then p="file:${p}"; else p="file:///${p}"; fi
    else
        p="file://$p"
    fi
    printf '%s\n' "${p// /%20}"
}

# ui_design_run_limit <seconds> <stdout-file> <stderr-file> <cmd...> -- runs the
# command with a time limit (macOS has no `timeout`); 124 when it ran too long.
ui_design_run_limit() {
    local limit="$1" out="$2" err="$3" pid ticks=0 rc
    shift 3
    "$@" >"$out" 2>"$err" &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        if [[ $ticks -ge $((limit * 5)) ]]; then
            kill -TERM "$pid" 2>/dev/null
            sleep 0.5
            kill -KILL "$pid" 2>/dev/null
            wait "$pid" 2>/dev/null
            return 124
        fi
        sleep 0.2
        ticks=$((ticks + 1))
    done
    wait "$pid"; rc=$?
    return "$rc"
}

# ui_design_chrome <chrome> <limit-seconds> <stdout-file> <stderr-file> <args...> -- one
# headless Chrome run in a scratch profile, removed after.
ui_design_chrome() {
    local chrome="$1" limit="$2" out="$3" err="$4" profile rc
    shift 4
    profile="$(mktemp -d)"
    local base=(--headless=new --disable-gpu --no-first-run --no-default-browser-check --hide-scrollbars
        "--window-size=1280,900" "--user-data-dir=$(ui_design_native_path "$chrome" "$profile")")
    [[ "$(id -u 2>/dev/null)" == 0 ]] && base+=(--no-sandbox)
    ui_design_run_limit "$limit" "$out" "$err" "$chrome" "${base[@]}" "$@"; rc=$?
    rm -rf "${profile:?}"
    return "$rc"
}

# ui_design_shot <chrome> <limit-seconds> <url> <png> -- one screenshot of the
# URL's viewport into <png> (its folder must exist); 0 when the file is there.
ui_design_shot() {
    local chrome="$1" limit="$2" url="$3" png="$4" tmp
    tmp="$(mktemp -d)"
    ui_design_chrome "$chrome" "$limit" "$tmp/out" "$tmp/err" "--screenshot=$(ui_design_native_path "$chrome" "$png")" \
        "--window-size=1100,1400" "--virtual-time-budget=${UI_GATE_BUDGET:-30000}" "$url"
    rm -rf "${tmp:?}"
    [[ -s "$png" ]]
}
