#!/usr/bin/env bash
# src/pattern.sh -- sourced after src/common.sh; not run by itself.
# The pattern language: five node types (agent, gate, human, pr: draft, and the generic step:
# run: agent | command | wait | user, with check, timeout, shell, open, ask and the snapshot
# presets; references/steps.md) and three edge kinds (needs, when, retry with an optional max; no
# default limit). No expressions. One condition on the lane, not on a result: top-level `optional` lists inputs a lane may leave out (an unset
# one reads "none"), and a node with `input: <name>` runs only when the lane has that input
# (ready.sh: SKIP <node> (input <name> not given); the engine records it as a skip by when). A node
# may be marked after_merge: true: it starts only once the lane's pull request merged (hotfix's
# assert), and a node before the merge never needs one after it.
#   pattern_problems JSON REPO -> one problem per line on stdout, nothing when valid

# shellcheck disable=SC2016  # $p and $n are jq variables
# jq: every problem of a pattern, one string each. Roles are checked by the caller.
# Inside: a cycle check over needs (Kahn), and every {placeholder} must be an input, an optional
# input, idea, gate or output_path.
PATTERN_JQ='
. as $p
| def nodes: ($p.nodes // {});
  def names: (nodes | if type == "object" then keys else [] end);
  def declared: [($p.inputs, $p.optional) | arrays | .[] | strings] + ["idea"];
  def cond_problems($n; $w): if type != "object" then "node \($n): \($w): a condition is one of file, port, process_gone, cmd, json"
      else ([("file", "port", "process_gone", "cmd", "json")] | map(select(. as $k | $p.nodes[$n][$w] | has($k))) | length) as $c
      | if $c != 1 then "node \($n): \($w): a condition is one of file, port, process_gone, cmd, json"
        else (keys - ["file", "port", "process_gone", "cmd", "json", "size_min", "sha256", "shell", "key", "equals"] | .[] | "node \($n): \($w): unknown key \(.)"),
          (if has("json") and ((has("key") and has("equals")) | not) then "node \($n): \($w): json needs key and equals" else empty end),
          (if has("size_min") and ((.size_min | type) != "number" or .size_min < 0) then "node \($n): \($w): size_min is a number of bytes" else empty end),
          (if has("sha256") and ((.sha256 | type) != "string" or (.sha256 | test("^[0-9a-fA-F]{64}$") | not)) then "node \($n): \($w): sha256 is 64 hex digits" else empty end),
          (if has("shell") and (.shell | IN("bash", "powershell") | not) then "node \($n): \($w): shell must be bash or powershell" else empty end)
        end end;
  def step_keys: ["run", "role", "brief", "access", "cmd", "shell", "until", "timeout", "open", "ask", "check", "preset", "paths", "kind", "kind_rule", "needs", "when", "retry", "input"];
[
  (if (.when | type) != "string" or (.when | length) == 0 then "when: required, one sentence saying when the router picks this pattern" else empty end),
  (if has("inputs") and ((.inputs | type) != "array" or any(.inputs[]; type != "string")) then "inputs: must be a list of names" else empty end),
  (if has("optional") and ((.optional | type) != "array" or any(.optional[]; type != "string")) then "optional: must be a list of names" else empty end),
  (keys - ["when", "inputs", "optional", "nodes", "done"] | .[] | "unknown top-level key: \(.)"),
  (if (nodes | type) != "object" or (nodes | length) == 0 then "nodes: at least one node" else empty end),
  (nodes | to_entries[] | .key as $n | .value as $v |
    (if ($n | test("^[a-z][a-z0-9-]{0,15}$") | not) then "node \($n): name must match [a-z][a-z0-9-]{0,15}" else empty end),
    (if ($v | type) != "object" then "node \($n): must be a map" else
      ($v | has("preset") and ($v | has("run") | not)) as $pre |
      ([("agent", "gate", "human", "pr", "run")] | map(select(. as $k | $v | has($k))) | length + (if $pre then 1 else 0 end)) as $types |
      (if $types != 1 then "node \($n): needs exactly one of agent, gate, human, pr, run" else empty end),
      (if $v | has("pr") and $v.pr != "draft" then "node \($n): pr must be draft (only draft pull requests are opened, by the implementer of the lane)" else empty end),
      (if $v | has("access") and (($v | has("agent")) or $v.run == "agent" | not) then "node \($n): access is only for agent nodes and agent steps" else empty end),
      (if ($v | has("run")) or $pre then
        ($v | keys - step_keys | .[] | "node \($n): unknown key \(.)"),
        (if $pre then empty elif ($v.run | IN("agent", "command", "wait", "user")) then empty else "node \($n): run must be agent, command, wait or user" end),
        (if $v.run == "agent" and (($v.brief // "") | tostring | length) == 0 then "node \($n): an agent step needs a brief" else empty end),
        (if $v.run == "command" and ($v | has("preset") | not) and (($v.cmd // "") | tostring | length) == 0 then "node \($n): a command step needs cmd" else empty end),
        (if $v.run == "wait" and ($v | has("until") | not) then "node \($n): a wait step needs until (a condition)" else empty end),
        (if $v.run == "user" and (($v | has("open")) or ($v | has("ask")) | not) then "node \($n): a user step needs open or ask" else empty end),
        (if $v | has("shell") and ($v.shell | IN("bash", "powershell") | not) then "node \($n): shell must be bash or powershell" else empty end),
        (if $v | has("timeout") and (($v.timeout | type) != "number" or $v.timeout < 1 or ($v.timeout | floor) != $v.timeout) then "node \($n): timeout is a whole number of seconds" else empty end),
        (if $v | has("until") then $v.until | cond_problems($n; "until") else empty end),
        (if $v | has("check") then $v.check | cond_problems($n; "check") else empty end),
        (if $v | has("preset") then
          (if $v.preset | IN("snapshot-before", "snapshot-after") then empty else "node \($n): preset must be snapshot-before or snapshot-after" end),
          (if (($v.paths // null) | type) == "array" and ($v.paths | length) > 0 and all($v.paths[]; type == "string") then empty else "node \($n): a snapshot preset needs paths (a list)" end),
          (if ($v.run // "command") != "command" then "node \($n): a snapshot preset is a command step" else empty end)
        else empty end)
      else
        ($v | keys - ["agent", "gate", "human", "pr", "kind", "kind_rule", "brief", "needs", "when", "retry", "access", "input", "after_merge"] | .[] | "node \($n): unknown key \(.)")
      end),
      (if $v | has("input") then (if ($v.input | type) == "string" and ($v.input | IN(declared[])) then empty
        else "node \($n): input \($v.input | tostring) is not in inputs or optional" end) else empty end),
      (if $v | has("kind_rule") then (if ($v.kind_rule | type) == "string" and ($v.kind_rule | test("^[a-z][a-z0-9-]*$")) then empty else "node \($n): kind_rule is other or a kind name" end) else empty end),
      (($v.needs // []) | if type != "array" then "node \($n): needs must be a list" else .[] | select(IN(names[]) | not) | "node \($n): needs unknown node \(.)" end),
      (if $v | has("when") then (if ($v.when | IN("pass", "changes", "fail")) then empty else "node \($n): when must be pass, changes or fail" end) else empty end),
      (if $v | has("when") and (($v.needs // []) | length) == 0 then "node \($n): when needs a needs list" else empty end),
      (if $v | has("access") and ($v.access | IN("read", "write") | not) then "node \($n): access must be read or write" else empty end),
      (if $v | has("after_merge") and (($v.after_merge | type) != "boolean") then "node \($n): after_merge must be true or false" else empty end),
      (if ($v.after_merge // false) != true then (($v.needs // []) | arrays | .[] | select((nodes[.] | objects | .after_merge) == true)
         | "node \($n): needs \(.), which runs after the merge; mark \($n) after_merge too") else empty end),
      (if $v | has("retry") then
        ($v.retry | if type != "object" then "node \($n): retry must be a map" else
          (if (.to | IN(names[])) then empty else "node \($n): retry.to must name a node" end),
          (if has("max") | not then empty elif (.max | type) == "number" and .max >= 1 and .max <= 10 and (.max | floor) == .max then empty else "node \($n): retry max, when set, is a whole number from 1 to 10" end),
          (if has("on") and (.on | IN("fail", "changes") | not) then "node \($n): retry.on must be fail or changes" else empty end),
          (keys - ["to", "max", "on"] | .[] | "node \($n): retry: unknown key \(.)")
        end)
      else empty end)
    end)),
  (nodes | to_entries | map({k: .key, n: ((.value | objects | .needs | arrays) // [])}) as $e
   | (reduce range(0; $e | length) as $_ ([]; . as $d | (. + [$e[] | select((.k | IN($d[])) | not) | select(all(.n[]; IN($d[]))) | .k]) | unique)) as $placed
   | if ($placed | length) < ($e | length) then "nodes: the needs form a cycle among \([$e[].k] - $placed | join(", "))" else empty end),
  (if has("done") and ((.done | type) != "array") then "done: must be a list" else empty end),
  ((.done // [])[]? | if type == "string" then (if IN("draft-pr", "report", "posted-review") then empty else "done: unknown check \(.)" end)
     elif type == "object" and has("gate") then (if (.gate | IN(names[])) then empty else "done: gate \(.gate) is not a node" end)
     elif type == "object" and has("human") then empty
     else "done: each check is draft-pr, report, posted-review, {gate: node} or {human: question}" end),
  (([$p | .. | strings | scan("\\{([a-z_]+)\\}") | .[0]] | unique - (declared + ["gate", "output_path"])) as $missing
   | if ($missing | length) > 0 then "placeholders not declared in inputs: \($missing | join(", "))" else empty end)
] | .[]'

pattern_problems() { # pattern JSON, repo dir
    local json="$1" repo="$2" role out
    out="$(printf '%s' "$json" | jq -r "$PATTERN_JQ" 2>&1)" || { printf 'the pattern could not be read: %s\n' "$out"; return 0; }
    [ -n "$out" ] && printf '%s\n' "$out"
    for role in $(printf '%s' "$json" | jq -r '.nodes // {} | .[] | objects | (.agent // (if .run == "agent" then (.role // "step-agent") else empty end)) | strings'); do
        resolve roles "$role" "$repo" >/dev/null || printf 'unknown role: %s (no roles/%s.md in the repository, ~/.config/herdr-graph or the plugin)\n' "$role" "$role"
    done
}

# jq, on a written graph (lane.sh graph, step.sh view): exactly one root step, a step that needs
# nothing (or only approve). A verify fail runs the root step again, and with two roots one branch
# would not run again.
# shellcheck disable=SC2034  # used by lane.sh and step.sh
ROOT_PROBLEM_JQ='([.nodes | to_entries[] | select((.value | type) == "object" and (((.value.needs // []) - ["approve"]) | length) == 0) | .key]) as $roots
    | if ($roots | length) > 1 then "steps \($roots | join(", ")) need nothing: a written graph has one root step; give the others needs" else empty end'

# jq: a step node as the lane keeps it (lane.sh new, lane.sh graph): a run: agent step is an agent
# node of its role (step-agent when none), so every agent rule holds for it; a snapshot preset is a
# command step that runs step.sh snapshot before|after on its paths (GRAPH_SCRIPTS: gate.sh sets it).
# shellcheck disable=SC2034  # used by lane.sh
STEP_NORM_JQ='def step_norm:
    if (.run // "") == "agent" then .agent = (.role // "step-agent") | del(.role)
    elif (.preset // "") | IN("snapshot-before", "snapshot-after") then
        .run = "command"
        | .cmd = "bash \"$GRAPH_SCRIPTS/step.sh\" snapshot \(.preset | sub("^snapshot-"; "")) -- "
            + (.paths | map(if test("^[A-Za-z0-9._/~-]+$") then . else @sh end) | join(" "))
    else . end;'
