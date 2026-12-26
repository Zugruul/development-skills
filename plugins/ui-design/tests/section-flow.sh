#!/usr/bin/env bash
# section-flow.sh -- sourced by run-tests.sh; do not run standalone.
# What a person does on the pages, in a real headless Chrome: answer a design (two options, one
# design in two views, an upgraded page of an older template), see the answered page, and use the
# list. Each fixtures/flow/<name>.js drives one page and says what it saw; fixtures/flow/lib.js
# stands in for the hub and the index, so there is no server. Without a Chrome, SKIP.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/ui-design/tests/run-tests.sh" >&2; exit 2; }
echo "== flow (the pages, used by a person, in a real Chrome) =="

_fl_skip=""
if [[ -n "${UI_DESIGN_AUDIT_SKIP:-}" ]]; then _fl_skip="UI_DESIGN_AUDIT_SKIP is set"
elif ! _fl_chrome="$( # shellcheck source=plugins/ui-design/scripts/src/chrome.sh
        source "$PLUGIN/scripts/src/chrome.sh"; ui_design_find_chrome 2>/dev/null)"; then _fl_skip="no Chrome found"
fi

# fl_page <name> <page> -- the page with the stand-ins before its code and its driver at the end;
# it believes that it is cart-r1 on a hub, and a reload or a move is only recorded.
fl_page() {
    LIB="$FIX/flow/lib.js" DRIVER="$FIX/flow/$1.js" awk '
        function emit(f,   l) { print "<script>"; while ((getline l < f) > 0) print l; close(f); print "</script>" }
        !done && /<body/ { print; emit(ENVIRON["LIB"]); done = 1; next }
        /^const HUB_ID = / { print "const HUB_ID = \"cart-r1\";"; next }
        /<\/body>/ { emit(ENVIRON["DRIVER"]) }
        { gsub(/location\.reload\(\)/, "(window.__reloads++)"); gsub(/location\.href = /, "window.__went = "); print }' "$2" >"$_fltmp/$1.html"
}
fl_run() { # <name> -- one Chrome; its result as JSON in <name>.json
    ( # shellcheck source=plugins/ui-design/scripts/src/chrome.sh
      source "$PLUGIN/scripts/src/chrome.sh"
      flags="${UI_GATE_CHROME_FLAGS:-}"; [[ -n "${CI:-}" ]] && flags="$flags --no-sandbox"
      UI_GATE_CHROME_FLAGS="$flags" ui_design_chrome "$_fl_chrome" 90 "$_fltmp/$1.dom" "$_fltmp/$1.err" --dump-dom \
          --window-size=1280,900 --virtual-time-budget=20000 "$(ui_design_file_url "$_fl_chrome" "$_fltmp/$1.html")"
      sed -n 's/.*id="flow-result">@@\([^@]*\)@@.*/\1/p' "$_fltmp/$1.dom" | base64 -d >"$_fltmp/$1.json" 2>/dev/null )
}

if [[ -n "$_fl_skip" ]]; then
    echo "SKIP flow: $_fl_skip"
