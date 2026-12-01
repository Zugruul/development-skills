#!/usr/bin/env bash
# section-browsercheck.sh -- sourced by run-tests.sh; do not run standalone.
# The browser-check node: its role resolves through the lookup, the documented lane graph with a
# browser-check node passes check-pattern.sh, and the router and the orchestrate references name it.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== browser-check: role, lane graph, docs =="

BC_TMP="$(mktemp -d)"
BC_REPO="$BC_TMP/repo"
git init -q -b main "$BC_REPO" && git -C "$BC_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
bc() { (cd "$BC_TMP" && XDG_CONFIG_HOME="$BC_TMP/config" bash "$PLUGIN/scripts/$1.sh" "${@:2}"); }

# the role resolves through the same lookup as every other role
role="$(XDG_CONFIG_HOME="$BC_TMP/config" bash -c '. "$1/scripts/src/common.sh"; resolve roles browser-checker "$2"' _ "$PLUGIN" "$BC_REPO" 2>&1)"
check "browser-checker: the role resolves from the plugin" "roles/browser-checker.md	plugin" "$role"
r="$(cat "$PLUGIN/roles/browser-checker.md" 2>/dev/null)"
check "browser-checker: a read role" "access: read" "$r"
check "browser-checker: the RESULT line contract" 'NODE {node} RESULT: <pass|fail|question> {output_path}' "$r"
for s in "real server template" "fixture data" "real client script" "Stub only the network layer" "127.0.0.1" "file://" "Playwright" \
    "window marker" "exact request body" "computed colour" "Nothing else changed" "timed effect" "Stop the server" \
    "end-to-end test" "controller test" "screenshot"; do
    check "browser-checker: the brief covers '$s'" "$s" "$r"
done
check "browser-checker: kind.sh reads the role as read-only" "GUARD brief" "$(bc kind --role browser-checker 2>&1)"

# the lane graph in the reference is a valid pattern with a browser-check node
ref="$PLUGIN/references/browser-check.md"
awk '/^<!-- browser-check-graph -->$/ {f=1; next} f && /^```yaml$/ {g=1; next} g && /^```$/ {exit} g' "$ref" >"$BC_TMP/graph.yaml" 2>/dev/null
check "browser-check: the reference has a lane graph" "browser-check:" "$(cat "$BC_TMP/graph.yaml")"
check "browser-check: the node uses the browser-checker role" "agent: browser-checker" "$(cat "$BC_TMP/graph.yaml")"
check "browser-check: check-pattern.sh accepts the lane graph" "PATTERN OK" "$(bc check-pattern "$BC_TMP/graph.yaml" --repo "$BC_REPO" 2>&1)"
out="$(yq -o=json '.nodes["browser-check"]' "$BC_TMP/graph.yaml" 2>/dev/null)"
check "browser-check: the node is read-only" '"access": "read"' "$out"
check "browser-check: a fail sends the lane back to the implementer" '"on": "fail"' "$out"

# the docs say when to use it
check "router: names the browser-check node" "browser-check" "$(cat "$PLUGIN/references/router.md")"
check "router: points to the reference" "browser-check.md" "$(cat "$PLUGIN/references/router.md")"
check "orchestrate: its routing step reaches the browser-check node" "router.md" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "orchestrate references: say how to add the node to a lane graph" "--pattern-file" "$(cat "$PLUGIN/references/browser-check.md")"
check "readme: names the browser-checker role" "browser-checker" "$(cat "$PLUGIN/README.md")"

rm -rf "$BC_TMP"
