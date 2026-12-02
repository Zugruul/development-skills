#!/usr/bin/env bash
# section-lanenotmoved.sh -- sourced by run-tests.sh; do not run standalone.
# A lane whose implementer finished must not stay WORKING without a word: lane.sh new rejects a
# gate whose commands are not found (prose), a ready gate with no gate pane is shown as attention
# (status.sh, resume.sh), and lane.sh set --key gate changes the gate the nodes run too.
# test_prose_gate_rejected, test_ready_gate_without_pane_shown, test_set_gate_updates_nodes.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

N_TMP="$(mktemp -d)"
N_REPO="$N_TMP/repo"
git init -q -b main "$N_REPO" && git -C "$N_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
N_DIR="$N_REPO/.git/herdr-graph"
# nm SCRIPT ARGS...: a plugin script in the repository, the stub herdr first, no tick from a write
nm() { local s="$1"; shift; (cd "$N_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID PATH="$FIX/stub-herdr:$PATH" \
    HERDR_STUB_DIR="$N_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 HERDR_GRAPH_IN_TICK=1 bash "$PLUGIN/scripts/$s.sh" "$@"); }
nl() { yq -r "$2" "$N_DIR/$1.yaml"; }
printf '{}' >"$N_TMP/state.json"

echo "== lanenotmoved: test_prose_gate_rejected =="
out="$(nm lane new --repo "$N_REPO" --lane p1 --pattern solo --idea x \
    --gate "git diff --check origin/main...HEAD && tests of the changed reminder script" 2>&1)"; rc=$?
check_rc "a prose gate is rejected" 2 "$rc"
check "the missing command is named" "tests" "$out"
check "the way out is named" "--gate-unchecked" "$out"
check "no lane file is written" "no" "$([ -e "$N_DIR/p1.yaml" ] && echo yes || echo no)"
out="$(nm lane new --repo "$N_REPO" --lane p2 --pattern solo --idea x --gate "true && no-such-tool-xyz --all; echo done" 2>&1)"; rc=$?
check_rc "any segment counts, after && or ;" 2 "$rc"
check "the missing command of that segment is named" "no-such-tool-xyz" "$out"
out="$(nm lane new --repo "$N_REPO" --lane p3 --pattern solo --idea x --gate "cd . && FOO=1 BAR='a b' true || echo 'x && nope-in-quotes'; git status" 2>&1)"; rc=$?
check_rc "cd, env assignments and quoted text pass" 0 "$rc"
mkdir -p "$N_REPO/scripts" && printf '#!/bin/sh\nexit 0\n' >"$N_REPO/scripts/check.sh" && chmod +x "$N_REPO/scripts/check.sh"
out="$(nm lane new --repo "$N_REPO" --lane p4 --pattern solo --idea x --gate "./scripts/check.sh --all" 2>&1)"; rc=$?
check_rc "a script of the repository passes" 0 "$rc"
mkdir -p "$N_TMP/home/tools/bin" && printf '#!/bin/sh\nexit 0\n' >"$N_TMP/home/tools/bin/only-here-lint" && chmod +x "$N_TMP/home/tools/bin/only-here-lint"
# shellcheck disable=SC2016  # the gate as the user writes it, its variables not expanded here
out="$(HOME="$N_TMP/home" nm lane new --repo "$N_REPO" --lane p6 --pattern solo --idea x --gate 'PATH=$HOME/tools/bin:$PATH; true && only-here-lint --all' 2>&1)"; rc=$?
check_rc "a PATH=... statement of the gate is honoured" 0 "$rc"
# shellcheck disable=SC2016
out="$(HOME="$N_TMP/home" nm lane new --repo "$N_REPO" --lane p7 --pattern solo --idea x --gate 'PATH=${HOME}/tools/bin:${PATH} only-here-lint' 2>&1)"; rc=$?
check_rc "a PATH=... prefix of one command is honoured" 0 "$rc"
# shellcheck disable=SC2016
out="$(HOME="$N_TMP/home" nm lane new --repo "$N_REPO" --lane p8 --pattern solo --idea x --gate 'PATH=$HOME/nowhere:$PATH; only-here-lint' 2>&1)"; rc=$?
check_rc "a PATH that does not hold the command still fails" 2 "$rc"
check "and names it" "only-here-lint" "$out"
out="$(nm lane new --repo "$N_REPO" --lane r1 --pattern solo --idea x --gate "true 2>&1 | cat" 2>&1)"; rc=$?
check_rc "a 2>&1 redirection is no command separator" 0 "$rc"
check_absent "no number is named as a command" "GATE NOT FOUND" "$out"
out="$(nm lane new --repo "$N_REPO" --lane r2 --pattern solo --idea x --gate "true >&2" 2>&1)"; rc=$?
check_rc "a >&2 redirection passes" 0 "$rc"
out="$(nm lane new --repo "$N_REPO" --lane r3 --pattern solo --idea x --gate "true &>/dev/null && true &>> log" 2>&1)"; rc=$?
check_rc "&> and &>> redirections pass" 0 "$rc"
out="$(nm lane new --repo "$N_REPO" --lane r4 --pattern solo --idea x --gate "> log 2> err true >| log2" 2>&1)"; rc=$?
check_rc "redirection words before the command are skipped" 0 "$rc"
# each complete redirection operator, its target separate or attached: never a command
i=0
for g in ">| out.txt true" ">|out.txt true" ">& 2 true" ">&2 true" "<& 0 true" "<&0 true" "<> in.txt true" "<>in.txt true" "true 2>| err.txt" "true 1<> io.txt"; do
    i=$((i + 1))
    out="$(nm lane new --repo "$N_REPO" --lane "ro$i" --pattern solo --idea x --gate "$g" 2>&1)"; rc=$?
    check_rc "the redirection target in '$g' is no command" 0 "$rc"
