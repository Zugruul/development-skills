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

echo "-- a marked lane's question: its text goes to the protected folder"
git -C "$L6_REPO" checkout -q main
l6 lane new --repo "$L6_REPO" --lane q1 --pattern pair --idea "invented work" --owner graph --gate true >/dev/null
l6 lane mark --repo "$L6_REPO" --lane q1 --tags phi --from "test" >/dev/null
l6 lane new --repo "$L6_REPO" --lane q2 --pattern pair --idea "plain work" --owner graph --gate true >/dev/null
out="$(l6 lane ask --person access --repo "$L6_REPO" --lane q1 --node impl --kind agent --text "Should I email jane.roewen@example.org about Mrs. Jane Roewen?")"
qid="$(printf '%s' "$out" | sed -n 's/^QUESTION \([0-9]*\).*/\1/p')"
check "question: it is raised" "QUESTION" "$out"
lj="$(yq -o=json '.' "$L6_DIR/q1.yaml")"
check_absent "question: the lane file never holds its text" "Roewen" "$lj"
check "question: the lane file says it is protected" "protected" "$(jq -r '.questions[-1].text' <<<"$lj")"
check_eq "question: it is flagged" "true" "$(jq -r '.questions[-1].protected' <<<"$lj")"
qf="$L6_DIR/protected/questions/q1-$qid.md"
check "question: the protected file holds the text" "jane.roewen@example.org" "$(cat "$qf" 2>/dev/null)"
check_eq "question: the protected file is mode 600" "600" "$(stat -c %a "$qf" 2>/dev/null || stat -f %Lp "$qf" 2>/dev/null)"
check_eq "question: its ref is the protected file" "$qf" "$(jq -r '.questions[-1].ref' <<<"$lj")"
out="$(l6 lane ask --person access --repo "$L6_REPO" --lane q2 --node impl --kind agent --text "Which base, main or next?")"
check "question: a plain lane keeps its text" "Which base" "$(yq -r '.questions[-1].text' "$L6_DIR/q2.yaml")"

echo "-- AFK never answers a marked lane's question"
out="$(l6 lane answer --repo "$L6_REPO" --lane q1 --id "$qid" --by afk --text "yes")"; rc=$?
check_rc "afk: an AFK answer to a marked lane is refused" 6 "$rc"
check "afk: it says the question waits for the user" "NEEDS A PERSON (secret)" "$out"
out="$(l6 decide add --class answer --lane q1 --repo "$L6_REPO" --node impl --what "answer yes" --why "x" --source "the user said yes" --reversible yes --undo "none")"; rc=$?
check_rc "afk: decide.sh refuses a decision on a marked lane's question" 6 "$rc"
check "afk: with the reason" "NEEDS A PERSON (secret)" "$out"
l6 lane answer --repo "$L6_REPO" --lane q1 --id "$qid" --text "yes" >/dev/null; rc=$?
check_rc "afk: the user's own answer is recorded" 0 "$rc"

echo "-- RESULT refs and notes of a marked lane go through the placeholders"
l6 lane node --repo "$L6_REPO" --lane q1 --node impl --status "done" --result question --ref "asked about jane.roewen@example.org" --note "for Mrs. Jane Roewen" >/dev/null
lj="$(yq -o=json '.' "$L6_DIR/q1.yaml")"
check_absent "result: no raw value in the lane file" "Roewen" "$lj"
check "result: the ref holds the placeholder" "[email]" "$(jq -r '.nodes.impl.ref' <<<"$lj")"
l6 lane node --repo "$L6_REPO" --lane q2 --node impl --status "done" --result question --ref "asked about jane.roewen@example.org" >/dev/null
check "result: a plain lane keeps its ref" "jane.roewen@example.org" "$(yq -r '.nodes.impl.ref' "$L6_DIR/q2.yaml")"

echo "-- orchestrator: strict refuses a blind chat while a lane is marked"
L6S_CFG="$L6_TMP/strict-config" L6S_FILE="$L6_TMP/strict-config/herdr-graph/data-rules.yaml"
mkdir -p "$L6S_CFG/herdr-graph"
cat >"$L6S_FILE" <<'EOF'
version: 1
answer: protected
orchestrator: strict
profiles:
  claude-enterprise:
    kind: claude
    env: {CLAUDE_CONFIG_DIR: "~/.claude-enterprise"}
    verify: {check: claude-auth, org_id: org-ent}
    may_handle: [phi, pii, baa]
EOF
l6s_confirm() {
    local h
    h="$(yq -o=json '.' "$L6S_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$L6S_FILE"
    chmod 600 "$L6S_FILE"
}
l6s_confirm
printf '{"result": "VERIFIED", "profile": "claude-enterprise"}\n' >"$L6_TMP/vf.json"
l6s() { (cd "$L6_REPO" && env -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE HOME="$L6_TMP" XDG_CONFIG_HOME="$L6S_CFG" "$@" bash "$PLUGIN/scripts/data-rules.sh" strict-check --repo "$L6_REPO" 2>&1); }
out="$(l6s)"; rc=$?
check_rc "strict: a blind chat with a marked lane is refused" 6 "$rc"
check "strict: it says what to do" "Start the orchestrator with an allowed profile" "$out"
check_absent "strict: it names no lane" "secret" "$out"
out="$(l6s HERDR_GRAPH_PROFILE=claude-enterprise HERDR_GRAPH_VERIFY_FILE="$L6_TMP/vf.json")"; rc=$?
check_rc "strict: a chat on a verified profile that covers the marks starts" 0 "$rc"
yq -i '.orchestrator = "blind"' "$L6S_FILE"; l6s_confirm
out="$(l6s)"; rc=$?
check_rc "strict: blind (the default) never refuses" 0 "$rc"
check "start.sh runs the strict check before the session starts" "strict-check" "$(sed -n '/^set_key()/,$!p' "$PLUGIN/scripts/start.sh")"

rm -rf "${L6_TMP:?}"
