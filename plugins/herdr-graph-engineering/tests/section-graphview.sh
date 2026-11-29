#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2030,SC2031  # single quotes: jq text; one render without a renderer in a subshell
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

echo "== detail graph: the stubs run from a fresh checkout =="
# The mode git records, not the one on this disk: with core.filemode=false a chmod stays local,
# and a fresh checkout then cannot run the stub. Outside a git checkout the list is empty.
check "every stub is executable in git" "[]" "[$(git -C "$PLUGIN" ls-files -s -- 'tests/fixtures/stub-*' | awk '$1 != "100755" { print $4 }')]"

echo "== detail graph: lane data =="
printf '%b' 'when: x\nnodes:\n  impl: {agent: investigator, brief: "{idea}"}\n  review: {agent: investigator, brief: r, needs: [impl], when: pass, retry: {to: impl, max: 2, on: changes}}\n  tests: {gate: "true", needs: [review], retry: {to: impl, max: 3}}\ndone: [report]\n' >"$V_TMP/p.yaml"
vg lane new --repo "$V_REPO" --lane data --pattern-file "$V_TMP/p.yaml" --idea "an idea" --gate "npm test" >/dev/null 2>&1
V_J="$(vg status --json --repo "$V_REPO" | jq -c '.[] | select(.lane == "data")')"
check "status --json: each node's needs" '[[],["impl"],["review"]]' "$(jq -c '[.nodes[].needs]' <<<"$V_J")"
check "status --json: each node's when" '["","pass",""]' "$(jq -c '[.nodes[].when]' <<<"$V_J")"
check "status --json: each node's retry, as the pattern has it" '[null,{"to":"impl","max":2,"on":"changes"},{"to":"impl","max":3}]' "$(jq -c '[.nodes[].retry]' <<<"$V_J")"
check "status --json: the lane's gate" "npm test" "$(jq -r .gate <<<"$V_J")"
check "status --json: the last history lines" "lane created" "$(jq -r '.recent[]' <<<"$V_J")"

echo "== detail graph: step 1, the list =="
# shellcheck source=plugins/herdr-graph-engineering/scripts/src/graphview.sh
. "$PLUGIN/scripts/src/graphview.sh"
V_LANES="$(jq -nc -f "$FIX/detail/lanes.jq")"
vlane() { jq -c --arg l "$1" '.[] | select(.lane == $l)' <<<"$V_LANES"; }
vlist() { gv_list <<<"$1" | jq -r 'map(.[0]) | join("")'; }
check "the 8-node lane: one node a row, its mark on its line, the used retries on the target" \
'✓               plan
├─✓             impl ↺2
╰─│─⟳           docs
  ╰─│─✗         tests
    │ ├─·       review
    │ ╰─│─·     sec-audit
    ╰───┴─┴─·   approve
            ╰─· post' "$(vlist "$(vlane billing-export)")"
V_WANT='✓     impl
╰─⟳   tests
  ╰─· review'
check "a chain" "$V_WANT" "$(vlist "$(vlane panel-mermaid-view)")"
V_WANT='✓     review
╰─?   approve
  ╰─· post'
check "a blocked node" "$V_WANT" "$(vlist "$(vlane review-pr-618)")"
V_WANT='✓   impl
╰─○ tests'
check "a skipped node shows ○: – would read as a line" "$V_WANT" "$(vlist "$(vlane fix-footer-wrap)")"
check "one node" "⟳ investigate" "$(vlist "$(vlane why-slow)")"
check "two nodes that share one need" "4" "$(vlist "$(vlane sdk-split)" | grep -c .)"
check "each part of a list row has a style: lines grey, the mark by state" '["running","⟳"]' \
    "$(gv_list <<<"$(vlane why-slow)" | jq -c '.[] | select(.[0] == "⟳") | [.[1], .[0]]')"
check "an unknown state: the waiting mark" "· x" "$(vlist '{"nodes":[{"node":"x","status":"paused","needs":[]}]}')"

# rebuild the needs of every node from the drawn text alone
V_DECODE='
    reduce (inputs | split("") ) as $r ({rail: {}, out: []};
        ([$r | to_entries[] | select(.key % 2 == 0 and (.value | IN("✓","⟳","✗","?","○","·")))][0].key / 2) as $me
        | ($r | join("") | split(" ") | last) as $name
        | . as $s
        | ([$r | to_entries[] | select(.key % 2 == 0 and (.value | IN("├","╰","┼","┴","┤","╯"))) | $s.rail["\(.key / 2)"]] | sort) as $needs
        | .rail["\($me)"] = $name | .out += [{node: $name, needs: $needs}])
    | .out'
