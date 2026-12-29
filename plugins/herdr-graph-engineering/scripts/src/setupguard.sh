#!/usr/bin/env bash
# src/setupguard.sh -- sourced by data-rules.sh; not run by itself.
# The pane of a guided set-up (setup.sh) belongs to the user, from its start to its end: they type secrets there. No
# agent types in it, reads it, closes or moves it, starts its program, or reads the file of its values. This is no
# data rule, but the hook of the data rules is the one that sees each tool call in every client.
# It reads the words of a call as they are written: a call that hides them on purpose is not caught.
# shellcheck disable=SC2016

# setup_guard TOOL-INPUT-JSON: prints why the call may not run; nothing when it may
setup_guard() {
    local d f line own="" both paths text open hit
    d="$(state_root)/setups"
    [ -d "$d" ] || return 0
    # the files of the values: one in each folder, and each values_file (setup.sh writes a definition as one line)
    for f in "$d"/*/definition.json; do
        [ -f "$f" ] || continue
        line=""
        IFS= read -r line <"$f" 2>/dev/null || :
        case "$line" in *'"values_file"'*) own="$own$(jq -r '.values_file // empty' "$f" 2>/dev/null)"$'\n' ;; esac
    done
    # cheap for all other calls: only a call that names these things, or a command or a search that can read all of a
    # folder, goes on
    [ -n "$own" ] || case "$1" in
        *herdr* | *hx.sh* | *setup.sh* | *values.json*) ;;
        *'"command"'* | *'"cmd"'* | *'"pattern"'*) case "$1" in *[*?]* | *rg* | *[Gg]rep* | *'ag '* | *find* | *rsync* | *tar* | *zip* | *cp*) ;; *) return 0 ;; esac ;;
        *) return 0 ;;
    esac
    # the folder of the call on the first line, then the places that it names ( no text that it only writes), then its command
    both="$(jq -r '(.tool_name // "" | tostring | ascii_downcase) as $n | (.cwd // "" | tostring | gsub("\n"; " ")) as $cwd | .tool_input
        | (if type == "object" then del(.content, .new_string, .old_string, .edits, .description, .prompt, .message) | (if $n == "grep" then del(.pattern) else . end) else . end) as $p
        | $cwd, (if $n == "grep" then "grep -r" else empty end), (if $p | type == "object" then $p.workdir // empty | "cd \(tostring)" else empty end),
          ([$p | .. | strings] | join("\n") | if $n == "glob" then gsub("[*][*]+"; "*") else . end | if $n | test("^(apply_)?patch$") then split("\n") | map(select(startswith("*** "))) | join("\n") else . end),
          "\u001e", (if $n == "grep" then "grep -r x \(.path // "." | tostring | @sh)" elif type == "object" then (if .workdir then "cd \(.workdir | tostring | @sh)\n" else "" end) as $w | .command // .cmd // "" | if type == "array" then map(tostring) | join(" ") else tostring end | if . == "" then . else $w + . end else "" end)' <<<"$1" 2>/dev/null)" || return 0
    paths="$(dr_strip_heredocs "${both%%$'\x1e'*}")"
    text="$(dr_strip_heredocs "${both#*$'\x1e'}")"
    text="${text#$'\n'}"
    if setup_values_named "$d" "$own" "$paths" || { setup_searches "$text" && search_above "$d"$'\n'"$own" "${both%%$'\n'*}" "$(setup_folders "$d" "$text")"; }; then
        echo "that is the file or the folder of the values that the user gave in a guided set-up, and no agent reads it. The state of the steps: setup.sh result --id ID (or run.json, result.json and definition.json of the set-up, by their whole names). A program that needs a value reads the file itself. A search, a copy or an archive from a folder above it reads it too: name the folder of your work."
        return 0
    fi
    [ -n "${text//[[:space:]]/}" ] || return 0
    # a line that goes on after a backslash is one line
    line=$'\\\n'
    text="${text//"$line"/ }"
    open="$(for f in "$d"/*/run.json; do [ ! -f "$f" ] || jq -r 'select(.state | IN("opening", "running")) | (.pane, .terminal_id, .tab_id | select(. != "" and . != null)), (.pane | select(. != null and contains(":")) | split(":")[0])' "$f" 2>/dev/null; done)"
    # one part of the call a line (split at |, ;, & and brackets), with no quotes and backslashes; then the same with
    # one word for each variable and each call in brackets, so that the words after it stay in their part
    hit="$( { printf '%s\n' "$text"; printf '%s\n' "$text" | sed -e 's/\${[^}]*}/$v/g' -e 's/\$([^()]*)/$v/g' -e 's/`[^`]*`/$v/g'; } | tr -d "\"'\\\\" | tr '|;&()`{}' '[\n*]' | awk -v open="$open" '
        BEGIN {
            n = split(open, o, "\n"); for (i = 1; i <= n; i++) if (o[i] != "") { mine[o[i]] = 1; any = 1 }
            # the options with a value that names no target
            n = split("source lines format match regex timeout until kind cols rows right-click direction ratio split label tab-label tab workspace file agent", o, " ")
            for (i = 1; i <= n; i++) other["--" o[i]] = 1
        }
        # look(I, S): the call of the word I, whose own words start at S. Every word that is the pane counts; in a call
        # with a free text only the words up to its target
        function look(i, s,    j, w, p, target, inline, text, many, np) {
            text = $(i + 1) ~ /^(send|send-text|send-keys|run|prompt)$/
            for (j = s; j <= NF; j++) {
                w = $j; p = j > s ? $(j - 1) : ""; inline = 0
                if ($(i + 1) == "start" && w == "--") return ""
                if (w ~ /^-/) {
                    if (w !~ /^--[a-z-]+=/) continue
                    p = w; sub(/=.*/, "", p); sub(/^[^=]*=/, "", w); inline = 1
                }
                if (w in mine) return "pane"
                target = p ~ /^--(pane|target|to|source-pane|target-pane)$/ || ($i == "worktree" && p == "--workspace")
                # a value with spaces is more than one word here
                if (p ~ /^--(match|regex|label|tab-label)$/) many = 1
                if (!target && (inline || p in other)) continue
                if (!target) np++
                if (w ~ /^\$/ && (target || np == 1 || many)) return "variable"
                if (text && np) return ""
            }
            return ""
        }
        {
            for (i = 1; i < NF; i++) if ($i ~ /(^|\/)setup\.sh$/ && (i == 1 || $(i - 1) ~ /^(bash|sh|exec|env|command)$/ || $(i - 1) ~ /=/) && $(i + 1) ~ /^(run|open-url)$/) { print "program"; exit }
            if (!any) next
            for (i = 1; i < NF; i++) {
                s = i + 2
                if ($i ~ /^(pane|agent|terminal)$/) {
                    if ($(i + 1) !~ /^(read|wait-output|wait|send|send-keys|send-text|run|close|move|swap|input|rename|release-agent|prompt|start|attach|session|explain)$/) continue
                    # terminal session observe|control ID
                    if ($i == "terminal" && $(i + 1) == "session") s++
                } else if (!($i ~ /^(tab|workspace)$/ && $(i + 1) == "close") && !($i == "worktree" && $(i + 1) == "remove")) continue
                r = look(i, s)
                if (r != "") { print r; exit }
            }
        }')"
    case "$hit" in
        program) echo "setup.sh run and open-url are for the pane of the user, never for an agent. To try a definition: setup.sh trial --file DEFINITION." ;;
        pane) echo "the user is in a guided set-up in that pane, and types secrets there. No agent types in it or reads it. Its end comes as an event; then setup.sh result --id ID. To close it, on the user's word: setup.sh close --id ID --yes." ;;
        variable) echo "a guided set-up of the user is open (setup.sh list), and the target of this Herdr call is a variable. Write the name of the pane, the tab, the workspace or the agent in the call." ;;
    esac
}

