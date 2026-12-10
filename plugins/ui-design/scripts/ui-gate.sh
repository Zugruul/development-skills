#!/usr/bin/env bash
# ui-gate.sh -- the accessibility gate for an options page, in one command.
#
#   ui-gate.sh <id> [--port N]     gate the page the hub serves for card <id>
#   ui-gate.sh --file <page.html>  gate a page file (axe loads from the plugin)
#   ui-gate.sh --url <url>         gate any URL of an options page
#   options: --timeout SECONDS (default $UI_GATE_TIMEOUT, else 120)
#
# One headless Chrome load with ?audit=all: the page itself loops both themes
# and every language, runs its whole audit in each, and writes the result as
# JSON into its #audit-result node. The gate prints each issue as one JSON line
# on stdout ({option, rule, wcag, selector, message, severity, runs}) and a
# summary on stderr (GATE PASS ... or GATE FAIL ...).
# Exit: 0 no error (warnings may be printed), 1 errors, 2 the gate cannot run
# (no Chrome, hub stopped, unknown card, no DOM, time limit).
# A page from an older template (no #audit-result) is loaded once per theme
# and fails when its red bar shows.
# Chrome: $UI_GATE_CHROME, else found on PATH or at the usual app paths
# (scripts/src/chrome.sh). Hub state and port as ui-hub.sh finds them.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
# shellcheck source=plugins/ui-design/scripts/src/repo-root.sh
source "$HERE/src/repo-root.sh"
# shellcheck source=plugins/ui-design/scripts/src/chrome.sh
source "$HERE/src/chrome.sh"

usage() { sed -n '4,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
die() { echo "GATE ERROR: $*" >&2; exit 2; }

id=""; file=""; url=""; port=""; limit="${UI_GATE_TIMEOUT:-120}"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --file) file="${2:-}"; shift ;;
        --url) url="${2:-}"; shift ;;
        --port) port="${2:-}"; shift ;;
        --timeout) limit="${2:-}"; shift ;;
        -h|--help) usage; exit 0 ;;
        -*) usage >&2; exit 2 ;;
        *) id="$1" ;;
    esac
    shift
done
if [[ -z "$id$file$url" ]]; then usage >&2; exit 2; fi
[[ "$limit" =~ ^[0-9]+$ && "$limit" -gt 0 ]] || die "--timeout needs a whole number of seconds"

chrome="$(ui_design_find_chrome)" || exit 2

# uri <text> -- percent-encoded for a query value.
uri() { jq -rn --arg v "$1" '$v | @uri'; }

if [[ -n "$file" ]]; then
    [[ -f "$file" ]] || die "no file $file"
    abs="$(cd "$(dirname "$file")" && pwd -P)/$(basename "$file")"
    page_url="$(ui_design_file_url "$chrome" "$abs")"
    axe="$(ui_design_file_url "$chrome" "$PLUGIN/scripts/vendor/axe.min.js")"
    target="$file"
    load() { echo "${page_url}?$1&axe=$(uri "$axe")"; }
elif [[ -n "$url" ]]; then
    target="$url"
    load() { if [[ "$url" == *\?* ]]; then echo "$url&$1"; else echo "$url?$1"; fi; }
else
    S="$(ui_design_hub_state)"
    pid="$(cat "$S/pid" 2>/dev/null)"
    if [[ ! "$pid" =~ ^[0-9]+$ ]] || ! kill -0 "$pid" 2>/dev/null; then
        die "the hub is not running -- run: ui-hub.sh start"
    fi
    [[ -n "$port" ]] || port="$(tr -d '[:space:]' <"$S/port" 2>/dev/null)"
    [[ -f "$S/html/$id.html" ]] || die "no page for '$id' on the hub -- run: ui-hub.sh ask $id ..."
    target="$id"
    load() { echo "http://127.0.0.1:$port/decision/$(uri "$id")?$1"; }
fi

# stamp pass|fail -- for a hub card, record the checksum of the page that
# passed: ui-hub.sh publish shows a draft only when it still matches.
stamp() {
    [[ -n "$id" && -z "$file$url" ]] || return 0
    mkdir -p "$S/gate"
    if [[ "$1" == pass ]]; then cksum <"$S/html/$id.html" | cut -d' ' -f1 >"$S/gate/$id.pass"
    else rm -f "$S/gate/$id.pass"; fi
}

work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT
budget="${UI_GATE_BUDGET:-30000}"

