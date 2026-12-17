#!/usr/bin/env bash
# section-gate.sh -- sourced by run-tests.sh; do not run standalone.
# ui-gate.sh: the one gate command. A stub Chrome prints a canned DOM, so no
# browser runs: Chrome discovery, the URL it loads, the JSON lines it prints
# from the page's #audit-result node, its exit codes (0 pass, 1 issues,
# 2 cannot run) and its time limit.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/ui-design/tests/run-tests.sh" >&2; exit 2; }
echo "== ui-gate (stub chrome) =="

GATE="$PLUGIN/scripts/ui-gate.sh"
# The host's own Chrome settings never reach these cases (a CI runner has a
# real Chrome on PATH): each discovery case pins what it needs.
unset UI_GATE_CHROME UI_GATE_CHROME_NAMES UI_GATE_CHROME_PATHS UI_GATE_CHROME_FLAGS
_tplv="$(sed -n 's/^const UI_OPTIONS_TEMPLATE_VERSION = \([0-9]*\);.*/\1/p' "$PLUGIN/templates/ui-options.html")"
_gtmp="$(mktemp -d)"
export UI_HUB_STATE="$_gtmp/hub"
export STUB_CHROME_DIR="$_gtmp/chrome"; mkdir -p "$STUB_CHROME_DIR"
STUB="$FIX/stub-chrome/chrome"

# dom <file> <result-json> -- a dumped DOM whose #audit-result holds the JSON.
dom() {
    printf '<html><head></head><body><main>page</main><pre id="audit-result" hidden="" data-done="1">%s</pre></body></html>\n' "$2" >"$1"
}
dom "$_gtmp/clean.html" '{"done":true,"template":"'"$_tplv"'","axe":"ran","runs":[{"theme":"light","lang":"en","issues":[]},{"theme":"dark","lang":"en","issues":[]}]}'
dom "$_gtmp/bad.html" '{"done":true,"template":"'"$_tplv"'","axe":"ran","runs":[{"theme":"light","lang":"en","issues":[]},{"theme":"dark","lang":"en","issues":[{"option":"B","rule":"contrast","wcag":"1.4.3","selector":"div > p","message":"contrast 2.10:1 < 4.5:1","severity":"error"}]}]}'
dom "$_gtmp/warn.html" '{"done":true,"template":"'"$_tplv"'","axe":"ran","runs":[{"theme":"light","lang":"en","issues":[{"option":"A","rule":"focus-order","wcag":"2.4.3","selector":"button","message":"order jumps","severity":"warn"}]}]}'
dom "$_gtmp/noaxe.html" '{"done":true,"template":"'"$_tplv"'","axe":"not-run","runs":[{"theme":"light","lang":"en","issues":[{"option":null,"rule":"axe-not-run","wcag":"","selector":"","message":"axe: not run (could not load /vendor/axe.min.js)","severity":"error"}]}]}'
printf '<html><body><div class="toggles"></div><script>function audit() { /* draws #a11y-report */ document.getElementById("a11y-report"); }</script></body></html>\n' >"$_gtmp/legacy-clean.html"
printf '<html><body><h1>404 Not Found</h1></body></html>\n' >"$_gtmp/noresult.html"
printf '<html><body><script>const UI_OPTIONS_TEMPLATE_VERSION = 3; /* #a11y-report */</script></body></html>\n' >"$_gtmp/unfinished.html"
dom "$_gtmp/axeskipped.html" '{"done":true,"template":"'"$_tplv"'","axe":"skipped","runs":[{"theme":"light","lang":"en","issues":[]}]}'
printf '<html><body><div id="a11y-report">failures</div></body></html>\n' >"$_gtmp/legacy-bad.html"
echo '<h1>page</h1>' >"$_gtmp/page.html"

