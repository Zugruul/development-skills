#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# install-keys.sh -- the keyboard shortcuts of the graph plugin: PREFIX then Alt+G toggles the
# graph panel (graph.toggle), PREFIX then Alt+D toggles the data pane (graph.data-toggle).
# Usage: install-keys.sh [--check | --write]
#   (no flag)  print each missing binding and the config file it belongs in; change nothing
#   --check    change nothing: one line per binding, "KEYS OK <key> ...", "KEYS MISSING <key> ..."
#              or "KEYS UNLABELED <key> ..."; exit 0 when all are OK, else 1 with "Fix:" lines
#   --write    append each missing binding to Herdr's config.toml, or add the missing
#              description to a binding (a backup first), check it with `herdr config check`,
#              and put the backup back if the check fails
# The description is what Herdr's key help (PREFIX then ?) lists; without one the entry
# reads "custom command".
# Idempotent, per binding: when its action is already bound (to any key) with a description it
# says so and writes nothing for it; when its key is already used by something else it refuses
# that binding (exit 1) and still writes the others.
# Herdr plugin manifests cannot declare keys, so the binding lives in the user's config.
# The config file is $HERDR_CONFIG_PATH, else ~/.config/herdr/config.toml (as Herdr reads it).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/common.sh
. "$HERE/src/common.sh"
# the storage epoch fence: act on nothing in a storage this release does not know (src/epoch.sh)
epoch_guard

# The bindings, one per index: key, plugin action, the description Herdr's key help lists.
KEYS=("prefix+alt+g" "prefix+alt+d")
ACTIONS=("herdr-graph-engineering.graph.toggle" "herdr-graph-engineering.graph.data-toggle")
LABELS=("Graph: toggle panel" "Graph: toggle data pane")
WHAT=("the panel" "the data pane")
CFG="${HERDR_CONFIG_PATH:-$HOME/.config/herdr/config.toml}"
write=0 check_only=0
case "${1:-}" in
"") ;;
--check) check_only=1 ;;
--write) write=1 ;;
*) usage "install-keys.sh [--check | --write]" ;;
esac
require_tools yq jq

snippet() { # index
    printf '[[keys.command]]\nkey = "%s"\ntype = "plugin_action"\ncommand = "%s"\ndescription = "%s"\n' "${KEYS[$1]}" "${ACTIONS[$1]}" "${LABELS[$1]}"
}

json='{}'
if [ -s "$CFG" ]; then
    json="$(yq -p=toml -o=json '.' "$CFG" 2>/dev/null)" ||
        die "cannot read $CFG; fix it first (herdr config check), nothing was changed"
fi
# Per binding: BOUND (the key already bound to the action, if any), UNLAB (how many of its
# bindings Herdr would list without a label of their own), TAKEN (anything else under [keys]
# that already uses its key), STATE (ok, unlabeled, missing or taken: missing and its key used).
BOUND=() UNLAB=() TAKEN=() STATE=()
n=${#KEYS[@]} i=0 unlabeled=0 todo=0
while [ "$i" -lt "$n" ]; do
    k="${KEYS[$i]}" a="${ACTIONS[$i]}"
    BOUND[i]="$(jq -r --arg a "$a" '[.keys.command[]? | select(.command == $a) | .key | if type == "array" then .[] else . end][0] // empty' <<<"$json")"
    UNLAB[i]="$(jq -r --arg a "$a" '[.keys.command[]? | select(.command == $a and (.description // "") == "")] | length' <<<"$json")"
    TAKEN[i]="$(jq -r --arg k "$k" --arg a "$a" '
        def uses: (if type == "array" then .[] else . end) | strings | ascii_downcase == $k;
        [(.keys // {} | to_entries[] | select(.key != "command" and (.value | uses)) | .key),
         (.keys.command[]? | select(.command != $a and (.key | uses)) | "keys.command " + (.command // "?"))][0] // empty' <<<"$json")"
    if [ -n "${BOUND[$i]}" ] && [ "${UNLAB[$i]}" -eq 0 ]; then
        STATE[i]=ok
    elif [ -n "${BOUND[$i]}" ]; then
        STATE[i]=unlabeled todo=1 unlabeled=$((unlabeled + UNLAB[i]))
    elif [ -n "${TAKEN[$i]}" ]; then
        STATE[i]=taken
    else
        STATE[i]=missing todo=1
    fi
    i=$((i + 1))
done
fix="bash $HERE/install-keys.sh --write"
refusal() { # index
    echo "${KEYS[$1]} is already used in $CFG (by ${TAKEN[$1]}); bind ${ACTIONS[$1]} to another key by hand"
}

if [ "$check_only" -eq 1 ]; then
    rc=0 i=0
    while [ "$i" -lt "$n" ]; do
        case "${STATE[$i]}" in
        ok) echo "KEYS OK ${BOUND[$i]} -> ${ACTIONS[$i]} in $CFG" ;;
        unlabeled) rc=1; echo "KEYS UNLABELED ${BOUND[$i]} -> ${ACTIONS[$i]} in $CFG (Herdr's key help shows \"custom command\")" ;;
        *) rc=1; echo "KEYS MISSING ${KEYS[$i]} -> ${ACTIONS[$i]} in $CFG (Herdr's key help does not list ${WHAT[$i]})" ;;
        esac
        i=$((i + 1))
    done
    i=0
    while [ "$i" -lt "$n" ]; do
        [ "${STATE[$i]}" = taken ] &&
            echo "Fix: ${KEYS[$i]} is already used (by ${TAKEN[$i]}); bind ${ACTIONS[$i]} to another key by hand, then: herdr server reload-config"
        i=$((i + 1))
    done
    [ "$todo" -eq 1 ] && echo "Fix: $fix   then: herdr server reload-config"
    exit "$rc"
fi

if [ "$write" -eq 0 ]; then
    i=0 missing=""
    while [ "$i" -lt "$n" ]; do
        case "${STATE[$i]}" in
        ok) echo "ALREADY BOUND ${BOUND[$i]} -> ${ACTIONS[$i]} in $CFG" ;;
        unlabeled) echo "KEYS UNLABELED ${BOUND[$i]} -> ${ACTIONS[$i]} in $CFG; add description = \"${LABELS[$i]}\" to it, or run: $fix" ;;
        taken) echo "REFUSED: $(refusal "$i")" ;;
        missing) missing="$missing $i" ;;
        esac
        i=$((i + 1))
    done
    if [ -n "$missing" ]; then
        echo "Add this to $CFG, then run: herdr server reload-config"
        for i in $missing; do
            echo
            snippet "$i"
        done
        echo
        echo "Or run: $fix   (backs the file up and checks it)"
    fi
    exit 0