# setup_folders SETUPS TEXT: TEXT with each way to write the folder of the state and the home folder written out
setup_folders() {
    local t="$2" x state="${1%/herdr-graph/setups}"
    for x in '${XDG_STATE_HOME:-$HOME/.local/state}' '${XDG_STATE_HOME:-~/.local/state}' '${XDG_STATE_HOME}' '$XDG_STATE_HOME'; do t="${t//"$x"/$state}"; done
    for x in '${HOME}' '$HOME'; do t="${t//"$x"/$HOME}"; done
    printf '%s\n' "$t"
}
# setup_searches TEXT: TEXT can have a program that reads all of a folder
setup_searches() { case "$1" in *rg* | *grep* | *'ag '* | *find* | *rsync* | *tar* | *zip* | *cp*) ;; *) return 1 ;; esac; }

# setup_values_named SETUPS OWN TEXT: 0 when TEXT names a file of values: by its name, by a glob, by its folder in
# SETUPS, or by a search through the folder of the state (from
# above it: src/searchabove.sh). TEXT: the folder of the call, then its words. OWN: the other
# places of values, one a line. Only run.json,
# result.json and definition.json of a set-up, by their whole names, are free
setup_values_named() {
    setup_folders "$1" "$3" | tr -d "\"'\\\\" | SETUPS="$1" OWN="$2" HOMEDIR="$HOME" awk '
        function clean(p) {
            gsub(/\/\/+/, "/", p)
            while (p ~ /\/\.(\/|$)/) sub(/\/\.(\/|$)/, "/", p)
            while (p ~ /\/[^\/]+\/\.\.(\/|$)/) sub(/\/[^\/]+\/\.\.(\/|$)/, "/", p)
            if (length(p) > 1) sub(/\/$/, "", p)
            return p
        }
        # the glob P as an expression; * and ? stop at a /, ** does not
        function glob(p,    i, c, r) {
            gsub(/\[[^]]*\]/, "?", p); gsub(/\*\*+/, "\003", p)
            for (i = 1; i <= length(p); i++) {
                c = substr(p, i, 1)
                r = r (c == "\003" ? ".*" : c == "*" ? "[^/]*" : c == "?" ? "[^/]" : c == "^" ? "\\^" : c ~ /[A-Za-z0-9_\/ -]/ ? c : "[" c "]")
            }
            return "^" r "$"
        }
        function names(p, place) { return p == place || (p ~ /[*?[]/ && place ~ glob(p)) }
        # bad(P): the whole path P is a place of values, or P is searched through and holds one
        function bad(p,    i, rest) {
            p = clean(p)
            if (index(p "/", setups "/") == 1) {
                rest = substr(p, length(setups) + 1)
                return rest !~ /^\/[a-z0-9-]+\/(run|result|definition)\.json$/
            }
            for (i = 1; i <= n; i++) if (own[i] != "" && (names(p, own[i]) || (deep && names(p, folder[i])))) return 1
            # a glob above the set-ups: the depth of the file, the folder of one, all of them, or the state itself
            if (p ~ /[*?[]/ && (setups "/x/values.json" ~ glob(p) || (deep && (setups "/x" ~ glob(p) || setups ~ glob(p))))) return 1
            return deep && names(p, root)
        }
        BEGIN {
            setups = clean(ENVIRON["SETUPS"]); root = setups; sub(/\/[^\/]*$/, "", root)
            n = split(ENVIRON["OWN"], own, "\n")
            for (i = 1; i <= n; i++) if (own[i] != "") { own[i] = clean(own[i]); folder[i] = own[i]; sub(/\/[^\/]*$/, "", folder[i]) }
        }
        NR == 1 { base[++bases] = $0; next }
        { all[NR] = $0 }
        END {
            # deep: the call reads all of a folder
            for (k = 2; k <= NR; k++) {
                gsub(/[&;()<>`,=|]/, " ", all[k]); m = split(all[k], w, " ")
                for (i = 1; i <= m; i++) {
                    if (w[i] ~ /(^|\/)(rg|ag|tar|rsync|zip)$/ || (finds && w[i] ~ /^(-exec|-execdir|xargs)$/)) deep = 1
                    if (w[i] ~ /(^|\/)find$/) finds = 1
                    if (w[i] ~ /(^|\/)(e|f|z)?(grep|cp|scp)$/) reads = 1
                    if (reads && (w[i] ~ /^-[A-Za-z]*[rRa]/ || w[i] ~ /^--(recursive|archive|dereference-recursive)$/)) deep = 1
                    if (i > 1 && w[i - 1] ~ /^(cd|pushd|-C|--directory)$/) base[++bases] = w[i]
                }
                reads = 0
            }
            for (i = 1; i <= bases; i++) {
                sub(/^~\//, ENVIRON["HOMEDIR"] "/", base[i])
                if (base[i] !~ /^\// && i > 1) base[i] = base[i - 1] "/" base[i]
            }
            for (k = 2; k <= NR; k++) {
                # a place with a space in its name is no single word
                for (i = 1; i <= n; i++) if (own[i] ~ / / && index(all[k], own[i])) exit 1
                m = split(all[k], w, " ")
                for (i = 1; i <= m; i++) {
                    p = w[i]; if (p !~ /(^|\/)\.+$/) sub(/[.:]+$/, "", p)
                    if (p == "") continue
                    sub(/^~\//, ENVIRON["HOMEDIR"] "/", p)
                    if (p ~ /^\//) { if (bad(p)) exit 1; continue }
                    # another variable before the folder
                    if (p ~ /^\$.*\/herdr-graph\/setups(\/|$)/ && p !~ /\/herdr-graph\/setups\/[a-z0-9-]+\/(run|result|definition)\.json$/) exit 1
                    if (p !~ /^-/) for (j = 1; j <= bases; j++) if (bad(base[j] "/" p)) exit 1
                }
            }
            # a search with no folder of its own goes through the folder of the call
            if (deep) for (j = 1; j <= bases; j++) if (bad(base[j])) exit 1
            exit 0
        }
    '
    [ $? -eq 1 ]
}
