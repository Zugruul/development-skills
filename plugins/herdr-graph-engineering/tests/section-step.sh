#!/usr/bin/env bash
# section-step.sh -- sourced by run-tests.sh; do not run standalone.
# The generic step node (run: agent | command | wait | user; check; retry; needs): the pattern
# check, the normalisation at lane start (a run: agent step is an agent node with its own role,
# a snapshot preset is a command), and ready.sh (READY <node> step <mode>; a step whose check was
# not evaluated yet does not satisfy the nodes that need it).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

S_TMP="$(mktemp -d)"
S_REPO="$S_TMP/repo"
git init -q -b main "$S_REPO" && git -C "$S_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
S_DIR="$S_REPO/.git/herdr-graph"
ss() { local s="$1"; shift; (cd "$S_REPO" && env -u HERDR_PANE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$S_TMP/config" XDG_STATE_HOME="$S_TMP/state" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$S_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
printf '{}' >"$S_TMP/state.json"
spat() { # name yaml-body: a pattern file with the given nodes
    printf 'when: "A step test."\ninputs: [idea]\nnodes:\n%s\ndone:\n  - report\n' "$2" >"$S_TMP/$1.yaml"
    printf '%s' "$S_TMP/$1.yaml"
}
scheck() { XDG_CONFIG_HOME=/nonexistent bash "$PLUGIN/scripts/check-pattern.sh" "$1" 2>&1; }

echo "== step: the pattern check =="
good="$(spat good '  stop-server:
    run: command
    cmd: "./stop.sh"
    shell: bash
  accept-licence:
    run: user
    open: "https://example.org/licence"
    ask: "Accept the licence in the page that opened."
    needs: [stop-server]
  download-models:
    run: wait
    until: { file: models/model.safetensors, size_min: 1000 }
    timeout: 7200
    check: { json: config/component-install.json, key: trellis, equals: ready }
    needs: [accept-licence]
    retry: { to: download-models, max: 2 }
  fix-config:
    run: agent
    role: task-doer
    access: write
    brief: "Fix the config: {idea}"
    needs: [download-models]
  snap:
    preset: snapshot-before
    paths: [models, config]
  probe:
    run: wait
    until: { port: 8188 }
    check: { cmd: "curl -fs http://127.0.0.1:8188/", shell: bash }
  gone:
    run: wait
    until: { process_gone: comfyui }
  ps:
    run: command
    cmd: "Get-Process"
    shell: powershell')"
check "a graph of steps of every mode is valid" "PATTERN OK" "$(scheck "$good")"
check "run must be a known mode" "node a: run must be agent, command, wait or user" "$(scheck "$(spat bad1 '  a:
    run: dance')")"
check "a step is one kind: run with agent is refused" "node a: needs exactly one of agent, gate, human, pr, run" "$(scheck "$(spat bad2 '  a:
    run: command
    agent: implementer
    cmd: x')")"
check "a command step needs cmd" "node a: a command step needs cmd" "$(scheck "$(spat bad3 '  a:
    run: command')")"
check "a wait step needs until" "node a: a wait step needs until (a condition)" "$(scheck "$(spat bad4 '  a:
    run: wait')")"
check "a user step needs open or ask" "node a: a user step needs open or ask" "$(scheck "$(spat bad5 '  a:
    run: user')")"
check "an agent step needs a brief" "node a: an agent step needs a brief" "$(scheck "$(spat bad6 '  a:
    run: agent')")"
check "shell is bash or powershell" "node a: shell must be bash or powershell" "$(scheck "$(spat bad7 '  a:
    run: command
    cmd: x
    shell: zsh')")"
check "a condition has one known form" "node a: until: a condition is one of file, port, process_gone, cmd, json" "$(scheck "$(spat bad8 '  a:
    run: wait
    until: { url: x }')")"
check "a check is a condition too" "node a: check: a condition is one of file, port, process_gone, cmd, json" "$(scheck "$(spat bad9 '  a:
    run: command
    cmd: x
    check: "it works"')")"
check "a json condition needs key and equals" "node a: check: json needs key and equals" "$(scheck "$(spat bad10 '  a:
    run: command
    cmd: x
    check: { json: c.json }')")"
check "timeout is a whole number of seconds" "node a: timeout is a whole number of seconds" "$(scheck "$(spat bad11 '  a:
    run: wait
    until: { port: 1 }
    timeout: soon')")"
check "a preset is snapshot-before or snapshot-after" "node a: preset must be snapshot-before or snapshot-after" "$(scheck "$(spat bad12 '  a:
    preset: backup
    paths: [x]')")"
check "a snapshot preset needs paths" "node a: a snapshot preset needs paths (a list)" "$(scheck "$(spat bad13 '  a:
    preset: snapshot-after')")"
check "a step key on a gate node is refused" "node a: unknown key cmd" "$(scheck "$(spat bad14 '  a:
    gate: "true"
    cmd: x')")"
check "an unknown role of an agent step is refused" "unknown role: nobody" "$(scheck "$(spat bad15 '  a:
    run: agent
    role: nobody
    brief: x')")"

echo "== step: the lane graph at lane start =="
ss lane new --repo "$S_REPO" --lane st --pattern-file "$good" --idea "set up trellis" >/dev/null 2>&1
SL="$(ss lane show --repo "$S_REPO" --lane st --json)"
check "a run: agent step is an agent node with its role" "agent task-doer write" "$(jq -r '.graph["fix-config"] | "\(.run) \(.agent) \(.access)"' <<<"$SL")"
check "its brief is filled" "Fix the config: set up trellis" "$(jq -r '.graph["fix-config"].brief' <<<"$SL")"
check "a run: agent step without role runs step-agent" "step-agent" "$(ss lane new --repo "$S_REPO" --lane st2 --pattern-file "$(spat noroles '  a:
    run: agent
    brief: "do it"')" --idea x >/dev/null 2>&1; ss lane show --repo "$S_REPO" --lane st2 --json | jq -r '.graph.a.agent')"
check "a snapshot preset is a command step that runs step.sh snapshot" "command" "$(jq -r '.graph.snap.run' <<<"$SL")"
check "with its phase and paths" 'step.sh" snapshot before -- models config' "$(jq -r '.graph.snap.cmd' <<<"$SL")"
check "the step-agent role ships" "yes" "$([ -f "$PLUGIN/roles/step-agent.md" ] && echo yes || echo no)"

echo "== step: ready.sh =="
r="$(ss ready --repo "$S_REPO" --lane st)"
check "a ready command step" "READY stop-server step command" "$r"
check "a ready wait step" "READY probe step wait" "$r"
check "a ready snapshot step is a command" "READY snap step command" "$r"
ss lane node --repo "$S_REPO" --lane st --node stop-server --status running >/dev/null
ss lane node --repo "$S_REPO" --lane st --node stop-server --status done --result pass >/dev/null
check "a ready user step" "READY accept-licence step user" "$(ss ready --repo "$S_REPO" --lane st)"
ss lane node --repo "$S_REPO" --lane st --node accept-licence --status running >/dev/null
ss lane node --repo "$S_REPO" --lane st --node accept-licence --status done --result pass >/dev/null
ss lane node --repo "$S_REPO" --lane st --node download-models --status running >/dev/null
ss lane node --repo "$S_REPO" --lane st --node download-models --status done --result pass >/dev/null
check_absent "a step whose check is not evaluated yet does not satisfy its next node" "READY fix-config" "$(ss ready --repo "$S_REPO" --lane st)"
out="$(ss lane checked --repo "$S_REPO" --lane st --node download-models --result pass --text "trellis is ready" 2>&1)"
check "lane.sh checked records a met check" "CHECKED st download-models pass" "$out"
check "then the next node is ready" "READY fix-config agent task-doer" "$(ss ready --repo "$S_REPO" --lane st)"
check "the check is kept on the node with its run" "pass trellis is ready yes" "$(ss lane show --repo "$S_REPO" --lane st --json | jq -r '.nodes["download-models"] | "\(.check.result) \(.check.text) \(if .check.run == .run then "yes" else "no" end)"')"
ss lane node --repo "$S_REPO" --lane st --node probe --status running >/dev/null
ss lane node --repo "$S_REPO" --lane st --node probe --status done --result pass >/dev/null
out="$(ss lane checked --repo "$S_REPO" --lane st --node probe --result fail --text "port 8188 did not answer" 2>&1)"
check "a failed check fails the step" "failed fail" "$(ss lane show --repo "$S_REPO" --lane st --json | jq -r '.nodes.probe | "\(.status) \(.result)"')"
check "lane.sh checked refuses a node with no check" "has no check" "$(ss lane checked --repo "$S_REPO" --lane st --node stop-server --result pass 2>&1)"

rm -rf "${S_TMP:?}"
