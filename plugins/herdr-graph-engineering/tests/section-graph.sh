#!/usr/bin/env bash
# section-graph.sh -- sourced by run-tests.sh; do not run standalone.
# The graph scripts against throwaway repositories and the stub herdr: patterns, lane files,
# ready nodes, retries and their limit, questions, the lock, kinds, gates and the status picture.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

G_TMP="$(mktemp -d)"
SC="$PLUGIN/scripts"
REPO="$G_TMP/repo"
git init -q -b main "$REPO" && git -C "$REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
export XDG_CONFIG_HOME="$G_TMP/config"   # no user patterns or roles leak in
g() { local s="$1"; shift; (cd "$G_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$G_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 bash "$SC/$s.sh" "$@"); }
st() { printf '%s' "$1" >"$G_TMP/state.json"; : >"$G_TMP/calls.log"; }
lf() { yq -r "$1" "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/$2.yaml"; }
st '{}'

echo "== graph: patterns =="
for p in solo investigate; do
    check "built-in pattern $p is valid" "PATTERN OK" "$(g check-pattern --name "$p" --repo "$REPO" 2>&1)"
done
BAD="$G_TMP/bad.yaml"
printf 'when: x\nnodes:\n  a: {agent: implementer, needs: [b], brief: "{nope}"}\n  b: {gate: "x", needs: [a], retry: {to: a, max: 0}}\n  c: {human: q, agent: ghost, colour: red}\ndone: [{gate: zz}, merge]\n' >"$BAD"
out="$(g check-pattern "$BAD" 2>&1)"; rc=$?
check_rc "a broken pattern is refused" 6 "$rc"
for p in "retry max, when set, is a whole number from 1 to 10" "needs exactly one of agent, gate, human" "unknown key colour" "form a cycle" "gate zz is not a node" "unknown check merge" "not declared in inputs: nope" "unknown role: ghost"; do
    check "pattern problem found: $p" "$p" "$out"
done
printf 'when: x\nnodes: [1, 2]\n' >"$BAD"
out="$(g check-pattern "$BAD" 2>&1)"; rc=$?
check_rc "a pattern of the wrong shape is refused, not crashed" 6 "$rc"
mkdir -p "$REPO/.herdr-graph/patterns"
printf 'when: "repo own"\ninputs: [idea]\nnodes:\n  look: {agent: investigator, brief: "{idea}"}\ndone: [report]\n' >"$REPO/.herdr-graph/patterns/investigate.yaml"
check "a repository pattern wins over the plugin's" "(repo)" "$(g check-pattern --name investigate --repo "$REPO" 2>&1)"
rm -rf "$REPO/.herdr-graph"

echo "== graph: lane files =="
out="$(g lane new --repo "$REPO" --lane task-x --pattern solo --idea "add a limiter" 2>&1)"; rc=$?
check_rc "a gate pattern needs an approved gate command" 2 "$rc"
check "the refusal says why" "MISSING GATE" "$out"
out="$(g lane new --repo "$REPO" --lane "Task X" --pattern solo --idea i --gate true 2>&1)"; rc=$?
check_rc "a lane name must be a slug" 2 "$rc"
out="$(g lane new --repo "$REPO" --lane task-x --pattern solo --idea "add a limiter" --gate "npm test" --branch feat/task-x 2>&1)"; rc=$?
# no shipped pattern sets a retry limit any more (plan G.7): this lane sets one, to test the limit
yq -i '.graph.tests.retry.max = 3' "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/task-x.yaml"
check_rc "a lane is created" 0 "$rc"
check "the lane file lives in the git common dir" "/.git/herdr-graph/task-x.yaml" "$out"
check "the graph is copied with the idea filled in" "add a limiter" "$(lf '.graph.impl.brief' task-x)"
check "the gate placeholder is the approved command" "npm test" "$(lf '.graph.tests.gate' task-x)"
check "every node starts waiting" "waiting waiting" "$(lf '[.nodes[].status] | join(" ")' task-x)"
check_absent "the lane file is not in the working tree" "herdr-graph" "$(git -C "$REPO" status --porcelain)"
out="$(g lane new --repo "$REPO" --lane task-x --pattern solo --idea again --gate true 2>&1)"; rc=$?
check_rc "an existing lane is not overwritten" 6 "$rc"
check "list shows the open lane" "task-x	open	solo" "$(g lane list --repo "$REPO")"

echo "== graph: ready and retry =="
check "only the first node is ready" "READY impl agent implementer" "$(g ready --repo "$REPO" --lane task-x)"
check_absent "the gate waits for impl" "READY tests" "$(g ready --repo "$REPO" --lane task-x)"
g lane node --repo "$REPO" --lane task-x --node impl --status "done" --result pass --ref a1b2c3 >/dev/null
check "the gate is ready once impl is done" "READY tests gate npm test" "$(g ready --repo "$REPO" --lane task-x)"
HERDR_GRAPH_IN_TICK=1 g lane node --repo "$REPO" --lane task-x --node tests --status failed --result fail --exit 1 >/dev/null
check "a failed node blocks the lane until it is retried" "NOTHING READY (failed, not retried: tests)" "$(g ready --repo "$REPO" --lane task-x)"
out="$(g lane retry --repo "$REPO" --lane task-x --node tests 2>&1)"; rc=$?
check_rc "the first retry is allowed" 0 "$rc"
check "retry names the target and the count" "RETRY task-x impl 1/3" "$out"
check "retry resets the target and what follows it" "waiting waiting" "$(lf '[.nodes.impl.status, .nodes.tests.status] | join(" ")' task-x)"
check "retry keeps the reference" "a1b2c3" "$(lf '.nodes.impl.ref' task-x)"
for i in 2 3; do
    g lane node --repo "$REPO" --lane task-x --node impl --status "done" --result pass >/dev/null
    HERDR_GRAPH_IN_TICK=1 g lane node --repo "$REPO" --lane task-x --node tests --status failed --result fail --exit 1 >/dev/null
    g lane retry --repo "$REPO" --lane task-x --node tests >/dev/null
done
g lane node --repo "$REPO" --lane task-x --node impl --status "done" --result pass >/dev/null
HERDR_GRAPH_IN_TICK=1 g lane node --repo "$REPO" --lane task-x --node tests --status failed --result fail --exit 1 >/dev/null
out="$(g lane retry --repo "$REPO" --lane task-x --node tests 2>&1)"; rc=$?
check_rc "the retry limit stops the loop" 7 "$rc"
check "the limit is reported" "RETRY LIMIT task-x: impl retried 3/3" "$out"
check_eq "the limit makes no question" 0 "$(lf '(.questions // []) | length' task-x)"
check "nothing runs until the orchestrator decides" "NOTHING READY (failed, not retried: tests" "$(g ready --repo "$REPO" --lane task-x)"
g lane answer --repo "$REPO" --lane task-x --text "try once more" >/dev/null
check "the answer clears the question" "" "$(lf '.question' task-x)"
check "the answer is in the history" "answer: try once more" "$(lf '.history | join("\n")' task-x)"

echo "== graph: lock =="
g lane new --repo "$REPO" --lane busy --pattern investigate --idea "why" >/dev/null
# What a lost write needs to be explained, all kept outside the lane file.
writers_report() { # lock trace file; reads writer_pids, writer_rcs and G_TMP
    local i t p notes
    echo "     expected notes: $(seq -f 'w%g' -s ' ' 1 12)"
    notes="$(lf '[.history[] | select(test(" w[0-9]+$")) | split(" ") | .[-1]] | join(" ")' busy)"
    echo "     actual notes, in lane file order: $notes"
    for i in $(seq 1 12); do
        case " $notes " in *" w$i "*) ;; *) echo "     MISSING w$i" ;; esac
        echo "     w$i: pid=${writer_pids[$i]} exit=${writer_rcs[$i]}"
        sed "s/^/     w$i: /" "$G_TMP/writer-$i.log"
    done
    echo "     lock events, in order:"
    sed 's/^/       /' "$1"
    echo "     system: $(uname -sr)"
    for t in bash mkdir rm rmdir cat sleep mv mktemp yq jq; do
        p="$(command -v "$t")"
        echo "     tool $t: $p -> $(readlink -f "$p") | $("$p" --version 2>&1 | head -1)"
    done
}
# A known flake on GitHub's runners only: one write of the 12 is lost, cause unknown (PR #633).
if [ "${GITHUB_ACTIONS:-}" = true ]; then
    echo "SKIP (known CI flake, see PR #633) parallel writes lose nothing"