fi

# --write: the bindings already right, and the ones refused, change nothing.
report_rest() {
    local i=0 rc=0
    while [ "$i" -lt "$n" ]; do
        case "${STATE[$i]}" in
        ok) echo "ALREADY BOUND ${BOUND[$i]} -> ${ACTIONS[$i]} in $CFG" ;;
        taken) rc=1; echo "REFUSED: $(refusal "$i"), nothing was changed for it" >&2 ;;
        esac
        i=$((i + 1))
    done
    return "$rc"
}
if [ "$todo" -eq 0 ]; then
    report_rest
    exit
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

if [ "$unlabeled" -gt 0 ]; then
    # Add the description under each line that binds an unlabeled action, one action at a time.
    want="$json" i=0
    while [ "$i" -lt "$n" ]; do
        if [ "${STATE[$i]}" = unlabeled ]; then
            a="${ACTIONS[$i]}" l="${LABELS[$i]}"
            out="$(awk -v a="$a" -v l="$l" '
                { print }
                $0 ~ "^[ \t]*command[ \t]*=[ \t]*[\"\047]" a "[\"\047][ \t]*(#.*)?$" { print "description = \"" l "\"" }
            ' "$CFG"; printf x)" || restore "cannot read $CFG" ""
            printf '%s' "${out%x}" >"$CFG" || restore "cannot write $CFG" ""
            want="$(jq --arg a "$a" --arg l "$l" '.keys.command |= map(if .command == $a and (.description // "") == "" then .description = $l else . end)' <<<"$want")"
        fi
        i=$((i + 1))
    done
    # Only the unlabeled bindings may differ: each now has exactly its one label.
    if ! { after="$(yq -p=toml -o=json '.' "$CFG" 2>/dev/null)" &&
        jq -e --argjson want "$want" '. == $want' <<<"$after" >/dev/null &&
        [ "$(grep -c '^[[:space:]]*description[[:space:]]*=' "$CFG")" -eq \
            $(($(grep -c '^[[:space:]]*description[[:space:]]*=' "$bak") + unlabeled)) ]; }; then
        restore "cannot add the descriptions safely; add the description to each unlabeled binding by hand (install-keys.sh prints them)" ""
    fi
fi
i=0 sep=""
while [ "$i" -lt "$n" ]; do
    if [ "${STATE[$i]}" = missing ]; then
        # Start on a fresh line, apart from what is there.
        sep=""
        if [ -s "$CFG" ]; then
            sep=$'\n'
            [ -n "$(tail -c1 "$CFG")" ] && sep=$'\n\n'
        fi
        {
            printf '%s' "$sep"
            snippet "$i"
        } >>"$CFG" || restore "cannot write $CFG" ""
    fi
    i=$((i + 1))
done

if ! check="$(hx HERDR_CONFIG_PATH="$CFG" config check 2>&1)"; then
    restore "herdr config check failed after the change" ":
$check"
fi
i=0
while [ "$i" -lt "$n" ]; do
    case "${STATE[$i]}" in
    unlabeled) echo "KEYS LABELED ${BOUND[$i]} -> ${ACTIONS[$i]} in $CFG (backup: $bak)" ;;
    missing) echo "KEYS WRITTEN ${KEYS[$i]} -> ${ACTIONS[$i]} in $CFG${bak:+ (backup: $bak)}" ;;
    esac
    i=$((i + 1))
done
echo "Load it now: herdr server reload-config"
report_rest