# --- Chrome discovery -------------------------------------------------------
out="$(UI_GATE_CHROME_NAMES="" UI_GATE_CHROME_PATHS="" bash "$GATE" --file "$_gtmp/page.html" 2>&1)"; rc=$?
check_rc "no Chrome found: exit 2" 2 "$rc"
check "no Chrome found: says so" "no Chrome found" "$out"
check "no Chrome found: names UI_GATE_CHROME" "UI_GATE_CHROME" "$out"
out="$(UI_GATE_CHROME=/nonexistent/chrome bash "$GATE" --file "$_gtmp/page.html" 2>&1)"; rc=$?
check_rc "UI_GATE_CHROME that is not executable: exit 2" 2 "$rc"
check "UI_GATE_CHROME that is not executable: names it" "/nonexistent/chrome" "$out"
mkdir -p "$_gtmp/bin"; cp "$STUB" "$_gtmp/bin/chromium"
out="$(PATH="$_gtmp/bin:$PATH" UI_GATE_CHROME_NAMES="chromium" UI_GATE_CHROME_PATHS="" STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" --file "$_gtmp/page.html" 2>&1)"; rc=$?
check_rc "finds a Chrome by its name on PATH" 0 "$rc"
mkdir -p "$_gtmp/apps/Google Chrome.app/Contents/MacOS"; cp "$STUB" "$_gtmp/apps/Google Chrome.app/Contents/MacOS/Google Chrome"
out="$(UI_GATE_CHROME_NAMES="" UI_GATE_CHROME_PATHS="$_gtmp/apps/Google Chrome.app/Contents/MacOS/Google Chrome" STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" --file "$_gtmp/page.html" 2>&1)"; rc=$?
check_rc "finds a Chrome at a fixed path with spaces (the macOS app)" 0 "$rc"

export UI_GATE_CHROME="$STUB"
# no browser of the host is ever "another installed browser" in these cases
export UI_GATE_CHROME_NAMES="" UI_GATE_CHROME_PATHS=""
# --- a clean page -------------------------------------------------------------
: >"$STUB_CHROME_DIR/args"
out="$(STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" --file "$_gtmp/page.html" 2>"$_gtmp/err")"; rc=$?
err="$(cat "$_gtmp/err")"
check_rc "a clean page passes: exit 0" 0 "$rc"
check "a clean page prints GATE PASS" "GATE PASS" "$err"
check "and the runs it checked" "runs=2" "$err"
check_rc "a clean page prints no issue line" 0 "${#out}"
args="$(cat "$STUB_CHROME_DIR/args")"
check "one headless run" "--headless" "$args"
check "it dumps the DOM" "--dump-dom" "$args"
check "with a virtual time budget" "--virtual-time-budget=" "$args"
check "in a scratch profile" "--user-data-dir=" "$args"
check "a file loads as a file URL with audit=all" "file://$_gtmp/page.html?audit=all" "$args"
check "a file loads axe from the plugin" "axe=file" "$args"
check_rc "one Chrome run loops themes and languages inside the page" 1 "$(grep -c -- '--dump-dom' <<<"$args")"
check "the gate emulates prefers-reduced-motion (N5)" "--force-prefers-reduced-motion" "$args"

# --- a page from an older template (D6) ----------------------------------------
dom "$_gtmp/old.html" '{"done":true,"template":"1","axe":"ran","runs":[{"theme":"light","lang":"en","issues":[]}]}'
out="$(STUB_CHROME_DOM="$_gtmp/old.html" bash "$GATE" --file "$_gtmp/page.html" 2>"$_gtmp/err")"; rc=$?
check_rc "an older audit alone does not fail the gate" 0 "$rc"
check "it warns that the page is older than the template" '"rule":"template-outdated"' "$out"
check "and names the upgrade command" "ui-options.sh upgrade" "$out"

# --- N7: test ids that change between rounds ---------------------------------------
mkdir -p "$_gtmp/rounds"
printf '<html><head><script type="application/json" id="design-meta">{"designId": "demo", "round": 1}</script></head><body>\n<section class="option panel" data-option="A">\n<button data-testid="a-email"></button><button data-testid="a-submit"></button>\n</section>\n<section class="option panel" data-option="B">\n<button data-testid="b-go"></button>\n</section>\n</body></html>\n' >"$_gtmp/rounds/demo.html"
printf '<html><head><script type="application/json" id="design-meta">{"designId": "demo", "round": 2}</script></head><body></body></html>\n' >"$_gtmp/rounds/demo-r2.html"
dom "$_gtmp/r2.html" '{"done":true,"template":"'"$_tplv"'","axe":"ran","testids":{"A":["a-email"],"C":["c-new"]},"runs":[{"theme":"light","lang":"en","issues":[]}]}'
out="$(STUB_CHROME_DOM="$_gtmp/r2.html" bash "$GATE" --file "$_gtmp/rounds/demo-r2.html" 2>"$_gtmp/err")"; rc=$?
check_rc "a changed test id alone does not fail the gate" 0 "$rc"
check "a test id gone since the last round is a warning" '"rule":"testid-changed"' "$out"
check "naming the id" "a-submit" "$out"
check "and the option" '"option":"A"' "$out"
check_absent "an option that is not in this round is not compared" "b-go" "$out"