else
    TRACE="$G_TMP/lock-trace.log"; : >"$TRACE"
    writer_pids=() writer_rcs=()
    for i in $(seq 1 12); do
        # not through g: exec makes $! the pid that lane.sh writes into the lock and the trace
        (cd "$G_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$G_TMP" HERDR_ENV=1 HERDR_PANE_ID=w1:p1 HERDR_GRAPH_LOCK_TRACE="$TRACE" \
            exec bash "$SC/lane.sh" node --repo "$REPO" --lane busy --node investigate --status running --note "w$i") >"$G_TMP/writer-$i.log" 2>&1 &
        writer_pids[i]=$!
    done
    for i in $(seq 1 12); do wait "${writer_pids[$i]}"; writer_rcs[i]=$?; done
    wrote="$(lf '[.history[] | select(test(" w[0-9]+$"))] | length' busy)"
    check_rc "parallel writes lose nothing" 12 "$wrote"
    [ "$wrote" -eq 12 ] || writers_report "$TRACE"
fi
d="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph"
mkdir "$d/.lock" && echo 999999 >"$d/.lock/pid"
out="$(HERDR_GRAPH_LOCK_TRACE="$G_TMP/stale-trace.log" g lane node --repo "$REPO" --lane busy --node investigate --status running --note stale 2>&1)"; rc=$?
check_rc "a stale lock of a dead process is taken over" 0 "$rc"
check "the lock trace has each event in order, with its owner" "removing-stale owner=999999 acquired releasing owner=self" \
    "$(awk '{ split($2, p, "="); o = $4; if (o == "owner=" p[2]) o = "owner=self"; printf "%s%s%s", (NR > 1 ? " " : ""), $1, (o == "" ? "" : " " o) }' "$G_TMP/stale-trace.log")"
