#!/usr/bin/env bash
# section-onestart.sh -- sourced by run-tests.sh; do not run standalone.
# One command starts a lane with its gate policy, its model and its start time:
# lane.sh new ... --gate-policy VALUE --input model=M --queued --after now. The policy is the lane's own
# (session.sh setting gate-policy ... --lane), stored before the lane file, so no tick sees the lane without it.
# test_onestart_solo, test_onestart_types; the values and refusals: section-onestartpolicy.sh.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

O_TMP="$(mktemp -d)"
O_REPO="$O_TMP/repo"
git init -q -b main "$O_REPO" && git -C "$O_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
O_ROOT="$(cd "$O_REPO" && pwd -P)"
O_DIR="$O_REPO/.git/herdr-graph"
O_BIN="$O_TMP/bin" && mkdir -p "$O_BIN" "$O_REPO/.herdr-graph"
for k in claude codex; do printf '#!/bin/sh\nexit 0\n' >"$O_BIN/$k"; chmod +x "$O_BIN/$k"; done
os() { local s="$1"; shift; (cd "$O_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_GRAPH_IN_TICK XDG_CONFIG_HOME="$O_TMP/config" PATH="$FIX/stub-herdr:$O_BIN:$PATH" HERDR_STUB_DIR="$O_TMP" HERDR_STUB_KINDS="claude, codex" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
ol() { yq -r "$2" "$O_DIR/$1.yaml"; }
# opol LANE [SESSION]: the lane's own policy in the session file, "preset|text"
opol() { os session show --json --session "${2:-graph}" 2>/dev/null | jq -r --arg k "$O_ROOT|$1" '(.gatepolicy.lanes[$k] // {}) | "\(.preset // "")|\(.text // "")"'; }
ost() { printf '{}' >"$O_TMP/state.json"; : >"$O_TMP/calls.log"; }
ost
printf 'The prepared brief: add the export button.\n' >"$O_TMP/brief.md"

echo "== one start: test_onestart_solo =="
git -C "$O_REPO" branch feat/s1 main
out="$(os lane new --repo "$O_REPO" --lane s1 --pattern solo --why "a change in one area" --idea "export button" --gate true --branch feat/s1 \
    --gate-policy fast --input model=opus --queued --after now --brief "$O_TMP/brief.md" --path "$O_TMP/wt-s1" 2>&1)"; rc=$?
check_rc "one command makes the lane" 0 "$rc"
check "it says the policy" "GATE POLICY s1 fast" "$out"
check "the policy is the lane's own" "fast|" "$(opol s1)"
check "the status table shows it as the lane's" "  s1          local: focused+shellcheck  remote: CI ignored       (lane)" "$(os session setting gate-policy status --repo "$O_REPO" 2>&1)"
check "the lane runs, with no second command" "working" "$(ol s1 .state)"
check "its first agent runs" "running" "$(ol s1 .nodes.impl.status)"
check "with the model" "--model opus" "$(cat "$O_TMP/calls.log")"
check "and the brief" "The prepared brief: add the export button." "$(jq -r '[.agents[].last_prompt] | join("\n")' "$O_TMP/state.json")"

echo "== one start: test_onestart_types =="
for t in solo pair fast hotfix preview atomic improve; do
    git -C "$O_REPO" branch "feat/t-$t" main
    ost
    os lane new --repo "$O_REPO" --lane "t-$t" --pattern "$t" --why "a test" --words "the user names $t" --idea x --gate true --branch "feat/t-$t" \
        --input quick=true --input base=main --input remote=origin --gate-policy strict --queued --after now --path "$O_TMP/wt-$t" >/dev/null 2>&1
    check "$t: the policy is set by the one command" "strict|" "$(opol "t-$t")"
    check "$t: the lane started" "start condition holds" "$(ol "t-$t" '.history | join("\n")')"
done

for w in "$O_TMP"/wt-*; do git -C "$O_REPO" worktree remove --force "$w" 2>/dev/null; done
stop_loops
rm -rf "${O_TMP:?}"
unset -f os ol opol ost