# --- a failing page -----------------------------------------------------------
out="$(STUB_CHROME_DOM="$_gtmp/bad.html" bash "$GATE" --file "$_gtmp/page.html" 2>"$_gtmp/err")"; rc=$?
err="$(cat "$_gtmp/err")"
check_rc "a page with issues fails: exit 1" 1 "$rc"
check "it prints GATE FAIL with the count" "GATE FAIL" "$err"
check "issues=1" "issues=1" "$err"
line="$(head -1 <<<"$out")"
check "an issue is one JSON line: rule" '"rule":"contrast"' "$line"
check "an issue line: option" '"option":"B"' "$line"
check "an issue line: WCAG reference" '"wcag":"1.4.3"' "$line"
check "an issue line: selector" '"selector":"div > p"' "$line"
check "an issue line: the run it failed in" '"runs":["dark/en"]' "$line"
check "an issue line: the message" "contrast 2.10:1" "$line"
r=OK; jq -e . >/dev/null 2>&1 <<<"$out" || r=BAD
check "every issue line parses as JSON" OK "$r"

# --- warnings only --------------------------------------------------------------
out="$(STUB_CHROME_DOM="$_gtmp/warn.html" bash "$GATE" --file "$_gtmp/page.html" 2>"$_gtmp/err")"; rc=$?
check_rc "warnings alone do not fail the gate" 0 "$rc"
check "a warning is still printed" '"severity":"warn"' "$out"
check "the summary counts warnings" "warnings=1" "$(cat "$_gtmp/err")"

# --- axe that did not run is an issue (D3) ------------------------------------
out="$(STUB_CHROME_DOM="$_gtmp/noaxe.html" bash "$GATE" --file "$_gtmp/page.html" 2>"$_gtmp/err")"; rc=$?
check_rc "axe not run fails the gate" 1 "$rc"
check "and says so" "axe: not run" "$out"

# --- a page without the audit result (older template) --------------------------
: >"$STUB_CHROME_DIR/args"
out="$(STUB_CHROME_DOM="$_gtmp/legacy-clean.html" bash "$GATE" --file "$_gtmp/page.html" 2>"$_gtmp/err")"; rc=$?
check_rc "an older page with no red bar passes" 0 "$rc"
check "with a note that it is an older page" "older template" "$(cat "$_gtmp/err")"
check_rc "an older page is loaded once per theme" 2 "$(grep -c -- '--dump-dom' "$STUB_CHROME_DIR/args")"
out="$(STUB_CHROME_DOM_light="$_gtmp/legacy-clean.html" STUB_CHROME_DOM_dark="$_gtmp/legacy-bad.html" bash "$GATE" --file "$_gtmp/page.html" 2>"$_gtmp/err")"; rc=$?
check_rc "an older page with the red bar in one theme fails" 1 "$rc"
check "naming the theme" '"runs":["dark"]' "$out"

# --- a page whose audit never finished is not an older page (review #1) ------
out="$(STUB_CHROME_DOM="$_gtmp/noresult.html" bash "$GATE" --file "$_gtmp/page.html" 2>&1)"; rc=$?
check_rc "a page that is not an options page cannot be gated: exit 2" 2 "$rc"
check "and says the audit did not finish" "audit did not finish" "$out"
out="$(STUB_CHROME_DOM="$_gtmp/unfinished.html" bash "$GATE" --file "$_gtmp/page.html" 2>&1)"; rc=$?
check_rc "a current page whose audit stopped (threw, ran out of time): exit 2" 2 "$rc"
check "and names UI_GATE_BUDGET" "UI_GATE_BUDGET" "$out"

