#!/usr/bin/env bash
# ui-gate.sh -- the accessibility gate for an options page, in one command.
#
#   ui-gate.sh <id> [--port N]     gate the page the hub serves for card <id>
#   ui-gate.sh --file <page.html>  gate a page file (axe loads from the plugin)
#   ui-gate.sh --url <url>         gate any URL of an options page
#   options: --timeout SECONDS (default $UI_GATE_TIMEOUT, else 120)
#            --shots: on a pass, each option in both themes as PNG files in the
#            hub state (shots/<id>/<option>-<theme>.png) for the Theme choice; from
#            round 2 on, options kept from the last round that look different
#            are visual-change warnings (a pixel diff in Chrome)
#            --checks a,b: turn on opt-in warnings (forced-colors focus-obscured
#            tokens perf, or all); --tokens FILE: design tokens as JSON
#            ({"color": [...], "radius": [...], "space": [...]}) for the tokens check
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
# After a time limit only, the gate loads an empty page in the same Chrome
# (limit: $UI_GATE_PROBE_TIMEOUT seconds, default 15). When that hangs too, the
# browser is the cause: the gate uses another installed Chrome that exits on
# the empty page, and names it, or exits 2.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
# shellcheck source=plugins/ui-design/scripts/src/repo-root.sh
source "$HERE/src/repo-root.sh"
# shellcheck source=plugins/ui-design/scripts/src/chrome.sh
source "$HERE/src/chrome.sh"
# shellcheck source=plugins/ui-design/scripts/src/meta.sh
source "$HERE/src/meta.sh"

usage() { sed -n '4,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
die() { echo "GATE ERROR: $*" >&2; exit 2; }

id=""; file=""; url=""; port=""; shots=0; checks=""; tokens=""; limit="${UI_GATE_TIMEOUT:-120}"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --file) file="${2:-}"; shift ;;
        --url) url="${2:-}"; shift ;;
        --port) port="${2:-}"; shift ;;
        --timeout) limit="${2:-}"; shift ;;
        --shots) shots=1 ;;
        --checks) checks="${2:-}"; shift ;;
        --tokens) tokens="${2:-}"; shift ;;
        -h|--help) usage; exit 0 ;;
        -*) usage >&2; exit 2 ;;
        *) id="$1" ;;
    esac
    shift
done
if [[ -z "$id$file$url" ]]; then usage >&2; exit 2; fi
[[ $shots -eq 1 && -n "$file$url" ]] && die "--shots needs a card id: the screenshots go to the hub state, next to the card"
[[ "$limit" =~ ^[0-9]+$ && "$limit" -gt 0 ]] || die "--timeout needs a whole number of seconds"

probe_limit="${UI_GATE_PROBE_TIMEOUT:-15}"
[[ "$probe_limit" =~ ^[0-9]+$ && "$probe_limit" -gt 0 ]] || die "UI_GATE_PROBE_TIMEOUT needs a whole number of seconds"

chrome="$(ui_design_find_chrome)" || exit 2

# uri <text> -- percent-encoded for a query value.
uri() { jq -rn --arg v "$1" '$v | @uri'; }

# Opt-in checks (N17-N20) and design tokens: passed to the page as query values.
extra_q=""
if [[ -n "$checks" ]]; then
    for c in ${checks//,/ }; do
        case "$c" in forced-colors|focus-obscured|tokens|perf|all) ;;
            *) die "unknown check '$c' for --checks; known: forced-colors focus-obscured tokens perf all" ;; esac
    done
    extra_q="&checks=$(uri "$checks")"
fi
if [[ -n "$tokens" ]]; then
    tj="$(jq -ce 'select(type == "object")' "$tokens" 2>/dev/null)" || die "--tokens $tokens is not a JSON object"
    extra_q="$extra_q&tokens=$(uri "$tj")"
fi

if [[ -n "$file" ]]; then
    [[ -f "$file" ]] || die "no file $file"
    abs="$(cd "$(dirname "$file")" && pwd -P)/$(basename "$file")"
    target="$file"
    # per load: another Chrome can need another form of the same path (WSL)
    load() { echo "$(ui_design_file_url "$chrome" "$abs")?$1&axe=$(uri "$(ui_design_file_url "$chrome" "$PLUGIN/scripts/vendor/axe.min.js")")"; }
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
    # the port must answer as this hub (the same handshake as ui-hub.sh): a
    # stale or foreign hub there would serve another page, or a 404, to gate
    who="$(ui_design_hub_owner "$S" "$port")"
    case "$who" in
        self) ;;
        none) die "nothing answers on port $port -- run: ui-hub.sh stop, then ui-hub.sh start" ;;
        other) die "another program answers on port $port, not this hub -- run: ui-hub.sh doctor" ;;
        *) die "port $port answers as another ${who/hub /hub (state dir }) -- run: ui-hub.sh doctor" ;;
    esac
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
trap '[[ -z "$UI_DESIGN_RUN_PID" ]] || ui_design_stop_tree "$UI_DESIGN_RUN_PID"; rm -rf "${work:?}"' EXIT
budget="${UI_GATE_BUDGET:-30000}"

