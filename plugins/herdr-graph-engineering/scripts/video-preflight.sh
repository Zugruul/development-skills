#!/usr/bin/env bash
# video-preflight.sh -- make Playwright's bundled ffmpeg ready before a browser-check records video.
# Usage: video-preflight.sh [--cli "CMD"]
# Playwright records video only with its own ffmpeg build, never a system ffmpeg. This runs
# `playwright install ffmpeg` with the CLI of the installed Playwright version, then checks that the
# binary exists. Run it from the harness folder, so its node_modules/.bin/playwright is found.
# The CLI, first found: --cli, ./node_modules/.bin/playwright, playwright on PATH, npx --no-install playwright.
# Prints one line: VIDEO READY <ffmpeg binary> (exit 0), or VIDEO UNAVAILABLE: <reason> (exit 3).
set -uo pipefail

USAGE="video-preflight.sh [--cli \"CMD\"]"
cli=""
while [ $# -gt 0 ]; do
    case "$1" in
        --cli) [ $# -ge 2 ] || { echo "usage: $USAGE" >&2; exit 2; }; cli="$2"; shift 2 ;;
        *) echo "usage: $USAGE" >&2; exit 2 ;;
    esac
done

unavailable() { printf 'VIDEO UNAVAILABLE: %s\n' "$1"; exit 3; }

if [ -z "$cli" ]; then
    if [ -x ./node_modules/.bin/playwright ]; then cli="./node_modules/.bin/playwright"
    elif command -v playwright >/dev/null 2>&1; then cli="playwright"
    elif command -v npx >/dev/null 2>&1; then cli="npx --no-install playwright"
    else unavailable "no Playwright CLI (no node_modules/.bin/playwright, playwright or npx)"
    fi
fi

# the folders Playwright installs its builds into: PLAYWRIGHT_BROWSERS_PATH, else the cache of the OS
cache_dirs() {
    if [ -n "${PLAYWRIGHT_BROWSERS_PATH:-}" ] && [ "$PLAYWRIGHT_BROWSERS_PATH" != 0 ]; then
        printf '%s\n' "$PLAYWRIGHT_BROWSERS_PATH"; return
    fi
    case "$(uname -s 2>/dev/null)" in
        Darwin) printf '%s\n' "$HOME/Library/Caches/ms-playwright" ;;
        MINGW* | MSYS* | CYGWIN*) printf '%s\n' "${LOCALAPPDATA:-$HOME/AppData/Local}/ms-playwright" ;;
        *) printf '%s\n' "${XDG_CACHE_HOME:-$HOME/.cache}/ms-playwright" ;;
    esac
    printf '%s\n' "./node_modules/playwright-core/.local-browsers"
}

# the binary: ffmpeg-<revision>/ffmpeg-<platform>, in the folder the install named or a cache folder
find_ffmpeg() {
    local d f
    for d in "$@"; do
        [ -n "$d" ] || continue
        for f in "$d"/ffmpeg-* "$d"/ffmpeg-*/ffmpeg-*; do
            [ -f "$f" ] && [ -x "$f" ] && { printf '%s\n' "$f"; return 0; }
        done
    done
    return 1
}

t=""
command -v timeout >/dev/null 2>&1 && t="timeout 600"
# shellcheck disable=SC2086  # the CLI and the timeout are word lists
if ! out="$($t $cli install ffmpeg 2>&1)"; then
    unavailable "'playwright install ffmpeg' failed: $(grep . <<<"$out" | tail -1)"
fi
named="$(sed -n 's/.* downloaded to \(.*\)$/\1/p' <<<"$out" | tail -1)"
dirs=()
while IFS= read -r d; do dirs+=("$d"); done < <(cache_dirs)
bin="$(find_ffmpeg "$named" ${dirs[@]+"${dirs[@]}"})" || unavailable "ffmpeg binary not found after 'playwright install ffmpeg'"
printf 'VIDEO READY %s\n' "$bin"