dom "$_gtmp/noruns.html" '{"done":true,"template":"'"$_tplv"'","axe":"ran","runs":[]}'
out="$(STUB_CHROME_DOM="$_gtmp/noruns.html" bash "$GATE" --file "$_gtmp/page.html" 2>&1)"; rc=$?
check_rc "a result with no runs audited nothing: exit 2" 2 "$rc"
check "and says so" "no audit run" "$out"

# --- axe skipped is not a pass (review #2) --------------------------------------
out="$(STUB_CHROME_DOM="$_gtmp/axeskipped.html" bash "$GATE" --url "http://127.0.0.1:1/x.html" 2>&1)"; rc=$?
check_rc "a result with axe skipped fails the gate" 1 "$rc"
check "with an axe-not-run issue" '"rule":"axe-not-run"' "$out"
check "naming the way out" "?axe=" "$out"

# --- Chrome that prints nothing, or runs too long ------------------------------
out="$(STUB_CHROME_DOM="" STUB_CHROME_EXIT=1 bash "$GATE" --file "$_gtmp/page.html" 2>&1)"; rc=$?
check_rc "Chrome that prints no DOM: exit 2" 2 "$rc"
check "and says the page did not load" "no DOM" "$out"
out="$(STUB_CHROME_DOM="$_gtmp/clean.html" STUB_CHROME_SLEEP=5 UI_GATE_TIMEOUT=1 bash "$GATE" --file "$_gtmp/page.html" 2>&1)"; rc=$?
check_rc "Chrome over the time limit: exit 2" 2 "$rc"
check "and says it timed out" "timed out after 1s" "$out"

# --- a browser that does not exit is not a slow page ---------------------------
# Three fake browsers: one never exits, one exits only on the empty page, one
# works. The first two wait in a child process and record both process ids.
mkdir -p "$_gtmp/br"
cat >"$_gtmp/br/hang" <<'FAKE'
#!/usr/bin/env bash
echo "hang ${*: -1}" >>"$STUB_CHROME_DIR/calls"
sleep 300 &
echo "$$ $!" >>"$STUB_CHROME_DIR/pids"
wait
FAKE
cat >"$_gtmp/br/slow" <<'FAKE'
#!/usr/bin/env bash
echo "slow ${*: -1}" >>"$STUB_CHROME_DIR/calls"
[[ "${*: -1}" == about:blank ]] && { echo '<html><head></head><body></body></html>'; exit 0; }
sleep 300 &
echo "$$ $!" >>"$STUB_CHROME_DIR/pids"
wait
FAKE
cat >"$_gtmp/br/works" <<FAKE
#!/usr/bin/env bash
echo "works \${*: -1}" >>"\$STUB_CHROME_DIR/calls"
exec "$STUB" "\$@"
FAKE
chmod +x "$_gtmp/br/hang" "$_gtmp/br/slow" "$_gtmp/br/works"
ln -s hang "$_gtmp/br/hang-link"
# browsers <UI_GATE_CHROME> <other known paths> <dom> -- one gate run; sets out, rc, calls.
browsers() {
    : >"$STUB_CHROME_DIR/calls"; : >"$STUB_CHROME_DIR/pids"
    out="$(UI_GATE_CHROME="$1" UI_GATE_CHROME_PATHS="$2" STUB_CHROME_DOM="$3" UI_GATE_TIMEOUT=1 UI_GATE_PROBE_TIMEOUT=1 \
        bash "$GATE" --file "$_gtmp/page.html" 2>&1)"; rc=$?
    calls="$(cat "$STUB_CHROME_DIR/calls")"
}
# alive -- the recorded browser processes that still run (and stops them).
alive() {
    local p n=0
    # shellcheck disable=SC2013  # words are wanted: two process ids on a line
    for p in $(cat "$STUB_CHROME_DIR/pids"); do kill -0 "$p" 2>/dev/null && { n=$((n + 1)); kill "$p" 2>/dev/null; }; done
    echo "$n"
}
# the user's own copy of the same browser: the gate must leave it alone
: >"$STUB_CHROME_DIR/pids"
"$_gtmp/br/hang" own-page >/dev/null 2>&1 & _ownpid=$!
for _i in 1 2 3 4 5 6 7 8 9 10; do [[ -s "$STUB_CHROME_DIR/pids" ]] && break; sleep 0.2; done
_own="$(cat "$STUB_CHROME_DIR/pids")"

