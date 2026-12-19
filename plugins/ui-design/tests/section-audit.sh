#!/usr/bin/env bash
# section-audit.sh -- sourced by run-tests.sh; do not run standalone.
# The page audit itself, in a real headless Chrome, through ui-gate.sh --file.
# Each folder under fixtures/audit/ is one page: every fixture file is one
# option (its name is the option id) holding a mockup with one seeded
# violation, and its first line names the rule ids it must yield:
#   <!-- expect: rule-a rule-b -->     (empty: the option must yield none)
#   <!-- page: rule-c -->              (optional: page-wide rules it causes)
# A folder's i18n.json, when present, is the page's I18N dictionary.
# One Chrome run per page loops both themes and every language. Without a
# Chrome (or with UI_DESIGN_AUDIT_SKIP=1), or when Chrome cannot run, the
# section prints SKIP and passes, so a runner without Chrome stays green.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/ui-design/tests/run-tests.sh" >&2; exit 2; }
echo "== audit (the template's in-page audit in a real Chrome) =="

_audit_skip=""
if [[ -n "${UI_DESIGN_AUDIT_SKIP:-}" ]]; then _audit_skip="UI_DESIGN_AUDIT_SKIP is set"
elif ! _audit_chrome="$( # shellcheck source=plugins/ui-design/scripts/src/chrome.sh
        source "$PLUGIN/scripts/src/chrome.sh"; ui_design_find_chrome 2>/dev/null)"; then _audit_skip="no Chrome found"
fi