# dump <query> <out> -- one Chrome run; dies on a time limit or an empty DOM.
dump() {
    local rc flags=()
    # $UI_GATE_CHROME_FLAGS: extra Chrome flags, split on spaces
    read -ra flags <<<"${UI_GATE_CHROME_FLAGS:-}"
    ui_design_chrome "$chrome" "$limit" "$2" "$work/chrome.err" \
        --dump-dom "--virtual-time-budget=$budget" ${flags[@]+"${flags[@]}"} "$(load "$1")"; rc=$?
    [[ $rc -eq 124 ]] && die "Chrome timed out after ${limit}s on $target"
    if [[ ! -s "$2" ]]; then
        tail -5 "$work/chrome.err" >&2
        die "Chrome printed no DOM for $target (exit $rc)"
    fi
}

dump "audit=all&theme=light" "$work/dom.html"

result="$(awk 'BEGIN { RS = "\001" }
    {
        if (!match($0, /<pre id="audit-result"[^>]*data-done="1"[^>]*>/)) exit 1
        rest = substr($0, RSTART + RLENGTH)
        end = index(rest, "</pre>")
        if (!end) exit 1
        printf "%s", substr(rest, 1, end - 1)
    }' "$work/dom.html" | sed -e 's/&lt;/</g' -e 's/&gt;/>/g' -e 's/&nbsp;/ /g' -e 's/&amp;/\&/g')"

if [[ -z "$result" ]]; then
    # An older page: no #audit-result. Its red bar is the only signal.
    legacy=()
    grep -q 'id="a11y-report"' "$work/dom.html" && legacy+=(light)
    dump "theme=dark" "$work/dom-dark.html"
    grep -q 'id="a11y-report"' "$work/dom-dark.html" && legacy+=(dark)
    if [[ ${#legacy[@]} -gt 0 ]]; then
        jq -cn --args '{option: null, rule: "legacy-a11y-report", wcag: "", selector: "",
            message: "the red A11Y FAILURES bar shows (older template: no issue list; open the page to read it, or upgrade it with ui-options.sh upgrade)",
            severity: "error", runs: $ARGS.positional}' "${legacy[@]}"
        stamp fail
        echo "GATE FAIL $target issues=1 warnings=0 runs=2 (older template: no #audit-result)" >&2
        exit 1
    fi
    stamp pass
    echo "GATE PASS $target runs=2 warnings=0 (older template: no #audit-result; only its red bar was checked)" >&2
    exit 0
fi

jq -e 'type == "object" and (.runs | type == "array")' >/dev/null 2>&1 <<<"$result" \
    || die "the page's #audit-result is not a result object: $(head -c 200 <<<"$result")"

lines="$(jq -c '
    [.runs[] as $r | ($r.issues // [])[]
        | . + {run: ([$r.theme, $r.lang, (if ($r.dir // "ltr") == "ltr" then null else $r.dir end)]
                     | map(select(. != null and . != "")) | join("/"))}]
    | group_by([.option, .rule, .selector, .message])
    | map(.[0] + {runs: (map(.run) | unique)})
    | .[]
    | {option, rule, wcag: (.wcag // ""), selector: (.selector // ""), message, severity: (.severity // "error"), runs}' <<<"$result")"
# D6: a page whose audit is older than the installed template still gates,
# with a warning that names the upgrade.
installed="$(sed -n 's/^const UI_OPTIONS_TEMPLATE_VERSION = \([0-9]*\);.*/\1/p' "$PLUGIN/templates/ui-options.html" | head -1)"
pv="$(jq -r '.template // ""' <<<"$result")"
if [[ "$pv" =~ ^[0-9]+$ && "$installed" =~ ^[0-9]+$ && "$pv" -lt "$installed" ]]; then
    outdated="$(jq -cn --arg pv "$pv" --arg v "$installed" '{option: null, rule: "template-outdated", wcag: "", selector: "",
        message: "the page runs audit v\($pv); the installed template is v\($v) -- run: ui-options.sh upgrade <page>, then gate again",
        severity: "warn", runs: []}')"
    lines="${lines:+$lines$'\n'}$outdated"
fi
[[ -n "$lines" ]] && printf '%s\n' "$lines"

errors=0; warnings=0
if [[ -n "$lines" ]]; then
    errors="$(jq -s '[.[] | select(.severity == "error")] | length' <<<"$lines")"
    warnings="$(jq -s '[.[] | select(.severity != "error")] | length' <<<"$lines")"
fi
runs="$(jq '.runs | length' <<<"$result")"
info="$(jq -r '"axe=\(.axe // "unknown") template=\(.template // "unknown")"' <<<"$result")"
if [[ "$errors" -gt 0 ]]; then
    stamp fail
    echo "GATE FAIL $target issues=$errors warnings=$warnings runs=$runs $info" >&2
    exit 1
fi
stamp pass
echo "GATE PASS $target runs=$runs warnings=$warnings $info" >&2
exit 0