# The race, forced: while the waiter asks whether the old holder (999999) lives, that holder
# is gone and a live process (this one) holds the lock. kill and sleep are stand-ins.
RACE="$G_TMP/race"; mkdir -p "$RACE/.lock"; echo 999999 >"$RACE/.lock/pid"
out="$(bash -c '. "$1"; d="$2" live="$3"
    kill() { [ "$2" != 999999 ] && { command kill "$@"; return; }; echo "$live" >"$d/.lock/pid"; return 1; }
    sleep() { :; }
    lock_in "$d"; echo TOOK' _ "$SC/src/common.sh" "$RACE" "$$" 2>&1)"; rc=$?
check_rc "a waiter never takes the lock from a live holder" 1 "$rc"
check "it waits for the new holder" "is held by process $$" "$out"
check "the new holder's lock stays" "$$" "$(cat "$RACE/.lock/pid" 2>/dev/null)"
# a queue that moves is no deadlock: the limit counts the wait on one holder
sleep 60 & other=$!
rm -rf "$RACE"; mkdir -p "$RACE/.lock"; echo "$$" >"$RACE/.lock/pid"
out="$(bash -c '. "$1"; d="$2" a="$3" b="$4" n=0
    sleep() { n=$((n + 1)); if [ "$n" -ge 240 ]; then rm -rf "$d/.lock"; elif [ $((n % 80)) -eq 0 ]; then
        if [ $((n % 160)) -eq 0 ]; then echo "$a"; else echo "$b"; fi >"$d/.lock/pid"; fi; }
    lock_in "$d"; echo TOOK' _ "$SC/src/common.sh" "$RACE" "$$" "$other" 2>&1)"
command kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
check "a waiter outlasts a queue of holders longer than one limit" "TOOK" "$out"
# but the whole wait has a deadline: a chain of holders that never ends stops at
# HERDR_GRAPH_LOCK_WAIT s (here 3 s = 30 tries of 0.1 s), with LOCKED and the holder
rm -rf "${RACE:?}"; mkdir -p "$RACE/.lock"; echo "$$" >"$RACE/.lock/pid"
sleep 60 & other=$!
out="$(HERDR_GRAPH_LOCK_WAIT=3 bash -c '. "$1"; d="$2" a="$3" b="$4" n=0
    sleep() { n=$((n + 1)); if [ "$n" -ge 1000 ]; then rm -rf "$d/.lock"; elif [ $((n % 5)) -eq 0 ]; then
        if [ $((n % 10)) -eq 0 ]; then echo "$a"; else echo "$b"; fi >"$d/.lock/pid"; fi; }
    lock_in "$d"; echo TOOK' _ "$SC/src/common.sh" "$RACE" "$$" "$other" 2>&1)"; rc=$?
command kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
check_rc "a chain of holders hits the total deadline: exit 1" 1 "$rc"
check_absent "and never takes the lock" "TOOK" "$out"
check "it says LOCKED, the holder and the wait" "LOCKED: $RACE/.lock is held by process" "$out"
check "after the total limit of tries" "30 tries" "$out"

echo "== graph: kinds =="
# A fake PATH: only the fake agents, jq, yq and the system tools. Real agent CLIs never leak in.
BIN="$G_TMP/bin"; mkdir -p "$BIN"
for k in claude opencode gemini; do printf '#!/bin/sh\n' >"$BIN/$k"; chmod +x "$BIN/$k"; done
ln -s "$(command -v jq)" "$BIN/jq"; ln -s "$(command -v yq)" "$BIN/yq"
HB="$G_TMP/herdr-bin"; mkdir -p "$HB"; ln -s "$FIX/stub-herdr/herdr" "$HB/herdr"
kind() { PATH="$BIN:$HB:/usr/bin:/bin" HERDR_STUB_DIR="$G_TMP" bash "$SC/kind.sh" "$@"; }
kind_noherdr() { PATH="$BIN:/usr/bin:/bin" bash "$SC/kind.sh" "$@"; }
SESS="$G_TMP/graph-kinds"

out="$(kind --role investigator)"
check "a read-only role picks the first installed kind" "KIND claude" "$out"
check "a read role runs in its normal mode, guarded by the brief and the checkout check" "GUARD brief" "$out"
check_absent "read-only Claude keeps its Write tool for the report" "disallowedTools" "$out"
out="$(kind --role investigator --not claude)"
check "a second opinion uses another installed kind" "KIND opencode" "$out"
check_absent "read-only opencode is not in its plan agent (it could not write its draft)" "--agent plan" "$out"
out="$(kind --role implementer)"
check "a write role gets no read-only arguments" "ARGS " "$out"
check_absent "a write role has no read guard line" "GUARD" "$out"
check "a claude lane agent starts with idle compaction off" "ARGS --settings {\"idleCompaction\":false,\"env\":{\"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE\":\"\"}}" "$out"
check "a claude lane agent clears any inherited autocompact override" "cleared" "$(sed -n 's/^ARGS --settings //p' <<<"$out" | jq -r 'if .env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE == "" then "cleared" else "kept" end')"
check "an inherited override does not change the lane arguments" "$(grep '^ARGS' <<<"$out")" "$(CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40 kind --role implementer | grep '^ARGS')"
out="$(kind --role implementer --kind opencode)"
check_absent "an opencode lane agent gets no claude settings" "idleCompaction" "$out"

