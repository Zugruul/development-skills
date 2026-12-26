#!/usr/bin/env bash
# section-scaffold.sh -- sourced by run-tests.sh; do not run standalone.
# ui-options.sh: new (scaffold a page from the template), next-round (the
# next round's page from the last one) and upgrade (re-splice the template's
# style and runtime into an older page), plus the template version the gate
# compares.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/ui-design/tests/run-tests.sh" >&2; exit 2; }
echo "== scaffold (ui-options.sh new / next-round / upgrade) =="

UO="$PLUGIN/scripts/ui-options.sh"
_sctmp="$(mktemp -d)"
r="$_sctmp/repo"; git_repo "$r"; mkdir -p "$r/sub/dir"
tplv="$(sed -n 's/^const UI_OPTIONS_TEMPLATE_VERSION = \([0-9]*\);.*/\1/p' "$PLUGIN/templates/ui-options.html")"
check "template: declares a numeric version (6: Select all in the red report)" "6" "$tplv"
# the options page uses the full window width: no max-width or auto side margin
# on body, a small gutter, and a fixed data-canvas mock centred at its size
_body="$(grep -E '^  body \{' "$PLUGIN/templates/ui-options.html")"
check "template: body has no side margin" "margin: 0;" "$_body"
check_absent "template: body has no max-width" "max-width" "$_body"
check_absent "template: body has no auto side margin" "auto" "$_body"
check "template: body keeps a small side gutter, and the bar starts at the top" "padding: 0 .75rem 3rem;" "$_body"
check "template: a fixed-canvas mock is centred" '.preview:has(> [data-canvas*="x"]) { display: flex; flex-direction: column; align-items: safe center; }' "$(cat "$PLUGIN/templates/ui-options.html")"
uo() { (cd "$1" && shift && env -u CLAUDE_CODE_SESSION_ID -u CODEX_THREAD_ID bash "$UO" "$@" 2>&1); }
meta() { awk 'BEGIN { RS = "\001" } { if (match($0, /id="design-meta">[^<]*</)) print substr($0, RSTART + 17, RLENGTH - 18) }' "$1"; }

# --- new ------------------------------------------------------------------------
out="$(uo "$r/sub/dir" new login-form --title "Login form" --options 3 --tags auth,login --names "Compact,Airy,Split")"; rc=$?
check_rc "new exits 0" 0 "$rc"
p="$r/docs/ui-options/login-form.html"
r2=MISSING; [[ -f "$p" ]] && r2=WRITTEN
check "new writes docs/ui-options/<id>.html at the repository root, from a subfolder" WRITTEN "$r2"
check "new prints the page it wrote" "docs/ui-options/login-form.html" "$out"
r2=CLEAN; [[ -d "$r/sub/dir/docs" ]] && r2=NESTED
check "new writes nothing relative to the current folder" CLEAN "$r2"
pg="$(cat "$p" 2>/dev/null)"
check_rc "no template placeholder is left" 0 "$(grep -cE '__[A-Z_]+__' "$p" 2>/dev/null)"
check_rc "one option section per option" 3 "$(grep -c '<section class="option panel"' "$p")"
check_rc "one tab button per option, plus Review" 4 "$(grep -c '<button class="tab"' "$p")"
for o in A B C; do check "option $o has its section" "data-option=\"$o\"" "$pg"; done
check "option names come from --names" 'data-name="Airy"' "$pg"
# review #4: option names are escaped for the data-name attribute
out="$(uo "$r" new quoted --title "Quoted" --options 2 --names 'The "Bold" & <new>,B')"
qp="$(cat "$r/docs/ui-options/quoted.html" 2>/dev/null)"
check "a name with a double quote, & and < is escaped in data-name" 'data-name="The &quot;Bold&quot; &amp; &lt;new&gt;"' "$qp"
check_absent "the attribute is not cut at the quote" 'data-name="The "Bold"' "$qp"
check "the title is filled" "login-form: Login form" "$pg"
check "the selection heading names the design" "### UI selection — login-form" "$pg"
check "empty mockup slots are marked for the audit" 'data-scaffold="empty"' "$pg"
check "the page keeps the answer channel" "fetch('/api/answer'" "$pg"
check "the page keeps the turn-off hint" ".claude/ITERATIVE_UI_OFF" "$pg"
check "the page keeps the axe loader" "'/vendor/axe.min.js'" "$pg"
m="$(meta "$p")"
check "design-meta: the id" "login-form" "$(jq -r .designId <<<"$m" 2>/dev/null)"
check "design-meta: round 1" "1" "$(jq -r .round <<<"$m" 2>/dev/null)"
check "design-meta: the tags" '["auth","login"]' "$(jq -c .tags <<<"$m" 2>/dev/null)"
check "design-meta: today" "$(date +%F)" "$(jq -r .createdDate <<<"$m" 2>/dev/null)"
check "design-meta: not finalized" "null" "$(jq -r .finalizedOption <<<"$m" 2>/dev/null)"
check "design-meta: the template version (D6)" "$tplv" "$(jq -r .templateVersion <<<"$m" 2>/dev/null)"
check_absent "no client id: the resume sentence is left out" "Way back to the agent" "$pg"
out="$(DESIGN_REGISTRY_ROOT="$r" bash "$PLUGIN/scripts/design-registry.sh" index)"
check "the registry finds the new page" "login-form r1 tags=[auth,login]" "$out"

