# src/waits.awk -- how long a shell command waits in the foreground (hook.sh send, src/chatrules.sh).
# Usage: printf '%s' "$command" | LC_ALL=C awk -f waits.awk
# Prints "<seconds><TAB><the first wait>": 0 for no wait, "long" for one with no known end. It only
# reads text: it runs nothing and expands nothing.
#
# It splits the text as a shell does (quotes, here-documents, comments, substitutions), so a quoted
# text or a file name that says "sleep 30" is no wait. What counts:
#   a sequence     the sum; a pipeline: its longest part; if and case: the longest branch
#   a loop         its count times its body; a count that is not known is "long"
#   CMD &          nothing, until a `wait` in the same shell
#   timeout N CMD  at most N
#   $(..), `..`, <(..), (..), bash -c, sh -c, eval, ssh HOST CMD, a here-document for a shell: read too
# A script is not opened: a sleep inside it does not count. Not seen: a wait in another language
# (python -c, perl -e), an alias, a command name that the shell builds.
# With -v calls=1 it prints the herdr calls in place of the wait, one a line, its words split by the byte 1F
# (hook.sh pane_guard): a variable that the text itself sets has its value.
# With -v servers=1 it prints "<port><TAB><command>" for the first command that starts a server (hook.sh
# server_guard): one with servers.sh run or trial.sh before it is an argument, so it is not seen. Nothing when the
# text also has a servers.sh add --pid.
# POSIX awk: gawk, mawk and the BWK awk of macOS. No gensub, no length(array).

function max(a, b) { return a > b ? a : b }
function min(a, b) { return a < b ? a : b }
function add(a, b) { return min(INF, a + b) }

# ---- text: where a quoted or bracketed part ends ----
function dqend(s, i,    c) { # i: after the opening quote; gives the closing quote (or the end + 1)
    for (; i <= LEN(s); i++) {
        c = substr(s, i, 1)
        if (c == "\\") i++
        else if (c == "\"") return i
        else if (c == "$" && substr(s, i + 1, 1) == "(") i = parend(s, i + 1)
    }
    return i
}
function LEN(s) { return length(s) }
function sqend(s, i,    n) { n = length(s); while (i <= n && substr(s, i, 1) != "'") i++; return i }
function ansiend(s, i,    n, c) {
    n = length(s)
    for (; i <= n; i++) { c = substr(s, i, 1); if (c == "\\") i++; else if (c == "'") return i }
    return i
}
function tickend(s, i,    n, c) {
    n = length(s)
    for (; i <= n; i++) { c = substr(s, i, 1); if (c == "\\") i++; else if (c == "`") return i }
    return i
}
function parend(s, i,    n, c, p, d, arith, hn, hd, hdash, k) { # i: at "("; gives its ")"
    n = length(s); d = 0; hn = 0
    arith = (substr(s, i, 2) == "((")
    for (; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "\\") i++
        else if (c == "'") i = sqend(s, i + 1)
        else if (c == "\"") i = dqend(s, i + 1)
        else if (c == "`") i = tickend(s, i + 1)
        else if (c == "(") d++
        else if (c == ")") { if (--d == 0) return i }
        else if (c == "#" && !arith) {
            p = substr(s, i - 1, 1)
            if (p == " " || p == "\t" || p == "\n" || p == ";") { while (i <= n && substr(s, i, 1) != "\n") i++; i-- }
        } else if (c == "<" && !arith && substr(s, i, 2) == "<<") {
            if (substr(s, i, 3) == "<<<") { i += 2; continue }
            i = delim(s, i + 2) - 1
            hn++; hd[hn] = HD; hdash[hn] = HDASH
        } else if (c == "\n" && hn) {
            i++
            for (k = 1; k <= hn; k++) i = body(s, i, hd[k], hdash[k])
            hn = 0; i--
        }
    }
    return i
}
# delim: the delimiter word of a here-document at i (after <<): HD, HDASH; gives the place after it
function delim(s, i,    n, c, j) {
    n = length(s); HD = ""; HDASH = 0
    if (substr(s, i, 1) == "-") { HDASH = 1; i++ }
    while (i <= n && substr(s, i, 1) ~ /[ \t]/) i++
    for (; i <= n; i++) {
        c = substr(s, i, 1)
        if (c ~ /[ \t\n;&|<>()]/) break
        if (c == "'" || c == "\"") { j = (c == "'") ? sqend(s, i + 1) : dqend(s, i + 1); HD = HD substr(s, i + 1, j - i - 1); i = j }
        else if (c == "\\") { i++; HD = HD substr(s, i, 1) }
        else HD = HD c
    }
    return i
}
# body: the here-document whose first line starts at i: HBODY; gives the start of the line after it
function body(s, i, d, dash,    n, j, line, from) {
    n = length(s); from = i
    while (i <= n) {
        for (j = i; j <= n && substr(s, j, 1) != "\n"; j++) ;
        line = substr(s, i, j - i)
        if (dash) sub(/^\t+/, "", line)
        if (line == d) { HBODY = substr(s, from, i - from); return j + 1 }
        i = j + 1
    }
    HBODY = substr(s, from)
    return n + 1
}