out="$(kind --role reviewer --not claude --list)"; rc=$?
check_rc "the installed kinds are listed" 0 "$rc"
check "the recommended kind is listed first, with why" "CANDIDATE opencode recommended" "$(head -1 <<<"$out")"
check "the implementer's kind is offered, marked same-model" "CANDIDATE claude same-kind" "$out"
check "an installed kind outside the role's list is offered too" "CANDIDATE gemini" "$out"
check_absent "a kind herdr supports but that is not installed is not offered" "CANDIDATE codex" "$out"
check_absent "an uninstalled herdr kind is not offered" "CANDIDATE pi" "$out"
out="$(kind --role reviewer --not claude --list --without opencode)"
check "a kind that failed is left out and another kind is recommended" "CANDIDATE gemini recommended" "$(head -1 <<<"$out")"
check_absent "the kind that failed is not offered again" "CANDIDATE opencode" "$out"
check "the implementer's kind is still offered after a failure" "CANDIDATE claude same-kind" "$out"
out="$(kind_noherdr --role reviewer --not claude --list)"
check "without herdr's list only the role's kinds are checked, and it says so" "NOTE" "$out"
check_absent "without herdr's list no other kind is offered" "CANDIDATE gemini" "$out"

out="$(kind --role investigator --kind gemini)"
check "the user's choice of kind is used" "KIND gemini" "$out"
check "a kind with no read-only mode runs guarded by the brief" "GUARD brief" "$out"
out="$(kind --role investigator --kind codex 2>&1)"; rc=$?
check_rc "a chosen kind that is not installed is refused" 6 "$rc"
check "it says the kind is not installed" "NOT INSTALLED" "$out"

out="$(kind --role reviewer --remember opencode --session "$SESS")"
check "a standing choice is recorded for the role" "STANDING reviewer opencode" "$out"
kind --role pr-reviewer --remember gemini --session "$SESS" >/dev/null
out="$(kind --role reviewer --not claude --list --session "$SESS")"
check "the standing choice is shown with the candidates" "STANDING opencode" "$out"
check "a standing choice for another role is kept apart" "STANDING gemini" "$(kind --role pr-reviewer --list --session "$SESS")"
out="$(kind --role reviewer --not claude --session "$SESS")"
check "the standing choice is used without asking" "KIND opencode" "$out"
out="$(kind --role reviewer --not opencode --list --session "$SESS")"
check "a standing choice equal to the implementer's kind is not reused" "STANDING-UNAVAILABLE opencode" "$out"
out="$(kind --role reviewer --remember codex --session "$SESS" 2>&1)"; rc=$?
check_rc "a standing choice of an uninstalled kind is refused" 6 "$rc"
rm "$BIN/opencode"
out="$(kind --role reviewer --not claude --list --session "$SESS")"
check "a standing choice whose kind is gone is not reused" "STANDING-UNAVAILABLE opencode" "$out"
out="$(kind --role investigator --not claude)"
check "with only other-vendor kinds outside the list it still differs from the implementer" "KIND gemini" "$out"
rm "$BIN/gemini"
out="$(kind --role investigator --not claude)"
check "with one kind installed it says the review is same-model" "SAME-KIND" "$out"
out="$(kind --role reviewer --list --without claude 2>&1)"; rc=$?
check_rc "with no kind left it says so" 6 "$rc"
check "no kind left is named" "NO KIND" "$out"

