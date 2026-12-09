#!/usr/bin/env bash
# section-datarulesleaks.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules, phase 6: the leak guards. A marked lane gives no note to the feedback loop; a commit
# message, pull request or issue text written from a marked lane's checkout may hold no PII shape
# (the tool guard; trailer lines are exempt); `data-rules.sh leak-check` says the same for a text.
# Invented data only.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: the leak guards =="

L6_TMP="$(cd "$(mktemp -d)" && pwd -P)"
L6_CFG="$L6_TMP/config" L6_REPO="$L6_TMP/repo" L6_STATE="$L6_TMP/state"
mkdir -p "$L6_CFG/herdr-graph" "$L6_STATE"
git init -q -b main "$L6_REPO" && git -C "$L6_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$L6_REPO" branch feat/secret && git -C "$L6_REPO" branch feat/plain
L6_DIR="$L6_REPO/.git/herdr-graph"
mkdir -p "$L6_DIR"
printf 'lane: secret\npattern: pair\nstate: working\nbranch: feat/secret\ndata: {tags: [phi], from: ["test"]}\n' >"$L6_DIR/secret.yaml"
printf 'lane: plain\npattern: pair\nstate: working\nbranch: feat/plain\n' >"$L6_DIR/plain.yaml"
printf 'version: 1\nanswer: none\n' >"$L6_CFG/herdr-graph/data-rules.yaml"
chmod 600 "$L6_CFG/herdr-graph/data-rules.yaml"
l6() { local s="$1"; shift; (cd "$L6_REPO" && env -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$L6_TMP" HERDR_PANE_ID=w1:p1 \
    HOME="$L6_TMP" XDG_CONFIG_HOME="$L6_CFG" XDG_STATE_HOME="$L6_STATE" bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
g() { # guard of a Bash call from the checkout on BRANCH: stderr, then rc=N
    local br="$1" cmd="$2" out rc
    git -C "$L6_REPO" checkout -q "$br"
    out="$(cd "$L6_REPO" && jq -cn --arg c "$cmd" --arg cwd "$L6_REPO" '{hook_event_name: "PreToolUse", cwd: $cwd, tool_name: "Bash", tool_input: {command: $c}}' |
        env -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE HOME="$L6_TMP" XDG_CONFIG_HOME="$L6_CFG" bash "$PLUGIN/scripts/data-rules.sh" guard 2>&1)"; rc=$?
    printf '%s\nrc=%s\n' "$out" "$rc"
}

echo "-- the feedback loop takes no note of a marked lane"
printf '{}' >"$L6_TMP/state.json"
l6 session set --key pane --value w1:p1 >/dev/null
l6 session set --key feedback --value on >/dev/null
out="$(l6 feedback add --lane secret --repo "$L6_REPO" --from orchestrator --text "the brief named no base commit")"; rc=$?
check_rc "feedback: a note of a marked lane exits 4" 4 "$rc"
check "feedback: it says why" "PROTECTED LANE" "$out"
out="$(l6 feedback add --lane plain --repo "$L6_REPO" --from orchestrator --text "the brief named no base commit")"; rc=$?
check_rc "feedback: a note of a plain lane is added" 0 "$rc"
l6 feedback due --lane secret >/dev/null; rc=$?
check_rc "feedback: a marked lane is never due" 1 "$rc"

echo "-- leak-check: PII shapes in a text of a marked lane"
out="$(printf 'fix: the intake of PAY-131\n\nreported by jane.roewen@example.org\n' | l6 data-rules leak-check --lane secret --repo "$L6_REPO")"; rc=$?
check_rc "leak-check: an email in a marked lane's text exits 3" 3 "$rc"
check "leak-check: it names the line" "PROTECTED TEXT line 3" "$out"
check_absent "leak-check: it never prints the value" "jane.roewen" "$out"
out="$(printf 'fix: the intake of PAY-131\n\nCo-Authored-By: Some Bot <bot@example.org>\nSigned-off-by: T Tester <t@example.org>\n' | l6 data-rules leak-check --lane secret --repo "$L6_REPO")"; rc=$?
check_rc "leak-check: trailer lines are exempt" 0 "$rc"
printf 'call 555-867-5309 now\n' | l6 data-rules leak-check --lane secret --repo "$L6_REPO" >/dev/null; rc=$?
check_rc "leak-check: a phone number" 3 "$rc"
printf 'id 123-45-6789\n' | l6 data-rules leak-check --lane secret --repo "$L6_REPO" >/dev/null; rc=$?
check_rc "leak-check: an SSN" 3 "$rc"
printf 'reported by jane.roewen@example.org\n' | l6 data-rules leak-check --lane plain --repo "$L6_REPO" >/dev/null; rc=$?
check_rc "leak-check: a plain lane passes" 0 "$rc"

echo "-- the guard: commits and GitHub text from a marked lane's checkout"
out="$(g feat/secret "git commit -m 'fix: intake, reported by jane.roewen@example.org'")"
check "guard: a commit message with an email is denied" "rc=2" "$out"
check "guard: it says the lane is marked" "PROTECTED TEXT" "$out"
check_absent "guard: it never prints the value" "jane.roewen" "$(printf '%s' "$out" | sed -n '1p')"
check "guard: a clean commit message passes" "rc=0" "$(g feat/secret "git commit -m 'fix: the intake of PAY-131'")"
check "guard: a trailer passes" "rc=0" "$(g feat/secret "git commit -m 'fix: intake' -m 'Signed-off-by: T Tester <t@example.org>'")"
check "guard: a pull request body is checked" "rc=2" "$(g feat/secret "gh pr create --title 'fix: intake' --body 'for Mrs. Jane Roewen'")"
check "guard: a comment too" "rc=2" "$(g feat/secret "gh pr comment 12 --body 'call 555-867-5309'")"
printf 'fix: intake\n\nreported by jane.roewen@example.org\n' >"$L6_TMP/msg.txt"
check "guard: a message file is read" "rc=2" "$(g feat/secret "git commit -F '$L6_TMP/msg.txt'")"
check "guard: a body file is read" "rc=2" "$(g feat/secret "gh pr create --title x --body-file '$L6_TMP/msg.txt'")"
check "guard: a plain lane's checkout is not checked" "rc=0" "$(g feat/plain "git commit -m 'reported by jane.roewen@example.org'")"
check "guard: other calls from a marked checkout pass" "rc=0" "$(g feat/secret "echo jane.roewen@example.org")"

rm -rf "${L6_TMP:?}"