# 200 generated graphs, 1 to 12 nodes, up to 3 needs each (a fixed pseudo-random sequence)
V_GEN="$(jq -nc 'def next: (. * 75 + 74) % 65537;
    [ foreach range(0; 200) as $g ({s: 7};
        .s |= next | (.s % 12 + 1) as $n
        | reduce range(0; $n) as $i (. + {nodes: []};
            .s |= next | (.s % 4) as $k
            | (reduce range(0; $k) as $_ (. + {need: []}; .s |= next | if $i > 0 then .need += ["n\(.s % $i)"] else . end))
            | .nodes += [{node: "n\($i)", status: "waiting", needs: (.need | unique)}]);
        {nodes}) ]')"
V_BAD=0
while IFS= read -r g; do
    got="$(gv_list <<<"$g" | jq -r 'map(.[0]) | join("")' | jq -R -n -c "$V_DECODE | map({(.node): .needs}) | add")"
    want="$(jq -c '[.nodes[] | {(.node): (.needs | sort)}] | add' <<<"$g")"
    [ "$(jq -nS "$got == $want")" = true ] || V_BAD=$((V_BAD + 1))
done < <(jq -c '.[]' <<<"$V_GEN")
check "200 generated graphs: the drawn lines give back exactly each node's needs" "bad=0" "bad=$V_BAD"

echo "== detail graph: the shape check =="
vsafe() { if gv_safe <<<"$1"; then echo safe; else echo unsafe; fi; }
for l in panel-mermaid-view billing-export review-pr-618 fix-footer-wrap why-slow; do
    check "boxes may draw $l" "safe" "$(vsafe "$(vlane "$l")")"
