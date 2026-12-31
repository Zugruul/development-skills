#!/usr/bin/env bash
# section-autorecord.sh -- sourced by run-tests.sh; do not run standalone.
# An implementer's finished pass "<commit> <pull request url>" is recorded by the engine when its
# evidence holds: the commit is the checkout's HEAD and origin/<branch>, the checkout is clean, and
# the URL is the lane's pull request (or, with none yet, a cached one of the lane branch). Then the
# pr node it opened the pull request for is recorded too. Each record writes a history line and a
# decision (decide.sh auto-record) and wakes the orchestrator with one event (recorded-pass). A pass
# whose evidence fails stays a DO line, with why. A finished agent with a background shell still
# running is seen, so its RESULT is recorded.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

A_TMP="$(mktemp -d)"
A_REPO="$A_TMP/repo"
git init -q --bare -b main "$A_TMP/origin.git"
git init -q -b main "$A_REPO" && git -C "$A_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$A_REPO" remote add origin "$A_TMP/origin.git" && git -C "$A_REPO" push -q origin main 2>/dev/null
ax() { local s="$1"; shift; (cd "$A_REPO" && env -u HERDR_PANE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$A_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$A_TMP/config" bash "$PLUGIN/scripts/$s.sh" "$@"); }
A_DIR="$A_REPO/.git/herdr-graph"
A_URL="https://github.com/o/r/pull"
# the agents: each finished; claude-bg's screen shows a shell still running
A_BG="$(cat "$FIX/screen-claude-background.txt")"
jq -cn --arg bg "$A_BG" '{agents: {graph: {name: "graph", pane_id: "w1:p1", agent: "claude", agent_status: "working"},
    "claude-ok": {name: "claude-ok", pane_id: "w2:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"},
    "claude-up": {name: "claude-up", pane_id: "w3:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"},
    "claude-dt": {name: "claude-dt", pane_id: "w4:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"},
    "claude-ot": {name: "claude-ot", pane_id: "w5:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"},
    "claude-bg": {name: "claude-bg", pane_id: "w6:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: $bg}}}' >"$A_TMP/state.json"
ax session set --key pane --value w1:p1 >/dev/null
ax session set --key orchestrator --value graph >/dev/null
# the GitHub facts cache: pull request N is open, a draft, of branch fix/<lane N>
afacts() { # number:lane...
    local p prs="{}"
    for p in "$@"; do
        prs="$(jq -c --arg k "${p%%:*}" --arg b "fix/${p#*:}" --arg u "$A_URL/${p%%:*}" \
            '.[$k] = {number: ($k | tonumber), url: $u, state: "OPEN", isDraft: true, headRefName: $b, isCrossRepository: false}' <<<"$prs")"
    done
    mkdir -p "$A_DIR"
    jq -cn --argjson p "$prs" '{repo: "o/r", prs: $p}' >"$A_DIR/gh-facts.json"
}
alane() { # lane agent: a hotfix lane on branch fix/<lane>, its worktree with one commit, pushed
    ax lane new --repo "$A_REPO" --lane "$1" --pattern hotfix --words "a hotfix" --idea x --owner graph --branch "fix/$1" >/dev/null
    git -C "$A_REPO" worktree add -q -b "fix/$1" "$A_TMP/wt-$1" 2>/dev/null
    git -C "$A_TMP/wt-$1" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "fix: $1"
    git -C "$A_TMP/wt-$1" push -q -u origin "HEAD:refs/heads/fix/$1" 2>/dev/null
    with_live "$A_TMP" "$2" ax lane node --repo "$A_REPO" --lane "$1" --node impl --status running --goal "fix it" --agent "$2" >/dev/null
}
aclaim() { # lane ref: the impl node's hook claim of this run, a pass
    local run
    run="$(ax lane show --repo "$A_REPO" --lane "$1" --json | jq -r '.nodes.impl.run')"
    mkdir -p "$A_DIR/claims/$1"
    jq -cn --arg r "$run" --arg ref "$2" '{kind: "result", result: "pass", ref: $ref, name: "", line: "", source: "stop-hook", run: $r, at: "2026-12-01T00:00:00Z"}' >"$A_DIR/claims/$1/impl.json"
}
ahead() { git -C "$A_TMP/wt-$1" rev-parse HEAD; }
afacts 7:ok 8:up 9:dt 10:ot 11:bg

echo "== auto-record: a pushed head, a clean checkout and the lane branch's pull request are recorded =="
alane ok claude-ok
aclaim ok "$(ahead ok) $A_URL/7"
A_OUT="$(ax engine tick --repo "$A_REPO" --no-gh 2>&1)"
check "the engine records the impl node" "DID ok recorded impl pass $(ahead ok) $A_URL/7" "$A_OUT"
check "and the pr node, from the same pull request" "DID ok recorded pr pass $A_URL/7" "$A_OUT"
A_LANE="$(ax lane show --repo "$A_REPO" --lane ok --json)"
check "impl is done" "done pass" "$(jq -r '"\(.nodes.impl.status) \(.nodes.impl.result)"' <<<"$A_LANE")"
check "pr is done with the URL" "done pass $A_URL/7" "$(jq -r '"\(.nodes.pr.status) \(.nodes.pr.result) \(.nodes.pr.ref)"' <<<"$A_LANE")"
check "the lane holds its pull request" "$A_URL/7" "$(jq -r '.pr' <<<"$A_LANE")"
check "a history line says the engine did it" "impl done pass $(ahead ok) $A_URL/7 - recorded by the engine" "$(jq -r '.history[]' <<<"$A_LANE")"
A_DEC="$(ax decide list --json)"
check "a decision for each record" "impl pr" "$(jq -r '[.[] | select(.lane == "ok" and .class == "auto-record") | .node] | join(" ")' <<<"$A_DEC")"
check "one event wakes the orchestrator" "ok/impl recorded-pass" "$(ax notify list --session graph 2>&1)"
check_rc "only one" 1 "$(ax notify list --session graph 2>&1 | grep -c '^ok/')"
check_absent "no DO line" "DO ok record" "$A_OUT"

echo "== auto-record: a head not pushed stays a DO line =="
alane up claude-up
git -C "$A_TMP/wt-up" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "fix: more"
aclaim up "$(ahead up) $A_URL/8"
A_OUT="$(ax engine tick --repo "$A_REPO" --no-gh 2>&1)"
check "the tick says record it, and why" "DO up record impl pass $(ahead up) $A_URL/8; why: commit $(ahead up | cut -c1-12) is not pushed" "$A_OUT"
check "the node still runs" "running" "$(yq -r .nodes.impl.status "$A_DIR/up.yaml")"
check "no decision" "0" "$(ax decide list --json | jq '[.[] | select(.lane == "up")] | length')"

echo "== auto-record: a dirty checkout stays a DO line =="
alane dt claude-dt
printf 'left over\n' >"$A_TMP/wt-dt/stray.txt"
aclaim dt "$(ahead dt) $A_URL/9"
A_OUT="$(ax engine tick --repo "$A_REPO" --no-gh 2>&1)"
check "the tick says record it, and why" "DO dt record impl pass $(ahead dt) $A_URL/9; why: the checkout has uncommitted changes" "$A_OUT"
check "the node still runs" "running" "$(yq -r .nodes.impl.status "$A_DIR/dt.yaml")"

echo "== auto-record: a URL that is not the lane's pull request stays a DO line =="
alane ot claude-ot
ax lane set --repo "$A_REPO" --lane ot --key pr --value "$A_URL/10" >/dev/null
aclaim ot "$(ahead ot) $A_URL/7"
A_OUT="$(ax engine tick --repo "$A_REPO" --no-gh 2>&1)"
check "the tick says record it, and why" "why: $A_URL/7 is not the lane's pull request $A_URL/10" "$A_OUT"
check "the pr node waits" "waiting" "$(yq -r '.nodes.pr.status // "waiting"' "$A_DIR/ot.yaml")"

echo "== auto-record: a finished agent with a shell still running is seen and recorded =="
alane bg claude-bg
# a stray file holds the record back until drift.sh judged the screen (its first tick would record it)
printf 'x\n' >"$A_TMP/wt-bg/stray.txt"
aclaim bg "$(ahead bg) $A_URL/11"
A_DRIFT="$(ax drift --repo "$A_REPO" 2>&1)"
check "the screen shows a shell: the busy verdict" "true" "$(jq -r '[.[] | .busy] | any' "$A_DIR/busy.json" 2>/dev/null)"
check "drift.sh says it finished all the same" "DRIFT bg/impl finished pass $(ahead bg)" "$A_DRIFT"
check_absent "not held as working" "WORKING bg/impl" "$A_DRIFT"
rm -f "$A_TMP/wt-bg/stray.txt"
A_OUT="$(ax engine tick --repo "$A_REPO" --no-gh 2>&1)"
check "the engine records it" "DID bg recorded impl pass $(ahead bg) $A_URL/11" "$A_OUT"

echo "== auto-record: a pass in a lane that goes on is recorded once, and the tick ends =="
# a preview lane's plan node is an investigator: its record does not end the lane. The stale view
# made act record it again and again, and one tick held the lock for minutes
jq '.agents["claude-pv"] = {name: "claude-pv", pane_id: "w7:p1", agent: "claude", agent_status: "done", state_change_seq: 3, screen: "done"}' "$A_TMP/state.json" >"$A_TMP/s.json" && mv "$A_TMP/s.json" "$A_TMP/state.json"
printf '# plan\n' >"$A_TMP/plan.md"
ax lane new --repo "$A_REPO" --lane pv --pattern preview --idea x --owner graph --gate true >/dev/null
ax lane node --repo "$A_REPO" --lane pv --node plan --status running --goal "plan it" --agent claude-pv >/dev/null
A_RUN="$(ax lane show --repo "$A_REPO" --lane pv --json | jq -r '.nodes.plan.run')"
mkdir -p "$A_DIR/claims/pv"
jq -cn --arg r "$A_RUN" --arg ref "$A_TMP/plan.md" '{kind: "result", result: "pass", ref: $ref, name: "", line: "", source: "stop-hook", run: $r, at: "2026-12-01T00:00:00Z"}' >"$A_DIR/claims/pv/plan.json"
A_OUT="$(ax engine tick --repo "$A_REPO" --no-gh 2>&1)"
check_rc "one DID line" 1 "$(grep -c '^DID pv recorded plan' <<<"$A_OUT")"
check_rc "one history line" 1 "$(yq -r '.history[]' "$A_DIR/pv.yaml" | grep -c 'plan done pass')"

echo "== auto-record: an implementer pass recorded by hand still records the hotfix pr node =="
# note 374: the orchestrator (or report.sh) recorded impl, so auto_record never saw it; merge.sh then refused "nodes not passed: pr"
afacts 7:ok 8:up 9:dt 10:ot 11:bg 12:hd
alane hd claude-hd
ax lane node --repo "$A_REPO" --lane hd --node impl --status "done" --result pass --ref "$(ahead hd) $A_URL/12" >/dev/null
ax engine tick --repo "$A_REPO" --no-gh >/dev/null 2>&1
check "the pr node is recorded from the impl pass" "done pass $A_URL/12" "$(ax lane show --repo "$A_REPO" --lane hd --json | jq -r '"\(.nodes.pr.status) \(.nodes.pr.result) \(.nodes.pr.ref)"')"
check "the lane holds its pull request" "$A_URL/12" "$(yq -r .pr "$A_DIR/hd.yaml")"
check_absent "no DO line for the pr node" "DO hd pr pr" "$(ax engine tick --repo "$A_REPO" --no-gh 2>&1)"
# a head not pushed: the evidence fails, the pr node waits with its DO line
afacts 7:ok 8:up 9:dt 10:ot 11:bg 12:hd 13:hu
alane hu claude-hu
git -C "$A_TMP/wt-hu" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "fix: more"
ax lane node --repo "$A_REPO" --lane hu --node impl --status "done" --result pass --ref "$(ahead hu) $A_URL/13" >/dev/null
check "a head not pushed leaves the pr node to the orchestrator" "DO hu pr pr" "$(ax engine tick --repo "$A_REPO" --no-gh 2>&1)"
check "the pr node is not done" "waiting" "$(yq -r '.nodes.pr.status // "waiting"' "$A_DIR/hu.yaml")"

echo "== auto-record: a tick acts for its time budget, then leaves the lanes for the next run =="
# every yq call is slow here, so one lane takes more than the budget of 1 s
mkdir -p "$A_TMP/slow"
printf '#!/usr/bin/env bash\nsleep 0.03\nexec %q "$@"\n' "$(command -v yq)" >"$A_TMP/slow/yq" && chmod +x "$A_TMP/slow/yq"
A_OUT="$(cd "$A_REPO" && env -u HERDR_PANE_ID -u HERDR_PLUGIN_ID PATH="$A_TMP/slow:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$A_TMP" HERDR_ENV=1 NO_COLOR=1 XDG_CONFIG_HOME="$A_TMP/config" HERDR_GRAPH_TICK_BUDGET=1 HERDR_GRAPH_EVENT=1 bash "$PLUGIN/scripts/engine.sh" tick --repo "$A_REPO" --no-gh 2>&1)"
check "the lanes left wait for the next run" "tick budget of 1s spent; next: the next run" "$A_OUT"
# one process holds the lock for at most the budget: the lanes left go to detached ticks, run after run
# (at low priority, so a busy computer makes them slow: up to 2 min)
i=0; while [ "$i" -lt 1200 ] && { [ -s "$A_DIR/.tick-next" ] || [ -d "$A_DIR/.tick" ]; }; do sleep 0.1; i=$((i + 1)); done
check "no lane is left over at the end (the detached ticks took them)" "no" "$([ -s "$A_DIR/.tick-next" ] && echo yes || echo no)"
check "and the lock is free" "free" "$([ -d "$A_DIR/.tick" ] && echo held || echo free)"
check "view.json is written" "pv" "$(jq -r '.[].lane' "$A_DIR/view.json")"

scratch_prune "$A_REPO" 2>/dev/null
rm -rf "${A_TMP:?}"
unset -f ax afacts alane aclaim ahead