browsers "$_gtmp/br/hang" "$_gtmp/br/hang-link" "$_gtmp/clean.html"
check_rc "a browser that never exits: exit 2" 2 "$rc"
check "it says that the browser hangs also on an empty page" "$_gtmp/br/hang hangs also on an empty page" "$out"
check "it gives an instruction" "set UI_GATE_CHROME" "$out"
check_absent "it never passes without a check" "GATE PASS" "$out"
check_absent "a link to the same browser is not another browser" "hang-link" "$out"
check_rc "it loads the page once and the empty page once" 2 "$(wc -l <<<"$calls")"
check_rc "the gate stops the browser and its child processes" 0 "$(alive)"

browsers "$_gtmp/br/slow" "$_gtmp/br/works" "$_gtmp/clean.html"
check_rc "a page that is too slow: exit 2" 2 "$rc"
check "it says that the page is too slow" "the page is too slow" "$out"
check_absent "it does not blame the browser" "hangs also on an empty page" "$out"
check_absent "it does not change the browser" "works " "$calls"
check_rc "the gate stops the browser of a slow page" 0 "$(alive)"

browsers "$_gtmp/br/hang" "$_gtmp/br/works" "$_gtmp/clean.html"
check_rc "another known browser that works does the check: exit 0" 0 "$rc"
check "it names the browser that hangs" "$_gtmp/br/hang hangs also on an empty page" "$out"
check "it names the browser that it uses" "using $_gtmp/br/works" "$out"
check "the other browser loads the real page" "works file://$_gtmp/page.html?audit=all" "$calls"
check_rc "the gate stops the browser that hangs" 0 "$(alive)"
browsers "$_gtmp/br/hang" "$_gtmp/br/works" "$_gtmp/bad.html"
check_rc "the other browser can also fail the page: exit 1" 1 "$rc"
alive >/dev/null

browsers "$_gtmp/br/hang" "$_gtmp/br/slow" "$_gtmp/clean.html"
check_rc "a page that is too slow in the other browser: exit 2" 2 "$rc"
check "it says so for the other browser" "$_gtmp/br/slow exits on an empty page, so the page is too slow" "$out"
check_rc "the gate stops both browsers" 0 "$(alive)"

browsers "$_gtmp/br/works" "" "$_gtmp/clean.html"
check_rc "a browser that works passes" 0 "$rc"
check_absent "a normal run does not load the empty page" "about:blank" "$calls"

: >"$STUB_CHROME_DIR/pids"
UI_GATE_CHROME="$_gtmp/br/hang" bash "$GATE" --file "$_gtmp/page.html" >/dev/null 2>&1 & _gatepid=$!
for _i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do [[ -s "$STUB_CHROME_DIR/pids" ]] && break; sleep 0.2; done
kill "$_gatepid" 2>/dev/null; wait "$_gatepid" 2>/dev/null
check "the stopped gate had started its browser" " " "$(cat "$STUB_CHROME_DIR/pids")"
check_rc "a gate that is stopped stops its browser" 0 "$(alive)"

r=ALIVE; for _p in $_own; do kill -0 "$_p" 2>/dev/null || r=STOPPED; done
check "the gate does not stop a browser that it did not start" ALIVE "$r"
for _p in $_own; do kill "$_p" 2>/dev/null; done; wait "$_ownpid" 2>/dev/null
out="$(UI_GATE_PROBE_TIMEOUT=soon bash "$GATE" --file "$_gtmp/page.html" 2>&1)"; rc=$?
check_rc "UI_GATE_PROBE_TIMEOUT that is not a number: exit 2" 2 "$rc"

