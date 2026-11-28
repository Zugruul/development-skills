#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: jq text
# section-graphview.sh -- sourced by run-tests.sh; do not run standalone.
# The graph of the detail view: the lane data it needs, the step 1 list (every name and edge),
# the shape check, the Mermaid text, the rows under the graph and the box renderer, against
# the stub termaid. No real renderer, no network.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

V_TMP="$(mktemp -d)"
V_REPO="$V_TMP/repo"
git init -q -b main "$V_REPO" && git -C "$V_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf '{}' >"$V_TMP/state.json"
vg() { local s="$1"; shift; (cd "$V_REPO" && env -u HERDR_PANE_ID XDG_CONFIG_HOME="$V_TMP/config" XDG_STATE_HOME="$V_TMP/xdg" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$V_TMP" HERDR_ENV=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }

echo "== detail graph: lane data =="
printf '%b' 'when: x\nnodes:\n  impl: {agent: investigator, brief: "{idea}"}\n  review: {agent: investigator, brief: r, needs: [impl], when: pass, retry: {to: impl, max: 2, on: changes}}\n  tests: {gate: "true", needs: [review], retry: {to: impl, max: 3}}\ndone: [report]\n' >"$V_TMP/p.yaml"
vg lane new --repo "$V_REPO" --lane data --pattern-file "$V_TMP/p.yaml" --idea "an idea" --gate "npm test" >/dev/null 2>&1
V_J="$(vg status --json --repo "$V_REPO" | jq -c '.[] | select(.lane == "data")')"
check "status --json: each node's needs" '[[],["impl"],["review"]]' "$(jq -c '[.nodes[].needs]' <<<"$V_J")"
check "status --json: each node's when" '["","pass",""]' "$(jq -c '[.nodes[].when]' <<<"$V_J")"
check "status --json: each node's retry, as the pattern has it" '[null,{"to":"impl","max":2,"on":"changes"},{"to":"impl","max":3}]' "$(jq -c '[.nodes[].retry]' <<<"$V_J")"
check "status --json: the lane's gate" "npm test" "$(jq -r .gate <<<"$V_J")"
check "status --json: the last history lines" "lane created" "$(jq -r '.recent[]' <<<"$V_J")"
