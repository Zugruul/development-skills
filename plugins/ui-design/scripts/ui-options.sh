#!/usr/bin/env bash
# ui-options.sh -- write options pages from the template and keep them current.
#
#   ui-options.sh new <id> --title T [--options 2-4] [--tags a,b] [--names "N1,N2,..."]
#                 [--out FILE] [--force]
#       docs/ui-options/<id>.html at the repository root: one tab and one section
#       per option (A, B, ...), the title, the resume command for this client,
#       and the design-meta block (round 1, tags, today, templateVersion). Each
#       mockup and chip slot is marked data-scaffold="empty": the audit fails
#       until the agent fills it.
#   ui-options.sh next-round <id> [--keep A,C] [--slots N] [--force]
#       docs/ui-options/<id>-r<N+1>.html from the last round's page: round + 1,
#       no pick yet, the kept options (default: all) and N empty slots with the
#       next unused letters.
#   ui-options.sh upgrade <id>|<page.html>
#       re-splice the installed template's style and audit runtime into a page
#       from an older template; the mockups, chips and I18N dictionary stay.
#
# The resume command: claude --resume $CLAUDE_CODE_SESSION_ID (Claude Code),
# else codex resume $CODEX_THREAD_ID (Codex), else the sentence is left out
# (OpenCode gives its shell no session id). Needs: bash, awk, jq, git.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
TPL="$PLUGIN/templates/ui-options.html"
# shellcheck source=plugins/ui-design/scripts/src/meta.sh
source "$HERE/src/meta.sh"

usage() { sed -n '4,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
die() { echo "ui-options: $1" >&2; exit "${2:-1}"; }

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd -P)"
DIR="$ROOT/docs/ui-options"
LETTERS="ABCDEFGHIJKLMNOPQRSTUVWXYZ"

template_version() { sed -n 's/^const UI_OPTIONS_TEMPLATE_VERSION = \([0-9]*\);.*/\1/p' "$1" | head -1; }
html_escape() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'; }

# The awk helpers every command shares: a literal replace (no regex, no &).
AWK_LIB='function repl(s, a, b,   i, out) { out = ""; while ((i = index(s, a)) > 0) { out = out substr(s, 1, i - 1) b; s = substr(s, i + length(a)) } return out s }'

# slot <letter> <name> -- one option section from the template, its mockup
# and chip slots marked empty.
slot() {
    L="$1" NAME="$(html_escape "$2")" awk "$AWK_LIB"'
        /<!-- BEGIN OPTION/ { on = 1; print "<!-- BEGIN OPTION " ENVIRON["L"] " -->"; next }
        on && /<!-- END OPTION -->/ { print "<!-- END OPTION " ENVIRON["L"] " -->"; exit }
        on {
            line = $0
            if (index(line, "__ASPECT_KEYWORD__")) line = "    <label data-scaffold=\"empty\"><input type=\"checkbox\" value=\"aspect\">aspect</label>"
            line = repl(line, "__OPTION_SUMMARY__", "<div data-scaffold=\"empty\">Mockup of option " ENVIRON["L"] ": replace this with the real screen, at true scale</div>")
            line = repl(line, "__OPTION_ID__", ENVIRON["L"])
            print repl(line, "__OPTION_NAME__", ENVIRON["NAME"])
        }' "$TPL"
}

# tab <letter> <name> -- the option's tab button line from the template.
tab() {
    L="$1" NAME="$(html_escape "$2")" awk "$AWK_LIB"'
        /<!-- BEGIN TAB BUTTONS/ { on = 1; next }
        on { print repl(repl($0, "__OPTION_ID__", ENVIRON["L"]), "__OPTION_NAME__", ENVIRON["NAME"]); exit }' "$TPL"
}

resume_command() {
    if [[ -n "${CLAUDE_CODE_SESSION_ID:-}" ]]; then echo "claude --resume $CLAUDE_CODE_SESSION_ID"
    elif [[ -n "${CODEX_THREAD_ID:-}" ]]; then echo "codex resume $CODEX_THREAD_ID"
    fi
}

