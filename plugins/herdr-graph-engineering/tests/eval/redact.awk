# tests/eval/redact.awk -- print each line with every document pointer replaced by <ref>.
#
# A pointer is a ".md" file mention (with its optional "#anchor") and the quoted section hint that
# follows it. Splitting a reference into per-section files moves pointers: `running.md`, "Close" becomes
# `closing/03-close.md`, "Close". What the sentence tells the model must not change, so the tools compare
# text with the pointer targets taken out. Everything outside a pointer still has to match.
{
    s = $0
    while (match(s, /[A-Za-z0-9_./-]*\.md(#[A-Za-z0-9_-]+)?/)) {
        s = substr(s, 1, RSTART - 1) "<ref>" substr(s, RSTART + RLENGTH)
    }
    # the hint that belongs to a pointer: `x.md`, "Section" | (x.md, "Section") | x.md: "Section"
    while (match(s, /<ref>`?[,:] ?"[^"]*"/)) {
        s = substr(s, 1, RSTART - 1) "<ref>" substr(s, RSTART + RLENGTH)
    }
    print s
}