# audit_page <out> <fixture dir> -- an options page from the real template,
# one option per fixture file.
audit_page() {
    local out="$1" dir="$2" f name body opts="" tabs="" i18n="{}"
    [[ -f "$dir/i18n.json" ]] && i18n="$(jq -c . "$dir/i18n.json")"
    for f in "$dir"/*.html; do
        name="$(basename "$f" .html)"
        body="$(cat "$f")"
        opts+="$(NAME="$name" BODY="$body" awk '
            function repl(s, a, b,   i, o) { o = ""; while ((i = index(s, a)) > 0) { o = o substr(s, 1, i - 1) b; s = substr(s, i + length(a)) } return o s }
            /<!-- BEGIN OPTION/ { on = 1; next }
            on && /<!-- END OPTION -->/ { exit }
            on { l = repl($0, "__OPTION_SUMMARY__", ENVIRON["BODY"]); l = repl(l, "__ASPECT_KEYWORD__", "trait")
                 l = repl(l, "__OPTION_ID__", ENVIRON["NAME"]); print repl(l, "__OPTION_NAME__", ENVIRON["NAME"]) }' "$PLUGIN/templates/ui-options.html")"$'\n'
        tabs+="<button class=\"tab\" type=\"button\" data-tab=\"$name\">$name</button>"$'\n'
    done
    OPTS="$opts" TABS="$tabs" I18NV="$i18n" awk '
        function repl(s, a, b,   i, o) { o = ""; while ((i = index(s, a)) > 0) { o = o substr(s, 1, i - 1) b; s = substr(s, i + length(a)) } return o s }
        /<!-- BEGIN TAB BUTTONS/ { print; printf "%s", ENVIRON["TABS"]; skip = 1; next }
        skip == 1 { if (/<!-- END TAB BUTTONS/) { skip = 0; print } next }
        /<!-- BEGIN OPTION/ { printf "%s", ENVIRON["OPTS"]; skip = 2; next }
        skip == 2 { if (/<!-- END OPTION -->/) skip = 0; next }
        /^const I18N = \{\};$/ { print "const I18N = " ENVIRON["I18NV"] ";"; next }
        { print repl(repl(repl($0, "__DESIGN_ID__", "audit-fixtures"), "__DESIGN_TITLE__", "Audit fixtures"), "__RESUME_COMMAND__", "none") }
    ' "$PLUGIN/templates/ui-options.html" >"$out"
}

if [[ -n "$_audit_skip" ]]; then
    echo "SKIP audit: $_audit_skip"
else
    _atmp="$(mktemp -d)"
    _audit_flags="${UI_GATE_CHROME_FLAGS:-}"
    [[ -n "${CI:-}" ]] && _audit_flags="$_audit_flags --no-sandbox"
    for _adir in "$FIX"/audit/*/; do
        _adir="${_adir%/}"; _apage="$(basename "$_adir")"
        audit_page "$_atmp/$_apage.html" "$_adir"
        _aargs=()   # a folder may opt in to checks (gate.args) or bring design tokens (tokens.json)
        [[ -f "$_adir/gate.args" ]] && read -ra _aargs <"$_adir/gate.args"
        [[ -f "$_adir/tokens.json" ]] && _aargs+=(--tokens "$_adir/tokens.json")
        _aout="$(UI_GATE_CHROME_FLAGS="$_audit_flags" UI_GATE_TIMEOUT="${UI_GATE_TIMEOUT:-120}" \
            bash "$PLUGIN/scripts/ui-gate.sh" --file "$_atmp/$_apage.html" ${_aargs[@]+"${_aargs[@]}"} 2>"$_atmp/$_apage.err")"; _arc=$?
        if [[ $_arc -eq 2 ]] && grep -qE "no Chrome found|Chrome timed out|Chrome printed no DOM" "$_atmp/$_apage.err"; then
            echo "SKIP audit page $_apage: Chrome could not run ($(tail -1 "$_atmp/$_apage.err"))"
            continue
        fi
        check_rc "audit page $_apage: the gate ran (exit 0 or 1, not 2: $(tail -1 "$_atmp/$_apage.err"))" 0 "$(( _arc == 2 ? 1 : 0 ))"
        check "audit page $_apage: the gate read the page's result" "GATE " "$(cat "$_atmp/$_apage.err")"
        check_absent "audit page $_apage: axe ran" "axe=skipped" "$(cat "$_atmp/$_apage.err")"
        for _af in "$_adir"/*.html; do
            _aopt="$(basename "$_af" .html)"
            _want="$(sed -n '1s/^<!-- expect:\(.*\)-->$/\1/p' "$_af" | tr ' ' '\n' | sed '/^$/d' | sort -u | tr '\n' ' ')"
            _got="$(jq -r --arg o "$_aopt" 'select(.option == $o) | .rule' <<<"$_aout" 2>/dev/null | sort -u | tr '\n' ' ')"
            _same=1; [[ "$_want" == "$_got" ]] && _same=0
            check_rc "audit $_apage/$_aopt: yields exactly [${_want% }] (got [${_got% }])" 0 "$_same"
            _page_want="$(sed -n 's/^<!-- page:\(.*\)-->$/\1/p' "$_af")"
            for _r in $_page_want; do
                check "audit $_apage/$_aopt: causes the page-wide $_r" "\"rule\":\"$_r\"" "$(jq -c 'select(.option == null)' <<<"$_aout" 2>/dev/null)"
            done
        done
        # the clean option(s) of each page: no issue in any theme or language
        _clean="$(jq -c 'select(.option != null and (.option | test("clean")))' <<<"$_aout" 2>/dev/null)"
        check_rc "audit page $_apage: the clean option yields nothing in both themes" 0 "${#_clean}"
    done
    rm -rf "${_atmp:?}"
fi
unset -f audit_page

# N22: the Chrome pixel diff on real PNG files: none, a quarter, a new size.
if [[ -z "$_audit_skip" ]]; then
    _pd="$FIX/pixel-diff"
    res="$(UI_GATE_CHROME_FLAGS="${_audit_flags:-}" bash -c 'source "$1/scripts/src/chrome.sh"; ui_design_pixel_diff "$2" 90 same "$3/base.png" "$3/same.png" quarter "$3/base.png" "$3/changed.png" size "$3/base.png" "$3/wider.png"' _ "$PLUGIN" "$_audit_chrome" "$_pd" 2>&1)"
    check "pixel diff: identical images differ by 0" "0" "$(jq -r '.same' <<<"$res" 2>/dev/null)"
    check "pixel diff: a changed quarter differs by 0.25" "0.25" "$(jq -r '.quarter' <<<"$res" 2>/dev/null)"
    check "pixel diff: a new size counts as all changed" "1" "$(jq -r '.size' <<<"$res" 2>/dev/null)"
fi