# latest <id> -- the page of that design's highest round in docs/ui-options/.
latest() {
    local f m best="" best_round=0 r
    for f in "$DIR/$1.html" "$DIR/$1"-r*.html; do
        [[ -f "$f" ]] || continue
        m="$(meta_of "$f")"
        [[ -n "$m" && "$(jq -r .designId <<<"$m")" == "$1" ]] || continue
        r="$(jq -r '.round // 1' <<<"$m")"
        if [[ "$r" =~ ^[0-9]+$ && "$r" -gt "$best_round" ]]; then best="$f"; best_round="$r"; fi
    done
    [[ -n "$best" ]] && echo "$best"
}

cmd_new() {
    local id="" title="" n=3 tags="" names="" out="" force=0 k letter name tabs="" slots="" resume meta
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --title) title="${2:-}"; shift ;;
            --options) n="${2:-}"; shift ;;
            --tags) tags="${2:-}"; shift ;;
            --names) names="${2:-}"; shift ;;
            --out) out="${2:-}"; shift ;;
            --force) force=1 ;;
            -*) die "unknown option $1" 2 ;;
            *) id="$1" ;;
        esac
        shift
    done
    [[ "$id" =~ ^[A-Za-z0-9._-]+$ ]] || die "new needs a design id (letters, digits, . _ -): ui-options.sh new <id> --title T" 2
    [[ -n "$title" ]] || die "new needs --title" 2
    [[ "$n" =~ ^[2-4]$ ]] || die "--options takes 2, 3 or 4 (2-4 genuinely different options)" 2
    [[ -n "$out" ]] || out="$DIR/$id.html"
    [[ -f "$out" && $force -eq 0 ]] && die "$out exists -- use next-round for a new round, or --force to overwrite"
    mkdir -p "$(dirname "$out")" || exit 1
    local -a nm=()
    IFS=, read -ra nm <<<"$names"
    for ((k = 0; k < n; k++)); do
        letter="${LETTERS:k:1}"; name="${nm[k]:-Option name}"
        tabs+="$(tab "$letter" "$name")"$'\n'
        slots+="$(slot "$letter" "$name")"$'\n'
    done
    resume="$(resume_command)"
    meta="$(jq -cn --arg id "$id" --arg t "$tags" --arg d "$(date +%F)" --argjson v "$(template_version "$TPL")" \
        '{designId: $id, round: 1, tags: [$t | split(",")[] | gsub("^\\s+|\\s+$"; "") | select(. != "")],
          createdDate: $d, finalizedOption: null, pickDate: null, templateVersion: $v}')"
    TABS="$tabs" SLOTS="$slots" ID="$id" TITLE="$(html_escape "$title")" RESUME="$(html_escape "$resume")" \
    META="<script type=\"application/json\" id=\"design-meta\">$meta</script>" awk "$AWK_LIB"'
        !started && /^<!--$/ { skip = 3; next }
        skip == 3 { if (/^-->$/) { skip = 0; started = 1; print "<!-- Options page written by ui-options.sh new from the ui-design template. Fill each data-scaffold=\"empty\" slot; the audit fails until every one is filled. -->" } next }
        /<!-- BEGIN TAB BUTTONS/ { print; printf "%s", ENVIRON["TABS"]; skip = 1; next }
        skip == 1 && /<!-- END TAB BUTTONS/ { skip = 0; print; next }
        /<!-- BEGIN OPTION/ { printf "%s", ENVIRON["SLOTS"]; skip = 2; next }
        skip == 2 && /<!-- END OPTION -->/ { skip = 0; next }
        skip { next }
        index($0, "__RESUME_COMMAND__") && ENVIRON["RESUME"] == "" { next }
        /<\/head>/ { print ENVIRON["META"] }
        { print repl(repl(repl($0, "__DESIGN_ID__", ENVIRON["ID"]), "__DESIGN_TITLE__", ENVIRON["TITLE"]), "__RESUME_COMMAND__", ENVIRON["RESUME"]) }
    ' "$TPL" >"$out" || exit 1
    echo "wrote ${out#"$ROOT"/}: $n options, template v$(template_version "$TPL") -- fill each data-scaffold=\"empty\" slot, then ask --draft and gate it"
}