# ---- words ----
# word: the word at i: WV its text without quotes, WQ 1 when a part was quoted, WS the waits of its
# substitutions; gives the place after it
function word(s, i,    n, c, j, v, q, w, t) {
    n = length(s); v = ""; q = 0; w = 0
    for (; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == " " || c == "\t" || c == "\n" || c == ";" || c == "&" || c == "|" || c == ")") break
        if (c == "<" || c == ">") {
            if (substr(s, i + 1, 1) != "(" || v != "") break
            j = parend(s, i + 1); w = add(w, cost(substr(s, i + 2, j - i - 2))); v = v "<()"; i = j
        } else if (c == "(") {
            if (v !~ /[=?*+@!]$/ || q) break # an array, a pattern: text; else an operator
            j = parend(s, i); v = v substr(s, i, j - i + 1); i = j
        } else if (c == "\\") {
            i++; t = substr(s, i, 1)
            if (t != "\n") v = v t
        } else if (c == "'") { j = sqend(s, i + 1); v = v substr(s, i + 1, j - i - 1); q = 1; i = j }
        else if (c == "\"") { j = dqend(s, i + 1); v = v dq(substr(s, i + 1, j - i - 1)); w = add(w, DQS); q = 1; i = j }
        else if (c == "`") { j = tickend(s, i + 1); t = substr(s, i + 1, j - i - 1); w = add(w, cost(t)); v = v "$(" t ")"; i = j }
        else if (c == "$") {
            t = substr(s, i + 1, 1)
            if (t == "(") {
                j = parend(s, i + 1); v = v substr(s, i, j - i + 1)
                if (substr(s, i + 1, 2) != "((") w = add(w, cost(substr(s, i + 2, j - i - 2)))
                i = j
            } else if (t == "'") { j = ansiend(s, i + 2); t = substr(s, i + 2, j - i - 2); gsub(/\\n/, "\n", t); v = v t; q = 1; i = j }
            else if (t == "\"") continue
            else if (t == "{") { for (j = i; j <= n && substr(s, j, 1) != "}"; j++) ; v = v substr(s, i, j - i + 1); i = j }
            else v = v c
        } else v = v c
    }
    WV = v; WQ = q; WS = w
    return i
}
# dq: the text of a double-quoted part; DQS the waits of its substitutions
function dq(s,    n, i, j, c, t, v, w) {
    n = length(s); v = ""; w = 0
    for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "\\") {
            t = substr(s, i + 1, 1); i++
            if (t == "\n") continue
            v = v (t ~ /["\\$`]/ ? "" : "\\") t
        } else if (c == "$" && substr(s, i + 1, 1) == "(") {
            j = parend(s, i + 1); v = v substr(s, i, j - i + 1)
            if (substr(s, i + 1, 2) != "((") w = add(w, cost(substr(s, i + 2, j - i - 2)))
            i = j
        } else if (c == "`") { j = tickend(s, i + 1); t = substr(s, i + 1, j - i - 1); w = add(w, cost(t)); v = v "$(" t ")"; i = j }
        else v = v c
    }
    DQS = w
    return v
}

