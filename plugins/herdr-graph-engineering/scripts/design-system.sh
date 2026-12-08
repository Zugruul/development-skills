#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# design-system.sh -- which design system does a repository carry? (the ui-researcher role)
# Usage: design-system.sh [--repo DIR]
# Looks, to a depth of 4 and never in node_modules, vendor, dist, build or .git, for:
#   tokens     a design tokens file (tokens.json, *.tokens.json, a design-tokens/ or tokens/ folder)
#   theme      a theme file (theme.ts|js|json|css|scss, *.theme.*)
#   docs       DESIGN.md, design-system.md, a design-system/ folder
#   storybook  a .storybook/ folder
#   tailwind   tailwind.config.*
#   shadcn     components.json (shadcn/ui)
#   public     a public system in a package.json (Material UI, Fluent, Carbon, Primer, Chakra UI,
#              Ant Design, Radix, Mantine, Bootstrap, Style Dictionary)
# Prints one line per find: FOUND TAB <kind> TAB <path or name>, paths relative to DIR.
# A find is a candidate, not a decision: the role reads it and records the design system it follows.
# Nothing found: NONE: ask the user ... and exit 3. Exit codes: 0 found, 2 usage, 3 none found.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"

USAGE="design-system.sh [--repo DIR]"
repo="."
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
        *) usage "$USAGE" ;;
    esac
done
require_tools jq
repo="$(cd "$repo" 2>/dev/null && pwd)" || die "no such directory: $repo" 2

# every file and folder the walk may see, relative to the repository
walk() {
    (cd "$repo" && find . -maxdepth 4 \( -name node_modules -o -name vendor -o -name dist -o -name build -o -name .git \) -prune -o -print 2>/dev/null) |
        sed 's#^\./##' | grep -v '^\.$' | LC_ALL=C sort
}
paths="$(walk)"
base_of() { sed 's#.*/##'; }

out=""
add() { out="$out$(printf 'FOUND\t%s\t%s' "$1" "$2")"$'\n'; }
while IFS= read -r p; do
    [ -n "$p" ] || continue
    b="$(base_of <<<"$p")"
    if [ -d "$repo/$p" ]; then
        case "$b" in
            .storybook) add storybook "$p" ;;
            design-tokens | tokens) add tokens "$p" ;;
            design-system) add docs "$p" ;;
        esac
        continue
    fi
    case "$b" in
        tokens.json | *.tokens.json | tokens.yaml | tokens.yml) add tokens "$p" ;;
        theme.ts | theme.js | theme.json | theme.css | theme.scss | *.theme.ts | *.theme.js | *.theme.json | *.theme.css) add theme "$p" ;;
        DESIGN.md | design-system.md) add docs "$p" ;;
        tailwind.config.*) add tailwind "$p" ;;
        components.json) add shadcn "$p" ;;
    esac
done <<<"$paths"

# public systems named in any package.json the walk saw
PUBLIC='@mui/material=Material UI
@material/web=Material Web
@fluentui/=Fluent
@carbon/=Carbon
@primer/=Primer
@chakra-ui/=Chakra UI
antd=Ant Design
@radix-ui/=Radix
@mantine/=Mantine
bootstrap=Bootstrap
style-dictionary=Style Dictionary'
deps="$(grep -E '(^|/)package\.json$' <<<"$paths" | while IFS= read -r p; do
    jq -r '[(.dependencies // {}), (.devDependencies // {}), (.peerDependencies // {})] | add | keys[]' "$repo/$p" 2>/dev/null
done | LC_ALL=C sort -u)"
seen=" "
while IFS= read -r line; do
    key="${line%%=*}" name="${line#*=}"
    case "$seen" in *" $name "*) continue ;; esac
    hit="$(while IFS= read -r d; do
        case "$key" in
            (*/) case "$d" in ("$key"*) printf '%s\n' "$d"; break ;; esac ;;
            (*) [ "$d" = "$key" ] && { printf '%s\n' "$d"; break; } ;;
        esac
    done <<<"$deps")"
    if [ -n "$hit" ]; then
        add public "$name ($hit)"
        seen="$seen$name "
    fi
done <<<"$PUBLIC"

if [ -z "$out" ]; then
    printf 'NONE: ask the user which project or design system to follow (nothing found in %s)\n' "$repo"
    exit 3
fi
printf '%s' "$out"