# --- a card on the hub ---------------------------------------------------------
out="$(STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" d1 2>&1)"; rc=$?
check_rc "a card id with the hub stopped: exit 2" 2 "$rc"
check "and says how to start it" "ui-hub.sh start" "$out"
mkdir -p "$UI_HUB_STATE/html"; cp "$_gtmp/page.html" "$UI_HUB_STATE/html/d1.html"
sleep 300 & _gpid=$!
echo "$_gpid" >"$UI_HUB_STATE/pid"; echo 4799 >"$UI_HUB_STATE/port"
# the gate loads a card only from a port that answers as this hub (review #1)
printf 'hub-test-id\n' >"$UI_HUB_STATE/hub-id"
export UI_HUB_PROBE="$FIX/stub-probe/probe"
printf '{"pending": [], "stateDir": "%s", "hubId": "hub-test-id"}\n' "$UI_HUB_STATE" >"$_gtmp/self.json"
printf '{"pending": [], "stateDir": "/elsewhere/ui-hub", "hubId": "x"}\n' >"$_gtmp/foreign.json"
export STUB_PROBE_ANSWER="$_gtmp/self.json"
rm -f "$UI_HUB_STATE/gate/d1.pass"
out="$(STUB_PROBE_ANSWER="$_gtmp/foreign.json" STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" d1 2>&1)"; rc=$?
check_rc "a port that answers as another hub: exit 2" 2 "$rc"
check "and names that hub's state dir" "/elsewhere/ui-hub" "$out"
r=NONE; [[ -f "$UI_HUB_STATE/gate/d1.pass" ]] && r=STAMPED
check "and stamps nothing for publish" NONE "$r"
out="$(STUB_PROBE_ANSWER="$_gtmp/noresult.html" STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" d1 2>&1)"; rc=$?
check_rc "a port that answers as another program: exit 2" 2 "$rc"
: >"$STUB_CHROME_DIR/args"
out="$(STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" d1 2>&1)"; rc=$?
check_rc "a card id with the hub running passes a clean page" 0 "$rc"
check "it loads the page the hub serves" "http://127.0.0.1:4799/decision/d1?audit=all" "$(cat "$STUB_CHROME_DIR/args")"
out="$(STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" nope 2>&1)"; rc=$?
check_rc "an id the hub does not have: exit 2" 2 "$rc"
check "and says so" "no page for 'nope'" "$out"
# N21: --shots renders each option in both themes into the hub state
dom "$_gtmp/opts.html" '{"done":true,"template":"'"$_tplv"'","axe":"ran","options":["A","B"],"runs":[{"theme":"light","lang":"en","issues":[]}]}'
: >"$STUB_CHROME_DIR/args"
out="$(STUB_CHROME_DOM="$_gtmp/opts.html" bash "$GATE" d1 --shots 2>&1)"; rc=$?
check_rc "a passing gate with --shots exits 0" 0 "$rc"
for _s in A-light A-dark B-light B-dark; do
    r=MISSING; [[ -s "$UI_HUB_STATE/shots/d1/$_s.png" ]] && r=WRITTEN
    check "--shots writes $_s.png in the hub state" WRITTEN "$r"
done
args="$(cat "$STUB_CHROME_DIR/args")"
check "a screenshot run takes a screenshot" "--screenshot=" "$args"
check "of one option" "tab=B" "$args"
check "in shot mode" "shot=1" "$args"
check "in the dark theme too" "theme=dark" "$args"
check "--shots says where the screenshots are" "shots/d1" "$out"
rm -rf "$UI_HUB_STATE/shots"
out="$(STUB_CHROME_DOM="$_gtmp/bad.html" bash "$GATE" d1 --shots 2>&1)"; rc=$?
r=NONE; [[ -d "$UI_HUB_STATE/shots/d1" ]] && r=WRITTEN
check "a failing gate takes no screenshots" NONE "$r"
out="$(STUB_CHROME_DOM="$_gtmp/opts.html" bash "$GATE" --file "$_gtmp/page.html" --shots 2>&1)"; rc=$?
check_rc "--shots needs a card id" 2 "$rc"
# N22: --shots on round 2 compares each kept option with round 1's screenshots
printf '<html><head><script type="application/json" id="design-meta">{"designId": "dz", "round": 2}</script></head><body>page</body></html>\n' >"$UI_HUB_STATE/html/dz-r2.html"
mkdir -p "$UI_HUB_STATE/shots/dz-r1"
for _s in A-light A-dark C-light C-dark; do printf '\211PNG\r\n\032\nold' >"$UI_HUB_STATE/shots/dz-r1/$_s.png"; done
printf '<html><body><pre id="diff-result" data-done="1">{"A-light": 0.234, "A-dark": 0.001}</pre></body></html>\n' >"$_gtmp/diff.html"
: >"$STUB_CHROME_DIR/args"
out="$(STUB_CHROME_DOM="$_gtmp/opts.html" STUB_CHROME_DOM_diff="$_gtmp/diff.html" bash "$GATE" dz-r2 --shots 2>&1)"; rc=$?
check_rc "a visual change is a warning: the gate still passes" 0 "$rc"
check "a changed option since the last round is a visual-change warning (N22)" '"rule":"visual-change"' "$out"
check "the warning names the option" '"option":"A"' "$out"
check "and how much changed" "23.4%" "$out"
check "and the theme" "light theme" "$out"
check_absent "a change under 1% is no warning" "dark theme" "$out"
check "the comparison runs in Chrome (a pixel-diff page)" "pixel-diff" "$(cat "$STUB_CHROME_DIR/args")"
printf '<html><body><pre id="diff-result" data-done="1">{"A-light": 0, "A-dark": 0}</pre></body></html>\n' >"$_gtmp/diff.html"
out="$(STUB_CHROME_DOM="$_gtmp/opts.html" STUB_CHROME_DOM_diff="$_gtmp/diff.html" bash "$GATE" dz-r2 --shots 2>&1)"
check_absent "unchanged options give no visual-change warning" "visual-change" "$out"
kill "$_gpid" 2>/dev/null; wait "$_gpid" 2>/dev/null
unset UI_HUB_PROBE STUB_PROBE_ANSWER

