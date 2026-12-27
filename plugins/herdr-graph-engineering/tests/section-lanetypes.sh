#!/usr/bin/env bash
# section-lanetypes.sh -- sourced by run-tests.sh; do not run standalone.
# The lane type question shows every lane type: lane-types.sh ranks every pattern the lookup finds
# (repository, user, plugin), the recommended one first, atomic second where it fits and never for
# a reading lane, custom last; the skill pages through them instead of dropping any.
# shellcheck disable=SC2016  # the backticks are text in the skill and router
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

LT_TMP="$(mktemp -d)"
LT_REPO="$LT_TMP/repo"
git init -q -b main "$LT_REPO"
mkdir -p "$LT_REPO/.herdr-graph/patterns" "$LT_TMP/config/herdr-graph/patterns"
printf 'when: "A repository flow."\nnodes:\n  impl:\n    agent: implementer\n    access: write\n    brief: "{idea}"\ndone:\n  - report\n' \
    >"$LT_REPO/.herdr-graph/patterns/repo-flow.yaml"
printf 'when: "A user flow."\nnodes:\n  impl:\n    agent: implementer\n    access: write\n    brief: "{idea}"\ndone:\n  - report\n' \
    >"$LT_TMP/config/herdr-graph/patterns/user-flow.yaml"
lt() { XDG_CONFIG_HOME="$LT_TMP/config" bash "$PLUGIN/scripts/lane-types.sh" --repo "$LT_REPO" "$@" 2>&1; }

echo "== lane types: every pattern the lookup finds, ranked =="
out="$(lt --recommend solo)"
names="$(cut -f1 <<<"$out")"
want="$( (cd "$PLUGIN/patterns" && ls -- *.yaml; echo repo-flow.yaml; echo user-flow.yaml) | sed 's/\.yaml$//' | sort)"
check "every plugin, repository and user pattern is listed once" "$want" "$(sort <<<"$names")"
check "the recommended one is first" "solo" "$(sed -n 1p <<<"$names")"
check "atomic fits a changing idea and is second" "atomic" "$(sed -n 2p <<<"$names")"
check "a plugin pattern is labelled with its bare name" "$(printf 'pair\tpair\tplugin')" "$(grep "^pair	" <<<"$out" | cut -f1-3)"
check "a repository pattern is labelled custom: <name>" "$(printf 'repo-flow\tcustom: repo-flow\trepo')" "$(grep "^repo-flow	" <<<"$out" | cut -f1-3)"
check "a user pattern is labelled custom: <name>" "$(printf 'user-flow\tcustom: user-flow\tuser')" "$(grep "^user-flow	" <<<"$out" | cut -f1-3)"
check "each line gives its reason (the pattern's when)" "A repository flow." "$(grep "^repo-flow	" <<<"$out" | cut -f4)"
check "the changing patterns come before the reading ones" "solo atomic pair fast preview investigate plan review" \
    "$(grep -xE 'solo|atomic|pair|fast|preview|investigate|plan|review' <<<"$names" | tr '\n' ' ' | sed 's/ $//')"

echo "== lane types: the hard rules stay =="
for r in improve adopt investigate plan review; do
    o="$(lt --recommend "$r")"
    check "recommended $r is first" "$r" "$(sed -n 1p <<<"$o" | cut -f1)"
    check "atomic is never offered with $r" "0" "$(cut -f1 <<<"$o" | grep -cx atomic)"
done
o="$(lt --recommend review --stack)"
check "atomic is never offered for a review stack" "0" "$(cut -f1 <<<"$o" | grep -cx atomic)"
o="$(lt --recommend atomic)"
check "a recommended atomic is only first" "1" "$(cut -f1 <<<"$o" | grep -cx atomic)"
check "and it is first" "atomic" "$(sed -n 1p <<<"$o" | cut -f1)"
o="$(lt --recommend investigate)"
check "a reading recommendation ranks the reading patterns next" "investigate plan review" "$(cut -f1 <<<"$o" | sed -n 1,3p | tr '\n' ' ' | sed 's/ $//')"
o="$(lt --recommend solo --custom plan-then-pair)"
check "a proposed custom graph is last" "$(printf 'plan-then-pair\tcustom: plan-then-pair\tproposed')" "$(tail -n 1 <<<"$o" | cut -f1-3)"
check "and nothing is dropped for it" "$(($(wc -l <<<"$out") + 1))" "$(wc -l <<<"$o" | tr -d ' ')"
check "an unknown recommendation is refused" "NO PATTERN: nope" "$(lt --recommend nope)"

echo "== lane types: the skill shows every type =="
orch="$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
rt="$(cat "$PLUGIN/references/router.md")"
check_absent "the skill no longer drops types at the option limit" "name the rest in the question" "$orch"
check_absent "the router does not drop them either" "name the rest in the question" "$rt"
check "the router runs lane-types.sh for the list" "lane-types.sh" "$(cat "$PLUGIN/references/router.md")"
check "the router keeps every type selectable" "Every lane type stays selectable" "$rt"
check "the router pages through the list" "\`More lane types\`" "$rt"
check "the router puts the full ranked list in the question" "the full ranked list" "$rt"

rm -rf "$LT_TMP"
