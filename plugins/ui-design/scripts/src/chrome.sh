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

# ui_design_list_chromes -- every installed Chrome of steps 2 and 3, one per line, in order.
ui_design_list_chromes() {
    local n p names="${UI_GATE_CHROME_NAMES-$UI_DESIGN_CHROME_NAMES_DEFAULT}"
    local paths="${UI_GATE_CHROME_PATHS-$UI_DESIGN_CHROME_PATHS_DEFAULT}"
    for n in $names; do
        p="$(command -v "$n" 2>/dev/null)" && [[ -n "$p" ]] && echo "$p"
    done
    local IFS=:
    for p in $paths; do
        [[ -n "$p" && -x "$p" && ! -d "$p" ]] && echo "$p"
    done
    return 0
}

# ui_design_find_chrome -- prints the Chrome binary, or explains on stderr and returns 1.
ui_design_find_chrome() {
    local p names paths
    if [[ -n "${UI_GATE_CHROME:-}" ]]; then
        if [[ -x "$UI_GATE_CHROME" && ! -d "$UI_GATE_CHROME" ]]; then echo "$UI_GATE_CHROME"; return 0; fi
        echo "UI_GATE_CHROME=$UI_GATE_CHROME is not an executable file" >&2
        return 1
    fi
    names="${UI_GATE_CHROME_NAMES-$UI_DESIGN_CHROME_NAMES_DEFAULT}"
    paths="${UI_GATE_CHROME_PATHS-$UI_DESIGN_CHROME_PATHS_DEFAULT}"
    p="$(ui_design_list_chromes)"
    if [[ -n "$p" ]]; then echo "${p%%$'\n'*}"; return 0; fi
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

# ui_design_proc_tree <pid> -- the pid and every descendant of it, one per line.
ui_design_proc_tree() {
    ps -A -o pid= -o ppid= | awk -v root="$1" '
        { parent[$1] = $2 }
        END {
            tree[root] = 1
            do {
                more = 0
                for (p in parent) if (!(p in tree) && (parent[p] in tree)) { tree[p] = 1; more = 1 }
            } while (more)
            for (p in tree) print p
        }'
}

# ui_design_stop_tree <pid> -- stops a process that this shell started, with
# its child processes (a browser has many), and nothing else.
ui_design_stop_tree() {
    local tree p
    tree="$(ui_design_proc_tree "$1")"
    for p in $tree; do kill -TERM "$p" 2>/dev/null; done
    sleep 0.5
    for p in $tree; do kill -KILL "$p" 2>/dev/null; done
    wait "$1" 2>/dev/null
}

# The pid of the command that ui_design_run_limit runs now, else empty: a
# caller's EXIT trap can stop it.
# shellcheck disable=SC2034  # read by the trap of ui-gate.sh
UI_DESIGN_RUN_PID=""

# ui_design_run_limit <seconds> <stdout-file> <stderr-file> <cmd...> -- runs the
# command with a time limit (macOS has no `timeout`); 124 when it ran too long.
# shellcheck disable=SC2034  # UI_DESIGN_RUN_PID is read by the trap of ui-gate.sh
ui_design_run_limit() {
    local limit="$1" out="$2" err="$3" pid ticks=0 rc
    shift 3
    "$@" >"$out" 2>"$err" &
    pid=$!
    UI_DESIGN_RUN_PID="$pid"
    while kill -0 "$pid" 2>/dev/null; do
        if [[ $ticks -ge $((limit * 5)) ]]; then
            ui_design_stop_tree "$pid"
            UI_DESIGN_RUN_PID=""
            return 124
        fi
        sleep 0.2
        ticks=$((ticks + 1))
    done
    wait "$pid"; rc=$?
    UI_DESIGN_RUN_PID=""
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
    # $UI_GATE_CHROME_FLAGS: extra flags for every run, split on spaces
    local extra=()
    read -ra extra <<<"${UI_GATE_CHROME_FLAGS:-}"
    base+=(${extra[@]+"${extra[@]}"})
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

# ui_design_pixel_diff <chrome> <limit-seconds> <key> <a.png> <b.png> [<key> <a> <b>]...
# -- prints one JSON object {key: share of changed pixels, 0 to 1} for each
# pair; a pair of different sizes counts as 1. Both images go into one page as
# data URLs and a canvas compares them in Chrome: no image tool needed. A pixel
# counts as changed when a channel moves by more than 16 of 255 (anti-aliasing
# stays out). Returns 1 when Chrome gave no result.
ui_design_pixel_diff() {
    local chrome="$1" limit="$2" tmp pairs="" k a b res
    shift 2
    tmp="$(mktemp -d)"
    while [[ $# -ge 3 ]]; do
        k="$1"; a="$2"; b="$3"; shift 3
        [[ -s "$a" && -s "$b" ]] || continue
        pairs+="$(jq -cn --arg k "$k" --arg a "data:image/png;base64,$(base64 <"$a" | tr -d '\n')" \
            --arg b "data:image/png;base64,$(base64 <"$b" | tr -d '\n')" '{k: $k, a: $a, b: $b}'),"
    done
    {
        printf '<!doctype html><html><head><meta charset="utf-8"><title>pixel-diff</title></head><body>\n'
        printf '<script type="application/json" id="pairs">[%s]</script>\n' "${pairs%,}"
        cat <<'HTML'
<script>
const load = src => new Promise((ok, no) => { const i = new Image(); i.onload = () => ok(i); i.onerror = no; i.src = src; });
const px = img => { const c = document.createElement('canvas'); c.width = img.naturalWidth; c.height = img.naturalHeight;
  const g = c.getContext('2d'); g.drawImage(img, 0, 0); return g.getImageData(0, 0, c.width, c.height).data; };
(async () => {
  const out = {};
  for (const p of JSON.parse(document.getElementById('pairs').textContent)) {
    try {
      const [a, b] = await Promise.all([load(p.a), load(p.b)]);
      if (a.naturalWidth !== b.naturalWidth || a.naturalHeight !== b.naturalHeight) { out[p.k] = 1; continue; }
      const da = px(a), db = px(b); let n = 0;
      for (let i = 0; i < da.length; i += 4)
        if (Math.abs(da[i] - db[i]) > 16 || Math.abs(da[i + 1] - db[i + 1]) > 16 || Math.abs(da[i + 2] - db[i + 2]) > 16 || Math.abs(da[i + 3] - db[i + 3]) > 16) n++;
      out[p.k] = Math.round(n / (da.length / 4) * 10000) / 10000;
    } catch (e) { /* an image that does not decode: no value */ }
  }
  const r = document.createElement('pre'); r.id = 'diff-result'; r.textContent = JSON.stringify(out); r.dataset.done = '1';
  document.body.appendChild(r);
})();
</script>
</body></html>
HTML
    } >"$tmp/pixel-diff.html"
    ui_design_chrome "$chrome" "$limit" "$tmp/out" "$tmp/err" --dump-dom "--virtual-time-budget=${UI_GATE_BUDGET:-30000}" \
        "$(ui_design_file_url "$chrome" "$tmp/pixel-diff.html")"
    res="$(sed -n 's/.*<pre id="diff-result"[^>]*data-done="1"[^>]*>\([^<]*\)<\/pre>.*/\1/p' "$tmp/out" 2>/dev/null | head -1)"
    rm -rf "${tmp:?}"
    [[ -n "$res" ]] && jq -c . <<<"$res" 2>/dev/null
}