done
out="$(nm lane new --repo "$N_REPO" --lane ro-miss --pattern solo --idea x --gate "<> in.txt no-such-tool-xyz" 2>&1)"; rc=$?
check_rc "the command after a <> target is still checked" 2 "$rc"
check "and named" "no-such-tool-xyz (in:" "$out"
out="$(nm lane new --repo "$N_REPO" --lane r5 --pattern solo --idea x --gate "true 2>&1 | no-such-tool-xyz" 2>&1)"; rc=$?
check_rc "the command after a redirection and a pipe is still checked" 2 "$rc"
check "and named" "no-such-tool-xyz" "$out"
out="$(nm lane new --repo "$N_REPO" --lane r6 --pattern solo --idea x --gate "PATH=/nonexistent true && git status" 2>&1)"; rc=$?
check_rc "a PATH=... prefix applies only to its own command" 0 "$rc"
check_absent "the later command is not named" "GATE NOT FOUND" "$out"
out="$(nm lane new --repo "$N_REPO" --lane p5 --pattern solo --idea x --gate "tests of the thing" --gate-unchecked 2>&1)"; rc=$?
check_rc "--gate-unchecked keeps the gate as written" 0 "$rc"
check "the unchecked gate is stored" "tests of the thing" "$(nl p5 .graph.tests.gate)"

echo "== lanenotmoved: test_ready_gate_without_pane_shown =="
# a gate with a command to run (a gate of "true" passes at once); the lane owns no workspace, so no tab opens
nm lane new --repo "$N_REPO" --lane g1 --pattern solo --idea x --gate "true && true" >/dev/null
nm lane node --repo "$N_REPO" --lane g1 --node impl --status "done" --result pass >/dev/null 2>&1
json="$(nm status --json --repo "$N_REPO" 2>/dev/null)"
att="$(jq -r '.[] | select(.lane == "g1") | .attention[]' <<<"$json")"
check "status.sh --json: attention for the ready gate" "gate tests ready but not started" "$att"
check "it names the gate tab key" "lane.sh set --key gate_pane" "$att"
check "status.sh --text shows it under the lane" "! gate tests ready but not started" "$(nm status --text --cached --repo "$N_REPO" 2>/dev/null)"
res="$(nm resume --repo "$N_REPO" 2>/dev/null)"
check "resume.sh next: says the same" "next: gate tests ready but not started" "$res"
nm lane set --repo "$N_REPO" --lane g1 --key gate_pane --value w-g1:p5 >/dev/null
nm engine tick --repo "$N_REPO" >/dev/null 2>&1 || true
json="$(nm status --json --cached --repo "$N_REPO" 2>/dev/null)"
check_absent "with a gate pane: no such attention" "ready but not started" "$(jq -r '.[] | select(.lane == "g1") | .attention[]' <<<"$json")"

echo "== lanenotmoved: test_set_gate_updates_nodes =="
nm lane new --repo "$N_REPO" --lane s1 --pattern solo --idea x --gate "echo old" >/dev/null
out="$(nm lane set --repo "$N_REPO" --lane s1 --key gate --value "echo new" 2>&1)"; rc=$?
check_rc "set --key gate works" 0 "$rc"
check "the top-level gate changes" "echo new" "$(nl s1 .gate)"
check "the gate node's copy changes too" "echo new" "$(nl s1 .graph.tests.gate)"
check "the history names the node" "tests" "$(nl s1 '.history[-1]')"
out="$(nm lane set --repo "$N_REPO" --lane s1 --key gate --value "tests of it" 2>&1)"; rc=$?
check_rc "a prose gate is rejected by set too" 2 "$rc"
check "the node keeps its gate" "echo new" "$(nl s1 .graph.tests.gate)"

rm -rf "$N_TMP"
unset -f nm nl