# dom_of <chrome> <seconds> <url> <out> -- one Chrome run that dumps the DOM.
dom_of() {
    # always reduced motion (N5); ui_design_chrome adds $UI_GATE_CHROME_FLAGS
    ui_design_chrome "$1" "$2" "$4" "$work/chrome.err" \
        --dump-dom "--virtual-time-budget=$budget" --force-prefers-reduced-motion "$3"
}

# probe <chrome> -- does this Chrome print an empty page and exit? When not,
# returns 1 with the reason in $why.
why=""
probe() {
    local rc
    dom_of "$1" "$probe_limit" about:blank "$work/probe.html"; rc=$?
    if [[ $rc -eq 124 ]]; then why="hangs also on an empty page (no exit in ${probe_limit}s)"; return 1; fi
    if [[ $rc -ne 0 || ! -s "$work/probe.html" ]]; then why="fails also on an empty page (exit $rc)"; return 1; fi
}

# other_chrome -- after a time limit: returns when $chrome works on an empty
# page (the page is slow); else sets $chrome to another installed one that
# works and returns 1; dies when there is none.
other_chrome() {
    local c t bad tried=()
    probe "$chrome" && return 0
    bad="Chrome timed out after ${limit}s on $target: the browser $chrome $why"
    tried=("$chrome")
    while IFS= read -r c; do
        [[ -n "$c" ]] || continue
        for t in "${tried[@]}"; do [[ "$c" -ef "$t" ]] && continue 2; done
        tried+=("$c")
        if probe "$c"; then
            echo "GATE NOTE: $bad; using $c for this check" >&2
            chrome="$c"
            return 1
        fi
        bad="$bad; the browser $c $why"
    done <<<"$(ui_design_list_chromes)"
    die "$bad. The page was not checked, and no other installed browser works. Repair or update this browser, or install Chrome or Chromium and set UI_GATE_CHROME to its binary, then gate again"
}