cmd_next_round() {
    local id="" keep="" nslots=0 force=0 base m round present letter k kept_list="" new_tabs="" new_slots="" out added=0
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --keep) keep="${2:-}"; shift ;;
            --slots) nslots="${2:-}"; shift ;;
            --force) force=1 ;;
            -*) die "unknown option $1" 2 ;;
            *) id="$1" ;;
        esac
        shift
    done
    [[ -n "$id" ]] || die "next-round needs a design id" 2
    [[ "$nslots" =~ ^[0-9]+$ ]] || die "--slots takes a number" 2
    base="$(latest "$id")" || die "no page with a design-meta block for '$id' in ${DIR#"$ROOT"/}"
    m="$(meta_of "$base")"; round="$(jq -r '.round // 1' <<<"$m")"
    out="$DIR/$id-r$((round + 1)).html"
    [[ -f "$out" && $force -eq 0 ]] && die "${out#"$ROOT"/} exists -- use --force to overwrite"
    present="$(sed -n 's/.*<section class="option panel"[^>]*data-option="\([^"]*\)".*/\1/p' "$base" | tr '\n' ',')"
    if [[ -n "$keep" ]]; then kept_list=",${keep// /},"; else kept_list=",$present"; fi
    for ((k = 0; k < 26 && added < nslots; k++)); do
        letter="${LETTERS:k:1}"
        [[ ",$present" == *",$letter,"* ]] && continue
        new_tabs+="$(tab "$letter" "Option name")"$'\n'
        new_slots+="$(slot "$letter" "Option name")"$'\n'
        present+="$letter,"; added=$((added + 1))
    done
    KEEP="$kept_list" TABS="$new_tabs" SLOTS="$new_slots" awk '
        function count(s, pat,   c) { c = 0; while ((i = index(s, pat)) > 0) { c++; s = substr(s, i + length(pat)) } return c }
        depth > 0 { depth += count($0, "<section") - count($0, "</section>"); next }
        /<!-- (BEGIN|END) OPTION [A-Za-z0-9]+ -->/ {
            o = $0; sub(/.*OPTION /, "", o); sub(/ -->.*/, "", o)
            if (index(ENVIRON["KEEP"], "," o ",") == 0) next
        }
        /<section class="option panel"/ {
            o = $0; sub(/.*data-option="/, "", o); sub(/".*/, "", o)
            if (index(ENVIRON["KEEP"], "," o ",") == 0) { depth = count($0, "<section") - count($0, "</section>"); next }
        }
        /<button class="tab"[^>]*data-tab="/ && !/data-tab="review"/ {
            o = $0; sub(/.*data-tab="/, "", o); sub(/".*/, "", o)
            if (index(ENVIRON["KEEP"], "," o ",") == 0) next
        }
        /<button class="tab"[^>]*data-tab="review"/ { printf "%s", ENVIRON["TABS"] }
        /<section class="panel" data-tab="review"/ { printf "%s", ENVIRON["SLOTS"] }
        { print }
    ' "$base" >"$out" || exit 1
    m="$(jq -c --arg d "$(date +%F)" '.round = ((.round // 1) + 1) | .createdDate = $d | .finalizedOption = null | .pickDate = null' <<<"$m")"
    write_meta "$out" "$m" || die "could not rewrite the design-meta block in ${out#"$ROOT"/}"
    echo "wrote ${out#"$ROOT"/}: round $((round + 1)) from ${base#"$ROOT"/}, $added empty slot(s) -- edit it, then ask $id-r$((round + 1)) --draft and gate it"
}

