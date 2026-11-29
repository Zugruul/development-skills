# The six sample lanes of the detail view, in the shape status.sh --json gives.
def n($node; $status; $needs): {node: $node, status: $status, result: (if $status == "done" then "pass" else "" end), retries: 0, needs: $needs, when: "", retry: null, ref: "", output: "", max: 0};
def lane($name; $nodes): {lane: $name, pattern: "custom", section: "working", root: "/r", nodes: $nodes};
[ lane("panel-mermaid-view"; [n("impl"; "done"; []), n("tests"; "running"; ["impl"]), n("review"; "waiting"; ["tests"])]),
  lane("billing-export"; [n("plan"; "done"; []), n("impl"; "done"; ["plan"]) + {retries: 2}, n("docs"; "running"; ["plan"]),
    n("tests"; "failed"; ["impl"]) + {retry: {to: "impl", max: 3}},
    n("review"; "waiting"; ["tests"]) + {when: "pass", retry: {to: "impl", max: 2, on: "changes"}},
    n("sec-audit"; "waiting"; ["tests"]) + {when: "pass"},
    n("approve"; "waiting"; ["docs", "review", "sec-audit"]),
    n("post"; "waiting"; ["approve"]) + {when: "pass"}]),
  lane("review-pr-618"; [n("review"; "done"; []), n("approve"; "blocked"; ["review"]), n("post"; "waiting"; ["approve"])]),
  lane("fix-footer-wrap"; [n("impl"; "done"; []), n("tests"; "skipped"; ["impl"])]),
  lane("why-slow"; [n("investigate"; "running"; [])]),
  lane("sdk-split"; [n("api"; "done"; []), n("schema"; "done"; []), n("client"; "running"; ["api"]), n("cli"; "waiting"; ["api", "schema"])]) ]