# ---- tokens of one text, frame f: K kind, T text, Q quoted, S waits of its substitutions ----
# kinds: o an operator, w a word, a (( arithmetic )), h the text of a here-document, s a redirect's target
function put(f, k, t, q, s) { N[f]++; K[f, N[f]] = k; T[f, N[f]] = t; Q[f, N[f]] = q; S[f, N[f]] = s }
function lex(s, f,    n, i, j, c, c2, c3, skip, hn, hd, hdash, hat, k) {
    n = length(s); N[f] = 0; skip = 0; hn = 0; i = 1
    while (i <= n) {
        c = substr(s, i, 1); c2 = substr(s, i, 2); c3 = substr(s, i, 3)
        if (c == " " || c == "\t" || c == "\r") { i++; continue }
        if (c2 == "\\\n") { i += 2; continue }
        if (c == "#") { while (i <= n && substr(s, i, 1) != "\n") i++; continue }
        if (c == "\n") {
            put(f, "o", "\n", 0, 0); i++; skip = 0
            for (k = 1; k <= hn; k++) { i = body(s, i, hd[k], hdash[k]); T[f, hat[k]] = HBODY }
            hn = 0; continue
        }
        if (c == ";") {
            if (c3 == ";;&") { put(f, "o", ";;", 0, 0); i += 3 }
            else if (c2 == ";;" || c2 == ";&") { put(f, "o", ";;", 0, 0); i += 2 }
            else { put(f, "o", ";", 0, 0); i++ }
            continue
        }
        if (c == "&") {
            if (c2 == "&&") { put(f, "o", "&&", 0, 0); i += 2 }
            else if (c2 == "&>") { i += (c3 == "&>>") ? 3 : 2; skip = 1 }
            else { put(f, "o", "&", 0, 0); i++ }
            continue
        }
        if (c == "|") {
            if (c2 == "||") { put(f, "o", "||", 0, 0); i += 2 }
            else { put(f, "o", "|", 0, 0); i += (c2 == "|&") ? 2 : 1 }
            continue
        }
        if (c == "(") {
            if (c2 == "((") {
                j = parend(s, i)
                if (parend(s, i + 1) == j - 1) { put(f, "a", substr(s, i + 2, j - i - 3), 0, 0); i = j + 1; continue }
            }
            put(f, "o", "(", 0, 0); i++; continue
        }
        if (c == ")") { put(f, "o", ")", 0, 0); i++; continue }
        if (c == "<" && c2 == "<<") {
            if (c3 == "<<<") {
                i += 3
                while (i <= n && substr(s, i, 1) ~ /[ \t]/) i++
                i = word(s, i); put(f, "h", WV, WQ, WS); continue
            }
            i = delim(s, i + 2); put(f, "h", "", 0, 0)
            hn++; hd[hn] = HD; hdash[hn] = HDASH; hat[hn] = N[f]; continue
        }
        if ((c == "<" || c == ">") && substr(s, i + 1, 1) != "(") {
            i++
            while (i <= n && substr(s, i, 1) ~ /[<>&|]/ && substr(s, i + 1, 1) != "(") i++
            skip = 1; continue
        }
        j = word(s, i)
        if (j <= i) { i++; continue }
        i = j
        if (skip) { put(f, "s", WV, WQ, WS); skip = 0; continue }
        # the number of a redirect (2>f) is no word
        if (WV ~ /^[0-9]+$/ && !WQ && substr(s, i, 1) ~ /[<>]/) continue
        put(f, "w", WV, WQ, WS)
    }
}

