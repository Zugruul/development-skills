#!/usr/bin/env bash
# section-instructions.sh -- sourced by run-tests.sh; do not run standalone.
# The instructions (plan C.10, G.8, H; required items 4 and 5): one short orchestrate skill that
# runs the engine and does its lines; the approval options named once; the "no lane stays blocked"
# duty; the test rule written once in the implementer role, the rest pointing to it; concurrency
# keeps only the cap; the atomic section is a reference; the reviewer's moved main is a note.
# test_approve_options_once (33).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== instructions: the orchestrate skill =="
OR="$PLUGIN/skills/orchestrate/SKILL.md"
check_rc "orchestrate is 25 KB or less" 0 "$([ "$(wc -c <"$OR")" -le 25000 ] && echo 0 || echo 1)"
check "it runs the engine" 'engine.sh" tick' "$(cat "$OR")"
check "and does its DO lines" "Do every \`DO\` line" "$(cat "$OR")"
check "no lane stays blocked: it acts before it asks (required item 4)" "No lane stays blocked." "$(cat "$OR")"
check "with the actions it takes first" "merge the base into a branch that fell behind" "$(cat "$OR")"
check "the atomic lane is a reference" "references/atomic.md" "$(cat "$OR")"
check_absent "not a section of the skill" "## The atomic lane" "$(cat "$OR")"

echo "== instructions: test_approve_options_once (33) =="
for o in '"Approve"' '"See visual plan (HTML)"' '"See Markdown plan"' '"Request changes"'; do
    check "orchestrate names $o once" "1" "$(grep -o "$o" "$OR" | wc -l | tr -d ' ')"
    check "no other skill, pattern or reference repeats $o" "" "$(grep -l -- "$o" "$PLUGIN"/skills/*/SKILL.md "$PLUGIN"/patterns/*.yaml "$PLUGIN"/references/*.md | grep -v '/orchestrate/')"
done
check "the step names the isplan rule for which nodes get the question" "isplan rule" "$(cat "$OR")"

echo "== instructions: the test rule, written once (required item 5) =="
check "the implementer role holds it" "Run the full gate once, at the very end, after your last commit" "$(cat "$PLUGIN/roles/implementer.md")"
check "only there" "1" "$(grep -l 'Run the full gate once, at the very end' "$PLUGIN"/roles/*.md "$PLUGIN"/references/*.md "$PLUGIN"/skills/*/SKILL.md | wc -l | tr -d ' ')"
for f in references/brief-format.md references/running.md roles/fast-implementer.md roles/atomic-implementer.md; do
    check "$f points to it" "implementer.md" "$(cat "$PLUGIN/$f")"
done

echo "== instructions: concurrency, the reviewer, the README =="
check_rc "concurrency keeps only the cap" 0 "$([ "$(wc -c <"$PLUGIN/skills/concurrency/SKILL.md")" -le 3000 ] && echo 0 || echo 1)"
check "and names the engine's cap" "HERDR_GRAPH_CAP" "$(cat "$PLUGIN/skills/concurrency/SKILL.md")"
check "a moved main is a note for the reviewer" "write it as a NOTE" "$(cat "$PLUGIN/roles/reviewer.md")"
check "README: the engine replaces the orchestrator's own drivers" "engine.sh replaces" "$(cat "$PLUGIN/README.md")"
check "README: old plugin versions are sunset, in one sentence" "Old plugin versions are sunset" "$(cat "$PLUGIN/README.md")"
