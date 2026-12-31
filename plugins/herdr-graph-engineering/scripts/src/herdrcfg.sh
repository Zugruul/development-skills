#!/usr/bin/env bash
# src/herdrcfg.sh -- sourced by agents-sidebar-layout.sh and spaces-default.sh, after common.sh and lists.sh; not run
# by itself. The one place where the plugin writes Herdr's configuration, on the user's command: the rows of one table
# of the sidebar. Each other byte stays. A backup goes to the state folder first; when Herdr refuses the new file, the
# old one comes back. Needs jq and yq. bash 3.2.
# The variables are read by the scripts that source this file.
# shellcheck disable=SC2034

to_json() { if grep -q '[^[:space:]]' "$1" 2>/dev/null; then yq -p=toml -o=json '. // {}' "$1" 2>/dev/null; else echo '{}'; fi; }
# herdrcfg_load: CFG, the file, and JS, the file as JSON. Ends the script when it is no TOML
CFG="" JS='{}'
herdrcfg_load() {
    lists_config
    CFG="$LISTS_CFG" JS='{}'
    if [ -e "$CFG" ] && { [ ! -r "$CFG" ] || ! JS="$(to_json "$CFG")" || ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$JS"; }; then
        printf 'DOES NOT PARSE: %s is not readable as TOML. Nothing changed. Correct it first (herdr config check).\n' "$CFG"
        exit 1
    fi
}

MARK="# added by agents-sidebar-layout"
MARK_FILE="$MARK, with this file"

# EDIT_AWK: the file to the file with other rows. It walks the statements of the TOML text, so a string or a
# comment that looks like a table is none. want: the table. rows "": they go away, and with them a table that has
# nothing else in it, when agents-sidebar-layout.sh added it (its mark) or with bare=1. purge=1: rows_by_agent goes too.
# Exit 3: a form that it does not change (the table twice, or written as an inline table or with dotted keys)
# shellcheck disable=SC2016
EDIT_AWK='
    function ch(p) { return substr(t, p, 1) }
    # the first place after the string that starts at p
    function str(p,   q, q3) {
        q = ch(p); q3 = q q q
        if (substr(t, p, 3) == q3) {
            p += 3
            while (p <= n && substr(t, p, 3) != q3) p += (q == "\"" && ch(p) == "\\") ? 2 : 1
            p += 3
            while (ch(p) == q) p++
            return p
        }
        p++
        while (p <= n && ch(p) != q && ch(p) != "\n") p += (q == "\"" && ch(p) == "\\") ? 2 : 1
        return p + 1
    }
    function eol(p) { while (p <= n && ch(p) != "\n") p++; return (p <= n) ? p + 1 : p }
    function plain(k) { gsub(/[ \t"\047]/, "", k); return k }
    function chop() { sub(/\r?\n$/, "", out) }
    # the text up to s stays, the text from s to e becomes r
    function edit(s, e, r) { out = out substr(t, done, s - done) r; done = e }
    function drop(k) { edit(S[k], E[k], ""); if (E[k] > n && ch(n) != "\n") chop() }
    { t = $0 }
    END {
        n = length(t) - 1; t = substr(t, 1, n) # without the sentinel
        nl = (t ~ /\r\n/) ? "\r\n" : "\n"
        p = 1; c = 0; table = ""; head = 0; at = 0; ours = 0; tail = 0
        while (p <= n) {
            if (ch(p) ~ /[ \t\r\n]/) { p++; continue }
            if (ch(p) == "#") { p = eol(p); continue }
            c++; S[c] = p; q = p
            if (ch(p) == "[") {
                while (p <= n && ch(p) != "]" && ch(p) != "\n") { if (ch(p) ~ /["\047]/) p = str(p); else p++ }
                H[c] = 1; table = plain(substr(t, q + 1, p - q - 1)); K[c] = table; E[c] = eol(p)
                if (table == want) { if (head) exit 3; head = c }
                p = E[c]; continue
            }
            while (p <= n && ch(p) != "=" && ch(p) != "\n") { if (ch(p) ~ /["\047]/) p = str(p); else p++ }
            k = plain(substr(t, q, p - q)); T[c] = table; K[c] = k; full = (table == "" ? "" : table ".") k
            if (full == "ui" || full == "ui.sidebar" || (index(table, want) != 1 && index(full ".", want ".") == 1)) exit 3
            p++; while (ch(p) ~ /[ \t]/) p++
            VS[c] = p; VE[c] = p; d = 0
            while (p <= n) {
                x = ch(p)
                if (x ~ /["\047]/) { p = str(p); VE[c] = p; continue }
                if (x == "#") { if (d == 0) break; p = eol(p); continue }
                if (x == "\n" && d <= 0) break
                if (x == "[" || x == "{") d++
                if (x == "]" || x == "}") d--
                p++
                if (x !~ /[ \t\r\n]/) VE[c] = p
            }
            E[c] = eol(p); p = E[c]
            if (table == want && k == "rows") { if (at) exit 3; at = c }
        }
        # a table that this file added, with nothing in it but the rows, goes away with them
        if (rows == "" && head && (bare || index(substr(t, S[head], E[head] - S[head]), mark))) {
            last = head; if (at == head + 1) last = at
            stop = (last < c) ? S[last + 1] : n + 1
            rest = at ? substr(t, E[head], S[at] - E[head]) substr(t, E[at], stop - E[at]) : substr(t, E[head], stop - E[head])
            # the last line of the old text for the spaces list goes with its table
            if (bare && (last == c || H[last + 1]) && index(substr(t, E[last]), endmark) == 1) { tail = 1; sub(/^[^\n]*\n?/, "", rest) }
            ours = (last == c || H[last + 1]) && rest !~ /[^ \t\r\n]/
        }
        out = ""; done = 1
        for (k = 1; k <= c; k++) {
            if (k == head) {
                if (ours) { edit(S[k], E[k], ""); if (!bare || out ~ /\n\r?\n$/) chop() }
                else if (rows != "" && !at) edit(E[k], E[k], ch(E[k] - 1) == "\n" ? "rows = " rows nl : nl "rows = " rows)
            } else if (k == at) { if (rows == "") drop(k); else edit(VS[k], VE[k], rows) }
            else if (purge && index((H[k] ? K[k] : T[k] "." K[k]) ".", want ".rows_by_agent.") == 1) drop(k)
            if (ours && tail && k == last) edit(E[k], eol(E[k]), "")
        }
        out = out substr(t, done)
        if (rows != "" && !head) out = out (n ? nl : "") "[" want "] " newmark nl "rows = " rows nl
        printf "%s", out
    }'

# back: the file as it was
back() {
    if [ "$had" = 0 ]; then rm -f "$FILE"; return; fi
    [ ! -e "$FILE" ] || cp -p "$FILE" "$TMP"
    cat "$B" >"$TMP" && mv -f "$TMP" "$FILE"
}
# reload: RELOAD is applied, down (no server) or refused; WHY is what Herdr said
reload() {
    local out
    RELOAD=down WHY=""
    herdr_bin || return 0
    if ! out="$(hx server reload-config 2>&1)"; then
        case "$out" in *server_not_running*) return 0 ;; esac
        RELOAD=refused WHY="$(jq -r '.error.message // empty' 2>/dev/null <<<"$out")"
        WHY="${WHY:-$out}"
        return 0
    fi
    WHY="$(jq -r '.result.diagnostics // [] | join("; ")' 2>/dev/null <<<"$out")"
    # partial: Herdr skipped a part of the file, or only warns. The part of the sidebar is "ui"
    case "$(jq -r '.result.status // "applied"' 2>/dev/null <<<"$out"):$WHY" in
        failed:* | partial:*"ui config"* | partial:*sidebar*) RELOAD=refused ;;
        *) RELOAD=applied ;;
    esac
}

not_changed() { rm -f "$B"; printf 'NOT CHANGED: %s\n' "$1"; exit 1; }

# herdrcfg_rows TABLE FOLDER ROWS PURGE BARE: writes ROWS ("": none) as the rows of [ui.sidebar.TABLE] and loads the
# file. The backup B is in FOLDER of the state folder; had: 1 when there was a file. Ends the script when nothing changed
herdrcfg_rows() {
    local table="$1" dir l i=0 new newmark
    rows="$3" purge="$4"
    dir="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-graph/$2"
    # the file itself: a symlink stays one
    FILE="$CFG"
    while [ -L "$FILE" ] && [ "$i" -lt 20 ]; do
        l="$(readlink "$FILE")" i=$((i + 1))
        case "$l" in /*) FILE="$l" ;; *) FILE="$(dirname "$FILE")/$l" ;; esac
    done
    had=0; [ ! -e "$FILE" ] || had=1
    mkdir -p "$(dirname "$FILE")" "$dir" || exit 1
    B="$(umask 077 && mktemp "$dir/config-$(date +%Y%m%d-%H%M%S)-XXXXXX")" && mv "$B" "$B.toml" && B="$B.toml" || exit 1
    TMP="$(mktemp "$(dirname "$FILE")/.agents-sidebar-layout.XXXXXX")" || { rm -f "$B"; exit 1; }
    trap 'rm -f "$TMP"' EXIT
    [ "$had" = 0 ] || { cat "$FILE" >"$B" && cp -p "$FILE" "$TMP"; } || not_changed "no backup of $FILE could be made."
    newmark="$MARK"; [ "$had" = 1 ] || newmark="$MARK_FILE"
    { cat "$B"; printf x; } | LC_ALL=C awk -v RS='\001' -v rows="$rows" -v want="ui.sidebar.$table" -v bare="$5" -v endmark="# end of the text of herdr-graph-engineering" -v purge="$purge" -v mark="$MARK" -v newmark="$newmark" "$EDIT_AWK" >"$TMP" ||
        not_changed "$CFG writes the table ui.sidebar.$table twice, or as an inline table or with dotted keys. Make it one [ui.sidebar.$table] table first."
    # the new text parses, and it differs from the old one only in the rows
    # shellcheck disable=SC2016  # a jq program
    { new="$(to_json "$TMP")" && jq -en --argjson o "$JS" --argjson n "$new" --argjson r "${rows:-null}" --argjson p "$purge" --arg t "$table" '
        def tidy: if .ui.sidebar[$t] == {} then del(.ui.sidebar[$t]) else . end | if .ui.sidebar == {} then del(.ui.sidebar) else . end | if .ui == {} then del(.ui) else . end;
        ($o | if $r != null then .ui.sidebar[$t].rows = $r elif .ui.sidebar[$t].rows? then del(.ui.sidebar[$t].rows) else . end
            | if $p == 1 and .ui.sidebar[$t].rows_by_agent? then del(.ui.sidebar[$t].rows_by_agent) else . end | tidy) == ($n | tidy)' >/dev/null 2>&1; } ||
        not_changed "the rows could not be written into $CFG without another change. Write them by hand: rows = ${rows:-(none)}"
    if [ "$had" = 1 ]; then cmp -s "$FILE" "$B"; else [ ! -e "$FILE" ]; fi || not_changed "$CFG changed meanwhile. Run it again."
    if [ ! -s "$TMP" ] && grep -qF "$MARK_FILE" "$B"; then rm -f "$FILE"; else mv -f "$TMP" "$FILE"; fi || not_changed "$FILE cannot be written."
    reload
    if [ "$RELOAD" = refused ]; then
        said="$WHY"
        back || { printf 'NOT RESTORED: Herdr refused the new file (%s), and the old one could not be put back. It is in %s\n' "$said" "$B"; exit 1; }
        reload
        if [ "$RELOAD" = applied ]; then after="and loaded"; else after="but Herdr did not load it: ${WHY:-it is not running}"; fi
        printf 'REFUSED: Herdr did not take the new rows: %s\nThe old file is back, %s\n' "$said" "$after"
        exit 1
    fi
}
