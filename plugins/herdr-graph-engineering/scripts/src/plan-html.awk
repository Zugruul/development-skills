# plan-html.awk -- the default HTML view of a Markdown plan (plan-view.sh render): a header (title,
# lane, revision, date, the TL;DR box), then every ## section the plan has, in its own order, with its
# own heading. No section is required and a missing one is left out. Known headings get their own look:
# TL;DR (the box; else the first paragraph, else no box), Decisions (cards), Steps (a timeline), Risks,
# Breakdown ("Depends on" column -> an SVG), Changes since revision (a callout). The Markdown blocks,
# Mermaid flowcharts, charts, checklists and images are md-html.awk's (loaded first). No script.
# Variables: lane rev date al ad sl sd (accent and soft accent, light and dark) badge note.
# The planner's sections: references/brief-format.md, "Plan files".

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
        s = s "<div class=\"decision\"><h3>" (id != "" ? "<span class=\"id\">" esc(id) "</span> " : "") inl(topic) "</h3><ol class=\"options\">" recs others "</ol></div>\n"
    }
    return s md(other, "Decisions")
}
function timeline(body, head, how,   s) { # the first list of a section as a numbered timeline (md-html.awk, TIMELINE)
    TIMELINE = how; s = md(body, head); TIMELINE = 0; return s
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
function firstpara(body,   L, n, i, p) { # the first plain paragraph of a body, "" when it starts with no paragraph
    n = split(body, L, "\n"); p = ""
    for (i = 1; i <= n; i++) {
        if (strip(L[i]) == "") { if (p != "") break; continue }
        if (L[i] ~ /^ *(```|~~~|#|\||>|[-*+][ \t]|[0-9]+[.)][ \t])/) { if (p != "") break; return "" }
        p = p (p == "" ? "" : " ") strip(L[i]); FP_END = i
    }
    return p
}
{ line[++nl] = $0 }
BEGIN { h3 = 1 }
END {
    infence = 0; title = ""; ns = 0; pre = ""; tk = 0; ck = 0
    for (i = 1; i <= nl; i++) {
        l = line[i]
        if (l ~ /^ *(```|~~~)/) infence = !infence
        if (!infence && l ~ /^# / && title == "") { title = strip(substr(l, 3)); continue }
        if (!infence && l ~ /^## /) {
            head[++ns] = strip(substr(l, 4)); k = tolower(head[ns]); kind[ns] = ""
            if (k ~ /^tl;? ?dr/ && !tk) { kind[ns] = "tldr"; tk = ns }
            else if (k ~ /^(decisions?|what you decide)/) kind[ns] = "decisions"
            else if (k ~ /breakdown|^lanes/) kind[ns] = "breakdown"
            else if (k ~ /^(steps|timeline)/) kind[ns] = "steps"
            else if (k ~ /^(action items|next steps|rollout|phases)/) kind[ns] = "ordered"
            else if (k ~ /^risks?/) kind[ns] = "risks"
            else if (k ~ /^changes since revision/ && !ck) { kind[ns] = "changes"; ck = ns }
            continue
        }
        if (ns == 0) { pre = pre l "\n"; continue }
        body[ns] = body[ns] l "\n"; if (kind[ns] !~ /^(decisions|changes)$/) alltext = alltext " " l
    }
    if (title == "") title = lane " plan"
    # the TL;DR box: the TL;DR section, else the first paragraph (out of the text before the first ##)
    tl = ""
    if (tk) { tl = body[tk]; gsub(/(^|\n)[ \t]*[-*][ \t]+/, "\n", tl); gsub(/\n+/, " ", tl); tl = strip(tl) }
    if (tl == "") { FP_END = 0; tl = firstpara(pre)
        if (tl != "") { n = split(pre, T, "\n"); pre = ""; for (i = FP_END + 1; i <= n; i++) pre = pre T[i] "\n" } }
    for (k = 1; tl == "" && k <= ns; k++) if (kind[k] != "changes" && strip(body[k]) != "") tl = firstpara(body[k])

    out = ""; nav = ""
    if (strip(pre) != "") out = "<section class=\"sec\" aria-label=\"Introduction\">\n" md(pre, title) "</section>\n"
    for (k = 1; k <= ns; k++) {
        if (k == tk || k == ck || strip(body[k]) == "") continue
        b = body[k]; t = kind[k]
        if (t == "decisions") h = decisions(b)
        else if (t == "steps") h = timeline(b, head[k], 1)
        else if (t == "ordered") h = timeline(b, head[k], 2)
        else if (t == "breakdown") h = md(b, head[k]) deps(b)
        else h = md(b, head[k])
        nav = nav "<a href=\"#s-" k "\">" inl(head[k]) "</a>"
        out = out "<section class=\"sec" (t != "" ? " " t : "") "\" id=\"s-" k "\" aria-labelledby=\"s-" k "-h\"><h2 id=\"s-" k "-h\">" inl(head[k]) "</h2>\n" h "</section>\n"
    }

    # coherence: a decision named elsewhere that the Decisions section does not hold
    t = " " alltext " "; delete seen
    while (match(t, /[^A-Za-z0-9]S[0-9]+[^A-Za-z0-9]/)) {
        id = substr(t, RSTART + 1, RLENGTH - 2); t = substr(t, RSTART + RLENGTH - 1)
        if (ndef && !(id in defined) && !(id in seen)) { seen[id] = 1; issues = issues "<li>The plan names decision <strong>" id "</strong>, but the Decisions section does not hold it.</li>" }
    }

    print "<!doctype html>\n<html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
    print "<meta name=\"generator\" content=\"herdr-graph plan-view\"><meta name=\"color-scheme\" content=\"light dark\">"
    print "<title>" esc(title) "</title>\n<style>"
    print ":root{--bg:#ffffff;--fg:#1b1f24;--muted:#57606a;--surface:#f6f8fa;--line:#d0d7de;--accent:" al ";--soft:" sl ";--role:#8a4b00;--rolebg:#fff1dc;color-scheme:light dark}"
    print "@media (prefers-color-scheme: dark){:root{--bg:#0f1419;--fg:#e6edf3;--muted:#9da7b3;--surface:#161b22;--line:#3d444d;--accent:" ad ";--soft:" sd ";--role:#ffc680;--rolebg:#3a2a12}}"
    print "*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:16px/1.6 system-ui,-apple-system,\"Segoe UI\",Roboto,sans-serif}"
    print "main{max-width:52rem;margin:0 auto;padding:2rem 1.25rem 4rem}a{color:var(--accent)}"
    print "header.top{display:flex;gap:1rem;align-items:flex-start;border-bottom:3px solid var(--accent);padding-bottom:1.25rem}"
    print ".badge{flex:none;width:3rem;height:3rem;border-radius:.75rem;background:var(--accent);color:var(--bg);font:700 1.5rem/3rem system-ui,sans-serif;text-align:center}"
    print ".kicker{margin:0;color:var(--muted);font-size:.875rem}h1{margin:.1rem 0 .5rem;font-size:1.9rem;line-height:1.25}"
    print ".tldr{margin:0;padding:.6rem .9rem;background:var(--soft);border-radius:.5rem}.tldr strong{color:var(--fg)}"
    print "nav{display:flex;flex-wrap:wrap;gap:.4rem;margin:1rem 0;font-size:.875rem}nav a{padding:.15rem .7rem;border:1px solid var(--line);border-radius:999px;text-decoration:none}"
    print "h2{margin:2rem 0 .5rem;font-size:1.3rem;border-left:4px solid var(--accent);padding-left:.6rem}h3{margin:1.2rem 0 .4rem;font-size:1.1rem}h4{margin:1rem 0 .3rem;font-size:1rem}"
    print ".sec.risks{border-left:4px solid var(--role);background:var(--rolebg);border-radius:.5rem;padding:.1rem 1rem .4rem;margin-top:1.5rem}.sec.risks h2{border:0;padding:0;margin-top:.6rem}"
    print "code,pre{font:.875rem/1.5 ui-monospace,SFMono-Regular,Menlo,Consolas,monospace}code{background:var(--surface);padding:.1rem .3rem;border-radius:.25rem}"
    print "pre{background:var(--surface);border:1px solid var(--line);border-radius:.5rem;padding:.75rem;overflow:auto;white-space:pre-wrap}"
    print ".missing,.note{color:var(--muted);font-style:italic}" VISUALS
    print ".decision{border:1px solid var(--line);border-radius:.6rem;padding:.6rem 1rem;margin:.75rem 0;background:var(--surface)}.decision h3{margin:.2rem 0}.id{color:var(--accent)}"
    print ".options{margin:.3rem 0;padding-left:1.2rem}.options li{margin:.2rem 0}.tag{background:var(--accent);color:var(--bg);border-radius:.3rem;padding:0 .4rem;font-size:.8rem;font-weight:600}"
    print ".scroll{overflow-x:auto}table{border-collapse:collapse;width:100%;margin:.5rem 0}th,td{border:1px solid var(--line);padding:.4rem .6rem;text-align:left;vertical-align:top}thead th{background:var(--surface)}"
    print "figure{margin:1rem 0}figcaption{color:var(--muted);font-size:.85rem}svg{max-width:100%;height:auto}"
    print ".node{fill:var(--surface);stroke:var(--accent);stroke-width:1.5}.edge{stroke:var(--muted);stroke-width:1.5;fill:none}.arrow{fill:var(--muted)}"
    print "svg .label,svg .value{fill:var(--fg);font:13px system-ui,sans-serif;text-anchor:middle}.chart .label{text-anchor:end}.chart .value{text-anchor:start}.bar{fill:var(--accent)}"
    print ".callout{border:1px solid var(--accent);background:var(--soft);border-radius:.6rem;padding:.4rem 1rem;margin:1.25rem 0}.callout h2{margin:.5rem 0;font-size:1.1rem}"
    print "footer{margin-top:3rem;color:var(--muted);font-size:.85rem;border-top:1px solid var(--line);padding-top:.75rem}"
    print "@media print{:root{--bg:#fff;--fg:#000;--muted:#444;--surface:#fff;--soft:#fff}nav,details{display:none}main{max-width:none;padding:0}.decision,figure,table,.timeline li{break-inside:avoid}}"
    print "</style></head><body><main>"
    print "<header class=\"top\"><div class=\"badge\" aria-hidden=\"true\">" esc(badge) "</div><div>"
    print "<p class=\"kicker\">Plan &middot; lane " esc(lane) " &middot; revision " esc(rev) " &middot; " esc(date) "</p><h1>" inl(title) "</h1>"
    if (tl != "") print "<p class=\"tldr\"><strong>TL;DR</strong> " inl(tl) "</p>"
    print "</div></header>"
    if (nav != "") print "<nav aria-label=\"Sections\">" nav "</nav>"
    if (ck && strip(body[ck]) != "") print "<aside class=\"callout\" aria-labelledby=\"changes\"><h2 id=\"changes\">" inl(head[ck]) "</h2>\n" md(body[ck], head[ck]) "</aside>"
    if (issues != "") print "<aside class=\"callout\" aria-labelledby=\"coherence\"><h2 id=\"coherence\">Check before you approve</h2><ul>" issues "</ul></aside>"
    printf "%s", out
    print "<footer>Generated from " esc(src_name) ". The Markdown plan is the source; this page is rebuilt from it." (note != "" ? " " esc(note) : "") "</footer>"
    print "</main></body></html>"
}
