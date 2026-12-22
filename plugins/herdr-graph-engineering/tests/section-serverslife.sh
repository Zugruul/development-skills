#!/usr/bin/env bash
# section-serverslife.sh -- sourced by run-tests.sh; do not run standalone.
# When a server leaves the graph panel: its lane closes, its worktree is gone, its end time passed. And
# a lane that gets another name keeps its servers.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SL_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SL_STATE="$SL_TMP/state/herdr-graph"
mkdir -p "$SL_TMP/plain" "$SL_TMP/wt" "$SL_TMP/a" "$SL_TMP/b"
printf '{}' >"$SL_TMP/state.json"
for r in a/shop b/blog; do git init -q -b main "$SL_TMP/$r" && git -C "$SL_TMP/$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init; done
SL_SHOP="$SL_TMP/a/shop" SL_BLOG="$SL_TMP/b/blog"
sl() { local s="$1"; shift; (cd "$SL_TMP/plain" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SL_TMP" XDG_STATE_HOME="$SL_TMP/state" \
    HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_SERVERS_CHECK=off GRAPH_GH=/nonexistent bash "$PLUGIN/scripts/$s.sh" "$@" </dev/null 2>&1); }
sl_ids() { jq -r '[.servers[] | "\(.project):\(.id):\(.lane)"] | sort | join(" ")' "$SL_STATE/servers.json"; }

echo "== servers life: a lane that closes or gets another name =="
for r in "$SL_SHOP" "$SL_BLOG"; do
    mkdir -p "$r/.git/herdr-graph"
    # small lane files: lane.sh new takes many processes, and this section needs only the names
    for l in feat other; do printf 'lane: %s\nrepo: %s\nstate: working\npattern: solo\nhistory: []\n' "$l" "$r" >"$r/.git/herdr-graph/$l.yaml"; done
    sl servers add --type local --id web --repo "$r" --lane feat >/dev/null
    sl servers add --type local --id api --repo "$r" --lane other >/dev/null
done
sl servers add --type ephemeral --id pr-1 --repo "$SL_SHOP" --lane feat >/dev/null
sl lane rename --repo "$SL_SHOP" --lane other --to renamed >/dev/null
check_eq "rename: the servers of that lane follow it, only in its repository" "blog:api:other blog:web:feat shop:api:renamed shop:pr-1:feat shop:web:feat" "$(sl_ids)"
lane_close_fixture sl "$SL_SHOP" feat >/dev/null
check_eq "close: the local server of the lane goes, in that repository only; the ephemeral one stays" "blog:api:other blog:web:feat shop:api:renamed shop:pr-1:feat" "$(sl_ids)"
out="$(sl engine close --repo "$SL_SHOP" --lane renamed --abandon --yes --text "not needed")"
check "engine.sh close --abandon closes the lane" "CLOSED renamed" "$out"
check_eq "close --abandon: its local server goes too" "blog:api:other blog:web:feat shop:pr-1:feat" "$(sl_ids)"
out="$(sl engine close --repo "$SL_BLOG" --lane other)"
check "a refused close" "NOT CLOSED" "$out"
check_eq "a refused close removes nothing" "blog:api:other blog:web:feat shop:pr-1:feat" "$(sl_ids)"

echo "== servers life: the end time and the worktree, with no engine loop =="
rm -f "${SL_STATE:?}/servers.json"
now="$(date +%s)"
sl servers add --type ephemeral --id short --until +1h --link https://no.example.test >/dev/null
sl servers add --type ephemeral --id open >/dev/null
sl servers add --type local --id tree --worktree "$SL_TMP/wt" >/dev/null
sl servers add --type local --id free >/dev/null
state() { HERDR_GRAPH_CLOCK=$1 sl servers list --json | jq -r '.servers[] | select(.id == "short") | .state'; }
check_eq "before its end: not ended" "unknown" "$(state "$now")"
check_eq "after its end: ended, with no check in between" "ended" "$(state $((now + 3700)))"
HERDR_GRAPH_CLOCK=$((now + 3700)) sl servers check >/dev/null
check_eq "an ended server stays for a day" "4" "$(jq '.servers | length' "$SL_STATE/servers.json")"
HERDR_GRAPH_CLOCK=$((now + 3700)) sl servers add --type ephemeral --id short --until +1h >/dev/null
check_eq "a new end time brings it back" "unknown" "$(state $((now + 3700)))"
HERDR_GRAPH_CLOCK=$((now + 7300 + 86400 + 60)) sl servers check >/dev/null
check_eq "a day after its end it goes; one with no end time stays" ":free: :open: :tree:" "$(sl_ids)"
rmdir "$SL_TMP/wt"
out="$(sl servers check)"
check "a local server whose worktree is gone goes, and the command says it" "REMOVED local - tree" "$out"
check_eq "one with no worktree stays" ":free: :open:" "$(sl_ids)"

rm -rf "${SL_TMP:?}"
