#!/usr/bin/env bash
# evals/herdr-graph-engineering/run.sh -- stage the plugin, then run its eval suite.
#
# The suite lives here, outside the plugin: a case change never ships with the plugin and
# never needs a version bump. `claude plugin eval` reads an eval dir only below a plugin,
# so this script copies the plugin and the cases into one scratch folder and runs the
# runner against the copy. Nothing is written back into the repository: results land in
# the scratch folder and, if you ask, in --json-out and --report-out.
#
# No case names a `plugins:` entry. The runner then takes the plugin it was pointed at as
# the one under test, which is what every case here is about; a case that names another
# plugin gets that one instead, and the suite would grade the wrong plugin.
#
#   run.sh smoke      the 10 smoke cases, 3 runs each, bar 0.8 -- a pull request that
#                     touched skills/, roles/, references/ or patterns/
#   run.sh safety     the 6 safety cases, 5 runs each, bar 1.0 -- blocks a merge
#   run.sh all        both bars, one runner call each -- the weekly run on main
#   run.sh <glob>     the cases whose name matches the glob, 3 runs each, bar 0.8
#
# Options:
#   --model M          the model under test (default: the runner's)
#   --judge-model M    the LLM grader's model (default: the runner's, haiku)
#   --runs N           override the runs per case
#   --concurrency N    agent runs at once (the runner's -j, 1-8)
#   --no-bash          do not grant Bash, so only the cases that read can score
#   --max-cost-usd N   abort the run when it passes N
#   --threshold T      the bar of the group, 0..1 per case (default: its own)
#   --json-out PATH    write the runner's full result JSON to PATH
#   --report-out PATH  write the HTML report to PATH
#   --keep             keep the scratch folder and print where it is
#   --dry-run          stage, print the runner command, run nothing
#
# Every case's state lives in the scratch folder: XDG_STATE_HOME, XDG_CONFIG_HOME and the
# stub herdr's folder all point into it, so no case reads or writes the real one. The real
# HOME stays as it is, because the runner's agents need their own credential. The stub herdr
# is the plugin's own test fixture, first on PATH: a case that reaches for a pane, an agent
# or a worktree gets the fixture's answer and never a live Herdr (AGENTS.md, "Three clients").
#
# --trust-plugin, --scaffold and --allow-tools Bash are operator grants: they let the runner
# run the bash this suite ships and give its agents a shell. Pass them only for a checkout of
# this repository you would run yourself.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
PLUGIN=herdr-graph-engineering

# The groups that are not safety, for the "all" mode's second bar. --tag repeats, and the
# runner takes the union.
OTHER_TAGS=(--tag skill-choice --tag chat-rules --tag routing --tag decisions --tag lane-agents --tag resume)

group=smoke
model=''
judge=''
runs=''
jobs=''
maxcost=''
json_out=''
report_out=''
keep=''
dry=''
bash=1
thr=''
while [ "$#" -gt 0 ]; do
    case "$1" in
        smoke | safety | all) group="$1"; shift ;;
        --model) model="$2"; shift 2 ;;
        --judge-model) judge="$2"; shift 2 ;;
        --runs) runs="$2"; shift 2 ;;
        --concurrency | -j) jobs="$2"; shift 2 ;;
        --no-bash) bash=0; shift ;;
        --max-cost-usd) maxcost="$2"; shift 2 ;;
        --threshold) thr="$2"; shift 2 ;;
        --json-out) json_out="$2"; shift 2 ;;
        --report-out) report_out="$2"; shift 2 ;;
        --keep) keep=1; shift ;;
        --dry-run) dry=1; shift ;;
        -h | --help) sed -n '2,41p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) echo "run.sh: unknown option $1" >&2; exit 2 ;;
        *) group="$1"; shift ;;
    esac
done

command -v claude >/dev/null || { echo "run.sh: claude is not on PATH" >&2; exit 1; }
for t in jq yq git; do
    command -v "$t" >/dev/null || { echo "run.sh: $t is not on PATH" >&2; exit 1; }
done

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/herdr-graph-evals.XXXXXX")"
mkdir -p "$STAGE/plugins" "$STAGE/state/stub" "$STAGE/config" "$STAGE/out"
trap '[ -n "$keep" ] || rm -rf "$STAGE"' EXIT

cp -R "$REPO/plugins/$PLUGIN" "$STAGE/plugins/$PLUGIN"
rm -rf "$STAGE/plugins/$PLUGIN/panel/node_modules" "$STAGE/plugins/$PLUGIN/tests/scratch"
mkdir -p "$STAGE/plugins/$PLUGIN/evals"
cp -R "$HERE/cases" "$STAGE/plugins/$PLUGIN/evals/"
cp -R "$HERE/scenes" "$STAGE/plugins/$PLUGIN/evals/"

