# md-html.awk -- the Markdown blocks of every HTML view of a lane document, loaded before the template:
# plan-html.awk (a plan) or doc-html.awk (a report, guide or investigation), with plan-view.sh render.
# Blocks: headings, paragraphs, tables (header row, own scroll), ordered and unordered lists (wrapped
# and nested items), block quotes, rules, fenced code; Mermaid flowcharts and ```chart blocks become
# inline SVG at build time. Inline: `code`, **bold**, *italic*, [links](url), [ROLE] tags.
# Variable: doc (1 in a document view: ### is h3, code blocks name their language, long ones fold).

function esc(s) { gsub(/&/, "\\&amp;", s); gsub(/</, "\\&lt;", s); gsub(/>/, "\\&gt;", s); gsub(/"/, "\\&quot;", s); return s }
function strip(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function bold(s,   out) { # **bold**, then *italic*
    out = ""
    while (match(s, /\*\*[^*]+\*\*/)) { out = out substr(s, 1, RSTART - 1) "<strong>" substr(s, RSTART + 2, RLENGTH - 4) "</strong>"; s = substr(s, RSTART + RLENGTH) }
    s = out s; out = ""
    while (match(s, /\*[^* \t]([^*]*[^* \t])?\*/)) { out = out substr(s, 1, RSTART - 1) "<em>" substr(s, RSTART + 1, RLENGTH - 2) "</em>"; s = substr(s, RSTART + RLENGTH) }
    return out s
}
function roles(s,   out) { # [USER], [agent]: a coloured tag for who does a step
    out = ""
    while (match(s, /\[[A-Za-z][A-Za-z0-9_-]*\]/)) { out = out substr(s, 1, RSTART - 1) "<span class=\"role\">" substr(s, RSTART + 1, RLENGTH - 2) "</span>"; s = substr(s, RSTART + RLENGTH) }
    return out s
}
function safeurl(u) { return u ~ /^(https?:|mailto:|file:|#|\.|\/)/ || u !~ /:/ }
function text(s,   out, rs, rl, t, u) { # escaped text without code: [links](url), then bold and role tags
    out = ""
    while (match(s, /\[[^]]*\]\([^) \t]*\)/)) {
        rs = RSTART; rl = RLENGTH; t = substr(s, rs + 1); t = substr(t, 1, index(t, "](") - 1); u = substr(s, rs + length(t) + 3, rl - length(t) - 4)
        out = out roles(bold(substr(s, 1, rs - 1))) (safeurl(u) ? "<a href=\"" u "\">" bold(t) "</a>" : bold(t)); s = substr(s, rs + rl)
    }
    return out roles(bold(s))
}
function inl(s,   out, rs, rl) { # escape, then `code`, and the rest as text()
    s = esc(s); out = ""
    while (match(s, /`[^`]+`/)) { rs = RSTART; rl = RLENGTH; out = out text(substr(s, 1, rs - 1)) "<code>" substr(s, rs + 1, rl - 2) "</code>"; s = substr(s, rs + rl) }
    return out text(s)
}
function cut(s, n) { return length(s) > n ? substr(s, 1, n - 1) "..." : s }

# --- a Mermaid flowchart to SVG: layers by longest path; "" when it cannot be read -------------
function flow(src, title,   L, n, i, j, k, line, dir, p, np, parts, toks, nt, prev, nprev, cur, ncur, id, lab, tok,
              nn, nid, nlab, ne, ea, eb, lvl, changed, it, cnt, idx, maxc, W, H, gx, gy, x, y, X, Y, maxl, tw, s, desc, u, skip, x1, y1, x2, y2, cx, cy) {
    gsub(/;/, "\n", src); n = split(src, L, "\n"); i = 1
    while (i <= n && strip(L[i]) == "") i++
    if (i > n || L[i] !~ /^[ \t]*(graph|flowchart)([ \t]|$)/) return ""
    dir = (L[i] ~ /(LR|RL)[ \t]*$/) ? "LR" : "TD"
    nn = 0; ne = 0; delete nid; delete nlab; delete ea; delete eb
    for (i = i + 1; i <= n; i++) {
        line = strip(L[i])
        if (line == "" || line ~ /^(%%|subgraph|end$|classDef|class |style |click |linkStyle|direction )/) continue
        gsub(/\|[^|]*\|/, "", line)
        gsub(/[ \t]*--[ \t]+[^-]+[ \t]+-->[ \t]*/, "\001", line)
        gsub(/[ \t]*(<?-->|-\.->|==>|---|-\.-|--o|--x)[ \t]*/, "\001", line)
        np = split(line, parts, "\001"); nprev = 0
        for (p = 1; p <= np; p++) {
            nt = split(parts[p], toks, /[ \t]*&[ \t]*/); ncur = 0
            for (k = 1; k <= nt; k++) {
                tok = strip(toks[k])
                if (!match(tok, /^[A-Za-z0-9_.:-]+/)) return ""
                id = substr(tok, 1, RLENGTH); lab = substr(tok, RLENGTH + 1)
                gsub(/^[[({>\/]+/, "", lab); gsub(/[])}\/]+$/, "", lab); gsub(/^"|"$/, "", lab); lab = strip(lab)
                if (!(id in nid)) { nid[id] = ++nn; nlab[nn] = id }
                if (lab != "") nlab[nid[id]] = lab
                cur[++ncur] = nid[id]
            }
            for (j = 1; j <= nprev; j++) for (k = 1; k <= ncur; k++) { ea[++ne] = prev[j]; eb[ne] = cur[k] }
            delete prev; for (k = 1; k <= ncur; k++) prev[k] = cur[k]; nprev = ncur
        }
    }
    if (nn == 0 || nn > 30) return ""
    for (k = 1; k <= nn; k++) lvl[k] = 0
    for (it = 0; it < nn; it++) { changed = 0
        for (k = 1; k <= ne; k++) if (lvl[eb[k]] < lvl[ea[k]] + 1 && lvl[ea[k]] + 1 < nn) { lvl[eb[k]] = lvl[ea[k]] + 1; changed = 1 }
        if (!changed) break }
    maxl = 0; maxc = 0; tw = 0; delete cnt
    for (k = 1; k <= nn; k++) {
        idx[k] = cnt[lvl[k]]++; if (cnt[lvl[k]] > maxc) maxc = cnt[lvl[k]]
        if (lvl[k] > maxl) maxl = lvl[k]
        nlab[k] = cut(nlab[k], 24); if (length(nlab[k]) > tw) tw = length(nlab[k])
    }
    W = int(tw * 7.4 + 28); H = 38
    if (dir == "TD") { gx = W + 24; gy = H + 44 } else { gx = W + 48; gy = H + 22 }
    for (k = 1; k <= nn; k++) {
        if (dir == "TD") { X[k] = 12 + idx[k] * gx + (maxc - cnt[lvl[k]]) * gx / 2; Y[k] = 12 + lvl[k] * gy }
        else { X[k] = 12 + lvl[k] * gx; Y[k] = 12 + idx[k] * gy + (maxc - cnt[lvl[k]]) * gy / 2 }
    }
    if (dir == "TD") { x = 24 + maxc * gx - 24 + W / 2 + 20; y = 24 + maxl * gy + H } else { x = 24 + maxl * gx + W; y = 24 + maxc * gy - 22 }
    u = ++svgs; desc = ""
    for (k = 1; k <= ne; k++) desc = desc (k > 1 ? "; " : "") nlab[ea[k]] " to " nlab[eb[k]]
    if (desc == "") for (k = 1; k <= nn; k++) desc = desc (k > 1 ? ", " : "") nlab[k]
    s = sprintf("<figure><svg class=\"diagram\" viewBox=\"0 0 %d %d\" width=\"%d\" role=\"img\" aria-labelledby=\"g%d-t g%d-d\"><title id=\"g%d-t\">%s</title><desc id=\"g%d-d\">%s</desc>\n", x, y, x, u, u, u, esc(title), u, esc(desc))
    s = s sprintf("<defs><marker id=\"g%d-a\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"7\" markerHeight=\"7\" orient=\"auto-start-reverse\"><path class=\"arrow\" d=\"M0,0L10,5L0,10z\"/></marker></defs>\n", u)
    for (k = 1; k <= ne; k++) {
        i = ea[k]; j = eb[k]; skip = (lvl[j] - lvl[i] != 1) # an edge over a layer, or back: a curve round the boxes
        if (dir == "TD") { x1 = X[i] + W / 2; y1 = Y[i] + H; x2 = X[j] + W / 2; y2 = Y[j] - 2; cx = (x1 + x2) / 2 + W + 20; cy = (y1 + y2) / 2 }
        else { x1 = X[i] + W; y1 = Y[i] + H / 2; x2 = X[j] - 2; y2 = Y[j] + H / 2; cx = (x1 + x2) / 2; cy = (y1 + y2) / 2 - H - 20 }
        if (skip) s = s sprintf("<path class=\"edge\" d=\"M%d,%dQ%d,%d %d,%d\" marker-end=\"url(#g%d-a)\"/>\n", x1, y1, cx, cy, x2, y2, u)
        else s = s sprintf("<line class=\"edge\" x1=\"%d\" y1=\"%d\" x2=\"%d\" y2=\"%d\" marker-end=\"url(#g%d-a)\"/>\n", x1, y1, x2, y2, u)
    }
    for (k = 1; k <= nn; k++)
        s = s sprintf("<rect class=\"node\" x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\" rx=\"7\"/><text class=\"label\" x=\"%d\" y=\"%d\">%s</text>\n", X[k], Y[k], W, H, X[k] + W / 2, Y[k] + H / 2 + 5, esc(nlab[k]))
    return s "</svg><figcaption>" esc(title) "</figcaption></figure>\n"
}

# --- a ```chart block ("label: number unit" lines, an optional "title: ..." first) to a bar chart ---
function chart(src, ctx,   L, n, i, k, t, lab, val, unit, nb, max, s, u, y, w, desc) {
    n = split(src, L, "\n"); nb = 0; max = 0; t = ctx
    for (i = 1; i <= n; i++) {
        if (L[i] ~ /^[ \t]*title:/) { t = strip(substr(L[i], index(L[i], ":") + 1)); continue }
        if (!match(L[i], /:[ \t]*-?[0-9]+(\.[0-9]+)?/)) continue
        lab[++nb] = cut(strip(substr(L[i], 1, RSTART - 1)), 22); val[nb] = substr(L[i], RSTART + 1, RLENGTH - 1) + 0
        unit[nb] = strip(substr(L[i], RSTART + RLENGTH)); if (val[nb] > max) max = val[nb]
    }
    if (nb == 0) return "<pre>" esc(src) "</pre>\n"
    if (max <= 0) max = 1
    u = ++svgs; desc = ""
    for (k = 1; k <= nb; k++) desc = desc (k > 1 ? "; " : "") lab[k] ": " val[k] (unit[k] != "" ? " " unit[k] : "")
    s = sprintf("<figure><svg class=\"chart\" viewBox=\"0 0 600 %d\" width=\"600\" role=\"img\" aria-labelledby=\"g%d-t g%d-d\"><title id=\"g%d-t\">%s</title><desc id=\"g%d-d\">%s</desc>\n", nb * 34 + 10, u, u, u, esc(t), u, esc(desc))
    for (k = 1; k <= nb; k++) {
        y = 6 + (k - 1) * 34; w = int(val[k] / max * 330); if (w < 2) w = 2
        s = s sprintf("<text class=\"label\" x=\"170\" y=\"%d\" text-anchor=\"end\">%s</text><rect class=\"bar\" x=\"180\" y=\"%d\" width=\"%d\" height=\"24\" rx=\"4\"/><text class=\"value\" x=\"%d\" y=\"%d\">%s</text>\n",
                      y + 17, esc(lab[k]), y, w, 188 + w, y + 17, esc(val[k] (unit[k] != "" ? " " unit[k] : "")))
    }
    return s "</svg><figcaption>" esc(t) "</figcaption></figure>\n"
}

function fence(kind, src, ctx,   f, n, L, lang) {
    if (kind == "chart") return chart(src, ctx)
    if (kind == "mermaid") {
        f = flow(src, ctx)
        if (f != "") return f "<details><summary>Diagram source</summary><pre>" esc(src) "</pre></details>\n"
        return "<p class=\"note\">This diagram is shown as its Mermaid source: the view draws flowcharts of up to 30 nodes.</p><pre class=\"source\">" esc(src) "</pre>\n"
    }
    if (!doc) return "<pre>" esc(src) "</pre>\n"
    lang = kind; sub(/[ \t].*/, "", lang); n = split(src, L, "\n")
    f = "<pre><code" (lang != "" ? " class=\"language-" esc(lang) "\"" : "") ">" esc(src) "</code></pre>"
    if (n > 12) return "<details class=\"code\"><summary>" (lang != "" ? esc(lang) : "code") ", " n " lines</summary>" f "</details>\n"
    return f "\n"
}

function cells(row, C,   n, i) {
    sub(/^[ \t]*\|/, "", row); sub(/\|[ \t]*$/, "", row); n = split(row, C, "|")
    for (i = 1; i <= n; i++) C[i] = strip(C[i])
    return n
}
function table(rows, nr,   H, C, nh, i, j, s) {
    nh = cells(rows[1], H); s = "<div class=\"scroll\"><table><thead><tr>"
    for (j = 1; j <= nh; j++) s = s "<th scope=\"col\">" inl(H[j]) "</th>"
    s = s "</tr></thead><tbody>\n"
    for (i = 3; i <= nr; i++) { cells(rows[i], C); s = s "<tr>"
        for (j = 1; j <= nh; j++) s = s (j == 1 ? "<th scope=\"row\">" inl(C[j]) "</th>" : "<td>" inl(C[j]) "</td>")
        s = s "</tr>\n" }
    return s "</tbody></table></div>\n"
}

# --- Markdown blocks -----------------------------------------------------------------------------
function ind(s) { match(s, /^ */); return RLENGTH }
function isitem(s) { return s ~ /^ *([-*+]|[0-9]+[.)])[ \t]+[^ \t]/ }
function isrule(s) { return s ~ /^ *([-*_][ \t]*)([-*_][ \t]*)([-*_][ \t]*)+$/ && s !~ /[^-*_ \t]/ }
function isblock(s, nx) { # a line that starts a new block (it ends a paragraph or a lazy list line)
    return s ~ /^ *(#+ |```|~~~|>)/ || isitem(s) || isrule(s) || (s ~ /^ *\|/ && nx ~ /^ *\|[ \t:|-]+$/)
}
function md(body, ctx,   L, n, i, j, s, kind, src, para, rows, nr, item, m, mk, fi, lv, q) {
    n = split(body, L, "\n"); s = ""; para = ""
    for (i = 1; i <= n; i++) while (match(L[i], /^ *\t/)) L[i] = substr(L[i], 1, RLENGTH - 1) "    " substr(L[i], RLENGTH + 1)
    for (i = 1; i <= n + 1; i++) {
        if (i > n || strip(L[i]) == "") { s = s flush(para); para = ""; continue }
        if (L[i] ~ /^ *(```|~~~)/) {
            m = ind(L[i]); mk = substr(strip(L[i]), 1, 3); kind = strip(substr(strip(L[i]), 4)); src = ""; fi = 0
            for (i++; i <= n && strip(L[i]) !~ "^" mk; i++) { item = L[i]; for (j = 0; j < m && substr(item, 1, 1) == " "; j++) item = substr(item, 2); src = src (fi++ ? "\n" : "") item }
            s = s flush(para) fence(kind, src, ctx); para = ""; continue
        }
        if (L[i] ~ /^ *\|/ && i < n && L[i + 1] ~ /^ *\|[ \t:|-]+$/) {
            s = s flush(para); para = ""; nr = 0
            for (; i <= n && L[i] ~ /^ *\|/; i++) rows[++nr] = L[i]
            s = s table(rows, nr); i--; continue
        }
        if (L[i] ~ /^ *#+ /) {
            s = s flush(para); para = ""; item = strip(L[i]); match(item, /^#+/); lv = (doc && RLENGTH <= 3) ? 3 : 4
            sub(/^#+ +/, "", item); sub(/[ \t]+#+$/, "", item); s = s "<h" lv ">" inl(item) "</h" lv ">\n"; continue
        }
        if (isrule(L[i])) { s = s flush(para) "<hr>\n"; para = ""; continue }
        if (L[i] ~ /^ *>/) {
            s = s flush(para); para = ""; q = ""
            for (; i <= n && strip(L[i]) != "" && (L[i] ~ /^ *>/ || !isblock(L[i], L[i + 1])); i++) { item = L[i]; sub(/^ *> ?/, "", item); q = q item "\n" }
            s = s "<blockquote>" md(q, ctx) "</blockquote>\n"; i--; continue
        }
        if (isitem(L[i])) { s = s flush(para); para = ""; LIST_I0 = i; s = s list(L, n, ctx); i = LIST_END; continue }
        para = para (para == "" ? "" : " ") strip(L[i])
    }
    return s
}
# list L n ctx: the list that starts at line LIST_I0 of L (set by md()), to its end;
# LIST_END is its last line. An item holds its wrapped lines, its indented blocks and nested lists.
function list(L, n, ctx,   i, j, m, ord, tag, cur, ci, k, items, IT, s, r, start, endl) {
    i = LIST_I0; m = ind(L[i]); ord = (L[i] ~ /^ *[0-9]/); items = 0; cur = ""
    for (; i <= n; i++) {
        if (strip(L[i]) == "") {
            for (j = i + 1; j <= n && strip(L[j]) == ""; j++) ;
            if (j > n) break
            if (ind(L[j]) > m) { cur = cur "\n"; continue }
            if (isitem(L[j]) && ind(L[j]) == m && (L[j] ~ /^ *[0-9]/) == ord) { i = j - 1; continue }
            break
        }
        if (isitem(L[i]) && ind(L[i]) <= m) {
            if (ind(L[i]) < m || (L[i] ~ /^ *[0-9]/) != ord) break
            if (items) IT[items] = cur
            items++; match(L[i], /^ *([-*+]|[0-9]+[.)])[ \t]+/); ci = RLENGTH; cur = substr(L[i], ci + 1); sub(/^\[[ xX]\] /, "", cur)
            if (items == 1 && ord) { match(L[i], /[0-9]+/); start = substr(L[i], RSTART, RLENGTH) + 0 }
            continue
        }
        if (ind(L[i]) > m) { r = L[i]; for (k = 0; k < ci && substr(r, 1, 1) == " "; k++) r = substr(r, 2); cur = cur "\n" r; continue }
        if (strip(L[i - 1]) != "" && !isblock(L[i], L[i + 1])) { cur = cur "\n" strip(L[i]); continue }
        break
    }
    IT[items] = cur; endl = i - 1
    tag = (ord || TIMELINE) ? "ol" : "ul"
    if (tag == "ol" && TIMELINE) { s = "<ol class=\"timeline\">"; TIMELINE = 0 } else s = "<" tag (ord && start != 1 ? " start=\"" start "\"" : "") ">"
    for (k = 1; k <= items; k++) {
        r = md(IT[k], ctx)
        if (substr(r, 1, 3) == "<p>") { r = substr(r, 4); sub(/<\/p>\n/, "", r) }
        gsub(/\n+$/, "", r); s = s "<li>" r "</li>"
    }
    LIST_END = endl; return s "</" tag ">\n"
}
function flush(para) { return para != "" ? "<p>" inl(para) "</p>\n" : "" }