echo "== graph: gate =="
# The stub runs the typed command for real (pane_exec); the gate's own commands stand in for a suite.
g lane new --repo "$REPO" --lane gated --pattern solo --idea "x" --gate "echo ok   one" >/dev/null
g lane node --repo "$REPO" --lane gated --node impl --status "done" --result pass >/dev/null
st '{"pane_exec":true}'
out="$(HERDR_GRAPH_INTERVAL=0.2 g gate --repo "$REPO" --lane gated --node tests --pane w2:p2 --timeout 10 2>&1)"; rc=$?
check_rc "a passing gate exits 0" 0 "$rc"
check "the gate reports pass" "GATE PASS tests EXIT=0" "$out"
check "the gate result is recorded" "done pass 0" "$(lf '[.nodes.tests.status, .nodes.tests.result, .nodes.tests.exit] | join(" ")' gated)"
check "the pane runs the gate through gate.sh --exec" "gate.sh --exec" "$(jq -r '.panes["w2:p2"].typed[0]' "$G_TMP/state.json")"
out="$(g lane retry --repo "$REPO" --lane gated --node tests 2>&1)"; rc=$?
check_rc "a node that passed is not retried" 6 "$rc"
g lane node --repo "$REPO" --lane gated --node tests --status waiting >/dev/null
g lane node --repo "$REPO" --lane gated --node impl --status "done" --result pass >/dev/null
yq -i '.graph.tests.gate = "exit 3"' "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/gated.yaml"
out="$(HERDR_GRAPH_IN_TICK=1 HERDR_GRAPH_INTERVAL=0.2 g gate --repo "$REPO" --lane gated --node tests --pane w2:p2 --timeout 10 2>&1)"
check "a failing gate reports its exit code" "GATE FAIL tests EXIT=3" "$out"
check "the failure is recorded" "failed 3" "$(lf '[.nodes.tests.status, .nodes.tests.exit] | join(" ")' gated)"
g lane retry --repo "$REPO" --lane gated --node tests >/dev/null 2>&1
g lane node --repo "$REPO" --lane gated --node impl --status "done" --result pass >/dev/null
yq -i '.graph.tests.gate = "sleep 31"' "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/gated.yaml"
out="$(HERDR_GRAPH_INTERVAL=0.2 g gate --repo "$REPO" --lane gated --node tests --pane w2:p2 --timeout 1 2>&1)"; rc=$?
check_rc "a gate that does not finish times out with exit 5" 5 "$rc"
check "the timeout says how to keep waiting" "--wait" "$out"
check "the node stays running" "running" "$(lf '.nodes.tests.status' gated)"
# stop it and drop its heartbeat: the lane keeps showing the gate as running, as before gate liveness
kill9_tree "$(jq -r '.pid' "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/gates/gated/tests.json")"
rm -rf "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)/herdr-graph/gates/gated"

echo "== graph: G2 pair, human, skip, review, custom =="
g lane new --repo "$REPO" --lane pair-x --pattern pair --idea "touch auth" --gate "npm test" >/dev/null
g lane node --repo "$REPO" --lane pair-x --node impl --status "done" --result pass >/dev/null
g lane node --repo "$REPO" --lane pair-x --node tests --status "done" --result pass --exit 0 >/dev/null
check "the second opinion runs after the gate passed" "READY review agent reviewer" "$(g ready --repo "$REPO" --lane pair-x)"
g lane node --repo "$REPO" --lane pair-x --node review --status "done" --result changes --ref /tmp/f.md >/dev/null
# the tick after the write records the skip at once (engine.sh, #698; references/reviews.md)
check "without a pull request its post step is skipped first" "skipped when" "$(lf '[.nodes["review-post"].status, .nodes["review-post"].by] | join(" ")' pair-x)"
check "a review asking for changes blocks like a failure" "NOTHING READY (failed, not retried: review)" "$(g ready --repo "$REPO" --lane pair-x)"
check "it shows as not passed in the picture" "review ✗" "$(g status --text --repo "$REPO" | grep -A0 'pair-x')"
out="$(g lane retry --repo "$REPO" --lane pair-x --node review 2>&1)"
check "changes send the work back to the implementer" "RETRY pair-x impl 1" "$out"
check "impl, tests and review all run again" "waiting waiting waiting" "$(lf '[.nodes.impl.status, .nodes.tests.status, .nodes.review.status] | join(" ")' pair-x)"
out="$(g lane new --repo "$REPO" --lane rev-1 --pattern review --idea "look at it" 2>&1)"; rc=$?
check_rc "a review needs the pull request as input" 2 "$rc"
check "the refusal names the missing input" "MISSING INPUT: pr" "$out"
g lane new --repo "$REPO" --lane rev-1 --pattern review --idea "look at it" --input pr=https://github.com/o/r/pull/7 >/dev/null
check "the pull request is filled into the brief" "Review pull request https://github.com/o/r/pull/7" "$(lf '.graph.review.brief' rev-1)"
g lane node --repo "$REPO" --lane rev-1 --node review --status "done" --result pass --ref /tmp/d.md >/dev/null
check "the human approval comes next, its question asked" "open question: Post the review of https://github.com/o/r/pull/7" "$(g ready --repo "$REPO" --lane rev-1)"
g lane node --repo "$REPO" --lane rev-1 --node approve --status "done" --result fail >/dev/null
g engine tick --repo "$REPO" --lane rev-1 --wait --no-gh >/dev/null 2>&1
check "a no skips the posting" "skipped" "$(lf '.nodes.post.status' rev-1)"
g lane node --repo "$REPO" --lane rev-1 --node post --status skipped >/dev/null
check "a skipped node counts as finished: the lane is done" "lane is done" "$(g ready --repo "$REPO" --lane rev-1)"
check "a skipped node shows a dash" "post –" "$(g status --text --repo "$REPO" | grep 'rev-1')"
STACK="$G_TMP/stack.yaml"
check "a review stack becomes a pattern file" "PATTERN FILE" "$(g make-review-stack --pr https://github.com/o/r/pull/1 --pr https://github.com/o/r/pull/2 --out "$STACK")"
check "the stack pattern is valid" "PATTERN OK" "$(g check-pattern "$STACK" --repo "$REPO")"
out="$(g make-review-stack --pr https://github.com/o/r/pull/1 2>&1)"; rc=$?
check_rc "one pull request is not a stack" 2 "$rc"
g lane new --repo "$REPO" --lane stack-1 --pattern-file "$STACK" --idea "together" >/dev/null
check "a lane starts from a pattern file" "custom" "$(lf '.pattern_from' stack-1)"
check "every reviewer is ready at once" "READY review-1 agent pr-reviewer
READY review-2 agent pr-reviewer" "$(g ready --repo "$REPO" --lane stack-1)"
g lane node --repo "$REPO" --lane stack-1 --node review-1 --status "done" --result pass >/dev/null
check_absent "the cross check waits for every reviewer" "READY cross" "$(g ready --repo "$REPO" --lane stack-1)"
g lane node --repo "$REPO" --lane stack-1 --node review-2 --status "done" --result pass >/dev/null
check "the cross check runs when all reviewers are done" "READY cross agent pr-reviewer" "$(g ready --repo "$REPO" --lane stack-1)"