done
check "sdk-split fails the shape check" "unsafe" "$(vsafe "$(vlane sdk-split)")"
check "the five-node counterexample fails it" "unsafe" "$(vsafe '{"nodes":[{"node":"n1","needs":[]},{"node":"n2","needs":["n1"]},{"node":"n3","needs":[]},{"node":"n4","needs":["n1","n3"]},{"node":"n5","needs":["n4"]}]}')"
for f in "$PLUGIN"/patterns/*.yaml; do
    j="$(yq -o=json "$f" | jq -c '{nodes: [.nodes | to_entries[] | {node: .key, needs: (.value.needs // [])}]}')"
    check "every shipped pattern passes: $(basename "$f" .yaml)" "safe" "$(vsafe "$j")"
done

echo "== detail graph: the Mermaid text =="
V_MMD="$(gv_mermaid 2 <<<"$(vlane billing-export)")"
check "left to right" "flowchart LR" "$(head -1 <<<"$V_MMD")"
check "ids of our own, quoted labels, one class per state" 'n1["✓ impl ↺2"]:::done' "$V_MMD"
check "one edge per need" "9" "$(grep -c -- '-->' <<<"$V_MMD")"
check "an edge is a plain arrow between two ids" "9" "$(grep -cE '^  n[0-9]+ --> n[0-9]+$' <<<"$V_MMD")"
check_absent "no edge label" "-->|" "$V_MMD"
check_absent "no retry line" "-.->" "$V_MMD"
V_MMD3="$(gv_mermaid 3 <<<"$(vlane billing-export)")"
check "step 3 adds a second line: the state and the condition" 'n4["· review<br/>waiting · if pass"]:::waiting' "$V_MMD3"
V_MMD="$(gv_mermaid 3 <<<'{"nodes":[{"node":"end","status":"odd","needs":[]},{"node":"a\"]b\u001b","status":"done","result":"changes","needs":["end"]}]}')"
check "a reserved word as a node name is only a label" 'n0["· end<br/>other"]:::other' "$V_MMD"
check "quotes, brackets and control characters never reach the label; changes has its own class" 'n1["✗ ab<br/>changes"]:::changes' "$V_MMD"

echo "== detail graph: the rows under it =="
check "conditions and retries are text under the graph" \
'if pass: review, sec-audit, post
↺ tests→impl max 3
↺ review→impl changes, max 2' "$(gv_under <<<"$(vlane billing-export)")"
check "no condition, no retry: nothing" "rows=0" "rows=$(gv_under <<<"$(vlane why-slow)" | grep -c .)"

echo "== detail graph: the renderer =="
V_STUB="$V_TMP/stub" && mkdir -p "$V_STUB"
export TERMAID_STUB_DIR="$V_STUB"
vreset() { gv_cleanup; gv_reset; : >"$V_STUB/calls"; printf '%s' "${1:-}" >"$V_STUB/mode"; }
vcalls() { grep -c -- '--format' "$V_STUB/calls"; }
GRAPH_MERMAID_BIN="$FIX/stub-termaid/termaid"
vreset
gv_render "$(vlane panel-mermaid-view)" 2; rc=$?
check_rc "a good render" 0 "$rc"
check "its rows are [text, style] parts" "class:done:text" "$(jq -r '.[0][][1]' <<<"$GV_ROWS")"
check "step 2 settings" "--format styled-json --no-auto-fit --gap 4 --padding-x 1 --padding-y 0" "$(cat "$V_STUB/calls")"
check "the renderer reads the Mermaid text on stdin" "flowchart LR" "$(cat "$V_STUB/input.mmd")"
gv_render "$(vlane panel-mermaid-view)" 2
check "the same text and step renders once" "calls=1" "calls=$(vcalls)"
gv_render "$(vlane panel-mermaid-view)" 3
check "step 3 settings" "--gap 4 --padding-x 2 --padding-y 0" "$(tail -1 "$V_STUB/calls")"
check "the version is read once" "versions=1" "versions=$(grep -c '^version$' "$V_STUB/calls")"

vwhy() { # mode, lane -> the reason
    vreset "$1"
    if gv_render "$(vlane "${2:-panel-mermaid-view}")" 2; then echo ok; else echo "$GV_WHY"; fi
    gv_cleanup # often run in $(...), whose cache no one else would remove
}
check "an error exit" "error" "$(vwhy exit1)"
check "output that is not JSON" "error" "$(vwhy badjson)"
check "another JSON version" "error" "$(vwhy badschema)"
check "a renderer version nobody tested" "error" "$(vwhy badversion)"
check "an untested version never renders" "calls=0" "calls=$(vcalls)"
check "output over 256 KiB" "error" "$(vwhy large)"
check "a shape that fails the check" "shape" "$(vwhy '' sdk-split)"
check "and is never rendered" "calls=0" "calls=$(vcalls)"
check "no renderer" "missing" "$(GRAPH_MERMAID_BIN=/nonexistent; vwhy '')"
V_BIG="$(jq -nc '{lane: "big", nodes: [range(0; 31) as $i | {node: "n\($i)", status: "waiting", needs: []}]}')"
vreset
if gv_render "$V_BIG" 2; then r=ok; else r="$GV_WHY"; fi
check "over 30 nodes" "error calls=0" "$r calls=$(vcalls)"
V_LONG="$(jq -nc '{lane: "long", nodes: [range(0; 20) as $i | {node: ("n\($i)" + "x" * 500), status: "waiting", needs: []}]}')"
vreset
if gv_render "$V_LONG" 2; then r=ok; else r="$GV_WHY"; fi
check "over 8 KiB of Mermaid text" "error calls=0" "$r calls=$(vcalls)"
vreset control
gv_render "$(vlane why-slow)" 2
check "control characters never leave the renderer's output" "a[2Jbcd" "$(jq -r '.[][][0]' <<<"$GV_ROWS")"
vreset hang
SECONDS=0
if gv_render "$(vlane why-slow)" 2; then r=ok; else r="$GV_WHY"; fi
took=$SECONDS
check "a hung renderer is stopped" "timeout" "$r"
check "within the time limit" "1" "$([ "$took" -le 4 ] && echo 1 || echo 0)"
check_rc "no child is left" 1 "$(pgrep -f 'sleep 29.731' >/dev/null; echo $?)"
if gv_render "$(vlane why-slow)" 2; then r=ok; else r="$GV_WHY"; fi
check "the same text and step is not tried again" "timeout calls=1" "$r calls=$(vcalls)"
gv_cleanup
unset GRAPH_MERMAID_BIN TERMAID_STUB_DIR
export GRAPH_MERMAID_BIN=/nonexistent
rm -rf "$V_TMP"
