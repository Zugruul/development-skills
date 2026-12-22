#!/usr/bin/env bash
# section-serversloop.sh -- sourced by run-tests.sh; do not run standalone.
# The engine loop starts the state check of the servers (servers.sh check), and waits for nothing.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SL_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SL_STATE="$SL_TMP/state/herdr-graph"
printf '{}' >"$SL_TMP/state.json"
SL_SHOP="$SL_TMP/shop"
git init -q -b main "$SL_SHOP" && git -C "$SL_SHOP" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
echo "== servers life: the engine loop starts the check =="
XDG_STATE_HOME="$SL_TMP/state" HERDR_GRAPH_SERVERS_CHECK=off bash "$PLUGIN/scripts/servers.sh" add --type ephemeral --id looped --link https://no.example.test >/dev/null
(cd "$SL_SHOP" && env -u HERDR_GRAPH_PANEL -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SL_TMP" XDG_STATE_HOME="$SL_TMP/state" \
    HERDR_GRAPH_TICK_EVERY=1800 HERDR_GRAPH_LOOP_TICK_LIMIT=1 HERDR_GRAPH_LOOP_GH_LIMIT=1 GRAPH_GH=/nonexistent bash "$PLUGIN/scripts/engine.sh" loop </dev/null >/dev/null 2>&1 &)
for _ in $(seq 200); do [ ! -s "$SL_STATE/servers-state.json" ] || break; sleep 0.2; done
check "the loop's check wrote a state" "not permitted" "$(cat "$SL_STATE/servers-state.json" 2>/dev/null)"
for _ in $(seq 50); do [ -d "$SL_STATE/servers-check/.lock" ] || break; sleep 0.1; done
stop_loops
rm -rf "${SL_TMP:?}"
