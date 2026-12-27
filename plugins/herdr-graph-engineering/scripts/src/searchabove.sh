#!/usr/bin/env bash
# src/searchabove.sh -- sourced by data-rules.sh, for src/setupguard.sh; not run by itself.
# A command that reads all of a folder reads the values of a guided set-up too, when that folder is above them. This
# file finds such a search, copy or archive. It reads the command as a shell does, as far as this needs: quotes, pipes,
# brackets, cd. So a pattern, a destination or a text is no folder that is searched.
# shellcheck disable=SC2016

# search_above PLACES FOLDER COMMAND: 0 when COMMAND, called in FOLDER, reads all of a folder that is above one of
# PLACES (whole paths, one a line)
search_above() {
    printf '%s\n' "$3" | PLACES="$1" FOLDER="$2" HOMEDIR="$HOME" awk '
        function clean(p) {
            gsub(/\/\/+/, "/", p)
            while (p ~ /\/\.(\/|$)/) sub(/\/\.(\/|$)/, "/", p)
            while (p ~ /\/[^\/]+\/\.\.(\/|$)/) sub(/\/[^\/]+\/\.\.(\/|$)/, "/", p)
            if (length(p) > 1) sub(/\/$/, "", p)
            return p
        }
        # S and Q stand for a space and for another sign of the shell in quotes
        function whole(p, from) {
            if (p == "~" || p ~ /^~\//) p = home substr(p, 2)
            return clean(p ~ /^\// ? p : from "/" p)
        }
        function glob(p,    i, c, r) {
            gsub(/\[[^]]*\]/, "?", p); gsub(/\*\*+/, "\003", p)
            for (i = 1; i <= length(p); i++) {
                c = substr(p, i, 1)
                r = r (c == "\003" ? ".*" : c == "*" ? "[^/]*" : c == "?" ? "[^/]" : c == "^" ? "\\^" : c ~ /[A-Za-z0-9_\/ -]/ || c == S || c == Q ? c : "[" c "]")
            }
            return "^" r "$"
        }
        function above(p, from,    a) {
            p = whole(p, from)
            if (p in over) return 1
            if (p ~ /[*?[]/) { p = glob(p); for (a in over) if (a ~ p) return 1 }
            return 0
        }
        # part(T, D): one simple command, in the folder dir[D]. SEP is the sign before it
        function part(t, d,    n, w, i, v, c, k, arg, na, deep, valued, inner, piped, from, first, x, list) {
            if (over_found) return
            gsub(/[0-9&]*>+[&|]? *[^ ]*/, " ", t); gsub(/<+ *[^ ]*/, " ", t)
            n = split(t, w, " "); x = 0; piped = (sep == "|")
            if (!piped) listed = 0
            for (i = 1; i <= n; i++) {
                c = w[i]; sub(/.*\//, "", c)
                if (c == "xargs") { x = 1; if (listed) over_found = 1 }
                if (c ~ /^(sudo|env|command|exec|nice|ionice|timeout|time|nohup|xargs|rtk|bypass|proxy|do|then|else|if|while|until|!|\{)$/ || c ~ /^-/ || c ~ /^[0-9.]+[smh]?$/ || w[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) continue
                break
            }
            if (i > n) return
            v = c; first = i + 1
            if (v ~ /^(ba|z|da|k)?sh$/ || v == "eval") {
                inner = ""
                for (i = first; i <= n; i++) if (v == "eval" || w[i - 1] ~ /^-[a-z]*c$/) inner = inner " " w[i]
                gsub(S, " ", inner); gsub(Q, ";", inner)
                if (inner != "") read_all(inner, d + 1, dir[d])
                return
            }
            if (v == "cd" || v == "pushd") {
                for (i = first; i <= n && w[i] ~ /^-./; i++);
                if (i > n) dir[d] = home; else if (w[i] != "-") dir[d] = whole(w[i], dir[d])
                return
            }
            if (v !~ /^(rg|ag|ugrep|[efz]?grep|cp|scp|rsync|tar|zip|find|fd)$/) return
            from = dir[d]; na = 0; deep = (v ~ /^(rg|ag|rsync)$/); k = 0; list = 0; valued = ""
            if (v ~ /^(rg|ag|ugrep|[efz]?grep)$/) valued = "^(-[A-Za-z]*[ABCmefgtTjMrEdD]|--(glob|iglob|type|type-not|max-count|threads|max-depth|after-context|before-context|context|regexp|file|max-columns|replace|encoding|sort|sortr|color|colors|engine|ignore-file|include|exclude|exclude-dir))$"
            if (v ~ /grep$/) valued = "^(-[A-Za-z]*[ABCmefdD]|--(max-count|after-context|before-context|context|regexp|file|include|exclude|exclude-dir))$"
            if (v == "rsync") valued = "^(-e|-f|--(rsh|exclude|include|filter|exclude-from|include-from|files-from))$"
            for (i = first; i <= n; i++) {
                if (v == "find" && w[i] ~ /^(-|!|\\?\()/) {
                    if (w[i] ~ /^-(L|H|P)$/) continue
                    for (; i <= n; i++) if (w[i] ~ /^-(exec|execdir|ok|okdir)$/) deep = 1
                    break
                }
                if (w[i] ~ /^-./) {
                    if (v !~ /^(rsync|tar)$/ && (w[i] ~ /^-[A-Za-z]*[rR]/ || w[i] ~ /^--(recursive|dereference-recursive)$/)) deep = 1
                    if (v ~ /^s?cp$/ && (w[i] ~ /^-[A-Za-z]*a/ || w[i] == "--archive")) deep = 1
                    if (v ~ /^(rg|ag|ugrep|[efz]?grep)$/ && (w[i] ~ /^-[A-Za-z]*[ef]$/ || w[i] ~ /^--(regexp|file)(=|$)/)) k = 1
                    if (v ~ /^(rg|ag)$/ && w[i] ~ /^--(files|type-list|version|help)$/) list = 1
                    if (v == "tar" && (w[i] ~ /^--(create|append|update)$/ || (w[i] ~ /^-[A-Za-z]*[cru]/ && w[i] !~ /^--|[xt]/))) deep = 1
                    if (v == "tar" && w[i] ~ /^(-C|--directory)$/) { from = whole(w[++i], from); continue }
                    if (v ~ /^s?cp$/ && w[i] == "-t") { i++; k = 1; continue }
                    if (v == "cp" && w[i] ~ /^--target-directory=/) k = 1
                    if (valued != "" && w[i] ~ valued) i++
                    continue
                }
                if (v == "tar" && i == first && w[i] ~ /^[A-Za-z]+$/) { if (w[i] ~ /[cru]/ && w[i] !~ /[xt]/) deep = 1; continue }
                arg[++na] = whole(w[i], from)
            }
            i = 1
            if (v ~ /^(rg|ag|ugrep|[efz]?grep)$/) {
                if (!k && !list) { if (!na) return; i = 2 }
                # with a pipe before it, rg reads the pipe
                if (na < i && !x && !(piped && v ~ /^(rg|ag)$/)) arg[na = i] = from
            } else if (v ~ /^(find|fd)$/) {
                if (v == "fd") return
                if (!na) arg[na = 1] = from
            } else if (v ~ /^(s?cp|rsync)$/) { if (!k) na-- }
            else if (v == "zip") i = 2
            for (; i <= na; i++) if (above(arg[i], from)) { if (deep && !list) over_found = 1; else if (v == "find" || list) listed = 1 }
        }
        # read_all(T, D, FROM): the simple commands of T; the text in brackets is a part of its own
        function read_all(t, d, from,    i, c, q, buf, low, l, was) {
            low = d; dir[d] = from; buf[d] = ""; q[d] = ""; l = length(t); sep = ""
            for (i = 1; i <= l && !over_found; i++) {
                c = substr(t, i, 1)
                if (c == "\t") c = " "
                if (q[d] == "\047") { if (c == "\047") q[d] = ""; else buf[d] = buf[d] (c == " " ? S : c ~ /[|;&()<>`\n]/ ? Q : c); continue }
                if (c == "\\") { c = substr(t, ++i, 1); if (c != "\n") buf[d] = buf[d] (c == " " ? S : c ~ /[|;&()<>`]/ ? Q : c); continue }
                if ((c == "(" && (q[d] == "" || substr(t, i - 1, 1) == "$")) || (c == "`" && open[d] != "`")) {
                    was[d] = sep; d++; dir[d] = dir[d - 1]; buf[d] = ""; q[d] = ""; open[d] = c; sep = ""; continue
                }
                if (d > low && q[d] == "" && ((c == ")" && open[d] == "(") || (c == "`" && open[d] == "`"))) {
                    part(buf[d], d); open[d] = ""; d--; sep = was[d]; buf[d] = buf[d] Q; continue
                }
                if (q[d] == "\"") { if (c == "\"") q[d] = ""; else buf[d] = buf[d] (c == " " ? S : c ~ /[|;&()<>\n]/ ? Q : c); continue }
                if (c == "\047" || c == "\"") { q[d] = c; continue }
                if (c == "#" && (buf[d] == "" || buf[d] ~ / $/)) { while (i < l && substr(t, i + 1, 1) != "\n") i++; continue }
                if (c == "&" && (substr(t, i - 1, 1) == ">" || substr(t, i + 1, 1) == ">")) { buf[d] = buf[d] c; continue }
                if (c == "|" && substr(t, i - 1, 1) == ">") continue
                if (c ~ /[|;&\n]/) {
                    part(buf[d], d); buf[d] = ""; sep = c
                    if (substr(t, i + 1, 1) == c) { sep = c c; i++ } else if (c == "|" && substr(t, i + 1, 1) == "&") i++
                    continue
                }
                buf[d] = buf[d] c
            }
            for (i = d; i >= low; i--) { if (q[i] != "") uneven = 1; part(buf[i], i) }
        }
        { text = text $0 "\n"; row[NR] = $0 }
        END {
            S = "\001"; Q = "\002"; home = ENVIRON["HOMEDIR"]; gsub(/ /, S, home)
            n = split(ENVIRON["PLACES"], place, "\n")
            for (i = 1; i <= n; i++) {
                p = place[i]; if (p !~ /^\//) continue
                gsub(/ /, S, p); p = clean(p)
                while (sub(/\/[^\/]*$/, "", p) && p != "") over[p] = 1
                over["/"] = 1
            }
            start = ENVIRON["FOLDER"]; gsub(/ /, S, start)
            read_all(text, 1, start)
            # a quote with no end: each line for itself
            if (uneven) for (r = 1; r <= NR; r++) read_all(row[r], 1, r == 1 ? start : dir[1])
            exit over_found ? 1 : 0
        }
    '
    [ $? -eq 1 ]
}
