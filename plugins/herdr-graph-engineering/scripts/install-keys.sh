#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# install-keys.sh -- the keyboard shortcut for the graph panel: PREFIX then Alt+G toggles it.
# Usage: install-keys.sh [--check | --write]
#   (no flag)  print the binding and the config file it belongs in; change nothing
#   --check    change nothing: "KEYS OK <key> ..." (exit 0), else "KEYS MISSING" or
#              "KEYS UNLABELED <key> ..." (exit 1)
#   --write    append it to Herdr's config.toml, or add the missing description to a toggle
#              binding (a backup first), check it with `herdr config check`, and put the
#              backup back if the check fails
# The description is what Herdr's key help (PREFIX then ?) lists; without one the entry
# reads "custom command".
# Idempotent: when the toggle action is already bound (to any key) with a description it says
# so and writes nothing; when PREFIX then Alt+G is already used by something else it refuses.
# Herdr plugin manifests cannot declare keys, so the binding lives in the user's config.
# The config file is $HERDR_CONFIG_PATH, else ~/.config/herdr/config.toml (as Herdr reads it).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

KEY="prefix+alt+g"
ACTION="herdr-graph-engineering.graph.toggle"
LABEL="Graph: toggle panel"
CFG="${HERDR_CONFIG_PATH:-$HOME/.config/herdr/config.toml}"
write=0 check_only=0
case "${1:-}" in
"") ;;
--check) check_only=1 ;;
--write) write=1 ;;
*) usage "install-keys.sh [--check | --write]" ;;
esac
require_tools yq jq

snippet() {
    printf '[[keys.command]]\nkey = "%s"\ntype = "plugin_action"\ncommand = "%s"\ndescription = "%s"\n' "$KEY" "$ACTION" "$LABEL"
}

bound="" taken="" unlabeled=0
if [ -s "$CFG" ]; then
    json="$(yq -p=toml -o=json '.' "$CFG" 2>/dev/null)" ||
        die "cannot read $CFG; fix it first (herdr config check), nothing was changed"
    # The key already bound to the toggle action, if any.
    bound="$(jq -r --arg a "$ACTION" '[.keys.command[]? | select(.command == $a) | .key | if type == "array" then .[] else . end][0] // empty' <<<"$json")"
    # How many toggle bindings Herdr would list without a label of their own.
    unlabeled="$(jq -r --arg a "$ACTION" '[.keys.command[]? | select(.command == $a and (.description // "") == "")] | length' <<<"$json")"
    # Anything else under [keys] that already uses PREFIX then Alt+G.
    taken="$(jq -r --arg k "$KEY" --arg a "$ACTION" '
        def uses: (if type == "array" then .[] else . end) | strings | ascii_downcase == $k;
        [(.keys // {} | to_entries[] | select(.key != "command" and (.value | uses)) | .key),
         (.keys.command[]? | select(.command != $a and (.key | uses)) | "keys.command " + (.command // "?"))][0] // empty' <<<"$json")"
fi

if [ -n "$bound" ] && [ "$unlabeled" -eq 0 ]; then
    if [ "$check_only" -eq 1 ]; then
        echo "KEYS OK $bound -> $ACTION in $CFG"
    else
        echo "ALREADY BOUND $bound -> $ACTION in $CFG"
    fi
    exit 0
fi
fix="bash $HERE/install-keys.sh --write"
if [ "$check_only" -eq 1 ]; then
    if [ -n "$bound" ]; then
        echo "KEYS UNLABELED $bound -> $ACTION in $CFG (Herdr's key help shows \"custom command\")"
    else
        echo "KEYS MISSING $KEY -> $ACTION in $CFG (Herdr's key help does not list the panel)"
    fi
    if [ -z "$bound" ] && [ -n "$taken" ]; then
        echo "Fix: $KEY is already used (by $taken); bind $ACTION to another key by hand, then: herdr server reload-config"
    else
        echo "Fix: $fix   then: herdr server reload-config"
    fi
    exit 1
fi
[ -n "$bound" ] || [ -z "$taken" ] || die "$KEY is already used in $CFG (by $taken); bind $ACTION to another key by hand, nothing was changed"

if [ -n "$bound" ] && [ "$write" -eq 0 ]; then
    echo "KEYS UNLABELED $bound -> $ACTION in $CFG; add description = \"$LABEL\" to it, or run: $fix"
    exit 0
fi

if [ "$write" -eq 0 ]; then
    echo "Add this to $CFG, then run: herdr server reload-config"
    echo
    snippet
    echo
    echo "Or run: bash $HERE/install-keys.sh --write   (backs the file up and checks it)"
    exit 0
fi

require_tools herdr
mkdir -p "$(dirname "$CFG")" || die "cannot create $(dirname "$CFG")"
bak=""
if [ -e "$CFG" ]; then
    bak="$CFG.bak.$(date +%Y%m%d%H%M%S)"
    cp -p "$CFG" "$bak" || die "cannot back up $CFG, nothing was changed"
fi
# Put the config back as it was before this run.
restore() { # why
    if [ -n "$bak" ]; then
        cp -p "$bak" "$CFG" && rm -f "$bak"
        die "$1; restored $CFG from the backup$2"
    fi
    rm -f "$CFG"
    die "$1; removed the new $CFG (restored to nothing)$2"
}

if [ -n "$bound" ]; then
    # Add the description under each line that binds the toggle action.
    out="$(awk -v a="$ACTION" -v l="$LABEL" '
        { print }
        $0 ~ "^[ \t]*command[ \t]*=[ \t]*[\"\047]" a "[\"\047][ \t]*(#.*)?$" { print "description = \"" l "\"" }
    ' "$CFG"; printf x)" || die "cannot read $CFG, nothing was changed"
    printf '%s' "${out%x}" >"$CFG" || restore "cannot write $CFG" ""
    # Only the toggle bindings without a label may differ: each now has exactly this one.
    after="$(yq -p=toml -o=json '.' "$CFG" 2>/dev/null)" &&
        jq -e --argjson was "$json" --arg a "$ACTION" --arg l "$LABEL" '
            . == ($was | .keys.command |= map(if .command == $a and (.description // "") == "" then .description = $l else . end))' \
            <<<"$after" >/dev/null &&
        [ "$(grep -c '^[[:space:]]*description[[:space:]]*=' "$CFG")" -eq \
            $(($(grep -c '^[[:space:]]*description[[:space:]]*=' "$bak") + unlabeled)) ] ||
        restore "cannot add the description safely; add description = \"$LABEL\" to the $ACTION binding by hand" ""
else
    # Start on a fresh line, apart from what is there.
    sep=""
    if [ -s "$CFG" ]; then
        sep=$'\n'
        [ -n "$(tail -c1 "$CFG")" ] && sep=$'\n\n'
    fi
    {
        printf '%s' "$sep"
        snippet
    } >>"$CFG" || die "cannot write $CFG"
fi

if ! check="$(hx HERDR_CONFIG_PATH="$CFG" config check 2>&1)"; then
    restore "herdr config check failed after the change" ":
$check"
fi
if [ -n "$bound" ]; then
    echo "KEYS LABELED $bound -> $ACTION in $CFG (backup: $bak)"
else
    echo "KEYS WRITTEN $KEY -> $ACTION in $CFG${bak:+ (backup: $bak)}"
fi
echo "Load it now: herdr server reload-config"