# Phase 8: opt-in checks (--checks) and design tokens (--tokens), off by default
: >"$STUB_CHROME_DIR/args"
STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" --file "$_gtmp/page.html" >/dev/null 2>&1
check_absent "the opt-in checks are off by default" "checks=" "$(cat "$STUB_CHROME_DIR/args")"
: >"$STUB_CHROME_DIR/args"
out="$(STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" --file "$_gtmp/page.html" --checks forced-colors,perf 2>&1)"; rc=$?
check_rc "--checks with known names runs" 0 "$rc"
check "--checks turns them on in the page" "checks=forced-colors%2Cperf" "$(cat "$STUB_CHROME_DIR/args")"
out="$(STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" --file "$_gtmp/page.html" --checks bogus 2>&1)"; rc=$?
check_rc "--checks with an unknown name exits 2" 2 "$rc"
check "--checks with an unknown name lists the known ones" "forced-colors focus-obscured tokens perf all" "$out"
printf '{"color": ["#0b5cd5"], "radius": ["6px"]}\n' >"$_gtmp/tokens.json"
: >"$STUB_CHROME_DIR/args"
out="$(STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" --file "$_gtmp/page.html" --tokens "$_gtmp/tokens.json" 2>&1)"; rc=$?
check_rc "--tokens with a JSON file runs" 0 "$rc"
check "--tokens passes the tokens to the page" "tokens=%7B%22color%22" "$(cat "$STUB_CHROME_DIR/args")"
printf '{not json\n' >"$_gtmp/bad-tokens.json"
out="$(STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" --file "$_gtmp/page.html" --tokens "$_gtmp/bad-tokens.json" 2>&1)"; rc=$?
check_rc "--tokens with a file that is not JSON exits 2" 2 "$rc"
check "and says so" "not a JSON object" "$out"

# --- WSL: chrome.exe gets Windows paths ----------------------------------------
cp "$STUB" "$_gtmp/bin/chrome.exe"
: >"$STUB_CHROME_DIR/args"
out="$(PATH="$FIX/stub-wsl:$PATH" UI_GATE_CHROME="$_gtmp/bin/chrome.exe" STUB_CHROME_DOM="$_gtmp/clean.html" bash "$GATE" --file "$_gtmp/page.html" 2>&1)"; rc=$?
check_rc "WSL chrome.exe runs" 0 "$rc"
args="$(cat "$STUB_CHROME_DIR/args")"
check "WSL: the page is a Windows file URL" "file://wsl.localhost/Distro$_gtmp/page.html" "$args"
check "WSL: the profile is a Windows path" '--user-data-dir=\\wsl.localhost\Distro' "$args"

# --- usage ---------------------------------------------------------------------
out="$(bash "$GATE" 2>&1)"; rc=$?
check_rc "no target: exit 2" 2 "$rc"
check "no target: prints the usage" "ui-gate.sh <id>" "$out"

unset UI_GATE_CHROME UI_GATE_CHROME_NAMES UI_GATE_CHROME_PATHS UI_HUB_STATE STUB_CHROME_DIR
rm -rf "${_gtmp:?}"