cmd_upgrade() {
    local arg="${1:-}" page id m have want work
    [[ -n "$arg" ]] || die "upgrade needs a design id or a page file" 2
    if [[ -f "$arg" ]]; then page="$arg"; else page="$(latest "$arg")" || die "no page for '$arg' in ${DIR#"$ROOT"/}"; fi
    have="$(template_version "$page")"; have="${have:-1}"
    want="$(template_version "$TPL")"
    if [[ "$have" -ge "$want" ]]; then echo "$page is already on template v$have"; return 0; fi
    m="$(meta_of "$page")"
    id="$(jq -r '.designId // empty' <<<"$m" 2>/dev/null)"
    [[ -n "$id" ]] || id="$(sed -n 's/.*<title>UI options — \(.*\)<\/title>.*/\1/p' "$page" | head -1)"
    [[ -n "$id" ]] || die "cannot tell the design id of $page (no design-meta block, no title)"
    work="$(mktemp -d)"
    awk '/<!-- BEGIN UI-OPTIONS STYLE/ { on = 1 } on { print } /<!-- END UI-OPTIONS STYLE/ { exit }' "$TPL" >"$work/style"
    ID="$id" awk "$AWK_LIB"'/<!-- BEGIN UI-OPTIONS RUNTIME/ { on = 1 } on { print repl($0, "__DESIGN_ID__", ENVIRON["ID"]) } /<!-- END UI-OPTIONS RUNTIME/ { exit }' "$TPL" >"$work/runtime"
    # An older page holds its I18N dictionary inside the runtime: carry it over.
    if ! grep -q 'id="ui-options-i18n"' "$page"; then
        { echo '<script id="ui-options-i18n">'
          awk '/^const I18N = / { on = 1 } /^const LANGS = / { exit } on { print }' "$page"
          echo '</script>'; } >"$work/i18n"
        grep -q '^const I18N = ' "$work/i18n" || printf '<script id="ui-options-i18n">\nconst I18N = {};\n</script>\n' >"$work/i18n"
    else
        : >"$work/i18n"
    fi
    STYLE="$work/style" RUNTIME="$work/runtime" I18NF="$work/i18n" awk '
        function emit(f,   l) { while ((getline l < f) > 0) print l; close(f) }
        /<!-- BEGIN UI-OPTIONS STYLE/ { emit(ENVIRON["STYLE"]); skip = 1; styled = 1; next }
        skip == 1 { if (/<!-- END UI-OPTIONS STYLE/) skip = 0; next }
        !styled && /^<style>/ { emit(ENVIRON["STYLE"]); skip = 2; styled = 1; next }
        skip == 2 { if (/<\/style>/) skip = 0; next }
        /<!-- BEGIN UI-OPTIONS RUNTIME/ { emit(ENVIRON["I18NF"]); emit(ENVIRON["RUNTIME"]); skip = 3; next }
        skip == 3 { if (/<!-- END UI-OPTIONS RUNTIME/) skip = 0; next }
        /^<script>$/ { held = $0; next }
        held != "" {
            if ($0 ~ /^\/\/ theme toggle/) { emit(ENVIRON["I18NF"]); emit(ENVIRON["RUNTIME"]); held = ""; skip = 4; next }
            print held; held = ""
        }
        skip == 4 { if (/^<\/script>/) skip = 0; next }
        { print }
    ' "$page" >"$work/page" || { rm -rf "${work:?}"; exit 1; }
    if ! grep -q "const UI_OPTIONS_TEMPLATE_VERSION = $want;" "$work/page"; then
        rm -rf "${work:?}"
        die "could not find the audit runtime in $page -- nothing changed"
    fi
    cat "$work/page" >"$page"
    rm -rf "${work:?}"
    if [[ -n "$m" ]]; then write_meta "$page" "$(jq -c --argjson v "$want" '.templateVersion = $v' <<<"$m")"; fi
    echo "upgraded $page ($id) from template v$have to v$want -- gate it again"
}

verb="${1:-}"
[[ $# -gt 0 ]] && shift
case "$verb" in
    new) cmd_new "$@" ;;
    next-round) cmd_next_round "$@" ;;
    upgrade) cmd_upgrade "$@" ;;
    -h|--help) usage ;;
    *) usage >&2; exit 2 ;;
esac
