#!/usr/bin/env bash
# shellcheck disable=SC2016  # jq and yq programs in single quotes
# _e2e.sh -- shared helpers of the section-e2e-*.sh files; each sources it. Not runnable standalone.
# An end-to-end lane runs through the real engine.sh tick, from lane.sh new to CLOSED, with stubs
# only for what is outside the plugin: herdr (tests/fixtures/stub-herdr; a gate typed in a pane runs
# for real), gh (tests/fixtures/stub-gh, a pull request is an entry of gh.json) and the agents (an
# agent "finishes" as its stop hook makes it look: its status done in the stub's state and a claim
# file with its RESULT line). No network, no real Herdr server, no real GitHub.
#
#   e2e_init                      a scratch origin and clone, the orchestrator's session, the stubs
#   e2e EXE ARGS...               a plugin script in the clone, as the orchestrator runs it
#   e2e_tick LANE                 one engine tick for the lane, as the timer runs it (facts fetched, --act)
#   e2e_lane LANE PATTERN [ARGS]  lane.sh new (--owner graph), its worktree, owned by the lane
#   e2e_finish LANE NODE RESULT   the node's agent ends with its RESULT line (an implementer commits,
#                                 pushes and opens or updates its pull request first); then a tick
#   e2e_stop LANE NODE            the node's agent stops with no RESULT line
#   e2e_gate_wait LANE NODE       waits (at most 20 s) for a gate that runs to record itself
#   e2e_pr LANE STATE [MERGEABLE] the lane's pull request in the stub gh (OPEN, MERGED, CLOSED)
#   e2e_l LANE EXPR               yq on the lane file (closed/ too)
#   e2e_still LANE                prints "still" when the lane is open, runs nothing and asks nothing
#   e2e_done                      removes the scratch
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

e2e_init() {
    E_TMP="$(mktemp -d)"
    export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
    git init -q --bare -b main "$E_TMP/origin.git"
    git clone -q "$E_TMP/origin.git" "$E_TMP/repo" 2>/dev/null
    E_REPO="$E_TMP/repo" E_DIR="$E_TMP/repo/.git/herdr-graph"
    git -C "$E_REPO" commit -q --allow-empty -m init && git -C "$E_REPO" push -q origin main 2>/dev/null
    mkdir -p "$E_TMP/bin"
    for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$E_TMP/bin/$k"; chmod +x "$E_TMP/bin/$k"; done
    # the orchestrator's own pane; a gate typed in a pane runs for real (stub-herdr pane_exec)
    printf '{"pane_exec": true, "agents": {"graph": {"name": "graph", "pane_id": "w1:p1", "agent": "claude", "agent_status": "working", "cwd": "/o"}}}' >"$E_TMP/state.json"
    printf '{}' >"$E_TMP/gh.json"
    printf '{"repos/o/r": {"allow_rebase_merge": true}}' >"$E_TMP/gh-api.json"
    : >"$E_TMP/gh.log"
    e2e session set --key pane --value w1:p1 >/dev/null
    e2e session set --key orchestrator --value graph >/dev/null
    # a gate: passes, or fails while the file gate-fail-<lane> exists in the scratch
    printf '#!/usr/bin/env bash\n[ ! -f "%s/gate-fail-$1" ] || { echo "FAIL e2e gate of $1"; exit 1; }\necho "ok   e2e gate of $1"\n' "$E_TMP" >"$E_TMP/gate.sh"
}

e2e() {
    local s="$1"
    shift
    (cd "$E_REPO" && unset HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_GRAPH_IN_TICK &&
        export XDG_CONFIG_HOME="$E_TMP/config" PATH="$FIX/stub-herdr:$FIX/stub-gh:$E_TMP/bin:$PATH" GRAPH_GH="$FIX/stub-gh/gh" \
            HERDR_STUB_DIR="$E_TMP" GH_STUB_DIR="$E_TMP" GH_STUB_ORIGIN="$E_TMP/origin.git" HERDR_STUB_KINDS="claude, codex" \
            NO_COLOR=1 HERDR_ENV=1 && gh_run "$s" "$@")
}