# ---- the shell's grammar, as far as the time needs it ----
function cost(s,    f, r) {
    if (DEPTH >= 30) return 0
    DEPTH++
    f = ++FRAMES; BG[f] = 0
    lex(s, f); P[f] = 1; r = 0
    while (P[f] <= N[f]) { r = add(r, list(f)); P[f]++ } # a stray terminator: go on after it
    DEPTH--
    return r
}
function op(f, t) { return K[f, P[f]] == "o" && T[f, P[f]] == t }
function res(f, t) { return K[f, P[f]] == "w" && !Q[f, P[f]] && T[f, P[f]] == t }
function take(f, t) { if (P[f] <= N[f] && (op(f, t) || res(f, t))) { P[f]++; return 1 } return 0 }
function newlines(f) { while (P[f] <= N[f] && op(f, "\n")) P[f]++ }
function ends(f) {
    if (P[f] > N[f]) return 1
    if (op(f, ")") || op(f, ";;")) return 1
    return K[f, P[f]] == "w" && !Q[f, P[f]] && T[f, P[f]] ~ /^(then|do|done|fi|else|elif|esac|})$/
}
function list(f,    r, c, at) {
    r = 0
    while (!ends(f)) {
        if (op(f, "\n") || op(f, ";") || op(f, "&")) { P[f]++; continue }
        at = P[f]; c = andor(f)
        if (P[f] <= N[f] && op(f, "&")) { BG[f] = max(BG[f], c); P[f]++ }
        else r = add(r, c)
        if (P[f] == at) P[f]++
    }
    return r
}
function andor(f,    r) {
    r = pipe(f)
    while (P[f] <= N[f] && (op(f, "&&") || op(f, "||"))) { P[f]++; newlines(f); r = add(r, pipe(f)) }
    return r
}
function pipe(f,    r) {
    r = cmd(f)
    while (P[f] <= N[f] && op(f, "|")) { P[f]++; newlines(f); r = max(r, cmd(f)) }
    return r
}
function redirs(f,    r) {
    r = 0
    while (P[f] <= N[f] && K[f, P[f]] ~ /^[hs]$/) { r = add(r, S[f, P[f]]); P[f]++ }
    return r
}
function cmd(f,    r) { r = cmd1(f); return add(r, redirs(f)) }
function cmd1(f,    r, b, c, bg, name, count, i) {
    if (ends(f)) return 0
    if (K[f, P[f]] == "a") { P[f]++; return 0 }
    if (take(f, "(")) {
        bg = BG[f]; BG[f] = 0; r = list(f); BG[f] = bg
        take(f, ")"); return r
    }
    if (K[f, P[f]] == "o") return 0
    if (take(f, "!")) return cmd(f)
    if (res(f, "time")) { P[f]++; if (res(f, "-p")) P[f]++; return cmd(f) }
    if (take(f, "{")) { r = list(f); take(f, "}"); return r }
    if (take(f, "if")) {
        r = list(f); take(f, "then"); b = list(f)
        while (take(f, "elif")) { r = add(r, list(f)); take(f, "then"); b = max(b, list(f)) }
        if (take(f, "else")) b = max(b, list(f))
        take(f, "fi"); return add(r, b)
    }
    if (res(f, "while") || res(f, "until")) {
        P[f]++; r = list(f); take(f, "do"); r = add(r, list(f)); take(f, "done")
        return times(r, -1)
    }
    if (res(f, "for") || res(f, "select")) {
        P[f]++; count = -1; c = 0
        if (K[f, P[f]] == "a") { count = forcount(T[f, P[f]]); P[f]++ }
        else {
            name = T[f, P[f]]; delete VARS[name]; P[f]++; newlines(f)
            if (take(f, "in")) {
                count = 0
                while (P[f] <= N[f] && K[f, P[f]] == "w") {
                    c = add(c, S[f, P[f]]); i = items(T[f, P[f]], Q[f, P[f]])
                    count = (i < 0 || count < 0) ? -1 : count + i
                    P[f]++
                }
            }
        }
        while (P[f] <= N[f] && (op(f, ";") || op(f, "\n"))) P[f]++
        if (take(f, "{")) { b = list(f); take(f, "}") }
        else { take(f, "do"); b = list(f); take(f, "done") }
        return add(c, times(b, count))
    }
    if (take(f, "case")) {
        r = S[f, P[f]]; P[f]++; newlines(f); take(f, "in"); b = 0
        while (P[f] <= N[f]) {
            while (P[f] <= N[f] && (op(f, "\n") || op(f, ";;"))) P[f]++
            if (P[f] > N[f] || take(f, "esac")) break
            while (P[f] <= N[f] && !op(f, ")")) P[f]++
            P[f]++; i = P[f]; b = max(b, list(f))
            if (P[f] <= N[f] && !op(f, ";;") && !res(f, "esac")) P[f]++
        }
        return add(r, b)
    }
    if (take(f, "[[")) { while (P[f] <= N[f] && !res(f, "]]")) P[f]++; P[f]++; return 0 }
    if (take(f, "function")) { name = T[f, P[f]]; P[f]++; if (take(f, "(")) take(f, ")"); return fn(f, name) }
    if (K[f, P[f]] == "w" && P[f] + 2 <= N[f] && K[f, P[f] + 1] == "o" && T[f, P[f] + 1] == "(" && K[f, P[f] + 2] == "o" && T[f, P[f] + 2] == ")") {
        name = T[f, P[f]]; P[f] += 3; return fn(f, name)
    }
    return simple(f)
}
function fn(f, name,    bg) { newlines(f); bg = BG[f]; BG[f] = 0; FN[name] = cmd(f); BG[f] = bg; return 0 }
function times(c, count) { return c <= 0 || count == 0 ? 0 : count < 0 ? INF : min(INF, c * count) }

