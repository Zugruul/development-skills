#!/usr/bin/env bash
# section-stucklanes.sh -- sourced by run-tests.sh; do not run standalone.
# A lane whose agent holds background work is working, never stopped; a lane that keeps going
# back, or is long in flight, says it is stuck and why; the role rules that go with it.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

K_TMP="$(mktemp -d)"
K_REPO="$K_TMP/repo"
git init -q -b main "$K_REPO" && git -C "$K_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
K_CLOCK="$(date +%s)"
kx() { local s="$1"; shift; (cd "$K_REPO" && env -u HERDR_PANE_ID -u HERDR_PLUGIN_ID -u HERDR_TAB_ID PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$K_TMP" GH_STUB_DIR="$K_TMP" HERDR_ENV=1 NO_COLOR=1 HERDR_GRAPH_CLOCK="$K_CLOCK" XDG_CONFIG_HOME="$K_TMP/config" bash "$PLUGIN/scripts/$s.sh" "$@"); }
printf '{}' >"$K_TMP/gh.json"
K_BUSY="$(cat "$FIX/screen-claude-held-commit.txt")"
K_BLANK="$(sed -e 's/ · 1 shell still running//' -e 's/ · 1 shell · ↓ to manage//' "$FIX/screen-claude-held-commit.txt")"
kagent() { # screen, seq
    jq -cn --arg s "$1" --argjson q "$2" \
        '{agents: {"claude-k": {name: "claude-k", pane_id: "w2:p1", agent: "claude", agent_status: "done", state_change_seq: $q, screen: $s}}}' >"$K_TMP/state.json"
}
klane() { kx status --json --repo "$K_REPO" | jq -r ".[] | select(.lane == \"k\") | $1"; }
# status and drift.sh, after one drift read
kall() {
    local d
    d="$(kx drift --repo "$K_REPO")"
    K_OUT="drift: $d
status: $(kx status --text --repo "$K_REPO")"
}
kworking() { # name
    check "$1: status says working" "impl: working: background shell" "$K_OUT"
    check "$1: drift.sh says it too" "WORKING k/impl claude-k: working: background shell" "$K_OUT"
    check_absent "$1: never stopped" "stopped" "$K_OUT"
}

kx lane new --repo "$K_REPO" --lane k --pattern solo --idea x --gate true >/dev/null
kx lane node --repo "$K_REPO" --lane k --node impl --status running --agent claude-k >/dev/null

echo "== stuck lanes: a held commit with a background shell is not stopped =="
kagent "$K_BUSY" 5
mkdir -p "$K_REPO/.git/herdr-graph/claims/k"
jq -cn --arg r "$(kx lane show --repo "$K_REPO" --lane k --json | jq -r .nodes.impl.run)" \
    '{kind: "none", result: "", ref: "", name: "", line: "", source: "stop-hook", run: $r, at: "2026-11-29T00:00:00Z"}' >"$K_REPO/.git/herdr-graph/claims/k/impl.json"
check "before any screen read, nothing says stopped" "0" "$(klane '.attention | length')"
kall; kworking "stop hook and a busy screen"
rm "$K_REPO/.git/herdr-graph/claims/k/impl.json"
kall; kworking "the screen alone"
kagent "$K_BLANK" 5; K_CLOCK=$((K_CLOCK + 100)); kall; kworking "one odd read of the same turn"
kagent "$K_BLANK" 6; K_CLOCK=$((K_CLOCK + 100)); kall
check "a new turn with nothing running is stopped" "stopped: claude-k" "$K_OUT"
check_absent "and no longer working in the background" "background shell" "$K_OUT"

echo "== stuck lanes: back to impl 3 times, with the last cause =="
kround() { # note for the new run
    kx lane node --repo "$K_REPO" --lane k --node impl --status "done" --result pass >/dev/null
    kx lane node --repo "$K_REPO" --lane k --node impl --status running ${1:+--note "$1"} >/dev/null
}
kagent "$K_BLANK" 7
kx lane node --repo "$K_REPO" --lane k --node impl --status running --note "same run" >/dev/null
kround ""; kround ""
check "two rounds are not stuck" "[]" "[$(klane .stuck)]"
kx lane node --repo "$K_REPO" --lane k --node impl --status "done" --result pass >/dev/null
kx lane node --repo "$K_REPO" --lane k --node tests --status failed --result fail --exit 1 >/dev/null
kx lane retry --repo "$K_REPO" --lane k --node tests >/dev/null
kx lane node --repo "$K_REPO" --lane k --node impl --status running >/dev/null
check "the third is, with the failure" "stuck: 3 rounds; last cause: tests failed fail EXIT=1" "$(klane .stuck)"
kround "main conflicts in the panel files"
check "a note of the new run is the cause" "stuck: 4 rounds; last cause: main conflicts in the panel files" "$(klane .stuck)"
check "as an attention line" "! stuck: 4 rounds; last cause: main conflicts" "$(kx status --text --repo "$K_REPO")"
check "and in drift.sh" "STUCK k: stuck: 4 rounds" "$(kx drift --repo "$K_REPO")"
check "which moves no lane to NEEDS YOU" "working" "$(klane .section)"

echo "== stuck lanes: 2 hours in flight =="
kx lane new --repo "$K_REPO" --lane old --pattern solo --idea x --gate true >/dev/null
kold() { kx status --json --repo "$K_REPO" | jq -r '.[] | select(.lane == "old") | "[\(.stuck)]"'; }
K_CLOCK=$(($(date +%s) + 7100))
check "under 2 hours: not stuck" "[]" "$(kold)"
K_CLOCK=$((K_CLOCK + 200))
check "over 2 hours: stuck" "[stuck: 0 rounds, 2h " "$(kold)"
check "with no cause to name" "in flight; last cause: none recorded; waits on: no node runs]" "$(kold)"
echo "== stuck lanes: a queued lane runs nothing by design; the clock starts at its move out of queued =="
K_OF="$(find "$K_REPO/.git/herdr-graph" -name old.yaml | head -n 1)"
yq -i '.state = "queued"' "$K_OF"
check "a queued lane 2 hours old: no stuck line" "[]" "$(kold)"
K_MOVED="$(date -u -d "@$((K_CLOCK - 600))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$((K_CLOCK - 600))" +%Y-%m-%dT%H:%M:%SZ)"
K_MOVED="$K_MOVED" yq -i '.state = "working" | .history += [strenv(K_MOVED) + " state queued -> working: start condition holds"]' "$K_OF"
check "started 10 min ago: not stuck" "[]" "$(kold)"
K_CLOCK=$((K_CLOCK + 7200))
check "started over 2 hours ago with no working node: stuck" "[stuck: 0 rounds, 2h " "$(kold)"
echo "== stuck lanes: 2 hours in flight, but the lane works =="
# the time limit counts only while nothing works: a live working agent or a gate that makes progress
kold_agent() { # status
    jq -cn --arg s "$1" '{agents: {"claude-old": {name: "claude-old", pane_id: "w3:p1", agent: "claude", agent_status: $s, state_change_seq: 1, screen: ""}}}' >"$K_TMP/state.json"
}
with_live "$K_TMP" claude-old kx lane node --repo "$K_REPO" --lane old --node impl --status running --agent claude-old >/dev/null 2>&1
kold_agent working
check "a working agent: not stuck" "[]" "$(kold)"
kold_agent idle
check "an idle agent past the limit: stuck" "[stuck: 0 rounds, 2h " "$(kold)"
check "it says what the lane waits on" "waits on: impl (claude-old, idle)" "$(kold)"
# a landable or merged lane, or one with every node finished, has nothing left to run (F3/F10)
yq -i '.state = "merged"' "$K_OF"
check "a merged lane: no stuck line" "[]" "$(kold)"
check_absent "and no stuck attention item" "stuck:" "$(kx status --json --repo "$K_REPO" | jq -r '.[] | select(.lane == "old") | .attention | join("\n")')"
yq -i '.state = "working"' "$K_OF"
K_ON="$(yq -o=json '.nodes' "$K_OF")"
yq -i '.nodes[] |= (.status = "done")' "$K_OF"
check "every node finished: no stuck line" "[]" "$(kold)"
K_ON="$K_ON" yq -i '.nodes = env(K_ON)' "$K_OF"
check "a node unfinished again: stuck" "[stuck: 0 rounds, 2h " "$(kold)"
# the lane of the finding: landable, every node finished, with stuck rounds recorded
K_KF="$(find "$K_REPO/.git/herdr-graph" -name k.yaml | head -n 1)"
K_KN="$(yq -o=json '.nodes' "$K_KF")"
yq -i '.state = "landable" | .nodes[] |= (.status = "done")' "$K_KF"
check "a landable lane with 4 stuck rounds recorded: no stuck line" "[]" "[$(klane .stuck)]"
check_absent "and no stuck attention item" "stuck:" "$(klane '.attention | join("\n")')"
K_KN="$K_KN" yq -i '.state = "working" | .nodes = env(K_KN)' "$K_KF"
kx lane node --repo "$K_REPO" --lane old --node impl --status "done" --result pass >/dev/null 2>&1
kx lane node --repo "$K_REPO" --lane old --node tests --status running >/dev/null 2>&1
K_GD="$K_REPO/.git/herdr-graph/gates/old" && mkdir -p "$K_GD"
sleep 60 & K_GPID=$!
printf 'ok   one\n' >"$K_TMP/gate.log"
jq -cn --argjson p "$K_GPID" --arg log "$K_TMP/gate.log" --argjson s "$(date +%s)" \
    '{lane: "old", node: "tests", run: "r1", pid: $p, log: $log, started: $s, finished: false}' >"$K_GD/tests.json"
check "a gate that makes progress: not stuck" "[]" "$(kold)"
kill "$K_GPID" 2>/dev/null; wait "$K_GPID" 2>/dev/null
rm -rf "$K_GD"
check "a gate run that is gone: stuck again" "[stuck: 0 rounds, 2h " "$(kold)"

echo "== stuck lanes: role and skill rules =="
for r in implementer fast-implementer; do
    check "$r: never hold a finished commit" "Never hold a finished commit" "$(cat "$PLUGIN/roles/$r.md")"
    check "$r: only the brief's checks first" "run exactly those" "$(cat "$PLUGIN/roles/$r.md")"
done
for f in roles/reviewer.md roles/pr-reviewer.md references/review-brief.md; do
    check "$f: a moved main is a note" "NOTE" "$(cat "$PLUGIN/$f")"
    check "$f: a conflict or broken code is a finding" "is a finding" "$(grep NOTE -A1 "$PLUGIN/$f")"
done
check "the skill says what a stuck lane needs" "**Stuck lanes.**" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md" "${REF_MD[@]}")"

echo "== stuck lanes: a review loop that does not converge says what to do =="
kx lane new --repo "$K_REPO" --lane kp --pattern preview --idea x --gate true >/dev/null
for _ in 1 2 3; do
    with_live "$K_TMP" claude-kp-plan kx lane node --repo "$K_REPO" --lane kp --node plan --status running --agent claude-kp-plan >/dev/null 2>&1
    kx lane node --repo "$K_REPO" --lane kp --node plan --status "done" --result pass >/dev/null 2>&1
    with_live "$K_TMP" codex-kp-review kx lane node --repo "$K_REPO" --lane kp --node review --status running --agent codex-kp-review >/dev/null 2>&1
    kx lane node --repo "$K_REPO" --lane kp --node review --status "done" --result changes >/dev/null 2>&1
done
with_live "$K_TMP" claude-kp-plan kx lane node --repo "$K_REPO" --lane kp --node plan --status running --agent claude-kp-plan >/dev/null 2>&1
kps="$(kx status --json --repo "$K_REPO" | jq -r '.[] | select(.lane == "kp") | .stuck')"
check "a plan review loop is stuck" "stuck: 3 rounds" "$kps"
check "and says what to do: a full sweep by the reviewer" "do: ask review for one full sweep" "$kps"
check "then the class fixed by the node it sends back" "then send plan back to fix each class" "$kps"
check_absent "a loop no reviewer drives gets no review advice" "full sweep" "$(klane .stuck)"

echo "== stuck lanes: review rounds converge (role rules) =="
for r in reviewer pr-reviewer; do
    check "$r: reports the whole class of each finding" "**Sweep each finding's class.**" "$(cat "$PLUGIN/roles/$r.md")"
    check "$r: names the classes found clean" "classes you checked and found clean" "$(cat "$PLUGIN/roles/$r.md")"
done
for r in investigator planner implementer fast-implementer; do
    check "$r: a retry fixes the class, not only the instance" "**On a retry, fix the class.**" "$(cat "$PLUGIN/roles/$r.md")"
    check "$r: and lists what was swept" "list what you swept" "$(cat "$PLUGIN/roles/$r.md")"
done
check "running.md: a stuck review loop gets a full sweep" "ask the reviewer for one full sweep" "$(cat "$PLUGIN"/references/running/*.md)"

rm -rf "$K_TMP"
unset -f kx kagent klane kall kworking kround kold