e2e_tick() { e2e engine tick --repo "$E_REPO" --lane "$1" --wait 2>&1; }

e2e_l() { if [ -f "$E_DIR/$1.yaml" ]; then yq -r "$2" "$E_DIR/$1.yaml"; else yq -r "$2" "$E_DIR/closed/$1.yaml" 2>/dev/null; fi; }

e2e_j() { # lane jq-expression: jq on the lane file as JSON (closed/ too)
    local f="$E_DIR/$1.yaml"
    [ -f "$f" ] || f="$E_DIR/closed/$1.yaml"
    yq -o=json . "$f" 2>/dev/null | jq -r "$2"
}

e2e_lane() { # lane pattern-or-pattern-file [lane.sh new args]
    local l="$1" p="$2" pf=--pattern
    shift 2
    case "$p" in */*) pf=--pattern-file ;; esac
    git -C "$E_REPO" worktree add -q -b "feat/$l" "$E_TMP/wt-$l" main 2>/dev/null
    e2e lane new --repo "$E_REPO" --lane "$l" "$pf" "$p" --words "a hotfix" --idea "build the $l thing" --gate "bash $E_TMP/gate.sh $l" \
        --branch "feat/$l" --owner graph "$@" 2>&1
    (cd "$E_REPO" && HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/lane.sh" own --repo "$E_REPO" --lane "$l" --kind worktree --id "wt-$l" \
        --workspace "w-$l" --path "$E_TMP/wt-$l" >/dev/null 2>&1)
    # Herdr's workspace of the checkout: closing the lane removes the worktree through it
    jq -c --arg w "w-$l" --arg r "$E_REPO" --arg c "$E_TMP/wt-$l" '.workspaces += [{workspace_id: $w, worktree: {repo_root: $r, checkout_path: $c}}]' \
        "$E_TMP/state.json" >"$E_TMP/s.json" && mv "$E_TMP/s.json" "$E_TMP/state.json"
}

e2e_pr() { # lane state [mergeable]: the lane's pull request at its branch head as pushed
    local l="$1" n url
    n="$(cat "$E_TMP/prn-$l" 2>/dev/null)"
    # a new number per lane (callers run this in a subshell: the count lives in files)
    [ -n "$n" ] || { n=$((101 + $(find "$E_TMP" -maxdepth 1 -name 'prn-*' | wc -l))); echo "$n" >"$E_TMP/prn-$l"; }
    url="https://github.com/o/r/pull/$n"
    jq --arg u "$url" --argjson n "$n" --arg b "feat/$l" --arg s "$2" --arg m "${3:-MERGEABLE}" \
        --arg h "$(git --git-dir="$E_TMP/origin.git" rev-parse -q --verify "refs/heads/feat/$l" 2>/dev/null)" \
        '.[$u] = ((.[$u] // {isDraft: true}) + {number: $n, url: $u, state: $s, isCrossRepository: false, headRefName: $b, headRefOid: $h,
            baseRefName: "main", reviewDecision: "", mergeable: $m, statusCheckRollup: [], createdAt: "2999-01-01T00:00:00Z", mergedBy: "leo"})' \
        "$E_TMP/gh.json" >"$E_TMP/gh.new" && mv "$E_TMP/gh.new" "$E_TMP/gh.json"
    # the fetcher finds a lane branch's pull requests by its head (stub-gh head-<branch>.json)
    jq -c --arg b "feat/$l" '[.[] | select(.headRefName == $b) | del(.statusCheckRollup) | .mergedBy = {login: .mergedBy}]' "$E_TMP/gh.json" >"$E_TMP/head-feat_$l.json"
    jq --arg k "repos/o/r/pulls/$n" '.[$k] = {rebaseable: true}' "$E_TMP/gh-api.json" >"$E_TMP/gh-api.new" && mv "$E_TMP/gh-api.new" "$E_TMP/gh-api.json"
    printf '%s\n' "$url"
}

e2e_agent() { # name status: the stub agent's status, a new state change
    jq -c --arg a "$1" --arg s "$2" '.agents[$a].agent_status = $s | .agents[$a].state_change_seq = ((.agents[$a].state_change_seq // 0) + 1) | .agents[$a].screen = $s' \
        "$E_TMP/state.json" >"$E_TMP/s.json" && mv "$E_TMP/s.json" "$E_TMP/state.json"
}

e2e_finish() { # lane node result: the agent ends with its RESULT line, then one tick
    local l="$1" node="$2" res="$3" agent run ref kind url
    agent="$(e2e_l "$l" ".nodes[\"$node\"].agent // \"\"")" run="$(e2e_l "$l" ".nodes[\"$node\"].run // \"\"")"
    kind="$(e2e_l "$l" ".graph[\"$node\"].agent // \"\"")"
    mkdir -p "$E_DIR/reports" "$E_DIR/claims/$l"
    case "$kind" in
        *implementer)
            if [ "$res" = pass ]; then
                echo "$l $node $(date +%s%N)" >>"$E_TMP/wt-$l/$l.txt"
                git -C "$E_TMP/wt-$l" add -A && git -C "$E_TMP/wt-$l" commit -qm "feat: $l $node"
                git -C "$E_TMP/wt-$l" push -q origin "HEAD:refs/heads/feat/$l" 2>/dev/null
                url="$(e2e_pr "$l" OPEN)"
                ref="$(git -C "$E_TMP/wt-$l" rev-parse HEAD) $url"
            else ref="$E_DIR/reports/$l-$node-fail.md"; printf '# %s\ncannot do it\n' "$node" >"$ref"; fi ;;
        *)
            ref="$E_DIR/reports/$l-$node-$res.md"
            printf '# %s %s\n' "$node" "$res" >"$ref"
            [ "$kind" != browser-validator ] || printf 'browser: %s 1 screenshot\n' "$res" >"$ref"
            [ "$kind" != poster ] || fixture_posted "$E_DIR/$l.yaml" "$node" ;;
    esac
    [ -z "$agent" ] || e2e_agent "$agent" "done"
    jq -cn --arg r "$run" --arg res "$res" --arg ref "$ref" '{kind: "result", result: $res, ref: $ref, name: "", line: "", source: "stop-hook", run: $r, at: "2026-12-02T00:00:00Z"}' \
        >"$E_DIR/claims/$l/$node.json"
    e2e_tick "$l"
}

e2e_stop() { # lane node: the agent stops with no RESULT line
    local agent
    agent="$(e2e_l "$1" ".nodes[\"$2\"].agent // \"\"")"
    jq -c --arg a "$agent" '.agents[$a].agent_status = "idle" | .agents[$a].state_change_seq = ((.agents[$a].state_change_seq // 0) + 1) | .agents[$a].screen = "I will wait for the test run."' \
        "$E_TMP/state.json" >"$E_TMP/s.json" && mv "$E_TMP/s.json" "$E_TMP/state.json"
}

e2e_gate_wait() { # lane node: a gate that runs records itself (at most 20 s)
    local i=0
    while [ "$i" -lt 100 ] && [ "$(e2e_l "$1" ".nodes[\"$2\"].status")" = running ]; do sleep 0.2; i=$((i + 1)); done
}

e2e_still() { # lane: "still" when the lane is open, no node runs or starts, and nothing asks
    local l="$1"
    [ "$(e2e_l "$l" '.state')" != closed ] || { echo moving; return; }
    if [ "$(e2e_l "$l" '[.nodes[] | select(.status == "running" or .status == "starting")] | length')" = 0 ] &&
        [ "$(e2e_l "$l" '[(.questions // [])[] | select(.answer == null)] | length')" = 0 ] &&
        [ "$(e2e_l "$l" '.state')" != "done" ] && [ "$(e2e_l "$l" '.paused // null')" = null ]; then
        local out
        out="$(e2e_tick "$l")"
        if grep -qE "^(DO|ASK|STARTED|DID|MERGED|WAIT) " <<<"$out"; then echo moving; else echo still; fi
    else echo moving; fi
}

# e2e_prnode LANE NODE: the orchestrator's steps for a pr node of an atomic lane (references/running.md):
# an empty commit at a start node, push, the draft pull request, then the node recorded with its url
e2e_prnode() {
    local l="$1" url
    [ -n "$(git -C "$E_TMP/wt-$l" log --oneline main..HEAD)" ] || git -C "$E_TMP/wt-$l" commit -q --allow-empty -m "chore: open $l"
    git -C "$E_TMP/wt-$l" push -q origin "HEAD:refs/heads/feat/$l" 2>/dev/null
    url="$(e2e_pr "$l" OPEN)"
    gh_fill "$E_REPO" >/dev/null 2>&1
    e2e lane node --repo "$E_REPO" --lane "$l" --node "$2" --status "done" --result pass --ref "$url" >/dev/null 2>&1
    e2e lane set --repo "$E_REPO" --lane "$l" --key pr --value "$url" >/dev/null 2>&1
}

# e2e_early LANE: the nodes that run although a node they need is not over (done or skipped)
e2e_early() {
    e2e_j "$1" '. as $l | [.nodes | to_entries[] | select(.value.status == "running") | .key as $n
        | select(any(($l.graph[$n].needs // [])[]; ($l.nodes[.].status // "waiting") | IN("done", "skipped") | not)) | $n] | join(" ")'
}

# e2e_drive LANE [MAX]: every agent node that runs ends with pass (in graph order), a running gate is
# waited for, a human node that asks gets the user's yes; one tick after each step, until the lane is
# closed (or done, for a lane that waits for the user's close). Prints one line per step, then
# "early: <nodes>" for any node that ran before its needs and "still: <step>" for any step where the
# lane was open with nothing running and nothing asked.
e2e_drive() {
    local l="$1" max="${2:-30}" i=0 node st out
    while [ "$i" -lt "$max" ]; do
        i=$((i + 1))
        st="$(e2e_l "$l" .state)"
        case "$st" in closed) echo "step $i: closed"; return 0 ;; esac
        [ -z "$(e2e_early "$l")" ] || echo "early: $(e2e_early "$l")"
        # a DO retry line of the last tick: the orchestrator runs it (lane.sh retry)
        node="$(sed -n "s/^DO $l retry \([a-z][a-z0-9-]*\): lane.sh retry .*/\1/p" <<<"${out:-}" | head -1)"
        if [ -n "$node" ]; then
            echo "step $i: the orchestrator retries $node"
            e2e lane retry --repo "$E_REPO" --lane "$l" --node "$node" >/dev/null 2>&1
            out="$(e2e_tick "$l")"
            continue
        fi
        node="$(e2e_j "$l" '. as $l | [.graph | keys_unsorted[] | select(($l.nodes[.].status // "") == "running")] | .[0] // ""')"
        if [ -n "$node" ] && [ "$(e2e_l "$l" ".graph[\"$node\"].gate // \"\"")" != "" ]; then
            e2e_gate_wait "$l" "$node"; echo "step $i: gate $node $(e2e_l "$l" ".nodes[\"$node\"].status") $(e2e_l "$l" ".nodes[\"$node\"].result // \"\"")"
            out="$(e2e_tick "$l")"
        elif [ -n "$node" ]; then
            echo "step $i: $node ends pass"
            out="$(e2e_finish "$l" "$node" pass)"
        else
            node="$(e2e_l "$l" '[(.questions // [])[] | select(.answer == null and (.node // "") != "") | .node][0] // ""')"
            if [ -z "$node" ]; then
                node="$(e2e_j "$l" '. as $l | [.graph | to_entries[] | select(.value.human != null and ($l.nodes[.key].status // "waiting") == "waiting")
                    | select(all((.value.needs // [])[]; ($l.nodes[.].status // "") == "done")) | .key][0] // ""')"
            fi
            local prn
            prn="$(e2e_j "$l" '. as $l | [.graph | to_entries[] | select(.value.pr != null and ($l.nodes[.key].status // "waiting") == "waiting")
                | select(all((.value.needs // [])[]; ($l.nodes[.].status // "") == "done")) | .key][0] // ""')"
            if [ -z "$node" ] && [ -n "$prn" ]; then
                echo "step $i: the orchestrator does pr node $prn"
                e2e_prnode "$l" "$prn"
                out="$(e2e_tick "$l")"
            elif [ -n "$node" ] && [ "$(e2e_l "$l" ".graph[\"$node\"].human // \"\"")" != "" ]; then
                echo "step $i: the user says yes to $node"
                e2e lane node --repo "$E_REPO" --lane "$l" --node "$node" --status "done" --result pass >/dev/null 2>&1
                out="$(e2e_tick "$l")"
            else
                out="$(e2e_tick "$l")"
                echo "step $i: tick ($st -> $(e2e_l "$l" .state))"
                if ! grep -qE "^(DO|ASK|STARTED|DID|MERGED|WAIT) " <<<"$out" && [ "$(e2e_l "$l" .state)" = "$st" ] &&
                    [ "$st" != "done" ] && [ "$(e2e_l "$l" '[.nodes[] | select(.status == "running")] | length')" = 0 ]; then
                    echo "still: step $i ($st)"
                fi
                [ "$(e2e_l "$l" .state)" != "done" ] || [ "$st" != "done" ] || { echo "step $i: done, waits for the user's close"; return 0; }
            fi
        fi
        printf '%s\n' "$out" | grep -E '^(DO|ASK|WAIT) ' | sed "s/^/  step $i: /"
    done
    echo "step $i: gave up at $(e2e_l "$l" .state)"
}

e2e_done() {
    local w
    for w in "$E_TMP"/wt-*; do [ ! -d "$w" ] || git -C "$E_REPO" worktree remove --force "$w" 2>/dev/null; done
    rm -rf "${E_TMP:?}"
    unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
}

# e2e_happy LANE TRACE [METHOD]: the checks every happy path shares: closed, no node early, never
# still, every agent node's RESULT recorded by the engine itself, every gate run and recorded, and
# (with METHOD) merged through merge.sh with it
e2e_happy() {
    local l="$1" trace="$2" n
    check "$l: it reached closed" "closed" "$(e2e_l "$l" .state)"
    check_absent "$l: no node started before its needs" "early:" "$trace"
    check_absent "$l: never still with nothing running and nothing asked" "still:" "$trace"
    for n in $(e2e_j "$l" '. as $l | .graph | to_entries[] | select(.value.agent != null and ($l.nodes[.key].status // "") == "done") | .key'); do
        check "$l: $n recorded by the engine from its RESULT line" "recorded by the engine" "$(e2e_l "$l" '.history[]' | grep -E " $n done pass ")"
    done
    for n in $(e2e_j "$l" '.graph | to_entries[] | select((.value.gate // "") != "") | .key'); do
        check "$l: gate $n ran and recorded its pass" "done pass 0" "$(e2e_l "$l" ".nodes[\"$n\"] | [.status, .result, .exit] | join(\" \")")"
    done
    [ -z "${3:-}" ] || check "$l: merged through merge.sh (--$3)" "pr merge https://github.com/o/r/pull/$(cat "$E_TMP/prn-$l") --$3" "$(cat "$E_TMP/gh.log")"
}

# e2e_known NAME REASON EXPECTED ACTUAL: a check that shows a real engine bug, kept as a known
# failure: "KNOWN <name> - <reason>" and not counted while it fails; once it passes it is a FAIL
# that says to remove the mark (the bug is fixed)
e2e_known() {
    if grep -qF -- "$3" <<<"$4"; then
        echo "FAIL $1 — marked as a known failure but it passes now: remove the mark (e2e_known -> check)"
        fails=$((fails + 1))
    else
        echo "KNOWN $1 — $2"
    fi
}