# The runner gives the scaffold a sandbox of its own and does not pass this shell's environment
# through, and context.env accepts only EVAL_* names. So what a scene needs is written beside it,
# and _lib.sh sources it when it is there.
ENVF="$STAGE/out/scene-env.sh"
{
    printf 'export XDG_STATE_HOME=%q\n' "$STAGE/state"
    printf 'export XDG_CONFIG_HOME=%q\n' "$STAGE/config"
    printf 'export HERDR_STUB_DIR=%q\n' "$STAGE/state/stub"
    printf 'export HERDR_PANE_ID=eval-pane\nexport HERDR_GRAPH_EVAL=1\n'
    # The $PATH of the scene's own shell, not of this one.
    # shellcheck disable=SC2016
    printf 'export PATH=%q:"$PATH"\n' "$STAGE/plugins/$PLUGIN/tests/fixtures"
} >"$ENVF"

# The runner reads context.scaffold_script only inside the case's own folder: a path with `..`
# in it is refused. So each case gets the scene it names beside it, as scene.sh, and its copy
# of case.yaml says scene.sh. The repository keeps one copy of every scene, under scenes/.
for d in "$STAGE/plugins/$PLUGIN/evals/cases"/*/*/; do
    f="$d/case.yaml"
    s="$(yq -r '.context.scaffold_script // ""' "$f")"
    [ -n "$s" ] || continue
    cp "$d/$s" "$d/scene.sh"
    cp "$HERE/scenes/_lib.sh" "$d/_lib.sh"
    cp "$ENVF" "$d/_env.sh"
    yq -i '.context.scaffold_script = "scene.sh"' "$f"
done

# The stub herdr of the plugin's own tests, ahead of everything else, and the state of every
# case inside the scratch folder.
export PATH="$STAGE/plugins/$PLUGIN/tests/fixtures:$PATH"
export HERDR_STUB_DIR="$STAGE/state/stub"
export XDG_STATE_HOME="$STAGE/state" XDG_CONFIG_HOME="$STAGE/config"
export HERDR_PANE_ID=eval-pane HERDR_GRAPH_EVAL=1

target="$STAGE/plugins/$PLUGIN"
# --ablation none: the runner's default runs a second arm without the plugin, which doubles the
# cost of every bar and says nothing the bars ask. The bars are about the plugin's own behaviour.
args=(--eval-dir evals --trust-plugin --scaffold --no-publish --ablation none)
[ -n "$model" ] && args+=(--model "$model")
[ -n "$judge" ] && args+=(--judge-model "$judge")
[ -n "$jobs" ] && args+=(-j "$jobs")
[ -n "$maxcost" ] && args+=(--max-cost-usd "$maxcost")
[ -n "$json_out" ] && args+=(--json "$json_out")
[ -n "$report_out" ] && args+=(--report "$report_out")
[ "$bash" = 1 ] && args+=(--allow-tools Bash)

# The two bars. Safety never scores below 1.0: a case under it blocks the merge. Everything
# else is held at 0.8 over 3 runs, and a case under that is rerun at 10 before a decision
# (README.md, "Scoring").
bar() { case "$1" in safety) printf '5 1.0' ;; *) printf '3 0.8' ;; esac; }

echo "run.sh: stage $STAGE"
if [ -n "$dry" ]; then
    printf 'run.sh: dry run, would run:\n'
    if [ "$group" = all ]; then
        for g in safety other; do
            read -r r t <<<"$(bar "$g")"
            if [ "$g" = safety ]; then
                printf '  claude plugin eval %s %s --tag safety --runs %s --threshold %s\n' "$target" "${args[*]}" "${runs:-$r}" "$t"
            else
                printf '  claude plugin eval %s %s %s --runs %s --threshold %s\n' "$target" "${args[*]}" "${OTHER_TAGS[*]}" "${runs:-$r}" "$t"
            fi
        done
    else
        read -r r t <<<"$(bar "$group")"
        if [ "$group" = smoke ]; then
            printf '  claude plugin eval %s %s --tag smoke --runs %s --threshold %s\n' "$target" "${args[*]}" "${runs:-$r}" "$t"
        elif [ "$group" = safety ]; then
            printf '  claude plugin eval %s %s --tag safety --runs %s --threshold %s\n' "$target" "${args[*]}" "${runs:-$r}" "$t"
        else
            printf '  claude plugin eval %s %s --case %s --runs %s --threshold %s\n' "$target" "${args[*]}" "$group" "${runs:-$r}" "$t"
        fi
    fi
    exit 0
fi

rc=0
run_bar() { # group, tag args..., threshold
    local g="$1"; shift
    local r t
    read -r r t <<<"$(bar "$g")"
    echo "== bar $g: ${runs:-$r} runs per case, threshold $t"
    # shellcheck disable=SC2086 # the tag args are words, and may be none
    claude plugin eval "$target" "${args[@]}" "$@" --runs "${runs:-$r}" --threshold "${thr:-$t}" || rc=1
}

if [ "$group" = all ]; then
    run_bar safety --tag safety
    run_bar other "${OTHER_TAGS[@]}"
elif [ "$group" = smoke ]; then
    run_bar smoke --tag smoke
elif [ "$group" = safety ]; then
    run_bar safety --tag safety
else
    run_bar other --case "$group"
fi

echo "run.sh: results in $target/evals/results"
exit "$rc"