else
    _fltmp="$(mktemp -d)"
    git_repo "$_fltmp/repo"
    (cd "$_fltmp/repo" && CLAUDE_CODE_SESSION_ID=flow-test bash "$PLUGIN/scripts/ui-options.sh" new cart --title "The cart" --options 2 --names "Quiet,Loud") >/dev/null
    # a small mock in each option
    awk '/data-scaffold="empty">Mockup/ { o = tolower(substr($0, index($0, "option ") + 7, 1)); print "<div class=\"box\"><button type=\"button\" class=\"" o "-save\" data-testid=\"" o "-save\">Save</button><p>Total <b>12</b></p></div>"; next } { print }' \
        "$_fltmp/repo/docs/ui-options/cart.html" >"$_fltmp/cart.html"
    fl_page options "$_fltmp/cart.html"
    awk '/^<div class="tabbar"/ { print "<div class=\"switches\"><div role=\"group\" aria-label=\"Cards\" data-switch=\"cards\"><b>Cards</b><button type=\"button\" data-value=\"0\">0</button><button type=\"button\" data-value=\"4\" aria-pressed=\"true\">4</button></div></div>"; sub(/role="tablist"/, "role=\"tablist\" data-one-design") }
        { sub(/<div class="box"><button type="button" class="a-save"/, "<div data-canvas=\"2000x80\" style=\"width:2000px;height:80px;flex:none\">Wide</div>&"); print }' \
        "$_fltmp/cart.html" >"$_fltmp/cart-one.html"
    fl_page one "$_fltmp/cart-one.html"
    # a design that draws its parts again, with one switch of its own
    awk -v mock="$FIX/flow/notes-mock.html" '/^<div class="tabbar"/ { print "<div class=\"switches\"><div role=\"group\" aria-label=\"Delivery\" data-switch=\"delivery\"><b>Delivery</b><button type=\"button\" data-value=\"on\">on</button><button type=\"button\" data-value=\"off\">off</button></div></div>" }
        /<div class="box">.*class="a-save"/ { while ((getline l < mock) > 0) print l; next } { print }' "$_fltmp/cart.html" >"$_fltmp/cart-notes.html"
    fl_page notes "$_fltmp/cart-notes.html"
    # everything at once: languages, a failure in the score, and controls as older pages write them
    awk -v own="$FIX/flow/functions-own.html" '/^<div class="tabbar"/ { while ((getline l < own) > 0) print l }
        /^const I18N = / { print "const I18N = { en: { hi: \"Hello\", save: \"Save\" }, pt: { hi: \"Olá\", save: \"Salvar\" } };"; next }
        { gsub(/ data-scaffold="empty"/, "") }
        /<div class="box">/ { weak = /class="b-save"/ ? "<p data-i18n=\"hi\" style=\"color:#7e7e7e\">Hello</p>" : "<p data-i18n=\"hi\">Hello</p>"; sub(/>Save</, " data-i18n=\"save\">Save<"); sub(/<p>Total <b>12<\/b><\/p>/, weak) } { print }' "$_fltmp/cart.html" >"$_fltmp/cart-all.html"
    fl_page functions "$_fltmp/cart-all.html"
    (cd "$_fltmp/repo" && bash "$PLUGIN/scripts/ui-options.sh" new small --title "Small" --options 2 --names "One,Two") >/dev/null
    awk '/data-scaffold="empty">Mockup/ { print "<div data-canvas=\"300x80\" style=\"width:300px;height:80px\">Box</div>"; next } /^<div class="tabbar"/ { sub(/role="tablist"/, "role=\"tablist\" data-one-design") } { print }' "$_fltmp/repo/docs/ui-options/small.html" >"$_fltmp/small0.html"
    fl_page small "$_fltmp/small0.html"
    # the answered page comes from the hub's own handler
    mkdir -p "$_fltmp/hub/html" "$_fltmp/hub/outbox"; cp "$_fltmp/cart.html" "$_fltmp/hub/html/cart-r1.html"
    jq -n '{id: "cart-r1", answered: 1, selection: "### UI selection — cart\n- Favorite: (none picked)\n- Element notes:\n  - Option B [div.box > button.b-save] \"Save\": Make it green\n    - State: Cards = 4\n    - Element: test id b-save"}' >"$_fltmp/hub/outbox/cart-r1.json"
    printf 'GET /decision/cart-r1 HTTP/1.0\r\n\r\n' | UI_HUB_STATE_DIR="$_fltmp/hub" bash "$PLUGIN/scripts/src/hub-handler.sh" | awk 'body { print } /^\r?$/ { body = 1 }' >"$_fltmp/cart-sent.html"
    fl_page answered "$_fltmp/cart-sent.html"
    cp "$FIX/legacy-page.html" "$_fltmp/old.html"
    bash "$PLUGIN/scripts/ui-options.sh" upgrade "$_fltmp/old.html" >/dev/null
    fl_page upgraded "$_fltmp/old.html"
    fl_page index "$PLUGIN/templates/index.html"
    # two at a time
    _fl_names=(options one notes functions small answered upgraded index)
    for ((_i = 0; _i < ${#_fl_names[@]}; _i += 2)); do
        fl_run "${_fl_names[_i]}" & _p1=$!
        if [[ -n "${_fl_names[_i + 1]:-}" ]]; then fl_run "${_fl_names[_i + 1]}" & wait $!; fi
        wait "$_p1"
    done
    for _n in "${_fl_names[@]}"; do
        if [[ ! -s "$_fltmp/$_n.dom" ]]; then echo "SKIP flow $_n: Chrome could not run ($(tail -1 "$_fltmp/$_n.err"))"; continue; fi
        check_rc "flow $_n: the driver ended" 0 "$( [[ -s "$_fltmp/$_n.json" ]]; echo $?)"
        while IFS=$'\t' read -r _ok _name _got; do
            check "flow $_n: $_name" "true" "$_ok${_got:+ -- }$_got"
        done < <(jq -r '.[] | [(.ok | tostring), .name, (if .ok then "" else .got[0:400] end)] | @tsv' "$_fltmp/$_n.json" 2>/dev/null)
    done
    rm -rf "${_fltmp:?}"
fi
unset -f fl_page fl_run
