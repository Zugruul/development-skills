# doc-html.awk -- the default HTML view of a lane document that is not a plan (a report, guide or
# investigation; plan-view.sh render-file). One fixed layout, loaded after md-html.awk: a header, a
# pill navigation, then Part 1 in plain words (the summary card: the text before the first ## and the
# TL;DR, Summary or Outcome section; then the "What you must still do" card) and Part 2 technical (one
# card per other ## section, in the document's order). Light and dark, 920 px wide, no script.
# Variables: doc (1) kind (Report, Guide, ...) date al ad sl sd (accent and soft accent) note src_name.

function card(id, head, body,   s) { return "<section class=\"card\" id=\"" id "\" aria-labelledby=\"" id "-h\"><h2 id=\"" id "-h\">" inl(head) "</h2>\n" body "</section>\n" }
function pill(id, head) { return "<a href=\"#" id "\">" inl(head) "</a>" }

{ line[++nl] = $0 }
END {
    title = ""; ns = 0; infence = 0; pre = ""
    for (i = 1; i <= nl; i++) {
        l = line[i]
        if (l ~ /^ *(```|~~~)/) infence = !infence
        if (!infence && l ~ /^# / && title == "") { title = strip(substr(l, 3)); continue }
        if (!infence && l ~ /^## /) { head[++ns] = strip(substr(l, 4)); body[ns] = ""; continue }
        if (ns == 0) pre = pre l "\n"; else body[ns] = body[ns] l "\n"
    }
    if (title == "") title = src_name
    sumk = 0; todok = 0
    for (k = 1; k <= ns; k++) {
        h = tolower(head[k])
        if (!sumk && h ~ /^(tl;? ?dr|summary|outcome|result|in short)/) sumk = k
        else if (!todok && h ~ /(must still do|what you (must|need to|should) do|what the user must|for you to do|your (steps|actions)|next steps for you)/) todok = k
    }
    sum = (strip(pre) != "" ? md(pre, "Summary") : "") (sumk ? md(body[sumk], head[sumk]) : "")
    if (sum == "") sum = "<p class=\"missing\">This document gives no summary.</p>\n"
    nav = pill("summary", "Summary"); p1 = card("summary", "Summary", sum)
    if (todok) { nav = nav pill("todo", head[todok]); p1 = p1 card("todo", head[todok], md(body[todok], head[todok])) }
    else if (kind == "Report") { nav = nav pill("todo", "What you must still do"); p1 = p1 card("todo", "What you must still do", "<p class=\"missing\">This report lists nothing.</p>\n") }
    p2 = ""
    for (k = 1; k <= ns; k++) if (k != sumk && k != todok) { nav = nav pill("s-" k, head[k]); p2 = p2 card("s-" k, head[k], md(body[k], head[k])) }

    print "<!doctype html>\n<html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
    print "<meta name=\"generator\" content=\"herdr-graph doc-view\"><meta name=\"color-scheme\" content=\"light dark\">"
    print "<title>" esc(title) "</title>\n<style>"
    print ":root{--bg:#f6f8fa;--card:#ffffff;--fg:#1b1f24;--muted:#57606a;--surface:#f3f5f7;--line:#d0d7de;--accent:" al ";--soft:" sl ";--role:#8a4b00;--rolebg:#fff1dc;color-scheme:light dark}"
    print "@media (prefers-color-scheme: dark){:root{--bg:#0d1117;--card:#161b22;--fg:#e6edf3;--muted:#9da7b3;--surface:#1f252d;--line:#3d444d;--accent:" ad ";--soft:" sd ";--role:#ffc680;--rolebg:#3a2a12}}"
    print "*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:16px/1.6 system-ui,-apple-system,\"Segoe UI\",Roboto,sans-serif}"
    print "main{max-width:920px;margin:0 auto;padding:2rem 1.25rem 4rem}a{color:var(--accent)}"
    print "header.top{border-bottom:3px solid var(--accent);padding-bottom:1rem}.kicker{margin:0;color:var(--muted);font-size:.875rem}h1{margin:.2rem 0 0;font-size:1.9rem;line-height:1.25}"
    print "nav.pills{display:flex;flex-wrap:wrap;gap:.4rem;margin:1rem 0 1.5rem}nav.pills a{padding:.2rem .75rem;border:1px solid var(--line);border-radius:999px;background:var(--card);text-decoration:none;font-size:.875rem}"
    print ".part-label{margin:2rem 0 .5rem;color:var(--muted);font-size:.8rem;font-weight:700;letter-spacing:.06em;text-transform:uppercase}"
    print ".card{background:var(--card);border:1px solid var(--line);border-radius:.75rem;padding:.5rem 1.25rem 1rem;margin:0 0 1rem}"
    print "#summary{border-left:5px solid var(--accent);background:var(--soft)}#todo{border-left:5px solid var(--role)}"
    print "h2{margin:.6rem 0 .5rem;font-size:1.3rem}h3{margin:1.4rem 0 .4rem;font-size:1.1rem}h4{margin:1rem 0 .3rem;font-size:1rem}"
    print "ul,ol{padding-left:1.5rem}li{margin:.2rem 0}li>ul,li>ol{margin:.2rem 0}"
    print "blockquote{margin:.75rem 0;padding:.1rem 1rem;border-left:4px solid var(--line);color:var(--muted)}hr{border:0;border-top:1px solid var(--line);margin:1.5rem 0}"
    print "code,pre{font:.875rem/1.5 ui-monospace,SFMono-Regular,Menlo,Consolas,monospace}code{background:var(--surface);padding:.1rem .3rem;border-radius:.25rem}"
    print "pre{background:var(--surface);border:1px solid var(--line);border-radius:.5rem;padding:.75rem;overflow:auto}pre code{background:none;padding:0}"
    print "details.code{margin:.75rem 0}details.code summary{cursor:pointer;color:var(--accent);font-weight:600}"
    print ".scroll{overflow-x:auto;margin:.75rem 0}table{border-collapse:collapse;min-width:100%}th,td{border:1px solid var(--line);padding:.4rem .6rem;text-align:left;vertical-align:top}thead th{background:var(--surface)}"
    print ".role{display:inline-block;padding:0 .45rem;border-radius:.3rem;background:var(--rolebg);color:var(--role);font-size:.8rem;font-weight:700;letter-spacing:.03em}"
    print ".missing,.note{color:var(--muted);font-style:italic}figure{margin:1rem 0}figcaption{color:var(--muted);font-size:.85rem}svg{max-width:100%;height:auto}"
    print ".node{fill:var(--surface);stroke:var(--accent);stroke-width:1.5}.edge{stroke:var(--muted);stroke-width:1.5;fill:none}.arrow{fill:var(--muted)}"
    print "svg .label,svg .value{fill:var(--fg);font:13px system-ui,sans-serif;text-anchor:middle}.chart .label{text-anchor:end}.chart .value{text-anchor:start}.bar{fill:var(--accent)}"
    print "footer{margin-top:2rem;color:var(--muted);font-size:.85rem;border-top:1px solid var(--line);padding-top:.75rem}"
    print "@media print{:root{--bg:#fff;--card:#fff;--fg:#000;--muted:#444;--surface:#fff;--soft:#fff}nav{display:none}main{max-width:none;padding:0}details.code>pre{display:block}.card,table,figure{break-inside:avoid}}"
    print "</style></head><body><main>"
    print "<header class=\"top\"><p class=\"kicker\">" esc(kind) " &middot; " esc(src_name) " &middot; " esc(date) "</p><h1>" inl(title) "</h1></header>"
    print "<nav class=\"pills\" aria-label=\"Contents\">" nav "</nav>"
    print "<div class=\"part-label\" id=\"part1\">1 &middot; In plain words</div>\n" p1
    if (p2 != "") print "<div class=\"part-label\" id=\"part2\">2 &middot; Technical detail</div>\n" p2
    print "<footer>Generated from " esc(src_name) ". The Markdown is the source; this page is rebuilt from it." (note != "" ? " " esc(note) : "") "</footer>"
    print "</main></body></html>"
}
