#!/usr/bin/env bash
# section-approval.sh -- sourced by run-tests.sh; do not run standalone.
# One-click plan approval (panel UX plan, PR 5): the approval question is the one question recorded
# with lane.sh ask --purpose plan-approval, on a human node that needs a plan node directly or not
# (state.sh plan_approval_node), with its plan file (--ref) and its answer options (--option).
# view.json copies purpose, ref and options, and says approval_ok only for that question while its
# node is still eligible. A question without the purpose is never an approval question.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

P_TMP="$(mktemp -d)"
P_REPO="$P_TMP/repo"
git init -q -b main "$P_REPO" && git -C "$P_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
P_STATE_OLD="$XDG_STATE_HOME"; export XDG_STATE_HOME="$P_TMP/state" XDG_CONFIG_HOME="$P_TMP/config"
pa() { local s="$1"; shift; (cd "$P_REPO" && PATH="$FIX/stub-herdr:$FIX/stub-gh:$PATH" HERDR_STUB_DIR="$P_TMP" GH_STUB_DIR="$P_TMP" NO_COLOR=1 bash "$PLUGIN/scripts/$s.sh" "$@" 2>&1); }
pask() { pa lane ask --repo "$P_REPO" "$@"; }
pl() { pa lane show --repo "$P_REPO" --lane "$1" --json | jq -r "$2"; }
pv() { pa status --json --repo "$P_REPO" | jq -r --arg l "$1" ".[] | select(.lane == \$l) | $2"; }
pnode() { pa lane node --repo "$P_REPO" "$@" >/dev/null; }
printf '{}' >"$P_TMP/gh.json"
printf '{}' >"$P_TMP/state.json"
PLAN="$P_TMP/reports/ap-plan-r1.md"
mkdir -p "$P_TMP/reports"
printf '# Plan\n\n## TL;DR\n- do it\n' >"$PLAN"
printf 'notes\n' >"$P_TMP/reports/notes.txt"

# preview: approve needs review, which needs plan (approve needs the plan indirectly)
pa lane new --repo "$P_REPO" --lane ap --pattern preview --idea x --gate true >/dev/null
pnode --lane ap --node plan --status "done" --result pass --ref "$PLAN"
pnode --lane ap --node review --status "done" --result pass --ref "$PLAN"
# a human node with a plan node and an independent spike node before it
cat >"$P_TMP/mixed.yaml" <<'YAML'
when: "test: an approval node with one plan dependency and one independent dependency"
inputs: [idea]
nodes:
  plan:
    agent: investigator
    access: read
    brief: "Plan {idea}"
  spike:
    agent: investigator
    access: read
    brief: "Spike {idea}"
  approve:
    human: "Approve?"
    needs: [plan, spike]
  impl:
    agent: implementer
    access: write
    needs: [approve]
    brief: "Do {idea}"
YAML
pa lane new --repo "$P_REPO" --lane mixed --pattern-file "$P_TMP/mixed.yaml" --idea x --gate true >/dev/null
# a human node with no plan node anywhere before it
cat >"$P_TMP/noplan.yaml" <<'YAML'
when: "test: a human node with no plan upstream"
inputs: [idea]
nodes:
  impl:
    agent: implementer
    access: write
    brief: "Do {idea}"
  approve:
    human: "Ship it?"
    needs: [impl]
YAML
pa lane new --repo "$P_REPO" --lane noplan --pattern-file "$P_TMP/noplan.yaml" --idea x --gate true >/dev/null

echo "== approval: plan_approval_node, direct, indirect and mixed =="
# shellcheck disable=SC1091  # the engine's own jq defs (STATE_JQ), sourced at run time
elig() { (cd "$P_REPO" && . "$PLUGIN/scripts/src/common.sh" && . "$PLUGIN/scripts/src/state.sh" &&
    yq -o=json "$(lane_dir "$P_REPO")/$1.yaml" | jq -r --arg n "$2" "$STATE_JQ"' [plan_approval_node($n), isplan($n)] | map(tostring) | join(" ")'); }
check "a node that needs a plan through a review is eligible" "true" "$(elig ap approve)"
check "a node with a plan and an independent spike before it is eligible" "true false" "$(elig mixed approve)"
check "a human node with no plan upstream is not eligible" "false false" "$(elig noplan approve)"
check "an agent node is never eligible" "false" "$(elig ap impl | cut -d' ' -f1)"

echo "== approval: --option is stored and kept, its limits are refused =="
out="$(pask --lane noplan --node approve --kind human --text "Ship it?" --option Yes --option "Not yet")"
check "a question with options is recorded" "QUESTION 1" "$out"
check "its options are stored in their order" '["Yes","Not yet"]' "$(pl noplan '.questions[0].options | tojson')"
check "no purpose without --purpose" "null" "$(pl noplan '.questions[0].purpose')"
pa lane answer --repo "$P_REPO" --lane noplan --id 1 --text Yes >/dev/null
check "the options stay after the answer" '["Yes","Not yet"]' "$(pl noplan '.questions[0].options | tojson')"
out="$(pask --lane noplan --text q --option 1 --option 2 --option 3 --option 4 --option 5 --option 6 --option 7)"; rc=$?
check_rc "a 7th option is refused" 2 "$rc"
check "with a clear message" "at most 6" "$out"
out="$(pask --lane noplan --text q --option "$(printf 'a\tb')")"; rc=$?
check_rc "an option with a control character is refused" 2 "$rc"
out="$(pask --lane noplan --text q --option "-rf")"; rc=$?
check_rc "an option with a leading - is refused" 2 "$rc"
out="$(pask --lane noplan --text q --option "$(printf '%041d' 0)")"; rc=$?
check_rc "an option longer than 40 characters is refused" 2 "$rc"
check "nothing was recorded by a refused ask" "1" "$(pl noplan '.questions | length')"