out="$(uo "$r" new login-form --title "Again")"; rc=$?
check_rc "new refuses to overwrite a page" 1 "$rc"
check "and says --force" "--force" "$out"
out="$(uo "$r" new login-form --title "Again" --tags auth,login --force)"; rc=$?
check_rc "new --force overwrites" 0 "$rc"
check "with the default of 3 options" "3" "$(grep -c '<section class="option panel"' "$p")"
out="$(uo "$r" new five --title "Five" --options 5)"; rc=$?
check_rc "new refuses more than 4 options" 2 "$rc"
out="$(uo "$r" new --title "No id")"; rc=$?
check_rc "new needs an id" 2 "$rc"

out="$(cd "$r" && CLAUDE_CODE_SESSION_ID=abc-123 bash "$UO" new cc --title "CC" 2>&1)"
check "Claude Code: the resume command" "claude --resume abc-123" "$(cat "$r/docs/ui-options/cc.html")"
out="$(cd "$r" && env -u CLAUDE_CODE_SESSION_ID CODEX_THREAD_ID=th-9 bash "$UO" new cx --title "CX" 2>&1)"
check "Codex: the resume command" "codex resume th-9" "$(cat "$r/docs/ui-options/cx.html")"
out="$(cd "$r" && CLAUDE_CODE_SESSION_ID="a<b>&c" bash "$UO" new esc --title "Esc" 2>&1)"
check "the resume command is escaped for the page" "claude --resume a&lt;b&gt;&amp;c" "$(cat "$r/docs/ui-options/esc.html")"

# --- next-round -----------------------------------------------------------------
sed -i.bak 's|data-scaffold="empty">|data-scaffold="filled">|' "$p" && rm -f "$p.bak"
out="$(uo "$r" next-round login-form)"; rc=$?
check_rc "next-round exits 0" 0 "$rc"
p2="$r/docs/ui-options/login-form-r2.html"
r2=MISSING; [[ -f "$p2" ]] && r2=WRITTEN
check "next-round writes <id>-r2.html" WRITTEN "$r2"
m="$(meta "$p2")"
check "next-round bumps the round" "2" "$(jq -r .round <<<"$m" 2>/dev/null)"
check "next-round keeps the id" "login-form" "$(jq -r .designId <<<"$m" 2>/dev/null)"
check "next-round keeps the tags" '["auth","login"]' "$(jq -c .tags <<<"$m" 2>/dev/null)"
check_rc "by default every option is kept" 3 "$(grep -c '<section class="option panel"' "$p2")"
out="$(uo "$r" next-round login-form --keep A,C --slots 2)"; rc=$?
check_rc "next-round --keep --slots exits 0" 0 "$rc"
p3="$r/docs/ui-options/login-form-r3.html"
pg="$(cat "$p3" 2>/dev/null)"
check "it takes the last round (r2) as its base" "3" "$(jq -r .round <<<"$(meta "$p3")" 2>/dev/null)"
check "kept option A stays" 'data-option="A"' "$pg"
check "kept option C stays" 'data-option="C"' "$pg"
check_absent "option B is dropped" 'data-option="B"' "$pg"
check_absent "its tab is dropped" 'data-tab="B"' "$pg"
check "new slots take the next free letters" 'data-option="D"' "$pg"
check "and the one after" 'data-option="E"' "$pg"
check_rc "sections: A, C, D, E" 4 "$(grep -c '<section class="option panel"' "$p3")"
check_rc "tabs match the sections, plus Review" 5 "$(grep -c '<button class="tab"' "$p3")"
check "a new slot is empty for the audit" 'data-scaffold="empty"' "$pg"
check "kept options keep their mockup" 'data-scaffold="filled"' "$pg"
out="$(uo "$r" next-round nope)"; rc=$?
check_rc "next-round of an unknown design exits 1" 1 "$rc"

# --- upgrade (D6) ---------------------------------------------------------------
old="$r/docs/ui-options/legacy-demo.html"
cp "$FIX/legacy-page.html" "$old"
out="$(uo "$r" upgrade legacy-demo)"; rc=$?
check_rc "upgrade of a page from an older template exits 0" 0 "$rc"
check "upgrade says from which version" "legacy-demo" "$out"
pg="$(cat "$old")"
check "the page now runs the installed audit" "const UI_OPTIONS_TEMPLATE_VERSION = $tplv;" "$pg"
check "the mockup is kept" "Hello legacy mockup" "$pg"
check "the page's I18N dictionary is kept" "Olá maquete antiga" "$pg"
check "the design id is filled into the new runtime" "### UI selection — legacy-demo" "$pg"
check_rc "no placeholder comes back" 0 "$(grep -cE '__[A-Z_]+__' "$old")"
check "design-meta records the new template version" "$tplv" "$(jq -r .templateVersion <<<"$(meta "$old")" 2>/dev/null)"
check_rc "one runtime only" 1 "$(grep -c 'const UI_OPTIONS_TEMPLATE_VERSION' "$old")"
check_rc "one I18N dictionary only" 1 "$(grep -c 'const I18N = ' "$old")"
cp "$old" "$_sctmp/before"
out="$(uo "$r" upgrade "$old")"; rc=$?
check_rc "upgrade of a current page (by path) exits 0" 0 "$rc"
check "and says it is current" "already" "$out"
# a page of template 5 has no Select all in its red report: upgrade brings it
sed -e 's/^const UI_OPTIONS_TEMPLATE_VERSION = .*/const UI_OPTIONS_TEMPLATE_VERSION = 5;/' -e "/all.id = 'a11y-all'/d" "$_sctmp/before" >"$_sctmp/v5.html"
check_absent "a page of template 5: no Select all" "all.id = 'a11y-all'" "$(cat "$_sctmp/v5.html")"
uo "$r" upgrade "$_sctmp/v5.html" >/dev/null
check "upgrade of a page of template 5 brings Select all" "all.id = 'a11y-all'" "$(cat "$_sctmp/v5.html")"

unset -f uo meta
rm -rf "${_sctmp:?}"
