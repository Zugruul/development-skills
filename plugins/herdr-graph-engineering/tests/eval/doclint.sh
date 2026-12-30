#!/usr/bin/env bash
# tests/eval/doclint.sh -- every pointer the model can be sent to must land on a real file and a real
# heading; no reference file may sit unreferenced; skill descriptions stay short.
#
#   doclint.sh [PLUGIN-DIR]
#
# A POINTER is a ".md" mention that instructs a read: one carrying a section hint (`running.md`,
# "Listen and check"), one written as a path into the plugin (references/... roles/... patterns/...
# skills/... docs/...), or one naming a section file by its own folder (`running/03-listen-and-check.md`
# -- no hint, the file is the section). A bare generated name (a lane's notes.md, a brief's bf.brief.md)
# is not a pointer: it names a runtime artifact, so it is counted as info, never a failure.
#
# Checks:
#   POINTER      a pointer's file exists
#   HEADING      a hinted pointer's section matches a heading in that file (case- and markup-insensitive).
#                A bolded name at the head of a line or list item (`**Question dialogs.** ...`) is a
#                heading too: these documents mark a sub-section that way and pointers name it.
#   ORPHAN       a references/**.md no model-context source names -- nothing loads it
#   SKILL-PATH   a skill that names a reference file names it by a path that opens from the skill's own
#                folder (`../../references/router.md`): "Paths are relative to this SKILL.md", so a bare
#                `router.md` or `running/03-listen-and-check.md` sends the reader to a file that is not there
#   DESCRIPTION  a skill description is present, has no angle brackets, holds no colon and a space, and
#                is at most 150 characters
#
# A reference counts as named when any scanned source carries its file name, with or without a path and
# with or without a hint: the model reaches a section file by finding its name. Comments never count
# (they do not enter model context), which is why panel and shell sources are scanned with skipc.
#
# Fails before the reference split (hints naming a topic buried inside a monolith section, long
# descriptions), passes after it. Read-only. bash 3.2 safe. Exit 0 clean, 1 with failures listed.
set -eu
PLUGIN="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
HERE="$(cd "$(dirname "$0")" && pwd)"
MAX_DESC=150

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT
fail_count=0
fail() { fail_count=$((fail_count + 1)); printf 'FAIL %s\n' "$*"; }
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' \
    | sed -e 's/[*`"]//g' -e 's/[[:space:]]\{1,\}/ /g' -e 's/^ //' -e 's/ $//'; }

# --- pointers, collected with plugin-relative paths so the report carries no machine-specific path ---
(
    cd "$PLUGIN"
    # model-authored text: skills, roles, patterns and the references themselves (a reference may send
    # the model to another one), all scanned whole
    find skills roles patterns references -type f \( -name '*.md' -o -name '*.yaml' \) 2>/dev/null \
        | sort | tr '\n' '\0' \
        | xargs -0 awk -v skipc=0 -f "$HERE/pointers.awk" 2>/dev/null || true
    if [ -d panel/src ]; then
        find panel/src -type f \( -name '*.ts' -o -name '*.tsx' \) | sort | tr '\n' '\0' \
            | xargs -0 awk -v skipc=2 -f "$HERE/pointers.awk" 2>/dev/null || true
    fi
    awk -v skipc=1 -f "$HERE/pointers.awk" scripts/*.sh 2>/dev/null || true
    if [ -d scripts/src ]; then
        find scripts/src -type f -name '*.sh' | sort | tr '\n' '\0' \
            | xargs -0 awk -v skipc=1 -f "$HERE/pointers.awk" 2>/dev/null || true
    fi
) >"$TMP/pointers.tsv"

# resolve TARGET SOURCE_PATH -> a plugin-relative path, when that file exists
resolve() {
    t="$1"
    from="$2"
    t="${t#/}"
    if [ -f "$PLUGIN/$t" ]; then printf '%s\n' "$t"; return 0; fi
    cand="$(dirname "$from")/${t#./}"
    if [ -f "$PLUGIN/$cand" ]; then printf '%s\n' "${cand#./}"; return 0; fi
    for d in references roles patterns docs skills; do
        [ -f "$PLUGIN/$d/$t" ] || continue
        printf '%s/%s\n' "$d" "$t"
        return 0
    done
    [ -f "$PLUGIN/skills/$t/SKILL.md" ] && { printf 'skills/%s/SKILL.md\n' "$t"; return 0; }
    # a path built by the shell (`printf '%s/references/x.md' "$PLUGIN_ROOT"`) leaves a fragment in
    # front of the real directory name: retry from that name, so the pointer is still checked
    for d in references roles patterns docs skills; do
        case "$t" in
            *"/$d/"*)
                tail_part="${t#*"/$d/"}"
                [ -f "$PLUGIN/$d/$tail_part" ] || continue
                printf '%s/%s\n' "$d" "$tail_part"
                return 0
                ;;
        esac
    done
    return 1
}

# a read instruction, not a generated artifact name
is_pointer() {
    case "$1" in
        references/* | roles/* | patterns/* | docs/* | skills/*) return 0 ;;
        */references/* | ./*) return 0 ;;
    esac
    # a section file named by its own folder (`running/03-listen-and-check.md`): that folder is one of
    # the split documents, so the mention sends a read and its file must exist. One level only, and a
    # name that starts with a word character: `/x/r.md` and `~/.config/herdr-graph/reports/a.md` are a
    # runtime path, not a reference.
    case "$1" in
        */*/*) ;;
        [A-Za-z0-9_]*/[A-Za-z0-9_]*.md) [ -d "$PLUGIN/references/${1%%/*}" ] && return 0 ;;
    esac
    [ -n "$2" ]
}

# names_reference TARGET: the mention means a file of references/ (by its path below that folder, or a
# section file by its name alone), whatever folder is written in front of it. Builtins only: it runs for
# every mention of a skill
ref_names=" $(cd "$PLUGIN" && find references -type f -name '*.md' 2>/dev/null | sed 's|.*/||' | tr '\n' ' ')"
names_reference() {
    case "$1" in
        references/* | */references/*) [ -f "$PLUGIN/references/${1##*references/}" ] ;;
        */*) [ -f "$PLUGIN/references/${1#./}" ] ;;
        *) case "$ref_names" in *" $1 "*) return 0 ;; esac; return 1 ;;
    esac
}

# outside_label SRC LINE TARGET: the line names TARGET outside the label of a link: in
# `[router.md](../../references/router.md)` the reader opens the link's target, not its label
outside_label() {
    sed -n -e "$2{s/\\[[^]]*\\](/(/g;p;}" "$PLUGIN/$1" \
        | grep -qE "(^|[^A-Za-z0-9._/-])$(printf '%s' "$3" | sed 's/\./\\./g')"
}

checked=0
bare=0
: >"$TMP/named"
while IFS=$'\t' read -r _kind src line target hint; do
    [ -n "${target:-}" ] || continue
    printf '%s\n' "${target##*/}" >>"$TMP/named"
    case "$src" in
        skills/*/*)
            own="${src#skills/}"
            own="skills/${own%%/*}"
            if [ ! -f "$PLUGIN/$own/$target" ] && names_reference "$target" \
                && outside_label "$src" "$line" "$target"; then
                fail "SKILL-PATH $src:$line names $target, which does not open from $own/ (write ../../references/...)"
            fi
            ;;
    esac
    if ! is_pointer "$target" "$hint"; then
        bare=$((bare + 1))
        continue
    fi
    checked=$((checked + 1))
    found="$(resolve "$target" "$src" || true)"
    if [ -z "$found" ]; then
        fail "POINTER $src:$line names $target, which is not a file in this plugin"
        continue
    fi
    [ -n "$hint" ] || continue
    case "$hint" in
        [Ss]ection\ * | \#*) continue ;;   # "section 6" style hints count as a number, not a heading
    esac
    h="$(lower "$hint")"
    {
        grep '^#' "$PLUGIN/$found" || true
        # a bolded name leading a line or list item is how these documents mark a sub-section
        sed -nE -e 's/^([-*][[:space:]]+)?\*\*([^*]+)\*\*.*/\2/p' "$PLUGIN/$found"
    } | while IFS= read -r hl; do lower "$hl"; done >"$TMP/headings"
    if ! grep -qF -- "$h" "$TMP/headings"; then
        fail "HEADING $src:$line points at $target, \"$hint\" -- no heading of $found matches it"
    fi
done <"$TMP/pointers.tsv"

# --- orphans: a reference file nothing points at is dead weight ---
orphans=0
refs=0
while IFS= read -r ref; do
    refs=$((refs + 1))
    rel="${ref#"$PLUGIN"/}"
    grep -qxF -- "${ref##*/}" "$TMP/named" || {
        fail "ORPHAN $rel is named by no skill, role, pattern, reference, panel or script"
        orphans=$((orphans + 1))
    }
done < <(find "$PLUGIN/references" -name '*.md' | sort)

# --- descriptions: always in model context, so one routing sentence each ---
desc_total=0
longest=0
skills=0
while IFS= read -r skill; do
    skills=$((skills + 1))
    rel="${skill#"$PLUGIN"/}"
    value="$(awk '
        NR == 1 && /^---[ \t]*$/ { infm = 1; next }
        infm && /^---[ \t]*$/ { exit }
        infm && /^description:/ { want = 1; sub(/^description:[ \t]*/, ""); print; next }
        infm && want && /^[a-zA-Z0-9_-]+:/ { exit }
        infm && want { print }
    ' "$skill" | sed -e '/^[>|][-+]?[ \t]*$/d')"
    [ -n "${value//[[:space:]]/}" ] || fail "DESCRIPTION $rel has no description"
    case "$value" in
        *\<* | *\>*) fail "DESCRIPTION $rel has an angle bracket (Codex rejects it)" ;;
    esac
    # A plain YAML scalar cannot hold a colon and a space: the client's parser reads the rest as a
    # second key, the front matter stops there, and the skill never loads. No description here is a
    # block scalar, so a colon and a space is always this mistake.
    if ! grep -qE '^description:[ \t]*[>|]' "$skill"; then
        case "$value" in
            *": "*) fail "DESCRIPTION $rel holds a colon and a space, so its front matter is not one scalar and the skill never loads" ;;
        esac
    fi
    len=${#value}
    desc_total=$((desc_total + len))
    [ "$len" -le "$MAX_DESC" ] || fail "DESCRIPTION $rel is $len characters, over the $MAX_DESC limit"
    [ "$len" -le "$longest" ] || longest=$len
done < <(find "$PLUGIN/skills" -name SKILL.md | sort)

printf '\npointers: %s checked (%s artifact-name mentions ignored)   references: %s files, %s orphaned\n' \
    "$checked" "$bare" "$refs" "$orphans"
printf 'descriptions: %s skills, %s characters total, longest %s (limit %s)\n' \
    "$skills" "$desc_total" "$longest" "$MAX_DESC"

if [ "$fail_count" -ne 0 ]; then
    printf 'DOCLINT %s failure(s)\n' "$fail_count"
    exit 1
fi
printf 'DOCLINT ok\n'
