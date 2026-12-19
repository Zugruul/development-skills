# plan-html.awk -- the default HTML view of a Markdown plan (plan-view.sh render). One fixed template:
# a header (title, lane, revision, date, one-line TL;DR), Part 1 in plain words, Part 2 technical.
# Mermaid flowcharts, a breakdown table's "Depends on" column and ```chart blocks become inline SVG
# here, at build time: the page has no script and loads nothing, so it works offline.
# Variables: lane rev date al ad sl sd (accent and soft accent, light and dark) badge note.
# The planner's sections: references/brief-format.md, "Plan files".

function esc(s) { gsub(/&/, "\\&amp;", s); gsub(/</, "\\&lt;", s); gsub(/>/, "\\&gt;", s); gsub(/"/, "\\&quot;", s); return s }
function strip(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function bold(s,   out) {
    out = ""
    while (match(s, /\*\*[^*]+\*\*/)) { out = out substr(s, 1, RSTART - 1) "<strong>" substr(s, RSTART + 2, RLENGTH - 4) "</strong>"; s = substr(s, RSTART + RLENGTH) }
    return out s
}
function inl(s,   out, rs, rl) { # escape, then `code` and **bold** (bold() moves RSTART: keep it first)
    s = esc(s); out = ""
    while (match(s, /`[^`]+`/)) { rs = RSTART; rl = RLENGTH; out = out bold(substr(s, 1, rs - 1)) "<code>" substr(s, rs + 1, rl - 2) "</code>"; s = substr(s, rs + rl) }
    return out bold(s)
}
function missing() { return "<p class=\"missing\">Not given in this plan.</p>\n" }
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

function fence(kind, src, ctx,   f) {
    if (kind == "chart") return chart(src, ctx)
    if (kind == "mermaid") {
        f = flow(src, ctx)
        if (f != "") return f "<details><summary>Diagram source</summary><pre>" esc(src) "</pre></details>\n"
        return "<p class=\"note\">This diagram is shown as its Mermaid source: the view draws flowcharts of up to 30 nodes.</p><pre class=\"source\">" esc(src) "</pre>\n"
    }
    return "<pre>" esc(src) "</pre>\n"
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

# --- Markdown blocks: paragraphs, lists, tables, fences, ### headings -----------------------------
function md(body, ctx,   L, n, i, s, kind, src, para, list, rows, nr, item) {
    n = split(body, L, "\n"); s = ""; para = ""; list = ""
    for (i = 1; i <= n + 1; i++) {
        if (i <= n && L[i] ~ /^```/) {
            kind = L[i]; sub(/^```[ \t]*/, "", kind); src = ""
            for (i++; i <= n && L[i] !~ /^```/; i++) src = src (src == "" ? "" : "\n") L[i]
            s = s flush(para, list) fence(kind, src, ctx); para = ""; list = ""; continue
        }
        if (i <= n && L[i] ~ /^[ \t]*\|/ && i < n && L[i + 1] ~ /^[ \t]*\|[ \t:|-]+$/) {
            s = s flush(para, list); para = ""; list = ""; nr = 0
            for (; i <= n && L[i] ~ /^[ \t]*\|/; i++) rows[++nr] = L[i]
            s = s table(rows, nr); i--; continue
        }
        if (i > n || strip(L[i]) == "") { s = s flush(para, list); para = ""; list = ""; continue }
        if (L[i] ~ /^#+ /) { s = s flush(para, list); para = ""; list = ""; item = L[i]; sub(/^#+ +/, "", item); s = s "<h4>" inl(item) "</h4>\n"; continue }
        if (L[i] ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/) {
            if (para != "") { s = s flush(para, ""); para = "" }
            item = L[i]; sub(/^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/, "", item); sub(/^\[[ xX]\] /, "", item)
            if (list == "") list = (L[i] ~ /^[ \t]*[0-9]/ ? "ol" : "ul") "\001"
            list = list "<li>" inl(item) "</li>"; continue
        }
        if (list != "") { s = s flush("", list); list = "" }
        para = para (para == "" ? "" : " ") strip(L[i])
    }
    return s
}
function flush(para, list,   t, s) {
    s = ""
    if (para != "") s = s "<p>" inl(para) "</p>\n"
    if (list != "") { t = substr(list, 1, 2); s = s "<" t ">" substr(list, 4) "</" t ">\n" }
    return s
}

# --- the special sections ------------------------------------------------------------------------
function decisions(body,   L, n, i, s, rest, id, topic, O, no, k, o, rec, recs, others, letter, other) {
    n = split(body, L, "\n"); s = ""; other = ""
    for (i = 1; i <= n; i++) {
        rest = L[i]
        if (rest !~ /^[ \t]*[-*][ \t]+/ || index(rest, ":") == 0) { other = other L[i] "\n"; continue }
        sub(/^[ \t]*[-*][ \t]+/, "", rest); id = ""
        if (match(rest, /^[A-Z][0-9]+[ \t]+/)) { id = strip(substr(rest, 1, RLENGTH)); rest = substr(rest, RLENGTH + 1); if (!(id in defined)) ndef++; defined[id] = 1 }
        topic = strip(substr(rest, 1, index(rest, ":") - 1)); rest = substr(rest, index(rest, ":") + 1)
        no = split(rest, O, /[ \t]+\|[ \t]+/); recs = ""; others = ""
        for (k = 1; k <= no; k++) {
            o = strip(O[k]); letter = ""
            if (match(o, /^[a-z][ \t).:]/) || o ~ /^[a-z]$/) { letter = substr(o, 1, 1); o = strip(substr(o, 2)); sub(/^[).:][ \t]*/, "", o) }
            rec = (tolower(o) ~ /\(recommended\)/); gsub(/[ \t]*\([Rr]ecommended\)[ \t]*/, " ", o); o = strip(o)
            o = "<li" (rec ? " class=\"rec\"><span class=\"tag\">Recommended</span> " : ">") (letter != "" ? "<b>" letter "</b> " : "") inl(o) "</li>"
            if (rec) recs = recs o; else others = others o
        }
        s = s "<div class=\"decision\"><h4>" (id != "" ? "<span class=\"id\">" esc(id) "</span> " : "") inl(topic) "</h4><ol class=\"options\">" recs others "</ol></div>\n"
    }
    return s md(other, "Decisions")
}
function timeline(body,   L, n, i, s, item, other) {
    n = split(body, L, "\n"); s = ""; other = ""
    for (i = 1; i <= n; i++) {
        if (L[i] ~ /^([-*+]|[0-9]+[.)])[ \t]+/) { item = L[i]; sub(/^([-*+]|[0-9]+[.)])[ \t]+/, "", item); s = s "<li>" inl(item) "</li>" }
        else other = other L[i] "\n"
    }
    return (s != "" ? "<ol class=\"timeline\">" s "</ol>\n" : "") md(other, "Steps")
}
function deps(body,   L, n, i, rows, nr, H, C, nh, dc, j, src, D, nd, k, key, row, has) { # a breakdown table's "Depends on" column -> a diagram
    if (body ~ /```mermaid/) return ""
    n = split(body, L, "\n"); nr = 0
    for (i = 1; i <= n; i++) if (L[i] ~ /^[ \t]*\|/) rows[++nr] = L[i]; else if (nr) break
    if (nr < 3) return ""
    nh = cells(rows[1], H); dc = 0
    for (j = 1; j <= nh; j++) if (tolower(H[j]) ~ /depend/) dc = j
    if (!dc) return ""
    delete row
    for (i = 3; i <= nr; i++) { cells(rows[i], C); key = C[1]; gsub(/[][`*()]/, "", key); row[key] = i; split(key, D, /[ \t]+/); if (!(D[1] in row)) row[D[1]] = i }
    src = "graph LR"; has = 0
    for (i = 3; i <= nr; i++) {
        cells(rows[i], C); key = C[1]; gsub(/[][`*()]/, "", key); src = src "\nr" i "[" key "]"
        nd = split(C[dc], D, /[ \t]*[,;][ \t]*|[ \t]+and[ \t]+/)
        for (k = 1; k <= nd; k++) { D[k] = strip(D[k]); gsub(/[`*]/, "", D[k])
            if (D[k] == "" || tolower(D[k]) ~ /^(-|none|n\/a)$/) continue
            if (D[k] in row) { src = src "\nr" row[D[k]] "-->r" i; has = 1 }
            else issues = issues "<li>The breakdown names <strong>" esc(D[k]) "</strong> as a dependency of " esc(key) ", but no row is called that.</li>" }
    }
    return has ? flow(src, "Dependencies between the steps") : ""
}