# dump <query> <out> -- the DOM of the page; dies on a time limit or an empty DOM.
dump() {
    local rc
    dom_of "$chrome" "$limit" "$(load "$1$extra_q")" "$2"; rc=$?
    if [[ $rc -eq 124 ]] && ! other_chrome; then
        dom_of "$chrome" "$limit" "$(load "$1$extra_q")" "$2"; rc=$?
    fi
    [[ $rc -eq 124 ]] && die "Chrome timed out after ${limit}s on $target: the browser $chrome exits on an empty page, so the page is too slow or never finishes (a longer limit: --timeout SECONDS)"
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

if [[ -z "$result" ]] && { grep -q 'UI_OPTIONS_TEMPLATE_VERSION' "$work/dom.html" || ! grep -q 'a11y-report' "$work/dom.html"; }; then
    # Not an older page (those carry the old audit code, #a11y-report, and no
    # template version): the audit stopped before it wrote its result.
    stamp fail
    tail -5 "$work/chrome.err" >&2
    die "the page's audit did not finish (no #audit-result): it threw, ran out of time (UI_GATE_BUDGET=$budget ms of virtual time), or this is not an options page: $target"
fi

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
if [[ "$(jq '.runs | length' <<<"$result")" -eq 0 ]]; then
    stamp fail
    die "the page's #audit-result holds no audit run: nothing was checked on $target"
fi

lines="$(jq -c '
    [.runs[] as $r | ($r.issues // [])[]
        | . + {run: ([$r.theme, $r.lang, (if ($r.dir // "ltr") == "ltr" then null else $r.dir end)]
                     | map(select(. != null and . != "")) | join("/"))}]
    | group_by([.option, .rule, .selector, .message])
    | map(.[0] + {runs: (map(.run) | unique)})
    | .[]
    | {option, rule, wcag: (.wcag // ""), selector: (.selector // ""), message, severity: (.severity // "error"), runs}' <<<"$result")"
# D3: no pass without an axe run. The page reports axe-not-run when axe fails
# to load; a page with no axe source at all (a --url outside the hub) says
# "skipped", which is an error here too.
axestate="$(jq -r '.axe // "unknown"' <<<"$result")"
if [[ "$axestate" != ran ]] && ! jq -e 'select(.rule == "axe-not-run" or .rule == "axe-error")' >/dev/null 2>&1 <<<"$lines"; then
    noaxe="$(jq -cn --arg s "$axestate" '{option: null, rule: "axe-not-run", wcag: "", selector: "",
        message: "axe: not run (\($s)) -- gate a hub card or --file, or give the page ?axe=<url of axe.min.js>",
        severity: "error", runs: []}')"
    lines="${lines:+$lines$'\n'}$noaxe"
fi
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
# N7: test ids gone since the previous round, for options in both rounds
# (the previous round's page: beside this one, in docs/ui-options/ or on the hub).
page_file=""
if [[ -n "$file" ]]; then page_file="$file"; elif [[ -z "$url" ]]; then page_file="$S/html/$id.html"; fi
if [[ -n "$page_file" ]]; then
    m="$(meta_of "$page_file")"
    did="$(jq -r '.designId // empty' <<<"$m" 2>/dev/null)"; round="$(jq -r '.round // 1' <<<"$m" 2>/dev/null)"
    if [[ -n "$did" && "$round" =~ ^[0-9]+$ && "$round" -gt 1 ]]; then
        prev=""
        top="$(git -C "$(dirname "$page_file")" rev-parse --show-toplevel 2>/dev/null)"
        for d in "$(dirname "$page_file")" "${top:+$top/docs/ui-options}" "$(ui_design_hub_state)/html"; do
            [[ -n "$d" && -d "$d" ]] || continue
            for f in "$d"/*.html; do
                [[ -f "$f" ]] || continue
                pm="$(meta_of "$f")"
                if [[ "$(jq -r '.designId // empty' <<<"$pm" 2>/dev/null)" == "$did" && "$(jq -r '.round // 1' <<<"$pm" 2>/dev/null)" == $((round - 1)) ]]; then prev="$f"; break 2; fi
            done
        done
        if [[ -n "$prev" ]]; then
            prevmap="$(awk '
                /<section class="option panel"/ { o = $0; sub(/.*data-option="/, "", o); sub(/".*/, "", o) }
                { l = $0; while (match(l, /data-testid="[^"]*"/)) { if (o != "") print o "\t" substr(l, RSTART + 13, RLENGTH - 14); l = substr(l, RSTART + RLENGTH) } }
            ' "$prev" | jq -Rsc 'split("\n") | map(select(. != "") | split("\t")) | group_by(.[0]) | map({(.[0][0]): map(.[1])}) | add // {}')"
            changed="$(jq -c -n --argjson p "$prevmap" --argjson c "$(jq -c '.testids // {}' <<<"$result")" --arg r "$((round - 1))" '
                $c | keys[] as $o | select($p[$o]) | (($p[$o] | unique) - $c[$o])[]
                | {option: $o, rule: "testid-changed", wcag: "", selector: "[data-testid=\"\(.)\"]",
                   message: "data-testid \"\(.)\" of option \($o) was in round \($r) and is gone: keep test ids stable between rounds",
                   severity: "warn", runs: []}')"
            [[ -n "$changed" ]] && lines="${lines:+$lines$'\n'}$changed"
        fi
    fi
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
if [[ $shots -eq 1 ]]; then
    # N21: each option in both themes, for the Theme choice (hub state only)
    sdir="$S/shots/$id"
    rm -rf "${sdir:?}"; mkdir -p "$sdir"
    n=0
    for o in $(jq -r '(.options // (.testids // {} | keys))[]' <<<"$result"); do
        [[ "$o" =~ ^[A-Za-z0-9._-]+$ ]] || continue
        for t in light dark; do
            ui_design_shot "$chrome" "$limit" "$(load "theme=$t&tab=$(uri "$o")&shot=1")" "$sdir/$o-$t.png" && n=$((n + 1))
        done
    done
    echo "SHOTS $n screenshot(s) in $sdir (the page shows them under Theme)" >&2
    # N22: options kept from the last round, compared with its screenshots
    m="$(meta_of "$S/html/$id.html")"
    did="$(jq -r '.designId // empty' <<<"$m" 2>/dev/null)"; round="$(jq -r '.round // 1' <<<"$m" 2>/dev/null)"
    if [[ -n "$did" && "$round" =~ ^[0-9]+$ && "$round" -gt 1 ]]; then
        pdir=""
        for c in "$did-r$((round - 1))" $([[ $((round - 1)) -eq 1 ]] && echo "$did"); do
            [[ -d "$S/shots/$c" ]] && { pdir="$S/shots/$c"; break; }
        done
        pairs=()
        if [[ -n "$pdir" ]]; then
            for f in "$sdir"/*.png; do
                [[ -f "$f" && -f "$pdir/$(basename "$f")" ]] && pairs+=("$(basename "$f" .png)" "$pdir/$(basename "$f")" "$f")
            done
        fi
        if [[ ${#pairs[@]} -gt 0 ]] && diffs="$(ui_design_pixel_diff "$chrome" "$limit" "${pairs[@]}")"; then
            jq -c --arg r "$((round - 1))" 'to_entries[] | select(.value >= 0.01)
                | (.key | capture("^(?<o>.*)-(?<t>light|dark)$")) as $k
                | {option: $k.o, rule: "visual-change", wcag: "", selector: "",
                   message: "option \($k.o) changed \(.value * 1000 | round / 10)% of its pixels in the \($k.t) theme since round \($r): check the human wanted that change",
                   severity: "warn", runs: []}' <<<"$diffs"
            echo "VISUAL $(jq '[.[] | select(. >= 0.01)] | length' <<<"$diffs") of $(jq length <<<"$diffs") view(s) changed since round $((round - 1))" >&2
        fi
    fi
fi
exit 0