echo "== approval: --purpose plan-approval is checked when the question is made =="
pr() { pask --lane ap --text "Approve the plan?" --purpose plan-approval "$@"; }
out="$(pr --node approve --kind agent --ref "$PLAN")"; rc=$?
check_rc "refused with --kind agent" 2 "$rc"
check "it names the kind" "--kind human" "$out"
out="$(pr --kind human --ref "$PLAN")"; rc=$?
check_rc "refused without --node" 2 "$rc"
out="$(pask --lane noplan --text x --purpose plan-approval --kind human --node approve --ref "$PLAN")"; rc=$?
check_rc "refused on a node that needs no plan" 2 "$rc"
check "it says why" "not a plan approval node" "$out"
out="$(pr --node approve --kind human)"; rc=$?
check_rc "refused without --ref" 2 "$rc"
out="$(pr --node approve --kind human --ref "$P_TMP/reports")"; rc=$?
check_rc "refused with a --ref that is a directory" 2 "$rc"
out="$(pr --node approve --kind human --ref "$P_TMP/reports/notes.txt")"; rc=$?
check_rc "refused with a --ref that is no .md file" 2 "$rc"
out="$(pask --lane ap --text x --purpose other --kind human --node approve --ref "$PLAN")"; rc=$?
check_rc "an unknown purpose is refused" 2 "$rc"
check "no refused ask was recorded (only the lane's own plan item)" "0" "$(pl ap '[(.questions // [])[] | select(.plan != true)] | length')"
check "the lane recorded its finished plan at the approval node itself" "1 approve" "$(pl ap '[(.questions // [])[] | select(.plan == true)] | "\(length) \(.[0].node)"')"

out="$(pa lane ask --repo "$P_REPO" --lane ap --node approve --kind human --purpose plan-approval --title "Approve plan" \
    --text "Approve the plan?" --ref ../reports/ap-plan-r1.md --option Approve --option "Request changes")"
check "the approval question is recorded" "QUESTION 1" "$out"
check "its purpose is stored" "plan-approval" "$(pl ap '.questions[0].purpose')"
check "its ref is the absolute path of the plan" "$PLAN" "$(pl ap '.questions[0].ref')"
check "its options are stored" '["Approve","Request changes"]' "$(pl ap '.questions[0].options | tojson')"
out="$(pr --node approve --kind human --ref "$PLAN" --option Approve)"; rc=$?
check_rc "a second open approval question on the node is refused" 2 "$rc"
check "it names the open one" "question 1" "$out"

echo "== approval: view.json binds the approval to the one question =="
out="$(pask --lane ap --node approve --kind human --text "Also post a note?" --ref "$PLAN" --option Approve --option "Request changes")"
check "a second human question on the same node is recorded without purpose" "QUESTION 2" "$out"
pa engine tick --repo "$P_REPO" --lane ap --no-gh >/dev/null
check "question 1 has the purpose in view.json" "plan-approval" "$(pv ap '.questions[] | select(.id == 1) | .purpose')"
check "question 1 is approval_ok" "true" "$(pv ap '.questions[] | select(.id == 1) | .approval_ok')"
check "question 1 carries its ref" "$PLAN" "$(pv ap '.questions[] | select(.id == 1) | .ref')"
check "question 1 carries its options" '["Approve","Request changes"]' "$(pv ap '.questions[] | select(.id == 1) | .options | tojson')"
check "question 2 has no purpose and no approval_ok, with options and the same ref" "null null" "$(pv ap '.questions[] | select(.id == 2) | "\(.purpose) \(.approval_ok)"')"
check "question 2 keeps its options" '["Approve","Request changes"]' "$(pv ap '.questions[] | select(.id == 2) | .options | tojson')"

# a pattern change after the ask: the node no longer needs a plan, so the approval is no longer ok
lf="$P_REPO/.git/herdr-graph/ap.yaml"
yq -i '.graph.approve.needs = []' "$lf"
pa engine tick --repo "$P_REPO" --lane ap --no-gh >/dev/null
check "the approval is not ok once the node is no longer eligible" "plan-approval false" "$(pv ap '.questions[] | select(.id == 1) | "\(.purpose) \(.approval_ok)"')"
yq -i '.graph.approve.needs = ["review"]' "$lf"

pa lane answer --repo "$P_REPO" --lane ap --id 1 --text Approve >/dev/null
out="$(pr --node approve --kind human --ref "$PLAN" --option Approve)"
check "after the answer a new approval question may be made" "QUESTION 3" "$out"

echo "== approval: plan-view.sh answer reads an option label =="
check "Approve, the option label, approves" "APPROVE" "$(pa plan-view answer --lane ap --dir "$P_TMP/reports" --text Approve)"
check "Request changes: <why> is a change request with the why" "REQUEST CHANGES split the step" "$(pa plan-view answer --lane ap --dir "$P_TMP/reports" --text "Request changes: split the step")"
check "other text stays a change request" "REQUEST CHANGES approve later" "$(pa plan-view answer --lane ap --dir "$P_TMP/reports" --text "approve later")"

echo "== approval: the orchestrate skill records the approval question with its purpose =="
check "the skill's approval step names the lane's own record (lane.sh plan, ask-plan)" "The lane records it (\`lane.sh plan\`): use its \`ask-plan #N\` question" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "running.md records it with the plan file as --ref and the answer options" '--ref <newest plan md> --option Approve --option "Request changes"' "$(cat "$PLUGIN/references/running.md")"
check "a view option is never an --option" "never an --option" "$(cat "$PLUGIN/references/running.md")"

export XDG_STATE_HOME="$P_STATE_OLD"
rm -rf "${P_TMP:?}"
