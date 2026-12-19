# plan-html.awk -- the default HTML view of a Markdown plan (plan-view.sh render). One fixed template:
# a header (title, lane, revision, date, one-line TL;DR), Part 1 in plain words, Part 2 technical.
# The Markdown blocks, Mermaid flowcharts and ```chart blocks are md-html.awk's (loaded first); a
# breakdown table's "Depends on" column becomes an SVG here. The page has no script and loads nothing.
# Variables: lane rev date al ad sl sd (accent and soft accent, light and dark) badge note.
# The planner's sections: references/brief-format.md, "Plan files".

function missing() { return "<p class=\"missing\">Not given in this plan.</p>\n" }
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
function timeline(body,   s) { # the first list of Steps as a numbered timeline (md-html.awk, TIMELINE)
    TIMELINE = 1; s = md(body, "Steps"); TIMELINE = 0; return s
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
