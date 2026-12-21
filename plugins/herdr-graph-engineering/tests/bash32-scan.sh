#!/usr/bin/env bash
# bash32-scan.sh -- finds shell text that bash 3.2 (the macOS /bin/bash) reads wrongly although
# `bash -n` passes: bash 3.2 finds the end of a $( ... ), <( ... ) or >( ... ) by matching
# parentheses before it parses the inside, so
#   1. an unparenthesized case pattern inside one ("case $x in a) ...") closes the substitution
#      at its ")": the rest is a syntax error at run time ("command substitution: syntax error
#      near unexpected token newline") and the variables the cut-off text sets stay unbound.
#      Written "case $x in (a) ...", the same text works on every bash.
#   2. a here-document inside one whose body holds a parenthesis or a quote is cut the same way.
#   3. a comment inside one with an open quote (an apostrophe: "it's") or an open parenthesis: bash 3.2
#      reads the comment as text, so the quote or the parenthesis stays open to the end of the file.
#
#   bash32-scan.sh FILE ...
#       Prints "FILE:LINE: <what>" for each finding; exits 1 when there is one, 0 when none.
#
# A small scanner in awk: quotes, $'...', comments, ${...}, $((...)), here-documents, case.
set -uo pipefail
[ $# -gt 0 ] || { echo "usage: bash32-scan.sh FILE ..." >&2; exit 2; }
awk '
function push(t) { st[++sp] = t; cnt[sp] = 0 }
function pop() { if (sp > 1) sp-- }
function insub(   k) { for (k = sp; k >= 1; k--) if (st[k] == "S") return 1; return 0 }
function flag(what) { print FILENAME ":" FNR ": " what; bad = 1 }
# opened TEXT: TEXT holds an odd number of one quote character, or parentheses that do not pair
function opened(t,   k) {
    if (gsub(/\047/, "", t) % 2 || gsub(/"/, "", t) % 2 || gsub(/`/, "", t) % 2) return 1
    while (gsub(/\([^()]*\)/, "", t)) k++
    return t ~ /[()]/
}
function wordch(ch) { return ch ~ /[A-Za-z0-9_]/ }
function cmdpos(j,   p) { if (j == 1) return 1; p = substr(line, j - 1, 1); return p ~ /[ \t;&|({]/ }
FNR == 1 { sp = 0; push("T"); hd = 0; nh = 0 }
{
    line = $0
    if (hd) {   # inside a here-document body
        t = line; if (hdtab[1]) sub(/^\t+/, "", t)
        if (t == hdw[1]) {
            for (k = 1; k < nh; k++) { hdw[k] = hdw[k + 1]; hdtab[k] = hdtab[k + 1]; hdsub[k] = hdsub[k + 1] }
            nh--; hd = nh > 0
        } else if (hdsub[1] && line ~ /[()\047"]/) flag("here-document line with a parenthesis or quote inside a command substitution")
        next
    }
    n = length(line); i = 1
    while (i <= n) {
        c = substr(line, i, 1); c2 = substr(line, i, 2); c3 = substr(line, i, 3); top = st[sp]
        if (top == "Q") { if (c == "\047") pop(); i++; continue }
        if (top == "E") { if (c == "\\") { i += 2; continue } if (c == "\047") pop(); i++; continue }
        if (top == "BQ") { if (c == "\\") { i += 2; continue } if (c == "`") pop(); i++; continue }
        if (top == "D") {
            if (c == "\\") { i += 2; continue }
            if (c == "\"") { pop(); i++; continue }
            if (c == "`") { push("BQ"); i++; continue }
            if (c3 == "$((") { push("A"); i += 3; continue }
            if (c2 == "$(") { push("S"); i += 2; continue }
            if (c2 == "${") { push("B"); i += 2; continue }
            i++; continue
        }
        if (top == "B") {
            if (c == "\\") { i += 2; continue }
            if (c == "\"") { push("D"); i++; continue }
            if (c == "\047") { push("Q"); i++; continue }
            if (c3 == "$((") { push("A"); i += 3; continue }
            if (c2 == "$(") { push("S"); i += 2; continue }
            if (c2 == "${") { push("B"); i += 2; continue }
            if (c == "}") { pop(); i++; continue }
            i++; continue
        }
        if (top == "A") {
            if (c3 == "$((") { push("A"); i += 3; continue }
            if (c2 == "$(") { push("S"); i += 2; continue }
            if (c2 == "${") { push("B"); i += 2; continue }
            if (c == "\"") { push("D"); i++; continue }
            if (c == "(") { cnt[sp]++; i++; continue }
            if (c == ")") { if (cnt[sp] > 0) { cnt[sp]--; i++ } else { pop(); i += 2 } continue }
            i++; continue
        }
        # code: T (top), S (substitution), P (subshell), C (case head), K (pattern position), KP (pattern), KB (case body)
        if (c == " " || c == "\t") { i++; continue }
        if (c == "\\") { i += 2; continue }
        if (c2 == "$\047") { push("E"); i += 2; continue }
        if (c == "\047") { push("Q"); i++; continue }
        if (c == "\"") { push("D"); i++; continue }
        if (c == "`") { push("BQ"); i++; continue }
        if (c == "#" && cmdpos(i)) {
            if (insub() && opened(substr(line, i))) flag("comment with an open quote or parenthesis inside a command substitution")
            break
        }
        if (c == "$" && substr(line, i + 1, 1) ~ /[#?$!@*0-9-]/) { i += 2; continue }
        if (top == "K") {   # where a case pattern starts
            if (c == "(") { st[sp] = "KP"; i++; continue }
            if (substr(line, i, 4) == "esac" && !wordch(substr(line, i + 4, 1))) { pop(); i += 4; continue }
            if (insub()) flag("case pattern without a leading ( inside a command substitution")
            st[sp] = "KP"; continue
        }
        if (top == "KP") { if (c == ")") { st[sp] = "KB" } i++; continue }
        if (c3 == "$((" || (c2 == "((" && cmdpos(i))) { push("A"); i += (c3 == "$((" ? 3 : 2); continue }
        if (c2 == "$(" || c2 == "<(" || c2 == ">(") { push("S"); i += 2; continue }
        if (c2 == "${") { push("B"); i += 2; continue }
        if (c == "(") { push("P"); i++; continue }
        if (c == ")") { if (top == "S" || top == "P") pop(); i++; continue }
        if (top == "KB" && (c3 == ";;&" || c2 == ";;" || c2 == ";&")) { st[sp] = "K"; i += (c3 == ";;&" ? 3 : 2); continue }
        if (c3 == "<<<") { i += 3; continue }
        if (c2 == "<<") {
            j = i + 2; tab = 0
            if (substr(line, j, 1) == "-") { tab = 1; j++ }
            while (substr(line, j, 1) ~ /[ \t]/) j++
            w = ""
            while (j <= n && substr(line, j, 1) !~ /[ \t;&|<>()]/) { w = w substr(line, j, 1); j++ }
            gsub(/[\047"\\]/, "", w)
            if (w != "") { nh++; hdw[nh] = w; hdtab[nh] = tab; hdsub[nh] = insub() }
            i = j; continue
        }
        if (wordch(c) && (i == 1 || !wordch(substr(line, i - 1, 1)))) {
            j = i; while (j <= n && wordch(substr(line, j, 1))) j++
            w = substr(line, i, j - i); after = substr(line, j, 1)
            if (w == "case" && cmdpos(i) && after ~ /[ \t]/) push("C")
            else if (w == "in" && top == "C" && (after == "" || after ~ /[ \t;]/)) st[sp] = "K"
            else if (w == "esac" && top == "KB" && (after == "" || after ~ /[ \t;)&|]/)) pop()
            i = j; continue
        }
        i++
    }
    if (nh > 0) hd = 1
}
END { exit bad }
' "$@"