# --- read the plan ---------------------------------------------------------------------------------
{ line[++nl] = $0 }
END {
    cur = "_pre"; infence = 0; title = ""
    for (i = 1; i <= nl; i++) {
        l = line[i]
        if (l ~ /^```/) infence = !infence
        if (!infence && l ~ /^# / && title == "") { title = strip(substr(l, 3)); continue }
        if (!infence && l ~ /^## /) {
            h = strip(substr(l, 4)); k = tolower(h)
            if (k ~ /^tl;? ?dr/) cur = "tldr"; else if (k ~ /^goal/) cur = "goal"; else if (k ~ /^what changes/) cur = "for_you"
            else if (k ~ /^(decisions?|what you decide)/) cur = "decisions"; else if (k ~ /breakdown|^lanes/) cur = "breakdown"
            else if (k ~ /^(steps|timeline)/) cur = "steps"; else if (k ~ /^risks?/) cur = "risks"; else if (k ~ /^architecture/) cur = "arch"
            else if (k ~ /^data/) cur = "data"; else if (k ~ /^tests?/) cur = "tests"; else if (k ~ /^open questions?/) cur = "open"
            else if (k ~ /^changes since revision/) { cur = "changes"; chead = h }
            else { cur = "x" (++nx); xhead[nx] = h }
            continue
        }
        if (cur == "_pre") { if (infence || l ~ /^```/) pre_f = pre_f l "\n"; else pre_p = pre_p l "\n"; continue }
        sec[cur] = sec[cur] l "\n"; if (cur !~ /^(decisions|changes)$/) alltext = alltext " " l
    }
    if (title == "") title = lane " plan"
    goal = pre_p sec["goal"]; arch = pre_f sec["arch"]
    tl = sec["tldr"]; gsub(/(^|\n)[ \t]*[-*][ \t]+/, "\n", tl); gsub(/\n+/, " ", tl); tl = strip(tl)
    if (tl == "") { n = split(goal, T, "\n"); for (i = 1; i <= n; i++) if (strip(T[i]) != "") { tl = strip(T[i]); break } }

    p1 = "<h3 id=\"goal\">Goal</h3>\n" (strip(goal) != "" ? md(goal, "Goal") : missing())
    p1 = p1 "<h3 id=\"for-you\">What changes for you</h3>\n" (strip(sec["for_you"]) != "" ? md(sec["for_you"], "What changes for you") : missing())
    p1 = p1 "<h3 id=\"decide\">What you decide</h3>\n" (strip(sec["decisions"]) != "" ? decisions(sec["decisions"]) : "<p class=\"missing\">Nothing to decide in this plan.</p>\n")
    p1 = p1 "<h3 id=\"steps\">Steps</h3>\n" (strip(sec["steps"]) != "" ? timeline(sec["steps"]) : missing())
    p1 = p1 "<h3 id=\"risks\">Risks</h3>\n" (strip(sec["risks"]) != "" ? md(sec["risks"], "Risks") : missing())
    p2 = "<h3 id=\"arch\">Architecture</h3>\n" (strip(arch) != "" ? md(arch, "Architecture") : missing())
    p2 = p2 "<h3 id=\"breakdown\">Breakdown</h3>\n" (strip(sec["breakdown"]) != "" ? md(sec["breakdown"], "Breakdown") deps(sec["breakdown"]) : missing())
    p2 = p2 "<h3 id=\"data\">Data model</h3>\n" (strip(sec["data"]) != "" ? md(sec["data"], "Data model") : missing())
    p2 = p2 "<h3 id=\"tests\">Tests</h3>\n" (strip(sec["tests"]) != "" ? md(sec["tests"], "Tests") : missing())
    p2 = p2 "<h3 id=\"open\">Open questions</h3>\n" (strip(sec["open"]) != "" ? md(sec["open"], "Open questions") : "<p class=\"missing\">None given.</p>\n")
    for (k = 1; k <= nx; k++) p2 = p2 "<h3>" inl(xhead[k]) "</h3>\n" md(sec["x" k], xhead[k])

    # coherence: a decision named elsewhere that the Decisions section does not hold
    t = " " alltext " "; delete seen
    while (match(t, /[^A-Za-z0-9]S[0-9]+[^A-Za-z0-9]/)) {
        id = substr(t, RSTART + 1, RLENGTH - 2); t = substr(t, RSTART + RLENGTH - 1)
        if (ndef && !(id in defined) && !(id in seen)) { seen[id] = 1; issues = issues "<li>The plan names decision <strong>" id "</strong>, but the Decisions section does not hold it.</li>" }
    }

    print "<!doctype html>\n<html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
    print "<meta name=\"generator\" content=\"herdr-graph plan-view\"><meta name=\"color-scheme\" content=\"light dark\">"
    print "<title>" esc(title) "</title>\n<style>"
    print ":root{--bg:#ffffff;--fg:#1b1f24;--muted:#57606a;--surface:#f6f8fa;--line:#d0d7de;--accent:" al ";--soft:" sl ";color-scheme:light dark}"
    print "@media (prefers-color-scheme: dark){:root{--bg:#0f1419;--fg:#e6edf3;--muted:#9da7b3;--surface:#161b22;--line:#3d444d;--accent:" ad ";--soft:" sd "}}"
    print "*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:16px/1.6 system-ui,-apple-system,\"Segoe UI\",Roboto,sans-serif}"
    print "main{max-width:52rem;margin:0 auto;padding:2rem 1.25rem 4rem}a{color:var(--accent)}"
    print "header.top{display:flex;gap:1rem;align-items:flex-start;border-bottom:3px solid var(--accent);padding-bottom:1.25rem}"
    print ".badge{flex:none;width:3rem;height:3rem;border-radius:.75rem;background:var(--accent);color:var(--bg);font:700 1.5rem/3rem system-ui,sans-serif;text-align:center}"
    print ".kicker{margin:0;color:var(--muted);font-size:.875rem}h1{margin:.1rem 0 .5rem;font-size:1.9rem;line-height:1.25}"
    print ".tldr{margin:0;padding:.6rem .9rem;background:var(--soft);border-radius:.5rem}.tldr strong{color:var(--fg)}"
    print "nav{margin:1rem 0;font-size:.9rem}nav a{margin-right:1rem}"
    print "h2{margin:2.5rem 0 .5rem;font-size:1.45rem;display:flex;align-items:center;gap:.6rem}.num{display:inline-block;width:2rem;height:2rem;border-radius:50%;background:var(--accent);color:var(--bg);font-size:1.05rem;line-height:2rem;text-align:center}"
    print ".part>p.lead{margin-top:0;color:var(--muted)}h3{margin:1.8rem 0 .4rem;font-size:1.15rem;border-left:4px solid var(--accent);padding-left:.6rem}h4{margin:1rem 0 .3rem;font-size:1rem}"
    print "code,pre{font:.875rem/1.5 ui-monospace,SFMono-Regular,Menlo,Consolas,monospace}code{background:var(--surface);padding:.1rem .3rem;border-radius:.25rem}"
    print "pre{background:var(--surface);border:1px solid var(--line);border-radius:.5rem;padding:.75rem;overflow:auto;white-space:pre-wrap}"
    print ".missing,.note{color:var(--muted);font-style:italic}"
    print ".decision{border:1px solid var(--line);border-radius:.6rem;padding:.6rem 1rem;margin:.75rem 0;background:var(--surface)}.decision h4{margin:.2rem 0}.id{color:var(--accent)}"
    print ".options{margin:.3rem 0;padding-left:1.2rem}.options li{margin:.2rem 0}.tag{background:var(--accent);color:var(--bg);border-radius:.3rem;padding:0 .4rem;font-size:.8rem;font-weight:600}"
    print ".timeline{list-style:none;padding:0;margin:.5rem 0;counter-reset:s}.timeline li{position:relative;padding:0 0 .9rem 2.6rem;counter-increment:s}"
    print ".timeline li::before{content:counter(s);position:absolute;left:0;top:0;width:1.8rem;height:1.8rem;border-radius:50%;border:2px solid var(--accent);color:var(--fg);text-align:center;line-height:1.6rem;font-weight:600;background:var(--bg)}"
    print ".timeline li::after{content:\"\";position:absolute;left:.85rem;top:1.9rem;bottom:.1rem;width:2px;background:var(--line)}.timeline li:last-child::after{display:none}"
    print ".scroll{overflow-x:auto}table{border-collapse:collapse;width:100%;margin:.5rem 0}th,td{border:1px solid var(--line);padding:.4rem .6rem;text-align:left;vertical-align:top}thead th{background:var(--surface)}"
    print "figure{margin:1rem 0}figcaption{color:var(--muted);font-size:.85rem}svg{max-width:100%;height:auto}"
    print ".node{fill:var(--surface);stroke:var(--accent);stroke-width:1.5}.edge{stroke:var(--muted);stroke-width:1.5;fill:none}.arrow{fill:var(--muted)}"
    print "svg .label,svg .value{fill:var(--fg);font:13px system-ui,sans-serif;text-anchor:middle}.chart .label{text-anchor:end}.chart .value{text-anchor:start}.bar{fill:var(--accent)}"
    print ".callout{border:1px solid var(--accent);background:var(--soft);border-radius:.6rem;padding:.4rem 1rem;margin:1.25rem 0}.callout h2{margin:.5rem 0;font-size:1.1rem}"
    print "footer{margin-top:3rem;color:var(--muted);font-size:.85rem;border-top:1px solid var(--line);padding-top:.75rem}"
    print "@media print{:root{--bg:#fff;--fg:#000;--muted:#444;--surface:#fff;--soft:#fff}nav,details{display:none}main{max-width:none;padding:0}#part2{break-before:page}.decision,figure,table,.timeline li{break-inside:avoid}}"
    print "</style></head><body><main>"
    print "<header class=\"top\"><div class=\"badge\" aria-hidden=\"true\">" esc(badge) "</div><div>"
    print "<p class=\"kicker\">Plan &middot; lane " esc(lane) " &middot; revision " esc(rev) " &middot; " esc(date) "</p><h1>" inl(title) "</h1>"
    print "<p class=\"tldr\"><strong>TL;DR</strong> " (tl != "" ? inl(tl) : "<span class=\"missing\">Not given in this plan.</span>") "</p></div></header>"
    print "<nav aria-label=\"Parts\"><a href=\"#part1\">1. The plan in plain words</a><a href=\"#part2\">2. Technical detail</a></nav>"
    if (strip(sec["changes"]) != "") print "<aside class=\"callout\" aria-labelledby=\"changes\"><h2 id=\"changes\">" inl(chead) "</h2>\n" md(sec["changes"], chead) "</aside>"
    else if (rev + 0 > 1) print "<aside class=\"callout\" aria-labelledby=\"changes\"><h2 id=\"changes\">Changes since revision " (rev - 1) "</h2>\n" missing() "</aside>"
    if (issues != "") print "<aside class=\"callout\" aria-labelledby=\"coherence\"><h2 id=\"coherence\">Check before you approve</h2><ul>" issues "</ul></aside>"
    print "<section class=\"part\" id=\"part1\" aria-labelledby=\"part1-h\"><h2 id=\"part1-h\"><span class=\"num\" aria-hidden=\"true\">1</span> The plan in plain words</h2>"
    print "<p class=\"lead\">What this plan does for you, what you decide, and what could go wrong.</p>\n" p1 "</section>"
    print "<section class=\"part\" id=\"part2\" aria-labelledby=\"part2-h\"><h2 id=\"part2-h\"><span class=\"num\" aria-hidden=\"true\">2</span> Technical detail</h2>"
    print "<p class=\"lead\">How it is built, in what order, and how it is tested.</p>\n" p2 "</section>"
    print "<footer>Generated from " esc(src_name) ". The Markdown plan is the source; this page is rebuilt from it." (note != "" ? " " esc(note) : "") "</footer>"
    print "</main></body></html>"
}