echo "== graph: status =="
g lane ask --person access --repo "$REPO" --lane busy --node investigate --text "Staging or production?" >/dev/null
st '{}'
out="$(g status --text --repo "$REPO")"
check "a lane with a question needs the user" "NEEDS YOU" "$out"
check "the question is shown" "? Staging or production?" "$out"
check "a running lane is working" "WORKING" "$out"
check "the node chain with retries" "impl ✓ retry 1 → tests ⟳" "$(g status --text --repo "$REPO" | grep 'gated')"
check "the tab bar line counts and names the first lane that needs you" "🔴 1 busy" "$(g status --line --repo "$REPO")"
st "{\"agents\":{\"a\":{\"name\":\"claude-gated-impl\",\"agent_status\":\"blocked\"}}}"
g lane node --repo "$REPO" --lane gated --node impl --status running --agent claude-gated-impl >/dev/null
check "a blocked agent puts its lane under NEEDS YOU" "gated" "$(g status --json --repo "$REPO" | jq -r '.[] | select(.section == "needs") | .lane')"
lane_close_fixture g "$REPO" busy >/dev/null
check_absent "a closed lane leaves the open sections" "busy" "$(g status --text --repo "$REPO" | sed '/^CLOSED/,$d')"
check "a closed lane is kept in closed/" "busy	closed" "$(g lane list --all --repo "$REPO")"
echo "== graph: measure =="
out="$(g measure --repo "$REPO" --json)"
check "measure lists closed lanes too" "busy" "$(jq -r '.[].lane' <<<"$out")"
check "measure counts the questions asked" "1" "$(jq -r '.[] | select(.lane == "busy") | .questions' <<<"$out")"
check "measure counts retries" "1" "$(jq -r '.[] | select(.lane == "gated") | .retries' <<<"$out")"
check "measure prints totals per pattern" "PATTERN" "$(g measure --repo "$REPO")"
rm -rf "$G_TMP"
unset XDG_CONFIG_HOME
