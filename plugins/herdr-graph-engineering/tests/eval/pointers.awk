# tests/eval/pointers.awk -- shared extractor: every ".md" pointer the model can be sent to.
#
#   awk -v skipc=0 -f pointers.awk FILE...      ->  kind \t source \t line \t target \t section
#   skipc=1 skips '#' comment lines (shell sources: a comment never enters model context).
#   skipc=2 skips '//' and '/*' comment lines the same way (TypeScript panel sources).
#
# A pointer is any `path/to/file.md` mention, optionally followed by `, "Section name"` -- the two
# forms this repository uses: [text](../../references/x.md) and `references/x.md`, "Section Name".
# The section part is empty when the mention carries no quoted hint.
BEGIN { FS = "\n" }
FNR == 1 {
    src = FILENAME
    sub(/^.*\/plugins\//, "plugins/", src)
    kind = "other"
    if      (src ~ /\/skills\//)   kind = "skill"
    else if (src ~ /\/roles\//)    kind = "role"
    else if (src ~ /\/patterns\//) kind = "pattern"
    else if (src ~ /\/panel\//)    kind = "panel"
    else if (src ~ /\/scripts\//)  kind = "script"
}
{
    if (skipc == "1" && $0 ~ /^[ \t]*#/) next
    if (skipc == "2" && ($0 ~ /^[ \t]*\/\// || $0 ~ /^[ \t]*\/\*|^[ \t]*\*/)) next
    rest = $0
    while (match(rest, /[A-Za-z0-9._\/-]+\.md/)) {
        target = substr(rest, RSTART, RLENGTH)
        rest = substr(rest, RSTART + RLENGTH)
        section = ""
        # both forms used here: `x.md`, "Section"  and  x.md, "Section"
        if (match(rest, /^[ \t]*[`'"]?[ \t]*,[ \t]*"[^"]*"/)) {
            section = substr(rest, RSTART, RLENGTH)
            sub(/^[^"]*"/, "", section)
            sub(/"$/, "", section)
        }
        gsub(/\t/, " ", section)
        gsub(/\t/, " ", target)
        gsub(/\t/, " ", src)
        printf "%s\t%s\t%d\t%s\t%s\n", kind, src, FNR, target, section
    }
}
