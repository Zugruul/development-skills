#!/usr/bin/env bash
# section-mergequeue.sh -- sourced by run-tests.sh; do not run standalone.
# One merge queue per repository: priority then FIFO, a protected head, a skipped head, the
# emergency lane, and each lane's place in status.sh and the panel.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

Q_TMP="$(mktemp -d)"
Q_REPO="$Q_TMP/repo"
git init -q -b main "$Q_REPO" && git -C "$Q_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
Q_CONFIG_OLD="${XDG_CONFIG_HOME:-}"; export XDG_CONFIG_HOME="$Q_TMP/config"
qs() { local s="$1"; shift; (cd "$Q_REPO" && { [ "$s" != merge ] || gh_stub_cache "$Q_REPO" "$Q_TMP"; } && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$Q_TMP" GH_STUB_DIR="$Q_TMP" HERDR_ENV=1 NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
printf '{}' >"$Q_TMP/state.json"; printf '{}' >"$Q_TMP/gh.json"; : >"$Q_TMP/gh.log"
qg() { git -C "$Q_TMP/wt-$1" -c user.name=t -c user.email=t@t "${@:2}"; }
qlane() { # lane pr-number queued_at
    qs lane new --repo "$Q_REPO" --lane "$1" --pattern fast --idea x --gate true --branch "feat/$1" --owner graph >/dev/null
    git -C "$Q_REPO" worktree add -q -b "feat/$1" "$Q_TMP/wt-$1" main
    qg "$1" commit -q --allow-empty -m work
    qs lane set --repo "$Q_REPO" --lane "$1" --key pr --value "https://github.com/o/r/pull/$2" >/dev/null
    T="$3" yq -i '.queued_at = strenv(T)' "$Q_REPO/.git/herdr-graph/$1.yaml"
    qs session automerge on --repo "$Q_REPO" --lane "$1" --session graph >/dev/null
}
qnode() { qs lane node --repo "$Q_REPO" --lane "$1" --node "$2" --status "$3" --result pass --ref https://github.com/o/r/pull/1 >/dev/null; }
qall() { qnode "$1" impl "done"; qnode "$1" pr "done"; qnode "$1" tests "done"; }
qpr() { # lane number [checks]
    jq -c --arg b "feat/$1" --arg u "https://github.com/o/r/pull/$2" --arg h "$(qg "$1" rev-parse HEAD)" --argjson n "$2" --argjson c "${3:-[]}" \
        '.[$u] = {number: $n, url: $u, state: "OPEN", headRefName: $b, headRefOid: $h, baseRefName: "main", isDraft: false, reviewDecision: "", mergeable: "MERGEABLE", statusCheckRollup: $c}' "$Q_TMP/gh.json" >"$Q_TMP/gh.json.new" && mv "$Q_TMP/gh.json.new" "$Q_TMP/gh.json"
}
qsweep() { qs merge sweep --repo "$Q_REPO" --session graph 2>&1; }
qplaces() { qs status --json --repo "$Q_REPO" | jq -r '[.[] | select(.queue != "") | "\(.lane) \(.queue)"] | sort_by(split(" ")[2]) | join(", ")'; }

echo "== merge queue: priority first, then first in =="
qlane qa 11 2026-01-03T00:00:00Z
qlane qb 12 2026-01-01T00:00:00Z
qlane qc 13 2026-01-02T00:00:00Z
check "first in, first out" "qb queue 1/3, qc queue 2/3, qa queue 3/3" "$(qplaces)"
qs lane set --repo "$Q_REPO" --lane qa --key priority --value high >/dev/null
qs lane set --repo "$Q_REPO" --lane qb --key priority --value low >/dev/null
check "priority first" "qa queue 1/3, qc queue 2/3, qb queue 3/3" "$(qplaces)"
check "the sweep runs in that order" "qa qc qb" "$(qsweep | awk '{print $2}' | tr '\n' ' ')"
check "status shows the place" "queue 1/3" "$(qs status --text --repo "$Q_REPO")"
qs lane set --repo "$Q_REPO" --lane qa --key priority --value urgent >/dev/null 2>&1
check_rc "an unknown priority is refused" 2 $?
qs session automerge off --repo "$Q_REPO" --lane qc --session graph >/dev/null
check "a lane that waits for the user holds no place" "qa queue 1/2, qb queue 2/2" "$(qplaces)"
qs lane set --repo "$Q_REPO" --lane qa --key priority --value normal >/dev/null
qs lane set --repo "$Q_REPO" --lane qb --key priority --value normal >/dev/null

echo "== merge queue: queued_at is recorded once =="
qs lane new --repo "$Q_REPO" --lane qq --pattern fast --idea x --gate true >/dev/null
qat() { yq -r '.queued_at // ""' "$Q_REPO/.git/herdr-graph/qq.yaml"; }
check "not before the implementer passed" "[]" "[$(qat)]"
qnode qq impl "done"
check "when it passed" "Z]" "$(qat)]"
yq -i '.queued_at = "2000-01-01T00:00:00Z"' "$Q_REPO/.git/herdr-graph/qq.yaml"
qnode qq impl "done"; qs lane set --repo "$Q_REPO" --lane qq --key pr --value https://github.com/o/r/pull/19 >/dev/null
check "never again" "2000-01-01T00:00:00Z" "$(qat)"

echo "== merge queue: the head is protected while its round can land =="
# qb is first (older), qa is behind it and ready
qnode qb impl "done"; qnode qb pr "done"; qnode qb tests running
qall qa; qpr qb 12; qpr qa 11
out="$(qsweep)"
check "the ready lane behind waits" "WAIT qa held for queue head qb; next: sweep again once qb merges or is skipped" "$out"
check_absent "and is not merged" "pr merge" "$(cat "$Q_TMP/gh.log")"
check "status says why" "waiting to merge: held for queue head qb" "$(qs status --text --repo "$Q_REPO")"
qnode qb tests "done"; qpr qb 12 '[{"name":"ci","status":"IN_PROGRESS","conclusion":""}]'
check "CI running protects it too" "WAIT qa held for queue head qb" "$(qsweep)"
qnode qb tests waiting
check "so does a gate that is next" "WAIT qa held for queue head qb" "$(qsweep)"

echo "== merge queue: the head is skipped =="
merged_in() { # the sweep's output with the head skipped; then qa is made open again
    # merged is final for the engine: the fixture puts qa back to working by hand first
    qpr qa 11; rm -f "$Q_REPO/.git/herdr-graph/merge/qa.json"; yq -i '.state = "landable" | del(.facts) | del(.questions[] | select(.kind == "close")) | (.nodes[] | select(.by == "merge")) |= {"status": "done", "result": "pass", "retries": 0}' "$Q_REPO/.git/herdr-graph/qa.yaml"; qsweep
}
qpr qb 12; qnode qb impl running
out="$(merged_in)"
check "its implementer runs: said on its line" "head qb skipped: its implementer is running (impl); next:" "$out"
check "and the next ready lane merges" "MERGED qa https://github.com/o/r/pull/11" "$out"
check "the merge is in the time log, from start to end" "merge-run $(cd "$Q_REPO" && pwd)/.git/herdr-graph" \
    "$(jq -r 'select(.op | startswith("merge-run")) | "\(.op) \(.dir)"' "$XDG_STATE_HOME/herdr-graph/optime.jsonl" 2>/dev/null | tail -1)"
# held from the tick: the engine would retry the failed gate at once (#834), until qall clears it
qnode qb impl "done"; HERDR_GRAPH_IN_TICK=1 qnode qb tests failed
check "a failed gate" "head qb skipped: node tests failed" "$(merged_in)"
HERDR_GRAPH_IN_TICK=1 qall qb; qpr qb 12 '[{"name":"ci","status":"COMPLETED","conclusion":"FAILURE"}]'
out="$(merged_in)"
check "failed CI" "head qb skipped: CI checks not passed: ci" "$out"
check "lets the next one merge" "MERGED qa" "$out"
qnode qb tests running; qpr qb 12
git -C "$Q_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m moved
out="$(merged_in)"
check "a head without the base" "head qb skipped: its head $(qg qb rev-parse --short=7 HEAD) does not include main" "$out"
check "is not protected" "MERGED qa" "$out"
qg qb merge -q --no-edit main; qg qa merge -q --no-edit main; qpr qb 12
check "with the base merged in it is protected again" "WAIT qa held for queue head qb" "$(merged_in)"
check "up to the time limit" "WAIT qa held for queue head qb" "$(qsweep)"
jq '.qb.since -= 2700' "$Q_REPO/.git/herdr-graph/merge/.hold.json" >"$Q_TMP/hold" && cp "$Q_TMP/hold" "$Q_REPO/.git/herdr-graph/merge/.hold.json"
out="$(merged_in)"
check "after 45 minutes it is skipped" "head qb skipped: held the queue over 45 min" "$out"
check "and the next one merges" "MERGED qa" "$out"
qg qb commit -q --allow-empty -m again; qpr qb 12
check "a new commit is a new round" "WAIT qa held for queue head qb" "$(merged_in)"

echo "== merge queue: an emergency lane jumps and is not held =="
qs lane set --repo "$Q_REPO" --lane qa --key priority --value emergency >/dev/null
check "it goes first" "qa queue 1/" "$(qplaces)"
check "and merges past a head in its round" "MERGED qa" "$(merged_in)"
# two emergencies: the later one is not held by the first one's round
qs lane set --repo "$Q_REPO" --lane qb --key priority --value emergency >/dev/null
check "never held, not even by another emergency" "MERGED qa" "$(merged_in)"

echo "== merge queue: another orchestrator's head counts =="
qs lane set --repo "$Q_REPO" --lane qa --key priority --value normal >/dev/null
qs lane set --repo "$Q_REPO" --lane qb --key priority --value normal >/dev/null
qs lane set --repo "$Q_REPO" --lane qb --key owner --value other >/dev/null
qs session automerge on --repo "$Q_REPO" --lane qb --session other >/dev/null
qs session automerge off --repo "$Q_REPO" --lane qb --session graph >/dev/null
qnode qb tests running; qpr qb 12
out="$(merged_in)"
check "it protects its round" "WAIT qa held for queue head qb" "$out"
check_absent "and this sweep says nothing for it" "WAIT qb" "$out"

scratch_prune "$Q_REPO" 2>/dev/null
rm -rf "$Q_TMP"
if [ -n "$Q_CONFIG_OLD" ]; then export XDG_CONFIG_HOME="$Q_CONFIG_OLD"; else unset XDG_CONFIG_HOME; fi
unset -f qs qg qlane qnode qall qpr qsweep qplaces qat merged_in