# how many words a word of a for list gives: -1 when only the shell knows
function items(w, quoted,    a, n, i, s) {
    if (w ~ /^\$\([ \t]*seq[ \t][0-9 \t]*\)$/) {
        gsub(/[^0-9 \t]/, "", w); n = split(w, a, " ")
        if (n == 1) return max(0, a[1])
        if (n == 2) return max(0, a[2] - a[1] + 1)
        return n == 3 && a[2] > 0 ? max(0, int((a[3] - a[1]) / a[2]) + 1) : -1
    }
    if (w ~ /[$]/) return -1
    if (quoted) return 1
    if (w ~ /^{[0-9]+\.\.[0-9]+}$/) { gsub(/[{}]/, "", w); split(w, a, "\\.\\."); return (a[1] > a[2] ? a[1] - a[2] : a[2] - a[1]) + 1 }
    if (w ~ /[*?\[]/ || w ~ /{.*\.\..*}/) return -1
    if (w ~ /^[^{}]*{[^{}]*,[^{}]*}[^{}]*$/) return split(w, a, ",")
    return w ~ /{.*,.*}/ ? -1 : 1
}
function forcount(t,    a, from, to) { # i=0; i<30; i++
    gsub(/[ \t\n]/, "", t)
    if (split(t, a, ";") != 3) return -1
    if (a[1] !~ /^[A-Za-z_][A-Za-z0-9_]*=[0-9]+$/ || a[2] !~ /^[A-Za-z_][A-Za-z0-9_]*<=?[0-9]+$/ || a[3] !~ /^([+][+][A-Za-z_][A-Za-z0-9_]*|[A-Za-z_][A-Za-z0-9_]*[+][+])$/) return -1
    from = a[1]; sub(/^.*=/, "", from)
    to = a[2]; sub(/^[^0-9]*<=?/, "", to)
    return max(0, to - from + (a[2] ~ /<=/ ? 1 : 0))
}

# ---- one command ----
function simple(f,    g, n, r) {
    g = ++FRAMES; n = 0; DOC[g] = ""; HASDOC[g] = 0; r = 0
    while (P[f] <= N[f] && K[f, P[f]] ~ /^[whs]$/) {
        if (K[f, P[f]] == "w") { n++; T[g, n] = T[f, P[f]]; Q[g, n] = Q[f, P[f]]; S[g, n] = S[f, P[f]] }
        else if (K[f, P[f]] == "h") { DOC[g] = T[f, P[f]]; HASDOC[g] = 1; r = add(r, S[f, P[f]]) }
        else r = add(r, S[f, P[f]])
        P[f]++
    }
    SRV = ""
    r = add(r, run(g, 1, n, f))
    if (SRV != "" && SERVER == "") SERVER = server(g, n, SRV)
    SRV = ""
    while (n > 0) { r = add(r, S[g, n]); n-- }
    return r
}
function note(g, a, n, secs,    t) {
    if (secs > 0 && WHAT == "") {
        t = T[g, a]; sub(/^.*\//, "", t)
        for (a++; a <= n; a++) t = t " " T[g, a]
        gsub(/[^ -~]+/, " ", t)
        WHAT = length(t) > 60 ? substr(t, 1, 57) "..." : t
    }
    return secs
}
function value(w,    v) { # the text of $NAME when the command itself set it
    if (w !~ /^\$({[A-Za-z_][A-Za-z0-9_]*}|[A-Za-z_][A-Za-z0-9_]*)$/) return w
    v = w; gsub(/[${}]/, "", v)
    return (v in VARS) ? VARS[v] : w
}
function dur(w,    u) { # 45, 1.5, 2m, 1h: in seconds; one that only the shell knows is long
    w = value(w)
    if (w !~ /^([0-9]+\.?[0-9]*|\.[0-9]+)[smhd]?$/) return INF
    u = substr(w, length(w), 1)
    return min(INF, (w + 0) * (u == "m" ? 60 : u == "h" ? 3600 : u == "d" ? 86400 : 1))
}
function has(g, a, n, re,    i) { for (i = a + 1; i <= n; i++) if (!Q[g, i] && T[g, i] ~ re) return i; return 0 }
# opts: the first word after the options at a; with: the options that take the next word
function opts(g, a, n, with) {
    while (a <= n && T[g, a] ~ /^-./) {
        if (T[g, a] == "--") return a + 1
        a += (T[g, a] ~ with) ? 2 : 1
    }
    return a
}
# limit: the seconds of --timeout (unit: how many of them make a second), else the default
function limit(g, a, n, unit, def,    i, v) {
    i = has(g, a, n, "^--timeout(=|$)")
    if (!i) return def
    v = T[g, i]
    if (v == "--timeout") v = (i < n) ? T[g, i + 1] : ""
    else sub(/^--timeout=/, "", v)
    v = dur(v)
    return v >= INF ? INF : v / unit
}
function until_working(g, a, n,    i) {
    for (i = a + 1; i <= n; i++) if (!Q[g, i] && (T[g, i] == "--until=working" || (T[g, i] == "--until" && i < n && T[g, i + 1] == "working"))) return 1
    return 0
}
function join(g, a, n,    t) { t = ""; for (; a <= n; a++) { t = t (t == "" ? "" : " ") T[g, a]; S[g, a] = 0 } return t }
function run(g, a, n, f,    name, i, r, w, v) {
    for (i = a; i <= n && T[g, i] ~ /^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?[+]?=/; i++) ;
    if (i > n) { # only assignments: the command knows these values later
        for (i = a; i <= n; i++) {
            v = T[g, i]; name = v; sub(/[+]?=.*$/, "", name)
            if (v ~ /^[A-Za-z0-9_]*=/) { sub(/^[^=]*=/, "", v); VARS[name] = value(v) } else delete VARS[name]
        }
        return 0
    }
    a = i; name = T[g, a]; sub(/^.*\//, "", name)
    if (name in FN) return FN[name]

    # a command that runs another one
    if (name ~ /^(command|builtin|exec|nohup|setsid|busybox)$/) {
        if (name == "command" && a < n && T[g, a + 1] ~ /^-[pvV]*[vV]/) return 0
        return run(g, opts(g, a + 1, n, "^-a$"), n, f)
    }
    if (name == "env") return run(g, opts(g, a + 1, n, "^(-u|-C|--unset|--chdir)$"), n, f)
    if (name ~ /^(nice|ionice)$/) return run(g, opts(g, a + 1, n, "^-[ncp]$"), n, f)
    if (name ~ /^(sudo|doas)$/) return run(g, opts(g, a + 1, n, "^-[ugCDhpRTU]$"), n, f)
    if (name == "stdbuf") return run(g, opts(g, a + 1, n, "^-[ioe]$"), n, f)
    if (name == "time") return run(g, opts(g, a + 1, n, "^-[fo]$"), n, f)
    if (name == "xargs") return run(g, opts(g, a + 1, n, "^-[nPILsdaE]$"), n, f)
    if (name ~ /^g?timeout$/) {
        i = opts(g, a + 1, n, "^(-[ks]|--signal|--kill-after)$")
        if (i > n) return 0
        r = run(g, i + 1, n, f)
        return min(r, dur(T[g, i]))
    }
    if (name ~ /^(ba|z|da|k|a)?sh$/ || name ~ /^(su|script)$/) {
        for (i = a + 1; i <= n && T[g, i] ~ /^[-+]./; i++) {
            # -n, -o noexec: the shell reads the file and runs nothing
            if (name !~ /^su|^script/ && (T[g, i] ~ /^-[abefhklmnptuvxilrscBCEHPT]*n[abefhklmnptuvxilrscBCEHPT]*$/ || (T[g, i] ~ /^-[A-Za-z]*o$/ && i < n && T[g, i + 1] == "noexec"))) return 0
            if (T[g, i] ~ /^-[A-Za-z]*c$/) { if (i < n) { S[g, i + 1] = 0; return cost(T[g, i + 1]) } return 0 }
            if (T[g, i] ~ /^[-+][A-Za-z]*[oO]$/ || T[g, i] ~ /^--(rcfile|init-file)$/) i++
        }
        if (name ~ /^su|^script/) return 0
        if (i > n) return HASDOC[g] ? cost(DOC[g]) : 0
        return script(g, i, n)
    }
    # a package runner: npx CMD, pnpm exec CMD; npm run watch
    if (name ~ /^(npx|bunx)$/) return run(g, opts(g, a + 1, n, "^(-p|--package)$"), n, f)
    if (name ~ /^(npm|pnpm|yarn|bun)$/) {
        w = "^(-w|--workspace|--prefix|-C|--dir|-F|--filter|--cwd)$"
        i = opts(g, a + 1, n, w)
        if (i <= n && T[g, i] ~ /^(exec|dlx|x)$/) return run(g, opts(g, i + 1, n, w), n, f)
        if (i <= n && T[g, i] ~ /^run(-script)?$/) i = opts(g, i + 1, n, w)
        if (i <= n && T[g, i] ~ /^([^ ]*:)?watch(:[^ ]*)?$/) return note(g, a, n, INF)
    }
    if (name == "eval") return cost(join(g, a + 1, n))
    if (servers && name == "ssh") return 0 # a server of another computer
    if (name == "ssh") return cost(join(g, opts(g, a + 1, n, "^-[bcDEeFIiJLlmOopQRSWw]$") + 1, n))
    return script(g, a, n, f)
}
# subcmd: the place of the subcommand of the program at a, after the options before it (with: see opts);
# SUB is that word, "" when there is none
function subcmd(g, a, n, with) { a = opts(g, a + 1, n, with); SUB = a <= n ? T[g, a] : ""; return a }
# watching: --watch, --watch=true, --watchAll; not --watch=false, --watch false
function watching(g, a, n,    i) {
    i = has(g, a, n, "^--watch(All)?(=true)?$")
    return i && !(i < n && T[g, i + 1] == "false")
}
# script: a program or a script file by its name; no script is opened
function script(g, a, n, f,    name, i, r, b, w) {
    name = T[g, a]; sub(/^.*\//, "", name)
    if (name == "wait" && f) { r = BG[f]; return r }
    if (has(g, a, n, "^(--help|--version)$")) return 0
    if (servers) return serves(g, a, n, f, name)
    if (calls && (name == "herdr" || name == "hx.sh")) {
        w = ""
        for (i = a + 1; i <= n; i++) { b = value(T[g, i]); gsub(/[\n\037]/, " ", b); w = w (i > a + 1 ? "\037" : "") b }
        CALLS = CALLS w "\n"
    }
    r = 0
    if (name ~ /^g?sleep$/) { for (i = a + 1; i <= n; i++) r = add(r, dur(T[g, i])) }
    # this plugin and herdr
    else if (name == "wait.sh") r = limit(g, a, n, 1, INF)
    else if (name == "await.sh" || name == "await") r = INF
    else if (name == "await-env.sh") r = limit(g, a, n, 1, 1800)
    else if (name == "listen.sh") r = limit(g, a, n, 1, 540)
    else if (name == "pr-ci.sh") r = has(g, a, n, "^--wait$") ? limit(g, a, n, 1, INF) : 0
    else if (name == "gate.sh") r = has(g, a, n, "^--(detach|collect|exec)$") || a == n ? 0 : limit(g, a, n, 1, 1800)
    else if (name == "events.sh") r = T[g, a + 1] == "watch" && a < n ? limit(g, a, n, 1, INF) : 0
    else if (name == "herdr") {
        i = subcmd(g, subcmd(g, a, n, "^--(session|machine|remote|remote-keybindings)$"), n, "^$")
        # a prompt that waits only until the agent works: herdr ends that in 5 s at most
        if (SUB == "prompt" && until_working(g, i, n)) r = 0
        else r = SUB ~ /^(wait|wait-output)$/ || has(g, a, n, "^--wait$") ? limit(g, a, n, 1000, INF) : 0
    }
    # common tools
    else if (name ~ /^g?tail$/) {
        for (i = a + 1; i <= n && T[g, i] != "--"; i++) {
            if (T[g, i] ~ /^-[nc]$/) { i++; continue }
            if (T[g, i] ~ /^-[0-9]*[A-Za-z]*[fF]/ || T[g, i] ~ /^--follow(=|$)/) r = INF
        }
    }
    else if (name == "watch") r = opts(g, a + 1, n, "^(-n|--interval)$") > n ? 0 : INF
    else if (name ~ /^(inotifywait|fswatch|wait-on|wait-for-it|wait-for-it\.sh)$/) r = INF
    else if (name == "gh") {
        i = subcmd(g, a, n, "^(-R|--repo)$"); b = SUB
        i = subcmd(g, i, n, "^(-R|--repo)$")
        if (b == "event" && SUB == "listen") r = limit(g, i, n, 1, INF)
        else r = (b == "run" && SUB == "watch") || watching(g, a, n) ? INF : 0
    }
    # a letter that takes a value ends a group of options: -u foo, -ufoo
    else if (name == "journalctl") r = has(g, a, n, "^(--follow|-[aeklmqrxN]*f.*)$") ? INF : 0
    else if (name ~ /^(docker|podman|docker-compose)$/) {
        i = a; SUB = "compose"
        if (name != "docker-compose") i = subcmd(g, a, n, "^(-H|--host|-c|--context|-l|--log-level|--config|--tlscacert|--tlscert|--tlskey|--url|--connection|--identity|--root|--runroot)$")
        if (SUB == "compose") i = subcmd(g, i, n, "^(-f|--file|-p|--project-name|--profile|--env-file|--project-directory|--ansi|--progress|--parallel)$")
        else if (SUB ~ /^(container|service)$/) i = subcmd(g, i, n, "^$")
        if (SUB == "logs") r = has(g, i, n, "^(--follow(=true)?|-[tl]*f.*)$") ? INF : 0
        else r = SUB ~ /^(wait|watch)$/ || watching(g, i, n) ? INF : 0
    }
    else if (name ~ /^(kubectl|oc)$/) {
        i = subcmd(g, a, n, "^(-n|--namespace|--context|--kubeconfig|--cluster|--user|--username|--password|-s|--server|--token|--as|--as-group|--as-uid|--request-timeout|--certificate-authority|--client-certificate|--client-key|--tls-server-name|--cache-dir|--profile|--profile-output|-v|-f|--filename)$")
        if (SUB == "logs") r = has(g, i, n, "^(--follow(=true)?|-p*f.*)$") ? INF : 0
        else if (SUB == "wait") r = limit(g, i, n, 1, INF)
        else if (SUB == "rollout") {
            i = subcmd(g, i, n, "^(-n|--namespace)$")
            r = SUB == "status" && !has(g, i, n, "^(-w|--watch)=false$") ? limit(g, i, n, 1, INF) : 0
        }
        else r = SUB ~ /^(get|events)$/ && (has(g, i, n, "^-w(=true)?$") || watching(g, i, n)) ? INF : 0
    }
    else if (name == "aws") {
        w = "^--(region|profile|output|endpoint-url|query|ca-bundle|color|cli-read-timeout|cli-connect-timeout|cli-binary-format)$"
        i = subcmd(g, a, n, w); b = SUB
        i = subcmd(g, i, n, w)
        r = SUB == "wait" || (b == "logs" && SUB == "tail" && has(g, i, n, "^--follow$")) ? INF : 0
    }
    else if (name ~ /^(cargo|vitest)$/ && subcmd(g, a, n, "^$") && SUB == "watch") r = INF
    # --watch of any other program (a test runner, a compiler); the text tools take it as text
    else if (name !~ /^(echo|printf|test|\[|[efgr]*grep|rg|ag|ack|git|sed|g?awk|cat|jq|yq|ls|find|man|type|which|lane\.sh|session\.sh|brief\.sh)$/) {
        r = watching(g, a, n) ? INF : 0
    }
    return note(g, a, n, r)
}

# ---- servers=1 ----
# serves: SRV, the default port of the server that the program at a starts ("<port>" when only its project says it)
function serves(g, a, n, f, name,    i, w, s) {
    if (name == "servers.sh") { if (T[g, a + 1] == "add" && has(g, a, n, "^--pid$")) ADDED = 1 }
    else if (name ~ /^(next|nuxt|nuxi|astro)$/) {
        subcmd(g, a, n, "^(-p|--port|-H|--hostname|--host)$")
        if (SUB == "dev" || (name == "next" && (SUB == "start" || (SUB == "" && !has(g, a, n, "^-[hv]$"))))) SRV = name == "astro" ? 4321 : 3000
    }
    else if (name == "vite") { if (!has(g, a, n, "^(build|optimize|-h|-v)$")) SRV = has(g, a, n, "^preview$") ? 4173 : 5173 }
    else if (name ~ /^(npm|pnpm|yarn|bun)$/) {
        w = "^(-w|--workspace|--prefix|-C|--dir|-F|--filter|--cwd)$"
        i = opts(g, a + 1, n, w); s = i <= n && T[g, i] ~ /^run(-script)?$/
        if (s) i = opts(g, i + 1, n, w)
        if (i <= n && T[g, i] == "dev" && (s || name != "npm")) SRV = "<port>"
    }
    else if (name ~ /^python[0-9.]*$/) {
        for (i = a + 1; i <= n && T[g, i] ~ /^-/ && T[g, i] !~ /^-[A-Za-z]*[mc]$/; i++) if (T[g, i] ~ /^-[WX]$/) i++
        if (i >= n) return 0
        if (T[g, i] ~ /m$/ && T[g, i + 1] != "http.server") return run(g, i + 1, n, f)
        if (T[g, i] ~ /^-.*m$/ || (T[g, i] ~ /(^|\/)manage\.py$/ && T[g, i + 1] == "runserver")) {
            SRV = 8000
            if (i + 2 <= n && T[g, i + 2] ~ /^([^ ]*:)?[0-9]+$/) { SRV = T[g, i + 2]; sub(/^.*:/, "", SRV) }
        }
    }
    else if (name ~ /^(bundle|uv|poetry|pipenv)$/) {
        i = subcmd(g, a, n, "^(--directory|--project)$")
        if (SUB == (name == "bundle" ? "exec" : "run")) return run(g, opts(g, i + 1, n, "^(--with|-p|--python|--directory|--project|--extra|--group|--env-file)$"), n, f)
    }
    else if (name == "uvicorn") { if (n > a) SRV = 8000 }
    else if (name == "flask") { subcmd(g, a, n, "^(-A|--app|-e|--env-file)$"); if (SUB == "run") SRV = 5000 }
    else if (name == "rails") { subcmd(g, a, n, "^$"); if (SUB ~ /^(s|server)$/) SRV = 3000 }
    else if (name == "ng") { subcmd(g, a, n, "^$"); if (SUB == "serve") SRV = 4200 }
    else if (name ~ /^(http-server|live-server)$/) SRV = 8080
    else if (name == "serve") SRV = 3000
    return 0
}
# server: the port, as its options say it, and the whole command, for servers.sh run
function server(g, n, port,    i, t, w, at) {
    at = 1
    while (at < n && T[g, at] ~ /^(nohup|setsid|exec|command)$/) at++
    t = T[g, at] ~ /^[A-Za-z_][A-Za-z0-9_]*=/ ? "env" : ""
    for (i = at; i <= n; i++) {
        w = T[g, i]
        if (w ~ /^(--port|-p)=?[0-9]+$/ || (w ~ /^PORT=[0-9]+$/ && port ~ /^(3000|<port>)$/)) { port = w; gsub(/[^0-9]/, "", port) }
        else if (w ~ /^(--port|-p)$/ && i < n && T[g, i + 1] ~ /^[0-9]+$/) port = T[g, i + 1]
        if (w ~ /[^A-Za-z0-9_@%+=:,.\/-]/ || w == "") {
            if (w ~ /[$]/) { gsub(/["\\]/, "\\\\&", w); w = "\"" w "\"" }
            else { gsub(/'/, "'\\''", w); w = "'" w "'" }
        }
        t = t (t == "" ? "" : " ") w
    }
    if (length(t) > 500 || t ~ /\n/) t = "<the same command>"
    return port "\t" t
}

BEGIN { INF = 1000000000 }
{ TEXT = TEXT (NR > 1 ? "\n" : "") $0 }
END {
    r = cost(TEXT)
    if (calls) { printf "%s", CALLS; exit }
    if (servers) { if (SERVER != "" && !ADDED) print SERVER; exit }
    printf "%s\t%s\n", (r >= INF ? "long" : r), WHAT
}
