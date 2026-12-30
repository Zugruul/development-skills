#!/usr/bin/env bash
# evals/herdr-graph-engineering/lint.sh -- what can be checked without a run.
#
#   lint.sh [SUITE-DIR]
#
# The runner checks a case when it loads it, and it refuses a run on a machine whose credential
# store the sandbox cannot exclude (README.md, "Running it here"). This script checks the suite on
# its own, so a case that cannot load, a grader the runner does not know, a scene that does not
# parse and a count that drifted are caught before a run costs anything:
#
#   - every case parses, and its name is its folder's name
#   - the keys the runner reads are there, and no key it does not know
#   - every grader type is one of the six the runner accepts, at most one llm per case, and the
#     order the plan asks for: tool_used and tool_order first, then a grader over a file, then the
#     llm grader last
#   - every case names a scene that exists, parses, and is one of the six
#   - 40 cases, 10 of them tagged smoke, one group per folder, and the six scenes all used
#
# Read-only. bash 3.2 safe. Not run by the plugin's test suite. Exit 0 clean, 1 a failure.
set -uo pipefail

SUITE="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
CASES="$SUITE/cases"
SCENES="$SUITE/scenes"
fail=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

command -v yq >/dev/null || { echo "lint: yq is not on PATH" >&2; exit 1; }
[ -d "$CASES" ] || { echo "lint: no $CASES" >&2; exit 1; }

# The six types the runner accepts (its own words: frontmatter must include "type:").
types='regex|tool_order|tool_used|file_exists|llm|baseline'
# The order of the graders: 0 tool_used and tool_order, 1 a grader over a file or a baseline, 2 llm.
rank() {
    case "$1" in
    tool_used | tool_order) printf 0 ;;
    regex | file_exists | baseline) printf 1 ;;
    llm) printf 2 ;;
    *) printf 9 ;;
    esac
}
# The keys the runner reads in a case.yaml, and in a grader.
case_keys='schema_version name tags runs plugins context execution graders'
context_keys='scaffold_script history_file add_dirs'
execution_keys='prompt max_turns timeout_seconds allowed_tools disallowed_tools model append_system_prompt env'
grader_keys='name type weight with_only tool input_match min max before after pattern flags match focus criteria path baseline_file'

n=0
smoke=0
used_scenes=""
groups=""
while IFS= read -r f; do
    n=$((n + 1))
    rel="${f#"$CASES"/}"
    group="${rel%%/*}"
    case_dir="${rel%/*}"
    name="$(yq -r '.name // ""' "$f" 2>/dev/null)"
    groups="$groups $group"
    [ -n "$name" ] || bad "$rel: no name"
    [ "$name" = "${case_dir##*/}" ] || bad "$rel: the name is \"$name\", its folder is \"${case_dir##*/}\""

    # a key the runner does not read is a typo that would pass unnoticed
    for k in $(yq -r 'keys | .[]' "$f" 2>/dev/null); do
        echo " $case_keys " | grep -q " $k " || bad "$rel: the key $k is not one the runner reads"
    done
    for k in $(yq -r '.context // {} | keys | .[]' "$f" 2>/dev/null); do
        echo " $context_keys " | grep -q " $k " || bad "$rel: the context key $k is not one the runner reads"
    done
    for k in $(yq -r '.execution // {} | keys | .[]' "$f" 2>/dev/null); do
        echo " $execution_keys " | grep -q " $k " || bad "$rel: the execution key $k is not one the runner reads"
    done

    yq -r '.schema_version // ""' "$f" | grep -qE '^"?1\.[01]"?$' || bad "$rel: schema_version is not 1.0 or 1.1"
    [ -n "$(yq -r '.execution.prompt // ""' "$f" 2>/dev/null)" ] || bad "$rel: no execution.prompt"
    [ -n "$(yq -r '.tags // [] | .[]' "$f" 2>/dev/null)" ] || bad "$rel: no tags"
    yq -r '.tags // [] | .[]' "$f" | grep -qx "$group" || bad "$rel: its tags do not hold its group $group"
    yq -r '.tags // [] | .[]' "$f" | grep -qx smoke && smoke=$((smoke + 1))
    [ "$(yq -r '.runs // 3' "$f")" -ge 1 ] 2>/dev/null || bad "$rel: runs is not a number"

    sc="$(yq -r '.context.scaffold_script // ""' "$f" 2>/dev/null)"
    if [ -n "$sc" ]; then
        p="$CASES/$case_dir/$sc"
        [ -f "$p" ] || bad "$rel: its scaffold_script $sc does not exist"
        base="$(basename "$sc")"
        used_scenes="$used_scenes $base"
        bash -n "$p" 2>/dev/null || bad "$rel: its scaffold_script $sc does not parse"
    else
        bad "$rel: no context.scaffold_script"
    fi

    ng="$(yq -r '.graders // [] | length' "$f" 2>/dev/null)"
    [ "${ng:-0}" -ge 1 ] || bad "$rel: no graders"
    nllm=0
    prev=-1
    i=0
    while [ "$i" -lt "${ng:-0}" ]; do
        t="$(yq -r ".graders[$i].type // \"\"" "$f" 2>/dev/null)"
        gname="$(yq -r ".graders[$i].name // \"\"" "$f" 2>/dev/null)"
        [ -n "$gname" ] || bad "$rel: grader $i has no name"
        echo "$t" | grep -qE "^($types)$" || bad "$rel: grader $i ($gname) has the type $t, which the runner does not read"
        [ "$t" = llm ] && nllm=$((nllm + 1))
        r="$(rank "$t")"
        [ "$r" -ge "$prev" ] || bad "$rel: grader $i ($gname, $t) comes after a grader of a later kind"
        prev="$r"
        for k in $(yq -r ".graders[$i] | keys | .[]" "$f" 2>/dev/null); do
            echo " $grader_keys " | grep -q " $k " || bad "$rel: grader $i has the key $k, which the runner does not read"
        done
        i=$((i + 1))
    done
    [ "$nllm" -le 1 ] || bad "$rel: $nllm llm graders, at most one"
done < <(find "$CASES" -name case.yaml | sort)

[ "$n" -eq 40 ] || bad "$n cases, the suite has 40"
[ "$smoke" -eq 10 ] || bad "$smoke cases are tagged smoke, the suite has 10"
for g in skill-choice chat-rules routing decisions safety lane-agents resume; do
    echo "$groups" | grep -q " $g " || bad "no case of the group $g"
done
for s in empty session lane-working gate-failed afk role; do
    [ -f "$SCENES/$s.sh" ] || bad "no scene $SCENES/$s.sh"
    bash -n "$SCENES/$s.sh" 2>/dev/null || bad "the scene $s.sh does not parse"
    echo "$used_scenes" | grep -q " $s\.sh" || bad "no case uses the scene $s.sh"
done
bash -n "$SCENES/_lib.sh" 2>/dev/null || bad "the scene library does not parse"
if [ -f "$SUITE/run.sh" ]; then
    bash -n "$SUITE/run.sh" 2>/dev/null || bad "run.sh does not parse"
else
    bad "no run.sh"
fi

if [ "$fail" = 0 ]; then
    ok "$n cases, $smoke of them smoke, 7 groups, 6 scenes"
    echo "LINT ok"
else
    echo "LINT failed" >&2
fi
exit "$fail"